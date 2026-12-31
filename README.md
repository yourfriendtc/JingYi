# 静译 · 全自动双语字幕（iPad + iPhone）

一个同时支持 iPad 与 iPhone 的原生 SwiftUI App（iOS 17.0+，`TARGETED_DEVICE_FAMILY = "1,2"`，同一份 App target / 同一份 unsigned IPA）：英文声音来自另一台设备，设备只通过麦克风收音；讯飞同声传译流式输出英文原文 + 中文翻译；DeepSeek（OpenAI 兼容）结合本地备课知识库自动给出中文 / English 回答。**全程不出声；运行态自动流程进入后零操作，仅右上角保留低对比度「退出字幕」确认入口（四指长按全屏为备用入口）。**

- **设备与布局**：iPad 保持横屏左右 45%/55%、竖屏上下 45%/55%；iPhone 无论横屏/竖屏都使用紧凑上下分栏（上字幕 45% 高度、下回答 55% 高度），并按灵动岛/刘海/底部 Home 指示条安全区收缩前景内容。

完整产品/架构/接入/知识库/提示词/验收规格位于 [`JingYi-iPad-Framework-v1.2/JingYi-iPad-Framework/`](JingYi-iPad-Framework-v1.2/JingYi-iPad-Framework/README.md)（v1.2 为当前唯一有效版本；v1.1 已废弃，不再采用）。

## 当前状态（M0 / M1 / M2 离线阶段与字幕文字大小显示设置已完成真实编译与全量单测；M3 离线阶段已完成真实编译与全量单测，`9fac131` 的 Codemagic 新构建日志 `** TEST SUCCEEDED **`；M3 thinking disabled 修正与 M4 离线阶段已完成真实编译与全量单测，`56f3ea0` 的 Codemagic 新构建日志 `** TEST SUCCEEDED **`；**讯飞同声传译 V2.0 真实 live smoke 已通过（2026-12-28 10:58:27 UTC：`rawUpgrade=status=101`、`handshake=success state=listening`、`asrFrames=12`、`transFrames=1`、`TEST SUCCEEDED` 1 test / 0 failures；目前为 1 条短英文、1 条 trans，后续可保存脱敏 fixture）**；M5 设置向导/Keychain/配置/测试连接/生命周期已实现、静态校验通过，Codemagic 全量 `ios-simulator-test` 新构建待验证；新增独立 Codemagic workflow `iOS Unsigned IPA` 用于生成未签名 IPA，待实际构建验证；M2 真机音频、真实 DeepSeek 接口与真实测试连接待验证）

- **M0 已完成**：规格文档阅读（v1.2）与摘要、风险清单、M0→M6 计划；Xcode 工程骨架（`JingYi` App target + `JingYiTests` 测试 target）；占位源码；资源与隐私清单；静态校验脚本。
- **iPhone 支持（2026-12-29）**：同一 App target 同时支持 iPhone 与 iPad（`TARGETED_DEVICE_FAMILY = "1,2"`，iOS 17.0+，Bundle ID `com.jingyi.ipad` 不变，无新增依赖/签名）；新增 `StageLayout` 纯逻辑（iPad 横屏左右/竖屏上下，iPhone 始终上下 45/55）；`SubtitleStageView` 在 iPhone 上按安全区收缩前景并采用紧凑上下分栏，列组件新增 `compact` 内边距，退出确认遮罩使用 `ViewThatFits` 横/纵自适应且按钮 ≥44×44pt；Info.plist 方向保持 Portrait/LandscapeLeft/LandscapeRight（无倒置），`UIRequiresFullScreen = YES` 保留（iPhone 系统忽略）；Codemagic `ios-simulator-test` 增加 iPhone 模拟器全量测试步骤，`ios-unsigned-ipa` 增加校验并打印 `UIDeviceFamily`（必须含 1 和 2）、方向列表与 `lipo -info`（含 arm64）；新增 `StageLayoutTests` 与 `JingYiSkeletonTests` 设备族/方向测试；静态校验通过，**Codemagic 的 iPad/iPhone 模拟器测试与 unsigned IPA 新构建待用户回传日志验证**。
- **M1 已完成真实编译与全量单测**：Domain 模型；`QuestionDetector`；`ParagraphAggregator`（可注入调度器）；`AnswerTagParser`（含来源校验/降级）；`SSEDecoder`；`LLMURLNormalizer`；`XunfeiAuth`；`XunfeiResultAssembler`（合成 fixture）；`KnowledgePackV1`/`KnowledgeChunker`/`KnowledgeImporter`/`KnowledgeID`；`AnswerPromptBuilder`。
- **M1 返工与 3 个遗留修复已完成（commit `2118b5a`）**：
  1. `XunfeiResultAssembler`：按 `sentenceKey` 句子状态机；禁止按文本相同忽略 final；旧句 draining 等待迟到译文/窗口，所有发 final 路径先按句序 flush 更老 draining；非法 `rpl` 整帧忽略且不设置 final；
  2. 统一上下文：总 context 最多 4 条（含 pending，按用户指令覆盖文档旧表述）；
  3. 知识库无歧义全局 ID：`KnowledgeID` 命名空间 + 组件百分号转义——JSON chunk `json/<pack>/<item>`（`#chunk-N` 拆分后缀安全），Markdown/TXT `text/<format>/<title>/<hash>` 包含格式与标题转义；`XunfeiAuth` query 严格编码（`+` → `%2B`）；
  4. 其余 P1：JSON note 走 `KnowledgeChunker`、字段类型校验、10MB 文字入口、overlap 预算、context 协议标签清洗、截断候选仅在保留实质正文时追加、空壳候选过滤。
- **M2 离线阶段已完成真实编译与全量单测**（无密钥、不接真实讯飞/DeepSeek/检索/真机；**真机音频采集与真实讯飞接口保持「待验证」**）：
  - `AudioCaptureService`（`AVAudioApplication` 权限包装、`.playAndRecord` 只输入、input tap 拷贝、串行队列 `AVAudioConverter` → 16 kHz PCM16 mono、40ms/640 采样/1280 字节 `AudioChunk`、`PCM16Chunker`、中断/路由/mediaServicesWereReset、`suspendForBackground()`/`resumeIfSuspended()`）；
  - `SpeechTranslationEngine` 协议 + `MockTranslationEngine`（`#if DEBUG`；问句 partial→final + 两条陈述 + 中文 + 模拟重连 + 新会话新 id）；
  - 临时字幕舞台 `SubtitleStageView` / `SubtitleStageModel`（暖纸白/墨绿、最近 3 条、无控件、明显「演示模式」；DEBUG 显示、Release 保留占位；**M3 起 `SubtitleStageModel` 由 `AutoSessionCoordinator` 取代，`SubtitleStageView` 升级为双栏**）；
  - `XunfeiWireModels` 骨架（请求配置集中且全部标「待验证」、请求帧 0/1/2 状态、响应信封/文本结果解码、`tts_results` 完全忽略、业务/格式错误、归一化 fragment + `sentenceKey` 回退假设，全部合成 fixture 测试）。
- **真实构建与全量单测结果（2026-12-27，用户提供的 Codemagic 日志）**：
  - 环境：**Codemagic macOS + Xcode 16.4 + iPad Pro 11-inch (M4) 模拟器**；提交 **`0f8c40e`**；
  - 结果：**254 个测试全部通过（254/254），日志 `TEST SUCCEEDED`**；因此 **M0、M1 与 M2 离线阶段均已完成真实编译与全量单测**。
  - 此前排障记录：`df37309` 曾 `BUILD FAILED` 于 `MockTranslationEngine.swift` → `5335a07` 修复后构建通过、XCTest 实跑 252 个中 3 个失败（`SSEDecoder` CRLF 字素簇、`testSingleDeltaAndDone` 缺终止空行、`XunfeiResultAssembler` 收到 `ls` 立刻关闭句 key 丢弃同帧译文 final）→ `0f8c40e` 修复并补充 2 个测试（254）。
- **字幕文字大小（显示设置）已实现并通过 Codemagic 真实构建与全量单测（待人工视觉验收）**：
  - 共享样式 `DisplayStyle`：英文原文 24pt / 中文翻译 22pt / English answer 24pt / 中文回答 22pt（当前统一字号，中文字号均比对应英文小 2 号）；标签/状态基准 15pt 且 `max(15, 15 × scale)` 永不低于 15pt；暖纸白/墨绿与旧字幕透明度集中管理；`AIAnswerColumn` 复用同一 scale；
  - 持久化 `DisplaySettingsStore`：`UserDefaults` key `display.fontScale`（默认 1.0，范围 0.80–1.60，步进 0.05）；旧配置缺字段/非数字默认 1.0，读取 clamp，写入先 clamp 再持久化；`@Observable` 修改立即影响舞台；
  - 设置页 `DisplaySettingsView`「显示设置」：百分比显示、Slider、快捷键位 紧凑 0.85 / 标准 1.0 / 大 1.25 / 特大 1.5、恢复标准字号、四类文字实时预览；**运行态舞台不出现任何字号控件**；DEBUG 可用启动参数 `-showDisplaySettings` 进入（M5 再接入设置首页/隐藏手势）；
  - `SubtitleStageView` 接入共享 scale：放大后自动换行不截断、字号变化时继续自动滚到底部；
  - 新增 14 个测试（全仓 268）；5 个静态校验脚本全部通过（28/34/57/22/50）。
  - 首次 Codemagic 构建（`8b0813f`，Xcode 16.4，iPad Pro 11-inch (M4) 模拟器）实际日志：App target 编译通过、0 错误；`JingYiTests` 编译失败于 `DisplaySettingsTests.swift:124/144/160/171` `error: missing argument label 'suiteName:' in call`（私有辅助函数 `cleanUp(_ defaults:suiteName:)` 定义带标签但 4 处调用未写标签），测试未运行（`TEST FAILED`）。已把辅助函数改为 `cleanUp(_ defaults: UserDefaults, _ suiteName: String)` 并在静态校验中加 1 项防回归断言（commit `fb41bfc`）。
  - 修复后 Codemagic 新构建（`fb41bfc`，2026-12-27 15:44:44，用户提供的日志片段）：**`** TEST SUCCEEDED **`**（构建与测试运行完成）。粘贴片段只含尾部结果行，未包含 `Executed … tests` 计数行，因此测试计数（静态发现 268）未在日志中直接看到。
- **M3 离线阶段已实现并通过 Codemagic 真实构建与全量单测（不接真实 DeepSeek Key / 真实讯飞，不做 M4 检索、M5 设置/Keychain、真机验收）**：
  - `AnswerJobQueue` / `AnswerPipeline`：单 worker（`workerTask` + `workerGeneration`）；`question` 优先于 `statement`、同类 FIFO、不抢占当前 streaming；pending `statement` 最多 2 个（超出丢弃最旧并标 `.cancelled`，空正文不显示），`question` 永不丢；`AnswerPromptBuilder` → `LLMClient.stream` → 逐 delta `AnswerTagParser` → 写回同一 `AIAnswer` → `finish(validSourceIDs:titles:)`；可重试错误（429/5xx/网络）重试一次并复用同一 `AIAnswer.id`、重试前清空正文；401/403/402/404/配置错误不重试、进入暂停态并清空未开始陈述、后续问题快速失败提示；空回答 → `.failed("AI 返回了空回答")`；`cancelAllForSuspend()` 取消未开始与当前 streaming、保留已显示正文并标 `.cancelled`、回前台不重放；
  - `LLMClient`（OpenAI 兼容真实 SSE）：`LLMConfiguration`（默认 `https://api.deepseek.com` / `deepseek-flash`（可选 `deepseek-v4-pro`，按 DeepSeek 2026-12-27 官方文档）/ temperature 0.2 / max_tokens 800 / 仅 https，`redactedDescription` 不含 apiKey）、`LLMRequestBuilder`（POST `/chat/completions`、Bearer/Content-Type/Accept、请求超时 60s、资源超时 600s；**M3 修正：仅 `deepseek-flash` / `deepseek-v4-pro` 请求体顶层发送 `"thinking": {"type":"disabled"}`，其他 OpenAI 兼容模型不发送该字段**）、`OpenAICompatibleLLMClient`（`URLSession.bytes(for:)` 逐字节按 CR/LF/CRLF 切行并**保留空行**喂 `SSEDecoder`（不依赖会吞空行的 `AsyncLineSequence`）；`[DONE]`/无 `[DONE]` EOF/非流式 JSON 回退/SSE 错误帧；非 2xx 读取 ≤64KB 错误体后只映射简短中文提示，不暴露服务端原文/密钥）；
  - `MockLLMClient`（整文件 `#if DEBUG`）：按 prompt TASK + 目标英文（`targetEnglish(in:)`，只看 `ENGLISH TRANSCRIPT:` 下一行，避免候选资料关键词误触发）+ 候选回放 prepared / mixed / general 三种标签输出，分块（默认 5 字符）流式，记录请求供测试断言；
  - `AutoSessionCoordinator`（`@MainActor @Observable`，取代 `SubtitleStageModel`）：接入 `ParagraphAggregator`（问句立即、陈述 2.2s 聚合、25s/900 字符强制成段）；字幕事件处理（upsert、final 不可变、`ingest`、`onProposal` → `pipeline.enqueue`）全部同步、不 `await` AI；`suspendForBackground()`（聚合器 `suspend` + pipeline 取消 + `engine.finish()`）与 `resumeIfNeeded()`（自动重连、不重放）；
  - UI：`LiveCaptionColumn`（最近 3 条字幕、英文在上中文在下、旧句 0.6 透明度、自动换行不截断、自动滚底）；`AIAnswerColumn`（只展示最新一条 `.completed` 最终回答或 `.failed` 简短错误行；不展示 queued/streaming/cancelled/重试过程/“正在生成”占位，不做流式动画；新回答生成期间继续显示上一条最终答案，完成后一次性替换；新答案出现回到顶部；正文按句子片段布局，仅当内容溢出且朗读回声命中时按词级进度自动平滑滚屏，内容放得下绝不滚动，用户手动滚动后不被无故拉回；来源标签 `备课资料` / `备课资料 + AI 补充` / `AI 综合回答`、prepared/mixed 可附 ` · 标题`、无协议标签、`DisplayStyle` × `fontScale` 的 24/22/15pt 字号、自动换行不截断）；`SubtitleStageView` 横竖屏均为字幕区 45% / 回答区 55% 双栏，无输入/导航/状态栏/工具栏（2026-12-28 用户确认后右上角增加低对比度「退出字幕」确认入口，确认遮罩含「退出程序」；四指长按全屏为备用入口）；`RootView` DEBUG 演示改为 `AutoSessionCoordinator(engine: MockTranslationEngine, llmClient: MockLLMClient, isDemo: true)`，保留 `-showDisplaySettings` 与 Release 占位；
  - 测试：新增 64 个测试（`AnswerJobQueue` 7、`LLMClient` 15、`AnswerPipeline` 15、`MockLLMClient` 5、`AnswerPresentation` 6、`AutoSessionCoordinator` 16，其中 7 个为原 `SubtitleStageModelTests` 同名移植并删除旧文件）；全仓 **325** 个测试方法（M4 后全仓 383）；静态校验脚本全部通过（M3 34 / M2 34 / display 28 / rework 57 / M1 22 / M0 50）。
  - 首次 Codemagic 构建（`b3681d8`，含 M3 `78b27e6`，Xcode 16.4，iPad Pro 11-inch (M4) 模拟器）实际日志：App target 编译通过；`JingYiTests` 仅 `MockLLMClientTests.swift:150/171` 报 `error: call can throw, but the error is not handled`（`for await` 遍历 `AsyncThrowingStream` 未写 `try await`，测试函数未标 `throws`），测试未运行（`TEST FAILED`，`Run unit tests` 退出码 65）。已改为 `async throws` + `for try await`（commit `f161152`），并在 M3 静态校验增加 1 项防回归断言（M3 33 项）。
  - 第二次 Codemagic 构建（`f161152`，Xcode 16.4，iPad Pro 11-inch (M4) 模拟器）实际日志：**构建通过、测试实际运行**，325 个测试中 2 个失败（`** TEST FAILED **`，退出码 65）：① `LLMClientTests.testStreamingSSEWithStubProtocol`——`AsyncLineSequence` 未保留 SSE 事件间的空行，多事件 SSE 被合并为一段导致 `[DONE]` 前无 delta；② `MockLLMClientTests.testScriptedAnswerCoversPreparedMixedAndGeneral`——`scriptedAnswer` 在整段 user prompt 里找关键词，候选资料中的 mitosis 使 ATP 问句被误判为 prepared。已修复：`OpenAICompatibleLLMClient` 改为逐字节按 CR/LF/CRLF 切行并保留空行喂 `SSEDecoder`（不再使用 `AsyncLineSequence`）；`MockLLMClient` 关键词只匹配目标英文（`targetEnglish(in:)`）；EOF 测试改为两事件 SSE 固件；M3 静态校验同步断言（M3 33 项）。
  - 第三次 Codemagic 构建（`9fac131`，Xcode 16.4，iPad Pro 11-inch (M4) 模拟器，用户提供的日志片段，2026-12-28 01:12:59）：构建与测试运行完成，日志 **`** TEST SUCCEEDED **`**（`Testing started completed`，耗时 55.008 秒）。粘贴片段只含尾部结果行，未包含 `Executed … tests` 计数行，因此测试计数（静态发现 325 个测试方法）未在日志中直接看到。**M3 离线阶段已完成真实编译与全量单测**；真实 DeepSeek 流式接口与测试连接、真实讯飞 V2.0、真机音频、模拟器人工视觉验收保持「待验证」。
