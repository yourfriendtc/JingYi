import SwiftUI

/// 共享显示文字角色：字幕、AI 回答（M3 复用）、标签与状态统一走同一 fontScale。
enum DisplayTextRole: String, CaseIterable, Hashable, Sendable {
    case englishCaption
    case chineseCaption
    case chineseAnswer
    case englishAnswer
    case label
    case status
}

/// 设置页「显示设置」的快捷档位。
struct DisplayFontPreset: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let scale: Double
    let scaleText: String
}

/// 共享显示样式：字号缩放规则、字体映射与暖纸白/墨绿配色。
///
/// - 所有角色共用 `0.80...1.60`（步进 `0.05`，默认 `1.0`）的 `fontScale`。
/// - 标签/状态字号随 scale 缩放但不低于 `15pt`。
/// - M3 的 `AIAnswerColumn` 必须复用 `font(for: .chineseAnswer / .englishAnswer, scale:)`。
enum DisplayStyle {
    static let minFontScale: Double = 0.80
    static let maxFontScale: Double = 1.60
    static let fontScaleStep: Double = 0.05
    static let defaultFontScale: Double = 1.0
    static let fontScaleRange: ClosedRange<Double> = minFontScale...maxFontScale
    static let minimumLabelFontSize: Double = 15

    static let fontPresets: [DisplayFontPreset] = [
        .init(id: "compact", title: "紧凑", scale: 0.85, scaleText: "0.85"),
        .init(id: "standard", title: "标准", scale: 1.0, scaleText: "1.0"),
        .init(id: "large", title: "大", scale: 1.25, scaleText: "1.25"),
        .init(id: "extraLarge", title: "特大", scale: 1.5, scaleText: "1.5")
    ]

    static let paper = Color(red: 0xF6 / 255.0, green: 0xF2 / 255.0, blue: 0xE9 / 255.0)
    static let ink = Color(red: 0x15 / 255.0, green: 0x23 / 255.0, blue: 0x1D / 255.0)
    static let olderCaptionOpacity: Double = 0.6

    /// 越界 clamp 到 `0.80...1.60`；NaN/±Inf 回退默认 `1.0`。
    static func clampFontScale(_ value: Double) -> Double {
        guard value.isFinite else { return defaultFontScale }
        return min(max(value, minFontScale), maxFontScale)
    }

    /// 四类正文基准字号（英文字幕 30、中文字幕 28、English answer 25、中文回答 23；中文均比英文小 2 号）；
    /// 标签/状态基准 15。
    static func baseFontSize(for role: DisplayTextRole) -> Double {
        switch role {
        case .englishCaption: return 30
        case .chineseCaption: return 28
        case .chineseAnswer: return 23
        case .englishAnswer: return 25
        case .label, .status: return 15
        }
    }

    /// `base × clamp(scale)`；标签/状态不低于 `15pt`。
    static func scaledFontSize(for role: DisplayTextRole, scale: Double) -> Double {
        let clamped = clampFontScale(scale)
        let scaled = baseFontSize(for: role) * clamped
        switch role {
        case .label, .status:
            return max(minimumLabelFontSize, scaled)
        default:
            return scaled
        }
    }

    static func font(for role: DisplayTextRole, scale: Double) -> Font {
        let size = CGFloat(scaledFontSize(for: role, scale: scale))
        switch role {
        case .englishCaption:
            return .system(size: size, weight: .medium, design: .serif)
        case .chineseCaption:
            return .system(size: size, weight: .semibold)
        case .chineseAnswer:
            return .system(size: size, weight: .medium)
        case .englishAnswer:
            return .system(size: size, weight: .regular, design: .serif)
        case .label:
            return .system(size: size, weight: .semibold)
        case .status:
            return .system(size: size, weight: .regular)
        }
    }

    /// 设置页显示的缩放百分比（如 85% / 100% / 125% / 150%）。
    static func percentageText(for scale: Double) -> String {
        let percent = Int((clampFontScale(scale) * 100).rounded())
        return "\(percent)%"
    }
}
