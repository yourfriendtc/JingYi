import Foundation

enum KnowledgeImportError: Error, Equatable, LocalizedError {
    case fileTooLarge
    case unreadableText
    case invalidJSON
    case invalidSchemaVersion
    case missingRootField(String)
    case emptyPack
    case invalidItem(index: Int, reason: String)
    case duplicateItemID(index: Int, id: String)
    case chunkIDConflict(index: Int, id: String)
    case unsupportedFileType(String)
    case emptyContent

    var errorDescription: String? {
        switch self {
        case .fileTooLarge:
            return "文件过大（超过 10 MB），无法导入"
        case .unreadableText:
            return "文件不是有效的 UTF-8 文本或无法读取"
        case .invalidJSON:
            return "JSON 格式无效"
        case .invalidSchemaVersion:
            return "schemaVersion 必须为 1"
        case .missingRootField(let field):
            return "知识包缺少必填字段：\(field)"
        case .emptyPack:
            return "知识包没有任何条目"
        case .invalidItem(let index, let reason):
            return "第 \(index) 个条目：\(reason)"
        case .duplicateItemID(let index, let id):
            return "第 \(index) 个条目：id \"\(id)\" 重复"
        case .chunkIDConflict(let index, let id):
            return "第 \(index) 个条目：生成的 chunk ID \"\(id)\" 与已有 chunk 冲突"
        case .unsupportedFileType(let ext):
            return "不支持的文件类型：.\(ext)（仅支持 .json / .md / .txt）"
        case .emptyContent:
            return "文件内容为空或无可用段落"
        }
    }
}

struct KnowledgeImportResult: Equatable, Sendable {
    let document: PreparedDocument
    let chunks: [KnowledgeChunk]
    let warnings: [String]

    init(document: PreparedDocument, chunks: [KnowledgeChunk], warnings: [String] = []) {
        self.document = document
        self.chunks = chunks
        self.warnings = warnings
    }
}

/// KnowledgePackV1 JSON 知识包校验与解析（docs/04 §3）。
enum KnowledgePackV1 {
    static let supportedSchemaVersion = 1
    static let recommendedMaxItems = 2000
    static let maxFileSize = 10 * 1024 * 1024

    static func parse(
        data: Data,
        sourceFileName: String? = nil,
        now: Date = Date()
    ) throws -> KnowledgeImportResult {
        guard data.count <= maxFileSize else {
            throw KnowledgeImportError.fileTooLarge
        }
        guard let rawText = String(data: data, encoding: .utf8) else {
            throw KnowledgeImportError.unreadableText
        }
        guard let jsonObject = try? JSONSerialization.jsonObject(with: data),
              let root = jsonObject as? [String: Any] else {
            throw KnowledgeImportError.invalidJSON
        }

        guard let schemaVersion = root["schemaVersion"] as? Int,
              schemaVersion == supportedSchemaVersion else {
            throw KnowledgeImportError.invalidSchemaVersion
        }
        guard let packID = cleanedString(root["id"]) else {
            throw KnowledgeImportError.missingRootField("id")
        }
        guard let packTitle = cleanedString(root["title"]) else {
            throw KnowledgeImportError.missingRootField("title")
        }
        guard let itemsValue = root["items"] else {
            throw KnowledgeImportError.missingRootField("items")
        }
        guard let rawItems = itemsValue as? [Any] else {
            throw KnowledgeImportError.missingRootField("items")
        }
        guard !rawItems.isEmpty else {
            throw KnowledgeImportError.emptyPack
        }

        let documentID = UUID()
        var chunks: [KnowledgeChunk] = []
        var warnings: [String] = []
        if rawItems.count > recommendedMaxItems {
            warnings.append("知识包包含 \(rawItems.count) 个条目，建议不超过 \(recommendedMaxItems) 个")
        }
        var seenItemIDs: Set<String> = []
        var seenChunkIDs: Set<String> = []

        for (offset, element) in rawItems.enumerated() {
            let index = offset + 1
            guard let item = element as? [String: Any] else {
                throw KnowledgeImportError.invalidItem(index: index, reason: "条目必须是 JSON 对象")
            }

            let itemID = try requiredString(item["id"], field: "id", index: index)
            guard !seenItemIDs.contains(itemID) else {
                throw KnowledgeImportError.duplicateItemID(index: index, id: itemID)
            }
            seenItemIDs.insert(itemID)

            let typeRaw = try requiredString(item["type"], field: "type", index: index)
            let type = typeRaw.lowercased()
            let itemTitle = try optionalString(item["title"], field: "title", index: index)
            let aliases = try optionalStringArray(item["aliases"], field: "aliases", index: index)
            let keywords = try optionalStringArray(item["keywords"], field: "keywords", index: index)
            let chunkIDBase = KnowledgeID.jsonChunkBase(packID: packID, itemID: itemID)

            switch type {
            case "qa":
                let question = try requiredString(item["question"], field: "question", index: index)
                let answerZh = try optionalString(item["answerZh"], field: "answerZh", index: index)
                let answerEn = try optionalString(item["answerEn"], field: "answerEn", index: index)
                let bodyParts = [answerZh, answerEn].compactMap { $0 }.filter { !$0.isEmpty }
                guard !bodyParts.isEmpty else {
                    throw KnowledgeImportError.invalidItem(
                        index: index,
                        reason: "缺少答案（answerZh 和 answerEn 至少填写一个）"
                    )
                }
                try registerChunkID(chunkIDBase, index: index, seen: &seenChunkIDs)
                chunks.append(KnowledgeChunk(
                    id: chunkIDBase,
                    documentID: documentID,
                    documentTitle: packTitle,
                    itemTitle: itemTitle,
                    question: question,
                    aliases: aliases,
                    keywords: keywords,
                    answerZh: answerZh,
                    answerEn: answerEn,
                    body: bodyParts.joined(separator: "\n"),
                    order: chunks.count
                ))

            case "note":
                let text = try requiredString(item["text"], field: "text", index: index)
                let drafts = KnowledgeChunker.chunk(markdown: text, documentTitle: packTitle)
                guard !drafts.isEmpty else {
                    throw KnowledgeImportError.invalidItem(index: index, reason: "text 无法分块")
                }
                for (draftIndex, draft) in drafts.enumerated() {
                    let chunkID = KnowledgeID.noteChunkID(base: chunkIDBase, index: draftIndex)
                    try registerChunkID(chunkID, index: index, seen: &seenChunkIDs)
                    chunks.append(KnowledgeChunk(
                        id: chunkID,
                        documentID: documentID,
                        documentTitle: packTitle,
                        itemTitle: draft.sectionTitle ?? itemTitle,
                        question: nil,
                        aliases: aliases,
                        keywords: keywords,
                        answerZh: nil,
                        answerEn: nil,
                        body: draft.body,
                        order: chunks.count
                    ))
                }

            default:
                throw KnowledgeImportError.invalidItem(index: index, reason: "type 必须为 qa 或 note")
            }
        }

        let document = PreparedDocument(
            id: documentID,
            stableID: packID,
            title: packTitle,
            sourceFileName: sourceFileName,
            importedAt: now,
            isEnabled: true,
            rawText: rawText
        )
        return KnowledgeImportResult(document: document, chunks: chunks, warnings: warnings)
    }

