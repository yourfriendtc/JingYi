import XCTest
@testable import JingYi

final class PreparedRetrieverTests: XCTestCase {

    private func sampleChunks() throws -> [KnowledgeChunk] {
        let data = try TestFixtures.data(named: "prepared-content.sample", extension: "json")
        return try KnowledgeImporter.importJSON(data: data).chunks
    }

    private func halfCoveredChunks() throws -> [KnowledgeChunk] {
        let data = try TestFixtures.data(named: "prepared-content.half-covered.sample", extension: "json")
        return try KnowledgeImporter.importJSON(data: data).chunks
    }

    private func makeLongNote(id: String, bodyLength: Int) -> KnowledgeChunk {
        makeTestChunk(
            id: id,
            documentTitle: "长文档",
            body: "needle " + String(repeating: "x", count: bodyLength)
        )
    }

    // MARK: - Fixtures

    func testSampleQueryReturnsBioQ12() throws {
        let retriever = PreparedRetriever(chunks: try sampleChunks(), embedder: DisabledSemanticEmbedder())
        XCTAssertFalse(retriever.isSemanticAvailable)

        let hits = retriever.retrieve(query: "What is the difference between mitosis and meiosis?")
        XCTAssertFalse(hits.isEmpty)
        XCTAssertEqual(hits.first?.chunk.id, "json/biology-midterm-sample/bio-q12")
        XCTAssertEqual(hits.first?.promptID, "P1")
        XCTAssertNotNil(hits.first?.lexicalScore)
        XCTAssertNil(hits.first?.semanticScore)
        XCTAssertTrue(hits.first?.renderedText?.contains("[P1]") ?? false)
        XCTAssertTrue(hits.first?.renderedText?.contains("TITLE: Mitosis vs. meiosis") ?? false)
    }

    func testAliasQueryAlsoReturnsBioQ12() throws {
        let retriever = PreparedRetriever(chunks: try sampleChunks(), embedder: DisabledSemanticEmbedder())
        let hits = retriever.retrieve(query: "How does meiosis differ from mitosis?")
        XCTAssertTrue(hits.contains(where: { $0.chunk.id == "json/biology-midterm-sample/bio-q12" }))
    }

    func testHalfCoveredFixtureQueryReturnsHalfQ1() throws {
        let retriever = PreparedRetriever(chunks: try halfCoveredChunks(), embedder: DisabledSemanticEmbedder())
        let hits = retriever.retrieve(query: "Why do cells need ATP, and how do they make most of it?")
        XCTAssertEqual(hits.first?.chunk.id, "json/half-covered-sample/half-q1")
        XCTAssertEqual(hits.first?.promptID, "P1")
    }

    // MARK: - Fusion / semantic

    func testRRFScoreFormula() {
        XCTAssertEqual(PreparedRetriever.rrfScore(lexicalRank: nil, semanticRank: nil), 0, accuracy: 0.0000001)
        XCTAssertEqual(PreparedRetriever.rrfScore(lexicalRank: 1, semanticRank: nil), 1.0 / 61.0, accuracy: 0.0000001)
        XCTAssertEqual(PreparedRetriever.rrfScore(lexicalRank: nil, semanticRank: 1), 1.0 / 61.0, accuracy: 0.0000001)
        XCTAssertEqual(PreparedRetriever.rrfScore(lexicalRank: 1, semanticRank: 1), 2.0 / 61.0, accuracy: 0.0000001)
        XCTAssertEqual(PreparedRetriever.rrfScore(lexicalRank: 2, semanticRank: 3), 1.0 / 62.0 + 1.0 / 63.0, accuracy: 0.0000001)
    }

    func testSemanticOnlyHitIsIncludedViaRRF() {
        let chunk = makeTestChunk(id: "sem", documentTitle: "Doc", body: "zzz")
        let embedder = FakeSemanticEmbedder(vectors: [
            "zzz": [1, 0],
            "unrelated": [1, 0]
        ])
        let retriever = PreparedRetriever(chunks: [chunk], embedder: embedder)
        XCTAssertTrue(retriever.isSemanticAvailable)

        let hits = retriever.retrieve(query: "unrelated")
        XCTAssertEqual(hits.map(\.chunk.id), ["sem"])
        XCTAssertNil(hits[0].lexicalScore)
        XCTAssertEqual(hits[0].semanticScore ?? 0, 1, accuracy: 0.0001)
        XCTAssertEqual(hits[0].promptID, "P1")
    }

