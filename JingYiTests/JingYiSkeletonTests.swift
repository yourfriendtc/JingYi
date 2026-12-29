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

    /// 直接解析 App bundle 内的原始 Info.plist。
    /// `Bundle.object(forInfoDictionaryKey:)` 会按当前设备过滤设备修饰键，
    /// 在 iPhone 上读不到 `UISupportedInterfaceOrientations~ipad`，因此统一读取原始 plist。
    private func rawInfoPlist() throws -> [String: Any] {
        let url = Bundle.main.bundleURL.appendingPathComponent("Info.plist")
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
            "Info.plist at \(url.path) is not a dictionary"
        )
    }

    func testSupportedDeviceFamiliesIncludeIPhoneAndIPad() throws {
        let plist = try rawInfoPlist()
        let rawFamilies = (plist["UIDeviceFamily"] as? [NSNumber]) ?? []
        let families = rawFamilies.map { $0.intValue }
        XCTAssertTrue(families.contains(1), "UIDeviceFamily=\(families)")
        XCTAssertTrue(families.contains(2), "UIDeviceFamily=\(families)")
    }

    func testSupportedInterfaceOrientationsExcludeUpsideDown() throws {
        let plist = try rawInfoPlist()
        let keys = ["UISupportedInterfaceOrientations", "UISupportedInterfaceOrientations~ipad"]
        for key in keys {
            let values = (plist[key] as? [String]) ?? []
            XCTAssertTrue(values.contains("UIInterfaceOrientationPortrait"), "\(key)=\(values)")
            XCTAssertTrue(values.contains("UIInterfaceOrientationLandscapeLeft"), "\(key)=\(values)")
            XCTAssertTrue(values.contains("UIInterfaceOrientationLandscapeRight"), "\(key)=\(values)")
            XCTAssertFalse(values.contains("UIInterfaceOrientationPortraitUpsideDown"), "\(key)=\(values)")
        }
    }
}
