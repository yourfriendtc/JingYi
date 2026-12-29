import Foundation

/// BM25 字段权重集中配置（question/aliases/keywords > answerZh/answerEn；title > body）。
struct BM25FieldWeights: Equatable, Sendable {
    var question: Double = 3.0
    var aliases: Double = 2.5
    var keywords: Double = 2.0
    var title: Double = 1.5
    var body: Double = 1.0

    static let `default` = BM25FieldWeights()
}

/// BM25 关键词索引（docs/04 §5.3）：
/// 字段加权 question 3.0 / aliases 2.5 / keywords 2.0 / title 1.5 / answers-or-body 1.0；
/// k1 = 1.5、b = 0.75；只返回分数 > 0 的前 12，按分数降序、同分按 chunkID 升序。
struct BM25Index: Sendable {
    struct Hit: Equatable, Sendable {
        let chunkID: String
        let score: Double
    }

    static let k1 = 1.5
    static let b = 0.75
    static let maxResults = 12
    static let weights = BM25FieldWeights.default

    private let documentCount: Int
    private let averageLength: Double
    private let termFrequencies: [String: [String: Double]]
    private let documentLengths: [String: Double]
    private let documentFrequencies: [String: Int]

    init(chunks: [KnowledgeChunk]) {
        var frequencies: [String: [String: Double]] = [:]
        var lengths: [String: Double] = [:]
        var frequenciesByToken: [String: Int] = [:]
        var totalLength = 0.0
        var count = 0

        for chunk in chunks {
            let counts = Self.weightedTermCounts(for: chunk)
            let length = counts.values.reduce(0, +)
            frequencies[chunk.id] = counts
            lengths[chunk.id] = length
            for token in counts.keys {
                frequenciesByToken[token, default: 0] += 1
            }
            totalLength += length
            count += 1
        }

        self.documentCount = count
        self.averageLength = count > 0 ? totalLength / Double(count) : 0
        self.termFrequencies = frequencies
        self.documentLengths = lengths
        self.documentFrequencies = frequenciesByToken
    }

    func search(query: String, limit: Int = 12) -> [Hit] {
        guard documentCount > 0, averageLength > 0 else { return [] }
        let queryTokens = Self.uniqueTokens(KnowledgeTokenizer.tokens(query))
        guard !queryTokens.isEmpty else { return [] }

        var hits: [Hit] = []
        for (chunkID, counts) in termFrequencies {
            guard let documentLength = documentLengths[chunkID] else { continue }
            var score = 0.0
            for token in queryTokens {
                guard let tf = counts[token], tf > 0, let df = documentFrequencies[token] else { continue }
                let idf = log(1.0 + (Double(documentCount) - Double(df) + 0.5) / (Double(df) + 0.5))
                let denominator = tf + Self.k1 * (1.0 - Self.b + Self.b * documentLength / averageLength)
                guard denominator > 0 else { continue }
                score += idf * (tf * (Self.k1 + 1.0)) / denominator
            }
            if score > 0 {
                hits.append(Hit(chunkID: chunkID, score: score))
            }
        }

        hits.sort { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            return lhs.chunkID < rhs.chunkID
        }
        let capped = max(0, min(limit, Self.maxResults))
        return Array(hits.prefix(capped))
    }

    // MARK: - Private

    private static func weightedTermCounts(for chunk: KnowledgeChunk) -> [String: Double] {
        var counts: [String: Double] = [:]

        func add(_ text: String?, weight: Double) {
            guard let text, !text.isEmpty else { return }
            for token in KnowledgeTokenizer.tokens(text) {
                counts[token, default: 0] += weight
            }
        }

        add(chunk.question, weight: weights.question)
        if !chunk.aliases.isEmpty {
            add(chunk.aliases.joined(separator: " "), weight: weights.aliases)
        }
        if !chunk.keywords.isEmpty {
            add(chunk.keywords.joined(separator: " "), weight: weights.keywords)
        }
        let titleText = [chunk.itemTitle, chunk.documentTitle]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        add(titleText, weight: weights.title)

        let questionText = chunk.question?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !questionText.isEmpty {
            let answerZh = chunk.answerZh?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let answerEn = chunk.answerEn?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !answerZh.isEmpty || !answerEn.isEmpty {
                add(answerZh, weight: weights.body)
                add(answerEn, weight: weights.body)
            } else {
                add(chunk.body, weight: weights.body)
            }
        } else {
            add(chunk.body, weight: weights.body)
        }
        return counts
    }

    private static func uniqueTokens(_ tokens: [String]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for token in tokens where seen.insert(token).inserted {
            result.append(token)
        }
        return result
    }
}
