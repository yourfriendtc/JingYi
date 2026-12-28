import XCTest
@testable import JingYi

final class DisplayStyleTests: XCTestCase {

    func testFontScaleConstantsMatchConfirmedSpec() {
        XCTAssertEqual(DisplayStyle.minFontScale, 0.80, accuracy: 0.0001)
        XCTAssertEqual(DisplayStyle.maxFontScale, 1.60, accuracy: 0.0001)
        XCTAssertEqual(DisplayStyle.fontScaleStep, 0.05, accuracy: 0.0001)
        XCTAssertEqual(DisplayStyle.defaultFontScale, 1.0, accuracy: 0.0001)
        XCTAssertEqual(DisplayStyle.minimumLabelFontSize, 15, accuracy: 0.0001)
        XCTAssertEqual(DisplayStyle.fontScaleRange.lowerBound, 0.80, accuracy: 0.0001)
        XCTAssertEqual(DisplayStyle.fontScaleRange.upperBound, 1.60, accuracy: 0.0001)
    }

    func testClampFontScaleKeepsInRangeValue() {
        for value in [0.80, 0.85, 1.0, 1.25, 1.5, 1.60] {
            XCTAssertEqual(DisplayStyle.clampFontScale(value), value, accuracy: 0.0001, "value=\(value)")
        }
    }

    func testClampFontScaleClampsBelowMinAndAboveMax() {
        XCTAssertEqual(DisplayStyle.clampFontScale(0.1), 0.80, accuracy: 0.0001)
        XCTAssertEqual(DisplayStyle.clampFontScale(0.79), 0.80, accuracy: 0.0001)
        XCTAssertEqual(DisplayStyle.clampFontScale(1.61), 1.60, accuracy: 0.0001)
        XCTAssertEqual(DisplayStyle.clampFontScale(5.0), 1.60, accuracy: 0.0001)
        XCTAssertEqual(DisplayStyle.clampFontScale(-1.0), 0.80, accuracy: 0.0001)
    }

    func testClampFontScaleFallsBackToDefaultForNonFinite() {
        XCTAssertEqual(DisplayStyle.clampFontScale(.nan), 1.0, accuracy: 0.0001)
        XCTAssertEqual(DisplayStyle.clampFontScale(.infinity), 1.0, accuracy: 0.0001)
        XCTAssertEqual(DisplayStyle.clampFontScale(-.infinity), 1.0, accuracy: 0.0001)
    }

    func testFontPresetsMatchConfirmedQuickOptions() {
        let presets = DisplayStyle.fontPresets
        XCTAssertEqual(presets.map(\.title), ["紧凑", "标准", "大", "特大"])
        XCTAssertEqual(presets.map(\.scaleText), ["0.85", "1.0", "1.25", "1.5"])
        let expectedScales = [0.85, 1.0, 1.25, 1.5]
        XCTAssertEqual(presets.count, expectedScales.count)
        for (preset, expected) in zip(presets, expectedScales) {
            XCTAssertEqual(preset.scale, expected, accuracy: 0.0001)
        }
        XCTAssertEqual(Set(presets.map(\.id)).count, 4)
    }

    func testPercentageTextRoundsClampedScale() {
        XCTAssertEqual(DisplayStyle.percentageText(for: 0.85), "85%")
        XCTAssertEqual(DisplayStyle.percentageText(for: 1.0), "100%")
        XCTAssertEqual(DisplayStyle.percentageText(for: 1.25), "125%")
        XCTAssertEqual(DisplayStyle.percentageText(for: 1.5), "150%")
        XCTAssertEqual(DisplayStyle.percentageText(for: 1.6), "160%")
        XCTAssertEqual(DisplayStyle.percentageText(for: 2.0), "160%")
        XCTAssertEqual(DisplayStyle.percentageText(for: 0.1), "80%")
        XCTAssertEqual(DisplayStyle.percentageText(for: .nan), "100%")
    }

