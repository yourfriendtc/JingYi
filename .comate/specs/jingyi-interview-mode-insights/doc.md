# 面试模式、持久化向量缓存、并行检索、答案缓存与运行统计（jingyi-interview-mode-insights）

## 0. 范围与不变量

本轮实现用户要求的 5 项改进，**不改变**：
- 翻译方案（讯飞 V2 适配器/协议/参数不变）；
- DeepSeek 默认模型 `deepseek-flash`、`thinking: {"type":"disabled"}`、`temperature 0.2`、`max_tokens 800`、`stream true`；
- 不增加任何额外的相关性判断 LLM 调用；
- 只显示 `.completed` 最终答案（无 completed 时 failed 兜底）；中文比英文小 2 号（30/28、25/23）；横竖屏字幕 45% / 回答 55%；第一人称回答；答案回声/60 秒重复问题抑制；退出程序按钮；退出设置后重建会话；输入增益；既有测试。

新增规则仅在明确条件下生效，默认行为与原课堂模式一致。

---

## 1. 面试模式（`interviewMode`）

### 1.1 配置与设置页入口
- `AppConfig` 新增 `var interviewMode: Bool = false`（CodingKeys、init、decodeIfPresent ?? false、encode、sanitized 保留）。
- `AppModel`：
  - 派生 `var interviewMode: Bool { configStore.config.interviewMode }`；
  - `func setInterviewMode(_ enabled: Bool)`：`configStore.update { $0.interviewMode = enabled }`，失败写 `settingsNotice = "面试模式保存失败，请稍后重试"`，成功清空 notice；
  - `RuntimeConfigSnapshot` 增加 `let interviewMode: Bool`（进入运行态时取 `config.interviewMode`），`enterRuntime()` 创建 `AutoSessionCoordinator(interviewMode: config.interviewMode, ...)`；切换开关后下次进入运行态（已有 `stopRuntimeComponents` + 完整重建）使用新值；
  - `AutoSessionCoordinator` 暴露 `let interviewMode: Bool` 供测试与行为验证。
- `SettingsHomeView` 在「状态摘要」下方新增可见 Section「面试模式」：
  - `Toggle("面试模式", isOn: Binding(get: { model.interviewMode }, set: { model.setInterviewMode($0) }))`
  - 简短说明：
    - 开：只自动回答最终问句；陈述不生成回答，但字幕照常显示；新的最终问句到来时取消正在生成或排队的旧回答并立即回答新问题。
    - 关：课堂模式（陈述自动解释；新问题不抢占当前回答）。
  - **最终回复需明确告知：设置首页「面试模式」Section 的开关（位于状态摘要与麦克风之间）。**

### 1.2 `ParagraphAggregator`
- 新增可变属性 `var interviewMode: Bool = false`（由 coordinator 创建后设置，避免破坏既有构造静态断言）。
- `ingest(_ segment:)`：
  - final、新 id 仍写入 `finalHistory`/`seenFinalIDs`（保证字幕与问句上下文历史完整）；
  - 问句仍 `emitQuestion`；
  - 陈述在 `interviewMode == true` 时直接返回，不进入 pending、不安排 flush 计时器、不回调 onProposal → 不创建 statement AnswerJob；
  - `interviewMode == false` 时保持原 `handleStatement` 逻辑。
- 字幕显示由 `AutoSessionCoordinator.captions` 负责，不受影响。

### 1.3 `AnswerPipeline` 面试模式抢占
- `AnswerPipeline` 新增 `let interviewMode: Bool`（init 参数默认 false）。
- `enqueue(_ job:)`：
  - 当 `interviewMode && job.kind == .question` 时，先执行 `preemptForNewQuestion()`：
    1. `workerGeneration &+= 1`；
    2. `workerTask?.cancel()`；`workerTask = nil`；
    3. 取出 `queue.removeAll()` 的全部旧 pending（旧 QUESTION / pending 陈述）逐个 `markCancelled`；
    4. 若 `runningJobID` 存在，`markCancelled(runningID)` 并 `runningJobID = nil`；
    5. 不修改 `displayedAnswerID`、不修改 `answers` 中已完成/失败历史 → 上一条 completed 最终答案继续展示。
  - 随后创建新 `.queued` AIAnswer 并 `queue.enqueue(job)`、`startWorkerIfNeeded()` → 新问题立即开始；没有抢占时（课堂模式或 statement）保持原行为（单 worker、question 优先、不抢占当前 streaming）。
