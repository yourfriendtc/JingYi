import XCTest
@testable import JingYi

private final class FakeTranslationEngine: SpeechTranslationEngine {
    let events: AsyncStream<TranslationEngineEvent>
    private let continuation: AsyncStream<TranslationEngineEvent>.Continuation

    private(set) var connectCount = 0
    private(set) var disconnectCount = 0
    private(set) var finishCount = 0
    private(set) var pushedChunks: [AudioChunk] = []
    var connectError: Error?

    init() {
        let (stream, cont) = AsyncStream<TranslationEngineEvent>.makeStream()
        self.events = stream
        self.continuation = cont
    }

    func connect() async throws {
        connectCount += 1
        if let connectError {
            throw connectError
        }
    }

    func push(_ chunk: AudioChunk) async {
        pushedChunks.append(chunk)
    }

    func finish() async {
        finishCount += 1
    }

    func disconnect() async {
        disconnectCount += 1
        continuation.yield(.state(.idle))
    }

    func send(_ event: TranslationEngineEvent) {
        continuation.yield(event)
    }

    func finishStream() {
        continuation.finish()
    }
}

@MainActor
final class AutoSessionCoordinatorTests: XCTestCase {

    private func makeCoordinator(
        engine: FakeTranslationEngine = FakeTranslationEngine(),
        client: FakeLLMClient,
        scheduler: ManualSessionScheduler? = nil,
        policy: AutoAnswerPolicy = AutoAnswerPolicy(),
        candidatesProvider: @escaping @MainActor (AnswerJob) -> [KnowledgeHit] = { _ in [] },
        isDemo: Bool = false,
        interviewMode: Bool = false
    ) -> AutoSessionCoordinator {
        AutoSessionCoordinator(
            engine: engine,
            llmClient: client,
            policy: policy,
            scheduler: scheduler ?? ManualSessionScheduler(),
            candidatesProvider: candidatesProvider,
            retryDelay: 0,
            retrySleep: { _ in },
            isDemo: isDemo,
            interviewMode: interviewMode
        )
    }

    private func generalScript(zh: String, en: String) -> [FakeLLMStep] {
        [.delta("<use>general</use><sources>none</sources><zh>\(zh)</zh><en>\(en)</en>")]
    }

    // MARK: - Ported M2 stage model tests

    func testStartSubscribesToEventsAndStopDisconnects() async {
        let engine = FakeTranslationEngine()
        let coordinator = makeCoordinator(engine: engine, client: FakeLLMClient(), isDemo: true)

        await coordinator.start()
        XCTAssertEqual(engine.connectCount, 1)
        XCTAssertTrue(coordinator.isDemo)
        XCTAssertEqual(coordinator.connectionState, .connecting)

        let id = UUID()
        engine.send(.caption(CaptionSnapshot(id: id, english: "Hello", chinese: "", isFinal: false)))
        await waitUntilCondition { coordinator.captions.count == 1 }
        XCTAssertEqual(coordinator.captions[0].english, "Hello")

        await coordinator.stop()
        XCTAssertEqual(engine.disconnectCount, 1)
        engine.finishStream()
    }

    func testCaptionUpsertAndFinalImmutability() {
        let coordinator = makeCoordinator(client: FakeLLMClient())
        let id = UUID()

        coordinator.handle(.caption(CaptionSnapshot(id: id, english: "Hello", chinese: "", isFinal: false)))
        coordinator.handle(.caption(CaptionSnapshot(id: id, english: "Hello world", chinese: "你好", isFinal: false)))
        XCTAssertEqual(coordinator.captions.count, 1)
        XCTAssertEqual(coordinator.captions[0].english, "Hello world")
        XCTAssertEqual(coordinator.captions[0].chinese, "你好")
        XCTAssertFalse(coordinator.captions[0].isFinal)

        coordinator.handle(.caption(CaptionSnapshot(id: id, english: "Hello world.", chinese: "你好。", isFinal: true)))
        XCTAssertTrue(coordinator.captions[0].isFinal)
        XCTAssertEqual(coordinator.captions[0].english, "Hello world.")
        XCTAssertEqual(coordinator.captions[0].chinese, "你好。")

        // final 后同一 id 的更新必须忽略
        coordinator.handle(.caption(CaptionSnapshot(id: id, english: "Late overwrite", chinese: "迟到的修改", isFinal: false)))
        XCTAssertEqual(coordinator.captions[0].english, "Hello world.")
        XCTAssertEqual(coordinator.captions[0].chinese, "你好。")
        XCTAssertTrue(coordinator.captions[0].isFinal)
    }

    func testVisibleCaptionsAreLastThree() {
        let coordinator = makeCoordinator(client: FakeLLMClient())
        for index in 0..<4 {
            let id = UUID()
            coordinator.handle(.caption(CaptionSnapshot(id: id, english: "Sentence \(index)", chinese: "句子 \(index)", isFinal: true)))
        }
        XCTAssertEqual(coordinator.captions.count, 4)
        XCTAssertEqual(coordinator.visibleCaptions.map(\.english), ["Sentence 1", "Sentence 2", "Sentence 3"])
    }

    func testStoredCaptionsAreBounded() {
        let coordinator = makeCoordinator(client: FakeLLMClient())
        for index in 0..<55 {
            coordinator.handle(.caption(CaptionSnapshot(id: UUID(), english: "Sentence \(index)", chinese: "句子", isFinal: true)))
        }
        XCTAssertEqual(coordinator.captions.count, 50)
        XCTAssertEqual(coordinator.visibleCaptions.map(\.english), ["Sentence 52", "Sentence 53", "Sentence 54"])
    }

    func testRuntimeNoticeMapping() {
        let coordinator = makeCoordinator(client: FakeLLMClient())
        XCTAssertNil(coordinator.runtimeNotice)

        coordinator.handle(.state(.connecting))
        XCTAssertEqual(coordinator.runtimeNotice, "正在连接…")

        coordinator.handle(.state(.listening))
        XCTAssertEqual(coordinator.runtimeNotice, "正在聆听…")

        coordinator.handle(.state(.reconnecting(attempt: 2)))
        XCTAssertEqual(coordinator.runtimeNotice, "正在恢复字幕连接…")

        coordinator.handle(.state(.failed("讯飞鉴权失败，请重新设置")))
        XCTAssertEqual(coordinator.runtimeNotice, "讯飞鉴权失败，请重新设置")

        coordinator.handle(.state(.listening))
        coordinator.handle(.caption(CaptionSnapshot(id: UUID(), english: "Hi", chinese: "你好", isFinal: true)))
        XCTAssertNil(coordinator.runtimeNotice, "正常聆听且有字幕时保持安静")
    }

    func testDiagnosticEventsAreNotShown() {
        let coordinator = makeCoordinator(client: FakeLLMClient())
        coordinator.handle(.diagnostic("debug only"))
        XCTAssertTrue(coordinator.captions.isEmpty)
        XCTAssertNil(coordinator.runtimeNotice)
    }

