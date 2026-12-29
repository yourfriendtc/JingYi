import Foundation
import Observation

enum AppConfigError: Error, Equatable, LocalizedError {
    case persistenceFailed

    var errorDescription: String? {
        "配置保存失败，请稍后重试"
    }
}

/// 麦克风音频配置（非机密）：inputGain 默认 2.0x，范围 1.0–4.0x。
struct AudioConfig: Codable, Equatable, Sendable {
    var inputGain: Double

    init(inputGain: Double = PCM16GainProcessor.defaultInputGain) {
        self.inputGain = PCM16GainProcessor.clamp(inputGain)
    }

    private enum CodingKeys: String, CodingKey {
        case inputGain
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let raw: Double?
        do {
            raw = try container.decodeIfPresent(Double.self, forKey: .inputGain)
        } catch {
            raw = nil
        }
        self.inputGain = PCM16GainProcessor.clamp(raw ?? PCM16GainProcessor.defaultInputGain)
    }
}

/// 非机密配置（docs/02 §9.2）：不包含任何密钥；凭证只在 Keychain。
struct AppConfig: Codable, Equatable, Sendable {
    var schemaVersion: Int = 1
    var setupCompleted: Bool = false
    var xunfeiEndpoint: String = XunfeiV2Auth.endpointURLString
    var llmBaseURL: String = LLMConfiguration.defaultBaseURL
    var llmModel: String = LLMConfiguration.defaultModel
    var policy: AutoAnswerPolicy = AutoAnswerPolicy()
    var autoAnswerQuestions: Bool = true
    var autoAnswerStatements: Bool = true
    var interviewMode: Bool = false
    var audio: AudioConfig = AudioConfig()

    init(
        schemaVersion: Int = 1,
        setupCompleted: Bool = false,
        xunfeiEndpoint: String = XunfeiV2Auth.endpointURLString,
        llmBaseURL: String = LLMConfiguration.defaultBaseURL,
        llmModel: String = LLMConfiguration.defaultModel,
        policy: AutoAnswerPolicy = AutoAnswerPolicy(),
        autoAnswerQuestions: Bool = true,
        autoAnswerStatements: Bool = true,
        interviewMode: Bool = false,
        audio: AudioConfig = AudioConfig()
    ) {
        self.schemaVersion = schemaVersion
        self.setupCompleted = setupCompleted
        self.xunfeiEndpoint = xunfeiEndpoint
        self.llmBaseURL = llmBaseURL
        self.llmModel = llmModel
        self.policy = policy
        self.autoAnswerQuestions = autoAnswerQuestions
        self.autoAnswerStatements = autoAnswerStatements
        self.interviewMode = interviewMode
        self.audio = audio
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case setupCompleted
        case xunfeiEndpoint
        case llmBaseURL
        case llmModel
        case policy
        case autoAnswerQuestions
        case autoAnswerStatements
        case interviewMode
        case audio
    }

