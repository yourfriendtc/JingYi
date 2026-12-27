# 静译 iPad · 全自动双语字幕

一个只在 iPad 上运行的原生 SwiftUI App（iPadOS 17+，`TARGETED_DEVICE_FAMILY = 2`）：英文声音来自另一台设备，iPad 只通过麦克风收音；讯飞同声传译流式输出英文原文 + 中文翻译；DeepSeek（OpenAI 兼容）结合本地备课知识库自动给出中文 / English 回答。**全程不出声、运行态零控件。**

完整产品/架构/接入/知识库/提示词/验收规格位于 [`JingYi-iPad-Framework-v1.2/JingYi-iPad-Framework/`](JingYi-iPad-Framework-v1.2/JingYi-iPad-Framework/README.md)（v1.2 为当前唯一有效版本；v1.1 已废弃，不再采用）。

## 当前状态（M1 返工遗留已修 + M2 离线阶段完成；CI 构建已通过，3 个失败测试已修复待重跑）

- **M0 已完成**：规格文档阅读（v1.2）与摘要、风险清单、M0→M6 计划；Xcode 工程骨架（`JingYi` App target + `JingYiTests` 测试 target）；占位源码；资源与隐私清单；静态校验脚本。
- **M1 代码/测试已完成，但尚未正式通过**：Domain 模型；`QuestionDetector`；`ParagraphAggregator`（可注入调度器）；`AnswerTagParser`（含来源校验/降级）；`SSEDecoder`；`LLMURLNormalizer`；`XunfeiAuth`；`XunfeiResultAssembler`（合成 fixture）；`KnowledgePackV1`/`KnowledgeChunker`/`KnowledgeImporter`/`KnowledgeID`；`AnswerPromptBuilder`。
- **M1 返工与 3 个遗留修复已完成（commit `2118b5a`）**：
  1. `XunfeiResultAssembler`：按 `sentenceKey` 句子状态机；禁止按文本相同忽略 final；旧句 draining 等待迟到译文/窗口，所有发 final 路径先按句序 flush 更老 draining；非法 `rpl` 整帧忽略且不设置 final；
  2. 统一上下文：总 context 最多 4 条（含 pending，按用户指令覆盖文档旧表述）；
  3. 知识库无歧义全局 ID：`KnowledgeID` 命名空间 + 组件百分号转义——JSON chunk `json/<pack>/<item>`（`#chunk-N` 拆分后缀安全），Markdown/TXT `text/<format>/<title>/<hash>` 包含格式与标题转义；`XunfeiAuth` query 严格编码（`+` → `%2B`）；
  4. 其余 P1：JSON note 走 `KnowledgeChunker`、字段类型校验、10MB 文字入口、overlap 预算、context 协议标签清洗、截断候选仅在保留实质正文时追加、空壳候选过滤。
- **M2 离线阶段已完成（无密钥、不接真实讯飞/DeepSeek/检索/真机；静态校验通过，Xcode/CI 未验证）**：
  - `AudioCaptureService`（`AVAudioApplication` 权限包装、`.playAndRecord` 只输入、input tap 拷贝、串行队列 `AVAudioConverter` → 16 kHz PCM16 mono、40ms/640 采样/1280 字节 `AudioChunk`、`PCM16Chunker`、中断/路由/mediaServicesWereReset、`suspendForBackground()`/`resumeIfSuspended()`）；
  - `SpeechTranslationEngine` 协议 + `MockTranslationEngine`（`#if DEBUG`；问句 partial→final + 两条陈述 + 中文 + 模拟重连 + 新会话新 id）；
  - 临时字幕舞台 `SubtitleStageView` / `SubtitleStageModel`（暖纸白/墨绿、最近 3 条、无控件、明显「演示模式」；DEBUG 显示、Release 保留占位）；
  - `XunfeiWireModels` 骨架（请求配置集中且全部标「待验证」、请求帧 0/1/2 状态、响应信封/文本结果解码、`tts_results` 完全忽略、业务/格式错误、归一化 fragment + `sentenceKey` 回退假设，全部合成 fixture 测试）。
