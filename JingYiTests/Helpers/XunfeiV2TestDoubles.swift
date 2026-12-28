import Foundation
@testable import JingYi

/// 假 V2 WebSocket：记录连接 URL、发送内容、取消次数；可预置入站消息/错误。
final class FakeXunfeiV2Socket: XunfeiV2Socket, @unchecked Sendable {
    private let lock = NSLock()
    private var _connectedURLs: [URL] = []
    private var _sentTexts: [String] = []
    private var _sentBinaries: [Data] = []
    private var _pingCount = 0
    private var _cancelCount = 0
    private var _receiveCallCount = 0
    private var incoming: [Result<XunfeiV2SocketMessage, Error>] = []
    private var pendingReceive: CheckedContinuation<XunfeiV2SocketMessage, Error>?
    private var _cancelled = false
    private var _connectionDiagnostic: String?
    private let connectError: Error?
    private let sendError: Error?

    init(connectError: Error? = nil, sendError: Error? = nil) {
        self.connectError = connectError
        self.sendError = sendError
    }

    var connectedURLs: [URL] {
        lock.lock()
        defer { lock.unlock() }
        return _connectedURLs
    }

    var sentTexts: [String] {
        lock.lock()
        defer { lock.unlock() }
        return _sentTexts
    }

    var sentBinaries: [Data] {
        lock.lock()
        defer { lock.unlock() }
        return _sentBinaries
    }

    var pingCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _pingCount
    }

    var cancelCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _cancelCount
    }

    var connectionDiagnostic: String? {
        lock.lock()
        defer { lock.unlock() }
        return _connectionDiagnostic
    }

    func setConnectionDiagnostic(_ value: String?) {
        lock.lock()
        _connectionDiagnostic = value
        lock.unlock()
    }

    var receiveCallCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _receiveCallCount
    }

    func enqueueText(_ text: String) {
        enqueue(.success(.text(text)))
    }

    func enqueueBinary(_ data: Data) {
        enqueue(.success(.binary(data)))
    }

    func enqueueError(_ error: Error) {
        enqueue(.failure(error))
    }

    private func enqueue(_ result: Result<XunfeiV2SocketMessage, Error>) {
        lock.lock()
        if let pending = pendingReceive {
            pendingReceive = nil
            lock.unlock()
            pending.resume(with: result)
            return
        }
        incoming.append(result)
        lock.unlock()
    }

    func connect(url: URL) async throws {
        lock.lock()
        _connectedURLs.append(url)
        let error = connectError
        lock.unlock()
        if let error {
            throw error
        }
    }

    func sendText(_ text: String) async throws {
        lock.lock()
        if let error = sendError {
            lock.unlock()
            throw error
        }
        _sentTexts.append(text)
        lock.unlock()
    }

    func sendBinary(_ data: Data) async throws {
        lock.lock()
        if let error = sendError {
            lock.unlock()
            throw error
        }
        _sentBinaries.append(data)
        lock.unlock()
    }

    func sendPing() async throws {
        lock.lock()
        if let error = sendError {
            lock.unlock()
            throw error
        }
        _pingCount += 1
        lock.unlock()
    }

    func receive() async throws -> XunfeiV2SocketMessage {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<XunfeiV2SocketMessage, Error>) in
                lock.lock()
                _receiveCallCount += 1
                if !incoming.isEmpty {
                    let next = incoming.removeFirst()
                    lock.unlock()
                    continuation.resume(with: next)
                    return
                }
                if _cancelled || Task.isCancelled {
                    lock.unlock()
                    continuation.resume(throwing: XunfeiV2EngineError.transport)
                    return
                }
                pendingReceive = continuation
                lock.unlock()
            }
        } onCancel: {
            self.failPendingReceive()
        }
    }

    func cancel() async {
        lock.lock()
        _cancelCount += 1
        _cancelled = true
        let pending = pendingReceive
        pendingReceive = nil
        lock.unlock()
        pending?.resume(throwing: XunfeiV2EngineError.transport)
    }

    private func failPendingReceive() {
        lock.lock()
        let pending = pendingReceive
        pendingReceive = nil
        lock.unlock()
        pending?.resume(throwing: XunfeiV2EngineError.transport)
    }
}

