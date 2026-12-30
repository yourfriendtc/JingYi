import XCTest
@testable import JingYi

@MainActor
final class AnswerPipelineTests: XCTestCase {

    private func makeJob(
        id: UUID = UUID(),
        kind: AnswerKind = .question,
        english: String = "Why does sleep matter for memory?",
        chinese: String = "为什么睡眠对记忆很重要？",
        context: [ContextCaption] = []
    ) -> AnswerJob {
        AnswerJob(
            id: id,
            kind: kind,
            targetEnglish: english,
            targetChinese: chinese,
            context: context,
            anchorCaptionIDs: [],
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
    }

    private func makePipeline(
        client: FakeLLMClient,
        candidatesProvider: @escaping @MainActor (AnswerJob) -> [KnowledgeHit] = { _ in [] },
        interviewMode: Bool = false
    ) -> AnswerPipeline {
        AnswerPipeline(
            client: client,
            candidatesProvider: candidatesProvider,
            retryDelay: 0,
            sleep: { _ in },
            interviewMode: interviewMode
        )
    }

    private func generalAnswer(zh: String, en: String) -> FakeLLMStep {
        .delta("<use>general</use><sources>none</sources><zh>\(zh)</zh><en>\(en)</en>")
    }

    // MARK: - Enqueue / completion

    func testEnqueueCreatesQueuedAnswerAndWorkerCompletes() async {
        let client = FakeLLMClient(scripts: [[
            .delta("<use>general</use>"),
            .delta("<sources>none</sources>"),
            .delta("<zh>中文回答</zh>"),
            .delta("<en>English answer</en>")
        ]])
        let pipeline = makePipeline(client: client)
        let job = makeJob()

        pipeline.enqueue(job)

        // 同步入队：立即有 .queued 回答，但 worker 尚未执行、未调用 LLM；queued 不进 UI。
        XCTAssertEqual(pipeline.answers.count, 1)
        XCTAssertEqual(pipeline.answers[0].status, .queued)
        XCTAssertEqual(pipeline.answers[0].id, job.id)
        XCTAssertEqual(client.requestCount, 0)
        XCTAssertTrue(pipeline.visibleAnswers.isEmpty)

        await waitUntilCondition { pipeline.answers.first?.status == .completed }

        let answer = pipeline.answers[0]
        XCTAssertEqual(answer.chinese, "中文回答")
        XCTAssertEqual(answer.english, "English answer")
        XCTAssertEqual(answer.mode, .general)
        XCTAssertEqual(answer.sourceTitles, [])
        XCTAssertNil(answer.errorMessage)
        XCTAssertNotNil(answer.completedAt)
        XCTAssertEqual(pipeline.visibleAnswers.count, 1)
        XCTAssertEqual(client.requestCount, 1)
        XCTAssertEqual(client.maxActiveCount, 1)

        let messages = client.requests[0]
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages[0].role, .system)
        XCTAssertEqual(messages[1].role, .user)
        XCTAssertTrue(messages[1].content.contains("TASK: QUESTION"))
        XCTAssertTrue(messages[1].content.contains("Why does sleep matter for memory?"))
        XCTAssertTrue(messages[1].content.contains("为什么睡眠对记忆很重要？"))
    }

    func testBlankTargetIsSilentlyIgnoredWithoutLLMCall() {
        let client = FakeLLMClient(scripts: [
            [generalAnswer(zh: "不应调用", en: "Should not call")]
        ])
        let pipeline = makePipeline(client: client)

        pipeline.enqueue(makeJob(english: "   ", chinese: " \n\t "))

        XCTAssertTrue(pipeline.answers.isEmpty)
        XCTAssertTrue(pipeline.visibleAnswers.isEmpty)
        XCTAssertEqual(client.requestCount, 0)
        XCTAssertFalse(pipeline.isWorking)
    }

