import Foundation

/// `ParagraphAggregator` 使用的可注入时钟/定时能力。
/// 生产环境使用 `TaskSessionScheduler`；测试使用手动调度器推进时间，不真实 sleep。
@MainActor
protocol SessionScheduling: AnyObject {
    func now() -> Date

    @discardableResult
    func schedule(after delay: TimeInterval, _ handler: @escaping @MainActor () -> Void) -> UUID

    func cancel(_ token: UUID)
}

@MainActor
final class TaskSessionScheduler: SessionScheduling {
    private var tasks: [UUID: Task<Void, Never>] = [:]

    func now() -> Date {
        Date()
    }

    @discardableResult
    func schedule(after delay: TimeInterval, _ handler: @escaping @MainActor () -> Void) -> UUID {
        let token = UUID()
        let nanoseconds = UInt64(max(0, delay) * 1_000_000_000)
        let task = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: nanoseconds)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            guard let self else { return }
            self.tasks.removeValue(forKey: token)
            handler()
        }
        tasks[token] = task
        return token
    }

    func cancel(_ token: UUID) {
        tasks[token]?.cancel()
        tasks.removeValue(forKey: token)
    }
}