    func testHybridRRFOrdersBothRankedChunkFirst() {
        let both = makeTestChunk(id: "c-both", question: "alpha", answerEn: "answer")
        let lex = makeTestChunk(id: "c-lex", question: "alpha beta", answerEn: "answer")
        let sem = makeTestChunk(id: "c-sem", question: "gamma", answerEn: "answer")
        let embedder = FakeSemanticEmbedder(vectors: [
            SemanticIndex.embeddingText(for: both): [1, 0],
            SemanticIndex.embeddingText(for: lex): [0, 1],
            SemanticIndex.embeddingText(for: sem): [1, 0],
            "alpha": [1, 0]
        ])
        let retriever = PreparedRetriever(chunks: [both, lex, sem], embedder: embedder)
        let hits = retriever.retrieve(query: "alpha")

        XCTAssertEqual(hits.first?.chunk.id, "c-both")
        XCTAssertNotNil(hits.first?.lexicalScore)
        XCTAssertNotNil(hits.first?.semanticScore)
        XCTAssertEqual(hits.first?.fusedScore ?? 0, 2.0 / 61.0, accuracy: 0.0000001)
        XCTAssertTrue(hits.contains(where: { $0.chunk.id == "c-lex" }))
        XCTAssertTrue(hits.contains(where: { $0.chunk.id == "c-sem" }))
    }

    func testSemanticUnavailableFallsBackToBM25() throws {
        let retriever = PreparedRetriever(chunks: try sampleChunks(), embedder: DisabledSemanticEmbedder())
        let hits = retriever.retrieve(query: "mitosis meiosis")
        XCTAssertFalse(hits.isEmpty)
        XCTAssertTrue(hits.allSatisfy { $0.semanticScore == nil })
        XCTAssertTrue(hits.allSatisfy { $0.lexicalScore != nil })
        XCTAssertTrue(hits.contains(where: { $0.chunk.id == "json/biology-midterm-sample/bio-q12" }))
    }

    // MARK: - Top K / budget / promptID / reproducibility

    func testTopKLimitsToEightAndAssignsSequentialPromptIDs() {
        let chunks = (0..<10).map { index in
            makeTestChunk(id: "chunk-\(index)", question: "common token \(index)", answerEn: "answer")
        }
        let retriever = PreparedRetriever(chunks: chunks, embedder: DisabledSemanticEmbedder())
        let hits = retriever.retrieve(query: "common")

        XCTAssertEqual(hits.count, 8)
        XCTAssertEqual(hits.map(\.promptID), ["P1", "P2", "P3", "P4", "P5", "P6", "P7", "P8"])
        XCTAssertEqual(Set(hits.map(\.chunk.id)).count, hits.count)
    }

    func testCandidateBudgetAndTruncation() {
        let chunks = (1...6).map { index in
            makeLongNote(id: "n\(index)", bodyLength: 2000)
        }
        let retriever = PreparedRetriever(chunks: chunks, embedder: DisabledSemanticEmbedder())
        let hits = retriever.retrieve(query: "needle")

        XCTAssertEqual(hits.count, 3)
        XCTAssertEqual(hits.map(\.promptID), ["P1", "P2", "P3"])
        for hit in hits {
            let text = hit.renderedText ?? ""
            XCTAssertEqual(text.count, PreparedRetriever.maxCandidateChars)
            XCTAssertTrue(text.hasSuffix(PreparedRetriever.truncationMarker))
        }
        let total = hits.reduce(0) { $0 + ($1.renderedText?.count ?? 0) } + 2 * max(0, hits.count - 1)
        XCTAssertLessThanOrEqual(total, PreparedRetriever.maxTotalChars)
    }

