import Foundation

/// 一条实时字幕的快照。同一句的所有 partial/final 更新共用 `id`。
struct CaptionSnapshot: Sendable, Equatable {
    let id: UUID
    var english: String
    var chinese: String
    var isFinal: Bool

    init(id: UUID = UUID(), english: String, chinese: String, isFinal: Bool) {
        self.id = id
        self.english = english
        self.chinese = chinese
        self.isFinal = isFinal
    }
}

/// 已定稿（或保留用于上下文）的字幕条目。
struct CaptionSegment: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var english: String
    var chinese: String
    var isFinal: Bool
    let createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        english: String,
        chinese: String,
        isFinal: Bool,
        createdAt: Date = Date(),
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.english = english
        self.chinese = chinese
        self.isFinal = isFinal
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }
}
