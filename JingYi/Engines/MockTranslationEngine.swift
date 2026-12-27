#if DEBUG
import Foundation

/// 仅 DEBUG / 单元测试使用的 Mock 第一段引擎（docs/02 §4、docs/03 §4）。
/// 不可进入 Release；界面必须以「演示模式」标识。
/// 按脚本产出：一条 partial → final 的问句 + 两条陈述，含中文翻译；可选模拟重连状态。
final class MockTranslationEngine: SpeechTranslationEngine {
    let events: AsyncStream<TranslationEngineEvent>

    private let continuation: AsyncStream<TranslationEngineEvent>.Continuation
    private let stepDelay: TimeInterval
    private let sleep: @Sendable (TimeInterval) async -> Void
    private let simulateReconnect: Bool
    private let lock = NSLock()
    private var runTask: Task<Void, Never>?

    init(
        stepDelay: TimeInterval = 0.4,
        simulateReconnect: Bool = false,
        sleep: @escaping @Sendable (TimeInterval) async -> Void = MockTranslationEngine.defaultSleep
    ) {
        self.stepDelay = max(0, stepDelay)
        self.simulateReconnect = simulateReconnect
        self.sleep = sleep
        let (stream, cont) = AsyncStream<TranslationEngineEvent>.makeStream(bufferingPolicy: .unbounded)
        self.events = stream
        self.continuation = cont
    }

    static let defaultSleep: @Sendable (TimeInterval) async -> Void = { seconds in
        guard seconds > 0 else { return }
        let nanoseconds = UInt64(seconds * 1_000_000_000)
        try? await Task.sleep(nanoseconds: nanoseconds)
    }

    func connect() async throws {
        lock.lock()
        let previous = runTask
        let task: Task<Void, Never> = Task { [weak self] in
            _ = await self?.runScript()
        }
        runTask = task
        lock.unlock()
        previous?.cancel()
    }

    func push(_ chunk: AudioChunk) async {
        _ = chunk
    }

    func finish() async {
        await stopScriptAndEmitIdle()
    }

    func disconnect() async {
        await stopScriptAndEmitIdle()
    }

    /// 测试辅助：等待当前脚本 Task 结束；未开始时立即返回。
    func waitForCompletion() async {
        let task = currentTask()
        _ = await task?.value
    }

    // MARK: - Script

    private func currentTask() -> Task<Void, Never>? {
        lock.lock()
        defer { lock.unlock() }
        return runTask
    }

    private func stopScriptAndEmitIdle() async {
        let task = currentTask()
        lock.lock()
        runTask = nil
        lock.unlock()
        task?.cancel()
        continuation.yield(.state(.idle))
    }

    private func pause() async -> Bool {
        await sleep(stepDelay)
        return !Task.isCancelled
    }

    private func emit(_ event: TranslationEngineEvent) {
        guard !Task.isCancelled else { return }
        continuation.yield(event)
    }

    private func runScript() async {
        emit(.state(.connecting))
        guard await pause() else { return }
        emit(.state(.listening))
        guard await pause() else { return }

        // 问句：partial（英文）→ partial（中英）→ final
        let questionID = UUID()
        let questionEnglish = "Why does sleep matter for memory?"
        let questionChinese = "为什么睡眠对记忆很重要？"
        emit(.caption(CaptionSnapshot(id: questionID, english: questionEnglish, chinese: "", isFinal: false)))
        guard await pause() else { return }
        emit(.caption(CaptionSnapshot(id: questionID, english: questionEnglish, chinese: questionChinese, isFinal: false)))
        guard await pause() else { return }
        emit(.caption(CaptionSnapshot(id: questionID, english: questionEnglish, chinese: questionChinese, isFinal: true)))
        guard await pause() else { return }

        if simulateReconnect {
            emit(.state(.reconnecting(attempt: 1)))
            guard await pause() else { return }
            emit(.state(.listening))
            guard await pause() else { return }
        }

        // 陈述 1
        let statementOneID = UUID()
        let statementOneEnglish = "Sleep supports memory consolidation."
        let statementOneChinese = "睡眠帮助巩固记忆。"
        emit(.caption(CaptionSnapshot(id: statementOneID, english: statementOneEnglish, chinese: statementOneChinese, isFinal: false)))
        guard await pause() else { return }
        emit(.caption(CaptionSnapshot(id: statementOneID, english: statementOneEnglish, chinese: statementOneChinese, isFinal: true)))
        guard await pause() else { return }

        // 陈述 2
        let statementTwoID = UUID()
        let statementTwoEnglish = "During slow-wave sleep, the hippocampus replays patterns."
        let statementTwoChinese = "在慢波睡眠期间，海马体会重放活动模式。"
        emit(.caption(CaptionSnapshot(id: statementTwoID, english: statementTwoEnglish, chinese: statementTwoChinese, isFinal: false)))
        guard await pause() else { return }
        emit(.caption(CaptionSnapshot(id: statementTwoID, english: statementTwoEnglish, chinese: statementTwoChinese, isFinal: true)))
    }

    deinit {
        runTask?.cancel()
        continuation.finish()
    }
}
#endif
