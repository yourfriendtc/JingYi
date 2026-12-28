# 静译 iPad · M3 修正（DeepSeek thinking disabled）+ M4 离线阶段（知识库存储、BM25/语义混合检索、回答接入、知识库设置页）

日期：2026-12-28
范围：本轮先补 M3 修正（DeepSeek `deepseek-flash` / `deepseek-v4-pro` 请求体关闭 thinking），再实现 M4 离线阶段（依据 `JingYi-iPad-Framework-v1.2/JingYi-iPad-Framework/docs/04-prepared-knowledge.md`、`docs/05-prompts-and-parsing.md`）。
**不做**：不接真实 DeepSeek 接口/真实 Key（Key 不进代码、测试、日志）；不实现真实讯飞 V2.0 adapter；不开始 M5（设置向导/Keychain/生命周期/测试连接 UI）；不做真机验收；不把真实接口/真机/人工视觉验收标为通过。
前置事实：`9fac131` 的 Codemagic 构建已确认 `** TEST SUCCEEDED **`（2026-12-28 01:12:59，粘贴片段未含 `Executed` 计数行）；当前 HEAD `3a494eb`（仅文档改动），静态发现 325 个测试方法、64 个 Swift 文件；6 个静态校验脚本通过（M3 33 / M2 34 / display 28 / rework 57 / M1 22 / M0 50）。

---

## 0. M3 修正：DeepSeek thinking 默认开启导致字幕回答变慢

### 0.1 需求场景与处理逻辑

- 背景：DeepSeek 官方当前默认开启 thinking（effort=high）。字幕回答需要 1–3 句短答，开启 thinking 会显著拖慢首字延迟。
- 规则：**仅当请求的 `model` 为 `deepseek-flash` 或 `deepseek-v4-pro` 时**，在请求体顶层加入：
  ```json
  "thinking": { "type": "disabled" }
  ```
- 其他 OpenAI 兼容模型（如 `deepseek-chat`、`gpt-4o-mini` 或任意自定义模型）**不发送 `thinking` 字段**（JSON 中该 key 必须完全不存在，而不是 `null`）。
- 模型名匹配：trim 首尾空白 + 小写后精确匹配这两个 ID；不做前缀/模糊匹配。
- 该字段只影响请求体编码，不改变 SSE 解析、错误映射、重试/暂停逻辑、Mock 行为；不写入日志/错误。

### 0.2 受影响文件

| 文件 | 类型 | 内容 |
|---|---|---|
| `c:\Users\15986\ComateProjects\面试软件\JingYi\AI\LLMClient.swift` | 修改 | 新增 `LLMThinkingConfig`（`type` 字段）；`LLMChatRequest` 增加 `thinking: LLMThinkingConfig?`；`LLMRequestBuilder` 增加 `thinkingDisabledModels` / `thinkingConfig(for:)`，构造请求体时传入 |
| `c:\Users\15986\ComateProjects\面试软件\JingYiTests\LLMClientTests.swift` | 修改 | 现有请求体测试断言默认 `deepseek-flash` 含 `thinking.type == "disabled"`；新增“仅 DeepSeek 模型发送 thinking”矩阵测试 |
| `c:\Users\15986\ComateProjects\面试软件\README.md` | 修改 | 记录本次对冻结 v1.2 docs/03 的覆盖（v1.2 原文仍写 `deepseek-chat` 且无 thinking 字段） |
| `c:\Users\15986\ComateProjects\面试软件\.comate\specs\jingyi-m3-offline-pipeline\verify_static.py` | 修改 | 增加 thinking 字段编码断言（保持既有 33 项通过） |

### 0.3 实现细节（代码骨架）

```swift
/// DeepSeek 官方当前默认开启 thinking（effort=high），实时字幕回答需要关闭。
struct LLMThinkingConfig: Encodable, Equatable, Sendable {
    let type: String
}

struct LLMChatRequest: Encodable, Equatable, Sendable {
    let model: String
    let messages: [ChatMessage]
    let stream: Bool
    let temperature: Double
    let maxTokens: Int
    /// 仅 deepseek-flash / deepseek-v4-pro 发送；其他 OpenAI 兼容模型为 nil（JSON 中省略）。
    let thinking: LLMThinkingConfig?

    enum CodingKeys: String, CodingKey {
        case model
        case messages
        case stream
        case temperature
        case maxTokens = "max_tokens"
        case thinking
    }
}

enum LLMRequestBuilder {
    static let thinkingDisabledModels: Set<String> = ["deepseek-flash", "deepseek-v4-pro"]
    static let disabledThinking = LLMThinkingConfig(type: "disabled")

    static func thinkingConfig(for model: String) -> LLMThinkingConfig? {
        let normalized = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return thinkingDisabledModels.contains(normalized) ? disabledThinking : nil
    }

    // makeRequest(...) 内：
    let body = LLMChatRequest(
        model: configuration.model,
        messages: messages,
        stream: true,
        temperature: configuration.temperature,
        maxTokens: configuration.maxTokens,
        thinking: thinkingConfig(for: configuration.model)
    )
}
```

编码注意：Swift 自动合成的 `Encodable` 对 Optional 使用 `encodeIfPresent`，`thinking == nil` 时 JSON 中不会出现 `"thinking"`；用测试断言 `json["thinking"] == nil` 与 `json.keys.contains("thinking") == false` 双重确认。若实现时发现自动合成行为不符，则改为显式 `encode(to:)`（`encodeIfPresent(thinking, forKey: .thinking)`）。

### 0.4 边界条件与测试

