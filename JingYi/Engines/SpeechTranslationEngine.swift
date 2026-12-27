import Foundation

enum EngineConnectionState: Sendable, Equatable {
    case idle
    case connecting
    case listening
    case reconnecting(attempt: Int)
    /// 面向用户的简短中文说明。
    case failed(String)
}

enum TranslationEngineEvent: Sendable, Equatable {
    case state(EngineConnectionState)
    case caption(CaptionSnapshot)
    /// 只用于调试，不直接显示给使用者。
    case diagnostic(String)
}

/// 第一段（语音 → 双语字幕）引擎的归一化协议。真实讯飞/DeepSeek 等协议细节只能出现在 adapter 内。
protocol SpeechTranslationEngine: AnyObject {
    var events: AsyncStream<TranslationEngineEvent> { get }
    func connect() async throws
    func push(_ chunk: AudioChunk) async
    func finish() async
    func disconnect() async
}
