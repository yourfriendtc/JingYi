import Foundation
import Observation

enum AppMode: Equatable {
    case loading
    case setup(SetupStep)
    case runtime
    case settings
}

enum SetupStep: Equatable {
    case welcome
    case recoveredCredentials
    case xunfei
    case llm
    case knowledge
    case displayAndRules
    case permissionsAndReady
}

enum AppScenePhase: Equatable {
    case active
    case inactive
    case background
}

enum ConnectionTestState: Equatable {
    case idle
    case testing
    case success(String)
    case failure(String)
}

enum LLMProviderPreset: String, CaseIterable, Identifiable, Hashable, Equatable {
    case deepSeek
    case openAI
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .deepSeek: return "DeepSeek"
        case .openAI: return "OpenAI"
        case .custom: return "自定义"
        }
    }
}

enum AppModelError: Error, Equatable, LocalizedError {
    case incompleteXunfeiCredentials
    case missingLLMAPIKey
    case missingLLMModel

    var errorDescription: String? {
        switch self {
        case .incompleteXunfeiCredentials:
            return "请填写完整的讯飞 AppID、APIKey 和 APISecret"
        case .missingLLMAPIKey:
            return "请填写 AI 服务 API Key"
        case .missingLLMModel:
            return "请填写模型名称"
        }
    }
}

/// 应用唯一状态机与依赖装配（docs/02 §6、§10）。
/// - setup / runtime / settings 三态根视图；
/// - Keychain 只经 `KeychainStore`，非机密配置经 `AppConfigStore`；
/// - 运行态生命周期（scenePhase、音频中断/路由、idle timer）统一在此处理；
/// - 不打印/不记录任何密钥，草稿字段不实现 CustomStringConvertible。
@MainActor
@Observable
final class AppModel {
    private struct RuntimeConfigSnapshot: Equatable {
        let xunfei: XunfeiV2EngineConfiguration
        let llm: LLMConfiguration
        let policy: AutoAnswerPolicy
        let interviewMode: Bool
    }

    let configStore: AppConfigStore
    let knowledgeStore: KnowledgeStore
    let displaySettings: DisplaySettingsStore
    let metricsStore: AnswerMetricsStore

    @ObservationIgnored private let keychain: KeychainStore
    @ObservationIgnored private let audioCapture: AudioChunkSource
    @ObservationIgnored private let microphonePermission: MicrophonePermissionProviding
    @ObservationIgnored private let idleTimer: IdleTimerControlling
    @ObservationIgnored private let appTerminator: AppTerminating
    @ObservationIgnored private let engineFactory: (XunfeiV2EngineConfiguration) -> SpeechTranslationEngine
    @ObservationIgnored private let llmClientFactory: (LLMConfiguration) -> LLMClient
    @ObservationIgnored private let xunfeiTester: XunfeiConnectionTesting
    @ObservationIgnored private let llmTester: LLMConnectionTesting
    @ObservationIgnored private let now: () -> Date

    private(set) var mode: AppMode = .loading
    private(set) var coordinator: AutoSessionCoordinator?
    @ObservationIgnored private var engine: SpeechTranslationEngine?

    // 表单草稿：只存内存，不写日志/不实现 CustomStringConvertible。
    var xunfeiAppId: String = ""
    var xunfeiAPIKey: String = ""
    var xunfeiAPISecret: String = ""
    var llmBaseURL: String = LLMConfiguration.defaultBaseURL
    var llmModel: String = LLMConfiguration.defaultModel
    var llmAPIKey: String = ""

    private(set) var xunfeiTestState: ConnectionTestState = .idle
    private(set) var llmTestState: ConnectionTestState = .idle
    private(set) var testedXunfeiCredentials: XunfeiCredentials?
    private(set) var testedLLMConfiguration: LLMConfiguration?

    private(set) var microphoneStatus: MicrophonePermissionStatus = .undetermined
    private(set) var hasResidualCredentials = false
    private(set) var residualDecisionMade = false
    private(set) var setupNotice: String?
    private(set) var settingsNotice: String?
    private(set) var inputLevelCheckState: InputLevelCheckState = .idle

