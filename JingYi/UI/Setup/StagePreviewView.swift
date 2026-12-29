import SwiftUI
import UIKit

@MainActor
struct StagePreviewView: View {
    let displaySettings: DisplaySettingsStore

    private let sampleCaptions: [CaptionSegment] = [
        CaptionSegment(
            english: "Today we're going to talk about how sleep affects memory.",
            chinese: "今天我们来讲睡眠如何影响记忆。",
            isFinal: true
        ),
        CaptionSegment(
            english: "So why does the brain replay these patterns at night?",
            chinese: "那么，为什么大脑会在夜间重放这些模式呢？",
            isFinal: true
        )
    ]

    private let sampleAnswers: [AIAnswer] = [
        AIAnswer(
            kind: .question,
            targetEnglish: "So why does the brain replay these patterns at night?",
            targetChinese: "那么，为什么大脑会在夜间重放这些模式呢？",
            chinese: "睡眠帮助大脑巩固记忆，夜间重放白天的活动模式。",
            english: "Sleep helps the brain consolidate memory by replaying patterns formed while awake.",
            mode: .prepared,
            sourceTitles: ["睡眠与记忆"],
            status: .completed
        )
    ]

    var body: some View {
        let scale = displaySettings.fontScale
        let compact = UIDevice.current.userInterfaceIdiom == .phone
        GeometryReader { geometry in
            let axis = StageLayout.axis(
                width: Double(geometry.size.width),
                height: Double(geometry.size.height),
                isPhone: compact
            )
            Group {
                switch axis {
                case .sideBySide:
                    HStack(alignment: .top, spacing: 0) {
                        LiveCaptionColumn(captions: sampleCaptions, scale: scale, compact: compact)
                            .frame(width: CGFloat(StageLayout.captionExtent(total: Double(geometry.size.width))))
                        Rectangle()
                            .fill(DisplayStyle.ink.opacity(0.08))
                            .frame(width: 1)
                        AIAnswerColumn(answers: sampleAnswers, scale: scale, compact: compact)
                            .frame(maxWidth: .infinity)
                    }
                case .stacked:
                    VStack(alignment: .leading, spacing: 0) {
                        LiveCaptionColumn(captions: sampleCaptions, scale: scale, compact: compact)
                            .frame(height: CGFloat(StageLayout.captionExtent(total: Double(geometry.size.height))))
                        Rectangle()
                            .fill(DisplayStyle.ink.opacity(0.08))
                            .frame(height: 1)
                        AIAnswerColumn(answers: sampleAnswers, scale: scale, compact: compact)
                            .frame(maxHeight: .infinity)
                    }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        }
        .background(DisplayStyle.paper.ignoresSafeArea())
        .navigationTitle("全屏字幕预览")
    }
}
