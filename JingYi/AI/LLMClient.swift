import Foundation

/// LLM 服务配置（OpenAI 兼容 Chat Completions）。`apiKey` 只保存在内存/Keychain 中，禁止写入日志或错误文本。
struct LLMConfiguration: Equatable, Sendable {
    var baseURL: String
    var model: String
    var apiKey: String
    var temperature: Double
    var maxTokens: Int
    /// 仅 DEBUG 本地 mock server 使用；正式配置必须为 false（只允许 https）。
    var allowInsecureHTTP: Bool

    /// DeepSeek 官方 2026-12-27 文档：默认模型 `deepseek-flash`，可选更高质量 `deepseek-v4-pro`；
    /// Base URL 仍为 `https://api.deepseek.com`。v1.2 规格中的 `deepseek-chat` 已过时，本实现按用户指令覆盖。
    static let defaultBaseURL = "https://api.deepseek.com"
    static let defaultModel = "deepseek-flash"
    static let proModel = "deepseek-v4-pro"

    init(
        baseURL: String = LLMConfiguration.defaultBaseURL,
        model: String = LLMConfiguration.defaultModel,
        apiKey: String,
        temperature: Double = 0.2,
        maxTokens: Int = 800,
        allowInsecureHTTP: Bool = false
    ) {
        self.baseURL = baseURL
        self.model = model
        self.apiKey = apiKey
        self.temperature = temperature
        self.maxTokens = maxTokens
        self.allowInsecureHTTP = allowInsecureHTTP
    }

    /// 不含 apiKey，禁止把密钥写进日志/错误文本。
    var redactedDescription: String {
        "\(model) @ \(baseURL)"
    }
}

/// DeepSeek 官方当前默认开启 thinking（effort=high），实时字幕回答需要关闭。
struct LLMThinkingConfig: Encodable, Equatable, Sendable {
    let type: String
}

/// DeepSeek 默认 host 启用 stream_options.include_usage；其他兼容服务不发送。
struct LLMStreamOptions: Encodable, Equatable, Sendable {
    let includeUsage: Bool

    enum CodingKeys: String, CodingKey {
        case includeUsage = "include_usage"
    }
}

/// 请求体（docs/03 §3.1）：`model`、`messages`、`stream: true`、`temperature`、`max_tokens`；
/// `thinking` 仅对 `deepseek-flash` / `deepseek-v4-pro` 发送，其他 OpenAI 兼容模型不发送该字段。
struct LLMChatRequest: Encodable, Equatable, Sendable {
    let model: String
    let messages: [ChatMessage]
    let stream: Bool
    let temperature: Double
    let maxTokens: Int
    let thinking: LLMThinkingConfig?
    let streamOptions: LLMStreamOptions?

    enum CodingKeys: String, CodingKey {
        case model
        case messages
        case stream
        case temperature
        case maxTokens = "max_tokens"
        case thinking
        case streamOptions = "stream_options"
    }
}

/// LLM 客户端错误。`userMessage` 只给出简短中文提示，绝不包含服务端原文、响应体或密钥。
enum LLMClientError: Error, Equatable, LocalizedError {
    case configuration(String)
    case authentication
    case insufficientBalance
    case notFound
    case rateLimited
    case server(status: Int)
    case transport(String)
    case invalidResponse
    case streamError(String)
    case emptyResponse
    case cancelled

    var isRetryable: Bool {
        switch self {
        case .rateLimited, .server, .transport:
            return true
        default:
            return false
        }
    }

    /// 暂停后续 AI 任务、需要用户改配置的错误（docs/02 §7.2）。
    var isConfigurationPause: Bool {
        switch self {
        case .authentication, .insufficientBalance, .notFound, .configuration:
            return true
        default:
            return false
        }
    }

