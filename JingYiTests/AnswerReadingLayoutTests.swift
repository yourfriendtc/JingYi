import XCTest
@testable import JingYi

final class AnswerReadingLayoutTests: XCTestCase {

    func testSegmenterSplitsEnglishAndChineseSentences() {
        XCTAssertEqual(
            AnswerSegmenter.sentences("First sentence. Second sentence! Third question?"),
            ["First sentence.", "Second sentence!", "Third question?"]
        )
        XCTAssertEqual(
            AnswerSegmenter.sentences("第一句。第二句！第三句？"),
            ["第一句。", "第二句！", "第三句？"]
        )
        XCTAssertEqual(
            AnswerSegmenter.sentences("Line one\nLine two"),
            ["Line one", "Line two"]
        )
        XCTAssertEqual(
            AnswerSegmenter.sentences("No punctuation here"),
            ["No punctuation here"]
        )
        XCTAssertEqual(AnswerSegmenter.sentences(""), [])
        XCTAssertEqual(AnswerSegmenter.sentences("   \n  "), [])
    }

    func testEchoProgressMapsToAnswerSegment() {
        let segments = [
            "First short sentence.",
            "Second much longer sentence with many more words in it.",
            "Third sentence."
        ]
        XCTAssertEqual(AnswerSegmenter.targetSegmentIndex(progress: 0.05, segments: segments), 0)
        XCTAssertEqual(AnswerSegmenter.targetSegmentIndex(progress: 0.5, segments: segments), 1)
        XCTAssertEqual(AnswerSegmenter.targetSegmentIndex(progress: 0.95, segments: segments), 2)
        XCTAssertEqual(AnswerSegmenter.targetSegmentIndex(progress: 1.0, segments: segments), 2)
        XCTAssertEqual(AnswerSegmenter.targetSegmentIndex(progress: 0, segments: segments), 0)
        XCTAssertEqual(AnswerSegmenter.targetSegmentIndex(progress: 0.5, segments: []), 0)
    }

    func testLongAnswerOverflowingRequiresSegmentScroll() {
        let answerID = UUID()
        let answer = "First short sentence. Second much longer sentence with many more words in it. Third sentence."
        let segments = AnswerSegmenter.sentences(answer)
        let echo = RuntimeTextSimilarity.echoProgress(
            captionEnglish: "Second much longer sentence with many more words in it.",
            answerEnglish: answer
        )
        XCTAssertTrue(echo.isEcho)

        let expectedIndex = AnswerSegmenter.targetSegmentIndex(progress: echo.progress, segments: segments)
        XCTAssertEqual(expectedIndex, 1)

        let action = AnswerAutoScrollPlan.action(
            currentAnswerID: answerID,
            previousAnswerID: answerID,
            contentHeight: 900,
            viewportHeight: 400,
            progress: echo,
            progressAnswerID: answerID,
            segments: segments,
            userScrolled: false
        )
        XCTAssertEqual(action, .scrollToSegment(expectedIndex))
        XCTAssertTrue(AnswerAutoScrollPlan.isOverflowing(contentHeight: 900, viewportHeight: 400))
    }

    func testNewAnswerResetsToTop() {
        let oldAnswerID = UUID()
        let newAnswerID = UUID()
        let echo = AnswerEchoProgress(
            isEcho: true,
            matchedTokenCount: 3,
            lastMatchedTokenIndex: 2,
            totalTokenCount: 10,
            progress: 0.3
        )
        let action = AnswerAutoScrollPlan.action(
            currentAnswerID: newAnswerID,
            previousAnswerID: oldAnswerID,
            contentHeight: 900,
            viewportHeight: 400,
            progress: echo,
            progressAnswerID: oldAnswerID,
            segments: ["First sentence.", "Second sentence."],
            userScrolled: false
        )
        XCTAssertEqual(action, .scrollToTop)
    }

    func testNoOverflowDoesNotScroll() {
        let answerID = UUID()
        let echo = AnswerEchoProgress(
            isEcho: true,
            matchedTokenCount: 3,
            lastMatchedTokenIndex: 2,
            totalTokenCount: 10,
            progress: 0.5
        )
        XCTAssertFalse(AnswerAutoScrollPlan.isOverflowing(contentHeight: 300, viewportHeight: 400))
        XCTAssertFalse(AnswerAutoScrollPlan.isOverflowing(contentHeight: 401, viewportHeight: 400))
        XCTAssertEqual(
            AnswerAutoScrollPlan.action(
                currentAnswerID: answerID,
                previousAnswerID: answerID,
                contentHeight: 300,
                viewportHeight: 400,
                progress: echo,
                progressAnswerID: answerID,
                segments: ["First sentence.", "Second sentence."],
                userScrolled: false
            ),
            .none
        )
    }

