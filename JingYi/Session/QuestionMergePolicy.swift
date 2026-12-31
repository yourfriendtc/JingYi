import Foundation

/// 问句片段与当前 pending 问句的关系（纯逻辑，可单测）。
enum QuestionFragmentRelation: Equatable, Sendable {
    /// 新片段追加到当前问句。
    case append
    /// 新快照是当前问句的相同/子集重复快照，不追加。
    case duplicate
    /// 新快照包含当前问句全部文本（更长/更完整），原地替换为 revision。
    case revision
}

/// 讯飞按停顿把长问句拆成多个 final 片段时的合并策略（纯逻辑，Foundation only）。
enum QuestionFragmentMergePolicy {
    /// 最后一个问句片段后约 0.8 秒静默完成。
    static let completionDelay: TimeInterval = 0.8

    private static let englishQuestionContinuationOpeners: [String] = [
        "and", "or", "but", "also", "so", "then", "plus", "moreover", "furthermore",
        "in addition", "what about", "how about"
    ]

    private static let chineseQuestionContinuationOpeners: [String] = [
        "并且", "而且", "以及", "和", "与", "或", "或者", "但", "但是", "不过",
        "所以", "因此", "然后", "接着", "同时", "另外", "此外"
    ]

    private static let englishContinuationOpeners: [String] = [
        "and", "or", "but", "also", "so", "then", "plus", "moreover", "furthermore",
        "in addition", "what about", "how about", "the", "a", "an",
        "that", "which", "who", "whom", "whose", "where", "when", "why", "how", "what",
        "between", "among", "in", "on", "at", "for", "with", "without", "about", "of",
        "to", "from", "by", "into", "through", "during", "including", "such as", "like",
        "as", "than", "versus", "vs", "compared", "especially", "particularly",
        "if", "whether", "because", "since", "while", "although", "though",
        "unless", "until", "after", "before", "however", "therefore", "thus", "hence"
    ]

    private static let chineseContinuationOpeners: [String] = [
        "并且", "而且", "以及", "和", "与", "或", "或者", "但", "但是", "不过",
        "所以", "因此", "然后", "接着", "同时", "另外", "此外", "比如", "例如",
        "包括", "关于", "对于", "在", "当", "如果", "是否", "因为", "由于",
        "虽然", "尽管", "的"
    ]

    private static let sentenceEndingPunctuation: [String] = [".", "!", ";", "。", "！", "；"]

    /// 英文出现句末问号 `?` 或中文 `？` 可立即完成。
    static func endsWithQuestionMark(english: String, chinese: String) -> Bool {
        let en = english.trimmingCharacters(in: .whitespacesAndNewlines)
        let zh = chinese.trimmingCharacters(in: .whitespacesAndNewlines)
        return en.hasSuffix("?") || zh.hasSuffix("？")
    }

    /// 判断新快照是重复、包含前文的更完整 revision，还是新的追加片段。
    static func relation(
        existingEnglish: String,
        existingChinese: String,
        newEnglish: String,
        newChinese: String
    ) -> QuestionFragmentRelation {
        let existingEn = RuntimeTextNormalizer.normalize(existingEnglish)
        let newEn = RuntimeTextNormalizer.normalize(newEnglish)
        if !existingEn.isEmpty, !newEn.isEmpty {
            if existingEn == newEn {
                let existingZh = RuntimeTextNormalizer.normalize(existingChinese)
                let newZh = RuntimeTextNormalizer.normalize(newChinese)
                if !newZh.isEmpty, existingZh.isEmpty { return .revision }
                if !newZh.isEmpty, !existingZh.isEmpty, newZh != existingZh, newZh.contains(existingZh) {
                    return .revision
                }
                return .duplicate
            }
            if newEn.contains(existingEn), existingEn.count >= 3 { return .revision }
            if existingEn.contains(newEn), newEn.count >= 3 { return .duplicate }
        }
        let existingZh = RuntimeTextNormalizer.normalize(existingChinese)
        let newZh = RuntimeTextNormalizer.normalize(newChinese)
        if !existingZh.isEmpty, !newZh.isEmpty {
            if existingZh == newZh { return .duplicate }
            if newZh.contains(existingZh), existingZh.count >= 2 { return .revision }
            if existingZh.contains(newZh), newZh.count >= 2 { return .duplicate }
        }
        return .append
    }