    func testBaseFontSizesForFourTextTypes() {
        XCTAssertEqual(DisplayStyle.baseFontSize(for: .englishCaption), 30, accuracy: 0.0001)
        XCTAssertEqual(DisplayStyle.baseFontSize(for: .chineseCaption), 28, accuracy: 0.0001)
        XCTAssertEqual(DisplayStyle.baseFontSize(for: .chineseAnswer), 23, accuracy: 0.0001)
        XCTAssertEqual(DisplayStyle.baseFontSize(for: .englishAnswer), 25, accuracy: 0.0001)
        XCTAssertEqual(DisplayStyle.baseFontSize(for: .label), 15, accuracy: 0.0001)
        XCTAssertEqual(DisplayStyle.baseFontSize(for: .status), 15, accuracy: 0.0001)
    }

    func testScaledFontSizesForFourTextTypes() {
        let scales: [Double] = [0.80, 0.85, 1.0, 1.25, 1.5, 1.6]
        let expected: [DisplayTextRole: [Double]] = [
            .englishCaption: [24.0, 25.5, 30.0, 37.5, 45.0, 48.0],
            .chineseCaption: [22.4, 23.8, 28.0, 35.0, 42.0, 44.8],
            .chineseAnswer: [18.4, 19.55, 23.0, 28.75, 34.5, 36.8],
            .englishAnswer: [20.0, 21.25, 25.0, 31.25, 37.5, 40.0]
        ]
        for (role, values) in expected {
            for (scale, value) in zip(scales, values) {
                XCTAssertEqual(
                    DisplayStyle.scaledFontSize(for: role, scale: scale),
                    value,
                    accuracy: 0.0001,
                    "role=\(role) scale=\(scale)"
                )
            }
        }
    }

    func testLabelAndStatusFontSizesNeverBelow15() {
        for role in [DisplayTextRole.label, .status] {
            XCTAssertEqual(DisplayStyle.scaledFontSize(for: role, scale: 0.80), 15.0, accuracy: 0.0001)
            XCTAssertEqual(DisplayStyle.scaledFontSize(for: role, scale: 0.85), 15.0, accuracy: 0.0001)
            XCTAssertEqual(DisplayStyle.scaledFontSize(for: role, scale: 1.0), 15.0, accuracy: 0.0001)
            XCTAssertEqual(DisplayStyle.scaledFontSize(for: role, scale: 1.25), 18.75, accuracy: 0.0001)
            XCTAssertEqual(DisplayStyle.scaledFontSize(for: role, scale: 1.5), 22.5, accuracy: 0.0001)
            XCTAssertEqual(DisplayStyle.scaledFontSize(for: role, scale: 1.6), 24.0, accuracy: 0.0001)
        }
    }

    func testScaledFontSizeClampsOutOfRangeScaleFirst() {
        XCTAssertEqual(DisplayStyle.scaledFontSize(for: .englishCaption, scale: 10.0), 48.0, accuracy: 0.0001)
        XCTAssertEqual(DisplayStyle.scaledFontSize(for: .englishCaption, scale: 0.01), 24.0, accuracy: 0.0001)
        XCTAssertEqual(DisplayStyle.scaledFontSize(for: .chineseAnswer, scale: .infinity), 23.0, accuracy: 0.0001)
    }
}

@MainActor
final class DisplaySettingsStoreTests: XCTestCase {

