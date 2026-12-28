import Foundation

struct ConnectionTestResult: Equatable, Sendable {
    let success: Bool
    let message: String

    static func success(_ message: String) -> ConnectionTestResult {
        ConnectionTestResult(success: true, message: message)
    }

    static func failure(_ message: String) -> ConnectionTestResult {
        ConnectionTestResult(success: false, message: message)
    }
}

// MARK: - LLM 测试连接

@MainActor
protocol LLMConnectionTesting: AnyObject {
    func test(configuration: LLMConfiguration) async -> ConnectionTestResult
}

/// 设置页/向导「测试连接」：用同一个 LLMClient 发最小流式请求（system `Reply with OK.`、user `ping`、max_tokens 8），
/// 收到非空文本即成功；不经过备课检索，不影响索引，不修改正式配置。
@MainActor
final class LLMConnectionTester: LLMConnectionTesting {
    private let clientFactory: (LLMConfiguration) -> LLMClient

    init(clientFactory: @escaping (LLMConfiguration) -> LLMClient) {
        self.clientFactory = clientFactory
    }

    func test(configuration: LLMConfiguration) async -> ConnectionTestResult {
        let trimmedBaseURL = configuration.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedModel = configuration.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedKey = configuration.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            return .failure("请先填写 AI 服务 API Key")
        }
        guard !trimmedModel.isEmpty else {
            return .failure("请先填写模型名称")
        }
        do {
            _ = try LLMURLNormalizer.chatCompletionsURL(from: trimmedBaseURL, allowInsecureHTTP: false)
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? "AI 服务地址格式无效"
            return .failure(message)
        }

        var testConfig = configuration
        testConfig.baseURL = trimmedBaseURL
        testConfig.model = trimmedModel
        testConfig.apiKey = trimmedKey
        testConfig.maxTokens = 8
        testConfig.allowInsecureHTTP = false

        let client = clientFactory(testConfig)
        let messages = [
            ChatMessage(role: .system, content: "Reply with OK."),
            ChatMessage(role: .user, content: "ping")
        ]
        var receivedText = false
        do {
            for try await delta in client.stream(messages: messages) {
                if Task.isCancelled {
                    return .failure(LLMClientError.cancelled.userMessage)
                }
                if !delta.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    receivedText = true
                    break
                }
            }
        } catch let error as LLMClientError {
            return .failure(error.userMessage)
        } catch is CancellationError {
            return .failure(LLMClientError.cancelled.userMessage)
        } catch {
            return .failure(LLMClientError.mapTransportError(error).userMessage)
        }
        return receivedText
            ? .success("测试成功：已收到 AI 回复")
            : .failure(LLMClientError.emptyResponse.userMessage)
    }
}

// MARK: - 讯飞 V2 测试连接

@MainActor
protocol XunfeiConnectionTesting: AnyObject {
    func test(credentials: XunfeiCredentials, requestMicrophone: Bool) async -> ConnectionTestResult
}

/// 讯飞 V2 引擎的脱敏帧计数诊断能力；测试连接超时时只读取计数，不接触原始响应/密钥/URL。
protocol XunfeiConnectionDiagnosticsProviding: AnyObject {
    var receivedASRFrameCount: Int { get }
    var receivedTransFrameCount: Int { get }
}

@MainActor
private final class XunfeiConnectionProbe {
    var receivedBilingualCaption = false
    var sawEnglishFragment = false
    var sawChineseFragment = false
    var failureMessage: String?
}

/// 讯飞 V2 测试连接：握手成功 → 采集约 6 秒麦克风音频推给引擎 → 最多等待 15 秒同时含英文与中文的 `.caption`。
/// 不切换其他方案，不读取/打印完整 query、密钥或原始响应；测试可注入假引擎/假音频/假权限。
@MainActor
final class XunfeiConnectionTester: XunfeiConnectionTesting {
    private let engineFactory: (XunfeiV2EngineConfiguration) -> SpeechTranslationEngine
    private let audio: AudioChunkSource
    private let microphonePermission: MicrophonePermissionProviding
    private let captureDuration: TimeInterval
    private let translationTimeout: TimeInterval
    private let pollInterval: TimeInterval
    private let sleep: @Sendable (TimeInterval) async -> Void

