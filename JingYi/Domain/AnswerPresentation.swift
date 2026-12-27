import Foundation

/// 回答卡片的展示派生逻辑（纯函数，docs/01 §3.3、docs/05 §8）。
/// UI 只负责渲染字符串；不显示 `<use>` 等协议标签。
enum AnswerPresentation {
    static let pausedSuffix = "（已暂停）"
    static let preparedLabel = "备课资料"
    static let mixedLabel = "备课资料 + AI 补充"
    static let generalLabel = "AI 综合回答"
    static let sourceTitleSeparator = " · "

    /// 来源标签：`mode == nil` 返回 nil（不显示标签）；`general` 只显示「AI 综合回答」不附来源标题；
    /// `prepared` / `mixed` 可附第一个来源标题（` · 标题`）。
    static func sourceLabel(mode: AnswerSourceMode?, sourceTitles: [String]) -> String? {
        switch mode {
        case .none:
            return nil
        case .some(.prepared):
            return labelWithTitle(base: preparedLabel, sourceTitles: sourceTitles)
        case .some(.mixed):
            return labelWithTitle(base: mixedLabel, sourceTitles: sourceTitles)
        case .some(.general):
            return generalLabel
        }
    }

    private static func labelWithTitle(base: String, sourceTitles: [String]) -> String {
        guard let title = sourceTitles.first?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty else {
            return base
        }
        return base + sourceTitleSeparator + title
    }

    /// 仅 `cancelled` 且已有正文时显示 `（已暂停）`；空正文 cancelled 不显示卡片。
    static func pausedSuffix(for answer: AIAnswer) -> String? {
        guard answer.status == .cancelled, hasBody(answer) else { return nil }
        return Self.pausedSuffix
    }

    /// `failed` 时显示简短错误行（不弹窗、不显示原始响应）。
    static func errorText(for answer: AIAnswer) -> String? {
        guard answer.status == .failed,
              let message = answer.errorMessage,
              !message.isEmpty else {
            return nil
        }
        return message
    }

    /// 右栏可见性：`queued` 不显示；`cancelled` 且无正文不显示；其余（streaming / completed / failed）显示。
    static func isVisible(_ answer: AIAnswer) -> Bool {
        switch answer.status {
        case .queued:
            return false
        case .cancelled:
            return hasBody(answer) || (answer.errorMessage?.isEmpty == false)
        default:
            return true
        }
    }

    static func hasBody(_ answer: AIAnswer) -> Bool {
        !answer.chinese.isEmpty || !answer.english.isEmpty
    }
}
