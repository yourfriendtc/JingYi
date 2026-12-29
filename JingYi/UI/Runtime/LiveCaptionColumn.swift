import SwiftUI

/// 左栏：实时字幕（docs/01 §3.2）。只显示最近 3 条字幕，英文在上中文在下，旧句降低透明度；
/// 字号来自共享 `DisplayStyle` × `fontScale`；自动换行不截断、不可手动滚动、始终自动滚到底部；无任何控件。
@MainActor
struct LiveCaptionColumn: View {
    let captions: [CaptionSegment]
    let scale: Double
    var compact: Bool = false

    private var horizontalPadding: CGFloat { compact ? 20 : 44 }
    private var topPadding: CGFloat { compact ? 52 : 64 }
    private var bottomPadding: CGFloat { compact ? 16 : 56 }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 30) {
                    ForEach(Array(captions.enumerated()), id: \.element.id) { index, caption in
                        captionBlock(caption, isLatest: index == captions.count - 1)
                    }
                    Color.clear
                        .frame(height: 1)
                        .id("caption-bottom-anchor")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, horizontalPadding)
                .padding(.top, topPadding)
                .padding(.bottom, bottomPadding)
            }
            .scrollDisabled(true)
            .onChange(of: captions.last?.updatedAt) { _, _ in
                guard !captions.isEmpty else { return }
                scrollToBottom(proxy)
            }
            .onChange(of: captions.count) { _, _ in
                proxy.scrollTo("caption-bottom-anchor", anchor: .bottom)
            }
            .onChange(of: scale) { _, _ in
                guard !captions.isEmpty else { return }
                scrollToBottom(proxy)
            }
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.12)) {
            proxy.scrollTo("caption-bottom-anchor", anchor: .bottom)
        }
    }

    private func captionBlock(_ caption: CaptionSegment, isLatest: Bool) -> some View {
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
