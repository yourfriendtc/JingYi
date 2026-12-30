import XCTest
@testable import JingYi

@MainActor
private final class AppModelHarness {
    let model: AppModel
    let backend: FakeKeychainBackend
    let keychain: KeychainStore
    let configStore: AppConfigStore
    let audio: FakeAudioChunkSource
    let permission: FakeMicrophonePermissionProvider
    let idleTimer: FakeIdleTimerController
    let terminator: FakeAppTerminator
    let engineFactory: RebuildingEngineFactory
    let llmClient: FakeLLMClient
    let llmFactory: RecordingLLMClientFactory
    let xunfeiTester: FakeXunfeiConnectionTester
    let llmTester: FakeLLMConnectionTester
    let directory: URL
    let knowledgeDirectory: URL
    let suiteName: String

    init(
        setupCompleted: Bool,
        saveXunfei: Bool,
        saveLLM: Bool,
        micStatus: MicrophonePermissionStatus = .granted,
        config: AppConfig? = nil,
        corruptConfig: Bool = false,
        inputLevelCheckDuration: TimeInterval = InputLevelThresholds.checkDuration
    ) {
        let fileManager = FileManager.default
        let dir = fileManager.temporaryDirectory
            .appendingPathComponent("JingYiM5AppModelTests-\(UUID().uuidString)", isDirectory: true)
        let knowledgeDir = dir.appendingPathComponent("knowledge", isDirectory: true)
        let suite = "JingYiM5AppModelTests-\(UUID().uuidString)"

        if corruptConfig {
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            try? Data("not-json".utf8).write(to: dir.appendingPathComponent("config.json"))
        }

        let configStoreLocal = AppConfigStore(directory: dir)
        if let config {
            var desired = config
            if setupCompleted {
                desired.setupCompleted = true
            }
            try? configStoreLocal.update { $0 = desired }
        } else if setupCompleted {
            try? configStoreLocal.update { $0.setupCompleted = true }
        }

        let backendLocal = FakeKeychainBackend()
        if saveXunfei {
            backendLocal.seed(account: KeychainAccount.xunfeiAppId.rawValue, value: "test-app-id")
            backendLocal.seed(account: KeychainAccount.xunfeiAPIKey.rawValue, value: "test-api-key")
            backendLocal.seed(account: KeychainAccount.xunfeiAPISecret.rawValue, value: "test-api-secret")
        }
        if saveLLM {
            backendLocal.seed(account: KeychainAccount.llmAPIKey.rawValue, value: "test-llm-key")
        }
        let keychainLocal = KeychainStore(backend: backendLocal)

        let audioLocal = FakeAudioChunkSource()
        let permissionLocal = FakeMicrophonePermissionProvider(status: micStatus)
        let idleTimerLocal = FakeIdleTimerController()
        let appTerminatorLocal = FakeAppTerminator()
        let engineFactoryLocal = RebuildingEngineFactory()
        let llmClientLocal = FakeLLMClient()
        let llmFactoryLocal = RecordingLLMClientFactory(client: llmClientLocal)
        let xunfeiTesterLocal = FakeXunfeiConnectionTester()
        let llmTesterLocal = FakeLLMConnectionTester()

        let knowledge = KnowledgeStore(
            directory: knowledgeDir,
            embedder: DisabledSemanticEmbedder()
        )
        let display = DisplaySettingsStore(
            defaults: UserDefaults(suiteName: suite) ?? .standard
        )

        let modelLocal = AppModel(
            configStore: configStoreLocal,
            keychain: keychainLocal,
            knowledgeStore: knowledge,
            displaySettings: display,
            audioCapture: audioLocal,
            microphonePermission: permissionLocal,
            idleTimer: idleTimerLocal,
            appTerminator: appTerminatorLocal,
            engineFactory: engineFactoryLocal.make,
            llmClientFactory: llmFactoryLocal.make,
            xunfeiTester: xunfeiTesterLocal,
            llmTester: llmTesterLocal,
            inputLevelCheckDuration: inputLevelCheckDuration
        )

        self.model = modelLocal
        self.backend = backendLocal
        self.keychain = keychainLocal
        self.configStore = configStoreLocal
        self.audio = audioLocal
        self.permission = permissionLocal
        self.idleTimer = idleTimerLocal
        self.terminator = appTerminatorLocal
        self.engineFactory = engineFactoryLocal
        self.llmClient = llmClientLocal
        self.llmFactory = llmFactoryLocal
        self.xunfeiTester = xunfeiTesterLocal
        self.llmTester = llmTesterLocal
        self.directory = dir
        self.knowledgeDirectory = knowledgeDir
        self.suiteName = suite
    }

    func fillXunfeiDrafts() {
        let secretValue = "test-api-secret"
        model.xunfeiAppId = "test-app-id"
        model.xunfeiAPIKey = "test-api-key"
        model.xunfeiAPISecret = secretValue
    }

    func fillLLMDrafts() {
        model.llmBaseURL = "https://api.deepseek.com"
        model.llmModel = "deepseek-flash"
        model.llmAPIKey = "test-llm-key"
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: directory)
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
    }
}

@MainActor
final class AppModelTests: XCTestCase {
    private func waitForRuntime(_ model: AppModel) async {
        await waitUntilCondition { model.mode == .runtime && model.coordinator != nil }
    }

