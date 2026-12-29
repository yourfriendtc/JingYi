import XCTest
@testable import JingYi

@MainActor
final class AppConfigStoreTests: XCTestCase {
    private func makeTempDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("JingYiM5ConfigTests-\(UUID().uuidString)", isDirectory: true)
        return url
    }

    func testDefaultsWhenFileMissing() {
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = AppConfigStore(directory: directory)
        XCTAssertEqual(store.config, AppConfig())
        XCTAssertNil(store.lastLoadError)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.fileURLForTesting.path))
        XCTAssertTrue(store.fileURLForTesting.path.hasSuffix("config.json"))
    }

    func testRoundTripPersistsSetupCompletedLLMAndPolicy() throws {
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = AppConfigStore(directory: directory)
        try store.update { config in
            config.setupCompleted = true
            config.llmBaseURL = "https://example.com/v1"
            config.llmModel = "deepseek-v4-pro"
            config.policy = AutoAnswerPolicy(
                statementFlushDelay: 3.0,
                maxParagraphDuration: 30,
                maxParagraphChars: 1200,
                contextCount: 5
            )
            config.audio.inputGain = 3.2
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.fileURLForTesting.path))

        let reloaded = AppConfigStore(directory: directory)
        XCTAssertEqual(reloaded.config, store.config)
        XCTAssertTrue(reloaded.config.setupCompleted)
        XCTAssertEqual(reloaded.config.llmBaseURL, "https://example.com/v1")
        XCTAssertEqual(reloaded.config.llmModel, "deepseek-v4-pro")
        XCTAssertEqual(reloaded.config.policy.statementFlushDelay, 3.0)
        XCTAssertEqual(reloaded.config.policy.maxParagraphDuration, 30)
        XCTAssertEqual(reloaded.config.policy.maxParagraphChars, 1200)
        XCTAssertEqual(reloaded.config.policy.contextCount, 5)
        XCTAssertEqual(reloaded.config.audio.inputGain, 3.2)
    }

    func testMissingFieldsDecodeWithDefaults() throws {
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileURL = directory.appendingPathComponent("config.json")
        try Data("{\"setupCompleted\":true}".utf8).write(to: fileURL)

        let store = AppConfigStore(directory: directory)
        XCTAssertNil(store.lastLoadError)
        XCTAssertTrue(store.config.setupCompleted)
        XCTAssertEqual(store.config.schemaVersion, 1)
        XCTAssertEqual(store.config.llmBaseURL, LLMConfiguration.defaultBaseURL)
        XCTAssertEqual(store.config.llmModel, LLMConfiguration.defaultModel)
        XCTAssertEqual(store.config.policy, AutoAnswerPolicy())
        XCTAssertEqual(store.config.audio.inputGain, 2.0)
    }

    func testCorruptFileFallsBackToDefaultWithoutCrash() throws {
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileURL = directory.appendingPathComponent("config.json")
        try Data("not-json".utf8).write(to: fileURL)

        let store = AppConfigStore(directory: directory)
        XCTAssertEqual(store.config, AppConfig())
        XCTAssertEqual(store.lastLoadError, "配置文件损坏，已使用默认配置")
    }

    func testPolicySanitizationClampsAndRejectsNonFinite() {
        let policy = AutoAnswerPolicy(
            statementFlushDelay: .nan,
            maxParagraphDuration: -Double.infinity,
            maxParagraphChars: 0,
            contextCount: 0
        )
        let sanitized = AppConfig.sanitized(AppConfig(policy: policy))
        XCTAssertEqual(sanitized.policy.statementFlushDelay, 2.2)
        XCTAssertEqual(sanitized.policy.maxParagraphDuration, 25)
        XCTAssertEqual(sanitized.policy.maxParagraphChars, 900)
        XCTAssertEqual(sanitized.policy.contextCount, 4)

        let clamped = AppConfig.sanitized(AppConfig(
            policy: AutoAnswerPolicy(
                statementFlushDelay: 100,
                maxParagraphDuration: 0.1,
                maxParagraphChars: 99_999,
                contextCount: -3
            )
        ))
        XCTAssertEqual(clamped.policy.statementFlushDelay, 10)
        XCTAssertEqual(clamped.policy.maxParagraphDuration, 5)
        XCTAssertEqual(clamped.policy.maxParagraphChars, 3000)
        XCTAssertEqual(clamped.policy.contextCount, 1)
    }

    func testAudioInputGainSanitizationClampsAndRejectsNonFinite() throws {
        var low = AppConfig()
        low.audio.inputGain = 0.2
        XCTAssertEqual(AppConfig.sanitized(low).audio.inputGain, 1.0)

        var high = AppConfig()
        high.audio.inputGain = 99
        XCTAssertEqual(AppConfig.sanitized(high).audio.inputGain, 4.0)

        var nonFinite = AppConfig()
        nonFinite.audio.inputGain = .nan
        XCTAssertEqual(AppConfig.sanitized(nonFinite).audio.inputGain, 2.0)

        var infinite = AppConfig()
        infinite.audio.inputGain = .infinity
        XCTAssertEqual(AppConfig.sanitized(infinite).audio.inputGain, 2.0)

        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileURL = directory.appendingPathComponent("config.json")
        try Data("{\"audio\":{\"inputGain\":\"bad\"}}".utf8).write(to: fileURL)

        let store = AppConfigStore(directory: directory)
        XCTAssertEqual(store.config.audio.inputGain, 2.0)
        XCTAssertNil(store.lastLoadError)
    }

    func testUpdateWritesAtomicallyAndReplacesMemoryOnlyOnSuccess() throws {
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = AppConfigStore(directory: directory)
        try store.update { $0.setupCompleted = true }
        XCTAssertTrue(store.config.setupCompleted)

        let data = try Data(contentsOf: store.fileURLForTesting)
        let decoded = try JSONDecoder().decode(AppConfig.self, from: data)
        XCTAssertTrue(decoded.setupCompleted)
    }

    func testPersistenceFailureThrowsAndKeepsOldConfig() throws {
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("blocking-file".utf8).write(to: directory)

        let store = AppConfigStore(directory: directory)
        let before = store.config
        XCTAssertThrowsError(try store.update { $0.setupCompleted = true }) { error in
            XCTAssertEqual(error as? AppConfigError, .persistenceFailed)
        }
        XCTAssertEqual(store.config, before)
    }

    func testInterviewModeDefaultsFalseRoundTripsAndDecodesMissingAsFalse() throws {
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppConfigStore(directory: directory)
        XCTAssertFalse(store.config.interviewMode, "interviewMode 默认 false")

        try store.update { $0.interviewMode = true }
        XCTAssertTrue(store.config.interviewMode)
        let reloaded = AppConfigStore(directory: directory)
        XCTAssertTrue(reloaded.config.interviewMode)
        XCTAssertEqual(reloaded.config, store.config)

        let missingDirectory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: missingDirectory) }
        try FileManager.default.createDirectory(at: missingDirectory, withIntermediateDirectories: true)
        try Data("{\"setupCompleted\":true}".utf8)
            .write(to: missingDirectory.appendingPathComponent("config.json"))
        let legacy = AppConfigStore(directory: missingDirectory)
        XCTAssertFalse(legacy.config.interviewMode)
        XCTAssertTrue(legacy.config.setupCompleted)
    }
}