- generation / jobID 校验：
  - `runWorker(generation:)` 调用 `run(job, generation: generation)`；
  - `run` 在创建请求、每次处理 delta 前、`applyPartial`、`parser.finish`/`applyFinal` 前检查 `workerGeneration == generation && runningJobID == job.id`；不满足即视为已取消并直接返回；
  - 旧任务的迟到 delta 只能作用于旧 jobID 且会被 generation/jobID 守卫拦截，不可能改到新回答；
  - `enqueue` 前抢占时旧答案已标记 `.cancelled`，旧任务退出时不得再改状态/正文/错误；`AnswerPresentation.isVisible` 对 `.cancelled` 返回 false，仍只展示 completed，不出现「已暂停」半成品。
- ASR partial 不进入 `ParagraphAggregator.onProposal`，不会产生 AnswerJob，因此不会触发抢占；只有最终 QUESTION 的 proposal 会进入 pipeline 并抢占。
- 课堂模式（`interviewMode == false`）保持现有测试行为：`testQuestionDoesNotPreemptRunningStatementAndRunsNext`、`testStatementFlushedAfterFlushDelay` 等继续通过。

### 1.4 面试模式测试
- `AutoSessionCoordinatorTests` / `ParagraphAggregatorTests`：
  - 面试模式陈述 final 只显示字幕，不生成 AnswerJob（推进 scheduler 后 answers 仍为空）；
  - 课堂模式陈述仍正常生成 statement AnswerJob；
  - 面试模式收到新 final question 时抢占旧 streaming/queued；partial question 不抢占；旧半成品 cancelled 且不可见；上一 completed 答案保持可见直到新 question completed。
- `AnswerPipelineTests`：
  - `testInterviewModeNewQuestionPreemptsStreamingAndOldPartialHidden`：q1 completed 展示；q2 streaming 显示部分；q3 final question 抢占；q2 变 `.cancelled`、不可见，q1 仍 visible；打开 q2 旧 gate 后迟到 delta 不改变任何回答；q3 completed 后 visible 切换为 q3；
  - `testInterviewModePreemptionRemovesQueuedOldQuestionsAndPendingStatements`：队列中的旧任务全部 cancelled；
  - 课堂模式不抢占（已有测试保持）。

---

## 2. 持久化语义向量缓存（KnowledgeStore / SemanticIndex）

### 2.1 `knowledgeVersion`
- `KnowledgeStore.PersistedKnowledge` 增加 `var knowledgeVersion: String`（自定义 `init(from:)`：`decodeIfPresent(String.self, forKey: .knowledgeVersion) ?? "0"`；编码写回）。
- `KnowledgeStore` 新增 `private(set) var knowledgeVersion: String`（加载自 snapshot，默认 `"0"`）。
- 每次 `apply(documents:chunks:)` 生成新版本：`KnowledgeStore.nextKnowledgeVersion(from: current)`（整数自增；非数字回退 `"1"`），保证导入、覆盖导入、快速添加、启用/禁用、删除、清空都会使 `knowledgeVersion` 变化。
- 新增 `static let embeddingCacheFileName = "embeddings-cache.json"`；缓存放在 `documents.json` 同目录 `Application Support/JingYi/knowledge/`，原子写入（`.atomic`）。

### 2.2 缓存数据结构与算法版本
- 新文件 `JingYi/Knowledge/EmbeddingCache.swift`（仅 Foundation）：
```swift
struct CachedEmbedding: Codable, Equatable, Sendable {
    let textHash: String
    let vector: [Double]
}

struct EmbeddingCacheFile: Codable, Equatable, Sendable {
    static let currentAlgorithmVersion = "semantic-index-v1"
    var algorithmVersion: String
    var embedderIdentifier: String
    var knowledgeVersion: String
    var entries: [String: CachedEmbedding]

    init(embedderIdentifier: String, knowledgeVersion: String, entries: [String: CachedEmbedding]) {
        self.algorithmVersion = Self.currentAlgorithmVersion
        self.embedderIdentifier = embedderIdentifier
        self.knowledgeVersion = knowledgeVersion
        self.entries = entries
    }

    func isValid(embedderIdentifier: String, knowledgeVersion: String) -> Bool {
        algorithmVersion == Self.currentAlgorithmVersion
            && self.embedderIdentifier == embedderIdentifier
            && self.knowledgeVersion == knowledgeVersion
    }
}
```
- `textHash` 用稳定 FNV-1a 64 位十六进制（不依赖 CryptoKit，仅 Foundation）：`EmbeddingCacheFile.textHash(for:)`。用于逐 chunk 验证缓存向量与当前 `SemanticIndex.embeddingText(for:)` 文本一致（防止缓存文件与 chunk 内容错位）。
- `SemanticIndex`：
  - 新增 `static let cacheAlgorithmVersion = EmbeddingCacheFile.currentAlgorithmVersion`（供静态校验/引用）；
  - `init(chunks: [KnowledgeChunk], embedder: SemanticEmbedder, cachedEmbeddings: [String: CachedEmbedding] = [:])`；
  - 仅当 `embedder.isAvailable` 为 true 才启用语义索引（沿用现有 fallback：不可用 → `isAvailable = false`、entries 为空、BM25 检索）；
  - 对每个 chunk：计算 `text = embeddingText(for:)` 和 `hash = EmbeddingCacheFile.textHash(for: text)`；若 `cachedEmbeddings[chunk.id]?.textHash == hash`，直接复用其 vector，不调用 `embedder.embedding(for:)`；否则调用 embedder 生成并记录新 entry；embedder 返回 nil 则跳过；
  - 暴露 `let cacheEntries: [String: CachedEmbedding]`（当前 chunk 的有效条目；供 `KnowledgeStore` 写回缓存）。