    func testStartFailureSetsFailedNotice() async {
        let engine = FakeTranslationEngine()
        engine.connectError = AudioCaptureError.engineStartFailed
        let coordinator = makeCoordinator(engine: engine, client: FakeLLMClient())

        await coordinator.start()
        XCTAssertEqual(coordinator.connectionState, .failed("字幕连接失败"))
        XCTAssertEqual(coordinator.runtimeNotice, "字幕连接失败")
    }

    // MARK: - M3: aggregator wiring / pipeline integration

    func testQuestionFinalSynchronouslyCreatesQueuedJobWithoutAwaitingAI() async {
        let client = FakeLLMClient(scripts: [generalScript(zh: "回答", en: "Answer")])
        let coordinator = makeCoordinator(client: client)
        let id = UUID()

        // 同步调用（无 await）：字幕与 queued 回答立即出现，AI 尚未发起请求。
        coordinator.handle(.caption(CaptionSnapshot(
            id: id,
            english: "Why does sleep matter for memory?",
            chinese: "为什么睡眠对记忆很重要？",
            isFinal: true
        )))

        XCTAssertEqual(coordinator.captions.count, 1)
        XCTAssertTrue(coordinator.captions[0].isFinal)
        XCTAssertEqual(coordinator.visibleCaptions.count, 1)
        XCTAssertEqual(coordinator.answers.count, 1)
        XCTAssertEqual(coordinator.answers[0].status, .queued)
        XCTAssertEqual(coordinator.answers[0].kind, .question)
        XCTAssertEqual(client.requestCount, 0, "字幕事件处理不得等待或立即发起 AI 请求")

        await waitUntilCondition { coordinator.answers.first?.status == .completed }
        XCTAssertEqual(client.requestCount, 1)
        XCTAssertEqual(coordinator.visibleAnswers.count, 1)
        XCTAssertEqual(coordinator.answers[0].mode, .general)
        XCTAssertFalse(coordinator.answers[0].chinese.isEmpty)
        XCTAssertFalse(coordinator.answers[0].chinese.contains("<"))
    }

