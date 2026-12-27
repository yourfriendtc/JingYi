import CryptoKit
import Foundation

/// 备课资料导入入口（docs/04 §3、§7）。纯逻辑，不弹文件选择器、不访问 security-scoped 资源。
enum KnowledgeImporter {
    static let maxFileSize = KnowledgePackV1.maxFileSize

    static func importJSON(
        data: Data,
        sourceFileName: String? = nil,
        now: Date = Date()
    ) throws -> KnowledgeImportResult {
        try KnowledgePackV1.parse(data: data, sourceFileName: sourceFileName, now: now)
    }

    static func importMarkdown(
        text: String,
        fileName: String,
        now: Date = Date()
    ) throws -> KnowledgeImportResult {
        // 文字入口同样执行 10 MB 限制：按 UTF-8 字节数，而不是 Character 数。
        guard text.utf8.count <= maxFileSize else {
            throw KnowledgeImportError.fileTooLarge
        }
        let title = titleFromFileName(fileName)
        let ext = (fileName as NSString).pathExtension.lowercased()
        let format = ext.isEmpty ? "md" : ext
        let drafts = KnowledgeChunker.chunk(markdown: text, documentTitle: title)
        guard !drafts.isEmpty else {
            throw KnowledgeImportError.emptyContent
        }

        let normalizedForHash = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let stableID = KnowledgeID.textDocumentStableID(
            format: format,
            title: title,
            contentHash: contentHash(normalizedForHash)
        )
        let document = PreparedDocument(
            stableID: stableID,
            title: title,
            sourceFileName: fileName,
            importedAt: now,
            isEnabled: true,
            rawText: text
        )

        var chunks: [KnowledgeChunk] = []
        for (order, draft) in drafts.enumerated() {
            chunks.append(KnowledgeChunk(
                id: KnowledgeID.textChunkID(documentStableID: stableID, order: order),
                documentID: document.id,
                documentTitle: title,
                itemTitle: draft.sectionTitle,
                question: nil,
                aliases: [],
                keywords: [],
                answerZh: nil,
                answerEn: nil,
                body: draft.body,
                order: order
            ))
        }
        return KnowledgeImportResult(document: document, chunks: chunks, warnings: [])
    }

    static func importText(
        text: String,
        fileName: String,
        now: Date = Date()
    ) throws -> KnowledgeImportResult {
        try importMarkdown(text: text, fileName: fileName, now: now)
    }

    static func importFile(at url: URL, now: Date = Date()) throws -> KnowledgeImportResult {
        let ext = url.pathExtension.lowercased()
        let supportedExtensions: Set<String> = ["json", "md", "markdown", "txt"]
        guard supportedExtensions.contains(ext) else {
            throw KnowledgeImportError.unsupportedFileType(ext.isEmpty ? "（无扩展名）" : ext)
        }

        if let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = attributes[.size] as? NSNumber,
           size.intValue > maxFileSize {
            throw KnowledgeImportError.fileTooLarge
        }

        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw KnowledgeImportError.unreadableText
        }
        guard data.count <= maxFileSize else {
            throw KnowledgeImportError.fileTooLarge
        }

        let fileName = url.lastPathComponent
        if ext == "json" {
            return try importJSON(data: data, sourceFileName: fileName, now: now)
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw KnowledgeImportError.unreadableText
        }
        return try importMarkdown(text: text, fileName: fileName, now: now)
    }

    private static func titleFromFileName(_ fileName: String) -> String {
        let base = (fileName as NSString).deletingPathExtension
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "未命名文档" : trimmed
    }

    private static func contentHash(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}
