import XCTest
@testable import JingYi

final class AnswerJobQueueTests: XCTestCase {

    private func makeJob(kind: AnswerKind, target: String) -> AnswerJob {
        AnswerJob(
            id: UUID(),
            kind: kind,
            targetEnglish: target,
            targetChinese: "中文 \(target)",
            context: [],
            anchorCaptionIDs: [],
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
    }

    func testQuestionJumpsAheadOfStatements() {
        var queue = AnswerJobQueue()
        let s1 = makeJob(kind: .statement, target: "s1")
        let s2 = makeJob(kind: .statement, target: "s2")
        let q1 = makeJob(kind: .question, target: "q1")

        XCTAssertTrue(queue.enqueue(s1).isEmpty)
        XCTAssertTrue(queue.enqueue(s2).isEmpty)
        XCTAssertTrue(queue.enqueue(q1).isEmpty)
        XCTAssertEqual(queue.pendingCount, 3)

        XCTAssertEqual(queue.dequeue()?.id, q1.id, "question 必须优先于 statement")
        XCTAssertEqual(queue.dequeue()?.id, s1.id, "statement 同类 FIFO")
        XCTAssertEqual(queue.dequeue()?.id, s2.id)
        XCTAssertNil(queue.dequeue())
    }

    func testFIFOWithinSameKind() {
        var queue = AnswerJobQueue()
        let q1 = makeJob(kind: .question, target: "q1")
        let q2 = makeJob(kind: .question, target: "q2")
        let q3 = makeJob(kind: .question, target: "q3")
        queue.enqueue(q1)
        queue.enqueue(q2)
        queue.enqueue(q3)

        XCTAssertEqual(queue.dequeue()?.id, q1.id)
        XCTAssertEqual(queue.dequeue()?.id, q2.id)
        XCTAssertEqual(queue.dequeue()?.id, q3.id)
    }

    func testPendingStatementsKeepOnlyTwoNewestAndReturnDroppedOldest() {
        var queue = AnswerJobQueue()
        let s1 = makeJob(kind: .statement, target: "s1")
        let s2 = makeJob(kind: .statement, target: "s2")
        let s3 = makeJob(kind: .statement, target: "s3")

        XCTAssertTrue(queue.enqueue(s1).isEmpty)
        XCTAssertTrue(queue.enqueue(s2).isEmpty)
        let dropped = queue.enqueue(s3)
        XCTAssertEqual(dropped.map(\.id), [s1.id], "超出 2 个时丢弃最旧 statement")
        XCTAssertEqual(queue.pendingStatementCount, 2)
        XCTAssertEqual(queue.pending.map(\.id), [s2.id, s3.id])

        let s4 = makeJob(kind: .statement, target: "s4")
        let droppedAgain = queue.enqueue(s4)
        XCTAssertEqual(droppedAgain.map(\.id), [s2.id])
        XCTAssertEqual(queue.pending.map(\.id), [s3.id, s4.id])
    }

    func testQuestionIsNeverDroppedWhenPendingOverflows() {
        var queue = AnswerJobQueue()
        let s1 = makeJob(kind: .statement, target: "s1")
        let s2 = makeJob(kind: .statement, target: "s2")
        let s3 = makeJob(kind: .statement, target: "s3")
        let q1 = makeJob(kind: .question, target: "q1")
        let q2 = makeJob(kind: .question, target: "q2")
        queue.enqueue(s1)
        queue.enqueue(s2)
        queue.enqueue(s3)
        XCTAssertTrue(queue.enqueue(q1).isEmpty)
        XCTAssertTrue(queue.enqueue(q2).isEmpty)

        XCTAssertEqual(queue.pendingQuestionCount, 2)
        XCTAssertEqual(queue.pendingStatementCount, 2)
        XCTAssertEqual(queue.dequeue()?.id, q1.id)
        XCTAssertEqual(queue.dequeue()?.id, q2.id)
        XCTAssertEqual(queue.dequeue()?.id, s2.id)
        XCTAssertEqual(queue.dequeue()?.id, s3.id)
    }

    func testDequeueReturnsNilWhenEmpty() {
        var queue = AnswerJobQueue()
        XCTAssertNil(queue.dequeue())
        XCTAssertEqual(queue.pendingCount, 0)
    }

    func testRemoveAllReturnsEveryPendingJob() {
        var queue = AnswerJobQueue()
        let s1 = makeJob(kind: .statement, target: "s1")
        let q1 = makeJob(kind: .question, target: "q1")
        queue.enqueue(s1)
        queue.enqueue(q1)

        let removed = queue.removeAll()
        XCTAssertEqual(Set(removed.map(\.id)), Set([s1.id, q1.id]))
        XCTAssertEqual(queue.pendingCount, 0)
    }

    func testRemovePendingStatementsKeepsQuestions() {
        var queue = AnswerJobQueue()
        let s1 = makeJob(kind: .statement, target: "s1")
        let s2 = makeJob(kind: .statement, target: "s2")
        let q1 = makeJob(kind: .question, target: "q1")
        queue.enqueue(s1)
        queue.enqueue(s2)
        queue.enqueue(q1)

        let removed = queue.removePendingStatements()
        XCTAssertEqual(Set(removed.map(\.id)), Set([s1.id, s2.id]))
        XCTAssertEqual(queue.pendingQuestionCount, 1)
        XCTAssertEqual(queue.pendingStatementCount, 0)
        XCTAssertEqual(queue.dequeue()?.id, q1.id)
    }
}
