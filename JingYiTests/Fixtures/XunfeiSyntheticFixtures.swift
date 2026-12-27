import Foundation
@testable import JingYi

/// SYNTHETIC fixtures only.
///
/// 结构依据 docs/03 §2.4 的文字描述手工构造（apd / rpl+rg / 识别先 final / 对齐窗口），
/// **不是**讯飞真实响应，不含任何密钥或真实 sid。
/// M2 拿到控制台真实文档与脱敏响应 fixture 后，应补充/替换这些合成用例并复核字段假设。
/// 每句使用显式 `sentenceKey`（第一句 "s1"、第二句 "s2"）以验证按句身份合并。
enum XunfeiSyntheticFixtures {
    enum Step {
        case recognition(XunfeiRecognitionFragment)
        case translation(XunfeiTranslationFragment)
    }

    static let firstSentenceKey = "s1"
    static let secondSentenceKey = "s2"

    static let expectedSentenceOneEnglish = "The hippocampus replays memories"
    static let expectedSentenceOneChinese = "海马体重放记忆。"
    static let expectedSentenceTwoEnglish = "During slow-wave sleep it strengthens synapses"
    static let expectedSentenceTwoChinese = "在慢波睡眠期间，它会强化突触连接。"

    /// 第一句：apd 增量 → rpl 替换 "patterns"（rg [24, 32]）→ 识别 final → 翻译 final。
    static let sentenceOne: [Step] = [
        .recognition(XunfeiRecognitionFragment(sentenceKey: firstSentenceKey, text: "The hippocampus", pgs: "apd")),
        .translation(XunfeiTranslationFragment(sentenceKey: firstSentenceKey, src: "The hippocampus", dst: "海马体")),
        .recognition(XunfeiRecognitionFragment(sentenceKey: firstSentenceKey, text: "replays patterns", pgs: "apd")),
        .recognition(XunfeiRecognitionFragment(sentenceKey: firstSentenceKey, text: "memories", pgs: "rpl", rg: [24, 32])),
        .translation(XunfeiTranslationFragment(sentenceKey: firstSentenceKey, src: "The hippocampus replays memories", dst: "海马体重放记忆")),
        .recognition(XunfeiRecognitionFragment(sentenceKey: firstSentenceKey, text: "", pgs: "apd", isFinal: true)),
        .translation(XunfeiTranslationFragment(sentenceKey: firstSentenceKey, src: "The hippocampus replays memories", dst: "海马体重放记忆。", isFinal: true))
    ]

    /// 第二句：继续增量 → rpl 替换 "connections"（rg [38, 49]）→ 识别 final → 翻译 final。
    static let sentenceTwo: [Step] = [
        .recognition(XunfeiRecognitionFragment(sentenceKey: secondSentenceKey, text: "During slow-wave sleep", pgs: "apd")),
        .translation(XunfeiTranslationFragment(sentenceKey: secondSentenceKey, src: "During slow-wave sleep", dst: "在慢波睡眠期间")),
        .recognition(XunfeiRecognitionFragment(sentenceKey: secondSentenceKey, text: "it strengthens connections", pgs: "apd")),
        .recognition(XunfeiRecognitionFragment(sentenceKey: secondSentenceKey, text: "synapses", pgs: "rpl", rg: [38, 49])),
        .translation(XunfeiTranslationFragment(sentenceKey: secondSentenceKey, src: "During slow-wave sleep it strengthens synapses", dst: "在慢波睡眠期间，它会强化突触连接")),
        .recognition(XunfeiRecognitionFragment(sentenceKey: secondSentenceKey, text: "", pgs: "apd", isFinal: true)),
        .translation(XunfeiTranslationFragment(sentenceKey: secondSentenceKey, src: "During slow-wave sleep it strengthens synapses", dst: "在慢波睡眠期间，它会强化突触连接。", isFinal: true))
    ]
}