- **GitHub Actions 实际结果（用户粘贴的 Xcode 16.4 / iOS Simulator 18.5 SDK / Debug / x86_64 日志）**：
  - `df37309` 曾 **BUILD FAILED** 于 `MockTranslationEngine.swift`；修复（`Task<Void, Never>` 显式类型 + `@Sendable` 默认 `sleep` 闭包）后提交 `5335a07`，构建 **已通过**；
  - XCTest 实际运行 252 个测试方法：**249 通过、3 失败**：
    1. `SSEDecoderTests.testCRLFHandledAcrossChunks`（M1）：`SSEDecoder` 按 `Character` 遍历时 Swift 把 `\r\n` 当作单个扩展字素簇，永远匹配不到单独 CR/LF，CRLF 流整体失效；已改为按 `unicodeScalars` 遍历，并补 `testCRLFSplitAcrossConsumeCalls`；
    2. `SSEDecoderTests.testSingleDeltaAndDone`（M1）：测试的多行字符串字面量在 `[DONE]` 后只有单个换行（没有终止空行），`done` 由 `finish()` 而非 `consume()` 派发，与断言不符；已改为显式 `\n\n` 拼接；
    3. `XunfeiWireModelsTests.testServerFinishedAndFallbackSentenceKeysFeedAssembler`（M2）：`XunfeiResultAssembler` 收到识别 `ls`（最后一句）时立刻 `finish()` 关闭句 key，导致同一响应帧稍后到达的同句译文 final 被按已关闭句丢弃、final 丢失中文终稿；已改为 `ls` 仅关闭该句识别流（`recognitionClosed`）并等待同句译文 final / 对齐窗口 / 显式 `finish()`；同步更新 2 个 M1 测试期望并新增 `testIsLastWithoutTranslationFinalFinalizesOnFinish`。
  - 修复后 4 个静态校验全部通过（254 个测试方法）；已提交并推送一次触发新运行，未修改 workflow、未轮询。**修复后的重跑结果尚未获得，暂不能宣称全部测试通过。**
- **验证状态**：`xcodebuild build` 已在 CI 实测通过；修复后的 XCTest 重跑结果待验证。**重跑通过前 M1 仍不正式通过，M2 离线仍标记为未完全验证。**
- **未开始**：M2 真实讯飞 adapter/连接与真实验证；M3–M6（DeepSeek、检索、设置向导、真机验收等）。

### 验证状态矩阵

| 项目 | 状态 | 说明 |
|---|---|---|
| 读完全部文档 / 摘要 / 风险 / 计划 | 已验证（文档审阅） | 见 `.comate/specs/jingyi-m0-skeleton/doc.md` |
| 工程文件 / plist / XML / JSON / PNG / pbxproj 引用静态一致性 | 已验证（Windows 上运行 M0 `verify_static.py`，50 项全部通过） | 见 `.comate/specs/jingyi-m0-skeleton/summary.md` |
| M1 纯逻辑静态校验（文件/结构扫描/fixture 哈希/prompt 逐字一致/无第三方依赖/无声审计/测试方法存在性） | 已验证（Windows 上运行 M1 `verify_static.py`，22 项全部通过；返工脚本 57 项全部通过；全仓 254 个测试方法） | 见 `.comate/specs/jingyi-m1-pure-logic/`、`.comate/specs/jingyi-m1-rework/` |
| M1 返工遗留修复（KnowledgeID 无歧义 ID / 截断候选实质正文 / 句序 flush） | 已验证（静态校验通过；CI 实际构建通过，M1 测试中发现 2 个 `SSEDecoderTests` 失败已修复待重跑） | 修复后 XCTest 重跑结果仍待验证 |
| M2 离线静态校验（AudioChunk/PCM16Chunker/AudioCaptureService 采集-only/Mock `#if DEBUG`/临时舞台无控件+演示模式/Wire 骨架配置集中+tts 忽略） | 已验证（Windows 上运行 M2 `verify_static.py`，34 项全部通过；全仓 254 个测试方法） | 见 `.comate/specs/jingyi-m2-offline-stage/`；**非编译/运行结果** |
| M0/M1/M2 源码审计（允许 AVFoundation 仅用于采集；禁止播放/TTS/输出节点/录音文件、Speech、网络、密钥） | 已验证（静态字符串检查） | 每轮继续执行 |
| GitHub Actions `iOS Build & Test` 实际编译/测试 | **构建已通过；XCTest 实跑 252 个：249 通过、3 失败（已修复待重跑验证）** | 见上方「GitHub Actions 实际结果」；失败：`SSEDecoderTests` 2 个 + `XunfeiWireModelsTests` 1 个 |
| Xcode 16+ 打开工程 / `xcodebuild build` | 已在 CI（Xcode 16.4）实际通过 | 本机 Mac 打开工程仍未验证 |
| `JingYiTests` 全部单元测试（M0 3 + M1 218 + M2 离线 31 = 252；修复后新增 2 个 = 254） | **实跑 249/252 通过；3 个失败已修复，待重跑验证** | 未全部通过前不视为通过 |
| 讯飞同声传译 英文→中文真实接口 / 真实脱敏 fixture | **待验证（需 Mac + 凭证 + 控制台文档）** | M1 仅签名/URL/assembler 合成测试；M2 仅 `XunfeiWireModels` 骨架与合成 fixture，未接真实接口 |
| 真机音频采集（麦克风权限、AVAudioConverter 16k PCM16、中断/路由/切后台） | **待验证（需真机 + Mac 编译）** | 仅静态校验；`AudioCaptureService`/`MicrophonePermission` 未经编译或真机运行 |
| 临时字幕舞台（Mock 演示布局/自动滚动/演示模式标识） | **待验证（需 Mac 模拟器）** | 仅静态校验；未在模拟器视觉验收 |
| DeepSeek 流式 Chat Completions | **待验证（需 Mac + API Key）** | M3 接入 |
| 真机验收（docs/06 §3.1–3.6） | **待验证（需 iPad 真机 + 真实密钥）** | M6 逐项记录 |

