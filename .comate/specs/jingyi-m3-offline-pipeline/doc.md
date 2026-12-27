# 静译 iPad · M3 离线阶段（回答队列/管线、LLMClient、聚合器接入、AIAnswerColumn、Mock 演示链）

日期：2026-12-27
范围：用户指定的 M3 离线阶段；**不接真实讯飞、不接真实 DeepSeek（无真实 Key）、不做 M4 检索/备课优先、不做 M5 设置/Keychain、不做真机验收**；不把 M1/M2 真机或真实接口项标为通过。
前置事实：`fb41bfc` 的 Codemagic 构建已确认 `** TEST SUCCEEDED **`（字号功能自动化验证通过，人工视觉验收仍为待验证）；当前 HEAD 为 `a029457`，测试方法 268、Swift 文件 51；Codemagic 环境为 macOS + Xcode 16.4 + iPad Pro 11-inch (M4) 模拟器。

## 1. 需求

1. **AnswerJobQueue / AnswerPipeline**（docs/02 §5.5）：
   - 单 worker：同一时刻只允许一个 LLM 流式请求；
   - `question` 优先于 `statement`，同类 FIFO；不抢占正在 streaming 的回答；
   - pending `statement` 最多保留 2 个（最新的两个），超出丢弃最旧并把对应 `AIAnswer` 标 `.cancelled`（空正文不显示）；`question` 永不丢弃；
   - 切后台：取消所有未开始任务与当前 streaming 任务，保留已显示正文，状态 `.cancelled`；回前台不重放旧任务；
   - 每个 job 执行：`AnswerPromptBuilder` → `LLMClient.stream` → 逐 delta 喂 `AnswerTagParser` → 写回同一个 `AIAnswer`；完成 `finish(validSourceIDs:titles:)`；空回答/错误映射中文提示；可重试错误（429/5xx/网络）重试一次，复用同一 `AIAnswer.id` 并在重试前清空正文；401/403/402/404/配置错误不重试、进入暂停态且不再刷请求，但字幕管线不受影响。
2. **OpenAI 兼容流式 LLMClient（真实 SSE 解析）** + **MockLLMClient（仅 DEBUG/测试）**（docs/03 §3）：
   - `LLMClient` 协议：`func stream(messages: [ChatMessage]) -> AsyncThrowingStream<String, Error>`；
   - `OpenAICompatibleLLMClient`：`URLSession.bytes(for:)` + 已有 `SSEDecoder`（`[DONE]`、无 `[DONE]` EOF、非流式 JSON 回退、SSE 错误帧）；请求体 `model/messages/stream:true/temperature:0.2/max_tokens:800`；头 `Authorization: Bearer …`、`Content-Type: application/json`、`Accept: text/event-stream`；`timeoutIntervalForRequest = 60`、`timeoutIntervalForResource = 600`；HTTP 非 2xx 读取 ≤64KB 错误体但只映射简短中文提示，不暴露原始响应/密钥；
   - `MockLLMClient`：按 prompt 的 TASK 与候选资料回放预置输出，覆盖 `prepared` / `mixed` / `general` 三种标签；可逐块（默认 5 字符）流式产出 `<use>…</use><sources>…</sources><zh>…</zh><en>…</en>`；记录请求供测试断言；不进入 Release。
3. **ParagraphAggregator 接入协调器**（docs/02 §5.3–5.4）：
   - 新增 `AutoSessionCoordinator`（`@MainActor @Observable`），取代 M2 的临时 `SubtitleStageModel`；
   - 问句 final 立即生成 question 任务（不等计时器，pending 陈述进入统一 context 且不单独回答）；陈述 final 等 2.2s，连续 final 重置计时；25s / 900 字符强制成段；
   - 字幕事件处理（upsert、final 不可变、`aggregator.ingest`、`onProposal` → `pipeline.enqueue`）全部同步完成，**不得 `await` AI**；AI 任务在独立 worker Task 中异步执行。
4. **AIAnswerColumn 流式展示列与来源标签**（docs/01 §3.1/3.3）：
   - 舞台改为双栏：横屏左右（字幕约 60% / 回答约 40%，1pt 8% 墨绿分隔线），竖屏上下（字幕约 55% / 回答约 45%）；
   - 字幕列 `LiveCaptionColumn`（最近 3 条、英文在上中文在下、旧句 0.6 透明度、自动滚底、不截断）；
   - 回答列 `AIAnswerColumn`（最近 3 条可见回答；来源标签 `备课资料` / `备课资料 + AI 补充` / `AI 综合回答`，`prepared`/`mixed` 且 `showSourceTitle` 语义下附 ` · 来源标题`；取消且有正文时小号 `（已暂停）`；失败显示简短错误行；无 `<use>` 等协议标签）；
   - **复用 `DisplayStyle` 的 `fontScale`**：中文回答 26pt、English answer 25pt、标签/状态 15pt 起（`≥15pt`）均走 `DisplayStyle.font(for: .chineseAnswer / .englishAnswer / .label / .status, scale:)`；字号变化时两栏都自动滚到底部；
   - 运行态仍无按钮、输入框、导航、状态栏、工具栏。
5. **Mock 完整演示链 + 单元测试**（docs/06 §2.2）：
   - DEBUG `RootView` 用 `MockTranslationEngine` + `MockLLMClient` + `AutoSessionCoordinator`：字幕（问句 + 两条陈述）→ 问句立即任务 → 2.2s 后陈述聚合任务 → Mock 回答流式上屏（`演示模式` 标识保留）；
   - 新增单元测试覆盖：队列顺序（question 优先/同类 FIFO/statement 最多 2）、单 worker（不抢占、并发数恒为 1）、失败不阻塞字幕、重试复用同 id、401 不重试且暂停、后台取消/恢复不重放、`fontScale` 在回答列生效、来源标签与 `（已暂停）`、Mock 演示链。
6. **验证与交付**：运行全部静态校验；提交并推送一次；由用户在 Codemagic 手动新构建，确认 268+ 新测试 `TEST SUCCEEDED`；报告实际结果、日志计数与未验证项。**不开始 M4/M5**；真实 DeepSeek 测试连接、真实讯飞、真机音频、人工视觉验收保持「待验证」。

## 2. 架构与技术方案

```text
TranslationEngineEvent(.caption)
        │  AutoSessionCoordinator.handle(_:)（同步，@MainActor）
        ▼
captions upsert（final 不可变） ── final 且首次 ──► ParagraphAggregator.ingest（同步）
                                                          │ onProposal（同步）
                                                          ▼
                                           AutoSessionCoordinator.handle(proposal)
                                           （用 captions 解析 contextCaptionIDs）
                                                          │ pipeline.enqueue(job)（同步）
                                                          ▼
                    AnswerPipeline：answers 追加 .queued、AnswerJobQueue 入队/裁剪、启动 worker Task
                                                          │（异步，单 worker）
                                                          ▼
                    dequeue → AnswerPromptBuilder.build → LLMClient.stream
                          → for try await delta → AnswerTagParser.ingest → 更新 answers 同 id
                          → parser.finish(validSourceIDs:titles:) → .completed / .failed / .cancelled
                                                          │（@Observable）
                                                          ▼
                    SubtitleStageView → AIAnswerColumn（DisplayStyle.font × displaySettings.fontScale）
```

