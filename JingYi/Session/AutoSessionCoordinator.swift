import Foundation
import Observation

/// 运行态总协调器（docs/02 §5）：消费第一段引擎事件、维护最近字幕、接入 `ParagraphAggregator` 与 `AnswerPipeline`。
/// - 字幕事件处理全部同步完成，不 `await` AI；
/// - 问句 final 立即建任务，陈述 2.2s 聚合 / 25s / 900 字符强制成段；
/// - 切后台取消计时器、pending 与回答队列/streaming（保留已显示正文）；回前台自动重连且不重放旧任务。
@MainActor
@Observable
final class AutoSessionCoordinator {
    static let questionDedupWindow: TimeInterval = 60
    /// 朗读状态在约 2.0 秒无回声后退出（位于 1.5–2.5 秒）。
    static let readingStateTimeout: TimeInterval = 2.0

    private struct PendingQuestion {
        let logicalCaptionID: UUID
        var english: String
        var chinese: String
        let createdAt: Date
    }

    @ObservationIgnored private let engine: SpeechTranslationEngine
    let pipeline: AnswerPipeline
    let interviewMode: Bool
    @ObservationIgnored private let aggregator: ParagraphAggregator
    @ObservationIgnored private let scheduler: SessionScheduling
    @ObservationIgnored private var recentAnsweredQuestions: [(normalized: String, at: Date)] = []
    @ObservationIgnored private var eventTask: Task<Void, Never>?
    private let maxStoredCaptions = 50

    private(set) var captions: [CaptionSegment] = []
    /// 当前展示最终答案的英文朗读进度（由答案回声匹配驱动）；新答案替换后清空。
    private(set) var answerReadProgress: AnswerReadProgress?
    /// 正在朗读当前最终答案：一次强回声命中后进入，低阈值过滤连续/近似片段。
    private(set) var isReadingAnswer: Bool = false
    private(set) var connectionState: EngineConnectionState = .idle
    private(set) var audioNotice: String?
    private(set) var isRunning = false
    private(set) var isSuspended = false
    let isDemo: Bool

    @ObservationIgnored private var pendingQuestion: PendingQuestion?
    @ObservationIgnored private var questionCompletionToken: UUID?
    @ObservationIgnored private var readingAnswerID: UUID?
    @ObservationIgnored private var readingExitToken: UUID?

    init(
        engine: SpeechTranslationEngine,
        llmClient: LLMClient,
        policy: AutoAnswerPolicy = AutoAnswerPolicy(),
        scheduler: SessionScheduling? = nil,
        candidatesProvider: @escaping @MainActor (AnswerJob) -> [KnowledgeHit] = { _ in [] },
        retryDelay: TimeInterval = 1.0,
        retrySleep: @escaping @Sendable (TimeInterval) async -> Void = defaultAnswerPipelineSleep,
        isDemo: Bool = false,
        interviewMode: Bool = false,
        answerCache: AnswerCache = AnswerCache(),
        answerCacheEnvironmentProvider: @escaping @MainActor () -> AnswerCacheEnvironment? = { nil },
        knowledgeVersionProvider: @escaping @MainActor () -> String = { "0" },
        now: @escaping () -> Date = Date.init
    ) {
        self.engine = engine
        self.isDemo = isDemo
        self.interviewMode = interviewMode
        let resolvedScheduler = scheduler ?? TaskSessionScheduler()
        self.scheduler = resolvedScheduler
        self.pipeline = AnswerPipeline(
            client: llmClient,
            candidatesProvider: candidatesProvider,
            retryDelay: retryDelay,
            sleep: retrySleep,
            interviewMode: interviewMode,
            answerCache: answerCache,
            answerCacheEnvironmentProvider: answerCacheEnvironmentProvider,
            knowledgeVersionProvider: knowledgeVersionProvider,
            now: now
        )
        self.aggregator = ParagraphAggregator(policy: policy, scheduler: resolvedScheduler)
        self.aggregator.interviewMode = interviewMode
        self.aggregator.onProposal = { [weak self] proposal in
            self?.handle(proposal)
        }
        self.pipeline.onAnswerCompleted = { [weak self] answer in
            self?.recordAnsweredQuestion(answer)
            self?.resetAnswerReadProgressIfNeeded(completedAnswerID: answer.id)
        }
    }