    func testMetaOnlyFinalAnswerIsNotCompletedVisible() async {
        let metaScript: FakeLLMStep = .delta(
            "<use>general</use><sources>none</sources><zh>这个问题是……</zh><en>The question asks what ATP is.</en>"
        )
        let client = FakeLLMClient(scripts: [
            [metaScript],
            [generalAnswer(zh: "有丝分裂产生两个体细胞。", en: "Mitosis produces two body cells.")],
            [metaScript]
        ])
        let pipeline = makePipeline(client: client)

        let firstMeta = makeJob(english: "What is mitosis?")
        pipeline.enqueue(firstMeta)
        await waitUntilCondition { pipeline.answers.first?.status == .failed }
        XCTAssertEqual(pipeline.answers[0].errorMessage, "AI 返回了空回答")
        XCTAssertFalse(pipeline.answers[0].status == .completed)
        XCTAssertFalse(pipeline.visibleAnswers.contains { $0.status == .completed }, "元回答不得成为可见最终答案")
        XCTAssertFalse(pipeline.visibleAnswers.contains {
            $0.chinese.contains("这个问题是") || $0.english.contains("The question asks")
        }, "元回答正文不得显示")
        XCTAssertEqual(client.requestCount, 1, "元回答按空回答处理，不重试")

        let normal = makeJob(english: "Explain mitosis.")
        pipeline.enqueue(normal)
        await waitUntilCondition {
            pipeline.answers.count == 2 && pipeline.answers[1].status == .completed
        }
        let normalID = pipeline.answers[1].id
        XCTAssertEqual(pipeline.visibleAnswers.map(\.id), [normalID])

        let secondMeta = makeJob(english: "What is ATP?")
        pipeline.enqueue(secondMeta)
        await waitUntilCondition {
            pipeline.answers.count == 3 && pipeline.answers[2].status == .failed
        }
        XCTAssertEqual(pipeline.answers[2].errorMessage, "AI 返回了空回答")
        XCTAssertEqual(pipeline.visibleAnswers.map(\.id), [normalID], "元回答不得替换当前最终答案")
        XCTAssertEqual(client.requestCount, 3)
    }

    // MARK: - Priority / single worker

    func testQuestionDoesNotPreemptRunningStatementAndRunsNext() async {
        let gate = AsyncGate()
        let client = FakeLLMClient(scripts: [
            [generalAnswer(zh: "陈述回答", en: "Statement answer"), .wait(gate)],
            [generalAnswer(zh: "问题回答", en: "Question answer")]
        ])
        let pipeline = makePipeline(client: client)
        let statement = makeJob(kind: .statement, english: "Photosynthesis converts light energy into chemical energy.", chinese: "光合作用把光能转化为化学能。")
        let question = makeJob(kind: .question, english: "Why does sleep matter for memory?", chinese: "为什么睡眠对记忆很重要？")

        pipeline.enqueue(statement)
        await waitUntilCondition { client.requestCount == 1 && pipeline.runningJobID == statement.id }

        pipeline.enqueue(question)
        // 不抢占：当前 streaming 继续；question 进入 pending 等待。
        XCTAssertEqual(client.requestCount, 1)
        XCTAssertEqual(pipeline.pendingJobCount, 1)
        XCTAssertEqual(pipeline.pendingQuestionCount, 1)
        XCTAssertEqual(pipeline.answers[1].status, .queued)

        gate.open()
        await waitUntilCondition {
            pipeline.answers.count == 2 && pipeline.answers.allSatisfy { $0.status == .completed }
        }

        XCTAssertEqual(client.requestCount, 2)
        XCTAssertEqual(client.maxActiveCount, 1, "同一时刻只允许一个 LLM 流式请求")
        XCTAssertTrue(client.requests[0][1].content.contains("TASK: STATEMENT"))
        XCTAssertTrue(client.requests[1][1].content.contains("TASK: QUESTION"))
        XCTAssertEqual(pipeline.answers[0].chinese, "陈述回答")
        XCTAssertEqual(pipeline.answers[1].chinese, "问题回答")
    }

    func testQuestionJumpsAheadOfPendingStatements() async {
        let gate = AsyncGate()
        let client = FakeLLMClient(scripts: [
            [.delta("running statement"), .wait(gate)],
            [generalAnswer(zh: "问题", en: "Question")],
            [generalAnswer(zh: "陈述二", en: "Statement two")],
            [generalAnswer(zh: "陈述三", en: "Statement three")]
        ])
        let pipeline = makePipeline(client: client)
        let running = makeJob(kind: .statement, english: "Running statement.", chinese: "运行中的陈述。")
        let s1 = makeJob(kind: .statement, english: "Statement one.", chinese: "陈述一。")
        let s2 = makeJob(kind: .statement, english: "Statement two.", chinese: "陈述二。")
        let q1 = makeJob(kind: .question, english: "Why?", chinese: "为什么？")

        pipeline.enqueue(running)
        await waitUntilCondition { client.requestCount == 1 && pipeline.runningJobID == running.id }

        pipeline.enqueue(s1)
        pipeline.enqueue(s2)
        pipeline.enqueue(q1)
        XCTAssertEqual(pipeline.pendingJobCount, 3)
        XCTAssertEqual(pipeline.pendingStatementCount, 2)
        XCTAssertEqual(pipeline.pendingQuestionCount, 1)

        gate.open()
        await waitUntilCondition {
            pipeline.answers.count == 4 && pipeline.answers.allSatisfy { $0.status == .completed }
        }

        XCTAssertEqual(client.requestCount, 4)
        XCTAssertEqual(client.maxActiveCount, 1)
        XCTAssertTrue(client.requests[1][1].content.contains("TASK: QUESTION"))
        XCTAssertTrue(client.requests[1][1].content.contains("Why?"))
        XCTAssertTrue(client.requests[2][1].content.contains("Statement one."))
        XCTAssertTrue(client.requests[3][1].content.contains("Statement two."))
    }