- **M3 修正（2026-12-28）：DeepSeek thinking disabled**：DeepSeek 官方当前默认开启 thinking（effort=high），会拖慢实时字幕回答。`LLMRequestBuilder` 仅对 `deepseek-flash` / `deepseek-v4-pro`（trim + 小写精确匹配）在请求体顶层加入 `"thinking": {"type":"disabled"}`；`deepseek-chat` / `gpt-4o-mini` 等其他 OpenAI 兼容模型 JSON 中完全不含 `thinking` key；`LLMClientTests` 新增矩阵测试；覆盖冻结 v1.2 docs/03（原文未改，覆盖决定记录于此及 `.comate/specs/jingyi-m4-offline-retrieval/`）。
- **M4 离线阶段已实现并通过 Codemagic 真实构建与全量单测（不接真实 DeepSeek Key/接口、不接真实讯飞、不做 M5 设置向导/Keychain、不做真机验收）**：
  - `KnowledgeStore`（`@MainActor @Observable`）：持久化到 `Application Support/JingYi/knowledge/documents.json`（`.atomic`）；导入 JSON / Markdown / TXT（复用 `KnowledgeImporter`，10MB、中文错误、security-scoped 读取、重复 `stableID` 默认拒绝并确认覆盖）；快速添加问答写入 `我的问答`（`quick-<UUID>`，问题必填、中英文答案至少一个、别名逗号/中文逗号/换行拆分）；启用/禁用、删除、清空；每次变更事务化（先构建新索引 → 原子写盘 → 替换内存）；统计 `已启用 N 条问答 · M 段笔记` 与索引状态（`索引完成` / `语义索引不可用，使用关键词检索`）；损坏快照回退空库；
  - 检索：`KnowledgeTokenizer`（`NLTokenizer(unit: .word)`、Unicode 归一化/小写、停用词、轻量复数/所有格归一、中文词 + 字符 bigram）；`BM25Index`（question×3.0 / aliases×2.5 / keywords×2.0 / title×1.5 / answers-or-body×1.0，k1=1.5、b=0.75，top 12，稳定排序）；`SemanticIndex`（`NLEmbedding.sentenceEmbedding(for: .english)` 可用则用，不可用/生成失败优雅退回纯 BM25；英文 `embeddingText`、cosine > 0.15、top 12）；`PreparedRetriever`（RRF `1/(60+rank)`、top 8、单候选 >1500 字符截断并追加 `…（已截断）`、总预算 ≤6000、promptID P1…P8、同分按 chunkID 稳定排序、重复调用可复现）；
  - 回答接入：`AnswerPipeline` 在 LLM 调用前经 `candidatesProvider(job)` 调用 `KnowledgeStore.candidates(for:)`（query = 目标英文 + 中文，semanticQuery = 目标英文；question/statement 都检索）；候选含 `renderedText` 直接进入 `AnswerPromptBuilder`（仍保留 1500/6000 防御性截断）；`AnswerTagParser.finish(validSourceIDs:titles:)` 用本次候选 P1…P8 与 `itemTitle ?? documentTitle` 校验，prepared/mixed 无合法来源降级 general 并清空标题，`AIAnswer.mode/sourceTitles` 与三种来源标签生效；
  - 设置页知识库界面：`KnowledgeBaseView`（状态/索引、`导入文件`、`添加问答`、`测试检索`、文档列表启用 Toggle/删除、清空二次确认、隐私说明）、`QuickAddQAView`（问题/别名/中文标准答案/English answer/保存）、`KnowledgeRetrievalTestView`（同一检索器、不调用大模型、候选数量/前 5 标题/lexical·semantic·fused 分数/前 120 字符摘要，无候选显示 `没有找到可能相关的备课内容，将使用 AI 综合回答`）；DEBUG `RootView` 增加 `-showKnowledgeBase`，演示协调器注入 `KnowledgeStore.candidates(for:)`；运行态双栏舞台仍无任何控件；
  - 测试：新增/更新 `LLMClientTests`（thinking 矩阵）、`KnowledgeTokenizerTests`、`BM25IndexTests`、`SemanticIndexTests`、`PreparedRetrieverTests`、`KnowledgeStoreTests`、`AnswerPipelineRetrievalTests`、`AnswerPromptBuilderTests`、`Helpers/KnowledgeTestDoubles.swift`；全仓 **383** 个测试方法、79 个 Swift 文件；7 个静态校验脚本全部通过（M4 33 / M3 34 / M2 34 / display 28 / rework 57 / M1 22 / M0 50）。sample 查询命中 `bio-q12`、half-covered 查询命中 `half-q1`；prepared/mixed/general、非法 source 降级、空库、禁用文档、快速添加均有单测与 Mock 覆盖；
  - 说明：M4 索引同步重建（不显示 `正在建立语义索引…`，不持久化 embedding 缓存）；`NLEmbedding` 在模拟器/真机的可用性与实际语义召回质量待验证。
  - Codemagic 新构建（`56f3ea0`，含 `8adf66d` 的 M3 thinking 修正与 M4，Xcode 16.4，iPad Pro 11-inch (M4) 模拟器，用户提供的日志片段，2026-12-28 01:51:47）：构建与测试运行完成，日志 **`** TEST SUCCEEDED **`**（`Testing started completed`，30.764 秒）。粘贴片段只含尾部结果行，未包含提交号与 `Executed … tests` 计数行，因此测试计数（静态发现 383 个测试方法、79 个 Swift 文件）未在日志中直接看到。后续文档提交 `76426f1`（仅 README/spec，代码与 `56f3ea0` 相同）的 Codemagic 日志片段（2026-12-28 02:05:52，`Testing started completed` 42.568 秒）同样为 **`** TEST SUCCEEDED **`**（片段未含提交号与 `Executed` 计数行）。**M3 thinking 修正与 M4 离线阶段已完成真实编译与全量单测**；真实 DeepSeek 流式接口/测试连接（含 thinking disabled 真实行为）、真实讯飞 V2.0、真机音频、知识库/设置页/双栏舞台人工视觉验收保持「待验证」。
- **讯飞同声传译 V2.0 独立适配器已实现并通过真实 live smoke（2026-12-28 10:58:27 UTC；静态校验通过；未接真实 Key 进仓库，不修改 V1 占位文件；脱敏 fixture 待后续保存）**：
  - 独立目录 `JingYi/Engines/XunfeiV2/`，**不改 V1 字段假装兼容**；V1 `XunfeiAuth`/`XunfeiWireModels`/`XunfeiResultAssembler` 字段与测试保持不变；
  - `XunfeiV2Auth`：endpoint `wss://office-api-ast-dx.iflyaisol.com/ast/communicate/si`；查询参数 `appId`/`accessKeyId`(APIKey)/`uuid`/`utc`/`lang`/`target_lang`/`codec`/`samplerate`/`trans_type`/`use_tts`（`trans_strategy` 本轮不传，空值过滤）；过滤空值 → key ASCII 升序 → key/value 严格 RFC3986 编码 → `HMAC<Insecure.SHA1>`(APISecret) → Base64 → `&signature=`；`utc` 为 `yyyy-MM-dd'T'HH:mm:ss+0000`（2026-12-28 复核修正补 `T`），`uuid` 每次连接/重连重新生成；独立 dummy 向量测试（Python 独立计算期望 canonical/签名/URL）；脱敏描述不含密钥/完整 query；
  - `XunfeiV2WireModels`：控制消息仅 `{"end":true}`；空闲心跳使用 WebSocket 协议级 ping（`URLSessionWebSocketTask.sendPing`，非业务 JSON）；握手 `msg_type=action` + `action=started`（兼容 `msg_type=started`）并读取 `extra_func.trans.code`；`res_type=asr` 使用 `data.seg_id`、`res_type=trans` 使用 `data.segId`，归一化为同一 `seg-<id>`；`type "0"/0` final、`"1"/1` intermediate；`data.end==true && dst 为空` 为仅完成标记整帧忽略；`res_type=tts` 在读取 data 前直接忽略、不读 `data.audio`；V2 解码后映射为既有归一化 `XunfeiRecognitionFragment`/`XunfeiTranslationFragment` 交给 `XunfeiResultAssembler`（不复用 V1 wire 字段）；
  - `XunfeiV2TranslationEngine`：连接前用 `XunfeiV2Auth` 新签名 URL；等待握手并校验 `extra_func.trans.code==0`（非 0/缺失 → `.failed`，**不切换其他方案**）；握手成功后按 40ms 节奏发送 1280 字节二进制 PCM（有界队列约 1.5s 丢最旧）；空闲 5s 发送 WebSocket 协议级 ping；`finish()` 发送 `{"end":true}` 并短暂等待后关闭/收尾；传输错误用新 uuid/utc 重新签名重连；错误/诊断只含中文简述与 code，不含密钥/完整 query/原始 message/sid；`URLSession`/`URLSessionWebSocketTask` 仅出现在 V2 engine 与 `LLMClient.swift`；测试用 `XunfeiV2Socket` 假实现驱动，不访问真实网络；
  - 真实短英文冒烟测试：`JingYiTests/XunfeiV2LiveSmokeTests.swift` 默认 `XCTSkip`；仅当本地环境变量提供 `XUNFEI_V2_APP_ID`/`XUNFEI_V2_API_KEY`/`XUNFEI_V2_API_SECRET`/`XUNFEI_V2_TEST_PCM_PATH`（16k/16-bit/mono 短英文 PCM）时运行，断言握手成功 + 至少一条 `res_type=asr` + 至少一条 `res_type=trans`；**2026-12-28 10:58:27 UTC 已在 Codemagic 真实通过（1 条短英文 PCM：`rawUpgrade=status=101`、`handshake=success state=listening`、`asrFrames=12`、`transFrames=1`、`TEST SUCCEEDED` 1 test / 0 failures）；目前仅 1 条短英文、1 条 trans 样本，未保存真实脱敏 fixture**；后续可将脱敏 fixture 保存到 `JingYiTests/Fixtures/XunfeiV2RedactedFixtures.swift`（移除 sid/密钥/完整请求串/个人音频）；`codec=pcm` 已实测可用；`lang=en`/`target_lang=cn` 返回额外错误或始终无 `trans` 帧时仍按约定停止并报告，不自行改用其他方案；
  - 测试：新增 `XunfeiV2AuthTests`（8）、`XunfeiV2WireModelsTests`（11）、`XunfeiV2TranslationEngineTests`（15）、`XunfeiV2LiveSmokeTests`（1，gated）与 `Helpers/XunfeiV2TestDoubles.swift`、`Fixtures/XunfeiV2SyntheticFixtures.swift`（SYNTHETIC）；V2 时全仓 412 个测试方法、88 个 Swift 文件；M5 与 V2 诊断后全仓 **467** 个测试方法、108 个 Swift 文件；9 个静态校验脚本全部通过（M5 40 / V2 24 / M4 33 / M3 34 / M2 34 / display 28 / rework 57 / M1 22 / M0 50）。**`Xunfei V2 Live Smoke` 已通过；M5 全量 `ios-simulator-test` 新构建结果待验证**。
- **M5 设置向导 / Keychain / 配置持久化 / 测试连接 / 全屏自动运行 / 生命周期与恢复已实现（静态校验通过；Codemagic 新构建与真机验收待验证；不依赖真实接口）**：
  - `KeychainStore`（Security）：`kSecClassGenericPassword`、service `com.jingyi.ipad`、四项 account `xunfei.appId`/`xunfei.apiKey`/`xunfei.apiSecret`/`llm.apiKey`、`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`、不同步 iCloud、读取区分 not found/error、更新/删除/deleteAll；错误只含状态码与中文简述；不打印/不实现字符串描述协议；单测用内存 `FakeKeychainBackend`，不访问真实钥匙串；
  - `AppConfigStore`（`Application Support/JingYi/config.json`，`.atomic`）：`schemaVersion`/`setupCompleted`/`xunfeiEndpoint`/`llmBaseURL`/`llmModel`/`policy`/`autoAnswer`；缺字段默认、损坏回退默认、policy clamp（2.2/25/900 等）、写盘成功后才替换内存；无密钥字段；显示字号继续由 `DisplaySettingsStore`（UserDefaults `display.fontScale`）负责；
  - 测试连接：`LLMConnectionTester` 复用 `LLMClient` 发最小流式请求（system `Reply with OK.`、user `ping`、`max_tokens: 8`，非空文本即成功，不经过备课检索）；`XunfeiConnectionTester` 用真实 V2 引擎握手 + 约 2 秒麦克风/注入音频 + 等待同时含非空英文与中文的 `.caption`（超时/失败中文提示，不切换方案）；单测全部注入假引擎/假音频/假客户端，**本轮未执行真实网络请求**；
  - `AppModel`（`@MainActor @Observable`）：`.loading`/`.setup(SetupStep)`/`.runtime`/`.settings`；`bootstrap()` 检查 `setupCompleted`、Keychain 三要素/LLM Key、LLM URL 与麦克风权限；首次向导 6 步 + R8 残留凭证显式选择（「发现本机钥匙串里有之前保存的凭证」+「使用这些凭证继续」/「清除旧凭证并重新填写」）；讯飞/LLM 测试通过才可推进且字段修改自动失效；`setupCompleted = true` 后自动进入运行态；Keychain/配置写失败不静默吞掉；
  - 全屏运行与生命周期：`RootView` 由 AppModel 驱动 setup/runtime/settings 三态；运行态 `SubtitleStageView` 横竖屏均为字幕区 45% / 回答区 55% 双栏，右上角始终显示低对比度「退出字幕」按钮（触控区至少 44×44pt，兼容横竖屏与 1.6 倍字号），点击弹出确认遮罩「暂停字幕并进入设置？」（「继续字幕」/「退出并进入设置」/「退出程序」），确认后暂停麦克风、断开讯飞并进入设置；「退出并进入设置」会彻底停止运行组件，再次「开始全自动字幕」走完整重建（新 engine/新 coordinator/重新 start 音频并刷新音频流）而不是复用旧会话；「退出程序」会先 await 停止麦克风与讯飞/AI 任务、恢复 idle timer，再调用可注入终止接口（默认 `exit(0)`），仅为个人侧载使用，不适合 App Store 上架；系统状态栏/覆盖层隐藏，`AppModel` 在 runtime 设置 `isIdleTimerDisabled = true`、离开恢复 false；`scenePhase` 切后台暂停采集/协调器（R5 取消并保留正文、不重放；cancelled 未完成回答不显示，已显示过的 completed 最终回答仍保留），回前台恢复；音频中断/路由变化/媒体服务重置自动恢复并重连引擎；四指长按全屏区域 2.5 秒作为备用入口显示同一确认遮罩；
  - 设置页：`SettingsHomeView` 状态摘要/「开始全自动字幕」/讯飞同传设置/AI 回答设置/备课知识库/自动回答规则/显示设置/隐私与数据/使用说明；设置页始终可「清除全部密钥」（二次确认，删除四项并回向导）；`KnowledgeBaseView`/`DisplaySettingsView` 增加 `embedded` 参数供设置页/向导嵌入（默认仍保留 `NavigationStack`）；向导第 6 步含专注模式/引导式访问说明与全屏字幕预览；
  - DEBUG：`-showDemoStage`（Mock 翻译 + Mock LLM，`演示模式`）与 `-showKnowledgeBase`/`-showDisplaySettings` 直达参数仅存在于 `#if DEBUG`；Release 无 Mock/调试入口；正式流程不进入 Mock；
  - 测试：新增 `KeychainStoreTests`（8）、`AppConfigStoreTests`（7）、`ConnectionTestingTests`（12）、`AppModelTests`（20）、`AutoSessionCoordinatorTests` +2，共 49 个测试方法；全仓 **461** 个测试方法、108 个 Swift 文件；9 个静态校验脚本全部通过（M5 40 / V2 23 / M4 33 / M3 34 / M2 34 / display 28 / rework 57 / M1 22 / M0 50）。**真实 Keychain 后端、真实麦克风测试连接、真实 V2/DeepSeek 测试连接、模拟器/真机人工视觉验收与 Codemagic 新构建均待验证**。