    private func makeLevelSineChunk(
        amplitude: Double,
        sequence: UInt64,
        sampleCount: Int = AudioChunk.samplesPerChunk
    ) -> AudioChunk {
        let samples: [Int16] = (0..<sampleCount).map { index in
            let phase = 2 * Double.pi * 440 * Double(index) / Double(AudioChunk.sampleRate)
            return Int16((amplitude * sin(phase)).rounded())
        }
        return AudioChunk(
            sequence: sequence,
            pcm16kLE: PCM16Chunker.pcm16LEData(from: samples),
            capturedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
    }

    // MARK: - Bootstrap

    func testBootstrapWithSetupCompletedAndValidConfigEntersRuntimeAndStarts() async {
        let h = AppModelHarness(setupCompleted: true, saveXunfei: true, saveLLM: true)
        defer { h.cleanup() }

        await h.model.bootstrap()
        XCTAssertEqual(h.model.mode, .runtime)
        XCTAssertTrue(h.model.canEnterRuntime)
        XCTAssertEqual(h.engineFactory.engines.count, 1)
        XCTAssertEqual(h.engineFactory.engines[0].connectCount, 1)
        XCTAssertEqual(h.audio.startCount, 1)
        XCTAssertEqual(h.idleTimer.current, true)
        XCTAssertNotNil(h.model.coordinator)
    }

    func testBootstrapWhenSetupIncompleteEntersWelcome() async {
        let h = AppModelHarness(setupCompleted: false, saveXunfei: false, saveLLM: false)
        defer { h.cleanup() }

        await h.model.bootstrap()
        XCTAssertEqual(h.model.mode, .setup(.welcome))
        XCTAssertEqual(h.engineFactory.engines.count, 0)
        XCTAssertEqual(h.audio.startCount, 0)
        XCTAssertFalse(h.model.hasResidualCredentials)
    }

    func testSetAudioInputGainPersistsClampsAndUpdatesAudioService() {
        let h = AppModelHarness(setupCompleted: false, saveXunfei: false, saveLLM: false)
        defer { h.cleanup() }

        XCTAssertEqual(h.model.audioInputGain, 2.0)
        XCTAssertEqual(h.audio.appliedInputGains.last, 2.0)

        h.model.setAudioInputGain(3.5)
        XCTAssertEqual(h.model.audioInputGain, 3.5)
        XCTAssertEqual(h.configStore.config.audio.inputGain, 3.5)
        XCTAssertEqual(h.audio.appliedInputGains.last, 3.5)
        XCTAssertEqual(AppConfigStore(directory: h.directory).config.audio.inputGain, 3.5)

        h.model.setAudioInputGain(99)
        XCTAssertEqual(h.model.audioInputGain, 4.0)
        XCTAssertEqual(h.audio.appliedInputGains.last, 4.0)

        h.model.setAudioInputGain(.nan)
        XCTAssertEqual(h.model.audioInputGain, 2.0)
        XCTAssertEqual(h.audio.appliedInputGains.last, 2.0)
    }

    func testBootstrapResidualKeychainShowsExplicitChoiceStep() async {
        let h = AppModelHarness(setupCompleted: false, saveXunfei: true, saveLLM: true)
        defer { h.cleanup() }

        await h.model.bootstrap()
        XCTAssertEqual(h.model.mode, .setup(.welcome))
        XCTAssertTrue(h.model.hasResidualCredentials)
        XCTAssertFalse(h.model.residualDecisionMade)
        XCTAssertTrue(h.model.xunfeiAppId.isEmpty)
        XCTAssertTrue(h.model.xunfeiAPIKey.isEmpty)
        XCTAssertTrue(h.model.llmAPIKey.isEmpty)

        await h.model.advanceSetup()
        XCTAssertEqual(h.model.mode, .setup(.recoveredCredentials))
    }

    func testUseResidualCredentialsPrefillsAndClearDeletesAll() async {
        let useHarness = AppModelHarness(setupCompleted: false, saveXunfei: true, saveLLM: true)
        defer { useHarness.cleanup() }
        await useHarness.model.bootstrap()
        await useHarness.model.advanceSetup()
        useHarness.model.useResidualCredentials()
        XCTAssertEqual(useHarness.model.mode, .setup(.xunfei))
        XCTAssertTrue(useHarness.model.residualDecisionMade)
        XCTAssertEqual(useHarness.model.xunfeiAppId, "test-app-id")
        XCTAssertEqual(useHarness.model.xunfeiAPIKey, "test-api-key")
        XCTAssertEqual(useHarness.model.llmAPIKey, "test-llm-key")
        XCTAssertTrue(useHarness.model.xunfeiConfigured)
        XCTAssertTrue(useHarness.model.llmConfigured)

        let clearHarness = AppModelHarness(setupCompleted: false, saveXunfei: true, saveLLM: true)
        defer { clearHarness.cleanup() }
        await clearHarness.model.bootstrap()
        await clearHarness.model.advanceSetup()
        clearHarness.model.clearResidualCredentials()
        XCTAssertEqual(clearHarness.model.mode, .setup(.xunfei))
        XCTAssertTrue(clearHarness.model.residualDecisionMade)
        XCTAssertFalse(clearHarness.model.hasResidualCredentials)
        XCTAssertTrue(clearHarness.model.xunfeiAppId.isEmpty)
        XCTAssertTrue(clearHarness.model.llmAPIKey.isEmpty)
        XCTAssertEqual(clearHarness.backend.storedCount, 0)
        XCTAssertFalse(clearHarness.model.xunfeiConfigured)
        XCTAssertFalse(clearHarness.model.llmConfigured)
    }

    func testBootstrapMissingXunfeiOrLLMOrMicrophoneRoutesToCorrectStep() async {
        let missingXunfei = AppModelHarness(setupCompleted: true, saveXunfei: false, saveLLM: true)
        defer { missingXunfei.cleanup() }
        await missingXunfei.model.bootstrap()
        XCTAssertEqual(missingXunfei.model.mode, .setup(.xunfei))
        XCTAssertTrue(missingXunfei.model.setupNotice?.contains("讯飞") == true)

        let missingLLM = AppModelHarness(setupCompleted: true, saveXunfei: true, saveLLM: false)
        defer { missingLLM.cleanup() }
        await missingLLM.model.bootstrap()
        XCTAssertEqual(missingLLM.model.mode, .setup(.llm))
        XCTAssertTrue(missingLLM.model.setupNotice?.contains("AI") == true)

        let denied = AppModelHarness(setupCompleted: true, saveXunfei: true, saveLLM: true, micStatus: .denied)
        defer { denied.cleanup() }
        await denied.model.bootstrap()
        XCTAssertEqual(denied.model.mode, .setup(.permissionsAndReady))
        XCTAssertTrue(denied.model.setupNotice?.contains("麦克风") == true)
    }

    func testBootstrapKeychainReadErrorRoutesToSetupWithoutCrash() async {
        let h = AppModelHarness(setupCompleted: true, saveXunfei: true, saveLLM: true)
        defer { h.cleanup() }
        h.backend.readError = KeychainError.unexpectedStatus(-1)

        await h.model.bootstrap()
        XCTAssertEqual(h.model.mode, .setup(.xunfei))
        XCTAssertEqual(h.model.setupNotice, "读取本机凭证失败，请重新填写")
        XCTAssertEqual(h.engineFactory.engines.count, 0)
    }

    func testBootstrapCorruptConfigFallsBackToSetup() async {
        let h = AppModelHarness(setupCompleted: false, saveXunfei: false, saveLLM: false, corruptConfig: true)
        defer { h.cleanup() }

        XCTAssertEqual(h.configStore.lastLoadError, "配置文件损坏，已使用默认配置")
        await h.model.bootstrap()
        XCTAssertEqual(h.model.mode, .setup(.welcome))
        XCTAssertEqual(h.configStore.config, AppConfig())
    }

    // MARK: - Setup gating and saving

    func testSetupAdvanceRequiresXunfeiAndLLMTestSuccessAndInvalidatesOnEdit() async {
        let h = AppModelHarness(setupCompleted: false, saveXunfei: false, saveLLM: false)
        defer { h.cleanup() }
        await h.model.bootstrap()
        await h.model.advanceSetup()
        XCTAssertEqual(h.model.mode, .setup(.xunfei))

        h.fillXunfeiDrafts()
        XCTAssertFalse(h.model.canAdvanceSetup)
        await h.model.runXunfeiTest(requestMicrophone: true)
        XCTAssertEqual(h.xunfeiTester.calls.count, 1)
        XCTAssertEqual(h.xunfeiTester.calls.first?.requestMicrophone, true)
        XCTAssertTrue(h.model.isXunfeiTestPassed)
        XCTAssertTrue(h.model.canAdvanceSetup)

        h.model.xunfeiAppId = "changed-app-id"
        XCTAssertFalse(h.model.isXunfeiTestPassed)
        XCTAssertFalse(h.model.canAdvanceSetup)
        h.model.xunfeiAppId = "test-app-id"
        XCTAssertTrue(h.model.isXunfeiTestPassed)

        await h.model.advanceSetup()
        XCTAssertEqual(h.model.mode, .setup(.llm))
        XCTAssertEqual(h.backend.value(account: KeychainAccount.xunfeiAppId.rawValue), "test-app-id")
        XCTAssertEqual(h.backend.value(account: KeychainAccount.xunfeiAPIKey.rawValue), "test-api-key")
        XCTAssertEqual(h.backend.value(account: KeychainAccount.xunfeiAPISecret.rawValue), "test-api-secret")

        h.fillLLMDrafts()
        XCTAssertFalse(h.model.canAdvanceSetup)
        h.llmTester.result = .failure("AI 服务鉴权失败，请检查设置")
        await h.model.runLLMTest()
        XCTAssertFalse(h.model.isLLMTestPassed)
        XCTAssertFalse(h.model.canAdvanceSetup)
        await h.model.advanceSetup()
        XCTAssertEqual(h.model.mode, .setup(.llm))
        XCTAssertTrue(h.model.setupNotice?.contains("AI 测试连接") == true)

        h.llmTester.result = .success("测试成功：已收到 AI 回复")
        await h.model.runLLMTest()
        XCTAssertTrue(h.model.isLLMTestPassed)
        XCTAssertTrue(h.model.canAdvanceSetup)
        h.model.llmModel = "deepseek-v4-pro"
        XCTAssertFalse(h.model.isLLMTestPassed)
        XCTAssertFalse(h.model.canAdvanceSetup)
        h.model.llmModel = "deepseek-flash"
        XCTAssertTrue(h.model.isLLMTestPassed)

        await h.model.advanceSetup()
        XCTAssertEqual(h.model.mode, .setup(.knowledge))
        XCTAssertEqual(h.backend.value(account: KeychainAccount.llmAPIKey.rawValue), "test-llm-key")
        XCTAssertEqual(h.configStore.config.llmBaseURL, "https://api.deepseek.com")
        XCTAssertEqual(h.configStore.config.llmModel, "deepseek-flash")

        await h.model.advanceSetup()
        XCTAssertEqual(h.model.mode, .setup(.displayAndRules))
        await h.model.advanceSetup()
        XCTAssertEqual(h.model.mode, .setup(.permissionsAndReady))
        XCTAssertTrue(h.model.canAdvanceSetup)

        await h.model.advanceSetup()
        await waitForRuntime(h.model)
        XCTAssertTrue(h.configStore.config.setupCompleted)
        XCTAssertEqual(h.engineFactory.engines.count, 1)
        XCTAssertEqual(h.engineFactory.engines[0].connectCount, 1)
        XCTAssertEqual(h.audio.startCount, 1)
    }

    func testSaveKeychainFailureBlocksAdvanceAndShowsMessage() async {
        let h = AppModelHarness(setupCompleted: false, saveXunfei: false, saveLLM: false)
        defer { h.cleanup() }
        await h.model.bootstrap()
        await h.model.advanceSetup()
        h.fillXunfeiDrafts()
        await h.model.runXunfeiTest(requestMicrophone: true)

        h.backend.writeError = KeychainError.unexpectedStatus(-1)
        await h.model.advanceSetup()
        XCTAssertEqual(h.model.mode, .setup(.xunfei))
        XCTAssertTrue(h.model.setupNotice?.contains("钥匙串") == true)
        XCTAssertEqual(h.backend.storedCount, 0)

        h.backend.writeError = nil
        await h.model.advanceSetup()
        XCTAssertEqual(h.model.mode, .setup(.llm))
        XCTAssertEqual(h.backend.storedCount, 3)
    }

    func testLLMProviderPresetsFillBaseURLAndModel() {
        let h = AppModelHarness(setupCompleted: false, saveXunfei: false, saveLLM: false)
        defer { h.cleanup() }

        h.model.applyLLMProviderPreset(.openAI)
        XCTAssertEqual(h.model.llmBaseURL, "https://api.openai.com")
        XCTAssertEqual(h.model.llmModel, "gpt-4o-mini")
        XCTAssertEqual(h.model.llmProviderPreset, .openAI)

        h.model.applyLLMProviderPreset(.deepSeek)
        XCTAssertEqual(h.model.llmBaseURL, "https://api.deepseek.com")
        XCTAssertEqual(h.model.llmModel, "deepseek-flash")
        XCTAssertEqual(h.model.llmProviderPreset, .deepSeek)

        h.model.llmBaseURL = "https://custom.example.com/v1"
        XCTAssertEqual(h.model.llmProviderPreset, .custom)
        h.model.applyLLMProviderPreset(.custom)
        XCTAssertEqual(h.model.llmBaseURL, "https://custom.example.com/v1")
    }

    func testPolicyUpdatePersistsAndClamps() throws {
        let h = AppModelHarness(setupCompleted: false, saveXunfei: false, saveLLM: false)
        defer { h.cleanup() }

        try h.model.updatePolicy(AutoAnswerPolicy(
            statementFlushDelay: 100,
            maxParagraphDuration: 1,
            maxParagraphChars: 99_999,
            contextCount: 99
        ))
        let policy = h.configStore.config.policy
        XCTAssertEqual(policy.statementFlushDelay, 10)
        XCTAssertEqual(policy.maxParagraphDuration, 5)
        XCTAssertEqual(policy.maxParagraphChars, 3000)
        XCTAssertEqual(policy.contextCount, 10)
    }

    // MARK: - Runtime lifecycle

    func testRuntimeStartsAudioForwardsChunksAndConnectsEngine() async {
        let h = AppModelHarness(setupCompleted: true, saveXunfei: true, saveLLM: true)
        defer { h.cleanup() }
        await h.model.bootstrap()
        await waitForRuntime(h.model)

        let engine = h.engineFactory.engines[0]
        h.audio.emit(chunk: makeM5AudioChunk(sequence: 7))
        await waitUntilCondition { engine.pushCount >= 1 }
        XCTAssertEqual(engine.pushedChunks.first?.sequence, 7)
        XCTAssertEqual(h.audio.startCount, 1)
    }

    func testSceneBackgroundSuspendsAudioCoordinatorAndKeepsMode() async {
        let h = AppModelHarness(setupCompleted: true, saveXunfei: true, saveLLM: true)
        defer { h.cleanup() }
        await h.model.bootstrap()
        await waitForRuntime(h.model)
        let engine = h.engineFactory.engines[0]
        let coordinator = h.model.coordinator

        await h.model.handleScenePhase(.background)
        XCTAssertEqual(h.model.mode, .runtime)
        XCTAssertEqual(h.audio.suspendCount, 1)
        XCTAssertEqual(engine.finishCount, 1)
        XCTAssertEqual(coordinator?.isSuspended, true)
        XCTAssertEqual(h.idleTimer.current, true)
    }

    func testSceneActiveResumesAudioAndCoordinatorWithoutReplaying() async {
        let h = AppModelHarness(setupCompleted: true, saveXunfei: true, saveLLM: true)
        defer { h.cleanup() }
        await h.model.bootstrap()
        await waitForRuntime(h.model)
        let engine = h.engineFactory.engines[0]

        await h.model.handleScenePhase(.background)
        await h.model.handleScenePhase(.active)
        XCTAssertEqual(h.model.mode, .runtime)
        XCTAssertEqual(h.audio.resumeCount, 1)
        XCTAssertEqual(engine.connectCount, 2)
        XCTAssertEqual(h.model.coordinator?.isSuspended, false)
        XCTAssertEqual(h.idleTimer.current, true)
    }

    func testIdleTimerEnabledOnlyInRuntime() async {
        let setup = AppModelHarness(setupCompleted: false, saveXunfei: false, saveLLM: false)
        defer { setup.cleanup() }
        await setup.model.bootstrap()
        await setup.model.handleScenePhase(.active)
        XCTAssertEqual(setup.idleTimer.current, false)
        XCTAssertEqual(setup.model.mode, .setup(.welcome))

        let runtime = AppModelHarness(setupCompleted: true, saveXunfei: true, saveLLM: true)
        defer { runtime.cleanup() }
        await runtime.model.bootstrap()
        await waitForRuntime(runtime.model)
        XCTAssertEqual(runtime.idleTimer.current, true)

        await runtime.model.showSettingsFromRuntime()
        XCTAssertEqual(runtime.model.mode, .settings)
        XCTAssertEqual(runtime.idleTimer.current, false)

        await runtime.model.enterRuntime()
        await waitForRuntime(runtime.model)
        XCTAssertEqual(runtime.idleTimer.current, true)
    }

    func testAudioInterruptionSetsNoticeAndResumes() async {
        let h = AppModelHarness(setupCompleted: true, saveXunfei: true, saveLLM: true)
        defer { h.cleanup() }
        await h.model.bootstrap()
        await waitForRuntime(h.model)
        let engine = h.engineFactory.engines[0]

        h.audio.emit(event: .interrupted)
        await waitUntilCondition { h.model.coordinator?.audioNotice == "音频中断，正在恢复…" }
        XCTAssertEqual(h.model.coordinator?.isSuspended, true)
        XCTAssertEqual(engine.finishCount, 1)

        h.audio.emit(event: .resumed)
        await waitUntilCondition { h.model.coordinator?.audioNotice == nil && engine.connectCount >= 2 }
        XCTAssertEqual(h.audio.resumeCount, 1)
        XCTAssertEqual(h.model.coordinator?.isSuspended, false)
    }

    func testAudioRouteChangeReconnectsEngineWithoutClearingCaptions() async {
        let h = AppModelHarness(setupCompleted: true, saveXunfei: true, saveLLM: true)
        defer { h.cleanup() }
        await h.model.bootstrap()
        await waitForRuntime(h.model)
        let engine = h.engineFactory.engines[0]
        engine.send(.caption(CaptionSnapshot(id: UUID(), english: "Hello", chinese: "你好", isFinal: false)))
        await waitUntilCondition { h.model.coordinator?.captions.count == 1 }

        h.audio.emit(event: .routeChanged)
        await waitUntilCondition { engine.finishCount == 1 && engine.connectCount == 2 }
        XCTAssertEqual(h.model.coordinator?.captions.count, 1)
        XCTAssertEqual(h.model.coordinator?.captions.first?.english, "Hello")
    }

    func testShowSettingsFromRuntimeStopsComponentsAndRestartRebuildsAndEmitsCaptions() async {
        let h = AppModelHarness(setupCompleted: true, saveXunfei: true, saveLLM: true)
        defer { h.cleanup() }
        await h.model.bootstrap()
        await waitForRuntime(h.model)
        let firstEngine = h.engineFactory.engines[0]
        let firstCoordinator = h.model.coordinator
        let stopsBeforeSettings = h.audio.stopCount
        let startsBeforeSettings = h.audio.startCount

        await h.model.showSettingsFromRuntime()
        XCTAssertEqual(h.model.mode, .settings)
        XCTAssertEqual(h.audio.stopCount, stopsBeforeSettings + 1)
        XCTAssertEqual(firstEngine.disconnectCount, 1)
        XCTAssertEqual(firstCoordinator?.isRunning, false)
        XCTAssertNil(h.model.coordinator)
        XCTAssertEqual(h.idleTimer.current, false)
        XCTAssertEqual(h.audio.resumeCount, 0)

        await h.model.enterRuntime()
        await waitUntilCondition {
            h.model.mode == .runtime &&
            h.engineFactory.engines.count == 2 &&
            h.engineFactory.engines[1].connectCount >= 1 &&
            h.model.coordinator != nil &&
            h.model.coordinator?.isRunning == true
        }
        let secondEngine = h.engineFactory.engines[1]
        let secondCoordinator = h.model.coordinator
        XCTAssertTrue(secondCoordinator !== firstCoordinator)
        XCTAssertEqual(h.audio.startCount, startsBeforeSettings + 1)
        XCTAssertEqual(h.audio.resumeCount, 0)
        XCTAssertGreaterThanOrEqual(h.audio.stopCount, stopsBeforeSettings + 1)
        XCTAssertEqual(secondEngine.disconnectCount, 0)

        h.audio.emit(chunk: makeM5AudioChunk(sequence: 42))
        await waitUntilCondition { secondEngine.pushCount >= 1 }
        XCTAssertEqual(secondEngine.pushedChunks.first?.sequence, 42)

        secondEngine.send(.caption(CaptionSnapshot(id: UUID(), english: "After restart", chinese: "重启后", isFinal: true)))
        await waitUntilCondition { h.model.coordinator?.captions.first?.english == "After restart" }
        XCTAssertEqual(h.model.coordinator?.captions.count, 1)
    }

    func testAudioResumeErrorsAreSurfacedInsteadOfSwallowed() async {
        let h = AppModelHarness(setupCompleted: true, saveXunfei: true, saveLLM: true)
        defer { h.cleanup() }
        await h.model.bootstrap()
        await waitForRuntime(h.model)
        let engine = h.engineFactory.engines[0]

        await h.model.handleScenePhase(.background)
        h.audio.resumeError = AudioCaptureError.engineStartFailed
        await h.model.handleScenePhase(.active)
        XCTAssertEqual(h.model.mode, .runtime)
        XCTAssertEqual(h.audio.resumeCount, 1)
        XCTAssertEqual(engine.connectCount, 1)
        XCTAssertEqual(h.model.coordinator?.isSuspended, true)
        XCTAssertEqual(h.model.coordinator?.audioNotice, "音频引擎启动失败")

        h.audio.emit(event: .resumed)
        await waitUntilCondition { h.audio.resumeCount == 2 }
        XCTAssertEqual(engine.connectCount, 1)
        XCTAssertEqual(h.model.coordinator?.isSuspended, true)
        XCTAssertEqual(h.model.coordinator?.audioNotice, "音频引擎启动失败")
    }

    func testClearAllCredentialsDeletesKeysResetsSetupCompletedAndReturnsToSetup() async {
        let h = AppModelHarness(setupCompleted: true, saveXunfei: true, saveLLM: true)
        defer { h.cleanup() }
        await h.model.bootstrap()
        await waitForRuntime(h.model)

        await h.model.clearAllCredentials()
        XCTAssertEqual(h.backend.storedCount, 0)
        XCTAssertFalse(h.configStore.config.setupCompleted)
        XCTAssertEqual(h.model.mode, .setup(.welcome))
        XCTAssertEqual(h.idleTimer.current, false)
        XCTAssertTrue(h.model.xunfeiAppId.isEmpty)
        XCTAssertTrue(h.model.xunfeiAPIKey.isEmpty)
        XCTAssertTrue(h.model.xunfeiAPISecret.isEmpty)
        XCTAssertTrue(h.model.llmAPIKey.isEmpty)
        XCTAssertFalse(h.model.xunfeiConfigured)
        XCTAssertFalse(h.model.llmConfigured)
    }

    func testResetCurrentSessionClearsCaptionsAndAnswersOnly() async {
        let h = AppModelHarness(setupCompleted: true, saveXunfei: true, saveLLM: true)
        defer { h.cleanup() }
        await h.model.bootstrap()
        await waitForRuntime(h.model)
        let engine = h.engineFactory.engines[0]
        engine.send(.caption(CaptionSnapshot(id: UUID(), english: "Hello", chinese: "你好", isFinal: false)))
        await waitUntilCondition { h.model.coordinator?.captions.count == 1 }

        h.model.resetCurrentSession()
        XCTAssertEqual(h.model.coordinator?.captions.count, 0)
        XCTAssertEqual(h.model.coordinator?.answers.count, 0)
        XCTAssertEqual(h.backend.storedCount, 4)
        XCTAssertTrue(h.configStore.config.setupCompleted)
        XCTAssertEqual(h.model.mode, .runtime)
    }

    func testExitApplicationStopsAudioEngineAndTasksBeforeTerminating() async {
        let h = AppModelHarness(setupCompleted: true, saveXunfei: true, saveLLM: true)
        defer { h.cleanup() }
        await h.model.bootstrap()
        await waitForRuntime(h.model)
        let engine = h.engineFactory.engines[0]
        let coordinator = h.model.coordinator

        var observedStopCount = -1
        var observedDisconnectCount = -1
        var observedCoordinatorNil = false
        var observedCoordinatorStopped = false
        var observedIdleTimer: Bool?
        h.terminator.onTerminate = {
            observedStopCount = h.audio.stopCount
            observedDisconnectCount = engine.disconnectCount
            observedCoordinatorNil = h.model.coordinator == nil
            observedCoordinatorStopped = coordinator?.isRunning == false
            observedIdleTimer = h.idleTimer.current
        }

        await h.model.exitApplication()

        XCTAssertEqual(h.terminator.terminateCount, 1)
        XCTAssertGreaterThanOrEqual(observedStopCount, 1)
        XCTAssertEqual(observedDisconnectCount, 1)
        XCTAssertTrue(observedCoordinatorNil)
        XCTAssertTrue(observedCoordinatorStopped)
        XCTAssertEqual(observedIdleTimer, false)
        XCTAssertEqual(h.audio.stopCount, observedStopCount)
        XCTAssertEqual(engine.disconnectCount, 1)
        XCTAssertEqual(h.idleTimer.current, false)
        XCTAssertNil(h.model.coordinator)
    }

    func testSetInterviewModePersistsAndRebuildsCoordinatorWithInterviewMode() async {
        let h = AppModelHarness(setupCompleted: true, saveXunfei: true, saveLLM: true)
        defer { h.cleanup() }
        await h.model.bootstrap()
        await waitForRuntime(h.model)
        XCTAssertFalse(h.model.interviewMode)
        XCTAssertEqual(h.model.coordinator?.interviewMode, false)
        let firstCoordinator = h.model.coordinator

        await h.model.showSettingsFromRuntime()
        XCTAssertEqual(h.model.mode, .settings)

        h.model.setInterviewMode(true)
        XCTAssertTrue(h.model.interviewMode)
        XCTAssertTrue(h.configStore.config.interviewMode)
        XCTAssertTrue(AppConfigStore(directory: h.directory).config.interviewMode)
        XCTAssertNil(h.model.settingsNotice)

        await h.model.enterRuntime()
        await waitForRuntime(h.model)
        XCTAssertEqual(h.model.coordinator?.interviewMode, true)
        XCTAssertFalse(h.model.coordinator === firstCoordinator)
    }

    // MARK: - Input level check

    func testInputLevelCheckRequiresPermissionAndDoesNotStartAudio() {
        let h = AppModelHarness(
            setupCompleted: false,
            saveXunfei: false,
            saveLLM: false,
            micStatus: .denied
        )
        defer { h.cleanup() }

        h.model.startInputLevelCheck()

        XCTAssertEqual(h.model.inputLevelCheckState, .failed("麦克风权限未授权，请先点击下方「授权麦克风」"))
        XCTAssertFalse(h.model.isInputLevelCheckRunning)
        XCTAssertEqual(h.audio.startCount, 0)
        XCTAssertEqual(h.permission.requestCount, 0)
    }

    func testInputLevelCheckStartFailureReleasesMicrophone() {
        let h = AppModelHarness(setupCompleted: false, saveXunfei: false, saveLLM: false)
        defer { h.cleanup() }
        h.audio.startError = AudioCaptureError.engineStartFailed

        h.model.startInputLevelCheck()

        XCTAssertEqual(h.model.inputLevelCheckState, .failed("音频引擎启动失败"))
        XCTAssertFalse(h.model.isInputLevelCheckRunning)
        XCTAssertEqual(h.audio.startCount, 1)
        XCTAssertGreaterThanOrEqual(h.audio.stopCount, 1)
    }

    func testInputLevelCheckCollectsPostGainChunksAndStopsAfterDuration() async {
        let h = AppModelHarness(
            setupCompleted: false,
            saveXunfei: false,
            saveLLM: false,
            inputLevelCheckDuration: 0.2
        )
        defer { h.cleanup() }

        h.model.startInputLevelCheck()
        XCTAssertTrue(h.model.isInputLevelCheckRunning)
        XCTAssertEqual(h.audio.startCount, 1)

        h.audio.emit(chunk: makeLevelSineChunk(amplitude: 16_384, sequence: 0))
        await waitUntilCondition { h.model.inputLevelCheckState.metrics?.sampleCount == AudioChunk.samplesPerChunk }
        XCTAssertTrue(h.model.isInputLevelCheckRunning)

        await waitUntilCondition(timeout: 3.0) {
            if case .finished = h.model.inputLevelCheckState { return true }
            return false
        }

        guard case .finished(let metrics) = h.model.inputLevelCheckState else {
            XCTFail("expected finished state")
            return
        }
        XCTAssertEqual(metrics.sampleCount, AudioChunk.samplesPerChunk)
        XCTAssertEqual(metrics.classification, .good)
        XCTAssertFalse(metrics.isClipping)
        XCTAssertFalse(h.model.isInputLevelCheckRunning)
        XCTAssertGreaterThanOrEqual(h.audio.stopCount, 2)
        XCTAssertTrue(h.engineFactory.engines.isEmpty)
        XCTAssertTrue(h.llmClient.requests.isEmpty)
    }

    func testStopInputLevelCheckManuallyReleasesMicrophoneAndKeepsResult() async {
        let h = AppModelHarness(setupCompleted: false, saveXunfei: false, saveLLM: false)
        defer { h.cleanup() }

        h.model.startInputLevelCheck()
        h.audio.emit(chunk: makeLevelSineChunk(amplitude: 16_384, sequence: 0))
        await waitUntilCondition { h.model.inputLevelCheckState.metrics?.sampleCount == AudioChunk.samplesPerChunk }

        let stopsBeforeStop = h.audio.stopCount
        h.model.stopInputLevelCheck()

        guard case .finished(let metrics) = h.model.inputLevelCheckState else {
            XCTFail("expected finished state after manual stop")
            return
        }
        XCTAssertEqual(metrics.sampleCount, AudioChunk.samplesPerChunk)
        XCTAssertEqual(metrics.classification, .good)
        XCTAssertFalse(h.model.isInputLevelCheckRunning)
        XCTAssertEqual(h.audio.stopCount, stopsBeforeStop + 1)

        h.model.stopInputLevelCheck()
        XCTAssertEqual(h.audio.stopCount, stopsBeforeStop + 1)
    }

    func testInputLevelCheckFailsWhenNoAudioChunksArrive() async {
        let h = AppModelHarness(
            setupCompleted: false,
            saveXunfei: false,
            saveLLM: false,
            inputLevelCheckDuration: 0.05
        )
        defer { h.cleanup() }

        h.model.startInputLevelCheck()
        await waitUntilCondition(timeout: 3.0) {
            if case .failed = h.model.inputLevelCheckState { return true }
            return false
        }

        XCTAssertEqual(h.model.inputLevelCheckState, .failed("未采集到音频，请检查麦克风后重试"))
        XCTAssertFalse(h.model.isInputLevelCheckRunning)
        XCTAssertGreaterThanOrEqual(h.audio.stopCount, 2)
    }

    func testInputLevelCheckRefusedInRuntimeAndStoppedBeforeEnteringRuntime() async {
        let h = AppModelHarness(setupCompleted: true, saveXunfei: true, saveLLM: true)
        defer { h.cleanup() }
        await h.model.bootstrap()
        await waitForRuntime(h.model)
        let startsInRuntime = h.audio.startCount

        h.model.startInputLevelCheck()
        XCTAssertEqual(h.model.inputLevelCheckState, .failed("正在运行全自动字幕，请先退出字幕再检测输入电平"))
        XCTAssertFalse(h.model.isInputLevelCheckRunning)
        XCTAssertEqual(h.audio.startCount, startsInRuntime)

        await h.model.showSettingsFromRuntime()
        XCTAssertEqual(h.model.mode, .settings)
        let startsInSettings = h.audio.startCount
        let stopsInSettings = h.audio.stopCount

        h.model.startInputLevelCheck()
        XCTAssertTrue(h.model.isInputLevelCheckRunning)
        XCTAssertEqual(h.audio.startCount, startsInSettings + 1)

        await h.model.enterRuntime()
        await waitForRuntime(h.model)

        XCTAssertEqual(h.model.mode, .runtime)
        XCTAssertEqual(h.model.inputLevelCheckState, .idle)
        XCTAssertFalse(h.model.isInputLevelCheckRunning)
        XCTAssertEqual(h.audio.startCount, startsInSettings + 2)
        XCTAssertGreaterThanOrEqual(h.audio.stopCount, stopsInSettings + 1)
        XCTAssertEqual(h.engineFactory.engines.count, 2)

        let runtimeEngine = h.engineFactory.engines[1]
        h.audio.emit(chunk: makeLevelSineChunk(amplitude: 16_384, sequence: 9))
        await waitUntilCondition { runtimeEngine.pushCount >= 1 }
        XCTAssertEqual(runtimeEngine.pushedChunks.first?.sequence, 9)
        XCTAssertEqual(h.model.inputLevelCheckState, .idle)
    }

    func testBackgroundStopsInputLevelCheckAndReleasesMicrophone() async {
        let h = AppModelHarness(setupCompleted: true, saveXunfei: true, saveLLM: true)
        defer { h.cleanup() }
        await h.model.bootstrap()
        await waitForRuntime(h.model)
        await h.model.showSettingsFromRuntime()
        XCTAssertEqual(h.model.mode, .settings)

        h.model.startInputLevelCheck()
        XCTAssertTrue(h.model.isInputLevelCheckRunning)
        let stopsBeforeBackground = h.audio.stopCount

        await h.model.handleScenePhase(.background)

        XCTAssertEqual(h.model.inputLevelCheckState, .idle)
        XCTAssertFalse(h.model.isInputLevelCheckRunning)
        XCTAssertEqual(h.audio.stopCount, stopsBeforeBackground + 1)
        XCTAssertEqual(h.audio.suspendCount, 0)
        XCTAssertEqual(h.idleTimer.current, false)
    }

    func testInputGainChangeDuringCheckUpdatesAudioServiceWithoutRestart() {
        let h = AppModelHarness(setupCompleted: false, saveXunfei: false, saveLLM: false)
        defer { h.cleanup() }

        h.model.startInputLevelCheck()
        XCTAssertTrue(h.model.isInputLevelCheckRunning)
        let startsBeforeGainChange = h.audio.startCount

        h.model.startInputLevelCheck()
        XCTAssertEqual(h.audio.startCount, startsBeforeGainChange)

        h.model.setAudioInputGain(1.3)
        XCTAssertEqual(h.model.audioInputGain, 1.3, accuracy: 0.0001)
        XCTAssertEqual(h.audio.appliedInputGains.last ?? 0, 1.3, accuracy: 0.0001)
        XCTAssertTrue(h.model.isInputLevelCheckRunning)
        XCTAssertEqual(h.audio.startCount, startsBeforeGainChange)

        h.model.stopInputLevelCheck()
        XCTAssertFalse(h.model.isInputLevelCheckRunning)
    }
}
