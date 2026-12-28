# 静译 iPad · 全自动双语字幕

一个只在 iPad 上运行的原生 SwiftUI App（iPadOS 17+，`TARGETED_DEVICE_FAMILY = 2`）：英文声音来自另一台设备，iPad 只通过麦克风收音；讯飞同声传译流式输出英文原文 + 中文翻译；DeepSeek（OpenAI 兼容）结合本地备课知识库自动给出中文 / English 回答。**全程不出声、运行态零控件。**

完整产品/架构/接入/知识库/提示词/验收规格位于 [`JingYi-iPad-Framework-v1.2/JingYi-iPad-Framework/`](JingYi-iPad-Framework-v1.2/JingYi-iPad-Framework/README.md)（v1.2 为当前唯一有效版本；v1.1 已废弃，不再采用）。

## 当前状态（M0 / M1 / M2 离线阶段与字幕文字大小显示设置已完成真实编译与全量单测；M3 离线阶段已完成真实编译与全量单测，`9fac131` 的 Codemagic 新构建日志 `** TEST SUCCEEDED **`；M2 真机音频与真实讯飞接口待验证）

- **M0 已完成**：规格文档阅读（v1.2）与摘要、风险清单、M0→M6 计划；Xcode 工程骨架（`JingYi` App target + `JingYiTests` 测试 target）；占位源码；资源与隐私清单；静态校验脚本。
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
  - 共享样式 `DisplayStyle`：英文原文 30pt / 中文翻译 32pt / 中文回答 26pt / English answer 25pt；标签/状态基准 15pt 且 `max(15, 15 × scale)` 永不低于 15pt；暖纸白/墨绿与旧字幕透明度集中管理；M3 `AIAnswerColumn` 复用同一 scale；
  - 持久化 `DisplaySettingsStore`：`UserDefaults` key `display.fontScale`（默认 1.0，范围 0.80–1.60，步进 0.05）；旧配置缺字段/非数字默认 1.0，读取 clamp，写入先 clamp 再持久化；`@Observable` 修改立即影响舞台；
  - 设置页 `DisplaySettingsView`「显示设置」：百分比显示、Slider、快捷键位 紧凑 0.85 / 标准 1.0 / 大 1.25 / 特大 1.5、恢复标准字号、四类文字实时预览；**运行态舞台不出现任何字号控件**；DEBUG 可用启动参数 `-showDisplaySettings` 进入（M5 再接入设置首页/隐藏手势）；
  - `SubtitleStageView` 接入共享 scale：放大后自动换行不截断、字号变化时继续自动滚到底部；
  - 新增 14 个测试（全仓 268）；5 个静态校验脚本全部通过（28/34/57/22/50）。
  - 首次 Codemagic 构建（`8b0813f`，Xcode 16.4，iPad Pro 11-inch (M4) 模拟器）实际日志：App target 编译通过、0 错误；`JingYiTests` 编译失败于 `DisplaySettingsTests.swift:124/144/160/171` `error: missing argument label 'suiteName:' in call`（私有辅助函数 `cleanUp(_ defaults:suiteName:)` 定义带标签但 4 处调用未写标签），测试未运行（`TEST FAILED`）。已把辅助函数改为 `cleanUp(_ defaults: UserDefaults, _ suiteName: String)` 并在静态校验中加 1 项防回归断言（commit `fb41bfc`）。
  - 修复后 Codemagic 新构建（`fb41bfc`，2026-12-27 15:44:44，用户提供的日志片段）：**`** TEST SUCCEEDED **`**（构建与测试运行完成）。粘贴片段只含尾部结果行，未包含 `Executed … tests` 计数行，因此测试计数（静态发现 268）未在日志中直接看到。
