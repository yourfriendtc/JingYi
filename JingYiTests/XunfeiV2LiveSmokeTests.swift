import Network
import XCTest
@testable import JingYi

/// Gated live smoke test for Xunfei V2.
/// Default: skipped. Provide credentials/audio via local environment variables only (never commit secrets):
///   XUNFEI_V2_APP_ID, XUNFEI_V2_API_KEY, XUNFEI_V2_API_SECRET, XUNFEI_V2_TEST_PCM_PATH
/// Also accepts `TEST_RUNNER_`-prefixed copies for xcodebuild test runner forwarding.
/// PCM format: 16 kHz, 16-bit signed LE, mono raw PCM; short English speech.
/// Diagnostics print only redacted handshake status, frame counts and sanitized error codes/messages.
final class XunfeiV2LiveSmokeTests: XCTestCase {

    func testLiveShortEnglishAudioReceivesASRAndTransFrames() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let rawAppId = environmentValue("XUNFEI_V2_APP_ID", in: environment),
              let rawApiKey = environmentValue("XUNFEI_V2_API_KEY", in: environment),
              let rawApiSecret = environmentValue("XUNFEI_V2_API_SECRET", in: environment),
              let pcmPath = environmentValue("XUNFEI_V2_TEST_PCM_PATH", in: environment) else {
            throw XCTSkip("未提供真实讯飞 V2 凭证/测试音频（XUNFEI_V2_APP_ID / XUNFEI_V2_API_KEY / XUNFEI_V2_API_SECRET / XUNFEI_V2_TEST_PCM_PATH），跳过真实冒烟测试")
        }
        let appId = rawAppId.trimmingCharacters(in: .whitespacesAndNewlines)
        let apiKey = rawApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let apiSecret = rawApiSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        logDiagnostic("credentials rawAppIdLen=\(rawAppId.count) appIdLen=\(appId.count) rawApiKeyLen=\(rawApiKey.count) apiKeyLen=\(apiKey.count) rawApiSecretLen=\(rawApiSecret.count) apiSecretLen=\(apiSecret.count)")
        guard !appId.isEmpty, !apiKey.isEmpty, !apiSecret.isEmpty else {
            logDiagnostic("credentials=emptyAfterTrim")
            XCTFail("真实凭证去除首尾空白后为空")
            return
        }

        let pcmURL = URL(fileURLWithPath: pcmPath)
        let pcmData: Data
        do {
            pcmData = try Data(contentsOf: pcmURL)
        } catch {
            throw XCTSkip("无法读取测试 PCM 文件：\(pcmURL.lastPathComponent)")
        }
        guard !pcmData.isEmpty else {
            throw XCTSkip("测试 PCM 文件为空")
        }

        let configuration = XunfeiV2EngineConfiguration(
            appId: appId,
            apiKey: apiKey,
            apiSecret: apiSecret,
            lang: "en",
            targetLang: "cn",
            codec: "pcm",
            sampleRate: 16_000,
            transType: "normal",
            useTTS: false,
            transStrategy: nil,
            audioInterval: 0.04,
            pingInterval: 5.0,
            maxQueuedAudioChunks: 38,
            handshakeTimeout: 15,
            finishTimeout: 1.0
        )
        let engine = XunfeiV2TranslationEngine(configuration: configuration)
        let recorder = XunfeiV2EventRecorder()
        let collector = Task {
            for await event in engine.events {
                recorder.append(event)
            }
        }
        defer {
            collector.cancel()
            Task { await engine.disconnect() }
        }

