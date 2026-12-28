# 静译 iPad · M3 修正（DeepSeek thinking disabled）+ M4 离线阶段（知识库存储、BM25/语义混合检索、回答接入、知识库设置页）任务计划

- [✓] Task 1: M3 修正：DeepSeek 模型请求体发送 `thinking: {"type":"disabled"}`
    - 1.1: 修改 `JingYi/AI/LLMClient.swift`：新增 `LLMThinkingConfig`（`Encodable, Equatable, Sendable`，`type` 字段）；`LLMChatRequest` 增加 `let thinking: LLMThinkingConfig?` 与 `CodingKeys.thinking`（nil 时 JSON 省略该 key）
    - 1.2: 在 `LLMRequestBuilder` 增加 `thinkingDisabledModels = ["deepseek-flash", "deepseek-v4-pro"]`、`disabledThinking`、`thinkingConfig(for:)`（trim + 小写精确匹配），`makeRequest` 构造请求体时传入；不改 SSE/错误/重试逻辑
    - 1.3: 修改 `JingYiTests/LLMClientTests.swift`：现有请求体测试断言默认 `deepseek-flash` 的 `thinking == {"type":"disabled"}`；新增矩阵测试覆盖 `deepseek-flash` / `deepseek-v4-pro` / `deepseek-chat` / `gpt-4o-mini` / 空模型名 / 带空白大写模型名（其他模型 JSON 中无 `thinking` key）
    - 1.4: 更新 `.comate/specs/jingyi-m3-offline-pipeline/verify_static.py`：增加 `LLMThinkingConfig` / `thinking` 字段与测试断言，保持既有检查全部通过

- [✓] Task 2: 实现 KnowledgeTokenizer 纯函数与测试
    - 2.1: 新建 `JingYi/Knowledge/KnowledgeTokenizer.swift`：`stopwords`、`normalize`（precomposed/小写/空白压缩）、`tokens`（`NLTokenizer(unit: .word)`、英文停用词过滤、中文词 + 字符 bigram、空输入安全）、`normalizeEnglishToken`（所有格/复数轻量归一）、`containsCJK`
    - 2.2: 新建 `JingYiTests/KnowledgeTokenizerTests.swift`：归一化/大小写/多空白、复数与所有格、停用词与问题词、中文与中英混合、空/纯空白/标点不崩溃

- [✓] Task 3: 实现 BM25Index 与测试
    - 3.1: 新建 `JingYi/Knowledge/BM25Index.swift`：字段加权（question 3.0 / aliases 2.5 / keywords 2.0 / title 1.5 / answers-or-body 1.0）、`k1=1.5`、`b=0.75`、idf 公式、加权 tf 与 avgdl、仅返回 score > 0、降序 + chunkID 升序稳定排序、默认 top 12、空索引/空查询安全
    - 3.2: 新建 `JingYiTests/BM25IndexTests.swift`：标准问题排前、alias/keyword 提高排名、字段权重（question > body）、中文查询命中、最多 12 与 0 分过滤、同分稳定排序

- [✓] Task 4: 实现 SemanticIndex、SemanticEmbedder 与测试
    - 4.1: 新建 `JingYi/Knowledge/SemanticIndex.swift`：`SemanticEmbedder` 协议、`NLSentenceEmbedder`（`NLEmbedding.sentenceEmbedding(for: .english)`，空文本/不可用返回 nil）、`DisabledSemanticEmbedder`、`SemanticIndex`（`embeddingText`、构建时跳过失败 chunk、`isAvailable`、阈值 `> 0.15`、cosine 纯函数、top 12、稳定排序）
    - 4.2: 新建 `JingYiTests/SemanticIndexTests.swift`：cosine 已知向量/零向量/维度不一致、不可用 embedder 返回空、固定向量排序与 0.15 阈值、`embeddingText`（QA/note）、`NLSentenceEmbedder` 空文本安全
    - 4.3: 新建 `JingYiTests/Helpers/KnowledgeTestDoubles.swift`：`FakeSemanticEmbedder`（可配置向量映射/可用性）与 chunk 构造辅助函数，供 SemanticIndex/PreparedRetriever/KnowledgeStore/AnswerPipeline 测试复用