- `PreparedRetriever`：
  - `init(chunks:embedder:cachedEmbeddings:)` 默认空，传入 `SemanticIndex`；
  - 暴露 `var embeddingCacheEntries: [String: CachedEmbedding] { semanticIndex.cacheEntries }`。

### 2.3 `KnowledgeStore` 加载/重建/写盘
- `init`：
  1. 读 `documents.json` 得 documents/chunks/knowledgeVersion（缺省 `"0"`）；
  2. 读 `embeddings-cache.json`（如果存在且 JSON 可解）；仅当 `EmbeddingCacheFile.isValid(embedderIdentifier: embedder.identifier, knowledgeVersion: knowledgeVersion)` 时传入 `cachedEmbeddings`；
  3. 用 `PreparedRetriever(chunks: enabled, embedder: embedder, cachedEmbeddings: validCacheEntries)` 构建；
  4. 若语义可用且没有有效缓存（或重建产生新 entries），best-effort 原子写回 `embeddings-cache.json`（含 `embedder.identifier`、`knowledgeVersion`、entries、algorithmVersion）。
  - 有效缓存命中时不会调用 `embedder.embedding(for:)` 对 chunk 逐个重建（NLEmbedding 启动更快）；检索时仍需对英文 query 做一次 embedding。
  - `NLEmbedding` 不可用（`DisabledSemanticEmbedder` 或 `NLSentenceEmbedder.isAvailable == false`）：`SemanticIndex.isAvailable = false`，不读取/不写语义向量，检索走 BM25；`indexStatusText` 保持原文案。
- `apply(documents:chunks:)`：
  - 计算 `let newVersion = Self.nextKnowledgeVersion(from: knowledgeVersion)`；
  - 用新版本 + 空缓存（内容已变）重建 `PreparedRetriever`（确保旧向量不被复用）；
  - 先原子写 `documents.json`（含 newVersion）与 `embeddings-cache.json`（新 retriever entries），成功后才替换内存 `documents/chunks/retriever/knowledgeVersion`（事务化保持）。
- 静态校验脚本需同步 `persist` 调用 token（保持语义检查不弱化）。

### 2.4 测试
- `KnowledgeStoreTests`（或新 `EmbeddingCacheTests`）：
  - `testRecreatedStoreReusesPersistedEmbeddingsWithoutRebuilding`：用带调用计数的 fake embedder 导入 sample → 创建第二个 store 同目录 → chunk embedding 调用数为 0、`isSemanticAvailable == true`、可检索；缓存文件存在；
  - `testContentChangeInvalidatesOldEmbeddingsAndRebuilds`：导入后 `knowledgeVersion` 变化（导入/快速添加/禁用/删除/清空均断言变化）；修改/替换后旧 chunk 向量不命中且重建；旧缓存 entries 不再含旧 chunk id（或新文本 hash 改变会重新 embed）；
  - `testEmbeddingCacheInvalidWhenAlgorithmOrEmbedderOrVersionChanges`：篡改 algorithmVersion/embedderIdentifier/knowledgeVersion → 失效重建；
  - `testDisabledEmbedderFallsBackToBM25WithNoCacheDependency`。

---

## 3. BM25 字段加权 + 并行检索

### 3.1 字段权重集中
- 在 `BM25Index.swift` 新增可调结构：
```swift
struct BM25FieldWeights: Equatable, Sendable {
    var question: Double = 3.0
    var aliases: Double = 2.5
    var keywords: Double = 2.0
    var title: Double = 1.5
    var body: Double = 1.0
    static let `default` = BM25FieldWeights()
}
```
- `BM25Index` 使用 `static let weights = BM25FieldWeights.default`；`weightedTermCounts(for:)` 从 `weights` 取各字段权重（question/aliases/keywords > answerZh/answerEn；title > body）。保留 `k1 = 1.5`、`b = 0.75`、`maxResults = 12`、IDF 公式、同分 `chunkID` 升序，确定性排序不变。
- 删除/替换旧 `static let questionWeight = 3.0` 等重复权重常量（单一来源 `BM25FieldWeights`）；同步更新 m4 静态脚本权重断言为权重结构默认值 + `weights` 使用。
- 测试：
  - `BM25IndexTests.testChineseAliasAndKeywordHit`：中文 alias / 中文 keyword 查询命中对应 chunk，答案中文不误命中无关 chunk；
  - `BM25IndexTests.testFieldWeightsQuestionAliasKeywordTitleAboveAnswer`：同 token 分别只出现在 question/aliases/keywords/title/answer/body，排序满足 question > alias > keyword > title > body/answer；数值可校验 `BM25FieldWeights.default`；
  - 原有 top 12、零分排除、确定性 tie-break 测试保持。

