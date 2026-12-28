import Foundation

enum XunfeiV2SocketMessage: Equatable, Sendable {
    case text(String)
    case binary(Data)
}

/// WebSocket 抽象：真实实现使用 `URLSessionWebSocketTask`；测试使用 `FakeXunfeiV2Socket`。
protocol XunfeiV2Socket: AnyObject {
    func connect(url: URL) async throws
    func sendText(_ text: String) async throws
    func sendBinary(_ data: Data) async throws
    func sendPing() async throws
    func receive() async throws -> XunfeiV2SocketMessage
    func cancel() async
    /// 脱敏连接阶段诊断（不包含 URL/query/密钥）；默认 nil。
    var connectionDiagnostic: String? { get }
}

extension XunfeiV2Socket {
    var connectionDiagnostic: String? { nil }
}

/// 捕获 URLSessionWebSocketTask 的连接阶段状态：只记录布尔值、HTTP 状态码、close code 与错误码。
private final class XunfeiV2WebSocketDelegate: NSObject, URLSessionWebSocketDelegate {
    private let lock = NSLock()
    private var didOpen = false
    private var openProtocolName: String?
    private var closeCode: Int?
    private var didComplete = false
    private var errorCode: Int?
    private var errorIsURLError = false
    private var httpStatusCode: Int?

    func recordOpen(protocolName: String?, response: URLResponse?) {
        lock.lock()
        didOpen = true
        openProtocolName = Self.sanitizedProtocol(protocolName)
        if let status = (response as? HTTPURLResponse)?.statusCode {
            httpStatusCode = status
        }
        lock.unlock()
    }

    func recordClose(closeCode: URLSessionWebSocketTask.CloseCode, response: URLResponse?) {
        lock.lock()
        self.closeCode = closeCode.rawValue
        if let status = (response as? HTTPURLResponse)?.statusCode {
            httpStatusCode = status
        }
        lock.unlock()
    }

    func recordCompletion(error: Error?, response: URLResponse?) {
        lock.lock()
        didComplete = true
        if let status = (response as? HTTPURLResponse)?.statusCode {
            httpStatusCode = status
        }
        if let error {
            recordErrorLocked(error)
        }
        lock.unlock()
    }

    func recordReceiveFailure(error: Error, response: URLResponse?) {
        lock.lock()
        if let status = (response as? HTTPURLResponse)?.statusCode {
            httpStatusCode = status
        }
        recordErrorLocked(error)
        lock.unlock()
    }

    func snapshot() -> String {
        lock.lock()
        defer { lock.unlock() }
        var parts: [String] = [
            "open=\(didOpen)",
            "httpStatus=\(httpStatusCode.map(String.init) ?? "nil")",
            "closeCode=\(closeCode.map(String.init) ?? "nil")",
            "complete=\(didComplete)"
        ]
        if let openProtocolName, !openProtocolName.isEmpty {
            parts.append("subprotocol=\(openProtocolName)")
        }
        if let errorCode {
            let label = errorIsURLError ? "URLError" : "Error"
            parts.append("\(label)(\(errorCode))")
        }
        return parts.joined(separator: ",")
    }

    private func recordErrorLocked(_ error: Error) {
        if let urlError = error as? URLError {
            errorCode = urlError.code.rawValue
            errorIsURLError = true
        } else if let nsError = error as? NSError {
            errorCode = nsError.code
            errorIsURLError = false
        }
    }

    private static func sanitizedProtocol(_ value: String?) -> String? {
        guard let value else { return nil }
        let allowed = value.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "." }
        guard !allowed.isEmpty else { return nil }
        return String(allowed.prefix(32))
    }

    // MARK: - URLSessionWebSocketDelegate

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didOpenWithProtocol protocolName: String?
    ) {
        recordOpen(protocolName: protocolName, response: webSocketTask.response)
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
        reason: Data?
    ) {
        _ = reason
        recordClose(closeCode: closeCode, response: webSocketTask.response)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        recordCompletion(error: error, response: task.response)
    }
}

