"""Static verification for interview mode / embedding cache / parallel retrieval / answer cache / metrics.

Static only: does NOT compile or run Swift/XCTest; does NOT connect to any network.
Checks:
  1. Required new files exist.
  2. Interview mode config / settings / aggregator / coordinator / pipeline preemption tokens.
  3. Embedding cache + knowledgeVersion + SemanticIndex/PreparedRetriever cache tokens.
  4. BM25 centralized weights + parallel retrieval tokens.
  5. Answer cache LRU/key/promptVersion/pipeline integration tokens.
  6. LLM usage parsing + stream_options + streamEvents tokens; existing model params preserved.
  7. Answer metrics record/store/pipeline metrics/UsageStatisticsView tokens.
  8. Required test methods exist; total Swift test count grew.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
PASS: list[str] = []
FAIL: list[str] = []


def check(name: str, condition: bool, detail: str = "") -> None:
    if condition:
        PASS.append(name)
        print(f"PASS  {name}")
    else:
        FAIL.append(name)
        print(f"FAIL  {name}" + (f" — {detail}" if detail else ""))


def read(path: Path) -> str:
    return path.read_text(encoding="utf-8")


REQUIRED = [
    ROOT / "JingYi/Config/AppConfig.swift",
    ROOT / "JingYi/App/AppModel.swift",
    ROOT / "JingYi/Session/ParagraphAggregator.swift",
    ROOT / "JingYi/Session/AutoSessionCoordinator.swift",
    ROOT / "JingYi/AI/AnswerPipeline.swift",
    ROOT / "JingYi/AI/AnswerCache.swift",
    ROOT / "JingYi/AI/AnswerMetrics.swift",
    ROOT / "JingYi/AI/LLMClient.swift",
    ROOT / "JingYi/AI/SSEDecoder.swift",
    ROOT / "JingYi/Knowledge/EmbeddingCache.swift",
    ROOT / "JingYi/Knowledge/SemanticIndex.swift",
    ROOT / "JingYi/Knowledge/BM25Index.swift",
    ROOT / "JingYi/Knowledge/PreparedRetriever.swift",
    ROOT / "JingYi/Knowledge/KnowledgeStore.swift",
    ROOT / "JingYi/UI/Settings/SettingsHomeView.swift",
    ROOT / "JingYi/UI/Settings/UsageStatisticsView.swift",
    ROOT / "JingYiTests/AnswerCacheTests.swift",
    ROOT / "JingYiTests/AnswerMetricsTests.swift",
    ROOT / "JingYiTests/EmbeddingCacheTests.swift",
]
check("required feature files exist", all(path.exists() for path in REQUIRED))

config = read(REQUIRED[0])
app_model = read(REQUIRED[1])
aggregator = read(REQUIRED[2])
coordinator = read(REQUIRED[3])
pipeline = read(REQUIRED[4])
answer_cache = read(REQUIRED[5])
metrics = read(REQUIRED[6])
llm = read(REQUIRED[7])
sse = read(REQUIRED[8])
embedding_cache = read(REQUIRED[9])
semantic = read(REQUIRED[10])
bm25 = read(REQUIRED[11])
retriever = read(REQUIRED[12])
store = read(REQUIRED[13])
settings = read(REQUIRED[14])
stats_view = read(REQUIRED[15])

# ---- 1. Interview mode ----
check(
    "AppConfig/AppModel persist interviewMode and include in runtime snapshot",
    all(token in config for token in (
        "var interviewMode: Bool = false",
        "case interviewMode",
        "interviewMode: try container.decodeIfPresent(Bool.self, forKey: .interviewMode) ?? false",
        "try container.encode(interviewMode, forKey: .interviewMode)",
    ))
    and all(token in app_model for token in (
        "var interviewMode: Bool",
        "func setInterviewMode(_ enabled: Bool)",
        "try configStore.update { $0.interviewMode = enabled }",
        "let interviewMode: Bool",
        "interviewMode: config.interviewMode",
        "newCoordinator.pipeline.onAnswerMetric",
    )),
)

check(
    "SettingsHomeView exposes interview mode toggle/explanation and usage statistics link",
    all(token in settings for token in (
        'Section("面试模式")',
        'Toggle("面试模式"',
        "model.interviewMode",
        "model.setInterviewMode",
        "只自动回答最终问句",
        "陈述不生成回答，但字幕照常显示",
        "新的最终问句到来时取消正在生成或排队的旧回答并立即回答新问题",
        "课堂模式",
        'NavigationLink("运行统计")',
        "UsageStatisticsView(store: model.metricsStore)",
    )),
)

check(
    "ParagraphAggregator skips statement proposals in interview mode but keeps history",
    "var interviewMode: Bool = false" in aggregator
    and "else if !interviewMode" in aggregator
    and "handleStatement(segment)" in aggregator
    and "finalHistory.append(segment)" in aggregator,
)

check(
    "AutoSessionCoordinator wires interviewMode/cache/knowledgeVersion and exposes interviewMode",
    all(token in coordinator for token in (
        "let interviewMode: Bool",
        "self.aggregator.interviewMode = interviewMode",
        "interviewMode: interviewMode",
        "answerCacheEnvironmentProvider",
        "knowledgeVersionProvider",
        "now: now",
    )),
)

check(
    "AnswerPipeline interview-mode preemption + generation/jobID guards",
    all(token in pipeline for token in (
        "let interviewMode: Bool",
        "if interviewMode, job.kind == .question {",
        "private func preemptForNewQuestion()",
        "workerGeneration &+= 1",
        "workerTask?.cancel()",
        "let pendingJobs = queue.removeAll()",
        "markCancelled(runningID)",
        "private func isActive(_ jobID: UUID, generation: UInt64) -> Bool",
        "workerGeneration == generation && runningJobID == jobID",
        "await run(job, generation: generation)",
        "guard isActive(job.id, generation: generation) else { return }",
        "displayedAnswerID",
    )),
)

# ---- 2. Embedding cache ----
check(
    "EmbeddingCacheFile has algorithm/embedder/knowledgeVersion + FNV-1a textHash",
    all(token in embedding_cache for token in (
        "struct CachedEmbedding: Codable, Equatable, Sendable",
        "struct EmbeddingCacheFile: Codable, Equatable, Sendable",
        'static let currentAlgorithmVersion = "semantic-index-v1"',
        "func isValid(embedderIdentifier: String, knowledgeVersion: String) -> Bool",
        "algorithmVersion == Self.currentAlgorithmVersion",
        "static func textHash(for text: String) -> String",
        "hash &* 0x0000_0100_0000_01b3",
    )),
)

check(
    "SemanticIndex reuses cached vectors by textHash and exposes cacheEntries",
    all(token in semantic for token in (
        "static let cacheAlgorithmVersion = EmbeddingCacheFile.currentAlgorithmVersion",
        "let cacheEntries: [String: CachedEmbedding]",
        "cachedEmbeddings: [String: CachedEmbedding] = [:]",
        "if let cached = cachedEmbeddings[chunk.id],",
        "cached.textHash == hash",
        "builtCache[chunk.id] = cached",
        "builtCache[chunk.id] = CachedEmbedding(textHash: hash, vector: vector)",
    )),
)

check(
    "KnowledgeStore knowledgeVersion + embedding cache load/atomic write",
    all(token in store for token in (
        'static let embeddingCacheFileName = EmbeddingCacheFile.fileName',
        "private(set) var knowledgeVersion: String = \"0\"",
        "var knowledgeVersion: String",
        "static func nextKnowledgeVersion(from current: String) -> String",
        "let newVersion = Self.nextKnowledgeVersion(from: knowledgeVersion)",
        "loadValidEmbeddingCache(",
        "cache.isValid(embedderIdentifier: embedderIdentifier, knowledgeVersion: knowledgeVersion)",
        "writeEmbeddingCache(",
        "options: .atomic",
        "self.knowledgeVersion = newVersion",
    )),
)

# ---- 3. BM25 + parallel ----
check(
    "BM25FieldWeights centralize field weights and BM25 uses them deterministically",
    all(token in bm25 for token in (
        "struct BM25FieldWeights: Equatable, Sendable",
        "var question: Double = 3.0",
        "var aliases: Double = 2.5",
        "var keywords: Double = 2.0",
        "var title: Double = 1.5",
        "var body: Double = 1.0",
        "static let `default` = BM25FieldWeights()",
        "static let weights = BM25FieldWeights.default",
        "weight: weights.question",
        "weight: weights.aliases",
        "weight: weights.keywords",
        "weight: weights.title",
        "weight: weights.body",
        "if lhs.score != rhs.score {",
        "return lhs.chunkID < rhs.chunkID",
    )),
)

check(
    "PreparedRetriever runs BM25 and semantic in parallel and keeps RRF/top8/6000",
    all(token in retriever for token in (
        "private final class PreparedRetrievalResultBox",
        "DispatchGroup()",
        "DispatchQueue.global(qos: .userInitiated)",
        "group.wait()",
        "let (lexicalHits, semanticHits) = resultBox.values()",
        "static let topK = 8",
        "static let maxTotalChars = 6000",
        "static let maxCandidateChars = 1500",
        "static let rrfK = 60.0",
        "static let lexicalLimit = 12",
        "static let semanticLimit = 12",
        "retrieve(query: String, semanticQuery: String? = nil)",
        "cachedEmbeddings: [String: CachedEmbedding] = [:]",
        "var embeddingCacheEntries: [String: CachedEmbedding]",
    ))
    and "retriever.retrieve(query: query, semanticQuery: english)" in store
    and ".joined(separator: \"\\n\")" in store,
)

# ---- 4. Answer cache ----
check(
    "AnswerCache LRU + key includes normalized targets/knowledgeVersion/model/baseURL/promptVersion/context",
    all(token in answer_cache for token in (
        "struct AnswerCacheEnvironment: Equatable, Sendable",
        "struct CachedAnswer: Equatable, Sendable",
        "final class AnswerCache",
        "static let defaultCapacity = 64",
        "func get(_ key: String) -> CachedAnswer?",
        "func set(_ key: String, value: CachedAnswer)",
        "storage.removeValue(forKey: oldest)",
        "enum AnswerCacheKeyBuilder",
        "RuntimeTextNormalizer.normalize(job.targetEnglish)",
        "RuntimeTextNormalizer.normalize(job.targetChinese)",
        "normalizedContextDigest(job.context)",
        "knowledgeVersion",
        "environment.model",
        "environment.baseURL",
        "environment.promptVersion",
    ))
    and 'static let promptVersion = "jp-2026-12-30-spoken-direct-v1"' in read(ROOT / "JingYi/AI/AnswerPromptBuilder.swift"),
)

check(
    "AnswerPipeline uses answer cache for completed answers and skips retrieval/LLM on hit",
    all(token in pipeline for token in (
        "private let answerCache: AnswerCache",
        "answerCacheEnvironmentProvider: @escaping @MainActor () -> AnswerCacheEnvironment? = { nil }",
        "knowledgeVersionProvider: @escaping @MainActor () -> String = { \"0\" }",
        "if let key = cacheKey, let cached = answerCache.get(key)",
        "context.answerCacheHit = true",
        "applyFinal(parsed, to: job.id, forceReplace: true)",
        "answerCache.set(key, value: CachedAnswer(",
        "forceReplace: Bool = false",
    )),
)

# ---- 5. LLM usage + metrics ----
check(
    "LLMUsage/SSEDecoder parse usage with prompt_cache_hit_tokens and nil for missing",
    all(token in sse for token in (
        "struct LLMUsage: Codable, Equatable, Sendable",
        "let promptTokens: Int?",
        "let completionTokens: Int?",
        "let promptCacheHitTokens: Int?",
        "case usage(LLMUsage)",
        "private static func parseUsage(from object: [String: Any]) -> LLMUsage?",
        'usage["prompt_tokens"]',
        'usage["completion_tokens"]',
        'usage["prompt_cache_hit_tokens"]',
        'usage["prompt_tokens_details"]',
        'details["cached_tokens"]',
        "guard prompt != nil || completion != nil || cacheHit != nil else { return nil }",
    )),
)

check(
    "LLMClient streamEvents + DeepSeek-only stream_options keeps model parameters",
    all(token in llm for token in (
        "struct LLMStreamOptions: Encodable, Equatable, Sendable",
        "let streamOptions: LLMStreamOptions?",
        "case streamOptions = \"stream_options\"",
        "return host == \"api.deepseek.com\" ? LLMStreamOptions(includeUsage: true) : nil",
        "case includeUsage = \"include_usage\"",
        "enum LLMStreamEvent: Equatable, Sendable",
        "func streamEvents(messages: [ChatMessage]) -> AsyncThrowingStream<LLMStreamEvent, Error>",
        "for try await event in self.streamEvents(messages: messages)",
        "continuation.yield(.usage(usage))",
        "temperature: configuration.temperature",
        "maxTokens: configuration.maxTokens",
        "stream: true",
        "static let thinkingDisabledModels: Set<String> = [\"deepseek-flash\", \"deepseek-v4-pro\"]",
    )),
)

check(
    "AnswerMetricRecord is redacted and pipeline records retrieval/latency/usage/cache/failure/cancel",
    all(token in metrics for token in (
        "struct AnswerMetricRecord: Codable, Equatable, Sendable",
        "let retrievalHit: Bool",
        "let retrievalCandidateCount: Int",
        "let retrievalDuration: TimeInterval",
        "let sourceMode: String?",
        "let firstTokenLatency: TimeInterval?",
        "let totalDuration: TimeInterval",
        "let promptTokens: Int?",
        "let completionTokens: Int?",
        "let promptCacheHitTokens: Int?",
        "let answerCacheHit: Bool",
        "let failed: Bool",
        "let cancelled: Bool",
        "struct AnswerMetricsSummary: Equatable, Sendable",
        "final class AnswerMetricsStore",
        'static let fileName = "answer-metrics.jsonl"',
        "func record(_ record: AnswerMetricRecord)",
        "func reload()",
        "func recentRecords(limit: Int = 50)",
    ))
    and all(token in pipeline for token in (
        "var onAnswerMetric: (@MainActor (AnswerMetricRecord) -> Void)?",
        "private struct MetricContext",
        "let retrievalStart = now()",
        "context.firstTokenLatency = max(0, now().timeIntervalSince(requestStartedAt))",
        "context.usage = usage",
        "private func finishMetric(for id: UUID, sourceMode: String?, failed: Bool, cancelled: Bool)",
        "guard recordedMetricIDs.insert(id).inserted else { return }",
        "onAnswerMetric?(record)",
    )),
)

check(
    "UsageStatisticsView shows empty state and summary/recent records",
    all(token in stats_view for token in (
        "struct UsageStatisticsView: View",
        "let store: AnswerMetricsStore",
        "暂无运行统计记录",
        "平均首字延迟",
        "中位首字延迟",
        "平均总耗时",
        "累计 prompt_tokens",
        "累计 completion_tokens",
        "累计 prompt_cache_hit_tokens",
        "Answer 缓存命中率",
        "来源模式",
        "最近记录",
    )),
)

# ---- required tests ----
def has_test(rel: str, name: str) -> bool:
    return f"func {name}(" in read(ROOT / rel)


required_tests = [
    ("JingYiTests/AppConfigStoreTests.swift", "testInterviewModeDefaultsFalseRoundTripsAndDecodesMissingAsFalse"),
    ("JingYiTests/AppModelTests.swift", "testSetInterviewModePersistsAndRebuildsCoordinatorWithInterviewMode"),
    ("JingYiTests/ParagraphAggregatorTests.swift", "testInterviewModeSkipsStatementProposalButKeepsHistoryAsQuestionContext"),
    ("JingYiTests/AutoSessionCoordinatorTests.swift", "testInterviewModeSkipsStatementAnswersButKeepsCaptionsAndAnswersQuestions"),
    ("JingYiTests/AutoSessionCoordinatorTests.swift", "testInterviewModeFinalQuestionPreemptsStreamingButPartialDoesNot"),
    ("JingYiTests/AnswerPipelineTests.swift", "testInterviewModeNewQuestionPreemptsStreamingAndOldPartialHidden"),
    ("JingYiTests/AnswerPipelineTests.swift", "testInterviewModePreemptionCancelsQueuedOldJobs"),
    ("JingYiTests/EmbeddingCacheTests.swift", "testRecreatedStoreReusesPersistedEmbeddingsWithoutRebuilding"),
    ("JingYiTests/EmbeddingCacheTests.swift", "testContentChangeInvalidatesOldEmbeddingsAndRebuilds"),
    ("JingYiTests/EmbeddingCacheTests.swift", "testEmbeddingCacheInvalidWhenAlgorithmOrEmbedderOrVersionChanges"),
    ("JingYiTests/SemanticIndexTests.swift", "testCachedEmbeddingsReusedWhenTextHashMatchesAndInvalidatedOnMismatch"),
    ("JingYiTests/BM25IndexTests.swift", "testChineseAliasAndKeywordHit"),
    ("JingYiTests/BM25IndexTests.swift", "testFieldWeightsQuestionAliasKeywordTitleAboveAnswer"),
    ("JingYiTests/PreparedRetrieverTests.swift", "testBM25AndSemanticRunInParallelAndFuseDeterministically"),
    ("JingYiTests/AnswerCacheTests.swift", "testLRUEvictsLeastRecentlyUsedAndPromotesOnGet"),
    ("JingYiTests/AnswerCacheTests.swift", "testKeyNormalizesCasePunctuationAndWhitespace"),
    ("JingYiTests/AnswerCacheTests.swift", "testKeyChangesWithContextKindKnowledgeVersionAndEnvironment"),
    ("JingYiTests/AnswerCacheTests.swift", "testAnswerCacheHitCreatesNewCompletedAnswerAndSkipsLLM"),
    ("JingYiTests/AnswerCacheTests.swift", "testAnswerCacheMissesOnDifferentContextAndKnowledgeVersion"),
    ("JingYiTests/AnswerCacheTests.swift", "testFailedAnswerIsNotCached"),
    ("JingYiTests/AnswerCacheTests.swift", "testCancelledOrStreamingAnswerIsNotCached"),
    ("JingYiTests/SSEDecoderTests.swift", "testUsageParsingIncludesPromptCacheHitTokens"),
    ("JingYiTests/SSEDecoderTests.swift", "testUsageParsingFallsBackToPromptTokensDetailsCachedTokensAndKeepsMissingNil"),
    ("JingYiTests/LLMClientTests.swift", "testRequestBuilderStreamOptionsOnlyForDeepSeekHostAndPreservesParams"),
    ("JingYiTests/LLMClientTests.swift", "testStreamEventsParsesUsageWithPromptCacheHitTokens"),
    ("JingYiTests/AnswerMetricsTests.swift", "testSummaryAveragesMedianCacheHitRateAndTokens"),
    ("JingYiTests/AnswerMetricsTests.swift", "testMetricsStorePersistsJSONLAndSkipsCorruptLines"),
    ("JingYiTests/AnswerMetricsTests.swift", "testPipelineRecordsFirstTokenLatencyRetrievalAndUsage"),
    ("JingYiTests/AnswerMetricsTests.swift", "testPipelineRecordsFailureAndCancellation"),
]
missing_tests = [f"{rel}: {name}" for rel, name in required_tests if not has_test(rel, name)]
check("required new test methods exist", not missing_tests, repr(missing_tests))

all_test_methods = 0
for path in (ROOT / "JingYiTests").rglob("*.swift"):
    all_test_methods += len(re.findall(r"\bfunc\s+test[A-Za-z0-9_]+\s*\(", read(path)))
check(
    "total Swift test method count grew to at least 525",
    all_test_methods >= 525,
    f"found {all_test_methods}",
)

# Existing behavior preserved
check(
    "existing display/font/layout/exit/spoken-answer/echo features remain in place",
    "scaledFontSize" in read(ROOT / "JingYi/UI/Display/DisplayStyle.swift")
    and "0.45" in read(ROOT / "JingYi/UI/Display/StageLayout.swift")
    and "StageLayout.captionExtent" in read(ROOT / "JingYi/UI/Runtime/SubtitleStageView.swift")
    and "AnswerPresentation.usableBody" in read(ROOT / "JingYi/UI/Runtime/AIAnswerColumn.swift")
    and "answerReadProgress" in coordinator
    and "echoProgress(captionEnglish: english, answerEnglish: current.english)" in coordinator
    and "退出程序" in settings
    and "exitApplication()" in app_model,
)

print()
print(f"{len(PASS)} passed, {len(FAIL)} failed (Swift test methods discovered: {all_test_methods})")
if FAIL:
    print("FAILED CHECKS:")
    for name in FAIL:
        print(f"  - {name}")
    sys.exit(1)
print("ALL INTERVIEW MODE / INSIGHTS STATIC CHECKS PASSED (static only; Xcode build / XCTest NOT run)")
