# 运行态答案回声 / 重复问题抑制（jingyi-runtime-echo-guard）

## 1. 需求场景与处理逻辑

目标：在真实课堂/面试场景中，回答者可能复述刚刚生成的英文答案，或同一英文问题在短时间内被重复识别；这些内容不应再次触发 AI 回答、不应覆盖当前最终答案，回声句也不应作为新的提问字幕显示。全程只使用本地文本规范化与相似度启发式，不引入联网服务、声纹模型或新的依赖。

### 场景 A：答案回声被忽略
- 触发时机：`AutoSessionCoordinator.ingest(_:)` 收到任意新到的 `CaptionSnapshot`（partial / final 均检查）。
- 比较对象：当前最新最终答案的英文正文（`pipeline.currentFinalAnswer?.english`，仅 `.completed` 且有正文的当前展示答案）。
- 规范化：小写、标点转空格、压缩连续空白、去首尾空白；英文按词 token，中文/CJK 按字符 token。
- 判定：
  - 规范化文本完全相等；或
  - 字幕 token 数 ≥ 3 且规范化长度 ≥ 12，且字幕中至少 80% 的 token 出现在答案英文 token 集合中（“主要内容包含于答案”）；或
  - 与答案英文达到高相似度（见 `RuntimeTextSimilarity.isSimilarNormalized`）。
- 命中后的行为：
  - 不把该快照写入 `captions`（若同一 `id` 之前已有非 final 字幕，移除该条，避免误显）；
  - 不进入 `ParagraphAggregator`，因此不会生成任何 `AnswerJob`；
  - 不修改当前答案；不触发新的 LLM 请求。

### 场景 B：近期重复问题不重复回答
- 触发时机：`AutoSessionCoordinator` 收到 `ParagraphAggregator` 的 `.question` proposal。
- 判定：
  - 与“最近 60 秒内已完成的 question 回答”的英文目标做规范化相似度比较（相同或高相似即重复）；或
  - 与当前 pipeline 中 `.queued` / `.streaming` 的 question 任务目标高相似（避免流式期间重复入队）。
- 命中后的行为：跳过 `pipeline.enqueue(job)`，不生成新的 `AIAnswer`、不调用 LLM；当前最终答案保持不变；重复问句的字幕仍按正常字幕显示（需求只要求不重复回答，未要求隐藏重复问题字幕）。
- 记录时机：仅当 `.question` 答案真正完成（`.completed`）时记录；失败/取消不记录，因此切后台取消后回前台再次提问、或失败后重试，仍可正常回答（保留既有 R5 测试语义）。
- 60 秒窗口使用注入的 `SessionScheduling.now()`，测试中可用 `ManualSessionScheduler.advance(by:)` 推进时间验证过期后可再次回答。
- 会话 `start()` / `resetSession()` 清空最近已回答问题记录；`suspendForBackground()` 保留记录（回前台仍去重，但被取消的进行中任务不算已回答）。

### 场景 C：只有显著不同的 completed 最终答案才替换当前答案
- `AnswerPipeline` 维护 `displayedAnswerID` 作为当前展示答案：
  - `.queued` / `.streaming`：不改变 `displayedAnswerID`；
  - `.failed`：仅当当前没有已展示的 `.completed` 最终答案时，才作为兜底错误行展示；已有 completed 时不得替换；
  - `.cancelled`：不得替换；
  - `.completed`：若当前已有 completed 答案，比较新答案与当前答案（优先比较英文，英文缺失时比较中文）；只有“显著不同”才把 `displayedAnswerID` 更新为新答案；否则保留旧答案（新答案仍保存在 `answers` 历史中但不展示）。
- “显著不同”判定：
  - 两边都有规范化英文时比较英文；否则两边都有规范化中文时比较中文；一边为空另一边非空视为不同；
  - 规范化相等、高相似（token overlap ≥ 0.8 或 Jaccard ≥ 0.75）、或一方主要内容包含于另一方，均视为“不显著不同”；
  - 其余情况视为显著不同。
- `visibleAnswers` 优先返回 `displayedAnswerID` 对应且 `AnswerPresentation.isVisible` 的答案；保持 `visibleAnswerLimit = 1`、只展示最新一条 completed（或兜底 failed）的既有 UI 约定。