### 3.2 BM25 与语义并行
- `PreparedRetriever.retrieve(query:semanticQuery:)` 签名与行为不变（仍 `query` 用于 BM25，英文原问句 + 中文译文；`semanticQuery` 仍用英文原问句；不使用历史回答/整段上下文作为 query）。
- 实现并行执行：
  - 使用 `DispatchGroup` + `DispatchQueue.global(qos: .userInitiated)`（或并发队列）同时执行 `lexicalIndex.search(query: trimmedQuery, limit: lexicalLimit)` 与 `semanticIndex.search(query: semanticText, embedder: embedder, limit: semanticLimit)`；
  - 结果写入加锁容器（`NSLock` 保护，避免数据竞争）；`group.wait()` 后按原顺序收集；
  - RRF 融合、确定排序（fused 降序、chunkID 升序）、top 8、单候选 1500 截断、总预算 6000、promptID P1…P8、召回门槛（BM25 >0 / semantic >0.15 / top12）完全不变。
- `KnowledgeStore.candidates(for:)` 保持 `targetEnglish + "\n" + targetChinese`、`semanticQuery: english`；不引入历史回答。
- 测试：`PreparedRetrieverTests.testBM25AndSemanticRunInParallelAndFuseDeterministically` 使用可感知并发/延迟的 fake embedder？至少验证结果与串行基线一致、可重复、候选数量和 top 8/预算不变；`testChineseQueryStillMatches` 覆盖中文 alias/keyword 检索；现有 `testResultsAreReproducibleAcrossRepeatedCalls` 继续通过。

---

## 4. 答案缓存（AnswerCache）

### 4.1 缓存结构与 key
- 新文件 `JingYi/AI/AnswerCache.swift`：
```swift
struct AnswerCacheEnvironment: Equatable, Sendable {
    let model: String
    let baseURL: String
    let promptVersion: String
}

struct CachedAnswer: Equatable, Sendable {
    let chinese: String
    let english: String
    let mode: AnswerSourceMode?
    let sourceTitles: [String]
}

final class AnswerCache {
    static let defaultCapacity = 64   // 50–100 之间
    init(capacity: Int = AnswerCache.defaultCapacity)
    func get(_ key: String) -> CachedAnswer?
    func set(_ key: String, value: CachedAnswer)
    func removeAll()
}
```
- LRU：命中 get 时移到最新；超过 capacity 淘汰最久未用；仅内存（符合“知识版本变化自然失效”与避免敏感内容落盘）。
- `AnswerCacheKeyBuilder.key(job:knowledgeVersion:environment:)`：
  - `kind.rawValue`；
  - 规范化问题：`RuntimeTextNormalizer.normalize(targetEnglish)` + 分隔符 + `normalize(targetChinese)`（大小写/标点/空白差异归一）；
  - `knowledgeVersion`；
  - `environment.model`、`environment.baseURL`、`environment.promptVersion`（`AnswerPromptBuilder.promptVersion` 新增静态常量，提示词变化失效）；
  - 上下文摘要：`job.context` 按顺序取 `normalize(english) + "|" + normalize(chinese)`，以分隔符连接；无上下文写 `none`（避免同题异境错用缓存）。
- 缓存只保存 `.completed` 最终答案：`applyFinal` 成功后写入；`.failed` / `.cancelled` / `.streaming` 不写入；重试成功后的最终 completed 可写入。

### 4.2 管线接入
- `AnswerPipeline.init` 新增参数（默认值保持旧测试构造不变）：
  - `interviewMode: Bool = false`
  - `answerCache: AnswerCache = AnswerCache()`
  - `answerCacheEnvironmentProvider: @escaping @MainActor () -> AnswerCacheEnvironment? = { nil }`
  - `knowledgeVersionProvider: @escaping @MainActor () -> String = { "0" }`
  - `now: @escaping () -> Date = Date.init`
- `AutoSessionCoordinator.init` 新增同名可选参数并透传；`AppModel` 创建 coordinator 时注入：
  - `answerCacheEnvironmentProvider: { AnswerCacheEnvironment(model: llmConfiguration.model, baseURL: llmConfiguration.baseURL, promptVersion: AnswerPromptBuilder.promptVersion) }`
  - `knowledgeVersionProvider: { [weak self] in self?.knowledgeStore.knowledgeVersion ?? "0" }`
