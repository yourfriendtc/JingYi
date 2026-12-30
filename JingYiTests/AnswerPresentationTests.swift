import XCTest
@testable import JingYi

final class AnswerPresentationTests: XCTestCase {

    private func makeAnswer(
        status: AnswerStatus = .completed,
        chinese: String = "",
        english: String = "",
        mode: AnswerSourceMode? = nil,
        sourceTitles: [String] = [],
        errorMessage: String? = nil
    ) -> AIAnswer {
        AIAnswer(
            kind: .question,
            targetEnglish: "Why?",
            targetChinese: "为什么？",
            chinese: chinese,
            english: english,
            mode: mode,
            sourceTitles: sourceTitles,
            status: status,
            errorMessage: errorMessage
        )
    }

    func testSourceLabelMappingForAllModes() {
        XCTAssertNil(AnswerPresentation.sourceLabel(mode: nil, sourceTitles: []))
        XCTAssertNil(AnswerPresentation.sourceLabel(mode: nil, sourceTitles: ["细胞分裂"]))
        XCTAssertEqual(AnswerPresentation.sourceLabel(mode: .prepared, sourceTitles: []), "备课资料")
        XCTAssertEqual(AnswerPresentation.sourceLabel(mode: .mixed, sourceTitles: []), "备课资料 + AI 补充")
        XCTAssertEqual(AnswerPresentation.sourceLabel(mode: .general, sourceTitles: []), "AI 综合回答")
    }

    func testSourceTitleAppendedOnlyForPreparedAndMixed() {
        XCTAssertEqual(
            AnswerPresentation.sourceLabel(mode: .prepared, sourceTitles: ["细胞分裂"]),
            "备课资料 · 细胞分裂"
        )
        XCTAssertEqual(
            AnswerPresentation.sourceLabel(mode: .mixed, sourceTitles: ["ATP"]),
            "备课资料 + AI 补充 · ATP"
        )
        XCTAssertEqual(
            AnswerPresentation.sourceLabel(mode: .prepared, sourceTitles: ["   "]),
            "备课资料"
        )
        XCTAssertEqual(
            AnswerPresentation.sourceLabel(mode: .prepared, sourceTitles: ["第一个", "第二个"]),
            "备课资料 · 第一个"
        )
        XCTAssertEqual(
            AnswerPresentation.sourceLabel(mode: .general, sourceTitles: ["细胞分裂"]),
            "AI 综合回答",
            "general 不显示来源标题"
        )
    }

    func testPausedSuffixIsDisabledForCancelledAnswers() {
        let cancelledWithChinese = makeAnswer(status: .cancelled, chinese: "已显示部分", mode: .general)
        XCTAssertNil(AnswerPresentation.pausedSuffix(for: cancelledWithChinese))

        let cancelledWithEnglish = makeAnswer(status: .cancelled, english: "Partial", mode: .general)
        XCTAssertNil(AnswerPresentation.pausedSuffix(for: cancelledWithEnglish))

        let cancelledEmpty = makeAnswer(status: .cancelled)
        XCTAssertNil(AnswerPresentation.pausedSuffix(for: cancelledEmpty))

        let streaming = makeAnswer(status: .streaming, chinese: "正在回答")
        XCTAssertNil(AnswerPresentation.pausedSuffix(for: streaming))

        let completed = makeAnswer(status: .completed, chinese: "完成")
        XCTAssertNil(AnswerPresentation.pausedSuffix(for: completed))
    }

    func testErrorTextOnlyForFailed() {
        XCTAssertEqual(
            AnswerPresentation.errorText(for: makeAnswer(status: .failed, errorMessage: "AI 服务鉴权失败，请检查设置")),
            "AI 服务鉴权失败，请检查设置"
        )
        XCTAssertNil(AnswerPresentation.errorText(for: makeAnswer(status: .failed, errorMessage: nil)))
        XCTAssertNil(AnswerPresentation.errorText(for: makeAnswer(status: .failed, errorMessage: "")))
        XCTAssertNil(AnswerPresentation.errorText(for: makeAnswer(status: .streaming, errorMessage: "不应显示")))
        XCTAssertNil(AnswerPresentation.errorText(for: makeAnswer(status: .completed, errorMessage: "不应显示")))
    }

    func testVisibilityRules() {
        XCTAssertFalse(AnswerPresentation.isVisible(makeAnswer(status: .queued)))
        XCTAssertFalse(AnswerPresentation.isVisible(makeAnswer(status: .streaming, chinese: "部分")))
        XCTAssertTrue(AnswerPresentation.isVisible(makeAnswer(status: .completed, chinese: "完成")))
        XCTAssertFalse(AnswerPresentation.isVisible(makeAnswer(status: .completed, chinese: "   ", english: "")))
        XCTAssertTrue(AnswerPresentation.isVisible(makeAnswer(status: .failed, errorMessage: "AI 服务暂时不可用")))
        XCTAssertFalse(AnswerPresentation.isVisible(makeAnswer(status: .failed, errorMessage: nil)))
        XCTAssertFalse(AnswerPresentation.isVisible(makeAnswer(status: .failed, errorMessage: "")))
        XCTAssertFalse(AnswerPresentation.isVisible(makeAnswer(status: .cancelled, chinese: "已显示")))
        XCTAssertFalse(AnswerPresentation.isVisible(makeAnswer(status: .cancelled)))
    }

