import Foundation
@testable import JingYi

/// 内存 Keychain 后端：测试不访问真实钥匙串。
final class FakeKeychainBackend: KeychainBackend {
    struct WriteCall: Equatable {
        let service: String
        let account: String
        let value: String
    }

    private let lock = NSLock()
    private var storage: [String: String] = [:]
    private var readCalls: [(service: String, account: String)] = []
    private var writeCalls: [WriteCall] = []
    private var deleteCalls: [(service: String, account: String)] = []

    var readError: Error?
    var writeError: Error?
    var deleteError: Error?

    private func key(service: String, account: String) -> String {
        "\(service)|\(account)"
    }

    var recordedReadCalls: [(service: String, account: String)] {
        lock.lock()
        defer { lock.unlock() }
        return readCalls
    }

    var recordedWriteCalls: [WriteCall] {
        lock.lock()
        defer { lock.unlock() }
        return writeCalls
    }

    var recordedDeleteCalls: [(service: String, account: String)] {
        lock.lock()
        defer { lock.unlock() }
        return deleteCalls
    }

    func seed(service: String = KeychainStore.service, account: String, value: String) {
        lock.lock()
        storage[key(service: service, account: account)] = value
        lock.unlock()
    }

    func value(service: String = KeychainStore.service, account: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return storage[key(service: service, account: account)]
    }

    var storedCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return storage.count
    }

    func read(service: String, account: String) throws -> String? {
        lock.lock()
        readCalls.append((service, account))
        let error = readError
        let value = storage[key(service: service, account: account)]
        lock.unlock()
        if let error {
            throw error
        }
        return value
    }

    func write(service: String, account: String, value: String) throws {
        lock.lock()
        writeCalls.append(WriteCall(service: service, account: account, value: value))
        let error = writeError
        if error == nil {
            storage[key(service: service, account: account)] = value
        }
        lock.unlock()
        if let error {
            throw error
        }
    }

    func delete(service: String, account: String) throws {
        lock.lock()
        deleteCalls.append((service, account))
        let error = deleteError
        if error == nil {
            storage.removeValue(forKey: key(service: service, account: account))
        }
        lock.unlock()
        if let error {
            throw error
        }
    }
}

final class FakeAudioChunkSource: AudioChunkSource, AudioInputGainControlling {
    private var chunksStream: AsyncStream<AudioChunk>
    private var eventsStream: AsyncStream<AudioCaptureEvent>
    private var chunkContinuation: AsyncStream<AudioChunk>.Continuation
    private var eventContinuation: AsyncStream<AudioCaptureEvent>.Continuation

    var chunks: AsyncStream<AudioChunk> { chunksStream }
    var events: AsyncStream<AudioCaptureEvent> { eventsStream }

    private(set) var startCount = 0
    private(set) var stopCount = 0
    private(set) var suspendCount = 0
    private(set) var resumeCount = 0
    private(set) var appliedInputGains: [Double] = []
    var startError: Error?
    var resumeError: Error?

    init() {
        let (chunkStream, chunkCont) = AsyncStream<AudioChunk>.makeStream(bufferingPolicy: .unbounded)
        let (eventStream, eventCont) = AsyncStream<AudioCaptureEvent>.makeStream(bufferingPolicy: .unbounded)
        self.chunksStream = chunkStream
        self.chunkContinuation = chunkCont
        self.eventsStream = eventStream
        self.eventContinuation = eventCont
    }

    func start() throws {
        startCount += 1
        if let startError {
            throw startError
        }
        let (chunkStream, chunkCont) = AsyncStream<AudioChunk>.makeStream(bufferingPolicy: .unbounded)
        let (eventStream, eventCont) = AsyncStream<AudioCaptureEvent>.makeStream(bufferingPolicy: .unbounded)
        chunkContinuation.finish()
        eventContinuation.finish()
        chunksStream = chunkStream
        chunkContinuation = chunkCont
        eventsStream = eventStream
        eventContinuation = eventCont
    }

    func stop() {
        stopCount += 1
    }

    func suspendForBackground() {
        suspendCount += 1
    }

    func resumeIfSuspended() throws {
        resumeCount += 1
        if let resumeError {
            throw resumeError
        }
    }

    func emit(chunk: AudioChunk) {
        chunkContinuation.yield(chunk)
    }

    func emit(event: AudioCaptureEvent) {
        eventContinuation.yield(event)
    }

    func setInputGain(_ gain: Double) {
        appliedInputGains.append(gain)
    }
}

@MainActor
final class FakeMicrophonePermissionProvider: MicrophonePermissionProviding {
    var status: MicrophonePermissionStatus
    var requestResult: Bool
    private(set) var requestCount = 0

    init(status: MicrophonePermissionStatus = .granted, requestResult: Bool = true) {
        self.status = status
        self.requestResult = requestResult
    }

