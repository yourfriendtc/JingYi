import Foundation

/// 把一个 completed 最终答案的正文切成可定位的句子片段（纯逻辑）。
enum AnswerSegmenter {
    /// 按中文句末 `。！？；`、英文 `. ! ? ;`（`.` 后为空白/结尾/收尾符号时）与换行切分。
    /// 保留原标点与文本内容；空白返回空数组；无标点文本回退为整段一个片段。
    static func sentences(_ text: String) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let characters = Array(trimmed)
        var segments: [String] = []
        var current = ""

        for index in characters.indices {
            let character = characters[index]
            current.append(character)
            let shouldBreak: Bool
            switch character {
            case "。", "！", "？", "!", "?", "；", ";", "\n":
                shouldBreak = true
            case ".":
                if index + 1 >= characters.count {
                    shouldBreak = true
                } else {
                    let next = characters[index + 1]
                    shouldBreak = next.isWhitespace
                        || next == "\""
                        || next == "”"
                        || next == "’"
                        || next == ")"
                        || next == "）"
                        || next == "]"
                }
            default:
                shouldBreak = false
            }
            if shouldBreak {
                let piece = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !piece.isEmpty {
                    segments.append(piece)
                }
                current = ""
            }
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty {
            segments.append(tail)
        }
        return segments.isEmpty ? [trimmed] : segments
    }

    /// 每个片段按规范化词数计权；无词时可退回字符数，保证权重恒 ≥ 1。
    static func tokenWeight(of segment: String) -> Int {
        let normalized = RuntimeTextNormalizer.normalize(segment)
        let tokens = RuntimeTextNormalizer.tokens(normalized)
        return tokens.isEmpty ? max(1, segment.count) : tokens.count
    }

    /// 将 0...1 的朗读进度映射到当前正在读的片段下标。
    static func targetSegmentIndex(progress: Double, segments: [String]) -> Int {
        guard !segments.isEmpty else { return 0 }
        let weights = segments.map { tokenWeight(of: $0) }
        let total = weights.reduce(0, +)
        guard total > 0 else { return 0 }
        let clamped = min(max(progress.isFinite ? progress : 0, 0), 1)
        if clamped <= 0 { return 0 }
        let target = max(1, Int((clamped * Double(total)).rounded(.up)))
        var cumulative = 0
        for (index, weight) in weights.enumerated() {
            cumulative += weight
            if target <= cumulative {
                return index
            }
        }
        return segments.count - 1
    }
}

/// 答案区自动滚动动作（纯逻辑）。
enum AnswerScrollAction: Equatable, Sendable {
    case none
    case scrollToTop
    case scrollToSegment(Int)
}

/// 手动滚动判定（纯逻辑）：系统微小触摸/横向滑动不应误判为手动滚动。
enum AnswerManualScrollDetector {
    static let minimumVerticalTranslation: Double = 16
    static let horizontalDominanceRatio: Double = 1.5

    static func isManualScroll(horizontalTranslation: Double, verticalTranslation: Double) -> Bool {
        guard horizontalTranslation.isFinite, verticalTranslation.isFinite else { return false }
        let vertical = abs(verticalTranslation)
        let horizontal = abs(horizontalTranslation)
        guard vertical >= minimumVerticalTranslation else { return false }
        return vertical >= horizontal * horizontalDominanceRatio
    }
}

/// 当前展示最终答案的朗读进度；answerID 用于确认进度属于当前答案。
struct AnswerReadProgress: Equatable, Sendable {
    let answerID: UUID
    let echo: AnswerEchoProgress
}

/// 自动滚动决策：只有当前 completed 最终答案溢出、回声命中且未被手动滚动时才滚动。
enum AnswerAutoScrollPlan {
    static func isOverflowing(contentHeight: Double, viewportHeight: Double) -> Bool {
        guard contentHeight.isFinite, viewportHeight.isFinite, viewportHeight >= 0 else { return false }
        return contentHeight > viewportHeight + 1
    }

    static func action(
        currentAnswerID: UUID?,
        previousAnswerID: UUID?,
        contentHeight: Double,
        viewportHeight: Double,
        progress: AnswerEchoProgress?,
        progressAnswerID: UUID?,
        segments: [String],
        userScrolled: Bool
    ) -> AnswerScrollAction {
        guard let currentAnswerID else { return .none }
        if previousAnswerID != currentAnswerID {
            return .scrollToTop
        }
        guard isOverflowing(contentHeight: contentHeight, viewportHeight: viewportHeight) else {
            return .none
        }
        guard !userScrolled,
              progressAnswerID == currentAnswerID,
              let progress,
              progress.isEcho,
              progress.progress > 0 else {
            return .none
        }
        let index = AnswerSegmenter.targetSegmentIndex(progress: progress.progress, segments: segments)
        return .scrollToSegment(index)
    }
}
