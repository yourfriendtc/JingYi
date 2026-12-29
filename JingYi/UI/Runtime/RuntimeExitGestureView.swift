import SwiftUI
import UIKit

/// 运行态备用退出入口：全屏透明区域四指长按 2.5 秒触发确认遮罩。
/// 可见的「退出字幕」按钮位于 `SubtitleStageView` 右上角；两者共用本文件的确认遮罩。
@MainActor
struct RuntimeExitGestureView: View {
    let onTrigger: () -> Void

    var body: some View {
        FourFingerLongPressView(onTrigger: onTrigger)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
    }
}

/// 退出字幕确认遮罩：「暂停字幕并进入设置？」/「继续字幕」/「退出并进入设置」/「退出程序」。
@MainActor
struct RuntimeExitConfirmationOverlay: View {
    let onContinue: () -> Void
    let onExit: () -> Void
    let onTerminate: () -> Void

    var body: some View {
        ZStack {
            DisplayStyle.paper
                .ignoresSafeArea()
            VStack(spacing: 24) {
                Text("暂停字幕并进入设置？")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(DisplayStyle.ink)
                Text("确认后会暂停麦克风、断开讯飞并进入设置；可随时点击「开始全自动字幕」返回。「退出程序」会先停止录音与连接，再直接终止 App。")
                    .font(.body)
                    .foregroundStyle(DisplayStyle.ink.opacity(0.7))
                    .multilineTextAlignment(.center)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 20) {
                        actionButtons
                    }
                    VStack(spacing: 12) {
                        actionButtons
                    }
                }
            }
            .padding(32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var actionButtons: some View {
        Button("继续字幕") {
            onContinue()
        }
        .buttonStyle(.bordered)
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
        Button("退出并进入设置") {
            onExit()
        }
        .buttonStyle(.borderedProminent)
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
        Button("退出程序") {
            onTerminate()
        }
        .buttonStyle(.bordered)
        .tint(.red)
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
    }
}

@MainActor
private struct FourFingerLongPressView: UIViewRepresentable {
    let onTrigger: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onTrigger: onTrigger)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let recognizer = UILongPressGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handle(_:))
        )
        recognizer.numberOfTouchesRequired = 4
        recognizer.minimumPressDuration = 2.5
        recognizer.cancelsTouchesInView = false
        view.addGestureRecognizer(recognizer)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.onTrigger = onTrigger
    }

    final class Coordinator: NSObject {
        var onTrigger: () -> Void

        init(onTrigger: @escaping () -> Void) {
            self.onTrigger = onTrigger
        }

        @MainActor
        @objc func handle(_ recognizer: UILongPressGestureRecognizer) {
            if recognizer.state == .began {
                onTrigger()
            }
        }
    }
}