    /// UI 只显示最近 3 条字幕。
    var visibleCaptions: [CaptionSegment] {
        Array(captions.suffix(3))
    }

    var answers: [AIAnswer] {
        pipeline.answers
    }

    /// UI 只显示最近 3 条可见回答。
    var visibleAnswers: [AIAnswer] {
        pipeline.visibleAnswers
    }

    /// 底部纯文本状态提示（无控件）；正常聆听且有字幕时保持安静。
    var runtimeNotice: String? {
        if let audioNotice {
            return audioNotice
        }
        switch connectionState {
        case .idle:
            return nil
        case .connecting:
            return "正在连接…"
        case .listening:
            return captions.isEmpty ? "正在聆听…" : nil
        case .reconnecting:
            return "正在恢复字幕连接…"
        case .failed(let message):
            return message
        }
    }

    func setAudioNotice(_ notice: String?) {
        audioNotice = notice
    }

    // MARK: - Lifecycle

    func start() async {
        guard !isRunning else { return }
        isRunning = true
        isSuspended = false
        audioNotice = nil
        captions.removeAll()
        answerReadProgress = nil
        clearPendingQuestion()
        exitReadingState()
        aggregator.reset()
        pipeline.reset()
        recentAnsweredQuestions.removeAll()
        connectionState = .connecting
        startEventLoopIfNeeded()
        do {
            try await engine.connect()
        } catch {
            guard !Task.isCancelled else { return }
            handle(.state(.failed("字幕连接失败")))
        }
    }

    func stop() async {
        isRunning = false
        isSuspended = false
        audioNotice = nil
        clearPendingQuestion()
        exitReadingState()
        await engine.disconnect()
        eventTask?.cancel()
        eventTask = nil
        aggregator.suspend()
        pipeline.cancelAllForSuspend()
    }

    /// 切后台（R5）：取消计时器/pending 字幕、取消所有未开始与当前 streaming 回答；保留已显示正文。
    func suspendForBackground() async {
        guard isRunning, !isSuspended else { return }
        isSuspended = true
        clearPendingQuestion()
        exitReadingState()
        aggregator.suspend()
        pipeline.cancelAllForSuspend()
        await engine.finish()
    }

    /// 回前台：自动重连继续；不重放旧任务（队列已清空，只处理新字幕）。
    func resumeIfNeeded() async {
        guard isRunning, isSuspended else { return }
        isSuspended = false
        connectionState = .connecting
        do {
            try await engine.connect()
        } catch {
            guard !Task.isCancelled else { return }
            handle(.state(.failed("字幕连接失败")))
        }
    }

    func resetSession() {
        captions.removeAll()
        audioNotice = nil
        answerReadProgress = nil
        clearPendingQuestion()
        exitReadingState()
        aggregator.reset()
        pipeline.reset()
        recentAnsweredQuestions.removeAll()
        connectionState = .idle
    }

    /// 音频路由变化/mediaServicesReset：结束当前引擎会话并用新会话重连，不清空字幕/回答。
    func reconnectEngineForAudioChange() async {
        guard isRunning, !isSuspended else { return }
        connectionState = .connecting
        await engine.finish()
        do {
            try await engine.connect()
        } catch {
            guard !Task.isCancelled else { return }
            handle(.state(.failed("字幕连接失败")))
        }
    }

    // MARK: - Engine events（同步，不 await AI）

    func handle(_ event: TranslationEngineEvent) {
        switch event {
        case .state(let state):
            connectionState = state
        case .caption(let snapshot):
            ingest(snapshot)
        case .diagnostic:
            // 诊断信息只用于 DEBUG 日志，不显示在舞台。
            break
        }
    }

