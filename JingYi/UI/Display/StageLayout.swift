import Foundation

/// 运行态字幕舞台分栏方向：iPad 横屏左右分栏、竖屏上下分栏；iPhone 始终上下分栏。
enum StageAxis: Equatable, Sendable {
    case sideBySide
    case stacked
}

/// 舞台布局纯逻辑：不依赖 UIKit/SwiftUI，便于单测。
/// 字幕区固定 45%，回答区约占 55%（含 1pt 分隔线）。
enum StageLayout {
    static let captionFraction: Double = 0.45
    static let answerFraction: Double = 0.55

    /// iPhone 无论横竖屏都用上下分栏；iPad 横屏左右、竖屏上下。
    static func axis(width: Double, height: Double, isPhone: Bool) -> StageAxis {
        if isPhone { return .stacked }
        return width >= height ? .sideBySide : .stacked
    }

    /// 字幕区在分栏方向上的尺寸（宽度或高度）。
    static func captionExtent(total: Double) -> Double {
        max(0, total) * captionFraction
    }
}