    @ObservationIgnored private var savedXunfeiCredentials: XunfeiCredentials?
    @ObservationIgnored private var savedLLMAPIKey: String?
    @ObservationIgnored private var isBootstrapped = false
    @ObservationIgnored private var isInBackground = false
    @ObservationIgnored private var chunkTask: Task<Void, Never>?
    @ObservationIgnored private var audioEventTask: Task<Void, Never>?
    @ObservationIgnored private var activeRuntimeConfig: RuntimeConfigSnapshot?
    @ObservationIgnored private let inputLevelCheckDuration: TimeInterval
    @ObservationIgnored private let inputLevelSleep: @Sendable (TimeInterval) async -> Void
    @ObservationIgnored private var inputLevelAccumulator = InputLevelAccumulator()
    @ObservationIgnored private var inputLevelChunkTask: Task<Void, Never>?
    @ObservationIgnored private var inputLevelTimeoutTask: Task<Void, Never>?

    init(
        configStore: AppConfigStore? = nil,
        keychain: KeychainStore = KeychainStore(),
        knowledgeStore: KnowledgeStore? = nil,
        displaySettings: DisplaySettingsStore? = nil,
        metricsStore: AnswerMetricsStore? = nil,
        audioCapture: AudioChunkSource? = nil,
        microphonePermission: MicrophonePermissionProviding? = nil,
        idleTimer: IdleTimerControlling? = nil,
        appTerminator: AppTerminating? = nil,
        engineFactory: @escaping (XunfeiV2EngineConfiguration) -> SpeechTranslationEngine = { configuration in
            XunfeiV2TranslationEngine(configuration: configuration)
        },
        llmClientFactory: @escaping (LLMConfiguration) -> LLMClient = { configuration in
            OpenAICompatibleLLMClient(configuration: configuration)
        },
        xunfeiTester: XunfeiConnectionTesting? = nil,
        llmTester: LLMConnectionTesting? = nil,
        now: @escaping () -> Date = Date.init,
        inputLevelCheckDuration: TimeInterval = InputLevelThresholds.checkDuration,
        inputLevelSleep: @escaping @Sendable (TimeInterval) async -> Void = { seconds in
            guard seconds > 0 else { return }
            let nanoseconds = UInt64(seconds * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanoseconds)
        }
    ) {
        let resolvedConfigStore = configStore ?? AppConfigStore()
        let resolvedAudio: AudioChunkSource
        if let audioCapture {
            resolvedAudio = audioCapture
        } else {
            resolvedAudio = AudioCaptureService(
                configuration: AudioCaptureConfiguration(inputGain: resolvedConfigStore.config.audio.inputGain)
            )
        }
        let resolvedPermission = microphonePermission ?? SystemMicrophonePermissionProvider()
        self.configStore = resolvedConfigStore
        self.keychain = keychain
        self.knowledgeStore = knowledgeStore ?? KnowledgeStore()
        self.displaySettings = displaySettings ?? DisplaySettingsStore()
        self.metricsStore = metricsStore ?? AnswerMetricsStore()
        self.audioCapture = resolvedAudio
        self.microphonePermission = resolvedPermission
        self.idleTimer = idleTimer ?? SystemIdleTimerController()
        self.appTerminator = appTerminator ?? SystemAppTerminator()
        self.engineFactory = engineFactory
        self.llmClientFactory = llmClientFactory
        self.xunfeiTester = xunfeiTester ?? XunfeiConnectionTester(
            engineFactory: engineFactory,
            audio: resolvedAudio,
            microphonePermission: resolvedPermission
        )
        self.llmTester = llmTester ?? LLMConnectionTester(clientFactory: llmClientFactory)
        self.now = now
        self.inputLevelCheckDuration = inputLevelCheckDuration.isFinite
            ? max(0, inputLevelCheckDuration)
            : InputLevelThresholds.checkDuration
        self.inputLevelSleep = inputLevelSleep
        (resolvedAudio as? AudioInputGainControlling)?.setInputGain(resolvedConfigStore.config.audio.inputGain)
    }

    // MARK: - Derived state

    var audioInputGain: Double {
        configStore.config.audio.inputGain
    }

    var isInputLevelCheckRunning: Bool {
        inputLevelCheckState.isRunning
    }

    var interviewMode: Bool {
        configStore.config.interviewMode
    }

