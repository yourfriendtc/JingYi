# 静译 iPad · 全自动双语字幕

一个只在 iPad 上运行的原生 SwiftUI App（iPadOS 17+，`TARGETED_DEVICE_FAMILY = 2`）：英文声音来自另一台设备，iPad 只通过麦克风收音；讯飞同声传译流式输出英文原文 + 中文翻译；DeepSeek（OpenAI 兼容）结合本地备课知识库自动给出中文 / English 回答。**全程不出声、运行态零控件。**

完整产品/架构/接入/知识库/提示词/验收规格位于 [`JingYi-iPad-Framework-v1.2/JingYi-iPad-Framework/`](JingYi-iPad-Framework-v1.2/JingYi-iPad-Framework/README.md)（v1.2 为当前唯一有效版本；v1.1 已废弃，不再采用）。

## 当前状态（M1 返工完成，待 Mac 编译/测试验证）

- **M0 已完成**：规格文档阅读（v1.2）与摘要、风险清单、M0→M6 计划；Xcode 工程骨架（`JingYi` App target + `JingYiTests` 测试 target）；占位源码；资源与隐私清单；静态校验脚本。
- **M1 已完成（静态校验通过，XCTest 未运行）**：Domain 模型；`QuestionDetector`；`ParagraphAggregator`（可注入调度器）；`AnswerTagParser`（含来源校验/降级）；`SSEDecoder`；`LLMURLNormalizer`；`XunfeiAuth`；`XunfeiResultAssembler`（合成 fixture）；`KnowledgePackV1`/`KnowledgeChunker`/`KnowledgeImporter`；`AnswerPromptBuilder`；共 9 个测试类 + 2 个测试 helper + 合成 fixture，205 个测试方法（另加 3 条 M0 冒烟测试）。
- **M1 返工已完成（按用户评审意见，暂不验收等待确认）**：
  1. `XunfeiResultAssembler` 改为按 `sentenceKey` 的句子状态机：禁止按文本相同忽略 final；同文本不同句各自 final；新句开始后旧句转入 draining 等待迟到译文/窗口，迟到旧译文/旧识别按句身份归并回旧句或丢弃，绝不进入新句；非法 `rpl` 整帧忽略且不设置 final；
  2. JSON `note` 改由 `KnowledgeChunker` 分块（≤1500、继承标题、ID 唯一、order 连续），并新增 chunk ID 冲突检测；
  3. 统一上下文：**总 context 最多 4 条，包含 pending**（`ParagraphAggregator` 取目标前最近 4 条 final，不再「4 条 + pending」；按用户明确指令覆盖 v1.2 文档旧表述）；
  4. `XunfeiAuth` query 参数严格百分号编码，保证 `+` → `%2B`，以含 `+` 的 dummy 断言原始 URL；
  5. 其余 P1：文字入口 10MB 检查、可选/必填字段类型校验、`KnowledgeChunker` overlap 预算、context 协议标签清洗、空壳候选过滤。
- **待验证（未在 Mac/Xcode 上构建与运行）**：`xcodebuild build` 与全部 XCTest 尚未运行。**在 Mac 上验证通过前不得视为可编译或测试通过。**
- **未开始**：M2–M6（M2 待 M1 返工确认后再讨论）。当前 App 运行界面仍只有「静译」占位画面；M1 模块尚未接入 UI / 网络 / 音频。

### 验证状态矩阵

| 项目 | 状态 | 说明 |
|---|---|---|
| 读完全部文档 / 摘要 / 风险 / 计划 | 已验证（文档审阅） | 见 `.comate/specs/jingyi-m0-skeleton/doc.md` |
| 工程文件 / plist / XML / JSON / PNG / pbxproj 引用静态一致性 | 已验证（Windows 上运行 M0 `verify_static.py`，50 项全部通过） | 见 `.comate/specs/jingyi-m0-skeleton/summary.md` |
| M1 纯逻辑静态校验（文件/结构扫描/fixture 哈希/prompt 逐字一致/无第三方依赖/无声审计/测试方法存在性） | 已验证（Windows 上运行 M1 `verify_static.py`，21 项全部通过；发现 205 个测试方法） | 见 `.comate/specs/jingyi-m1-pure-logic/summary.md` |
| M1 返工静态校验（sentenceKey 状态机/无文本判重/note 分块/字段类型/overlap 预算/统一 context/`%2B` 向量/标签清洗/空壳过滤/测试存在性） | 已验证（Windows 上运行 rework `verify_static.py`，49 项全部通过；全仓 208 个测试方法） | 见 `.comate/specs/jingyi-m1-rework/summary.md` |
| M0/M1 源码审计（无音频播放/TTS、无网络/音频框架、仅系统框架、无密钥） | 已验证（静态字符串检查） | 全量无声审计从 M2 起每轮继续执行 |
| Xcode 16+ 打开工程 / `xcodebuild build` | **待验证（需 Mac）** | 见下方命令 |
| `JingYiTests` 全部单元测试（M0 冒烟 + M1 纯逻辑 + 返工新增） | **待验证（需 Mac + iPad 模拟器）** | 205 个 M1 测试方法 + 3 条 M0 冒烟测试 = 208 个；未运行 |
| 讯飞同声传译 英文→中文真实接口 / 真实脱敏 fixture | **待验证（需 Mac + 凭证 + 控制台文档）** | M1 仅验证签名算法（dummy 向量）、signed URL 编码与归一化 fragment 合并（合成 fixture）；`sentenceKey` 与真实协议字段映射待 M2 |
| DeepSeek 流式 Chat Completions | **待验证（需 Mac + API Key）** | M3 接入 |
| 真机验收（docs/06 §3.1–3.6） | **待验证（需 iPad 真机 + 真实密钥）** | M6 逐项记录 |

