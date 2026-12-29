import XCTest
@testable import JingYi

private final class MetricsTestClock {
    var now: Date

    init(_ date: Date = Date(timeIntervalSince1970: 1_700_000_000)) {
        self.now = date
    }

    func advance(_ interval: TimeInterval) {
        now = now.addingTimeInterval(interval)
    }
}

@MainActor
final class AnswerMetricsTests: XCTestCase {

    private func makeJob(english: String = "What is ATP?", chinese: String = "什么是 ATP？") -> AnswerJob {
        AnswerJob(
            id: UUID(),
            kind: .question,
            targetEnglish: english,
            targetChinese: chinese,
            context: [],
            anchorCaptionIDs: [],
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
    }

    private func generalAnswer(zh: String, en: String) -> FakeLLMStep {
        .delta("<use>general</use><sources>none</sources><zh>\(zh)</zh><en>\(en)</en>")
    }

    func testSummaryAveragesMedianCacheHitRateAndTokens() {
        let records = [
            AnswerMetricRecord(
                timestamp: Date(timeIntervalSince1970: 1),
                retrievalHit: true,
                retrievalCandidateCount: 2,
                retrievalDuration: 0.01,
                sourceMode: "prepared",
                firstTokenLatency: 0.2,
                totalDuration: 1.0,
                promptTokens: 100,
                completionTokens: 20,
                promptCacheHitTokens: 40,
                answerCacheHit: false,
                failed: false,
                cancelled: false
            ),
            AnswerMetricRecord(
                timestamp: Date(timeIntervalSince1970: 2),
                retrievalHit: false,
                retrievalCandidateCount: 0,
                retrievalDuration: 0,
                sourceMode: "general",
                firstTokenLatency: 0.6,
                totalDuration: 2.0,
                promptTokens: 50,
                completionTokens: 10,
                promptCacheHitTokens: nil,
                answerCacheHit: true,
                failed: false,
                cancelled: false
            ),
            AnswerMetricRecord(
                timestamp: Date(timeIntervalSince1970: 3),
                retrievalHit: false,
                retrievalCandidateCount: 0,
                retrievalDuration: 0,
                sourceMode: "prepared",
                firstTokenLatency: nil,
                totalDuration: 0,
                promptTokens: nil,
                completionTokens: nil,
                promptCacheHitTokens: nil,
                answerCacheHit: false,
                failed: true,
                cancelled: false
            )
        ]
        let summary = AnswerMetricsSummary(records: records)
        XCTAssertEqual(summary.totalCount, 3)
        XCTAssertEqual(summary.sourceModeCounts["prepared"], 2)
        XCTAssertEqual(summary.sourceModeCounts["general"], 1)
        XCTAssertEqual(summary.averageFirstTokenLatency ?? -1, 0.4, accuracy: 0.0001)
        XCTAssertEqual(summary.medianFirstTokenLatency ?? -1, 0.4, accuracy: 0.0001)
        XCTAssertEqual(summary.averageTotalDuration ?? -1, 1.0, accuracy: 0.0001)
        XCTAssertEqual(summary.totalPromptTokens, 150)
        XCTAssertEqual(summary.totalCompletionTokens, 30)
        XCTAssertEqual(summary.totalPromptCacheHitTokens, 40)
        XCTAssertEqual(summary.answerCacheHitCount, 1)
        XCTAssertEqual(summary.answerCacheHitRate, 1.0 / 3.0, accuracy: 0.0001)

        let empty = AnswerMetricsSummary(records: [])
        XCTAssertEqual(empty.totalCount, 0)
        XCTAssertNil(empty.averageFirstTokenLatency)
        XCTAssertNil(empty.medianFirstTokenLatency)
        XCTAssertNil(empty.averageTotalDuration)
        XCTAssertEqual(empty.answerCacheHitRate, 0)
        XCTAssertEqual(empty.totalPromptTokens, 0)
    }

    func testMetricsStorePersistsJSONLAndSkipsCorruptLines() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("JingYiAnswerMetricsTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = AnswerMetricsStore(directory: directory)
        XCTAssertTrue(store.records.isEmpty)
        XCTAssertEqual(store.summary.totalCount, 0)

        let first = AnswerMetricRecord(
            timestamp: Date(timeIntervalSince1970: 10),
            retrievalHit: true,
            retrievalCandidateCount: 3,
            retrievalDuration: 0.05,
            sourceMode: "mixed",
            firstTokenLatency: 0.3,
            totalDuration: 1.2,
            promptTokens: 10,
            completionTokens: 4,
            promptCacheHitTokens: 2,
            answerCacheHit: false,
            failed: false,
            cancelled: false
        )
        let second = AnswerMetricRecord(
            timestamp: Date(timeIntervalSince1970: 20),
            sourceMode: "general",
            firstTokenLatency: nil,
            totalDuration: 0.01,
            answerCacheHit: true
        )
        store.record(first)
        store.record(second)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.fileURLForTesting.path))
        XCTAssertEqual(store.recentRecords(limit: 10).map(\.sourceMode), ["general", "mixed"])

