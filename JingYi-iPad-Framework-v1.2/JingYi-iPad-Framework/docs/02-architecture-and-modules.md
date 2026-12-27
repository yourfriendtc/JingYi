# 02 · 软件架构、模块边界与状态机

## 1. 基本技术决定

- 工程：Xcode 16 或更新；SwiftUI；**仅 iPad 原生 App**；iPadOS Deployment Target = 17.0；`TARGETED_DEVICE_FAMILY = 2`（iPad）；不创建 iPhone target，不做 Mac Catalyst、visionOS 或网页版。
- Swift 语言模式：Swift 5（降低 Comate 生成严格并发诊断的阻力），代码按并发安全方式写：UI 状态 `@MainActor`，音频在独立串行队列/actor，网络用 async/await。
- 依赖：仅 Apple 系统框架，**不引入任何第三方包**。
  - SwiftUI、Observation、AVFoundation、CryptoKit、NaturalLanguage、Security、UniformTypeIdentifiers、OSLog
  - 不需要 Speech 框架（第一段由讯飞完成）；不需要 SwiftData/CoreData/CloudKit。
- 设计原则：
  1. **字幕管线与回答管线解耦**；
  2. **外部协议与领域模型解耦**（讯飞/DeepSeek/Apple 只能出现在 adapter 中）；
  3. **纯逻辑可测**（段落聚合、问句检测、标签解析、检索、文本清洗都是无网络纯函数/值类型）；
  4. **运行态零交互**，设置态与运行态是两个根视图；
  5. 凭据无硬编码、无日志泄漏。

> 代码中的类型名、文件名是建议名称。Comate 可以调整，但模块职责和对外契约不要合并掉。

## 2. 建议工程目录

```text
JingYi/
├─ App/
│  ├─ JingYiApp.swift                 # @main；创建 AppModel 并注入
│  ├─ RootView.swift                  # mode == .setup ? SetupFlow : SubtitleStage
│  └─ AppModel.swift                  # 模式、场景生命周期、依赖装配
├─ Domain/
│  ├─ CaptionSegment.swift
│  ├─ AIAnswer.swift
│  ├─ AnswerKind.swift                # question / statement
│  ├─ AnswerSourceMode.swift          # prepared / mixed / general
│  ├─ PreparedDocument.swift
│  └─ KnowledgeChunk.swift
├─ Audio/
│  ├─ AudioCaptureService.swift       # AVAudioEngine + AVAudioConverter
│  ├─ AudioChunk.swift                # 40ms PCM16LE chunk
│  └─ MicrophonePermission.swift
├─ Engines/
│  ├─ SpeechTranslationEngine.swift   # 归一化协议 + 事件
│  ├─ MockTranslationEngine.swift     # 仅 DEBUG/测试
│  └─ Xunfei/
│     ├─ XunfeiTranslationEngine.swift
│     ├─ XunfeiAuth.swift             # HMAC-SHA256 签名、RFC1123 日期
│     ├─ XunfeiWireModels.swift       # Codable 请求/响应
│     └─ XunfeiResultAssembler.swift  # 中间/最终结果、替换片段合并
├─ AI/
│  ├─ LLMClient.swift                 # OpenAI-compatible /chat/completions SSE
│  ├─ SSEDecoder.swift
│  ├─ AnswerPromptBuilder.swift
│  ├─ AnswerTagParser.swift
│  ├─ AnswerJobQueue.swift
│  ├─ AnswerPipeline.swift
│  └─ MockLLMClient.swift             # 仅 DEBUG/测试
├─ Session/
│  ├─ AutoSessionCoordinator.swift    # 运行态总协调器
│  ├─ QuestionDetector.swift
│  └─ ParagraphAggregator.swift
├─ Knowledge/
│  ├─ KnowledgeStore.swift            # 本地文档、启用状态、导入导出
│  ├─ KnowledgeImporter.swift         # JSON / MD + 样例解析
│  ├─ KnowledgeChunker.swift
│  ├─ BM25Index.swift
│  ├─ SemanticIndex.swift             # NLEmbedding 英文句向量 + cosine
│  ├─ PreparedRetriever.swift         # hybrid → topK
│  └─ KnowledgePackV1.swift           # JSON schema + 校验错误
├─ Persistence/
│  ├─ KeychainStore.swift
│  ├─ AppConfigStore.swift            # 非机密配置 UserDefaults/JSON
│  └─ SessionArchiveStore.swift       # P1：可选的本地历史
├─ UI/
│  ├─ Runtime/SubtitleStageView.swift
│  ├─ Runtime/LiveCaptionColumn.swift
│  ├─ Runtime/AIAnswerColumn.swift
│  ├─ Runtime/SubtitleTypography.swift
│  ├─ Setup/SetupFlowView.swift
│  ├─ Setup/EngineSettingsView.swift
│  ├─ Setup/KnowledgeSettingsView.swift
│  ├─ Setup/DisplaySettingsView.swift
│  └─ Shared/...
└─ Resources/
   ├─ Assets.xcassets
   ├─ PrivacyInfo.xcprivacy
   └─ Info.plist（或 Xcode 生成的 Info 设置）
JingYiTests/
├─ QuestionDetectorTests.swift
├─ ParagraphAggregatorTests.swift
├─ AnswerTagParserTests.swift
├─ SSEDecoderTests.swift
├─ XunfeiAuthTests.swift
├─ XunfeiResultAssemblerTests.swift
├─ KnowledgeImporterTests.swift
├─ PreparedRetrieverTests.swift
├─ AnswerJobQueueTests.swift
└─ Fixtures/                         # 不含真实密钥和私人录音
```

