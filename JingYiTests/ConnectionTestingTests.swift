import XCTest
@testable import JingYi

@MainActor
final class ConnectionTestingTests: XCTestCase {
    private let immediateSleep: @Sendable (TimeInterval) async -> Void = { _ in
        await Task.yield()
    }

    private func makeLLMConfiguration(maxTokens: Int = 800) -> LLMConfiguration {
        let key = "test-llm-key"
        return LLMConfiguration(
            baseURL: "https://api.deepseek.com",
            model: "deepseek-flash",
            apiKey: key,
            maxTokens: maxTokens
        )
    }

    private func makeXunfeiCredentials() -> XunfeiCredentials {
        let appId = "test-app-id"
        let dummyAPIKey = "test-api-key"
        let apiSecret = "test-api-secret"
        return XunfeiCredentials(appId: appId, apiKey: dummyAPIKey, apiSecret: apiSecret)
    }

    // MARK: - LLM connection test

    func testLLMTesterSendsSystemReplyWithOKUserPingAndMaxTokens8() async {
        let fake = FakeLLMClient(scripts: [[.delta("OK")]])
        let factory = RecordingLLMClientFactory(client: fake)
        let tester = LLMConnectionTester(clientFactory: factory.make)

        let result = await tester.test(configuration: makeLLMConfiguration())
        XCTAssertTrue(result.success)
        XCTAssertEqual(factory.configurations.count, 1)
        XCTAssertEqual(factory.configurations.first?.maxTokens, 8)
        XCTAssertEqual(fake.requests.count, 1)
        XCTAssertEqual(fake.requests.first?.count, 2)
        XCTAssertEqual(fake.requests.first?.first?.role, .system)
        XCTAssertEqual(fake.requests.first?.first?.content, "Reply with OK.")
        XCTAssertEqual(fake.requests.first?.last?.role, .user)
        XCTAssertEqual(fake.requests.first?.last?.content, "ping")
    }

    func testLLMTesterSucceedsOnNonEmptyDelta() async {
        let fake = FakeLLMClient(scripts: [[.delta("  "), .delta("OK")]])
        let factory = RecordingLLMClientFactory(client: fake)
        let tester = LLMConnectionTester(clientFactory: factory.make)

        let result = await tester.test(configuration: makeLLMConfiguration())
        XCTAssertTrue(result.success)
        XCTAssertEqual(result.message, "测试成功：已收到 AI 回复")
    }

    func testLLMTesterFailsOnEmptyStreamAndMapsErrorsWithoutSecrets() async {
        let emptyFake = FakeLLMClient(scripts: [[]])
        let emptyTester = LLMConnectionTester(clientFactory: RecordingLLMClientFactory(client: emptyFake).make)
        let emptyResult = await emptyTester.test(configuration: makeLLMConfiguration())
        XCTAssertFalse(emptyResult.success)
        XCTAssertEqual(emptyResult.message, "AI 返回了空回答")

        let authFake = FakeLLMClient(scripts: [[.fail(.authentication)]])
        let authTester = LLMConnectionTester(clientFactory: RecordingLLMClientFactory(client: authFake).make)
        let authResult = await authTester.test(configuration: makeLLMConfiguration())
        XCTAssertFalse(authResult.success)
        XCTAssertEqual(authResult.message, "AI 服务鉴权失败，请检查设置")
        XCTAssertFalse(authResult.message.contains("test-llm-key"))

        let rateFake = FakeLLMClient(scripts: [[.fail(.rateLimited)]])
        let rateTester = LLMConnectionTester(clientFactory: RecordingLLMClientFactory(client: rateFake).make)
        let rateResult = await rateTester.test(configuration: makeLLMConfiguration())
        XCTAssertFalse(rateResult.success)
        XCTAssertEqual(rateResult.message, "AI 服务繁忙，请稍后再试")
        XCTAssertFalse(rateResult.message.contains("test-llm-key"))
    }

    func testLLMTesterDoesNotTouchKnowledgeRetriever() async {
        let fake = FakeLLMClient(scripts: [[.delta("OK")]])
        let tester = LLMConnectionTester(clientFactory: RecordingLLMClientFactory(client: fake).make)
        let result = await tester.test(configuration: makeLLMConfiguration())
        XCTAssertTrue(result.success)
        let messages = fake.requests.first ?? []
        XCTAssertEqual(messages.map { $0.content }, ["Reply with OK.", "ping"])
    }