    func testManualScrollPreventsAutoPullBack() {
        let answerID = UUID()
        let otherAnswerID = UUID()
        let echo = AnswerEchoProgress(
            isEcho: true,
            matchedTokenCount: 3,
            lastMatchedTokenIndex: 2,
            totalTokenCount: 10,
            progress: 0.5
        )
        let segments = ["First sentence.", "Second sentence."]

        XCTAssertEqual(
            AnswerAutoScrollPlan.action(
                currentAnswerID: answerID,
                previousAnswerID: answerID,
                contentHeight: 900,
                viewportHeight: 400,
                progress: echo,
                progressAnswerID: answerID,
                segments: segments,
                userScrolled: true
            ),
            .none,
            "用户手动滚动后同一答案不被自动拉回"
        )
        XCTAssertEqual(
            AnswerAutoScrollPlan.action(
                currentAnswerID: answerID,
                previousAnswerID: answerID,
                contentHeight: 900,
                viewportHeight: 400,
                progress: echo,
                progressAnswerID: otherAnswerID,
                segments: segments,
                userScrolled: false
            ),
            .none,
            "旧答案进度不得驱动新答案滚动"
        )
        XCTAssertEqual(
            AnswerAutoScrollPlan.action(
                currentAnswerID: answerID,
                previousAnswerID: answerID,
                contentHeight: 900,
                viewportHeight: 400,
                progress: nil,
                progressAnswerID: answerID,
                segments: segments,
                userScrolled: false
            ),
            .none,
            "无朗读进度不滚动"
        )
    }

    func testInitialLongAnswerScrollsToTopBeforeReading() {
        let answerID = UUID()
        let answer = "第一句很长很长的中文开头，需要保证初始可见。First sentence. Second sentence. Third sentence."
        let segments = AnswerSegmenter.sentences(answer)
        let action = AnswerAutoScrollPlan.action(
            currentAnswerID: answerID,
            previousAnswerID: nil,
            contentHeight: 1200,
            viewportHeight: 400,
            progress: nil,
            progressAnswerID: nil,
            segments: segments,
            userScrolled: false
        )
        XCTAssertEqual(action, .scrollToTop, "初始长答案必须滚到顶部，中文开头可见")
    }

    func testReadingProgressScrollsToSecondAndThirdEnglishSegments() {
        let answerID = UUID()
        let answer = "First sentence. Second sentence has more words. Third sentence is also here."
        let segments = AnswerSegmenter.sentences(answer)
        let secondEcho = RuntimeTextSimilarity.echoProgress(
            captionEnglish: "Second sentence has more words.",
            answerEnglish: answer
        )
        let thirdEcho = RuntimeTextSimilarity.echoProgress(
            captionEnglish: "Third sentence is also here.",
            answerEnglish: answer
        )
        XCTAssertTrue(secondEcho.isEcho)
        XCTAssertTrue(thirdEcho.isEcho)
        XCTAssertGreaterThan(thirdEcho.progress, secondEcho.progress)

        let secondAction = AnswerAutoScrollPlan.action(
            currentAnswerID: answerID,
            previousAnswerID: answerID,
            contentHeight: 900,
            viewportHeight: 400,
            progress: secondEcho,
            progressAnswerID: answerID,
            segments: segments,
            userScrolled: false
        )
        let thirdAction = AnswerAutoScrollPlan.action(
            currentAnswerID: answerID,
            previousAnswerID: answerID,
            contentHeight: 900,
            viewportHeight: 400,
            progress: thirdEcho,
            progressAnswerID: answerID,
            segments: segments,
            userScrolled: false
        )
        XCTAssertEqual(secondAction, .scrollToSegment(1))
        XCTAssertEqual(thirdAction, .scrollToSegment(2))
    }

    func testNewAnswerResetsToTopAfterReadingProgress() {
        let oldAnswerID = UUID()
        let newAnswerID = UUID()
        let echo = AnswerEchoProgress(
            isEcho: true,
            matchedTokenCount: 4,
            lastMatchedTokenIndex: 9,
            totalTokenCount: 10,
            progress: 1.0
        )
        let action = AnswerAutoScrollPlan.action(
            currentAnswerID: newAnswerID,
            previousAnswerID: oldAnswerID,
            contentHeight: 900,
            viewportHeight: 400,
            progress: echo,
            progressAnswerID: oldAnswerID,
            segments: ["First sentence.", "Second sentence.", "Third sentence."],
            userScrolled: false
        )
        XCTAssertEqual(action, .scrollToTop)
    }

    func testManualScrollDetectorIgnoresSmallSystemTouches() {
        XCTAssertFalse(AnswerManualScrollDetector.isManualScroll(horizontalTranslation: 0, verticalTranslation: 5))
        XCTAssertFalse(AnswerManualScrollDetector.isManualScroll(horizontalTranslation: 2, verticalTranslation: 15))
        XCTAssertTrue(AnswerManualScrollDetector.isManualScroll(horizontalTranslation: 0, verticalTranslation: 20))
        XCTAssertTrue(AnswerManualScrollDetector.isManualScroll(horizontalTranslation: 5, verticalTranslation: 20))
        XCTAssertTrue(AnswerManualScrollDetector.isManualScroll(horizontalTranslation: 0, verticalTranslation: -20))
        XCTAssertFalse(AnswerManualScrollDetector.isManualScroll(horizontalTranslation: 100, verticalTranslation: 20))
        XCTAssertFalse(AnswerManualScrollDetector.isManualScroll(horizontalTranslation: .nan, verticalTranslation: 20))
        XCTAssertFalse(AnswerManualScrollDetector.isManualScroll(horizontalTranslation: 0, verticalTranslation: .infinity))
    }
}