    func testStatementTrimmingKeepsTwoNewestAndCancelsOldest() async {
        let gate = AsyncGate()
        let client = FakeLLMClient(scripts: [
            [.delta("running question"), .wait(gate)],
            [generalAnswer(zh: "二", en: "Two")],
            [generalAnswer(zh: "三", en: "Three")]
        ])
        let pipeline = makePipeline(client: client)
        let q0 = makeJob(kind: .question, english: "Why?", chinese: "为什么？")
        let s1 = makeJob(kind: .statement, english: "Dropped statement.", chinese: "被丢弃的陈述。")
        let s2 = makeJob(kind: .statement, english: "Kept two.", chinese: "保留二。")
        let s3 = makeJob(kind: .statement, english: "Kept three.", chinese: "保留三。")

        pipeline.enqueue(q0)
        await waitUntilCondition { client.requestCount == 1 && pipeline.runningJobID == q0.id }

        pipeline.enqueue(s1)
        pipeline.enqueue(s2)
        pipeline.enqueue(s3)

        XCTAssertEqual(pipeline.pendingJobCount, 2)
        let dropped = pipeline.answers.first(where: { $0.id == s1.id })
        XCTAssertEqual(dropped?.status, .cancelled)
        XCTAssertEqual(dropped?.chinese, "")
        XCTAssertEqual(dropped?.english, "")
        XCTAssertFalse(AnswerPresentation.isVisible(dropped ?? AIAnswer(kind: .statement, targetEnglish: "", targetChinese: "")))
        XCTAssertFalse(pipeline.visibleAnswers.contains(where: { $0.id == s1.id }))

        gate.open()
        await waitUntilCondition {
            pipeline.answers.filter { $0.status == .completed }.count == 3
        }

        XCTAssertEqual(client.requestCount, 3)
        XCTAssertEqual(client.maxActiveCount, 1)
        XCTAssertTrue(client.requests[1][1].content.contains("Kept two."))
        XCTAssertTrue(client.requests[2][1].content.contains("Kept three."))
        XCTAssertFalse(client.requests.contains(where: { $0[1].content.contains("Dropped statement.") }))
    }

    func testQuestionsAreNeverDropped() async {
        let gate = AsyncGate()
        let client = FakeLLMClient(scripts: [
            [.delta("q0"), .wait(gate)],
            [generalAnswer(zh: "一", en: "One")],
            [generalAnswer(zh: "二", en: "Two")],
            [generalAnswer(zh: "三", en: "Three")]
        ])
        let pipeline = makePipeline(client: client)
        let q0 = makeJob(english: "Why zero?")
        pipeline.enqueue(q0)
        await waitUntilCondition { client.requestCount == 1 && pipeline.runningJobID == q0.id }

        pipeline.enqueue(makeJob(english: "Why one?"))
        pipeline.enqueue(makeJob(english: "Why two?"))
        pipeline.enqueue(makeJob(english: "Why three?"))

        XCTAssertEqual(pipeline.pendingQuestionCount, 3)
        XCTAssertEqual(pipeline.pendingStatementCount, 0)
        XCTAssertFalse(pipeline.answers.contains(where: { $0.status == .cancelled }))

        gate.open()
        await waitUntilCondition {
            pipeline.answers.count == 4 && pipeline.answers.allSatisfy { $0.status == .completed }
        }
        XCTAssertEqual(client.requestCount, 4)
        XCTAssertEqual(client.maxActiveCount, 1)
    }