final class FakeXunfeiV2SocketFactory: @unchecked Sendable {
    private let lock = NSLock()
    private var sockets: [FakeXunfeiV2Socket]
    private var _createdCount = 0

    init(_ sockets: [FakeXunfeiV2Socket]) {
        self.sockets = sockets
    }

    var createdCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _createdCount
    }

    func makeSocket() -> XunfeiV2Socket {
        lock.lock()
        _createdCount += 1
        let socket: FakeXunfeiV2Socket
        if sockets.isEmpty {
            socket = FakeXunfeiV2Socket()
        } else {
            socket = sockets.removeFirst()
        }
        lock.unlock()
        return socket
    }
}

/// 立即返回并记录 sleep 时长（用于音频节奏断言）。
final class RecordingXunfeiV2Sleeper: @unchecked Sendable {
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
    }
}

/// 手动放行的 sleep：记录调用并挂起，直到测试 release；任务取消时自动放行。
final class ManualXunfeiV2Sleeper: @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [TimeInterval] = []
    private var waiters: [CheckedContinuation<Void, Never>] = []

    var calls: [TimeInterval] {
        lock.lock()
        defer { lock.unlock() }
        return _calls
    }

    func sleep(_ seconds: TimeInterval) async {
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                lock.lock()
                if Task.isCancelled {
                    lock.unlock()
                    continuation.resume()
                    return
                }
                _calls.append(seconds)
                waiters.append(continuation)
                lock.unlock()
            }
        } onCancel: {
            self.releaseAll()
        }
    }

    func releaseNext() {
        lock.lock()
        let continuation = waiters.isEmpty ? nil : waiters.removeFirst()
        lock.unlock()
        continuation?.resume()
    }

    func releaseAll() {
        lock.lock()
        let all = waiters
        waiters.removeAll()
        lock.unlock()
        for continuation in all {
            continuation.resume()
        }
    }
}

final class FakeXunfeiV2Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var _now: Date

    init(_ date: Date = Date(timeIntervalSince1970: 1_800_000_000)) {
        self._now = date
    }

    var now: Date {
        lock.lock()
        defer { lock.unlock() }
        return _now
    }

    func advance(_ seconds: TimeInterval) {
        lock.lock()
        _now = _now.addingTimeInterval(seconds)
        lock.unlock()
    }
}

final class XunfeiV2EventRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _events: [TranslationEngineEvent] = []

    var events: [TranslationEngineEvent] {
        lock.lock()
        defer { lock.unlock() }
        return _events
    }

    var captions: [CaptionSnapshot] {
        events.compactMap { event in
            if case .caption(let snapshot) = event {
                return snapshot
            }
            return nil
        }
    }

    var states: [EngineConnectionState] {
        events.compactMap { event in
            if case .state(let state) = event {
                return state
            }
            return nil
        }
    }

    func append(_ event: TranslationEngineEvent) {
        lock.lock()
        _events.append(event)
        lock.unlock()
    }
}

final class SequentialXunfeiV2UUIDProvider: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String]
    private var index = 0

    init(_ values: [String]) {
        self.values = values
    }

    func next() -> String {
        lock.lock()
        defer { lock.unlock() }
        let value = values[min(index, values.count - 1)]
        index += 1
        return value
    }
}

func makeXunfeiV2AudioChunk(sequence: UInt64, fill: UInt8 = 0) -> AudioChunk {
    AudioChunk(
        sequence: sequence,
        pcm16kLE: Data(repeating: fill, count: AudioChunk.bytesPerChunk),
        capturedAt: Date(timeIntervalSince1970: 1_800_000_000)
    )
}