### 场景 D：既有最终答案展示 / 字号 / 布局 / 退出能力保持
- 不修改 `AnswerPresentation` 的可见性规则（completed 有正文 / failed 有错误行；queued/streaming/cancelled 隐藏）。
- 不修改 `DisplayStyle` 字号（英文字幕 30 / 中文字幕 28；English answer 25 / 中文回答 23；标签最低 15；统一乘 `display.fontScale`）。
- 不修改 45% / 55% 横竖屏布局、退出字幕确认遮罩、退出并进入设置后的重建、退出程序按钮。
- 完成后需由用户在 Codemagic 运行 `iOS Simulator Build and Test` 与 `iOS Unsigned IPA`。

## 2. 架构与技术方案

```
Xunfei / Mock 引擎
  └─ CaptionSnapshot → AutoSessionCoordinator.ingest
        ├─ RuntimeTextSimilarity.isEcho(captionEnglish, currentFinalAnswer.english)
        │     └─ 命中：移除同 id 非 final 字幕并 return（不入 captions / aggregator）
        └─ captions upsert → ParagraphAggregator
              └─ AnswerProposal(.question)
                    └─ isDuplicateQuestion(targetEnglish)
                          ├─ 命中：return（不入 pipeline、不调 LLM）
                          └─ 未命中：pipeline.enqueue(job)
                                └─ applyFinal(completed)
                                      ├─ 与 currentFinalAnswer 比较是否显著不同
                                      │     ├─ 是：displayedAnswerID = 新答案 id
                                      │     └─ 否：保留旧 displayedAnswerID
                                      └─ onAnswerCompleted → coordinator 记录已答 question + 时间
```

- 新增纯 Swift 工具文件 `JingYi/Session/RuntimeTextGuard.swift`：
  - `RuntimeTextNormalizer.normalize(_:)`：`lowercased()`，仅保留 `isLetter || isNumber`，其余转空格，压缩空白。
  - `RuntimeTextNormalizer.tokens(_:)`：英文按空白分词，CJK 字符拆成单字符 token。
  - `RuntimeTextSimilarity`：
    - `isSimilarNormalized(_:_:)`：完全相等或 token overlap ≥ 0.8 / Jaccard ≥ 0.75（至少 2 个 token）。
    - `isEcho(captionEnglish:answerEnglish:)`：答案回声判定（含最短长度/ token 数保护）。
    - `isSignificantlyDifferent(currentEnglish:currentChinese:newEnglish:newChinese:)`：回答替换判定。
- `AutoSessionCoordinator`：
  - 持有 `scheduler: SessionScheduling`（复用既有注入点）和 `recentAnsweredQuestions: [(normalized: String, at: Date)]`；
  - `handle(_ proposal:)` 中 question 去重；
  - `ingest(_:)` 顶部回声过滤；
  - `pipeline.onAnswerCompleted` 记录 completed question 的规范化目标与 `scheduler.now()`；
  - 60 秒窗口常量 `questionDedupWindow = 60`。
- `AnswerPipeline`：
  - 新增 `private(set) var displayedAnswerID: UUID?`（或内部私有 + 计算属性 `currentFinalAnswer` 暴露给 coordinator）；
  - `visibleAnswers` 优先返回 `displayedAnswerID` 对应可见答案，保留既有 fallback 表达式；
  - `applyFinal` 增加替换判定与 `onAnswerCompleted` 回调；
  - `markFailed` 仅在无 completed 展示答案时兜底展示；
  - `reset()` 清空 `displayedAnswerID`。
- 无新增网络/第三方/系统权限；只使用 Foundation。

## 3. 受影响文件