设计决定（M3 自主选择并记录理由）：
- **用 `AutoSessionCoordinator` 取代 `SubtitleStageModel`**：docs/02 §5 指定运行态核心为 `AutoSessionCoordinator`；M2 的 `SubtitleStageModel` 是临时舞台模型，继续保留会形成两套字幕状态。把其 7 个测试移植为 `AutoSessionCoordinatorTests` 同名方法，覆盖不减少；删除 `SubtitleStageModel.swift` / `SubtitleStageModelTests.swift`，并同步更新 M2/display 静态脚本断言。
- **Pipeline 采用 `@MainActor @Observable` 类 + 单个 `Task { @MainActor … }` worker**：所有状态变更都在主 actor，SwiftUI 直接观察；`for try await` 在网络等待处挂起，不阻塞主 actor 与其他字幕事件；单 worker 用 `workerTask` + `workerGeneration` 保证不并发、不被已取消的旧 worker 覆盖新状态。
- **候选资料以闭包注入**：`candidatesProvider: @MainActor (AnswerJob) -> [KnowledgeHit]`，M3 默认 `{ _ in [] }`（全部 `general`）；M4 接入 `PreparedRetriever` 时只替换闭包，不改 Pipeline。
- **真实 `LLMClient` 用 `URLSession.bytes(for:)` + `bytes.lines`**：每行补 `"\n"` 喂给已验收的 `SSEDecoder`（保留 `[DONE]`、非流式 JSON、SSE 错误帧、CRLF 处理）；`URLSession` 可注入以便测试用 `URLProtocol` 桩，不访问真实网络。
- **来源标签为纯函数** `AnswerPresentation`（放 Domain），UI 只渲染字符串，便于纯逻辑测试。
- **`AIAnswer` 不新增存储字段**：`（已暂停）`、错误行、可见性均由 `status + 正文 + errorMessage` 推导。

## 3. 受影响文件

| 绝对路径 | 类型 | 内容 |
|---|---|---|
| `C:\Users\15986\ComateProjects\面试软件\JingYi\AI\LLMClient.swift` | 新增 | `LLMConfiguration`、`LLMChatRequest`、`LLMClientError`（映射/重试/中文提示）、`LLMRequestBuilder`、`LLMClient` 协议、`OpenAICompatibleLLMClient` |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\AI\MockLLMClient.swift` | 新增（`#if DEBUG`） | `MockLLMClient`：prepared/mixed/general 预置输出、分块流式、记录请求、可注入 sleep/chunk |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\AI\AnswerJobQueue.swift` | 新增 | `AnswerJob`、`AnswerJobQueue`（question 优先、statement 最多 2、removeAll/removePendingStatements） |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\AI\AnswerPipeline.swift` | 新增 | `@MainActor @Observable AnswerPipeline`：单 worker、重试一次、取消/暂停、`visibleAnswers` |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\Domain\AnswerPresentation.swift` | 新增 | 来源标签、`（已暂停）`、错误行、可见性纯函数 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\Session\AutoSessionCoordinator.swift` | 新增 | `@MainActor @Observable` 运行态协调器：字幕 upsert、聚合器、pipeline、start/suspend/resume/reset |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\UI\Runtime\LiveCaptionColumn.swift` | 新增 | 字幕列（最近 3 条、共享样式、自动换行/滚底、无控件） |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\UI\Runtime\AIAnswerColumn.swift` | 新增 | 回答列（最近 3 条、来源标签、`（已暂停）`、错误行、共享样式、自动换行/滚底、无控件） |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\UI\Runtime\SubtitleStageView.swift` | 修改 | 改为 `coordinator` + `displaySettings`；横屏 HStack 60/40、竖屏 VStack 55/45；保留演示模式/状态提示/隐藏系统 UI |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\UI\Runtime\SubtitleStageModel.swift` | 删除 | 被 `AutoSessionCoordinator` 取代 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\App\RootView.swift` | 修改 | DEBUG 演示改为 `AutoSessionCoordinator(engine: MockTranslationEngine, llmClient: MockLLMClient, isDemo: true)`；保留 `-showDisplaySettings` 与 Release 占位 |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\SubtitleStageModelTests.swift` | 删除 | 移植为 `AutoSessionCoordinatorTests` |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\AutoSessionCoordinatorTests.swift` | 新增 | 移植 7 个舞台测试 + M3 协调器测试（立即任务/2.2s/强制成段/去重/context/后台取消恢复/失败不阻塞/Mock 演示链） |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\AnswerJobQueueTests.swift` | 新增 | 队列顺序、statement 裁剪、question 永不丢、removeAll/removePendingStatements |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\LLMClientTests.swift` | 新增 | 请求构造/头/体、错误映射与重试矩阵、URLProtocol 桩测试真实客户端 SSE/非流式/401/429 |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\AnswerPipelineTests.swift` | 新增 | 单 worker/不抢占/裁剪/重试同 id/401 暂停/空回答/取消保留正文/不重放/候选与来源标题/流式部分更新 |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\MockLLMClientTests.swift` | 新增（`#if DEBUG`） | 三种标签输出、分块重组、请求记录、与 `AnswerTagParser` 联调 |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\AnswerPresentationTests.swift` | 新增 | 标签/标题/`（已暂停）`/错误行/可见性/回答列字号角色 × scale |
| `C:\Users\15986\ComateProjects\面试软件\.comate\specs\jingyi-m3-offline-pipeline\*` | 新增 | 本 doc / tasks / summary / verify_static.py |
| 既有静态脚本（M0/M1/rework/M2/display） | 修改 | 允许 `URLSession` 仅出现在 `JingYi/AI/LLMClient.swift`；适配 `AutoSessionCoordinator` 与新舞台/列文件；继续禁止 Speech/WebSocket/播放/TTS/真实密钥 |
| `C:\Users\15986\ComateProjects\面试软件\README.md` | 修改 | M3 进度、文件树、测试总数、静态校验项数、验证矩阵、未验证项 |

不修改：`.github/workflows/ios-test.yml`、`codemagic.yaml`、v1.2 规格与 samples、`JingYi/Audio/*`、`JingYi/Engines/Xunfei/*`、M1 纯逻辑模块行为。

## 4. 实现细节

### 4.1 `LLMClient.swift`

