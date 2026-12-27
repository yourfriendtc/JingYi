import Foundation
@testable import JingYi

/// 测试用可控时钟/调度器：不真实等待，通过 `advance(by:)` 推进时间并触发到期回调。
@MainActor
final class ManualSessionScheduler: SessionScheduling {
    private struct Entry {
        let token: UUID
        let due: Date
        let handler: @MainActor () -> Void
    }

    private var currentTime: Date
    private var entries: [Entry] = []
    private(set) var scheduledDelays: [TimeInterval] = []

    init(start: Date = Date(timeIntervalSince1970: 1_700_000_000)) {
        self.currentTime = start
    }

    var pendingCount: Int {
        entries.count
    }

    func now() -> Date {
        currentTime
    }

    @discardableResult
    func schedule(after delay: TimeInterval, _ handler: @escaping @MainActor () -> Void) -> UUID {
        let token = UUID()
        scheduledDelays.append(delay)
        entries.append(Entry(token: token, due: currentTime.addingTimeInterval(delay), handler: handler))
        return token
    }

    func cancel(_ token: UUID) {
        entries.removeAll { $0.token == token }
    }

    func advance(by interval: TimeInterval) {
        currentTime = currentTime.addingTimeInterval(interval)
        fireDueEntries()
    }

    private func fireDueEntries() {
        while true {
            var nextIndex: Int?
            for (index, entry) in entries.enumerated() where entry.due <= currentTime {
                if let existingIndex = nextIndex {
                    if entry.due < entries[existingIndex].due {
                        nextIndex = index
                    }
                } else {
                    nextIndex = index
                }
            }
            guard let index = nextIndex else { break }
            let entry = entries.remove(at: index)
            entry.handler()
        }
    }
}