    func testSingleWorkerNeverRunsConcurrently() async {
        let client = FakeLLMClient(scripts: [
            [generalAnswer(zh: "一", en: "One")],
            [generalAnswer(zh: "二", en: "Two")],
            [generalAnswer(zh: "三", en: "Three")],
            [generalAnswer(zh: "四", en: "Four")]
        ])
        let pipeline = makePipeline(client: client)
        for index in 0..<4 {
            pipeline.enqueue(makeJob(english: "Question \(index)?"))
        }

        await waitUntilCondition {
            pipeline.answers.count == 4 && pipeline.answers.allSatisfy { $0.status == .completed }
        }
        XCTAssertEqual(client.requestCount, 4)
        XCTAssertEqual(client.maxActiveCount, 1, "单 worker：并发流式请求数必须恒为 1")
    }

    // MARK: - Retry / pause / failure

    func testRetryableErrorRetriesOnceWithSameAnswerIDAndClearsBody() async {
        let client = FakeLLMClient(scripts: [
            [.delta("<use>general</use><sources>none</sources><zh>部分"), .fail(.rateLimited)],
            [generalAnswer(zh: "完整回答", en: "Full answer")]
        ])
        let pipeline = makePipeline(client: client)
        let job = makeJob()

        pipeline.enqueue(job)
        await waitUntilCondition { pipeline.answers.first?.status == .completed }

        XCTAssertEqual(client.requestCount, 2, "可重试错误只重试一次")
        XCTAssertEqual(pipeline.answers.count, 1, "重试复用同一个 AIAnswer.id")
        let answer = pipeline.answers[0]
        XCTAssertEqual(answer.id, job.id)
        XCTAssertEqual(answer.chinese, "完整回答")
        XCTAssertEqual(answer.english, "Full answer")
        XCTAssertEqual(answer.mode, .general)
        XCTAssertNil(answer.errorMessage)
        XCTAssertNotNil(answer.completedAt)
    }

    func testRetryableFailureTwiceMarksFailedWithMappedMessage() async {
        let client = FakeLLMClient(scripts: [
            [.fail(.server(status: 503))],
            [.fail(.server(status: 503))]
        ])
        let pipeline = makePipeline(client: client)
        pipeline.enqueue(makeJob())

        await waitUntilCondition { pipeline.answers.first?.status == .failed }

        XCTAssertEqual(client.requestCount, 2)
        XCTAssertEqual(pipeline.answers[0].errorMessage, "AI 服务暂时不可用")
        XCTAssertNotNil(pipeline.answers[0].completedAt)
        XCTAssertEqual(pipeline.answers[0].chinese, "")
    }

    func testAuthenticationErrorDoesNotRetryPausesAndFailsFast() async {
        let client = FakeLLMClient(scripts: [
            [.fail(.authentication)],
            [generalAnswer(zh: "恢复回答", en: "Recovered")]
        ])
        let pipeline = makePipeline(client: client)

        pipeline.enqueue(makeJob(english: "Why one?"))
        await waitUntilCondition { pipeline.answers.first?.status == .failed }

        XCTAssertEqual(client.requestCount, 1, "401/403 不重试")
        XCTAssertEqual(pipeline.answers[0].errorMessage, "AI 服务鉴权失败，请检查设置")
        XCTAssertEqual(pipeline.pausedErrorMessage, "AI 服务鉴权失败，请检查设置")

        pipeline.enqueue(makeJob(english: "Why two?"))
        await waitUntilCondition { pipeline.answers.count == 2 && pipeline.answers[1].status == .failed }
        XCTAssertEqual(client.requestCount, 1, "暂停态新任务不再发请求")
        XCTAssertEqual(pipeline.answers[1].errorMessage, "AI 服务鉴权失败，请检查设置")

        pipeline.resumeAfterConfigurationFix()
        XCTAssertNil(pipeline.pausedErrorMessage)
        pipeline.enqueue(makeJob(english: "Why three?"))
        await waitUntilCondition { pipeline.answers.count == 3 && pipeline.answers[2].status == .completed }
        XCTAssertEqual(client.requestCount, 2)
        XCTAssertEqual(pipeline.answers[2].chinese, "恢复回答")
    }

