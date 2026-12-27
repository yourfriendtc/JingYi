import Foundation
import SwiftUI

/// M0 占位根视图；M2 仅在 DEBUG 下显示由 Mock 驱动的临时字幕舞台（演示模式）。
/// DEBUG 启动参数 `-showDisplaySettings` 可直接进入设置页「显示设置」（仅调试入口，运行态舞台无任何控件）。
/// M5 起替换为 AppModel 驱动的 setup / runtime 双根视图。
@MainActor
struct RootView: View {
    @State private var displaySettings = DisplaySettingsStore()

    #if DEBUG
    @State private var demoStageModel = SubtitleStageModel(
        engine: MockTranslationEngine(stepDelay: 0.45, simulateReconnect: true),
        isDemo: true
    )
    #endif

    var body: some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-showDisplaySettings") {
            DisplaySettingsView(store: displaySettings)
        } else {
            SubtitleStageView(model: demoStageModel, displaySettings: displaySettings)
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
