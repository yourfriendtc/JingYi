import XCTest
@testable import JingYi

@MainActor
final class AnswerCacheTests: XCTestCase {

    private func makeJob(
        english: String = "What is ATP?",
        chinese: String = "什么是 ATP？",
        kind: AnswerKind = .question,
        context: [ContextCaption] = []
    ) -> AnswerJob {
        AnswerJob(
            id: UUID(),
            kind: kind,
            targetEnglish: english,
            targetChinese: chinese,
            context: context,
            anchorCaptionIDs: [],
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
    }

    private func generalAnswer(zh: String, en: String) -> FakeLLMStep {
        .delta("<use>general</use><sources>none</sources><zh>\(zh)</zh><en>\(en)</en>")
    }

    private func makePipeline(
        client: FakeLLMClient,
        cache: AnswerCache = AnswerCache(),
        environment: AnswerCacheEnvironment? = nil,
        knowledgeVersion: @escaping @MainActor () -> String = { "v1" },
        metrics: @escaping @MainActor (AnswerMetricRecord) -> Void = { _ in }
    ) -> AnswerPipeline {
        let pipeline = AnswerPipeline(
            client: client,
            retryDelay: 0,
            sleep: { _ in },
            answerCache: cache,
            answerCacheEnvironmentProvider: { environment },
            knowledgeVersionProvider: knowledgeVersion
        )
        pipeline.onAnswerMetric = metrics
        return pipeline
    }

    func testLRUEvictsLeastRecentlyUsedAndPromotesOnGet() {
        let cache = AnswerCache(capacity: 2)
        let a = CachedAnswer(chinese: "甲", english: "A", mode: .general, sourceTitles: [])
        let b = CachedAnswer(chinese: "乙", english: "B", mode: .general, sourceTitles: [])
        let c = CachedAnswer(chinese: "丙", english: "C", mode: .general, sourceTitles: [])
        cache.set("a", value: a)
        cache.set("b", value: b)
        XCTAssertEqual(cache.get("a"), a)
        cache.set("c", value: c)
        XCTAssertEqual(cache.count, 2)
        XCTAssertNil(cache.get("b"))
        XCTAssertEqual(cache.get("a"), a)
        XCTAssertEqual(cache.get("c"), c)
    }

    func testKeyNormalizesCasePunctuationAndWhitespace() {
        let env = AnswerCacheEnvironment(model: "deepseek-flash", baseURL: "https://api.deepseek.com", promptVersion: "p1")
        let job1 = makeJob(english: "What is ATP?", chinese: "什么是 ATP？")
        let job2 = makeJob(english: "  what is atp  ", chinese: "什么是 atp")
        XCTAssertEqual(
            AnswerCacheKeyBuilder.key(job: job1, knowledgeVersion: "v1", environment: env),
            AnswerCacheKeyBuilder.key(job: job2, knowledgeVersion: "v1", environment: env)
        )
    }

    func testKeyChangesWithContextKindKnowledgeVersionAndEnvironment() {
        let env = AnswerCacheEnvironment(model: "deepseek-flash", baseURL: "https://api.deepseek.com", promptVersion: "p1")
        let base = makeJob()
        let baseKey = AnswerCacheKeyBuilder.key(job: base, knowledgeVersion: "v1", environment: env)

        let withContext = makeJob(context: [ContextCaption(english: "Earlier sentence.", chinese: "上一句。")])
        XCTAssertNotEqual(baseKey, AnswerCacheKeyBuilder.key(job: withContext, knowledgeVersion: "v1", environment: env))
        let differentContext = makeJob(context: [ContextCaption(english: "Another sentence.", chinese: "另一句。")])
        XCTAssertNotEqual(
            AnswerCacheKeyBuilder.key(job: withContext, knowledgeVersion: "v1", environment: env),
            AnswerCacheKeyBuilder.key(job: differentContext, knowledgeVersion: "v1", environment: env)
        )
        let statement = makeJob(kind: .statement)
        XCTAssertNotEqual(baseKey, AnswerCacheKeyBuilder.key(job: statement, knowledgeVersion: "v1", environment: env))
        XCTAssertNotEqual(baseKey, AnswerCacheKeyBuilder.key(job: base, knowledgeVersion: "v2", environment: env))

        let otherModel = AnswerCacheEnvironment(model: "deepseek-v4-pro", baseURL: env.baseURL, promptVersion: env.promptVersion)
        let otherBaseURL = AnswerCacheEnvironment(model: env.model, baseURL: "https://llm.example.com", promptVersion: env.promptVersion)
        let otherPrompt = AnswerCacheEnvironment(model: env.model, baseURL: env.baseURL, promptVersion: "p2")
        for other in [otherModel, otherBaseURL, otherPrompt] {
            XCTAssertNotEqual(baseKey, AnswerCacheKeyBuilder.key(job: base, knowledgeVersion: "v1", environment: other))
        }
    }

    func testAnswerCacheHitCreatesNewCompletedAnswerAndSkipsLLM() async {
        let client = FakeLLMClient(scripts: [
            [generalAnswer(zh: "中文回答", en: "English answer")]
        ])
        let env = AnswerCacheEnvironment(
            model: "deepseek-flash",
            baseURL: "https://api.deepseek.com",
            promptVersion: AnswerPromptBuilder.promptVersion
        )
        var metrics: [AnswerMetricRecord] = []
        let pipeline = makePipeline(
            client: client,
            environment: env,
            metrics: { metrics.append($0) }
        )

        let first = makeJob(english: "What is ATP?", chinese: "什么是 ATP？")
        pipeline.enqueue(first)
        await waitUntilCondition { pipeline.answers.first?.status == .completed }
        XCTAssertEqual(client.requestCount, 1)
        let firstAnswer = pipeline.answers[0]

        let second = makeJob(english: "what is atp", chinese: "什么是 atp")
        pipeline.enqueue(second)
        await waitUntilCondition {
            pipeline.answers.count == 2 && pipeline.answers[1].status == .completed
        }
        XCTAssertEqual(client.requestCount, 1, "缓存命中必须跳过 LLM")
        let secondAnswer = pipeline.answers[1]
        XCTAssertEqual(secondAnswer.id, second.id)
        XCTAssertNotEqual(secondAnswer.id, firstAnswer.id)
        XCTAssertEqual(secondAnswer.chinese, firstAnswer.chinese)
        XCTAssertEqual(secondAnswer.english, firstAnswer.english)
        XCTAssertEqual(secondAnswer.mode, firstAnswer.mode)
        XCTAssertEqual(secondAnswer.sourceTitles, firstAnswer.sourceTitles)
        XCTAssertEqual(pipeline.visibleAnswers.map(\.id), [second.id], "缓存命中直接显示新 completed 答案")
        XCTAssertEqual(metrics.last?.answerCacheHit, true)
        XCTAssertEqual(metrics.last?.firstTokenLatency, nil)
        XCTAssertEqual(metrics.last?.promptTokens, nil)
    }

    func testAnswerCacheMissesOnDifferentContextAndKnowledgeVersion() async {
        let client = FakeLLMClient(scripts: [
            [generalAnswer(zh: "一", en: "One")],
            [generalAnswer(zh: "二", en: "Two")],
            [generalAnswer(zh: "三", en: "Three")]
        ])
        let env = AnswerCacheEnvironment(model: "deepseek-flash", baseURL: "https://api.deepseek.com", promptVersion: "p1")
        var version = "v1"
        var metrics: [AnswerMetricRecord] = []
        let pipeline = makePipeline(
            client: client,
            environment: env,
            knowledgeVersion: { version },
            metrics: { metrics.append($0) }
        )

        pipeline.enqueue(makeJob())
        await waitUntilCondition { pipeline.answers.first?.status == .completed }

        pipeline.enqueue(makeJob(context: [ContextCaption(english: "Different context.", chinese: "不同上下文。")]))
        await waitUntilCondition { pipeline.answers.count == 2 && pipeline.answers[1].status == .completed }
        XCTAssertEqual(client.requestCount, 2, "上下文不同不命中缓存")
        XCTAssertEqual(metrics.last?.answerCacheHit, false)

        version = "v2"
        pipeline.enqueue(makeJob(context: [ContextCaption(english: "Different context.", chinese: "不同上下文。")]))
        await waitUntilCondition { pipeline.answers.count == 3 && pipeline.answers[2].status == .completed }
        XCTAssertEqual(client.requestCount, 3, "知识版本变化后旧缓存失效")
        XCTAssertEqual(metrics.last?.answerCacheHit, false)
    }

    func testFailedAnswerIsNotCached() async {
        let client = FakeLLMClient(scripts: [
            [.fail(.invalidResponse)],
            [generalAnswer(zh: "成功回答", en: "Success")]
        ])
        let env = AnswerCacheEnvironment(model: "deepseek-flash", baseURL: "https://api.deepseek.com", promptVersion: "p1")
        var metrics: [AnswerMetricRecord] = []
        let pipeline = makePipeline(client: client, environment: env, metrics: { metrics.append($0) })

        pipeline.enqueue(makeJob())
        await waitUntilCondition { pipeline.answers.first?.status == .failed }
        XCTAssertEqual(metrics.last?.failed, true)

        pipeline.enqueue(makeJob())
        await waitUntilCondition { pipeline.answers.count == 2 && pipeline.answers[1].status == .completed }
        XCTAssertEqual(client.requestCount, 2, "失败不写缓存，同题重新请求")
        XCTAssertEqual(metrics.last?.answerCacheHit, false)
    }

    func testCancelledOrStreamingAnswerIsNotCached() async {
        let gate = AsyncGate()
        let client = FakeLLMClient(scripts: [
            [
                .delta("<use>general</use><sources>none</sources><zh>半成品</zh>"),
                .wait(gate)
            ],
            [generalAnswer(zh: "完成回答", en: "Finished")]
        ])
        let env = AnswerCacheEnvironment(model: "deepseek-flash", baseURL: "https://api.deepseek.com", promptVersion: "p1")
        var metrics: [AnswerMetricRecord] = []
        let pipeline = makePipeline(client: client, environment: env, metrics: { metrics.append($0) })

        pipeline.enqueue(makeJob())
        await waitUntilCondition {
            pipeline.answers.first?.status == .streaming && pipeline.answers.first?.chinese == "半成品"
        }
        pipeline.cancelAllForSuspend()
        XCTAssertEqual(pipeline.answers.first?.status, .cancelled)

        pipeline.enqueue(makeJob())
        await waitUntilCondition {
            pipeline.answers.count == 2 && pipeline.answers[1].status == .completed
        }
        XCTAssertEqual(client.requestCount, 2, "streaming/cancelled 不得写入缓存")
        XCTAssertEqual(metrics.last?.answerCacheHit, false)
        gate.open()
    }
}
