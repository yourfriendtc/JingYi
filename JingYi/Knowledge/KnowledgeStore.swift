import Foundation
import Observation

enum KnowledgeStoreError: Error, Equatable, LocalizedError {
    case duplicateDocument(title: String)
    case invalidQuickAdd(reason: String)
    case persistenceFailed

    var errorDescription: String? {
        switch self {
        case .duplicateDocument(let title):
            return "已存在同名知识包或文档「\(title)」，需要确认覆盖"
        case .invalidQuickAdd(let reason):
            return reason
        case .persistenceFailed:
            return "知识库保存失败，请稍后重试"
        }
    }
}

/// 本地备课知识库（docs/04 §3、§4、§7、§8）：
/// - 文档与 chunks 持久化到 `Application Support/JingYi/knowledge/documents.json`（`.atomic`）；
/// - 导入 JSON/Markdown/TXT、快速添加问答、启用/禁用、删除、清空；
/// - 每次变更事务化重建 `PreparedRetriever`（仅启用文档参与检索），写盘成功后才替换内存状态。
@MainActor
@Observable
final class KnowledgeStore {
    static let quickAddStableID = "quick-add"
    static let quickAddTitle = "我的问答"
    static let snapshotFileName = "documents.json"
    static let embeddingCacheFileName = EmbeddingCacheFile.fileName

    private struct PersistedKnowledge: Codable {
        var documents: [PreparedDocument]
        var chunks: [KnowledgeChunk]
        var knowledgeVersion: String

        init(documents: [PreparedDocument], chunks: [KnowledgeChunk], knowledgeVersion: String) {
            self.documents = documents
            self.chunks = chunks
            self.knowledgeVersion = knowledgeVersion
        }

        private enum CodingKeys: String, CodingKey {
            case documents
            case chunks
            case knowledgeVersion
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.documents = try container.decode([PreparedDocument].self, forKey: .documents)
            self.chunks = try container.decode([KnowledgeChunk].self, forKey: .chunks)
            self.knowledgeVersion = try container.decodeIfPresent(String.self, forKey: .knowledgeVersion) ?? "0"
        }
    }

    @ObservationIgnored private let directoryURL: URL
    @ObservationIgnored private let snapshotURL: URL
    @ObservationIgnored private let embeddingCacheURL: URL
    @ObservationIgnored private let embedder: SemanticEmbedder
    @ObservationIgnored private let fileManager: FileManager

    private(set) var documents: [PreparedDocument] = []
    private(set) var chunks: [KnowledgeChunk] = []
    private(set) var knowledgeVersion: String = "0"
    private var retriever: PreparedRetriever

    init(
        directory: URL? = nil,
        embedder: SemanticEmbedder = NLSentenceEmbedder(),
        fileManager: FileManager = .default
    ) {
        let resolvedDirectory = directory ?? Self.defaultDirectory(fileManager: fileManager)
        self.directoryURL = resolvedDirectory
        self.snapshotURL = resolvedDirectory.appendingPathComponent(Self.snapshotFileName, isDirectory: false)
        self.embeddingCacheURL = resolvedDirectory.appendingPathComponent(Self.embeddingCacheFileName, isDirectory: false)
        self.embedder = embedder
        self.fileManager = fileManager
        self.retriever = PreparedRetriever(chunks: [], embedder: embedder)

        if let data = try? Data(contentsOf: snapshotURL),
           let persisted = try? JSONDecoder().decode(PersistedKnowledge.self, from: data) {
            self.documents = persisted.documents
            self.chunks = persisted.chunks
            self.knowledgeVersion = persisted.knowledgeVersion
            let cached = Self.loadValidEmbeddingCache(
                url: embeddingCacheURL,
                embedderIdentifier: embedder.identifier,
                knowledgeVersion: persisted.knowledgeVersion
            )
            let built = PreparedRetriever(
                chunks: Self.enabledChunks(documents: persisted.documents, chunks: persisted.chunks),
                embedder: embedder,
                cachedEmbeddings: cached ?? [:]
            )
            self.retriever = built
            if built.isSemanticAvailable {
                try? Self.writeEmbeddingCache(
                    url: embeddingCacheURL,
                    directoryURL: resolvedDirectory,
                    embedderIdentifier: embedder.identifier,
                    knowledgeVersion: persisted.knowledgeVersion,
                    entries: built.embeddingCacheEntries,
                    fileManager: fileManager
                )
            }
        }
    }

    // MARK: - Status / counts

    var isSemanticAvailable: Bool {
        retriever.isSemanticAvailable
    }

    var indexStatusText: String {
        isSemanticAvailable ? "索引完成" : "语义索引不可用，使用关键词检索"
    }

    var enabledQACount: Int {
        let enabledIDs = Set(documents.filter(\.isEnabled).map(\.id))
        return chunks.filter { enabledIDs.contains($0.documentID) && $0.question != nil }.count
    }