        let preflight = await runSameHostHTTPPreflight()
        logDiagnostic("preflight=\(preflight)")
        let rawProbeURL = makeRawProbeSignedURL(appId: appId, apiKey: apiKey, apiSecret: apiSecret)
        let rawUpgrade = await runRawWebSocketUpgradeProbe(signedURL: rawProbeURL)
        logDiagnostic("rawUpgrade=\(rawUpgrade)")
        logDiagnostic("handshake=connecting pcmBytes=\(pcmData.count)")
        do {
            try await engine.connect()
        } catch let error as XunfeiV2EngineError {
            let summary = redactedErrorSummary(error)
            let transport = engine.lastTransportDiagnostic.map { " transport=\($0)" } ?? ""
            let socketDiagnostic = engine.lastSocketDiagnostic.map { " socket=\($0)" } ?? ""
            let handshakeCounts = "handshakeMessages=\(engine.receivedHandshakeMessageCount) ignoredHandshake=\(engine.ignoredHandshakeMessageCount)"
            logDiagnostic("handshake=failure \(summary)\(transport)\(socketDiagnostic) \(handshakeCounts) asrFrames=\(engine.receivedASRFrameCount) transFrames=\(engine.receivedTransFrameCount)")
            XCTFail("真实握手失败：\(summary)\(transport)\(socketDiagnostic)。若英文→中文返回额外错误，停止并报告，不切换其他方案。")
            return
        } catch {
            let socketDiagnostic = engine.lastSocketDiagnostic.map { " socket=\($0)" } ?? ""
            let handshakeCounts = "handshakeMessages=\(engine.receivedHandshakeMessageCount) ignoredHandshake=\(engine.ignoredHandshakeMessageCount)"
            logDiagnostic("handshake=failure other(redacted)\(socketDiagnostic) \(handshakeCounts) asrFrames=\(engine.receivedASRFrameCount) transFrames=\(engine.receivedTransFrameCount)")
            XCTFail("真实握手失败（已脱敏）")
            return
        }

        await Task.yield()
        let handshakeState = recorder.states.contains(.listening) ? "listening" : "connected"
        let successSocketDiagnostic = engine.lastSocketDiagnostic.map { " socket=\($0)" } ?? ""
        logDiagnostic("handshake=success state=\(handshakeState)\(successSocketDiagnostic)")

        var offset = 0
        var sequence: UInt64 = 0
        while offset < pcmData.count {
            let end = min(offset + AudioChunk.bytesPerChunk, pcmData.count)
            var chunkData = pcmData.subdata(in: offset..<end)
            if chunkData.count < AudioChunk.bytesPerChunk {
                chunkData.append(Data(count: AudioChunk.bytesPerChunk - chunkData.count))
            }
            await engine.push(AudioChunk(
                sequence: sequence,
                pcm16kLE: chunkData,
                capturedAt: Date()
            ))
            sequence += 1
            offset = end
            try? await Task.sleep(nanoseconds: 40_000_000)
        }

        // 给服务端留出返回 trans 帧的时间；超时后继续结束并报告脱敏计数。
        let transDeadline = Date().addingTimeInterval(3.0)
        while engine.receivedTransFrameCount == 0 && Date() < transDeadline {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }

        await engine.finish()
        try? await Task.sleep(nanoseconds: 500_000_000)

        let asrFrames = engine.receivedASRFrameCount
        let transFrames = engine.receivedTransFrameCount
        let listening = recorder.states.contains(.listening)
        logDiagnostic("result handshakeListening=\(listening) asrFrames=\(asrFrames) transFrames=\(transFrames)")
        if let failedMessage = recorder.states.reversed().compactMap({ state -> String? in
            if case .failed(let message) = state {
                return message
            }
            return nil
        }).first {
            logDiagnostic("engineState=failed message=\(failedMessage)")
        }

