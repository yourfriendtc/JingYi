import Foundation

/// 本地、即时的问句路由启发式。误判只会改变回答时机，不会直接产生错误答案；
/// 提示词仍要求模型按真实语义处理。
enum QuestionDetector {
    /// 规则 2：wh 词与常见助动词。
    private static let whAndAuxiliaryWords: [String] = [
        "what", "why", "how", "when", "where", "who", "whom", "whose", "which",
        "do", "does", "did", "is", "are", "was", "were",
        "can", "could", "should", "would", "will", "shall", "may", "might",
        "have", "has", "had"
    ]

    /// 规则 3：请求/任务型祈使句开头。
    private static let requestOpeners: [String] = [
        "explain", "describe", "define", "tell us", "tell me", "give an example",
        "compare", "contrast", "discuss", "answer", "solve", "calculate", "show how"
    ]

    /// 规则 4：不区分大小写的短语。
    private static let phrases: [String] = [
        "any questions", "does anyone know", "who can tell", "can someone",
        "could someone", "do you know", "what do you think", "please answer",
        "please explain", "question:"
    ]

    /// 只使用中文问号作为中文线索；不要用「为什么/怎么/什么/吗」等中文疑问词判定。
    static func isQuestion(english: String, chinese: String) -> Bool {
        let trimmedEnglish = english.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedChinese = chinese.trimmingCharacters(in: .whitespacesAndNewlines)

        // 1. 问号
        if trimmedEnglish.hasSuffix("?") || trimmedChinese.hasSuffix("？") {
            return true
        }

        let lowercasedEnglish = trimmedEnglish.lowercased()

        // 2. wh 词 / 助动词开头（词边界）
        if whAndAuxiliaryWords.contains(where: { hasWordBoundary(after: $0, in: lowercasedEnglish) }) {
            return true
        }

        // 3. 请求/任务型祈使句开头（词边界）
        if requestOpeners.contains(where: { hasWordBoundary(after: $0, in: lowercasedEnglish) }) {
            return true
        }

        // 4. 包含特定短语
        if phrases.contains(where: { lowercasedEnglish.contains($0) }) {
            return true
        }

        return false
    }

    /// `text` 以 `prefix` 开头，且其后是结尾或非字母/数字/下划线。
    private static func hasWordBoundary(after prefix: String, in text: String) -> Bool {
        guard text.hasPrefix(prefix) else { return false }
        let rest = text.dropFirst(prefix.count)
        guard let next = rest.first else { return true }
        return !(next.isLetter || next.isNumber || next == "_")
    }
}