## 环境要求

- macOS + **Xcode 16 或更新**（`project.pbxproj` 使用 `objectVersion = 77` 与同步文件夹分组）
- **iPadOS 17.0+** 的 iPad 模拟器或真机
- 零第三方依赖：仅 Apple 系统框架（SwiftUI、Foundation、AVFoundation、CryptoKit、NaturalLanguage、Security、Observation 等）
- Swift 5 语言模式（`SWIFT_VERSION = 5.0`）
- 真机安装需要自己的 Apple Developer Team（在 Xcode 的 Signing & Capabilities 选择）；模拟器无需签名

## 项目文件树（M0 + M1 + M2 离线）

```text
面试软件/
├─ JingYi.xcodeproj/                          # objectVersion 77；App + Tests；同步文件夹分组
├─ JingYi/
│  ├─ App/                                    # JingYiApp.swift；RootView.swift（DEBUG 演示舞台 / Release 占位）
│  ├─ Audio/
│  │  ├─ AudioChunk.swift                     # AudioChunk + PCM16Chunker（40ms/1280 字节）
│  │  ├─ MicrophonePermission.swift           # AVAudioApplication 权限包装
│  │  └─ AudioCaptureService.swift            # 只输入采集 + AVAudioConverter 16k PCM16 + 中断/路由/挂起
│  ├─ Domain/
│  │  ├─ CaptionSegment.swift                 # CaptionSnapshot / CaptionSegment
│  │  ├─ AIAnswer.swift                       # AnswerKind / AnswerSourceMode / AnswerStatus / AIAnswer
│  │  ├─ AnswerProposal.swift
│  │  ├─ PreparedDocument.swift
│  │  └─ KnowledgeChunk.swift                 # KnowledgeChunk / KnowledgeHit
│  ├─ Session/
│  │  ├─ AutoAnswerPolicy.swift               # 2.2s / 25s / 900 / context 4
│  │  ├─ SessionScheduling.swift              # @MainActor 协议 + TaskSessionScheduler
│  │  ├─ QuestionDetector.swift
│  │  └─ ParagraphAggregator.swift            # 问句立即 / 陈述聚合 / 25s / 900 字符强制
│  ├─ AI/
│  │  ├─ AnswerTagParser.swift                # 逐字符解析 + finish 来源校验/降级
│  │  ├─ SSEDecoder.swift                     # 增量 SSE + 非流式 JSON 回退 + AsyncThrowingStream
│  │  ├─ LLMURLNormalizer.swift               # baseURL → /chat/completions
│  │  └─ AnswerPromptBuilder.swift            # docs/05 system prompt 逐字 + user 模板 + 截断预算
│  ├─ Engines/
│  │  ├─ SpeechTranslationEngine.swift        # 归一化引擎协议与事件
│  │  ├─ MockTranslationEngine.swift          # #if DEBUG Mock（问句 + 两陈述 + 重连）
│  │  └─ Xunfei/
│  │     ├─ XunfeiAuth.swift                  # RFC1123 + HMAC-SHA256 + signedURL（+ → %2B）
│  │     ├─ XunfeiWireModels.swift            # 请求配置/帧、响应解码、tts 忽略（参数待验证）
│  │     └─ XunfeiResultAssembler.swift       # sentenceKey 状态机 + draining + 对齐窗口
│  ├─ Knowledge/
│  │  ├─ KnowledgeID.swift                    # 命名空间 + 组件转义全局 ID
│  │  ├─ KnowledgePackV1.swift                # JSON schema 校验 + note 分块 + 中文错误
│  │  ├─ KnowledgeChunker.swift               # Markdown/TXT 分节分块 + overlap 预算
│  │  └─ KnowledgeImporter.swift              # importJSON / importMarkdown / importFile
│  ├─ UI/Runtime/
│  │  ├─ SubtitleStageModel.swift             # @MainActor @Observable 字幕舞台模型
│  │  └─ SubtitleStageView.swift              # 临时字幕舞台（无控件 + 演示模式）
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
│  ├─ SubtitleStageModelTests.swift
│  ├─ XunfeiWireModelsTests.swift
│  ├─ Helpers/ManualSessionScheduler.swift    # 可控时钟（测试不真实 sleep）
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
│  └─ jingyi-m2-offline-stage/                # M2 离线 doc / tasks / summary / verify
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

## Mac 上验证（M0 + M1 + M2 离线，待用户/CI 执行）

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

预期结果（**CI 已实测构建通过；修复后的测试重跑尚未验证**）：

- 第 1 步列出 targets：`JingYi`、`JingYiTests` 和 scheme `JingYi`；
- 第 2 步 `BUILD SUCCEEDED`（CI Xcode 16.4 日志已实测构建通过）；
- 第 3 步 `TEST SUCCEEDED`：全部 254 个测试（M0 3 + M1 218 + M2 离线 31 + 本轮修复新增 2）全部通过（CI 实跑 252 个时 249 通过、3 失败，已修复待重跑）；
- 在 Xcode 中运行 App（iPad 模拟器，Debug）：显示临时字幕舞台（暖纸白/墨绿，Mock 自动播放问句 + 两条陈述，左上角「演示模式」）；Release 构建仍显示占位「静译」画面（Mock 仅在 DEBUG 编译）。临时舞台的视觉效果、音频采集与真实引擎均未验证。

也可以直接 `open JingYi.xcodeproj`，选择任一 iPad 模拟器后 Cmd+R / Cmd+U。

### 在任意系统（含 Windows）运行静态校验

```bash
python .comate/specs/jingyi-m0-skeleton/verify_static.py       # M0 工程骨架：50 项
python .comate/specs/jingyi-m1-pure-logic/verify_static.py     # M1 纯逻辑：22 项（无声审计已适配 M2 采集符号）
python .comate/specs/jingyi-m1-rework/verify_static.py         # M1 返工与遗留修复：57 项（含 sentenceKey/KnowledgeID/编码向量/截断预算等）
python .comate/specs/jingyi-m2-offline-stage/verify_static.py  # M2 离线阶段：34 项（采集-only/Mock DEBUG/无控件舞台/Wire 骨架）
```

M1 校验包含：必需文件、v1.2 fixture 字节哈希一致性、Swift 注释/字符串/括号结构扫描、仅允许系统框架 import、无声审计（仅允许 AVFoundation 采集符号，禁止播放/TTS/输出节点/录音文件/Speech/网络符号）、无密钥样式字面量、`AnswerPromptBuilder.systemPrompt` 与 docs/05 §2 **逐字比对**、user 模板/指令比对、关键测试方法存在性。M2 校验额外包含：PCM16Chunker/16k 常量、`.playAndRecord` 且无默认扬声器选项、`installTap`+`AVAudioConverter`、中断/路由/挂起恢复、`MockTranslationEngine` 严格 `#if DEBUG`、舞台无交互控件与「演示模式」、`RootView` 仅 DEBUG 显示 Mock 舞台、Wire 配置集中且标「待验证」、`tts_results` 不在响应 CodingKeys 中、无网络客户端。**静态校验不等同于 Xcode 编译或 XCTest 运行。**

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

