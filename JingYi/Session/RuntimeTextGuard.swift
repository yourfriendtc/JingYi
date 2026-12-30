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

/// 英文 ASR 与当前最终答案英文做规范化词级匹配后的回声进度（纯逻辑）。
struct AnswerEchoProgress: Equatable, Sendable {
    let isEcho: Bool
    let matchedTokenCount: Int
    /// 0-based answer token index；未命中时为 nil。
    let lastMatchedTokenIndex: Int?
    let totalTokenCount: Int
    /// 约等于已读到的答案词位置，0...1。
    let progress: Double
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
        echoProgress(captionEnglish: captionEnglish, answerEnglish: answerEnglish).isEcho
    }

    /// 规范化词级匹配：保留原有回声判定，并对命中结果做保序 LCS 对齐以估算已读到的答案词位置。
    static func echoProgress(captionEnglish: String, answerEnglish: String) -> AnswerEchoProgress {
        let caption = RuntimeTextNormalizer.normalize(captionEnglish)
        let answer = RuntimeTextNormalizer.normalize(answerEnglish)
        let answerTokens = RuntimeTextNormalizer.tokens(answer)
        let total = answerTokens.count
        let miss = AnswerEchoProgress(
            isEcho: false,
            matchedTokenCount: 0,
            lastMatchedTokenIndex: nil,
            totalTokenCount: total,
            progress: 0
        )
        guard !caption.isEmpty, !answer.isEmpty, total > 0 else { return miss }

        let captionTokens = RuntimeTextNormalizer.tokens(caption)
        if caption == answer {
            return AnswerEchoProgress(
                isEcho: true,
                matchedTokenCount: total,
                lastMatchedTokenIndex: total - 1,
                totalTokenCount: total,
                progress: 1
            )
        }

        guard captionTokens.count >= minimumEchoTokenCount,
              caption.count >= minimumEchoNormalizedLength else {
            return miss
        }
        let answerSet = Set(answerTokens)
        let contained = captionTokens.filter { answerSet.contains($0) }.count
        let ratio = Double(contained) / Double(captionTokens.count)
        let matchedEcho = ratio >= echoContainmentRatio || isSimilarNormalized(caption, answer)
        guard matchedEcho else { return miss }

        let alignment = lcsAlignment(captionTokens, answerTokens)
        let progress: Double
        if let lastIndex = alignment.lastBIndex {
            progress = min(1, max(0, Double(lastIndex + 1) / Double(total)))
        } else {
            progress = 0
        }
        return AnswerEchoProgress(
            isEcho: true,
            matchedTokenCount: alignment.matched,
            lastMatchedTokenIndex: alignment.lastBIndex,
            totalTokenCount: total,
            progress: progress
        )
    }

    /// 保序 LCS 对齐；返回匹配词数与 answer 侧最大匹配下标。
    private static func lcsAlignment(_ lhs: [String], _ rhs: [String]) -> (matched: Int, lastBIndex: Int?) {
        guard !lhs.isEmpty, !rhs.isEmpty else { return (0, nil) }
        let m = lhs.count
        let n = rhs.count
        var table = [[Int]](repeating: [Int](repeating: 0, count: n + 1), count: m + 1)
        for i in 1...m {
            for j in 1...n {
                if lhs[i - 1] == rhs[j - 1] {
                    table[i][j] = table[i - 1][j - 1] + 1
                } else {
                    table[i][j] = max(table[i - 1][j], table[i][j - 1])
                }
            }
        }
        var i = m
        var j = n
        var matched = 0
        var lastBIndex: Int?
        while i > 0 && j > 0 {
            if lhs[i - 1] == rhs[j - 1] {
                matched += 1
                if lastBIndex == nil {
                    lastBIndex = j - 1
                }
                i -= 1
                j -= 1
            } else if table[i - 1][j] >= table[i][j - 1] {
                i -= 1
            } else {
                j -= 1
            }
        }
        return (matched, lastBIndex)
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