- `deepseek-flash`（默认）→ `thinking == {"type":"disabled"}`；
- `deepseek-v4-pro` → 同上；
- `deepseek-chat` / `gpt-4o-mini` / 空模型名 → JSON 不含 `thinking` key；
- 模型名带首尾空格 / 大写（如 `" DeepSeek-Flash "`）→ 归一化后命中（若实现选择不归一化则测试按实际，但本轮统一归一化）；
- `redactedDescription` 仍不包含 apiKey；
- 不修改 `JingYi-iPad-Framework-v1.2/**` 冻结规格原文；覆盖决定记录在 README 与 summary。

---

## 1. M4 需求清单

1. **KnowledgeStore（本地持久化 + 管理）**：
   - 持久化 `PreparedDocument` + `KnowledgeChunk` 到 `Application Support/JingYi/knowledge/documents.json`（`.atomic` 写入）；
   - 导入 JSON 知识包 / Markdown / TXT（复用 `KnowledgeImporter`，10MB 限制与中文错误保持）；JSON 包同 `stableID` 再次导入需确认覆盖（默认拒绝，`replaceExisting: true` 时替换旧版本）；
   - 快速添加问答：写入内部文档 `我的问答`（stableID `quick-add`），自动生成 `quick-<UUID>` chunk ID，问题必填、别名可选（逗号/中文逗号/换行分隔）、中文答案与 English answer 至少一个；保存后立即重建索引；
   - 启用/禁用文档（禁用后不参与检索、不进 prompt）、删除文档（同时删 chunks）、清空全部；
   - 每次变更事务化：先构建新索引，再原子落盘，成功后才替换内存状态；重建失败/写盘失败保持旧状态；
   - 统计：`已启用 N 条问答 · M 段笔记`、每文档条目数、索引状态（`索引完成` / `语义索引不可用，使用关键词检索`）；
   - 不持久化外部 security-scoped URL；不执行导入文件中的脚本/HTML；只作为纯文本处理。
2. **BM25Index + SemanticIndex + PreparedRetriever**：
   - 分词纯函数（`NLTokenizer(unit: .word)`、Unicode 归一化、小写、停用词、轻量复数/所有格归一、中文词 + 字符 bigram fallback）；
   - BM25：字段加权 `question ×3.0` / `aliases ×2.5` / `keywords ×2.0` / `title ×1.5` / `answers/body ×1.0`，`k1=1.5`、`b=0.75`，`idf = log(1 + (N - df + 0.5)/(df + 0.5))`，返回分数 > 0 的前 12；
   - 语义索引：`NLEmbedding.sentenceEmbedding(for: .english)` 可用则用，不可用（nil / 生成失败）则 `SemanticIndex` 不可用并优雅退回纯 BM25；英文 `embeddingText`（QA: question + aliases + answerEn + answerZh；note: title + body），cosine 相似度，阈值 `> 0.15`，前 12；
   - 混合融合：RRF `1/(60+rank)`，`lexical + semantic`；lexical 为空但 semantic 非空也收 semantic；按 fused 降序，稳定 tie-break（`chunk.id` 升序）；
   - Top 8；单个候选 > 1500 字符截断并追加 `…（已截断）`；按 fused 顺序填充总字符预算 ≤ 6000；至少保留 1 个候选；
   - promptID 按最终顺序分配 `P1…P8`（仅本次请求有效），绝不把内部 UUID/文件名作为 source ID；
   - 已知结果可复现：相同 chunks + 查询重复调用得到相同 chunk 顺序、promptID、分数；
   - `PreparedRetriever.retrieve(query:semanticQuery:)`：`query` 为完整查询（英文 + 中文），`semanticQuery` 为英文部分（默认回退到 `query`）；`semanticAvailable` 暴露给 UI 状态。
3. **AnswerPipeline 接入检索与来源校验**：
   - 在 LLM 调用前通过 `candidatesProvider(job)` 调用 `KnowledgeStore.candidates(for:)`：查询 = `targetEnglish + "\n" + targetChinese`（去空），semanticQuery = `targetEnglish`；question 与 statement 任务都检索；
   - 候选传给 `AnswerPromptBuilder`（含 retriever 生成的截断后候选文本，builder 再防御性截断一次）；
   - `AnswerTagParser.finish(validSourceIDs:titles:)` 用本次候选的 `promptID` 集合与 `itemTitle ?? documentTitle` 标题映射校验；`prepared`/`mixed` 无合法来源 → 降级 `general` 且清空 `sourceTitles`；`general` 不显示标题；结果写回 `AIAnswer.mode` / `sourceTitles`，UI 通过 `AnswerPresentation.sourceLabel` 显示 `备课资料` / `备课资料 + AI 补充` / `AI 综合回答`（prepared/mixed 附 ` · 标题`）；
   - 空库 / 全部禁用 / 无候选：候选块为 `none`，模型输出 `prepared` + 任意来源也会因 `validSourceIDs` 为空被降级为 `general`。
4. **设置页知识库界面**（不实现完整 M5 设置向导）：
   - 新 `KnowledgeBaseView`：顶部状态 `已启用 N 条问答 · M 段笔记` + 索引状态；按钮 `导入文件`、`添加问答`、`测试检索`；文档列表（标题、条目数、启用 Toggle、删除）；清空知识库二次确认并提示之后所有回答标为 `AI 综合回答`；隐私说明（本机保存；最多 top 8 候选发送给配置的 AI 服务商）；
   - `QuickAddQAView`：字段 `问题`、`别名（选填，逗号或换行分隔）`、`中文标准答案`、`English answer`、`保存`；错误中文提示；
   - `KnowledgeRetrievalTestView`：输入问题文本 → 同一 `PreparedRetriever`，不调用大模型；显示候选数量、前 5 个的来源标题 / 分数 / 前 120 字符摘要；无候选显示 `没有找到可能相关的备课内容，将使用 AI 综合回答`；
   - DEBUG `RootView` 增加启动参数 `-showKnowledgeBase` 进入知识库页；保留 `-showDisplaySettings` 与运行态双栏舞台；DEBUG 演示 `AutoSessionCoordinator` 的 `candidatesProvider` 接入 `KnowledgeStore.candidates(for:)`；
   - 运行态字幕舞台/回答列仍无任何按钮、输入、导航、状态栏、工具栏。