- [✓] Task 5: 扩展 KnowledgeHit 与 AnswerPromptBuilder（retriever 渲染文本接入）
    - 5.1: 修改 `JingYi/Domain/KnowledgeChunk.swift`：`KnowledgeHit` 增加 `let renderedText: String?`，初始化参数默认 `nil`（保持 M3 调用兼容）
    - 5.2: 修改 `JingYi/AI/AnswerPromptBuilder.swift`：新增 `renderedCandidateText(for:promptID:)`；`truncateWithMarker` 改为 internal；`renderCandidates` 在 `hit.renderedText` 非 nil 时直接使用并仍做 1500/6000 防御性截断；system prompt 与 user 模板逐字不变
    - 5.3: 修改 `JingYiTests/AnswerPromptBuilderTests.swift`：新增 `renderedText` 优先使用与超长防御性截断测试，确认原有测试保持通过

- [✓] Task 6: 实现 PreparedRetriever 混合检索与测试
    - 6.1: 新建 `JingYi/Knowledge/PreparedRetriever.swift`：BM25 top 12 + Semantic top 12（不可用则空）、RRF `1/(60+rank)`、稳定排序、top 8、按 `AnswerPromptBuilder.renderedCandidateText` 计算预算、单候选 1500 截断 + `…（已截断）`、总预算 6000（至少保留首个）、promptID P1…P8、`retrieve(query:semanticQuery:)`、`isSemanticAvailable`、`rrfScore`
    - 6.2: 新建 `JingYiTests/PreparedRetrieverTests.swift`：sample 查询命中 `bio-q12`、alias 查询、half-covered 命中 `half-q1`、语义不可用回退 BM25、semantic-only 命中、RRF 公式、top 8、1500/6000 预算与截断标记、promptID 唯一稳定、重复调用可复现、空库/空查询返回空

- [✓] Task 7: 实现 KnowledgeStore 持久化与管理及测试
    - 7.1: 修改 `JingYi/Knowledge/KnowledgeID.swift`：新增 `quickNamespace` 与 `quickChunkID(uuid:)`（输出 `quick-<小写 uuid>`）
    - 7.2: 新建 `JingYi/Knowledge/KnowledgeStore.swift`：`KnowledgeStoreError`；`@MainActor @Observable final class KnowledgeStore`；默认目录 `Application Support/JingYi/knowledge/documents.json`；快照 Codable + `.atomic` 写入；init 加载/损坏回退空库；`importFile`（security-scoped、重复 stableID 拒绝、`replaceExisting` 替换）；`quickAddQA` / `parseAliases` / 校验；`setEnabled` / `deleteDocument` / `deleteAll`；`enabledQACount` / `enabledNoteCount` / `chunkCount(forDocumentID:)` / `indexStatusText`；`retrieve(query:)` / `candidates(for:)`；事务化 `apply`（先构建 retriever → 写盘 → 替换内存）
    - 7.3: 新建 `JingYiTests/KnowledgeStoreTests.swift`：sample JSON 与 Markdown/TXT 导入、持久化 round-trip、重复 stableID 拒绝与覆盖、快速添加/别名解析/校验/追加、启用禁用检索消失与恢复、删除/清空、统计与索引状态、损坏文件空库启动、默认路径含 `JingYi/knowledge/documents.json`

- [✓] Task 8: 实现知识库设置页与 RootView 接入
    - 8.1: 新建 `JingYi/UI/Settings/KnowledgeBaseView.swift`：状态区（`已启用 N 条问答 · M 段笔记` + `indexStatusText`）、`导入文件`（`.fileImporter` + UniformTypeIdentifiers + 覆盖确认）、`添加问答`/`测试检索` sheet、文档列表（标题/条目数/Toggle/删除）、空库提示、`清空知识库` 二次确认、隐私 footer、单一 `.alert(item:)`
    - 8.2: 新建 `JingYi/UI/Settings/QuickAddQAView.swift`：问题、别名（选填，逗号或换行分隔）、中文标准答案、English answer、取消/保存、错误中文提示
    - 8.3: 新建 `JingYi/UI/Settings/KnowledgeRetrievalTestView.swift`：输入问题 + 检索、候选数量、前 5 个标题/lexical/semantic/fused 分数/前 120 字符摘要、无候选提示 `没有找到可能相关的备课内容，将使用 AI 综合回答`
    - 8.4: 修改 `JingYi/App/RootView.swift`：DEBUG 自定义 init 创建共享 `DisplaySettingsStore` / `KnowledgeStore` / `AutoSessionCoordinator`（注入 `knowledge.candidates(for:)`）；新增 `-showKnowledgeBase` 分支；保留 `-showDisplaySettings`、双栏舞台与 Release 占位；不修改运行态舞台/两列 UI