```swift
struct LLMConfiguration: Equatable, Sendable {
    var baseURL: String
    var model: String
    var apiKey: String
    var temperature: Double
    var maxTokens: Int
    /// 仅 DEBUG 本地 mock server 使用；正式配置必须为 false（只允许 https）。
    var allowInsecureHTTP: Bool

    static let defaultBaseURL = "https://api.deepseek.com"
    static let defaultModel = "deepseek-chat"

    init(baseURL: String = LLMConfiguration.defaultBaseURL,
         model: String = LLMConfiguration.defaultModel,
         apiKey: String,
         temperature: Double = 0.2,
         maxTokens: Int = 800,
         allowInsecureHTTP: Bool = false) { … }

    /// 不含 apiKey，禁止把密钥写进日志/错误文本。
    var redactedDescription: String { "\(model) @ \(baseURL)" }
}

struct LLMChatRequest: Encodable, Equatable, Sendable {
    let model: String
    let messages: [ChatMessage]
    let stream: Bool          // 固定 true
    let temperature: Double
    let maxTokens: Int        // CodingKeys: max_tokens

    enum CodingKeys: String, CodingKey { case model, messages, stream, temperature, maxTokens = "max_tokens" }
}

enum LLMClientError: Error, Equatable, LocalizedError {
    case configuration(String)   // 非重试；如 "AI 服务地址必须使用 https…"
    case authentication          // 401/403
    case insufficientBalance     // 402
    case notFound                // 404
    case rateLimited             // 429
    case server(status: Int)     // 5xx 及其他非 2xx
    case transport(String)       // 网络/DNS/超时/连接中断
    case invalidResponse
    case streamError(String)     // SSE 流内 {"error":…}
    case emptyResponse           // finish 后无正文
    case cancelled               // Task 取消 / URLError.cancelled

    var isRetryable: Bool {
        switch self {
        case .rateLimited, .server, .transport: return true
        default: return false
        }
    }

    /// 暂停后续 AI 任务、需要用户改配置的错误（docs/02 §7.2）。
    var isConfigurationPause: Bool {
        switch self {
        case .authentication, .insufficientBalance, .notFound, .configuration: return true
        default: return false
        }
    }

    /// 面向使用者的简短中文提示；不包含服务端原文、响应体、密钥。
    var userMessage: String {
        switch self {
        case .configuration(let message): return message
        case .authentication: return "AI 服务鉴权失败，请检查设置"
        case .insufficientBalance: return "AI 服务余额不足"
        case .notFound: return "AI 地址或模型不存在"
        case .rateLimited: return "AI 服务繁忙，请稍后再试"
        case .server: return "AI 服务暂时不可用"
        case .transport: return "AI 回答连接中断"
        case .invalidResponse: return "AI 服务返回异常"
        case .streamError: return "AI 服务返回错误"
        case .emptyResponse: return "AI 返回了空回答"
        case .cancelled: return "AI 回答已取消"
        }
    }

    /// 纯函数：HTTP 状态 → 错误（不读取 body 内容进错误，避免泄漏）。
    static func mapHTTPStatus(_ status: Int) -> LLMClientError {
        switch status {
        case 401, 403: return .authentication
        case 402: return .insufficientBalance
        case 404: return .notFound
        case 429: return .rateLimited
        case 500...599: return .server(status: status)
        default: return .server(status: status)
        }
    }

    /// 纯函数：URLSession/URLError → 错误。
    static func mapTransportError(_ error: Error) -> LLMClientError {
        if error is CancellationError { return .cancelled }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .cancelled: return .cancelled
            case .timedOut, .networkConnectionLost, .notConnectedToInternet,
                 .cannotConnectToHost, .dnsLookupFailed, .cannotFindHost,
                 .internationalRoamingOff, .dataNotAllowed:
                return .transport("网络连接中断")
            default: return .transport("AI 请求失败")
            }
        }
        return .transport("AI 请求失败")
    }
}

/// 纯函数请求构造（可单测）。
enum LLMRequestBuilder {
    static let requestTimeout: TimeInterval = 60
    static let resourceTimeout: TimeInterval = 600
    static let maxErrorBodyBytes = 65_536

    static func makeRequest(configuration: LLMConfiguration, messages: [ChatMessage]) throws -> URLRequest {
        let url = try LLMURLNormalizer.chatCompletionsURL(
            from: configuration.baseURL,
            allowInsecureHTTP: configuration.allowInsecureHTTP
        )
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = requestTimeout
        request.setValue("Bearer \(configuration.apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        let body = LLMChatRequest(
            model: configuration.model,
            messages: messages,
            stream: true,
            temperature: configuration.temperature,
            maxTokens: configuration.maxTokens
        )
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }
}

protocol LLMClient: AnyObject {
    func stream(messages: [ChatMessage]) -> AsyncThrowingStream<String, Error>
}

/// OpenAI 兼容 Chat Completions 流式客户端（docs/03 §3）。不访问真实网络时用 URLProtocol 桩测试。
final class OpenAICompatibleLLMClient: LLMClient {
    private let configuration: LLMConfiguration
    private let session: URLSession

    init(configuration: LLMConfiguration, session: URLSession? = nil) {
        self.configuration = configuration
        if let session { self.session = session } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = LLMRequestBuilder.requestTimeout
            config.timeoutIntervalForResource = LLMRequestBuilder.resourceTimeout
            self.session = URLSession(configuration: config)
        }
    }

    func stream(messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let request = try LLMRequestBuilder.makeRequest(configuration: configuration, messages: messages)
                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else {
                        continuation.finish(throwing: LLMClientError.invalidResponse); return
                    }
                    guard (200...299).contains(http.statusCode) else {
                        // 有上限读取错误体（≤64KB），但不把原文放进错误/UI/日志。
                        var collected = Data(); collected.reserveCapacity(1024)
                        for try await byte in bytes {
                            if collected.count >= LLMRequestBuilder.maxErrorBodyBytes { break }
                            collected.append(byte)
                        }
                        continuation.finish(throwing: LLMClientError.mapHTTPStatus(http.statusCode)); return
                    }
                    let contentType = http.value(forHTTPHeaderField: "Content-Type")
                    var decoder = SSEDecoder(contentType: contentType)
                    for try await line in bytes.lines {
                        if Task.isCancelled { throw CancellationError() }
                        let events = decoder.consume(line + "\n")
                        if finishIfNeeded(events, continuation: continuation) { return }
                    }
                    if Task.isCancelled { throw CancellationError() }
                    if finishIfNeeded(decoder.finish(), continuation: continuation) { return }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: LLMClientError.cancelled)
                } catch let error as LLMClientError {
                    continuation.finish(throwing: error)
                } catch {
                    continuation.finish(throwing: LLMClientError.mapTransportError(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// 返回 true 表示已结束（done / 错误帧）。
    private func finishIfNeeded(
        _ events: [SSEEvent],
        continuation: AsyncThrowingStream<String, Error>.Continuation
    ) -> Bool {
        for event in events {
            switch event {
            case .delta(let text): continuation.yield(text)
            case .serverError(let message): continuation.finish(throwing: LLMClientError.streamError(message)); return true
            case .done: continuation.finish(); return true
            }
        }
        return false
    }
}
```

### 4.2 `MockLLMClient.swift`（`#if DEBUG` 包裹整个文件）

