import Foundation

private final class PreparedRetrievalResultBox: @unchecked Sendable {
    private let lock = NSLock()
    private var lexical: [BM25Index.Hit] = []
    private var semantic: [SemanticIndex.Hit] = []

    func setLexical(_ hits: [BM25Index.Hit]) {
        lock.lock()
        lexical = hits
        lock.unlock()
    }

    func setSemantic(_ hits: [SemanticIndex.Hit]) {
        lock.lock()
        semantic = hits
        lock.unlock()
    }

    func values() -> ([BM25Index.Hit], [SemanticIndex.Hit]) {
        lock.lock()
        defer { lock.unlock() }
        return (lexical, semantic)
    }
}

/// 备课混合检索（docs/04 §5.4–5.5）：
/// BM25 top 12 + 英文句向量语义 top 12（不可用则只用 BM25）→ RRF 融合 → 稳定排序 top 8 →
/// 单候选 ≤1500 字符截断 + `…（已截断）` → 总字符预算 ≤6000 → promptID P1…P8。
struct PreparedRetriever: Sendable {
    static let topK = 8
    static let maxTotalChars = 6000
    static let maxCandidateChars = 1500
    static let rrfK = 60.0
    static let lexicalLimit = 12
    static let semanticLimit = 12
    static let truncationMarker = "…（已截断）"

    private struct Candidate {
        let chunk: KnowledgeChunk
        let fused: Double
        let lexical: Double?
        let semantic: Double?
    }

    private struct Selected {
        let chunk: KnowledgeChunk
        let fused: Double
        let lexical: Double?
        let semantic: Double?
        let promptID: String
        let renderedText: String
    }

    let chunkCount: Int
    private let chunksByID: [String: KnowledgeChunk]
    private let lexicalIndex: BM25Index
    private let semanticIndex: SemanticIndex
    private let embedder: SemanticEmbedder

    var isSemanticAvailable: Bool {
        semanticIndex.isAvailable && embedder.isAvailable
    }

    var embeddingCacheEntries: [String: CachedEmbedding] {
        semanticIndex.cacheEntries
    }

    init(
        chunks: [KnowledgeChunk],
        embedder: SemanticEmbedder = NLSentenceEmbedder(),
        cachedEmbeddings: [String: CachedEmbedding] = [:]
    ) {
        self.chunkCount = chunks.count
        var map: [String: KnowledgeChunk] = [:]
        for chunk in chunks {
            map[chunk.id] = chunk
        }
        self.chunksByID = map
        self.lexicalIndex = BM25Index(chunks: chunks)
        self.semanticIndex = SemanticIndex(
            chunks: chunks,
            embedder: embedder,
            cachedEmbeddings: cachedEmbeddings
        )
        self.embedder = embedder
    }

    /// `query` 用于 BM25（通常为英文 + 中文）；`semanticQuery` 用于英文句向量（空则回退 `query`）。
    func retrieve(query: String, semanticQuery: String? = nil) -> [KnowledgeHit] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty, chunkCount > 0 else { return [] }

        let semanticText: String = {
            let candidate = semanticQuery?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return candidate.isEmpty ? trimmedQuery : candidate
        }()

        let lexicalIndex = self.lexicalIndex
        let semanticIndex = self.semanticIndex
        let embedder = self.embedder
        let resultBox = PreparedRetrievalResultBox()
        let group = DispatchGroup()
        let queue = DispatchQueue.global(qos: .userInitiated)

        group.enter()
        queue.async {
            resultBox.setLexical(lexicalIndex.search(query: trimmedQuery, limit: Self.lexicalLimit))
            group.leave()
        }
        group.enter()
        queue.async {
            resultBox.setSemantic(semanticIndex.search(
                query: semanticText,
                embedder: embedder,
                limit: Self.semanticLimit
            ))
            group.leave()
        }
        group.wait()
        let (lexicalHits, semanticHits) = resultBox.values()

        var lexicalRanks: [String: Int] = [:]
        var lexicalScores: [String: Double] = [:]
        for (index, hit) in lexicalHits.enumerated() {
            lexicalRanks[hit.chunkID] = index + 1
            lexicalScores[hit.chunkID] = hit.score
        }
        var semanticRanks: [String: Int] = [:]
        var semanticScores: [String: Double] = [:]
        for (index, hit) in semanticHits.enumerated() {
            semanticRanks[hit.chunkID] = index + 1
            semanticScores[hit.chunkID] = hit.score
        }

        let allIDs = Set(lexicalRanks.keys).union(semanticRanks.keys)
        var candidates: [Candidate] = []
        candidates.reserveCapacity(allIDs.count)
        for id in allIDs {
            guard let chunk = chunksByID[id] else { continue }
            let fused = Self.rrfScore(lexicalRank: lexicalRanks[id], semanticRank: semanticRanks[id])
            candidates.append(Candidate(
                chunk: chunk,
                fused: fused,
                lexical: lexicalScores[id],
                semantic: semanticScores[id]
            ))
        }
        candidates.sort { lhs, rhs in
            if lhs.fused != rhs.fused {
                return lhs.fused > rhs.fused
            }
            return lhs.chunk.id < rhs.chunk.id
        }

        var selected: [Selected] = []
        var usedChars = 0
        for candidate in candidates.prefix(Self.topK) {
            let promptID = "P\(selected.count + 1)"
            let fullText = AnswerPromptBuilder.renderedCandidateText(for: candidate.chunk, promptID: promptID)
            var block = fullText
            if block.count > Self.maxCandidateChars {
                block = AnswerPromptBuilder.truncateWithMarker(block, limit: Self.maxCandidateChars)
            }

            if selected.isEmpty {
                if block.count > Self.maxTotalChars {
                    block = AnswerPromptBuilder.truncateWithMarker(block, limit: Self.maxTotalChars)
                }
                selected.append(Selected(
                    chunk: candidate.chunk,
                    fused: candidate.fused,
                    lexical: candidate.lexical,
                    semantic: candidate.semantic,
                    promptID: promptID,
                    renderedText: block
                ))
                usedChars = block.count
                continue
            }

            let addition = 2 + block.count
            if usedChars + addition <= Self.maxTotalChars {
                selected.append(Selected(
                    chunk: candidate.chunk,
                    fused: candidate.fused,
                    lexical: candidate.lexical,
                    semantic: candidate.semantic,
                    promptID: promptID,
                    renderedText: block
                ))
                usedChars += addition
            } else {
                break
            }
        }

        return selected.map { item in
            KnowledgeHit(
                chunk: item.chunk,
                fusedScore: item.fused,
                lexicalScore: item.lexical,
                semanticScore: item.semantic,
                promptID: item.promptID,
                renderedText: item.renderedText
            )
        }
    }

    static func rrfScore(lexicalRank: Int?, semanticRank: Int?) -> Double {
        var score = 0.0
        if let lexicalRank {
            score += 1.0 / (rrfK + Double(lexicalRank))
        }
        if let semanticRank {
            score += 1.0 / (rrfK + Double(semanticRank))
        }
        return score
    }
}
