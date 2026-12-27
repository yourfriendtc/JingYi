import Foundation

/// `ParagraphAggregator` 生成、交给 `AnswerJobQueue` 的回答任务描述。
struct AnswerProposal: Sendable, Equatable {
    let kind: AnswerKind
    let targetEnglish: String
    let targetChinese: String
    let anchorCaptionIDs: [UUID]
    let contextCaptionIDs: [UUID]

    init(
        kind: AnswerKind,
        targetEnglish: String,
        targetChinese: String,
        anchorCaptionIDs: [UUID],
        contextCaptionIDs: [UUID]
    ) {
        self.kind = kind
        self.targetEnglish = targetEnglish
        self.targetChinese = targetChinese
        self.anchorCaptionIDs = anchorCaptionIDs
        self.contextCaptionIDs = contextCaptionIDs
    }
}