```swift
#if DEBUG
import Foundation

/// 仅 DEBUG / 单元测试使用的 Mock 回答客户端（docs/03 §4）。
final class MockLLMClient: LLMClient {
    enum Mode: Equatable, Sendable { case automatic, fixed(String) }

    private let mode: Mode
    private let chunkSize: Int
    private let chunkDelay: TimeInterval
    private let sleep: @Sendable (TimeInterval) async -> Void
    private let lock = NSLock()
    private var recordedRequests: [[ChatMessage]] = []

    var requests: [[ChatMessage]] { lock.lock(); defer { lock.unlock() }; return recordedRequests }

    init(mode: Mode = .automatic,
         chunkSize: Int = 5,
         chunkDelay: TimeInterval = 0.04,
         sleep: @escaping @Sendable (TimeInterval) async -> Void = MockLLMClient.defaultSleep) { … }

    static let defaultSleep: @Sendable (TimeInterval) async -> Void = { … try? await Task.sleep(…) }

    /// 预置输出：prepared（问句 + 候选含 mitosis）、mixed（问句 + 候选含 ATP）、否则 general（问句/陈述各一套）。
    static func scriptedAnswer(for messages: [ChatMessage]) -> String {
        let user = messages.last(where: { $0.role == .user })?.content ?? ""
        let hasCandidate = user.contains("[P")
        if user.contains("TASK: QUESTION"), hasCandidate, user.contains("mitosis") || user.contains("Mitosis") || user.contains("有丝分裂") {
            return "<use>prepared</use>\n<sources>P1</sources>\n<zh>有丝分裂产生两个遗传信息相同的体细胞；减数分裂产生四个染色体数目减半的生殖细胞。</zh>\n<en>Mitosis produces two genetically identical body cells, while meiosis produces four gametes with half the chromosome number.</en>"
        }
        if user.contains("TASK: QUESTION"), hasCandidate, user.contains("ATP") {
            return "<use>mixed</use>\n<sources>P1</sources>\n<zh>ATP 是细胞的主要能量货币，细胞用它驱动主动运输、肌肉收缩和许多合成反应。</zh>\n<en>ATP is the cell's main energy currency, used to power active transport, muscle contraction, and many synthesis reactions.</en>"
        }
        if user.contains("TASK: QUESTION") {
            return "<use>general</use>\n<sources>none</sources>\n<zh>睡眠帮助大脑巩固记忆：海马体会在慢波睡眠期间重放白天的活动模式，把短期信息转入长期记忆。</zh>\n<en>Sleep helps the brain consolidate memories: during slow-wave sleep, the hippocampus replays daytime activity patterns to move information into long-term memory.</en>"
        }
        return "<use>general</use>\n<sources>none</sources>\n<zh>要点：睡眠并非被动休息，它通过重放与整合强化刚学到的信息。</zh>\n<en>Key point: sleep is not passive rest; it strengthens newly learned information through replay and consolidation.</en>"
    }

    func stream(messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
        lock.lock(); recordedRequests.append(messages); lock.unlock()
        let answer: String
        switch mode {
        case .automatic: answer = Self.scriptedAnswer(for: messages)
        case .fixed(let text): answer = text
        }
        let chunks = Self.chunked(answer, size: max(1, chunkSize))
        return AsyncThrowingStream { continuation in
            let task = Task {
                for chunk in chunks {
                    if Task.isCancelled { continuation.finish(throwing: LLMClientError.cancelled); return }
                    await sleep(chunkDelay)
                    if Task.isCancelled { continuation.finish(throwing: LLMClientError.cancelled); return }
                    continuation.yield(chunk)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func chunked(_ text: String, size: Int) -> [String] { …按 Character 每 size 个切块… }
}
#endif
```

### 4.3 `AnswerJobQueue.swift`

```swift
struct AnswerJob: Sendable, Equatable {
    let id: UUID               // 与 AIAnswer.id 相同
    let kind: AnswerKind
    let targetEnglish: String
    let targetChinese: String
    let context: [ContextCaption]
    let anchorCaptionIDs: [UUID]
    let createdAt: Date
}

struct AnswerJobQueue: Sendable {
    static let maxPendingStatements = 2

    private(set) var pending: [AnswerJob] = []

    var pendingCount: Int { pending.count }
    var pendingQuestionCount: Int { pending.filter { $0.kind == .question }.count }
    var pendingStatementCount: Int { pending.filter { $0.kind == .statement }.count }

    /// 入队；若 pending 陈述超过 2 个，丢弃最旧的陈述并返回（由 pipeline 标 `.cancelled`）。question 永不丢。
    mutating func enqueue(_ job: AnswerJob) -> [AnswerJob] {
        pending.append(job)
        guard job.kind == .statement else { return [] }
        var dropped: [AnswerJob] = []
        while pending.filter({ $0.kind == .statement }).count > Self.maxPendingStatements {
            guard let index = pending.firstIndex(where: { $0.kind == .statement }) else { break }
            dropped.append(pending.remove(at: index))
        }
        return dropped
    }

    /// question 优先（同类 FIFO）；没有 question 时取最早 statement。
    mutating func dequeue() -> AnswerJob? {
        if let index = pending.firstIndex(where: { $0.kind == .question }) {
            return pending.remove(at: index)
        }
        guard !pending.isEmpty else { return nil }
        return pending.removeFirst()
    }

    /// 切后台：取出所有未开始任务（question + statement）。
    mutating func removeAll() -> [AnswerJob] {
        let all = pending
        pending.removeAll()
        return all
    }

    /// 配置/鉴权错误：只清空未开始的陈述，问题任务保留（由 pipeline 快速失败提示）。
    mutating func removePendingStatements() -> [AnswerJob] {
        let statements = pending.filter { $0.kind == .statement }
        pending.removeAll { $0.kind == .statement }
        return statements
    }
}
```

### 4.4 `AnswerPipeline.swift`