    var enabledNoteCount: Int {
        let enabledIDs = Set(documents.filter(\.isEnabled).map(\.id))
        return chunks.filter { enabledIDs.contains($0.documentID) && $0.question == nil }.count
    }

    func chunkCount(forDocumentID id: UUID) -> Int {
        chunks.filter { $0.documentID == id }.count
    }

    // MARK: - Import / quick add

    /// 导入 JSON / Markdown / TXT；重复 stableID 默认抛 `duplicateDocument`，确认后 `replaceExisting: true` 替换旧版本。
    @discardableResult
    func importFile(
        at url: URL,
        replaceExisting: Bool = false,
        now: Date = Date()
    ) throws -> KnowledgeImportResult {
        let didStart = url.startAccessingSecurityScopedResource()
        defer {
            if didStart {
                url.stopAccessingSecurityScopedResource()
            }
        }
        let result = try KnowledgeImporter.importFile(at: url, now: now)

        if let existing = documents.first(where: { $0.stableID == result.document.stableID }) {
            guard replaceExisting else {
                throw KnowledgeStoreError.duplicateDocument(title: existing.title)
            }
            let removedDocumentIDs = Set(
                documents.filter { $0.stableID == result.document.stableID }.map(\.id)
            )
            var newDocuments = documents.filter { $0.stableID != result.document.stableID }
            var newChunks = chunks.filter { !removedDocumentIDs.contains($0.documentID) }
            newDocuments.append(result.document)
            newChunks.append(contentsOf: result.chunks)
            try apply(documents: newDocuments, chunks: newChunks)
        } else {
            try apply(
                documents: documents + [result.document],
                chunks: chunks + result.chunks
            )
        }
        return result
    }

    /// 快速添加问答到内部文档 `我的问答`；问题必填，中英文答案至少一个；保存后立即重建索引。
    @discardableResult
    func quickAddQA(
        question: String,
        aliasesText: String = "",
        answerZh: String = "",
        answerEn: String = "",
        now: Date = Date()
    ) throws -> KnowledgeChunk {
        let cleanedQuestion = KnowledgePackV1.cleanMultiline(question)
        guard !cleanedQuestion.isEmpty else {
            throw KnowledgeStoreError.invalidQuickAdd(reason: "问题不能为空")
        }
        let cleanedZh = KnowledgePackV1.cleanMultiline(answerZh)
        let cleanedEn = KnowledgePackV1.cleanMultiline(answerEn)
        guard !cleanedZh.isEmpty || !cleanedEn.isEmpty else {
            throw KnowledgeStoreError.invalidQuickAdd(reason: "中文答案和 English answer 至少填写一个")
        }
        let aliases = Self.parseAliases(aliasesText)

        var newDocuments = documents
        var newChunks = chunks
        let document: PreparedDocument
        if let existing = newDocuments.first(where: { $0.stableID == Self.quickAddStableID }) {
            document = existing
        } else {
            let created = PreparedDocument(
                stableID: Self.quickAddStableID,
                title: Self.quickAddTitle,
                sourceFileName: nil,
                importedAt: now,
                isEnabled: true,
                rawText: nil
            )
            newDocuments.append(created)
            document = created
        }

        var existingIDs = Set(newChunks.map(\.id))
        var chunkID = KnowledgeID.quickChunkID(uuid: UUID().uuidString)
        while existingIDs.contains(chunkID) {
            chunkID = KnowledgeID.quickChunkID(uuid: UUID().uuidString)
        }
        existingIDs.insert(chunkID)

        let order = newChunks.filter { $0.documentID == document.id }.count
        let answerZhValue = cleanedZh.isEmpty ? nil : cleanedZh
        let answerEnValue = cleanedEn.isEmpty ? nil : cleanedEn
        let body = [answerZhValue, answerEnValue].compactMap { $0 }.joined(separator: "\n")
        let chunk = KnowledgeChunk(
            id: chunkID,
            documentID: document.id,
            documentTitle: document.title,
            itemTitle: nil,
            question: cleanedQuestion,
            aliases: aliases,
            keywords: [],
            answerZh: answerZhValue,
            answerEn: answerEnValue,
            body: body,
            order: order
        )
        newChunks.append(chunk)
        try apply(documents: newDocuments, chunks: newChunks)
        return chunk
    }

    // MARK: - Manage

    func setEnabled(_ enabled: Bool, forDocumentID id: UUID) throws {
        guard let index = documents.firstIndex(where: { $0.id == id }) else { return }
        var newDocuments = documents
        newDocuments[index].isEnabled = enabled
        try apply(documents: newDocuments, chunks: chunks)
    }

    func deleteDocument(id: UUID) throws {
        guard documents.contains(where: { $0.id == id }) else { return }
        let newDocuments = documents.filter { $0.id != id }
        let newChunks = chunks.filter { $0.documentID != id }
        try apply(documents: newDocuments, chunks: newChunks)
    }