- `run(_ job:)` 在调用 `candidatesProvider`/LLM 前：
  1. 若 environment 可用，计算 key 并查缓存；
  2. 命中：构造 `ParsedAnswer(mode: cached.mode, sourceTitles: cached.sourceTitles, chinese: cached.chinese, english: cached.english)`，`applyFinal(cached, to: job.id, forceReplace: true)`（新答案 id 已是新 job id；跳过 LLM、跳过检索），标记 metrics `answerCacheHit = true`，记录指标并返回；
  3. 未命中：正常检索 + LLM；`applyFinal` 成功后若 environment 可用则 `answerCache.set(key, ...)`；
  4. 缓存命中不改变 `AnswerParser` 标签规则/来源标签：mode/sourceTitles 原样保留显示。
- 说明：命中缓存时直接作为最新 completed 展示（`forceReplace: true`）；普通非缓存 completed 仍遵守“显著不同才替换”规则；失败/取消/流式不写缓存。

### 4.3 测试
- 新 `AnswerCacheTests` / `AnswerPipelineTests`：
  - `testAnswerCacheHitCreatesNewCompletedAnswerAndSkipsLLM`：第一次 q1 完成（记录请求 1、写入缓存）；第二次 q 相同问题（大小写/标点差异）新 job id → 缓存命中，`requestCount` 仍 1，新 answer status completed、中英文/mode/sourceTitles 与首次一致、id 不同，metrics `answerCacheHit == true`；
  - `testAnswerCacheKeyNormalizationAndContextBasis`：大小写/标点/空白归一命中；context 不同不命中；knowledgeVersion 改变不命中；model/baseURL/promptVersion 改变不命中；
  - `testAnswerCacheNotUsedForFailedOrCancelledOrStreaming`：失败/取消不写缓存，随后同题仍请求 LLM；
  - `testKnowledgeVersionChangesAfterImportDeleteDisable`（KnowledgeStoreTests）：导入、快速添加、禁用、删除、清空后 version 均变化；旧版本答案缓存 key 不再命中（配合 pipeline 测试）。

---

## 5. 延迟 / 用量测量与运行统计

### 5.1 LLM usage 解析与请求
- 新模型 `LLMUsage: Codable, Equatable, Sendable`：
  - `promptTokens: Int?`、`completionTokens: Int?`、`promptCacheHitTokens: Int?`；
  - 解析 `usage` JSON：`prompt_tokens`、`completion_tokens`、`prompt_cache_hit_tokens`；缺失读 `prompt_tokens_details.cached_tokens`；**缺失为 nil，绝不写 0**；若 `usage` 中没有任何可识别字段则不产生事件（保持现有仅含 `total_tokens` 的旧测试不变）。
- `SSEEvent` 增加 `.usage(LLMUsage)`：
  - `extractEvents`：无论 `choices` 是否为空，只要对象含可识别 usage 即追加 `.usage`；流式与非流式 JSON 均解析；
  - `SSEDecoder` 原 `.delta/.serverError/.done` 行为不变；旧测试中 `{"usage":{"total_tokens":3}}` 不含可识别字段，仍只输出 `.delta`/`.done`。
- `LLMClient`：
  - 新增 `func streamEvents(messages:) -> AsyncThrowingStream<LLMStreamEvent, Error>`，`LLMStreamEvent { case delta(String); case usage(LLMUsage) }`；
  - 协议 extension 默认实现：包装 `stream(messages:)` 为 `.delta` 流（旧测试 fake 无需实现新方法）；
  - `OpenAICompatibleLLMClient` 实现 `streamEvents`：解码器事件逐条 yield `.delta`/`.usage`，错误帧/取消/完成语义与现有 `stream` 一致；`stream(messages:)` 改为对 `streamEvents` 过滤 `.delta`（保持接口与旧测试兼容）。
- `LLMChatRequest` 增加 `stream_options`（CodingKeys `stream_options`）：
  - `LLMStreamOptions { let includeUsage: Bool }`，编码为 `{"include_usage": true}`；
  - 仅当规范化 baseURL 的 host 为 `api.deepseek.com`（DeepSeek 默认地址）时发送；其他自定义服务不发送该字段（安全忽略；缺失 usage 记 nil）；
  - 其余请求体字段保持 `temperature 0.2`、`max_tokens 800`、`stream true`、`thinking` 仅 DeepSeek 两模型为 `{"type":"disabled"}`。