5. **Mock/单元测试覆盖**：
   - sample 查询 `What is the difference between mitosis and meiosis?` 必须命中 `bio-q12`；alias 查询 `How does meiosis differ from mitosis?` 也命中；
   - prepared / mixed / general 三种模式与来源标签；
   - 非法 source（`P99` / `none` / 缺 `<use>`）降级为 `general`、不显示虚假标题；
   - 空库、全部禁用、禁用文档后不检索、删除/清空后不检索；
   - half-covered 夹具（`Why do cells need ATP, and how do they make most of it?` → 命中 `half-q1`，mixed 模式）；
   - `AnswerPipeline` + 真实 `PreparedRetriever` / `KnowledgeStore` 集成（含 `FakeLLMClient` 与 `MockLLMClient`）；
   - KnowledgeStore 持久化 round-trip、重复 stableID 覆盖确认、快速添加校验与持久化、损坏文件回退空库、Markdown/TXT 导入、统计与索引状态；
   - Tokenizer / BM25 / SemanticIndex（cosine、阈值、不可用回退）/ RRF / top 8 / 6000 字符预算 / promptID 稳定性 / 可复现性。
6. **验证与交付**：更新/新增静态校验脚本并全部通过；提交并推送一次到 `main`；由用户手动在 Codemagic 触发新构建确认 `TEST SUCCEEDED`；如实报告日志计数与未验证项。**不开始 M5**；真实 DeepSeek 接口/Key、真实讯飞 V2.0、真机音频、人工视觉验收保持「待验证」。

---

## 2. 架构与数据流

```text
设置页 / 导入文件 / 快速添加
        │
        ▼
KnowledgeStore（@MainActor @Observable）
  ├─ documents / chunks（内存 + documents.json 原子持久化）
  ├─ KnowledgeImporter（JSON/Markdown/TXT 校验与分块）
  ├─ 启用/禁用/删除/清空/快速添加 → 事务化重建
  └─ retriever: PreparedRetriever（仅启用文档的 chunks）
        │
        │ retrieve(query: 英文+中文, semanticQuery: 英文)
        ▼
PreparedRetriever
  ├─ KnowledgeTokenizer.tokens → BM25Index.search（top 12）
  ├─ SemanticIndex.search（NLEmbedding 可用时 top 12，阈值 0.15；不可用 → 空）
  ├─ RRF 融合 → 稳定排序 → top 8
  └─ 逐候选渲染（AnswerPromptBuilder.renderedCandidateText）→ 单候选 ≤1500 截断 + `…（已截断）` → 总预算 ≤6000
        │ KnowledgeHit（promptID P1…P8，renderedText，fused/lexical/semantic 分数）
        ▼
AnswerPipeline（单 worker，@MainActor）
  candidatesProvider(job) → AnswerPromptBuilder.build(input)（使用 hit.renderedText 或防御性重渲染/截断）
        │ messages
        ▼
LLMClient.stream → AnswerTagParser.ingest → 部分更新 AIAnswer
        │ 完成
        ▼
AnswerTagParser.finish(validSourceIDs: 本次 promptID 集合, titles: promptID → itemTitle ?? documentTitle)
        │ 合法 prepared/mixed 保留 mode + sourceTitles；否则降级 general + 清空标题
        ▼
AIAnswer.mode / sourceTitles → AnswerPresentation.sourceLabel → AIAnswerColumn
```

设计决定（本轮自主选择并记录理由）：
- **索引同步重建**：知识库规模为个人备课资料（≤10MB、建议 ≤2000 条），同步重建 BM25 + 内存 embedding 避免异步状态竞态与测试不确定性；不显示 `正在建立语义索引…`，仅显示 `索引完成` / `语义索引不可用，使用关键词检索`。不持久化 embedding 缓存（`index-cache.json` 留待后续）；每次启动从 `documents.json` 重建，避免缓存失效问题。
- **`KnowledgeHit` 增加可选 `renderedText`**：由 retriever 生成与 prompt 完全一致的候选块（含 `[Pn]` 与截断标记），确保 6000 字符预算按真实发送文本计算；`AnswerPromptBuilder` 有 `renderedText` 时直接使用，没有时走原渲染逻辑（M3 测试与自定义 provider 不受影响），并保留防御性截断。
- **SemanticEmbedder 协议**：`NLSentenceEmbedder`（真实 `NLEmbedding.sentenceEmbedding(for: .english)`）与 `DisabledSemanticEmbedder`；测试注入固定向量 embedder 验证 cosine/阈值/RRF，不依赖模拟器是否有英文句向量模型。
- **持久化文件单文件快照**：`documents.json` 保存 `{ documents: [...], chunks: [...] }`（`PreparedDocument` / `KnowledgeChunk` 已 Codable）；损坏/无法解码时以空库启动，不崩溃。
- **文件导入**：`KnowledgeBaseView` 使用 SwiftUI `.fileImporter`（`UniformTypeIdentifiers`：json/plainText/text/md/markdown），`KnowledgeStore.importFile` 内 `startAccessingSecurityScopedResource` + `defer stop`，只读取文本并持久化到沙盒快照，不保留外部 URL。
- **快速添加**：`我的问答` 文档（stableID `quick-add`）承载所有快速添加条目，每条形如普通 QA chunk（`itemTitle = nil`，来源标题显示 `我的问答`）；`KnowledgeID.quickChunkID(uuid:)` 生成 `quick-<uuid>`。
- **RootView 自定义 init**：DEBUG 下同时创建共享 `KnowledgeStore` 与 `DisplaySettingsStore`，并把 `KnowledgeStore.candidates(for:)` 闭包注入 `AutoSessionCoordinator`；Release 仍保留占位 `静译` 且不加载知识库/不创建 Mock。