/// 真实 WebSocket 实现；`URLSession`/`URLSessionWebSocketTask` 仅允许出现在本文件（及 LLMClient 的 HTTP）。
final class URLSessionXunfeiV2Socket: XunfeiV2Socket {
    private let session: URLSession
    private let task: URLSessionWebSocketTask
    private let webSocketDelegate: XunfeiV2WebSocketDelegate

    init(url: URL, timeout: TimeInterval = 10) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = max(1, timeout)
        configuration.timeoutIntervalForResource = 600
        let webSocketDelegate = XunfeiV2WebSocketDelegate()
        let session = URLSession(
            configuration: configuration,
            delegate: webSocketDelegate,
            delegateQueue: nil
        )
        self.webSocketDelegate = webSocketDelegate
        self.session = session
        self.task = session.webSocketTask(with: url)
    }

    var connectionDiagnostic: String? {
        webSocketDelegate.snapshot()
    }

    func connect(url: URL) async throws {
        _ = url
        task.resume()
    }

    func sendText(_ text: String) async throws {
        try await task.send(.string(text))
    }

    func sendBinary(_ data: Data) async throws {
        try await task.send(.data(data))
    }

    /// WebSocket 协议级 ping（`URLSessionWebSocketTask.sendPing`），非业务 JSON 文本。
    func sendPing() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            task.sendPing { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    func receive() async throws -> XunfeiV2SocketMessage {
        do {
            let message = try await task.receive()
            switch message {
            case .string(let text):
                return .text(text)
            case .data(let data):
                return .binary(data)
            default:
                return .binary(Data())
            }
        } catch {
            webSocketDelegate.recordReceiveFailure(error: error, response: task.response)
            throw error
        }
    }

    func cancel() async {
        task.cancel(with: .goingAway, reason: nil)
        session.invalidateAndCancel()
    }

    deinit {
        task.cancel(with: .goingAway, reason: nil)
        session.invalidateAndCancel()
    }
}

enum XunfeiV2EngineError: Error, Equatable, LocalizedError {
    case invalidConfiguration
    case invalidEndpoint
    case handshakeFailed
    case transNotAvailable(code: Int?)
    case serverError(code: String?)
    case invalidMessage
    case transport
    case cancelled

    /// 中文简短提示；绝不包含密钥、完整 query 或服务端原始 message/sid。
    var userMessage: String {
        switch self {
        case .invalidConfiguration:
            return "讯飞同声传译配置无效"
        case .invalidEndpoint:
            return "讯飞同声传译地址无效"
        case .handshakeFailed:
            return "同声传译服务握手失败"
        case .transNotAvailable(let code):
            if let code {
                return "同声传译服务不可用（code \(code)）"
            }
            return "同声传译服务不可用"
        case .serverError(let code):
            if let code {
                return "同声传译服务返回错误（code \(code)）"
            }
            return "同声传译服务返回错误"
        case .invalidMessage:
            return "字幕服务返回了无法解析的消息"
        case .transport:
            return "字幕连接中断"
        case .cancelled:
            return "字幕连接已取消"
        }
    }

    var errorDescription: String? {
        userMessage
    }
}

/// 讯飞同声传译 V2.0 真实适配器（独立于 V1 占位）。
///
/// - 握手：`msg_type=action` / `action=started` 且 `extra_func.trans.code == 0`；
/// - 发送：握手成功后按 `audioInterval`（默认 40ms）发送 1280 字节二进制 PCM；
/// - 空闲：`pingInterval`（默认 5s）无发送时发 WebSocket 协议级 ping（非业务 JSON）；
/// - 结束：`finish()` 发送 `{"end":true}`，短暂等待后关闭并收尾；
/// - 接收：asr/trans 映射到 `XunfeiResultAssembler` 发出字幕；tts 与完成标记忽略；
/// - 传输错误：使用新 uuid/utc 重新签名重连；握手/协议不可恢复错误直接 `.failed`，不降级其他方案。
final class XunfeiV2TranslationEngine: SpeechTranslationEngine {
    let events: AsyncStream<TranslationEngineEvent>

