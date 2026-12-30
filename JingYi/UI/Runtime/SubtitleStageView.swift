import SwiftUI
import UIKit

/// 运行态字幕舞台（docs/01 §3）：字幕区约 45% / 回答区约 55%。
/// iPad 保持横屏左右 45/55、竖屏上下 45/55；iPhone 无论横竖屏都使用上下分栏的紧凑布局，
/// 并在 iPhone 上按安全区（灵动岛/刘海/Home 指示条）收缩前景内容。
/// 自动流程进入后零操作；除右上角始终可见的低对比度「退出字幕」确认入口外无其他控件；
/// 字号统一来自 `DisplaySettingsStore.fontScale` + `DisplayStyle`；DEBUG 演示时左上角显示「演示模式」。
@MainActor
struct SubtitleStageView: View {
    let coordinator: AutoSessionCoordinator
    let displaySettings: DisplaySettingsStore
    var onExitRequested: () -> Void = {}
    var onTerminateRequested: () -> Void = {}

    @State private var showExitConfirmation = false

    private var isPhone: Bool {
        UIDevice.current.userInterfaceIdiom == .phone
    }

    var body: some View {
        let scale = displaySettings.fontScale
        let compact = isPhone
        GeometryReader { geometry in
            let insets: EdgeInsets = compact ? geometry.safeAreaInsets : EdgeInsets()
            let contentWidth = max(0, geometry.size.width - insets.leading - insets.trailing)
            let contentHeight = max(0, geometry.size.height - insets.top - insets.bottom)
            let axis = StageLayout.axis(
                width: Double(contentWidth),
                height: Double(contentHeight),
                isPhone: compact
            )
            ZStack {
                stageColumns(
                    scale: scale,
                    compact: compact,
                    axis: axis,
                    contentWidth: contentWidth,
                    contentHeight: contentHeight
                )
                .frame(width: contentWidth, height: contentHeight, alignment: .topLeading)

                if coordinator.isDemo {
                    VStack {
                        HStack {
                            Text("演示模式")
                                .font(DisplayStyle.font(for: .label, scale: scale))
                                .foregroundStyle(DisplayStyle.ink.opacity(0.72))
                                .padding(.leading, 44)
                                .padding(.top, 22)
                                .accessibilityLabel("演示模式")
                            Spacer()
                        }
                        Spacer()
                    }
                }

                if let notice = coordinator.runtimeNotice {
                    VStack {
                        Spacer()
                        HStack {
                            Text(notice)
                                .font(DisplayStyle.font(for: .status, scale: scale))
                                .foregroundStyle(DisplayStyle.ink.opacity(0.55))
                                .padding(.leading, 44)
                                .padding(.bottom, 24)
                            Spacer()
                        }
                    }
                }

                // 备用入口：全屏四指长按 2.5 秒；位于退出按钮与确认遮罩之下，避免阻断可见按钮点击。
                RuntimeExitGestureView {
                    showExitConfirmation = true
                }
                .allowsHitTesting(!showExitConfirmation)

                VStack {
                    HStack {
                        Spacer()
                        exitButton(scale: scale)
                    }
                    Spacer()
                }

                if showExitConfirmation {
                    RuntimeExitConfirmationOverlay(
                        onContinue: {
                            showExitConfirmation = false
                        },
                        onExit: {
                            showExitConfirmation = false
                            onExitRequested()
                        },
                        onTerminate: {
                            showExitConfirmation = false
                            onTerminateRequested()
                        }
                    )
                }
            }
            .frame(width: contentWidth, height: contentHeight, alignment: .topLeading)
            .padding(insets)
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .background(DisplayStyle.paper.ignoresSafeArea())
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

    @ViewBuilder
    private func stageColumns(
        scale: Double,
        compact: Bool,
        axis: StageAxis,
        contentWidth: CGFloat,
        contentHeight: CGFloat
    ) -> some View {
        switch axis {
        case .sideBySide:
            HStack(alignment: .top, spacing: 0) {
                LiveCaptionColumn(captions: coordinator.visibleCaptions, scale: scale, compact: compact)
                    .frame(width: CGFloat(StageLayout.captionExtent(total: Double(contentWidth))))
                Rectangle()
                    .fill(DisplayStyle.ink.opacity(0.08))
                    .frame(width: 1)
                AIAnswerColumn(
                    answers: coordinator.visibleAnswers,
                    scale: scale,
                    compact: compact,
                    readProgress: coordinator.answerReadProgress
                )
                    .frame(maxWidth: .infinity)
            }
        case .stacked:
            VStack(alignment: .leading, spacing: 0) {
                LiveCaptionColumn(captions: coordinator.visibleCaptions, scale: scale, compact: compact)
                    .frame(height: CGFloat(StageLayout.captionExtent(total: Double(contentHeight))))
                Rectangle()
                    .fill(DisplayStyle.ink.opacity(0.08))
                    .frame(height: 1)
                AIAnswerColumn(
                    answers: coordinator.visibleAnswers,
                    scale: scale,
                    compact: compact,
                    readProgress: coordinator.answerReadProgress
                )
                    .frame(maxHeight: .infinity)
            }
        }
    }

    /// 始终可见的文字退出按钮：触控区至少 44×44pt，低对比度但清晰可读。
    private func exitButton(scale: Double) -> some View {
        Button("退出字幕") {
            showExitConfirmation = true
        }
        .buttonStyle(.plain)
        .font(DisplayStyle.font(for: .label, scale: scale))
        .foregroundStyle(DisplayStyle.ink.opacity(0.5))
        .frame(minWidth: 44, minHeight: 44)
        .padding(.horizontal, 10)
        .contentShape(Rectangle())
        .padding(.top, 14)
        .padding(.trailing, 16)
        .accessibilityLabel("退出字幕")
    }
}
