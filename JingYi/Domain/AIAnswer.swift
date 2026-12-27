import Foundation

enum AnswerKind: String, Codable, Sendable {
    case question
    case statement
}

enum AnswerSourceMode: String, Codable, Sendable {
    case prepared
    case mixed
    case general
}

enum AnswerStatus: String, Codable, Sendable {
    case queued
    case streaming
    case completed
    case failed
    case cancelled
}

/// 回答卡片模型。队列与 UI 使用同一个 `id`。
struct AIAnswer: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let kind: AnswerKind
    let targetEnglish: String
    let targetChinese: String
    var chinese: String
    var english: String
    /// `nil` 表示尚未解析到有效 `<use>` 标签，UI 不显示来源标签；不等于 `.general`。
    var mode: AnswerSourceMode?
    var sourceTitles: [String]
    var status: AnswerStatus
    var errorMessage: String?
    let createdAt: Date
    var completedAt: Date?

    init(
        id: UUID = UUID(),
        kind: AnswerKind,
        targetEnglish: String,
        targetChinese: String,
        chinese: String = "",
        english: String = "",
        mode: AnswerSourceMode? = nil,
        sourceTitles: [String] = [],
        status: AnswerStatus = .queued,
        errorMessage: String? = nil,
        createdAt: Date = Date(),
        completedAt: Date? = nil
    ) {
        self.id = id
        self.kind = kind
        self.targetEnglish = targetEnglish
        self.targetChinese = targetChinese
        self.chinese = chinese
        self.english = english
        self.mode = mode
        self.sourceTitles = sourceTitles
        self.status = status
        self.errorMessage = errorMessage
        self.createdAt = createdAt
        self.completedAt = completedAt
    }
}
