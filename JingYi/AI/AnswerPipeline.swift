import Foundation
import Observation

/// 默认重试等待（可注入替换；测试使用 0 延迟或立即返回，不真实 sleep）。
let defaultAnswerPipelineSleep: @Sendable (TimeInterval) async -> Void = { seconds in
    guard seconds > 0 else { return }
    let nanoseconds = UInt64(seconds * 1_000_000_000)
    try? await Task.sleep(nanoseconds: nanoseconds)
}

/// 回答生成管线（docs/02 §5.5）：单 worker、question 优先、不抢占当前 streaming、
/// pending statement 最多 2 个、可重试错误重试一次（复用同一 `AIAnswer.id`）、切后台取消并保留正文。
/// 字幕事件处理只同步调用 `enqueue`，不会等待 LLM。
@MainActor
@Observable
final class AnswerPipeline {
    static let maxStoredAnswers = 50
    static let visibleAnswerLimit = 1

    @ObservationIgnored private let client: LLMClient
    @ObservationIgnored private let candidatesProvider: @MainActor (AnswerJob) -> [KnowledgeHit]
    @ObservationIgnored private let retryDelay: TimeInterval
    @ObservationIgnored private let sleep: @Sendable (TimeInterval) async -> Void
    let interviewMode: Bool
    @ObservationIgnored private let answerCache: AnswerCache
    @ObservationIgnored private let answerCacheEnvironmentProvider: @MainActor () -> AnswerCacheEnvironment?
    @ObservationIgnored private let knowledgeVersionProvider: @MainActor () -> String
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var queue = AnswerJobQueue()
    @ObservationIgnored private var workerTask: Task<Void, Never>?
    @ObservationIgnored private var workerGeneration: UInt64 = 0
    @ObservationIgnored private var displayedAnswerID: UUID?
    @ObservationIgnored private var metricContexts: [UUID: MetricContext] = [:]
    @ObservationIgnored private var recordedMetricIDs: Set<UUID> = []
    /// completed 最终答案回调（供协调器记录已答问句）。
    @ObservationIgnored var onAnswerCompleted: (@MainActor (AIAnswer) -> Void)?
    /// 脱敏回答指标回调。
    @ObservationIgnored var onAnswerMetric: (@MainActor (AnswerMetricRecord) -> Void)?

    private struct MetricContext {
        let startedAt: Date
        var retrievalHit: Bool = false
        var retrievalCandidateCount: Int = 0
        var retrievalDuration: TimeInterval = 0
        var requestStartedAt: Date?
        var firstTokenLatency: TimeInterval?
        var usage: LLMUsage?
        var answerCacheHit: Bool = false
    }

    private(set) var answers: [AIAnswer] = []
    private(set) var runningJobID: UUID?
    /// 401/403/402/404/配置错误后置位：新任务不再发请求，直接失败提示；`reset()` / `resumeAfterConfigurationFix()` 清除。
    private(set) var pausedErrorMessage: String?

    init(
        client: LLMClient,
        candidatesProvider: @escaping @MainActor (AnswerJob) -> [KnowledgeHit] = { _ in [] },
        retryDelay: TimeInterval = 1.0,
        sleep: @escaping @Sendable (TimeInterval) async -> Void = defaultAnswerPipelineSleep,
        interviewMode: Bool = false,
        answerCache: AnswerCache = AnswerCache(),
        answerCacheEnvironmentProvider: @escaping @MainActor () -> AnswerCacheEnvironment? = { nil },
        knowledgeVersionProvider: @escaping @MainActor () -> String = { "0" },
        now: @escaping () -> Date = Date.init
    ) {
        self.client = client
        self.candidatesProvider = candidatesProvider
        self.retryDelay = max(0, retryDelay)
        self.sleep = sleep
        self.interviewMode = interviewMode
        self.answerCache = answerCache
        self.answerCacheEnvironmentProvider = answerCacheEnvironmentProvider
        self.knowledgeVersionProvider = knowledgeVersionProvider
        self.now = now
    }

