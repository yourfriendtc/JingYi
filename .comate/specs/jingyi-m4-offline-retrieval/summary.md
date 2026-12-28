# 静译 iPad · M3 修正（DeepSeek thinking disabled）+ M4 离线阶段（知识库存储、BM25/语义混合检索、回答接入、知识库设置页）总结

日期：2026-12-28
范围：用户指定的 M3 修正（DeepSeek `deepseek-flash` / `deepseek-v4-pro` 关闭 thinking）与 M4 离线阶段（依据 docs/04、docs/05）；**不接真实 DeepSeek 接口/Key、不接真实讯飞 V2.0 adapter、不做 M5 设置向导/Keychain、不做真机验收**；不把真实接口/真机/人工视觉验收标为通过；不修改冻结的 v1.2 规格原文与 samples。
前置事实：`9fac131` 的 Codemagic 构建日志 `** TEST SUCCEEDED **` 已确认（2026-12-28 01:12:59，粘贴片段未含 `Executed` 计数行）；本轮前 HEAD `3a494eb`，静态发现 325 个测试方法、64 个 Swift 文件；6 个静态校验脚本通过（M3 33 / M2 34 / display 28 / rework 57 / M1 22 / M0 50）。

## 1. 实现内容

### 1.1 M3 修正：DeepSeek thinking disabled

| 文件 | 类型 | 内容 |
|---|---|---|
| `JingYi/AI/LLMClient.swift` | 修改 | 新增 `LLMThinkingConfig`（`type`）；`LLMChatRequest` 增加 `thinking: LLMThinkingConfig?` 与 `CodingKeys.thinking`（nil 时 JSON 省略）；`LLMRequestBuilder` 增加 `thinkingDisabledModels = ["deepseek-flash", "deepseek-v4-pro"]`、`disabledThinking`、`thinkingConfig(for:)`（trim + 小写精确匹配），`makeRequest` 传入 |
| `JingYiTests/LLMClientTests.swift` | 修改 | 现有请求体测试断言 `thinking == {"type":"disabled"}`；新增 `testRequestBuilderSendsThinkingDisabledOnlyForDeepSeekModels` 覆盖 `deepseek-flash` / `deepseek-v4-pro` / 带空白大写 `DeepSeek-Flash` / `deepseek-chat` / `gpt-4o-mini` / 空模型名 |
| `.comate/specs/jingyi-m3-offline-pipeline/verify_static.py` | 修改 | 新增 thinking disabled 编码与测试断言（M3 检查 33 → 34 项） |
| `README.md` | 修改 | 记录 thinking disabled 覆盖（冻结 v1.2 docs/03 未改） |

### 1.2 M4 离线阶段

