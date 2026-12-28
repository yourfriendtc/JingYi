import SwiftUI
import UIKit

/// 运行态隐藏入口（docs/01 §2.3）：左上角 64×64pt 透明区域四指长按 2.5 秒，
/// 触发后显示极简确认遮罩；确认后暂停会话并进入设置。平时不可见，不显示提示图标。
@MainActor
struct RuntimeExitGestureView: View {
    let onExitRequested: () -> Void
    @State private var showConfirmation = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            FourFingerLongPressView {
                showConfirmation = true
            }
            .frame(width: 64, height: 64)

            if showConfirmation {
                confirmationOverlay
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var confirmationOverlay: some View {
        ZStack {
            DisplayStyle.paper
                .ignoresSafeArea()
            VStack(spacing: 24) {
                Text("进入设置？")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(DisplayStyle.ink)
                Text("确认后会暂停字幕并进入设置；可随时点击「开始全自动字幕」返回。")
                    .font(.body)
                    .foregroundStyle(DisplayStyle.ink.opacity(0.7))
                    .multilineTextAlignment(.center)
                HStack(spacing: 20) {
                    Button("继续字幕") {
                        showConfirmation = false
                    }
                    .buttonStyle(.bordered)
                    Button("进入设置") {
                        showConfirmation = false
                        onExitRequested()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(32)
        }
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
