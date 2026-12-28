import Foundation

/// 自动回答规则参数。所有时间/数量阈值可注入，便于单元测试。
struct AutoAnswerPolicy: Sendable, Equatable, Codable {
    /// 陈述停顿成段等待（秒）。
    var statementFlushDelay: TimeInterval
    /// 段落最长持续时间（秒），从 pending 第一条开始计。
    var maxParagraphDuration: TimeInterval
    /// 段落最大字符数（英文 + 中文），超过则强制成段。
    var maxParagraphChars: Int
    /// 每个回答任务携带的历史 final 字幕条数上限（pending 陈述另计）。
    var contextCount: Int

    init(
        statementFlushDelay: TimeInterval = 2.2,
        maxParagraphDuration: TimeInterval = 25,
        maxParagraphChars: Int = 900,
        contextCount: Int = 4
    ) {
        self.statementFlushDelay = statementFlushDelay
        self.maxParagraphDuration = maxParagraphDuration
        self.maxParagraphChars = maxParagraphChars
        self.contextCount = contextCount
    }

    private enum CodingKeys: String, CodingKey {
        case statementFlushDelay
        case maxParagraphDuration
        case maxParagraphChars
        case contextCount
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            statementFlushDelay: try container.decodeIfPresent(TimeInterval.self, forKey: .statementFlushDelay) ?? 2.2,
            maxParagraphDuration: try container.decodeIfPresent(TimeInterval.self, forKey: .maxParagraphDuration) ?? 25,
            maxParagraphChars: try container.decodeIfPresent(Int.self, forKey: .maxParagraphChars) ?? 900,
            contextCount: try container.decodeIfPresent(Int.self, forKey: .contextCount) ?? 4
        )
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(statementFlushDelay, forKey: .statementFlushDelay)
        try container.encode(maxParagraphDuration, forKey: .maxParagraphDuration)
        try container.encode(maxParagraphChars, forKey: .maxParagraphChars)
        try container.encode(contextCount, forKey: .contextCount)
    }
}
