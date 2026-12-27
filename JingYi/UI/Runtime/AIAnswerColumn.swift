import SwiftUI

/// 右栏：AI 回答（docs/01 §3.3）。只显示最近 3 条可见回答；
/// 来源标签（`备课资料` / `备课资料 + AI 补充` / `AI 综合回答`）、`（已暂停）` 小字、中文回答、English answer、错误行；
/// 字号统一来自 `DisplayStyle` × `fontScale`；自动换行不截断、不可手动滚动、始终自动滚到底部；无任何控件。
@MainActor
struct AIAnswerColumn: View {
    let answers: [AIAnswer]
    let scale: Double

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 28) {
                    ForEach(Array(answers.enumerated()), id: \.element.id) { _, answer in
                        answerCard(answer)
                    }
                    Color.clear
                        .frame(height: 1)
                        .id("answer-bottom-anchor")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 36)
                .padding(.top, 64)
                .padding(.bottom, 56)
            }
            .scrollDisabled(true)
            .onChange(of: answers) { _, _ in
                guard !answers.isEmpty else { return }
                scrollToBottom(proxy)
            }
            .onChange(of: scale) { _, _ in
                guard !answers.isEmpty else { return }
                scrollToBottom(proxy)
            }
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.12)) {
            proxy.scrollTo("answer-bottom-anchor", anchor: .bottom)
        }
    }

    private func answerCard(_ answer: AIAnswer) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let label = AnswerPresentation.sourceLabel(mode: answer.mode, sourceTitles: answer.sourceTitles) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(label)
                        .font(DisplayStyle.font(for: .label, scale: scale))
                        .foregroundStyle(DisplayStyle.ink.opacity(0.72))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if let paused = AnswerPresentation.pausedSuffix(for: answer) {
                        Text(paused)
                            .font(DisplayStyle.font(for: .status, scale: scale))
                            .foregroundStyle(DisplayStyle.ink.opacity(0.55))
                    }
                }
            } else if let paused = AnswerPresentation.pausedSuffix(for: answer) {
                Text(paused)
                    .font(DisplayStyle.font(for: .status, scale: scale))
                    .foregroundStyle(DisplayStyle.ink.opacity(0.55))
            }
            if !answer.chinese.isEmpty {
                Text(answer.chinese)
                    .font(DisplayStyle.font(for: .chineseAnswer, scale: scale))
                    .foregroundStyle(DisplayStyle.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !answer.english.isEmpty {
                Text(answer.english)
                    .font(DisplayStyle.font(for: .englishAnswer, scale: scale))
                    .foregroundStyle(DisplayStyle.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let error = AnswerPresentation.errorText(for: answer) {
                Text(error)
                    .font(DisplayStyle.font(for: .status, scale: scale))
                    .foregroundStyle(DisplayStyle.ink.opacity(0.55))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}
