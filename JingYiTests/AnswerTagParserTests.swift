import XCTest
@testable import JingYi

final class AnswerTagParserTests: XCTestCase {

    // MARK: - Helpers

    private let validSources: Set<String> = ["P1", "P2", "P3", "P4"]
    private let titles: [String: String] = [
        "P1": "Mitosis vs. meiosis",
        "P2": "Sleep and memory",
        "P3": "ATP",
        "P4": "Photosynthesis"
    ]

    private struct ParseRun {
        let final: ParsedAnswer
        let snapshots: [ParsedAnswer]
    }

    /// 按 chunkSize 喂入并 finish。chunkSize=1 即逐字符。
    private func run(
        _ text: String,
        chunkSize: Int,
        valid: Set<String>? = nil,
        titles: [String: String]? = nil
    ) -> ParseRun {
        var parser = AnswerTagParser()
        var snapshots: [ParsedAnswer] = []
        let characters = Array(text)
        var index = 0
        while index < characters.count {
            let end = min(index + chunkSize, characters.count)
            let chunk = String(characters[index..<end])
            snapshots.append(parser.ingest(chunk))
            index = end
        }
        let final = parser.finish(
            validSourceIDs: valid ?? validSources,
            titles: titles ?? self.titles
        )
        return ParseRun(final: final, snapshots: snapshots)
    }

    private let preparedText = """
    <use>prepared</use>
    <sources>P1</sources>
    <zh>有丝分裂产生两个遗传信息相同的体细胞；减数分裂经过两次分裂，产生四个染色体数目减半的生殖细胞。</zh>
    <en>Mitosis produces two genetically identical body cells, while meiosis has two rounds of division and produces four gametes with half the chromosome number.</en>
    """

    private let mixedText = """
    <use>mixed</use>
    <sources>P2</sources>
    <zh>ATP 是细胞的主要能量货币。细胞用它来驱动主动运输、肌肉收缩和许多合成反应。</zh>
    <en>ATP is the cell's main energy currency. Cells use it to power active transport, muscle contraction, and many synthesis reactions.</en>
    """

    private let generalText = """
    <use>general</use>
    <sources>none</sources>
    <zh>《哈姆雷特》通常被认为是威廉·莎士比亚写的。</zh>
    <en>Hamlet is generally attributed to William Shakespeare.</en>
    """

    // MARK: - Standard outputs / chunk stability

    func testStandardPreparedOutputCharacterByCharacterAndChunked() {
        let expectedChinese = "有丝分裂产生两个遗传信息相同的体细胞；减数分裂经过两次分裂，产生四个染色体数目减半的生殖细胞。"
        let expectedEnglish = "Mitosis produces two genetically identical body cells, while meiosis has two rounds of division and produces four gametes with half the chromosome number."

        var baseline: ParsedAnswer?
        for chunkSize in 1...7 {
            let run = self.run(preparedText, chunkSize: chunkSize)
            XCTAssertEqual(run.final.mode, .prepared)
            XCTAssertEqual(run.final.sourceIDs, ["P1"])
            XCTAssertEqual(run.final.sourceTitles, ["Mitosis vs. meiosis"])
            XCTAssertEqual(run.final.chinese, expectedChinese)
            XCTAssertEqual(run.final.english, expectedEnglish)
            XCTAssertNil(run.final.warning)
            if let baseline {
                XCTAssertEqual(run.final, baseline, "chunkSize=\(chunkSize) 结果应与逐字符一致")
            } else {
                baseline = run.final
            }
        }

        // 逐字符流式过程中绝不暴露协议标签
        let charRun = self.run(preparedText, chunkSize: 1)
        for snapshot in charRun.snapshots {
            XCTAssertFalse(snapshot.chinese.contains("<zh>"))
            XCTAssertFalse(snapshot.chinese.contains("</zh>"))
            XCTAssertFalse(snapshot.chinese.contains("<en>"))
            XCTAssertFalse(snapshot.chinese.contains("</en>"))
            XCTAssertFalse(snapshot.english.contains("<en>"))
            XCTAssertFalse(snapshot.english.contains("</en>"))
            XCTAssertFalse(snapshot.english.contains("<use>"))
            XCTAssertFalse(snapshot.english.contains("<sources>"))
            XCTAssertFalse(snapshot.chinese.contains("<"))
            XCTAssertFalse(snapshot.english.contains("<"))
        }
    }