    func testLLMTesterValidatesBeforeCallingClient() async {
        let fake = FakeLLMClient(scripts: [[.delta("OK")]])
        let factory = RecordingLLMClientFactory(client: fake)
        let tester = LLMConnectionTester(clientFactory: factory.make)

        let emptyKey = ""
        let missingKeyConfig = LLMConfiguration(
            baseURL: "https://api.deepseek.com",
            model: "deepseek-flash",
            apiKey: emptyKey
        )
        let missingKeyResult = await tester.test(configuration: missingKeyConfig)
        XCTAssertFalse(missingKeyResult.success)
        XCTAssertEqual(factory.configurations.count, 0)

        let insecureKey = "test-llm-key"
        let insecureConfig = LLMConfiguration(
            baseURL: "http://example.com",
            model: "deepseek-flash",
            apiKey: insecureKey
        )
        let insecureResult = await tester.test(configuration: insecureConfig)
        XCTAssertFalse(insecureResult.success)
        XCTAssertTrue(insecureResult.message.contains("https"))
        XCTAssertEqual(factory.configurations.count, 0)
    }

    // MARK: - Xunfei connection test

    private func makeXunfeiTester(
        engine: FakeSpeechTranslationEngine,
        factory: RecordingEngineFactory,
        audio: FakeAudioChunkSource,
        permission: FakeMicrophonePermissionProvider,
        translationTimeout: TimeInterval = 0.5
    ) -> XunfeiConnectionTester {
        XunfeiConnectionTester(
            engineFactory: factory.make,
            audio: audio,
            microphonePermission: permission,
            captureDuration: 0,
            translationTimeout: translationTimeout,
            pollInterval: 0.01,
            sleep: immediateSleep
        )
    }

    func testXunfeiTesterSucceedsAfterHandshakeAndBilingualCaption() async {
        let engine = FakeSpeechTranslationEngine()
        engine.onConnect = {
            engine.send(.caption(CaptionSnapshot(english: "Hello", chinese: "你好", isFinal: true)))
        }
        let factory = RecordingEngineFactory(engine: engine)
        let audio = FakeAudioChunkSource()
        let permission = FakeMicrophonePermissionProvider(status: .granted)
        let tester = makeXunfeiTester(engine: engine, factory: factory, audio: audio, permission: permission)
        let credentials = makeXunfeiCredentials()

        let result = await tester.test(credentials: credentials, requestMicrophone: false)
        XCTAssertTrue(result.success)
        XCTAssertEqual(result.message, "测试成功：已收到识别/翻译结果")
        XCTAssertEqual(factory.configurations.count, 1)
        XCTAssertEqual(factory.configurations.first?.appId, credentials.appId)
        XCTAssertEqual(factory.configurations.first?.apiKey, credentials.apiKey)
        XCTAssertEqual(factory.configurations.first?.apiSecret, credentials.apiSecret)
        XCTAssertEqual(engine.connectCount, 1)
        XCTAssertEqual(audio.startCount, 1)
        XCTAssertEqual(audio.stopCount, 1)
        XCTAssertEqual(engine.finishCount, 1)
        XCTAssertEqual(engine.disconnectCount, 1)
    }

    func testXunfeiTesterFailsOnHandshakeErrorWithoutFallback() async {
        let engine = FakeSpeechTranslationEngine()
        engine.connectError = XunfeiV2EngineError.transNotAvailable(code: 1001)
        let factory = RecordingEngineFactory(engine: engine)
        let audio = FakeAudioChunkSource()
        let permission = FakeMicrophonePermissionProvider(status: .granted)
        let tester = makeXunfeiTester(engine: engine, factory: factory, audio: audio, permission: permission)

        let result = await tester.test(credentials: makeXunfeiCredentials(), requestMicrophone: false)
        XCTAssertFalse(result.success)
        XCTAssertTrue(result.message.contains("1001"))
        XCTAssertEqual(factory.configurations.count, 1)
        XCTAssertEqual(audio.startCount, 0)
        XCTAssertEqual(engine.disconnectCount, 1)
        XCTAssertEqual(engine.finishCount, 0)
    }

    func testXunfeiTesterFailsOnTimeoutWithoutTranslation() async {
        let engine = FakeSpeechTranslationEngine()
        let factory = RecordingEngineFactory(engine: engine)
        let audio = FakeAudioChunkSource()
        let permission = FakeMicrophonePermissionProvider(status: .granted)
        let tester = makeXunfeiTester(
            engine: engine,
            factory: factory,
            audio: audio,
            permission: permission,
            translationTimeout: 0.02
        )

        let result = await tester.test(credentials: makeXunfeiCredentials(), requestMicrophone: false)
        XCTAssertFalse(result.success)
        XCTAssertEqual(
            result.message,
            "测试超时：未收到翻译结果（ASR 帧数 0，trans 帧数 0，英文片段 无，中文片段 无）"
        )
        XCTAssertEqual(audio.stopCount, 1)
        XCTAssertEqual(engine.finishCount, 1)
        XCTAssertEqual(engine.disconnectCount, 1)
    }