    var userMessage: String {
        switch self {
        case .configuration(let message):
            return message
        case .authentication:
            return "AI 服务鉴权失败，请检查设置"
        case .insufficientBalance:
            return "AI 服务余额不足"
        case .notFound:
            return "AI 地址或模型不存在"
        case .rateLimited:
            return "AI 服务繁忙，请稍后再试"
        case .server:
            return "AI 服务暂时不可用"
        case .transport:
            return "AI 回答连接中断"
        case .invalidResponse:
            return "AI 服务返回异常"
        case .streamError:
            return "AI 服务返回错误"
        case .emptyResponse:
            return "AI 返回了空回答"
        case .cancelled:
            return "AI 回答已取消"
        }
    }

    var errorDescription: String? {
        userMessage
    }

    /// 纯函数：HTTP 状态 → 错误（不读取 body 内容进错误，避免泄漏）。
    static func mapHTTPStatus(_ status: Int) -> LLMClientError {
        switch status {
        case 401, 403:
            return .authentication
        case 402:
            return .insufficientBalance
        case 404:
            return .notFound
        case 429:
            return .rateLimited
        case 500...599:
            return .server(status: status)
        default:
            return .server(status: status)
        }
    }

    /// 纯函数：URL 归一化配置错误 → 非重试、进入配置暂停态的错误。
    static func mapConfigurationError(_ error: LLMConfigurationError) -> LLMClientError {
        .configuration(error.errorDescription ?? "AI 服务地址格式无效")
    }

    /// 纯函数：URLSession/URLError → 错误。
    static func mapTransportError(_ error: Error) -> LLMClientError {
        if error is CancellationError {
            return .cancelled
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .cancelled:
                return .cancelled
            case .timedOut, .networkConnectionLost, .notConnectedToInternet,
                 .cannotConnectToHost, .dnsLookupFailed, .cannotFindHost,
                 .internationalRoamingOff, .dataNotAllowed:
                return .transport("网络连接中断")
            default:
                return .transport("AI 请求失败")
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
    /// 只有这两个 DeepSeek 模型发送 `thinking: {"type":"disabled"}`；其他模型不发送该字段。
    static let thinkingDisabledModels: Set<String> = ["deepseek-flash", "deepseek-v4-pro"]
    static let disabledThinking = LLMThinkingConfig(type: "disabled")

    static func thinkingConfig(for model: String) -> LLMThinkingConfig? {
        let normalized = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return thinkingDisabledModels.contains(normalized) ? disabledThinking : nil
    }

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
            maxTokens: configuration.maxTokens,
            thinking: thinkingConfig(for: configuration.model),
            streamOptions: streamOptions(for: url)
        )
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    /// 仅 DeepSeek 默认 host 发送 stream_options.include_usage=true；其他自定义服务不发送。
    static func streamOptions(for url: URL) -> LLMStreamOptions? {
        let host = url.host?.lowercased() ?? ""
        return host == "api.deepseek.com" ? LLMStreamOptions(includeUsage: true) : nil
    }
}

/// 第二段回答 LLM 的归一化流式事件：逐 delta 产出模型原始文本；流末尾可产出 usage。
enum LLMStreamEvent: Equatable, Sendable {
    case delta(String)
    case usage(LLMUsage)
}

/// 第二段回答 LLM 的归一化流式协议：逐 delta 产出模型原始文本（含 `<use>` 等协议标签，由 `AnswerTagParser` 消费）。
protocol LLMClient: AnyObject {
    func stream(messages: [ChatMessage]) -> AsyncThrowingStream<String, Error>
    func streamEvents(messages: [ChatMessage]) -> AsyncThrowingStream<LLMStreamEvent, Error>
}

extension LLMClient {
    /// 默认兼容实现：旧 fake/客户端只需实现 `stream(messages:)`，usage 缺失为 nil。
    func streamEvents(messages: [ChatMessage]) -> AsyncThrowingStream<LLMStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await delta in self.stream(messages: messages) {
                        continuation.yield(.delta(delta))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }
}

/// OpenAI 兼容 Chat Completions 流式客户端（docs/03 §3）。
/// 真实 SSE 解析复用 `SSEDecoder`；`URLSession` 可注入以便测试用 `URLProtocol` 桩，不访问真实网络。
final class OpenAICompatibleLLMClient: LLMClient {
    private let configuration: LLMConfiguration
    private let session: URLSession