- **M3 离线阶段已实现并通过 Codemagic 真实构建与全量单测（不接真实 DeepSeek Key / 真实讯飞，不做 M4 检索、M5 设置/Keychain、真机验收）**：
  - `AnswerJobQueue` / `AnswerPipeline`：单 worker（`workerTask` + `workerGeneration`）；`question` 优先于 `statement`、同类 FIFO、不抢占当前 streaming；pending `statement` 最多 2 个（超出丢弃最旧并标 `.cancelled`，空正文不显示），`question` 永不丢；`AnswerPromptBuilder` → `LLMClient.stream` → 逐 delta `AnswerTagParser` → 写回同一 `AIAnswer` → `finish(validSourceIDs:titles:)`；可重试错误（429/5xx/网络）重试一次并复用同一 `AIAnswer.id`、重试前清空正文；401/403/402/404/配置错误不重试、进入暂停态并清空未开始陈述、后续问题快速失败提示；空回答 → `.failed("AI 返回了空回答")`；`cancelAllForSuspend()` 取消未开始与当前 streaming、保留已显示正文并标 `.cancelled`、回前台不重放；
  - `LLMClient`（OpenAI 兼容真实 SSE）：`LLMConfiguration`（默认 `https://api.deepseek.com` / `deepseek-flash`（可选 `deepseek-v4-pro`，按 DeepSeek 2026-12-27 官方文档）/ temperature 0.2 / max_tokens 800 / 仅 https，`redactedDescription` 不含 apiKey）、`LLMRequestBuilder`（POST `/chat/completions`、Bearer/Content-Type/Accept、请求超时 60s、资源超时 600s）、`OpenAICompatibleLLMClient`（`URLSession.bytes(for:)` 逐字节按 CR/LF/CRLF 切行并**保留空行**喂 `SSEDecoder`（不依赖会吞空行的 `AsyncLineSequence`）；`[DONE]`/无 `[DONE]` EOF/非流式 JSON 回退/SSE 错误帧；非 2xx 读取 ≤64KB 错误体后只映射简短中文提示，不暴露服务端原文/密钥）；
  - `MockLLMClient`（整文件 `#if DEBUG`）：按 prompt TASK + 目标英文（`targetEnglish(in:)`，只看 `ENGLISH TRANSCRIPT:` 下一行，避免候选资料关键词误触发）+ 候选回放 prepared / mixed / general 三种标签输出，分块（默认 5 字符）流式，记录请求供测试断言；
  - `AutoSessionCoordinator`（`@MainActor @Observable`，取代 `SubtitleStageModel`）：接入 `ParagraphAggregator`（问句立即、陈述 2.2s 聚合、25s/900 字符强制成段）；字幕事件处理（upsert、final 不可变、`ingest`、`onProposal` → `pipeline.enqueue`）全部同步、不 `await` AI；`suspendForBackground()`（聚合器 `suspend` + pipeline 取消 + `engine.finish()`）与 `resumeIfNeeded()`（自动重连、不重放）；
  - UI：`LiveCaptionColumn`（最近 3 条字幕、英文在上中文在下、旧句 0.6 透明度、自动换行不截断、自动滚底）；`AIAnswerColumn`（最近 3 条可见回答、来源标签 `备课资料` / `备课资料 + AI 补充` / `AI 综合回答`、prepared/mixed 可附 ` · 标题`、`（已暂停）`、失败错误行、无协议标签、`DisplayStyle` × `fontScale` 的 26/25/15pt 字号、自动换行/滚底）；`SubtitleStageView` 改为横屏左右 60/40、竖屏上下 55/45 双栏，仍无任何按钮/输入/导航/状态栏/工具栏；`RootView` DEBUG 演示改为 `AutoSessionCoordinator(engine: MockTranslationEngine, llmClient: MockLLMClient, isDemo: true)`，保留 `-showDisplaySettings` 与 Release 占位；
  - 测试：新增 64 个测试（`AnswerJobQueue` 7、`LLMClient` 15、`AnswerPipeline` 15、`MockLLMClient` 5、`AnswerPresentation` 6、`AutoSessionCoordinator` 16，其中 7 个为原 `SubtitleStageModelTests` 同名移植并删除旧文件）；全仓 **325** 个测试方法；6 个静态校验脚本全部通过（M3 33 / M2 34 / display 28 / rework 57 / M1 22 / M0 50）。
  - 首次 Codemagic 构建（`b3681d8`，含 M3 `78b27e6`，Xcode 16.4，iPad Pro 11-inch (M4) 模拟器）实际日志：App target 编译通过；`JingYiTests` 仅 `MockLLMClientTests.swift:150/171` 报 `error: call can throw, but the error is not handled`（`for await` 遍历 `AsyncThrowingStream` 未写 `try await`，测试函数未标 `throws`），测试未运行（`TEST FAILED`，`Run unit tests` 退出码 65）。已改为 `async throws` + `for try await`（commit `f161152`），并在 M3 静态校验增加 1 项防回归断言（M3 33 项）。
  - 第二次 Codemagic 构建（`f161152`，Xcode 16.4，iPad Pro 11-inch (M4) 模拟器）实际日志：**构建通过、测试实际运行**，325 个测试中 2 个失败（`** TEST FAILED **`，退出码 65）：① `LLMClientTests.testStreamingSSEWithStubProtocol`——`AsyncLineSequence` 未保留 SSE 事件间的空行，多事件 SSE 被合并为一段导致 `[DONE]` 前无 delta；② `MockLLMClientTests.testScriptedAnswerCoversPreparedMixedAndGeneral`——`scriptedAnswer` 在整段 user prompt 里找关键词，候选资料中的 mitosis 使 ATP 问句被误判为 prepared。已修复：`OpenAICompatibleLLMClient` 改为逐字节按 CR/LF/CRLF 切行并保留空行喂 `SSEDecoder`（不再使用 `AsyncLineSequence`）；`MockLLMClient` 关键词只匹配目标英文（`targetEnglish(in:)`）；EOF 测试改为两事件 SSE 固件；M3 静态校验同步断言（M3 33 项）。
  - 第三次 Codemagic 构建（`9fac131`，Xcode 16.4，iPad Pro 11-inch (M4) 模拟器，用户提供的日志片段，2026-12-28 01:12:59）：构建与测试运行完成，日志 **`** TEST SUCCEEDED **`**（`Testing started completed`，耗时 55.008 秒）。粘贴片段只含尾部结果行，未包含 `Executed … tests` 计数行，因此测试计数（静态发现 325 个测试方法）未在日志中直接看到。**M3 离线阶段已完成真实编译与全量单测**；真实 DeepSeek 流式接口与测试连接、真实讯飞 V2.0、真机音频、模拟器人工视觉验收保持「待验证」。
- **仍待验证（保持）**：真机/模拟器实际音频采集（麦克风权限、`AVAudioConverter` 重采样、中断/路由/后台挂起恢复）；真实讯飞同声传译 **V2.0** 接口（真实 adapter 前必须以控制台 V2.0 文档确认 endpoint/鉴权/serviceId/参数/响应字段/`sentenceKey` 映射/脱敏 fixture，**禁止照抄 V1 占位**）；真实 DeepSeek（或兼容服务）流式请求、测试连接与 401/402/429 真实行为；双栏舞台与设置页的模拟器人工视觉验收（自动换行/滚底/`（已暂停）`/演示模式）；GitHub Actions 为外部 runner 容量问题，最终验收以 Codemagic 实际结果为准。
- **未开始**：M2 真实讯飞 adapter/连接与真实验证；M4 备课检索与备课优先；M5 设置向导/Keychain/生命周期接入；M6 加固与真机验收。

### 验证状态矩阵