    /// 去除首尾空白、逐行去尾随空白、压缩连续空行。
    static func cleanMultiline(_ raw: String) -> String {
        var text = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let trimmedLines = text
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
        text = trimmedLines.joined(separator: "\n")
        while text.contains("\n\n\n") {
            text = text.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func registerChunkID(_ id: String, index: Int, seen: inout Set<String>) throws {
        guard !seen.contains(id) else {
            throw KnowledgeImportError.chunkIDConflict(index: index, id: id)
        }
        seen.insert(id)
    }

    /// 必填字符串：缺失或空白 → 缺少 field；类型不是字符串 → field 必须为字符串。
    private static func requiredString(_ value: Any?, field: String, index: Int) throws -> String {
        guard let value else {
            throw KnowledgeImportError.invalidItem(index: index, reason: "缺少 \(field)")
        }
        guard let raw = value as? String else {
            throw KnowledgeImportError.invalidItem(index: index, reason: "\(field) 必须为字符串")
        }
        let cleaned = cleanMultiline(raw)
        guard !cleaned.isEmpty else {
            throw KnowledgeImportError.invalidItem(index: index, reason: "缺少 \(field)")
        }
        return cleaned
    }

    /// 可选字符串：不存在 → nil；存在但类型不是字符串（含 null）→ field 必须为字符串；空白 → nil。
    private static func optionalString(_ value: Any?, field: String, index: Int) throws -> String? {
        guard let value else { return nil }
        guard let raw = value as? String else {
            throw KnowledgeImportError.invalidItem(index: index, reason: "\(field) 必须为字符串")
        }
        let cleaned = cleanMultiline(raw)
        return cleaned.isEmpty ? nil : cleaned
    }

    /// 可选字符串数组：不存在 → []；非数组或元素不是字符串 → field 必须为字符串数组；空白元素过滤。
    private static func optionalStringArray(_ value: Any?, field: String, index: Int) throws -> [String] {
        guard let value else { return [] }
        guard let array = value as? [Any] else {
            throw KnowledgeImportError.invalidItem(index: index, reason: "\(field) 必须为字符串数组")
        }
        var result: [String] = []
        for element in array {
            guard let raw = element as? String else {
                throw KnowledgeImportError.invalidItem(index: index, reason: "\(field) 必须为字符串数组")
            }
            let cleaned = cleanMultiline(raw)
            if !cleaned.isEmpty {
                result.append(cleaned)
            }
        }
        return result
    }

    private static func cleanedString(_ value: Any?) -> String? {
        guard let raw = value as? String else { return nil }
        let cleaned = cleanMultiline(raw)
        return cleaned.isEmpty ? nil : cleaned
    }
}