    /// 旧/缺字段 JSON 使用默认值；policy/audio 非法值回退/clamp；绝不崩溃。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decoded = AppConfig(
            schemaVersion: try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1,
            setupCompleted: try container.decodeIfPresent(Bool.self, forKey: .setupCompleted) ?? false,
            xunfeiEndpoint: try container.decodeIfPresent(String.self, forKey: .xunfeiEndpoint) ?? XunfeiV2Auth.endpointURLString,
            llmBaseURL: try container.decodeIfPresent(String.self, forKey: .llmBaseURL) ?? LLMConfiguration.defaultBaseURL,
            llmModel: try container.decodeIfPresent(String.self, forKey: .llmModel) ?? LLMConfiguration.defaultModel,
            policy: try container.decodeIfPresent(AutoAnswerPolicy.self, forKey: .policy) ?? AutoAnswerPolicy(),
            autoAnswerQuestions: try container.decodeIfPresent(Bool.self, forKey: .autoAnswerQuestions) ?? true,
            autoAnswerStatements: try container.decodeIfPresent(Bool.self, forKey: .autoAnswerStatements) ?? true,
            interviewMode: try container.decodeIfPresent(Bool.self, forKey: .interviewMode) ?? false,
            audio: try container.decodeIfPresent(AudioConfig.self, forKey: .audio) ?? AudioConfig()
        )
        self = AppConfig.sanitized(decoded)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(setupCompleted, forKey: .setupCompleted)
        try container.encode(xunfeiEndpoint, forKey: .xunfeiEndpoint)
        try container.encode(llmBaseURL, forKey: .llmBaseURL)
        try container.encode(llmModel, forKey: .llmModel)
        try container.encode(policy, forKey: .policy)
        try container.encode(autoAnswerQuestions, forKey: .autoAnswerQuestions)
        try container.encode(autoAnswerStatements, forKey: .autoAnswerStatements)
        try container.encode(interviewMode, forKey: .interviewMode)
        try container.encode(audio, forKey: .audio)
    }

    static func sanitized(_ config: AppConfig) -> AppConfig {
        var result = config
        if result.schemaVersion < 1 {
            result.schemaVersion = 1
        }
        if result.xunfeiEndpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            result.xunfeiEndpoint = XunfeiV2Auth.endpointURLString
        }
        if result.llmBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            result.llmBaseURL = LLMConfiguration.defaultBaseURL
        }
        if result.llmModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            result.llmModel = LLMConfiguration.defaultModel
        }
        let policy = result.policy
        result.policy = AutoAnswerPolicy(
            statementFlushDelay: clampFinite(policy.statementFlushDelay, min: 0.5, max: 10, fallback: 2.2),
            maxParagraphDuration: clampFinite(policy.maxParagraphDuration, min: 5, max: 120, fallback: 25),
            maxParagraphChars: clampInt(policy.maxParagraphChars, min: 200, max: 3000, fallback: 900),
            contextCount: clampInt(policy.contextCount, min: 1, max: 10, fallback: 4)
        )
        result.audio = AudioConfig(inputGain: result.audio.inputGain)
        return result
    }

    private static func clampFinite(_ value: Double, min lower: Double, max upper: Double, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return Swift.min(Swift.max(value, lower), upper)
    }

    private static func clampInt(_ value: Int, min lower: Int, max upper: Int, fallback: Int) -> Int {
        guard value != 0 else { return fallback }
        return Swift.min(Swift.max(value, lower), upper)
    }
}

/// `Application Support/JingYi/config.json` 原子持久化；写盘成功后才替换内存状态。
@MainActor
@Observable
final class AppConfigStore {
    static let fileName = "config.json"
    static let directoryName = "JingYi"

    @ObservationIgnored private let directoryURL: URL
    @ObservationIgnored private let fileURL: URL
    @ObservationIgnored private let fileManager: FileManager

    private(set) var config: AppConfig
    private(set) var lastLoadError: String?

    init(directory: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        let resolvedDirectory = directory ?? Self.defaultDirectory(fileManager: fileManager)
        self.directoryURL = resolvedDirectory
        self.fileURL = resolvedDirectory.appendingPathComponent(Self.fileName, isDirectory: false)
        self.config = AppConfig()
        self.lastLoadError = nil
        load()
    }

    static func defaultDirectory(fileManager: FileManager = .default) -> URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return base.appendingPathComponent(directoryName, isDirectory: true)
    }

    var fileURLForTesting: URL {
        fileURL
    }

    func update(_ mutate: (inout AppConfig) -> Void) throws {
        var next = config
        mutate(&next)
        next = AppConfig.sanitized(next)
        try persist(next)
        config = next
        lastLoadError = nil
    }

    private func load() {
        guard fileManager.fileExists(atPath: fileURL.path) else {
            config = AppConfig()
            lastLoadError = nil
            return
        }
        do {
            let data = try Data(contentsOf: fileURL)
            let decoded = try JSONDecoder().decode(AppConfig.self, from: data)
            config = AppConfig.sanitized(decoded)
            lastLoadError = nil
        } catch {
            config = AppConfig()
            lastLoadError = "配置文件损坏，已使用默认配置"
        }
    }

    private func persist(_ newConfig: AppConfig) throws {
        do {
            try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(newConfig)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            throw AppConfigError.persistenceFailed
        }
    }
}