    func testStandardMixedOutput() {
        let run = self.run(mixedText, chunkSize: 2)
        XCTAssertEqual(run.final.mode, .mixed)
        XCTAssertEqual(run.final.sourceIDs, ["P2"])
        XCTAssertEqual(run.final.sourceTitles, ["Sleep and memory"])
        XCTAssertEqual(run.final.chinese, "ATP 是细胞的主要能量货币。细胞用它来驱动主动运输、肌肉收缩和许多合成反应。")
        XCTAssertEqual(run.final.english, "ATP is the cell's main energy currency. Cells use it to power active transport, muscle contraction, and many synthesis reactions.")
        XCTAssertNil(run.final.warning)
    }

    func testStandardGeneralOutput() {
        let run = self.run(generalText, chunkSize: 3)
        XCTAssertEqual(run.final.mode, .general)
        XCTAssertEqual(run.final.sourceIDs, [])
        XCTAssertEqual(run.final.sourceTitles, [])
        XCTAssertEqual(run.final.chinese, "《哈姆雷特》通常被认为是威廉·莎士比亚写的。")
        XCTAssertEqual(run.final.english, "Hamlet is generally attributed to William Shakespeare.")
        XCTAssertNil(run.final.warning)
    }

    func testUseTagSplitAcrossChunks() {
        var parser = AnswerTagParser()
        XCTAssertNil(parser.ingest("<u").mode)
        XCTAssertNil(parser.ingest("se>pre").mode)
        XCTAssertNil(parser.ingest("pared</us").mode)

        let parsed = parser.ingest("e><sources>P1</sources><zh>中文</zh><en>English</en>")
        XCTAssertEqual(parsed.mode, .prepared)
        XCTAssertEqual(parsed.sourceIDs, ["P1"])
        XCTAssertEqual(parsed.chinese, "中文")
        XCTAssertEqual(parsed.english, "English")
    }

    func testUseTagValueIsTrimmedAndLowercased() {
        let run = self.run("<use>  PREPARED  </use><sources>P1</sources><zh>中</zh><en>En</en>", chunkSize: 4)
        XCTAssertEqual(run.final.mode, .prepared)
    }

    func testFirstValidUseTagWins() {
        let text = "<use>bogus</use><use>mixed</use><sources>P2</sources><zh>中</zh><en>En</en>"
        let run = self.run(text, chunkSize: 5)
        XCTAssertEqual(run.final.mode, .mixed)
        XCTAssertEqual(run.final.sourceIDs, ["P2"])
    }

    func testUnclosedUseTagIsIgnored() {
        var parser = AnswerTagParser()
        let partial = parser.ingest("<use>prepared<zh>中文</zh><en>English</en>")
        XCTAssertNil(partial.mode)
        XCTAssertEqual(partial.chinese, "中文")
        XCTAssertEqual(partial.english, "English")

        let final = parser.finish(validSourceIDs: validSources, titles: titles)
        XCTAssertEqual(final.mode, .general)
        XCTAssertEqual(final.sourceIDs, [])
        XCTAssertNotNil(final.warning)
    }

    // MARK: - Sources parsing

    func testSourcesSplitByCommaChineseCommaAndWhitespace() {
        let run = self.run(
            "<use>prepared</use><sources>P1，P2 P3</sources><zh>中</zh><en>En</en>",
            chunkSize: 4
        )
        XCTAssertEqual(run.final.mode, .prepared)
        XCTAssertEqual(run.final.sourceIDs, ["P1", "P2", "P3"])
        XCTAssertEqual(run.final.sourceTitles, ["Mitosis vs. meiosis", "Sleep and memory", "ATP"])
    }

    func testLowercaseSourceIDsAreNormalized() {
        let run = self.run(
            "<use>mixed</use><sources>p1, P2</sources><zh>中</zh><en>En</en>",
            chunkSize: 3
        )
        XCTAssertEqual(run.final.mode, .mixed)
        XCTAssertEqual(run.final.sourceIDs, ["P1", "P2"])
    }

    func testDuplicateSourcesAreDeduplicatedPreservingOrder() {
        let run = self.run(
            "<use>prepared</use><sources>P1,P1,P2</sources><zh>中</zh><en>En</en>",
            chunkSize: 2
        )
        XCTAssertEqual(run.final.mode, .prepared)
        XCTAssertEqual(run.final.sourceIDs, ["P1", "P2"])
        XCTAssertEqual(run.final.sourceTitles, ["Mitosis vs. meiosis", "Sleep and memory"])
    }

