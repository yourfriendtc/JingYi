import XCTest
@testable import JingYi

@MainActor
final class ParagraphAggregatorTests: XCTestCase {

    private var scheduler = ManualSessionScheduler()
    private var proposals: [AnswerProposal] = []
    private lazy var aggregator: ParagraphAggregator = ParagraphAggregator(
        scheduler: scheduler
    ) { [weak self] proposal in
        self?.proposals.append(proposal)
    }

    private func makeSegment(
        id: UUID = UUID(),
        english: String,
        chinese: String = "",
        isFinal: Bool = true
    ) -> CaptionSegment {
        let now = scheduler.now()
        return CaptionSegment(
            id: id,
            english: english,
            chinese: chinese,
            isFinal: isFinal,
            createdAt: now,
            updatedAt: now
        )
    }

    private func makeAggregator(policy: AutoAnswerPolicy) -> ParagraphAggregator {
        let manual = ManualSessionScheduler()
        scheduler = manual
        proposals = []
        return ParagraphAggregator(policy: policy, scheduler: manual) { [weak self] proposal in
            self?.proposals.append(proposal)
        }
    }

    // MARK: - 问句

    func testQuestionIsEmittedImmediately() {
        let id = UUID()
        let question = makeSegment(
            id: id,
            english: "Why does sleep matter for memory?",
            chinese: "为什么睡眠对记忆很重要？"
        )
        aggregator.ingest(question)

        XCTAssertEqual(proposals.count, 1)
        let proposal = proposals[0]
        XCTAssertEqual(proposal.kind, .question)
        XCTAssertEqual(proposal.targetEnglish, "Why does sleep matter for memory?")
        XCTAssertEqual(proposal.targetChinese, "为什么睡眠对记忆很重要？")
        XCTAssertEqual(proposal.anchorCaptionIDs, [id])
        XCTAssertEqual(proposal.contextCaptionIDs, [])
        XCTAssertEqual(scheduler.pendingCount, 0)

        // 问句不会因为推进时间再产生陈述回答
        scheduler.advance(by: 10)
        XCTAssertEqual(proposals.count, 1)
    }

    func testQuestionWithoutPunctuationIsImmediate() {
        aggregator.ingest(makeSegment(english: "how do plants make food", chinese: "植物如何制造食物"))
        XCTAssertEqual(proposals.count, 1)
        XCTAssertEqual(proposals[0].kind, .question)
        XCTAssertEqual(scheduler.pendingCount, 0)
    }

    func testStatementWithoutQuestionMarkWaits() {
        aggregator.ingest(makeSegment(
            english: "Mitochondria are the powerhouses of the cell.",
            chinese: "线粒体是细胞的能量工厂。"
        ))
        XCTAssertEqual(proposals.count, 0)
        XCTAssertEqual(scheduler.pendingCount, 1)
    }

    // MARK: - 陈述 2.2s 停顿

    func testStatementFlushedAfterFlushDelay() {
        let id = UUID()
        aggregator.ingest(makeSegment(
            id: id,
            english: "Photosynthesis converts light energy into chemical energy.",
            chinese: "光合作用把光能转化为化学能。"
        ))
        XCTAssertEqual(proposals.count, 0)
        XCTAssertEqual(scheduler.scheduledDelays.count, 1)
        XCTAssertEqual(scheduler.scheduledDelays[0], 2.2, accuracy: 0.0001)

        scheduler.advance(by: 2.1)
        XCTAssertEqual(proposals.count, 0)

        scheduler.advance(by: 0.2)
        XCTAssertEqual(proposals.count, 1)
        let proposal = proposals[0]
        XCTAssertEqual(proposal.kind, .statement)
        XCTAssertEqual(proposal.targetEnglish, "Photosynthesis converts light energy into chemical energy.")
        XCTAssertEqual(proposal.targetChinese, "光合作用把光能转化为化学能。")
        XCTAssertEqual(proposal.anchorCaptionIDs, [id])
        XCTAssertEqual(proposal.contextCaptionIDs, [])
        XCTAssertEqual(scheduler.pendingCount, 0)
    }

