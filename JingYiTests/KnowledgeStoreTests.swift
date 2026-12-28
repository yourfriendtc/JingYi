import XCTest
@testable import JingYi

@MainActor
final class KnowledgeStoreTests: XCTestCase {

    private func makeTempDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("JingYiKnowledgeStoreTests-\(UUID().uuidString)", isDirectory: true)
    }

    private func makeStore(
        directory: URL? = nil,
        embedder: SemanticEmbedder = DisabledSemanticEmbedder()
    ) -> (store: KnowledgeStore, directory: URL) {
        let dir = directory ?? makeTempDirectory()
        let store = KnowledgeStore(directory: dir, embedder: embedder)
        return (store, dir)
    }

    private func removeDirectory(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    private func sampleURL() throws -> URL {
        try TestFixtures.url(named: "prepared-content.sample", extension: "json")
    }

    private func halfCoveredURL() throws -> URL {
        try TestFixtures.url(named: "prepared-content.half-covered.sample", extension: "json")
    }

    // MARK: - Import / persistence

    func testImportSampleJSONPersistsDocumentsAndChunks() throws {
        let (store, dir) = makeStore()
        defer { removeDirectory(dir) }

        let result = try store.importFile(at: try sampleURL())
        XCTAssertEqual(result.document.stableID, "biology-midterm-sample")
        XCTAssertEqual(store.documents.count, 1)
        XCTAssertEqual(store.documents.first?.title, "生物期中复习（示例知识包）")
        XCTAssertEqual(store.chunks.count, result.chunks.count)
        XCTAssertEqual(store.chunks.count, 7)
        XCTAssertEqual(store.enabledQACount, 5)
        XCTAssertEqual(store.enabledNoteCount, 2)
        XCTAssertEqual(store.chunkCount(forDocumentID: result.document.id), result.chunks.count)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("documents.json").path))

        let hits = store.retrieve(query: "What is the difference between mitosis and meiosis?")
        XCTAssertTrue(hits.contains(where: { $0.chunk.id == "json/biology-midterm-sample/bio-q12" }))

        let (reloaded, _) = makeStore(directory: dir)
        XCTAssertEqual(reloaded.documents.count, 1)
        XCTAssertEqual(reloaded.chunks.count, result.chunks.count)
        XCTAssertTrue(reloaded.retrieve(query: "mitosis meiosis").contains(where: {
            $0.chunk.id == "json/biology-midterm-sample/bio-q12"
        }))
    }

    func testImportMarkdownAndTextFiles() throws {
        let (store, dir) = makeStore()
        defer { removeDirectory(dir) }

        let markdownURL = try TestFixtures.url(named: "lecture-notes.sample", extension: "md")
        let markdownResult = try store.importFile(at: markdownURL)
        XCTAssertEqual(store.documents.count, 1)
        XCTAssertEqual(markdownResult.document.title, "lecture-notes.sample")
        XCTAssertGreaterThan(markdownResult.chunks.count, 0)
        XCTAssertTrue(markdownResult.chunks.allSatisfy { $0.question == nil })
        XCTAssertTrue(store.retrieve(query: "hippocampus").contains(where: {
            $0.chunk.documentID == markdownResult.document.id
        }))

        let txtURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("JingYiTxtImport-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: txtURL) }
        try "Photosynthesis converts light energy into chemical energy.\n\nChlorophyll absorbs light.".write(
            to: txtURL,
            atomically: true,
            encoding: .utf8
        )
        let txtResult = try store.importFile(at: txtURL)
        XCTAssertEqual(store.documents.count, 2)
        XCTAssertEqual(txtResult.document.title, txtURL.deletingPathExtension().lastPathComponent)
        XCTAssertTrue(store.retrieve(query: "photosynthesis").contains(where: {
            $0.chunk.documentID == txtResult.document.id
        }))
    }

    func testImportUnsupportedFileTypeFailsWithoutMutatingStore() throws {
        let (store, dir) = makeStore()
        defer { removeDirectory(dir) }

        let pdfURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("JingYiUnsupported-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: pdfURL) }
        try Data("%PDF-1.4".utf8).write(to: pdfURL)

        XCTAssertThrowsError(try store.importFile(at: pdfURL)) { error in
            XCTAssertEqual(error as? KnowledgeImportError, .unsupportedFileType("pdf"))
        }
        XCTAssertTrue(store.documents.isEmpty)
        XCTAssertTrue(store.chunks.isEmpty)
    }

    func testDuplicateStableIDRequiresConfirmationAndReplacesWhenConfirmed() throws {
        let (store, dir) = makeStore()
        defer { removeDirectory(dir) }
        let url = try sampleURL()

        let first = try store.importFile(at: url)
        let firstDocumentID = first.document.id

        XCTAssertThrowsError(try store.importFile(at: url)) { error in
            XCTAssertEqual(
                error as? KnowledgeStoreError,
                .duplicateDocument(title: "生物期中复习（示例知识包）")
            )
        }
        XCTAssertEqual(store.documents.count, 1)
        XCTAssertEqual(store.documents.first?.id, firstDocumentID)

        let fixedDate = Date(timeIntervalSince1970: 1_800_000_000)
        let replaced = try store.importFile(at: url, replaceExisting: true, now: fixedDate)
        XCTAssertEqual(store.documents.count, 1)
        XCTAssertNotEqual(store.documents.first?.id, firstDocumentID)
        XCTAssertEqual(store.documents.first?.importedAt, fixedDate)
        XCTAssertEqual(store.chunks.count, replaced.chunks.count)
        XCTAssertEqual(store.chunks.count, 7)
        XCTAssertEqual(store.retrieve(query: "mitosis").first?.chunk.id, "json/biology-midterm-sample/bio-q12")
    }

    func testHalfCoveredFixtureImportsAndIsRetrievable() throws {
        let (store, dir) = makeStore()
        defer { removeDirectory(dir) }

        let result = try store.importFile(at: try halfCoveredURL())
        XCTAssertEqual(result.document.stableID, "half-covered-sample")
        let hits = store.retrieve(query: "Why do cells need ATP, and how do they make most of it?")
        XCTAssertEqual(hits.first?.chunk.id, "json/half-covered-sample/half-q1")
        XCTAssertEqual(hits.first?.chunk.itemTitle, "ATP and cellular respiration")
    }

    // MARK: - Quick add

    func testQuickAddQAAppendsToInternalDocumentAndPersists() throws {
        let (store, dir) = makeStore()
        defer { removeDirectory(dir) }

        let first = try store.quickAddQA(
            question: "What is photosynthesis?",
            aliasesText: "How do plants make food?, 光合作用\nplants making food",
            answerZh: "光合作用把光能转化为化学能。",
            answerEn: "Photosynthesis converts light energy into chemical energy."
        )
        XCTAssertTrue(first.id.hasPrefix("quick-"))
        XCTAssertEqual(first.documentTitle, "我的问答")
        XCTAssertEqual(first.aliases, ["How do plants make food?", "光合作用", "plants making food"])
        XCTAssertEqual(first.order, 0)
        XCTAssertEqual(store.documents.count, 1)
        XCTAssertEqual(store.documents.first?.stableID, KnowledgeStore.quickAddStableID)
        XCTAssertEqual(store.documents.first?.title, "我的问答")
        XCTAssertEqual(store.enabledQACount, 1)
        XCTAssertEqual(store.retrieve(query: "photosynthesis").first?.chunk.id, first.id)

        let second = try store.quickAddQA(
            question: "What is chlorophyll?",
            answerEn: "Chlorophyll absorbs light energy."
        )
        XCTAssertNotEqual(second.id, first.id)
        XCTAssertTrue(second.id.hasPrefix("quick-"))
        XCTAssertEqual(second.order, 1)
        XCTAssertNil(second.answerZh)
        XCTAssertEqual(store.documents.count, 1)
        XCTAssertEqual(store.chunks.count, 2)
        XCTAssertEqual(store.enabledQACount, 2)

        let (reloaded, _) = makeStore(directory: dir)
        XCTAssertEqual(reloaded.documents.count, 1)
        XCTAssertEqual(reloaded.chunks.count, 2)
        XCTAssertTrue(reloaded.retrieve(query: "chlorophyll").contains(where: { $0.chunk.id == second.id }))
    }

    func testQuickAddValidation() throws {
        let (store, dir) = makeStore()
        defer { removeDirectory(dir) }

        XCTAssertThrowsError(try store.quickAddQA(question: "   ", answerEn: "Answer")) { error in
            XCTAssertEqual(error as? KnowledgeStoreError, .invalidQuickAdd(reason: "问题不能为空"))
        }
        XCTAssertThrowsError(try store.quickAddQA(question: "Question?", answerZh: "  ", answerEn: "\n")) { error in
            XCTAssertEqual(
                error as? KnowledgeStoreError,
                .invalidQuickAdd(reason: "中文答案和 English answer 至少填写一个")
            )
        }
        XCTAssertTrue(store.documents.isEmpty)
        XCTAssertTrue(store.chunks.isEmpty)
    }

    func testParseAliasesSplitsByCommasChineseCommasAndNewlinesAndDeduplicates() {
        let aliases = KnowledgeStore.parseAliases("a, b，c\nb\n , d\r\nA")
        XCTAssertEqual(aliases, ["a", "b", "c", "d", "A"])
        XCTAssertTrue(KnowledgeStore.parseAliases("  \n , ， ").isEmpty)
    }

    // MARK: - Enable / disable / delete / clear

    func testDisableDocumentExcludesFromRetrievalAndReenableRestores() throws {
        let (store, dir) = makeStore()
        defer { removeDirectory(dir) }

        let result = try store.importFile(at: try sampleURL())
        let documentID = result.document.id
        XCTAssertTrue(store.retrieve(query: "mitosis meiosis").contains(where: {
            $0.chunk.id == "json/biology-midterm-sample/bio-q12"
        }))
        XCTAssertEqual(store.enabledQACount, 5)
        XCTAssertEqual(store.enabledNoteCount, 2)

        try store.setEnabled(false, forDocumentID: documentID)
        XCTAssertFalse(store.documents[0].isEnabled)
        XCTAssertEqual(store.enabledQACount, 0)
        XCTAssertEqual(store.enabledNoteCount, 0)
        XCTAssertEqual(store.chunkCount(forDocumentID: documentID), 7)
        XCTAssertTrue(store.retrieve(query: "mitosis meiosis").isEmpty)

        let (reloaded, _) = makeStore(directory: dir)
        XCTAssertFalse(reloaded.documents[0].isEnabled)
        XCTAssertTrue(reloaded.retrieve(query: "mitosis meiosis").isEmpty)

        try store.setEnabled(true, forDocumentID: documentID)
        XCTAssertTrue(store.documents[0].isEnabled)
        XCTAssertEqual(store.enabledQACount, 5)
        XCTAssertEqual(store.enabledNoteCount, 2)
        XCTAssertTrue(store.retrieve(query: "mitosis meiosis").contains(where: {
            $0.chunk.id == "json/biology-midterm-sample/bio-q12"
        }))
    }

    func testSetEnabledForUnknownDocumentIsIdempotent() throws {
        let (store, dir) = makeStore()
        defer { removeDirectory(dir) }

        try store.setEnabled(false, forDocumentID: UUID())
        XCTAssertTrue(store.documents.isEmpty)
    }

    func testDeleteDocumentRemovesChunksAndPersists() throws {
        let (store, dir) = makeStore()
        defer { removeDirectory(dir) }

        let result = try store.importFile(at: try sampleURL())
        try store.deleteDocument(id: result.document.id)

        XCTAssertTrue(store.documents.isEmpty)
        XCTAssertTrue(store.chunks.isEmpty)
        XCTAssertEqual(store.enabledQACount, 0)
        XCTAssertTrue(store.retrieve(query: "mitosis").isEmpty)

        let (reloaded, _) = makeStore(directory: dir)
        XCTAssertTrue(reloaded.documents.isEmpty)
        XCTAssertTrue(reloaded.chunks.isEmpty)
    }

    func testDeleteAllClearsEverythingAndPersists() throws {
        let (store, dir) = makeStore()
        defer { removeDirectory(dir) }

        try store.importFile(at: try sampleURL())
        try store.quickAddQA(question: "What is ATP?", answerEn: "ATP is the energy currency.")
        XCTAssertEqual(store.documents.count, 2)

        try store.deleteAll()
        XCTAssertTrue(store.documents.isEmpty)
        XCTAssertTrue(store.chunks.isEmpty)
        XCTAssertTrue(store.retrieve(query: "ATP").isEmpty)

        let (reloaded, _) = makeStore(directory: dir)
        XCTAssertTrue(reloaded.documents.isEmpty)
        XCTAssertTrue(reloaded.chunks.isEmpty)
    }

    // MARK: - Status / corrupt file / path

    func testIndexStatusReflectsSemanticAvailability() {
        let dir = makeTempDirectory()
        defer { removeDirectory(dir) }

        let keywordOnly = KnowledgeStore(directory: dir, embedder: DisabledSemanticEmbedder())
        XCTAssertFalse(keywordOnly.isSemanticAvailable)
        XCTAssertEqual(keywordOnly.indexStatusText, "语义索引不可用，使用关键词检索")

        let semanticDir = makeTempDirectory()
        defer { removeDirectory(semanticDir) }
        let semantic = KnowledgeStore(
            directory: semanticDir,
            embedder: FakeSemanticEmbedder(isAvailable: true)
        )
        XCTAssertTrue(semantic.isSemanticAvailable)
        XCTAssertEqual(semantic.indexStatusText, "索引完成")
    }

    func testCorruptPersistenceFileFallsBackToEmptyStore() throws {
        let dir = makeTempDirectory()
        defer { removeDirectory(dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("not-json{{{".utf8).write(to: dir.appendingPathComponent("documents.json"))

        let (store, _) = makeStore(directory: dir)
        XCTAssertTrue(store.documents.isEmpty)
        XCTAssertTrue(store.chunks.isEmpty)

        let result = try store.importFile(at: try sampleURL())
        XCTAssertEqual(store.documents.count, 1)
        XCTAssertEqual(store.chunks.count, result.chunks.count)

        let (reloaded, _) = makeStore(directory: dir)
        XCTAssertEqual(reloaded.documents.count, 1)
    }

    func testDefaultDirectoryPathAndSnapshotFileName() {
        let directory = KnowledgeStore.defaultDirectory(fileManager: .default)
        XCTAssertTrue(directory.path.contains("JingYi"))
        XCTAssertTrue(directory.path.contains("knowledge"))
        XCTAssertEqual(KnowledgeStore.snapshotFileName, "documents.json")
        XCTAssertEqual(
            directory.appendingPathComponent(KnowledgeStore.snapshotFileName).lastPathComponent,
            "documents.json"
        )
    }
}
