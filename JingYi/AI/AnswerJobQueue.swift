import Foundation

/// 一个回答任务。`id` 与对应的 `AIAnswer.id` 相同，重试时复用。
struct AnswerJob: Sendable, Equatable {
    let id: UUID
    let kind: AnswerKind
    let targetEnglish: String
    let targetChinese: String
    let context: [ContextCaption]
    let anchorCaptionIDs: [UUID]
    let createdAt: Date

    init(
        id: UUID = UUID(),
        kind: AnswerKind,
        targetEnglish: String,
        targetChinese: String,
        context: [ContextCaption] = [],
        anchorCaptionIDs: [UUID] = [],
        createdAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.targetEnglish = targetEnglish
        self.targetChinese = targetChinese
        self.context = context
        self.anchorCaptionIDs = anchorCaptionIDs
        self.createdAt = createdAt
    }
}

/// 回答任务队列（纯值类型，docs/02 §5.5）。
/// - `question` 优先于 `statement`，同类 FIFO；
/// - pending `statement` 最多保留 `maxPendingStatements`（最新两个），超出丢弃最旧的（返回给调用方标 `.cancelled`）；
/// - `question` 永不丢弃；运行中的任务不在 `pending` 中（不抢占）。
struct AnswerJobQueue: Sendable {
    static let maxPendingStatements = 2

    private(set) var pending: [AnswerJob] = []

    var pendingCount: Int { pending.count }
    var pendingQuestionCount: Int { pending.filter { $0.kind == .question }.count }
    var pendingStatementCount: Int { pending.filter { $0.kind == .statement }.count }

    /// 入队；返回因超出 statement 上限而被丢弃的最旧 statement。
    @discardableResult
    mutating func enqueue(_ job: AnswerJob) -> [AnswerJob] {
        pending.append(job)
        guard job.kind == .statement else { return [] }
        var dropped: [AnswerJob] = []
        while pending.filter({ $0.kind == .statement }).count > Self.maxPendingStatements {
            guard let index = pending.firstIndex(where: { $0.kind == .statement }) else { break }
            dropped.append(pending.remove(at: index))
        }
        return dropped
    }

    /// `question` 优先（同类 FIFO）；没有 `question` 时取最早 `statement`。
    mutating func dequeue() -> AnswerJob? {
        if let index = pending.firstIndex(where: { $0.kind == .question }) {
            return pending.remove(at: index)
        }
        guard !pending.isEmpty else { return nil }
        return pending.removeFirst()
    }

    /// 切后台：取出所有未开始任务（question + statement）。
    mutating func removeAll() -> [AnswerJob] {
        let all = pending
        pending.removeAll()
        return all
    }

    /// 配置/鉴权错误：只清空未开始的陈述，问题任务保留（由 pipeline 快速失败提示）。
    mutating func removePendingStatements() -> [AnswerJob] {
        let statements = pending.filter { $0.kind == .statement }
        pending.removeAll { $0.kind == .statement }
        return statements
    }

    /// 取出满足条件的未开始任务（回声触发取消）。
    mutating func removePending(where predicate: (AnswerJob) -> Bool) -> [AnswerJob] {
        let removed = pending.filter(predicate)
        pending.removeAll(where: predicate)
        return removed
    }
}
