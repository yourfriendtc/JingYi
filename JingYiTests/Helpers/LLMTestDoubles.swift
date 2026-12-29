import Foundation
import XCTest
@testable import JingYi

/// 测试用门闩：不真实等待，由测试显式 `open()` 放行。
final class AsyncGate {
    private let lock = NSLock()
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            if isOpen {
                lock.unlock()
                continuation.resume()
            } else {
                waiters.append(continuation)
                lock.unlock()
            }
        }
    }

    func open() {
        lock.lock()
        isOpen = true
        let pending = waiters
        waiters.removeAll()
        lock.unlock()
        for waiter in pending {
            waiter.resume()
        }
    }
}

/// FakeLLMClient 的脚本步骤。
enum FakeLLMStep {
    case delta(String)
    case wait(AsyncGate)
    case fail(LLMClientError)
}

/// 可控 LLM 测试替身：按脚本步骤产出流，线程安全记录请求与最大并发数。
final class FakeLLMClient: LLMClient {
    private let lock = NSLock()
    private var scripts: [[FakeLLMStep]]
    private var recordedRequests: [[ChatMessage]] = []
    private var activeCount = 0
    private var maxActive = 0
    let usage: LLMUsage?

    init(scripts: [[FakeLLMStep]] = [], usage: LLMUsage? = nil) {
        self.scripts = scripts
        self.usage = usage
    }

    var requests: [[ChatMessage]] {
        lock.lock()
        defer { lock.unlock() }
        return recordedRequests
    }

    var requestCount: Int {
        requests.count
    }

    var maxActiveCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return maxActive
    }

    func stream(messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
        lock.lock()
        recordedRequests.append(messages)
        activeCount += 1
        maxActive = max(maxActive, activeCount)
        let steps: [FakeLLMStep]
        if scripts.isEmpty {
            steps = []
        } else {
            steps = scripts.removeFirst()
        }
        lock.unlock()

        return AsyncThrowingStream { continuation in
            let task = Task {
                var didFinish = false
                func finishOnce(_ error: LLMClientError?) {
                    guard !didFinish else { return }
                    didFinish = true
                    self.lock.lock()
                    self.activeCount -= 1
                    self.lock.unlock()
                    if let error {
                        continuation.finish(throwing: error)
                    } else {
                        continuation.finish()
                    }
                }

                for step in steps {
                    if Task.isCancelled {
                        finishOnce(LLMClientError.cancelled)
                        return
                    }
                    switch step {
                    case .delta(let text):
                        continuation.yield(text)
                    case .wait(let gate):
                        await gate.wait()
                    case .fail(let error):
                        finishOnce(error)
                        return
                    }
                }
                if Task.isCancelled {
                    finishOnce(LLMClientError.cancelled)
                } else {
                    finishOnce(nil)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    func streamEvents(messages: [ChatMessage]) -> AsyncThrowingStream<LLMStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await delta in self.stream(messages: messages) {
                        continuation.yield(.delta(delta))
                    }
                    if let usage = self.usage {
                        continuation.yield(.usage(usage))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }
}

/// 测试辅助：轮询等待条件成立（带超时，避免无限等待）。
@MainActor
func waitUntilCondition(
    timeout: TimeInterval = 3.0,
    file: StaticString = #filePath,
    line: UInt = #line,
    _ condition: @MainActor () -> Bool
) async {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() {
        if Date() >= deadline {
            XCTFail("等待条件超时", file: file, line: line)
            return
        }
        try? await Task.sleep(nanoseconds: 1_000_000)
    }
}