## 3. 核心领域模型

### 3.1 字幕

```swift
struct CaptionSnapshot: Sendable, Equatable {
    let id: UUID                 // 同一条字幕的所有 partial/final 更新共用 id
    var english: String
    var chinese: String
    var isFinal: Bool
}

struct CaptionSegment: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var english: String
    var chinese: String
    var isFinal: Bool
    let createdAt: Date
    var updatedAt: Date
}
```

- 引擎发出的每条事件都是**整条字幕快照**，不是需要客户端拼接的 delta。UI/协调器按 `id` upsert；同一个 id 后续出现时整体替换英文和中文。
- `isFinal == true` 的快照是稳定文本；之后不能再更新同一 id。新句子必须用新的 id。
- 完整保留中文可能滞后于英文的情况：partial 的英文可以非空、中文为空。
- UI 只需要最近 3 条；协调器可用 Ring buffer，但测试和日志可以保留本次会话全部（内存内）。不要把未定稿的 partial 写入历史。

### 3.2 回答

```swift
enum AnswerKind: String, Codable, Sendable { case question, statement }

enum AnswerSourceMode: String, Codable, Sendable {
    case prepared, mixed, general
}

enum AnswerStatus: String, Codable, Sendable {
    case queued, streaming, completed, failed, cancelled
}

struct AIAnswer: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let kind: AnswerKind
    let targetEnglish: String
    let targetChinese: String
    var chinese: String = ""
    var english: String = ""
    var mode: AnswerSourceMode? = nil    // nil = 标签还没解析到，不等于 general
    var sourceTitles: [String] = []
    var status: AnswerStatus = .queued
    var errorMessage: String? = nil
    let createdAt: Date
    var completedAt: Date? = nil
}
```

- 队列里和 UI 上使用同一个 `id`。
- `mode == nil` 时 UI 不显示来源标签；解析到 `<use>` 后立刻显示。
- 同一条回答内 `chinese`、`english` 是完整累积正文，parser 每次都给出全文，UI 直接替换。
- `AnswerSourceMode` 的三个值对应规范输出 `<use>prepared|mixed|general</use>`。外部模型永远不能把 `mode` 设成 nil；nil 只代表还没解析到标签。