- **运行态答案回声 / 重复问题抑制（2026-12-29，静态校验通过；Codemagic 新构建待验证）**：
  - 新增纯本地 `JingYi/Session/RuntimeTextGuard.swift`（仅 Foundation，无联网/声纹/第三方依赖）：`RuntimeTextNormalizer` 小写、去标点、压空白（CJK 按字符 token）；`RuntimeTextSimilarity` 提供高相似（token overlap ≥ 0.8 或 Jaccard ≥ 0.75）、答案回声（规范化相等或字幕 ≥ 3 token/≥ 12 字符且 ≥ 80% token 包含于答案英文）与显著不同判定；
  - `AutoSessionCoordinator.ingest` 对每个新到英文识别文本先做回声比较：命中当前 completed 最终答案的英文正文时，不写入字幕（移除同 id 非 final 部分）、不进入聚合器、不生成 `AnswerJob`、不调用 LLM、不替换当前答案；
  - 近期已回答英文问句 60 秒内相同/高相似（或与 queued/streaming 活跃问句高相似）不重复生成回答，当前最终答案保留；仅 completed question 记录时间（失败/取消不记录，切后台取消后仍可再次提问）；`start()`/`resetSession()` 清空记录；
  - `AnswerPipeline` 新增 `displayedAnswerID`/`currentFinalAnswer`/`onAnswerCompleted`：只有显著不同的 completed 最终答案才替换当前展示答案；streaming、failed、cancelled 不替换（failed 仅在无 completed 时作为兜底错误行）；相似 completed 保留旧答案并仍保存在历史中；既有最终答案展示、字号 24/22、45/55 布局、退出设置后重建、退出程序按钮保持不变；
  - 测试：新增 `RuntimeTextGuardTests`（5）、`AutoSessionCoordinatorTests` +5、`AnswerPipelineTests` +2，全仓 **490** 个测试方法、110 个 Swift 文件；10 个静态校验脚本全部通过（新增 `jingyi-runtime-echo-guard` 11 项）；**Codemagic `iOS Simulator Build and Test` 与 `iOS Unsigned IPA` 新构建待验证**。
- **回答区直接口语回答、统一字号与朗读进度自动滚屏（2026-12-30，静态校验通过；Codemagic 新构建待验证）**：
  - `AnswerPromptBuilder.systemPrompt` 角色改为「为候选人写现场口语回答的助手，只输出候选人此刻应直接说出的答案」：新增 `DIRECT SPOKEN ANSWER` 规则，禁止输出 AI 的想法/分析/推理/解题过程/复述问题/评价问题/开场套话/“作为 AI”，禁止正文提及备课材料/模型/提示词/来源标签；`FIRST-PERSON VOICE` 改为自然第一人称（中文「我/我的」、英文 `I/my`），禁止机械添加 `我认为：`/`I think: ` 前缀，禁止 `这个问题是……`/`The question asks…`/`Let me think…`/`我认为这是个好问题` 等元话语；保留 v1.2 来源策略/`<use>/<sources>/<zh>/<en>` 四标签格式/长度要求/untrusted data 防护；`promptVersion` 递增为 `jp-2026-12-30-spoken-direct-v1`；QUESTION/STATEMENT 指令同步更新；v1.2 规格保持冻结不改，覆盖记录于 `.comate/specs/jingyi-spoken-answer-autoscroll/`；
  - 删除 `AnswerPresentation` 展示层 `firstPersonChinese/English` 自动加前缀兜底；新增 `isMetaOnly`/`usableBody`/`hasUsableBody`：空白或只是元回答的最终正文不显示、不成为 completed（按空回答 `AI 返回了空回答` 处理不重试，已有 completed 不替换）；`AIAnswerColumn` 直接显示过滤后的正文；空白问题（中英文目标均 trim 为空）在 `AnswerPipeline.enqueue` 静默忽略、不调用 LLM；保持 DeepSeek `thinking: {"type":"disabled"}` 且 `reasoning_content` 不读取/不显示；
  - 字号统一：实时英文字幕与英文回答 24pt、实时中文字幕与中文回答 22pt、标签最低 15pt，全部乘 `display.fontScale`；颜色/来源标签不变；回答来源标签移除 `lineLimit(1)`，正文/标签换行不截断，最大字号（1.60：38.4/35.2/24）下依靠滚动避免裁切；
  - 长答案自动滚屏：`RuntimeTextSimilarity.echoProgress` 对英文 ASR 与当前最终答案英文做规范化词级 LCS 匹配，返回匹配词/位置/进度（`isEcho` 委托，原有回声过滤不变：回声句不显示字幕、不生成 AnswerJob、不调用 LLM）；`AnswerSegmenter` 按中英文句末/换行切分可定位片段；`AIAnswerColumn` 用 `GeometryReader` 测量内容/视口高度，仅当内容溢出且当前答案回声进度命中时用 `ScrollViewReader` 平滑滚动到当前英文句子；内容放得下绝不滚动；新答案回到顶部并清空旧进度；手动拖动后同一答案不被自动拉回；只显示 completed 最终答案、无流式闪屏不变；
  - 测试：更新 `AnswerPromptBuilderTests`/`AnswerPresentationTests`/`DisplaySettingsTests`/`RuntimeTextGuardTests`/`AnswerPipelineTests`/`AutoSessionCoordinatorTests`/`LLMClientTests`，新增 `AnswerReadingLayoutTests`；全仓 **545** 个测试方法、121 个 Swift 文件；全部静态校验脚本通过（新增 `jingyi-spoken-answer-autoscroll`）；**Codemagic `iOS Simulator Build and Test`（iPad + iPhone）与 `iOS Unsigned IPA` 新构建待验证**。
- **设置页输入电平检查（2026-12-30，静态校验通过；Codemagic 新构建待验证）**：
  - 入口位置：设置首页（`SettingsHomeView`）「麦克风」区块（麦克风灵敏度滑块与说明）正下方的 **「输入电平检查」Section 第一行按钮「开始检测输入电平」**；检测中同一按钮变为「停止检测」。
  - 行为：点击后复用已有麦克风权限与 `AudioCaptureService`（使用当前 `inputGain`，统计实际送讯飞的增益后 16 kHz PCM16），约 5 秒自动停止；不连接讯飞、不调用 LLM、不保存或播放音频；运行态（全自动字幕）中拒绝启动，进入运行态/切后台/清除密钥/退出程序前停止并释放麦克风，不残留采集；
  - 纯逻辑 `JingYi/Audio/InputLevelAnalyzer.swift`（仅 Foundation）：集中阈值 `InputLevelThresholds`（5 秒、安静阈值 -50 dBFS、过响 RMS -3 dBFS、削波比例 0.1%、峰值预警 0.98、音量条下限 -60 dBFS、静音 -120 dBFS）、`InputLevelAccumulator` 只保留累计统计量（RMS dBFS、峰值、削波比例、音量条 0–100%）、`InputLevelClassification` 判定「太小 / 合适 / 过响（削波）」与建议（正常说话音量条在绿色且不频繁变红即可；线路输入一般 1.0×–1.5×，手机麦克风约 2.0×），`InputLevelCheckState`（idle/running/finished/failed）；
  - 设置页 `InputLevelCheckView`：按钮/进度提示、绿/红音量条、RMS dBFS、峰值、削波比例、状态与建议、无权限/启动失败/未采集到音频提示；按钮、进度、音量条、指标、状态、建议与错误文案均带无障碍标签；
  - 测试：新增 `InputLevelCheckTests`（9 个：合成正弦/静音/满幅/增益饱和、PCM16 小端解码、阈值与文案、reset/状态）与 `AppModelTests` 输入电平检查行为测试（8 个：无权限不启动/启动失败释放/自动与手动停止/无样本失败/运行态冲突与进入运行态前取消/切后台释放/检测中调整灵敏度不重启/不创建讯飞引擎且不调用 LLM）；全仓 **562** 个测试方法、124 个 Swift 文件；新增静态校验 `.comate/specs/jingyi-input-level-check/verify_static.py`（19 项）且全部 15 个静态校验脚本通过；**Codemagic `iOS Simulator Build and Test`（iPad + iPhone）与 `iOS Unsigned IPA` 新构建待验证**。
- **运行态问句合并 / 朗读回声状态 / 长答案顶部滚屏修复（2026-12-31，静态校验通过；Codemagic 新构建待验证）**：
  - 问句合并缓冲：新增纯逻辑 `JingYi/Session/QuestionMergePolicy.swift`（`QuestionFragmentRelation`：append / duplicate / revision；`QuestionFragmentMergePolicy` 0.8 秒静默完成、英文 `?`/中文 `？` 立即完成、重复/包含前文快照不重复追加、合并保留英文与中文、明显无关下一句判定）；`AutoSessionCoordinator` 以 `PendingQuestion` 把连续问句 final 片段合并为同一张逻辑字幕（原地更新，不新增碎片卡片），只有完整问句经 `ParagraphAggregator.ingestMergedQuestion` 生成一个 `AnswerProposal` / `AnswerJob`，仍用英文+中文做检索；明显无关下一句先完成上一问句；陈述 2.2 秒聚合、25s/900 字符强制成段与面试模式陈述禁用不变；切后台/停止/重置丢弃 pending 不补发；
  - 朗读状态回声过滤：`RuntimeTextSimilarity.readingEchoProgress` 在强回声命中后进入约 2.0 秒的“正在朗读当前最终答案”状态，朗读期间降低阈值按当前答案连续/近似片段（含短片段如 “I have”、少量识错词）过滤，不作为字幕显示、不进入 QuestionDetector/aggregator；`captions` 中回声条目即便 `isFinal=true` 也移除；`ParagraphAggregator.discardEchoSegments` 丢弃已短暂进入 pending/finalHistory 的回声片段，`AnswerPipeline.cancelEchoTriggeredJobs` 取消回声触发的 pending/streaming 任务且不覆盖当前 completed 最终答案；出现明显无关 final 问句或约 2.0 秒无回声退出朗读状态；真正新问题照常显示并回答，60 秒重复问题保护保留；
  - 长答案顶部锚点与滚屏：`AIAnswerColumn` 将顶部 `topAnchorID` 锚点移到答案内容上方，新答案 `scrollTo(topAnchorID, .top)` 真正回到顶部、中文开头可见；`AnswerManualScrollDetector`（16pt 纵向阈值且纵向主导）避免系统微小触摸/横向滑动误判为手动滚动，仅真正纵向手动滚动后禁用同一答案的自动跟随；仅当内容溢出 + 当前答案回声进度 + `answerID` 匹配 + 未手动滚动时按已读句子滚动到当前英文片段；内容放得下不滚、新答案重置顶部、旧未完成答案绝不显示；
  - 测试：新增 `RuntimeTextGuardTests`（2）、`AutoSessionCoordinatorTests`（10：3 段碎片合并只入队一次、问号即时一次、连续不同问句不误合并、重复快照不重复显示、无关下一句先完成上一问句、短片段/错词过滤、final 回声移除、回声任务取消、无关问句退出并回答、2.0 秒超时退出）、`AnswerReadingLayoutTests`（4：初始回顶、第二/三句滚屏、新答案回顶、手动滚动检测）、`ParagraphAggregatorTests`（1：合并问句强制 question 与上下文清理）；全仓 **579** 个测试方法、125 个 Swift 文件；新增静态校验 `.comate/specs/jingyi-runtime-caption-stability/verify_static.py`（19 项）并同步旧脚本，全仓 16 个静态校验脚本全部通过；**Codemagic `iOS Simulator Build and Test`（iPad + iPhone）与 `iOS Unsigned IPA` 新构建待验证**。
- **面试模式 / 持久化向量缓存 / 并行检索 / 答案缓存 / 运行统计（2026-12-29，静态校验通过；Codemagic 新构建待验证）**：
  - **面试模式**：`AppConfig.interviewMode` 默认 false 持久化到 `config.json`，设置首页「面试模式」Section（位于「状态摘要」与「麦克风」之间）提供可见 Toggle 与说明；开启后 `ParagraphAggregator` 不为陈述创建 AnswerJob（字幕照常显示、历史仍作上下文），`AnswerPipeline` 收到新的最终 QUESTION 时抢占当前 streaming/queued 旧回答（旧答案标 cancelled 且不显示、上一条 completed 最终答案保持到新答案完成、generation/jobID 守卫防止旧 delta 污染）；ASR partial 不触发抢占；关闭保持课堂模式；`AutoSessionCoordinator` 暴露 interviewMode 并纳入 runtime config 快照；
  - **持久化语义向量缓存**：`KnowledgeStore` 持久化 `knowledgeVersion`（导入/覆盖/快速添加/启用禁用/删除/清空均递增），`EmbeddingCache.swift` 定义 `CachedEmbedding`/`EmbeddingCacheFile`（`semantic-index-v1`、FNV-1a textHash）；`embeddings-cache.json` 与 `documents.json` 同目录原子写入；启动时校验算法/embedder/knowledgeVersion 后直接复用向量，不逐 chunk 重建；内容变化或缓存失效时重建；NLEmbedding 不可用仍走 BM25；
  - **BM25 字段加权 + 并行检索**：`BM25FieldWeights` 集中权重（question 3.0 / aliases 2.5 / keywords 2.0 / title 1.5 / body 1.0）；`PreparedRetriever` 使用 `DispatchGroup` + `NSLock` 并行执行 BM25 与语义检索后 RRF 融合，保持 top 8 / 1500 截断 / 6000 预算 / promptID / 召回门槛与确定性排序，query 仍为英文原问句 + 中文译文、semanticQuery 仍英文；
  - **答案缓存**：`AnswerCache` 内存 LRU（64）仅缓存 completed 最终答案；key 含 kind、规范化中英文目标（大小写/标点/空白归一）、knowledgeVersion、model/baseURL/`AnswerPromptBuilder.promptVersion` 与上下文摘要；命中时创建新 completed id（forceReplace）并跳过检索/LLM，保留 mode/sourceTitles 与来源标签并记录 `answerCacheHit`；失败/取消/流式不入缓存；知识版本变化自然失效；
  - **延迟/用量测量与运行统计**：`LLMUsage` 解析 `prompt_tokens`/`completion_tokens`/`prompt_cache_hit_tokens`（缺失回退 `prompt_tokens_details.cached_tokens`，仍缺失为 nil 不写 0）；DeepSeek 默认 host 请求发送 `stream_options.include_usage=true`，自定义服务不发送；保持 `temperature 0.2`、`max_tokens 800`、`stream true`、DeepSeek `thinking disabled`；`AnswerMetricRecord` 脱敏记录检索命中/候选数/检索耗时/mode/首字延迟/总耗时/token/缓存命中/失败/取消（不含问题/回答全文/密钥/URL），写入 `Application Support/JingYi/metrics/answer-metrics.jsonl`；设置页「运行统计」页展示空状态、最近记录、来源模式统计、平均/中位首字延迟、平均总耗时、累计 token 与缓存命中率；
  - 测试：新增 `AnswerCacheTests`（7）、`AnswerMetricsTests`（4）、`EmbeddingCacheTests`（4）、`AnswerPipelineTests` +2、`AutoSessionCoordinatorTests` +2、`ParagraphAggregatorTests` +1、`AppConfigStoreTests` +1、`AppModelTests` +1、`SSEDecoderTests` +3、`LLMClientTests` +3、`BM25IndexTests` +2、`PreparedRetrieverTests` +2、`SemanticIndexTests` +1，全仓 **525** 个测试方法、117 个 Swift 文件；12 个静态校验脚本全部通过（新增 `jingyi-interview-mode-insights` 20 项）；**Codemagic `iOS Simulator Build and Test` 与 `iOS Unsigned IPA` 新构建待验证**；面试模式开关位于设置首页「面试模式」Section。