    func testConsecutiveFinalsResetTimerAndMergeParagraph() {
        let first = makeSegment(english: "Photosynthesis converts light energy into chemical energy.", chinese: "光合作用把光能转化为化学能。")
        let second = makeSegment(english: "It happens in the chloroplast.", chinese: "它发生在叶绿体中。")

        aggregator.ingest(first)
        scheduler.advance(by: 1.5)
        aggregator.ingest(second)

        // 新 final 重置计时器：距第一条 2.5s 时仍不应 flush
        scheduler.advance(by: 1.0)
        XCTAssertEqual(proposals.count, 0)

        scheduler.advance(by: 1.3)
        XCTAssertEqual(proposals.count, 1)
        let proposal = proposals[0]
        XCTAssertEqual(proposal.kind, .statement)
        XCTAssertEqual(proposal.targetEnglish, "Photosynthesis converts light energy into chemical energy.\nIt happens in the chloroplast.")
        XCTAssertEqual(proposal.targetChinese, "光合作用把光能转化为化学能。\n它发生在叶绿体中。")
        XCTAssertEqual(proposal.anchorCaptionIDs, [first.id, second.id])
        XCTAssertEqual(scheduler.scheduledDelays.count, 2)
        XCTAssertEqual(scheduler.scheduledDelays[0], 2.2, accuracy: 0.0001)
        XCTAssertEqual(scheduler.scheduledDelays[1], 2.2, accuracy: 0.0001)
    }

    // MARK: - 强制成段

    func testMaxParagraphDurationForcesFlushAt25Seconds() {
        aggregator.ingest(makeSegment(english: "Sentence 0.", chinese: "句子 0。"))
        var lastDelay: TimeInterval?
        for index in 1..<25 {
            scheduler.advance(by: 1.0)
            XCTAssertEqual(proposals.count, 0, "应在 25 秒前保持 pending，index=\(index)")
            aggregator.ingest(makeSegment(english: "Sentence \(index).", chinese: "句子 \(index)。"))
            lastDelay = scheduler.scheduledDelays.last
        }
        // 第 25 条（t=24s）后的等待时间应被 25s 硬上限截短为 1.0s
        XCTAssertEqual(lastDelay ?? -1, 1.0, accuracy: 0.0001)

        scheduler.advance(by: 1.0)
        XCTAssertEqual(proposals.count, 1)
        let proposal = proposals[0]
        XCTAssertEqual(proposal.kind, .statement)
        XCTAssertEqual(proposal.anchorCaptionIDs.count, 25)
        XCTAssertTrue(proposal.targetEnglish.hasPrefix("Sentence 0.\nSentence 1."))
        XCTAssertTrue(proposal.targetEnglish.hasSuffix("Sentence 24."))
    }

    func testMaxParagraphCharsForcesFlush() {
        let policy = AutoAnswerPolicy(
            statementFlushDelay: 2.2,
            maxParagraphDuration: 25,
            maxParagraphChars: 20,
            contextCount: 4
        )
        aggregator = makeAggregator(policy: policy)

        let first = makeSegment(english: "1234567890", chinese: "1234567890") // 20 chars, not > 20
        aggregator.ingest(first)
        XCTAssertEqual(proposals.count, 0)

        let second = makeSegment(english: "x", chinese: "") // 21 chars > 20
        aggregator.ingest(second)

        XCTAssertEqual(proposals.count, 1)
        let proposal = proposals[0]
        XCTAssertEqual(proposal.kind, .statement)
        XCTAssertEqual(proposal.anchorCaptionIDs, [first.id, second.id])
        XCTAssertEqual(proposal.targetEnglish, "1234567890\nx")
        XCTAssertEqual(scheduler.pendingCount, 0)

        scheduler.advance(by: 5)
        XCTAssertEqual(proposals.count, 1)
    }

    // MARK: - 问句与 pending 的关系

    func testPendingStatementsBecomeQuestionContextAndAreNotAnsweredSeparately() {
        let first = makeSegment(english: "Sleep supports memory consolidation.", chinese: "睡眠帮助巩固记忆。")
        let second = makeSegment(english: "The hippocampus replays patterns.", chinese: "海马体会重放活动模式。")
        let questionID = UUID()
        let question = makeSegment(
            id: questionID,
            english: "So why does the brain replay these patterns at night?",
            chinese: "那么为什么大脑会在夜间重放这些模式呢？"
        )

        aggregator.ingest(first)
        scheduler.advance(by: 1.0)
        aggregator.ingest(second)
        XCTAssertEqual(scheduler.pendingCount, 1)

        aggregator.ingest(question)

        XCTAssertEqual(proposals.count, 1)
        let proposal = proposals[0]
        XCTAssertEqual(proposal.kind, .question)
        XCTAssertEqual(proposal.anchorCaptionIDs, [questionID])
        XCTAssertEqual(proposal.targetEnglish, "So why does the brain replay these patterns at night?")
        XCTAssertEqual(proposal.contextCaptionIDs, [first.id, second.id])
        XCTAssertEqual(scheduler.pendingCount, 0)

        // 不再单独为 pending 生成 statement
        scheduler.advance(by: 5)
        XCTAssertEqual(proposals.count, 1)
    }

