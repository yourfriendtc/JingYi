import XCTest
@testable import JingYi

final class KnowledgeImporterTests: XCTestCase {

    private let fixedNow = Date(timeIntervalSince1970: 1_700_000_000)

    private func jsonEscaped(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
    }

    /// 每段 1399 字符（超过打包预算，所以每段独立成块），用于验证 JSON note 分块 / 冲突 / overlap 预算。
    private func longNoteText(paragraphs: Int = 4) -> String {
        let paragraph = Array(repeating: "word", count: 280).joined(separator: " ")
        return Array(repeating: paragraph, count: paragraphs).joined(separator: "\n\n")
    }

    private func packJSON(items: String, schemaVersion: String = "1") -> Data {
        Data("{\"schemaVersion\":\(schemaVersion),\"id\":\"test-pack\",\"title\":\"Test Pack\",\"items\":[\(items)]}".utf8)
    }

    private func assertThrows(
        _ expression: @autoclosure () throws -> KnowledgeImportResult,
        expected: KnowledgeImportError,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertThrowsError(try expression(), file: file, line: line) { error in
            XCTAssertEqual(error as? KnowledgeImportError, expected, file: file, line: line)
        }
    }

    // MARK: - v1.2 sample JSON

    func testImportMainSampleJSON() throws {
        let data = try TestFixtures.data(named: "prepared-content.sample", extension: "json")
        let result = try KnowledgeImporter.importJSON(
            data: data,
            sourceFileName: "prepared-content.sample.json",
            now: fixedNow
        )

        XCTAssertEqual(result.document.title, "生物期中复习（示例知识包）")
        XCTAssertEqual(result.document.stableID, "biology-midterm-sample")
        XCTAssertEqual(result.document.sourceFileName, "prepared-content.sample.json")
        XCTAssertEqual(result.document.importedAt, fixedNow)
        XCTAssertTrue(result.document.isEnabled)
        XCTAssertNotNil(result.document.rawText)
        XCTAssertTrue(result.warnings.isEmpty)

        XCTAssertEqual(result.chunks.count, 7)
        XCTAssertEqual(result.chunks.map(\.order), Array(0..<7))
        XCTAssertEqual(Set(result.chunks.map(\.id)).count, 7)
        for chunk in result.chunks {
            XCTAssertEqual(chunk.documentID, result.document.id)
            XCTAssertEqual(chunk.documentTitle, result.document.title)
        }

        let qa = try XCTUnwrap(result.chunks.first(where: { $0.id == "json/biology-midterm-sample/bio-q12" }))
        XCTAssertEqual(qa.itemTitle, "Mitosis vs. meiosis")
        XCTAssertEqual(qa.question, "What is the difference between mitosis and meiosis?")
        XCTAssertEqual(qa.aliases, [
            "How are mitosis and meiosis different?",
            "How does meiosis differ from mitosis?",
            "mitosis vs meiosis"
        ])
        XCTAssertEqual(qa.keywords, ["cell division", "gametes", "chromosomes", "body cells"])
        XCTAssertTrue(qa.answerZh?.contains("有丝分裂") ?? false)
        XCTAssertTrue(qa.answerEn?.contains("Mitosis produces") ?? false)
        XCTAssertEqual(qa.body, [qa.answerZh, qa.answerEn].compactMap { $0 }.joined(separator: "\n"))

        let note = try XCTUnwrap(result.chunks.first(where: { $0.id == "json/biology-midterm-sample/bio-n7" }))
        XCTAssertNil(note.question)
        XCTAssertNil(note.answerZh)
        XCTAssertNil(note.answerEn)
        XCTAssertEqual(note.itemTitle, "Sleep and memory")
        XCTAssertTrue(note.body.contains("replay and prune"))

        XCTAssertEqual(result.chunks.filter { $0.question != nil }.count, 5)
        XCTAssertEqual(result.chunks.filter { $0.question == nil }.count, 2)
    }

