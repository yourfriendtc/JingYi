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
        hasUsableBody(chinese: answer.chinese, english: answer.english)
    }

    // MARK: - Direct spoken answer（元回答过滤；不改写正文、不添加任何第一人称前缀）

    /// 命中任一提示即认为该句是元话语/分析/提及资料；只有全部句子都命中才视为「只是元回答」。
    static let metaCues: [String] = [
        "这个问题是", "这个问题问", "这道题问", "这道题是",
        "让我想想", "让我思考",
        "我认为这是个好问题", "这是个好问题",
        "作为 ai", "作为ai", "作为模型", "作为人工智能",
        "根据备课资料", "根据资料", "根据提供的资料", "备课资料",
        "提示词",
        "the question asks", "the question is",
        "let me think", "let's think",
        "this is a good question", "that's a good question", "good question",
        "as an ai", "as a language model", "as the model",
        "according to the prepared", "based on the prepared",
        "prepared materials", "prepared notes",
        "the prompt", "source label"
    ]

    /// 只返回可用正文：空白或只是元回答返回空串；其余原样返回（trim，不加前缀、不改写事实）。
    static func usableBody(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isMetaOnly(trimmed) else { return "" }
        return trimmed
    }

    /// 每个非空句子都命中 metaCues 才算「仍只是元回答」；有任一实质句子则不算。
    static func isMetaOnly(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let sentences = AnswerSegmenter.sentences(trimmed)
        guard !sentences.isEmpty else { return false }
        return sentences.allSatisfy { sentence in
            let lower = sentence.lowercased()
            return metaCues.contains { lower.contains($0) }
        }
    }

    static func hasUsableBody(chinese: String, english: String) -> Bool {
        !usableBody(chinese).isEmpty || !usableBody(english).isEmpty
    }
}