    init(
        engineFactory: @escaping (XunfeiV2EngineConfiguration) -> SpeechTranslationEngine,
        audio: AudioChunkSource,
        microphonePermission: MicrophonePermissionProviding,
        captureDuration: TimeInterval = 6.0,
        translationTimeout: TimeInterval = 15.0,
        pollInterval: TimeInterval = 0.1,
        sleep: @escaping @Sendable (TimeInterval) async -> Void = { seconds in
            guard seconds > 0 else { return }
            let nanoseconds = UInt64(seconds * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanoseconds)
        }
    ) {
        self.engineFactory = engineFactory
        self.audio = audio
        self.microphonePermission = microphonePermission
        self.captureDuration = max(0, captureDuration)
        self.translationTimeout = max(0, translationTimeout)
        self.pollInterval = max(0.01, pollInterval)
        self.sleep = sleep
    }

    func test(credentials: XunfeiCredentials, requestMicrophone: Bool) async -> ConnectionTestResult {
        guard credentials.isComplete else {
            return .failure("请先填写讯飞 AppID、APIKey 和 APISecret")
        }

        var permissionStatus = microphonePermission.currentStatus()
        if permissionStatus == .undetermined && requestMicrophone {
            let granted = await microphonePermission.request()
            permissionStatus = granted ? .granted : .denied
        }
        guard permissionStatus == .granted else {
            return .failure("麦克风权限未授权，请先授权麦克风")
        }

        let configuration = XunfeiV2EngineConfiguration(
            endpointURLString: XunfeiV2Auth.endpointURLString,
            appId: credentials.appId.trimmingCharacters(in: .whitespacesAndNewlines),
            apiKey: credentials.apiKey.trimmingCharacters(in: .whitespacesAndNewlines),
            apiSecret: credentials.apiSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        let engine = engineFactory(configuration)
        let events = engine.events
        let probe = XunfeiConnectionProbe()
        let collector = Task { @MainActor in
            for await event in events {
                switch event {
                case .caption(let snapshot):
                    let hasEnglish = !snapshot.english.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    let hasChinese = !snapshot.chinese.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    if hasEnglish {
                        probe.sawEnglishFragment = true
                    }
                    if hasChinese {
                        probe.sawChineseFragment = true
                    }
                    if hasEnglish && hasChinese {
                        probe.receivedBilingualCaption = true
                        return
                    }
                case .state(.failed(let message)):
                    probe.failureMessage = message
                    return
                default:
                    continue
                }
            }
        }
        await Task.yield()

        do {
            try await engine.connect()
        } catch {
            collector.cancel()
            await engine.disconnect()
            return .failure(Self.sanitizedMessage(for: error, fallback: "讯飞连接失败"))
        }

        do {
            try audio.start()
        } catch {
            collector.cancel()
            await engine.finish()
            await engine.disconnect()
            let message = (error as? LocalizedError)?.errorDescription ?? "麦克风启动失败"
            return .failure(message)
        }

        let source = audio
        let chunkTask = Task { @MainActor [source, engine] in
            for await chunk in source.chunks {
                if Task.isCancelled { break }
                await engine.push(chunk)
            }
        }
        await sleep(captureDuration)
        audio.stop()
        chunkTask.cancel()

        var elapsed: TimeInterval = 0
        while !probe.receivedBilingualCaption,
              probe.failureMessage == nil,
              elapsed < translationTimeout {
            await sleep(pollInterval)
            elapsed += pollInterval
        }

        collector.cancel()
        await engine.finish()
        await engine.disconnect()

        if let failureMessage = probe.failureMessage {
            return .failure(failureMessage)
        }
        if probe.receivedBilingualCaption {
            return .success("测试成功：已收到识别/翻译结果")
        }
        let frameCounts = Self.frameCounts(from: engine)
        let english = probe.sawEnglishFragment ? "有" : "无"
        let chinese = probe.sawChineseFragment ? "有" : "无"
        return .failure("测试超时：未收到翻译结果（ASR 帧数 \(frameCounts.asr)，trans 帧数 \(frameCounts.trans)，英文片段 \(english)，中文片段 \(chinese)）")
    }

    private static func frameCounts(from engine: SpeechTranslationEngine) -> (asr: Int, trans: Int) {
        guard let diagnostics = engine as? XunfeiConnectionDiagnosticsProviding else {
            return (0, 0)
        }
        return (diagnostics.receivedASRFrameCount, diagnostics.receivedTransFrameCount)
    }

    private static func sanitizedMessage(for error: Error, fallback: String) -> String {
        if let engineError = error as? XunfeiV2EngineError {
            return engineError.userMessage
        }
        return fallback
    }
}
