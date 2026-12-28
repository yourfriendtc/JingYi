import XCTest
@testable import JingYi

final class BM25IndexTests: XCTestCase {

    private func makeChunk(
        id: String,
        question: String? = nil,
        aliases: [String] = [],
        keywords: [String] = [],
        answerZh: String? = nil,
        answerEn: String? = nil,
        body: String = "",
        itemTitle: String? = nil,
        documentTitle: String = "测试文档"
    ) -> KnowledgeChunk {
        KnowledgeChunk(
            id: id,
            documentID: UUID(),
            documentTitle: documentTitle,
            itemTitle: itemTitle,
            question: question,
            aliases: aliases,
            keywords: keywords,
            answerZh: answerZh,
            answerEn: answerEn,
            body: body,
            order: 0
        )
    }

    func testExactQuestionRanksFirst() {
        let chunks = [
            makeChunk(
                id: "bio-q12",
                question: "What is the difference between mitosis and meiosis?",
                aliases: ["How are mitosis and meiosis different?"],
                keywords: ["cell division", "chromosomes"],
                answerZh: "有丝分裂产生体细胞；减数分裂产生生殖细胞。",
                answerEn: "Mitosis produces body cells; meiosis produces gametes.",
                body: "有丝分裂...",
                itemTitle: "Mitosis vs. meiosis"
            ),
            makeChunk(
                id: "bio-q13",
                question: "Why does sleep matter for memory?",
                aliases: ["How does sleep affect memory?"],
                keywords: ["memory consolidation"],
                answerZh: "睡眠帮助巩固记忆。",
                answerEn: "Sleep supports memory consolidation.",
                body: "睡眠...",
                itemTitle: "Sleep and memory"
            )
        ]

        let index = BM25Index(chunks: chunks)
        let hits = index.search(query: "What is the difference between mitosis and meiosis?")

        XCTAssertEqual(hits.first?.chunkID, "bio-q12")
        XCTAssertGreaterThan(hits.first?.score ?? 0, 0)
        XCTAssertFalse(hits.contains(where: { $0.chunkID == "bio-q13" }))
    }

    func testAliasAndKeywordBoostRanking() {
        let chunks = [
            makeChunk(id: "question", question: "alpha beta", answerEn: "answer"),
            makeChunk(id: "alias", question: "gamma delta", aliases: ["alpha beta"], answerEn: "answer"),
            makeChunk(id: "keyword", question: "gamma delta", keywords: ["alpha beta"], answerEn: "answer")
        ]
        let index = BM25Index(chunks: chunks)
        let hits = index.search(query: "alpha beta")

        XCTAssertEqual(hits.map(\.chunkID), ["question", "alias", "keyword"])
        XCTAssertGreaterThan(hits[0].score, hits[1].score)
        XCTAssertGreaterThan(hits[1].score, hits[2].score)
    }

    func testQuestionFieldWeightHigherThanBody() {
        let chunks = [
            makeChunk(id: "question", question: "photosynthesis", answerEn: "zzz"),
            makeChunk(id: "body", question: "zzz", answerEn: "photosynthesis")
        ]
        let index = BM25Index(chunks: chunks)
        let hits = index.search(query: "photosynthesis")

        XCTAssertEqual(hits.map(\.chunkID), ["question", "body"])
        XCTAssertGreaterThan(hits[0].score, hits[1].score)
    }

    func testChineseQueryMatchesChineseAnswer() {
        let chunks = [
            makeChunk(
                id: "bio-q12",
                question: "What is the difference between mitosis and meiosis?",
                answerZh: "有丝分裂产生两个体细胞；减数分裂产生四个生殖细胞。",
                answerEn: "Mitosis produces two body cells; meiosis produces four gametes."
            ),
            makeChunk(
                id: "bio-q13",
                question: "Why does sleep matter for memory?",
                answerZh: "睡眠帮助巩固记忆。",
                answerEn: "Sleep supports memory consolidation."
            )
        ]
        let index = BM25Index(chunks: chunks)
        let hits = index.search(query: "有丝分裂")

        XCTAssertTrue(hits.contains(where: { $0.chunkID == "bio-q12" }))
        XCTAssertFalse(hits.contains(where: { $0.chunkID == "bio-q13" }))
    }

    func testReturnsAtMostTwelveAndExcludesZeroScores() {
        let chunks = (0..<15).map { index in
            makeChunk(id: "chunk-\(index)", question: "common token \(index)", answerEn: "answer")
        }
        let index = BM25Index(chunks: chunks)

        let hits = index.search(query: "common")
        XCTAssertEqual(hits.count, 12)
        XCTAssertTrue(hits.allSatisfy { $0.score > 0 })

        XCTAssertTrue(index.search(query: "unrelatedword").isEmpty)
        XCTAssertTrue(index.search(query: "common", limit: 5).count == 5)
    }

    func testDeterministicTieBreakByChunkID() {
        let chunks = [
            makeChunk(id: "b", question: "same text", answerEn: "answer"),
            makeChunk(id: "a", question: "same text", answerEn: "answer")
        ]
        let index = BM25Index(chunks: chunks)

        let first = index.search(query: "same text")
        let second = index.search(query: "same text")
        XCTAssertEqual(first.map(\.chunkID), ["a", "b"])
        XCTAssertEqual(first, second)
        XCTAssertEqual(first[0].score, first[1].score, accuracy: 0.0001)
    }

    func testEmptyIndexAndEmptyQueryReturnEmpty() {
        XCTAssertTrue(BM25Index(chunks: []).search(query: "anything").isEmpty)
        let index = BM25Index(chunks: [makeChunk(id: "a", question: "alpha")])
        XCTAssertTrue(index.search(query: "   ").isEmpty)
        XCTAssertTrue(index.search(query: "").isEmpty)
    }
}