    /// 合并英文与中文，保留原始内容、不重复追加包含前文的快照。
    static func merge(
        existingEnglish: String,
        existingChinese: String,
        newEnglish: String,
        newChinese: String
    ) -> (english: String, chinese: String) {
        (
            mergeLanguage(existing: existingEnglish, new: newEnglish, separator: " "),
            mergeLanguage(existing: existingChinese, new: newChinese, separator: "")
        )
    }

    /// 新片段是否明显进入无关下一句（独立问句，或带句末标点且非续接词开头的陈述）。
    static func isClearlyUnrelatedNextSentence(
        pendingEnglish: String,
        pendingChinese: String,
        newEnglish: String,
        newChinese: String
    ) -> Bool {
        _ = pendingEnglish
        _ = pendingChinese
        let en = newEnglish.trimmingCharacters(in: .whitespacesAndNewlines)
        let zh = newChinese.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !en.isEmpty || !zh.isEmpty else { return false }
        if QuestionDetector.isQuestion(english: en, chinese: zh) {
            return !startsWithQuestionContinuationOpener(english: en, chinese: zh)
        }
        if startsWithContinuationOpener(english: en, chinese: zh) { return false }
        return endsWithSentencePunctuation(english: en, chinese: zh)
    }

    // MARK: - Helpers

    private static func mergeLanguage(existing: String, new: String, separator: String) -> String {
        let old = existing.trimmingCharacters(in: .whitespacesAndNewlines)
        let incoming = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !old.isEmpty else { return incoming }
        guard !incoming.isEmpty else { return old }
        let oldNorm = RuntimeTextNormalizer.normalize(old)
        let newNorm = RuntimeTextNormalizer.normalize(incoming)
        if !oldNorm.isEmpty, !newNorm.isEmpty {
            if newNorm.contains(oldNorm) { return incoming }
            if oldNorm.contains(newNorm) { return old }
        }
        return old + separator + incoming
    }

    private static func startsWithQuestionContinuationOpener(english: String, chinese: String) -> Bool {
        let lowercasedEnglish = english.lowercased()
        if !lowercasedEnglish.isEmpty,
           englishQuestionContinuationOpeners.contains(where: { hasPrefixWithBoundary($0, in: lowercasedEnglish) }) {
            return true
        }
        if !chinese.isEmpty,
           chineseQuestionContinuationOpeners.contains(where: { chinese.hasPrefix($0) }) {
            return true
        }
        return false
    }

    private static func startsWithContinuationOpener(english: String, chinese: String) -> Bool {
        let lowercasedEnglish = english.lowercased()
        if !lowercasedEnglish.isEmpty,
           englishContinuationOpeners.contains(where: { hasPrefixWithBoundary($0, in: lowercasedEnglish) }) {
            return true
        }
        if !chinese.isEmpty,
           chineseContinuationOpeners.contains(where: { chinese.hasPrefix($0) }) {
            return true
        }
        return false
    }

    private static func hasPrefixWithBoundary(_ prefix: String, in text: String) -> Bool {
        guard text.hasPrefix(prefix) else { return false }
        let rest = text.dropFirst(prefix.count)
        guard let next = rest.first else { return true }
        return !(next.isLetter || next.isNumber || next == "_")
    }

    private static func endsWithSentencePunctuation(english: String, chinese: String) -> Bool {
        if !english.isEmpty, sentenceEndingPunctuation.contains(where: { english.hasSuffix($0) }) {
            return true
        }
        if !chinese.isEmpty, sentenceEndingPunctuation.contains(where: { chinese.hasSuffix($0) }) {
            return true
        }
        return false
    }
}
