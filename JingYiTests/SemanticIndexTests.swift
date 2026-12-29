import XCTest
@testable import JingYi

final class SemanticIndexTests: XCTestCase {

    func testCosineSimilarityKnownVectorsAndEdgeCases() {
        XCTAssertEqual(SemanticIndex.cosineSimilarity([1, 0], [1, 0]), 1, accuracy: 0.0001)
        XCTAssertEqual(SemanticIndex.cosineSimilarity([1, 0], [0, 1]), 0, accuracy: 0.0001)
        XCTAssertEqual(SemanticIndex.cosineSimilarity([1, 0], [-1, 0]), -1, accuracy: 0.0001)
        XCTAssertEqual(SemanticIndex.cosineSimilarity([0, 0], [1, 0]), 0, accuracy: 0.0001)
        XCTAssertEqual(SemanticIndex.cosineSimilarity([1], [1, 0]), 0, accuracy: 0.0001)
        XCTAssertEqual(SemanticIndex.cosineSimilarity([], []), 0, accuracy: 0.0001)
        XCTAssertEqual(SemanticIndex.cosineSimilarity([3, 4], [3, 4]), 1, accuracy: 0.0001)
    }

    func testDisabledEmbedderProducesUnavailableIndexAndNoResults() {
        let chunk = makeTestChunk(id: "c1", question: "alpha", answerEn: "alpha answer")
        let embedder = DisabledSemanticEmbedder()
        let index = SemanticIndex(chunks: [chunk], embedder: embedder)

        XCTAssertFalse(index.isAvailable)
        XCTAssertEqual(index.identifier, "disabled")
        XCTAssertTrue(index.search(query: "alpha", embedder: embedder).isEmpty)
    }

    func testFakeEmbedderRanksByCosineAndAppliesThreshold() {
        let c1 = makeTestChunk(id: "c1", question: "alpha", answerEn: "answer")
        let c2 = makeTestChunk(id: "c2", body: "beta")
        let c3 = makeTestChunk(id: "c3", body: "gamma")
        let c4 = makeTestChunk(id: "c4", body: "delta")

        let embedder = FakeSemanticEmbedder(vectors: [
            "alpha": [1, 0],
            "beta": [0.2, 0.98],
            "gamma": [0, 1],
            "delta": [0.1, 0.995],
            "query": [1, 0]
        ])
        let index = SemanticIndex(chunks: [c1, c2, c3, c4], embedder: embedder)

        XCTAssertTrue(index.isAvailable)
        XCTAssertEqual(index.identifier, "fake-semantic")

        let hits = index.search(query: "query", embedder: embedder)
        XCTAssertEqual(hits.map(\.chunkID), ["c1", "c2"])
        XCTAssertEqual(hits[0].score, 1, accuracy: 0.0001)
        XCTAssertGreaterThan(hits[1].score, 0.15)
        XCTAssertFalse(hits.contains(where: { $0.chunkID == "c3" }))
        XCTAssertFalse(hits.contains(where: { $0.chunkID == "c4" }), "cosine 0.1 低于 0.15 阈值")

        XCTAssertEqual(index.search(query: "query", embedder: embedder, limit: 1).map(\.chunkID), ["c1"])
        XCTAssertTrue(index.search(query: "   ", embedder: embedder).isEmpty)
    }

    func testSkipsChunksWhoseEmbeddingFails() {
        let c1 = makeTestChunk(id: "c1", question: "alpha", answerEn: "answer")
        let c2 = makeTestChunk(id: "c2", body: "unmapped")
        let embedder = FakeSemanticEmbedder(vectors: [
            "alpha": [1, 0],
            "query": [1, 0]
        ])
        let index = SemanticIndex(chunks: [c1, c2], embedder: embedder)

        XCTAssertTrue(index.isAvailable)
        let hits = index.search(query: "query", embedder: embedder)
        XCTAssertEqual(hits.map(\.chunkID), ["c1"])
    }

    func testEmbeddingTextForQAAndNote() {
        let qa = makeTestChunk(
            id: "qa",
            itemTitle: "QA title",
            question: "What is ATP?",
            aliases: ["What does ATP stand for?"],
            answerZh: "ATP 是能量货币。",
            answerEn: "ATP is the energy currency."
        )
        let qaText = SemanticIndex.embeddingText(for: qa)
        XCTAssertTrue(qaText.contains("What is ATP?"))
        XCTAssertTrue(qaText.contains("What does ATP stand for?"))
        XCTAssertTrue(qaText.contains("ATP is the energy currency."))
        XCTAssertTrue(qaText.contains("ATP 是能量货币。"))

        let note = makeTestChunk(
            id: "note",
            documentTitle: "讲义",
            itemTitle: "Sleep",
            body: "Sleep supports memory consolidation."
        )
        let noteText = SemanticIndex.embeddingText(for: note)
        XCTAssertTrue(noteText.contains("Sleep"))
        XCTAssertTrue(noteText.contains("Sleep supports memory consolidation."))
        XCTAssertFalse(noteText.contains("讲义"))

        let noteWithoutItemTitle = makeTestChunk(id: "note2", documentTitle: "讲义", body: "Body text")
        XCTAssertTrue(SemanticIndex.embeddingText(for: noteWithoutItemTitle).contains("讲义"))
    }

    func testNLSentenceEmbedderEmptyTextIsNil() {
        let embedder = NLSentenceEmbedder()
        XCTAssertFalse(embedder.identifier.isEmpty)
        XCTAssertNil(embedder.embedding(for: ""))
        XCTAssertNil(embedder.embedding(for: "   \n "))
    }

    func testCachedEmbeddingsReusedWhenTextHashMatchesAndInvalidatedOnMismatch() {
        let chunk = makeTestChunk(id: "c1", question: "alpha", answerEn: "answer")
        let counter = EmbeddingTestCounter()
        let embedder = CountingTestEmbedder(counter: counter)
        let first = SemanticIndex(chunks: [chunk], embedder: embedder)
        XCTAssertTrue(first.isAvailable)
        XCTAssertEqual(counter.count, 1)
        XCTAssertNotNil(first.cacheEntries["c1"])

        counter.reset()
        let cached = SemanticIndex(chunks: [chunk], embedder: embedder, cachedEmbeddings: first.cacheEntries)
        XCTAssertTrue(cached.isAvailable)
        XCTAssertEqual(counter.count, 0, "文本 hash 匹配时必须复用缓存向量")
        XCTAssertEqual(cached.search(query: "alpha", embedder: embedder).map(\.chunkID), ["c1"])

        counter.reset()
        let stale = first.cacheEntries.mapValues { CachedEmbedding(textHash: "stale", vector: $0.vector) }
        _ = SemanticIndex(chunks: [chunk], embedder: embedder, cachedEmbeddings: stale)
        XCTAssertEqual(counter.count, 1, "textHash 不匹配必须重建")
    }
}

private final class EmbeddingTestCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func increment() {
        lock.lock()
        value += 1
        lock.unlock()
    }

    func reset() {
        lock.lock()
        value = 0
        lock.unlock()
    }
}

private struct CountingTestEmbedder: SemanticEmbedder {
    let identifier = "counting-test"
    let isAvailable = true
    let counter: EmbeddingTestCounter

    func embedding(for text: String) -> [Double]? {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        counter.increment()
        return [1, 0]
    }
}
