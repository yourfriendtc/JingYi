import Foundation

@MainActor
final class ParagraphAggregator {
    private let policy: AutoAnswerPolicy
    private let scheduler: SessionScheduling
    var onProposal: (@MainActor (AnswerProposal) -> Void)?
    /// 面试模式：陈述只保留字幕/历史，不进入 pending、不生成 statement 回答。
    var interviewMode: Bool = false

    private var pending: [CaptionSegment] = []
    private var pendingStartedAt: Date?
    private var flushToken: UUID?
    private var finalHistory: [CaptionSegment] = []
    private var seenFinalIDs: Set<UUID> = []

    private let maxHistoryCount = 200

    init(
        policy: AutoAnswerPolicy = AutoAnswerPolicy(),
        scheduler: SessionScheduling? = nil,
        onProposal: (@MainActor (AnswerProposal) -> Void)? = nil
    ) {
        self.policy = policy
        if let scheduler {
            self.scheduler = scheduler
        } else {
            self.scheduler = TaskSessionScheduler()
        }
        self.onProposal = onProposal
    }

    /// 接收一条 final 字幕。非 final、重复 id 会被忽略。
    func ingest(_ segment: CaptionSegment) {
        guard segment.isFinal else { return }
        guard !seenFinalIDs.contains(segment.id) else { return }
        seenFinalIDs.insert(segment.id)
        finalHistory.append(segment)
        if finalHistory.count > maxHistoryCount {
            finalHistory.removeFirst(finalHistory.count - maxHistoryCount)
        }

        if QuestionDetector.isQuestion(english: segment.english, chinese: segment.chinese) {
            emitQuestion(segment)
        } else if !interviewMode {
            handleStatement(segment)
        }
    }

    /// 接收协调器合并后的完整问句：强制按 question 处理（不再依赖二次问句判定）。
    func ingestMergedQuestion(_ segment: CaptionSegment) {
        guard segment.isFinal else { return }
        guard !seenFinalIDs.contains(segment.id) else { return }
        seenFinalIDs.insert(segment.id)
        finalHistory.append(segment)
        if finalHistory.count > maxHistoryCount {
            finalHistory.removeFirst(finalHistory.count - maxHistoryCount)
        }
        emitQuestion(segment)
    }

    /// 丢弃已短暂进入 pending / finalHistory 的回声片段，避免生成回答或污染上下文。
    func discardEchoSegments(where predicate: (CaptionSegment) -> Bool) {
        guard !pending.isEmpty || !finalHistory.isEmpty else { return }
        pending.removeAll(where: predicate)
        if pending.isEmpty {
            pendingStartedAt = nil
            cancelFlushTimer()
        }
        finalHistory.removeAll(where: predicate)
    }

    /// 切后台：取消计时器、丢弃未提交 pending，不补发旧回答。
    func suspend() {
        cancelFlushTimer()
        pending.removeAll()
        pendingStartedAt = nil
    }

    /// 会话重置：额外清空历史与已见 id。
    func reset() {
        cancelFlushTimer()
        pending.removeAll()
        pendingStartedAt = nil
        finalHistory.removeAll()
        seenFinalIDs.removeAll()
    }

    // MARK: - Question

    private func emitQuestion(_ question: CaptionSegment) {
        cancelFlushTimer()
        pending.removeAll()
        pendingStartedAt = nil

        // 统一上下文：总 context 最多 contextCount（默认 4）条，包含 pending 陈述。
        // pending 陈述本身已经是 final 并进入 finalHistory，因此直接取目标前最近 N 条 final 即可。
        let contextLimit = max(0, policy.contextCount)
        let context = Array(finalsBefore(question.id).suffix(contextLimit))

        onProposal?(
            AnswerProposal(
                kind: .question,
                targetEnglish: question.english.trimmingCharacters(in: .whitespacesAndNewlines),
                targetChinese: question.chinese.trimmingCharacters(in: .whitespacesAndNewlines),
                anchorCaptionIDs: [question.id],
                contextCaptionIDs: context.map(\.id)
            )
        )
    }

    // MARK: - Statement

    private func handleStatement(_ segment: CaptionSegment) {
        if pending.isEmpty {
            pendingStartedAt = scheduler.now()
        }
        pending.append(segment)
        cancelFlushTimer()

        if pendingCharCount > policy.maxParagraphChars {
            flushPendingStatement()
            return
        }

        let now = scheduler.now()
        let startedAt = pendingStartedAt ?? now
        let elapsed = now.timeIntervalSince(startedAt)
        if elapsed >= policy.maxParagraphDuration {
            flushPendingStatement()
            return
        }

        let remaining = max(0, policy.maxParagraphDuration - elapsed)
        let delay = min(policy.statementFlushDelay, remaining)
        scheduleFlushTimer(after: delay)
    }

    private var pendingCharCount: Int {
        pending.reduce(0) { $0 + $1.english.count + $1.chinese.count }
    }

    private func scheduleFlushTimer(after delay: TimeInterval) {
        flushToken = scheduler.schedule(after: delay) { [weak self] in
            self?.flushTimerFired()
        }
    }

    private func cancelFlushTimer() {
        guard let token = flushToken else { return }
        scheduler.cancel(token)
        flushToken = nil
    }

    private func flushTimerFired() {
        flushToken = nil
        guard !pending.isEmpty else { return }
        flushPendingStatement()
    }

    private func flushPendingStatement() {
        cancelFlushTimer()
        guard !pending.isEmpty else {
            pendingStartedAt = nil
            return
        }

        let items = pending
        pending.removeAll()
        pendingStartedAt = nil

        guard let firstAnchor = items.first else { return }
        let contextLimit = max(0, policy.contextCount)
        let context = finalsBefore(firstAnchor.id).suffix(contextLimit)
        let targetEnglish = items
            .map(\.english)
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let targetChinese = items
            .map(\.chinese)
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        onProposal?(
            AnswerProposal(
                kind: .statement,
                targetEnglish: targetEnglish,
                targetChinese: targetChinese,
                anchorCaptionIDs: items.map(\.id),
                contextCaptionIDs: context.map(\.id)
            )
        )
    }

    private func finalsBefore(_ id: UUID) -> [CaptionSegment] {
        guard let index = finalHistory.firstIndex(where: { $0.id == id }) else { return [] }
        return Array(finalHistory[..<index])
    }
}