| 项目 | 状态 | 说明 |
|---|---|---|
| 读完全部文档 / 摘要 / 风险 / 计划 | 已验证（文档审阅） | 见 `.comate/specs/jingyi-m0-skeleton/doc.md` |
| 工程文件 / plist / XML / JSON / PNG / pbxproj 引用静态一致性 | 已验证（Windows 上运行 M0 `verify_static.py`，50 项全部通过） | 见 `.comate/specs/jingyi-m0-skeleton/summary.md` |
| M1 纯逻辑静态校验（文件/结构扫描/fixture 哈希/prompt 逐字一致/无第三方依赖/无声审计/测试方法存在性） | 已验证（Windows 上运行 M1 `verify_static.py`，22 项全部通过；返工脚本 57 项全部通过；全仓 325 个测试方法） | 见 `.comate/specs/jingyi-m1-pure-logic/`、`.comate/specs/jingyi-m1-rework/` |
| M1 返工遗留修复（KnowledgeID 无歧义 ID / 截断候选实质正文 / 句序 flush） | 已完成真实编译与全量单测（含 SSEDecoder CRLF / assembler `ls` 语义修复，commit `0f8c40e`） | Codemagic + Xcode 16.4 + iPad Pro 11-inch (M4) 模拟器，254/254 `TEST SUCCEEDED` |
| M2 离线静态校验（AudioChunk/PCM16Chunker/AudioCaptureService 采集-only/Mock `#if DEBUG`/协调器无控件+演示模式/Wire 骨架配置集中+tts 忽略） | 已验证（Windows 上运行 M2 `verify_static.py`，34 项全部通过；全仓 325 个测试方法） | 见 `.comate/specs/jingyi-m2-offline-stage/`；**M2 离线真实编译与全量单测已通过**（见下行） |
| 字幕文字大小 / 显示设置静态校验（`DisplayStyle` 共享样式、`display.fontScale` 持久化、设置页控件与实时预览、舞台/回答列无字号控件/自动换行/滚底、DEBUG 入口） | 已验证（Windows 上运行 `jingyi-display-font-scale/verify_static.py`，28 项全部通过；全仓 325 个测试方法） | 见 `.comate/specs/jingyi-display-font-scale/`；**非编译/运行结果** |
| M3 离线静态校验（`AnswerJobQueue`/`AnswerPipeline` 单 worker+重试+取消、`LLMClient` 真实 SSE 与错误映射、`MockLLMClient` `#if DEBUG`、`AutoSessionCoordinator` 同步字幕路径+聚合器接入、`LiveCaptionColumn`/`AIAnswerColumn` 双栏+共享字号、`RootView` Mock 演示链） | 已验证（Windows 上运行 `jingyi-m3-offline-pipeline/verify_static.py`，33 项全部通过；全仓 325 个测试方法） | 见 `.comate/specs/jingyi-m3-offline-pipeline/`；**非编译/运行结果** |
| M0/M1/M2/M3 源码审计（允许 AVFoundation 仅用于采集；`URLSession` 仅 `LLMClient.swift`；禁止播放/TTS/输出节点/录音文件、Speech、WebSocket、真实讯飞引擎、密钥） | 已验证（静态字符串检查） | 每轮继续执行 |
| 真实构建与全量单测（Codemagic macOS + Xcode 16.4 + iPad Pro 11-inch (M4) 模拟器） | **`0f8c40e` 通过：254/254，日志 `TEST SUCCEEDED`；显示设置 `fb41bfc` 新构建日志 `** TEST SUCCEEDED **`**（粘贴片段未含 `Executed` 计数行）；`b3681d8`（含 M3）首次构建测试 target 编译失败（`MockLLMClientTests.swift` 2 处 `for await`）；`f161152` 第二次构建编译通过、测试运行、2 个失败（多事件 SSE 空行丢失 / Mock 关键词误判），已修复；**`9fac131` 第三次构建日志 `** TEST SUCCEEDED **`**（2026-12-28 01:12:59，粘贴片段未含 `Executed` 计数行，静态发现 325 个测试方法） | M0、M1、M2 离线阶段、显示设置与 M3 离线阶段均已完成真实编译与测试；M2 真机音频与真实讯飞/DeepSeek 接口仍待验证 |
| Xcode 16+ 打开工程 / `xcodebuild build` | 已在 Codemagic（Xcode 16.4）实际通过（0f8c40e、fb41bfc、9fac131）；M3 改动（`f161152`、`9fac131`）App target 与测试 target 均已编译通过 | 本机 Mac 打开工程仍未直接验证 |
| `JingYiTests` 全部单元测试（M0 3 + M1 218 + M2 离线 31 + 修复轮 2 + 显示设置 14 + M3 离线 57 = 325） | **0f8c40e 时 254/254 已通过；显示设置 14 个测试在 `fb41bfc` 新构建中随 `TEST SUCCEEDED` 通过；M3 新增 64、移除旧舞台 7，全仓 325 个测试方法，`9fac131` 新构建日志 `** TEST SUCCEEDED **`（粘贴片段未含 `Executed` 计数行）** | 2026-12-28 Codemagic 实际运行 |
| 讯飞同声传译 英文→中文真实接口 / 真实脱敏 fixture（当前产品页为 **V2.0**） | **待验证（需 Mac + 凭证 + 控制台 V2.0 文档）** | M1 仅 V1 签名/URL/assembler 合成测试；M2 仅 `XunfeiWireModels` V1 占位骨架与合成 fixture（注释已标注禁止直接用于真实 adapter）；未接真实接口，真实 adapter 前必须按 V2.0 文档重写 |
| 真机音频采集（麦克风权限、AVAudioConverter 16k PCM16、中断/路由/切后台） | **待验证（需真机运行）** | 已随 App target 在 Codemagic Xcode 16.4 编译通过、单元测试通过；未在真机/模拟器实际运行音频采集 |
| 临时字幕舞台与双栏回答列（Mock 演示布局/自动滚动/演示模式标识/来源标签/`（已暂停）`/字号缩放） | **待验证（需人工视觉验收）** | `MockTranslationEngine`/`MockLLMClient`/`AutoSessionCoordinator` 单元测试与静态校验通过；未在模拟器做人工视觉验收 |
| DeepSeek 流式 Chat Completions（真实接口 / 测试连接；默认模型 `deepseek-flash`，可选 `deepseek-v4-pro`，Base URL `https://api.deepseek.com`） | **待验证（需 Mac + API Key）** | M3 已实现 `OpenAICompatibleLLMClient`（真实 SSE 解析，URLProtocol 桩测试）并按 2026-12-27 官方文档更新默认模型；未接真实 Key 与真实接口；M4 接入备课检索后做真实端到端 |
| 真机验收（docs/06 §3.1–3.6） | **待验证（需 iPad 真机 + 真实密钥）** | M6 逐项记录 |

## 环境要求

