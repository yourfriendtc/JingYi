import XCTest
@testable import JingYi

final class RuntimeTextGuardTests: XCTestCase {

    func testNormalizationLowercasesStripsPunctuationAndCollapsesWhitespace() {
        XCTAssertEqual(
            RuntimeTextNormalizer.normalize("  Why DOES Sleep—matter, for   memory?!  "),
            "why does sleep matter for memory"
        )
        XCTAssertEqual(RuntimeTextNormalizer.normalize("为什么睡眠？"), "为什么睡眠")
        XCTAssertEqual(RuntimeTextNormalizer.normalize("  ...  "), "")
        XCTAssertEqual(RuntimeTextNormalizer.tokens("为什么睡眠"), ["为", "什", "么", "睡", "眠"])
        XCTAssertEqual(
            RuntimeTextNormalizer.tokens("mitosis produces two body cells"),
            ["mitosis", "produces", "two", "body", "cells"]
        )
    }

    func testEchoDetectsEqualAndContainedAnswerText() {
        let answer = "Mitosis produces two genetically identical body cells, while meiosis produces four gametes with half the chromosome number."
        XCTAssertTrue(RuntimeTextSimilarity.isEcho(
            captionEnglish: "mitosis produces two genetically identical body cells while meiosis produces four gametes with half the chromosome number",
            answerEnglish: answer
        ))
        XCTAssertTrue(RuntimeTextSimilarity.isEcho(
            captionEnglish: "Mitosis produces two genetically identical body cells.",
            answerEnglish: answer
        ))
    }

    func testEchoIgnoresShortOrUnrelatedText() {
        let answer = "Mitosis produces two genetically identical body cells, while meiosis produces four gametes with half the chromosome number."
        XCTAssertFalse(RuntimeTextSimilarity.isEcho(captionEnglish: "Mitosis produces", answerEnglish: answer))
        XCTAssertFalse(RuntimeTextSimilarity.isEcho(
            captionEnglish: "Why does sleep matter for memory?",
            answerEnglish: answer
        ))
        XCTAssertFalse(RuntimeTextSimilarity.isEcho(captionEnglish: "", answerEnglish: answer))
        XCTAssertFalse(RuntimeTextSimilarity.isEcho(captionEnglish: "Mitosis produces two cells.", answerEnglish: ""))
    }

    func testSimilarityDetectsDuplicateQuestionsButNotDifferentOnes() {
        XCTAssertTrue(RuntimeTextSimilarity.isSimilar(
            "Why does sleep matter for memory?",
            "why does sleep matter for memory"
        ))
        XCTAssertTrue(RuntimeTextSimilarity.isSimilar(
            "Why does sleep matter for memory?",
            "Why does sleep matter for memory and learning?"
        ))
        XCTAssertFalse(RuntimeTextSimilarity.isSimilar(
            "Why does sleep matter for memory?",
            "How do cells repair DNA damage?"
        ))
        XCTAssertFalse(RuntimeTextSimilarity.isSimilar("What is mitosis?", "What is meiosis?"))
        XCTAssertFalse(RuntimeTextSimilarity.isSimilar("", "What is mitosis?"))
    }

    func testSignificantlyDifferentAnswers() {
        XCTAssertFalse(RuntimeTextSimilarity.isSignificantlyDifferent(
            currentEnglish: "Cells divide to grow and repair tissues.",
            currentChinese: "细胞分裂用于生长和修复组织。",
            newEnglish: "cells divide to grow and repair tissues",
            newChinese: "细胞分裂用于生长和修复组织"
        ))
        XCTAssertFalse(RuntimeTextSimilarity.isSignificantlyDifferent(
            currentEnglish: "Mitosis produces two body cells and meiosis produces four gametes.",
            currentChinese: "有丝分裂产生两个体细胞，减数分裂产生四个生殖细胞。",
            newEnglish: "Mitosis produces two body cells.",
            newChinese: "有丝分裂产生两个体细胞。"
        ))
        XCTAssertTrue(RuntimeTextSimilarity.isSignificantlyDifferent(
            currentEnglish: "Sleep helps the brain consolidate memories.",
            currentChinese: "睡眠帮助大脑巩固记忆。",
            newEnglish: "Mitosis produces two body cells.",
            newChinese: "有丝分裂产生两个体细胞。"
        ))
        XCTAssertFalse(RuntimeTextSimilarity.isSignificantlyDifferent(
            currentEnglish: "",
            currentChinese: "有丝分裂产生两个体细胞。",
            newEnglish: "",
            newChinese: "有丝分裂产生两个体细胞"
        ))
        XCTAssertTrue(RuntimeTextSimilarity.isSignificantlyDifferent(
            currentEnglish: "",
            currentChinese: "有丝分裂产生两个体细胞。",
            newEnglish: "",
            newChinese: "减数分裂产生四个生殖细胞。"
        ))
        XCTAssertTrue(RuntimeTextSimilarity.isSignificantlyDifferent(
            currentEnglish: "Something",
            currentChinese: "",
            newEnglish: "",
            newChinese: ""
        ))
    }
}