### 3.3 备课数据

详细定义见 [04-prepared-knowledge.md](04-prepared-knowledge.md)。领域层至少需要：

```swift
struct KnowledgeChunk: Identifiable, Codable, Sendable {
    let id: String                 // 稳定、唯一，例如 "bio-q12"
    let documentID: UUID
    let documentTitle: String
    let itemTitle: String?
    let question: String?
    let aliases: [String]
    let keywords: [String]
    let answerZh: String?
    let answerEn: String?
    let body: String               // 检索/发送给模型的完整纯文本
    let order: Int
}
```

## 4. 第一段引擎协议与音频协议

```swift
struct AudioChunk: Sendable {
    let sequence: UInt64
    let pcm16kLE: Data             // 固定 1280 字节 = 40ms，单声道、16-bit signed LE
    let capturedAt: Date
}

enum EngineConnectionState: Sendable, Equatable {
    case idle
    case connecting
    case listening
    case reconnecting(attempt: Int)
    case failed(String)            // 面向用户的简短中文说明
}

enum TranslationEngineEvent: Sendable {
    case state(EngineConnectionState)
    case caption(CaptionSnapshot)
    case diagnostic(String)        // 只用于调试，不直接显示给使用者
}

protocol SpeechTranslationEngine: AnyObject {
    var events: AsyncStream<TranslationEngineEvent> { get }
    func connect() async throws
    func push(_ chunk: AudioChunk) async
    func finish() async
    func disconnect() async
}
```

约定：

- `XunfeiTranslationEngine` 内部管理 WebSocket 生命周期与认证；上层只调协议方法、只听归一化事件。
- `push` 不应阻塞音频线程；内部可以缓冲/丢弃过旧音频（见 03）。`finish()` 发送结束帧后断开，用于切后台。`disconnect()` 立即清理。
- `MockTranslationEngine` 用 `Task.sleep` 按脚本产生 partial → final 事件；模拟 3 条字幕。只在 DEBUG 和测试 target 中编译。
- 断线重连可以放在 engine 内或协调器里，二选一，不能两层重复重连。**建议放 engine 内**：engine 暴露 `.reconnecting(attempt:)` 状态，协调器只负责显示提示；协调器负责 App 生命周期暂停/恢复。
- 每次开始一次新会话时，字幕 id 不能复用上一条的 final id。

## 5. AutoSessionCoordinator（运行态核心）

`@MainActor @Observable final class AutoSessionCoordinator`，由 `AppModel` 持有。它不处理 SwiftUI 细节。

### 5.1 公开给 UI 的状态

```swift
var captions: [CaptionSegment] = []       // 最近 3 条（或全部，UI 自己 suffix(3)）
var answers: [AIAnswer] = []              // 最近 3 条（建议 UI 过滤 status != .queued）
var runtimeNotice: String?                // 例如“正在恢复字幕连接…”
var isRunning: Bool = false
```

另外暴露 `startIfNeeded()`, `suspendForBackground()`, `resumeIfNeeded()`, `resetSession()`。

### 5.2 启动流程

`startIfNeeded()` 只有在 `isRunning == false`、配置完整、麦克风已授权、App active 时执行：

1. 清空本次会话 `captions`、`answers`（历史另行归档可选），重置聚合器与队列；
2. 订阅 engine events（只订阅一次，在 init 中）；
3. 启动 `AudioCaptureService`；在授权未决时等授权结果。**授权弹窗只允许出现在设置阶段**，运行态不弹窗；
4. 调用 `engine.connect()`；并行/稍后开始从音频流 `push` 数据；连接状态映射为 `runtimeNotice`；
5. `UIApplication.shared.isIdleTimerDisabled = true`（由 AppModel/Scene 负责）。

顺序建议：先启动 audio capture，让 engine 连上后丢/缓冲前面的音频无所谓；更稳妥是 engine 连接成功后开始 push，但 capture 可先起来，内部只保留最近 1 秒。P0 允许在 `connect()` 成功前先不 push。