| 文件（绝对路径） | 修改类型 | 受影响函数/内容 |
| --- | --- | --- |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\Session\RuntimeTextGuard.swift` | 新增 | `RuntimeTextNormalizer.normalize/tokens`、`RuntimeTextSimilarity.isSimilar/isEcho/isSignificantlyDifferent` |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\Session\AutoSessionCoordinator.swift` | 修改 | `init` 保存 scheduler、`start`/`resetSession` 清空记录、`ingest` 回声过滤、`handle(_ proposal:)` 问题去重、`recordAnsweredQuestion`、`isDuplicateQuestion`、`isAnswerEcho` |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\AI\AnswerPipeline.swift` | 修改 | `displayedAnswerID`、`currentFinalAnswer`、`visibleAnswers`、`applyFinal` 替换判定、`markFailed` 兜底规则、`reset`、`onAnswerCompleted` |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\RuntimeTextGuardTests.swift` | 新增 | 规范化/相似度/回声/显著不同纯函数测试 |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\AutoSessionCoordinatorTests.swift` | 修改 | 答案回声被忽略、重复问题不重复回答（含 60 秒窗口）、真正新问题正常回答、旧答案不被覆盖（协调器层） |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\AnswerPipelineTests.swift` | 修改 | 相似 completed 不替换、failed/streaming/cancelled 不替换旧最终答案、显著不同 completed 才替换 |
| `C:\Users\15986\ComateProjects\面试软件\README.md` | 修改 | 记录运行态回声/重复问题抑制规则与测试结果（实现完成后更新） |
| `.comate/specs/jingyi-m3-offline-pipeline/verify_static.py` | 修改 | 若实现调整 `AnswerPipeline`/`AutoSessionCoordinator` 结构，更新对应静态 token 断言，保持既有语义检查 |
| `.comate/specs/jingyi-m5-setup-lifecycle/verify_static.py` | 修改 | 如涉及 coordinator 构造/生命周期 token，同步更新静态断言 |
| `.comate/specs/jingyi-display-font-scale/verify_static.py` | 核对 | 保持字号/布局/舞台断言通过，不改变 UI 文件 |

## 4. 实现细节

### 4.1 `RuntimeTextGuard.swift`

```swift
import Foundation

enum RuntimeTextNormalizer {
    /// 小写、去标点、压空白。CJK 字符保留为字母。
    static func normalize(_ text: String) -> String {
        var result = ""
        var pendingSpace = false
        for character in text.lowercased() {
            if character.isLetter || character.isNumber {
                if pendingSpace && !result.isEmpty { result.append(" ") }
                result.append(character)
                pendingSpace = false
            } else {
                pendingSpace = true
            }
        }
        return result
    }

    /// 英文按空白分词；含 CJK 的 token 按字符拆分，便于中文相似度比较。
    static func tokens(_ normalized: String) -> [String] {
        var result: [String] = []
        for word in normalized.split(separator: " ") {
            var latin = ""
            for character in word {
                if isCJK(character) {
                    if !latin.isEmpty { result.append(latin); latin = "" }
                    result.append(String(character))
                } else {
                    latin.append(character)
                }
            }
            if !latin.isEmpty { result.append(latin) }
        }
        return result
    }

    private static func isCJK(_ character: Character) -> Bool {
        character.unicodeScalars.contains { scalar in
            (0x3400...0x4DBF).contains(scalar.value) ||
            (0x4E00...0x9FFF).contains(scalar.value) ||
            (0xF900...0xFAFF).contains(scalar.value)
        }
    }
}

enum RuntimeTextSimilarity {
    static let minimumEchoTokenCount = 3
    static let minimumEchoNormalizedLength = 12
    static let echoContainmentRatio = 0.8
    static let overlapThreshold = 0.8
    static let jaccardThreshold = 0.75

    static func isSimilar(_ lhs: String, _ rhs: String) -> Bool {
        isSimilarNormalized(RuntimeTextNormalizer.normalize(lhs), RuntimeTextNormalizer.normalize(rhs))
    }

    static func isSimilarNormalized(_ lhs: String, _ rhs: String) -> Bool {
        guard !lhs.isEmpty, !rhs.isEmpty else { return false }
        if lhs == rhs { return true }
        let leftTokens = RuntimeTextNormalizer.tokens(lhs)
        let rightTokens = RuntimeTextNormalizer.tokens(rhs)
        guard !leftTokens.isEmpty, !rightTokens.isEmpty else { return false }
        let leftSet = Set(leftTokens)
        let rightSet = Set(rightTokens)
        let intersection = leftSet.intersection(rightSet).count
        let minCount = min(leftSet.count, rightSet.count)
        guard minCount >= 2 else { return false }
        let overlap = Double(intersection) / Double(minCount)
        let unionCount = leftSet.union(rightSet).count
        let jaccard = unionCount > 0 ? Double(intersection) / Double(unionCount) : 0
        return overlap >= overlapThreshold || jaccard >= jaccardThreshold
    }

    static func isEcho(captionEnglish: String, answerEnglish: String) -> Bool {
        let caption = RuntimeTextNormalizer.normalize(captionEnglish)
        let answer = RuntimeTextNormalizer.normalize(answerEnglish)
        guard !caption.isEmpty, !answer.isEmpty else { return false }
        if caption == answer { return true }
        let captionTokens = RuntimeTextNormalizer.tokens(caption)
        guard captionTokens.count >= minimumEchoTokenCount,
              caption.count >= minimumEchoNormalizedLength else {
            return false
        }
        let answerTokens = Set(RuntimeTextNormalizer.tokens(answer))
        guard !answerTokens.isEmpty else { return false }
        let contained = captionTokens.filter { answerTokens.contains($0) }.count
        let ratio = Double(contained) / Double(captionTokens.count)
        if ratio >= echoContainmentRatio { return true }
        return isSimilarNormalized(caption, answer)
    }

    static func isSignificantlyDifferent(
        currentEnglish: String,
        currentChinese: String,
        newEnglish: String,
        newChinese: String
    ) -> Bool {
        let currentEn = RuntimeTextNormalizer.normalize(currentEnglish)
        let newEn = RuntimeTextNormalizer.normalize(newEnglish)
        if !currentEn.isEmpty && !newEn.isEmpty {
            return !isEquivalent(currentEn, newEn)
        }
        let currentZh = RuntimeTextNormalizer.normalize(currentChinese)
        let newZh = RuntimeTextNormalizer.normalize(newChinese)
        if !currentZh.isEmpty && !newZh.isEmpty {
            return !isEquivalent(currentZh, newZh)
        }
        return true
    }

    private static func isEquivalent(_ lhs: String, _ rhs: String) -> Bool {
        if lhs == rhs { return true }
        if isSimilarNormalized(lhs, rhs) { return true }
        return isMainContentContained(lhs, in: rhs) || isMainContentContained(rhs, in: lhs)
    }

    private static func isMainContentContained(_ lhs: String, in rhs: String) -> Bool {
        let leftTokens = RuntimeTextNormalizer.tokens(lhs)
        guard leftTokens.count >= 2 else { return false }
        let rightTokens = Set(RuntimeTextNormalizer.tokens(rhs))
        guard !rightTokens.isEmpty else { return false }
        let contained = leftTokens.filter { rightTokens.contains($0) }.count
        return Double(contained) / Double(leftTokens.count) >= echoContainmentRatio
    }
}
```

