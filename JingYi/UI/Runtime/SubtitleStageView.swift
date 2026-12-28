import SwiftUI

/// 运行态字幕舞台（docs/01 §3）：横屏左右双栏（字幕约 60% / 回答约 40%），竖屏上下（字幕约 55% / 回答约 45%）。
/// 全屏、无按钮/输入/导航/状态栏/工具栏；字号统一来自 `DisplaySettingsStore.fontScale` + `DisplayStyle`；
/// DEBUG 演示时左上角显示「演示模式」。
@MainActor
struct SubtitleStageView: View {
    let coordinator: AutoSessionCoordinator
    let displaySettings: DisplaySettingsStore
    var onExitRequested: () -> Void = {}

    var body: some View {
        let scale = displaySettings.fontScale
        GeometryReader { geometry in
            let isLandscape = geometry.size.width >= geometry.size.height
            Group {
                if isLandscape {
                    HStack(alignment: .top, spacing: 0) {
                        LiveCaptionColumn(captions: coordinator.visibleCaptions, scale: scale)
                            .frame(width: geometry.size.width * 0.6)
                        Rectangle()
                            .fill(DisplayStyle.ink.opacity(0.08))
                            .frame(width: 1)
                        AIAnswerColumn(answers: coordinator.visibleAnswers, scale: scale)
                            .frame(maxWidth: .infinity)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        LiveCaptionColumn(captions: coordinator.visibleCaptions, scale: scale)
                            .frame(height: geometry.size.height * 0.55)
                        Rectangle()
                            .fill(DisplayStyle.ink.opacity(0.08))
                            .frame(height: 1)
                        AIAnswerColumn(answers: coordinator.visibleAnswers, scale: scale)
                            .frame(maxHeight: .infinity)
                    }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        }
        .background(DisplayStyle.paper.ignoresSafeArea())
        .overlay(alignment: .topLeading) {
            if coordinator.isDemo {
                Text("演示模式")
                    .font(DisplayStyle.font(for: .label, scale: scale))
                    .foregroundStyle(DisplayStyle.ink.opacity(0.72))
                    .padding(.leading, 44)
                    .padding(.top, 22)
                    .accessibilityLabel("演示模式")
            }
        }
        .overlay(alignment: .bottomLeading) {
            if let notice = coordinator.runtimeNotice {
                Text(notice)
                    .font(DisplayStyle.font(for: .status, scale: scale))
                    .foregroundStyle(DisplayStyle.ink.opacity(0.55))
                    .padding(.leading, 44)
                    .padding(.bottom, 24)
            }
        }
        .overlay(alignment: .topLeading) {
            RuntimeExitGestureView(onExitRequested: onExitRequested)
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .task {
            await coordinator.start()
        }
        .onDisappear {
            if coordinator.isDemo {
                Task { await coordinator.stop() }
            }
        }
    }
}
