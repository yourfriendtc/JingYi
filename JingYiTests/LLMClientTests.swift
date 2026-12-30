import XCTest
@testable import JingYi

/// 测试用 URLProtocol 桩：不访问真实网络，返回固定响应。
private final class StubURLProtocol: URLProtocol {
    struct Stub {
        let statusCode: Int
        let headers: [String: String]
        let body: Data
    }

    private static let lock = NSLock()
    private static var _handler: ((URLRequest) -> Stub)?
    private static var _failureError: URLError?

    static var handler: ((URLRequest) -> Stub)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _handler
        }
        set {
            lock.lock()
            _handler = newValue
            lock.unlock()
        }
    }

    static var failureError: URLError? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _failureError
        }
        set {
            lock.lock()
            _failureError = newValue
            lock.unlock()
        }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        if let failureError = Self.failureError {
            client?.urlProtocol(self, didFailWithError: failureError)
            return
        }
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        let stub = handler(request)
        guard let url = request.url,
              let response = HTTPURLResponse(
                  url: url,
                  statusCode: stub.statusCode,
                  httpVersion: "HTTP/1.1",
                  headerFields: stub.headers
              ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: stub.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class RequestRecorder {
    private let lock = NSLock()
    private var _requests: [URLRequest] = []

    var requests: [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return _requests
    }

    func append(_ request: URLRequest) {
        lock.lock()
        _requests.append(request)
        lock.unlock()
    }
}

final class LLMClientTests: XCTestCase {

    private let dummyKey = "dummy-api-key-for-tests"

    override func setUp() {
        super.setUp()
        StubURLProtocol.handler = nil
        StubURLProtocol.failureError = nil
    }

    override func tearDown() {
        StubURLProtocol.handler = nil
        StubURLProtocol.failureError = nil
        super.tearDown()
    }

    private func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: config)
    }

    private func makeClient(baseURL: String = "https://llm.test/v1") -> OpenAICompatibleLLMClient {
        let configuration = LLMConfiguration(baseURL: baseURL, apiKey: dummyKey)
        return OpenAICompatibleLLMClient(configuration: configuration, session: makeSession())
    }

    private func collect(_ stream: AsyncThrowingStream<String, Error>) async -> (deltas: [String], error: Error?) {
        var deltas: [String] = []
        do {
            for try await delta in stream {
                deltas.append(delta)
            }
            return (deltas, nil)
        } catch {
            return (deltas, error)
        }
    }

    private func collectEvents(_ stream: AsyncThrowingStream<LLMStreamEvent, Error>) async -> (events: [LLMStreamEvent], error: Error?) {
        var events: [LLMStreamEvent] = []
        do {
            for try await event in stream {
                events.append(event)
            }
            return (events, nil)
        } catch {
            return (events, error)
        }
    }

    private func stubResponse(
        statusCode: Int = 200,
        contentType: String = "text/event-stream",
        body: String
    ) {
        let data = Data(body.utf8)
        StubURLProtocol.handler = { _ in
            StubURLProtocol.Stub(
                statusCode: statusCode,
                headers: ["Content-Type": contentType],
                body: data
            )
        }
    }

    // MARK: - Request builder

    func testRequestBuilderNormalizesURLAndSetsHeadersAndBody() throws {
        let configuration = LLMConfiguration(
            baseURL: "https://api.deepseek.com/",
            model: "deepseek-flash",
            apiKey: dummyKey
        )
        let messages = [
            ChatMessage(role: .system, content: "system prompt"),
            ChatMessage(role: .user, content: "hello")
        ]
        let request = try LLMRequestBuilder.makeRequest(configuration: configuration, messages: messages)

        XCTAssertEqual(request.url?.absoluteString, "https://api.deepseek.com/chat/completions")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.timeoutInterval, 60, accuracy: 0.0001)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer \(dummyKey)")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "text/event-stream")
        XCTAssertEqual(LLMRequestBuilder.resourceTimeout, 600, accuracy: 0.0001)
        XCTAssertEqual(LLMRequestBuilder.maxErrorBodyBytes, 65_536)

        let bodyData = try XCTUnwrap(request.httpBody)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
        XCTAssertEqual(json["model"] as? String, "deepseek-flash")
        XCTAssertEqual(json["stream"] as? Bool, true)
        XCTAssertEqual(json["temperature"] as? Double ?? -1, 0.2, accuracy: 0.0001)
        XCTAssertEqual(json["max_tokens"] as? Int, 800)
        let thinking = try XCTUnwrap(json["thinking"] as? [String: Any])
        XCTAssertEqual(thinking["type"] as? String, "disabled")
        let jsonMessages = try XCTUnwrap(json["messages"] as? [[String: Any]])
        XCTAssertEqual(jsonMessages.count, 2)
        XCTAssertEqual(jsonMessages[0]["role"] as? String, "system")
        XCTAssertEqual(jsonMessages[0]["content"] as? String, "system prompt")
        XCTAssertEqual(jsonMessages[1]["role"] as? String, "user")
        XCTAssertEqual(jsonMessages[1]["content"] as? String, "hello")
    }

    func testRequestBuilderStreamOptionsOnlyForDeepSeekHostAndPreservesParams() throws {
        let messages = [ChatMessage(role: .user, content: "hi")]
        let deepSeek = try LLMRequestBuilder.makeRequest(
            configuration: LLMConfiguration(baseURL: "https://api.deepseek.com", model: "deepseek-flash", apiKey: dummyKey),
            messages: messages
        )
        let deepSeekBody = try XCTUnwrap(deepSeek.httpBody)
        let deepSeekObject = try JSONSerialization.jsonObject(with: deepSeekBody)
        let deepSeekJSON = try XCTUnwrap(deepSeekObject as? [String: Any])
        let streamOptions = try XCTUnwrap(deepSeekJSON["stream_options"] as? [String: Any])
        XCTAssertEqual(streamOptions["include_usage"] as? Bool, true)
        XCTAssertEqual(deepSeekJSON["stream"] as? Bool, true)
        XCTAssertEqual(deepSeekJSON["temperature"] as? Double ?? -1, 0.2, accuracy: 0.0001)
        XCTAssertEqual(deepSeekJSON["max_tokens"] as? Int, 800)
        let thinking = try XCTUnwrap(deepSeekJSON["thinking"] as? [String: Any])
        XCTAssertEqual(thinking["type"] as? String, "disabled")

        let custom = try LLMRequestBuilder.makeRequest(
            configuration: LLMConfiguration(baseURL: "https://llm.example.com/v1", model: "gpt-4o-mini", apiKey: dummyKey),
            messages: messages
        )
        let customBody = try XCTUnwrap(custom.httpBody)
        let customObject = try JSONSerialization.jsonObject(with: customBody)
        let customJSON = try XCTUnwrap(customObject as? [String: Any])
        XCTAssertNil(customJSON["stream_options"])
        XCTAssertNil(customJSON["thinking"])
        XCTAssertEqual(customJSON["stream"] as? Bool, true)
        XCTAssertEqual(customJSON["temperature"] as? Double ?? -1, 0.2, accuracy: 0.0001)
        XCTAssertEqual(customJSON["max_tokens"] as? Int, 800)
    }

    func testRequestBuilderSendsThinkingDisabledOnlyForDeepSeekModels() throws {
        let messages = [ChatMessage(role: .user, content: "hi")]

        func bodyJSON(for model: String) throws -> [String: Any] {
            let configuration = LLMConfiguration(model: model, apiKey: dummyKey)
            let request = try LLMRequestBuilder.makeRequest(configuration: configuration, messages: messages)
            let bodyData = try XCTUnwrap(request.httpBody)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
        }

        for model in ["deepseek-flash", "deepseek-v4-pro", " DeepSeek-Flash "] {
            let json = try bodyJSON(for: model)
            let thinking = try XCTUnwrap(json["thinking"] as? [String: Any], "\(model) 应发送 thinking")
            XCTAssertEqual(thinking["type"] as? String, "disabled", "\(model)")
            XCTAssertEqual(thinking.count, 1, "\(model)")
        }

        for model in ["deepseek-chat", "gpt-4o-mini", ""] {
            let json = try bodyJSON(for: model)
            XCTAssertNil(json["thinking"], "\(model) 不应发送 thinking 字段")
            XCTAssertFalse(json.keys.contains("thinking"), "\(model) JSON 不应包含 thinking key")
        }
    }

    func testRequestBuilderRejectsEmptyAndInsecureHTTPBaseURL() throws {
        let messages = [ChatMessage(role: .user, content: "hi")]

        XCTAssertThrowsError(
            try LLMRequestBuilder.makeRequest(
                configuration: LLMConfiguration(baseURL: "   ", apiKey: dummyKey),
                messages: messages
            )
        ) { error in
            XCTAssertEqual(error as? LLMConfigurationError, .emptyBaseURL)
        }

        XCTAssertThrowsError(
            try LLMRequestBuilder.makeRequest(
                configuration: LLMConfiguration(baseURL: "http://localhost:8080", apiKey: dummyKey),
                messages: messages
            )
        ) { error in
            XCTAssertEqual(error as? LLMConfigurationError, .unsupportedScheme("http"))
        }

        // 仅 allowInsecureHTTP 允许 http（DEBUG 本地 mock server）
        let insecureRequest = try LLMRequestBuilder.makeRequest(
            configuration: LLMConfiguration(
                baseURL: "http://localhost:8080",
                apiKey: dummyKey,
                allowInsecureHTTP: true
            ),
            messages: messages
        )
        XCTAssertEqual(insecureRequest.url?.absoluteString, "http://localhost:8080/chat/completions")
    }

    func testConfigurationDefaultsAndRedactedDescriptionHidesAPIKey() {
        let secret = "dummy-secret-value"
        let configuration = LLMConfiguration(apiKey: secret)
        XCTAssertEqual(configuration.baseURL, "https://api.deepseek.com")
        XCTAssertEqual(configuration.model, "deepseek-flash")
        XCTAssertEqual(LLMConfiguration.proModel, "deepseek-v4-pro")
        XCTAssertEqual(configuration.temperature, 0.2, accuracy: 0.0001)
        XCTAssertEqual(configuration.maxTokens, 800)
        XCTAssertFalse(configuration.allowInsecureHTTP)

        let description = configuration.redactedDescription
        XCTAssertFalse(description.contains("dummy-secret-value"))
        XCTAssertTrue(description.contains("deepseek-flash"))
        XCTAssertTrue(description.contains("https://api.deepseek.com"))
    }

    // MARK: - Error mapping

    func testHTTPStatusMappingMatrix() {
        XCTAssertEqual(LLMClientError.mapHTTPStatus(401), .authentication)
        XCTAssertEqual(LLMClientError.mapHTTPStatus(403), .authentication)
        XCTAssertEqual(LLMClientError.mapHTTPStatus(402), .insufficientBalance)
        XCTAssertEqual(LLMClientError.mapHTTPStatus(404), .notFound)
        XCTAssertEqual(LLMClientError.mapHTTPStatus(429), .rateLimited)
        XCTAssertEqual(LLMClientError.mapHTTPStatus(500), .server(status: 500))
        XCTAssertEqual(LLMClientError.mapHTTPStatus(503), .server(status: 503))
        XCTAssertEqual(LLMClientError.mapHTTPStatus(400), .server(status: 400))
    }

    func testRetryableAndConfigurationPauseFlags() {
        XCTAssertTrue(LLMClientError.rateLimited.isRetryable)
        XCTAssertTrue(LLMClientError.server(status: 500).isRetryable)
        XCTAssertTrue(LLMClientError.transport("网络连接中断").isRetryable)
        XCTAssertFalse(LLMClientError.authentication.isRetryable)
        XCTAssertFalse(LLMClientError.insufficientBalance.isRetryable)
        XCTAssertFalse(LLMClientError.notFound.isRetryable)
        XCTAssertFalse(LLMClientError.configuration("配置错误").isRetryable)
        XCTAssertFalse(LLMClientError.invalidResponse.isRetryable)
        XCTAssertFalse(LLMClientError.streamError("AI 服务返回错误").isRetryable)
        XCTAssertFalse(LLMClientError.emptyResponse.isRetryable)
        XCTAssertFalse(LLMClientError.cancelled.isRetryable)

        XCTAssertTrue(LLMClientError.authentication.isConfigurationPause)
        XCTAssertTrue(LLMClientError.insufficientBalance.isConfigurationPause)
        XCTAssertTrue(LLMClientError.notFound.isConfigurationPause)
        XCTAssertTrue(LLMClientError.configuration("配置错误").isConfigurationPause)
        XCTAssertFalse(LLMClientError.rateLimited.isConfigurationPause)
        XCTAssertFalse(LLMClientError.server(status: 500).isConfigurationPause)
        XCTAssertFalse(LLMClientError.transport("网络连接中断").isConfigurationPause)
        XCTAssertFalse(LLMClientError.emptyResponse.isConfigurationPause)
    }

    func testUserMessagesAreChineseNonEmptyAndDoNotLeak() {
        let errors: [LLMClientError] = [
            .configuration("AI 服务地址格式无效"),
            .authentication,
            .insufficientBalance,
            .notFound,
            .rateLimited,
            .server(status: 500),
            .transport("网络连接中断"),
            .invalidResponse,
            .streamError("secret-server-body"),
            .emptyResponse,
            .cancelled
        ]
        for error in errors {
            let message = error.userMessage
            XCTAssertFalse(message.isEmpty, "\(error)")
            XCTAssertEqual(error.errorDescription, message)
            XCTAssertFalse(message.contains("secret-server-body"), "\(error)")
            let hasCJK = message.unicodeScalars.contains { scalar in
                (0x4E00...0x9FFF).contains(scalar.value)
            }
            XCTAssertTrue(hasCJK, "\(error) 的提示应为中文：\(message)")
        }
    }

    func testTransportErrorMapping() {
        let timedOut = LLMClientError.mapTransportError(URLError(.timedOut))
        XCTAssertEqual(timedOut, .transport("网络连接中断"))
        XCTAssertTrue(timedOut.isRetryable)

        XCTAssertEqual(LLMClientError.mapTransportError(URLError(.networkConnectionLost)), .transport("网络连接中断"))
        XCTAssertEqual(LLMClientError.mapTransportError(URLError(.notConnectedToInternet)), .transport("网络连接中断"))
        XCTAssertEqual(LLMClientError.mapTransportError(URLError(.cancelled)), .cancelled)
        XCTAssertEqual(LLMClientError.mapTransportError(CancellationError()), .cancelled)
        XCTAssertEqual(LLMClientError.mapTransportError(URLError(.badURL)), .transport("AI 请求失败"))
    }

    func testConfigurationErrorMappingIsNonRetryableAndPauses() {
        let mapped = LLMClientError.mapConfigurationError(.unsupportedScheme("http"))
        XCTAssertEqual(mapped, .configuration("AI 服务地址必须使用 https（当前：http）"))
        XCTAssertFalse(mapped.isRetryable)
        XCTAssertTrue(mapped.isConfigurationPause)
        XCTAssertFalse(mapped.userMessage.isEmpty)
    }

    // MARK: - OpenAICompatibleLLMClient with URLProtocol stub

    func testStreamingSSEWithStubProtocol() async {
        let recorder = RequestRecorder()
        let sse = "data: {\"choices\":[{\"delta\":{\"content\":\"你好\"}}]}\n\ndata: {\"choices\":[{\"delta\":{\"content\":\"世界\"}}]}\n\ndata: [DONE]\n\n"
        let data = Data(sse.utf8)
        StubURLProtocol.handler = { request in
            recorder.append(request)
            return StubURLProtocol.Stub(
                statusCode: 200,
                headers: ["Content-Type": "text/event-stream"],
                body: data
            )
        }

        let client = makeClient()
        let result = await collect(client.stream(messages: [ChatMessage(role: .user, content: "hi")]))

        XCTAssertNil(result.error)
        XCTAssertEqual(result.deltas, ["你好", "世界"])
        XCTAssertEqual(recorder.requests.count, 1)
        let request = recorder.requests[0]
        XCTAssertEqual(request.url?.path, "/v1/chat/completions")
        XCTAssertEqual(request.httpMethod, "POST")
    }

    func testStubProtocolHTTP401MapsToAuthenticationWithoutLeakingBody() async {
        stubResponse(
            statusCode: 401,
            contentType: "application/json",
            body: "{\"error\":{\"message\":\"secret-detail-401\"}}"
        )
        let client = makeClient()
        let result = await collect(client.stream(messages: [ChatMessage(role: .user, content: "hi")]))

        XCTAssertTrue(result.deltas.isEmpty)
        let error = result.error as? LLMClientError
        XCTAssertEqual(error, .authentication)
        XCTAssertEqual(error?.userMessage, "AI 服务鉴权失败，请检查设置")
        XCTAssertFalse(error?.userMessage.contains("secret-detail-401") ?? true)
    }

    func testStubProtocolHTTP429MapsToRateLimitedRetryable() async {
        stubResponse(statusCode: 429, contentType: "application/json", body: "{\"error\":{\"message\":\"slow down\"}}")
        let client = makeClient()
        let result = await collect(client.stream(messages: [ChatMessage(role: .user, content: "hi")]))

        let error = result.error as? LLMClientError
        XCTAssertEqual(error, .rateLimited)
        XCTAssertTrue(error?.isRetryable ?? false)
    }

    func testStubProtocolNonStreamingJSONFallback() async {
        stubResponse(
            statusCode: 200,
            contentType: "application/json",
            body: "{\"choices\":[{\"message\":{\"content\":\"OK\"}}]}"
        )
        let client = makeClient()
        let result = await collect(client.stream(messages: [ChatMessage(role: .user, content: "hi")]))

        XCTAssertNil(result.error)
        XCTAssertEqual(result.deltas, ["OK"])
    }

    func testStubProtocolSSEErrorFrameMapsToStreamError() async {
        stubResponse(body: "data: {\"error\":{\"message\":\"secret-boom\"}}\n\n")
        let client = makeClient()
        let result = await collect(client.stream(messages: [ChatMessage(role: .user, content: "hi")]))

        let error = result.error as? LLMClientError
        XCTAssertEqual(error, .streamError("AI 服务返回错误"))
        XCTAssertFalse(error?.userMessage.contains("secret-boom") ?? true)
    }

    func testStubProtocolEOFWithoutDoneCompletesWithBody() async {
        stubResponse(body: "data: {\"choices\":[{\"delta\":{\"content\":\"Hi\"}}]}\n\ndata: {\"choices\":[{\"delta\":{\"content\":\"there\"}}]}\n\n")
        let client = makeClient()
        let result = await collect(client.stream(messages: [ChatMessage(role: .user, content: "hi")]))

        XCTAssertNil(result.error)
        XCTAssertEqual(result.deltas, ["Hi", "there"])
    }

    func testStubProtocolTransportFailureMapsToRetryableTransport() async {
        StubURLProtocol.failureError = URLError(.notConnectedToInternet)
        let client = makeClient()
        let result = await collect(client.stream(messages: [ChatMessage(role: .user, content: "hi")]))

        let error = result.error as? LLMClientError
        XCTAssertEqual(error, .transport("网络连接中断"))
        XCTAssertTrue(error?.isRetryable ?? false)
    }

    func testStreamEventsParsesUsageWithPromptCacheHitTokens() async {
        let sse = """
        data: {"choices":[{"delta":{"content":"Hi"}}]}

        data: {"choices":[],"usage":{"prompt_tokens":20,"completion_tokens":8,"prompt_cache_hit_tokens":15}}

        data: [DONE]

        """
        stubResponse(body: sse)
        let client = makeClient()
        let result = await collectEvents(client.streamEvents(messages: [ChatMessage(role: .user, content: "hi")]))
        XCTAssertNil(result.error)
        XCTAssertEqual(
            result.events,
            [
                .delta("Hi"),
                .usage(LLMUsage(promptTokens: 20, completionTokens: 8, promptCacheHitTokens: 15))
            ]
        )
    }

    func testStreamEventsWithoutUsageYieldsNilUsage() async {
        stubResponse(body: "data: {\"choices\":[{\"delta\":{\"content\":\"Hi\"}}]}\n\ndata: [DONE]\n\n")
        let client = makeClient()
        let result = await collectEvents(client.streamEvents(messages: [ChatMessage(role: .user, content: "hi")]))
        XCTAssertNil(result.error)
        XCTAssertEqual(result.events, [.delta("Hi")])
    }

    func testStreamingIgnoresReasoningContentAndOnlyEmitsAnswerContent() async {
        let body = "data: {\"choices\":[{\"delta\":{\"reasoning_content\":\"hidden thinking\"}}]}\n\n"
            + "data: {\"choices\":[{\"delta\":{\"content\":\"Answer\"}}]}\n\n"
            + "data: [DONE]\n\n"
        stubResponse(body: body)
        let client = makeClient()

        let result = await collect(client.stream(messages: [ChatMessage(role: .user, content: "hi")]))
        XCTAssertNil(result.error)
        XCTAssertEqual(result.deltas, ["Answer"])
        XCTAssertFalse(result.deltas.joined().contains("hidden thinking"))

        let eventResult = await collectEvents(client.streamEvents(messages: [ChatMessage(role: .user, content: "hi")]))
        XCTAssertNil(eventResult.error)
        XCTAssertEqual(eventResult.events, [.delta("Answer")])
    }
}