### 4.2 `AutoSessionCoordinator` 增量

```swift
static let questionDedupWindow: TimeInterval = 60

@ObservationIgnored private let scheduler: SessionScheduling
@ObservationIgnored private var recentAnsweredQuestions: [(normalized: String, at: Date)] = []

// init 内：
let resolvedScheduler = scheduler ?? TaskSessionScheduler()
self.scheduler = resolvedScheduler
...
self.aggregator = ParagraphAggregator(policy: policy, scheduler: resolvedScheduler)
...
self.pipeline.onAnswerCompleted = { [weak self] answer in
    self?.recordAnsweredQuestion(answer)
}
```

`ingest` 顶部（保持同步、无 await）：

```swift
private func ingest(_ snapshot: CaptionSnapshot) {
    if isAnswerEcho(snapshot.english) {
        if let index = captions.firstIndex(where: { $0.id == snapshot.id }),
           !captions[index].isFinal {
            captions.remove(at: index)
        }
        return
    }
    // ... 既有 upsert / aggregator 逻辑不变
}
```

`handle(_ proposal:)` 中：

```swift
private func handle(_ proposal: AnswerProposal) {
    if proposal.kind == .question, isDuplicateQuestion(proposal.targetEnglish) {
        return
    }
    // ... 既有构建 AnswerJob + pipeline.enqueue(job) 不变
}
```

判定与记录：

```swift
private func isAnswerEcho(_ english: String) -> Bool {
    guard let current = pipeline.currentFinalAnswer, !current.english.isEmpty else { return false }
    return RuntimeTextSimilarity.isEcho(captionEnglish: english, answerEnglish: current.english)
}

private func isDuplicateQuestion(_ english: String) -> Bool {
    let normalized = RuntimeTextNormalizer.normalize(english)
    guard !normalized.isEmpty else { return false }
    let now = scheduler.now()
    pruneRecentQuestions(now: now)
    if recentAnsweredQuestions.contains(where: {
        RuntimeTextSimilarity.isSimilarNormalized(normalized, $0.normalized)
    }) {
        return true
    }
    return pipeline.answers.contains { answer in
        guard answer.kind == .question,
              answer.status == .queued || answer.status == .streaming else {
            return false
        }
        return RuntimeTextSimilarity.isSimilar(answer.targetEnglish, english)
    }
}

private func recordAnsweredQuestion(_ answer: AIAnswer) {
    guard answer.kind == .question, answer.status == .completed else { return }
    let normalized = RuntimeTextNormalizer.normalize(answer.targetEnglish)
    guard !normalized.isEmpty else { return }
    let now = scheduler.now()
    pruneRecentQuestions(now: now)
    if !recentAnsweredQuestions.contains(where: { $0.normalized == normalized }) {
        recentAnsweredQuestions.append((normalized: normalized, at: now))
    }
}

private func pruneRecentQuestions(now: Date) {
    recentAnsweredQuestions.removeAll { now.timeIntervalSince($0.at) > Self.questionDedupWindow }
}
```

