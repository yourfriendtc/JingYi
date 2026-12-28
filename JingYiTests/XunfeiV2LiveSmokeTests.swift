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
