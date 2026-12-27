import Foundation

/// 自动回答规则参数。所有时间/数量阈值可注入，便于单元测试。
struct AutoAnswerPolicy: Sendable, Equatable {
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
}