`start()` / `resetSession()` 增加 `recentAnsweredQuestions.removeAll()`。

### 4.3 `AnswerPipeline` 增量

```swift
@ObservationIgnored var onAnswerCompleted: (@MainActor (AIAnswer) -> Void)?
@ObservationIgnored private var displayedAnswerID: UUID?

/// 当前展示的最终答案（仅 completed 且有正文），供回声比较使用。
var currentFinalAnswer: AIAnswer? {
    guard let id = displayedAnswerID,
          let answer = answers.first(where: { $0.id == id }),
          answer.status == .completed,
          AnswerPresentation.hasBody(answer) else {
        return nil
    }
    return answer
}

var visibleAnswers: [AIAnswer] {
    if let id = displayedAnswerID,
       let answer = answers.first(where: { $0.id == id }),
       AnswerPresentation.isVisible(answer) {
        return [answer]
    }
    return Array(answers.filter(AnswerPresentation.isVisible).suffix(Self.visibleAnswerLimit))
}
```

`applyFinal`：

```swift
private func applyFinal(_ parsed: ParsedAnswer, to id: UUID) {
    guard let index = answerIndex(for: id) else { return }
    answers[index].chinese = parsed.chinese
    answers[index].english = parsed.english
    answers[index].mode = parsed.mode
    answers[index].sourceTitles = parsed.sourceTitles
    answers[index].status = .completed
    answers[index].errorMessage = nil
    answers[index].completedAt = Date()

    let newAnswer = answers[index]
    let shouldReplace: Bool
    if let current = currentFinalAnswer {
        shouldReplace = RuntimeTextSimilarity.isSignificantlyDifferent(
            currentEnglish: current.english,
            currentChinese: current.chinese,
            newEnglish: newAnswer.english,
            newChinese: newAnswer.chinese
        )
    } else {
        shouldReplace = true
    }
    if shouldReplace {
        displayedAnswerID = id
    }
    onAnswerCompleted?(newAnswer)
}
```

`markFailed` 末尾：

```swift
if displayedAnswerID == nil {
    displayedAnswerID = id
} else if let displayedID = displayedAnswerID,
          let displayedIndex = answerIndex(for: displayedID),
          answers[displayedIndex].status != .completed {
    displayedAnswerID = id
}
```

`reset()` 增加 `displayedAnswerID = nil`；`markCancelled` 不改 `displayedAnswerID`；`enqueue` 不改 `displayedAnswerID`。

### 4.4 新增/更新单元测试

`RuntimeTextGuardTests`：
- `testNormalizationLowercasesStripsPunctuationAndCollapsesWhitespace`
- `testEchoDetectsEqualAndContainedAnswerText`
- `testEchoIgnoresShortOrUnrelatedText`
- `testSimilarityDetectsDuplicateQuestionsButNotDifferentOnes`
- `testSignificantlyDifferentAnswers`

`AutoSessionCoordinatorTests`（新增）：
- `testAnswerEchoIsIgnoredAndDoesNotReplaceAnswerOrShowCaption`：先完成一条回答，再发送高度相似/包含于答案英文的 final 字幕；断言 `captions.count` 不变、`answers.count` 不变、`client.requestCount` 不变、`visibleAnswers` 仍是旧答案。
- `testDuplicateQuestionWithinWindowDoesNotRegenerateAnswer`：同一问句换新 id 再次 final；断言不新增 `answers`、不增加请求、当前答案保留；再用 `scheduler.advance(by: 61)` 后重复问句可正常生成新回答（第二个 FakeLLM 脚本）。
- `testNewQuestionStillGeneratesNewAnswer`：不同问句正常入队并完成，`visibleAnswers` 更新为新答案。
- `testFailedOrCancelledAnswerDoesNotReplaceCurrentFinalAnswer`：先完成答案，再让下一问失败 / 切后台取消 streaming；断言 `visibleAnswers` 仍是旧答案。