### 5.3 字幕事件处理

收到 `.caption(snapshot)`：

1. 查找 `captions` 同 id；存在则替换，不存在则 append；
2. 更新 `updatedAt = now`；
3. 如果 `snapshot.isFinal == true` 且此前不是 final：调用 `paragraphAggregator.ingest(finalSegment)`；
4. 不在这里发网络请求，不阻塞，不 await AI。

**注意：** 同一个 id 的 final 只能被 ingest 一次，防止供应商重复消息或重连重复事件导致重复回答。

### 5.4 回答任务生成

`ParagraphAggregator` 是 MainActor 上的逻辑控制器，接收 final 字幕、管理 pending 和计时器，并通过闭包 `onProposal: (AnswerProposal) -> Void` 把任务交给 `AutoSessionCoordinator` → `AnswerJobQueue.enqueue`。

```swift
struct AnswerProposal: Sendable {
    let kind: AnswerKind
    let targetEnglish: String
    let targetChinese: String
    let anchorCaptionIDs: [UUID]
    let contextCaptionIDs: [UUID]
}
```

规则：

- 收到 final 的当刻：
  - `isQuestion == true`：
    - `contextIncludesPending = true`；把 pending 中的陈述作为上下文；
    - 生成到 `kind == .question`，**不等待**计时器；
    - 清空 pending，取消计时器；
  - `isQuestion == false`：
    - append 到 pending；
    - 重新等待 2.2 秒；
    - 若已超 25 秒或超过 900 字符，立即生成 `kind == .statement` 并清空 pending。
- 计时器触发且 pending 非空：生成 statement，清空 pending。
- 生成时计算上下文：取目标之前最近 4 条 final 字幕（不含目标自身）+ 本次 pending 的陈述（仅 question 任务）。上下文的选择只是拼接字符串，不拥有字幕对象引用，避免之后被修改。
- `reset()` / `suspend()`：取消计时器、清空 pending。**切后台时不补发 pending 回答**（避免回来时突兀回答旧内容）。`AutoSessionCoordinator.suspendForBackground()` 还要调用 pipeline 的 `cancelAllForSuspend()`：取消队列中所有未开始的任务和当前正在 streaming 的任务；已经显示出来的回答正文保留，`AIAnswer.status = .cancelled`；UI 对这类已有正文的回答显示小号 `（已暂停）` 后缀，正文为空的 cancelled 回答不进 UI。回前台后**不重放**旧任务，只处理重新收音后的新字幕。
- 所有时间注入可配置 `AutoAnswerPolicy(statementFlushDelay: 2.2, maxParagraphDuration: 25, maxParagraphChars: 900, contextCount: 4)`，便于单元测试设 0.1 秒。测试里避免真的 sleep 25 秒，使用可控 clock 或直接调用 flush/advance 逻辑。

### 5.5 回答队列与生成

`AnswerJobQueue` + `AnswerPipeline`：

- 单 worker；同一时刻只允许一个 LLM 流式请求。
- 队列优先顺序：`question` 先于 `statement`，同类 FIFO。
- **不抢占**正在流式生成的回答（避免半句话残留）；新问题在当前回答完成后立刻开始，排在所有未开始陈述之前。
- 队列修剪：pending 中的 `statement` 最多保留 2 个（最新的两个）；入队新 statement 导致超过时，丢弃最旧的 statement 并把它对应 `AIAnswer.status` 置为 `.cancelled` 或不创建 UI 条目。`question` 永不丢。
- 每个 job 开始执行时：
  1. 取得（或创建）`AIAnswer` 并置 `.streaming`；
  2. `PreparedRetriever.retrieve(queryEnglish: targetEnglish, queryChinese: targetChinese)` → `[KnowledgeHit]`；
  3. `AnswerPromptBuilder` 生成本次 `ChatRequest`（messages）；
  4. `LLMClient.stream(messages)` 逐 delta 给 `AnswerTagParser`；
  5. 每次 parser 更新后，只把 `chinese` / `english` / `mode` / `sourceTitles` 写回同一个 `AIAnswer`；
  6. 流结束：`.completed`；解析失败/空响应：`.failed` 并写简短中文错误；取消：`.cancelled`；可重试错误按 03 的规则重试一次。
