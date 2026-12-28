#if DEBUG
import Foundation

/// 仅 DEBUG / 单元测试使用的 Mock 回答客户端（docs/03 §4）。
/// 按 prompt 中的 TASK 与候选资料回放预置输出，覆盖 prepared / mixed / general 三种标签；
/// 可逐块流式产出 `<use>…</use><sources>…</sources><zh>…</zh><en>…</en>`，并记录请求供测试断言。
/// 不可进入 Release；界面必须以「演示模式」标识。
final class MockLLMClient: LLMClient {
    enum Mode: Equatable, Sendable {
        case automatic
        case fixed(String)
    }

    private let mode: Mode
    private let chunkSize: Int
    private let chunkDelay: TimeInterval
    private let sleep: @Sendable (TimeInterval) async -> Void
    private let lock = NSLock()
    private var recordedRequests: [[ChatMessage]] = []

    var requests: [[ChatMessage]] {
        lock.lock()
        defer { lock.unlock() }
        return recordedRequests
    }

    init(
        mode: Mode = .automatic,
        chunkSize: Int = 5,
        chunkDelay: TimeInterval = 0.04,
        sleep: @escaping @Sendable (TimeInterval) async -> Void = MockLLMClient.defaultSleep
    ) {
        self.mode = mode
        self.chunkSize = max(1, chunkSize)
        self.chunkDelay = max(0, chunkDelay)
        self.sleep = sleep
    }

    static let defaultSleep: @Sendable (TimeInterval) async -> Void = { seconds in
        guard seconds > 0 else { return }
        let nanoseconds = UInt64(seconds * 1_000_000_000)
        try? await Task.sleep(nanoseconds: nanoseconds)
    }

    /// 预置输出（关键词只看目标英文，避免候选资料里的关键词误触发模式）：
    /// - 问句 + 候选 + 目标含 mitosis/meiosis → prepared；
    /// - 问句 + 候选 + 目标含 ATP → mixed；
    /// - 其他问句 → general（睡眠示例）；
    /// - 陈述 → general 要点解释。
    static func scriptedAnswer(for messages: [ChatMessage]) -> String {
        let user = messages.last(where: { $0.role == .user })?.content ?? ""
        let hasCandidate = user.contains("[P")
        let isQuestion = user.contains("TASK: QUESTION")
        let target = targetEnglish(in: user).lowercased()

        if isQuestion, hasCandidate,
           target.contains("mitosis") || target.contains("meiosis") || target.contains("有丝分裂") {
            return "<use>prepared</use>\n<sources>P1</sources>\n<zh>有丝分裂产生两个遗传信息相同的体细胞；减数分裂产生四个染色体数目减半的生殖细胞。</zh>\n<en>Mitosis produces two genetically identical body cells, while meiosis produces four gametes with half the chromosome number.</en>"
        }
        if isQuestion, hasCandidate, target.contains("atp") {
            return "<use>mixed</use>\n<sources>P1</sources>\n<zh>ATP 是细胞的主要能量货币，细胞用它驱动主动运输、肌肉收缩和许多合成反应。</zh>\n<en>ATP is the cell's main energy currency, used to power active transport, muscle contraction, and many synthesis reactions.</en>"
        }
        if isQuestion {
            return "<use>general</use>\n<sources>none</sources>\n<zh>睡眠帮助大脑巩固记忆：海马体会在慢波睡眠期间重放白天的活动模式，把短期信息转入长期记忆。</zh>\n<en>Sleep helps the brain consolidate memories: during slow-wave sleep, the hippocampus replays daytime activity patterns to move information into long-term memory.</en>"
        }
        return "<use>general</use>\n<sources>none</sources>\n<zh>要点：睡眠并非被动休息，它通过重放与整合强化刚学到的信息。</zh>\n<en>Key point: sleep is not passive rest; it strengthens newly learned information through replay and consolidation.</en>"
    }

    /// 提取 prompt 中 `LATEST QUESTION/STATEMENT — ENGLISH TRANSCRIPT:` 的下一行作为目标英文。
    static func targetEnglish(in userMessage: String) -> String {
        let lines = userMessage.components(separatedBy: "\n")
        if let index = lines.firstIndex(where: { $0.hasSuffix("ENGLISH TRANSCRIPT:") }), index + 1 < lines.count {
            return lines[index + 1]
        }
        return userMessage
    }

    func stream(messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
        lock.lock()
        recordedRequests.append(messages)
        lock.unlock()

        let answer: String
        switch mode {
        case .automatic:
            answer = Self.scriptedAnswer(for: messages)
        case .fixed(let text):
            answer = text
        }
        let chunks = Self.chunked(answer, size: chunkSize)
        let delay = chunkDelay
        let sleep = self.sleep

        return AsyncThrowingStream { continuation in
            let task = Task {
                for chunk in chunks {
                    if Task.isCancelled {
                        continuation.finish(throwing: LLMClientError.cancelled)
                        return
                    }
                    await sleep(delay)
                    if Task.isCancelled {
                        continuation.finish(throwing: LLMClientError.cancelled)
                        return
                    }
                    continuation.yield(chunk)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    /// 按 Character 每 `size` 个切块。
    static func chunked(_ text: String, size: Int) -> [String] {
        let step = max(1, size)
        var result: [String] = []
        var current = ""
        for character in text {
            current.append(character)
            if current.count >= step {
                result.append(current)
                current = ""
            }
        }
        if !current.isEmpty {
            result.append(current)
        }
        return result
    }
}
#endif