```swift
@MainActor
@Observable
final class AnswerPipeline {
    static let maxStoredAnswers = 50
    static let visibleAnswerLimit = 3

    @ObservationIgnored private let client: LLMClient
    @ObservationIgnored private let candidatesProvider: @MainActor (AnswerJob) -> [KnowledgeHit]
    @ObservationIgnored private let retryDelay: TimeInterval
    @ObservationIgnored private let sleep: @Sendable (TimeInterval) async -> Void
    @ObservationIgnored private var queue = AnswerJobQueue()
    @ObservationIgnored private var workerTask: Task<Void, Never>?
    @ObservationIgnored private var workerGeneration: UInt64 = 0

    private(set) var answers: [AIAnswer] = []
    private(set) var runningJobID: UUID?
    /// 401/403/402/404/配置错误后置位；新任务不再发请求，直接失败提示；reset()/resumeAfterConfigurationFix() 清除。
    private(set) var pausedErrorMessage: String?

    init(client: LLMClient,
         candidatesProvider: @escaping @MainActor (AnswerJob) -> [KnowledgeHit] = { _ in [] },
         retryDelay: TimeInterval = 1.0,
         sleep: @escaping @Sendable (TimeInterval) async -> Void = AnswerPipeline.defaultSleep) { … }

    static let defaultSleep: @Sendable (TimeInterval) async -> Void = { seconds in
        guard seconds > 0 else { return }
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    var visibleAnswers: [AIAnswer] {
        Array(answers.filter(AnswerPresentation.isVisible).suffix(Self.visibleAnswerLimit))
    }
    var pendingJobCount: Int { queue.pendingCount }
    var isWorking: Bool { workerTask != nil }

    /// 同步入队：创建 `.queued` AIAnswer、入队、裁剪旧 statement、按需启动 worker。不等待 LLM。
    func enqueue(_ job: AnswerJob) {
        if answerIndex(for: job.id) == nil {
            let answer = AIAnswer(
                id: job.id, kind: job.kind,
                targetEnglish: job.targetEnglish, targetChinese: job.targetChinese,
                status: .queued, createdAt: job.createdAt
            )
            answers.append(answer)
            if answers.count > Self.maxStoredAnswers {
                answers.removeFirst(answers.count - Self.maxStoredAnswers)
            }
        }
        let dropped = queue.enqueue(job)
        for droppedJob in dropped { markCancelled(droppedJob.id) }
        startWorkerIfNeeded()
    }

    /// 切后台：取消未开始任务 + 当前 streaming；保留已显示正文；不重放。
    func cancelAllForSuspend() {
        workerGeneration &+= 1
        workerTask?.cancel()
        workerTask = nil
        let pendingJobs = queue.removeAll()
        for job in pendingJobs { markCancelled(job.id) }
        if let runningID = runningJobID {
            markCancelled(runningID)
            runningJobID = nil
        }
    }

    func reset() {
        workerGeneration &+= 1
        workerTask?.cancel()
        workerTask = nil
        _ = queue.removeAll()
        runningJobID = nil
        pausedErrorMessage = nil
        answers.removeAll()
    }

    func resumeAfterConfigurationFix() {
        pausedErrorMessage = nil
    }

    // MARK: - Worker

    private func startWorkerIfNeeded() {
        guard workerTask == nil, !queue.pending.isEmpty else { return }
        workerGeneration &+= 1
        let generation = workerGeneration
        workerTask = Task { @MainActor [weak self] in
            await self?.runWorker(generation: generation)
        }
    }

    private func runWorker(generation: UInt64) async {
        while !Task.isCancelled, workerGeneration == generation, let job = queue.dequeue() {
            runningJobID = job.id
            await run(job)
            guard workerGeneration == generation else { return }
            runningJobID = nil
        }
        guard workerGeneration == generation else { return }
        runningJobID = nil
        workerTask = nil
    }

    private func run(_ job: AnswerJob) async {
        guard answerIndex(for: job.id) != nil else { return }
        if let pausedErrorMessage {
            markFailed(job.id, message: pausedErrorMessage)
            return
        }
        let candidates = candidatesProvider(job)
        let messages = AnswerPromptBuilder.build(AnswerPromptInput(
            kind: job.kind,
            targetEnglish: job.targetEnglish,
            targetChinese: job.targetChinese,
            context: job.context,
            candidates: candidates
        ))
        let validSourceIDs = Set(candidates.map(\.promptID))
        var titles: [String: String] = [:]
        for hit in candidates {
            let title = hit.chunk.itemTitle.flatMap { $0.isEmpty ? nil : $0 } ?? hit.chunk.documentTitle
            titles[hit.promptID] = title
        }

        var attempt = 0
        while true {
            if attempt > 0 {
                // 重试前清空正文，避免拼接两次输出；复用同一个 AIAnswer.id。
                clearBody(job.id)
            }
            setStreaming(job.id)
            var parser = AnswerTagParser()
            do {
                for try await delta in client.stream(messages: messages) {
                    if Task.isCancelled { throw LLMClientError.cancelled }
                    let parsed = parser.ingest(delta)
                    applyPartial(parsed, to: job.id)
                }
                if Task.isCancelled { throw LLMClientError.cancelled }
                let final = parser.finish(validSourceIDs: validSourceIDs, titles: titles)
                guard !final.chinese.isEmpty || !final.english.isEmpty else {
                    throw LLMClientError.emptyResponse
                }
                applyFinal(final, to: job.id)
                return
            } catch {
                let llmError = (error as? LLMClientError) ?? LLMClientError.mapTransportError(error)
                if Task.isCancelled || llmError == .cancelled {
                    markCancelled(job.id)   // 保留已显示正文；空正文则 UI 不可见
                    return
                }
                if llmError.isRetryable && attempt == 0 {
                    markFailed(job.id, message: "AI 回答暂时不可用，正在重试…")  // 保留已显示正文
                    attempt += 1
                    let jitter = retryDelay > 0 ? Double.random(in: 0...(retryDelay * 0.2)) : 0
                    await sleep(retryDelay + jitter)
                    if Task.isCancelled {
                        markCancelled(job.id)
                        return
                    }
                    continue
                }
                if llmError.isConfigurationPause {
                    pausedErrorMessage = llmError.userMessage
                    let dropped = queue.removePendingStatements()
                    for droppedJob in dropped { markCancelled(droppedJob.id) }
                }
                markFailed(job.id, message: llmError.userMessage)
                return
            }
        }
    }

    // MARK: - Answer mutations（只改 answers 中同 id 的项）

    private func answerIndex(for id: UUID) -> Int? { answers.firstIndex(where: { $0.id == id }) }

    private func setStreaming(_ id: UUID) {
        guard let index = answerIndex(for: id) else { return }
        answers[index].status = .streaming
        answers[index].errorMessage = nil
        answers[index].completedAt = nil
    }

    private func clearBody(_ id: UUID) {
        guard let index = answerIndex(for: id) else { return }
        answers[index].chinese = ""
        answers[index].english = ""
        answers[index].mode = nil
        answers[index].sourceTitles = []
        answers[index].errorMessage = nil
    }

    private func applyPartial(_ parsed: ParsedAnswer, to id: UUID) {
        guard let index = answerIndex(for: id) else { return }
        answers[index].chinese = parsed.chinese
        answers[index].english = parsed.english
        if let mode = parsed.mode { answers[index].mode = mode }
    }

    private func applyFinal(_ parsed: ParsedAnswer, to id: UUID) {
        guard let index = answerIndex(for: id) else { return }
        answers[index].chinese = parsed.chinese
        answers[index].english = parsed.english
        answers[index].mode = parsed.mode
        answers[index].sourceTitles = parsed.sourceTitles
        answers[index].status = .completed
        answers[index].errorMessage = nil
        answers[index].completedAt = Date()
    }

    private func markFailed(_ id: UUID, message: String) {
        guard let index = answerIndex(for: id) else { return }
        answers[index].status = .failed
        answers[index].errorMessage = message
        answers[index].completedAt = Date()
    }

    private func markCancelled(_ id: UUID) {
        guard let index = answerIndex(for: id) else { return }
        answers[index].status = .cancelled
        answers[index].errorMessage = nil
        answers[index].completedAt = Date()
    }
}
```

说明：
- `applyPartial` 只在 `parsed.mode != nil` 时写入 mode（nil 表示还没解析到 `<use>`，不覆盖）；`sourceTitles` 只在 `finish` 后写入，`general` 恒为空。
- 重试路径：第 1 次失败先标 `.failed` +「AI 回答暂时不可用，正在重试…」并保留已显示正文；等待后 `clearBody`、`setStreaming`、再请求；第 2 次失败直接 `.failed` + 映射后的中文提示。
- 取消路径：`cancelAllForSuspend()` 已把 running answer 标 `.cancelled` 且保留正文；被取消的 worker 在 catch/`Task.isCancelled` 中再次 `markCancelled` 幂等；`workerGeneration` 防止旧 worker 清掉新 worker 的 `workerTask`。
- 失败/取消不会抛出到协调器，不影响字幕事件处理。

### 4.5 `AnswerPresentation.swift`

```swift
enum AnswerPresentation {
    static let pausedSuffix = "（已暂停）"
    static let preparedLabel = "备课资料"
    static let mixedLabel = "备课资料 + AI 补充"
    static let generalLabel = "AI 综合回答"

    /// mode == nil 时返回 nil（UI 不显示标签）；general 不显示来源标题。
    static func sourceLabel(mode: AnswerSourceMode?, sourceTitles: [String]) -> String? {
        switch mode {
        case .none:
            return nil
        case .some(.prepared), .some(.mixed):
            let base = mode == .prepared ? preparedLabel : mixedLabel
            guard let title = sourceTitles.first?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else {
                return base
            }
            return base + " · " + title
        case .some(.general):
            return generalLabel
        }
    }

    /// 仅 cancelled 且已有正文时显示 `（已暂停）`；空正文 cancelled 不显示卡片。
    static func pausedSuffix(for answer: AIAnswer) -> String? {
        guard answer.status == .cancelled, hasBody(answer) else { return nil }
        return pausedSuffix
    }

    /// failed 时显示简短错误行（不弹窗、不显示原始响应）。
    static func errorText(for answer: AIAnswer) -> String? {
        guard answer.status == .failed, let message = answer.errorMessage, !message.isEmpty else { return nil }
        return message
    }

    /// 右栏可见性：queued 不显示；cancelled 且无正文不显示；其余（streaming/completed/failed）显示。
    static func isVisible(_ answer: AIAnswer) -> Bool {
        switch answer.status {
        case .queued: return false
        case .cancelled: return hasBody(answer) || (answer.errorMessage?.isEmpty == false)
        default: return true
        }
    }

    static func hasBody(_ answer: AIAnswer) -> Bool {
        !answer.chinese.isEmpty || !answer.english.isEmpty
    }
}
```

