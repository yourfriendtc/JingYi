import SwiftUI

/// 右栏：AI 最终回答（2026-12-28 真机确认最终规则）。
/// 只展示最新一条 `.completed` 的最终回答（或 `.failed` 的简短错误行）；
/// 不展示 queued / streaming / cancelled / 重试过程 / 正在生成占位，不做动画；
/// 新回答生成期间继续显示上一条最终答案，完成后一次性替换；顶部固定、不自动滚动，过长允许手动滑动。
/// 字号统一来自 `DisplayStyle` × `fontScale`；自动换行不截断；无任何控件。
@MainActor
struct AIAnswerColumn: View {
    let answers: [AIAnswer]
    let scale: Double
    var compact: Bool = false

    private var horizontalPadding: CGFloat { compact ? 18 : 36 }
    private var topPadding: CGFloat { compact ? 52 : 64 }
    private var bottomPadding: CGFloat { compact ? 24 : 56 }

    private var latestAnswer: AIAnswer? {
        answers.last(where: AnswerPresentation.isVisible)
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 0) {
                if let answer = latestAnswer {
                    answerCard(answer)
                        .id(answer.id)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, horizontalPadding)
            .padding(.top, topPadding)
            .padding(.bottom, bottomPadding)
        }
        .id(latestAnswer?.id)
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
            VStack(alignment: .leading, spacing: 10) {
                if let label = AnswerPresentation.sourceLabel(mode: answer.mode, sourceTitles: answer.sourceTitles) {
                    Text(label)
                        .font(DisplayStyle.font(for: .label, scale: scale))
                        .foregroundStyle(DisplayStyle.ink.opacity(0.72))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                if !answer.chinese.isEmpty {
                    Text(AnswerPresentation.firstPersonChinese(answer.chinese))
                        .font(DisplayStyle.font(for: .chineseAnswer, scale: scale))
                        .foregroundStyle(DisplayStyle.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !answer.english.isEmpty {
                    Text(AnswerPresentation.firstPersonEnglish(answer.english))
                        .font(DisplayStyle.font(for: .englishAnswer, scale: scale))
                        .foregroundStyle(DisplayStyle.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