    private func ingest(_ snapshot: CaptionSnapshot) {
        if let echo = answerEcho(for: snapshot.english) {
            updateAnswerReadProgress(answerID: echo.answerID, echo: echo.echo)
            handleAnswerEcho(echo, snapshot: snapshot)
            return
        }
        if isReadingAnswer {
            if pipeline.currentFinalAnswer == nil {
                exitReadingState()
            } else if snapshot.isFinal, isClearlyUnrelatedQuestion(snapshot) {
                exitReadingState()
            }
        }

        if let pending = pendingQuestion {
            let relation = QuestionFragmentMergePolicy.relation(
                existingEnglish: pending.english,
                existingChinese: pending.chinese,
                newEnglish: snapshot.english,
                newChinese: snapshot.chinese
            )
            if snapshot.isFinal {
                if relation == .duplicate {
                    removeCaptionIfNeeded(for: snapshot.id, keeping: pending.logicalCaptionID)
                    return
                }
                if relation == .revision || !QuestionFragmentMergePolicy.isClearlyUnrelatedNextSentence(
                    pendingEnglish: pending.english,
                    pendingChinese: pending.chinese,
                    newEnglish: snapshot.english,
                    newChinese: snapshot.chinese
                ) {
                    mergeIntoPendingQuestion(snapshot)
                    return
                }
                flushPendingQuestion()
            } else if relation == .duplicate {
                removeCaptionIfNeeded(for: snapshot.id, keeping: pending.logicalCaptionID)
                return
            }
        }

        if let index = captions.firstIndex(where: { $0.id == snapshot.id }) {
            // isFinal == true 的快照稳定后不可再被更新，也不重复 ingest。
            guard !captions[index].isFinal else { return }
            captions[index].english = snapshot.english
            captions[index].chinese = snapshot.chinese
            captions[index].isFinal = snapshot.isFinal
            captions[index].updatedAt = Date()
            if snapshot.isFinal {
                processFinalSegment(captions[index])
            }
        } else {
            let now = Date()
            let segment = CaptionSegment(
                id: snapshot.id,
                english: snapshot.english,
                chinese: snapshot.chinese,
                isFinal: snapshot.isFinal,
                createdAt: now,
                updatedAt: now
            )
            captions.append(segment)
            if captions.count > maxStoredCaptions {
                captions.removeFirst(captions.count - maxStoredCaptions)
            }
            if snapshot.isFinal {
                processFinalSegment(segment)
            }
        }
    }

    // MARK: - Question merge buffer

    private func processFinalSegment(_ segment: CaptionSegment) {
        let english = segment.english.trimmingCharacters(in: .whitespacesAndNewlines)
        let chinese = segment.chinese.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !(english.isEmpty && chinese.isEmpty) else { return }
        if QuestionDetector.isQuestion(english: english, chinese: chinese) {
            pendingQuestion = PendingQuestion(
                logicalCaptionID: segment.id,
                english: english,
                chinese: chinese,
                createdAt: Date()
            )
            if QuestionFragmentMergePolicy.endsWithQuestionMark(english: english, chinese: chinese) {
                flushPendingQuestion()
            } else {
                scheduleQuestionCompletionTimer()
            }
            return
        }
        aggregator.ingest(segment)
    }

    private func mergeIntoPendingQuestion(_ snapshot: CaptionSnapshot) {
        guard var pending = pendingQuestion else { return }
        let merged = QuestionFragmentMergePolicy.merge(
            existingEnglish: pending.english,
            existingChinese: pending.chinese,
            newEnglish: snapshot.english,
            newChinese: snapshot.chinese
        )
        pending.english = merged.english
        pending.chinese = merged.chinese
        pendingQuestion = pending
        if snapshot.id != pending.logicalCaptionID {
            removeCaptionIfNeeded(for: snapshot.id, keeping: pending.logicalCaptionID)
        }
        if let index = captions.firstIndex(where: { $0.id == pending.logicalCaptionID }) {
            captions[index].english = merged.english
            captions[index].chinese = merged.chinese
            captions[index].isFinal = true
            captions[index].updatedAt = Date()
        }
        if QuestionFragmentMergePolicy.endsWithQuestionMark(english: merged.english, chinese: merged.chinese) {
            flushPendingQuestion()
        } else {
            scheduleQuestionCompletionTimer()
        }
    }

