import Foundation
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

    func testSupportedDeviceFamiliesIncludeIPhoneAndIPad() {
        let rawFamilies = (Bundle.main.object(forInfoDictionaryKey: "UIDeviceFamily") as? [NSNumber]) ?? []
        let families = rawFamilies.map { $0.intValue }
        XCTAssertTrue(families.contains(1), "UIDeviceFamily=\(families)")
        XCTAssertTrue(families.contains(2), "UIDeviceFamily=\(families)")
    }

    func testSupportedInterfaceOrientationsExcludeUpsideDown() {
        let keys = ["UISupportedInterfaceOrientations", "UISupportedInterfaceOrientations~ipad"]
        for key in keys {
            let values = (Bundle.main.object(forInfoDictionaryKey: key) as? [String]) ?? []
            XCTAssertTrue(values.contains("UIInterfaceOrientationPortrait"), "\(key)=\(values)")
            XCTAssertTrue(values.contains("UIInterfaceOrientationLandscapeLeft"), "\(key)=\(values)")
            XCTAssertTrue(values.contains("UIInterfaceOrientationLandscapeRight"), "\(key)=\(values)")
            XCTAssertFalse(values.contains("UIInterfaceOrientationPortraitUpsideDown"), "\(key)=\(values)")
        }
    }
}