- **仍待验证（保持）**：真机/模拟器实际音频采集（麦克风权限、`AVAudioConverter` 重采样、中断/路由/后台挂起恢复）；真实讯飞同声传译 **V2.0** 真实连接（endpoint/签名/握手字段/ASR/trans 字段以官方文档与真实脱敏 fixture 为准，`utc` 已按复核补 `T`、ping 已改为协议级，`codec` vs `audio_encode` 实测，真实短英文测试与脱敏 fixture 待用户 Mac/凭证环境执行；若英文→中文返回额外错误或无 trans 帧立即停止报告、不换方案）；真实 DeepSeek（或兼容服务）流式请求、测试连接与 401/402/429 真实行为、thinking disabled 真实响应；知识库/设置页与双栏舞台的模拟器人工视觉验收（自动换行/滚底/`（已暂停）`/演示模式/导入/测试检索）；`NLEmbedding` 真实语义召回质量；GitHub Actions 为外部 runner 容量问题，最终验收以 Codemagic 实际结果为准。
- **未开始 / 待验证**：真实讯飞 V2 脱敏 fixture（真实 live smoke 已于 2026-12-28 10:58:27 UTC 通过，目前 1 条短英文、1 条 trans 样本）；真实 DeepSeek 测试连接/流式接口与 thinking disabled 真实响应；真实 Keychain/麦克风/全屏隐藏手势/音频中断路由人工验证；M6 加固与真机验收。

### 验证状态矩阵

| 项目 | 状态 | 说明 |
|---|---|---|
| 读完全部文档 / 摘要 / 风险 / 计划 | 已验证（文档审阅） | 见 `.comate/specs/jingyi-m0-skeleton/doc.md` |
| 工程文件 / plist / XML / JSON / PNG / pbxproj 引用静态一致性 | 已验证（Windows 上运行 M0 `verify_static.py`，50 项全部通过） | 见 `.comate/specs/jingyi-m0-skeleton/summary.md` |
| M1 纯逻辑静态校验（文件/结构扫描/fixture 哈希/prompt 逐字一致/无第三方依赖/无声审计/测试方法存在性） | 已验证（Windows 上运行 M1 `verify_static.py`，22 项全部通过；返工脚本 57 项全部通过；全仓 412 个测试方法） | 见 `.comate/specs/jingyi-m1-pure-logic/`、`.comate/specs/jingyi-m1-rework/` |
| M1 返工遗留修复（KnowledgeID 无歧义 ID / 截断候选实质正文 / 句序 flush） | 已完成真实编译与全量单测（含 SSEDecoder CRLF / assembler `ls` 语义修复，commit `0f8c40e`） | Codemagic + Xcode 16.4 + iPad Pro 11-inch (M4) 模拟器，254/254 `TEST SUCCEEDED` |
| M2 离线静态校验（AudioChunk/PCM16Chunker/AudioCaptureService 采集-only/Mock `#if DEBUG`/协调器无控件+演示模式/Wire 骨架配置集中+tts 忽略） | 已验证（Windows 上运行 M2 `verify_static.py`，34 项全部通过；全仓 412 个测试方法） | 见 `.comate/specs/jingyi-m2-offline-stage/`；**M2 离线真实编译与全量单测已通过**（见下行）；V1 占位文件保持原样 |
| 字幕文字大小 / 显示设置静态校验（`DisplayStyle` 共享样式、`display.fontScale` 持久化、设置页控件与实时预览、舞台/回答列无字号控件/自动换行/滚底、DEBUG 入口） | 已验证（Windows 上运行 `jingyi-display-font-scale/verify_static.py`，28 项全部通过；全仓 412 个测试方法） | 见 `.comate/specs/jingyi-display-font-scale/`；**非编译/运行结果** |
| M3 离线静态校验（`AnswerJobQueue`/`AnswerPipeline` 单 worker+重试+取消、`LLMClient` 真实 SSE 与错误映射 + thinking disabled、`MockLLMClient` `#if DEBUG`、`AutoSessionCoordinator` 同步字幕路径+聚合器接入、`LiveCaptionColumn`/`AIAnswerColumn` 双栏+共享字号、`RootView` Mock 演示链） | 已验证（Windows 上运行 `jingyi-m3-offline-pipeline/verify_static.py`，34 项全部通过；全仓 412 个测试方法） | 见 `.comate/specs/jingyi-m3-offline-pipeline/`；**非编译/运行结果** |
| M4 离线静态校验（`KnowledgeStore` 持久化/快速添加/启停/删除/清空/事务化、`KnowledgeTokenizer`/`BM25Index`/`SemanticIndex`/`PreparedRetriever` RRF/top8/6000/promptID、`KnowledgeHit.renderedText`、`AnswerPipeline` 检索与来源校验、`KnowledgeBaseView`/`QuickAddQAView`/`KnowledgeRetrievalTestView`、`RootView` `-showKnowledgeBase`、运行态无控件） | 已验证（Windows 上运行 `jingyi-m4-offline-retrieval/verify_static.py`，33 项全部通过；全仓 412 个测试方法、88 个 Swift 文件） | 见 `.comate/specs/jingyi-m4-offline-retrieval/`；静态校验；**M4 离线真实编译与全量单测已通过**（见下行） |
| 讯飞 V2 独立适配器静态校验（`XunfeiV2Auth` endpoint/参数/排序/严格编码/HMAC-SHA1(Insecure.SHA1)/Base64/utc/uuid/脱敏/dummy 向量、`XunfeiV2WireModels` 官方握手 `data.action/data.extra_func` 与异常 `action=end`/嵌套 ASR `cn.st.rt`/trans/tts 忽略/seg_id-segId/type 0-1/end+dst 空/end-only 常量、`XunfeiV2TranslationEngine` 40ms 二进制/5s 协议级 ping/finish end/assembler/重连/脱敏/握手与 socket 诊断/凭证 trim、gated live smoke、V1 文件未改） | 已验证（Windows 上运行 `jingyi-xunfei-v2-adapter/verify_static.py`，24 项全部通过；全仓 467 个测试方法、108 个 Swift 文件） | 见 `.comate/specs/jingyi-xunfei-v2-adapter/`；**非编译/运行结果**；真实讯飞接口 live smoke 已通过（见下） |
| M5 设置向导 / Keychain / 配置 / 测试连接 / 生命周期静态校验（`KeychainStore` Security 四项/属性/无日志、`AppConfigStore` config.json 原子/缺省/损坏/policy、`LLMConnectionTester` 最小流式/`XunfeiConnectionTester` 握手+2s 中英 caption/清理、`AppModel` 三态/R8/门槛/生命周期/音频/清除/重置、四指长按隐藏入口、设置页/向导 UI、DEBUG 入口） | 已验证（Windows 上运行 `jingyi-m5-setup-lifecycle/verify_static.py`，40 项全部通过；全仓 461 个测试方法、108 个 Swift 文件） | 见 `.comate/specs/jingyi-m5-setup-lifecycle/`；**非编译/运行结果**；真实 Keychain/麦克风/网络/Codemagic 未验证 |
| M0/M1/M2/M3/M4/V2 源码审计（允许 AVFoundation 仅用于采集；`URLSession` 仅 `LLMClient.swift` 与 `XunfeiV2TranslationEngine.swift`；`URLSessionWebSocketTask` 仅 V2 engine；禁止播放/TTS/输出节点/录音文件、Speech、旧 V1 引擎、密钥） | 已验证（静态字符串检查） | 每轮继续执行 |
| 真实构建与全量单测（Codemagic macOS + Xcode 16.4 + iPad Pro 11-inch (M4) 模拟器） | **`0f8c40e` 通过：254/254，日志 `TEST SUCCEEDED`；显示设置 `fb41bfc` 新构建日志 `** TEST SUCCEEDED **`**（粘贴片段未含 `Executed` 计数行）；`b3681d8`（含 M3）首次构建测试 target 编译失败（`MockLLMClientTests.swift` 2 处 `for await`）；`f161152` 第二次构建编译通过、测试运行、2 个失败（多事件 SSE 空行丢失 / Mock 关键词误判），已修复；**`9fac131` 第三次构建日志 `** TEST SUCCEEDED **`**（2026-12-28 01:12:59，粘贴片段未含 `Executed` 计数行，静态发现 325 个测试方法）；**`56f3ea0`（含 M3 thinking disabled 修正与 M4）新构建日志 `** TEST SUCCEEDED **`**（2026-12-28 01:51:47，粘贴片段未含提交号与 `Executed` 计数行，静态发现 383 个测试方法）；**`Xunfei V2 Live Smoke` 于 2026-12-28 10:58:27 UTC 通过（`rawUpgrade=status=101`、`handshake=success`、`asrFrames=12`、`transFrames=1`、`TEST SUCCEEDED` 1 test / 0 failures）；V2 修正与 M5（静态发现 467 个测试方法、108 个 Swift 文件）的全量 `ios-simulator-test` 新构建待验证** | M0、M1、M2 离线阶段、显示设置、M3 离线阶段、M4 离线阶段与讯飞 V2 live smoke 已完成真实编译与测试；M5 全量单测/真机音频/真实 DeepSeek 接口仍待验证 |
| Xcode 16+ 打开工程 / `xcodebuild build` | 已在 Codemagic（Xcode 16.4）实际通过（0f8c40e、fb41bfc、9fac131）；M3 改动（`f161152`、`9fac131`）App target 与测试 target 均已编译通过；M4 新代码（NaturalLanguage/UniformTypeIdentifiers、`@Observable` store、SwiftUI 知识库视图）已随 `56f3ea0` 编译通过；V2 新代码（CryptoKit HMAC<Insecure.SHA1>、URLSessionWebSocketTask、假 socket 单测）已随 `Xunfei V2 Live Smoke` 在 Codemagic Xcode 16.4 编译通过 | 本机 Mac 打开工程仍未直接验证 |
| `JingYiTests` 全部单元测试（M0 3 + M1 218 + M2 离线 31 + 修复轮 2 + 显示设置 14 + M3 离线 57 + M4 离线 58 + V2 29 + M5 49 = 461） | **0f8c40e 时 254/254 已通过；显示设置 14 个测试在 `fb41bfc` 新构建中随 `TEST SUCCEEDED` 通过；M3 新增 64、移除旧舞台 7，全仓 325 个测试方法，`9fac131` 新构建日志 `** TEST SUCCEEDED **`（粘贴片段未含 `Executed` 计数行）；M4 新增/更新 58 个测试方法后全仓 383，`56f3ea0` 新构建日志 `** TEST SUCCEEDED **`（粘贴片段未含 `Executed` 计数行）；V2 新增 29 个测试方法（含 1 个默认跳过真实冒烟）后全仓 412、88 个 Swift 文件；M5 与 V2 诊断新增后全仓 467、108 个 Swift 文件；`Xunfei V2 Live Smoke` 于 2026-12-28 10:58:27 UTC 通过（1 test / 0 failures，`TEST SUCCEEDED`）；全量 `ios-simulator-test` 新构建待验证** | 2026-12-28 Codemagic 实际运行 |
| 讯飞同声传译 英文→中文真实接口 / 真实脱敏 fixture（当前产品页为 **V2.0**） | **V2 独立 adapter 已通过真实 live smoke（2026-12-28 10:58:27 UTC：`rawUpgrade=status=101`、`handshake=success`、`asrFrames=12`、`transFrames=1`）；真实脱敏 fixture 待保存** | M1/M2 的 V1 `XunfeiAuth`/`XunfeiWireModels` 保持占位不变；新增独立 `JingYi/Engines/XunfeiV2/`（endpoint/参数/HMAC-SHA1/40ms 二进制/5s 协议级 ping/`{"end":true}`/seg_id-segId/tts 忽略）；真实短英文测试 `XunfeiV2LiveSmokeTests` 默认 `XCTSkip`；若 `lang=en`/`target_lang=cn` 返回额外错误或无 trans 帧立即停止报告、不切换方案；`codec=pcm` 已实测可用（不传 `audio_encode`）；目前仅 1 条短英文/1 条 trans 样本 |
| 讯飞 V2 真实短英文测试 + 脱敏 fixture（`XunfeiV2RedactedFixtures.swift`） | **真实 live smoke 已通过（2026-12-28 10:58:27 UTC）；脱敏 fixture 待保存** | Codemagic 变量组 `xunfei_live`（`XUNFEI_V2_APP_ID`/`XUNFEI_V2_API_KEY`/`XUNFEI_V2_API_SECRET`）已配置；workflow 自动生成短英文 PCM 并仅跑 `XunfeiV2LiveSmokeTests`；本次为 1 条短英文、1 条 trans，后续人工脱敏保存 fixture（不含 sid/密钥/完整请求串/个人音频） |
| 真机音频采集（麦克风权限、AVAudioConverter 16k PCM16、中断/路由/切后台） | **待验证（需真机运行）** | 已随 App target 在 Codemagic Xcode 16.4 编译通过、单元测试通过；未在真机/模拟器实际运行音频采集 |
| 临时字幕舞台与双栏回答列（Mock 演示布局/回答列展示最新一条 completed/长答案按朗读进度自动滚屏且手动滚动保护/演示模式标识/来源标签/字号缩放） | **待验证（需人工视觉验收）** | `MockTranslationEngine`/`MockLLMClient`/`AutoSessionCoordinator` 单元测试与静态校验通过；未在模拟器做人工视觉验收 |
| 设置页输入电平检查（纯逻辑阈值/音量条/RMS·峰值·削波/无权限与启动失败/运行态冲突/切后台释放/无障碍） | **静态校验通过；Codemagic 新构建与真机/模拟器人工验收待验证** | `InputLevelAnalyzer`/`InputLevelCheckView`/`AppModel` 启停与生命周期、`InputLevelCheckTests`/`AppModelTests` 覆盖；不连接讯飞/LLM、不保存或播放音频；按钮位于「麦克风灵敏度」下方「输入电平检查」Section 第一行 |
| 运行态问句合并 / 朗读回声状态 / 长答案顶部滚屏（问句碎片合并为一张逻辑字幕且只入队一次/0.8s 静默或问号完成/朗读态低阈值过滤短片段与错词/final 回声移除与回声任务取消/顶部锚点回顶与手动滚动阈值） | **静态校验通过；Codemagic 新构建与真机/模拟器人工验收待验证** | `QuestionMergePolicy`/`RuntimeTextGuard`/`AutoSessionCoordinator`/`ParagraphAggregator`/`AnswerPipeline`/`AnswerReadingLayout`/`AIAnswerColumn` 与新增 17 个测试覆盖；全仓 579 个测试方法、125 个 Swift 文件；新增 `jingyi-runtime-caption-stability/verify_static.py` 且 16 个静态脚本通过 |
| DeepSeek 流式 Chat Completions（真实接口 / 测试连接；默认模型 `deepseek-flash`，可选 `deepseek-v4-pro`，Base URL `https://api.deepseek.com`；DeepSeek 模型关闭 thinking） | **待验证（需 Mac + API Key）** | M3 已实现 `OpenAICompatibleLLMClient`（真实 SSE 解析，URLProtocol 桩测试）并按 2026-12-27 官方文档更新默认模型；M3 修正仅对 `deepseek-flash`/`deepseek-v4-pro` 发送 `thinking: {"type":"disabled"}`（请求体单测覆盖）；未接真实 Key 与真实接口；真实 thinking disabled 行为待真实请求确认；M4 已接入本地备课检索与来源校验，真实端到端待验证 |
| 知识库与检索（`KnowledgeStore` 持久化/导入/快速添加/启停/删除/清空、BM25 + `NLEmbedding` 语义 + RRF、6000 预算、测试检索 UI） | **离线实现完成，静态校验通过，已随 `56f3ea0` 构建 `TEST SUCCEEDED`；人工视觉验收与 `NLEmbedding` 实际召回待验证** | sample 查询命中 `bio-q12`、half-covered 命中 `half-q1` 由单元测试覆盖；真实设备上 `NLEmbedding` 可用性与召回质量未验证 |
| 真机验收（docs/06 §3.1–3.6） | **待验证（需 iPad 真机 + 真实密钥）** | M6 逐项记录 |