### 5.2 脱敏指标记录
- 新文件 `JingYi/AI/AnswerMetrics.swift`：
```swift
struct AnswerMetricRecord: Codable, Equatable, Sendable {
    let timestamp: Date
    let retrievalHit: Bool
    let retrievalCandidateCount: Int
    let retrievalDuration: TimeInterval
    let sourceMode: String?          // prepared / mixed / general / nil
    let firstTokenLatency: TimeInterval? // 请求开始到首个非空 delta；缓存命中/无 delta 为 nil
    let totalDuration: TimeInterval
    let promptTokens: Int?
    let completionTokens: Int?
    let promptCacheHitTokens: Int?
    let answerCacheHit: Bool
    let failed: Bool
    let cancelled: Bool
}
```
  - 绝不包含问题全文、回答全文、密钥、完整请求 URL；`sourceMode` 仅标签字符串。
- `AnswerMetricsSummary`（统计汇总）：
  - `totalCount`、`sourceModeCounts`（prepared/mixed/general/unknown）、`averageFirstTokenLatency`、`medianFirstTokenLatency`、`averageTotalDuration`、`totalPromptTokens`、`totalCompletionTokens`、`totalPromptCacheHitTokens`、`answerCacheHitCount`、`answerCacheHitRate`（`hit / total`，空记录 0）；
  - 首字延迟只统计非 nil 记录；token 只累加非 nil。
- `AnswerMetricsStore`（`@MainActor @Observable`）：
  - 本地 JSONL：`Application Support/JingYi/metrics/answer-metrics.jsonl`；可注入 directory 用于测试；
  - init 读取已有 JSONL（逐行 `JSONDecoder`，坏行跳过），保留最近最多 500 条内存；`record(_:)` 追加内存并用 `FileHandle` 追加一行 JSON + `\n`；`reload()`；`recentRecords` 返回最近若干（倒序）；`summary` 计算汇总。
- `AnswerPipeline` 指标采集：
  - 新增 `@ObservationIgnored var onAnswerMetric: (@MainActor (AnswerMetricRecord) -> Void)?`；
  - 每次 `run(job)` 创建测量上下文：`startedAt = now()`；
  - 检索：`candidatesProvider(job)` 前后计时，`retrievalHit = !candidates.isEmpty`、`retrievalCandidateCount = candidates.count`、`retrievalDuration`；
  - LLM 请求：`streamEvents` 开始前 `requestStartedAt = now()`；收到首个非空 `.delta` 时记录 `firstTokenLatency = now().timeIntervalSince(requestStartedAt)`；`.usage` 写入 prompt/completion/promptCacheHit tokens（缺失保持 nil）；重试时清空上次 usage/首字延迟并重新计时；
  - 终态统一 `finishMetric(for:outcome:)`：completed（`applyFinal`，含 cache hit）、failed（`markFailed`）、cancelled（`markCancelled`，含抢占/后台/丢弃）；`totalDuration = now().timeIntervalSince(startedAt)`；每个 job 只记录一次（`recordedMetricIDs` 去重）；`sourceMode` 取最终 mode 的 rawValue；
  - 缓存命中：`answerCacheHit = true`，不进行检索/LLM，`retrievalHit=false`、`retrievalCandidateCount=0`、`retrievalDuration=0`、`firstTokenLatency=nil`、token 字段 nil；
  - `AppModel` 创建 coordinator 后设置 `newCoordinator.pipeline.onAnswerMetric = { [weak self] record in self?.metricsStore.record(record) }`；`AppModel` 新增 `let metricsStore: AnswerMetricsStore`（init 可注入，默认 `AnswerMetricsStore()`）。
- 设置页「运行统计」：
  - 新文件 `JingYi/UI/Settings/UsageStatisticsView.swift`；
  - `SettingsHomeView` 的「设置」Section 增加 `NavigationLink("运行统计") { UsageStatisticsView(store: model.metricsStore) }`；
  - 展示：无记录时空状态 `暂无运行统计记录`；否则显示最近记录（时间、来源模式、是否缓存命中、首字延迟、总耗时、token、失败/取消）、来源模式统计、平均/中位首字延迟、平均总耗时、累计 token、answer cache 命中率；不显示问题/回答全文。
- 测试：
  - `LLMClientTests` / `SSEDecoderTests`：usage 解析（含 `prompt_cache_hit_tokens`、`prompt_tokens_details.cached_tokens`、缺失 nil 不写 0）；请求体 DeepSeek 含 `stream_options.include_usage=true`、自定义服务不含；保持 temperature/max_tokens/stream/thinking 断言；
  - `AnswerMetricsTests`：首字延迟计时（注入可控 `now` + gate 延迟 delta）、缓存命中标记、retrievalHit/候选数/mode、失败/取消标记、stats 汇总（平均/中位/命中率/token）、JSONL 持久化与重载、无数据汇总；
  - `FakeLLMClient` 增加可选 `usage: LLMUsage?` 并在 `streamEvents` 末尾产出 `.usage`（旧测试默认 nil 不受影响）。