### 4.6 `AutoSessionCoordinator.swift`

```swift
@MainActor
@Observable
final class AutoSessionCoordinator {
    @ObservationIgnored private let engine: SpeechTranslationEngine
    let pipeline: AnswerPipeline
    @ObservationIgnored private let aggregator: ParagraphAggregator
    @ObservationIgnored private var eventTask: Task<Void, Never>?
    private let maxStoredCaptions = 50

    private(set) var captions: [CaptionSegment] = []
    private(set) var connectionState: EngineConnectionState = .idle
    private(set) var isRunning = false
    private(set) var isSuspended = false
    let isDemo: Bool

    init(engine: SpeechTranslationEngine,
         llmClient: LLMClient,
         policy: AutoAnswerPolicy = AutoAnswerPolicy(),
         scheduler: SessionScheduling? = nil,
         candidatesProvider: @escaping @MainActor (AnswerJob) -> [KnowledgeHit] = { _ in [] },
         retryDelay: TimeInterval = 1.0,
         retrySleep: @escaping @Sendable (TimeInterval) async -> Void = AnswerPipeline.defaultSleep,
         isDemo: Bool = false) {
        self.engine = engine
        self.isDemo = isDemo
        self.pipeline = AnswerPipeline(
            client: llmClient,
            candidatesProvider: candidatesProvider,
            retryDelay: retryDelay,
            sleep: retrySleep
        )
        self.aggregator = ParagraphAggregator(policy: policy, scheduler: scheduler)
        self.aggregator.onProposal = { [weak self] proposal in
            self?.handle(proposal)
        }
    }

    var visibleCaptions: [CaptionSegment] { Array(captions.suffix(3)) }
    var answers: [AIAnswer] { pipeline.answers }
    var visibleAnswers: [AIAnswer] { pipeline.visibleAnswers }

    /// 底部纯文本状态提示（无控件）；正常聆听且有字幕时保持安静。
    var runtimeNotice: String? {
        switch connectionState {
        case .idle: return nil
        case .connecting: return "正在连接…"
        case .listening: return captions.isEmpty ? "正在聆听…" : nil
        case .reconnecting: return "正在恢复字幕连接…"
        case .failed(let message): return message
        }
    }

    func start() async {
        guard !isRunning else { return }
        isRunning = true
        isSuspended = false
        captions.removeAll()
        aggregator.reset()
        pipeline.reset()
        connectionState = .connecting
        startEventLoopIfNeeded()
        do {
            try await engine.connect()
        } catch {
            guard !Task.isCancelled else { return }
            handle(.state(.failed("字幕连接失败")))
        }
    }

    func stop() async {
        isRunning = false
        isSuspended = false
        await engine.disconnect()
        eventTask?.cancel()
        eventTask = nil
        aggregator.suspend()
        pipeline.cancelAllForSuspend()
    }

    /// 切后台（R5）：取消计时器/pending 字幕、取消所有未开始与当前 streaming 回答；保留已显示正文。
    func suspendForBackground() async {
        guard isRunning, !isSuspended else { return }
        isSuspended = true
        aggregator.suspend()
        pipeline.cancelAllForSuspend()
        await engine.finish()
    }

    /// 回前台：自动重连继续；不重放旧任务（队列已清空，只处理新字幕）。
    func resumeIfNeeded() async {
        guard isRunning, isSuspended else { return }
        isSuspended = false
        connectionState = .connecting
        do {
            try await engine.connect()
        } catch {
            guard !Task.isCancelled else { return }
            handle(.state(.failed("字幕连接失败")))
        }
    }

    func resetSession() {
        captions.removeAll()
        aggregator.reset()
        pipeline.reset()
        connectionState = .idle
    }

    // MARK: - Engine events（同步，不 await AI）

    func handle(_ event: TranslationEngineEvent) {
        switch event {
        case .state(let state):
            connectionState = state
        case .caption(let snapshot):
            ingest(snapshot)
        case .diagnostic:
            break
        }
    }

    private func ingest(_ snapshot: CaptionSnapshot) {
        if let index = captions.firstIndex(where: { $0.id == snapshot.id }) {
            guard !captions[index].isFinal else { return }
            captions[index].english = snapshot.english
            captions[index].chinese = snapshot.chinese
            captions[index].isFinal = snapshot.isFinal
            captions[index].updatedAt = Date()
            if snapshot.isFinal { aggregator.ingest(captions[index]) }
        } else {
            let now = Date()
            let segment = CaptionSegment(
                id: snapshot.id, english: snapshot.english, chinese: snapshot.chinese,
                isFinal: snapshot.isFinal, createdAt: now, updatedAt: now
            )
            captions.append(segment)
            if captions.count > maxStoredCaptions {
                captions.removeFirst(captions.count - maxStoredCaptions)
            }
            if snapshot.isFinal { aggregator.ingest(segment) }
        }
    }

    /// ParagraphAggregator 回调：同步解析 context 并入队（不 await LLM）。
    private func handle(_ proposal: AnswerProposal) {
        let context: [ContextCaption] = proposal.contextCaptionIDs.compactMap { id in
            guard let caption = captions.first(where: { $0.id == id }) else { return nil }
            return ContextCaption(english: caption.english, chinese: caption.chinese)
        }
        let job = AnswerJob(
            id: UUID(),
            kind: proposal.kind,
            targetEnglish: proposal.targetEnglish,
            targetChinese: proposal.targetChinese,
            context: context,
            anchorCaptionIDs: proposal.anchorCaptionIDs,
            createdAt: Date()
        )
        pipeline.enqueue(job)
    }

    private func startEventLoopIfNeeded() {
        guard eventTask == nil else { return }
        let stream = engine.events
        eventTask = Task { @MainActor [weak self] in
            for await event in stream {
                guard let self else { break }
                self.handle(event)
            }
        }
    }
}
```

### 4.7 UI：`LiveCaptionColumn` / `AIAnswerColumn` / `SubtitleStageView` / `RootView`

`LiveCaptionColumn.swift`（由现 `SubtitleStageView` 字幕部分抽出）：

```swift
@MainActor
struct LiveCaptionColumn: View {
    let captions: [CaptionSegment]
    let scale: Double

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 30) {
                    ForEach(Array(captions.enumerated()), id: \.element.id) { index, caption in
                        captionBlock(caption, isLatest: index == captions.count - 1)
                    }
                    Color.clear.frame(height: 1).id("caption-bottom-anchor")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 44).padding(.top, 64).padding(.bottom, 56)
            }
            .scrollDisabled(true)
            .onChange(of: captions.last?.updatedAt) { _, _ in scrollToBottom(proxy) }
            .onChange(of: captions.count) { _, _ in proxy.scrollTo("caption-bottom-anchor", anchor: .bottom) }
            .onChange(of: scale) { _, _ in guard !captions.isEmpty else { return }; scrollToBottom(proxy) }
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo("caption-bottom-anchor", anchor: .bottom) }
    }

    private func captionBlock(_ caption: CaptionSegment, isLatest: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(caption.english)
                .font(DisplayStyle.font(for: .englishCaption, scale: scale))
                .foregroundStyle(DisplayStyle.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            if !caption.chinese.isEmpty {
                Text(caption.chinese)
                    .font(DisplayStyle.font(for: .chineseCaption, scale: scale))
                    .foregroundStyle(DisplayStyle.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .opacity(isLatest ? 1.0 : DisplayStyle.olderCaptionOpacity)
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}
```

`AIAnswerColumn.swift`：

