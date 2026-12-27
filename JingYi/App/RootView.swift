import SwiftUI

/// M0 占位根视图；M2 仅在 DEBUG 下显示由 Mock 驱动的临时字幕舞台（演示模式）。
/// M5 起替换为 AppModel 驱动的 setup / runtime 双根视图。
@MainActor
struct RootView: View {
    #if DEBUG
    @State private var demoStageModel = SubtitleStageModel(
        engine: MockTranslationEngine(stepDelay: 0.45, simulateReconnect: true),
        isDemo: true
    )
    #endif

    var body: some View {
        #if DEBUG
        SubtitleStageView(model: demoStageModel)
        #else
        Color(red: 0xF6 / 255.0, green: 0xF2 / 255.0, blue: 0xE9 / 255.0)
            .ignoresSafeArea()
            .overlay {
                Text("静译")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(Color(red: 0x15 / 255.0, green: 0x23 / 255.0, blue: 0x1D / 255.0))
            }
            .statusBarHidden(true)
        #endif
    }
}