        XCTAssertTrue(listening, "握手应成功（extra_func.trans.code == 0）")
        XCTAssertGreaterThanOrEqual(engine.receivedASRFrameCount, 1, "真实接口应至少返回一条 res_type=asr 帧（asrFrames=\(asrFrames) transFrames=\(transFrames)）")
        XCTAssertGreaterThanOrEqual(engine.receivedTransFrameCount, 1, "真实接口应至少返回一条 res_type=trans 帧；若始终没有 trans 帧，请停止并报告，不切换方案（asrFrames=\(asrFrames) transFrames=\(transFrames)）")
    }

    private func environmentValue(_ name: String, in environment: [String: String]) -> String? {
        if let value = environment[name], !value.isEmpty {
            return value
        }
        if let value = environment["TEST_RUNNER_\(name)"], !value.isEmpty {
            return value
        }
        return nil
    }

    /// 模拟器内对同一 host/path 做无凭证 HTTPS GET 预检（覆盖 DNS/TCP/TLS/HTTP），不涉及签名 URL。
    private func runSameHostHTTPPreflight() async -> String {
        guard let wssURL = URL(string: XunfeiV2Auth.endpointURLString),
              var components = URLComponents(url: wssURL, resolvingAgainstBaseURL: false) else {
            return "invalidEndpoint"
        }
        components.scheme = "https"
        components.query = nil
        guard let url = components.url else {
            return "invalidURL"
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 15
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 10
        do {
            let (_, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse {
                return "ok httpStatus=\(http.statusCode)"
            }
            return "ok httpStatus=nil"
        } catch let error as URLError {
            return "failure URLError(\(error.code.rawValue))"
        } catch {
            return "failure Error"
        }
    }

    /// 构造与引擎相同参数/签名的 URL，仅用于模拟器内原始 TLS Upgrade 诊断；绝不打印 URL/query。
    private func makeRawProbeSignedURL(appId: String, apiKey: String, apiSecret: String) -> URL? {
        let params = XunfeiV2AuthParams.defaultParams(
            appId: appId,
            accessKeyId: apiKey,
            uuid: UUID().uuidString,
            utc: XunfeiV2Auth.utcString(Date()),
            lang: "en",
            targetLang: "cn",
            codec: "pcm",
            sampleRate: 16_000,
            transType: "normal",
            useTTS: false,
            transStrategy: nil
        )
        return try? XunfeiV2Auth.signedURL(params: params, apiSecret: apiSecret)
    }

    private func redactedErrorSummary(_ error: XunfeiV2EngineError) -> String {
        switch error {
        case .transNotAvailable(let code):
            let codeText = code.map(String.init) ?? "nil"
            return "transNotAvailable code=\(codeText) message=\(error.userMessage)"
        case .serverError(let code):
            let codeText = sanitizedCode(code)
            return "serverError code=\(codeText) message=\(error.userMessage)"
        default:
            return "message=\(error.userMessage)"
        }
    }

    private func sanitizedCode(_ code: String?) -> String {
        guard let code, !code.isEmpty else { return "nil" }
        let allowed = code.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        return String(allowed.prefix(32))
    }

    private func logDiagnostic(_ message: String) {
        let line = "XUNFEI_V2_LIVE_SMOKE \(message)"
        print(line)
        let attachment = XCTAttachment(string: line)
        attachment.name = "xunfei-live-smoke-diagnostics"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

private final class RawProbeGate: @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?

    func setIfEmpty(_ newValue: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard value == nil else { return false }
        value = newValue
        return true
    }

    var current: String {
        lock.lock()
        defer { lock.unlock() }
        return value ?? ""
    }
}

private final class RawProbeBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func append(_ newData: Data) {
        lock.lock()
        data.append(newData)
        lock.unlock()
    }

    var snapshot: Data {
        lock.lock()
        defer { lock.unlock() }
        return data
    }
}

/// 原始 TLS WebSocket Upgrade 探测：只返回落库的阶段/状态码/标签，不返回 URL、query 或服务端原文。
private func runRawWebSocketUpgradeProbe(signedURL: URL?) async -> String {
    guard let signedURL,
          let components = URLComponents(url: signedURL, resolvingAgainstBaseURL: false),
          let host = components.host, !host.isEmpty else {
        return "invalidURL"
    }
    let port = UInt16(components.port ?? 443)
    let path = components.percentEncodedPath.isEmpty ? "/" : components.percentEncodedPath
    let pathAndQuery: String
    if let query = components.percentEncodedQuery, !query.isEmpty {
        pathAndQuery = path + "?" + query
    } else {
        pathAndQuery = path
    }
    return await Task.detached(priority: .utility) {
        blockingRawWebSocketUpgradeProbe(host: host, port: port, pathAndQuery: pathAndQuery)
    }.value
}

private func blockingRawWebSocketUpgradeProbe(host: String, port: UInt16, pathAndQuery: String) -> String {
    guard let nwPort = NWEndpoint.Port(rawValue: port) else {
        return "invalidPort"
    }
    let queue = DispatchQueue(label: "jingyi.xunfei.raw-upgrade-probe")
    let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tls)
    defer { connection.cancel() }

    let readyState = RawProbeGate()
    let readySemaphore = DispatchSemaphore(value: 0)
    connection.stateUpdateHandler = { state in
        switch state {
        case .ready:
            if readyState.setIfEmpty("ready") { readySemaphore.signal() }
        case .failed:
            if readyState.setIfEmpty("failed") { readySemaphore.signal() }
        case .waiting:
            if readyState.setIfEmpty("waiting") { readySemaphore.signal() }
        case .cancelled:
            if readyState.setIfEmpty("cancelled") { readySemaphore.signal() }
        default:
            break
        }
    }
    connection.start(queue: queue)
    if readySemaphore.wait(timeout: .now() + 10) == .timedOut {
        return "connect=timeout"
    }
    if readyState.current != "ready" {
        return "connect=\(readyState.current)"
    }

    let request = [
        "GET \(pathAndQuery) HTTP/1.1",
        "Host: \(host)",
        "Upgrade: websocket",
        "Connection: Upgrade",
        "Sec-WebSocket-Key: MDEyMzQ1Njc4OWFiY2RlZg==",
        "Sec-WebSocket-Version: 13",
        "",
        ""
    ].joined(separator: "\r\n")

    let sendState = RawProbeGate()
    let sendSemaphore = DispatchSemaphore(value: 0)
    connection.send(content: Data(request.utf8), completion: .contentProcessed { error in
        sendState.setIfEmpty(error == nil ? "ok" : "error")
        sendSemaphore.signal()
    })
    if sendSemaphore.wait(timeout: .now() + 5) == .timedOut {
        return "send=timeout"
    }
    if sendState.current != "ok" {
        return "send=error"
    }

    let buffer = RawProbeBuffer()
    let deadline = Date().addingTimeInterval(8)
    let headerTerminator = Data("\r\n\r\n".utf8)
    while buffer.snapshot.range(of: headerTerminator) == nil && Date() < deadline {
        let receiveState = RawProbeGate()
        let receiveSemaphore = DispatchSemaphore(value: 0)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, isComplete, error in
            if let data, !data.isEmpty {
                buffer.append(data)
            }
            if error != nil {
                receiveState.setIfEmpty("error")
            } else if isComplete {
                receiveState.setIfEmpty("complete")
            } else {
                receiveState.setIfEmpty("data")
            }
            receiveSemaphore.signal()
        }
        let waitSeconds = max(0.1, min(2.0, deadline.timeIntervalSinceNow))
        if receiveSemaphore.wait(timeout: .now() + waitSeconds) == .timedOut {
            return "receive=timeout"
        }
        if receiveState.current == "error" {
            return "receive=error"
        }
        if receiveState.current == "complete" {
            break
        }
    }

    let raw = buffer.snapshot
    guard let headerText = String(data: raw, encoding: .utf8)
        ?? String(data: raw, encoding: .isoLatin1) else {
        return "status=unreadable"
    }
    let firstLine = headerText.components(separatedBy: "\r\n").first ?? ""
    let parts = firstLine.split(separator: " ")
    guard parts.count >= 2 else {
        return "status=malformed"
    }
    let statusCode = parts[1].filter { $0.isNumber }
    guard !statusCode.isEmpty else {
        return "status=malformed"
    }
    return "status=\(statusCode) label=\(rawProbeStatusLabel(statusCode))"
}

private func rawProbeStatusLabel(_ code: String) -> String {
    switch code {
    case "101": return "switchingProtocols"
    case "35001": return "authFailed"
    case "35002": return "insufficientQuota"
    case "35004": return "appIdNotFound"
    case "35005": return "appIdDisabled"
    case "35006": return "concurrentLimitReached"
    case "35007": return "concurrencyNotConfigured"
    case "35010": return "accessKeyIdNotFound"
    case "35013": return "timezoneFormatError"
    case "35014": return "timestampSkewTooLarge"
    case "35015": return "paramEmpty"
    case "35016": return "paramFormatError"
    case "35017": return "accessKeyIdMismatch"
    case "35019": return "accessSourceNotAllowed"
    case "35020": return "languageUnsupported"
    case "35021": return "sourceInfoTooLong"
    case "35022": return "asrQuotaExceeded"
    case "35030": return "signatureExpired"
    case "35031": return "accountExpired"
    case "35032": return "noTranslationPermission"
    case "35033": return "noTTSPermission"
    case "35099": return "unknownError"
    case "37000": return "parameterWrong"
    case "100002": return "signatureError"
    default: return "other"
    }
}