    func testStatementFinalWaitsForFlushDelayThenCreatesStatementJob() async {
        let scheduler = ManualSessionScheduler()
        let client = FakeLLMClient(scripts: [generalScript(zh: "解释", en: "Explanation")])
        let coordinator = makeCoordinator(client: client, scheduler: scheduler)

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "Photosynthesis converts light energy into chemical energy.",
            chinese: "光合作用把光能转化为化学能。",
            isFinal: true
        )))

        XCTAssertTrue(coordinator.answers.isEmpty)
        XCTAssertEqual(scheduler.scheduledDelays.first ?? -1, 2.2, accuracy: 0.0001)

        scheduler.advance(by: 2.1)
        XCTAssertTrue(coordinator.answers.isEmpty)

        scheduler.advance(by: 0.2)
        XCTAssertEqual(coordinator.answers.count, 1)
        XCTAssertEqual(coordinator.answers[0].kind, .statement)

        await waitUntilCondition { coordinator.answers.first?.status == .completed }
        XCTAssertEqual(client.requestCount, 1)
        XCTAssertTrue(client.requests[0][1].content.contains("TASK: STATEMENT"))
        XCTAssertTrue(client.requests[0][1].content.contains("Photosynthesis converts light energy into chemical energy."))
    }

    func testStatementForcedFlushAtMaxChars() async {
        let scheduler = ManualSessionScheduler()
        let policy = AutoAnswerPolicy(statementFlushDelay: 2.2, maxParagraphDuration: 25, maxParagraphChars: 20, contextCount: 4)
        let client = FakeLLMClient(scripts: [generalScript(zh: "解释", en: "Explanation")])
        let coordinator = makeCoordinator(client: client, scheduler: scheduler, policy: policy)

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "Photosynthesis converts light energy into chemical energy.",
            chinese: "光合作用把光能转化为化学能。",
            isFinal: true
        )))

        XCTAssertEqual(coordinator.answers.count, 1, "超过 maxParagraphChars 立即成段")
        XCTAssertEqual(coordinator.answers[0].kind, .statement)
        await waitUntilCondition { coordinator.answers.first?.status == .completed }
    }

    func testStatementForcedFlushAtMaxDuration() async {
        let scheduler = ManualSessionScheduler()
        let policy = AutoAnswerPolicy(statementFlushDelay: 2.2, maxParagraphDuration: 1.0, maxParagraphChars: 900, contextCount: 4)
        let client = FakeLLMClient(scripts: [generalScript(zh: "解释", en: "Explanation")])
        let coordinator = makeCoordinator(client: client, scheduler: scheduler, policy: policy)

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "Sleep supports memory consolidation.",
            chinese: "睡眠帮助巩固记忆。",
            isFinal: true
        )))
        XCTAssertEqual(scheduler.scheduledDelays.first ?? -1, 1.0, accuracy: 0.0001, "计时不超过 maxParagraphDuration")
        XCTAssertTrue(coordinator.answers.isEmpty)

        scheduler.advance(by: 1.0)
        XCTAssertEqual(coordinator.answers.count, 1)
        await waitUntilCondition { coordinator.answers.first?.status == .completed }
    }

    func testDuplicateFinalCaptionIsIngestedOnlyOnce() async {
        let scheduler = ManualSessionScheduler()
        let client = FakeLLMClient(scripts: [generalScript(zh: "回答", en: "Answer")])
        let coordinator = makeCoordinator(client: client, scheduler: scheduler)
        let id = UUID()
        let snapshot = CaptionSnapshot(
            id: id,
            english: "Why does sleep matter for memory?",
            chinese: "为什么睡眠对记忆很重要？",
            isFinal: true
        )

        coordinator.handle(.caption(snapshot))
        coordinator.handle(.caption(snapshot))

        XCTAssertEqual(coordinator.captions.count, 1)
        XCTAssertEqual(coordinator.answers.count, 1)
        await waitUntilCondition { coordinator.answers.first?.status == .completed }
        XCTAssertEqual(client.requestCount, 1)

        scheduler.advance(by: 5)
        XCTAssertEqual(coordinator.answers.count, 1)
        XCTAssertEqual(client.requestCount, 1)
    }

    func testQuestionContextIncludesPendingStatementsAndClearsPending() async {
        let scheduler = ManualSessionScheduler()
        let client = FakeLLMClient(scripts: [generalScript(zh: "回答", en: "Answer")])
        let coordinator = makeCoordinator(client: client, scheduler: scheduler)

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "Sleep supports memory consolidation.",
            chinese: "睡眠帮助巩固记忆。",
            isFinal: true
        )))
        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "Why does sleep matter for memory?",
            chinese: "为什么睡眠对记忆很重要？",
            isFinal: true
        )))

        XCTAssertEqual(coordinator.answers.count, 1)
        XCTAssertEqual(coordinator.answers[0].kind, .question)
        await waitUntilCondition { coordinator.answers.first?.status == .completed }

        let userMessage = client.requests[0][1].content
        XCTAssertTrue(userMessage.contains("TASK: QUESTION"))
        XCTAssertTrue(userMessage.contains("Sleep supports memory consolidation."))
        XCTAssertTrue(userMessage.contains("睡眠帮助巩固记忆。"))
        XCTAssertTrue(userMessage.contains("LIVE CONTEXT"))

        scheduler.advance(by: 5)
        XCTAssertEqual(coordinator.answers.count, 1, "pending 陈述已进入问句上下文，不再单独回答")
        XCTAssertEqual(client.requestCount, 1)
    }

    func testSuspendForBackgroundCancelsStreamingAndPendingAndResumeDoesNotReplay() async {
        let engine = FakeTranslationEngine()
        let scheduler = ManualSessionScheduler()
        let gate = AsyncGate()
        let client = FakeLLMClient(scripts: [
            [.delta("<use>general</use><sources>none</sources><zh>流式正文</zh>"), .wait(gate)],
            generalScript(zh: "新字幕回答", en: "New answer")
        ])
        let coordinator = makeCoordinator(engine: engine, client: client, scheduler: scheduler)

        await coordinator.start()
        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "Why does sleep matter for memory?",
            chinese: "为什么睡眠对记忆很重要？",
            isFinal: true
        )))
        await waitUntilCondition {
            coordinator.answers.first?.chinese == "流式正文" && coordinator.answers.first?.status == .streaming
        }

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "Pending statement.",
            chinese: "待处理陈述。",
            isFinal: true
        )))
        XCTAssertEqual(coordinator.answers.count, 1, "陈述仍在 2.2s pending 中")

        await coordinator.suspendForBackground()

        XCTAssertTrue(coordinator.isSuspended)
        XCTAssertEqual(engine.finishCount, 1)
        let cancelled = coordinator.answers[0]
        XCTAssertEqual(cancelled.status, .cancelled)
        XCTAssertEqual(cancelled.chinese, "流式正文", "切后台保留字段但 UI 不显示未完成回答")
        XCTAssertNil(AnswerPresentation.pausedSuffix(for: cancelled))
        XCTAssertFalse(AnswerPresentation.isVisible(cancelled))
        XCTAssertTrue(coordinator.visibleAnswers.isEmpty)

        scheduler.advance(by: 5)
        XCTAssertEqual(coordinator.answers.count, 1, "切后台丢弃 pending 陈述，不补发回答")

        await coordinator.resumeIfNeeded()
        XCTAssertFalse(coordinator.isSuspended)
        XCTAssertEqual(engine.connectCount, 2)
        XCTAssertEqual(coordinator.connectionState, .connecting)

        gate.open()
        try? await Task.sleep(nanoseconds: 5_000_000)
        XCTAssertEqual(client.requestCount, 1, "回前台不重放旧任务")
        XCTAssertEqual(coordinator.answers[0].status, .cancelled)
        XCTAssertEqual(coordinator.answers[0].chinese, "流式正文")

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "Why does sleep matter for memory?",
            chinese: "为什么睡眠对记忆很重要？",
            isFinal: true
        )))
        await waitUntilCondition {
            coordinator.answers.count == 2 && coordinator.answers[1].status == .completed
        }
        XCTAssertEqual(client.requestCount, 2)
        XCTAssertEqual(coordinator.answers[1].chinese, "新字幕回答")
        XCTAssertEqual(coordinator.visibleAnswers.map(\.id), [coordinator.answers[1].id])
    }

    func testAIFailureDoesNotBlockCaptionUpdates() async {
        let scheduler = ManualSessionScheduler()
        let client = FakeLLMClient(scripts: [[.fail(.authentication)]])
        let coordinator = makeCoordinator(client: client, scheduler: scheduler)

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "Why does sleep matter for memory?",
            chinese: "为什么睡眠对记忆很重要？",
            isFinal: true
        )))
        await waitUntilCondition { coordinator.answers.first?.status == .failed }
        XCTAssertEqual(coordinator.answers[0].errorMessage, "AI 服务鉴权失败，请检查设置")

        // AI 失败后字幕照常更新
        let secondID = UUID()
        coordinator.handle(.caption(CaptionSnapshot(id: secondID, english: "Sleep supports memory consolidation.", chinese: "", isFinal: false)))
        XCTAssertEqual(coordinator.captions.count, 2)
        XCTAssertEqual(coordinator.visibleCaptions.count, 2)
        coordinator.handle(.caption(CaptionSnapshot(id: secondID, english: "Sleep supports memory consolidation.", chinese: "睡眠帮助巩固记忆。", isFinal: true)))
        XCTAssertTrue(coordinator.captions[1].isFinal)
        XCTAssertEqual(coordinator.captions[1].chinese, "睡眠帮助巩固记忆。")

        // 暂停态：后续陈述任务快速失败，不再发请求
        scheduler.advance(by: 2.2)
        XCTAssertEqual(coordinator.answers.count, 2)
        await waitUntilCondition { coordinator.answers[1].status == .failed }
        XCTAssertEqual(coordinator.answers[1].errorMessage, "AI 服务鉴权失败，请检查设置")
        XCTAssertEqual(client.requestCount, 1)
        XCTAssertEqual(coordinator.captions.count, 2, "字幕不受 AI 失败影响")
    }

    #if DEBUG
    func testMockDemoChainWithMockEngineAndMockLLMClient() async {
        let engine = MockTranslationEngine(stepDelay: 0, simulateReconnect: false, sleep: { _ in })
        let client = MockLLMClient(chunkSize: 5, chunkDelay: 0, sleep: { _ in })
        let scheduler = ManualSessionScheduler()
        let coordinator = AutoSessionCoordinator(
            engine: engine,
            llmClient: client,
            scheduler: scheduler,
            retryDelay: 0,
            retrySleep: { _ in },
            isDemo: true
        )

        await coordinator.start()

        // 1. Mock 引擎产出 1 条问句 + 2 条陈述（各含中文）
        await waitUntilCondition { coordinator.captions.filter(\.isFinal).count == 3 }
        XCTAssertEqual(coordinator.visibleCaptions.count, 3)
        XCTAssertTrue(coordinator.visibleCaptions.map(\.english).contains("Why does sleep matter for memory?"))

        // 2. 问句 final 立即生成回答并流式完成
        await waitUntilCondition {
            coordinator.answers.count == 1 && coordinator.answers[0].status == .completed
        }
        let questionAnswer = coordinator.answers[0]
        XCTAssertEqual(questionAnswer.kind, .question)
        XCTAssertEqual(questionAnswer.mode, .general)
        XCTAssertFalse(questionAnswer.chinese.isEmpty)
        XCTAssertFalse(questionAnswer.english.isEmpty)
        XCTAssertFalse(questionAnswer.chinese.contains("<use>"))
        XCTAssertFalse(questionAnswer.english.contains("</en>"))
        XCTAssertEqual(
            AnswerPresentation.sourceLabel(mode: questionAnswer.mode, sourceTitles: questionAnswer.sourceTitles),
            "AI 综合回答"
        )

        // 3. 2.2s 停顿后两条陈述聚合成一条 statement 回答
        scheduler.advance(by: 2.2)
        await waitUntilCondition {
            coordinator.answers.count == 2 && coordinator.answers[1].status == .completed
        }
        let statementAnswer = coordinator.answers[1]
        XCTAssertEqual(statementAnswer.kind, .statement)
        XCTAssertEqual(statementAnswer.mode, .general)
        XCTAssertFalse(statementAnswer.chinese.isEmpty)
        XCTAssertFalse(statementAnswer.english.isEmpty)
        XCTAssertEqual(coordinator.visibleAnswers.count, 1)
        XCTAssertEqual(coordinator.visibleAnswers.first?.id, statementAnswer.id)
        XCTAssertEqual(client.requests.count, 2)

        await coordinator.stop()
    }
    #endif

    // MARK: - M5 audio notice / audio change reconnect

    func testAudioNoticeOverridesRuntimeNoticeUntilCleared() async {
        let engine = FakeTranslationEngine()
        let coordinator = makeCoordinator(engine: engine, client: FakeLLMClient())
        await coordinator.start()
        XCTAssertEqual(coordinator.runtimeNotice, "正在连接…")

        coordinator.setAudioNotice("音频中断，正在恢复…")
        XCTAssertEqual(coordinator.runtimeNotice, "音频中断，正在恢复…")

        coordinator.setAudioNotice(nil)
        XCTAssertEqual(coordinator.runtimeNotice, "正在连接…")
        await coordinator.stop()
    }

    func testReconnectEngineForAudioChangeFinishesAndConnectsWithoutClearingCaptions() async {
        let engine = FakeTranslationEngine()
        let coordinator = makeCoordinator(engine: engine, client: FakeLLMClient())
        await coordinator.start()
        engine.send(.caption(CaptionSnapshot(id: UUID(), english: "Hi", chinese: "你好", isFinal: false)))
        await waitUntilCondition { coordinator.captions.count == 1 }

        await coordinator.reconnectEngineForAudioChange()
        XCTAssertEqual(engine.finishCount, 1)
        XCTAssertEqual(engine.connectCount, 2)
        XCTAssertEqual(coordinator.captions.count, 1)
        XCTAssertEqual(coordinator.captions.first?.english, "Hi")
        await coordinator.stop()
    }

    // MARK: - Runtime answer echo / duplicate question suppression

    func testAnswerEchoIsIgnoredAndDoesNotReplaceAnswerOrShowCaption() async {
        let scheduler = ManualSessionScheduler()
        let client = FakeLLMClient(scripts: [
            generalScript(
                zh: "有丝分裂产生两个体细胞，减数分裂产生四个生殖细胞。",
                en: "Mitosis produces two body cells and meiosis produces four gametes."
            )
        ])
        let coordinator = makeCoordinator(client: client, scheduler: scheduler)

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "What is mitosis?",
            chinese: "什么是有丝分裂？",
            isFinal: true
        )))
        await waitUntilCondition { coordinator.answers.first?.status == .completed }
        XCTAssertEqual(coordinator.captions.count, 1)
        XCTAssertEqual(coordinator.answers.count, 1)
        XCTAssertEqual(client.requestCount, 1)
        let currentAnswerID = coordinator.visibleAnswers.first?.id
        XCTAssertEqual(currentAnswerID, coordinator.answers[0].id)

        // 复述答案：规范化后与答案英文完全一致。
        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "mitosis produces two body cells and meiosis produces four gametes",
            chinese: "有丝分裂产生两个体细胞，减数分裂产生四个生殖细胞。",
            isFinal: true
        )))
        XCTAssertEqual(coordinator.captions.count, 1, "回声句不作为新字幕显示")
        XCTAssertEqual(coordinator.answers.count, 1, "回声不生成新 AnswerJob")
        XCTAssertEqual(client.requestCount, 1, "回声不调用 LLM")
        XCTAssertEqual(coordinator.visibleAnswers.map(\.id), [coordinator.answers[0].id])
        XCTAssertEqual(coordinator.answerReadProgress?.answerID, currentAnswerID)
        XCTAssertEqual(coordinator.answerReadProgress?.echo.progress ?? 0, 1.0, accuracy: 0.0001)

        // 同一 id 的 partial 先显示、随后变成回声时移除，避免误显。
        let echoID = UUID()
        coordinator.handle(.caption(CaptionSnapshot(
            id: echoID,
            english: "Some unrelated partial sentence",
            chinese: "无关半句",
            isFinal: false
        )))
        XCTAssertEqual(coordinator.captions.count, 2)
        coordinator.handle(.caption(CaptionSnapshot(
            id: echoID,
            english: "Mitosis produces two body cells.",
            chinese: "有丝分裂产生两个体细胞。",
            isFinal: false
        )))
        XCTAssertEqual(coordinator.captions.count, 1, "回声 partial 被移除")
        XCTAssertEqual(coordinator.answers.count, 1)
        XCTAssertEqual(client.requestCount, 1)
        XCTAssertEqual(coordinator.answerReadProgress?.answerID, currentAnswerID)
    }

    func testAnswerEchoProgressAdvancesAndClearsOnNewAnswer() async {
        let scheduler = ManualSessionScheduler()
        let client = FakeLLMClient(scripts: [
            generalScript(
                zh: "有丝分裂产生两个遗传信息相同的体细胞，减数分裂产生四个染色体数目减半的生殖细胞。",
                en: "Mitosis produces two genetically identical body cells while meiosis produces four gametes with half the chromosome number."
            ),
            generalScript(zh: "细胞通过替换受损碱基修复 DNA。", en: "Cells repair DNA by replacing damaged bases.")
        ])
        let coordinator = makeCoordinator(client: client, scheduler: scheduler)

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "What is mitosis?",
            chinese: "什么是有丝分裂？",
            isFinal: true
        )))
        await waitUntilCondition { coordinator.answers.first?.status == .completed }
        let firstID = coordinator.answers[0].id
        XCTAssertNil(coordinator.answerReadProgress)

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "Mitosis produces two genetically identical body cells.",
            chinese: "有丝分裂产生两个遗传信息相同的体细胞。",
            isFinal: true
        )))
        let firstProgress = coordinator.answerReadProgress?.echo.progress ?? 0
        XCTAssertEqual(coordinator.answerReadProgress?.answerID, firstID)
        XCTAssertGreaterThan(firstProgress, 0)
        XCTAssertLessThan(firstProgress, 1)
        XCTAssertEqual(coordinator.captions.count, 1, "回声句不作为字幕显示")
        XCTAssertEqual(coordinator.answers.count, 1, "回声不生成 AnswerJob")
        XCTAssertEqual(client.requestCount, 1, "回声不调用 LLM")

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "Mitosis produces two genetically identical body cells while meiosis produces four gametes with half the chromosome number.",
            chinese: "有丝分裂产生两个遗传信息相同的体细胞，减数分裂产生四个染色体数目减半的生殖细胞。",
            isFinal: true
        )))
        XCTAssertEqual(coordinator.answerReadProgress?.echo.progress ?? 0, 1.0, accuracy: 0.0001)
        XCTAssertEqual(coordinator.captions.count, 1)
        XCTAssertEqual(coordinator.answers.count, 1)
        XCTAssertEqual(client.requestCount, 1)

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "How do cells repair DNA damage?",
            chinese: "细胞如何修复 DNA 损伤？",
            isFinal: true
        )))
        await waitUntilCondition {
            coordinator.answers.count == 2 && coordinator.answers[1].status == .completed
        }
        XCTAssertEqual(coordinator.visibleAnswers.map(\.id), [coordinator.answers[1].id])
        XCTAssertNil(coordinator.answerReadProgress, "新答案替换后清空旧朗读进度")
        XCTAssertEqual(client.requestCount, 2)
    }

    func testDuplicateQuestionWithinWindowDoesNotRegenerateAnswer() async {
        let scheduler = ManualSessionScheduler()
        let client = FakeLLMClient(scripts: [
            generalScript(zh: "睡眠帮助大脑巩固记忆。", en: "Sleep helps the brain consolidate memories."),
            generalScript(zh: "细胞通过替换受损碱基修复 DNA。", en: "Cells repair DNA by replacing damaged bases.")
        ])
        let coordinator = makeCoordinator(client: client, scheduler: scheduler)

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "Why does sleep matter for memory?",
            chinese: "为什么睡眠对记忆很重要？",
            isFinal: true
        )))
        await waitUntilCondition { coordinator.answers.first?.status == .completed }
        XCTAssertEqual(coordinator.answers.count, 1)
        XCTAssertEqual(client.requestCount, 1)
        let firstAnswerID = coordinator.answers[0].id
        XCTAssertEqual(coordinator.visibleAnswers.map(\.id), [firstAnswerID])

        // 60 秒内相同/高相似问句：不重复生成回答，当前最终答案保留。
        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "why does sleep matter for memory",
            chinese: "为什么睡眠对记忆很重要？",
            isFinal: true
        )))
        XCTAssertEqual(coordinator.captions.count, 2, "重复问句字幕仍正常显示")
        XCTAssertEqual(coordinator.answers.count, 1, "重复问句不新增 AnswerJob")
        XCTAssertEqual(client.requestCount, 1, "重复问句不调用 LLM")
        XCTAssertEqual(coordinator.visibleAnswers.map(\.id), [firstAnswerID])

        // 超过 60 秒窗口后，同一问句可再次回答。
        scheduler.advance(by: 61)
        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "Why does sleep matter for memory?",
            chinese: "为什么睡眠对记忆很重要？",
            isFinal: true
        )))
        await waitUntilCondition {
            coordinator.answers.count == 2 && coordinator.answers[1].status == .completed
        }
        XCTAssertEqual(client.requestCount, 2)
        XCTAssertEqual(coordinator.visibleAnswers.map(\.id), [coordinator.answers[1].id])
    }

    func testNewQuestionStillGeneratesNewAnswer() async {
        let scheduler = ManualSessionScheduler()
        let client = FakeLLMClient(scripts: [
            generalScript(zh: "睡眠帮助大脑巩固记忆。", en: "Sleep helps the brain consolidate memories."),
            generalScript(zh: "细胞通过替换受损碱基修复 DNA。", en: "Cells repair DNA by replacing damaged bases.")
        ])
        let coordinator = makeCoordinator(client: client, scheduler: scheduler)

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "Why does sleep matter for memory?",
            chinese: "为什么睡眠对记忆很重要？",
            isFinal: true
        )))
        await waitUntilCondition { coordinator.answers.first?.status == .completed }

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "How do cells repair DNA damage?",
            chinese: "细胞如何修复 DNA 损伤？",
            isFinal: true
        )))
        await waitUntilCondition {
            coordinator.answers.count == 2 && coordinator.answers[1].status == .completed
        }
        XCTAssertEqual(client.requestCount, 2)
        XCTAssertEqual(coordinator.visibleAnswers.map(\.id), [coordinator.answers[1].id])
        XCTAssertEqual(coordinator.visibleAnswers.first?.english, "Cells repair DNA by replacing damaged bases.")
    }

    func testFailedAnswerDoesNotReplaceCurrentFinalAnswer() async {
        let scheduler = ManualSessionScheduler()
        let client = FakeLLMClient(scripts: [
            generalScript(zh: "睡眠帮助大脑巩固记忆。", en: "Sleep helps the brain consolidate memories."),
            [.fail(.authentication)]
        ])
        let coordinator = makeCoordinator(client: client, scheduler: scheduler)

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "Why does sleep matter for memory?",
            chinese: "为什么睡眠对记忆很重要？",
            isFinal: true
        )))
        await waitUntilCondition { coordinator.answers.first?.status == .completed }
        let firstAnswerID = coordinator.answers[0].id

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "How do cells repair DNA damage?",
            chinese: "细胞如何修复 DNA 损伤？",
            isFinal: true
        )))
        await waitUntilCondition {
            coordinator.answers.count == 2 && coordinator.answers[1].status == .failed
        }
        XCTAssertEqual(coordinator.visibleAnswers.map(\.id), [firstAnswerID], "failed 不得替换当前最终答案")
    }

    func testCancelledAnswerDoesNotReplaceCurrentFinalAnswer() async {
        let engine = FakeTranslationEngine()
        let scheduler = ManualSessionScheduler()
        let gate = AsyncGate()
        let client = FakeLLMClient(scripts: [
            generalScript(zh: "睡眠帮助大脑巩固记忆。", en: "Sleep helps the brain consolidate memories."),
            [.delta("<use>general</use><sources>none</sources><zh>新半成品</zh>"), .wait(gate)]
        ])
        let coordinator = makeCoordinator(engine: engine, client: client, scheduler: scheduler)
        await coordinator.start()

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "Why does sleep matter for memory?",
            chinese: "为什么睡眠对记忆很重要？",
            isFinal: true
        )))
        await waitUntilCondition { coordinator.answers.first?.status == .completed }
        let firstAnswerID = coordinator.answers[0].id

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "How do cells repair DNA damage?",
            chinese: "细胞如何修复 DNA 损伤？",
            isFinal: true
        )))
        await waitUntilCondition {
            coordinator.answers.count == 2 &&
            coordinator.answers[1].status == .streaming &&
            coordinator.answers[1].chinese == "新半成品"
        }
        XCTAssertEqual(coordinator.visibleAnswers.map(\.id), [firstAnswerID])

        await coordinator.suspendForBackground()
        XCTAssertEqual(coordinator.answers[1].status, .cancelled)
        XCTAssertEqual(coordinator.visibleAnswers.map(\.id), [firstAnswerID], "cancelled 不得替换当前最终答案")
        gate.open()
        await coordinator.stop()
    }

    // MARK: - Interview mode

    func testInterviewModeSkipsStatementAnswersButKeepsCaptionsAndAnswersQuestions() async {
        let scheduler = ManualSessionScheduler()
        let client = FakeLLMClient(scripts: [
            generalScript(zh: "问句回答", en: "Question answer")
        ])
        let coordinator = makeCoordinator(client: client, scheduler: scheduler, interviewMode: true)
        XCTAssertTrue(coordinator.interviewMode)

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "Sleep supports memory consolidation.",
            chinese: "睡眠帮助巩固记忆。",
            isFinal: true
        )))
        XCTAssertEqual(coordinator.captions.count, 1, "陈述字幕照常显示")
        scheduler.advance(by: 5)
        XCTAssertTrue(coordinator.answers.isEmpty, "面试模式陈述不生成 AnswerJob")
        XCTAssertEqual(client.requestCount, 0)

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "Why does sleep matter for memory?",
            chinese: "为什么睡眠对记忆很重要？",
            isFinal: true
        )))
        await waitUntilCondition { coordinator.answers.first?.status == .completed }
        XCTAssertEqual(coordinator.answers.count, 1)
        XCTAssertEqual(coordinator.answers[0].kind, .question)
        XCTAssertEqual(client.requestCount, 1)
    }

    func testInterviewModeFinalQuestionPreemptsStreamingButPartialDoesNot() async {
        let scheduler = ManualSessionScheduler()
        let gateOld = AsyncGate()
        let gateNew = AsyncGate()
        let client = FakeLLMClient(scripts: [
            generalScript(zh: "旧回答", en: "Old answer"),
            [
                .delta("<use>general</use><sources>none</sources><zh>旧半成品</zh>"),
                .wait(gateOld),
                .delta("<zh>迟到</zh>")
            ],
            [
                .delta("<use>general</use><sources>none</sources><zh>新回答</zh>"),
                .wait(gateNew),
                .delta("<en>New answer</en>")
            ]
        ])
        let coordinator = makeCoordinator(client: client, scheduler: scheduler, interviewMode: true)

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "Why does sleep matter for memory?",
            chinese: "为什么睡眠对记忆很重要？",
            isFinal: true
        )))
        await waitUntilCondition { coordinator.answers.first?.status == .completed }
        let firstAnswerID = coordinator.answers[0].id
        XCTAssertEqual(coordinator.visibleAnswers.map(\.id), [firstAnswerID])

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "How do cells repair DNA damage?",
            chinese: "细胞如何修复 DNA 损伤？",
            isFinal: true
        )))
        await waitUntilCondition {
            coordinator.answers.count == 2 &&
            coordinator.answers[1].status == .streaming &&
            coordinator.answers[1].chinese == "旧半成品"
        }
        XCTAssertEqual(coordinator.visibleAnswers.map(\.id), [firstAnswerID], "streaming 期间显示上一条最终答案")

        // ASR partial 不触发抢占（不产生新的 AnswerJob）
        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "What is photosynthesis?",
            chinese: "什么是光合作用？",
            isFinal: false
        )))
        XCTAssertEqual(coordinator.answers.count, 2)
        XCTAssertEqual(coordinator.answers[1].status, .streaming)
        XCTAssertEqual(client.requestCount, 2)

        // 新的最终 QUESTION 抢占旧 streaming
        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "What is photosynthesis?",
            chinese: "什么是光合作用？",
            isFinal: true
        )))
        await waitUntilCondition {
            coordinator.answers.count == 3 && coordinator.answers[2].status == .streaming
        }
        XCTAssertEqual(coordinator.answers[1].status, .cancelled)
        XCTAssertFalse(AnswerPresentation.isVisible(coordinator.answers[1]))
        XCTAssertEqual(coordinator.visibleAnswers.map(\.id), [firstAnswerID], "旧最终答案保留到新问题完成")
        XCTAssertEqual(client.requestCount, 3)

        gateOld.open()
        try? await Task.sleep(nanoseconds: 5_000_000)
        XCTAssertEqual(coordinator.answers[1].status, .cancelled)
        XCTAssertEqual(coordinator.answers[1].chinese, "旧半成品")
        XCTAssertEqual(coordinator.answers[2].chinese, "新回答", "旧任务迟到内容不得污染新回答")

        gateNew.open()
        await waitUntilCondition { coordinator.answers[2].status == .completed }
        XCTAssertEqual(coordinator.visibleAnswers.map(\.id), [coordinator.answers[2].id])
        XCTAssertEqual(coordinator.visibleAnswers.first?.english, "New answer")
    }

    // MARK: - Question fragment merge buffer

    func testQuestionFragmentsMergeIntoSingleCaptionAndEnqueueOnce() async {
        let scheduler = ManualSessionScheduler()
        let client = FakeLLMClient(scripts: [generalScript(zh: "回答", en: "Answer")])
        let coordinator = makeCoordinator(client: client, scheduler: scheduler)

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "Can you explain the difference",
            chinese: "你能解释一下区别",
            isFinal: true
        )))
        XCTAssertEqual(coordinator.captions.count, 1)
        XCTAssertTrue(coordinator.answers.isEmpty)
        XCTAssertEqual(scheduler.scheduledDelays.last ?? -1, 0.8, accuracy: 0.0001)

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "between mitosis and meiosis",
            chinese: "有丝分裂和减数分裂",
            isFinal: true
        )))
        XCTAssertEqual(coordinator.captions.count, 1, "续接片段原地更新同一张逻辑字幕")
        XCTAssertEqual(coordinator.captions[0].english, "Can you explain the difference between mitosis and meiosis")
        XCTAssertEqual(coordinator.captions[0].chinese, "你能解释一下区别有丝分裂和减数分裂")
        XCTAssertTrue(coordinator.answers.isEmpty)

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "and how it affects genetic diversity",
            chinese: "以及它如何影响遗传多样性",
            isFinal: true
        )))
        let mergedEnglish = "Can you explain the difference between mitosis and meiosis and how it affects genetic diversity"
        let mergedChinese = "你能解释一下区别有丝分裂和减数分裂以及它如何影响遗传多样性"
        XCTAssertEqual(coordinator.captions.count, 1)
        XCTAssertEqual(coordinator.captions[0].english, mergedEnglish)
        XCTAssertEqual(coordinator.captions[0].chinese, mergedChinese)
        XCTAssertTrue(coordinator.answers.isEmpty, "未出现问号时等待约 0.8 秒静默")

        scheduler.advance(by: 0.8)
        XCTAssertEqual(coordinator.answers.count, 1, "合并后只入队一次")
        XCTAssertEqual(coordinator.answers[0].kind, .question)
        XCTAssertEqual(coordinator.answers[0].targetEnglish, mergedEnglish)
        XCTAssertEqual(coordinator.answers[0].targetChinese, mergedChinese)

        await waitUntilCondition { coordinator.answers.first?.status == .completed }
        XCTAssertEqual(client.requestCount, 1)
        let userMessage = client.requests[0][1].content
        XCTAssertTrue(userMessage.contains(mergedEnglish))
        XCTAssertTrue(userMessage.contains(mergedChinese))
    }

    func testQuestionWithQuestionMarkCompletesImmediatelyOnce() async {
        let scheduler = ManualSessionScheduler()
        let client = FakeLLMClient(scripts: [generalScript(zh: "回答", en: "Answer")])
        let coordinator = makeCoordinator(client: client, scheduler: scheduler)
        let snapshot = CaptionSnapshot(
            id: UUID(),
            english: "Why does sleep matter for memory?",
            chinese: "为什么睡眠对记忆很重要？",
            isFinal: true
        )

        coordinator.handle(.caption(snapshot))
        XCTAssertEqual(coordinator.captions.count, 1)
        XCTAssertEqual(coordinator.answers.count, 1)
        XCTAssertEqual(coordinator.answers[0].status, .queued)
        XCTAssertEqual(coordinator.answers[0].targetEnglish, "Why does sleep matter for memory?")
        XCTAssertEqual(scheduler.pendingCount, 0, "问号问句不等待 0.8 秒")

        coordinator.handle(.caption(snapshot))
        XCTAssertEqual(coordinator.captions.count, 1)
        XCTAssertEqual(coordinator.answers.count, 1)

        await waitUntilCondition { coordinator.answers.first?.status == .completed }
        XCTAssertEqual(client.requestCount, 1)
    }

    func testConsecutiveDifferentQuestionsAreNotMerged() async {
        let scheduler = ManualSessionScheduler()
        let client = FakeLLMClient(scripts: [
            generalScript(zh: "回答一", en: "Answer one"),
            generalScript(zh: "回答二", en: "Answer two")
        ])
        let coordinator = makeCoordinator(client: client, scheduler: scheduler)

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "Can you explain mitosis",
            chinese: "你能解释有丝分裂",
            isFinal: true
        )))
        XCTAssertEqual(coordinator.captions.count, 1)
        XCTAssertTrue(coordinator.answers.isEmpty)

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "How do cells repair DNA damage?",
            chinese: "细胞如何修复 DNA 损伤？",
            isFinal: true
        )))
        XCTAssertEqual(coordinator.captions.count, 2, "两个不同问句各自一张字幕卡")
        XCTAssertEqual(coordinator.captions[0].english, "Can you explain mitosis")
        XCTAssertEqual(coordinator.captions[1].english, "How do cells repair DNA damage?")
        XCTAssertEqual(coordinator.answers.count, 2)
        XCTAssertEqual(coordinator.answers[0].targetEnglish, "Can you explain mitosis")
        XCTAssertEqual(coordinator.answers[1].targetEnglish, "How do cells repair DNA damage?")

        await waitUntilCondition {
            coordinator.answers.count == 2 &&
            coordinator.answers.allSatisfy { $0.status == .completed }
        }
        XCTAssertEqual(client.requestCount, 2)
    }

    func testDuplicateQuestionSnapshotDoesNotRepeatDisplay() async {
        let scheduler = ManualSessionScheduler()
        let client = FakeLLMClient(scripts: [generalScript(zh: "回答", en: "Answer")])
        let coordinator = makeCoordinator(client: client, scheduler: scheduler)

        let first = CaptionSnapshot(
            id: UUID(),
            english: "Can you explain the difference",
            chinese: "你能解释一下区别",
            isFinal: true
        )
        coordinator.handle(.caption(first))
        XCTAssertEqual(coordinator.captions.count, 1)

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "Can you explain the difference",
            chinese: "你能解释一下区别",
            isFinal: true
        )))
        XCTAssertEqual(coordinator.captions.count, 1, "重复快照不新增字幕卡片")
        XCTAssertEqual(coordinator.captions[0].english, "Can you explain the difference")

        coordinator.handle(.caption(first))
        XCTAssertEqual(coordinator.captions.count, 1)

        let revisedEnglish = "Can you explain the difference between mitosis and meiosis?"
        let revisedChinese = "你能解释一下区别有丝分裂和减数分裂吗？"
        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: revisedEnglish,
            chinese: revisedChinese,
            isFinal: true
        )))
        XCTAssertEqual(coordinator.captions.count, 1)
        XCTAssertEqual(coordinator.captions[0].english, revisedEnglish)
        XCTAssertEqual(coordinator.captions[0].chinese, revisedChinese)
        XCTAssertEqual(coordinator.answers.count, 1)
        XCTAssertEqual(coordinator.answers[0].targetEnglish, revisedEnglish)
        XCTAssertEqual(coordinator.answers[0].targetChinese, revisedChinese)
        XCTAssertFalse(coordinator.captions[0].english.contains("Can you explain the difference Can you explain"))

        await waitUntilCondition { coordinator.answers.first?.status == .completed }
        XCTAssertEqual(client.requestCount, 1)
    }

    func testPendingQuestionFlushesWhenUnrelatedNextSentenceArrives() async {
        let scheduler = ManualSessionScheduler()
        let client = FakeLLMClient(scripts: [
            generalScript(zh: "问句回答", en: "Question answer"),
            generalScript(zh: "陈述回答", en: "Statement answer")
        ])
        let coordinator = makeCoordinator(client: client, scheduler: scheduler)

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "Can you explain the difference",
            chinese: "你能解释一下区别",
            isFinal: true
        )))
        XCTAssertTrue(coordinator.answers.isEmpty)

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "Sleep supports memory consolidation.",
            chinese: "睡眠帮助巩固记忆。",
            isFinal: true
        )))
        XCTAssertEqual(coordinator.answers.count, 1)
        XCTAssertEqual(coordinator.answers[0].kind, .question)
        XCTAssertEqual(coordinator.answers[0].targetEnglish, "Can you explain the difference")
        XCTAssertEqual(coordinator.captions.count, 2)

        scheduler.advance(by: 2.2)
        XCTAssertEqual(coordinator.answers.count, 2)
        XCTAssertEqual(coordinator.answers[1].kind, .statement)

        await waitUntilCondition {
            coordinator.answers.count == 2 &&
            coordinator.answers.allSatisfy { $0.status == .completed }
        }
        XCTAssertEqual(client.requestCount, 2)
    }

    // MARK: - Reading state / low-threshold echo filtering

    func testReadingStateFiltersShortPrefixAndMisreadEchoFragments() async {
        let scheduler = ManualSessionScheduler()
        let client = FakeLLMClient(scripts: [
            generalScript(
                zh: "有丝分裂产生两个遗传信息相同的体细胞。",
                en: "I have found that mitosis produces two genetically identical body cells."
            )
        ])
        let coordinator = makeCoordinator(client: client, scheduler: scheduler)

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "What is mitosis?",
            chinese: "什么是有丝分裂？",
            isFinal: true
        )))
        await waitUntilCondition { coordinator.answers.first?.status == .completed }
        XCTAssertEqual(coordinator.captions.count, 1)
        XCTAssertFalse(coordinator.isReadingAnswer)

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "found that mitosis produces two genetically identical body cells.",
            chinese: "",
            isFinal: true
        )))
        XCTAssertTrue(coordinator.isReadingAnswer)
        XCTAssertEqual(coordinator.captions.count, 1, "强回声不显示为字幕")
        XCTAssertEqual(coordinator.answers.count, 1)

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "I have",
            chinese: "我有",
            isFinal: true
        )))
        XCTAssertEqual(coordinator.captions.count, 1, "短片段 I have 不显示")
        XCTAssertEqual(coordinator.answers.count, 1)

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "mitosis produces two genetic",
            chinese: "",
            isFinal: true
        )))
        XCTAssertEqual(coordinator.captions.count, 1, "读错一个词仍过滤")
        XCTAssertEqual(coordinator.answers.count, 1)
        XCTAssertEqual(client.requestCount, 1)

        scheduler.advance(by: 2.1)
        XCTAssertFalse(coordinator.isReadingAnswer)
    }

    func testFinalEchoCaptionIsRemovedEvenWhenAlreadyFinal() async {
        let scheduler = ManualSessionScheduler()
        let client = FakeLLMClient(scripts: [
            generalScript(
                zh: "有丝分裂产生两个遗传信息相同的体细胞。",
                en: "I have found that mitosis produces two genetically identical body cells."
            )
        ])
        let coordinator = makeCoordinator(client: client, scheduler: scheduler)

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "What is mitosis?",
            chinese: "什么是有丝分裂？",
            isFinal: true
        )))
        await waitUntilCondition { coordinator.answers.first?.status == .completed }

        let fragmentID = UUID()
        coordinator.handle(.caption(CaptionSnapshot(
            id: fragmentID,
            english: "I have",
            chinese: "",
            isFinal: true
        )))
        XCTAssertEqual(coordinator.captions.count, 2)
        XCTAssertEqual(coordinator.captions[1].id, fragmentID)
        XCTAssertTrue(coordinator.captions[1].isFinal)

        coordinator.handle(.caption(CaptionSnapshot(
            id: fragmentID,
            english: "I have found that mitosis produces two genetically identical body cells.",
            chinese: "",
            isFinal: true
        )))
        XCTAssertEqual(coordinator.captions.count, 1, "final 回声字幕也要移除")
        XCTAssertFalse(coordinator.captions.contains(where: { $0.id == fragmentID }))
        XCTAssertEqual(coordinator.answers.count, 1)
        XCTAssertEqual(coordinator.answerReadProgress?.echo.progress ?? 0, 1.0, accuracy: 0.0001)

        scheduler.advance(by: 5)
        XCTAssertEqual(coordinator.answers.count, 1, "回声片段不得在 2.2 秒后生成陈述回答")
        XCTAssertEqual(client.requestCount, 1)
    }

    func testEchoTriggeredAnswerJobIsCancelledAndDoesNotReplaceCurrentAnswer() async {
        let scheduler = ManualSessionScheduler()
        let gate = AsyncGate()
        let client = FakeLLMClient(scripts: [
            generalScript(
                zh: "睡眠帮助大脑巩固记忆。",
                en: "Why does sleep matter for memory? Sleep helps the brain consolidate memories."
            ),
            [
                .delta("<use>general</use><sources>none</sources><zh>回声任务</zh>"),
                .wait(gate)
            ]
        ])
        let coordinator = makeCoordinator(client: client, scheduler: scheduler)

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "What is sleep?",
            chinese: "什么是睡眠？",
            isFinal: true
        )))
        await waitUntilCondition { coordinator.answers.first?.status == .completed }
        let firstAnswerID = coordinator.answers[0].id

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "Why does?",
            chinese: "",
            isFinal: true
        )))
        await waitUntilCondition {
            coordinator.answers.count == 2 &&
            coordinator.answers[1].status == .streaming &&
            coordinator.answers[1].chinese == "回声任务"
        }
        XCTAssertEqual(coordinator.answers[1].targetEnglish, "Why does?")
        XCTAssertEqual(coordinator.visibleAnswers.map(\.id), [firstAnswerID])

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "Why does sleep matter for memory?",
            chinese: "",
            isFinal: true
        )))
        XCTAssertEqual(coordinator.answers[1].status, .cancelled, "回声触发的任务被取消")
        XCTAssertEqual(coordinator.visibleAnswers.map(\.id), [firstAnswerID], "不覆盖当前最终答案")
        XCTAssertEqual(coordinator.answers[0].status, .completed)
        XCTAssertFalse(coordinator.captions.contains(where: { $0.english == "Why does?" }), "final 回声片段从 captions 移除")
        XCTAssertEqual(coordinator.captions.count, 1)
        XCTAssertEqual(client.requestCount, 2)

        scheduler.advance(by: 5)
        XCTAssertEqual(coordinator.answers.count, 2)
        gate.open()
        await coordinator.stop()
    }

    func testReadingStateExitsOnUnrelatedQuestionAndNewQuestionStillAnswers() async {
        let scheduler = ManualSessionScheduler()
        let client = FakeLLMClient(scripts: [
            generalScript(
                zh: "有丝分裂产生两个遗传信息相同的体细胞。",
                en: "I have found that mitosis produces two genetically identical body cells."
            ),
            generalScript(zh: "细胞通过替换受损碱基修复 DNA。", en: "Cells repair DNA by replacing damaged bases.")
        ])
        let coordinator = makeCoordinator(client: client, scheduler: scheduler)

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "What is mitosis?",
            chinese: "什么是有丝分裂？",
            isFinal: true
        )))
        await waitUntilCondition { coordinator.answers.first?.status == .completed }

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "found that mitosis produces two genetically identical body cells.",
            chinese: "",
            isFinal: true
        )))
        XCTAssertTrue(coordinator.isReadingAnswer)

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "How do cells repair DNA damage?",
            chinese: "细胞如何修复 DNA 损伤？",
            isFinal: true
        )))
        XCTAssertFalse(coordinator.isReadingAnswer, "明显无关问句立即退出朗读状态")
        XCTAssertTrue(coordinator.captions.contains(where: { $0.english == "How do cells repair DNA damage?" }))

        await waitUntilCondition {
            coordinator.answers.count == 2 &&
            coordinator.answers[1].status == .completed
        }
        XCTAssertEqual(coordinator.visibleAnswers.map(\.id), [coordinator.answers[1].id])
        XCTAssertEqual(coordinator.visibleAnswers.first?.english, "Cells repair DNA by replacing damaged bases.")
        XCTAssertEqual(client.requestCount, 2)
    }

    func testReadingStateTimesOutWithoutEcho() async {
        let scheduler = ManualSessionScheduler()
        let client = FakeLLMClient(scripts: [
            generalScript(
                zh: "有丝分裂产生两个遗传信息相同的体细胞。",
                en: "I have found that mitosis produces two genetically identical body cells."
            )
        ])
        let coordinator = makeCoordinator(client: client, scheduler: scheduler)

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "What is mitosis?",
            chinese: "什么是有丝分裂？",
            isFinal: true
        )))
        await waitUntilCondition { coordinator.answers.first?.status == .completed }

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "found that mitosis produces two genetically identical body cells.",
            chinese: "",
            isFinal: true
        )))
        XCTAssertTrue(coordinator.isReadingAnswer)

        scheduler.advance(by: 2.0)
        XCTAssertFalse(coordinator.isReadingAnswer, "约 2.0 秒无回声后退出朗读状态")

        coordinator.handle(.caption(CaptionSnapshot(
            id: UUID(),
            english: "I have",
            chinese: "我有",
            isFinal: true
        )))
        XCTAssertEqual(coordinator.captions.count, 2, "退出朗读态后短片段恢复显示")
    }
}