    func testAuthenticationErrorDropsPendingStatements() async {
        let gate = AsyncGate()
        let client = FakeLLMClient(scripts: [
            [.delta("<use>general</use><sources>none</sources><zh>部分正文</zh>"), .wait(gate), .fail(.authentication)],
            [generalAnswer(zh: "不应执行", en: "Should not run")]
        ])
        let pipeline = makePipeline(client: client)

        pipeline.enqueue(makeJob(kind: .question, english: "Why?"))
        await waitUntilCondition { pipeline.answers.first?.chinese == "部分正文" }

        pipeline.enqueue(makeJob(kind: .statement, english: "Statement one.", chinese: "陈述一。"))
        pipeline.enqueue(makeJob(kind: .statement, english: "Statement two.", chinese: "陈述二。"))
        XCTAssertEqual(pipeline.pendingStatementCount, 2)

        gate.open()
        await waitUntilCondition { pipeline.answers.first?.status == .failed }

        XCTAssertEqual(pipeline.answers[0].errorMessage, "AI 服务鉴权失败，请检查设置")
        XCTAssertEqual(pipeline.answers[0].chinese, "", "失败时清空半截正文")
        XCTAssertEqual(pipeline.visibleAnswers.map(\.id), [pipeline.answers[0].id])
        XCTAssertEqual(pipeline.answers[1].status, .cancelled)
        XCTAssertEqual(pipeline.answers[2].status, .cancelled)
        XCTAssertEqual(pipeline.answers[1].chinese, "")
        XCTAssertEqual(pipeline.answers[2].chinese, "")
        XCTAssertEqual(pipeline.pendingJobCount, 0)
        XCTAssertEqual(client.requestCount, 1)
    }

    func testEmptyResponseMarksFailedWithoutRetry() async {
        let client = FakeLLMClient(scripts: [
            [.delta("<use>general</use><sources>none</sources>")]
        ])
        let pipeline = makePipeline(client: client)
        pipeline.enqueue(makeJob())

        await waitUntilCondition { pipeline.answers.first?.status == .failed }

        XCTAssertEqual(client.requestCount, 1)
        XCTAssertEqual(pipeline.answers[0].errorMessage, "AI 返回了空回答")
    }

    // MARK: - Suspend / cancel

    func testCancelAllForSuspendHidesIncompleteAnswersAndKeepsPreviouslyCompletedFinal() async {
        let gate = AsyncGate()
        let client = FakeLLMClient(scripts: [
            [generalAnswer(zh: "已完成的最终回答", en: "Final answer")],
            [.delta("<use>general</use><sources>none</sources><zh>已显示部分</zh>"), .wait(gate)],
            [generalAnswer(zh: "新回答", en: "New answer")]
        ])
        let pipeline = makePipeline(client: client)
        let q0 = makeJob(english: "Why zero?")
        let q1 = makeJob(english: "Why first?")
        let s1 = makeJob(kind: .statement, english: "Pending statement.", chinese: "待处理陈述。")

        pipeline.enqueue(q0)
        await waitUntilCondition { pipeline.answers.first?.status == .completed }
        XCTAssertEqual(pipeline.visibleAnswers.map(\.id), [q0.id])

        pipeline.enqueue(q1)
        await waitUntilCondition {
            pipeline.answers.count == 2 &&
            pipeline.answers[1].chinese == "已显示部分" &&
            pipeline.answers[1].status == .streaming
        }
        XCTAssertEqual(pipeline.visibleAnswers.map(\.id), [q0.id], "streaming 不显示，继续显示上一条最终答案")
        pipeline.enqueue(s1)
        XCTAssertEqual(pipeline.pendingJobCount, 1)

        pipeline.cancelAllForSuspend()

        XCTAssertFalse(pipeline.isWorking)
        XCTAssertEqual(pipeline.pendingJobCount, 0)
        let cancelled = pipeline.answers[1]
        XCTAssertEqual(cancelled.status, .cancelled)
        XCTAssertEqual(cancelled.chinese, "已显示部分", "保留字段但 UI 不显示未完成回答")
        XCTAssertNil(AnswerPresentation.pausedSuffix(for: cancelled))
        XCTAssertFalse(AnswerPresentation.isVisible(cancelled))
        let cancelledPending = pipeline.answers[2]
        XCTAssertEqual(cancelledPending.status, .cancelled)
        XCTAssertFalse(AnswerPresentation.isVisible(cancelledPending))
        XCTAssertEqual(pipeline.visibleAnswers.map(\.id), [q0.id], "R5 已显示的最终回答仍保留")

        gate.open()
        try? await Task.sleep(nanoseconds: 5_000_000)
        XCTAssertEqual(client.requestCount, 2, "取消后不得重放旧任务")
        XCTAssertEqual(pipeline.answers[1].status, .cancelled)
        XCTAssertEqual(pipeline.answers[1].chinese, "已显示部分")

        let q2 = makeJob(english: "Why new?")
        pipeline.enqueue(q2)
        await waitUntilCondition { pipeline.answers.count == 4 && pipeline.answers[3].status == .completed }
        XCTAssertEqual(client.requestCount, 3)
        XCTAssertEqual(pipeline.answers[3].chinese, "新回答")
        XCTAssertEqual(pipeline.visibleAnswers.map(\.id), [q2.id], "新最终回答完成后一次性替换")
    }