    func deleteAll() throws {
        try apply(documents: [], chunks: [])
    }

    // MARK: - Retrieval

    func retrieve(query: String) -> [KnowledgeHit] {
        retriever.retrieve(query: query)
    }

    /// pipeline 候选：查询 = 目标英文 + 目标中文；semanticQuery = 目标英文。
    func candidates(for job: AnswerJob) -> [KnowledgeHit] {
        let english = job.targetEnglish.trimmingCharacters(in: .whitespacesAndNewlines)
        let chinese = job.targetChinese.trimmingCharacters(in: .whitespacesAndNewlines)
        let query = [english, chinese].filter { !$0.isEmpty }.joined(separator: "\n")
        guard !query.isEmpty else { return [] }
        return retriever.retrieve(query: query, semanticQuery: english)
    }

    // MARK: - Helpers

    static func defaultDirectory(fileManager: FileManager = .default) -> URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return base
            .appendingPathComponent("JingYi", isDirectory: true)
            .appendingPathComponent("knowledge", isDirectory: true)
    }

    /// 按英文逗号、中文逗号、换行拆分别名；去空白、去空、去重保序。
    static func parseAliases(_ text: String) -> [String] {
        let separators = CharacterSet(charactersIn: ",，\n\r")
        var result: [String] = []
        for part in text.components(separatedBy: separators) {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && !result.contains(trimmed) {
                result.append(trimmed)
            }
        }
        return result
    }

    private static func enabledChunks(
        documents: [PreparedDocument],
        chunks: [KnowledgeChunk]
    ) -> [KnowledgeChunk] {
        let enabledIDs = Set(documents.filter(\.isEnabled).map(\.id))
        return chunks.filter { enabledIDs.contains($0.documentID) }
    }

    /// 事务化：先构建新索引，再原子写盘，成功后才替换内存状态。
    private func apply(documents newDocuments: [PreparedDocument], chunks newChunks: [KnowledgeChunk]) throws {
        let newVersion = Self.nextKnowledgeVersion(from: knowledgeVersion)
        let newRetriever = PreparedRetriever(
            chunks: Self.enabledChunks(documents: newDocuments, chunks: newChunks),
            embedder: embedder
        )
        if newRetriever.isSemanticAvailable {
            do {
                try Self.writeEmbeddingCache(
                    url: embeddingCacheURL,
                    directoryURL: directoryURL,
                    embedderIdentifier: embedder.identifier,
                    knowledgeVersion: newVersion,
                    entries: newRetriever.embeddingCacheEntries,
                    fileManager: fileManager
                )
            } catch {
                throw KnowledgeStoreError.persistenceFailed
            }
        }
        try persist(documents: newDocuments, chunks: newChunks, knowledgeVersion: newVersion)
        self.documents = newDocuments
        self.chunks = newChunks
        self.retriever = newRetriever
        self.knowledgeVersion = newVersion
    }

    private func persist(
        documents: [PreparedDocument],
        chunks: [KnowledgeChunk],
        knowledgeVersion: String
    ) throws {
        do {
            try fileManager.createDirectory(
                at: directoryURL,
                withIntermediateDirectories: true,
                attributes: nil
            )
            let snapshot = PersistedKnowledge(
                documents: documents,
                chunks: chunks,
                knowledgeVersion: knowledgeVersion
            )
            let data = try JSONEncoder().encode(snapshot)
            try data.write(to: snapshotURL, options: .atomic)
        } catch {
            throw KnowledgeStoreError.persistenceFailed
        }
    }

    static func nextKnowledgeVersion(from current: String) -> String {
        if let value = Int(current) {
            return String(value + 1)
        }
        return "1"
    }

    private static func loadValidEmbeddingCache(
        url: URL,
        embedderIdentifier: String,
        knowledgeVersion: String
    ) -> [String: CachedEmbedding]? {
        guard let data = try? Data(contentsOf: url),
              let cache = try? JSONDecoder().decode(EmbeddingCacheFile.self, from: data),
              cache.isValid(embedderIdentifier: embedderIdentifier, knowledgeVersion: knowledgeVersion) else {
            return nil
        }
        return cache.entries
    }

    private static func writeEmbeddingCache(
        url: URL,
        directoryURL: URL,
        embedderIdentifier: String,
        knowledgeVersion: String,
        entries: [String: CachedEmbedding],
        fileManager: FileManager
    ) throws {
        try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true, attributes: nil)
        let cache = EmbeddingCacheFile(
            embedderIdentifier: embedderIdentifier,
            knowledgeVersion: knowledgeVersion,
            entries: entries
        )
        let data = try JSONEncoder().encode(cache)
        try data.write(to: url, options: .atomic)
    }
}
