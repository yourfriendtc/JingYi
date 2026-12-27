import Foundation

/// 检索与 prompt 使用的最小备课片段。
struct KnowledgeChunk: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let documentID: UUID
    let documentTitle: String
    let itemTitle: String?
    let question: String?
    let aliases: [String]
    let keywords: [String]
    let answerZh: String?
    let answerEn: String?
    /// 检索/发送给模型的完整纯文本：note 的正文，或 QA 的合并答案。
    let body: String
    let order: Int

    init(
        id: String,
        documentID: UUID,
        documentTitle: String,
        itemTitle: String? = nil,
        question: String? = nil,
        aliases: [String] = [],
        keywords: [String] = [],
        answerZh: String? = nil,
        answerEn: String? = nil,
        body: String,
        order: Int
    ) {
        self.id = id
        self.documentID = documentID
        self.documentTitle = documentTitle
        self.itemTitle = itemTitle
        self.question = question
        self.aliases = aliases
        self.keywords = keywords
        self.answerZh = answerZh
        self.answerEn = answerEn
        self.body = body
        self.order = order
    }
}

/// `PreparedRetriever` 返回的候选。`promptID`（P1…P8）仅在本次请求内有效。
struct KnowledgeHit: Identifiable, Sendable, Equatable {
    let chunk: KnowledgeChunk
    let fusedScore: Double
    let lexicalScore: Double?
    let semanticScore: Double?
    let promptID: String

    var id: String { chunk.id }

    init(
        chunk: KnowledgeChunk,
        fusedScore: Double,
        lexicalScore: Double? = nil,
        semanticScore: Double? = nil,
        promptID: String
    ) {
        self.chunk = chunk
        self.fusedScore = fusedScore
        self.lexicalScore = lexicalScore
        self.semanticScore = semanticScore
        self.promptID = promptID
    }
}