    func testDuplicateSourceTitlesAreDeduplicated() {
        let sameTitle = ["P1": "Same title", "P2": "Same title"]
        let run = self.run(
            "<use>prepared</use><sources>P1,P2</sources><zh>中</zh><en>En</en>",
            chunkSize: 4,
            titles: sameTitle
        )
        XCTAssertEqual(run.final.mode, .prepared)
        XCTAssertEqual(run.final.sourceIDs, ["P1", "P2"])
        XCTAssertEqual(run.final.sourceTitles, ["Same title"])
    }

    func testSourcesCappedAtThree() {
        let run = self.run(
            "<use>prepared</use><sources>P1,P2,P3,P4</sources><zh>中</zh><en>En</en>",
            chunkSize: 4
        )
        XCTAssertEqual(run.final.mode, .prepared)
        XCTAssertEqual(run.final.sourceIDs, ["P1", "P2", "P3"])
        XCTAssertNotNil(run.final.warning)
    }

    func testUnknownTitleIsNotShown() {
        let run = self.run(
            "<use>prepared</use><sources>P1,P2</sources><zh>中</zh><en>En</en>",
            chunkSize: 4,
            titles: ["P1": "Known title"]
        )
        XCTAssertEqual(run.final.mode, .prepared)
        XCTAssertEqual(run.final.sourceIDs, ["P1", "P2"])
        XCTAssertEqual(run.final.sourceTitles, ["Known title"])
    }

    func testInvalidSourceTokenIgnoredWithWarning() {
        let run = self.run(
            "<use>prepared</use><sources>P1,foo,P2</sources><zh>中</zh><en>En</en>",
            chunkSize: 4
        )
        XCTAssertEqual(run.final.mode, .prepared)
        XCTAssertEqual(run.final.sourceIDs, ["P1", "P2"])
        XCTAssertNotNil(run.final.warning)
    }

    // MARK: - Source validation / downgrade (M1 required)

    func testPreparedWithSourcesNoneDowngradesToGeneral() {
        let text = "<use>prepared</use><sources>none</sources><zh>中文回答</zh><en>English answer.</en>"
        let run = self.run(text, chunkSize: 1)
        XCTAssertEqual(run.final.mode, .general)
        XCTAssertEqual(run.final.sourceIDs, [])
        XCTAssertEqual(run.final.sourceTitles, [])
        XCTAssertEqual(run.final.chinese, "中文回答")
        XCTAssertEqual(run.final.english, "English answer.")
        XCTAssertNotNil(run.final.warning)
    }

    func testPreparedWithUnknownSourceDowngradesToGeneral() {
        let text = "<use>prepared</use><sources>P99</sources><zh>中文回答</zh><en>English answer.</en>"
        let run = self.run(text, chunkSize: 2, valid: ["P1", "P2"])
        XCTAssertEqual(run.final.mode, .general)
        XCTAssertEqual(run.final.sourceIDs, [])
        XCTAssertEqual(run.final.sourceTitles, [])
        XCTAssertEqual(run.final.chinese, "中文回答")
        XCTAssertEqual(run.final.english, "English answer.")
        XCTAssertNotNil(run.final.warning)
    }

    func testPreparedWithSomeValidSourcesKeepsValidOnly() {
        let text = "<use>prepared</use><sources>P99,P1</sources><zh>中文回答</zh><en>English answer.</en>"
        let run = self.run(text, chunkSize: 3, valid: ["P1", "P2"])
        XCTAssertEqual(run.final.mode, .prepared)
        XCTAssertEqual(run.final.sourceIDs, ["P1"])
        XCTAssertEqual(run.final.sourceTitles, ["Mitosis vs. meiosis"])
        XCTAssertNotNil(run.final.warning)
    }

    func testMixedWithValidSourceIsKept() {
        let text = "<use>mixed</use><sources>P3</sources><zh>中文回答</zh><en>English answer.</en>"
        let run = self.run(text, chunkSize: 2, valid: ["P1", "P3"])
        XCTAssertEqual(run.final.mode, .mixed)
        XCTAssertEqual(run.final.sourceIDs, ["P3"])
        XCTAssertEqual(run.final.sourceTitles, ["ATP"])
        XCTAssertNil(run.final.warning)
    }

    func testMixedWithInvalidSourceDowngradesToGeneral() {
        let text = "<use>mixed</use><sources>P3</sources><zh>中文回答</zh><en>English answer.</en>"
        let run = self.run(text, chunkSize: 2, valid: ["P1", "P2"])
        XCTAssertEqual(run.final.mode, .general)
        XCTAssertEqual(run.final.sourceIDs, [])
        XCTAssertEqual(run.final.sourceTitles, [])
        XCTAssertNotNil(run.final.warning)
    }

