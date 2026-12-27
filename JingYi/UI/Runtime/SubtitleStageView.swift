import SwiftUI

/// 临时字幕舞台（M2 离线阶段）：只显示最近 3 条实时字幕与必要纯文本状态，无任何按钮/输入/导航。
/// 字号统一来自 `DisplaySettingsStore.fontScale` + `DisplayStyle`；放大后自动换行、不截断，并继续滚到底部。
@MainActor
struct SubtitleStageView: View {
    let model: SubtitleStageModel
    let displaySettings: DisplaySettingsStore

    var body: some View {
        let scale = displaySettings.fontScale
        ZStack(alignment: .topLeading) {
            DisplayStyle.paper.ignoresSafeArea()
            captionColumn(scale: scale)
            if model.isDemo {
                Text("演示模式")
                    .font(DisplayStyle.font(for: .label, scale: scale))
                    .foregroundStyle(DisplayStyle.ink.opacity(0.72))
                    .padding(.leading, 44)
                    .padding(.top, 22)
                    .accessibilityLabel("演示模式")
            }
        }
        .overlay(alignment: .bottomLeading) {
            if let notice = model.runtimeNotice {
                Text(notice)
                    .font(DisplayStyle.font(for: .status, scale: scale))
                    .foregroundStyle(DisplayStyle.ink.opacity(0.55))
                    .padding(.leading, 44)
                    .padding(.bottom, 24)
            }
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .task {
            await model.start()
        }
        .onDisappear {
            Task { await model.stop() }
        }
    }

    private func captionColumn(scale: Double) -> some View {
        let visible = model.visibleCaptions
        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 30) {
                    ForEach(Array(visible.enumerated()), id: \.element.id) { index, caption in
                        captionBlock(caption, isLatest: index == visible.count - 1, scale: scale)
                    }
                    Color.clear
                        .frame(height: 1)
                        .id("caption-bottom-anchor")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 44)
                .padding(.top, 64)
                .padding(.bottom, 56)
            }
            .scrollDisabled(true)
            .onChange(of: visible.last?.updatedAt) { _, _ in
                withAnimation(.easeOut(duration: 0.12)) {
                    proxy.scrollTo("caption-bottom-anchor", anchor: .bottom)
                }
            }
            .onChange(of: visible.count) { _, _ in
                proxy.scrollTo("caption-bottom-anchor", anchor: .bottom)
            }
            .onChange(of: displaySettings.fontScale) { _, _ in
                guard !visible.isEmpty else { return }
                withAnimation(.easeOut(duration: 0.12)) {
                    proxy.scrollTo("caption-bottom-anchor", anchor: .bottom)
                }
            }
        }
    }

    private func captionBlock(_ caption: CaptionSegment, isLatest: Bool, scale: Double) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(caption.english)
                .font(DisplayStyle.font(for: .englishCaption, scale: scale))
                .foregroundStyle(DisplayStyle.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            if !caption.chinese.isEmpty {
                Text(caption.chinese)
                    .font(DisplayStyle.font(for: .chineseCaption, scale: scale))
                    .foregroundStyle(DisplayStyle.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .opacity(isLatest ? 1.0 : DisplayStyle.olderCaptionOpacity)
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}