```swift
@MainActor
struct AIAnswerColumn: View {
    let answers: [AIAnswer]
    let scale: Double

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 28) {
                    ForEach(Array(answers.enumerated()), id: \.element.id) { index, answer in
                        answerCard(answer, isLatest: index == answers.count - 1)
                    }
                    Color.clear.frame(height: 1).id("answer-bottom-anchor")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 36).padding(.top, 64).padding(.bottom, 56)
            }
            .scrollDisabled(true)
            .onChange(of: answers) { _, _ in
                withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo("answer-bottom-anchor", anchor: .bottom) }
            }
            .onChange(of: scale) { _, _ in
                guard !answers.isEmpty else { return }
                withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo("answer-bottom-anchor", anchor: .bottom) }
            }
        }
    }

    private func answerCard(_ answer: AIAnswer, isLatest: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let label = AnswerPresentation.sourceLabel(mode: answer.mode, sourceTitles: answer.sourceTitles) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(label)
                        .font(DisplayStyle.font(for: .label, scale: scale))
                        .foregroundStyle(DisplayStyle.ink.opacity(0.72))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if let paused = AnswerPresentation.pausedSuffix(for: answer) {
                        Text(paused)
                            .font(DisplayStyle.font(for: .status, scale: scale))
                            .foregroundStyle(DisplayStyle.ink.opacity(0.55))
                    }
                }
            } else if let paused = AnswerPresentation.pausedSuffix(for: answer) {
                Text(paused)
                    .font(DisplayStyle.font(for: .status, scale: scale))
                    .foregroundStyle(DisplayStyle.ink.opacity(0.55))
            }
            if !answer.chinese.isEmpty {
                Text(answer.chinese)
                    .font(DisplayStyle.font(for: .chineseAnswer, scale: scale))
                    .foregroundStyle(DisplayStyle.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !answer.english.isEmpty {
                Text(answer.english)
                    .font(DisplayStyle.font(for: .englishAnswer, scale: scale))
                    .foregroundStyle(DisplayStyle.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let error = AnswerPresentation.errorText(for: answer) {
                Text(error)
                    .font(DisplayStyle.font(for: .status, scale: scale))
                    .foregroundStyle(DisplayStyle.ink.opacity(0.55))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}
```

说明：来源标签允许单行截断（docs/01 §3.3「不要超过一行」）；回答正文与错误行禁止 `lineLimit`，自动换行不截断。`AIAnswerColumn` 不包含任何 Button/Slider/输入/导航。

`SubtitleStageView.swift`（改为双栏，仍无控件）：

```swift
@MainActor
struct SubtitleStageView: View {
    let coordinator: AutoSessionCoordinator
    let displaySettings: DisplaySettingsStore

    var body: some View {
        let scale = displaySettings.fontScale
        GeometryReader { geometry in
            let isLandscape = geometry.size.width >= geometry.size.height
            Group {
                if isLandscape {
                    HStack(alignment: .top, spacing: 0) {
                        LiveCaptionColumn(captions: coordinator.visibleCaptions, scale: scale)
                            .frame(width: geometry.size.width * 0.6)
                        Rectangle()
                            .fill(DisplayStyle.ink.opacity(0.08))
                            .frame(width: 1)
                        AIAnswerColumn(answers: coordinator.visibleAnswers, scale: scale)
                            .frame(maxWidth: .infinity)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        LiveCaptionColumn(captions: coordinator.visibleCaptions, scale: scale)
                            .frame(height: geometry.size.height * 0.55)
                        Rectangle()
                            .fill(DisplayStyle.ink.opacity(0.08))
                            .frame(height: 1)
                        AIAnswerColumn(answers: coordinator.visibleAnswers, scale: scale)
                            .frame(maxHeight: .infinity)
                    }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        }
        .background(DisplayStyle.paper.ignoresSafeArea())
        .overlay(alignment: .topLeading) {
            if coordinator.isDemo {
                Text("演示模式")
                    .font(DisplayStyle.font(for: .label, scale: scale))
                    .foregroundStyle(DisplayStyle.ink.opacity(0.72))
                    .padding(.leading, 44)
                    .padding(.top, 22)
                    .accessibilityLabel("演示模式")
            }
        }
        .overlay(alignment: .bottomLeading) {
            if let notice = coordinator.runtimeNotice {
                Text(notice)
                    .font(DisplayStyle.font(for: .status, scale: scale))
                    .foregroundStyle(DisplayStyle.ink.opacity(0.55))
                    .padding(.leading, 44)
                    .padding(.bottom, 24)
            }
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .task { await coordinator.start() }
        .onDisappear { Task { await coordinator.stop() } }
    }
}
```

`RootView.swift`：

```swift
@MainActor
struct RootView: View {
    @State private var displaySettings = DisplaySettingsStore()

    #if DEBUG
    @State private var demoCoordinator = AutoSessionCoordinator(
        engine: MockTranslationEngine(stepDelay: 0.45, simulateReconnect: true),
        llmClient: MockLLMClient(),
        isDemo: true
    )
    #endif

    var body: some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-showDisplaySettings") {
            DisplaySettingsView(store: displaySettings)
        } else {
            SubtitleStageView(coordinator: demoCoordinator, displaySettings: displaySettings)
        }
        #else
        DisplayStyle.paper
            .ignoresSafeArea()
            .overlay {
                Text("静译")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(DisplayStyle.ink)
            }
            .statusBarHidden(true)
        #endif
    }
}
```

### 4.8 单元测试计划（全部不联网、不真实 sleep）

| 测试文件 | 覆盖点 |
|---|---|
| `AnswerJobQueueTests.swift` | question 优先于 statement；同类 FIFO；pending statement 最多 2 丢最旧；question 永不丢；dequeue 空返回 nil；removeAll 返回全部；removePendingStatements 只清陈述保留问题 |
| `LLMClientTests.swift` | 请求 URL/方法/头（Bearer/Content-Type/Accept）/体（model/messages/stream=true/temperature=0.2/max_tokens=800）；非法 baseURL 抛配置错误；`mapHTTPStatus` 401/403/402/404/429/500/503/400；`isRetryable`/`isConfigurationPause`；`userMessage` 均中文非空且不含服务端原文；`mapTransportError`（超时/断网可重试、cancelled→cancelled）；`URLProtocol` 桩：SSE 流增量→完整 delta 序列、401 不泄漏响应体、429 可重试、非流式 JSON 回退、SSE 错误帧→`.streamError`；`LLMConfiguration.redactedDescription` 不含 apiKey |
| `AnswerPipelineTests.swift` | 入队创建 `.queued` 且 worker 完成后 `.completed`；question 不抢占当前 streaming、之后先于 pending statement；单 worker（fake client `maxActiveCount == 1`）；pending statement 超 2 丢弃最旧并标 `.cancelled`、被丢弃 job 不发请求；可重试错误（429/500）重试一次、复用同 id、重试前清空正文；401 不重试、错误中文、暂停后续请求快速失败、`resumeAfterConfigurationFix` 后恢复；空回答 `.failed("AI 返回了空回答")`；`cancelAllForSuspend` 保留 streaming 正文并标 `.cancelled`、未开始任务取消、恢复后不重放、新任务可执行；`visibleAnswers` 过滤 queued/空 cancelled 且最多 3；`candidatesProvider` 候选进入 prompt 且 finish 后 `sourceTitles` 正确；流式阶段 mode 先出现、正文逐 delta 更新 |
| `MockLLMClientTests.swift`（`#if DEBUG`） | 问句无候选→general；问句含 `[P1]` + mitosis→prepared；含 `[P1]` + ATP→mixed；陈述→general；分块流式重组等于完整输出；请求被记录；与 `AnswerTagParser` 联调 finish 后 mode/sources/正文正确 |
| `AutoSessionCoordinatorTests.swift` | 移植 7 个 M2 舞台测试（start/stop、upsert/final 不可变、最近 3 条、50 条上限、notice 映射、diagnostic 忽略、start 失败）；M3：问句 final 同步创建 queued 回答且不等待 AI（同步调用后立即有 caption+answer，client 尚未开始）；陈述 final 2.2s 后才建任务；`maxParagraphChars`/`maxParagraphDuration` 强制成段；同一 final 重复事件只 ingest 一次；问句 context 含 pending 陈述且 pending 清空；`suspendForBackground` 取消 streaming（保留正文）+ pending、`resumeIfNeeded` 重连且不重放、新字幕可继续回答；AI 失败不影响后续字幕更新；Mock 引擎 + MockLLMClient 完整演示链（字幕 → 问句立即回答 → 推进 2.2s 陈述回答，两卡片完成、无协议标签、可见 3 字幕） |
| `AnswerPresentationTests.swift` | 标签映射 prepared/mixed/general/nil；来源标题仅在 prepared/mixed 追加 ` · title`；`（已暂停）` 仅 cancelled 且有正文；错误行仅 failed；可见性规则；回答列字号角色（chineseAnswer 26 / englishAnswer 25 / label/status 15 起）随共享 `fontScale` 计算（0.85/1.25/1.5） |

