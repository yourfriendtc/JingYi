import Foundation
import Observation

/// 显示设置持久化与可观察状态。
///
/// - 持久化 key：`display.fontScale`（`UserDefaults`，存 `Double`）。
/// - 读取：缺失/非数字/非有限 → `1.0`；越界 → clamp 到 `0.80...1.60`。
/// - 修改：先 clamp 再写入并更新 `fontScale`，SwiftUI（Observation）立即重绘舞台与设置页预览。
@MainActor
@Observable
final class DisplaySettingsStore {
    static let fontScaleKey = "display.fontScale"

    @ObservationIgnored private let defaults: UserDefaults
    private(set) var fontScale: Double

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.fontScale = Self.readFontScale(from: defaults)
    }

    func setFontScale(_ value: Double) {
        let clamped = DisplayStyle.clampFontScale(value)
        fontScale = clamped
        defaults.set(clamped, forKey: Self.fontScaleKey)
    }

    func resetToDefault() {
        setFontScale(DisplayStyle.defaultFontScale)
    }

    /// 旧配置缺字段 / 非数字字符串 → 默认 `1.0`；数值越界 → clamp；NaN/Inf → `1.0`。
    static func readFontScale(from defaults: UserDefaults) -> Double {
        guard let raw = defaults.object(forKey: fontScaleKey) as? NSNumber else {
            return DisplayStyle.defaultFontScale
        }
        let value = raw.doubleValue
        guard value.isFinite else { return DisplayStyle.defaultFontScale }
        return DisplayStyle.clampFontScale(value)
    }
}