    func testAnswerFontRolesFollowSharedFontScale() {
        XCTAssertEqual(DisplayStyle.scaledFontSize(for: .englishCaption, scale: 1.0), 24.0, accuracy: 0.0001)
        XCTAssertEqual(DisplayStyle.scaledFontSize(for: .chineseCaption, scale: 1.0), 22.0, accuracy: 0.0001)

        XCTAssertEqual(DisplayStyle.scaledFontSize(for: .chineseAnswer, scale: 0.85), 18.7, accuracy: 0.0001)
        XCTAssertEqual(DisplayStyle.scaledFontSize(for: .chineseAnswer, scale: 1.0), 22.0, accuracy: 0.0001)
        XCTAssertEqual(DisplayStyle.scaledFontSize(for: .chineseAnswer, scale: 1.25), 27.5, accuracy: 0.0001)
        XCTAssertEqual(DisplayStyle.scaledFontSize(for: .chineseAnswer, scale: 1.5), 33.0, accuracy: 0.0001)

        XCTAssertEqual(DisplayStyle.scaledFontSize(for: .englishAnswer, scale: 0.85), 20.4, accuracy: 0.0001)
        XCTAssertEqual(DisplayStyle.scaledFontSize(for: .englishAnswer, scale: 1.0), 24.0, accuracy: 0.0001)
        XCTAssertEqual(DisplayStyle.scaledFontSize(for: .englishAnswer, scale: 1.25), 30.0, accuracy: 0.0001)
        XCTAssertEqual(DisplayStyle.scaledFontSize(for: .englishAnswer, scale: 1.5), 36.0, accuracy: 0.0001)

        for role in [DisplayTextRole.label, .status] {
            XCTAssertEqual(DisplayStyle.scaledFontSize(for: role, scale: 0.85), 15.0, accuracy: 0.0001, "标签/状态永不低于 15pt")
            XCTAssertEqual(DisplayStyle.scaledFontSize(for: role, scale: 1.25), 18.75, accuracy: 0.0001)
            XCTAssertEqual(DisplayStyle.scaledFontSize(for: role, scale: 1.5), 22.5, accuracy: 0.0001)
        }
    }

    func testMetaOnlyAndEmptyBodiesAreNotVisible() {
        XCTAssertTrue(AnswerPresentation.isMetaOnly("这个问题是……"))
        XCTAssertTrue(AnswerPresentation.isMetaOnly("The question asks what ATP is."))
        XCTAssertTrue(AnswerPresentation.isMetaOnly("Let me think…"))
        XCTAssertTrue(AnswerPresentation.isMetaOnly("我认为这是个好问题。"))
        XCTAssertTrue(AnswerPresentation.isMetaOnly("The question asks about mitosis. Let me think."))
        XCTAssertFalse(AnswerPresentation.isMetaOnly("我认为有丝分裂产生两个体细胞。"))
        XCTAssertFalse(AnswerPresentation.isMetaOnly("I think mitosis produces two body cells."))
        XCTAssertFalse(AnswerPresentation.isMetaOnly("The question asks about mitosis. Mitosis produces two body cells."))

        XCTAssertFalse(AnswerPresentation.isVisible(makeAnswer(status: .completed, chinese: "这个问题是……", english: "The question asks what ATP is.")))
        XCTAssertFalse(AnswerPresentation.isVisible(makeAnswer(status: .completed, chinese: "Let me think…", english: "我认为这是个好问题。")))
        XCTAssertFalse(AnswerPresentation.isVisible(makeAnswer(status: .completed, chinese: "   ", english: "  ")))
        XCTAssertTrue(AnswerPresentation.isVisible(makeAnswer(status: .completed, chinese: "   ", english: "Mitosis produces two body cells.")))
        XCTAssertFalse(AnswerPresentation.hasUsableBody(chinese: "这个问题是……", english: "The question asks what ATP is."))
        XCTAssertTrue(AnswerPresentation.hasUsableBody(chinese: "有丝分裂产生两个体细胞。", english: ""))
    }

    func testUsableBodyPreservesTextWithoutAddingFirstPersonPrefix() {
        XCTAssertEqual(
            AnswerPresentation.usableBody("  Mitosis produces two body cells.  "),
            "Mitosis produces two body cells."
        )
        XCTAssertEqual(
            AnswerPresentation.usableBody("有丝分裂产生两个体细胞。"),
            "有丝分裂产生两个体细胞。"
        )
        XCTAssertEqual(AnswerPresentation.usableBody("This is a good question."), "")
        XCTAssertEqual(AnswerPresentation.usableBody("  "), "")
        XCTAssertFalse(AnswerPresentation.usableBody("Mitosis produces two body cells.").hasPrefix("I think: "))
        XCTAssertFalse(AnswerPresentation.usableBody("有丝分裂产生两个体细胞。").hasPrefix("我认为："))
    }
}