    func testImportHalfCoveredSampleAndMainSampleRemainsUnchanged() throws {
        let halfData = try TestFixtures.data(named: "prepared-content.half-covered.sample", extension: "json")
        let half = try KnowledgeImporter.importJSON(
            data: halfData,
            sourceFileName: "prepared-content.half-covered.sample.json",
            now: fixedNow
        )

        XCTAssertEqual(half.chunks.count, 1)
        XCTAssertEqual(half.document.stableID, "half-covered-sample")
        XCTAssertEqual(half.document.title, "半覆盖测试夹具（仅用于验证 mixed 来源模式）")
        let chunk = half.chunks[0]
        XCTAssertEqual(chunk.id, "json/half-covered-sample/half-q1")
        XCTAssertEqual(chunk.itemTitle, "ATP and cellular respiration")
        XCTAssertEqual(chunk.question, "Why do cells need ATP, and how do they make most of it?")
        XCTAssertEqual(chunk.aliases.count, 2)
        XCTAssertTrue(chunk.aliases.contains("Why is ATP important, and where is most ATP produced?"))
        XCTAssertTrue(chunk.keywords.contains("mitochondria"))
        XCTAssertTrue(chunk.answerZh?.contains("能量货币") ?? false)
        XCTAssertFalse(chunk.answerZh?.contains("细胞呼吸") ?? true, "夹具只覆盖一半：缺少细胞呼吸如何产生大部分 ATP")
        XCTAssertTrue(chunk.answerEn?.contains("energy currency") ?? false)

        // R3：不改主 sample 的 bio-q12 语义，不把 half-covered 混入主 sample
        let mainData = try TestFixtures.data(named: "prepared-content.sample", extension: "json")
        let main = try KnowledgeImporter.importJSON(data: mainData)
        XCTAssertEqual(main.chunks.count, 7)
        XCTAssertFalse(main.chunks.contains(where: { $0.id.contains("half-q1") }))
        let bio = try XCTUnwrap(main.chunks.first(where: { $0.id == "json/biology-midterm-sample/bio-q12" }))
        XCTAssertEqual(bio.question, "What is the difference between mitosis and meiosis?")
    }

    // MARK: - JSON note chunking / chunk ID conflict

    func testJSONNoteIsChunkedWithHardLimitInheritedTitleUniqueIDsAndContinuousOrder() throws {
        let noteText = longNoteText(paragraphs: 4)
        let items = """
        {"id":"q1","type":"qa","question":"First question?","answerEn":"First answer."},
        {"id":"long-note","type":"note","title":"Long note title","aliases":["alias one"],"keywords":["key one"],"text":"\(jsonEscaped(noteText))"},
        {"id":"q2","type":"qa","question":"Last question?","answerEn":"Last answer."}
        """
        let result = try KnowledgeImporter.importJSON(data: packJSON(items: items), now: fixedNow)

        let noteChunks = result.chunks.filter { $0.id.hasPrefix("json/test-pack/long-note") }
        XCTAssertGreaterThanOrEqual(noteChunks.count, 2, "超长 JSON note 必须由 KnowledgeChunker 拆成多块")

        XCTAssertEqual(result.chunks.first?.id, "json/test-pack/q1")
        XCTAssertEqual(result.chunks.last?.id, "json/test-pack/q2")
        XCTAssertEqual(result.chunks.map(\.order), Array(0..<result.chunks.count), "order 必须跨 item 连续")
        XCTAssertEqual(Set(result.chunks.map(\.id)).count, result.chunks.count, "chunk ID 必须唯一")

        let expectedIDs = (0..<noteChunks.count).map { index in
            index == 0 ? "json/test-pack/long-note" : "json/test-pack/long-note#chunk-\(index)"
        }
        XCTAssertEqual(noteChunks.map(\.id), expectedIDs)
        XCTAssertEqual(noteChunks.map(\.order), Array(1..<(1 + noteChunks.count)))

        for chunk in noteChunks {
            XCTAssertFalse(chunk.body.isEmpty)
            XCTAssertLessThanOrEqual(chunk.body.count, 1500, "note 每个 chunk 必须 ≤ 1500 字符")
            XCTAssertEqual(chunk.itemTitle, "Long note title", "note chunk 必须继承条目标题")
            XCTAssertEqual(chunk.documentTitle, "Test Pack")
            XCTAssertEqual(chunk.documentID, result.document.id)
            XCTAssertNil(chunk.question)
            XCTAssertNil(chunk.answerZh)
            XCTAssertNil(chunk.answerEn)
            XCTAssertEqual(chunk.aliases, ["alias one"])
            XCTAssertEqual(chunk.keywords, ["key one"])
        }
        // 相邻块在剩余预算内保留 overlap（正文 1399，剩余预算 100，overlap 99，总长 1499）
        for index in 1..<noteChunks.count {
            XCTAssertGreaterThan(noteChunks[index].body.count, 1399, "相邻 note chunk 应包含 overlap")
        }
    }

