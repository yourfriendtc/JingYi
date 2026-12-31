import SwiftUI

/// 右栏：AI 最终回答（2026-12-28 真机确认最终规则 + 直接口语/朗读进度滚屏）。
/// 只展示最新一条 `.completed` 的最终回答（或 `.failed` 的简短错误行）；
/// 不展示 queued / streaming / cancelled / 重试过程 / 正在生成占位，不做流式动画；
/// 新回答生成期间继续显示上一条最终答案，完成后一次性替换；新答案出现时回到顶部。
/// 正文按句子片段布局；仅当当前最终答案在答案区溢出且英文回声匹配命中时，
/// 随朗读进度平滑滚动让当前句保持可见；内容放得下绝不滚动，用户手动滚动后不被无故拉回。
/// 字号统一来自 `DisplayStyle` × `fontScale`；自动换行不截断；无任何控件。
@MainActor
struct AIAnswerColumn: View {
    let answers: [AIAnswer]
    let scale: Double
    var compact: Bool = false
    var readProgress: AnswerReadProgress? = nil

    @State private var contentHeight: CGFloat = 0
    @State private var lastAnswerID: UUID?
    @State private var lastScrolledSegment: Int?
    @State private var userScrolled = false

    private var horizontalPadding: CGFloat { compact ? 18 : 36 }
    private var topPadding: CGFloat { compact ? 52 : 64 }
    private var bottomPadding: CGFloat { compact ? 24 : 56 }
    private var topAnchorID: String { "answer-top-anchor" }

    private var latestAnswer: AIAnswer? {
        answers.last(where: AnswerPresentation.isVisible)
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 10) {
                        Color.clear
                            .frame(height: 1)
                            .id(topAnchorID)
                        if let answer = latestAnswer {
                            answerCard(answer)
                                .id(answer.id)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, horizontalPadding)
                    .padding(.top, topPadding)
                    .padding(.bottom, bottomPadding)
                    .background(
                        GeometryReader { inner in
                            Color.clear.preference(
                                key: AnswerContentHeightPreferenceKey.self,
                                value: inner.size.height
                            )
                        }
                    )
                }
                .onPreferenceChange(AnswerContentHeightPreferenceKey.self) { height in
                    contentHeight = height
                }
                .onAppear {
                    lastAnswerID = latestAnswer?.id
                    lastScrolledSegment = nil
                    userScrolled = false
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 8)
                        .onChanged { value in
                            guard AnswerManualScrollDetector.isManualScroll(
                                horizontalTranslation: Double(value.translation.width),
                                verticalTranslation: Double(value.translation.height)
                            ) else { return }
                            if !userScrolled {
                                userScrolled = true
                            }
                        }
                )
                .onChange(of: latestAnswer?.id) { _, newID in
                    userScrolled = false
                    lastScrolledSegment = nil
                    lastAnswerID = newID
                    proxy.scrollTo(topAnchorID, anchor: .top)
                }
                .onChange(of: readProgress?.echo.progress) { _, _ in
                    performAutoScroll(proxy: proxy, viewportHeight: geometry.size.height)
                }
                .onChange(of: contentHeight) { _, _ in
                    performAutoScroll(proxy: proxy, viewportHeight: geometry.size.height)
                }
            }
        }
    }

    private func performAutoScroll(proxy: ScrollViewProxy, viewportHeight: CGFloat) {
        guard let answer = latestAnswer else { return }
        let echo: AnswerEchoProgress?
        if let readProgress, readProgress.answerID == answer.id {
            echo = readProgress.echo
        } else {
            echo = nil
        }
        let englishSegments = AnswerSegmenter.sentences(AnswerPresentation.usableBody(answer.english))
        let action = AnswerAutoScrollPlan.action(
            currentAnswerID: answer.id,
            previousAnswerID: lastAnswerID,
            contentHeight: Double(contentHeight),
            viewportHeight: Double(viewportHeight),
            progress: echo,
            progressAnswerID: readProgress?.answerID,
            segments: englishSegments,
            userScrolled: userScrolled
        )
        switch action {
        case .none:
            break
        case .scrollToTop:
            proxy.scrollTo(topAnchorID, anchor: .top)
        case .scrollToSegment(let index):
            guard lastScrolledSegment != index else { return }
            lastScrolledSegment = index
            withAnimation(.easeInOut(duration: 0.35)) {
                proxy.scrollTo("answer-en-\(index)", anchor: .center)
            }
        }
    }

    @ViewBuilder
    private func answerCard(_ answer: AIAnswer) -> some View {
        if let error = AnswerPresentation.errorText(for: answer) {
            // failed 只显示简短错误行，不显示半截正文或来源标签。
            Text(error)
                .font(DisplayStyle.font(for: .status, scale: scale))
                .foregroundStyle(DisplayStyle.ink.opacity(0.55))
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            cardContent(answer)
        }
    }

    private func cardContent(_ answer: AIAnswer) -> some View {
        let chinese = AnswerPresentation.usableBody(answer.chinese)
        let english = AnswerPresentation.usableBody(answer.english)
        return VStack(alignment: .leading, spacing: 10) {
            if let label = AnswerPresentation.sourceLabel(mode: answer.mode, sourceTitles: answer.sourceTitles) {
                Text(label)
                    .font(DisplayStyle.font(for: .label, scale: scale))
                    .foregroundStyle(DisplayStyle.ink.opacity(0.72))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !chinese.isEmpty {
                segmentedText(
                    chinese,
                    font: DisplayStyle.font(for: .chineseAnswer, scale: scale),
                    idPrefix: "answer-zh"
                )
            }
            if !english.isEmpty {
                segmentedText(
                    english,
                    font: DisplayStyle.font(for: .englishAnswer, scale: scale),
                    idPrefix: "answer-en"
                )
            }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func segmentedText(_ text: String, font: Font, idPrefix: String) -> some View {
        let segments = AnswerSegmenter.sentences(text)
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                Text(segment)
                    .font(font)
                    .foregroundStyle(DisplayStyle.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .id("\(idPrefix)-\(index)")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct AnswerContentHeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