1. **讯飞同声传译 V1**：英文→中文的 `ist.language` / `accent` / `domain`、`streamtrans.from` / `to`、`tts` 是否必传、`serviceId` / endpoint、响应 JSON 细节（`pgs`/`rg`、`src`/`dst`/`is_final`、`ls`、`sub_end`）、最大连接时长。**以用户控制台当天真实文档与真实响应为准**；无密钥时只算 Mock/fixture 验证，不能声称已接通。
2. **讯飞 final 对齐与 `sentenceKey`**：识别 final 与翻译 final 到达时间差；M1 的 `XunfeiResultAssembler` 仅用**合成 fixture**（`JingYiTests/Fixtures/XunfeiSyntheticFixtures.swift`，明确标注 SYNTHETIC，句 key 为 s1/s2）验证按句身份合并、apd/rpl/rg、快照/增量、对齐窗口、迟到旧译文丢弃与非法 rpl 忽略；M2 wire decoder 如何从真实响应生成 `sentenceKey`、真实脱敏 fixture 均待拿到凭证后补充/复核。
3. **编译/测试实测状态**：CI（Xcode 16.4 / iOS Simulator 18.5 / x86_64）已实际编译通过并运行 252 个 XCTest：249 通过、3 失败。失败根因均已定位并修复（`SSEDecoder` 按 `Character` 遍历把 `\r\n` 当单一字素簇导致 CRLF 失效；`testSingleDeltaAndDone` 多行字符串缺终止空行；`XunfeiResultAssembler` 收到 `ls` 立刻 `finish()` 丢弃同帧稍后的同句译文 final）。修复后全仓 254 个测试方法，静态校验通过，**修复后的重跑结果仍待 CI 验证**；本机 Mac 运行与 `XunfeiAuth` Swift 运行时输出仍待直接验证。
4. **若控制台无「同声传译」仅有实时转写 + 翻译**：属接入变更，需停下与需求方确认，不私自改成 DeepSeek 翻译 partial。
5. **统一 context 规则**：按用户 2026-12-27 返工指令，总 context 最多 4 条且包含 pending（覆盖 v1.2 docs/02 §5.4 与 docs/05 §3.4 的「4 条更早 final + pending」旧表述）；未修改规格原文，详见 `.comate/specs/jingyi-m1-rework/doc.md`。
6. **M2 离线待真机/真接口验证**：`AudioCaptureService`/`MicrophonePermission` 已随 `JingYi` target 在 CI 编译通过，但未经真机运行（`AVAudioApplication` 权限、`.playAndRecord` 路由、inputFormat、`AVAudioConverter` 重采样、tap 拷贝、中断/路由/mediaServicesReset、后台挂起恢复均待验证）；`MockTranslationEngine` 与临时舞台单元测试已通过，但未在模拟器做视觉/交互验收；`XunfeiWireModels` 的请求参数（`en_us`/`mandarin`/`ist_ed_open`/`from=en,to=cn`/`tts` 是否必传）与响应 JSON 结构、`sentenceKey` 的 `sn`/`seq` 假设全部**待真实控制台文档 + 真实脱敏 fixture 验证**，本轮未接真实讯飞接口。