    init(configuration: LLMConfiguration, session: URLSession? = nil) {
        self.configuration = configuration
        if let session {
            self.session = session
        } else {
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
                    for try await event in self.streamEvents(messages: messages) {
                        if case .delta(let text) = event {
                            continuation.yield(text)
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    func streamEvents(messages: [ChatMessage]) -> AsyncThrowingStream<LLMStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let request = try LLMRequestBuilder.makeRequest(configuration: configuration, messages: messages)
                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else {
                        continuation.finish(throwing: LLMClientError.invalidResponse)
                        return
                    }
                    guard (200...299).contains(http.statusCode) else {
                        // 有上限读取错误体（≤64KB），但不把原文放进错误/UI/日志。
                        var collected = Data()
                        collected.reserveCapacity(1024)
                        for try await byte in bytes {
                            if collected.count >= LLMRequestBuilder.maxErrorBodyBytes { break }
                            collected.append(byte)
                        }
                        continuation.finish(throwing: LLMClientError.mapHTTPStatus(http.statusCode))
                        return
                    }
                    let contentType = http.value(forHTTPHeaderField: "Content-Type")
                    var decoder = SSEDecoder(contentType: contentType)
                    if try await consumeLines(from: bytes, decoder: &decoder, continuation: continuation) {
                        return
                    }
                    if Task.isCancelled { throw CancellationError() }
                    if Self.finishIfNeeded(decoder.finish(), continuation: continuation) { return }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: LLMClientError.cancelled)
                } catch let error as LLMConfigurationError {
                    continuation.finish(throwing: LLMClientError.mapConfigurationError(error))
                } catch let error as LLMClientError {
                    continuation.finish(throwing: error)
                } catch {
                    continuation.finish(throwing: LLMClientError.mapTransportError(error))
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    /// 逐字节按 CR / LF / CRLF 切行（**保留空行**，确保 SSE 事件边界不丢失），每行补 `\n` 喂给 `SSEDecoder`。
    /// 不使用 `AsyncLineSequence`，避免空行被吞导致多事件 SSE 无法按空行派发。
    /// UTF-8 多字节字符的字节均 ≥ 0x80，不会与 0x0A / 0x0D 冲突，按行解码安全。
    private func consumeLines(
        from bytes: URLSession.AsyncBytes,
        decoder: inout SSEDecoder,
        continuation: AsyncThrowingStream<LLMStreamEvent, Error>.Continuation
    ) async throws -> Bool {
        var lineBytes: [UInt8] = []
        var sawCarriageReturn = false

        func feedLine(_ decoder: inout SSEDecoder) -> Bool {
            let line = String(decoding: lineBytes, as: UTF8.self)
            lineBytes.removeAll(keepingCapacity: true)
            let events = decoder.consume(line + "\n")
            return Self.finishIfNeeded(events, continuation: continuation)
        }

        for try await byte in bytes {
            if Task.isCancelled { throw CancellationError() }
            if sawCarriageReturn {
                sawCarriageReturn = false
                if byte == 0x0A { continue }
            }
            if byte == 0x0D || byte == 0x0A {
                if feedLine(&decoder) { return true }
                if byte == 0x0D { sawCarriageReturn = true }
                continue
            }
            lineBytes.append(byte)
        }
        if !lineBytes.isEmpty {
            if feedLine(&decoder) { return true }
        }
        return false
    }

    /// 返回 true 表示流已结束（done / 错误帧）。
    private static func finishIfNeeded(
        _ events: [SSEEvent],
        continuation: AsyncThrowingStream<LLMStreamEvent, Error>.Continuation
    ) -> Bool {
        for event in events {
            switch event {
            case .delta(let text):
                continuation.yield(.delta(text))
            case .usage(let usage):
                continuation.yield(.usage(usage))
            case .serverError:
                continuation.finish(throwing: LLMClientError.streamError("AI 服务返回错误"))
                return true
            case .done:
                continuation.finish()
                return true
            }
        }
        return false
    }
}
