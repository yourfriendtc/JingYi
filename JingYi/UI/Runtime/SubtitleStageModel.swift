import Foundation
import Observation

/// 临时字幕舞台模型（M2 离线阶段）。消费归一化 `TranslationEngineEvent`，维护最近字幕与连接状态。
@MainActor
@Observable
final class SubtitleStageModel {
    @ObservationIgnored private let engine: SpeechTranslationEngine
    @ObservationIgnored private var eventTask: Task<Void, Never>?

    private(set) var captions: [CaptionSegment] = []
    private(set) var connectionState: EngineConnectionState = .idle
    let isDemo: Bool

    private let maxStoredCaptions = 50

    init(engine: SpeechTranslationEngine, isDemo: Bool = false) {
        self.engine = engine
        self.isDemo = isDemo
    }

    /// UI 只显示最近 3 条字幕。
    var visibleCaptions: [CaptionSegment] {
        Array(captions.suffix(3))
    }

    /// 舞台底部纯文本状态提示（无控件）；正常聆听且有字幕时保持安静。
    var runtimeNotice: String? {
        switch connectionState {
        case .idle:
            return nil
        case .connecting:
            return "正在连接…"
        case .listening:
            return captions.isEmpty ? "正在聆听…" : nil
        case .reconnecting:
            return "正在恢复字幕连接…"
        case .failed(let message):
            return message
        }
    }

    func start() async {
        captions.removeAll()
        connectionState = .connecting
        startEventLoopIfNeeded()
        do {
            try await engine.connect()
        } catch {
            handle(.state(.failed("字幕连接失败")))
        }
    }

    func stop() async {
        await engine.disconnect()
        eventTask?.cancel()
        eventTask = nil
    }

    private func startEventLoopIfNeeded() {
        guard eventTask == nil else { return }
        let stream = engine.events
        eventTask = Task { @MainActor [weak self] in
            for await event in stream {
                guard let self else { break }
                self.handle(event)
            }
        }
    }

    /// 处理单条引擎事件（事件循环与单元测试共用）。
    func handle(_ event: TranslationEngineEvent) {
        switch event {
        case .state(let state):
            connectionState = state
        case .caption(let snapshot):
            ingest(snapshot)
        case .diagnostic:
            // 诊断信息只用于 DEBUG 日志，不显示在舞台。
            break
        }
    }

    private func ingest(_ snapshot: CaptionSnapshot) {
        if let index = captions.firstIndex(where: { $0.id == snapshot.id }) {
            // isFinal == true 的快照稳定后不可再被更新。
            guard !captions[index].isFinal else { return }
            captions[index].english = snapshot.english
            captions[index].chinese = snapshot.chinese
            captions[index].isFinal = snapshot.isFinal
            captions[index].updatedAt = Date()
        } else {
            let now = Date()
            captions.append(CaptionSegment(
                id: snapshot.id,
                english: snapshot.english,
                chinese: snapshot.chinese,
                isFinal: snapshot.isFinal,
                createdAt: now,
                updatedAt: now
            ))
            if captions.count > maxStoredCaptions {
                captions.removeFirst(captions.count - maxStoredCaptions)
            }
        }
    }
}