## 规格已确认决策（v1.2 README §9）

| 编号 | 已确认决定 |
|---|---|
| R3 | 新增 `samples/prepared-content.half-covered.sample.json` 用于稳定验证 `mixed` 来源模式；不改产品规则，也不改主 sample 的 `bio-q12` |
| R4 | P0 锁定全屏：`UIRequiresFullScreen = YES`，不支持 Split View；横屏与竖屏都要适配 |
| R5 | 切后台时取消未开始任务和当前 streaming 回答；保留已显示正文并标 `.cancelled`，UI 显示小号 `（已暂停）`；回前台不补发/不重放旧任务 |
| R8 | 不自动清空 Keychain；首次设置向导发现残留旧密钥时显式让用户选择「使用旧凭证」或「清除重填」；设置页始终有「清除全部密钥」 |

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
- `PrivacyInfo.xcprivacy` 已预声明 UserDefaults reason `CA92.1`（M5 `AppConfigStore` 使用）；M1–M4 尚未调用。

## 里程碑

| 里程碑 | 内容 | 状态 |
|---|---|---|
| M0 | 文档踏勘、工程骨架、空测试、静态校验、README | 已完成（构建/测试待 Mac 验证） |
| M1 | 领域模型 + 纯逻辑模块 + 全部单元测试（含 AnswerTagParser 来源校验/降级、half-covered 夹具解析、SSE、XunfeiAuth、XunfeiResultAssembler、KnowledgeImporter、PromptBuilder） | 返工与 3 个遗留修复完成；CI 构建通过，实跑 M1 测试发现 2 个 `SSEDecoderTests` 失败（已修复，连同 assembler `ls` 语义修复待重跑验证）；**未正式通过** |
| M2 | 麦克风采集 + 讯飞 adapter + Mock 引擎 + 临时字幕 UI；无声审计开始 | **离线部分完成**：AudioCaptureService / MockTranslationEngine / 临时字幕舞台 / XunfeiWireModels 骨架；CI 构建通过，M2 31 个测试实跑 30 通过、1 失败（assembler `ls` 语义，已修复待重跑验证）；真实讯飞 adapter 与真实接口验证未开始 |
| M3 | 段落聚合接入 + 回答队列 + LLM 客户端 + 回答 UI | 未开始 |
| M4 | 备课知识库导入/索引/混合检索 + 三种来源标签 + 测试检索 | 未开始 |
| M5 | 设置向导、Keychain、自动运行、全屏、生命周期、重试、隐藏手势、DEBUG 演示模式 | 未开始 |
| M6 | 加固、图标、隐私清单复核、验证记录、真机验收 | 未开始 |