    func testCrossPackChunkIDsAreUnambiguousAndEscaped() throws {
        func pack(id: String, itemID: String, text: String) -> Data {
            Data("{\"schemaVersion\":1,\"id\":\"\(id)\",\"title\":\"T\",\"items\":[{\"id\":\"\(itemID)\",\"type\":\"note\",\"text\":\"\(text)\"}]}".utf8)
        }
        let first = try KnowledgeImporter.importJSON(data: pack(id: "a", itemID: "b/c", text: "First."))
        let second = try KnowledgeImporter.importJSON(data: pack(id: "a/b", itemID: "c", text: "Second."))
        let third = try KnowledgeImporter.importJSON(data: pack(id: "a%2Fb", itemID: "c", text: "Third."))

        // 旧实现会拼出相同的 "a/b/c"；现在分隔符与 % 都被转义/命名空间化，互不冲突。
        XCTAssertEqual(first.chunks[0].id, "json/a/b%2Fc")
        XCTAssertEqual(second.chunks[0].id, "json/a%2Fb/c")
        XCTAssertEqual(third.chunks[0].id, "json/a%252Fb/c")
        XCTAssertEqual(Set([first, second, third].map { $0.chunks[0].id }).count, 3)
    }

    func testNoteChunkSuffixDoesNotCollideWithExplicitEscapedItemID() throws {
        let items = """
        {"id":"long-note","type":"note","title":"Long","text":"\(jsonEscaped(longNoteText(paragraphs: 4)))"},
        {"id":"long-note#chunk-1","type":"note","title":"Explicit","text":"Another note."}
        """
        let result = try KnowledgeImporter.importJSON(data: packJSON(items: items))
        let ids = result.chunks.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertTrue(ids.contains("json/test-pack/long-note"))
        XCTAssertTrue(ids.contains("json/test-pack/long-note#chunk-1"))
        XCTAssertTrue(ids.contains("json/test-pack/long-note%23chunk-1"), "显式 item id 中的 # 必须被转义，避免与 note 拆分后缀冲突")
        XCTAssertEqual(result.chunks.count, 5)
        XCTAssertEqual(result.chunks.last?.id, "json/test-pack/long-note%23chunk-1")
    }

    // MARK: - Markdown / TXT