| 文件 | 类型 | 内容 |
|---|---|---|
| `JingYi/Knowledge/KnowledgeTokenizer.swift` | 新增 | `stopwords`、`normalize`（precomposed/小写/空白压缩）、`tokens`（`NLTokenizer(unit: .word)`、英文停用词过滤、中文词 + 字符 bigram、空输入安全）、`normalizeEnglishToken`（所有格/复数轻量归一）、`containsCJK` |
| `JingYi/Knowledge/BM25Index.swift` | 新增 | 字段加权（question 3.0 / aliases 2.5 / keywords 2.0 / title 1.5 / answers-or-body 1.0）、`k1=1.5`、`b=0.75`、idf 公式、加权 tf/avgdl、只返回 score > 0、降序 + chunkID 升序稳定排序、默认 top 12 |
| `JingYi/Knowledge/SemanticIndex.swift` | 新增 | `SemanticEmbedder` 协议、`NLSentenceEmbedder`（`NLEmbedding.sentenceEmbedding(for: .english)`，空文本/不可用返回 nil）、`DisabledSemanticEmbedder`、`SemanticIndex`（`embeddingText`、跳过失败 chunk、`isAvailable`、阈值 `> 0.15`、cosine 纯函数、top 12、稳定排序） |
| `JingYi/Knowledge/PreparedRetriever.swift` | 新增 | BM25 top 12 + Semantic top 12 → RRF `1/(60+rank)` → 稳定排序 top 8 → `AnswerPromptBuilder.renderedCandidateText` 预算、单候选 1500 截断 + `…（已截断）`、总预算 6000（至少保留首个）→ promptID P1…P8；`retrieve(query:semanticQuery:)`、`isSemanticAvailable`、`rrfScore` |
| `JingYi/Knowledge/KnowledgeStore.swift` | 新增 | `KnowledgeStoreError`；`@MainActor @Observable`；默认目录 `Application Support/JingYi/knowledge/documents.json`；Codable 快照 + `.atomic` 写入；init 加载/损坏回退空库；`importFile`（security-scoped、重复 stableID 拒绝、`replaceExisting` 替换）；`quickAddQA` / `parseAliases` / 校验；`setEnabled` / `deleteDocument` / `deleteAll`；`enabledQACount` / `enabledNoteCount` / `chunkCount(forDocumentID:)` / `indexStatusText`；`retrieve(query:)` / `candidates(for:)`；事务化 `apply`（先构建 retriever → 写盘 → 替换内存） |
| `JingYi/Knowledge/KnowledgeID.swift` | 修改 | 新增 `quickNamespace` 与 `quickChunkID(uuid:)`（`quick-<小写 uuid>`） |
| `JingYi/Domain/KnowledgeChunk.swift` | 修改 | `KnowledgeHit` 增加 `let renderedText: String?`（初始化默认 nil，兼容 M3 调用） |
| `JingYi/AI/AnswerPromptBuilder.swift` | 修改 | 新增 `renderedCandidateText(for:promptID:)`；`truncateWithMarker` 改为 internal；`renderCandidates` 优先使用 `hit.renderedText` 并保留 1500/6000 防御性截断；system prompt 与 user 模板逐字不变 |
| `JingYi/UI/Settings/KnowledgeBaseView.swift` | 新增 | 知识库设置页：状态（`已启用 N 条问答 · M 段笔记` + `indexStatusText`）、`导入文件`（`.fileImporter` + UniformTypeIdentifiers + 覆盖确认）、`添加问答`/`测试检索` sheet、文档列表（标题/条目数/启用 Toggle/删除）、空库提示、`清空知识库` 二次确认、隐私 footer、单一 `.alert(item:)` |
| `JingYi/UI/Settings/QuickAddQAView.swift` | 新增 | 问题、别名（选填，逗号或换行分隔）、中文标准答案、English answer、取消/保存、中文错误提示 |
| `JingYi/UI/Settings/KnowledgeRetrievalTestView.swift` | 新增 | 输入问题 + 检索（不调用大模型）、候选数量、前 5 个标题/lexical·semantic·fused 分数/前 120 字符摘要、无候选提示 |
| `JingYi/App/RootView.swift` | 修改 | DEBUG 自定义 init 创建共享 `DisplaySettingsStore` / `KnowledgeStore` / `AutoSessionCoordinator`（注入 `knowledge.candidates(for:)`）；新增 `-showKnowledgeBase` 分支；保留 `-showDisplaySettings`、双栏舞台与 Release 占位 |
| `JingYiTests/KnowledgeTokenizerTests.swift` | 新增（7） | 归一化/大小写/空白、复数与所有格、停用词与问题词、中文与中英混合、空/纯空白/标点 |
| `JingYiTests/BM25IndexTests.swift` | 新增（7） | 标准问题排前、alias/keyword 提高排名、字段权重、中文查询、最多 12 与 0 分过滤、同分稳定排序、空索引/空查询 |
| `JingYiTests/SemanticIndexTests.swift` | 新增（6） | cosine 已知向量/零向量/维度不一致、不可用 embedder、固定向量排序与 0.15 阈值、跳过失败 chunk、embeddingText、NLSentenceEmbedder 空文本 |
| `JingYiTests/PreparedRetrieverTests.swift` | 新增（12） | sample 查询命中 `bio-q12`、alias 查询、half-covered 命中 `half-q1`、RRF 公式、semantic-only、hybrid RRF、语义不可用回退 BM25、top 8 + P1…P8、1500/6000 预算与截断、首个超大候选保留、可复现、空库/空查询 |
| `JingYiTests/KnowledgeStoreTests.swift` | 新增（15） | sample JSON 与 Markdown/TXT 导入、非法类型不落盘、重复 stableID 拒绝/覆盖、half-covered 导入、快速添加/别名解析/校验/追加、启用禁用检索消失与恢复、删除/清空、索引状态、损坏文件空库启动、默认路径 |
| `JingYiTests/AnswerPipelineRetrievalTests.swift` | 新增（9） | pipeline + 真实 store/retriever：prepared（`bio-q12` 来源标题）、mixed（half-covered）、general（空库）、非法 source P99 降级、sources none 降级、禁用文档降级、statement 检索、快速添加可检索、`MockLLMClient`（`#if DEBUG`）自动模式 prepared/mixed |
| `JingYiTests/AnswerPromptBuilderTests.swift` | 修改（+1） | `renderedText` 优先使用与超长防御性截断、`renderedCandidateText` 内容 |
| `JingYiTests/Helpers/KnowledgeTestDoubles.swift` | 新增 | `FakeSemanticEmbedder`、`makeTestChunk` |
| `.comate/specs/jingyi-m4-offline-retrieval/*` | 新增 | 本 doc / tasks / summary / verify_static.py（33 项） |
| 既有静态脚本（M0/M1/rework/M2/display/M3） | 修改 | `allowed_imports` 加入 `NaturalLanguage`、`UniformTypeIdentifiers`；display/M3 RootView 断言适配自定义 init 与 `-showKnowledgeBase`；测试计数下限保持/同步 |

