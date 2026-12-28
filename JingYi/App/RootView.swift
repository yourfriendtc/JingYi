import Foundation
import SwiftUI

/// 根视图：由 AppModel 驱动 setup / runtime / settings 三态；
/// DEBUG 保留 `-showDemoStage`（Mock 演示舞台）与 `-showKnowledgeBase` / `-showDisplaySettings` 调试启动参数。
@MainActor
struct RootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: AppModel
    #if DEBUG
    @State private var displaySettings: DisplaySettingsStore
    @State private var knowledgeStore: KnowledgeStore
    @State private var demoCoordinator: AutoSessionCoordinator
    #endif

    init() {
        _model = State(initialValue: AppModel())
        #if DEBUG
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
        #endif
    }

    var body: some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-showDemoStage") {
            demoStage
        } else if ProcessInfo.processInfo.arguments.contains("-showKnowledgeBase") {
            KnowledgeBaseView(store: knowledgeStore)
        } else if ProcessInfo.processInfo.arguments.contains("-showDisplaySettings") {
            DisplaySettingsView(store: displaySettings)
        } else {
            appRoot
        }
        #else
        appRoot
        #endif
    }

    #if DEBUG
    private var demoStage: some View {
        SubtitleStageView(coordinator: demoCoordinator, displaySettings: displaySettings)
    }
    #endif

    private var appRoot: some View {
        Group {
            switch model.mode {
            case .loading:
                DisplayStyle.paper.ignoresSafeArea()
            case .setup:
                SetupFlowView(model: model)
            case .runtime:
                if let coordinator = model.coordinator {
                    SubtitleStageView(
                        coordinator: coordinator,
                        displaySettings: model.displaySettings,
                        onExitRequested: {
                            Task { await model.showSettingsFromRuntime() }
                        },
                        onTerminateRequested: {
                            Task { await model.exitApplication() }
                        }
                    )
                } else {
                    DisplayStyle.paper.ignoresSafeArea()
                }
            case .settings:
                SettingsHomeView(model: model)
            }
        }
        .task { await model.bootstrap() }
        .onChange(of: scenePhase) { _, phase in
            Task { await model.handleScenePhase(AppScenePhase(phase)) }
        }
    }
}

private extension AppScenePhase {
    init(_ phase: ScenePhase) {
        switch phase {
        case .active:
            self = .active
        case .inactive:
            self = .inactive
        case .background:
            self = .background
        default:
            self = .background
        }
    }
}