- macOS + **Xcode 16 或更新**（`project.pbxproj` 使用 `objectVersion = 77` 与同步文件夹分组）
- **iPadOS 17.0+** 的 iPad 模拟器或真机
- 零第三方依赖：仅 Apple 系统框架（SwiftUI、Foundation、AVFoundation、CryptoKit、NaturalLanguage、Security、Observation 等）
- Swift 5 语言模式（`SWIFT_VERSION = 5.0`）
- 真机安装需要自己的 Apple Developer Team（在 Xcode 的 Signing & Capabilities 选择）；模拟器无需签名

## 项目文件树（M0 + M1 + M2 离线 + 显示设置 + M3 离线）

```text
面试软件/
├─ JingYi.xcodeproj/                          # objectVersion 77；App + Tests；同步文件夹分组
├─ JingYi/
│  ├─ App/                                    # JingYiApp.swift；RootView.swift（DEBUG 演示舞台 / -showDisplaySettings 设置页 / Release 占位）
│  ├─ Audio/
│  │  ├─ AudioChunk.swift                     # AudioChunk + PCM16Chunker（40ms/1280 字节）
│  │  ├─ MicrophonePermission.swift           # AVAudioApplication 权限包装
│  │  └─ AudioCaptureService.swift            # 只输入采集 + AVAudioConverter 16k PCM16 + 中断/路由/挂起
│  ├─ Domain/
│  │  ├─ CaptionSegment.swift                 # CaptionSnapshot / CaptionSegment
│  │  ├─ AIAnswer.swift                       # AnswerKind / AnswerSourceMode / AnswerStatus / AIAnswer
│  │  ├─ AnswerProposal.swift
│  │  ├─ AnswerPresentation.swift             # 来源标签/`（已暂停）`/错误行/可见性纯函数
│  │  ├─ PreparedDocument.swift
│  │  └─ KnowledgeChunk.swift                 # KnowledgeChunk / KnowledgeHit
│  ├─ Session/
│  │  ├─ AutoAnswerPolicy.swift               # 2.2s / 25s / 900 / context 4
│  │  ├─ SessionScheduling.swift              # @MainActor 协议 + TaskSessionScheduler
│  │  ├─ QuestionDetector.swift
│  │  ├─ ParagraphAggregator.swift            # 问句立即 / 陈述聚合 / 25s / 900 字符强制
│  │  └─ AutoSessionCoordinator.swift         # M3 运行态协调器：字幕 upsert + 聚合器 + pipeline + 后台取消/恢复
│  ├─ AI/
│  │  ├─ AnswerTagParser.swift                # 逐字符解析 + finish 来源校验/降级
│  │  ├─ SSEDecoder.swift                     # 增量 SSE + 非流式 JSON 回退 + AsyncThrowingStream
│  │  ├─ LLMURLNormalizer.swift               # baseURL → /chat/completions
│  │  ├─ AnswerPromptBuilder.swift            # docs/05 system prompt 逐字 + user 模板 + 截断预算
│  │  ├─ LLMClient.swift                      # LLMConfiguration（默认模型 deepseek-flash，可选 deepseek-v4-pro）/LLMClientError/LLMRequestBuilder/OpenAICompatibleLLMClient
│  │  ├─ MockLLMClient.swift                  # #if DEBUG Mock（prepared/mixed/general 预置输出 + 分块流式）
│  │  ├─ AnswerJobQueue.swift                 # AnswerJob + question 优先/statement 最多 2/FIFO
│  │  └─ AnswerPipeline.swift                 # 单 worker/重试一次/取消保留正文/暂停态/可见回答
│  ├─ Engines/
│  │  ├─ SpeechTranslationEngine.swift        # 归一化引擎协议与事件
│  │  ├─ MockTranslationEngine.swift          # #if DEBUG Mock（问句 + 两陈述 + 重连）
│  │  └─ Xunfei/
│  │     ├─ XunfeiAuth.swift                  # RFC1123 + HMAC-SHA256 + signedURL（+ → %2B）；V1 占位，V2.0 待控制台文档复核
│  │     ├─ XunfeiWireModels.swift            # V1 占位请求配置/帧、响应解码、tts 忽略（当前产品页 V2.0，禁止照抄 V1）
│  │     └─ XunfeiResultAssembler.swift       # sentenceKey 状态机 + draining + 对齐窗口
│  ├─ Knowledge/
│  │  ├─ KnowledgeID.swift                    # 命名空间 + 组件转义全局 ID
│  │  ├─ KnowledgePackV1.swift                # JSON schema 校验 + note 分块 + 中文错误
│  │  ├─ KnowledgeChunker.swift               # Markdown/TXT 分节分块 + overlap 预算
│  │  └─ KnowledgeImporter.swift              # importJSON / importMarkdown / importFile
│  ├─ UI/
│  │  ├─ Display/
│  │  │  ├─ DisplayStyle.swift                # 共享字号角色/基准 30·32·26·25/标签≥15/配色/快捷档位
│  │  │  └─ DisplaySettingsStore.swift        # display.fontScale 持久化（UserDefaults）+ @Observable
│  │  ├─ Settings/
│  │  │  └─ DisplaySettingsView.swift         # 设置页「显示设置」：Slider/档位/百分比/恢复标准/四类预览
│  │  └─ Runtime/
│  │     ├─ LiveCaptionColumn.swift           # 字幕列（最近 3 条、共享 scale、自动换行/滚底、无控件）
│  │     ├─ AIAnswerColumn.swift              # 回答列（来源标签/`（已暂停）`/错误行、共享 scale、自动换行/滚底）
│  │     └─ SubtitleStageView.swift           # 双栏舞台（横屏 60/40、竖屏 55/45、演示模式、隐藏系统 UI）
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
│  ├─ MockTranslationEngineTests.swift
│  ├─ XunfeiWireModelsTests.swift
│  ├─ DisplaySettingsTests.swift              # 字号 clamp/持久化 round-trip/旧配置默认/基准×scale（14）
│  ├─ AnswerJobQueueTests.swift               # 队列顺序/statement 裁剪/question 永不丢（7）
│  ├─ LLMClientTests.swift                    # 请求构造/错误映射/URLProtocol 桩真实客户端（15）
│  ├─ AnswerPipelineTests.swift               # 单 worker/重试/暂停/取消保留正文/来源标题（15）
│  ├─ MockLLMClientTests.swift                # #if DEBUG；三种标签/分块/parser 联调（5）
│  ├─ AnswerPresentationTests.swift           # 标签/暂停/错误/可见性/回答列字号（6）
│  ├─ AutoSessionCoordinatorTests.swift       # 舞台测试移植（7）+ 聚合器/演示链（9）
│  ├─ Helpers/ManualSessionScheduler.swift    # 可控时钟（测试不真实 sleep）
│  ├─ Helpers/LLMTestDoubles.swift            # FakeLLMClient / AsyncGate / waitUntilCondition
│  ├─ Helpers/TestFixtures.swift              # bundle → #filePath 回退
│  └─ Fixtures/
│     ├─ XunfeiSyntheticFixtures.swift        # SYNTHETIC；非真实讯飞响应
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
│  └─ jingyi-provider-defaults-update/        # 服务商默认配置更新（deepseek-flash / 讯飞 V2.0 备注）doc / tasks / summary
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
| 设备族 | `TARGETED_DEVICE_FAMILY = 2`（仅 iPad）；`SUPPORTS_MACCATALYST = NO`；无 iPhone / Catalyst / visionOS |
| Deployment Target | iPadOS 17.0 |
| Swift | Swift 5 语言模式（`SWIFT_VERSION = 5.0`） |
| 方向 | Portrait / LandscapeLeft / LandscapeRight |
| 全屏 | `UIRequiresFullScreen = YES`（P0 锁定全屏，不支持 Split View；v1.2 R4 已确认；横屏/竖屏都适配） |
| 后台 | 不声明 `UIBackgroundModes`（不做后台常驻/后台音频） |
| 麦克风 | `NSMicrophoneUsageDescription`：「静译需要使用麦克风，将英文讲话实时转为屏幕字幕。不会保存录音，也不会播放声音。」 |
| Speech 框架 | 不使用，不声明 `NSSpeechRecognitionUsageDescription` |
| 第三方依赖 | 无 |

## Mac 上验证（M0 + M1 + M2 离线 + 显示设置 + M3 离线，待用户/CI 执行）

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

# 3. 运行单元测试（先选一个可用的 iPad 模拟器）
xcrun simctl list devices available | grep -i ipad
xcodebuild -project JingYi.xcodeproj -scheme JingYi \
  -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M4)' test
# 若模拟器名称/系统版本不同，用 -showdestinations 的输出替换 name=...，也可写：
# -destination 'platform=iOS Simulator,name=<iPad 模拟器名称>,OS=<版本>'
```