    private func makeDefaults() -> (defaults: UserDefaults, suiteName: String) {
        let suiteName = "JingYiTests.display.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            fatalError("无法创建测试 UserDefaults suite")
        }
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }

    private func cleanUp(_ defaults: UserDefaults, _ suiteName: String) {
        defaults.removePersistentDomain(forName: suiteName)
    }

    func testPersistenceRoundTrip() {
        let (defaults, suiteName) = makeDefaults()
        defer { cleanUp(defaults, suiteName) }

        let store = DisplaySettingsStore(defaults: defaults)
        XCTAssertEqual(store.fontScale, 1.0, accuracy: 0.0001)

        store.setFontScale(1.25)
        XCTAssertEqual(store.fontScale, 1.25, accuracy: 0.0001)
        let raw1 = (defaults.object(forKey: DisplaySettingsStore.fontScaleKey) as? NSNumber)?.doubleValue ?? -1
        XCTAssertEqual(raw1, 1.25, accuracy: 0.0001)

        let reloaded = DisplaySettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.fontScale, 1.25, accuracy: 0.0001)

        reloaded.setFontScale(0.85)
        let reloadedAgain = DisplaySettingsStore(defaults: defaults)
        XCTAssertEqual(reloadedAgain.fontScale, 0.85, accuracy: 0.0001)
    }

    func testLegacyMissingFieldDefaultsToOne() {
        let (defaults, suiteName) = makeDefaults()
        defer { cleanUp(defaults, suiteName) }

        // 空 suite / 旧配置没有 display.fontScale 字段
        XCTAssertEqual(DisplaySettingsStore(defaults: defaults).fontScale, 1.0, accuracy: 0.0001)

        defaults.set(1, forKey: "schemaVersion")
        defaults.set("paper", forKey: "display.theme")
        XCTAssertEqual(DisplaySettingsStore(defaults: defaults).fontScale, 1.0, accuracy: 0.0001)

        // 旧版字符串值（如 "standard"）按非数字回退 1.0
        defaults.set("standard", forKey: DisplaySettingsStore.fontScaleKey)
        XCTAssertEqual(DisplaySettingsStore(defaults: defaults).fontScale, 1.0, accuracy: 0.0001)
    }

    func testReadingOutOfRangePersistedValueIsClamped() {
        let (defaults, suiteName) = makeDefaults()
        defer { cleanUp(defaults, suiteName) }

        defaults.set(0.3, forKey: DisplaySettingsStore.fontScaleKey)
        XCTAssertEqual(DisplaySettingsStore(defaults: defaults).fontScale, 0.80, accuracy: 0.0001)

        defaults.set(9.0, forKey: DisplaySettingsStore.fontScaleKey)
        XCTAssertEqual(DisplaySettingsStore(defaults: defaults).fontScale, 1.60, accuracy: 0.0001)
    }

    func testSettingClampsAndPersistsClampedValue() {
        let (defaults, suiteName) = makeDefaults()
        defer { cleanUp(defaults, suiteName) }
        let store = DisplaySettingsStore(defaults: defaults)

        store.setFontScale(0.2)
        XCTAssertEqual(store.fontScale, 0.80, accuracy: 0.0001)
        let rawLow = (defaults.object(forKey: DisplaySettingsStore.fontScaleKey) as? NSNumber)?.doubleValue ?? -1
        XCTAssertEqual(rawLow, 0.80, accuracy: 0.0001)

        store.setFontScale(3.0)
        XCTAssertEqual(store.fontScale, 1.60, accuracy: 0.0001)
        let rawHigh = (defaults.object(forKey: DisplaySettingsStore.fontScaleKey) as? NSNumber)?.doubleValue ?? -1
        XCTAssertEqual(rawHigh, 1.60, accuracy: 0.0001)

        store.setFontScale(.nan)
        XCTAssertEqual(store.fontScale, 1.0, accuracy: 0.0001)
        let rawNaN = (defaults.object(forKey: DisplaySettingsStore.fontScaleKey) as? NSNumber)?.doubleValue ?? -1
        XCTAssertEqual(rawNaN, 1.0, accuracy: 0.0001)

        store.setFontScale(1.5)
        store.resetToDefault()
        XCTAssertEqual(store.fontScale, 1.0, accuracy: 0.0001)
        let rawReset = (defaults.object(forKey: DisplaySettingsStore.fontScaleKey) as? NSNumber)?.doubleValue ?? -1
        XCTAssertEqual(rawReset, 1.0, accuracy: 0.0001)
    }
}