    var currentXunfeiCredentials: XunfeiCredentials {
        XunfeiCredentials(
            appId: xunfeiAppId.trimmingCharacters(in: .whitespacesAndNewlines),
            apiKey: xunfeiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines),
            apiSecret: xunfeiAPISecret.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    var normalizedLLMConfiguration: LLMConfiguration {
        LLMConfiguration(
            baseURL: llmBaseURL.trimmingCharacters(in: .whitespacesAndNewlines),
            model: llmModel.trimmingCharacters(in: .whitespacesAndNewlines),
            apiKey: llmAPIKey.trimmingCharacters(in: .whitespacesAndNewlines),
            allowInsecureHTTP: false
        )
    }

    var llmProviderPreset: LLMProviderPreset {
        let trimmed = llmBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed == "https://api.deepseek.com" || trimmed.hasPrefix("https://api.deepseek.com/") {
            return .deepSeek
        }
        if trimmed == "https://api.openai.com" || trimmed.hasPrefix("https://api.openai.com/") {
            return .openAI
        }
        return .custom
    }

    var isXunfeiTestPassed: Bool {
        guard case .success = xunfeiTestState,
              let tested = testedXunfeiCredentials else {
            return false
        }
        let current = currentXunfeiCredentials
        return current.isComplete && tested == current
    }

    var isLLMTestPassed: Bool {
        guard case .success = llmTestState,
              let tested = testedLLMConfiguration else {
            return false
        }
        let current = normalizedLLMConfiguration
        return !current.apiKey.isEmpty && !current.model.isEmpty && tested == current
    }

    var xunfeiTestDisplayState: ConnectionTestState {
        if case .success = xunfeiTestState, !isXunfeiTestPassed {
            return .idle
        }
        return xunfeiTestState
    }

    var llmTestDisplayState: ConnectionTestState {
        if case .success = llmTestState, !isLLMTestPassed {
            return .idle
        }
        return llmTestState
    }

    var xunfeiConfigured: Bool {
        savedXunfeiCredentials?.isComplete == true
    }

    var llmConfigured: Bool {
        guard let key = savedLLMAPIKey,
              !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        let config = configStore.config
        guard !config.llmModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        return (try? LLMURLNormalizer.chatCompletionsURL(from: config.llmBaseURL, allowInsecureHTTP: false)) != nil
    }

    var canEnterRuntime: Bool {
        configStore.config.setupCompleted && xunfeiConfigured && llmConfigured && microphoneStatus == .granted
    }

    var canAdvanceSetup: Bool {
        guard case .setup(let step) = mode else { return false }
        switch step {
        case .welcome:
            return true
        case .recoveredCredentials:
            return residualDecisionMade
        case .xunfei:
            return isXunfeiTestPassed
        case .llm:
            return isLLMTestPassed
        case .knowledge:
            return true
        case .displayAndRules:
            return true
        case .permissionsAndReady:
            return microphoneStatus == .granted && xunfeiConfigured && llmConfigured
        }
    }

    // MARK: - Bootstrap

    func bootstrap() async {
        guard !isBootstrapped else { return }
        isBootstrapped = true
        refreshMicrophoneStatus()

        let config = configStore.config
        llmBaseURL = config.llmBaseURL
        llmModel = config.llmModel

        do {
            let anyStored = try keychain.hasAnyCredentials()
            if !config.setupCompleted && anyStored {
                // R8：首次向导发现旧 Keychain 值，不静默沿用，先走显式选择步骤。
                hasResidualCredentials = true
                residualDecisionMade = false
                savedXunfeiCredentials = nil
                savedLLMAPIKey = nil
                xunfeiAppId = ""
                xunfeiAPIKey = ""
                xunfeiAPISecret = ""
                llmAPIKey = ""
                mode = .setup(.welcome)
                return
            }

            hasResidualCredentials = false
            let appId = try keychain.read(.xunfeiAppId) ?? ""
            let apiKey = try keychain.read(.xunfeiAPIKey) ?? ""
            let apiSecret = try keychain.read(.xunfeiAPISecret) ?? ""
            let credentials = XunfeiCredentials(appId: appId, apiKey: apiKey, apiSecret: apiSecret)
            savedXunfeiCredentials = credentials.isComplete ? credentials : nil
            if !appId.isEmpty || !apiKey.isEmpty || !apiSecret.isEmpty {
                xunfeiAppId = appId
                xunfeiAPIKey = apiKey
                xunfeiAPISecret = apiSecret
            }

            let llmKey = try keychain.read(.llmAPIKey) ?? ""
            savedLLMAPIKey = llmKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : llmKey
            if !llmKey.isEmpty {
                llmAPIKey = llmKey
            }
        } catch {
            savedXunfeiCredentials = nil
            savedLLMAPIKey = nil
            setupNotice = "读取本机凭证失败，请重新填写"
            mode = .setup(.xunfei)
            return
        }

        if config.setupCompleted {
            if !xunfeiConfigured {
                setupNotice = "请填写讯飞 AppID、APIKey 和 APISecret"
                mode = .setup(.xunfei)
                return
            }
            if !llmConfigured {
                setupNotice = "请填写有效的 AI 服务配置"
                mode = .setup(.llm)
                return
            }
            if microphoneStatus != .granted {
                setupNotice = "麦克风权限未授权，请授权麦克风"
                mode = .setup(.permissionsAndReady)
                return
            }
            mode = .runtime
            await enterRuntime()
            return
        }

        mode = .setup(.welcome)
    }

    // MARK: - Setup flow

    func advanceSetup() async {
        guard case .setup(let step) = mode else { return }
        setupNotice = nil
        switch step {
        case .welcome:
            if !configStore.config.setupCompleted && hasResidualCredentials && !residualDecisionMade {
                mode = .setup(.recoveredCredentials)
            } else {
                mode = .setup(.xunfei)
            }
        case .recoveredCredentials:
            guard residualDecisionMade else {
                setupNotice = "请选择如何使用旧凭证"
                return
            }
            mode = .setup(.xunfei)
        case .xunfei:
            guard isXunfeiTestPassed else {
                setupNotice = "请先通过讯飞测试连接"
                return
            }
            do {
                try saveXunfeiCredentials()
                mode = .setup(.llm)
            } catch {
                setupNotice = (error as? LocalizedError)?.errorDescription ?? "保存凭证失败，请稍后重试"
            }
        case .llm:
            guard isLLMTestPassed else {
                setupNotice = "请先通过 AI 测试连接"
                return
            }
            do {
                try saveLLMConfiguration()
                mode = .setup(.knowledge)
            } catch {
                setupNotice = (error as? LocalizedError)?.errorDescription ?? "保存配置失败，请稍后重试"
            }
        case .knowledge:
            mode = .setup(.displayAndRules)
        case .displayAndRules:
            refreshMicrophoneStatus()
            mode = .setup(.permissionsAndReady)
        case .permissionsAndReady:
            guard canAdvanceSetup else {
                setupNotice = "请先授权麦克风并完成配置"
                return
            }
            await completeSetupAndEnterRuntime()
        }
    }

    func goBackSetup() {
        guard case .setup(let step) = mode else { return }
        setupNotice = nil
        switch step {
        case .welcome:
            break
        case .recoveredCredentials:
            mode = .setup(.welcome)
        case .xunfei:
            mode = .setup(.welcome)
        case .llm:
            mode = .setup(.xunfei)
        case .knowledge:
            mode = .setup(.llm)
        case .displayAndRules:
            mode = .setup(.knowledge)
        case .permissionsAndReady:
            mode = .setup(.displayAndRules)
        }
    }

    func useResidualCredentials() {
        do {
            let appId = try keychain.read(.xunfeiAppId) ?? ""
            let apiKey = try keychain.read(.xunfeiAPIKey) ?? ""
            let apiSecret = try keychain.read(.xunfeiAPISecret) ?? ""
            let credentials = XunfeiCredentials(appId: appId, apiKey: apiKey, apiSecret: apiSecret)
            savedXunfeiCredentials = credentials.isComplete ? credentials : nil
            xunfeiAppId = appId
            xunfeiAPIKey = apiKey
            xunfeiAPISecret = apiSecret
            let llmKey = try keychain.read(.llmAPIKey) ?? ""
            savedLLMAPIKey = llmKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : llmKey
            llmAPIKey = llmKey
            residualDecisionMade = true
            hasResidualCredentials = true
            setupNotice = nil
            mode = .setup(.xunfei)
        } catch {
            setupNotice = "读取本机凭证失败，请重新填写"
        }
    }

    func clearResidualCredentials() {
        do {
            try keychain.deleteAll()
            savedXunfeiCredentials = nil
            savedLLMAPIKey = nil
            xunfeiAppId = ""
            xunfeiAPIKey = ""
            xunfeiAPISecret = ""
            llmAPIKey = ""
            hasResidualCredentials = false
            residualDecisionMade = true
            setupNotice = nil
            mode = .setup(.xunfei)
        } catch {
            setupNotice = "清除旧凭证失败，请稍后重试"
        }
    }

    func runXunfeiTest(requestMicrophone: Bool) async {
        let credentials = currentXunfeiCredentials
        xunfeiTestState = .testing
        setupNotice = nil
        let result = await xunfeiTester.test(credentials: credentials, requestMicrophone: requestMicrophone)
        refreshMicrophoneStatus()
        if result.success {
            testedXunfeiCredentials = credentials
            xunfeiTestState = .success(result.message)
        } else {
            testedXunfeiCredentials = nil
            xunfeiTestState = .failure(result.message)
        }
    }

    func runLLMTest() async {
        let configuration = normalizedLLMConfiguration
        llmTestState = .testing
        setupNotice = nil
        let result = await llmTester.test(configuration: configuration)
        if result.success {
            testedLLMConfiguration = configuration
            llmTestState = .success(result.message)
        } else {
            testedLLMConfiguration = nil
            llmTestState = .failure(result.message)
        }
    }

    func saveXunfeiCredentials() throws {
        let credentials = currentXunfeiCredentials
        guard credentials.isComplete else {
            throw AppModelError.incompleteXunfeiCredentials
        }
        try keychain.saveXunfeiCredentials(credentials)
        savedXunfeiCredentials = credentials
        xunfeiAppId = credentials.appId
        xunfeiAPIKey = credentials.apiKey
        xunfeiAPISecret = credentials.apiSecret
    }

    func saveLLMConfiguration() throws {
        let configuration = normalizedLLMConfiguration
        guard !configuration.apiKey.isEmpty else {
            throw AppModelError.missingLLMAPIKey
        }
        guard !configuration.model.isEmpty else {
            throw AppModelError.missingLLMModel
        }
        do {
            _ = try LLMURLNormalizer.chatCompletionsURL(from: configuration.baseURL, allowInsecureHTTP: false)
        } catch let error as LLMConfigurationError {
            throw LLMClientError.mapConfigurationError(error)
        } catch {
            throw LLMClientError.configuration("AI 服务地址格式无效")
        }
        try keychain.saveLLMAPIKey(configuration.apiKey)
        try configStore.update { config in
            config.llmBaseURL = configuration.baseURL
            config.llmModel = configuration.model
        }
        savedLLMAPIKey = configuration.apiKey
        llmBaseURL = configuration.baseURL
        llmModel = configuration.model
        llmAPIKey = configuration.apiKey
    }

    func applyLLMProviderPreset(_ preset: LLMProviderPreset) {
        switch preset {
        case .deepSeek:
            llmBaseURL = LLMConfiguration.defaultBaseURL
            llmModel = LLMConfiguration.defaultModel
        case .openAI:
            llmBaseURL = "https://api.openai.com"
            llmModel = "gpt-4o-mini"
        case .custom:
            break
        }
        testedLLMConfiguration = nil
        llmTestState = .idle
    }

    func updatePolicy(_ policy: AutoAnswerPolicy) throws {
        let sanitized = AppConfig.sanitized(AppConfig(policy: policy)).policy
        try configStore.update { $0.policy = sanitized }
    }

    func setAudioInputGain(_ gain: Double) {
        let clamped = AudioCaptureConfiguration.clampInputGain(gain)
        do {
            try configStore.update { $0.audio.inputGain = clamped }
            (audioCapture as? AudioInputGainControlling)?.setInputGain(clamped)
            settingsNotice = nil
        } catch {
            settingsNotice = "麦克风灵敏度保存失败，请稍后重试"
        }
    }

    func setInterviewMode(_ enabled: Bool) {
        do {
            try configStore.update { $0.interviewMode = enabled }
            settingsNotice = nil
        } catch {
            settingsNotice = "面试模式保存失败，请稍后重试"
        }
    }

    // MARK: - Input level check (settings only)

    /// 设置页输入电平检查：约 5 秒后自动停止；不连接讯飞、不调用 LLM、不保存或播放音频。
    func startInputLevelCheck() {
        guard !inputLevelCheckState.isRunning else { return }
        inputLevelTimeoutTask?.cancel()
        inputLevelTimeoutTask = nil
        inputLevelChunkTask?.cancel()
        inputLevelChunkTask = nil

        guard mode != .runtime, coordinator == nil else {
            inputLevelCheckState = .failed("正在运行全自动字幕，请先退出字幕再检测输入电平")
            return
        }
        refreshMicrophoneStatus()
        guard microphoneStatus == .granted else {
            inputLevelCheckState = .failed("麦克风权限未授权，请先点击下方「授权麦克风」")
            return
        }

        audioCapture.stop()
        inputLevelAccumulator = InputLevelAccumulator()
        inputLevelCheckState = .running(inputLevelAccumulator.metrics)

        do {
            try audioCapture.start()
        } catch {
            audioCapture.stop()
            let message = (error as? LocalizedError)?.errorDescription ?? "麦克风启动失败"
            inputLevelCheckState = .failed(message)
            return
        }

        let stream = audioCapture.chunks
        inputLevelChunkTask = Task { @MainActor [weak self] in
            for await chunk in stream {
                if Task.isCancelled { break }
                self?.appendInputLevelChunk(chunk)
            }
        }
        let duration = inputLevelCheckDuration
        let sleep = inputLevelSleep
        inputLevelTimeoutTask = Task { @MainActor [weak self] in
            await sleep(duration)
            if Task.isCancelled { return }
            self?.finishInputLevelCheck()
        }
    }

    func stopInputLevelCheck() {
        guard inputLevelCheckState.isRunning else { return }
        inputLevelTimeoutTask?.cancel()
        inputLevelTimeoutTask = nil
        inputLevelChunkTask?.cancel()
        inputLevelChunkTask = nil
        audioCapture.stop()
        let metrics = inputLevelAccumulator.metrics
        inputLevelCheckState = metrics.sampleCount > 0 ? .finished(metrics) : .idle
    }

    private func appendInputLevelChunk(_ chunk: AudioChunk) {
        guard inputLevelCheckState.isRunning else { return }
        inputLevelAccumulator.append(pcm16LEData: chunk.pcm16kLE)
        inputLevelCheckState = .running(inputLevelAccumulator.metrics)
    }

    private func finishInputLevelCheck() {
        guard inputLevelCheckState.isRunning else { return }
        inputLevelTimeoutTask = nil
        inputLevelChunkTask?.cancel()
        inputLevelChunkTask = nil
        audioCapture.stop()
        let metrics = inputLevelAccumulator.metrics
        inputLevelCheckState = metrics.sampleCount > 0
            ? .finished(metrics)
            : .failed("未采集到音频，请检查麦克风后重试")
    }

    private func cancelInputLevelCheck(resetState: Bool) {
        inputLevelTimeoutTask?.cancel()
        inputLevelTimeoutTask = nil
        inputLevelChunkTask?.cancel()
        inputLevelChunkTask = nil
        if inputLevelCheckState.isRunning {
            audioCapture.stop()
        }
        if resetState {
            inputLevelCheckState = .idle
        }
    }

    func requestMicrophonePermission() async {
        let granted = await microphonePermission.request()
        microphoneStatus = granted ? .granted : .denied
        if granted {
            setupNotice = nil
        } else {
            setupNotice = "麦克风权限未授权，请到系统设置中允许静译使用麦克风"
        }
    }

    func refreshMicrophoneStatus() {
        microphoneStatus = microphonePermission.currentStatus()
    }

    func setSetupNotice(_ notice: String?) {
        setupNotice = notice
    }

    func setSettingsNotice(_ notice: String?) {
        settingsNotice = notice
    }

    func completeSetupAndEnterRuntime() async {
        guard microphoneStatus == .granted, xunfeiConfigured, llmConfigured else {
            setupNotice = "请先完成配置并授权麦克风"
            return
        }
        do {
            try configStore.update { $0.setupCompleted = true }
        } catch {
            setupNotice = (error as? LocalizedError)?.errorDescription ?? "配置保存失败，请稍后重试"
            return
        }
        setupNotice = nil
        await enterRuntime()
    }

    // MARK: - Runtime lifecycle

    func enterRuntime() async {
        guard canEnterRuntime else {
            routeToSetupForMissing()
            return
        }
        guard let xunfeiCredentials = savedXunfeiCredentials,
              xunfeiCredentials.isComplete,
              let llmKey = savedLLMAPIKey,
              !llmKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            routeToSetupForMissing()
            return
        }

        let config = configStore.config
        let xunfeiConfiguration = XunfeiV2EngineConfiguration(
            endpointURLString: config.xunfeiEndpoint,
            appId: xunfeiCredentials.appId,
            apiKey: xunfeiCredentials.apiKey,
            apiSecret: xunfeiCredentials.apiSecret
        )
        let llmConfiguration = LLMConfiguration(
            baseURL: config.llmBaseURL,
            model: config.llmModel,
            apiKey: llmKey,
            allowInsecureHTTP: false
        )
        let snapshot = RuntimeConfigSnapshot(
            xunfei: xunfeiConfiguration,
            llm: llmConfiguration,
            policy: config.policy,
            interviewMode: config.interviewMode
        )

        await stopRuntimeComponents()

        mode = .runtime
        idleTimer.setIdleTimerDisabled(true)

        let newEngine = engineFactory(xunfeiConfiguration)
        let llmClient = llmClientFactory(llmConfiguration)
        let newCoordinator = AutoSessionCoordinator(
            engine: newEngine,
            llmClient: llmClient,
            policy: config.policy,
            candidatesProvider: { [weak self] job in
                self?.knowledgeStore.candidates(for: job) ?? []
            },
            interviewMode: config.interviewMode,
            answerCacheEnvironmentProvider: {
                AnswerCacheEnvironment(
                    model: llmConfiguration.model,
                    baseURL: llmConfiguration.baseURL,
                    promptVersion: AnswerPromptBuilder.promptVersion
                )
            },
            knowledgeVersionProvider: { [weak self] in
                self?.knowledgeStore.knowledgeVersion ?? "0"
            }
        )
        newCoordinator.pipeline.onAnswerMetric = { [weak self] record in
            self?.metricsStore.record(record)
        }
        self.engine = newEngine
        self.coordinator = newCoordinator
        self.activeRuntimeConfig = snapshot

        do {
            try audioCapture.start()
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? "麦克风启动失败"
            setupNotice = message
            self.engine = nil
            self.coordinator = nil
            self.activeRuntimeConfig = nil
            idleTimer.setIdleTimerDisabled(false)
            mode = .setup(.permissionsAndReady)
            return
        }

        startRuntimeTasksIfNeeded(engine: newEngine)
        await newCoordinator.start()
    }