`AnswerPipelineTests`（新增/调整）：
- `testSimilarCompletedAnswerDoesNotReplaceCurrentFinalAnswer`：两个 job 返回相同/高度相似英文答案，第二个 completed 后 `visibleAnswers` 仍是第一个 id；`answers.count == 2`。
- `testFailedAnswerDoesNotReplaceCompletedFinalAnswer`：先 completed，再 failed；`visibleAnswers` 仍为 completed id。
- 既有 `testCancelAllForSuspendHidesIncompleteAnswersAndKeepsPreviouslyCompletedFinal` 继续验证 streaming/cancelled 不替换。
- `testVisibleAnswersKeepsOnlyLatestCompletedAnswer` / `testStreamingAnswerHiddenUntilCompletedThenReplacesPreviousFinal` 中答案显著不同，仍应通过。

## 5. 边界条件与异常处理

- 空文本 / 纯标点 / 纯空白：规范化后为空，不判回声、不判重复、不判相同。
- 极短回声（如 "Yes"、"OK"）：低于 `minimumEchoTokenCount` 或长度阈值时不按包含关系判定，避免误杀正常短字幕；仅规范化完全相等时才判回声（若答案正文本身也恰好只有该短词）。
- 当前没有 completed 最终答案：不做回声过滤；不影响正常首条字幕与回答。
- 当前答案仅 `.failed` 或 `.cancelled`：`currentFinalAnswer` 为 nil，不做回声过滤；新 completed 可正常替换。
- 回声快照对应的 partial 已进入 `captions`：收到回声时移除该非 final 字幕；final 回声直接跳过。
- 回声命中时不进入 aggregator，不会触发 pending statement 的 flush 或新建 question job。
- 重复问题在 streaming 期间再次出现：通过 active question 检查跳过；流式被取消后（状态 `.cancelled`）不再视为 active，允许再次提问。
- 60 秒窗口边界：`now.timeIntervalSince(at) > 60` 才过期；恰好 60 秒内仍视为近期。
- 答案比较：英文缺失时才回退中文；一边有正文另一边无正文视为显著不同。
- 不改变 `AnswerPresentation` 可见性、UI 布局/字号、退出/重建/退出程序流程；不新增网络请求、权限或第三方依赖。
- 不引入任何真实密钥、录音、sid 到代码/测试/日志。

## 6. 数据流路径

1. 引擎 `CaptionSnapshot` → `AutoSessionCoordinator.handle(.caption)` → `ingest`。
2. `ingest` → `isAnswerEcho` → `RuntimeTextSimilarity.isEcho`（与 `pipeline.currentFinalAnswer.english` 比较）。
3. 非回声 → `captions` upsert → final 进入 `ParagraphAggregator.ingest`。
4. `ParagraphAggregator` → `AnswerProposal` → coordinator `handle(_ proposal:)`。
5. question proposal → `isDuplicateQuestion`（近期 completed question + active question）→ 重复则丢弃；否则 `pipeline.enqueue`。
6. `AnswerPipeline` worker → LLM stream → `applyFinal` → 与当前最终答案比较 → 更新 `displayedAnswerID`（仅显著不同）→ `onAnswerCompleted` → coordinator 记录已回答问题。
7. `visibleAnswers` → `AIAnswerColumn` 只显示当前一条 completed（无 completed 时兜底 failed 错误行）。

## 7. 预期结果

- 回答者复述当前英文答案：不生成新 `AnswerJob`、不调用 LLM、不替换当前答案、该句不显示为新的提问字幕。
- 60 秒内相同/高相似英文问句：不重复生成回答，当前最终答案保留；超过窗口后可再次回答。
- 真正新问题：正常生成并完成后替换当前答案。
- streaming / failed / cancelled 不替换当前 completed 最终答案；只有显著不同的 completed 最终答案才替换。
- 既有最终答案展示规则、字号 30/28 与 25/23、45/55 布局、退出设置后重建、退出程序按钮全部保持；静态校验脚本全部通过；由用户在 Codemagic 运行 `iOS Simulator Build and Test` 与 `iOS Unsigned IPA` 验证编译、测试与 IPA 产物。