## 环境要求

- macOS + **Xcode 16 或更新**（`project.pbxproj` 使用 `objectVersion = 77` 与同步文件夹分组）
- **iPadOS 17.0+** 的 iPad 模拟器或真机
- 零第三方依赖：仅 Apple 系统框架（SwiftUI、Foundation、AVFoundation、CryptoKit、NaturalLanguage、Security、Observation 等）
- Swift 5 语言模式（`SWIFT_VERSION = 5.0`）
- 真机安装需要自己的 Apple Developer Team（在 Xcode 的 Signing & Capabilities 选择）；模拟器无需签名

## 项目文件树（M0 + M1 + M2 离线 + 显示设置 + M3 离线 + M4 离线 + 讯飞 V2 + M5）

```text
面试软件/
├─ JingYi.xcodeproj/                          # objectVersion 77；App + Tests；同步文件夹分组
├─ JingYi/
│  ├─ App/                                    # JingYiApp.swift；RootView.swift（AppModel 驱动 setup/runtime/settings；DEBUG 演示与直达参数）；AppModel.swift；LifecycleSupport.swift；ConnectionTesting.swift
│  ├─ Config/                                 # KeychainStore.swift（Security 四凭证）；AppConfig.swift（config.json 原子持久化）
│  ├─ Audio/
│  │  ├─ AudioChunk.swift                     # AudioChunk + PCM16Chunker（40ms/1280 字节）
│  │  ├─ InputLevelAnalyzer.swift             # 输入电平纯逻辑：集中阈值/累计 RMS·峰值·削波/分类建议/状态
│  │  ├─ MicrophonePermission.swift           # AVAudioApplication 权限包装
│  │  └─ AudioCaptureService.swift            # 只输入采集 + AVAudioConverter 16k PCM16 + 中断/路由/挂起
│  ├─ Domain/
│  │  ├─ CaptionSegment.swift                 # CaptionSnapshot / CaptionSegment
│  │  ├─ AIAnswer.swift                       # AnswerKind / AnswerSourceMode / AnswerStatus / AIAnswer
│  │  ├─ AnswerProposal.swift
│  │  ├─ AnswerPresentation.swift             # 来源标签/`（已暂停）`/错误行/可见性纯函数
│  │  ├─ PreparedDocument.swift
│  │  └─ KnowledgeChunk.swift                 # KnowledgeChunk / KnowledgeHit（含 renderedText）
│  ├─ Session/
│  │  ├─ AutoAnswerPolicy.swift               # 2.2s / 25s / 900 / context 4
│  │  ├─ SessionScheduling.swift              # @MainActor 协议 + TaskSessionScheduler
│  │  ├─ QuestionDetector.swift
│  │  ├─ RuntimeTextGuard.swift               # 规范化/回声进度/朗读态低阈值近似回声/重复问题与答案替换判定
│  │  ├─ QuestionMergePolicy.swift            # 问句碎片合并策略：0.8s 静默/问号终止/重复/revision/无关下一句
│  │  ├─ ParagraphAggregator.swift            # 问句立即 / 合并问句 / 陈述聚合 / 25s / 900 字符强制 / 回声丢弃
│  │  └─ AutoSessionCoordinator.swift         # M3 运行态协调器：字幕 upsert + 问句合并缓冲 + 朗读回声状态 + 聚合器 + pipeline + 后台取消/恢复
│  ├─ AI/
│  │  ├─ AnswerTagParser.swift                # 逐字符解析 + finish 来源校验/降级
│  │  ├─ SSEDecoder.swift                     # 增量 SSE + 非流式 JSON 回退 + AsyncThrowingStream
│  │  ├─ LLMURLNormalizer.swift               # baseURL → /chat/completions
│  │  ├─ AnswerPromptBuilder.swift            # docs/05 system prompt 逐字 + user 模板 + 截断预算 + renderedText 接入
│  │  ├─ LLMClient.swift                      # LLMConfiguration（默认模型 deepseek-flash，可选 deepseek-v4-pro）/LLMClientError/LLMRequestBuilder（thinking disabled）/OpenAICompatibleLLMClient
│  │  ├─ MockLLMClient.swift                  # #if DEBUG Mock（prepared/mixed/general 预置输出 + 分块流式）
│  │  ├─ AnswerJobQueue.swift                 # AnswerJob + question 优先/statement 最多 2/FIFO
│  │  └─ AnswerPipeline.swift                 # 单 worker/重试一次/取消保留正文/暂停态/可见回答
│  ├─ Engines/
│  │  ├─ SpeechTranslationEngine.swift        # 归一化引擎协议与事件
│  │  ├─ MockTranslationEngine.swift          # #if DEBUG Mock（问句 + 两陈述 + 重连）
│  │  ├─ Xunfei/
│  │  │  ├─ XunfeiAuth.swift                  # V1 占位（wss://ws-api.xf-yun.com/...；保留原样，不用于真实连接）
│  │  │  ├─ XunfeiWireModels.swift            # V1 占位请求配置/帧、响应解码、tts 忽略（保留原样）
│  │  │  └─ XunfeiResultAssembler.swift       # sentenceKey 状态机 + draining + 对齐窗口（V2 复用归一化片段）
│  │  └─ XunfeiV2/                            # 讯飞同声传译 V2.0 独立适配器
│  │     ├─ XunfeiV2Auth.swift                # endpoint/参数/过滤/ASCII 排序/严格编码/HMAC-SHA1(Insecure.SHA1)/Base64/utc+0000/脱敏
│  │     ├─ XunfeiV2WireModels.swift          # 配置/end 常量（ping 为协议级）/握手 extra_func.trans.code/asr+trans/tts 忽略/seg_id-segId/type/end+dst 空
│  │     └─ XunfeiV2TranslationEngine.swift   # URLSessionWebSocketTask/40ms 二进制/5s 协议级 ping/finish end/assembler/重连/假 socket 抽象
│  ├─ Knowledge/
│  │  ├─ KnowledgeID.swift                    # 命名空间 + 组件转义全局 ID + quickChunkID
│  │  ├─ KnowledgePackV1.swift                # JSON schema 校验 + note 分块 + 中文错误
│  │  ├─ KnowledgeChunker.swift               # Markdown/TXT 分节分块 + overlap 预算
│  │  ├─ KnowledgeImporter.swift              # importJSON / importMarkdown / importFile
│  │  ├─ KnowledgeTokenizer.swift             # NLTokenizer 分词/停用词/轻量复数/CJK bigram
│  │  ├─ BM25Index.swift                      # 字段加权 BM25（k1=1.5/b=0.75/top 12/稳定排序）
│  │  ├─ SemanticIndex.swift                  # SemanticEmbedder / NLSentenceEmbedder / DisabledSemanticEmbedder / cosine 阈值
│  │  ├─ PreparedRetriever.swift              # BM25 + 语义 + RRF + top 8 + 1500/6000 预算 + P1…P8
│  │  └─ KnowledgeStore.swift                 # documents.json 持久化/导入/快速添加/启停/删除/清空/事务化重建
│  ├─ UI/
│  │  ├─ Display/
│  │  │  ├─ DisplayStyle.swift                # 共享字号角色/基准 24·22·24·22/标签≥15/配色/快捷档位
│  │  │  └─ DisplaySettingsStore.swift        # display.fontScale 持久化（UserDefaults）+ @Observable
│  │  ├─ Settings/
│  │  │  ├─ CredentialFormSections.swift      # 讯飞/LLM 表单 + 测试连接 + 自动回答规则编辑
│  │  │  ├─ SettingsHomeView.swift            # 设置首页：状态摘要/面试模式/麦克风灵敏度/输入电平检查/开始全自动字幕/子页/清除全部密钥
│  │  │  ├─ InputLevelCheckView.swift         # 输入电平检查：开始/停止、音量条、RMS/峰值/削波、状态建议、无障碍
│  │  │  ├─ XunfeiSettingsView.swift          # 讯飞凭证设置 + 保存
│  │  │  ├─ LLMSettingsView.swift             # AI 回答设置 + 预设 + 保存
│  │  │  ├─ AutoAnswerRulesView.swift         # 自动回答规则（2.2s/25s/900/恢复默认）
│  │  │  ├─ PrivacySettingsView.swift         # 隐私说明/清空当前会话/清除全部密钥
│  │  │  ├─ UsageInstructionsView.swift       # 引导式访问/专注模式/已知限制
│  │  │  ├─ DisplaySettingsView.swift         # 设置页「显示设置」：Slider/档位/百分比/恢复标准/四类预览（支持 embedded）
│  │  │  ├─ KnowledgeBaseView.swift           # 设置页「知识库」：导入/添加/测试检索/文档启停删除/清空确认（支持 embedded）
│  │  │  ├─ QuickAddQAView.swift              # 快速添加问答表单
│  │  │  └─ KnowledgeRetrievalTestView.swift  # 测试检索（不调用大模型，前 5 标题/分数/摘要）
│  │  ├─ Setup/
│  │  │  ├─ SetupFlowView.swift               # 首次设置向导 6 步 + 残留凭证显式选择 + 权限/全屏准备
│  │  │  └─ StagePreviewView.swift            # 全屏字幕预览（示例字幕/回答）
│  │  └─ Runtime/
│  │     ├─ LiveCaptionColumn.swift           # 字幕列（最近 3 条、共享 scale、自动换行/滚底、无控件）
│  │     ├─ AIAnswerColumn.swift              # 回答列（仅最新 completed 最终答案/failed 简短错误行；不显示 streaming/cancelled；句子片段+朗读进度自动滚屏、手动滚动保护、共享 scale）
│  │  ├─ RuntimeExitGestureView.swift      # 全屏四指长按 2.5s 备用入口 + 退出确认遮罩（暂停字幕并进入设置？）
│  │  └─ SubtitleStageView.swift           # 双栏舞台（横竖屏均字幕 45% / 回答 55%、演示模式、隐藏系统 UI、右上角退出字幕按钮）
│  └─ Resources/                              # Assets.xcassets、PrivacyInfo.xcprivacy
├─ JingYiTests/
│  ├─ JingYiSkeletonTests.swift               # 3 条 M0 冒烟测试
│  ├─ QuestionDetectorTests.swift
│  ├─ ParagraphAggregatorTests.swift
│  ├─ AnswerTagParserTests.swift
│  ├─ SSEDecoderTests.swift
│  ├─ URLNormalizationTests.swift
│  ├─ XunfeiAuthTests.swift
│  ├─ XunfeiResultAssemblerTests.swift
│  ├─ KnowledgeImporterTests.swift
│  ├─ KnowledgeIDTests.swift
│  ├─ AnswerPromptBuilderTests.swift
│  ├─ AudioCaptureTests.swift                 # PCM16Chunker/配置/错误（不启动真实音频）
│  ├─ InputLevelCheckTests.swift              # 输入电平纯逻辑：静音/正弦/满幅/增益饱和/小端解码/阈值/reset
│  ├─ MockTranslationEngineTests.swift
│  ├─ XunfeiWireModelsTests.swift
│  ├─ DisplaySettingsTests.swift              # 字号 clamp/持久化 round-trip/旧配置默认/基准×scale（14）
│  ├─ AnswerJobQueueTests.swift               # 队列顺序/statement 裁剪/question 永不丢（7）
│  ├─ LLMClientTests.swift                    # 请求构造/thinking disabled 矩阵/错误映射/URLProtocol 桩真实客户端（16）
│  ├─ AnswerPipelineTests.swift               # 单 worker/重试/暂停/取消保留正文/来源标题（15）
│  ├─ MockLLMClientTests.swift                # #if DEBUG；三种标签/分块/parser 联调（5）
│  ├─ AnswerPresentationTests.swift           # 标签/暂停/错误/可见性/回答列字号（6）
│  ├─ AutoSessionCoordinatorTests.swift       # 舞台测试移植（7）+ 聚合器/演示链（9）+ audioNotice/音频变化重连（2）
│  ├─ KnowledgeTokenizerTests.swift           # 归一化/停用词/复数/CJK/空输入（7）
│  ├─ BM25IndexTests.swift                    # 字段权重/中文/最多 12/稳定排序（7）
│  ├─ SemanticIndexTests.swift                # cosine/不可用回退/阈值/embeddingText（6）
│  ├─ PreparedRetrieverTests.swift            # sample bio-q12/half-q1/RRF/预算/promptID/可复现（12）
│  ├─ KnowledgeStoreTests.swift               # 导入/持久化/覆盖/快速添加/启停/删除/损坏文件（15）
│  ├─ AnswerPipelineRetrievalTests.swift      # pipeline + 检索：prepared/mixed/general/非法 source/禁用/Mock（9）
│  ├─ XunfeiV2AuthTests.swift                 # 独立 dummy 向量/参数/排序/编码/签名/utc/脱敏（8）
│  ├─ XunfeiV2WireModelsTests.swift           # 官方握手/异常 action=end/嵌套 asr/trans/seg/type/end/tts/非法帧/配置（11）
│  ├─ XunfeiV2TranslationEngineTests.swift    # 假 socket：握手/40ms/协议级 ping/finish/字幕/tts/完成标记/重连/脱敏/凭证 trim/诊断（15）
│  ├─ XunfeiV2LiveSmokeTests.swift            # gated 真实短英文冒烟（默认 XCTSkip，环境变量提供凭证/音频）
│  ├─ KeychainStoreTests.swift                # 四个 account/round-trip/错误/deleteAll/残留/无密钥泄漏（8）
│  ├─ AppConfigStoreTests.swift               # 默认/round-trip/缺字段/损坏/policy/写失败（7）
│  ├─ ConnectionTestingTests.swift            # LLM 最小请求/讯飞握手+中英 caption/超时/权限/清理/脱敏（12）
│  ├─ AppModelTests.swift                     # bootstrap/R8/向导门槛/runtime/生命周期/音频/设置/清除/重置/输入电平检查
│  ├─ Helpers/ManualSessionScheduler.swift    # 可控时钟（测试不真实 sleep）
│  ├─ Helpers/LLMTestDoubles.swift            # FakeLLMClient / AsyncGate / waitUntilCondition
│  ├─ Helpers/KnowledgeTestDoubles.swift      # FakeSemanticEmbedder / makeTestChunk
│  ├─ Helpers/XunfeiV2TestDoubles.swift       # FakeXunfeiV2Socket/工厂/可控 sleeper/时钟/事件记录
│  ├─ Helpers/M5TestDoubles.swift             # FakeKeychainBackend/音频/权限/idle timer/连接测试替身/引擎工厂
│  ├─ Helpers/TestFixtures.swift              # bundle → #filePath 回退
│  └─ Fixtures/
│     ├─ XunfeiSyntheticFixtures.swift        # SYNTHETIC；非真实讯飞响应（V1）
│     ├─ XunfeiV2SyntheticFixtures.swift      # SYNTHETIC；V2 握手/asr/trans/tts/完成标记/错误
│     ├─ prepared-content.sample.json         # 与 v1.2 sample 字节一致
│     ├─ prepared-content.half-covered.sample.json
│     └─ lecture-notes.sample.md
├─ .comate/specs/
│  ├─ jingyi-m0-skeleton/                     # M0 doc / tasks / summary / verify / icon 脚本
│  ├─ jingyi-m1-pure-logic/                   # M1 doc / tasks / summary / verify / 签名向量脚本
│  ├─ jingyi-m1-rework/                       # M1 返工 doc / tasks / summary / verify / 编码向量脚本
│  ├─ jingyi-m1-rework-2/                     # M1 遗留修复 + CI 记录
│  ├─ jingyi-m2-offline-stage/                # M2 离线 doc / tasks / summary / verify
│  ├─ jingyi-display-font-scale/              # 显示设置/字号 doc / tasks / summary / verify
│  ├─ jingyi-m3-offline-pipeline/             # M3 离线 doc / tasks / summary / verify
│  ├─ jingyi-provider-defaults-update/        # 服务商默认配置更新（deepseek-flash / 讯飞 V2.0 备注）doc / tasks / summary
│  ├─ jingyi-m4-offline-retrieval/            # M3 thinking disabled 修正 + M4 离线检索 doc / tasks / summary / verify
│  ├─ jingyi-xunfei-v2-adapter/               # 讯飞同声传译 V2.0 独立适配器 doc / tasks / summary / verify
│  └─ jingyi-input-level-check/               # 设置页输入电平检查 doc / tasks / summary / verify
│  └─ jingyi-runtime-caption-stability/       # 问句合并/朗读回声状态/长答案顶部滚屏修复 doc / tasks / summary / verify
├─ .github/workflows/ios-test.yml             # iOS Build & Test（按用户要求未修改/未重复触发）
├─ JingYi-iPad-Framework-v1.2/                # 当前唯一有效规格（未修改）
├─ JingYi-iPad-Framework-v1.1/                # 旧版规格，已废弃，不再采用
├─ .gitignore
└─ README.md
```