        let jsonl = try String(contentsOf: store.fileURLForTesting, encoding: .utf8)
        XCTAssertEqual(jsonl.split(whereSeparator: { $0.isNewline }).count, 2)
        XCTAssertFalse(jsonl.contains("What is ATP?"))

        // 追加一行损坏 JSON，重新加载时应跳过坏行。
        let handle = try FileHandle(forWritingTo: store.fileURLForTesting)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("not-json\n".utf8))
        try handle.close()

        let reloaded = AnswerMetricsStore(directory: directory)
        XCTAssertEqual(reloaded.records.count, 2)
        XCTAssertEqual(reloaded.records[0].sourceMode, "mixed")
        XCTAssertEqual(reloaded.records[1].answerCacheHit, true)
        XCTAssertEqual(reloaded.summary.totalPromptTokens, 10)
    }

    func testPipelineRecordsFirstTokenLatencyRetrievalAndUsage() async {
        let gate = AsyncGate()
        let clock = MetricsTestClock()
        let client = FakeLLMClient(
            scripts: [[
                .wait(gate),
                generalAnswer(zh: "回答", en: "Answer")
            ]],
            usage: LLMUsage(promptTokens: 10, completionTokens: 5, promptCacheHitTokens: 3)
        )
        let hitChunk = makeTestChunk(
            id: "c1",
            documentTitle: "Doc",
            question: "What is ATP?",
            answerEn: "ATP is energy."
        )
        let hit = KnowledgeHit(chunk: hitChunk, fusedScore: 1.0, promptID: "P1")
        var records: [AnswerMetricRecord] = []
        let pipeline = AnswerPipeline(
            client: client,
            candidatesProvider: { _ in [hit] },
            retryDelay: 0,
            sleep: { _ in },
            now: { clock.now }
        )
        pipeline.onAnswerMetric = { records.append($0) }

        pipeline.enqueue(makeJob())
        await waitUntilCondition {
            pipeline.answers.first?.status == .streaming && client.requestCount == 1
        }
        clock.advance(0.5)
        gate.open()
        await waitUntilCondition { pipeline.answers.first?.status == .completed }

        XCTAssertEqual(records.count, 1)
        let record = records[0]
        XCTAssertTrue(record.retrievalHit)
        XCTAssertEqual(record.retrievalCandidateCount, 1)
        XCTAssertEqual(record.sourceMode, "general")
        XCTAssertEqual(record.firstTokenLatency ?? -1, 0.5, accuracy: 0.0001)
        XCTAssertEqual(record.totalDuration, 0.5, accuracy: 0.0001)
        XCTAssertEqual(record.promptTokens, 10)
        XCTAssertEqual(record.completionTokens, 5)
        XCTAssertEqual(record.promptCacheHitTokens, 3)
        XCTAssertFalse(record.answerCacheHit)
        XCTAssertFalse(record.failed)
        XCTAssertFalse(record.cancelled)
    }

    func testPipelineRecordsFailureAndCancellation() async {
        let failureClient = FakeLLMClient(scripts: [[.fail(.invalidResponse)]])
        var failureRecords: [AnswerMetricRecord] = []
        let failurePipeline = AnswerPipeline(client: failureClient, retryDelay: 0, sleep: { _ in })
        failurePipeline.onAnswerMetric = { failureRecords.append($0) }
        failurePipeline.enqueue(makeJob())
        await waitUntilCondition { failurePipeline.answers.first?.status == .failed }
        XCTAssertEqual(failureRecords.count, 1)
        XCTAssertTrue(failureRecords[0].failed)
        XCTAssertFalse(failureRecords[0].cancelled)
        XCTAssertNil(failureRecords[0].firstTokenLatency)
        XCTAssertNil(failureRecords[0].promptTokens)

        let gate = AsyncGate()
        let cancelClient = FakeLLMClient(scripts: [[
            .delta("<use>general</use><sources>none</sources><zh>半成品</zh>"),
            .wait(gate)
        ]])
        var cancelRecords: [AnswerMetricRecord] = []
        let cancelPipeline = AnswerPipeline(client: cancelClient, retryDelay: 0, sleep: { _ in })
        cancelPipeline.onAnswerMetric = { cancelRecords.append($0) }
        cancelPipeline.enqueue(makeJob())
        await waitUntilCondition {
            cancelPipeline.answers.first?.status == .streaming &&
            cancelPipeline.answers.first?.chinese == "半成品"
        }
        cancelPipeline.cancelAllForSuspend()
        XCTAssertEqual(cancelRecords.count, 1)
        XCTAssertTrue(cancelRecords[0].cancelled)
        XCTAssertFalse(cancelRecords[0].failed)
        XCTAssertTrue(cancelPipeline.visibleAnswers.isEmpty)
        gate.open()
    }
}
