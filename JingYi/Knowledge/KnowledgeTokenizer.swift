import Foundation
import NaturalLanguage

/// 检索分词纯函数（docs/04 §5.2）：
/// - Unicode 预组合 + 小写 + 空白规范化；
/// - 英文用 `NLTokenizer(unit: .word)`，过滤停用词，做轻量所有格/复数归一；
/// - 中文保留词并追加字符 bigram 作为 fallback；
/// - 空字符串 / 纯空白 / 纯标点安全返回 `[]`。
enum KnowledgeTokenizer {
    static let stopwords: Set<String> = [
        "a", "an", "the", "is", "are", "was", "were", "be", "been", "being", "am",
        "do", "does", "did", "of", "to", "in", "on", "at", "for", "and", "or", "but",
        "with", "from", "by", "as", "that", "this", "these", "those", "it", "its",
        "they", "them", "their", "we", "our", "you", "your", "i", "my", "he", "she",
        "his", "her", "what", "which", "who", "whom", "how", "why", "when", "where",
        "can", "could", "should", "would", "will", "shall", "may", "might", "have",
        "has", "had", "not", "no", "if", "then", "than", "so", "such", "about", "into",
        "over", "under", "between"
    ]

    /// 预组合、小写、换行/制表符转空格、连续空白压缩、去首尾空白。
    static func normalize(_ text: String) -> String {
        let precomposed = text.precomposedStringWithCanonicalMapping.lowercased()
        var replaced = ""
        replaced.reserveCapacity(precomposed.count)
        for scalar in precomposed.unicodeScalars {
            switch scalar.value {
            case 0x0D, 0x0A, 0x09, 0x0B, 0x0C:
                replaced.append(" ")
            default:
                replaced.unicodeScalars.append(scalar)
            }
        }
        return replaced.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// 分词：英文归一 + 停用词过滤；含 CJK 的 token 保留整词并追加字符 bigram。
    static func tokens(_ text: String) -> [String] {
        let normalized = normalize(text)
        guard !normalized.isEmpty else { return [] }

        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = normalized
        let ranges = tokenizer.tokens(for: normalized.startIndex..<normalized.endIndex)

        var result: [String] = []
        if ranges.isEmpty {
            for raw in normalized.split(whereSeparator: { $0.isWhitespace }) {
                appendTokens(for: String(raw), to: &result)
            }
            return result
        }

        for range in ranges {
            let raw = String(normalized[range])
            appendTokens(for: raw, to: &result)
        }
        return result
    }

    /// 轻量英文归一：小写、去所有格、简单复数规则；不过度词干化。
    static func normalizeEnglishToken(_ token: String) -> String {
        var word = normalize(token)
        word = word.trimmingCharacters(in: .whitespacesAndNewlines)
        if word.hasSuffix("'s") || word.hasSuffix("’s") {
            word.removeLast(2)
        }
        word = word.trimmingCharacters(in: .punctuationCharacters)
        if word.count > 4 && word.hasSuffix("ies") {
            word = String(word.dropLast(3)) + "y"
        } else if word.count > 4 &&
                    (word.hasSuffix("ses") || word.hasSuffix("xes") || word.hasSuffix("zes") ||
                     word.hasSuffix("ches") || word.hasSuffix("shes")) {
            word = String(word.dropLast(2))
        } else if word.count > 3 && word.hasSuffix("s") &&
                    !word.hasSuffix("ss") && !word.hasSuffix("us") && !word.hasSuffix("is") {
            word = String(word.dropLast())
        }
        return word
    }

    static func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3000...0x303F, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0xFF00...0xFFEF:
                return true
            default:
                return false
            }
        }
    }

    // MARK: - Private

    private static func appendTokens(for rawToken: String, to result: inout [String]) {
        let cleaned = rawToken
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: .punctuationCharacters)
        guard !cleaned.isEmpty else { return }

        if containsCJK(cleaned) {
            result.append(cleaned)
            let characters = Array(cleaned)
            if characters.count >= 2 {
                for index in 0..<(characters.count - 1) {
                    result.append(String(characters[index...index + 1]))
                }
            }
            return
        }

        let normalized = normalizeEnglishToken(cleaned)
        guard !normalized.isEmpty, !stopwords.contains(normalized) else { return }
        result.append(normalized)
    }
}