说明：`JingYi/` 与 `JingYiTests/` 是 Xcode 同步文件夹分组，新增的 Swift 文件会自动加入对应 target，无需修改 `project.pbxproj`。

## 关键工程配置

| 配置 | 值 |
|---|---|
| App target / 测试 target | `JingYi` / `JingYiTests` |
| Bundle ID | `com.jingyi.ipad` / `com.jingyi.ipad.tests`（与 Keychain service 对齐） |
| 设备族 | `TARGETED_DEVICE_FAMILY = "1,2"`（iPhone + iPad，同一份 App target / unsigned IPA）；`SUPPORTS_MACCATALYST = NO`；无 Catalyst / visionOS |
| Deployment Target | iOS 17.0（iPhone + iPad） |
| Swift | Swift 5 语言模式（`SWIFT_VERSION = 5.0`） |
| 方向 | Portrait / LandscapeLeft / LandscapeRight（iPhone 基础键与 `~ipad` 键均不含倒置） |
| 全屏 | `UIRequiresFullScreen = YES`（iPad 生效，P0 锁定全屏，不支持 Split View；v1.2 R4 已确认；iPhone 系统会忽略该键，不影响使用；横屏/竖屏都适配） |
| iPhone 布局 | 无论横屏/竖屏始终上下分栏：上字幕 45% 高度、下回答 55% 高度；紧凑内边距 + 安全区（灵动岛/刘海/Home 指示条）适配 |
| 后台 | 不声明 `UIBackgroundModes`（不做后台常驻/后台音频） |
| 麦克风 | `NSMicrophoneUsageDescription`：「静译需要使用麦克风，将英文讲话实时转为屏幕字幕。不会保存录音，也不会播放声音。」 |
| Speech 框架 | 不使用，不声明 `NSSpeechRecognitionUsageDescription` |
| 第三方依赖 | 无 |

## Mac 上验证（M0 + M1 + M2 离线 + 显示设置 + M3 离线 + M4 离线 + 讯飞 V2 适配器，待用户/CI 执行）

在仓库根目录运行：

```bash
# 0. 确认工具链
xcodebuild -version          # 需要 Xcode 16+

# 1. 确认工程与 scheme 可被解析
xcodebuild -project JingYi.xcodeproj -list
xcodebuild -project JingYi.xcodeproj -scheme JingYi -showdestinations

# 2. 构建（iPad 模拟器通用目标）
xcodebuild -project JingYi.xcodeproj -scheme JingYi \
  -destination 'generic/platform=iOS Simulator' build

# 3. 运行单元测试（先选一个可用的 iPad 或 iPhone 模拟器）
xcrun simctl list devices available | grep -i ipad
xcodebuild -project JingYi.xcodeproj -scheme JingYi \
  -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M4)' test
# iPhone 模拟器同样运行全部单元测试（Codemagic `ios-simulator-test` 已包含此步骤）：
# -destination 'platform=iOS Simulator,name=iPhone 16'
# 若模拟器名称/系统版本不同，用 -showdestinations 的输出替换 name=...，也可写：
# -destination 'platform=iOS Simulator,name=<模拟器名称>,OS=<版本>'
```

预期结果（**已于 2026-12-27 在 Codemagic + Xcode 16.4 + iPad Pro 11-inch (M4) 模拟器实测；M3 thinking disabled 修正与 M4 离线阶段已随 `56f3ea0` 构建日志 `** TEST SUCCEEDED **`（2026-12-28 01:51:47）；讯飞 V2 适配器尚未经 Codemagic 新构建**）：

- 第 1 步列出 targets：`JingYi`、`JingYiTests` 和 scheme `JingYi`；
- 第 2 步 `BUILD SUCCEEDED`（Codemagic Xcode 16.4 实测通过）；
- 第 3 步 `TEST SUCCEEDED`：commit `0f8c40e` 实测全部 254 个测试通过（M0 3 + M1 218 + M2 离线 31 + 修复轮 2）；显示设置功能新增 14 个测试后全仓 268 个，`8b0813f` 首次构建在测试 target 编译失败（`DisplaySettingsTests.swift` 4 处缺少参数标签），`fb41bfc` 修复后 Codemagic 新构建日志 `** TEST SUCCEEDED **`（粘贴片段未含 `Executed` 计数行）；M3 离线阶段新增 64 个测试、移除旧 `SubtitleStageModelTests` 7 个，全仓 325 个测试方法，`b3681d8`（含 M3）首次构建测试 target 编译失败（`MockLLMClientTests.swift` 2 处 `for await`），`f161152` 第二次构建编译通过、测试运行、2 个失败（多事件 SSE 空行丢失 / Mock 关键词误判）均已修复，`9fac131` 第三次构建日志 `** TEST SUCCEEDED **`（2026-12-28 01:12:59，粘贴片段未含 `Executed` 计数行）；M3 thinking disabled 修正与 M4 离线阶段新增/更新 58 个测试方法，全仓 **383** 个测试方法（79 个 Swift 文件），`56f3ea0` Codemagic 构建日志 `** TEST SUCCEEDED **`（2026-12-28 01:51:47，`Testing started completed` 30.764 秒；粘贴片段未含 `Executed` 计数行）；讯飞 V2 独立适配器新增 29 个测试方法（含 1 个默认跳过真实冒烟），全仓 **412** 个测试方法（88 个 Swift 文件），**Codemagic 新构建结果待验证**；
- 在 Xcode 中运行 App（iPad 模拟器，Debug）：默认显示双栏字幕舞台（暖纸白/墨绿，横竖屏均字幕 45% / 回答 55%，左上角「演示模式」、右上角「退出字幕」）：Mock 引擎依次产出问句 + 两条陈述；问句 final 完成后右栏顶部显示最终回答（中文 + English answer，不自动滚动），最后一条陈述 final 后约 2.2s 右栏顶部一次性替换为第二条最终回答；全屏无其他输入/导航控件；在 Scheme → Run → Arguments 添加 `-showDisplaySettings`（或 `xcrun simctl launch booted com.jingyi.ipad -showDisplaySettings`）可直接打开设置页「显示设置」，调整 0.80–1.60 字号并查看四类文字实时预览（同时影响字幕列与回答列）；添加 `-showKnowledgeBase` 可打开设置页「知识库」：通过「导入文件」选择 `JingYiTests/Fixtures/prepared-content.sample.json`（或 Markdown/TXT）、「添加问答」保存快速问答、切换文档启用/删除/清空、「测试检索」输入 `What is the difference between mitosis and meiosis?` 应显示命中 `Mitosis vs. meiosis`（不调用大模型）；之后回到演示舞台，Mock 引擎问句命中 sample 时应显示 `备课资料 · Mitosis vs. meiosis`（`MockLLMClient` 自动模式）；Release 构建仍显示占位「静译」画面（Mock 仅在 DEBUG 编译）。双栏布局/回答列/知识库与设置页的视觉效果、音频采集与真实引擎均未做人工验收。

也可以直接 `open JingYi.xcodeproj`，选择任一 iPad 或 iPhone 模拟器后 Cmd+R / Cmd+U。

### iPhone 支持与 unsigned IPA 校验

- 工程与同一份 unsigned IPA 同时支持 iPhone 与 iPad（`TARGETED_DEVICE_FAMILY = "1,2"`，iOS 17.0+）；`codemagic.yaml` 的 `iOS Unsigned IPA` workflow 在打包后会校验并打印：
  - `UIDeviceFamily` 必须同时包含 `1`（iPhone）与 `2`（iPad）；
  - `UISupportedInterfaceOrientations` 与 `UISupportedInterfaceOrientations~ipad` 均包含 Portrait / LandscapeLeft / LandscapeRight 且不含 PortraitUpsideDown；
  - `lipo -info` 必须包含 `arm64`（同一份真机二进制同时用于 iPad 与 iPhone）；
- `codemagic.yaml` 的 `iOS Simulator Build and Test` workflow 会先在 iPad 模拟器运行全部单测，再在 iPhone 模拟器运行同一套全部单测（`TestResults-iPhone.xcresult`）；
- iPhone 布局：`StageLayout` 判定分栏方向（iPhone 始终上下 45/55；iPad 横屏左右 45/55、竖屏上下 45/55）；iPhone 使用 `GeometryReader` 安全区 inset 避开灵动岛/刘海与 Home 指示条，列组件使用紧凑内边距（字幕 20/52/16，回答 18/52/24），退出按钮与确认遮罩按钮触控区 ≥44×44pt，确认遮罩按钮组通过 `ViewThatFits` 在 iPhone 竖屏自动改为纵向排列；字号为英文字幕与英文回答 24、中文字幕与中文回答 22、标签 ≥15，并统一乘 `display.fontScale`；
- 既有行为保持不变：只显示 completed 最终答案、长答案仅在溢出且回声命中时按朗读进度自动滚动（手动滚动后不被拉回）、不显示 streaming 半成品、直接口语回答、回答区约 55%、面试模式、退出程序按钮等。

### 讯飞 V2 真实短英文冒烟测试（默认跳过）

**真实结果（2026-12-28 10:58:27 UTC，用户回传 Codemagic 日志）**：`Xunfei V2 Live Smoke` 已通过：

- `rawUpgrade=status=101`
- `handshake=success state=listening`
- `result handshakeListening=true asrFrames=12 transFrames=1`
- `TEST SUCCEEDED`（1 test，0 failures）

当前验证覆盖 1 条短英文 PCM 与 1 条 trans 帧；真实脱敏 fixture 尚未保存，后续可补充到 `JingYiTests/Fixtures/XunfeiV2RedactedFixtures.swift`。

**Codemagic 方式（推荐，无需把密钥发到聊天）**：在 Codemagic 的 Environment variables 中新建变量组 `xunfei_live`，加入 `XUNFEI_V2_APP_ID`、`XUNFEI_V2_API_KEY`、`XUNFEI_V2_API_SECRET`；然后到 Codemagic → Start new build → 选择 workflow **`Xunfei V2 Live Smoke`**（`codemagic.yaml` 中 workflow id `xunfei-v2-live-smoke`）。该 workflow 使用 Xcode 16.4、`mac_mini_m2`，会：
- 用 macOS `say` 生成约 5–8 秒英文短语音，`afconvert` 转 16 kHz/16-bit/mono WAV，再由 Python `wave` 提取 raw PCM 到 `live-fixture/sample.pcm`；
- 选择可用 iPad 模拟器，设置 `XUNFEI_V2_TEST_PCM_PATH`（同时传递 `TEST_RUNNER_` 前缀副本），仅运行 `xcodebuild -only-testing:JingYiTests/XunfeiV2LiveSmokeTests test`；
- 不打印密钥或完整签名 URL，不保存 TTS 音频（生成后删除 AIFF/WAV，测试后删除 live-fixture）；
- 测试日志只输出脱敏的握手状态、`rawUpgrade=status=...`（原始 TLS Upgrade 服务端状态码）、ASR/trans 帧计数与错误码/消息（便于判断 35020、35032、35002 或「没有 trans 帧」）；成功后保留 `ci-logs/xunfei-v2-live-smoke.log`、`ci-logs/xunfei-v2-live-smoke-diagnostics.log`、`ci-logs/xunfei-v2-live-smoke-summary.log`、`ci-logs/xunfei-v2-live-smoke-endpoint-probe.log` 与 `XunfeiV2LiveSmokeResults.xcresult` 作为 artifact。现有 `ios-simulator-test` workflow 未改动。

**本地 Mac 方式**：准备 16 kHz/16-bit/mono 短英文 PCM 后，通过本地环境变量运行（**不要写入代码或提交密钥**）：

```bash
export XUNFEI_V2_APP_ID='<你的 AppID>'
export XUNFEI_V2_API_KEY='<你的 APIKey>'
export XUNFEI_V2_API_SECRET='<你的 APISecret>'
export XUNFEI_V2_TEST_PCM_PATH='/path/to/short-english-16k.pcm'
xcodebuild -project JingYi.xcodeproj -scheme JingYi \
  -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M4)' \
  -only-testing:JingYiTests/XunfeiV2LiveSmokeTests test
```

- 参数固定：`lang=en`、`target_lang=cn`、`codec=pcm`、`samplerate=16000`、`trans_type=normal`、`use_tts=false`，不传 `trans_strategy`/`audio_encode`；
- 测试断言握手 `extra_func.trans.code == 0`、至少一条 `res_type=asr`、至少一条 `res_type=trans`；若返回额外错误或始终没有 `trans` 帧，**停止并报告，不切换其他方案**；
- 成功后人工把脱敏响应保存到 `JingYiTests/Fixtures/XunfeiV2RedactedFixtures.swift`（去掉 sid、密钥、完整请求串与个人音频内容），并记录 `codec=pcm` / `audio_encode` 的真实结果。

### 在任意系统（含 Windows）运行静态校验

```bash
python .comate/specs/jingyi-m0-skeleton/verify_static.py       # M0 工程骨架：50 项
python .comate/specs/jingyi-m1-pure-logic/verify_static.py     # M1 纯逻辑：22 项（无声审计已适配 M2 采集、M3 LLMClient 与 V2 engine）
python .comate/specs/jingyi-m1-rework/verify_static.py         # M1 返工与遗留修复：57 项（含 sentenceKey/KnowledgeID/编码向量/截断预算等）
python .comate/specs/jingyi-m2-offline-stage/verify_static.py  # M2 离线阶段：34 项（采集-only/Mock DEBUG/协调器无控件舞台/Wire 骨架）
python .comate/specs/jingyi-display-font-scale/verify_static.py # 显示设置/字号：28 项（共享样式/持久化/设置页/舞台无控件/字号下限）
python .comate/specs/jingyi-m3-offline-pipeline/verify_static.py # M3 离线阶段：34 项（队列/管线/LLMClient+thinking/Mock/协调器/双栏回答列/演示链）
python .comate/specs/jingyi-m4-offline-retrieval/verify_static.py # M4 离线阶段：33 项（知识库存储/分词/BM25/语义/RRF/预算/来源校验/知识库 UI）
python .comate/specs/jingyi-xunfei-v2-adapter/verify_static.py # 讯飞 V2 适配器：24 项（独立鉴权/协议模型/引擎/假 socket/脱敏/诊断/审计）
python .comate/specs/jingyi-input-level-check/verify_static.py # 设置页输入电平检查：阈值/累计器/UI/无障碍/AppModel 启停与生命周期/审计
python .comate/specs/jingyi-runtime-caption-stability/verify_static.py # 运行态问句合并/朗读回声状态/顶部锚点滚屏：纯逻辑/协调器/管线/UI/测试/审计
```

