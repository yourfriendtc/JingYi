import XCTest
@testable import JingYi

final class KnowledgeIDTests: XCTestCase {

    func testEncodeComponentEscapesDelimitersAndNonASCII() {
        XCTAssertEqual(KnowledgeID.encodeComponent("AZaz09-._~"), "AZaz09-._~")
        XCTAssertEqual(KnowledgeID.encodeComponent("a/b#c%d e"), "a%2Fb%23c%25d%20e")
        XCTAssertEqual(KnowledgeID.encodeComponent("中"), "%E4%B8%AD")
        XCTAssertEqual(KnowledgeID.encodeComponent(""), "")
    }

    func testJSONChunkBaseIsNamespacedAndInjective() {
        let first = KnowledgeID.jsonChunkBase(packID: "a", itemID: "b/c")
        let second = KnowledgeID.jsonChunkBase(packID: "a/b", itemID: "c")
        let third = KnowledgeID.jsonChunkBase(packID: "a%2Fb", itemID: "c")

        XCTAssertEqual(first, "json/a/b%2Fc")
        XCTAssertEqual(second, "json/a%2Fb/c")
        XCTAssertEqual(third, "json/a%252Fb/c")
        XCTAssertEqual(Set([first, second, third]).count, 3)
        XCTAssertNotEqual(KnowledgeID.jsonChunkBase(packID: "p", itemID: "n#chunk-1"), "json/p/n#chunk-1")
        XCTAssertEqual(KnowledgeID.jsonChunkBase(packID: "p", itemID: "n#chunk-1"), "json/p/n%23chunk-1")
    }

    func testNoteChunkID() {
        let base = KnowledgeID.jsonChunkBase(packID: "pack", itemID: "note")
        XCTAssertEqual(KnowledgeID.noteChunkID(base: base, index: 0), "json/pack/note")
        XCTAssertEqual(KnowledgeID.noteChunkID(base: base, index: 1), "json/pack/note#chunk-1")
        XCTAssertEqual(KnowledgeID.noteChunkID(base: base, index: 2), "json/pack/note#chunk-2")
    }

    func testTextDocumentStableIDIncludesFormatAndEscapedTitle() {
        let md = KnowledgeID.textDocumentStableID(format: "md", title: "notes", contentHash: "0123456789abcdef")
        let txt = KnowledgeID.textDocumentStableID(format: "txt", title: "notes", contentHash: "0123456789abcdef")
        XCTAssertEqual(md, "text/md/notes/0123456789abcdef")
        XCTAssertEqual(txt, "text/txt/notes/0123456789abcdef")
        XCTAssertNotEqual(md, txt)

        let escaped = KnowledgeID.textDocumentStableID(format: "md", title: "a/b#c", contentHash: "0123456789abcdef")
        XCTAssertEqual(escaped, "text/md/a%2Fb%23c/0123456789abcdef")
    }

    func testTextChunkIDUsesSlashAndOrder() {
        XCTAssertEqual(
            KnowledgeID.textChunkID(documentStableID: "text/md/notes/0123456789abcdef", order: 0),
            "text/md/notes/0123456789abcdef/chunk-0"
        )
        XCTAssertEqual(
            KnowledgeID.textChunkID(documentStableID: "text/md/notes/0123456789abcdef", order: 12),
            "text/md/notes/0123456789abcdef/chunk-12"
        )
    }
}