    func currentStatus() -> MicrophonePermissionStatus {
        status
    }

    func request() async -> Bool {
        requestCount += 1
        status = requestResult ? .granted : .denied
        return requestResult
    }
}

@MainActor
final class FakeIdleTimerController: IdleTimerControlling {
    private(set) var values: [Bool] = []

    var current: Bool? {
        values.last
    }

    func setIdleTimerDisabled(_ disabled: Bool) {
        values.append(disabled)
    }
}

@MainActor
final class FakeAppTerminator: AppTerminating {
    private(set) var terminateCount = 0
    var onTerminate: (() -> Void)?

    func terminate() {
        terminateCount += 1
        onTerminate?()
    }
}

final class FakeSpeechTranslationEngine: SpeechTranslationEngine, XunfeiConnectionDiagnosticsProviding {
    let events: AsyncStream<TranslationEngineEvent>
    private let continuation: AsyncStream<TranslationEngineEvent>.Continuation

    private(set) var connectCount = 0
    private(set) var pushCount = 0
    private(set) var finishCount = 0
    private(set) var disconnectCount = 0
    private(set) var pushedChunks: [AudioChunk] = []
    var receivedASRFrameCount = 0
    var receivedTransFrameCount = 0
    var connectError: Error?
    var onConnect: (() -> Void)?
    var onPush: ((AudioChunk) -> Void)?

    init() {
        let (stream, cont) = AsyncStream<TranslationEngineEvent>.makeStream(bufferingPolicy: .unbounded)
        self.events = stream
        self.continuation = cont
    }

    func connect() async throws {
        connectCount += 1
        if let connectError {
            throw connectError
        }
        onConnect?()
    }

    func push(_ chunk: AudioChunk) async {
        pushCount += 1
        pushedChunks.append(chunk)
        onPush?(chunk)
    }

    func finish() async {
        finishCount += 1
    }

    func disconnect() async {
        disconnectCount += 1
        continuation.yield(.state(.idle))
    }

    func send(_ event: TranslationEngineEvent) {
        continuation.yield(event)
    }

    func finishStream() {
        continuation.finish()
    }
}

final class RecordingEngineFactory {
    let engine: SpeechTranslationEngine
    private(set) var configurations: [XunfeiV2EngineConfiguration] = []

    init(engine: SpeechTranslationEngine) {
        self.engine = engine
    }

    func make(_ configuration: XunfeiV2EngineConfiguration) -> SpeechTranslationEngine {
        configurations.append(configuration)
        return engine
    }
}

final class RebuildingEngineFactory {
    private(set) var engines: [FakeSpeechTranslationEngine] = []
    private(set) var configurations: [XunfeiV2EngineConfiguration] = []

    func make(_ configuration: XunfeiV2EngineConfiguration) -> SpeechTranslationEngine {
        let engine = FakeSpeechTranslationEngine()
        engines.append(engine)
        configurations.append(configuration)
        return engine
    }
}

final class RecordingLLMClientFactory {
    let client: LLMClient
    private(set) var configurations: [LLMConfiguration] = []

    init(client: LLMClient) {
        self.client = client
    }

    func make(_ configuration: LLMConfiguration) -> LLMClient {
        configurations.append(configuration)
        return client
    }
}

@MainActor
final class FakeXunfeiConnectionTester: XunfeiConnectionTesting {
    struct Call: Equatable {
        let credentials: XunfeiCredentials
        let requestMicrophone: Bool
    }

    var result: ConnectionTestResult
    var onTest: (() async -> ConnectionTestResult)?
    private(set) var calls: [Call] = []

    init(result: ConnectionTestResult = .success("测试成功：已收到识别/翻译结果")) {
        self.result = result
    }

    func test(credentials: XunfeiCredentials, requestMicrophone: Bool) async -> ConnectionTestResult {
        calls.append(Call(credentials: credentials, requestMicrophone: requestMicrophone))
        if let onTest {
            return await onTest()
        }
        return result
    }
}

@MainActor
final class FakeLLMConnectionTester: LLMConnectionTesting {
    var result: ConnectionTestResult
    var onTest: (() async -> ConnectionTestResult)?
    private(set) var calls: [LLMConfiguration] = []

    init(result: ConnectionTestResult = .success("测试成功：已收到 AI 回复")) {
        self.result = result
    }

    func test(configuration: LLMConfiguration) async -> ConnectionTestResult {
        calls.append(configuration)
        if let onTest {
            return await onTest()
        }
        return result
    }
}

func makeM5AudioChunk(sequence: UInt64 = 0) -> AudioChunk {
    AudioChunk(
        sequence: sequence,
        pcm16kLE: Data(repeating: 0, count: AudioChunk.bytesPerChunk),
        capturedAt: Date(timeIntervalSince1970: 0)
    )
}