- 生成回答时只允许更新 answers 中同 id 的项，不碰 captions。
- 单个 statement 失败/取消不影响队列下一个任务。
- 测试要求：注入 mock LLM client 与 mock retriever，不访问网络；断言队列顺序、丢弃策略、状态转换。

> 是否把完成后的回答归档到磁盘属于 P1。P0 至少在当前进程里保存最近回答；退出/重启丢失可接受。若实现归档，用原子写并在成功/失败时追加，不要把每个流式 token 都写盘。

## 6. UI 状态边界

- `AppModel`（`@MainActor @Observable`）：
  - `enum AppMode { case setup(SetupRoute), runtime, settingsFromRuntime }`
  - 持有 `AppConfigStore`、`KeychainStore`、`KnowledgeStore`、`AutoSessionCoordinator`、`SpeechTranslationEngine`、`AudioCaptureService`、`LLMClient`。
  - 处理 `scenePhase`：active → 若 `setupCompleted` 且 `mode == .runtime`，`coordinator.resumeIfNeeded()`；background/inactive → `coordinator.suspendForBackground()`。
  - 只在 runtime 根视图时设置 idleTimerDisabled；离开 runtime 取消。
- `RootView`：
  ```swift
  switch model.mode {
  case .setup: SetupFlowView()
  case .runtime: SubtitleStageView()
  case .settingsFromRuntime: SettingsHomeView(isOverlay: true)
  }
  ```
  运行态根视图直接是 `SubtitleStageView`，**没有 NavigationStack/TabView/工具栏**；设置态才使用 NavigationStack。
- `SubtitleStageView` 只读 coordinator 的数组并调用 display formatter；不要在视图 `body` 里做检索/网络/解析。

### 6.1 自动进入运行态

`AppModel.bootstrap()`（App init 或 `.task` 内调用一次）：

1. 从 Keychain、UserDefaults、Application Support 加载配置与知识库；
2. 判断 setupCompleted 和必要配置/权限：
   - 不可用 → `.setup(route: 需要补全的步骤)`；
   - 可用 → `.runtime`，并让 coordinator 尽快 `startIfNeeded()`。
3. 冷启动后直接是 runtime 全屏；不要先显示设置再闪切。加载期间可显示纯色空舞台。

### 6.2 首次设置

`SetupFlowView` 负责所有需要交互的表单。最后一步写入 `setupCompleted = true` 并调用 `model.enterRuntime()`。测试模式或预览可跳过 Key 输入吗？**不可以**：真实引擎必须要求配置完整；只有 DEBUG 的 Mock 模式可免密运行，并且要在画面上有 `演示模式` 标识，且不进入正式流程。

## 7. 错误、重试与恢复

分三类处理，不要把字幕错误和回答错误混为一谈：

### 7.1 可自动恢复的瞬时错误

- 网络断开、DNS 超时、WebSocket close、HTTP 5xx、429、LLM socket ended unexpectedly：
  - 指数退避 + 抖动，0.5s → 1s → 2s → 4s → 8s → 最大 10s；
  - 字幕连接的 `runtimeNotice` 显示「正在恢复字幕连接…」，成功即清空；
  - 回答连接的通知显示在右栏/同一 notice；成功后清空；
  - 不弹窗、不要求点击；
  - 与 App 生命周期暂停互斥：用户主动切后台时取消重试。

### 7.2 配置/认证错误

- 讯飞鉴权失败（401/403 或业务 auth 错误）：
  - 不无限快速重连；显示「讯飞鉴权失败，请重新设置」纯文字提示；
  - 停止字幕重连，等待用户通过隐藏手势进入设置修改；
  - captions 已有内容保留，不清屏。