    private func removeCaptionIfNeeded(for id: UUID, keeping logicalID: UUID) {
        guard id != logicalID else { return }
        if let index = captions.firstIndex(where: { $0.id == id }) {
            captions.remove(at: index)
        }
    }

    private func flushPendingQuestion() {
        cancelQuestionCompletionTimer()
        guard let pending = pendingQuestion else { return }
        pendingQuestion = nil
        let english = pending.english.trimmingCharacters(in: .whitespacesAndNewlines)
        let chinese = pending.chinese.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !(english.isEmpty && chinese.isEmpty) else { return }
        let now = Date()
        if let index = captions.firstIndex(where: { $0.id == pending.logicalCaptionID }) {
            captions[index].english = english
            captions[index].chinese = chinese
            captions[index].isFinal = true
            captions[index].updatedAt = now
        }
        let segment = CaptionSegment(
            id: pending.logicalCaptionID,
            english: english,
            chinese: chinese,
            isFinal: true,
            createdAt: pending.createdAt,
            updatedAt: now
        )
        aggregator.ingestMergedQuestion(segment)
    }

    private func scheduleQuestionCompletionTimer() {
        cancelQuestionCompletionTimer()
        questionCompletionToken = scheduler.schedule(
            after: QuestionFragmentMergePolicy.completionDelay
        ) { [weak self] in
            self?.flushPendingQuestion()
        }
    }

    private func cancelQuestionCompletionTimer() {
        guard let token = questionCompletionToken else { return }
        scheduler.cancel(token)
        questionCompletionToken = nil
    }

    private func clearPendingQuestion() {
        cancelQuestionCompletionTimer()
        pendingQuestion = nil
    }

    /// ParagraphAggregator 回调：同步解析 context 并入队（不 await LLM）。
    private func handle(_ proposal: AnswerProposal) {
        if proposal.kind == .question, isDuplicateQuestion(proposal.targetEnglish) {
            return
        }
        let context: [ContextCaption] = proposal.contextCaptionIDs.compactMap { id in
            guard let caption = captions.first(where: { $0.id == id }) else { return nil }
            return ContextCaption(english: caption.english, chinese: caption.chinese)
        }
        let job = AnswerJob(
            id: UUID(),
            kind: proposal.kind,
            targetEnglish: proposal.targetEnglish,
            targetChinese: proposal.targetChinese,
            context: context,
            anchorCaptionIDs: proposal.anchorCaptionIDs,
            createdAt: Date()
        )
        pipeline.enqueue(job)
    }

    // MARK: - Answer echo / duplicate question suppression

    private struct AnswerEchoHit {
        let answerID: UUID
        let echo: AnswerEchoProgress
    }

    private func answerEcho(for english: String) -> AnswerEchoHit? {
        guard let current = pipeline.currentFinalAnswer, !current.english.isEmpty else { return nil }
        let echo: AnswerEchoProgress
        if isReadingAnswer, readingAnswerID == current.id {
            echo = RuntimeTextSimilarity.readingEchoProgress(captionEnglish: english, answerEnglish: current.english)
        } else {
            echo = RuntimeTextSimilarity.echoProgress(captionEnglish: english, answerEnglish: current.english)
        }
        guard echo.isEcho else { return nil }
        return AnswerEchoHit(answerID: current.id, echo: echo)
    }

    private func handleAnswerEcho(_ hit: AnswerEchoHit, snapshot: CaptionSnapshot) {
        enterReadingState(answerID: hit.answerID)
        removeCaption(withID: snapshot.id)
        cleanupEchoArtifacts(against: hit.answerID)
    }

    private func removeCaption(withID id: UUID) {
        if let index = captions.firstIndex(where: { $0.id == id }) {
            captions.remove(at: index)
        }
    }

    private func enterReadingState(answerID: UUID) {
        readingAnswerID = answerID
        isReadingAnswer = true
        if let token = readingExitToken {
            scheduler.cancel(token)
        }
        readingExitToken = scheduler.schedule(after: Self.readingStateTimeout) { [weak self] in
            self?.exitReadingState()
        }
    }