预期结果（**已于 2026-12-27 在 Codemagic + Xcode 16.4 + iPad Pro 11-inch (M4) 模拟器实测**）：

- 第 1 步列出 targets：`JingYi`、`JingYiTests` 和 scheme `JingYi`；
- 第 2 步 `BUILD SUCCEEDED`（Codemagic Xcode 16.4 实测通过）；
- 第 3 步 `TEST SUCCEEDED`：commit `0f8c40e` 实测全部 254 个测试通过（M0 3 + M1 218 + M2 离线 31 + 修复轮 2）；显示设置功能新增 14 个测试后全仓 268 个，`8b0813f` 首次构建在测试 target 编译失败（`DisplaySettingsTests.swift` 4 处缺少参数标签），`fb41bfc` 修复后 Codemagic 新构建日志 `** TEST SUCCEEDED **`（粘贴片段未含 `Executed` 计数行）；M3 离线阶段新增 64 个测试、移除旧 `SubtitleStageModelTests` 7 个，全仓 325 个测试方法，`b3681d8`（含 M3）首次构建测试 target 编译失败（`MockLLMClientTests.swift` 2 处 `for await`），`f161152` 第二次构建编译通过、测试运行、2 个失败（多事件 SSE 空行丢失 / Mock 关键词误判）均已修复，`9fac131` 第三次构建日志 `** TEST SUCCEEDED **`（2026-12-28 01:12:59，粘贴片段未含 `Executed` 计数行）；
- 在 Xcode 中运行 App（iPad 模拟器，Debug）：默认显示双栏字幕舞台（暖纸白/墨绿，横屏左右 60/40、竖屏上下 55/45，左上角「演示模式」）：Mock 引擎依次产出问句 + 两条陈述；问句 final 立即在右栏流式显示「AI 综合回答」卡片（中文 + English answer），最后一条陈述 final 后约 2.2s 右栏出现第二条回答；全屏无按钮/输入/导航；在 Scheme → Run → Arguments 添加 `-showDisplaySettings`（或 `xcrun simctl launch booted com.jingyi.ipad -showDisplaySettings`）可直接打开设置页「显示设置」，调整 0.80–1.60 字号并查看四类文字实时预览（同时影响字幕列与回答列）；Release 构建仍显示占位「静译」画面（Mock 仅在 DEBUG 编译）。双栏布局/回答列/设置页的视觉效果、音频采集与真实引擎均未做人工验收。

也可以直接 `open JingYi.xcodeproj`，选择任一 iPad 模拟器后 Cmd+R / Cmd+U。

### 在任意系统（含 Windows）运行静态校验

```bash
python .comate/specs/jingyi-m0-skeleton/verify_static.py       # M0 工程骨架：50 项
python .comate/specs/jingyi-m1-pure-logic/verify_static.py     # M1 纯逻辑：22 项（无声审计已适配 M2 采集与 M3 LLMClient）
python .comate/specs/jingyi-m1-rework/verify_static.py         # M1 返工与遗留修复：57 项（含 sentenceKey/KnowledgeID/编码向量/截断预算等）
python .comate/specs/jingyi-m2-offline-stage/verify_static.py  # M2 离线阶段：34 项（采集-only/Mock DEBUG/协调器无控件舞台/Wire 骨架）
python .comate/specs/jingyi-display-font-scale/verify_static.py # 显示设置/字号：28 项（共享样式/持久化/设置页/舞台无控件/字号下限）
python .comate/specs/jingyi-m3-offline-pipeline/verify_static.py # M3 离线阶段：33 项（队列/管线/LLMClient/Mock/协调器/双栏回答列/演示链）
```