## 环境要求

- macOS + **Xcode 16 或更新**（`project.pbxproj` 使用 `objectVersion = 77` 与同步文件夹分组）
- **iPadOS 17.0+** 的 iPad 模拟器或真机
- 零第三方依赖：仅 Apple 系统框架（SwiftUI、Foundation、AVFoundation、CryptoKit、NaturalLanguage、Security、Observation 等）
- Swift 5 语言模式（`SWIFT_VERSION = 5.0`）
- 真机安装需要自己的 Apple Developer Team（在 Xcode 的 Signing & Capabilities 选择）；模拟器无需签名

## 项目文件树（M0 + M1）

```text
面试软件/
├─ JingYi.xcodeproj/                          # objectVersion 77；App + Tests；同步文件夹分组
├─ JingYi/
│  ├─ App/                                    # JingYiApp.swift（占位入口）、RootView.swift（占位视图）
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
│  ├─ Engines/Xunfei/
│  │  ├─ XunfeiAuth.swift                     # RFC1123 + HMAC-SHA256 + signedURL
│  │  └─ XunfeiResultAssembler.swift          # apd/rpl/rg + 中英 final 对齐 + 稳定 id
│  ├─ Knowledge/
│  │  ├─ KnowledgePackV1.swift                # JSON schema 校验 + 中文错误
│  │  ├─ KnowledgeChunker.swift               # Markdown/TXT 分节分块 + 重叠
│  │  └─ KnowledgeImporter.swift              # importJSON / importMarkdown / importFile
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
│  ├─ AnswerPromptBuilderTests.swift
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
│  └─ jingyi-m1-rework/                       # M1 返工 doc / tasks / summary / verify / 编码向量脚本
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

## Mac 上验证（M0 工程 + M1 纯逻辑，待用户执行）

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

预期结果（**尚未验证**）：

- 第 1 步列出 targets：`JingYi`、`JingYiTests` 和 scheme `JingYi`；
- 第 2 步 `BUILD SUCCEEDED`；若因 Swift 版本差异出现编译错误，需在 Mac 上修复后重跑（当前环境无 Swift 编译器，未做编译验证）；
- 第 3 步 `TEST SUCCEEDED`：3 条 M0 冒烟测试 + 9 个 M1 纯逻辑测试类（205 个 `func test…` 方法，含返工新增）全部通过；
- 在 Xcode 中运行 App（iPad 模拟器）：仍显示暖纸白背景与居中「静译」文字，无状态栏（M1 不接入 UI）。

也可以直接 `open JingYi.xcodeproj`，选择任一 iPad 模拟器后 Cmd+R / Cmd+U。

### 在任意系统（含 Windows）运行静态校验

```bash
python .comate/specs/jingyi-m0-skeleton/verify_static.py   # M0 工程骨架：50 项
python .comate/specs/jingyi-m1-pure-logic/verify_static.py # M1 纯逻辑：21 项（含 205 个测试方法发现）
python .comate/specs/jingyi-m1-rework/verify_static.py     # M1 返工：49 项（含 sentenceKey/编码向量/字段类型等断言）
```

M1 校验包含：必需文件、v1.2 fixture 字节哈希一致性、Swift 注释/字符串/括号结构扫描、仅允许系统框架 import、无声审计（无音频播放/TTS/Speech/网络符号）、无密钥样式字面量、`AnswerPromptBuilder.systemPrompt` 与 docs/05 §2 **逐字比对**、user 模板/指令比对、关键测试方法存在性。返工校验额外包含：禁止按文本忽略 final、`sentenceKey` 状态机、JSON note 调用 chunker、10MB 文字入口、overlap 预算、统一 context、协议标签清洗、空壳候选过滤，以及用 Python 独立复算含 `+` dummy 的签名/授权/原始 URL 并与 Swift 测试常量比对。**静态校验不等同于 Xcode 编译或 XCTest 运行。**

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
3. **M1 未编译/未运行**：所有 Swift 源码与 205 个 M1 XCTest 方法仅通过静态扫描；`xcodebuild build`/`test` 结果、`XunfeiAuth` 实际 CryptoKit 输出一致性（已用 Python 独立向量对照，但 Swift 未运行）均待 Mac 验证。
4. **若控制台无「同声传译」仅有实时转写 + 翻译**：属接入变更，需停下与需求方确认，不私自改成 DeepSeek 翻译 partial。
5. **统一 context 规则**：按用户 2026-12-27 返工指令，总 context 最多 4 条且包含 pending（覆盖 v1.2 docs/02 §5.4 与 docs/05 §3.4 的「4 条更早 final + pending」旧表述）；未修改规格原文，详见 `.comate/specs/jingyi-m1-rework/doc.md`。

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
| M1 | 领域模型 + 纯逻辑模块 + 全部单元测试（含 AnswerTagParser 来源校验/降级、half-covered 夹具解析、SSE、XunfeiAuth、XunfeiResultAssembler、KnowledgeImporter、PromptBuilder） | 返工完成（静态校验 M1 21/21 + 返工 49/49；Xcode 编译与 205+3 个测试待 Mac 验证；**暂不验收，等返工确认**） |
| M2 | 麦克风采集 + 讯飞 adapter + Mock 引擎 + 临时字幕 UI；无声审计开始 | 未开始 |
| M3 | 段落聚合接入 + 回答队列 + LLM 客户端 + 回答 UI | 未开始 |
| M4 | 备课知识库导入/索引/混合检索 + 三种来源标签 + 测试检索 | 未开始 |
| M5 | 设置向导、Keychain、自动运行、全屏、生命周期、重试、隐藏手势、DEBUG 演示模式 | 未开始 |
| M6 | 加固、图标、隐私清单复核、验证记录、真机验收 | 未开始 |
