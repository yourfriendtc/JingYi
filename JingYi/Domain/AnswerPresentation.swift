import Foundation

/// 回答卡片的展示派生逻辑（纯函数，docs/01 §3.3、docs/05 §8）。
/// UI 只负责渲染字符串；不显示 `<use>` 等协议标签。
enum AnswerPresentation {
    static let pausedSuffix = "（已暂停）"
    static let preparedLabel = "备课资料"
    static let mixedLabel = "备课资料 + AI 补充"
    static let generalLabel = "AI 综合回答"
    static let sourceTitleSeparator = " · "
    static let chineseFirstPersonPrefix = "我认为："
    static let englishFirstPersonPrefix = "I think: "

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

    /// 新规则（2026-12-28）：只展示已完成的最终答案；cancelled/streaming/queued 不展示，不再显示“（已暂停）”。
    static func pausedSuffix(for answer: AIAnswer) -> String? {
        _ = answer
        return nil
    }

    /// `failed` 时显示简短错误行（不弹窗、不显示原始响应/半截正文）。
    static func errorText(for answer: AIAnswer) -> String? {
        guard answer.status == .failed,
              let message = answer.errorMessage,
              !message.isEmpty else {
            return nil
        }
        return message
    }

    /// 右栏可见性：只展示 `.completed`（有正文）与带简短错误信息的 `.failed`；
    /// `.queued` / `.streaming` / `.cancelled` 一律隐藏；R5 已完成的最终回答仍保留。
    static func isVisible(_ answer: AIAnswer) -> Bool {
        switch answer.status {
        case .completed:
            return hasBody(answer)
        case .failed:
            return errorText(for: answer) != nil
        case .queued, .streaming, .cancelled:
            return false
        }
    }

    static func hasBody(_ answer: AIAnswer) -> Bool {
        let chinese = answer.chinese.trimmingCharacters(in: .whitespacesAndNewlines)
        let english = answer.english.trimmingCharacters(in: .whitespacesAndNewlines)
        return !chinese.isEmpty || !english.isEmpty
    }

    // MARK: - First-person display fallback（仅展示层，不改事实与协议标签）

    static func firstPersonChinese(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return text }
        if trimmed.contains("我") { return trimmed }
        return chineseFirstPersonPrefix + trimmed
    }

    static func firstPersonEnglish(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return text }
        if containsEnglishFirstPerson(trimmed) { return trimmed }
        return englishFirstPersonPrefix + trimmed
    }

    private static func containsEnglishFirstPerson(_ text: String) -> Bool {
        let tokens = text.lowercased().split(whereSeparator: { !$0.isLetter })
        return tokens.contains(where: { String($0) == "i" || String($0) == "my" })
    }
}