---

## 3. 模块设计细节

### 3.1 `KnowledgeTokenizer.swift`（新增）

```swift
enum KnowledgeTokenizer {
    static let stopwords: Set<String> = [
        "a", "an", "the", "is", "are", "was", "were", "be", "been", "being", "am",
        "do", "does", "did", "of", "to", "in", "on", "at", "for", "and", "or", "but",
        "with", "from", "by", "as", "that", "this", "these", "those", "it", "its",
        "they", "them", "their", "we", "our", "you", "your", "i", "my", "he", "she",
        "his", "her", "what", "which", "who", "whom", "how", "why", "when", "where",
        "can", "could", "should", "would", "will", "shall", "may", "might", "have",
        "has", "had", "not", "no", "if", "then", "than", "so", "such", "about", "into",
        "over", "under", "between"
    ]

    static func normalize(_ text: String) -> String
    static func tokens(_ text: String) -> [String]
    static func normalizeEnglishToken(_ token: String) -> String
    static func containsCJK(_ text: String) -> Bool
}
```

- `normalize`：`precomposedStringWithCanonicalMapping` → 小写 → 换行/制表符转空格 → 连续空白压缩为单空格 → 去首尾空白。
- `tokens`：对原文/规范化文本用 `NLTokenizer(unit: .word)`（设置 `tokenizer.string`）取词；英文 token 走 `normalizeEnglishToken` + 停用词过滤；含 CJK 的 token 保留整词并追加字符 bigram（单字则保留单字）；去重保序？**不**去重（BM25 查询侧再去重）；空字符串/纯空白返回 `[]`。
- `normalizeEnglishToken`：小写；去掉 `'s` / `’s`；复数规则：`ies`（长度>4）→ `y`；`ses/xes/zes/ches/shes`（长度>4）→ 去 `es`；`s`（长度>3 且非 `ss/us/is` 结尾）→ 去 `s`。不过度词干化。
- `containsCJK`：`0x3000...0x303F`、`0x3400...0x4DBF`、`0x4E00...0x9FFF`、`0xF900...0xFAFF`、`0xFF00...0xFFEF`。

边界：空字符串、纯空白、标点、中英混合、全大写、多空格不崩溃；`NLTokenizer` 不可用时返回空数组（安全）。

### 3.2 `BM25Index.swift`（新增）

```swift
struct BM25Index: Sendable {
    struct Hit: Equatable, Sendable {
        let chunkID: String
        let score: Double
    }

    static let k1 = 1.5
    static let b = 0.75
    static let maxResults = 12
    static let questionWeight = 3.0
    static let aliasWeight = 2.5
    static let keywordWeight = 2.0
    static let titleWeight = 1.5
    static let bodyWeight = 1.0

    init(chunks: [KnowledgeChunk])
    func search(query: String, limit: Int = 12) -> [Hit]
}
```

- 每个 chunk 的加权词频：`question`×3.0、`aliases`（拼接）×2.5、`keywords`（拼接）×2.0、`itemTitle + documentTitle`（拼接）×1.5、QA 的 `answerZh + answerEn` 或 note 的 `body` ×1.0（QA 的 `body` 是答案拼接，不再重复计入，避免双倍权重）。
- 文档长度 = 加权词频总和；`avgdl = 总长度 / N`；`df` = 含该 token（加权 tf > 0）的 chunk 数；`idf = log(1 + (N - df + 0.5)/(df + 0.5))`。
- 查询 token 去重（保序无关）；对每个 token 累加 `idf * (tf * (k1 + 1)) / (tf + k1 * (1 - b + b * dl / avgdl))`；只返回分数 > 0 的 chunk；按 score 降序、同分按 `chunkID` 升序；取 `limit`（默认 12）。
- 空索引/空查询/avgdl 为 0 返回 `[]`。

### 3.3 `SemanticIndex.swift`（新增）

```swift
protocol SemanticEmbedder: Sendable {
    var identifier: String { get }
    var isAvailable: Bool { get }
    func embedding(for text: String) -> [Double]?
}

struct NLSentenceEmbedder: SemanticEmbedder {
    let identifier = "nl-sentence-english"
    var isAvailable: Bool { NLEmbedding.sentenceEmbedding(for: .english) != nil }
    func embedding(for text: String) -> [Double]? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let embedding = NLEmbedding.sentenceEmbedding(for: .english) else { return nil }
        return embedding.vector(for: trimmed)
    }
}

struct DisabledSemanticEmbedder: SemanticEmbedder {
    let identifier = "disabled"
    let isAvailable = false
    func embedding(for text: String) -> [Double]? { nil }
}

struct SemanticIndex: Sendable {
    struct Hit: Equatable, Sendable {
        let chunkID: String
        let score: Double
    }

    static let maxResults = 12
    static let minimumSimilarity = 0.15

    let identifier: String
    let isAvailable: Bool

    init(chunks: [KnowledgeChunk], embedder: SemanticEmbedder)
    func search(query: String, embedder: SemanticEmbedder, limit: Int = 12) -> [Hit]
    static func embeddingText(for chunk: KnowledgeChunk) -> String
    static func cosineSimilarity(_ a: [Double], _ b: [Double]) -> Double
}
```