M1 校验包含：必需文件、v1.2 fixture 字节哈希一致性、Swift 注释/字符串/括号结构扫描、仅允许系统框架 import、无声审计（仅允许 AVFoundation 采集符号与 M3 `LLMClient.swift` 的 `URLSession`，禁止播放/TTS/输出节点/录音文件/Speech/WebSocket/密钥）、无密钥样式字面量、`AnswerPromptBuilder.systemPrompt` 与 docs/05 §2 **逐字比对**、user 模板/指令比对、关键测试方法存在性。M2 校验额外包含：PCM16Chunker/16k 常量、`.playAndRecord` 且无默认扬声器选项、`installTap`+`AVAudioConverter`、中断/路由/挂起恢复、`MockTranslationEngine` 严格 `#if DEBUG`、协调器无交互控件与「演示模式」、`RootView` 仅 DEBUG 显示 Mock 演示、Wire 配置集中且标「待验证」、`tts_results` 不在响应 CodingKeys 中。显示设置校验额外包含：`0.80–1.60`/步进 `0.05`/默认 `1.0`/标签 `≥15pt`、四档快捷档位、`display.fontScale` 读取缺省/非有限/越界 clamp、设置页 Slider/百分比/恢复标准/四类预览、舞台/回答列无任何字号控件且无硬编码 `size: 30/32/26/25`、字号变化自动滚底、DEBUG `-showDisplaySettings` 入口。M3 校验额外包含：`AnswerJobQueue`（question 优先/statement 最多 2/FIFO）、`AnswerPipeline`（单 worker/重试一次同 id 清空正文/401 暂停/取消保留正文/不触碰 captions）、`LLMClient`（配置/请求构造/错误映射/SSE 解码/错误体上限）、`MockLLMClient` 严格 `#if DEBUG` 且覆盖三种标签、`AutoSessionCoordinator`（字幕路径同步无 await/聚合器接入/后台取消恢复）、`LiveCaptionColumn`/`AIAnswerColumn` 共享字号与无控件、`RootView` Mock 演示链、`URLProtocol` 桩测试。**静态校验不等同于 Xcode 编译或 XCTest 运行。**

### 安装到 iPad 真机（M5 完成设置向导后才有实际功能）

1. 用 Xcode 打开 `JingYi.xcodeproj`；
2. 选择 `JingYi` target → Signing & Capabilities → 选择自己的 Team（必要时改 Bundle ID）；
3. 连接 iPad，选择设备运行；
4. 首次启动进入设置向导（M5 实现）：填写讯飞 AppID/APIKey/APISecret 与 DeepSeek Base URL/Model/API Key，导入备课资料，授权麦克风，开启专注模式/引导式访问，点击「开始全自动字幕」。

**密钥安全**：本仓库不包含任何 APIKey、APISecret、私人录音或真实 sid。凭证只由用户在设置页输入并存入 Keychain（M5 实现）。

## 已确认的产品硬规则（实现时不得改动）

- 字幕管线永不等待 LLM；问句立即高优先级、陈述 2.2s 停顿聚合（最长 25s / 900 字符强制成段）、单 worker、不抢占当前回答；
- 混合检索（BM25 + `NLEmbedding` 英文句向量 + RRF）→ 大模型判断来源 → 客户端来源校验/降级；
- 输出标签 `<use>…</use><sources>…</sources><zh>…</zh><en>…</en>` 与逐字符解析器；
- 运行态无控件、无声音、无聊天输入；App 不播放 TTS、提示音或任何音频；
- Mock 仅在 DEBUG / 单元测试使用，且演示模式须有明显「演示模式」标识。

## 待验证 / 待确认清单

### 外部协议（待验证）

