import XCTest
@testable import JingYi

private final class EmbeddingCallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func increment() {
        lock.lock()
        value += 1
        lock.unlock()
    }

    func reset() {
        lock.lock()
        value = 0
        lock.unlock()
    }
}

private struct CountingSemanticEmbedder: SemanticEmbedder {
    let identifier: String
    let isAvailable: Bool
    let counter: EmbeddingCallCounter
    let fixedVector: [Double]

    init(identifier: String = "counting-fake", counter: EmbeddingCallCounter, fixedVector: [Double] = [1, 0]) {
        self.identifier = identifier
        self.isAvailable = true
        self.counter = counter
        self.fixedVector = fixedVector
    }

    func embedding(for text: String) -> [Double]? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        counter.increment()
        return fixedVector
    }
}

@MainActor
final class EmbeddingCacheTests: XCTestCase {

    private func makeTempDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("JingYiEmbeddingCacheTests-\(UUID().uuidString)", isDirectory: true)
    }

    private func sampleURL() throws -> URL {
        try TestFixtures.url(named: "prepared-content.sample", extension: "json")
    }

    func testRecreatedStoreReusesPersistedEmbeddingsWithoutRebuilding() throws {
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let counter = EmbeddingCallCounter()
        let embedder = CountingSemanticEmbedder(counter: counter)

        let store = KnowledgeStore(directory: directory, embedder: embedder)
        _ = try store.importFile(at: try sampleURL())
        let firstBuildCalls = counter.count
        XCTAssertGreaterThan(firstBuildCalls, 0)
        let cacheURL = directory.appendingPathComponent(KnowledgeStore.embeddingCacheFileName)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cacheURL.path))

        counter.reset()
        let reloaded = KnowledgeStore(directory: directory, embedder: CountingSemanticEmbedder(counter: counter))
        XCTAssertTrue(reloaded.isSemanticAvailable)
        XCTAssertEqual(counter.count, 0, "有效缓存启动时不得重新逐 chunk 生成向量")
        XCTAssertEqual(reloaded.knowledgeVersion, store.knowledgeVersion)
        XCTAssertEqual(reloaded.chunks.count, store.chunks.count)
        XCTAssertFalse(reloaded.retrieve(query: "mitosis meiosis").isEmpty)
    }

    func testContentChangeInvalidatesOldEmbeddingsAndRebuilds() throws {
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let counter = EmbeddingCallCounter()
        let embedder = CountingSemanticEmbedder(counter: counter)
        let store = KnowledgeStore(directory: directory, embedder: embedder)

        _ = try store.importFile(at: try sampleURL())
        let v1 = store.knowledgeVersion
        XCTAssertNotEqual(v1, "0")

        counter.reset()
        let added = try store.quickAddQA(
            question: "What is photosynthesis?",
            answerZh: "光合作用把光能转化为化学能。",
            answerEn: "Photosynthesis converts light into chemical energy."
        )
        let v2 = store.knowledgeVersion
        XCTAssertNotEqual(v2, v1, "快速添加后 knowledgeVersion 必须变化")
        XCTAssertGreaterThan(counter.count, 0, "内容变化后必须重建向量")
        XCTAssertTrue(store.retrieve(query: "photosynthesis").contains(where: { $0.chunk.id == added.id }))

        let cacheData = try Data(contentsOf: directory.appendingPathComponent(KnowledgeStore.embeddingCacheFileName))
        let cache = try JSONDecoder().decode(EmbeddingCacheFile.self, from: cacheData)
        XCTAssertEqual(cache.knowledgeVersion, v2)
        XCTAssertEqual(cache.algorithmVersion, EmbeddingCacheFile.currentAlgorithmVersion)
        XCTAssertNotNil(cache.entries[added.id])

        let documentID = try XCTUnwrap(store.documents.first?.id)
        let v3 = store.knowledgeVersion
        try store.setEnabled(false, forDocumentID: documentID)
        XCTAssertNotEqual(store.knowledgeVersion, v3, "禁用后 knowledgeVersion 必须变化")

        let v4 = store.knowledgeVersion
        try store.deleteDocument(id: documentID)
        XCTAssertNotEqual(store.knowledgeVersion, v4, "删除后 knowledgeVersion 必须变化")

        let v5 = store.knowledgeVersion
        try store.deleteAll()
        XCTAssertNotEqual(store.knowledgeVersion, v5, "清空后 knowledgeVersion 必须变化")
        XCTAssertTrue(store.chunks.isEmpty)
    }

    func testEmbeddingCacheInvalidWhenAlgorithmOrEmbedderOrVersionChanges() throws {
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let counter = EmbeddingCallCounter()
        let embedder = CountingSemanticEmbedder(counter: counter)
        let store = KnowledgeStore(directory: directory, embedder: embedder)
        _ = try store.importFile(at: try sampleURL())

        let cacheURL = directory.appendingPathComponent(KnowledgeStore.embeddingCacheFileName)
        let originalData = try Data(contentsOf: cacheURL)
        let original = try JSONDecoder().decode(EmbeddingCacheFile.self, from: originalData)

        func writeModified(_ modify: (inout EmbeddingCacheFile) -> Void) throws {
            var copy = original
            modify(&copy)
            try JSONEncoder().encode(copy).write(to: cacheURL, options: .atomic)
        }

        // algorithmVersion 变化
        try writeModified { $0.algorithmVersion = "semantic-index-old" }
        counter.reset()
        _ = KnowledgeStore(directory: directory, embedder: CountingSemanticEmbedder(counter: counter))
        XCTAssertGreaterThan(counter.count, 0, "算法版本变化应使缓存失效")

        // embedderIdentifier 变化
        try writeModified { $0.embedderIdentifier = "another-embedder" }
        counter.reset()
        _ = KnowledgeStore(directory: directory, embedder: CountingSemanticEmbedder(counter: counter))
        XCTAssertGreaterThan(counter.count, 0, "embedder 标识变化应使缓存失效")

        // knowledgeVersion 变化
        try writeModified { $0.knowledgeVersion = "999" }
        counter.reset()
        _ = KnowledgeStore(directory: directory, embedder: CountingSemanticEmbedder(counter: counter))
        XCTAssertGreaterThan(counter.count, 0, "知识版本变化应使缓存失效")
    }

    func testDisabledEmbedderFallsBackToBM25WithoutCacheDependency() throws {
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = KnowledgeStore(directory: directory, embedder: DisabledSemanticEmbedder())
        _ = try store.importFile(at: try sampleURL())
        XCTAssertFalse(store.isSemanticAvailable)
        XCTAssertEqual(store.indexStatusText, "语义索引不可用，使用关键词检索")
        let hits = store.retrieve(query: "What is the difference between mitosis and meiosis?")
        XCTAssertTrue(hits.contains(where: { $0.chunk.id == "json/biology-midterm-sample/bio-q12" }))
        XCTAssertTrue(hits.allSatisfy { $0.semanticScore == nil })

        let reloaded = KnowledgeStore(directory: directory, embedder: DisabledSemanticEmbedder())
        XCTAssertFalse(reloaded.isSemanticAvailable)
        XCTAssertFalse(reloaded.retrieve(query: "mitosis meiosis").isEmpty)
    }
}
