import XCTest
@testable import JingYi

final class KnowledgeTokenizerTests: XCTestCase {

    func testNormalizeLowercasesCollapsesWhitespaceAndPrecomposes() {
        XCTAssertEqual(KnowledgeTokenizer.normalize("  HELLO   World\n\tNext  "), "hello world next")
        XCTAssertEqual(KnowledgeTokenizer.normalize("Cafe\u{301}"), "café")
        XCTAssertEqual(KnowledgeTokenizer.normalize(""), "")
    }

    func testNormalizeEnglishTokenHandlesCasePossessiveAndPlurals() {
        XCTAssertEqual(KnowledgeTokenizer.normalizeEnglishToken("Cells"), "cell")
        XCTAssertEqual(KnowledgeTokenizer.normalizeEnglishToken("Gametes"), "gamete")
        XCTAssertEqual(KnowledgeTokenizer.normalizeEnglishToken("studies"), "study")
        XCTAssertEqual(KnowledgeTokenizer.normalizeEnglishToken("classes"), "class")
        XCTAssertEqual(KnowledgeTokenizer.normalizeEnglishToken("meiosis's"), "meiosis")
        XCTAssertEqual(KnowledgeTokenizer.normalizeEnglishToken("analysis"), "analysis")
        XCTAssertEqual(KnowledgeTokenizer.normalizeEnglishToken("photosynthesis"), "photosynthesis")
        XCTAssertEqual(KnowledgeTokenizer.normalizeEnglishToken("ATP"), "atp")
    }

    func testTokensFilterStopwordsAndQuestionWords() {
        let tokens = KnowledgeTokenizer.tokens("What is the difference between mitosis and meiosis?")
        XCTAssertTrue(tokens.contains("difference"))
        XCTAssertTrue(tokens.contains("mitosis"))
        XCTAssertTrue(tokens.contains("meiosis"))
        for stopword in ["what", "is", "the", "between", "and"] {
            XCTAssertFalse(tokens.contains(stopword), "\(stopword) 应被过滤")
        }
    }

    func testTokensHandleCasePluralsAndMixedInput() {
        let tokens = KnowledgeTokenizer.tokens("  CELLS   cells cell's gametes  ")
        XCTAssertTrue(tokens.contains("cell"))
        XCTAssertTrue(tokens.contains("gamete"))
        XCTAssertFalse(tokens.contains("cells"))
        XCTAssertFalse(tokens.contains("CELLS"))
    }

    func testChineseAndMixedTextProduceCJKTokensWithoutCrashing() {
        let chinese = KnowledgeTokenizer.tokens("有丝分裂和减数分裂")
        XCTAssertFalse(chinese.isEmpty)
        XCTAssertTrue(chinese.contains(where: { $0.contains("有") || $0.contains("丝") }))

        let mixed = KnowledgeTokenizer.tokens("ATP 是细胞的能量货币")
        XCTAssertTrue(mixed.contains("atp"))
        XCTAssertTrue(mixed.contains(where: { KnowledgeTokenizer.containsCJK($0) }))
    }

    func testContainsCJK() {
        XCTAssertTrue(KnowledgeTokenizer.containsCJK("有丝分裂"))
        XCTAssertTrue(KnowledgeTokenizer.containsCJK("ATP 是能量"))
        XCTAssertFalse(KnowledgeTokenizer.containsCJK("mitosis and meiosis"))
        XCTAssertFalse(KnowledgeTokenizer.containsCJK(""))
    }

    func testEmptyAndWhitespaceInputsReturnNoTokens() {
        XCTAssertTrue(KnowledgeTokenizer.tokens("").isEmpty)
        XCTAssertTrue(KnowledgeTokenizer.tokens("   \n\t  ").isEmpty)
        let punctuation = KnowledgeTokenizer.tokens("... !!! ???")
        XCTAssertTrue(punctuation.allSatisfy { !$0.isEmpty })
    }
}