- `embeddingText`：QA（`question` 非空）→ `[question, aliases.joined(" "), answerEn ?? "", answerZh ?? ""]` 去空后换行拼接；note → `[itemTitle ?? documentTitle, body]` 去空后换行拼接。
- 构建时逐 chunk 取 embedding；失败/空向量跳过该 chunk；`embedder.isAvailable == false` 时 `isAvailable = false`、无 entries、search 返回 `[]`。
- 查询向量由调用方传入的 embedder 现算；空查询/空向量/无 entries 返回 `[]`；相似度 `> 0.15` 才进入结果；降序、同分按 `chunkID` 升序；最多 12。
- `cosineSimilarity`：空数组/维度不一致/零向量返回 `0`；`dot / (sqrt(normA) * sqrt(normB))`。
- 语义不可用（模拟器缺模型/生成失败）不影响导入、不影响 BM25 检索；`PreparedRetriever.isSemanticAvailable == false`，设置页显示 `语义索引不可用，使用关键词检索`。

### 3.4 `PreparedRetriever.swift`（新增）

```swift
struct PreparedRetriever: Sendable {
    static let topK = 8
    static let maxTotalChars = 6000
    static let maxCandidateChars = 1500
    static let rrfK = 60.0
    static let lexicalLimit = 12
    static let semanticLimit = 12

    let chunkCount: Int
    var isSemanticAvailable: Bool { semanticIndex.isAvailable && embedder.isAvailable }

    init(chunks: [KnowledgeChunk], embedder: SemanticEmbedder = NLSentenceEmbedder())
    func retrieve(query: String, semanticQuery: String? = nil) -> [KnowledgeHit]
    static func rrfScore(lexicalRank: Int?, semanticRank: Int?) -> Double
}
```

检索流程：
1. `query` trim 后为空或 `chunks` 为空 → `[]`；
2. `lexical = BM25Index(chunks).search(query: query, limit: 12)`；
3. `semanticQuery` trim 后为空则用 `query`；`semantic = SemanticIndex.search(query: semanticQuery, embedder: embedder, limit: 12)`；
4. 建立 `lexicalRanks` / `semanticRanks`（从 1 开始）；取两者 chunkID 并集；对每个 ID：
   `fused = (lexRank.map { 1.0 / (60.0 + Double($0)) } ?? 0) + (semRank.map { 1.0 / (60.0 + Double($0)) } ?? 0)`；
5. 按 `fused` 降序、同分 `chunkID` 升序排序，取前 8；
6. 预算填充（按 fused 顺序）：
   - 分配临时 `promptID = "P\(selected.count + 1)"`；
   - `fullText = AnswerPromptBuilder.renderedCandidateText(for: chunk, promptID: promptID)`；
   - 若 `fullText.count > 1500`，`block = AnswerPromptBuilder.truncateWithMarker(fullText, limit: 1500)`；
   - 第一个候选：直接保留（若极端情况下 `block.count > 6000` 再按 6000 截断）；
   - 后续候选：`used + 2 + block.count <= 6000` 才加入（`2` 为 `\n\n` 分隔符），否则停止填充；
   - 记录 `used`；
7. 生成 `KnowledgeHit`：`chunk`、`fusedScore`、`lexicalScore`（无则 nil）、`semanticScore`（无则 nil）、`promptID`、`renderedText: block`。
- 已知结果可复现：排序 tie-break 固定；`NLEmbedding` 对相同文本向量稳定；测试用 `DisabledSemanticEmbedder` / 固定向量 embedder 验证。
- 测试检索 UI 只取前 5 个，不调用 LLM。

### 3.5 `KnowledgeHit` 与 `AnswerPromptBuilder`（修改）

- `KnowledgeChunk.swift` 的 `KnowledgeHit` 增加 `let renderedText: String?`，初始化参数默认 `nil`（兼容 M3 测试与自定义 provider）。
- `AnswerPromptBuilder` 增加：
  ```swift
  static func renderedCandidateText(for chunk: KnowledgeChunk, promptID: String) -> String {
      let hit = KnowledgeHit(chunk: chunk, fusedScore: 0, promptID: promptID)
      return renderCandidate(hit).text
  }
  static func truncateWithMarker(_ text: String, limit: Int) -> String  // 原 private 改为 internal
  ```
- `renderCandidates`：若 `hit.renderedText` 非 nil，直接作为候选块文本（`substantiveRanges = [0..<text.count]`），仍走 1500/6000 防御性截断；否则保持 M3 原逻辑。system prompt 与 user 模板逐字不变（M1 静态脚本逐字比对继续通过）。

### 3.6 `KnowledgeStore.swift`（新增）

```swift
enum KnowledgeStoreError: Error, Equatable, LocalizedError {
    case duplicateDocument(title: String)
    case invalidQuickAdd(reason: String)
    case persistenceFailed
}

@MainActor
@Observable
final class KnowledgeStore {
    static let quickAddStableID = "quick-add"
    static let quickAddTitle = "我的问答"
    static let snapshotFileName = "documents.json"

    @ObservationIgnored private let directoryURL: URL
    @ObservationIgnored private let snapshotURL: URL
    @ObservationIgnored private let embedder: SemanticEmbedder
    @ObservationIgnored private let fileManager: FileManager

    private(set) var documents: [PreparedDocument] = []
    private(set) var chunks: [KnowledgeChunk] = []
    private var retriever: PreparedRetriever

    init(directory: URL? = nil, embedder: SemanticEmbedder = NLSentenceEmbedder(), fileManager: FileManager = .default)

    var isSemanticAvailable: Bool { retriever.isSemanticAvailable }
    var indexStatusText: String { isSemanticAvailable ? "索引完成" : "语义索引不可用，使用关键词检索" }
    var enabledQACount: Int
    var enabledNoteCount: Int
    func chunkCount(forDocumentID id: UUID) -> Int

    func importFile(at url: URL, replaceExisting: Bool = false, now: Date = Date()) throws -> KnowledgeImportResult
    func quickAddQA(question: String, aliasesText: String = "", answerZh: String = "", answerEn: String = "") throws -> KnowledgeChunk
    func setEnabled(_ enabled: Bool, forDocumentID id: UUID) throws
    func deleteDocument(id: UUID) throws
    func deleteAll() throws

    func retrieve(query: String) -> [KnowledgeHit]
    func candidates(for job: AnswerJob) -> [KnowledgeHit]

    static func defaultDirectory(fileManager: FileManager = .default) -> URL
    static func parseAliases(_ text: String) -> [String]
}
```