未修改：`JingYi-iPad-Framework-v1.2/**`、`JingYi-iPad-Framework-v1.1/**`、`.github/workflows/ios-test.yml`、`codemagic.yaml`、`JingYi/UI/Runtime/*`、`JingYi/Session/*`、`MockLLMClient.swift`、`KnowledgePackV1.swift`、`KnowledgeChunker.swift`、`KnowledgeImporter.swift`。

## 2. 关键行为

- **thinking disabled**：仅 `deepseek-flash` / `deepseek-v4-pro`（trim + 小写精确匹配）请求体顶层带 `"thinking": {"type":"disabled"}`；其他模型 JSON 中不存在 `thinking` key；不改变 SSE/错误/重试/Mock 行为。
- **持久化**：`KnowledgeStore` 每次变更（导入、覆盖、快速添加、启停、删除、清空）都先构建新 `PreparedRetriever`（仅启用文档 chunks）→ `.atomic` 写 `documents.json` → 成功后才替换内存；写盘失败抛 `KnowledgeStoreError.persistenceFailed` 且内存不变；损坏快照以空库启动不崩溃。
- **快速添加**：`我的问答`（stableID `quick-add`）承载所有快速添加条目；`quick-<UUID>`；问题必填、中英文答案至少一个；别名按 `,`/`，`/换行拆分去重；保存后立即重建索引并持久化。
- **检索**：BM25 字段加权 + 停用词/轻量复数/中文 bigram；`NLEmbedding` 可用则语义检索（cosine > 0.15），不可用/失败则纯 BM25；RRF 融合、top 8、稳定排序（同分 chunkID 升序）；单候选 >1500 字符截断 + `…（已截断）`，总预算 ≤6000，至少保留首个；promptID P1…P8；相同输入重复调用结果一致。
- **回答接入**：`AnswerPipeline` 在 LLM 前调用 `candidatesProvider(job)`（`KnowledgeStore.candidates(for:)`：query = 目标英文 + `\n` + 目标中文，semanticQuery = 目标英文）；`renderedText` 进入 prompt；`AnswerTagParser.finish` 用本次 P1…P8 与 `itemTitle ?? documentTitle` 校验，非法 source/none/缺 `<use>` 或空库/禁用导致无合法来源时降级 `general` 并清空标题；`AIAnswer.mode/sourceTitles` 与 `AnswerPresentation.sourceLabel` 显示三种标签。
- **UI**：知识库控件只在设置页（DEBUG `-showKnowledgeBase`）；运行态 `SubtitleStageView`/两列仍无按钮/输入/导航/状态栏/工具栏；DEBUG 演示协调器候选来自共享 `KnowledgeStore`；Release 仍为占位「静译」。

## 3. 实际运行的静态校验（Windows）

| 命令 | 结果 |
|---|---|
| `python .comate/specs/jingyi-m4-offline-retrieval/verify_static.py` | **33 passed, 0 failed**；383 个测试方法、79 个 Swift 文件；退出码 0 |
| `python .comate/specs/jingyi-m3-offline-pipeline/verify_static.py` | **34 passed, 0 failed**；退出码 0 |
| `python .comate/specs/jingyi-m2-offline-stage/verify_static.py` | **34 passed, 0 failed**；退出码 0 |
| `python .comate/specs/jingyi-display-font-scale/verify_static.py` | **28 passed, 0 failed**；退出码 0 |
| `python .comate/specs/jingyi-m1-rework/verify_static.py` | **57 passed, 0 failed**；退出码 0 |
| `python .comate/specs/jingyi-m1-pure-logic/verify_static.py` | **22 passed, 0 failed**；退出码 0 |
| `python .comate/specs/jingyi-m0-skeleton/verify_static.py` | **50 passed, 0 failed**；退出码 0 |