    // MARK: - Visibility / candidates / streaming

    func testVisibleAnswersKeepsOnlyLatestCompletedAnswer() async {
        let client = FakeLLMClient(scripts: [
            [generalAnswer(zh: "回答0", en: "Answer 0")],
            [generalAnswer(zh: "回答1", en: "Answer 1")],
            [generalAnswer(zh: "回答2", en: "Answer 2")],
            [generalAnswer(zh: "回答3", en: "Answer 3")]
        ])
        let pipeline = makePipeline(client: client)
        let jobs = (0..<4).map { makeJob(english: "Question \($0)?") }
        jobs.forEach { pipeline.enqueue($0) }

        await waitUntilCondition {
            pipeline.answers.count == 4 && pipeline.answers.allSatisfy { $0.status == .completed }
        }
        XCTAssertEqual(pipeline.answers.count, 4)
        XCTAssertEqual(pipeline.visibleAnswers.count, 1)
        XCTAssertEqual(pipeline.visibleAnswers.map(\.id), [jobs[3].id])
    }

    func testStreamingAnswerHiddenUntilCompletedThenReplacesPreviousFinal() async {
        let gate = AsyncGate()
        let client = FakeLLMClient(scripts: [
            [generalAnswer(zh: "旧回答", en: "Old")],
            [.delta("<use>general</use><sources>none</sources><zh>新半成品</zh>"), .wait(gate)]
        ])
        let pipeline = makePipeline(client: client)
        let j1 = makeJob(english: "Q1?")
        let j2 = makeJob(english: "Q2?")

        pipeline.enqueue(j1)
        await waitUntilCondition { pipeline.answers.first?.status == .completed }
        XCTAssertEqual(pipeline.visibleAnswers.map(\.id), [j1.id])

        pipeline.enqueue(j2)
        await waitUntilCondition {
            pipeline.answers.count == 2 &&
            pipeline.answers[1].status == .streaming &&
            pipeline.answers[1].chinese == "新半成品"
        }
        XCTAssertEqual(pipeline.visibleAnswers.map(\.id), [j1.id], "streaming 期间继续显示上一条最终答案")

        gate.open()
        await waitUntilCondition { pipeline.answers[1].status == .completed }
        XCTAssertEqual(pipeline.visibleAnswers.count, 1)
        XCTAssertEqual(pipeline.visibleAnswers.map(\.id), [j2.id], "完成后一次性替换最新一条")
    }

    func testCandidatesProviderFeedsPromptAndSourceTitlesResolve() async {
        let hit = KnowledgeHit(
            chunk: KnowledgeChunk(
                id: "bio-q12",
                documentID: UUID(),
                documentTitle: "生物笔记",
                itemTitle: "细胞分裂",
                question: "What is the difference between mitosis and meiosis?",
                aliases: [],
                keywords: ["mitosis", "meiosis"],
                answerZh: "有丝分裂产生两个体细胞；减数分裂产生四个生殖细胞。",
                answerEn: "Mitosis produces two body cells; meiosis produces four gametes.",
                body: "有丝分裂...",
                order: 0
            ),
            fusedScore: 1.0,
            promptID: "P1"
        )
        let client = FakeLLMClient(scripts: [
            [.delta("<use>prepared</use><sources>P1</sources><zh>中文回答</zh><en>English answer</en>")]
        ])
        let pipeline = makePipeline(client: client, candidatesProvider: { _ in [hit] })
        pipeline.enqueue(makeJob(english: "What is the difference between mitosis and meiosis?"))

        await waitUntilCondition { pipeline.answers.first?.status == .completed }

        let userMessage = client.requests[0][1].content
        XCTAssertTrue(userMessage.contains("[P1]"))
        XCTAssertTrue(userMessage.contains("TITLE: 细胞分裂"))
        XCTAssertTrue(userMessage.contains("PREPARED ANSWER — 中文:"))
        let answer = pipeline.answers[0]
        XCTAssertEqual(answer.mode, .prepared)
        XCTAssertEqual(answer.sourceTitles, ["细胞分裂"])
        XCTAssertEqual(answer.chinese, "中文回答")
        XCTAssertEqual(answer.english, "English answer")
        XCTAssertEqual(
            AnswerPresentation.sourceLabel(mode: answer.mode, sourceTitles: answer.sourceTitles),
            "备课资料 · 细胞分裂"
        )
    }