    func testFirstHugeCandidateIsStillKept() {
        let chunk = makeLongNote(id: "huge", bodyLength: 7000)
        let retriever = PreparedRetriever(chunks: [chunk], embedder: DisabledSemanticEmbedder())
        let hits = retriever.retrieve(query: "needle")

        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits[0].promptID, "P1")
        XCTAssertEqual(hits[0].renderedText?.count, PreparedRetriever.maxCandidateChars)
        XCTAssertTrue(hits[0].renderedText?.hasSuffix(PreparedRetriever.truncationMarker) ?? false)
    }

    func testResultsAreReproducibleAcrossRepeatedCalls() throws {
        let chunks = try sampleChunks()
        let retriever = PreparedRetriever(chunks: chunks, embedder: DisabledSemanticEmbedder())
        let query = "What is the difference between mitosis and meiosis?"

        let first = retriever.retrieve(query: query)
        let second = retriever.retrieve(query: query)
        let third = PreparedRetriever(chunks: chunks, embedder: DisabledSemanticEmbedder()).retrieve(query: query)

        XCTAssertFalse(first.isEmpty)
        for other in [second, third] {
            XCTAssertEqual(first.map(\.chunk.id), other.map(\.chunk.id))
            XCTAssertEqual(first.map(\.promptID), other.map(\.promptID))
            XCTAssertEqual(first.map(\.renderedText), other.map(\.renderedText))
            for (lhs, rhs) in zip(first, other) {
                XCTAssertEqual(lhs.fusedScore, rhs.fusedScore, accuracy: 0.0000001)
            }
        }
    }

    func testEmptyKnowledgeBaseAndEmptyQueryReturnEmpty() throws {
        let emptyRetriever = PreparedRetriever(chunks: [], embedder: DisabledSemanticEmbedder())
        XCTAssertTrue(emptyRetriever.retrieve(query: "mitosis").isEmpty)

        let retriever = PreparedRetriever(chunks: try sampleChunks(), embedder: DisabledSemanticEmbedder())
        XCTAssertTrue(retriever.retrieve(query: "").isEmpty)
        XCTAssertTrue(retriever.retrieve(query: "   \n ").isEmpty)
    }

    func testChineseAliasQueryHitsRetrievedChunkWithDisabledSemantic() {
        let aliasChunk = makeTestChunk(
            id: "zh-alias",
            question: "What is photosynthesis?",
            aliases: ["光合作用"],
            answerEn: "Photosynthesis converts light into chemical energy."
        )
        let otherChunk = makeTestChunk(
            id: "other",
            question: "What is sleep?",
            answerEn: "Sleep helps memory."
        )
        let retriever = PreparedRetriever(chunks: [aliasChunk, otherChunk], embedder: DisabledSemanticEmbedder())
        let hits = retriever.retrieve(query: "光合作用")
        XCTAssertTrue(hits.contains(where: { $0.chunk.id == "zh-alias" }))
        XCTAssertFalse(hits.contains(where: { $0.chunk.id == "other" }))
    }

    func testBM25AndSemanticRunInParallelAndFuseDeterministically() {
        let lex = makeTestChunk(id: "lex", question: "photosynthesis light", answerEn: "answer")
        let sem = makeTestChunk(id: "sem", question: "zzz", answerEn: "answer")
        let both = makeTestChunk(id: "both", question: "photosynthesis", answerEn: "answer")
        let embedder = FakeSemanticEmbedder(vectors: [
            SemanticIndex.embeddingText(for: lex): [0, 1],
            SemanticIndex.embeddingText(for: sem): [1, 0],
            SemanticIndex.embeddingText(for: both): [1, 0],
            "photosynthesis": [1, 0]
        ])
        let retriever = PreparedRetriever(chunks: [lex, sem, both], embedder: embedder)
        let first = retriever.retrieve(query: "photosynthesis", semanticQuery: "photosynthesis")
        let second = retriever.retrieve(query: "photosynthesis", semanticQuery: "photosynthesis")

        XCTAssertEqual(first.map(\.chunk.id), second.map(\.chunk.id))
        XCTAssertEqual(first.map(\.promptID), second.map(\.promptID))
        XCTAssertEqual(first.count, 3)
        XCTAssertLessThanOrEqual(first.count, PreparedRetriever.topK)
        XCTAssertEqual(first.first?.chunk.id, "both", "BM25 + 语义双命中排第一")
        XCTAssertNotNil(first.first?.lexicalScore)
        XCTAssertNotNil(first.first?.semanticScore)
        let totalChars = first.reduce(0) { $0 + ($1.renderedText?.count ?? 0) } + 2 * max(0, first.count - 1)
        XCTAssertLessThanOrEqual(totalChars, PreparedRetriever.maxTotalChars)
    }
}