测试替身（仅在测试文件内，不进 App target）：
- `FakeLLMClient`：按脚本步骤 `[.delta(String) / .wait(AsyncGate) / .fail(LLMClientError)]` 产出流，线程安全记录请求、并发计数 `maxActiveCount`，用于单 worker/不抢占/取消/重试测试；
- `AsyncGate`：`CheckedContinuation` 门闩，测试不真实 sleep；
- `FakeTranslationEngine`：沿用 `SubtitleStageModelTests` 的实现，移入 `AutoSessionCoordinatorTests`。

## 5. 边界条件与异常处理

- **字幕优先/不阻塞**：`handle(_:)` / `ingest(_:)` / `handle(proposal)` / `pipeline.enqueue` 全部同步，无 `await`；LLM 慢/失败/取消只影响 `answers`，`captions` 照常更新。
- **重复 final**：coordinator 对已 final 的 id 忽略后续快照且不重复 `aggregator.ingest`；aggregator 自身 `seenFinalIDs` 去重。
- **上下文**：`proposal.contextCaptionIDs` 只解析当前 `captions`（最近 50 条）中存在的 id，已裁剪的旧 id 跳过；统一 context 最多 4 条（含 pending）沿用 M1 返工结论。
- **队列**：运行中任务不计入 pending；statement 裁剪只针对 pending；question 永不丢；被裁剪 answer 为空正文 `.cancelled`，`visibleAnswers` 不显示。
- **重试**：仅 `.rateLimited` / `.server` / `.transport` 且首次失败重试 1 次；重试前清空正文/模式/标题；重试复用同 id；401/403/402/404/配置错误不重试并进入暂停态；`.emptyResponse` 不重试；取消不重试。
- **取消/后台**：`suspendForBackground` 幂等；取消后旧 worker 不覆盖新状态（`workerGeneration`）；已显示正文保留、`（已暂停）`；空正文 cancelled 隐藏；回前台不重放队列、不补发 pending 陈述。
- **HTTP/SSE**：非 2xx 只映射状态码，不把响应体/密钥写入错误、UI 或日志；SSE 中 `{"error":…}` → `.streamError`；`[DONE]` 正常结束；无 `[DONE]` EOF 以已有正文完成；非流式 JSON 回退；空流 → `.failed("AI 返回了空回答")`。
- **Mock 边界**：`MockLLMClient` 与 `MockTranslationEngine` 都在 `#if DEBUG` 内，Release 占位不含 Mock 引用；演示模式仍显示「演示模式」。
- **UI**：来源标签单行截断；回答正文与错误行无 `lineLimit`、`fixedSize` 自动换行；字号 0.80–1.60 变化两栏都自动滚底；无任何交互控件；`general` 不显示来源标题；`mode == nil` 不显示标签。
- **未验证保持**：真实 DeepSeek 请求/Key/测试连接、真实讯飞、真机音频、模拟器人工视觉验收、M4–M6 均不在本轮声称通过。

## 6. 数据流路径

1. 引擎事件 → `AutoSessionCoordinator.handle(.caption)` → `captions` upsert →（final 首次）`ParagraphAggregator.ingest`；
2. 问句 final：聚合器立即 `onProposal(.question)` → 协调器解析 context → `AnswerPipeline.enqueue` → 队列 → worker；
3. 陈述 final：聚合器 pending + 2.2s 计时（新 final 重置；25s/900 字符强制）→ `onProposal(.statement)` → 同上；
4. worker：`dequeue`（question 优先）→ `candidatesProvider`（M3 为空）→ `AnswerPromptBuilder.build` → `LLMClient.stream` → `AnswerTagParser.ingest` → 更新同一 `AIAnswer` → `finish` 校验 → `.completed` / `.failed` / `.cancelled`；
5. 视图：`coordinator.visibleCaptions` → `LiveCaptionColumn`；`coordinator.visibleAnswers` → `AIAnswerColumn`；两列字体均来自 `DisplayStyle.font(for:scale: displaySettings.fontScale)`；
6. 后台：`suspendForBackground` → 聚合器取消计时/pending → pipeline 取消队列与 streaming（保留正文）→ `engine.finish()`；前台：`resumeIfNeeded` → `engine.connect()`，不重放旧任务。

## 7. 静态校验与交付计划

- 新增 `.comate/specs/jingyi-m3-offline-pipeline/verify_static.py`（约 40 项）：必需文件/删除文件、结构扫描、import/无声/密钥审计、`URLSession` 仅允许在 `LLMClient.swift`（禁止 WebSocket、真实讯飞引擎）、`MockLLMClient` 严格 `#if DEBUG`、队列/pipeline/协调器/展示纯函数/两列 UI/舞台/RootView 关键断言、新测试方法存在、测试方法总数（≥ 300，报告实际值）。
- 更新既有脚本：M0/M1/rework/M2/display 适配新文件与 `URLSession` 白名单；继续执行无声审计与「运行态无控件」审计。
- 提交并推送一次到 `main`（不修改 `.github/workflows/ios-test.yml` 与 `codemagic.yaml`）；由用户在 Codemagic 手动新构建；拿到日志后记录真实结果（`TEST SUCCEEDED` 与 `Executed` 计数）；未拿到前 README/summary 标注「Codemagic 新构建结果待验证」。

## 8. 预期结果

- Mock 演示链：Debug 运行 App → 问句字幕出现后右栏立即开始流式显示「AI 综合回答」卡片（中文 + English answer）；最后一条陈述 final 后约 2.2s 右栏出现第二条回答；全屏无按钮/输入/导航；`演示模式` 可见；切后台再回前台不重放旧回答，新字幕继续工作。
- 全部静态校验 0 失败；新增约 50 个测试（全仓预计 310+）；Codemagic 新构建（待用户手动触发）构建通过且 `TEST SUCCEEDED`。
- 保持待验证：真实 DeepSeek 流式接口与测试连接、真实讯飞、真机音频采集、模拟器人工视觉验收（双栏布局/自动换行/滚底/`（已暂停）`）、M4 备课检索与来源标题真实映射、M5/M6。
