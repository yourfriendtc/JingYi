import Foundation
import NaturalLanguage

/// 语义向量提供者（docs/04 §5.4）。`NLSentenceEmbedder` 使用系统英文句向量；
/// 不可用时 `DisabledSemanticEmbedder` 让检索退回纯 BM25。
protocol SemanticEmbedder: Sendable {
    var identifier: String { get }
    var isAvailable: Bool { get }
    func embedding(for text: String) -> [Double]?
}

struct NLSentenceEmbedder: SemanticEmbedder {
    let identifier = "nl-sentence-english"

    var isAvailable: Bool {
        NLEmbedding.sentenceEmbedding(for: .english) != nil
    }

    func embedding(for text: String) -> [Double]? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let embedding = NLEmbedding.sentenceEmbedding(for: .english) else {
            return nil
        }
        return embedding.vector(for: trimmed)
    }
}

struct DisabledSemanticEmbedder: SemanticEmbedder {
    let identifier = "disabled"
    let isAvailable = false

    func embedding(for text: String) -> [Double]? {
        nil
    }
}

/// 英文句向量语义检索（docs/04 §5.4）：cosine 相似度、阈值 > 0.15、最多 12 条；
/// embedder 不可用或向量生成失败时安全返回空结果，不阻塞导入。
struct SemanticIndex: Sendable {
    struct Hit: Equatable, Sendable {
        let chunkID: String
        let score: Double
    }

    private struct Entry: Sendable {
        let chunkID: String
        let vector: [Double]
    }

    static let maxResults = 12
    static let minimumSimilarity = 0.15
    static let cacheAlgorithmVersion = EmbeddingCacheFile.currentAlgorithmVersion

    let identifier: String
    let isAvailable: Bool
    private let entries: [Entry]
    let cacheEntries: [String: CachedEmbedding]

    init(
        chunks: [KnowledgeChunk],
        embedder: SemanticEmbedder,
        cachedEmbeddings: [String: CachedEmbedding] = [:]
    ) {
        self.identifier = embedder.identifier
        guard embedder.isAvailable else {
            self.isAvailable = false
            self.entries = []
            self.cacheEntries = [:]
            return
        }

        var built: [Entry] = []
        var builtCache: [String: CachedEmbedding] = [:]
        for chunk in chunks {
            let text = Self.embeddingText(for: chunk)
            let hash = EmbeddingCacheFile.textHash(for: text)
            if let cached = cachedEmbeddings[chunk.id],
               cached.textHash == hash,
               !cached.vector.isEmpty {
                built.append(Entry(chunkID: chunk.id, vector: cached.vector))
                builtCache[chunk.id] = cached
                continue
            }
            guard let vector = embedder.embedding(for: text), !vector.isEmpty else { continue }
            built.append(Entry(chunkID: chunk.id, vector: vector))
            builtCache[chunk.id] = CachedEmbedding(textHash: hash, vector: vector)
        }
        self.isAvailable = true
        self.entries = built
        self.cacheEntries = builtCache
    }

    func search(query: String, embedder: SemanticEmbedder, limit: Int = 12) -> [Hit] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isAvailable, embedder.isAvailable, !entries.isEmpty, !trimmedQuery.isEmpty else {
            return []
        }
        guard let queryVector = embedder.embedding(for: trimmedQuery), !queryVector.isEmpty else {
            return []
        }

        var hits: [Hit] = []
        for entry in entries {
            let score = Self.cosineSimilarity(queryVector, entry.vector)
            if score > Self.minimumSimilarity {
                hits.append(Hit(chunkID: entry.chunkID, score: score))
            }
        }
        hits.sort { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            return lhs.chunkID < rhs.chunkID
        }
        let capped = max(0, min(limit, Self.maxResults))
        return Array(hits.prefix(capped))
    }

    /// QA：question + aliases + answerEn + answerZh；note：title + body。
    static func embeddingText(for chunk: KnowledgeChunk) -> String {
        let question = chunk.question?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !question.isEmpty {
            return [
                question,
                chunk.aliases.joined(separator: " "),
                chunk.answerEn ?? "",
                chunk.answerZh ?? ""
            ]
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        }
        let title = (chunk.itemTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
        let resolvedTitle = title.isEmpty ? chunk.documentTitle : title
        return [resolvedTitle, chunk.body]
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    static func cosineSimilarity(_ a: [Double], _ b: [Double]) -> Double {
        guard !a.isEmpty, a.count == b.count else { return 0 }
        var dot = 0.0
        var normA = 0.0
        var normB = 0.0
        for index in 0..<a.count {
            dot += a[index] * b[index]
            normA += a[index] * a[index]
            normB += b[index] * b[index]
        }
        guard normA > 0, normB > 0 else { return 0 }
        return dot / (sqrt(normA) * sqrt(normB))
    }
}