行为细节：
- 默认目录：`FileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first` → `JingYi/knowledge`；快照 `documents.json`；`JSONEncoder` 编码 `{ documents, chunks }`（私有 `PersistedKnowledge: Codable`），`.atomic` 写入，写入前 `createDirectory(withIntermediateDirectories: true)`。
- `init`：读取 `documents.json`；成功解码则加载并构建 `PreparedRetriever(chunks: enabledChunks, embedder:)`；文件不存在或解码失败 → 空库（不崩溃）。不自动写盘。
- `importFile`：`startAccessingSecurityScopedResource` + `defer stop`；调用 `KnowledgeImporter.importFile(at:now:)`；若 `result.document.stableID` 与已有文档冲突且 `!replaceExisting` → `throw .duplicateDocument(title: existing.title)`；否则移除旧文档及其 chunks，追加新文档/chunks，事务化 `apply`（构建新 retriever → 写盘 → 替换内存）。
- `quickAddQA`：`KnowledgePackV1.cleanMultiline` 清洗；问题为空 → `.invalidQuickAdd(reason: "问题不能为空")`；中英文答案都为空 → `.invalidQuickAdd(reason: "中文答案和 English answer 至少填写一个")`；`parseAliases` 按 `,`、`，`、换行拆分、trim、去空、去重保序；生成 `id = KnowledgeID.quickChunkID(uuid: UUID().uuidString)`（`quick-<小写 uuid>`，确保不与现有 id 冲突）；`documentID` 取已有 `我的问答` 文档或新建；`order` = 该文档已有 chunk 数；`itemTitle = nil`、`keywords = []`、`answerZh/answerEn` 空白转 nil、`body` = 非空答案换行拼接；文档 `importedAt` 新建时为 now，已有文档保持不变；`isEnabled` 新建 true、已有保持不变；事务化 `apply`；返回新 chunk。
- `setEnabled`：找不到文档静默返回（幂等）；更新 `documents[index].isEnabled` 后事务化 `apply`；禁用文档的 chunks 不进入 retriever（检索/候选消失）。
- `deleteDocument`：移除文档及其所有 chunks，事务化 `apply`；`deleteAll`：清空 documents/chunks 并写盘空快照。
- `retrieve(query:)`：`retriever.retrieve(query: query)`；`candidates(for:)`：拼接非空 `targetEnglish` + `"\n"` + `targetChinese` 为 query，`semanticQuery: job.targetEnglish`；空 query 返回 `[]`。
- `enabledQACount` / `enabledNoteCount`：仅统计 `isEnabled` 文档的 chunks；QA 判定 `question != nil`，note 判定 `question == nil`；`chunkCount(forDocumentID:)` 统计全部 chunks（含禁用文档，用于文档列表条目数）。
- 事务化 `apply(newDocuments:newChunks:)`：先过滤启用文档 chunks → `PreparedRetriever`（可失败? 当前不 throw）→ `persist`（写盘失败抛 `.persistenceFailed`，内存不变）→ 赋值 `documents`/`chunks`/`retriever`。

### 3.7 `KnowledgeID.swift`（修改）

```swift
static let quickNamespace = "quick"
static func quickChunkID(uuid: String) -> String {
    "\(quickNamespace)-\(encodeComponent(uuid.lowercased()))"
}
```
（`encodeComponent` 保留 `-` 与字母数字，输出 `quick-<uuid>`；M1 rework 静态脚本的 KnowledgeID 断言保持通过。）

### 3.8 设置页 UI（新增 3 个文件）

- `KnowledgeBaseView.swift`（`import SwiftUI`、`import UniformTypeIdentifiers`）：
  - `NavigationStack` + `Form`，暖纸白背景；
  - `Section("知识库状态")`：`已启用 \(store.enabledQACount) 条问答 · \(store.enabledNoteCount) 段笔记`、`store.indexStatusText`；
  - `Section("操作")`：`Button("导入文件")`（`.fileImporter` 允许 `.json/.plainText/.text/md/markdown`，单选）、`Button("添加问答")`（sheet）、`Button("测试检索")`（sheet）；
  - 文档列表：标题、`\(store.chunkCount(forDocumentID:)) 条`、`Toggle("启用", ...)`、`Button("删除", role: .destructive)`；空库提示 `知识库为空，所有回答将标为「AI 综合回答」。`；
  - 清空按钮 `Button("清空知识库", role: .destructive)` + 确认 Alert（标题 `清空知识库？`，说明 `清空后所有回答会标为「AI 综合回答」，此操作不可撤销。`，按钮 `清空`/`取消`）；
  - 单一 `.alert(item:)` 处理消息/覆盖确认/清空确认（`Alert` 旧 API，避免同一视图多 alert 冲突）；重复 stableID 时弹出 `覆盖已有文档？`（`覆盖`/`取消`）；
  - 隐私 footer：`备课资料保存在本机；生成回答时，最多 top 8 候选片段会发送给配置的 AI 服务商；不会把全部资料上传为训练数据。`