    func testPartialStreamingUpdatesModeBeforeBodyAndReplacesBody() async {
        let gate1 = AsyncGate()
        let gate2 = AsyncGate()
        let hit = KnowledgeHit(
            chunk: KnowledgeChunk(
                id: "bio-q12",
                documentID: UUID(),
                documentTitle: "生物笔记",
                itemTitle: "细胞分裂",
                question: "What is mitosis?",
                answerZh: "有丝分裂产生两个体细胞。",
                answerEn: "Mitosis produces two body cells.",
                body: "有丝分裂...",
                order: 0
            ),
            fusedScore: 1.0,
            promptID: "P1"
        )
        let client = FakeLLMClient(scripts: [[
            .delta("<use>prepared</use><sources>P1</sources>"),
            .wait(gate1),
            .delta("<zh>第一段</zh>"),
            .wait(gate2),
            .delta("<en>Second</en>")
        ]])
        let pipeline = makePipeline(client: client, candidatesProvider: { _ in [hit] })
        pipeline.enqueue(makeJob(english: "What is mitosis?"))

        await waitUntilCondition { pipeline.answers.first?.mode == .prepared }
        XCTAssertEqual(pipeline.answers[0].status, .streaming)
        XCTAssertEqual(pipeline.answers[0].chinese, "")
        XCTAssertEqual(pipeline.answers[0].english, "")
        XCTAssertEqual(pipeline.answers[0].sourceTitles, [], "sourceTitles 仅在 finish 后写入")
        XCTAssertTrue(pipeline.visibleAnswers.isEmpty, "streaming 半成品不进入 UI")

        gate1.open()
        await waitUntilCondition { pipeline.answers.first?.chinese == "第一段" }
        XCTAssertEqual(pipeline.answers[0].status, .streaming)
        XCTAssertEqual(pipeline.answers[0].english, "")
        XCTAssertTrue(pipeline.visibleAnswers.isEmpty, "streaming 期间仍不显示半成品")

        gate2.open()
        await waitUntilCondition { pipeline.answers.first?.status == .completed }
        let answer = pipeline.answers[0]
        XCTAssertEqual(answer.mode, .prepared)
        XCTAssertEqual(answer.chinese, "第一段")
        XCTAssertEqual(answer.english, "Second")
        XCTAssertEqual(answer.sourceTitles, ["细胞分裂"])
        XCTAssertNotNil(answer.completedAt)
        XCTAssertEqual(pipeline.visibleAnswers.map(\.id), [answer.id])
    }

    // MARK: - Answer replacement rules

    func testSimilarCompletedAnswerDoesNotReplaceCurrentFinalAnswer() async {
        let client = FakeLLMClient(scripts: [
            [generalAnswer(
                zh: "有丝分裂产生两个体细胞，减数分裂产生四个生殖细胞。",
                en: "Mitosis produces two body cells and meiosis produces four gametes."
            )],
            [generalAnswer(
                zh: "有丝分裂产生两个体细胞。",
                en: "Mitosis produces two body cells."
            )]
        ])
        let pipeline = makePipeline(client: client)
        let first = makeJob(english: "What is mitosis?")
        let second = makeJob(english: "Explain mitosis.")

        pipeline.enqueue(first)
        await waitUntilCondition { pipeline.answers.first?.status == .completed }
        XCTAssertEqual(pipeline.visibleAnswers.map(\.id), [first.id])

        pipeline.enqueue(second)
        await waitUntilCondition {
            pipeline.answers.count == 2 && pipeline.answers[1].status == .completed
        }
        XCTAssertEqual(pipeline.answers.count, 2)
        XCTAssertEqual(pipeline.visibleAnswers.map(\.id), [first.id], "相似 completed 不替换当前答案")
        XCTAssertEqual(pipeline.currentFinalAnswer?.id, first.id)
    }

    func testFailedAnswerDoesNotReplaceCompletedFinalAnswer() async {
        let client = FakeLLMClient(scripts: [
            [generalAnswer(zh: "旧回答", en: "Old answer")],
            [.fail(.authentication)]
        ])
        let pipeline = makePipeline(client: client)
        let first = makeJob(english: "Why one?")
        let second = makeJob(english: "Why two?")

        pipeline.enqueue(first)
        await waitUntilCondition { pipeline.answers.first?.status == .completed }
        XCTAssertEqual(pipeline.visibleAnswers.map(\.id), [first.id])

        pipeline.enqueue(second)
        await waitUntilCondition {
            pipeline.answers.count == 2 && pipeline.answers[1].status == .failed
        }
        XCTAssertEqual(pipeline.visibleAnswers.map(\.id), [first.id], "failed 不替换已完成的最终答案")
        XCTAssertEqual(pipeline.currentFinalAnswer?.id, first.id)
    }