    var visibleAnswers: [AIAnswer] {
        if let id = displayedAnswerID,
           let answer = answers.first(where: { $0.id == id }),
           AnswerPresentation.isVisible(answer) {
            return [answer]
        }
        return Array(answers.filter(AnswerPresentation.isVisible).suffix(Self.visibleAnswerLimit))
    }

    /// 当前展示的最终答案（仅 completed 且有正文），用于答案回声比较。
    var currentFinalAnswer: AIAnswer? {
        guard let id = displayedAnswerID,
              let answer = answers.first(where: { $0.id == id }),
              answer.status == .completed,
              AnswerPresentation.hasBody(answer) else {
            return nil
        }
        return answer
    }

    var pendingJobCount: Int { queue.pendingCount }
    var pendingQuestionCount: Int { queue.pendingQuestionCount }
    var pendingStatementCount: Int { queue.pendingStatementCount }
    var isWorking: Bool { workerTask != nil }

    // MARK: - Public API

    /// 同步入队：创建 `.queued` AIAnswer、入队、裁剪旧 statement、按需启动 worker。不等待 LLM。
    func enqueue(_ job: AnswerJob) {
        // 问题原文为空：静默忽略，不调用 LLM，也不显示任何“没听清问题”之类的回答。
        let targetEnglish = job.targetEnglish.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetChinese = job.targetChinese.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !(targetEnglish.isEmpty && targetChinese.isEmpty) else { return }

        if interviewMode, job.kind == .question {
            preemptForNewQuestion()
        }
        if answerIndex(for: job.id) == nil {
            let answer = AIAnswer(
                id: job.id,
                kind: job.kind,
                targetEnglish: job.targetEnglish,
                targetChinese: job.targetChinese,
                status: .queued,
                createdAt: job.createdAt
            )
            answers.append(answer)
            if answers.count > Self.maxStoredAnswers {
                answers.removeFirst(answers.count - Self.maxStoredAnswers)
            }
        }
        let dropped = queue.enqueue(job)
        for droppedJob in dropped {
            markCancelled(droppedJob.id)
        }
        startWorkerIfNeeded()
    }

    /// 面试模式：新的最终 QUESTION 抢占当前 streaming 与全部旧 pending；旧答案标 cancelled 但保留 displayed 最终答案。
    private func preemptForNewQuestion() {
        workerGeneration &+= 1
        workerTask?.cancel()
        workerTask = nil
        let pendingJobs = queue.removeAll()
        for job in pendingJobs {
            markCancelled(job.id)
        }
        if let runningID = runningJobID {
            markCancelled(runningID)
            runningJobID = nil
        }
    }

    /// 切后台（R5）：取消未开始任务 + 当前 streaming；保留已显示正文；队列清空，回前台不重放。
    func cancelAllForSuspend() {
        workerGeneration &+= 1
        workerTask?.cancel()
        workerTask = nil
        let pendingJobs = queue.removeAll()
        for job in pendingJobs {
            markCancelled(job.id)
        }
        if let runningID = runningJobID {
            markCancelled(runningID)
            runningJobID = nil
        }
    }

    func reset() {
        workerGeneration &+= 1
        workerTask?.cancel()
        workerTask = nil
        _ = queue.removeAll()
        runningJobID = nil
        pausedErrorMessage = nil
        displayedAnswerID = nil
        metricContexts.removeAll()
        recordedMetricIDs.removeAll()
        answers.removeAll()
    }

    func resumeAfterConfigurationFix() {
        pausedErrorMessage = nil
    }