    func testMissingUseTagBecomesGeneralWithoutGuessingFromSources() {
        let text = "<sources>P1</sources><zh>中文回答</zh><en>English answer.</en>"
        let run = self.run(text, chunkSize: 2, valid: ["P1"])
        XCTAssertEqual(run.final.mode, .general)
        XCTAssertEqual(run.final.sourceIDs, [])
        XCTAssertEqual(run.final.sourceTitles, [])
        XCTAssertEqual(run.final.chinese, "中文回答")
        XCTAssertEqual(run.final.english, "English answer.")
        XCTAssertNotNil(run.final.warning)
    }

    func testGeneralClearsAnySources() {
        let text = "<use>general</use><sources>P1</sources><zh>中文回答</zh><en>English answer.</en>"
        let run = self.run(text, chunkSize: 2, valid: ["P1"])
        XCTAssertEqual(run.final.mode, .general)
        XCTAssertEqual(run.final.sourceIDs, [])
        XCTAssertEqual(run.final.sourceTitles, [])
    }

    // MARK: - Missing language / fallback

    func testMissingEnglishKeepsChineseAndWarns() {
        let text = "<use>prepared</use><sources>P1</sources><zh>只有中文</zh>"
        let run = self.run(text, chunkSize: 1, valid: ["P1"])
        XCTAssertEqual(run.final.mode, .prepared)
        XCTAssertEqual(run.final.chinese, "只有中文")
        XCTAssertEqual(run.final.english, "")
        XCTAssertEqual(run.final.sourceIDs, ["P1"])
        XCTAssertEqual(run.final.sourceTitles, ["Mitosis vs. meiosis"])
        XCTAssertNotNil(run.final.warning)
    }

    func testMissingChineseKeepsEnglishAndWarns() {
        let text = "<use>mixed</use><sources>P2</sources><en>Only English.</en>"
        let run = self.run(text, chunkSize: 2, valid: ["P2"])
        XCTAssertEqual(run.final.mode, .mixed)
        XCTAssertEqual(run.final.chinese, "")
        XCTAssertEqual(run.final.english, "Only English.")
        XCTAssertNotNil(run.final.warning)
    }

    func testPlainEnglishTextWithoutTagsFallsBackToGeneral() {
        let text = "Photosynthesis converts light energy into chemical energy."
        let run = self.run(text, chunkSize: 3)
        XCTAssertEqual(run.final.mode, .general)
        XCTAssertEqual(run.final.sourceIDs, [])
        XCTAssertEqual(run.final.sourceTitles, [])
        XCTAssertEqual(run.final.chinese, "")
        XCTAssertEqual(run.final.english, text)
        XCTAssertNotNil(run.final.warning)
    }

    func testPlainChineseTextWithoutTagsFallsBackToChinese() {
        let text = "光合作用把光能转化为化学能。"
        let run = self.run(text, chunkSize: 1)
        XCTAssertEqual(run.final.mode, .general)
        XCTAssertEqual(run.final.chinese, text)
        XCTAssertEqual(run.final.english, "")
        XCTAssertNotNil(run.final.warning)
    }

    func testTagsOnlyWithNoBodyReturnsEmptyBodies() {
        let text = "<use>general</use><sources>none</sources>"
        let run = self.run(text, chunkSize: 1)
        XCTAssertEqual(run.final.mode, .general)
        XCTAssertEqual(run.final.sourceIDs, [])
        XCTAssertEqual(run.final.chinese, "")
        XCTAssertEqual(run.final.english, "")
    }

    func testStrayTextOutsideTagsBecomesFallbackBody() {
        let text = "<use>prepared</use><sources>P99</sources>Some stray answer."
        let run = self.run(text, chunkSize: 3, valid: ["P1"])
        XCTAssertEqual(run.final.mode, .general)
        XCTAssertEqual(run.final.sourceIDs, [])
        XCTAssertEqual(run.final.english, "Some stray answer.")
        XCTAssertNotNil(run.final.warning)
    }

    // MARK: - Fences / malformed format / cleanup

    func testCodeFenceWrappedOutputParses() {
        let text = "```text\n\(preparedText)\n```"
        let run = self.run(text, chunkSize: 4)
        XCTAssertEqual(run.final.mode, .prepared)
        XCTAssertEqual(run.final.sourceIDs, ["P1"])
        XCTAssertEqual(run.final.sourceTitles, ["Mitosis vs. meiosis"])
        XCTAssertTrue(run.final.chinese.hasPrefix("有丝分裂"))
        XCTAssertTrue(run.final.english.hasPrefix("Mitosis produces"))
        XCTAssertFalse(run.final.chinese.contains("```"))
        XCTAssertFalse(run.final.english.contains("```"))
    }