    static let defaultSleep: @Sendable (TimeInterval) async -> Void = { seconds in
        guard seconds > 0 else { return }
        let nanoseconds = UInt64(seconds * 1_000_000_000)
        try? await Task.sleep(nanoseconds: nanoseconds)
    }

    private enum Phase {
        case idle
        case connecting
        case listening
        case reconnecting
        case ending
        case failed
    }

    private let configuration: XunfeiV2EngineConfiguration
    private let socketFactory: (URL) -> XunfeiV2Socket
    private let uuidProvider: () -> String
    private let now: @Sendable () -> Date
    private let audioSleep: @Sendable (TimeInterval) async -> Void
    private let pingSleep: @Sendable (TimeInterval) async -> Void
    private let reconnectSleep: @Sendable (TimeInterval) async -> Void
    private let finishSleep: @Sendable (TimeInterval) async -> Void
    private let jitterProvider: () -> TimeInterval

    private let continuation: AsyncStream<TranslationEngineEvent>.Continuation
    private let lock = NSLock()
    private let assemblerLock = NSLock()
    private var assembler: XunfeiResultAssembler

    private var phase: Phase = .idle
    private var currentSocket: XunfeiV2Socket?
    private var sessionID: UInt64 = 0
    private var receiveTask: Task<Void, Never>?
    private var sendTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?
    private var audioQueue: [Data] = []
    private var audioContinuation: AsyncStream<Void>.Continuation?
    private var lastActivityAt: Date
    private var reconnectAttempt = 0
    private var asrFrameCount = 0
    private var transFrameCount = 0
    private var handshakeMessageCount = 0
    private var handshakeIgnoredMessageCount = 0
    private var lastTransportErrorCode: Int?
    private var lastTransportErrorIsURLError = false
    private var lastSocketDiagnosticText: String?

    init(
        configuration: XunfeiV2EngineConfiguration,
        socketFactory: ((URL) -> XunfeiV2Socket)? = nil,
        uuidProvider: @escaping () -> String = { UUID().uuidString },
        now: @escaping @Sendable () -> Date = { Date() },
        audioSleep: @escaping @Sendable (TimeInterval) async -> Void = XunfeiV2TranslationEngine.defaultSleep,
        pingSleep: @escaping @Sendable (TimeInterval) async -> Void = XunfeiV2TranslationEngine.defaultSleep,
        reconnectSleep: @escaping @Sendable (TimeInterval) async -> Void = XunfeiV2TranslationEngine.defaultSleep,
        finishSleep: @escaping @Sendable (TimeInterval) async -> Void = XunfeiV2TranslationEngine.defaultSleep,
        jitterProvider: @escaping () -> TimeInterval = { Double.random(in: 0...0.2) },
        assembler: XunfeiResultAssembler = XunfeiResultAssembler()
    ) {
        self.configuration = configuration
        self.socketFactory = socketFactory ?? { url in
            URLSessionXunfeiV2Socket(url: url, timeout: configuration.handshakeTimeout)
        }
        self.uuidProvider = uuidProvider
        self.now = now
        self.audioSleep = audioSleep
        self.pingSleep = pingSleep
        self.reconnectSleep = reconnectSleep
        self.finishSleep = finishSleep
        self.jitterProvider = jitterProvider
        self.assembler = assembler
        self.lastActivityAt = now()
        let (stream, continuation) = AsyncStream<TranslationEngineEvent>.makeStream(bufferingPolicy: .unbounded)
        self.events = stream
        self.continuation = continuation
    }

    deinit {
        receiveTask?.cancel()
        sendTask?.cancel()
        pingTask?.cancel()
        audioContinuation?.finish()
        continuation.finish()
    }

    // MARK: - Test/diagnostic counters