- `QuickAddQAView.swift`：`NavigationStack` + `Form`，字段 `问题`、`别名（选填，逗号或换行分隔）`、`中文标准答案`、`English answer`；工具栏 `取消` / `保存`；保存调用 `store.quickAddQA`，失败显示中文错误，成功 `dismiss()`。
- `KnowledgeRetrievalTestView.swift`：`TextField("输入问题文本")` + `Button("检索")` → `store.retrieve(query:)`；显示 `候选数量：\(hits.count)`，前 5 个显示标题（`itemTitle ?? documentTitle`）、`lexical / semantic / fused` 分数、摘要（前 120 字符 + `…`）；无候选显示 `没有找到可能相关的备课内容，将使用 AI 综合回答`；不调用 LLM。

### 3.9 `RootView.swift`（修改）

```swift
@MainActor
struct RootView: View {
    #if DEBUG
    @State private var displaySettings: DisplaySettingsStore
    @State private var knowledgeStore: KnowledgeStore
    @State private var demoCoordinator: AutoSessionCoordinator

    init() {
        let display = DisplaySettingsStore()
        let knowledge = KnowledgeStore()
        _displaySettings = State(initialValue: display)
        _knowledgeStore = State(initialValue: knowledge)
        _demoCoordinator = State(initialValue: AutoSessionCoordinator(
            engine: MockTranslationEngine(stepDelay: 0.45, simulateReconnect: true),
            llmClient: MockLLMClient(),
            candidatesProvider: { job in knowledge.candidates(for: job) },
            isDemo: true
        ))
    }
    #endif

    var body: some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-showKnowledgeBase") {
            KnowledgeBaseView(store: knowledgeStore)
        } else if ProcessInfo.processInfo.arguments.contains("-showDisplaySettings") {
            DisplaySettingsView(store: displaySettings)
        } else {
            SubtitleStageView(coordinator: demoCoordinator, displaySettings: displaySettings)
        }
        #else
        DisplayStyle.paper
            .ignoresSafeArea()
            .overlay { Text("静译")... }
            .statusBarHidden(true)
        #endif
    }
}
```
- 保留 `-showDisplaySettings`、双栏演示舞台、Release 占位；新增 `-showKnowledgeBase`。
- 不修改 `SubtitleStageView` / 两列运行态 UI（仍无控件）。
- `AutoSessionCoordinator` 逻辑不变（`candidatesProvider` 已是注入点），只由 RootView 注入 `knowledge.candidates(for:)`。

### 3.10 `AnswerPipeline`（核对，不改变 M3 行为）

现有 `AnswerPipeline.run(_:)` 已在调用 LLM 前执行：
```swift
let candidates = candidatesProvider(job)
let messages = AnswerPromptBuilder.build(AnswerPromptInput(..., candidates: candidates))
let validSourceIDs = Set(candidates.map(\.promptID))
var titles: [String: String] = [:]
for hit in candidates { titles[hit.promptID] = hit.chunk.itemTitle ?? hit.chunk.documentTitle }
...
let final = parser.finish(validSourceIDs: validSourceIDs, titles: titles)
applyFinal(final, to: job.id)  // mode + sourceTitles + chinese/english
```
本轮通过 `RootView` / 测试把 `candidatesProvider` 接到 `KnowledgeStore.candidates(for:)`；不改变单 worker、重试、暂停、取消保留正文语义。`AnswerTagParser` 已有 `finish` 校验/降级逻辑，本轮补充与真实检索的集成测试（非法 source、空库、禁用、half-covered）。

---

## 4. 边界条件与异常处理

| 场景 | 处理 |
|---|---|
| 空知识库 / 全部禁用 / 查询为空 | `PreparedRetriever.retrieve` 返回 `[]`；prompt 候选块 `none`；模型若输出 prepared+来源也因 `validSourceIDs` 为空降级 `general`，标题清空 |
| `NLEmbedding` 不可用 / 向量生成失败 / 空文本 | `SemanticIndex.isAvailable == false` 或跳过该 chunk；只走 BM25；不抛错、不阻塞导入 |
| 候选文本过长 | 单候选 > 1500 字符截断 + `…（已截断）`；总预算 ≤ 6000；至少保留第 1 个；按 fused 顺序填充 |
| 无 lexical 但有 semantic / 两者皆空 | 有 semantic 也进入融合；两者皆空返回 `[]` |
| 重复 stableID 导入 | 默认抛 `duplicateDocument(title:)`；UI 弹确认，确认后 `replaceExisting: true` 替换旧文档及 chunks |
| 快速添加缺问题 / 缺答案 | 中文错误 `问题不能为空` / `中文答案和 English answer 至少填写一个`，不落盘 |
| 禁用文档 / 删除 / 清空 | 立即重建 retriever 并原子写盘；禁用/删除/清空后检索不到；清空前 UI 二次确认 |
| 写盘失败 | 抛 `persistenceFailed`（中文提示 `知识库保存失败，请稍后重试`），内存保持旧状态 |
| 持久化文件损坏 | 启动为空库，不崩溃；后续导入正常覆盖写盘 |
| 导入文件 >10MB / 非法类型 / 校验失败 | 复用 `KnowledgeImporter` 中文错误，不部分导入 |
| 导入文件 security-scoped | `startAccessingSecurityScopedResource` + `defer stop`；仅读取文本，不保存外部 URL |
| 模型返回非法 source / none / 缺 use | `AnswerTagParser.finish` 过滤非法 ID，prepared/mixed 无合法来源降级 general，`sourceTitles = []`；UI 不显示虚假标题 |
| 模型返回 general + 合法 source | parser 清空 sourceIDs/sourceTitles；标签仅 `AI 综合回答` |
| 运行态舞台 | 仍无按钮/输入/导航/状态栏/工具栏；知识库控件只在设置页（DEBUG 入口） |

---

## 5. 测试计划