测试方法总数 383 = 原 325 + M4/修正新增 58（`LLMClientTests` +1、`AnswerPromptBuilderTests` +1、Tokenizer 7、BM25 7、Semantic 6、PreparedRetriever 12、KnowledgeStore 15、AnswerPipelineRetrieval 9）。静态校验不等同于编译/XCTest 实跑。

## 4. 与 doc.md 的差异说明

- `KnowledgeStore` 索引同步重建、不持久化 embedding 缓存：不显示 `正在建立语义索引…`，仅 `索引完成` / `语义索引不可用，使用关键词检索`（doc 已记录此决定）。
- `KnowledgeBaseView` 使用单一 `.alert(item:)`（`Alert` 旧 API）统一处理消息/覆盖确认/清空确认，避免同一视图多 alert 冲突；编译时可能有 deprecation 警告，不影响功能。
- `AnswerPromptBuilder.renderCandidates` 对 `renderedText` 使用 `[Range<Int>]()` 显式空数组，避免三元表达式类型推断问题。
- `KnowledgeTokenizer.normalize` 用 `scalar.value` 数值 switch 处理换行/制表符，避免 Unicode.Scalar 字面量匹配差异。
- 快速添加文档 `我的问答` 已存在且被禁用时保持其禁用状态（新条目随文档不参与检索，UI 可重新启用）；doc 已记录。

## 5. 提交与 Codemagic 验证状态

- 本轮改动提交并推送至 `main`：`8adf66d Add M4 offline knowledge retrieval and disable DeepSeek thinking`、`56f3ea0 Use plain privacy section in knowledge base settings`；未修改 `.github/workflows/ios-test.yml` 与 `codemagic.yaml`，未轮询。
- **Codemagic 新构建实际结果（用户提供日志片段，2026-12-28 01:51:47）**：构建与测试运行完成，日志 `Testing started completed`（30.764 秒）与 **`** TEST SUCCEEDED **`**。粘贴片段只含尾部结果行，未包含提交号与 `Executed … tests` 计数行，因此测试计数未在日志中直接看到（静态发现 383 个测试方法、79 个 Swift 文件）。按时间顺序对应最新提交 `56f3ea0`（含 `8adf66d` 的 M3 thinking 修正与 M4 实现）；M3 thinking 修正与 M4 离线阶段已完成真实编译与全量单测；真实 DeepSeek 接口/Key、真实讯飞 V2.0、真机音频、人工视觉验收与 `NLEmbedding` 实际召回仍为待验证。
- **第二次 Codemagic 日志片段（用户提供，2026-12-28 02:05:52）**：`Testing started completed`（42.568 秒）与 **`** TEST SUCCEEDED **`**；按时间顺序对应文档提交 `76426f1`（仅 README/spec 文档，代码与 `56f3ea0` 相同）。粘贴片段同样未含提交号与 `Executed … tests` 计数行，静态发现仍为 383 个测试方法、79 个 Swift 文件。

## 6. 未验证项

| 项目 | 状态 |
|---|---|
| Codemagic 新构建（M3 thinking disabled + M4，静态发现 383 测试） | **已确认 `** TEST SUCCEEDED **`**（2026-12-28 01:51:47 用户提供日志片段，30.764 秒；粘贴片段未含提交号与 `Executed … tests` 计数行） |
| Xcode 16.4 编译 M4 新 Swift 代码（`NaturalLanguage`/`UniformTypeIdentifiers`、`@Observable KnowledgeStore`、`PreparedRetriever`、SwiftUI 知识库三视图、RootView 自定义 init） | **已通过**（`56f3ea0` 的 Codemagic 构建与测试 `TEST SUCCEEDED`） |
| 真实 DeepSeek（`deepseek-flash` / `deepseek-v4-pro`）流式接口、测试连接、thinking disabled 真实行为、401/402/429 真实响应 | **待验证**（无真实 Key；Key 不进代码/测试/日志） |
| 真实讯飞同声传译 V2.0（endpoint/鉴权/serviceId/参数/响应字段/`sentenceKey`） | **待验证**（真实 adapter 未实现；必须以控制台 V2.0 文档为准，禁止照抄 V1） |
| 真机音频采集（麦克风权限、`AVAudioConverter`、中断/路由/切后台） | **待验证**（保持） |
| 知识库设置页/测试检索/双栏舞台人工视觉验收；导入文件选择器实际交互；`NLEmbedding` 在模拟器/真机可用性与实际语义召回质量 | **待验证**（未做人工验收/真机验证） |
| M5（设置向导/Keychain/生命周期/测试连接 UI）/ M6（加固/真机验收） | 未开始 |