M1 校验包含：必需文件、v1.2 fixture 字节哈希一致性、Swift 注释/字符串/括号结构扫描、仅允许系统框架 import、无声审计（仅允许 AVFoundation 采集符号与 `LLMClient.swift`/`XunfeiV2TranslationEngine.swift` 的 `URLSession`，WebSocket 仅 V2 engine，禁止播放/TTS/输出节点/录音文件/Speech/旧 V1 引擎/密钥）、无密钥样式字面量、`AnswerPromptBuilder.systemPrompt` 与 docs/05 §2 **逐字比对**、user 模板/指令比对、关键测试方法存在性。M2 校验额外包含：PCM16Chunker/16k 常量、`.playAndRecord` 且无默认扬声器选项、`installTap`+`AVAudioConverter`、中断/路由/挂起恢复、`MockTranslationEngine` 严格 `#if DEBUG`、协调器无交互控件与「演示模式」、`RootView` 仅 DEBUG 显示 Mock 演示、Wire 配置集中且标「待验证」、`tts_results` 不在响应 CodingKeys 中。显示设置校验额外包含：`0.80–1.60`/步进 `0.05`/默认 `1.0`/标签 `≥15pt`、四档快捷档位、`display.fontScale` 读取缺省/非有限/越界 clamp、设置页 Slider/百分比/恢复标准/四类预览、舞台/回答列无任何字号控件且无硬编码 `size: 30/32/26/25`、字号变化自动滚底、DEBUG `-showDisplaySettings` 入口。M3 校验额外包含：`AnswerJobQueue`（question 优先/statement 最多 2/FIFO）、`AnswerPipeline`（单 worker/重试一次同 id 清空正文/401 暂停/取消保留正文/不触碰 captions）、`LLMClient`（配置/请求构造/thinking disabled/错误映射/SSE 解码/错误体上限）、`MockLLMClient` 严格 `#if DEBUG` 且覆盖三种标签、`AutoSessionCoordinator`（字幕路径同步无 await/聚合器接入/后台取消恢复）、`LiveCaptionColumn`/`AIAnswerColumn` 共享字号与无控件、`RootView` Mock 演示链、`URLProtocol` 桩测试。M4 校验额外包含：`KnowledgeStore`（`documents.json` 原子持久化/导入/重复覆盖/快速添加校验/启停/删除/清空/事务化）、`KnowledgeTokenizer`（NLTokenizer/停用词/复数/CJK bigram）、`BM25Index`（字段权重/k1/b/idf/top 12/稳定排序）、`SemanticIndex`（NLEmbedding 可用性与不可用回退/cosine/0.15 阈值）、`PreparedRetriever`（RRF/top 8/1500+6000 预算/promptID/稳定可复现）、`KnowledgeHit.renderedText` 与 builder 接入、pipeline 检索与来源校验、知识库三个设置视图、`RootView` `-showKnowledgeBase` 与演示候选注入、运行态仍无控件。讯飞 V2 校验额外包含：独立 endpoint/查询参数/过滤空值/ASCII 排序/严格编码/HMAC-SHA1(`Insecure.SHA1`)/Base64/`utc +0000`/dummy 向量、官方握手 `data.action=started`+`data.extra_func.trans.code`/异常 `data.action=end`、嵌套 `data.cn.st.rt`/`data.ls`、`asr`/`trans`/`tts` 忽略且不读 audio、`seg_id`/`segId` → `seg-<id>`、`type 0/1`、`end+dst` 空忽略、40ms 二进制 PCM/5s 协议级 ping/`{"end":true}`、重连新签名、错误脱敏、握手/socket 诊断、凭证 trim、V1 文件保持原样、gated live smoke 与 raw TLS Upgrade 探测。**静态校验不等同于 Xcode 编译或 XCTest 运行。**

### 安装到 iPad 真机（M5 设置向导与 Keychain 已实现，真实配置与真机验收待做）

1. 用 Xcode 打开 `JingYi.xcodeproj`；
2. 选择 `JingYi` target → Signing & Capabilities → 选择自己的 Team（必要时改 Bundle ID）；
3. 连接 iPad，选择设备运行；
4. 首次启动进入设置向导（M5 已实现）：填写讯飞 AppID/APIKey/APISecret 与 DeepSeek Base URL/Model/API Key，导入备课资料，授权麦克风，开启专注模式/引导式访问，点击「开始全自动字幕」。讯飞/DeepSeek 测试连接按钮已实现但需等免费包开通/真实网络可用时人工验证。

**密钥安全**：本仓库不包含任何 APIKey、APISecret、私人录音或真实 sid。凭证只由用户在设置页/向导输入并存入 Keychain（M5 已实现，使用 Security 框架）。

### 生成未签名 IPA（Codemagic `iOS Unsigned IPA`）

无付费 Apple Developer 账号、短期自用可通过 Codemagic 生成未签名 IPA，再在 Windows 上用 Sideloadly + 免费 Apple ID 自签（7 天有效期）：

1. Codemagic → Start new build → 选择 workflow **`iOS Unsigned IPA`**（`codemagic.yaml` 中 workflow id `ios-unsigned-ipa`）；
2. workflow 使用 Xcode 16.4，以 `Release`、`sdk=iphoneos`、`destination='generic/platform=iOS'` 执行 `xcodebuild build`，并设置 `CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=""`，固定 `-derivedDataPath DerivedData-unsigned`；
3. 将 `DerivedData-unsigned/Build/Products/Release-iphoneos/JingYi.app` 放入 `Payload/JingYi.app`，压缩为 `JingYi-unsigned.ipa`，日志打印实际路径与字节大小；
4. 从构建 Artifacts 下载 `JingYi-unsigned.ipa`（同时保留 `ci-logs/ios-unsigned-ipa-build.log`）；
5. 该 workflow 不配置签名证书、不做 TestFlight/App Store 上传、不引入任何新密钥。

> 说明：运行态退出确认遮罩与设置页底部的「退出程序」会在停止麦克风/讯飞/AI 任务并恢复 idle timer 后直接终止进程（`exit(0)`）。该自行退出方式仅适合个人侧载（如 Sideloadly + 免费 Apple ID）使用，**不适合 App Store 上架**。

## 已确认的产品硬规则（实现时不得改动）

- 字幕管线永不等待 LLM；问句立即高优先级、陈述 2.2s 停顿聚合（最长 25s / 900 字符强制成段）、单 worker、不抢占当前回答；
- 混合检索（BM25 + `NLEmbedding` 英文句向量 + RRF）→ 大模型判断来源 → 客户端来源校验/降级；
- 输出标签 `<use>…</use><sources>…</sources><zh>…</zh><en>…</en>` 与逐字符解析器；
- 运行态自动流程进入后零操作、除右上角低对比度「退出字幕」确认入口（含「退出程序」）外无其他控件、无声音、无聊天输入；App 不播放 TTS、提示音或任何音频；
- Mock 仅在 DEBUG / 单元测试使用，且演示模式须有明显「演示模式」标识。

## 待验证 / 待确认清单

### 外部协议（待验证）

1. **讯飞同声传译 V2.0（当前产品页）**：已按用户提供的 V2.0 官方文档摘要新增独立 `JingYi/Engines/XunfeiV2/` 模块（不改 V1 字段）：endpoint `wss://office-api-ast-dx.iflyaisol.com/ast/communicate/si`、查询参数 `appId`/`accessKeyId`/`uuid`/`utc`/`lang`/`target_lang`/`codec`/`samplerate`/`trans_type`/`use_tts`（过滤空值 → ASCII 升序 → 严格 URL 编码 → HMAC-SHA1(Insecure.SHA1) → Base64 → `signature`）、`utc` 为 `yyyy-MM-dd'T'HH:mm:ss+0000`（已复核补 `T`）、40ms/1280B 二进制 PCM、5s 空闲 WebSocket 协议级 ping（非业务 JSON）、`{"end":true}`、握手 `msg_type=action/started` + `extra_func.trans.code==0`、`res_type=asr/trans`（忽略 `tts` 且不读 `data.audio`）、`seg_id`/`segId` → `seg-<id>`、`type "0"/0` final、`"1"/1` intermediate、`data.end==true && dst` 空忽略。**真实短英文测试与脱敏 fixture 尚未执行**（当前环境无真实凭证/音频/Mac）；签名原文/签名字段名、握手/ASR/trans 字段名等摘要未给出的细节按 doc 假设集中实现（`utc` 格式与协议级 ping 已按用户复核修正，见 `.comate/specs/jingyi-xunfei-v2-fixes/`），待真实 fixture 核对；`codec=pcm` 与文档 `audio_encode` 冲突按用户要求先不传 `audio_encode`，真实结果待记录。**M1/M2 的 V1 `XunfeiAuth`/`XunfeiWireModels` 保持占位不变、禁止用于真实连接**；真实测试必须使用 `lang=en`/`target_lang=cn`，若返回额外错误或始终没有 `res_type=trans` 帧，立即停止并报告，**不自行改用 V1/DeepSeek 或其他方案**；未接真实接口，不能声称已接通。
2. **讯飞 final 对齐与 `sentenceKey`**：识别 final 与翻译 final 到达时间差；M1 的 `XunfeiResultAssembler` 仅用**合成 fixture**（`JingYiTests/Fixtures/XunfeiSyntheticFixtures.swift`，明确标注 SYNTHETIC，句 key 为 s1/s2）验证按句身份合并、apd/rpl/rg、快照/增量、对齐窗口、迟到旧译文丢弃与非法 rpl 忽略；V2 独立解码器使用 `data.seg_id`/`data.segId` 归一化为 `seg-<id>` 并映射为归一化 fragment 复用该 assembler（V2 合成 fixture `XunfeiV2SyntheticFixtures.swift` 覆盖握手/asr/trans/tts/完成标记）；V2 真实响应字段与真实脱敏 fixture 均待拿到凭证后补充/复核。
3. **真实编译与全量单测已完成**：Codemagic macOS + Xcode 16.4 + iPad Pro 11-inch (M4) 模拟器，commit `0f8c40e`，254 个测试全部通过，日志 `TEST SUCCEEDED`。此前失败根因均已修复（`SSEDecoder` 按 `Character` 遍历把 `\r\n` 当单一字素簇导致 CRLF 失效；`testSingleDeltaAndDone` 多行字符串缺终止空行；`XunfeiResultAssembler` 收到 `ls` 立刻 `finish()` 丢弃同帧稍后的同句译文 final）。本机 Mac 直接打开工程/运行未单独验证。
4. **若控制台无「同声传译」仅有实时转写 + 翻译**：属接入变更，需停下与需求方确认，不私自改成 DeepSeek 翻译 partial。
5. **统一 context 规则**：按用户 2026-12-27 返工指令，总 context 最多 4 条且包含 pending（覆盖 v1.2 docs/02 §5.4 与 docs/05 §3.4 的「4 条更早 final + pending」旧表述）；未修改规格原文，详见 `.comate/specs/jingyi-m1-rework/doc.md`。
6. **M2 离线已完成真实编译与全量单测；真机/真实接口待验证**：`AudioCaptureService`/`MicrophonePermission` 已随 App target 在 Codemagic Xcode 16.4 编译通过、单元测试通过，但未经真机运行（`AVAudioApplication` 权限、`.playAndRecord` 路由、inputFormat、`AVAudioConverter` 重采样、tap 拷贝、中断/路由/mediaServicesReset、后台挂起恢复均待验证）；`MockTranslationEngine` 与临时舞台单元测试已通过，但未在模拟器做人工视觉验收；`XunfeiWireModels` 的请求参数（`en_us`/`mandarin`/`ist_ed_open`/`from=en,to=cn`/`tts` 是否必传）与响应 JSON 结构、`sentenceKey` 的 `sn`/`seq` 假设全部**待真实控制台文档 + 真实脱敏 fixture 验证**，本轮未接真实讯飞接口。
7. **字幕文字大小（显示设置）已通过真实构建与全量单测，人工视觉验收待做**：`DisplayStyle`/`DisplaySettingsStore`/`DisplaySettingsView` 与舞台接入已完成，14 个新测试（当时全仓 268）与 5 个静态校验脚本通过（28/34/57/22/50）。`8b0813f` 首次 Codemagic 构建（Xcode 16.4，iPad Pro 11-inch (M4) 模拟器）中 App target 编译通过（0 错误 0 警告），`JingYiTests` 因 `DisplaySettingsTests.swift` 4 处 `cleanUp(defaults, suiteName)` 缺少参数标签编译失败（`TEST FAILED`，测试未运行）；修复为无标签第二参数并加静态防回归断言后（commit `fb41bfc`），新构建日志 `** TEST SUCCEEDED **`（粘贴片段未含 `Executed` 计数行，当时静态发现 268 个测试方法）。设置页与舞台在 0.80–1.60 下的实际视觉/自动换行/滚底仍未做人工验收；当前 DEBUG 通过启动参数 `-showDisplaySettings` 进入设置页，M5 再接入设置首页与隐藏手势。M3 起 `AIAnswerColumn` 已复用同一 `DisplayStyle` 与 `DisplaySettingsStore.fontScale`。
8. **M3 离线阶段已实现并通过真实构建与全量单测**：`AnswerJobQueue`/`AnswerPipeline`（单 worker、question 优先、statement 最多 2、不抢占、重试一次复用同 id、401 暂停、后台取消保留正文/不重放）、`LLMClient`（真实 SSE 解析，`URLSession` 仅存在于 `LLMClient.swift`）、`MockLLMClient`（`#if DEBUG`，覆盖 prepared/mixed/general）、`AutoSessionCoordinator`（接入 `ParagraphAggregator`，字幕路径同步无 await）、`LiveCaptionColumn`/`AIAnswerColumn` 双栏 UI（无控件、共享字号、来源标签/`（已暂停）`/错误行）与 DEBUG Mock 演示链已完成；新增 64 个测试、移除旧舞台测试 7 个，全仓 325 个测试方法（M4 后全仓 383）；静态校验脚本全部通过（当前 M3 34 / M2 34 / display 28 / rework 57 / M1 22 / M0 50）。`b3681d8`（含 M3 `78b27e6`）首次 Codemagic 构建（Xcode 16.4，iPad Pro 11-inch (M4) 模拟器）测试 target 因 `MockLLMClientTests.swift:150/171` `for await` 未写 `try await` 编译失败（`TEST FAILED`，测试未运行）；`f161152` 第二次构建编译通过、测试运行，2 个失败（`LLMClientTests.testStreamingSSEWithStubProtocol` 多事件 SSE 空行丢失；`MockLLMClientTests.testScriptedAnswerCoversPreparedMixedAndGeneral` 候选资料关键词误判），均已修复（逐字节 CR/LF/CRLF 切行保留空行替代 `AsyncLineSequence`；Mock 关键词只匹配目标英文 `targetEnglish(in:)`；EOF 测试改两事件固件）；`9fac131` 第三次构建（2026-12-28 01:12:59，用户提供日志片段）日志 **`** TEST SUCCEEDED **`**（`Testing started completed`，55.008 秒；粘贴片段未含 `Executed` 计数行，静态发现 325 个测试方法）；**未接真实 DeepSeek Key/接口**，`OpenAICompatibleLLMClient` 仅经 `URLProtocol` 桩测试，真实 DeepSeek 流式请求、测试连接、401/402/429 真实行为待验证；M3 当时无备课候选，所有回答均为 `AI 综合回答`（`prepared`/`mixed` 由 Mock 与单元测试覆盖；真实检索与来源标题映射在 M4 离线阶段已实现）；双栏舞台/回答列/设置页的模拟器人工视觉验收未做。
9. **服务商默认配置更新（2026-12-28，用户提供外部文档）**：DeepSeek 官方 2026-12-27 文档把模型改为 `deepseek-flash`（默认）与 `deepseek-v4-pro`，Base URL 仍为 `https://api.deepseek.com`；`LLMConfiguration.defaultModel` 已从过时的 `deepseek-chat` 改为 `deepseek-flash`，新增 `LLMConfiguration.proModel = "deepseek-v4-pro"`（M5 设置页可选，本轮无 UI），相关单测与静态校验断言同步更新。**M3 修正（2026-12-28）**：DeepSeek 官方当前默认开启 thinking（effort=high），`LLMRequestBuilder` 仅对 `deepseek-flash` / `deepseek-v4-pro` 发送 `"thinking": {"type":"disabled"}`，其他 OpenAI 兼容模型不发送该字段，`LLMClientTests` 增加矩阵测试；覆盖冻结 v1.2 docs/03（原文未改）。讯飞当前产品页为**同声传译 V2.0**：`XunfeiWireModels` / `XunfeiAuth` 注释与 M2 静态校验已标注「V1 占位、禁止直接用于真实 adapter；真实 adapter 前必须按控制台 V2.0 文档重写 endpoint/serviceId/鉴权/参数/响应字段」；现有 V1 占位配置值与合成测试保持不变。**未修改冻结的 v1.2 规格原文**（其中仍写 `deepseek-chat`、无 thinking 字段与 V1 描述），本次覆盖决定记录于此及 `.comate/specs/jingyi-provider-defaults-update/`、`.comate/specs/jingyi-m4-offline-retrieval/`；未接真实 DeepSeek/讯飞；含本次改动的 `9fac131` Codemagic 构建日志 `** TEST SUCCEEDED **`（粘贴片段未含 `Executed` 计数行）；含 thinking disabled 与 M4 的 `56f3ea0` Codemagic 构建日志 `** TEST SUCCEEDED **`（粘贴片段未含 `Executed` 计数行）；真实 DeepSeek 接口/Key 仍待验证。
10. **M4 离线阶段（2026-12-28）已实现并通过 Codemagic 真实构建与全量单测**：`KnowledgeStore`（`documents.json` 原子持久化、导入 JSON/Markdown/TXT、重复 stableID 确认覆盖、快速添加问答、启用/禁用、删除、清空、事务化重建）、`KnowledgeTokenizer`、`BM25Index`、`SemanticIndex`（`NLEmbedding.sentenceEmbedding(for: .english)` 可用则用，不可用退回纯 BM25）、`PreparedRetriever`（RRF、top 8、1500/6000 预算、promptID P1…P8、可复现）、`AnswerPipeline` 接入检索与来源校验、`KnowledgeBaseView`/`QuickAddQAView`/`KnowledgeRetrievalTestView`、DEBUG `RootView` `-showKnowledgeBase` 与演示候选注入已完成；全仓 383 个测试方法、79 个 Swift 文件（V2 后全仓 412、88 个 Swift 文件）；8 个静态校验脚本全部通过（V2 23 / M4 33 / M3 34 / M2 34 / display 28 / rework 57 / M1 22 / M0 50）。sample 查询命中 `bio-q12`、half-covered 命中 `half-q1` 均由单元测试覆盖。**未做人工视觉验收**（知识库界面、测试检索、双栏舞台）；`NLEmbedding` 在模拟器/真机可用性与语义召回质量未验证；索引同步重建（不显示 `正在建立语义索引…`、不持久化 embedding 缓存）；真实 DeepSeek 端到端与真实讯飞仍待验证；**已通过 Codemagic 真实构建与全量单测**：`56f3ea0` 构建日志 `** TEST SUCCEEDED **`（2026-12-28 01:51:47，`Testing started completed` 30.764 秒；粘贴片段未含提交号与 `Executed … tests` 计数行，静态发现 383 个测试方法）。
11. **讯飞 V2 独立适配器（2026-12-28）已实现、静态校验通过；Codemagic 新构建与真实短英文测试待验证**：新增 `JingYi/Engines/XunfeiV2/XunfeiV2Auth.swift`（独立 endpoint/参数/过滤/ASCII 排序/严格编码/HMAC-SHA1(`Insecure.SHA1`)/Base64/`utc` 为 `yyyy-MM-dd'T'HH:mm:ss+0000`/脱敏）、`XunfeiV2WireModels.swift`（握手 `extra_func.trans.code`、`asr`/`trans`/`tts` 忽略且不读 `audio`、`seg_id`/`segId` → `seg-<id>`、`type 0/1`、`end+dst` 空忽略、仅 `end` 常量）、`XunfeiV2TranslationEngine.swift`（`URLSessionWebSocketTask`、40ms/1280B 二进制 PCM、5s 空闲 WebSocket 协议级 ping（`sendPing`）、`{"end":true}`、assembler 映射、重连新签名、错误脱敏、假 socket 抽象）；V1 占位文件与测试未改；新增 29 个测试方法（含默认 `XCTSkip` 的 `XunfeiV2LiveSmokeTests`），M5 后全仓 461 个测试方法、108 个 Swift 文件；9 个静态校验脚本全部通过。**2026-12-28 复核修正（`jingyi-xunfei-v2-fixes`）**：`utc` dateFormat 补 `T`（dummy 向量 canonical/签名更新为 `XzpqXhhIaSjPRJz30xAxhPBHe5A=`），删除 `{"ping":true}` 业务文本并改为协议级 ping。**真实短英文测试未执行、未伪造真实脱敏 fixture**：需在 Mac 上通过环境变量 `XUNFEI_V2_APP_ID`/`XUNFEI_V2_API_KEY`/`XUNFEI_V2_API_SECRET`/`XUNFEI_V2_TEST_PCM_PATH` 运行 `XunfeiV2LiveSmokeTests`，断言握手成功 + 至少一条 `asr` + 至少一条 `trans`；成功后人工脱敏保存 `XunfeiV2RedactedFixtures.swift`；若 `lang=en`/`target_lang=cn` 返回额外错误或始终没有 `trans` 帧，立即停止并报告，不切换方案；`codec=pcm` vs `audio_encode` 真实结果待记录。**Codemagic 新构建结果待验证**。
12. **M5 设置向导/Keychain/配置/测试连接/生命周期（2026-12-28）已实现、静态校验通过；Codemagic 与真机验证待做**：新增 `KeychainStore`（Security 四项、`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`、无密钥日志）、`AppConfigStore`（`Application Support/JingYi/config.json` 原子持久化、缺省/损坏回退、policy clamp）、`LifecycleSupport`（音频/权限/idle timer/settings URL）、`ConnectionTesting`（LLM 最小流式 `Reply with OK.`/`ping`/`max_tokens 8`；讯飞 V2 握手 + 2 秒音频 + 等待中英 `.caption`）、`AppModel`（`.loading`/`.setup`/`.runtime`/`.settings`；bootstrap、R8 残留凭证显式选择、测试通过门槛、runtime 装配、scenePhase 后台暂停/回前台恢复、音频中断/路由重连、隐藏手势进设置、清除全部密钥、清空会话）、`SetupFlowView`/`SettingsHomeView`/各设置子页与 `RuntimeExitGestureView`；`RootView` 改由 AppModel 驱动，DEBUG 仅保留 `-showDemoStage`/`-showKnowledgeBase`/`-showDisplaySettings` 启动参数，Release 无 Mock；全仓 **461** 个测试方法、108 个 Swift 文件；9 个静态校验脚本通过（M5 40 / V2 23 / M4 33 / M3 34 / M2 34 / display 28 / rework 57 / M1 22 / M0 50）。**未执行真实网络测试连接**；真实 Keychain（Security 后端）读写、真机/模拟器麦克风 2 秒测试、四指长按隐藏手势、idle timer、设置向导/设置页/预览人工视觉验收均待验证；**Codemagic 新构建结果待验证**；真实 V2/DeepSeek 测试保持 gated，等用户告知讯飞免费包已开通后再通过安全环境变量执行 live smoke。

