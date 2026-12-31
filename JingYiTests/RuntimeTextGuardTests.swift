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

    func testEchoProgressReportsApproximateReadPosition() {
        let answer = "Mitosis produces two genetically identical body cells, while meiosis produces four gametes with half the chromosome number."

        let prefix = RuntimeTextSimilarity.echoProgress(
            captionEnglish: "Mitosis produces two genetically identical body cells.",
            answerEnglish: answer
        )
        XCTAssertTrue(prefix.isEcho)
        XCTAssertGreaterThan(prefix.progress, 0)
        XCTAssertLessThan(prefix.progress, 0.6)
        XCTAssertEqual(prefix.totalTokenCount, 17)
        XCTAssertLessThan(prefix.matchedTokenCount, prefix.totalTokenCount)

        let middle = RuntimeTextSimilarity.echoProgress(
            captionEnglish: "while meiosis produces four gametes",
            answerEnglish: answer
        )
        XCTAssertTrue(middle.isEcho)
        XCTAssertGreaterThan(middle.progress, prefix.progress)
        XCTAssertLessThan(middle.progress, 1.0)

        let full = RuntimeTextSimilarity.echoProgress(captionEnglish: answer, answerEnglish: answer)
        XCTAssertTrue(full.isEcho)
        XCTAssertEqual(full.progress, 1.0, accuracy: 0.0001)
        XCTAssertEqual(full.lastMatchedTokenIndex, full.totalTokenCount - 1)
        XCTAssertEqual(full.matchedTokenCount, full.totalTokenCount)

        let unrelated = RuntimeTextSimilarity.echoProgress(
            captionEnglish: "Why does sleep matter for memory?",
            answerEnglish: answer
        )
        XCTAssertFalse(unrelated.isEcho)
        XCTAssertEqual(unrelated.progress, 0, accuracy: 0.0001)
        XCTAssertNil(unrelated.lastMatchedTokenIndex)

        let short = RuntimeTextSimilarity.echoProgress(
            captionEnglish: "Mitosis produces",
            answerEnglish: answer
        )
        XCTAssertFalse(short.isEcho)
        XCTAssertEqual(short.progress, 0, accuracy: 0.0001)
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

    func testReadingEchoAcceptsShortPrefixAndSingleMisreadWord() {
        let answer = "I have found that mitosis produces two genetically identical body cells."

        let short = RuntimeTextSimilarity.readingEchoProgress(
            captionEnglish: "I have",
            answerEnglish: answer
        )
        XCTAssertTrue(short.isEcho)
        XCTAssertGreaterThan(short.progress, 0)
        XCTAssertLessThan(short.progress, 0.5)
        XCTAssertEqual(short.lastMatchedTokenIndex, 1)
        XCTAssertFalse(RuntimeTextSimilarity.isEcho(captionEnglish: "I have", answerEnglish: answer))

        let misread = RuntimeTextSimilarity.readingEchoProgress(
            captionEnglish: "mitosis produces two genetic",
            answerEnglish: answer
        )
        XCTAssertTrue(misread.isEcho)
        XCTAssertGreaterThan(misread.progress, short.progress)
        XCTAssertFalse(RuntimeTextSimilarity.isEcho(
            captionEnglish: "mitosis produces two genetic",
            answerEnglish: answer
        ))
    }

    func testReadingEchoRejectsUnrelatedAndTooShortText() {
        let answer = "I have found that mitosis produces two genetically identical body cells."
        XCTAssertFalse(RuntimeTextSimilarity.isReadingEcho(
            captionEnglish: "Why does sleep matter for memory?",
            answerEnglish: answer
        ))
        XCTAssertFalse(RuntimeTextSimilarity.isReadingEcho(captionEnglish: "I", answerEnglish: answer))
        XCTAssertFalse(RuntimeTextSimilarity.isReadingEcho(captionEnglish: "OK", answerEnglish: answer))
        XCTAssertFalse(RuntimeTextSimilarity.isReadingEcho(captionEnglish: "", answerEnglish: answer))
        XCTAssertFalse(RuntimeTextSimilarity.isReadingEcho(captionEnglish: "I have", answerEnglish: ""))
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