    // MARK: - Interview mode preemption

    func testInterviewModeNewQuestionPreemptsStreamingAndOldPartialHidden() async {
        let gateOld = AsyncGate()
        let gateNew = AsyncGate()
        let client = FakeLLMClient(scripts: [
            [generalAnswer(zh: "旧回答", en: "Old answer")],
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
        let pipeline = makePipeline(client: client, interviewMode: true)
        let q1 = makeJob(english: "Why does sleep matter for memory?")
        let q2 = makeJob(english: "How do cells repair DNA damage?")
        let q3 = makeJob(english: "What is photosynthesis?")

        pipeline.enqueue(q1)
        await waitUntilCondition { pipeline.answers.first?.status == .completed }
        XCTAssertEqual(pipeline.visibleAnswers.map(\.id), [q1.id])

        pipeline.enqueue(q2)
        await waitUntilCondition {
            pipeline.answers.count == 2 &&
            pipeline.answers[1].status == .streaming &&
            pipeline.answers[1].chinese == "旧半成品"
        }
        XCTAssertEqual(pipeline.visibleAnswers.map(\.id), [q1.id])

        pipeline.enqueue(q3)
        await waitUntilCondition {
            pipeline.answers.count == 3 && pipeline.answers[2].status == .streaming
        }
        XCTAssertEqual(pipeline.answers[1].status, .cancelled)
        XCTAssertFalse(AnswerPresentation.isVisible(pipeline.answers[1]))
        XCTAssertEqual(pipeline.visibleAnswers.map(\.id), [q1.id], "旧最终答案保持到新答案完成")
        XCTAssertEqual(client.requestCount, 3)

        gateOld.open()
        try? await Task.sleep(nanoseconds: 5_000_000)
        XCTAssertEqual(pipeline.answers[1].status, .cancelled)
        XCTAssertEqual(pipeline.answers[1].chinese, "旧半成品")
        XCTAssertEqual(pipeline.answers[2].chinese, "新回答", "旧任务迟到 delta 不得污染新回答")

        gateNew.open()
        await waitUntilCondition { pipeline.answers[2].status == .completed }
        XCTAssertEqual(pipeline.visibleAnswers.map(\.id), [q3.id])
        XCTAssertEqual(pipeline.visibleAnswers.first?.english, "New answer")
    }

    func testInterviewModePreemptionCancelsQueuedOldJobs() async {
        let gate = AsyncGate()
        let client = FakeLLMClient(scripts: [
            [
                .delta("<use>general</use><sources>none</sources><zh>运行中</zh>"),
                .wait(gate)
            ],
            [generalAnswer(zh: "新回答", en: "New answer")]
        ])
        let pipeline = makePipeline(client: client, interviewMode: true)
        let running = makeJob(english: "Why one?")
        let queuedStatement1 = makeJob(kind: .statement, english: "Statement one.", chinese: "陈述一。")
        let queuedStatement2 = makeJob(kind: .statement, english: "Statement two.", chinese: "陈述二。")
        let newQuestion = makeJob(english: "Why three?")

        pipeline.enqueue(running)
        await waitUntilCondition {
            pipeline.answers.first?.status == .streaming && pipeline.runningJobID == running.id
        }
        pipeline.enqueue(queuedStatement1)
        pipeline.enqueue(queuedStatement2)
        XCTAssertEqual(pipeline.pendingJobCount, 2)

        pipeline.enqueue(newQuestion)
        await waitUntilCondition {
            pipeline.answers.count == 4 && pipeline.answers[3].status == .completed
        }
        XCTAssertEqual(pipeline.answers[0].status, .cancelled)
        XCTAssertEqual(pipeline.answers[1].status, .cancelled)
        XCTAssertEqual(pipeline.answers[2].status, .cancelled)
        XCTAssertEqual(pipeline.answers[3].status, .completed)
        XCTAssertEqual(pipeline.pendingJobCount, 0)
        XCTAssertEqual(pipeline.visibleAnswers.map(\.id), [newQuestion.id])
        XCTAssertEqual(client.requestCount, 2, "旧 queued 任务不调用 LLM")
        gate.open()
    }
}