新增/修改测试文件（均为 Apple XCTest，无真实网络/无真实 Key）：

| 文件 | 主要覆盖 |
|---|---|
| `JingYiTests/LLMClientTests.swift`（修改） | 默认 `deepseek-flash` / `deepseek-v4-pro` 请求体含 `thinking: {"type":"disabled"}`；其他模型不含该 key；原有 15 个测试保持通过 |
| `JingYiTests/KnowledgeTokenizerTests.swift`（新增） | 归一化/大小写/空白；复数与所有格；停用词与问题词；中文与中英混合；空字符串不崩溃 |
| `JingYiTests/BM25IndexTests.swift`（新增） | 标准问题排前；alias/keyword 提高排名；字段权重（question > body）；中文查询命中；只返回 >0 且最多 12；同分稳定排序 |
| `JingYiTests/SemanticIndexTests.swift`（新增） | cosine 纯函数（含零向量/维度不一致）；不可用 embedder 返回空；固定向量排序与 0.15 阈值；embeddingText 构造；`NLSentenceEmbedder` 空文本安全 |
| `JingYiTests/PreparedRetrieverTests.swift`（新增） | sample 查询命中 `bio-q12`；alias 查询；half-covered 命中 `half-q1`；语义不可用回退 BM25；semantic-only 命中；RRF 公式；top 8；1500/6000 预算与截断标记；promptID P1…P8 唯一稳定；重复调用可复现；空库返回空 |
| `JingYiTests/KnowledgeStoreTests.swift`（新增） | sample JSON/Markdown 导入；持久化 round-trip；重复 stableID 拒绝/覆盖；快速添加与别名解析/校验/追加；启用/禁用检索消失与恢复；删除/清空；统计与索引状态；损坏文件空库启动；默认路径含 `JingYi/knowledge/documents.json` |
| `JingYiTests/AnswerPipelineRetrievalTests.swift`（新增） | pipeline + 真实 store/retriever：prepared（bio-q12 来源标题）、mixed（half-covered）、general（空库）、非法 source 降级、禁用文档降级、statement 检索、快速添加可检索；`MockLLMClient`（`#if DEBUG`）自动模式 prepared/mixed |
| `JingYiTests/Helpers/KnowledgeTestDoubles.swift`（新增） | 固定向量 `FakeSemanticEmbedder` 等测试替身 |

预计新增测试方法约 40–45 个（总数约 365–370，最终以静态统计为准）；M1/M2/M3/display 既有测试不删除、不弱化。

---

## 6. 静态校验与文档更新

- 新增 `.comate/specs/jingyi-m4-offline-retrieval/verify_static.py`：
  - 必需文件存在；Swift 结构扫描；import 白名单（新增 `NaturalLanguage`、`UniformTypeIdentifiers`）；无声/无 Speech/无 WebSocket/`URLSession` 仅 `LLMClient.swift`/密钥审计；
  - thinking disabled 编码断言；
  - Tokenizer / BM25 / SemanticIndex / PreparedRetriever（RRF/top8/6000/promptID/可复现）断言；
  - KnowledgeStore（持久化路径、atomic、重复覆盖、快速添加、启用/禁用、删除/清空、事务化）断言；
  - Pipeline/AnswerPromptBuilder/AnswerTagParser 集成断言；
  - 设置页三视图控件与文案断言；运行态舞台无控件断言；RootView `-showKnowledgeBase` 与 DEBUG 演示候选注入断言；
  - 测试方法存在性与总数下限；fixtures 与 v1.2 sample 字节一致。
- 更新既有 6 个静态脚本：`allowed_imports` 加入 `NaturalLanguage`、`UniformTypeIdentifiers`；RootView 断言适配自定义 init 与知识库入口；`URLSession` 白名单继续仅 `JingYi/AI/LLMClient.swift`；测试计数下限更新。
- 更新 `README.md`：M3 修正（thinking disabled 覆盖说明）、M4 状态、文件树、测试总数、静态脚本、验证矩阵、待验证清单（真实 DeepSeek 接口/Key、真实讯飞 V2.0、真机音频、人工视觉验收、M5–M6）、里程碑表。
- 编写 `.comate/specs/jingyi-m4-offline-retrieval/summary.md`：如实记录修改文件、静态校验结果、未验证项、Codemagic 状态。
- 不修改冻结的 `JingYi-iPad-Framework-v1.2/**`、`JingYi-iPad-Framework-v1.1/**`、`.github/workflows/ios-test.yml`、`codemagic.yaml`。

---

## 7. 预期结果

1. 静态校验 7 个脚本全部 0 失败（M4 新增 + 既有 6 个适配后）；测试方法总数按实际统计写入文档。
2. 代码层面：`deepseek-flash` / `deepseek-v4-pro` 请求体带 `thinking: {"type":"disabled"}`，其他模型不带；本地知识库可导入 JSON/Markdown/TXT、快速添加、启用/禁用、删除、清空、持久化；sample 查询命中 `bio-q12`；half-covered 查询命中 `half-q1`；混合 RRF/top 8/6000 预算/promptID 稳定；pipeline 使用检索候选并把来源标题写入 `AIAnswer`；设置页知识库界面具备导入/快速添加/启停/删除/测试检索。
3. 提交并推送一次到 `main`；提示用户手动在 Codemagic 触发 `iOS Simulator Build and Test` 新构建并回传日志（含 `Executed … tests` 与 `TEST SUCCEEDED`），在此之前不声称构建通过。
4. 保持「待验证」：真实 DeepSeek（`deepseek-flash` / `deepseek-v4-pro`、thinking disabled 真实行为）接口与 Key、真实讯飞同声传译 V2.0、真机音频采集、知识库/设置页/双栏舞台人工视觉验收；M5/M6 未开始。