    func testImportMarkdownSample() throws {
        let data = try TestFixtures.data(named: "lecture-notes.sample", extension: "md")
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        let result = try KnowledgeImporter.importMarkdown(
            text: text,
            fileName: "lecture-notes.sample.md",
            now: fixedNow
        )

        XCTAssertEqual(result.document.title, "lecture-notes.sample")
        XCTAssertEqual(result.document.sourceFileName, "lecture-notes.sample.md")
        XCTAssertEqual(result.document.rawText, text)
        XCTAssertEqual(result.document.importedAt, fixedNow)
        XCTAssertTrue(result.document.isEnabled)
        XCTAssertTrue(result.document.stableID.hasPrefix("text/md/lecture-notes.sample/"))
        XCTAssertGreaterThan(result.chunks.count, 1)

        let titles = Set(result.chunks.compactMap(\.itemTitle))
        XCTAssertTrue(titles.contains("Sleep and memory"))
        XCTAssertTrue(titles.contains("Cellular respiration"))
        XCTAssertTrue(titles.contains("Classroom reminders"))

        XCTAssertEqual(result.chunks.map(\.order), Array(0..<result.chunks.count))
        XCTAssertEqual(Set(result.chunks.map(\.id)).count, result.chunks.count)
        for chunk in result.chunks {
            XCTAssertFalse(chunk.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            XCTAssertLessThanOrEqual(chunk.body.count, 1500)
            XCTAssertFalse(chunk.body.contains("#"))
            XCTAssertFalse(chunk.body.contains("**"))
            XCTAssertNil(chunk.question)
            XCTAssertNil(chunk.answerZh)
            XCTAssertNil(chunk.answerEn)
            XCTAssertTrue(chunk.aliases.isEmpty)
            XCTAssertEqual(chunk.documentID, result.document.id)
            XCTAssertEqual(chunk.documentTitle, result.document.title)
            XCTAssertEqual(chunk.id, "\(result.document.stableID)/chunk-\(chunk.order)")
        }

        let sleep = try XCTUnwrap(result.chunks.first(where: { $0.itemTitle == "Sleep and memory" }))
        XCTAssertTrue(sleep.body.contains("hippocampus"))
        XCTAssertTrue(sleep.body.contains("REM sleep"), "同一节的小段落应合并到同一块")

        let reminders = try XCTUnwrap(result.chunks.first(where: { $0.itemTitle == "Classroom reminders" }))
        XCTAssertTrue(reminders.body.contains("Thursday's class"))
    }

    func testImportTextPlainTextProducesChunkWithoutHeadings() throws {
        let result = try KnowledgeImporter.importText(
            text: "Plain text paragraph for testing.\n\nSecond paragraph.",
            fileName: "notes.txt",
            now: fixedNow
        )
        XCTAssertEqual(result.document.title, "notes")
        XCTAssertEqual(result.document.sourceFileName, "notes.txt")
        XCTAssertEqual(result.chunks.count, 1)
        XCTAssertNil(result.chunks[0].itemTitle)
        XCTAssertTrue(result.chunks[0].body.contains("Plain text paragraph"))
        XCTAssertTrue(result.chunks[0].body.contains("Second paragraph."))
    }

    func testMarkdownStableIDIsDeterministicAndContentSensitive() throws {
        let lf = "# A\nalpha beta gamma."
        let crlf = "# A\r\nalpha beta gamma."
        let first = try KnowledgeImporter.importMarkdown(text: lf, fileName: "doc.md", now: Date(timeIntervalSince1970: 1))
        let second = try KnowledgeImporter.importMarkdown(text: lf, fileName: "doc.md", now: Date(timeIntervalSince1970: 2))
        let windowsLineEndings = try KnowledgeImporter.importMarkdown(text: crlf, fileName: "doc.md")
        let changed = try KnowledgeImporter.importMarkdown(text: "# A\nalpha beta delta.", fileName: "doc.md")

        XCTAssertEqual(first.document.stableID, second.document.stableID)
        XCTAssertEqual(first.document.stableID, windowsLineEndings.document.stableID)
        XCTAssertEqual(first.chunks.map(\.id), second.chunks.map(\.id))
        XCTAssertNotEqual(first.document.stableID, changed.document.stableID)
        XCTAssertNotEqual(first.document.id, second.document.id)
    }

    func testSameContentDifferentFileFormatsHaveDifferentStableAndChunkIDs() throws {
        let content = "# Cells\n\nCells store energy in ATP and release it when needed."
        let md = try KnowledgeImporter.importMarkdown(text: content, fileName: "notes.md", now: fixedNow)
        let markdown = try KnowledgeImporter.importMarkdown(text: content, fileName: "notes.markdown", now: fixedNow)
        let txt = try KnowledgeImporter.importText(text: content, fileName: "notes.txt", now: fixedNow)

        XCTAssertTrue(md.document.stableID.hasPrefix("text/md/notes/"))
        XCTAssertTrue(markdown.document.stableID.hasPrefix("text/markdown/notes/"))
        XCTAssertTrue(txt.document.stableID.hasPrefix("text/txt/notes/"))
        XCTAssertEqual(Set([md, markdown, txt].map { $0.document.stableID }).count, 3, "同内容同标题不同格式不得共用 stableID")

        let allChunkIDs = [md, markdown, txt].flatMap { $0.chunks.map(\.id) }
        XCTAssertEqual(Set(allChunkIDs).count, allChunkIDs.count, "不同格式的 chunk ID 也不得冲突")
        XCTAssertEqual(allChunkIDs.count, 3)
        // 内容哈希部分仍一致，仅格式命名空间不同
        XCTAssertEqual(md.document.stableID.split(separator: "/").last, txt.document.stableID.split(separator: "/").last)
    }

    func testLongMarkdownRespectsHardLimitAndKeepsOverlap() throws {
        let sentences = (0..<12).map {
            "Sentence \($0) explains how cells store and release energy in a controlled way."
        }
        let paragraph = sentences.joined(separator: " ")
        let text = (0..<8).map { _ in paragraph }.joined(separator: "\n\n")

        let result = try KnowledgeImporter.importMarkdown(text: text, fileName: "long.md")
        XCTAssertGreaterThan(result.chunks.count, 1)
        for chunk in result.chunks {
            XCTAssertFalse(chunk.body.isEmpty)
            XCTAssertLessThanOrEqual(chunk.body.count, 1500)
            XCTAssertNil(chunk.itemTitle)
        }

        var overlapFound = false
        for index in 1..<result.chunks.count {
            let previousSuffix = String(result.chunks[index - 1].body.suffix(40))
            if result.chunks[index].body.contains(previousSuffix) {
                overlapFound = true
            }
        }
        XCTAssertTrue(overlapFound, "相邻块应保留尾部重叠")
    }

    func testSingleOverlongSentenceIsHardSplitAtHardLimit() throws {
        let text = String(repeating: "a", count: 2000)
        let result = try KnowledgeImporter.importMarkdown(text: text, fileName: "long.txt")

        XCTAssertEqual(result.chunks.count, 2)
        XCTAssertEqual(result.chunks[0].body.count, 1500)
        XCTAssertLessThanOrEqual(result.chunks[1].body.count, 1500)
        XCTAssertNil(result.chunks[0].itemTitle)
        XCTAssertEqual(result.document.title, "long")
    }

    func testChunksPreferSentenceBoundaries() throws {
        let sentences = (0..<10).map {
            "Sentence number \($0) " + String(repeating: "x", count: 150) + "."
        }
        let text = sentences.joined(separator: " ")
        let result = try KnowledgeImporter.importMarkdown(text: text, fileName: "sentences.md")

        XCTAssertGreaterThan(result.chunks.count, 1)
        for chunk in result.chunks {
            XCTAssertLessThanOrEqual(chunk.body.count, 1500)
            XCTAssertTrue(chunk.body.hasSuffix("."), "块应在句子边界结束：\(chunk.body.suffix(20))")
        }
    }

    func testMarkdownAndTextEntryRejectOver10MBByUTF8Bytes() {
        let overAscii = String(repeating: "a", count: KnowledgeImporter.maxFileSize + 1)
        assertThrows(
            try KnowledgeImporter.importMarkdown(text: overAscii, fileName: "big.md"),
            expected: .fileTooLarge
        )
        assertThrows(
            try KnowledgeImporter.importText(text: overAscii, fileName: "big.txt"),
            expected: .fileTooLarge
        )

        // 3 字节中文字符：Character 数小于 10MB，但 UTF-8 字节数超过 10MB
        let cjk = String(repeating: "字", count: KnowledgeImporter.maxFileSize / 3 + 2)
        XCTAssertLessThan(cjk.count, KnowledgeImporter.maxFileSize)
        XCTAssertGreaterThan(cjk.utf8.count, KnowledgeImporter.maxFileSize)
        assertThrows(
            try KnowledgeImporter.importMarkdown(text: cjk, fileName: "big-cjk.md"),
            expected: .fileTooLarge
        )
    }

    func testOverlapRespectsRemainingHardLimitBudget() throws {
        let paraA = Array(repeating: "aaaa", count: 280).joined(separator: " ") // 1399 chars
        let paraB = Array(repeating: "bbbb", count: 278).joined(separator: " ") // 1389 chars
        XCTAssertEqual(paraA.count, 1399)
        XCTAssertEqual(paraB.count, 1389)

        let result = try KnowledgeImporter.importMarkdown(text: "\(paraA)\n\n\(paraB)", fileName: "overlap.md")
        XCTAssertEqual(result.chunks.count, 2)
        XCTAssertEqual(result.chunks[0].body, paraA)
        XCTAssertLessThanOrEqual(result.chunks[0].body.count, 1500)

        let second = result.chunks[1].body
        XCTAssertLessThanOrEqual(second.count, 1500, "加 overlap 后仍不得超过硬上限 1500")
        XCTAssertTrue(second.hasSuffix(paraB))
        let overlapLength = second.count - paraB.count - 1
        // 剩余预算 = 1500 - 1389 - 1 = 110；按词边界回退后重叠 80–110 字符
        XCTAssertGreaterThanOrEqual(overlapLength, 80)
        XCTAssertLessThanOrEqual(overlapLength, 110)
        let overlap = String(second.prefix(overlapLength))
        XCTAssertTrue(paraA.hasSuffix(overlap), "重叠部分必须是前一块的后缀")
    }

    func testOverlapSkippedWhenRemainingBudgetBelowMinimum() throws {
        let paraA = Array(repeating: "aaaa", count: 280).joined(separator: " ") // 1399 chars
        let paraB = Array(repeating: "bbbb", count: 290).joined(separator: " ") // 1449 chars
        XCTAssertEqual(paraB.count, 1449)

        // 剩余预算 = 1500 - 1449 - 1 = 50 < overlapMin(80) → 不加重叠
        let result = try KnowledgeImporter.importMarkdown(text: "\(paraA)\n\n\(paraB)", fileName: "overlap-skip.md")
        XCTAssertEqual(result.chunks.count, 2)
        XCTAssertEqual(result.chunks[0].body, paraA)
        XCTAssertEqual(result.chunks[1].body, paraB)
        XCTAssertLessThanOrEqual(result.chunks[1].body.count, 1500)
    }

    // MARK: - Validation errors

    func testInvalidSchemaVersion() {
        let data = packJSON(
            items: "{\"id\":\"q1\",\"type\":\"qa\",\"question\":\"Q?\",\"answerEn\":\"A.\"}",
            schemaVersion: "2"
        )
        assertThrows(try KnowledgeImporter.importJSON(data: data), expected: .invalidSchemaVersion)
        XCTAssertTrue(KnowledgeImportError.invalidSchemaVersion.errorDescription?.contains("schemaVersion") ?? false)
    }

    func testMissingRootFields() {
        let noID = Data("{\"schemaVersion\":1,\"title\":\"T\",\"items\":[{\"id\":\"q\",\"type\":\"qa\",\"question\":\"Q?\",\"answerEn\":\"A\"}]}".utf8)
        assertThrows(try KnowledgeImporter.importJSON(data: noID), expected: .missingRootField("id"))

        let noTitle = Data("{\"schemaVersion\":1,\"id\":\"p\",\"items\":[{\"id\":\"q\",\"type\":\"qa\",\"question\":\"Q?\",\"answerEn\":\"A\"}]}".utf8)
        assertThrows(try KnowledgeImporter.importJSON(data: noTitle), expected: .missingRootField("title"))

        let noItems = Data("{\"schemaVersion\":1,\"id\":\"p\",\"title\":\"T\"}".utf8)
        assertThrows(try KnowledgeImporter.importJSON(data: noItems), expected: .missingRootField("items"))
    }

    func testEmptyItemsRejected() {
        let data = packJSON(items: "")
        assertThrows(try KnowledgeImporter.importJSON(data: data), expected: .emptyPack)
    }

    func testMissingQuestionReportsItemIndex() {
        let data = packJSON(items: """
        {"id":"ok","type":"qa","question":"Valid?","answerEn":"Yes."},
        {"id":"bad","type":"qa","answerEn":"Only answer"}
        """)
        let expected = KnowledgeImportError.invalidItem(index: 2, reason: "缺少 question")
        assertThrows(try KnowledgeImporter.importJSON(data: data), expected: expected)
        XCTAssertTrue(expected.errorDescription?.contains("第 2 个条目") ?? false)
        XCTAssertTrue(expected.errorDescription?.contains("question") ?? false)
    }

    func testMissingAnswersRejected() {
        let data = packJSON(items: "{\"id\":\"q1\",\"type\":\"qa\",\"question\":\"Q?\"}")
        assertThrows(
            try KnowledgeImporter.importJSON(data: data),
            expected: .invalidItem(index: 1, reason: "缺少答案（answerZh 和 answerEn 至少填写一个）")
        )
    }

    func testNoteMissingTextRejected() {
        let data = packJSON(items: "{\"id\":\"n1\",\"type\":\"note\",\"title\":\"Note\"}")
        assertThrows(
            try KnowledgeImporter.importJSON(data: data),
            expected: .invalidItem(index: 1, reason: "缺少 text")
        )
    }

    func testInvalidItemTypeRejected() {
        let data = packJSON(items: "{\"id\":\"x1\",\"type\":\"essay\",\"question\":\"Q?\",\"answerEn\":\"A\"}")
        assertThrows(
            try KnowledgeImporter.importJSON(data: data),
            expected: .invalidItem(index: 1, reason: "type 必须为 qa 或 note")
        )
    }

    func testMissingItemIDAndTypeRejected() {
        let noItemID = packJSON(items: "{\"type\":\"note\",\"text\":\"Some text\"}")
        assertThrows(
            try KnowledgeImporter.importJSON(data: noItemID),
            expected: .invalidItem(index: 1, reason: "缺少 id")
        )

        let noType = packJSON(items: "{\"id\":\"n1\",\"text\":\"Some text\"}")
        assertThrows(
            try KnowledgeImporter.importJSON(data: noType),
            expected: .invalidItem(index: 1, reason: "缺少 type")
        )
    }

    func testDuplicateItemIDRejected() {
        let data = packJSON(items: """
        {"id":"dup","type":"note","text":"First"},
        {"id":"dup","type":"note","text":"Second"}
        """)
        let expected = KnowledgeImportError.duplicateItemID(index: 2, id: "dup")
        assertThrows(try KnowledgeImporter.importJSON(data: data), expected: expected)
        XCTAssertTrue(expected.errorDescription?.contains("重复") ?? false)
    }

    func testOptionalFieldTypeErrors() {
        let cases: [(String, KnowledgeImportError)] = [
            ("{\"id\":\"n1\",\"type\":\"note\",\"title\":123,\"text\":\"hello\"}",
             .invalidItem(index: 1, reason: "title 必须为字符串")),
            ("{\"id\":\"n1\",\"type\":\"note\",\"title\":null,\"text\":\"hello\"}",
             .invalidItem(index: 1, reason: "title 必须为字符串")),
            ("{\"id\":\"n1\",\"type\":\"note\",\"text\":\"hello\",\"aliases\":\"a\"}",
             .invalidItem(index: 1, reason: "aliases 必须为字符串数组")),
            ("{\"id\":\"n1\",\"type\":\"note\",\"text\":\"hello\",\"aliases\":[\"a\",2]}",
             .invalidItem(index: 1, reason: "aliases 必须为字符串数组")),
            ("{\"id\":\"n1\",\"type\":\"note\",\"text\":\"hello\",\"keywords\":[true]}",
             .invalidItem(index: 1, reason: "keywords 必须为字符串数组")),
            ("{\"id\":\"n1\",\"type\":\"note\",\"text\":\"hello\",\"keywords\":null}",
             .invalidItem(index: 1, reason: "keywords 必须为字符串数组")),
            ("{\"id\":\"q1\",\"type\":\"qa\",\"question\":\"Q?\",\"answerZh\":42,\"answerEn\":\"A.\"}",
             .invalidItem(index: 1, reason: "answerZh 必须为字符串")),
            ("{\"id\":\"q1\",\"type\":\"qa\",\"question\":\"Q?\",\"answerZh\":\"答\",\"answerEn\":[\"A.\"]}",
             .invalidItem(index: 1, reason: "answerEn 必须为字符串")),
            ("{\"id\":\"q1\",\"type\":\"qa\",\"question\":\"Q?\",\"answerZh\":null,\"answerEn\":\"A.\"}",
             .invalidItem(index: 1, reason: "answerZh 必须为字符串"))
        ]
        for (items, expected) in cases {
            assertThrows(try KnowledgeImporter.importJSON(data: packJSON(items: items)), expected: expected)
        }
    }

    func testRequiredFieldTypeErrors() {
        let cases: [(String, KnowledgeImportError)] = [
            ("{\"id\":1,\"type\":\"note\",\"text\":\"hello\"}",
             .invalidItem(index: 1, reason: "id 必须为字符串")),
            ("{\"id\":\"n1\",\"type\":2,\"text\":\"hello\"}",
             .invalidItem(index: 1, reason: "type 必须为字符串")),
            ("{\"id\":\"q1\",\"type\":\"qa\",\"question\":123,\"answerEn\":\"A.\"}",
             .invalidItem(index: 1, reason: "question 必须为字符串")),
            ("{\"id\":\"n1\",\"type\":\"note\",\"text\":[\"hello\"]}",
             .invalidItem(index: 1, reason: "text 必须为字符串"))
        ]
        for (items, expected) in cases {
            assertThrows(try KnowledgeImporter.importJSON(data: packJSON(items: items)), expected: expected)
        }
    }

    func testInvalidJSONRejected() {
        assertThrows(try KnowledgeImporter.importJSON(data: Data("{not json".utf8)), expected: .invalidJSON)
        assertThrows(try KnowledgeImporter.importJSON(data: Data("[1,2,3]".utf8)), expected: .invalidJSON)
    }

    func testInvalidUTF8Rejected() {
        assertThrows(
            try KnowledgeImporter.importJSON(data: Data([0xFF, 0xFE, 0xFD])),
            expected: .unreadableText
        )
    }

    func testFileTooLargeRejectedBeforeParsing() {
        let huge = Data(repeating: 0x20, count: KnowledgePackV1.maxFileSize + 1)
        assertThrows(try KnowledgeImporter.importJSON(data: huge), expected: .fileTooLarge)
        XCTAssertTrue(KnowledgeImportError.fileTooLarge.errorDescription?.contains("10 MB") ?? false)
    }

    func testUnknownFieldsIgnoredAndTextCleaned() throws {
        let json = """
        {
          "schemaVersion": 1,
          "id": "pack",
          "title": "Title",
          "unknownRoot": 123,
          "items": [
            {
              "id": "q1",
              "type": "qa",
              "title": "  Q title  ",
              "question": "  What is ATP?  ",
              "aliases": [" a ", "", "b"],
              "keywords": ["k1"],
              "answerZh": "  中文\\n\\n\\n\\n答案  ",
              "answerEn": "",
              "extra": true
            },
            {
              "id": "n1",
              "type": "note",
              "title": "Note",
              "text": "line 1\\n\\n\\n\\n\\nline 2"
            }
          ]
        }
        """
        let result = try KnowledgeImporter.importJSON(data: Data(json.utf8))
        XCTAssertEqual(result.chunks.count, 2)

        let qa = result.chunks[0]
        XCTAssertEqual(qa.itemTitle, "Q title")
        XCTAssertEqual(qa.question, "What is ATP?")
        XCTAssertEqual(qa.aliases, ["a", "b"])
        XCTAssertEqual(qa.keywords, ["k1"])
        XCTAssertEqual(qa.answerZh, "中文\n\n答案")
        XCTAssertNil(qa.answerEn)
        XCTAssertEqual(qa.body, "中文\n\n答案")

        let note = result.chunks[1]
        XCTAssertNil(note.question)
        XCTAssertEqual(note.itemTitle, "Note")
        // JSON note 走 KnowledgeChunker：段落间以单个换行合并（不再保留连续空行）
        XCTAssertEqual(note.body, "line 1\nline 2")
    }

    func testMoreThan2000ItemsAcceptedWithWarning() throws {
        var items: [String] = []
        items.reserveCapacity(2001)
        for index in 0..<2001 {
            items.append("{\"id\":\"q\(index)\",\"type\":\"qa\",\"question\":\"Question \(index)?\",\"answerEn\":\"Answer \(index).\"}")
        }
        let json = "{\"schemaVersion\":1,\"id\":\"big\",\"title\":\"Big\",\"items\":[\(items.joined(separator: ","))]}"
        let result = try KnowledgeImporter.importJSON(data: Data(json.utf8))

        XCTAssertEqual(result.chunks.count, 2001)
        XCTAssertEqual(result.warnings.count, 1)
        XCTAssertTrue(result.warnings[0].contains("2000"))
        XCTAssertEqual(result.chunks.last?.id, "json/big/q2000")
    }

    // MARK: - importFile dispatch

    func testImportFileDispatch() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("JingYiTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        // JSON
        let sampleData = try TestFixtures.data(named: "prepared-content.sample", extension: "json")
        let jsonURL = directory.appendingPathComponent("sample.json")
        try sampleData.write(to: jsonURL)
        let jsonResult = try KnowledgeImporter.importFile(at: jsonURL, now: fixedNow)
        XCTAssertEqual(jsonResult.chunks.count, 7)
        XCTAssertEqual(jsonResult.document.sourceFileName, "sample.json")

        // Markdown
        let mdURL = directory.appendingPathComponent("capture.md")
        try Data("# Heading\n\nSome lecture notes about osmosis.".utf8).write(to: mdURL)
        let mdResult = try KnowledgeImporter.importFile(at: mdURL, now: fixedNow)
        XCTAssertEqual(mdResult.document.title, "capture")
        XCTAssertEqual(mdResult.document.sourceFileName, "capture.md")
        XCTAssertEqual(mdResult.chunks.count, 1)
        XCTAssertEqual(mdResult.chunks[0].itemTitle, "Heading")
        XCTAssertTrue(mdResult.chunks[0].body.contains("osmosis"))

        // TXT
        let txtURL = directory.appendingPathComponent("notes.txt")
        try Data("Plain text notes.".utf8).write(to: txtURL)
        let txtResult = try KnowledgeImporter.importFile(at: txtURL, now: fixedNow)
        XCTAssertEqual(txtResult.document.title, "notes")
        XCTAssertEqual(txtResult.chunks.count, 1)

        // Empty markdown
        let emptyURL = directory.appendingPathComponent("empty.md")
        try Data("   \n\n  ".utf8).write(to: emptyURL)
        assertThrows(try KnowledgeImporter.importFile(at: emptyURL), expected: .emptyContent)

        // Unsupported extension
        let pdfURL = directory.appendingPathComponent("handout.pdf")
        try Data("not really a pdf".utf8).write(to: pdfURL)
        assertThrows(try KnowledgeImporter.importFile(at: pdfURL), expected: .unsupportedFileType("pdf"))

        // Missing file
        let missingURL = directory.appendingPathComponent("missing.json")
        assertThrows(try KnowledgeImporter.importFile(at: missingURL), expected: .unreadableText)

        // Too large file
        let hugeURL = directory.appendingPathComponent("huge.json")
        try Data(repeating: 0x20, count: KnowledgeImporter.maxFileSize + 1).write(to: hugeURL)
        assertThrows(try KnowledgeImporter.importFile(at: hugeURL), expected: .fileTooLarge)
    }

    func testErrorDescriptionsAreNonEmpty() {
        let errors: [KnowledgeImportError] = [
            .fileTooLarge,
            .unreadableText,
            .invalidJSON,
            .invalidSchemaVersion,
            .missingRootField("id"),
            .emptyPack,
            .invalidItem(index: 1, reason: "缺少 question"),
            .duplicateItemID(index: 2, id: "x"),
            .chunkIDConflict(index: 2, id: "p/n#chunk-1"),
            .unsupportedFileType("pdf"),
            .emptyContent
        ]
        for error in errors {
            XCTAssertFalse((error.errorDescription ?? "").isEmpty)
        }
    }
}
