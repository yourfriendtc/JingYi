import Foundation

/// 单个 chunk 的语义向量缓存条目（textHash 校验文本一致性）。
struct CachedEmbedding: Codable, Equatable, Sendable {
    let textHash: String
    let vector: [Double]
}

/// 语义向量磁盘缓存文件（与 documents.json 同目录，原子写入）。
struct EmbeddingCacheFile: Codable, Equatable, Sendable {
    static let currentAlgorithmVersion = "semantic-index-v1"
    static let fileName = "embeddings-cache.json"

    var algorithmVersion: String
    var embedderIdentifier: String
    var knowledgeVersion: String
    var entries: [String: CachedEmbedding]

    init(
        embedderIdentifier: String,
        knowledgeVersion: String,
        entries: [String: CachedEmbedding],
        algorithmVersion: String = EmbeddingCacheFile.currentAlgorithmVersion
    ) {
        self.algorithmVersion = algorithmVersion
        self.embedderIdentifier = embedderIdentifier
        self.knowledgeVersion = knowledgeVersion
        self.entries = entries
    }

    func isValid(embedderIdentifier: String, knowledgeVersion: String) -> Bool {
        algorithmVersion == Self.currentAlgorithmVersion
            && self.embedderIdentifier == embedderIdentifier
            && self.knowledgeVersion == knowledgeVersion
    }

    /// 稳定 FNV-1a 64-bit 文本摘要（仅 Foundation，不依赖 CryptoKit）。
    static func textHash(for text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}