    func handleScenePhase(_ phase: AppScenePhase) async {
        switch phase {
        case .active:
            isInBackground = false
            if mode == .runtime {
                if let coordinator = coordinator {
                    idleTimer.setIdleTimerDisabled(true)
                    if coordinator.isSuspended {
                        do {
                            try audioCapture.resumeIfSuspended()
                            isInBackground = false
                            if let engine = engine {
                                startRuntimeTasksIfNeeded(engine: engine)
                            }
                            await coordinator.resumeIfNeeded()
                        } catch {
                            let message = (error as? LocalizedError)?.errorDescription ?? "麦克风恢复失败"
                            coordinator.setAudioNotice(message)
                        }
                    } else if !coordinator.isRunning {
                        await enterRuntime()
                    }
                } else {
                    await enterRuntime()
                }
            } else {
                idleTimer.setIdleTimerDisabled(false)
            }
        case .inactive, .background:
            isInBackground = true
            if mode == .runtime {
                await suspendRuntimeForBackground()
            } else {
                idleTimer.setIdleTimerDisabled(false)
                if inputLevelCheckState.isRunning {
                    cancelInputLevelCheck(resetState: true)
                }
            }
        }
    }

    func showSettingsFromRuntime() async {
        guard mode == .runtime else { return }
        await stopRuntimeComponents()
        mode = .settings
        idleTimer.setIdleTimerDisabled(false)
        refreshMicrophoneStatus()
        settingsNotice = nil
    }