1. **讯飞同声传译 V2.0（当前产品页）**：用户 2026-12-27 告知讯飞产品页为**同声传译 V2.0**。真实 adapter 实现前必须以控制台 V2.0 文档确认：endpoint、鉴权头/签名方式、`serviceId`、英文→中文方向参数（`ist.*` / `streamtrans.*` / `tts` 是否必传）、响应 JSON 细节（`pgs`/`rg`、`src`/`dst`/`is_final`、`ls`、`sub_end`）、最大连接时长与 `sentenceKey` 映射。**M1/M2 的 `XunfeiAuth` 与 `XunfeiWireModels` 只是 V1 占位与合成向量，禁止照抄进真实连接**；以用户控制台当天真实 V2.0 文档与真实响应为准，无密钥时只算 Mock/fixture 验证，不能声称已接通。
2. **讯飞 final 对齐与 `sentenceKey`**：识别 final 与翻译 final 到达时间差；M1 的 `XunfeiResultAssembler` 仅用**合成 fixture**（`JingYiTests/Fixtures/XunfeiSyntheticFixtures.swift`，明确标注 SYNTHETIC，句 key 为 s1/s2）验证按句身份合并、apd/rpl/rg、快照/增量、对齐窗口、迟到旧译文丢弃与非法 rpl 忽略；M2 wire decoder 如何从真实响应生成 `sentenceKey`、真实脱敏 fixture 均待拿到凭证后补充/复核。
3. **真实编译与全量单测已完成**：Codemagic macOS + Xcode 16.4 + iPad Pro 11-inch (M4) 模拟器，commit `0f8c40e`，254 个测试全部通过，日志 `TEST SUCCEEDED`。此前失败根因均已修复（`SSEDecoder` 按 `Character` 遍历把 `\r\n` 当单一字素簇导致 CRLF 失效；`testSingleDeltaAndDone` 多行字符串缺终止空行；`XunfeiResultAssembler` 收到 `ls` 立刻 `finish()` 丢弃同帧稍后的同句译文 final）。本机 Mac 直接打开工程/运行未单独验证。
4. **若控制台无「同声传译」仅有实时转写 + 翻译**：属接入变更，需停下与需求方确认，不私自改成 DeepSeek 翻译 partial。
5. **统一 context 规则**：按用户 2026-12-27 返工指令，总 context 最多 4 条且包含 pending（覆盖 v1.2 docs/02 §5.4 与 docs/05 §3.4 的「4 条更早 final + pending」旧表述）；未修改规格原文，详见 `.comate/specs/jingyi-m1-rework/doc.md`。
6. **M2 离线已完成真实编译与全量单测；真机/真实接口待验证**：`AudioCaptureService`/`MicrophonePermission` 已随 App target 在 Codemagic Xcode 16.4 编译通过、单元测试通过，但未经真机运行（`AVAudioApplication` 权限、`.playAndRecord` 路由、inputFormat、`AVAudioConverter` 重采样、tap 拷贝、中断/路由/mediaServicesReset、后台挂起恢复均待验证）；`MockTranslationEngine` 与临时舞台单元测试已通过，但未在模拟器做人工视觉验收；`XunfeiWireModels` 的请求参数（`en_us`/`mandarin`/`ist_ed_open`/`from=en,to=cn`/`tts` 是否必传）与响应 JSON 结构、`sentenceKey` 的 `sn`/`seq` 假设全部**待真实控制台文档 + 真实脱敏 fixture 验证**，本轮未接真实讯飞接口。
7. **字幕文字大小（显示设置）已通过真实构建与全量单测，人工视觉验收待做**：`DisplayStyle`/`DisplaySettingsStore`/`DisplaySettingsView` 与舞台接入已完成，14 个新测试（当时全仓 268）与 5 个静态校验脚本通过（28/34/57/22/50）。`8b0813f` 首次 Codemagic 构建（Xcode 16.4，iPad Pro 11-inch (M4) 模拟器）中 App target 编译通过（0 错误 0 警告），`JingYiTests` 因 `DisplaySettingsTests.swift` 4 处 `cleanUp(defaults, suiteName)` 缺少参数标签编译失败（`TEST FAILED`，测试未运行）；修复为无标签第二参数并加静态防回归断言后（commit `fb41bfc`），新构建日志 `** TEST SUCCEEDED **`（粘贴片段未含 `Executed` 计数行，当时静态发现 268 个测试方法）。设置页与舞台在 0.80–1.60 下的实际视觉/自动换行/滚底仍未做人工验收；当前 DEBUG 通过启动参数 `-showDisplaySettings` 进入设置页，M5 再接入设置首页与隐藏手势。M3 起 `AIAnswerColumn` 已复用同一 `DisplayStyle` 与 `DisplaySettingsStore.fontScale`。
8. **M3 离线阶段已实现并通过真实构建与全量单测**：`AnswerJobQueue`/`AnswerPipeline`（单 worker、question 优先、statement 最多 2、不抢占、重试一次复用同 id、401 暂停、后台取消保留正文/不重放）、`LLMClient`（真实 SSE 解析，`URLSession` 仅存在于 `LLMClient.swift`）、`MockLLMClient`（`#if DEBUG`，覆盖 prepared/mixed/general）、`AutoSessionCoordinator`（接入 `ParagraphAggregator`，字幕路径同步无 await）、`LiveCaptionColumn`/`AIAnswerColumn` 双栏 UI（无控件、共享字号、来源标签/`（已暂停）`/错误行）与 DEBUG Mock 演示链已完成；新增 64 个测试、移除旧舞台测试 7 个，全仓 325 个测试方法；6 个静态校验脚本全部通过（M3 33 / M2 34 / display 28 / rework 57 / M1 22 / M0 50）。`b3681d8`（含 M3 `78b27e6`）首次 Codemagic 构建（Xcode 16.4，iPad Pro 11-inch (M4) 模拟器）测试 target 因 `MockLLMClientTests.swift:150/171` `for await` 未写 `try await` 编译失败（`TEST FAILED`，测试未运行）；`f161152` 第二次构建编译通过、测试运行，2 个失败（`LLMClientTests.testStreamingSSEWithStubProtocol` 多事件 SSE 空行丢失；`MockLLMClientTests.testScriptedAnswerCoversPreparedMixedAndGeneral` 候选资料关键词误判），均已修复（逐字节 CR/LF/CRLF 切行保留空行替代 `AsyncLineSequence`；Mock 关键词只匹配目标英文 `targetEnglish(in:)`；EOF 测试改两事件固件）；`9fac131` 第三次构建（2026-12-28 01:12:59，用户提供日志片段）日志 **`** TEST SUCCEEDED **`**（`Testing started completed`，55.008 秒；粘贴片段未含 `Executed` 计数行，静态发现 325 个测试方法）；**未接真实 DeepSeek Key/接口**，`OpenAICompatibleLLMClient` 仅经 `URLProtocol` 桩测试，真实 DeepSeek 流式请求、测试连接、401/402/429 真实行为待验证；M3 无备课候选，所有回答均为 `AI 综合回答`（`prepared`/`mixed` 仅由 Mock 与单元测试覆盖，真实检索与来源标题映射在 M4）；双栏舞台/回答列/设置页的模拟器人工视觉验收未做。
9. **服务商默认配置更新（2026-12-28，用户提供外部文档）**：DeepSeek 官方 2026-12-27 文档把模型改为 `deepseek-flash`（默认）与 `deepseek-v4-pro`，Base URL 仍为 `https://api.deepseek.com`；`LLMConfiguration.defaultModel` 已从过时的 `deepseek-chat` 改为 `deepseek-flash`，新增 `LLMConfiguration.proModel = "deepseek-v4-pro"`（M5 设置页可选，本轮无 UI），相关单测与静态校验断言同步更新。讯飞当前产品页为**同声传译 V2.0**：`XunfeiWireModels` / `XunfeiAuth` 注释与 M2 静态校验已标注「V1 占位、禁止直接用于真实 adapter；真实 adapter 前必须按控制台 V2.0 文档重写 endpoint/serviceId/鉴权/参数/响应字段」；现有 V1 占位配置值与合成测试保持不变。**未修改冻结的 v1.2 规格原文**（其中仍写 `deepseek-chat` 与 V1 描述），本次覆盖决定记录于此及 `.comate/specs/jingyi-provider-defaults-update/`；未接真实 DeepSeek/讯飞；含本次改动的 `9fac131` Codemagic 构建日志 `** TEST SUCCEEDED **`（粘贴片段未含 `Executed` 计数行）。