---

## 6. 受影响文件

| 文件（绝对路径） | 修改类型 | 内容 |
| --- | --- | --- |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\Config\AppConfig.swift` | 修改 | `interviewMode` 默认 false / Codable / sanitized |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\Session\ParagraphAggregator.swift` | 修改 | `interviewMode` 属性；面试模式跳过 statement proposal（仍保留字幕历史） |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\AI\AnswerPipeline.swift` | 修改 | interviewMode 抢占、generation/jobID 守卫、答案缓存、指标采集、now/queue 清理、forceReplace/缓存命中、保留旧静态 token 或同步脚本 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\AI\AnswerCache.swift` | 新增 | LRU 缓存、environment、key builder |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\AI\AnswerMetrics.swift` | 新增 | `AnswerMetricRecord`、`AnswerMetricsSummary`、`AnswerMetricsStore` JSONL |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\AI\AnswerPromptBuilder.swift` | 修改 | 新增 `promptVersion` 静态常量 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\AI\LLMClient.swift` | 修改 | `LLMUsage`、`LLMStreamEvent`、`streamEvents`、`stream_options`、usage 解析待接入 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\AI\SSEDecoder.swift` | 修改 | `.usage(LLMUsage)` 解析（仅可识别字段） |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\Knowledge\EmbeddingCache.swift` | 新增 | `CachedEmbedding`、`EmbeddingCacheFile`、hash |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\Knowledge\SemanticIndex.swift` | 修改 | 缓存向量复用、entries 输出、算法版本 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\Knowledge\BM25Index.swift` | 修改 | `BM25FieldWeights` 集中权重、保持确定性排序/阈值 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\Knowledge\PreparedRetriever.swift` | 修改 | BM25+语义并行、RRF/top8/6000 不变、缓存条目透传 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\Knowledge\KnowledgeStore.swift` | 修改 | knowledgeVersion 持久化/变更、embedding 缓存加载/原子写、apply 事务化 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\Session\AutoSessionCoordinator.swift` | 修改 | interviewMode 透传/设置、answerCache/knowledgeVersion provider 透传、暴露 interviewMode |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\App\AppModel.swift` | 修改 | interviewMode 读取/保存、runtime snapshot 含 interviewMode、构造 coordinator 注入 cache env/knowledgeVersion、metricsStore/回调 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\UI\Settings\SettingsHomeView.swift` | 修改 | 「面试模式」Toggle+说明、导航「运行统计」 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\UI\Settings\UsageStatisticsView.swift` | 新增 | 运行统计页（空状态/汇总/最近记录） |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\AppConfigStoreTests.swift` | 修改 | interviewMode 默认/round-trip/缺省 |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\AppModelTests.swift` | 修改 | setInterviewMode 持久化/重建协调器面试模式 |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\ParagraphAggregatorTests.swift` | 修改 | 面试模式陈述不 proposal、课堂模式保持 |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\AutoSessionCoordinatorTests.swift` | 修改 | 面试模式陈述不回答、新问句抢占、partial 不抢占、课堂模式保持 |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\AnswerPipelineTests.swift` | 修改 | 抢占/generation/迟到 delta/旧答案保留/缓存/指标 |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\AnswerCacheTests.swift` | 新增 | 缓存 key/命中/上下文/版本/不缓存半成品 |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\AnswerMetricsTests.swift` | 新增 | 指标汇总/JSONL/首字延迟/缓存命中标记 |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\KnowledgeStoreTests.swift` | 修改 | 向量缓存复用/内容变化重建/knowledgeVersion 变化 |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\BM25IndexTests.swift` | 修改 | 中文 alias/keyword、字段权重顺序 |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\PreparedRetrieverTests.swift` | 修改 | 并行检索确定性/候选门槛/中文 alias |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\SemanticIndexTests.swift` | 修改 | 缓存向量复用/文本 hash 失效/不可用 fallback |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\LLMClientTests.swift`、`SSEDecoderTests.swift` | 修改 | usage 解析、stream_options、thinking/temperature 保持 |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\Helpers\LLMTestDoubles.swift` | 修改 | FakeLLMClient 可选 usage / streamEvents |
| `.comate/specs/jingyi-m3-offline-pipeline/verify_static.py`、`jingyi-m4-offline-retrieval/verify_static.py`、`jingyi-m5-setup-lifecycle/verify_static.py`、`jingyi-runtime-echo-guard/verify_static.py` | 修改 | 同步新增 token/结构断言，保持原语义检查 |
| `.comate/specs/jingyi-interview-mode-insights/verify_static.py` | 新增 | 本轮五项功能静态校验 |
| `README.md` | 修改 | 记录面试模式、向量缓存、并行检索、答案缓存、统计页与测试数量/入口 |

