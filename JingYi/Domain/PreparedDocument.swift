import Foundation

/// 导入后的备课文档（一个 JSON 知识包、一个 Markdown/TXT 文件或内部快速问答集合）。
struct PreparedDocument: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var stableID: String
    var title: String
    var sourceFileName: String?
    var importedAt: Date
    var isEnabled: Bool
    /// 可选原文，用于重建索引；JSON 包保存原始 JSON 字符串。
    var rawText: String?

    init(
        id: UUID = UUID(),
        stableID: String,
        title: String,
        sourceFileName: String? = nil,
        importedAt: Date = Date(),
        isEnabled: Bool = true,
        rawText: String? = nil
    ) {
        self.id = id
        self.stableID = stableID
        self.title = title
        self.sourceFileName = sourceFileName
        self.importedAt = importedAt
        self.isEnabled = isEnabled
        self.rawText = rawText
    }
}