## 规格已确认决策（v1.2 README §9）

| 编号 | 已确认决定 |
|---|---|
| R3 | 新增 `samples/prepared-content.half-covered.sample.json` 用于稳定验证 `mixed` 来源模式；不改产品规则，也不改主 sample 的 `bio-q12` |
| R4 | P0 锁定全屏：`UIRequiresFullScreen = YES`，不支持 Split View；横屏与竖屏都要适配 |
| R5 | 切后台时取消未开始任务和当前 streaming 回答；保留已显示正文并标 `.cancelled`，UI 显示小号 `（已暂停）`；回前台不补发/不重放旧任务 |
| R8 | 不自动清空 Keychain；首次设置向导发现残留旧密钥时显式让用户选择「使用旧凭证」或「清除重填」；设置页始终有「清除全部密钥」 |
| 补充（2026-12-28） | 用户提供外部文档变更：DeepSeek 默认模型改为 `deepseek-flash`（可选 `deepseek-v4-pro`，Base URL 仍为 `https://api.deepseek.com`）；讯飞当前产品页为**同声传译 V2.0**，真实 adapter 前必须以控制台 V2.0 文档为准、禁止照抄 V1 占位。未修改 v1.2 规格原文，详见 `.comate/specs/jingyi-provider-defaults-update/` |

### 后续里程碑的硬要求

- **M1**：必须包含 `AnswerTagParser` 的来源校验/降级测试（非法 source、`prepared/mixed` 无合法来源 → `general`、`mode == nil` → `general`、重复 ID 去重等），并解析 v1.2 的 half-covered 夹具做 schema 测试（真实 `mixed` 端到端验收在 M4 + DeepSeek 密钥下进行）。
- **M2**：讯飞参数以控制台真实文档为准；无密钥只算 Mock/fixture 验证；**无声审计从 M2 就开始**（每轮 grep 禁止 `AVSpeechSynthesizer` / `AVAudioPlayer` / output 播放路径等）。
- **M5**：零点击自动运行的前提是已完成首次设置向导并获得麦克风授权；未完成时进入设置向导对应步骤；按 R8 处理残留 Keychain。
- 全阶段：仅 iPad 原生 App、零第三方依赖、不提交任何密钥/私人录音/真实 sid。

## 已知限制

- 普通 iPad App 无法开机自启或从锁屏自动打开；使用期间保持前台并禁用自动锁屏（`isIdleTimerDisabled`，M5 实现）。
- 不申请后台音频；切后台暂停，回前台自动恢复；不做后台常驻。
- 不采集 iPad 自身播放的系统音频；英文声音必须来自另一台设备/现场。
- 系统通知横幅与辅助触控无法被 App 完全隐藏；设置向导会引导开启专注模式/引导式访问。
- `UIRequiresFullScreen = YES` 时系统不提供 Split View。
- 当前 App 图标为 M0 占位图（暖纸白 + 墨绿字幕条），M6 可替换正式图标。
- `PrivacyInfo.xcprivacy` 已声明 UserDefaults reason `CA92.1`；当前 `DisplaySettingsStore`（key `display.fontScale`）已实际使用 UserDefaults，M5 `AppConfigStore` 继续沿用同一 reason。

## 里程碑

| 里程碑 | 内容 | 状态 |
|---|---|---|
| M0 | 文档踏勘、工程骨架、空测试、静态校验、README | 已完成真实编译与全量单测 |
| M1 | 领域模型 + 纯逻辑模块 + 全部单元测试（含 AnswerTagParser 来源校验/降级、half-covered 夹具解析、SSE、XunfeiAuth、XunfeiResultAssembler、KnowledgeImporter、PromptBuilder） | **已完成真实编译与全量单测**（Codemagic + Xcode 16.4 + iPad Pro 11-inch (M4) 模拟器，254/254 `TEST SUCCEEDED`，commit `0f8c40e`） |
| M2 | 麦克风采集 + 讯飞 adapter + Mock 引擎 + 临时字幕 UI；无声审计开始 | **离线阶段已完成真实编译与全量单测**：AudioCaptureService / MockTranslationEngine / 临时字幕舞台 / XunfeiWireModels 骨架（254/254 `TEST SUCCEEDED`）；**真机音频与真实讯飞接口待验证**；真实讯飞 adapter 与真实接口验证未开始 |
| M3 | 段落聚合接入 + 回答队列 + LLM 客户端 + 回答 UI | **离线阶段已完成真实编译与全量单测**（全仓 325 测试方法；6 个静态脚本 33/34/28/57/22/50；`b3681d8` 测试 target 编译失败 → `f161152` 编译通过、2 个测试失败 → `9fac131` 日志 `** TEST SUCCEEDED **`，粘贴片段未含 `Executed` 计数行）：AnswerJobQueue/AnswerPipeline、LLMClient（真实 SSE）+ MockLLMClient、AutoSessionCoordinator（聚合器接入）、LiveCaptionColumn/AIAnswerColumn 双栏 + 来源标签 + `（已暂停）`、Mock 演示链；**真实 DeepSeek 测试连接、真实讯飞、真机音频、人工视觉验收待验证** |
| M4 | 备课知识库导入/索引/混合检索 + 三种来源标签 + 测试检索 | 未开始 |
| M5 | 设置向导、Keychain、自动运行、全屏、生命周期、重试、隐藏手势、DEBUG 演示模式 | 未开始 |
| M6 | 加固、图标、隐私清单复核、验证记录、真机验收 | 未开始 |

> 额外功能（非里程碑）：**字幕文字大小 / 显示设置**（见「当前状态」；M3 的 `AIAnswerColumn` 已复用 `DisplayStyle` 与 `DisplaySettingsStore.fontScale`，M4 接入真实检索后继续复用同一 scale 与来源标签逻辑）。