    func clearAllCredentials() async {
        do {
            try keychain.deleteAll()
        } catch {
            settingsNotice = "清除密钥失败，请稍后重试"
            return
        }
        await stopRuntimeComponents()
        savedXunfeiCredentials = nil
        savedLLMAPIKey = nil
        xunfeiAppId = ""
        xunfeiAPIKey = ""
        xunfeiAPISecret = ""
        llmAPIKey = ""
        testedXunfeiCredentials = nil
        testedLLMConfiguration = nil
        xunfeiTestState = .idle
        llmTestState = .idle
        hasResidualCredentials = false
        residualDecisionMade = false
        do {
            try configStore.update { $0.setupCompleted = false }
        } catch {
            settingsNotice = "配置保存失败，请稍后重试"
        }
        idleTimer.setIdleTimerDisabled(false)
        setupNotice = nil
        mode = .setup(.welcome)
    }

    func resetCurrentSession() {
        coordinator?.resetSession()
        settingsNotice = "已清空当前会话"
    }

    /// 停止麦克风与讯飞/LLM 相关任务、恢复自动锁屏后再终止进程；终止动作可注入。
    func exitApplication() async {
        await stopRuntimeComponents()
        idleTimer.setIdleTimerDisabled(false)
        appTerminator.terminate()
    }

