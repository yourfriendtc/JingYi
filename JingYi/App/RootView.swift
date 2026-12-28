import Foundation
import SwiftUI

/// 根视图：DEBUG 下显示由 Mock 引擎 + MockLLMClient 驱动的双栏字幕舞台（演示模式），
/// 并可通过启动参数 `-showKnowledgeBase` / `-showDisplaySettings` 进入设置页；Release 保留占位。
/// M5 起替换为 AppModel 驱动的 setup / runtime 双根视图。
@MainActor
struct RootView: View {
    #if DEBUG
    @State private var displaySettings: DisplaySettingsStore
    @State private var knowledgeStore: KnowledgeStore
    @State private var demoCoordinator: AutoSessionCoordinator

    init() {
        let display = DisplaySettingsStore()
        let knowledge = KnowledgeStore()
        _displaySettings = State(initialValue: display)
        _knowledgeStore = State(initialValue: knowledge)
        _demoCoordinator = State(initialValue: AutoSessionCoordinator(
            engine: MockTranslationEngine(stepDelay: 0.45, simulateReconnect: true),
            llmClient: MockLLMClient(),
            candidatesProvider: { job in knowledge.candidates(for: job) },
            isDemo: true
        ))
    }
    #else
    init() {}
    #endif

    var body: some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-showKnowledgeBase") {
            KnowledgeBaseView(store: knowledgeStore)
        } else if ProcessInfo.processInfo.arguments.contains("-showDisplaySettings") {
            DisplaySettingsView(store: displaySettings)
        } else {
            SubtitleStageView(coordinator: demoCoordinator, displaySettings: displaySettings)
        }
        #else
        DisplayStyle.paper
            .ignoresSafeArea()
            .overlay {
                Text("静译")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(DisplayStyle.ink)
            }
            .statusBarHidden(true)
        #endif
    }
}
