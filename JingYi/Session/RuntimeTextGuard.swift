import Foundation

/// 运行态文本规范化与相似度启发式（纯本地，无网络/声纹依赖）。
enum RuntimeTextNormalizer {
    /// 小写、去标点、压空白；仅保留字母与数字。
    static func normalize(_ text: String) -> String {
        var result = ""
        var pendingSpace = false
        for character in text.lowercased() {
            if character.isLetter || character.isNumber {
                if pendingSpace && !result.isEmpty {
                    result.append(" ")
                }
                result.append(character)
                pendingSpace = false
            } else {
                pendingSpace = true
            }
        }
        return result
    }

    /// 英文按空白分词；CJK 字符拆成单字符 token，便于中文相似度比较。
    static func tokens(_ normalized: String) -> [String] {
        var result: [String] = []
        for word in normalized.split(separator: " ") {
            var latin = ""
            for character in word {
                if isCJK(character) {
                    if !latin.isEmpty {
                        result.append(latin)
                        latin = ""
                    }
                    result.append(String(character))
                } else {
                    latin.append(character)
                }
            }
            if !latin.isEmpty {
                result.append(latin)
            }
        }
        return result
    }

    private static func isCJK(_ character: Character) -> Bool {
        character.unicodeScalars.contains { scalar in
            (0x3400...0x4DBF).contains(scalar.value) ||
            (0x4E00...0x9FFF).contains(scalar.value) ||
            (0xF900...0xFAFF).contains(scalar.value)
        }
    }
}

/// 答案回声、重复问题与最终答案替换的判定阈值与纯函数。
enum RuntimeTextSimilarity {
    static let minimumEchoTokenCount = 3
    static let minimumEchoNormalizedLength = 12
    static let echoContainmentRatio = 0.8
    static let overlapThreshold = 0.8
    static let jaccardThreshold = 0.75

    static func isSimilar(_ lhs: String, _ rhs: String) -> Bool {
        isSimilarNormalized(RuntimeTextNormalizer.normalize(lhs), RuntimeTextNormalizer.normalize(rhs))
    }

    static func isSimilarNormalized(_ lhs: String, _ rhs: String) -> Bool {
        guard !lhs.isEmpty, !rhs.isEmpty else { return false }
        if lhs == rhs { return true }
        let leftTokens = RuntimeTextNormalizer.tokens(lhs)
        let rightTokens = RuntimeTextNormalizer.tokens(rhs)
        guard !leftTokens.isEmpty, !rightTokens.isEmpty else { return false }
        let leftSet = Set(leftTokens)
        let rightSet = Set(rightTokens)
        let intersection = leftSet.intersection(rightSet).count
        let minCount = min(leftSet.count, rightSet.count)
        guard minCount >= 2 else { return false }
        let overlap = Double(intersection) / Double(minCount)
        let unionCount = leftSet.union(rightSet).count
        let jaccard = unionCount > 0 ? Double(intersection) / Double(unionCount) : 0
        return overlap >= overlapThreshold || jaccard >= jaccardThreshold
    }

    /// 识别到的英文是否在复述当前最终答案（相等或主要内容包含于答案）。
    static func isEcho(captionEnglish: String, answerEnglish: String) -> Bool {
        let caption = RuntimeTextNormalizer.normalize(captionEnglish)
        let answer = RuntimeTextNormalizer.normalize(answerEnglish)
        guard !caption.isEmpty, !answer.isEmpty else { return false }
        if caption == answer { return true }
        let captionTokens = RuntimeTextNormalizer.tokens(caption)
        guard captionTokens.count >= minimumEchoTokenCount,
              caption.count >= minimumEchoNormalizedLength else {
            return false
        }
        let answerTokens = Set(RuntimeTextNormalizer.tokens(answer))
        guard !answerTokens.isEmpty else { return false }
        let contained = captionTokens.filter { answerTokens.contains($0) }.count
        let ratio = Double(contained) / Double(captionTokens.count)
        if ratio >= echoContainmentRatio { return true }
        return isSimilarNormalized(caption, answer)
    }

    /// 新 completed 最终答案与当前答案是否显著不同（决定是否替换展示）。
    static func isSignificantlyDifferent(
        currentEnglish: String,
        currentChinese: String,
        newEnglish: String,
        newChinese: String
    ) -> Bool {
        let currentEn = RuntimeTextNormalizer.normalize(currentEnglish)
        let newEn = RuntimeTextNormalizer.normalize(newEnglish)
        if !currentEn.isEmpty && !newEn.isEmpty {
            return !isEquivalent(currentEn, newEn)
        }
        let currentZh = RuntimeTextNormalizer.normalize(currentChinese)
        let newZh = RuntimeTextNormalizer.normalize(newChinese)
        if !currentZh.isEmpty && !newZh.isEmpty {
            return !isEquivalent(currentZh, newZh)
        }
        return true
    }

    private static func isEquivalent(_ lhs: String, _ rhs: String) -> Bool {
        if lhs == rhs { return true }
        if isSimilarNormalized(lhs, rhs) { return true }
        return isMainContentContained(lhs, in: rhs) || isMainContentContained(rhs, in: lhs)
    }

    private static func isMainContentContained(_ lhs: String, in rhs: String) -> Bool {
        let leftTokens = RuntimeTextNormalizer.tokens(lhs)
        guard leftTokens.count >= 2 else { return false }
        let rightTokens = Set(RuntimeTextNormalizer.tokens(rhs))
        guard !rightTokens.isEmpty else { return false }
        let contained = leftTokens.filter { rightTokens.contains($0) }.count
        return Double(contained) / Double(leftTokens.count) >= echoContainmentRatio
    }
}