    // MARK: - Runtime helpers

    private func suspendRuntimeForBackground() async {
        guard mode == .runtime else { return }
        audioCapture.suspendForBackground()
        if let coordinator = coordinator {
            await coordinator.suspendForBackground()
        }
    }

    private func stopRuntimeComponents() async {
        cancelInputLevelCheck(resetState: true)
        chunkTask?.cancel()
        chunkTask = nil
        audioEventTask?.cancel()
        audioEventTask = nil
        if let coordinator = coordinator {
            await coordinator.stop()
        }
        coordinator = nil
        engine = nil
        activeRuntimeConfig = nil
        audioCapture.stop()
    }

    private func startRuntimeTasksIfNeeded(engine: SpeechTranslationEngine) {
        if chunkTask == nil {
            chunkTask = Task { @MainActor [weak self] in
                guard let self else { return }
                for await chunk in self.audioCapture.chunks {
                    if Task.isCancelled { break }
                    await engine.push(chunk)
                }
            }
        }
        if audioEventTask == nil {
            audioEventTask = Task { @MainActor [weak self] in
                guard let self else { return }
                for await event in self.audioCapture.events {
                    if Task.isCancelled { break }
                    await self.handleAudioEvent(event)
                }
            }
        }
    }

    private func handleAudioEvent(_ event: AudioCaptureEvent) async {
        guard mode == .runtime, !isInBackground, let coordinator = coordinator else { return }
        switch event {
        case .interrupted:
            await coordinator.suspendForBackground()
            coordinator.setAudioNotice("音频中断，正在恢复…")
        case .resumed:
            do {
                try audioCapture.resumeIfSuspended()
                coordinator.setAudioNotice(nil)
                await coordinator.resumeIfNeeded()
            } catch {
                let message = (error as? LocalizedError)?.errorDescription ?? "麦克风恢复失败"
                coordinator.setAudioNotice(message)
            }
        case .routeChanged, .mediaServicesReset:
            await coordinator.reconnectEngineForAudioChange()
        case .state:
            break
        }
    }

    private func routeToSetupForMissing() {
        idleTimer.setIdleTimerDisabled(false)
        guard configStore.config.setupCompleted else {
            mode = .setup(.welcome)
            return
        }
        if !xunfeiConfigured {
            setupNotice = "请填写讯飞 AppID、APIKey 和 APISecret"
            mode = .setup(.xunfei)
            return
        }
        if !llmConfigured {
            setupNotice = "请填写有效的 AI 服务配置"
            mode = .setup(.llm)
            return
        }
        if microphoneStatus != .granted {
            setupNotice = "麦克风权限未授权，请授权麦克风"
            mode = .setup(.permissionsAndReady)
            return
        }
        mode = .setup(.welcome)
    }
}