- [✓] Task 9: AnswerPipeline + 检索/来源校验集成测试
    - 9.1: 新建 `JingYiTests/AnswerPipelineRetrievalTests.swift`：prepared（sample 查询命中 bio-q12，来源标题 `Mitosis vs. meiosis`，标签 `备课资料 · Mitosis vs. meiosis`）、mixed（half-covered 夹具，标签 `备课资料 + AI 补充 · ATP and cellular respiration`）、general（空库）、非法 source（P99/none）降级 general 且无标题、禁用文档降级、statement 任务检索、快速添加问答可检索、`MockLLMClient`（`#if DEBUG`）自动模式 prepared/mixed
    - 9.2: 核对 `AnswerPipeline` 调用顺序（`candidatesProvider(job)` 在 `AnswerPromptBuilder.build` 与 `client.stream` 之前）与 `AnswerTagParser.finish` 的 `validSourceIDs` / `titles` 映射，不改动 M3 单 worker/重试/取消语义

- [✓] Task 10: 静态校验脚本（新增 M4 并适配既有 6 个）全部跑通
    - 10.1: 新建 `.comate/specs/jingyi-m4-offline-retrieval/verify_static.py`：必需文件、结构扫描、import 白名单（含 NaturalLanguage/UniformTypeIdentifiers）、无声/Speech/WebSocket/URLSession 仅 LLMClient/密钥审计、thinking disabled、Tokenizer/BM25/SemanticIndex/PreparedRetriever/KnowledgeStore/Pipeline/UI/RootView 断言、测试方法存在与总数、fixtures 哈希一致
    - 10.2: 更新 M0/M1/rework/M2/display/M3 既有静态脚本：allowed_imports 加入 `NaturalLanguage`、`UniformTypeIdentifiers`；RootView 断言适配自定义 init、`-showKnowledgeBase` 与知识库候选注入；URLSession 白名单保持仅 `JingYi/AI/LLMClient.swift`；测试计数下限同步
    - 10.3: 运行全部 7 个静态校验脚本，确认 0 失败并记录通过数与 Swift 测试方法总数/文件数

- [✓] Task 11: 更新 README 与编写 summary.md
    - 11.1: 更新 `README.md`：M3 修正（thinking disabled 覆盖说明，不修改冻结 v1.2 原文）、M4 状态、文件树、Mac 验证步骤（`-showKnowledgeBase` 与测试检索）、测试总数、静态脚本列表、验证矩阵、待验证清单（真实 DeepSeek/讯飞 V2.0/真机音频/人工视觉验收/M5–M6）、里程碑表
    - 11.2: 编写 `.comate/specs/jingyi-m4-offline-retrieval/summary.md`：如实记录修改文件、静态校验结果、未验证项与 Codemagic 状态

- [✓] Task 12: 提交推送并等待 Codemagic 新构建
    - 12.1: 提交本轮改动并推送一次到 `main`；不修改 `.github/workflows/ios-test.yml` 与 `codemagic.yaml`，不轮询 GitHub Actions
    - 12.2: 告知用户手动在 Codemagic 触发 `iOS Simulator Build and Test` 新构建并回传日志；实际日志片段（2026-12-28 01:51:47，`Testing started completed` 30.764 秒）确认 `** TEST SUCCEEDED **`，已写入 README 与本 summary（粘贴片段未含提交号与 `Executed … tests` 计数行，静态发现 383 个测试方法、79 个 Swift 文件）