- LLM 401/403/402（余额不足）/404（模型或地址错误）：
  - 显示不暴露密钥的中文说明（如「AI 服务鉴权失败」）；
  - 暂停后续 AI 任务并清空未开始的 pending statements，保留字幕；问题任务也失败提示，不反复刷请求；
  - 通过隐藏手势进设置修改后回到 runtime 重新开始。
- 麦克风权限被撤销：进入设置页提示；runtime 不在无权限时反复尝试。

### 7.3 输入错误

- 讯飞返回业务错误码：日志记录 code/sid/message（不含密钥），对用户显示简短说明；
- 不能识别的 JSON 帧：忽略并记录，不让 WebSocket 循环崩溃；
- LLM 输出不符合标签协议：用容错 parser（见 05），绝不崩溃。

### 7.4 重连不要重复回答

- 重新连接讯飞后 provider 会给新字幕新 id；旧的 final 不能重新 ingest。
- 如果 iFlytek 自己重发了相同的 `sid/sn`，adapter 应去重。
- LLM 的 transient 错误重试同一个 job 时，**复用同一个 AIAnswer.id 并在重试前清空正文**，不要创建第二个回答卡。

## 8. 并发和性能约定

- 音频 tap 回调不执行网络、JSON 编解码、文件 I/O、UI 更新或日志格式化（可以极轻量计数）。
- `AudioCaptureService` 用专用串行队列处理 AVAudioConverter 和 40ms 分包；向 async 消费端用 `AsyncStream` 的 bufferingNewest(XX) 或 ring buffer 限制积压。
- 讯飞发送队列最多允许约 1.5 秒未发送音频（约 37 个 40ms chunk）。超限时丢最旧 chunk，保持低延迟，并暂时显示「网络稍慢，正在追赶…」。不要在重连后把几十秒旧音频一次性灌入。
- 所有 `@Published`/`@Observable` 状态更新在主 actor。engine 的 `AsyncStream` 消费用 `Task { @MainActor in ... }` 或协调器本身 MainActor。
- 不在 MainActor 上跑音频转换、HMAC 计算之外的重计算；BM25/向量检索数据量通常小，可在后台 actor 算完回主 actor。NLEmbedding 生成的 embedding 不保证线程安全，SemanticIndex 用自己的 actor/串行队列保护。
- 内存控制：captions/answers 只保留屏幕需要 + 最近 50 条用于调试/可选历史；BM25 索引可重建；不要在内存里保留原始音频 buffer 超过 2 秒。
- 单元测试必须能在没有网络、没有麦克风、没有钥匙串的模拟器环境运行（除明确标为 integration 的测试）。

## 9. 配置、密钥与持久化

### 9.1 Keychain

`KeychainStore` 使用 `kSecClassGenericPassword`，service 固定为 `com.jingyi.ipad`，account：

- `xunfei.appId`（AppID 本身不算高敏，但也放同一处）
- `xunfei.apiKey`
- `xunfei.apiSecret`
- `llm.apiKey`

安全属性：`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`（App 运行时候需要；不要同步到 iCloud）。更新用 `SecItemUpdate`/先删后加；读取失败区分 not found 与 error。任何 UI 错误文本、OSLog、崩溃日志不得包含密钥。不要将 Keychain 包在会打印完整对象的 `CustomStringConvertible` 里。

**重装与残留旧值（R8 决定）**：Keychain 在删除 App 后仍可能保留旧凭证。不要在每次启动或每次进入设置时自动清空 Keychain；但在 `setupCompleted == false` 的首次设置向导中，如果读取到旧 Keychain 值，不得静默沿用——显示「发现本机钥匙串里有之前保存的凭证」，提供「使用这些凭证继续」和「清除旧凭证并重新填写」两个显式选项。设置页始终提供「清除全部密钥」按钮，确认后删除四个 Keychain 项。正常已配置启动（`setupCompleted == true`）照常读取 Keychain，不清空。