## 规格已确认决策（v1.2 README §9）

| 编号 | 已确认决定 |
|---|---|
| R3 | 新增 `samples/prepared-content.half-covered.sample.json` 用于稳定验证 `mixed` 来源模式；不改产品规则，也不改主 sample 的 `bio-q12` |
| R4 | P0 锁定全屏：`UIRequiresFullScreen = YES`，不支持 Split View；横屏与竖屏都要适配 |
| R5 | 切后台时取消未开始任务和当前 streaming 回答；保留已显示正文并标 `.cancelled`，UI 显示小号 `（已暂停）`；回前台不补发/不重放旧任务 |
| R8 | 不自动清空 Keychain；首次设置向导发现残留旧密钥时显式让用户选择「使用旧凭证」或「清除重填」；设置页始终有「清除全部密钥」 |
| 补充（2026-12-28） | 用户提供外部文档变更：DeepSeek 默认模型改为 `deepseek-flash`（可选 `deepseek-v4-pro`，Base URL 仍为 `https://api.deepseek.com`）；讯飞当前产品页为**同声传译 V2.0**，真实 adapter 前必须以控制台 V2.0 文档为准、禁止照抄 V1 占位。未修改 v1.2 规格原文，详见 `.comate/specs/jingyi-provider-defaults-update/` |
| 补充（2026-12-28，M3 thinking / M4 离线） | 用户指示：DeepSeek 官方当前默认开启 thinking（effort=high），对 `deepseek-flash` / `deepseek-v4-pro` 请求体顶层发送 `"thinking": {"type":"disabled"}`，其他 OpenAI 兼容模型不发送该字段（覆盖 v1.2 docs/03 请求体示例，冻结原文未改）。M4 离线实现按 docs/04、docs/05：索引同步重建、不持久化 embedding 缓存（不显示 `正在建立语义索引…`，仅 `索引完成` / `语义索引不可用，使用关键词检索`）；`KnowledgeHit.renderedText` 用于 1500/6000 字符预算；`NLEmbedding` 不可用时退回纯 BM25。详见 `.comate/specs/jingyi-m4-offline-retrieval/` |
| 补充（2026-12-28，讯飞 V2 独立适配器） | 用户提供讯飞同声传译 V2.0 官方文档摘要：新增独立 `JingYi/Engines/XunfeiV2/` 模块（不修改 V1 字段/测试）：endpoint `wss://office-api-ast-dx.iflyaisol.com/ast/communicate/si`、参数过滤/ASCII 排序/严格 URL 编码/HMAC-SHA1(`Insecure.SHA1`)/Base64/`signature`、`utc` 为 `yyyy-MM-dd'T'HH:mm:ss+0000`、40ms/1280B 二进制 PCM、5s 空闲 WebSocket 协议级 ping（`sendPing`，非业务 JSON）、`{"end":true}`、握手 `msg_type=action/started`+`extra_func.trans.code==0`、`res_type=asr/trans` 且忽略 `tts` 不读 `data.audio`、`seg_id`/`segId` → `seg-<id>`、`type "0"/0` final/`"1"/1` intermediate、`data.end==true && dst` 空忽略；先固定 `lang=en`/`target_lang=cn`/`codec=pcm`/`samplerate=16000`/`trans_type=normal`/`use_tts=false`，不传 `trans_strategy`；`audio_encode` 与 `codec` 冲突按用户要求先不传 `audio_encode`，真实测试结果待记录；签名原文/签名字段名/握手与 ASR/trans 字段名等摘要未给出的细节按 doc 假设集中实现，待官方示例或真实脱敏 fixture 核对；2026-12-28 复核修正：`utc` 补 `T`、删除 `{"ping":true}` 改为 WebSocket 协议级 ping，dummy 向量签名更新为 `XzpqXhhIaSjPRJz30xAxhPBHe5A=`（详见 `.comate/specs/jingyi-xunfei-v2-fixes/`）；真实测试若返回额外错误或无 trans 帧立即停止报告、不切换方案。详见 `.comate/specs/jingyi-xunfei-v2-adapter/` |

### 后续里程碑的硬要求

- **M1**：必须包含 `AnswerTagParser` 的来源校验/降级测试（非法 source、`prepared/mixed` 无合法来源 → `general`、`mode == nil` → `general`、重复 ID 去重等），并解析 v1.2 的 half-covered 夹具做 schema 测试（真实 `mixed` 端到端验收在 M4 + DeepSeek 密钥下进行）。
- **M2**：讯飞参数以控制台真实文档为准；无密钥只算 Mock/fixture 验证；**无声审计从 M2 就开始**（每轮 grep 禁止 `AVSpeechSynthesizer` / `AVAudioPlayer` / output 播放路径等）。
- **M5**：零点击自动运行的前提是已完成首次设置向导并获得麦克风授权；未完成时进入设置向导对应步骤；按 R8 处理残留 Keychain。
- 全阶段：iPhone + iPad 原生 App（同一 App target / 同一份 unsigned IPA）、零第三方依赖、不提交任何密钥/私人录音/真实 sid。

## 已知限制

- 普通 iOS App（iPhone / iPad）无法开机自启或从锁屏自动打开；使用期间保持前台并禁用自动锁屏（`isIdleTimerDisabled`，M5 `AppModel` 已实现）。
- 不申请后台音频；切后台暂停，回前台自动恢复；不做后台常驻。
- 不采集设备自身播放的系统音频；英文声音必须来自另一台设备/现场。
- 系统通知横幅与辅助触控无法被 App 完全隐藏；设置向导会引导开启专注模式/引导式访问。
- `UIRequiresFullScreen = YES` 在 iPad 上禁用 Split View（iPhone 系统忽略该键，按全屏 iPhone App 运行）。
- 当前 App 图标为 M0 占位图（暖纸白 + 墨绿字幕条），M6 可替换正式图标。
- `PrivacyInfo.xcprivacy` 已声明 UserDefaults reason `CA92.1`；当前 `DisplaySettingsStore`（key `display.fontScale`）使用 UserDefaults；`AppConfigStore` 写 `Application Support/JingYi/config.json`（不使用 UserDefaults）；Keychain 使用 Security 通用密码项，不需要额外隐私清单 reason。

## 里程碑

| 里程碑 | 内容 | 状态 |
|---|---|---|
| M0 | 文档踏勘、工程骨架、空测试、静态校验、README | 已完成真实编译与全量单测 |
| M1 | 领域模型 + 纯逻辑模块 + 全部单元测试（含 AnswerTagParser 来源校验/降级、half-covered 夹具解析、SSE、XunfeiAuth、XunfeiResultAssembler、KnowledgeImporter、PromptBuilder） | **已完成真实编译与全量单测**（Codemagic + Xcode 16.4 + iPad Pro 11-inch (M4) 模拟器，254/254 `TEST SUCCEEDED`，commit `0f8c40e`） |
| M2 | 麦克风采集 + 讯飞 adapter + Mock 引擎 + 临时字幕 UI；无声审计开始 | **离线阶段已完成真实编译与全量单测**：AudioCaptureService / MockTranslationEngine / 临时字幕舞台 / XunfeiWireModels V1 骨架（254/254 `TEST SUCCEEDED`）；**讯飞同声传译 V2.0 独立 adapter 已实现、静态校验通过（V2 23 项），Codemagic 新构建待验证；真实短英文测试/脱敏 fixture 待用户 Mac/凭证环境；真机音频与真实讯飞接口待验证** |
| M3 | 段落聚合接入 + 回答队列 + LLM 客户端 + 回答 UI | **离线阶段已完成真实编译与全量单测**（全仓 325 测试方法，M4 后 383；静态脚本 M3 34 / M2 34 / display 28 / rework 57 / M1 22 / M0 50；`b3681d8` 测试 target 编译失败 → `f161152` 编译通过、2 个测试失败 → `9fac131` 日志 `** TEST SUCCEEDED **`，粘贴片段未含 `Executed` 计数行）：AnswerJobQueue/AnswerPipeline、LLMClient（真实 SSE + thinking disabled 修正）+ MockLLMClient、AutoSessionCoordinator（聚合器接入）、LiveCaptionColumn/AIAnswerColumn 双栏 + 来源标签 + `（已暂停）`、Mock 演示链；**真实 DeepSeek 测试连接、真实讯飞、真机音频、人工视觉验收待验证** |
| M4 | 备课知识库导入/索引/混合检索 + 三种来源标签 + 测试检索 | **离线阶段已完成真实编译与全量单测**（全仓 383 测试方法，V2 后 412；8 个静态脚本 V2 23 / M4 33 / M3 34 / M2 34 / display 28 / rework 57 / M1 22 / M0 50；`56f3ea0` 日志 `** TEST SUCCEEDED **`，2026-12-28 01:51:47，粘贴片段未含 `Executed` 计数行）：KnowledgeStore（持久化/导入/快速添加/启停/删除/清空）、KnowledgeTokenizer、BM25Index、SemanticIndex（NLEmbedding 可用则用/不可用退回 BM25）、PreparedRetriever（RRF/top 8/1500+6000/promptID）、AnswerPipeline 检索与来源校验、KnowledgeBaseView/QuickAddQAView/KnowledgeRetrievalTestView、DEBUG `-showKnowledgeBase`；**真实 DeepSeek 接口/Key（含 thinking disabled 真实行为）、真实讯飞 V2.0、真机音频、知识库/设置页/双栏舞台人工视觉验收、NLEmbedding 实际召回待验证** |
| M5 | 设置向导、Keychain、自动运行、全屏、生命周期、重试、隐藏手势、DEBUG 演示模式 | **离线实现完成、静态校验通过（全仓 467 测试方法、108 Swift 文件；9 个静态脚本 M5 40 / V2 24 / M4 33 / M3 34 / M2 34 / display 28 / rework 57 / M1 22 / M0 50）；`Xunfei V2 Live Smoke` 已通过，全量 `ios-simulator-test` 新构建待验证**：KeychainStore/AppConfigStore/ConnectionTesting/AppModel/SetupFlowView/SettingsHomeView/RuntimeExitGestureView/RootView；真实 Keychain 后端、真实麦克风 2 秒测试连接、真实 V2/DeepSeek 测试连接、隐藏手势/全屏/idle timer、人工视觉验收待验证；M6 未开始 |
| M6 | 加固、图标、隐私清单复核、验证记录、真机验收 | 未开始 |

> 额外功能（非里程碑）：**字幕文字大小 / 显示设置**（见「当前状态」；M3 的 `AIAnswerColumn` 已复用 `DisplayStyle` 与 `DisplaySettingsStore.fontScale`，M4 接入真实检索后继续复用同一 scale 与来源标签逻辑）。