    func testQuestionContextIsCappedAtFourIncludingPending() {
        // 5 条已各自成段的更早 final
        var flushed: [UUID] = []
        for index in 0..<5 {
            let segment = makeSegment(english: "Earlier statement \(index).", chinese: "更早陈述 \(index)。")
            flushed.append(segment.id)
            aggregator.ingest(segment)
            scheduler.advance(by: 2.2)
        }
        XCTAssertEqual(proposals.count, 5)
        proposals.removeAll()

        let pendingA = makeSegment(english: "Pending A.", chinese: "待定 A。")
        let pendingB = makeSegment(english: "Pending B.", chinese: "待定 B。")
        aggregator.ingest(pendingA)
        aggregator.ingest(pendingB)

        let questionID = UUID()
        aggregator.ingest(makeSegment(id: questionID, english: "What is ATP?", chinese: "什么是 ATP？"))

        XCTAssertEqual(proposals.count, 1)
        let proposal = proposals[0]
        XCTAssertEqual(proposal.kind, .question)
        XCTAssertEqual(proposal.anchorCaptionIDs, [questionID])
        // 统一上下文：总 context 最多 4 条，包含 pending（不再「4 条更早 final + pending」）。
        XCTAssertEqual(proposal.contextCaptionIDs.count, 4)
        XCTAssertEqual(proposal.contextCaptionIDs, [flushed[3], flushed[4], pendingA.id, pendingB.id])
    }

    func testQuestionContextIncludesPendingWithinFourWhenEarlierFinalsExist() {
        var flushed: [UUID] = []
        for index in 0..<3 {
            let segment = makeSegment(english: "Earlier statement \(index).", chinese: "更早陈述 \(index)。")
            flushed.append(segment.id)
            aggregator.ingest(segment)
            scheduler.advance(by: 2.2)
        }
        proposals.removeAll()

        let pendingA = makeSegment(english: "Pending A.", chinese: "待定 A。")
        let pendingB = makeSegment(english: "Pending B.", chinese: "待定 B。")
        let pendingC = makeSegment(english: "Pending C.", chinese: "待定 C。")
        aggregator.ingest(pendingA)
        aggregator.ingest(pendingB)
        aggregator.ingest(pendingC)

        aggregator.ingest(makeSegment(english: "Why does that happen?", chinese: "为什么会这样？"))

        XCTAssertEqual(proposals.count, 1)
        XCTAssertEqual(Array(proposals[0].contextCaptionIDs), [flushed[2], pendingA.id, pendingB.id, pendingC.id])
    }

    func testStatementContextUsesRecentFourEarlierFinals() {
        var earlierIDs: [UUID] = []
        for index in 0..<5 {
            let segment = makeSegment(english: "Earlier \(index).", chinese: "更早 \(index)。")
            earlierIDs.append(segment.id)
            aggregator.ingest(segment)
            scheduler.advance(by: 2.2)
        }
        proposals.removeAll()

        let target = makeSegment(english: "Target statement.", chinese: "目标陈述。")
        aggregator.ingest(target)
        scheduler.advance(by: 2.2)

        XCTAssertEqual(proposals.count, 1)
        XCTAssertEqual(proposals[0].kind, .statement)
        XCTAssertEqual(proposals[0].anchorCaptionIDs, [target.id])
        XCTAssertEqual(proposals[0].contextCaptionIDs, Array(earlierIDs.suffix(4)))
    }

    // MARK: - 去重 / 非 final / suspend / reset

    func testDuplicateFinalIDIsIgnored() {
        let segment = makeSegment(english: "A normal statement.", chinese: "一个普通陈述。")
        aggregator.ingest(segment)
        scheduler.advance(by: 2.2)
        XCTAssertEqual(proposals.count, 1)

        aggregator.ingest(segment) // 重复投递同一 id
        XCTAssertEqual(scheduler.pendingCount, 0)
        scheduler.advance(by: 5)
        XCTAssertEqual(proposals.count, 1)
    }

    func testNonFinalCaptionIsIgnored() {
        aggregator.ingest(makeSegment(english: "This is partial", chinese: "这是中间结果", isFinal: false))
        XCTAssertEqual(proposals.count, 0)
        XCTAssertEqual(scheduler.pendingCount, 0)
        scheduler.advance(by: 5)
        XCTAssertEqual(proposals.count, 0)
    }