## 7. 边界条件 / 异常

- 面试模式开关保存失败不改变内存 config，显示 settingsNotice；退出设置后再次进入运行态重建新 coordinator 使用新值。
- 抢占时旧任务迟到回调：generation/jobID 双重守卫；旧 job 已 `.cancelled` 不展示；不覆盖 new answer；不把旧 streaming 半成品重新显示。
- 抢占不删除已完成答案历史；不打断已展示 completed 最终答案；新问题 completed 后才替换（显著不同）；若新答案失败/取消，旧 completed 仍保留。
- 面试模式陈述只显示字幕；`finalHistory` 仍保留作为新问题 context。
- 向量缓存：文件损坏/版本不匹配/embedder identifier 变化/算法版本变化/文本 hash 不匹配 → 忽略缓存重建；NLEmbedding 不可用 → 纯 BM25；写缓存失败不阻塞导入/启动。
- 答案缓存：仅内存 LRU；只存 completed；知识版本/模型/BaseURL/提示词版本/上下文任一变化 key 不同；缓存命中无 LLM 请求/无检索；不缓存 failed/cancelled/streaming。
- 指标：脱敏字段固定，不含问题/回答/密钥/URL；usage 缺失写 nil 不写 0；JSONL 坏行跳过；无数据统计页显示空状态；缓存命中时首字延迟 nil；失败/取消仍记录。
- 请求体保持既有参数；`stream_options` 仅 DeepSeek 默认 host；自定义服务不发送；usage 缺失不报错。
- 不引入新第三方库/新网络服务/额外 LLM 调用；不修改讯飞翻译方案。

## 8. 数据流

```
SettingsHomeView「面试模式」→ AppModel.setInterviewMode → AppConfigStore(config.json)
  → enterRuntime: RuntimeConfigSnapshot(interviewMode)
      → AutoSessionCoordinator(interviewMode)
          ├─ ParagraphAggregator.interviewMode: statement final → 仅历史/字幕，无 proposal
          └─ AnswerPipeline(interviewMode)
                ├─ enqueue(final QUESTION): 抢占旧 streaming/queued → generation++ / cancel / markCancelled(隐藏)
                ├─ 旧 delta: generation/jobID 守卫丢弃
                ├─ run(job): cache lookup (normalized q + kind + knowledgeVersion + model/baseURL/promptVersion + context)
                │     ├─ HIT → applyFinal(cached, forceReplace) → 新 completed id → 跳过检索/LLM → metric(answerCacheHit=true)
                │     └─ MISS → candidatesProvider (计时/命中/候选数) → 缓存缺失 → streamEvents
                │              ├─ first non-empty delta → firstTokenLatency
                │              ├─ usage → prompt/completion/prompt_cache_hit tokens
                │              └─ applyFinal → cache.set(completed) → metric
                └─ failed/cancelled → 不写缓存 → metric(failed/cancelled)
KnowledgeStore:
  documents.json(knowledgeVersion) + embeddings-cache.json(algorithmVersion/embedderIdentifier/knowledgeVersion/entries)
  apply() → newVersion + rebuild PreparedRetriever + atomic write both → replace memory
  PreparedRetriever.retrieve → 并行 BM25 + Semantic → RRF → top8/6000/P1..P8
LLMClient/SSEDecoder:
  request: DeepSeek host → stream_options.include_usage=true（其他 host 不发）
  SSE: choices.delta → .delta; usage(可识别字段) → .usage; [DONE] → .done
AppModel → AnswerMetricsStore(JSONL) → SettingsHomeView「运行统计」/UsageStatisticsView
```

## 9. 预期结果
- 设置首页可见「面试模式」开关；开启后只回答最终问句、新最终问句抢占旧回答且旧半成品不显示、迟到 delta 不污染；关闭保持课堂模式。
- 重启后向量缓存直接复用；知识库任何变更使 knowledgeVersion 变化并使旧向量/答案缓存失效；NLEmbedding 不可用仍走 BM25。
- BM25 权重集中在 `BM25FieldWeights`；中文 alias/keyword 命中；BM25 与语义并行、RRF/top8/6000/标签规则不变。
- 重复问题命中内存答案缓存：新 completed id、跳过 LLM、保留 mode/sourceTitles、记录 cacheHit；不同上下文/知识版本不命中；失败/取消/流式不入缓存。
- 每次回答记录脱敏指标到 JSONL；设置页「运行统计」展示最近记录/来源统计/平均与中位首字延迟/总耗时/token/缓存命中率及空状态；usage 缺失为 nil。
- 既有功能与测试保持；静态校验全部通过；推送后由用户运行 Codemagic `iOS Simulator Build and Test` 与 `iOS Unsigned IPA`。
