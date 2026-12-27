import XCTest
@testable import JingYi

final class JingYiSkeletonTests: XCTestCase {
    func testBundleIdentifierMatchesKeychainService() {
        XCTAssertEqual(Bundle.main.bundleIdentifier, "com.jingyi.ipad")
    }

    func testMicrophoneUsageDescriptionIsPresent() {
        let value = Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") as? String
        XCTAssertNotNil(value)
        XCTAssertFalse((value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    func testAppModuleIsLinkable() {
        XCTAssertEqual(String(describing: JingYiApp.self), "JingYiApp")
    }
}