    var receivedASRFrameCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return asrFrameCount
    }

    var receivedTransFrameCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return transFrameCount
    }

    /// 脱敏传输诊断（仅错误码，不含 URL/query/密钥）；用于 live smoke 判断 -1001 等网络错误。
    var lastTransportDiagnostic: String? {
        lock.lock()
        defer { lock.unlock() }
        guard let code = lastTransportErrorCode else { return nil }
        return lastTransportErrorIsURLError ? "URLError(\(code))" : "TransportError(\(code))"
    }

    /// 脱敏 WebSocket 连接阶段诊断：open/httpStatus/closeCode/complete/error，不含 URL/query/密钥。
    var lastSocketDiagnostic: String? {
        lock.lock()
        defer { lock.unlock() }
        return lastSocketDiagnosticText
    }

    var receivedHandshakeMessageCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return handshakeMessageCount
    }

    var ignoredHandshakeMessageCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return handshakeIgnoredMessageCount
    }

    // MARK: - SpeechTranslationEngine

    func connect() async throws {
        if Task.isCancelled {
            throw XunfeiV2EngineError.cancelled
        }
        emit(.state(.connecting))

        let url: URL
        do {
            url = try makeSignedURL()
        } catch {
            let mapped = mapError(error)
            emit(.state(.failed(mapped.userMessage)))
            throw mapped
        }

        let socket = socketFactory(url)
        do {
            try await socket.connect(url: url)
            let code = try await receiveHandshake(socket: socket)
            guard let code, code == 0 else {
                throw XunfeiV2EngineError.transNotAvailable(code: code)
            }
        } catch {
            rememberSocketDiagnostic(socket)
            await socket.cancel()
            let mapped = mapError(error)
            emit(.state(.failed(mapped.userMessage)))
            throw mapped
        }

        rememberSocketDiagnostic(socket)
        let generation = startSession(socket: socket, resetAssembler: true)
        let task = Task { [weak self] in
            _ = await self?.receiveLoop(socket: socket, generation: generation)
        }
        lock.lock()
        receiveTask = task
        lock.unlock()
        emit(.state(.listening))
    }

    func push(_ chunk: AudioChunk) async {
        let data = chunk.pcm16kLE
        lock.lock()
        guard phase == .listening else {
            lock.unlock()
            return
        }
        audioQueue.append(data)
        let overflow = audioQueue.count - configuration.maxQueuedAudioChunks
        if overflow > 0 {
            audioQueue.removeFirst(overflow)
        }
        let signal = audioContinuation
        lock.unlock()
        signal?.yield(())
    }

    func finish() async {
        lock.lock()
        if phase == .ending || phase == .idle {
            lock.unlock()
            return
        }
        phase = .ending
        let socket = currentSocket
        let oldSend = sendTask
        let oldPing = pingTask
        sendTask = nil
        pingTask = nil
        audioContinuation?.finish()
        audioContinuation = nil
        audioQueue.removeAll()
        lock.unlock()

        oldSend?.cancel()
        oldPing?.cancel()

        if let socket {
            try? await socket.sendText(XunfeiV2WireRequest.endMessage)
            if configuration.finishTimeout > 0 {
                await finishSleep(configuration.finishTimeout)
            }
            await socket.cancel()
        }

        lock.lock()
        let oldReceive = receiveTask
        receiveTask = nil
        lock.unlock()
        oldReceive?.cancel()

        let snapshots = finishAssembler()
        for snapshot in snapshots {
            emit(.caption(snapshot))
        }

        lock.lock()
        phase = .idle
        currentSocket = nil
        sessionID &+= 1
        lock.unlock()
        emit(.state(.idle))
    }

    func disconnect() async {
        lock.lock()
        let socket = currentSocket
        let oldSend = sendTask
        let oldPing = pingTask
        let oldReceive = receiveTask
        sendTask = nil
        pingTask = nil
        receiveTask = nil
        audioContinuation?.finish()
        audioContinuation = nil
        audioQueue.removeAll()
        phase = .ending
        lock.unlock()

        oldSend?.cancel()
        oldPing?.cancel()
        oldReceive?.cancel()
        if let socket {
            await socket.cancel()
        }

        resetAssembler()

        lock.lock()
        phase = .idle
        currentSocket = nil
        sessionID &+= 1
        lock.unlock()
        emit(.state(.idle))
    }

    // MARK: - Session / loops

    @discardableResult
    private func startSession(socket: XunfeiV2Socket, resetAssembler: Bool) -> UInt64 {
        if resetAssembler {
            self.resetAssembler()
        }
        let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .unbounded)
        lock.lock()
        sessionID &+= 1
        let generation = sessionID
        phase = .listening
        currentSocket = socket
        reconnectAttempt = 0
        lastActivityAt = now()
        audioQueue.removeAll()
        audioContinuation?.finish()
        audioContinuation = continuation
        sendTask?.cancel()
        pingTask?.cancel()
        let sendTask = Task { [weak self] in
            _ = await self?.sendLoop(socket: socket, generation: generation, stream: stream)
        }
        let pingTask = Task { [weak self] in
            _ = await self?.pingLoop(socket: socket, generation: generation)
        }
        self.sendTask = sendTask
        self.pingTask = pingTask
        lock.unlock()
        return generation
    }

    private func sendLoop(
        socket: XunfeiV2Socket,
        generation: UInt64,
        stream: AsyncStream<Void>
    ) async {
        for await _ in stream {
            if Task.isCancelled { break }
            while let data = popNextAudio() {
                if Task.isCancelled { break }
                guard isListening(generation: generation) else { return }
                do {
                    try await socket.sendBinary(data)
                    updateLastActivity()
                    await audioSleep(configuration.audioInterval)
                } catch {
                    if Task.isCancelled { return }
                    await socket.cancel()
                    return
                }
            }
        }
    }

    private func pingLoop(socket: XunfeiV2Socket, generation: UInt64) async {
        guard configuration.pingInterval > 0 else { return }
        while !Task.isCancelled {
            await pingSleep(configuration.pingInterval)
            if Task.isCancelled { return }
            guard isListening(generation: generation) else { return }
            let idle = now().timeIntervalSince(lastActivity())
            if idle >= configuration.pingInterval {
                do {
                    try await socket.sendPing()
                    updateLastActivity()
                } catch {
                    if Task.isCancelled { return }
                    await socket.cancel()
                    return
                }
            }
        }
    }

    private func receiveLoop(socket initialSocket: XunfeiV2Socket, generation initialGeneration: UInt64) async {
        var socket = initialSocket
        var generation = initialGeneration
        while !Task.isCancelled {
            do {
                let message = try await socket.receive()
                guard isSessionActive(generation: generation) else { return }
                try handleIncoming(message, now: now())
            } catch {
                if Task.isCancelled { return }
                rememberSocketDiagnostic(socket)
                let mapped = mapError(error)
                if mapped == .cancelled { return }
                if mapped == .transport {
                    guard isListening(generation: generation) else { return }
                    guard let next = await reconnect(oldSocket: socket, generation: generation) else { return }
                    socket = next.socket
                    generation = next.generation
                    continue
                }
                lock.lock()
                let ending = (phase == .ending || phase == .idle)
                lock.unlock()
                if ending { return }
                emit(.state(.failed(mapped.userMessage)))
                return
            }
        }
    }

    private func reconnect(
        oldSocket: XunfeiV2Socket,
        generation: UInt64
    ) async -> (socket: XunfeiV2Socket, generation: UInt64)? {
        guard isListening(generation: generation) else { return nil }
        lock.lock()
        guard phase == .listening else {
            lock.unlock()
            return nil
        }
        reconnectAttempt += 1
        let attempt = reconnectAttempt
        phase = .reconnecting
        let oldSend = sendTask
        let oldPing = pingTask
        sendTask = nil
        pingTask = nil
        audioContinuation?.finish()
        audioContinuation = nil
        audioQueue.removeAll()
        lock.unlock()

        oldSend?.cancel()
        oldPing?.cancel()
        await oldSocket.cancel()
        emit(.state(.reconnecting(attempt: attempt)))

        let delay = reconnectBackoff(attempt: attempt) + max(0, jitterProvider())
        await reconnectSleep(delay)
        if Task.isCancelled { return nil }

        lock.lock()
        let stillReconnecting = phase == .reconnecting
        lock.unlock()
        guard stillReconnecting else { return nil }

        do {
            let url = try makeSignedURL()
            let newSocket = socketFactory(url)
            try await newSocket.connect(url: url)
            let code = try await receiveHandshake(socket: newSocket)
            guard let code, code == 0 else {
                await newSocket.cancel()
                throw XunfeiV2EngineError.transNotAvailable(code: code)
            }
            let newGeneration = startSession(socket: newSocket, resetAssembler: true)
            emit(.state(.listening))
            return (socket: newSocket, generation: newGeneration)
        } catch {
            let mapped = mapError(error)
            emit(.state(.failed(mapped.userMessage)))
            lock.lock()
            if phase != .ending && phase != .idle {
                phase = .failed
            }
            currentSocket = nil
            lock.unlock()
            return nil
        }
    }

    private func reconnectBackoff(attempt: Int) -> TimeInterval {
        let table: [TimeInterval] = [0.5, 1.0, 2.0, 4.0, 8.0, 10.0]
        let index = max(0, min(attempt - 1, table.count - 1))
        return table[index]
    }

    private func receiveHandshake(socket: XunfeiV2Socket) async throws -> Int? {
        lock.lock()
        handshakeMessageCount = 0
        handshakeIgnoredMessageCount = 0
        lock.unlock()
        while !Task.isCancelled {
            let message = try await socket.receive()
            switch message {
            case .binary:
                recordHandshakeMessage(ignored: true)
                continue
            case .text(let text):
                let decoded: XunfeiV2DecodedMessage
                do {
                    decoded = try XunfeiV2WireModels.decode(text: text)
                } catch {
                    recordHandshakeMessage(ignored: true)
                    throw XunfeiV2EngineError.handshakeFailed
                }
                switch decoded {
                case .actionStarted(let code):
                    recordHandshakeMessage(ignored: false)
                    return code
                case .actionEnded(let code):
                    recordHandshakeMessage(ignored: false)
                    throw XunfeiV2EngineError.serverError(code: code)
                case .actionOther, .asr, .trans, .ttsIgnored, .completionMarkerIgnored, .ignored:
                    recordHandshakeMessage(ignored: true)
                    continue
                }
            }
        }
        throw XunfeiV2EngineError.cancelled
    }

    private func recordHandshakeMessage(ignored: Bool) {
        lock.lock()
        handshakeMessageCount += 1
        if ignored {
            handshakeIgnoredMessageCount += 1
        }
        lock.unlock()
    }

    private func handleIncoming(_ message: XunfeiV2SocketMessage, now: Date) throws {
        switch message {
        case .binary:
            return
        case .text(let text):
            let decoded: XunfeiV2DecodedMessage
            do {
                decoded = try XunfeiV2WireModels.decode(text: text)
            } catch {
                throw XunfeiV2EngineError.invalidMessage
            }
            switch decoded {
            case .actionStarted(let code):
                if let code, code != 0 {
                    throw XunfeiV2EngineError.transNotAvailable(code: code)
                }
            case .actionEnded(let code):
                throw XunfeiV2EngineError.serverError(code: code)
            case .asr(let fragment):
                lock.lock()
                asrFrameCount += 1
                lock.unlock()
                for snapshot in ingestRecognition(fragment, now: now) {
                    emit(.caption(snapshot))
                }
            case .trans(let fragment):
                lock.lock()
                transFrameCount += 1
                lock.unlock()
                for snapshot in ingestTranslation(fragment, now: now) {
                    emit(.caption(snapshot))
                }
            case .ttsIgnored, .completionMarkerIgnored, .ignored, .actionOther:
                return
            }
        }
    }

    // MARK: - Assembler

    private func ingestRecognition(_ fragment: XunfeiV2ASRFragment, now: Date) -> [CaptionSnapshot] {
        let normalized = XunfeiRecognitionFragment(
            sentenceKey: fragment.sentenceKey,
            text: fragment.text,
            pgs: nil,
            rg: nil,
            isFinal: fragment.isFinal,
            isLast: false
        )
        assemblerLock.lock()
        defer { assemblerLock.unlock() }
        return assembler.ingestRecognition(normalized, now: now)
    }

    private func ingestTranslation(_ fragment: XunfeiV2TransFragment, now: Date) -> [CaptionSnapshot] {
        let normalized = XunfeiTranslationFragment(
            sentenceKey: fragment.sentenceKey,
            src: fragment.src,
            dst: fragment.dst,
            isFinal: fragment.isFinal
        )
        assemblerLock.lock()
        defer { assemblerLock.unlock() }
        return assembler.ingestTranslation(normalized, now: now)
    }

    private func finishAssembler() -> [CaptionSnapshot] {
        assemblerLock.lock()
        defer { assemblerLock.unlock() }
        return assembler.finish()
    }

    private func resetAssembler() {
        assemblerLock.lock()
        defer { assemblerLock.unlock() }
        assembler.reset()
    }

    // MARK: - State helpers

    private func isListening(generation: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return phase == .listening && sessionID == generation
    }

    private func isSessionActive(generation: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return (phase == .listening || phase == .ending) && sessionID == generation
    }

    private func popNextAudio() -> Data? {
        lock.lock()
        defer { lock.unlock() }
        guard !audioQueue.isEmpty else { return nil }
        return audioQueue.removeFirst()
    }

    private func lastActivity() -> Date {
        lock.lock()
        defer { lock.unlock() }
        return lastActivityAt
    }

    private func updateLastActivity() {
        let current = now()
        lock.lock()
        lastActivityAt = current
        lock.unlock()
    }

    private func emit(_ event: TranslationEngineEvent) {
        continuation.yield(event)
    }

    // MARK: - Auth / error mapping

    private func makeSignedURL() throws -> URL {
        guard let endpoint = URL(string: configuration.endpointURLString) else {
            throw XunfeiV2EngineError.invalidEndpoint
        }
        // 凭证进入签名前去除首尾空白（防止环境变量自带换行/空格导致签名失败）；绝不记录凭证内容。
        let appId = configuration.appId.trimmingCharacters(in: .whitespacesAndNewlines)
        let apiKey = configuration.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let apiSecret = configuration.apiSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        let params = XunfeiV2AuthParams.defaultParams(
            appId: appId,
            accessKeyId: apiKey,
            uuid: uuidProvider(),
            utc: XunfeiV2Auth.utcString(now()),
            lang: configuration.lang,
            targetLang: configuration.targetLang,
            codec: configuration.codec,
            sampleRate: configuration.sampleRate,
            transType: configuration.transType,
            useTTS: configuration.useTTS,
            transStrategy: configuration.transStrategy
        )
        do {
            return try XunfeiV2Auth.signedURL(
                endpoint: endpoint,
                params: params,
                apiSecret: apiSecret
            )
        } catch let error as XunfeiV2AuthError {
            throw mapAuthError(error)
        } catch {
            throw XunfeiV2EngineError.invalidEndpoint
        }
    }

    private func mapAuthError(_ error: XunfeiV2AuthError) -> XunfeiV2EngineError {
        switch error {
        case .invalidEndpoint, .unsupportedScheme, .missingHost, .missingPath:
            return .invalidEndpoint
        case .invalidConfiguration:
            return .invalidConfiguration
        }
    }

    private func rememberSocketDiagnostic(_ socket: XunfeiV2Socket) {
        guard let diagnostic = socket.connectionDiagnostic, !diagnostic.isEmpty else { return }
        lock.lock()
        lastSocketDiagnosticText = diagnostic
        lock.unlock()
    }

    private func mapError(_ error: Error) -> XunfeiV2EngineError {
        if let engineError = error as? XunfeiV2EngineError {
            return engineError
        }
        if error is CancellationError {
            return .cancelled
        }
        if let urlError = error as? URLError, urlError.code == .cancelled {
            return .cancelled
        }
        if let urlError = error as? URLError {
            lock.lock()
            lastTransportErrorCode = urlError.code.rawValue
            lastTransportErrorIsURLError = true
            lock.unlock()
            return .transport
        }
        if let nsError = error as? NSError {
            lock.lock()
            lastTransportErrorCode = nsError.code
            lastTransportErrorIsURLError = false
            lock.unlock()
            return .transport
        }
        if let authError = error as? XunfeiV2AuthError {
            return mapAuthError(authError)
        }
        return .transport
    }
}

extension XunfeiV2TranslationEngine: XunfeiConnectionDiagnosticsProviding {}