    func testOpeningFenceOnlyIsNotShownAsBody() {
        var parser = AnswerTagParser()
        let partial = parser.ingest("```")
        XCTAssertNil(partial.mode)
        XCTAssertEqual(partial.chinese, "")
        XCTAssertEqual(partial.english, "")

        let next = parser.ingest("text\n<use>general</use><sources>none</sources><zh>中文</zh><en>English</en>")
        XCTAssertEqual(next.mode, .general)
        XCTAssertEqual(next.chinese, "中文")
        XCTAssertEqual(next.english, "English")
    }

    func testTrailingFenceWithoutClosingEnIsStripped() {
        let text = "```text\n<use>general</use><sources>none</sources><zh>中文</zh><en>English\n```"
        let run = self.run(text, chunkSize: 1)
        XCTAssertEqual(run.final.mode, .general)
        XCTAssertEqual(run.final.chinese, "中文")
        XCTAssertEqual(run.final.english, "English")
    }

    func testUnclosedZhEndsAtEn() {
        let text = "<use>general</use><sources>none</sources><zh>中文回答<en>English answer.</en>"
        let run = self.run(text, chunkSize: 2)
        XCTAssertEqual(run.final.mode, .general)
        XCTAssertEqual(run.final.chinese, "中文回答")
        XCTAssertEqual(run.final.english, "English answer.")
    }

    func testTrailingPartialClosingTagIsStripped() {
        var parser = AnswerTagParser()
        let first = parser.ingest("<use>general</use><sources>none</sources><zh>中文回答</z")
        XCTAssertEqual(first.chinese, "中文回答")
        XCTAssertEqual(first.english, "")

        let second = parser.ingest("h><en>English answer.</en>")
        XCTAssertEqual(second.chinese, "中文回答")
        XCTAssertEqual(second.english, "English answer.")
    }

    func testContentContainingAngleBracketsIsPreserved() {
        let text = "<use>general</use><sources>none</sources><zh>如果 x < y，则结论成立。</zh><en>The inequality x < y holds.</en>"
        let run = self.run(text, chunkSize: 1)
        XCTAssertEqual(run.final.mode, .general)
        XCTAssertEqual(run.final.chinese, "如果 x < y，则结论成立。")
        XCTAssertEqual(run.final.english, "The inequality x < y holds.")
    }

    func testLightMarkdownCleanup() {
        let text = "<use>general</use><sources>none</sources><zh># 标题\n**重点**内容</zh><en>**Bold** text</en>"
        let run = self.run(text, chunkSize: 4)
        XCTAssertEqual(run.final.chinese, "标题\n重点内容")
        XCTAssertEqual(run.final.english, "Bold text")
    }

    func testExcessBlankLinesCollapsed() {
        let text = "<use>general</use><sources>none</sources><zh>第一段\n\n\n\n第二段</zh><en>First\n\n\n\nSecond</en>"
        let run = self.run(text, chunkSize: 4)
        XCTAssertEqual(run.final.chinese, "第一段\n\n第二段")
        XCTAssertEqual(run.final.english, "First\n\nSecond")
    }

    // MARK: - Idempotence

    func testFinishIsIdempotent() {
        var parser = AnswerTagParser()
        _ = parser.ingest(preparedText)

        let first = parser.finish(validSourceIDs: ["P1"], titles: ["P1": "Mitosis vs. meiosis"])
        let second = parser.finish(validSourceIDs: ["P1"], titles: ["P1": "Mitosis vs. meiosis"])
        XCTAssertEqual(first, second)

        let reparsed = parser.ingest("")
        XCTAssertEqual(reparsed.chinese, first.chinese)
        XCTAssertEqual(reparsed.english, first.english)
        XCTAssertEqual(reparsed.mode, first.mode)
        XCTAssertEqual(reparsed.sourceIDs, first.sourceIDs)
    }

    func testCharacterByCharacterMatchesSingleIngestAfterFinish() {
        var incremental = AnswerTagParser()
        for character in preparedText {
            _ = incremental.ingest(String(character))
        }
        let incrementalFinal = incremental.finish(
            validSourceIDs: ["P1"],
            titles: ["P1": "Mitosis vs. meiosis"]
        )

        var single = AnswerTagParser()
        _ = single.ingest(preparedText)
        let singleFinal = single.finish(
            validSourceIDs: ["P1"],
            titles: ["P1": "Mitosis vs. meiosis"]
        )

        XCTAssertEqual(incrementalFinal, singleFinal)
    }
}