    func testXunfeiTesterTimeoutDiagnosticsReportCountsAndFragments() async {
        let engine = FakeSpeechTranslationEngine()
        engine.receivedASRFrameCount = 3
        engine.receivedTransFrameCount = 1
        engine.onConnect = {
            engine.send(.caption(CaptionSnapshot(english: "Hello", chinese: "", isFinal: false)))
            engine.send(.caption(CaptionSnapshot(english: "", chinese: "你好", isFinal: false)))
        }
        let factory = RecordingEngineFactory(engine: engine)
        let audio = FakeAudioChunkSource()
        let permission = FakeMicrophonePermissionProvider(status: .granted)
        let tester = makeXunfeiTester(
            engine: engine,
            factory: factory,
            audio: audio,
            permission: permission,
            translationTimeout: 0.05
        )
        let credentials = makeXunfeiCredentials()

        let result = await tester.test(credentials: credentials, requestMicrophone: false)
        XCTAssertFalse(result.success, "英文与中文分属不同 caption 时不得判定成功")
        XCTAssertTrue(result.message.contains("测试超时：未收到翻译结果"))
        XCTAssertTrue(result.message.contains("ASR 帧数 3"))
        XCTAssertTrue(result.message.contains("trans 帧数 1"))
        XCTAssertTrue(result.message.contains("英文片段 有"))
        XCTAssertTrue(result.message.contains("中文片段 有"))
        XCTAssertFalse(result.message.contains(credentials.appId))
        XCTAssertFalse(result.message.contains(credentials.apiKey))
        XCTAssertFalse(result.message.contains(credentials.apiSecret))
        XCTAssertFalse(result.message.contains("signature="))
    }

    func testXunfeiTesterDefaultDurationsAreSixSecondsCaptureAndFifteenSecondsTimeout() async {
        let engine = FakeSpeechTranslationEngine()
        let factory = RecordingEngineFactory(engine: engine)
        let audio = FakeAudioChunkSource()
        let permission = FakeMicrophonePermissionProvider(status: .granted)
        let sleeper = ConnectionTestingRecordingSleeper()
        let tester = XunfeiConnectionTester(
            engineFactory: factory.make,
            audio: audio,
            microphonePermission: permission,
            sleep: { await sleeper.sleep($0) }
        )

        let result = await tester.test(credentials: makeXunfeiCredentials(), requestMicrophone: false)
        XCTAssertFalse(result.success)
        let calls = sleeper.calls
        XCTAssertEqual(calls.first, 6.0, "默认采集时长应为 6 秒")
        let pollCalls = Array(calls.dropFirst())
        XCTAssertFalse(pollCalls.isEmpty)
        XCTAssertTrue(pollCalls.allSatisfy { abs($0 - 0.1) < 0.0001 })
        let totalPoll = pollCalls.reduce(0, +)
        XCTAssertGreaterThanOrEqual(totalPoll, 14.999, "默认翻译等待应达到 15 秒")
        XCTAssertLessThanOrEqual(totalPoll, 15.101)
        XCTAssertTrue(result.message.contains("ASR 帧数 0"))
    }

    func testXunfeiTesterRequestsPermissionOnlyWhenAllowedAndHandlesDenied() async {
        let engine = FakeSpeechTranslationEngine()
        let factory = RecordingEngineFactory(engine: engine)
        let audio = FakeAudioChunkSource()

        let undetermined = FakeMicrophonePermissionProvider(status: .undetermined, requestResult: false)
        let testerWithoutPrompt = makeXunfeiTester(
            engine: engine,
            factory: factory,
            audio: audio,
            permission: undetermined
        )
        let noPromptResult = await testerWithoutPrompt.test(
            credentials: makeXunfeiCredentials(),
            requestMicrophone: false
        )
        XCTAssertFalse(noPromptResult.success)
        XCTAssertEqual(noPromptResult.message, "麦克风权限未授权，请先授权麦克风")
        XCTAssertEqual(undetermined.requestCount, 0)
        XCTAssertEqual(factory.configurations.count, 0)

        let denied = FakeMicrophonePermissionProvider(status: .undetermined, requestResult: false)
        let testerWithPrompt = makeXunfeiTester(
            engine: engine,
            factory: factory,
            audio: audio,
            permission: denied
        )
        let deniedResult = await testerWithPrompt.test(
            credentials: makeXunfeiCredentials(),
            requestMicrophone: true
        )
        XCTAssertFalse(deniedResult.success)
        XCTAssertEqual(denied.requestCount, 1)
        XCTAssertEqual(factory.configurations.count, 0)

        engine.onConnect = {
            engine.send(.caption(CaptionSnapshot(english: "Hi", chinese: "你好", isFinal: true)))
        }
        let granted = FakeMicrophonePermissionProvider(status: .undetermined, requestResult: true)
        let testerGranted = makeXunfeiTester(
            engine: engine,
            factory: factory,
            audio: audio,
            permission: granted
        )
        let grantedResult = await testerGranted.test(
            credentials: makeXunfeiCredentials(),
            requestMicrophone: true
        )
        XCTAssertTrue(grantedResult.success)
        XCTAssertEqual(granted.requestCount, 1)
    }

