import SwiftUI

/// 临时字幕舞台（M2 离线阶段）：只显示最近 3 条实时字幕与必要纯文本状态，无任何按钮/输入/导航。
@MainActor
struct SubtitleStageView: View {
    let model: SubtitleStageModel

    private let paper = Color(red: 0xF6 / 255.0, green: 0xF2 / 255.0, blue: 0xE9 / 255.0)
    private let ink = Color(red: 0x15 / 255.0, green: 0x23 / 255.0, blue: 0x1D / 255.0)

    var body: some View {
        ZStack(alignment: .topLeading) {
            paper.ignoresSafeArea()
            captionColumn
            if model.isDemo {
                Text("演示模式")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(ink.opacity(0.72))
                    .padding(.leading, 44)
                    .padding(.top, 22)
                    .accessibilityLabel("演示模式")
            }
        }
        .overlay(alignment: .bottomLeading) {
            if let notice = model.runtimeNotice {
                Text(notice)
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(ink.opacity(0.55))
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

    private var captionColumn: some View {
        let visible = model.visibleCaptions
        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 30) {
                    ForEach(Array(visible.enumerated()), id: \.element.id) { index, caption in
                        captionBlock(caption, isLatest: index == visible.count - 1)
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
        }
    }

    private func captionBlock(_ caption: CaptionSegment, isLatest: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(caption.english)
                .font(.system(size: 30, weight: .medium, design: .serif))
                .foregroundStyle(ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !caption.chinese.isEmpty {
                Text(caption.chinese)
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .opacity(isLatest ? 1.0 : 0.6)
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}