> 公开上架时不能把讯飞 APISecret 或统一的大模型 Key 打进客户端；个人自用和 TestFlight 测试由设置者自己填。想商业化时加一个最小的服务端令牌/代理（本规范不实现）。

### 9.2 非机密配置

UserDefaults 或 Application Support JSON：

```json
{
  "schemaVersion": 1,
  "setupCompleted": true,
  "xunfei": { "endpoint": "wss://ws-api.xf-yun.com/v1/private/simult_interpretation" },
  "llm": { "baseURL": "https://api.deepseek.com", "model": "deepseek-chat" },
  "policy": { "statementFlushDelay": 2.2, "maxParagraphDuration": 25, "maxParagraphChars": 900, "contextCount": 4 },
  "display": { "theme": "paper", "fontScale": "standard", "showSourceTitle": true },
  "autoAnswer": { "questions": true, "statements": true }
}
```

`autoAnswer.questions/statements` 是设置项预留：用户已同意全部开启，默认 true；不要把它们放到运行界面。

### 9.3 本地文件

Application Support 下建 `JingYi/`：

```text
JingYi/config.json
JingYi/knowledge/documents.json      # 导入后的原始文档模型
JingYi/knowledge/index-cache.json    # 可选：chunk/BM25/embedding 缓存
JingYi/history/…                     # P1；本次会话历史
```

写入用 `.atomic`；损坏时能回退为空并记录错误，不要崩溃。导入文件必须先复制到沙盒，不能长期依赖 fileProvider 的 security-scoped URL。

## 10. App 入口与依赖注入

- `JingYiApp` 创建唯一 `AppModel`。为了预览/测试，用协议或初始化参数注入 engine、LLM、retriever；正式 build 用真实实现。不要把测试替身通过隐藏按钮暴露给使用者。
- `AutoSessionCoordinator` 不直接创建 `XunfeiTranslationEngine`、`LLMClient`；从 AppModel 接收依赖，便于 mock。
- App 内不能出现 `AVSpeechSynthesizer`、`AVAudioPlayer`、`AVAudioPCMBuffer` 输出到 output node 的调用。代码审查可以 grep 这些符号确认。
- Info.plist 必需 key：
  - `NSMicrophoneUsageDescription`：中文用途说明（「静译需要使用麦克风，将英文讲话实时转为屏幕字幕。不会保存录音，也不会播放声音。」）
  - 不需要 `NSSpeechRecognitionUsageDescription`（未使用 Speech 框架）
  - `UISupportedInterfaceOrientations~ipad` 包含 portrait、landscapeLeft、landscapeRight；P0 支持横竖屏，横屏优先
  - 不设置后台音频 mode（`UIBackgroundModes` 不包含 audio）
  - 若设置 `UIRequiresFullScreen`，在 README 说明；验证在目标 iPadOS 上全屏布局正常
- `PrivacyInfo.xcprivacy` 至少声明实际用到的 required-reason API（如 UserDefaults，reason `CA92.1`）；不要伪造没有用到的 API。

## 11. 实现顺序（与 06 的验收门对应）

1. 工程骨架、领域模型、纯逻辑（QuestionDetector、AnswerTagParser、SSEDecoder 等）和测试；
2. 音频采集 + 讯飞 adapter + Mock 引擎字幕 UI；
3. DeepSeek 客户端 + 段落聚合 + 回答队列 + 回答 UI；
4. 备课库导入/索引/检索 + Prompt 接入 + 来源标签；
5. 设置向导、Keychain、全屏自动运行、生命周期、错误恢复、Mock 演示模式；
6. 真机联调所需的诊断/日志/README；不在本机可验证的项目明确列出来。

任何阶段不要为了跑通演示把其他阶段替换成假数据后忘记标注；Mock 只能在 DEBUG/测试 target。
