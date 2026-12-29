import XCTest
@testable import JingYi

final class StageLayoutTests: XCTestCase {

    func testIPadLandscapeUsesSideBySide() {
        XCTAssertEqual(StageLayout.axis(width: 1194, height: 834, isPhone: false), .sideBySide)
        XCTAssertEqual(StageLayout.axis(width: 1194, height: 1194, isPhone: false), .sideBySide)
    }

    func testIPadPortraitUsesStacked() {
        XCTAssertEqual(StageLayout.axis(width: 834, height: 1194, isPhone: false), .stacked)
    }

    func testIPhoneLandscapeStillUsesStacked() {
        XCTAssertEqual(StageLayout.axis(width: 852, height: 393, isPhone: true), .stacked)
        XCTAssertEqual(StageLayout.axis(width: 667, height: 375, isPhone: true), .stacked)
    }

    func testIPhonePortraitUsesStacked() {
        XCTAssertEqual(StageLayout.axis(width: 393, height: 852, isPhone: true), .stacked)
    }

    func testCaptionAndAnswerFractionsSumToOne() {
        XCTAssertEqual(StageLayout.captionFraction, 0.45, accuracy: 0.0001)
        XCTAssertEqual(StageLayout.answerFraction, 0.55, accuracy: 0.0001)
        XCTAssertEqual(StageLayout.captionFraction + StageLayout.answerFraction, 1.0, accuracy: 0.0001)
        XCTAssertEqual(StageLayout.captionExtent(total: 1000), 450, accuracy: 0.0001)
    }

    func testCaptionExtentNeverNegative() {
        XCTAssertEqual(StageLayout.captionExtent(total: 0), 0, accuracy: 0.0001)
        XCTAssertEqual(StageLayout.captionExtent(total: -100), 0, accuracy: 0.0001)
    }
}