    func testXunfeiTesterAlwaysStopsAudioAndFinishesEngine() async {
        let engine = FakeSpeechTranslationEngine()
        engine.onConnect = {
            engine.send(.caption(CaptionSnapshot(english: "Hello", chinese: "你好", isFinal: true)))
        }
        let factory = RecordingEngineFactory(engine: engine)
        let audio = FakeAudioChunkSource()
        let permission = FakeMicrophonePermissionProvider(status: .granted)
        let tester = makeXunfeiTester(engine: engine, factory: factory, audio: audio, permission: permission)

        let result = await tester.test(credentials: makeXunfeiCredentials(), requestMicrophone: false)
        XCTAssertTrue(result.success)
        XCTAssertGreaterThanOrEqual(audio.stopCount, 1)
        XCTAssertGreaterThanOrEqual(engine.finishCount, 1)
        XCTAssertGreaterThanOrEqual(engine.disconnectCount, 1)
    }

    func testXunfeiTesterRejectsIncompleteCredentialsWithoutEngine() async {
        let engine = FakeSpeechTranslationEngine()
        let factory = RecordingEngineFactory(engine: engine)
        let audio = FakeAudioChunkSource()
        let permission = FakeMicrophonePermissionProvider(status: .granted)
        let tester = makeXunfeiTester(engine: engine, factory: factory, audio: audio, permission: permission)

        let emptyKey = ""
        let incomplete = XunfeiCredentials(appId: "test-app-id", apiKey: emptyKey, apiSecret: "test-api-secret")
        let result = await tester.test(credentials: incomplete, requestMicrophone: true)
        XCTAssertFalse(result.success)
        XCTAssertEqual(result.message, "请先填写讯飞 AppID、APIKey 和 APISecret")
        XCTAssertEqual(factory.configurations.count, 0)
        XCTAssertEqual(permission.requestCount, 0)
    }

    func testConnectionResultsNeverContainSecretsOrFullQuery() async {
        let credentials = makeXunfeiCredentials()
        let engine = FakeSpeechTranslationEngine()
        engine.connectError = XunfeiV2EngineError.transNotAvailable(code: 42)
        let factory = RecordingEngineFactory(engine: engine)
        let audio = FakeAudioChunkSource()
        let permission = FakeMicrophonePermissionProvider(status: .granted)
        let xunfeiTester = makeXunfeiTester(engine: engine, factory: factory, audio: audio, permission: permission)
        let xunfeiResult = await xunfeiTester.test(credentials: credentials, requestMicrophone: false)
        XCTAssertFalse(xunfeiResult.success)
        XCTAssertFalse(xunfeiResult.message.contains(credentials.appId))
        XCTAssertFalse(xunfeiResult.message.contains(credentials.apiKey))
        XCTAssertFalse(xunfeiResult.message.contains(credentials.apiSecret))
        XCTAssertFalse(xunfeiResult.message.contains("signature="))
        XCTAssertFalse(xunfeiResult.message.contains("utc="))

        let config = makeLLMConfiguration()
        let fake = FakeLLMClient(scripts: [[.fail(.authentication)]])
        let llmTester = LLMConnectionTester(clientFactory: RecordingLLMClientFactory(client: fake).make)
        let llmResult = await llmTester.test(configuration: config)
        XCTAssertFalse(llmResult.success)
        XCTAssertFalse(llmResult.message.contains(config.apiKey))
    }
}

private final class ConnectionTestingRecordingSleeper: @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [TimeInterval] = []

    var calls: [TimeInterval] {
        lock.lock()
        defer { lock.unlock() }
        return _calls
    }

    func sleep(_ seconds: TimeInterval) async {
        lock.lock()
        _calls.append(seconds)
        lock.unlock()
        await Task.yield()
    }
}