    /// 取消由回声触发的未完成回答（pending 与当前 queued/streaming），不触碰已展示的 completed 最终答案。
    @discardableResult
    func cancelEchoTriggeredJobs(against answer: AIAnswer, since: Date) -> Int {
        guard !answer.english.isEmpty else { return 0 }
        var cancelled = 0
        let removed = queue.removePending { job in
            job.createdAt >= since &&
            RuntimeTextSimilarity.readingEchoProgress(
                captionEnglish: job.targetEnglish,
                answerEnglish: answer.english
            ).isEcho
        }
        for job in removed {
            markCancelled(job.id)
            cancelled += 1
        }
        if let runningID = runningJobID,
           let index = answerIndex(for: runningID),
           answers[index].createdAt >= since,
           answers[index].status == .queued || answers[index].status == .streaming,
           RuntimeTextSimilarity.readingEchoProgress(
               captionEnglish: answers[index].targetEnglish,
               answerEnglish: answer.english
           ).isEcho {
            workerGeneration &+= 1
            workerTask?.cancel()
            workerTask = nil
            markCancelled(runningID)
            runningJobID = nil
            cancelled += 1
            startWorkerIfNeeded()
        }
        return cancelled
    }

    // MARK: - Worker

    private func startWorkerIfNeeded() {
        guard workerTask == nil, !queue.pending.isEmpty else { return }
        workerGeneration &+= 1
        let generation = workerGeneration
        workerTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.runWorker(generation: generation)
        }
    }

    private func runWorker(generation: UInt64) async {
        while !Task.isCancelled, workerGeneration == generation, let job = queue.dequeue() {
            runningJobID = job.id
            await run(job, generation: generation)
            guard workerGeneration == generation else { return }
            runningJobID = nil
        }
        guard workerGeneration == generation else { return }
        runningJobID = nil
        workerTask = nil
    }

    private func isActive(_ jobID: UUID, generation: UInt64) -> Bool {
        workerGeneration == generation && runningJobID == jobID
    }

    private func run(_ job: AnswerJob, generation: UInt64) async {
        guard isActive(job.id, generation: generation), answerIndex(for: job.id) != nil else { return }
        metricContexts[job.id] = MetricContext(startedAt: now())
        if let pausedErrorMessage {
            markFailed(job.id, message: pausedErrorMessage)
            return
        }

        let environment = answerCacheEnvironmentProvider()
        let cacheKey: String?
        if let environment {
            cacheKey = AnswerCacheKeyBuilder.key(
                job: job,
                knowledgeVersion: knowledgeVersionProvider(),
                environment: environment
            )
        } else {
            cacheKey = nil
        }
        if let key = cacheKey, let cached = answerCache.get(key) {
            let usableChinese = AnswerPresentation.usableBody(cached.chinese)
            let usableEnglish = AnswerPresentation.usableBody(cached.english)
            if !usableChinese.isEmpty || !usableEnglish.isEmpty {
                guard isActive(job.id, generation: generation) else { return }
                if var context = metricContexts[job.id] {
                    context.answerCacheHit = true
                    metricContexts[job.id] = context
                }
                let parsed = ParsedAnswer(
                    mode: cached.mode,
                    sourceTitles: cached.sourceTitles,
                    chinese: usableChinese,
                    english: usableEnglish
                )
                applyFinal(parsed, to: job.id, forceReplace: true)
                return
            }
            // 旧缓存为空/元回答：视为 miss，继续走真实请求。
        }

        let retrievalStart = now()
        let candidates = candidatesProvider(job)
        let retrievalDuration = now().timeIntervalSince(retrievalStart)
        guard isActive(job.id, generation: generation) else { return }
        if var context = metricContexts[job.id] {
            context.retrievalHit = !candidates.isEmpty
            context.retrievalCandidateCount = candidates.count
            context.retrievalDuration = max(0, retrievalDuration)
            metricContexts[job.id] = context
        }

        let messages = AnswerPromptBuilder.build(AnswerPromptInput(
            kind: job.kind,
            targetEnglish: job.targetEnglish,
            targetChinese: job.targetChinese,
            context: job.context,
            candidates: candidates
        ))
        let validSourceIDs = Set(candidates.map(\.promptID))
        var titles: [String: String] = [:]
        for hit in candidates {
            let title = hit.chunk.itemTitle.flatMap { $0.isEmpty ? nil : $0 } ?? hit.chunk.documentTitle
            titles[hit.promptID] = title
        }

        var attempt = 0
        while true {
            guard isActive(job.id, generation: generation) else { return }
            if attempt > 0 {
                // 重试前清空正文，避免拼接两次输出；复用同一个 AIAnswer.id。
                clearBody(job.id)
            }
            setStreaming(job.id)
            if var context = metricContexts[job.id] {
                context.requestStartedAt = now()
                context.firstTokenLatency = nil
                context.usage = nil
                metricContexts[job.id] = context
            }
            var parser = AnswerTagParser()
            do {
                for try await event in client.streamEvents(messages: messages) {
                    guard isActive(job.id, generation: generation) else { return }
                    if Task.isCancelled { throw LLMClientError.cancelled }
                    switch event {
                    case .delta(let delta):
                        if !delta.isEmpty,
                           var context = metricContexts[job.id],
                           let requestStartedAt = context.requestStartedAt,
                           context.firstTokenLatency == nil {
                            context.firstTokenLatency = max(0, now().timeIntervalSince(requestStartedAt))
                            metricContexts[job.id] = context
                        }
                        let parsed = parser.ingest(delta)
                        applyPartial(parsed, to: job.id)
                    case .usage(let usage):
                        if var context = metricContexts[job.id] {
                            context.usage = usage
                            metricContexts[job.id] = context
                        }
                    }
                }
                guard isActive(job.id, generation: generation) else { return }
                if Task.isCancelled { throw LLMClientError.cancelled }
                let final = parser.finish(validSourceIDs: validSourceIDs, titles: titles)
                let usableChinese = AnswerPresentation.usableBody(final.chinese)
                let usableEnglish = AnswerPresentation.usableBody(final.english)
                guard !usableChinese.isEmpty || !usableEnglish.isEmpty else {
                    throw LLMClientError.emptyResponse
                }
                guard isActive(job.id, generation: generation) else { return }
                var sanitized = final
                sanitized.chinese = usableChinese
                sanitized.english = usableEnglish
                applyFinal(sanitized, to: job.id)
                if let key = cacheKey {
                    answerCache.set(key, value: CachedAnswer(
                        chinese: usableChinese,
                        english: usableEnglish,
                        mode: sanitized.mode,
                        sourceTitles: sanitized.sourceTitles
                    ))
                }
                return
            } catch {
                guard isActive(job.id, generation: generation) else { return }
                let llmError = (error as? LLMClientError) ?? LLMClientError.mapTransportError(error)
                if Task.isCancelled || llmError == .cancelled {
                    markCancelled(job.id)
                    return
                }
                if llmError.isRetryable && attempt == 0 {
                    // 重试过程不显示“失败/重试”提示，也不展示半成品；清空后重试同一答案 id。
                    clearBody(job.id)
                    attempt += 1
                    let jitter = retryDelay > 0 ? Double.random(in: 0...(retryDelay * 0.2)) : 0
                    await sleep(retryDelay + jitter)
                    guard isActive(job.id, generation: generation) else { return }
                    if Task.isCancelled {
                        markCancelled(job.id)
                        return
                    }
                    continue
                }
                if llmError.isConfigurationPause {
                    pausedErrorMessage = llmError.userMessage
                    let dropped = queue.removePendingStatements()
                    for droppedJob in dropped {
                        markCancelled(droppedJob.id)
                    }
                }
                markFailed(job.id, message: llmError.userMessage)
                return
            }
        }
    }

    // MARK: - Answer mutations（只改 answers 中同 id 的项，不触碰 captions）

    private func answerIndex(for id: UUID) -> Int? {
        answers.firstIndex(where: { $0.id == id })
    }

    private func setStreaming(_ id: UUID) {
        guard let index = answerIndex(for: id) else { return }
        answers[index].status = .streaming
        answers[index].errorMessage = nil
        answers[index].completedAt = nil
    }

    private func clearBody(_ id: UUID) {
        guard let index = answerIndex(for: id) else { return }
        answers[index].chinese = ""
        answers[index].english = ""
        answers[index].mode = nil
        answers[index].sourceTitles = []
        answers[index].errorMessage = nil
    }

    private func applyPartial(_ parsed: ParsedAnswer, to id: UUID) {
        guard let index = answerIndex(for: id) else { return }
        answers[index].chinese = parsed.chinese
        answers[index].english = parsed.english
        if let mode = parsed.mode {
            answers[index].mode = mode
        }
    }

    private func applyFinal(_ parsed: ParsedAnswer, to id: UUID, forceReplace: Bool = false) {
        guard let index = answerIndex(for: id) else { return }
        answers[index].chinese = AnswerPresentation.usableBody(parsed.chinese)
        answers[index].english = AnswerPresentation.usableBody(parsed.english)
        answers[index].mode = parsed.mode
        answers[index].sourceTitles = parsed.sourceTitles
        answers[index].status = .completed
        answers[index].errorMessage = nil
        answers[index].completedAt = Date()

        let newAnswer = answers[index]
        let shouldReplace: Bool
        if forceReplace {
            shouldReplace = true
        } else if let current = currentFinalAnswer {
            shouldReplace = RuntimeTextSimilarity.isSignificantlyDifferent(
                currentEnglish: current.english,
                currentChinese: current.chinese,
                newEnglish: newAnswer.english,
                newChinese: newAnswer.chinese
            )
        } else {
            shouldReplace = true
        }
        if shouldReplace {
            displayedAnswerID = id
        }
        finishMetric(for: id, sourceMode: parsed.mode?.rawValue, failed: false, cancelled: false)
        onAnswerCompleted?(newAnswer)
    }

    private func markFailed(_ id: UUID, message: String) {
        guard let index = answerIndex(for: id) else { return }
        answers[index].chinese = ""
        answers[index].english = ""
        answers[index].mode = nil
        answers[index].sourceTitles = []
        answers[index].status = .failed
        answers[index].errorMessage = message
        answers[index].completedAt = Date()

        // failed 不得替换已展示的 completed 最终答案；无 completed 时作为兜底错误行。
        if displayedAnswerID == nil {
            displayedAnswerID = id
        } else if let displayedID = displayedAnswerID,
                  let displayedIndex = answerIndex(for: displayedID),
                  answers[displayedIndex].status != .completed {
            displayedAnswerID = id
        }
        finishMetric(for: id, sourceMode: nil, failed: true, cancelled: false)
    }

    private func markCancelled(_ id: UUID) {
        guard let index = answerIndex(for: id) else { return }
        answers[index].status = .cancelled
        answers[index].errorMessage = nil
        answers[index].completedAt = Date()
        finishMetric(for: id, sourceMode: nil, failed: false, cancelled: true)
    }

    private func finishMetric(for id: UUID, sourceMode: String?, failed: Bool, cancelled: Bool) {
        guard recordedMetricIDs.insert(id).inserted else { return }
        let context = metricContexts.removeValue(forKey: id)
        let finishedAt = now()
        let startedAt = context?.startedAt ?? finishedAt
        let record = AnswerMetricRecord(
            timestamp: finishedAt,
            retrievalHit: context?.retrievalHit ?? false,
            retrievalCandidateCount: context?.retrievalCandidateCount ?? 0,
            retrievalDuration: context?.retrievalDuration ?? 0,
            sourceMode: sourceMode,
            firstTokenLatency: context?.firstTokenLatency,
            totalDuration: max(0, finishedAt.timeIntervalSince(startedAt)),
            promptTokens: context?.usage?.promptTokens,
            completionTokens: context?.usage?.completionTokens,
            promptCacheHitTokens: context?.usage?.promptCacheHitTokens,
            answerCacheHit: context?.answerCacheHit ?? false,
            failed: failed,
            cancelled: cancelled
        )
        onAnswerMetric?(record)
    }
}