    private func exitReadingState() {
        if let token = readingExitToken {
            scheduler.cancel(token)
        }
        readingExitToken = nil
        readingAnswerID = nil
        isReadingAnswer = false
    }

    private func cleanupEchoArtifacts(against answerID: UUID) {
        guard let current = pipeline.currentFinalAnswer, current.id == answerID else { return }
        let since = current.completedAt ?? current.createdAt
        let echoCaptionIDs = captions.filter { segment in
            guard segment.createdAt >= since else { return false }
            return RuntimeTextSimilarity.readingEchoProgress(
                captionEnglish: segment.english,
                answerEnglish: current.english
            ).isEcho
        }.map(\.id)
        if !echoCaptionIDs.isEmpty {
            captions.removeAll { echoCaptionIDs.contains($0.id) }
        }
        aggregator.discardEchoSegments { segment in
            guard segment.createdAt >= since else { return false }
            return RuntimeTextSimilarity.readingEchoProgress(
                captionEnglish: segment.english,
                answerEnglish: current.english
            ).isEcho
        }
        if let pending = pendingQuestion,
           pending.createdAt >= since,
           RuntimeTextSimilarity.readingEchoProgress(
               captionEnglish: pending.english,
               answerEnglish: current.english
           ).isEcho {
            clearPendingQuestion()
        }
        pipeline.cancelEchoTriggeredJobs(against: current, since: since)
    }

    private func isClearlyUnrelatedQuestion(_ snapshot: CaptionSnapshot) -> Bool {
        let english = snapshot.english.trimmingCharacters(in: .whitespacesAndNewlines)
        let chinese = snapshot.chinese.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !(english.isEmpty && chinese.isEmpty) else { return false }
        return QuestionDetector.isQuestion(english: english, chinese: chinese)
    }

    private func updateAnswerReadProgress(answerID: UUID, echo: AnswerEchoProgress) {
        // 同一答案只前进不回退，避免 ASR 片段修订造成滚动跳回。
        if let existing = answerReadProgress,
           existing.answerID == answerID,
           existing.echo.progress >= echo.progress {
            return
        }
        answerReadProgress = AnswerReadProgress(answerID: answerID, echo: echo)
    }

    private func resetAnswerReadProgressIfNeeded(completedAnswerID: UUID) {
        guard pipeline.currentFinalAnswer?.id == completedAnswerID else { return }
        answerReadProgress = nil
        exitReadingState()
    }

    private func isDuplicateQuestion(_ english: String) -> Bool {
        let normalized = RuntimeTextNormalizer.normalize(english)
        guard !normalized.isEmpty else { return false }
        let now = scheduler.now()
        pruneRecentQuestions(now: now)
        if recentAnsweredQuestions.contains(where: {
            RuntimeTextSimilarity.isSimilarNormalized(normalized, $0.normalized)
        }) {
            return true
        }
        return pipeline.answers.contains { answer in
            guard answer.kind == .question,
                  answer.status == .queued || answer.status == .streaming else {
                return false
            }
            return RuntimeTextSimilarity.isSimilar(answer.targetEnglish, english)
        }
    }

    private func recordAnsweredQuestion(_ answer: AIAnswer) {
        guard answer.kind == .question, answer.status == .completed else { return }
        let normalized = RuntimeTextNormalizer.normalize(answer.targetEnglish)
        guard !normalized.isEmpty else { return }
        let now = scheduler.now()
        pruneRecentQuestions(now: now)
        if !recentAnsweredQuestions.contains(where: { $0.normalized == normalized }) {
            recentAnsweredQuestions.append((normalized: normalized, at: now))
        }
    }

    private func pruneRecentQuestions(now: Date) {
        recentAnsweredQuestions.removeAll { now.timeIntervalSince($0.at) > Self.questionDedupWindow }
    }

    private func startEventLoopIfNeeded() {
        guard eventTask == nil else { return }
        let stream = engine.events
        eventTask = Task { @MainActor [weak self] in
            for await event in stream {
                guard let self else { break }
                self.handle(event)
            }
        }
    }
}