    func testSuspendDropsPendingAndCancelsTimer() {
        aggregator.ingest(makeSegment(english: "Pending before background.", chinese: "切后台前的待定陈述。"))
        XCTAssertEqual(scheduler.pendingCount, 1)

        aggregator.suspend()
        XCTAssertEqual(scheduler.pendingCount, 0)

        scheduler.advance(by: 5)
        XCTAssertEqual(proposals.count, 0)

        // 回到前台后的新陈述正常计时回答
        let fresh = makeSegment(english: "Fresh statement after resume.", chinese: "恢复后的新陈述。")
        aggregator.ingest(fresh)
        scheduler.advance(by: 2.2)
        XCTAssertEqual(proposals.count, 1)
        XCTAssertEqual(proposals[0].targetEnglish, "Fresh statement after resume.")
        XCTAssertEqual(proposals[0].anchorCaptionIDs, [fresh.id])
    }

    func testResetClearsPendingHistoryAndSeenIDs() {
        let old = makeSegment(english: "Old pending statement.", chinese: "旧的待定陈述。")
        aggregator.ingest(old)
        aggregator.reset()
        XCTAssertEqual(scheduler.pendingCount, 0)
        scheduler.advance(by: 5)
        XCTAssertEqual(proposals.count, 0)

        // reset 后相同 id 可重新 ingest，且历史上下文为空
        aggregator.ingest(old)
        scheduler.advance(by: 2.2)
        XCTAssertEqual(proposals.count, 1)
        XCTAssertEqual(proposals[0].contextCaptionIDs, [])
    }

    func testQuestionWithEmptyChineseStillEmitted() {
        let id = UUID()
        aggregator.ingest(makeSegment(id: id, english: "What is ATP?", chinese: ""))
        XCTAssertEqual(proposals.count, 1)
        XCTAssertEqual(proposals[0].kind, .question)
        XCTAssertEqual(proposals[0].targetChinese, "")
    }

    func testInterviewModeSkipsStatementProposalButKeepsHistoryAsQuestionContext() {
        let manual = ManualSessionScheduler()
        scheduler = manual
        proposals = []
        let interviewAggregator = ParagraphAggregator(policy: AutoAnswerPolicy(), scheduler: manual) { [weak self] proposal in
            self?.proposals.append(proposal)
        }
        interviewAggregator.interviewMode = true

        let statementID = UUID()
        interviewAggregator.ingest(makeSegment(
            id: statementID,
            english: "Sleep supports memory consolidation.",
            chinese: "睡眠帮助巩固记忆。"
        ))
        XCTAssertTrue(proposals.isEmpty)
        XCTAssertEqual(manual.pendingCount, 0)
        manual.advance(by: 10)
        XCTAssertTrue(proposals.isEmpty, "面试模式陈述不生成回答")

        interviewAggregator.ingest(makeSegment(
            id: UUID(),
            english: "Why does sleep matter for memory?",
            chinese: "为什么睡眠对记忆很重要？"
        ))
        XCTAssertEqual(proposals.count, 1)
        XCTAssertEqual(proposals[0].kind, .question)
        XCTAssertEqual(proposals[0].contextCaptionIDs, [statementID], "陈述仍保留为问句上下文")
    }

    func testIngestMergedQuestionEmitsQuestionWithPriorContext() {
        let statementID = UUID()
        aggregator.ingest(makeSegment(
            id: statementID,
            english: "Sleep supports memory consolidation.",
            chinese: "睡眠帮助巩固记忆。"
        ))
        XCTAssertTrue(proposals.isEmpty)
        XCTAssertEqual(scheduler.pendingCount, 1)

        let mergedID = UUID()
        let mergedEnglish = "Can you explain the difference between mitosis and meiosis?"
        let mergedChinese = "你能解释有丝分裂和减数分裂的区别吗？"
        aggregator.ingestMergedQuestion(makeSegment(
            id: mergedID,
            english: mergedEnglish,
            chinese: mergedChinese
        ))

        XCTAssertEqual(proposals.count, 1)
        XCTAssertEqual(proposals[0].kind, .question)
        XCTAssertEqual(proposals[0].targetEnglish, mergedEnglish)
        XCTAssertEqual(proposals[0].targetChinese, mergedChinese)
        XCTAssertEqual(proposals[0].anchorCaptionIDs, [mergedID])
        XCTAssertEqual(proposals[0].contextCaptionIDs, [statementID])
        XCTAssertEqual(scheduler.pendingCount, 0)

        scheduler.advance(by: 5)
        XCTAssertEqual(proposals.count, 1, "合并问句完成后 pending 陈述不再单独成段")
    }
}
