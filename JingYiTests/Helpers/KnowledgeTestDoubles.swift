import Foundation
@testable import JingYi

/// 测试用语义向量提供者：按精确文本或文本片段返回固定向量，不依赖系统 NLEmbedding。
struct FakeSemanticEmbedder: SemanticEmbedder {
    let identifier: String
    let isAvailable: Bool
    private let vectors: [String: [Double]]

    init(
        identifier: String = "fake-semantic",
        isAvailable: Bool = true,
        vectors: [String: [Double]] = [:]
    ) {
        self.identifier = identifier
        self.isAvailable = isAvailable
        self.vectors = vectors
    }

    func embedding(for text: String) -> [Double]? {
        guard isAvailable else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let exact = vectors[trimmed] {
            return exact
        }
        let matchedKey = vectors.keys
            .filter { !$0.isEmpty && trimmed.contains($0) }
            .sorted()
            .first
        return matchedKey.flatMap { vectors[$0] }
    }
}

/// 构造测试用 KnowledgeChunk 的便捷函数。
func makeTestChunk(
    id: String,
    documentID: UUID = UUID(),
    documentTitle: String = "测试文档",
    itemTitle: String? = nil,
    question: String? = nil,
    aliases: [String] = [],
    keywords: [String] = [],
    answerZh: String? = nil,
    answerEn: String? = nil,
    body: String = "",
    order: Int = 0
) -> KnowledgeChunk {
    KnowledgeChunk(
        id: id,
        documentID: documentID,
        documentTitle: documentTitle,
        itemTitle: itemTitle,
        question: question,
        aliases: aliases,
        keywords: keywords,
        answerZh: answerZh,
        answerEn: answerEn,
        body: body,
        order: order
    )
}
