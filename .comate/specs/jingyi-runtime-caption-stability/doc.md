# 静译 · 运行态问句合并 / 朗读回声状态 / 长答案顶部滚屏修复（iPad + iPhone 共用）

## 1. 背景与目标

真机反馈三个运行态问题，三者都在共享逻辑（`AutoSessionCoordinator` / `RuntimeTextGuard` / `AIAnswerColumn`）中修复，iPad 与 iPhone 同时生效：

1. **提问字幕被拆成多个短句/词组，屏幕重复显示**：讯飞按停顿把长问句拆成多个 final `CaptionSegment`，当前每个 final 命中 `QuestionDetector` 就立即显示并触发回答，导致同一问句出现多张碎片字幕卡、多次入队。
2. **回答者朗读时仍跳到提问区显示**：当前 `echoProgress` 需要 ≥3 tokens、≥12 字符、≥80% 包含率；朗读开头的短片段（如 “I have…”）、ASR 错词会被漏掉；已标 final 的回声字幕也不会从 `captions` 移除；刚进入 aggregator / AnswerJob 的回声片段可能产生新任务。
3. **长答案开头中文被遮挡，且朗读时没有滚屏**：`AIAnswerColumn` 把 `topAnchorID` 的 `Color.clear` 放在答案内容之后，`onChange` 新答案时 `scrollTo(topAnchorID, .top)` 实际滚到底部；`userScrolled` 手势阈值过小可能被系统微小触摸/滚动误判而禁用自动跟随。

必须保持的既有行为：

- 只显示 `.completed` 最终答案（或 `.failed` 简短错误行），不显示 queued / streaming / cancelled 半成品；
- 陈述 2.2 秒聚合（`statementFlushDelay`）、25s / 900 字符强制成段、面试模式陈述禁用；
- 问答检索仍同时使用英文 + 中文目标文本（`targetEnglish` / `targetChinese`）；
- 近期重复问题 60 秒保护、面试模式新问句抢占、切后台取消并保留已显示正文、回前台不重放；
- 只麦克风采集、全程不出声、无第三方依赖、仅 Apple 框架、iOS 17+、同一 App target / unsigned IPA；
- 不把真实密钥 / 录音 / sid 写入代码、测试、日志或仓库。

本轮不开始 M6；真实构建/测试以用户回传的 Codemagic 日志为唯一验证依据。

---

## 2. 需求场景与处理逻辑

### 2.1 问句合并缓冲（问题 1）

#### 2.1.1 纯逻辑策略：`QuestionFragmentMergePolicy`

新增 `JingYi/Session/QuestionMergePolicy.swift`（仅 `import Foundation`）：

```swift
enum QuestionFragmentRelation: Equatable, Sendable {
    case append      // 新片段追加到当前问句
    case duplicate   // 新快照是当前问句的相同/子集重复快照，不追加
    case revision    // 新快照包含当前问句全部文本（更长/更完整），原地替换为 revision
}

enum QuestionFragmentMergePolicy {
    /// 最后一个问句片段后约 0.8 秒静默完成。
    static let completionDelay: TimeInterval = 0.8

    static func endsWithQuestionMark(english: String, chinese: String) -> Bool
    static func relation(
        existingEnglish: String,
        existingChinese: String,
        newEnglish: String,
        newChinese: String
    ) -> QuestionFragmentRelation
    static func merge(
        existingEnglish: String,
        existingChinese: String,
        newEnglish: String,
        newChinese: String
    ) -> (english: String, chinese: String)
    static func isClearlyUnrelatedNextSentence(
        pendingEnglish: String,
        pendingChinese: String,
        newEnglish: String,
        newChinese: String
    ) -> Bool
}
```

规则：

- `endsWithQuestionMark`：trim 后英文 `hasSuffix("?")` 或中文 `hasSuffix("？")` → 立即完成。
- `relation`（按规范化文本 `RuntimeTextNormalizer.normalize`）：
  - 英文非空时比较英文，否则比较中文；
  - 规范化相等 → `.duplicate`；
  - 新文本包含旧文本且长度足够（英文 normalized ≥ 3 字符 / 中文 ≥ 2 字符）→ `.revision`；
  - 旧文本包含新文本且长度足够 → `.duplicate`；
  - 其他 → `.append`。
- `merge`：保留原始英文与中文，不丢内容：
  - 某语言规范化后新文本包含旧文本 → 取新文本（revision 不重复追加）；
  - 旧文本包含新文本 → 取旧文本；
  - 否则追加：英文用单空格连接 trim 后片段，中文直接连接 trim 后片段。
- `isClearlyUnrelatedNextSentence`：
  - 若新片段本身被 `QuestionDetector` 判为问句：仅当以续接词开头（`and/or/but/also/so/then/plus/what about/how about/...` 以及对应中文 `并且/而且/以及/和/与/但/但是/所以/然后/另外/...`）才视为续接，否则视为“明显无关的下一问句”；
  - 若新片段是陈述句：以续接词开头（含 `the/a/an/between/with/that/which/who/when/where/why/how/what/in/on/for/to/of/about/like/as/because/if/whether/...` 及中文续接词）→ 续接；否则若以句末标点（`. ! ; 。 ！ ；`）结尾 → “明显无关的下一句”；
  - 空片段 → 不视为无关（由调用方忽略/合并）。

#### 2.1.2 协调器维护 `PendingQuestion` 与原地更新逻辑字幕

`AutoSessionCoordinator` 新增：

```swift
private struct PendingQuestion {
    let logicalCaptionID: UUID   // 第一片段的 caption id，作为唯一逻辑字幕卡片
    var english: String
    var chinese: String
    let createdAt: Date          // 真实 Date()，用于回声清理比较
}

@ObservationIgnored private var pendingQuestion: PendingQuestion?
@ObservationIgnored private var questionCompletionToken: UUID?
```

`ingest(_ snapshot:)` 顺序（回声过滤之后）：

1. 若 `pendingQuestion` 存在且 `snapshot.isFinal`：
   - `relation == .duplicate`：不追加、不新增卡片；若 `snapshot.id != logicalCaptionID` 且 `captions` 中存在该 id 的 partial 卡片，移除它；直接 return。
   - `relation == .revision` 或 `!isClearlyUnrelatedNextSentence(...)`：`mergeIntoPendingQuestion(snapshot)`：
     - 合并英文/中文并更新 `pendingQuestion`；
     - 若 `snapshot.id != logicalCaptionID` 且存在该 id 的 fragment 卡片，移除；
     - 原地更新 `captions[logicalCaptionID]` 的 `english` / `chinese` / `updatedAt`（不新增卡片）；
     - 合并后 `endsWithQuestionMark` → `flushPendingQuestion()`；否则重新调度 0.8s 定时器。
   - 否则（明显无关下一句）：`flushPendingQuestion()` 先完成上一问句，再继续正常处理当前片段。
2. 若 `pendingQuestion` 存在且 `snapshot` 是 partial：
   - `relation == .duplicate` → 忽略重复 partial，移除同 id 重复卡片，return；
   - 其他 partial 保持正常 upsert（若随后 final 合并进逻辑字幕，会移除该 fragment 卡片）。
3. 正常 upsert 得到 `segment`；若 `snapshot.isFinal` → `processFinalSegment(segment)`：
   - `QuestionDetector.isQuestion(english:chinese:)` 命中：
     - 创建 `pendingQuestion`（逻辑 id = `segment.id`，英文/中文 trim）；
     - `endsWithQuestionMark` → 立即 `flushPendingQuestion()`（同步入队，保持现有问句 final 同步创建 `.queued` 答案的测试语义）；
     - 否则 `scheduleQuestionCompletionTimer()`（0.8s 后 `flushPendingQuestion()`）。
   - 非问句 → `aggregator.ingest(segment)`（陈述 2.2s 聚合完全不变）。

`flushPendingQuestion()`：

```swift
private func flushPendingQuestion() {
    cancelQuestionCompletionTimer()
    guard let pending = pendingQuestion else { return }
    pendingQuestion = nil
    let english = pending.english.trimmingCharacters(in: .whitespacesAndNewlines)
    let chinese = pending.chinese.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !(english.isEmpty && chinese.isEmpty) else { return }
    if let index = captions.firstIndex(where: { $0.id == pending.logicalCaptionID }) {
        captions[index].english = english
        captions[index].chinese = chinese
        captions[index].isFinal = true
        captions[index].updatedAt = Date()
    }
    let segment = CaptionSegment(
        id: pending.logicalCaptionID,
        english: english,
        chinese: chinese,
        isFinal: true,
        createdAt: pending.createdAt,
        updatedAt: Date()
    )
    aggregator.ingestMergedQuestion(segment)
}
```

- `flushPendingQuestion()` 只生成一个 `AnswerProposal(.question)`，因此只生成一次 `AnswerJob`；
- `targetEnglish` / `targetChinese` 为合并后的完整英文/中文，检索仍同时使用两者；
- `ParagraphAggregator` 新增 `ingestMergedQuestion(_ segment:)`：final/重复 id 防护 + 写入 `finalHistory` + 强制 `emitQuestion(segment)`（不再依赖二次 `QuestionDetector` 判定），并复用 `finalsBefore` 上下文与 `pending` 陈述清理逻辑；
- `ParagraphAggregator.ingest` 原有陈述聚合与直接问句路径不变。

生命周期：

- `start()` / `stop()` / `suspendForBackground()` / `resetSession()` 调用 `clearPendingQuestion()`（取消定时器、清空 `pendingQuestion`，不补发）；
- 切后台不补发 pending 问句（与 pending 陈述一致）。

---

### 2.2 朗读状态与低阈值回声过滤（问题 2）

#### 2.2.1 扩展纯逻辑回声匹配：`RuntimeTextSimilarity.readingEchoProgress`

保留现有 `echoProgress(captionEnglish:answerEnglish:)` 签名与强回声阈值不变；新增：

```swift
static let minimumReadingEchoTokenCount = 2
static let minimumReadingEchoNormalizedLength = 4

/// 朗读状态下的低阈值回声：先做强回声判定，未命中时按“当前答案的连续/近似片段”判定。
static func readingEchoProgress(captionEnglish: String, answerEnglish: String) -> AnswerEchoProgress
static func isReadingEcho(captionEnglish: String, answerEnglish: String) -> Bool
```

低阈值算法：

1. 先调用强 `echoProgress`；命中直接返回。
2. 规范化 caption / answer，按 token 切分；要求 `captionTokens.count >= 2` 且 `caption.count >= 4`，否则 miss。
3. 在 answer tokens 上滑动窗口（窗口长度 `caption.count - 1` / `caption.count` / `caption.count + 1`，clamp 到 `1...answer.count`），计算 caption tokens 与窗口的 token 级 Levenshtein 编辑距离；允许错词上限：
   - `captionTokens.count < 4` → 0（避免 2 词误杀）；
   - 否则 `min(2, max(1, captionTokens.count / 4))`（允许少量识错词）。
4. 找到最小距离 ≤ 上限的窗口 → `isEcho = true`，`lastMatchedTokenIndex = windowEnd`，`matchedTokenCount = max(1, captionTokens.count - distance)`，`progress = (windowEnd + 1) / answerTokens.count`（clamp 0...1）。
5. 未找到 → miss（`isEcho = false`，progress 0）。

覆盖场景：

- 短片段 `"I have"`（2 tokens / 6 字符）在答案以 `"I have..."` 开头时命中（距离 0，窗口 `[i, have]`）；
- 读错一个词（如 `"genetic"` vs `"genetically"`）在较长片段中距离 1，命中；
- 无关句 / 过短单词（如 `"I"`、`"OK"`）不命中。

#### 2.2.2 协调器“正在朗读当前最终答案”状态

`AutoSessionCoordinator` 新增：

```swift
static let readingStateTimeout: TimeInterval = 2.0   // 位于 1.5–2.5 秒

private(set) var isReadingAnswer: Bool = false
@ObservationIgnored private var readingAnswerID: UUID?
@ObservationIgnored private var readingExitToken: UUID?
```

- `answerEcho(for english:)`：
  - 当前最终答案存在且英文非空；
  - 若 `isReadingAnswer == true && readingAnswerID == current.id` → 使用 `RuntimeTextSimilarity.readingEchoProgress(...)`；
  - 否则使用强 `RuntimeTextSimilarity.echoProgress(...)`（保留既有 token 与行为）；
  - `guard echo.isEcho else { return nil }`。
- `ingest` 顶部：
  ```swift
  if let echo = answerEcho(for: snapshot.english) {
      updateAnswerReadProgress(answerID: echo.answerID, echo: echo.echo)
      handleAnswerEcho(echo, snapshot: snapshot)
      return
  }
  ```
- `handleAnswerEcho`：
  - `enterReadingState(answerID: echo.answerID)`（一次强回声命中或朗读期间命中都进入/续期）；
  - **移除 `captions` 中同 `snapshot.id` 的条目，即使 `isFinal == true`**；
  - `cleanupEchoArtifacts(against: echo.answerID)`：
    - `since = current.completedAt ?? current.createdAt`；
    - 扫描 `captions` 中 `createdAt >= since` 且 `readingEchoProgress(...).isEcho` 的条目（含 final），从 `captions` 移除；
    - 调用 `aggregator.discardEchoSegments(where:)` 丢弃 `createdAt >= since` 且匹配回声的 pending / finalHistory 片段（避免 2.2s 后生成陈述回答或污染上下文）；
    - 若 `pendingQuestion` 的 `createdAt >= since` 且匹配回声 → `clearPendingQuestion()`；
    - 调用 `pipeline.cancelEchoTriggeredJobs(against: current, since: since)`。
- `enterReadingState(answerID:)`：设置 `readingAnswerID`、`isReadingAnswer = true`；取消旧 `readingExitToken`，用注入的 `scheduler.schedule(after: Self.readingStateTimeout)` 调度退出。
- `exitReadingState()`：取消 token、清空 `readingAnswerID`、`isReadingAnswer = false`。
- 退出条件：
  - 出现明显无关问句：`isReadingAnswer == true`、`snapshot.isFinal`、未被回声命中且 `QuestionDetector.isQuestion(...) == true` → 立即 `exitReadingState()`，继续正常字幕/回答流程；
  - 约 2.0 秒无回声：定时器触发 `exitReadingState()`；
  - 新最终答案完成并替换展示（`resetAnswerReadProgressIfNeeded` 命中）→ 清空 `answerReadProgress` 并 `exitReadingState()`；
  - `start()` / `stop()` / `suspendForBackground()` / `resetSession()` → `exitReadingState()`；
  - 当前无 `currentFinalAnswer` 时 `ingest` 清理残留朗读状态。
- 保留 60 秒近期重复问题保护：`isDuplicateQuestion` / `recordAnsweredQuestion` 不变。

#### 2.2.3 取消回声触发的未完成任务

- `AnswerJobQueue` 新增：
  ```swift
  mutating func removePending(where predicate: (AnswerJob) -> Bool) -> [AnswerJob]
  ```
- `AnswerPipeline` 新增：
  ```swift
  @discardableResult
  func cancelEchoTriggeredJobs(against answer: AIAnswer, since: Date) -> Int
  ```
  - 从 pending 队列移除 `createdAt >= since` 且 `readingEchoProgress(captionEnglish: job.targetEnglish, answerEnglish: answer.english).isEcho` 的任务，逐个 `markCancelled`；
  - 若当前 `runningJobID` 对应 `answers` 中条目满足 `createdAt >= since`、状态为 `.queued` / `.streaming` 且目标匹配回声 → 递增 `workerGeneration`、取消 `workerTask`、`markCancelled`、清空 `runningJobID`，并在仍有 pending 时 `startWorkerIfNeeded()`；
  - 不触碰 `displayedAnswerID` 与已展示 completed 最终答案，因此回声任务不会覆盖当前答案。

---

### 2.3 长答案顶部锚点与朗读滚屏（问题 3）

#### 2.3.1 `AIAnswerColumn` 顶部锚点位置修正

当前：

```swift
VStack(alignment: .leading, spacing: 10) {
    if let answer = latestAnswer {
        answerCard(answer).id(answer.id)
    }
    Color.clear.frame(height: 1).id(topAnchorID)   // 错误：在答案之后
}
```

改为：

```swift
VStack(alignment: .leading, spacing: 10) {
    Color.clear
        .frame(height: 1)
        .id(topAnchorID)                            // 顶部锚点在答案内容上方
    if let answer = latestAnswer {
        answerCard(answer)
            .id(answer.id)
    }
}
```

- `.onChange(of: latestAnswer?.id)` 仍执行 `userScrolled = false`、`lastScrolledSegment = nil`、`lastAnswerID = newID`、`proxy.scrollTo(topAnchorID, anchor: .top)`；修正后真正滚回顶部，中文开头可见；
- 中文片段仍在英文片段之前渲染（`cardContent` 顺序不变）；
- 初始无答案/首次出现答案时默认在顶部，中文开头可见；
- 旧答案被替换后不再显示旧内容；只渲染 `latestAnswer`（`AnswerPresentation.isVisible` 过滤 completed / failed）。

#### 2.3.2 手动滚动误判修复

新增纯逻辑（`JingYi/Domain/AnswerReadingLayout.swift`）：

```swift
enum AnswerManualScrollDetector {
    static let minimumVerticalTranslation: Double = 16
    static let horizontalDominanceRatio: Double = 1.5

    static func isManualScroll(horizontalTranslation: Double, verticalTranslation: Double) -> Bool {
        guard horizontalTranslation.isFinite, verticalTranslation.isFinite else { return false }
        let vertical = abs(verticalTranslation)
        let horizontal = abs(horizontalTranslation)
        guard vertical >= minimumVerticalTranslation else { return false }
        return vertical >= horizontal * horizontalDominanceRatio
    }
}
```

`AIAnswerColumn` 手势改为：

```swift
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
```

- 系统微小触摸/滚动（纵向位移 < 16pt 或横向为主）不会误置 `userScrolled`；
- 真正纵向手动滚动（≥16pt 且纵向主导）才禁用同一答案的自动跟随；
- 新答案出现时重置 `userScrolled = false`。

#### 2.3.3 朗读进度滚屏检查

`performAutoScroll` 继续通过 `AnswerAutoScrollPlan.action` 决策，且已包含：

- `currentAnswerID` 为空 → `.none`；
- `previousAnswerID != currentAnswerID`（新答案）→ `.scrollToTop`；
- `!isOverflowing(contentHeight, viewportHeight)`（`contentHeight <= viewportHeight + 1`）→ `.none`（答案放得下绝不滚动）；
- `userScrolled == true` / `progressAnswerID != currentAnswerID` / `progress == nil` / `!progress.isEcho` / `progress.progress <= 0` → `.none`；
- 否则 `targetSegmentIndex(progress:segments:)` → `.scrollToSegment(index)`，按已读句子滚动到当前英文片段（`proxy.scrollTo("answer-en-\(index)", anchor: .center)`，0.35s easeInOut）。

保留 `.onChange(of: readProgress?.echo.progress)` 与 `.onChange(of: contentHeight)` 触发；`.onChange(of: latestAnswer?.id)` 触发回顶。仅当 `readProgress.answerID == answer.id` 时采用该进度，旧答案进度不会驱动新答案滚动。

---

## 3. 架构与技术方案

```
引擎 CaptionSnapshot
  └─ AutoSessionCoordinator.ingest
        ├─ answerEcho(for:)（朗读态低阈值 readingEchoProgress / 非朗读态强 echoProgress）
        │     └─ 命中：updateAnswerReadProgress + enterReadingState
        │            移除同 id caption（含 final）
        │            cleanupEchoArtifacts：captions / aggregator / pendingQuestion / pipeline 回声任务
        │            return（不显示、不进 QuestionDetector/aggregator）
        ├─ 朗读态且 final 明显无关问句 → exitReadingState
        ├─ PendingQuestion 合并缓冲（QuestionFragmentMergePolicy）
        │     ├─ duplicate → 忽略/移除重复 fragment 卡片
        │     ├─ revision/续接 → 原地更新逻辑 caption + 重排 0.8s 定时器
        │     │        └─ 出现 ?/？ → 立即 flush
        │     ├─ 明显无关下一句 → 先 flush 上一问句，再正常处理
        │     └─ 无 pending 的 final 问句 → 建 pending；?/？立即 flush；否则 0.8s 后 flush
        │            └─ flushPendingQuestion → ParagraphAggregator.ingestMergedQuestion
        │                  └─ AnswerProposal(.question) → 去重 → 一次 AnswerJob → 一次 LLM
        └─ 非问句 final → ParagraphAggregator.ingest（陈述 2.2s 聚合不变；面试模式禁用不变）

AnswerPipeline / AnswerJobQueue
  └─ cancelEchoTriggeredJobs(against:since:) 取消回声触发的 pending/streaming 任务

SubtitleStageView → AIAnswerColumn(readProgress:)
  ├─ 顶部 anchor 在答案内容上方；新答案 scrollTo(topAnchorID, .top) 真正回顶
  ├─ DragGesture(minimumDistance: 8) + AnswerManualScrollDetector（≥16pt 纵向主导才置 userScrolled）
  └─ AnswerAutoScrollPlan.action：新答案回顶 / 不溢出不滚 / 溢出+回声进度+answerID匹配+未手动滚动 → 滚到当前英文句
```

分层：

- 纯逻辑（Foundation only）：`QuestionMergePolicy.swift`、`RuntimeTextGuard.swift`（新增 `readingEchoProgress`）、`AnswerReadingLayout.swift`（新增 `AnswerManualScrollDetector`）；
- 协调/管线：`AutoSessionCoordinator`、`ParagraphAggregator`、`AnswerPipeline`、`AnswerJobQueue`；
- UI：`AIAnswerColumn`（仅布局顺序与手势阈值，不改字号/颜色/控件）。

无新增第三方依赖；仅 Foundation / SwiftUI / UIKit / Observation；新增 Swift 文件位于 `JingYi/Session`，由工程现有 `PBXFileSystemSynchronizedRootGroup` 自动纳入 App target，无需修改 `project.pbxproj`。

---

## 4. 受影响文件

### 4.1 应用源码

| 文件（绝对路径） | 修改类型 | 受影响函数/区域 |
|---|---|---|
| `c:\Users\15986\ComateProjects\面试软件\JingYi\Session\QuestionMergePolicy.swift` | 新增 | `QuestionFragmentRelation`、`QuestionFragmentMergePolicy`（0.8s 完成、问号终止、重复/revision 判定、合并、无关下一句判定） |
| `c:\Users\15986\ComateProjects\面试软件\JingYi\Session\RuntimeTextGuard.swift` | 修改 | 新增 `readingEchoProgress` / `isReadingEcho` / 低阈值常量 / token 编辑距离；保留强 `echoProgress` 与既有阈值 |
| `c:\Users\15986\ComateProjects\面试软件\JingYi\Session\ParagraphAggregator.swift` | 修改 | 新增 `ingestMergedQuestion(_:)`（强制问句路径 + 上下文/pending 清理）、`discardEchoSegments(where:)`；原 `ingest` 陈述聚合不变 |
| `c:\Users\15986\ComateProjects\面试软件\JingYi\Session\AutoSessionCoordinator.swift` | 修改 | `PendingQuestion` 缓冲与 0.8s 定时器、`ingest` 合并/重复/revision/无关下一句、`processFinalSegment`、`flushPendingQuestion`；朗读状态 `isReadingAnswer` / 2.0s 超时、`handleAnswerEcho`、`cleanupEchoArtifacts`、final 回声移除、无关问句退出、生命周期清理；保留 `answerReadProgress` 只前进、去重、后台行为 |
| `c:\Users\15986\ComateProjects\面试软件\JingYi\AI\AnswerJobQueue.swift` | 修改 | 新增 `removePending(where:)` |
| `c:\Users\15986\ComateProjects\面试软件\JingYi\AI\AnswerPipeline.swift` | 修改 | 新增 `cancelEchoTriggeredJobs(against:since:)`（取消 pending/streaming 回声任务，不触碰 displayed completed 答案） |
| `c:\Users\15986\ComateProjects\面试软件\JingYi\Domain\AnswerReadingLayout.swift` | 修改 | 新增 `AnswerManualScrollDetector`（16pt 纵向阈值 + 纵向主导）；保留 `AnswerSegmenter` / `AnswerAutoScrollPlan` 决策 |
| `c:\Users\15986\ComateProjects\面试软件\JingYi\UI\Runtime\AIAnswerColumn.swift` | 修改 | 顶部 `topAnchorID` 移到 `answerCard` 之前；手势改用 `AnswerManualScrollDetector.isManualScroll`；保留 `ScrollViewReader`、进度 onChange、手动滚动保护、中文在英文前、只显示 completed/failed、共享字号、无 `lineLimit` |

### 4.2 测试

| 文件（绝对路径） | 修改类型 | 测试内容 |
|---|---|---|
| `c:\Users\15986\ComateProjects\面试软件\JingYiTests\RuntimeTextGuardTests.swift` | 修改 | 新增 `testReadingEchoAcceptsShortPrefixAndSingleMisreadWord`、`testReadingEchoRejectsUnrelatedAndTooShortText`；保留全部既有强回声测试 |
| `c:\Users\15986\ComateProjects\面试软件\JingYiTests\AutoSessionCoordinatorTests.swift` | 修改 | 新增：3 段碎片合并为一个问句且只入队一次（0.8s 静默完成）、带 `?` 即时完成一次、连续两个不同问句不误合并、重复快照不重复显示、明显无关下一句先完成上一问句；朗读态短片段 “I have…” 不显示、读错一个词仍过滤、final 回声移除且回声触发的 AnswerJob 取消不覆盖当前答案、真正新问题照常显示并回答、2.0s 无回声退出朗读态 |
| `c:\Users\15986\ComateProjects\面试软件\JingYiTests\AnswerReadingLayoutTests.swift` | 修改 | 新增：初始长答案（previous nil）回顶、朗读进度到第二/第三句滚屏、新答案回顶、手动滚动检测忽略微小触摸/横向滑动；保留既有测试 |
| `c:\Users\15986\ComateProjects\面试软件\JingYiTests\ParagraphAggregatorTests.swift` | 修改 | 新增 `testIngestMergedQuestionEmitsQuestionWithPriorContext`（合并问句强制走 question，上下文包含先前陈述，pending 陈述清理） |

### 4.3 静态检查与文档

- 新增 `.comate/specs/jingyi-runtime-caption-stability/verify_static.py`：
  - 必需文件存在、Swift 结构扫描、导入白名单、静音/网络/密钥审计；
  - `QuestionFragmentMergePolicy` 0.8s / 问号 / duplicate / revision / 无关下一句 token；
  - 协调器 pending question、原地更新、`ingestMergedQuestion`、生命周期清理、`isReadingAnswer` / 2.0s / `cleanupEchoArtifacts` / final 回声移除 token；
  - `ParagraphAggregator.ingestMergedQuestion` / `discardEchoSegments`；`AnswerPipeline.cancelEchoTriggeredJobs`；`AnswerJobQueue.removePending`；
  - `RuntimeTextGuard.readingEchoProgress` 与低阈值常量；
  - `AnswerReadingLayout.AnswerManualScrollDetector`；`AIAnswerColumn` 顶部 anchor 在 `answerCard` 之前、中文在英文之前、手势检测、进度滚屏 token；
  - 新增测试方法存在；全仓测试方法数阈值提升（当前 562，预计新增 16 → 至少 578，以实际计数为准）；
  - README 记录新行为。
- 同步更新受影响的旧静态脚本（以全仓 16 个脚本全部通过为准）：
  - `jingyi-runtime-echo-guard/verify_static.py`：移除已过时的 `!captions[index].isFinal` 要求，改为断言 final 回声也会移除（`removeCaption(withID:)` / `captions.remove(at: index)`）及朗读态 token；
  - `jingyi-spoken-answer-autoscroll/verify_static.py`：同步 coordinator 中 caption 移除方式（若不再使用原 `snapshot.id` 精确 token）；
  - 其他脚本（M0/M1/M2/M3/M5/display/first-person/iphone/interview/input-level）运行后按需同步受影响 token。
- `README.md`：新增本轮段落（问句合并缓冲、朗读态低阈值回声与回声任务取消、顶部锚点/滚屏修复、测试与静态校验结果、Codemagic 待验证）；更新验证矩阵与目录树（新增 `QuestionMergePolicy.swift` 与 spec 目录）。
- 不修改 `JingYi-iPad-Framework-v1.2` 冻结规格文档；覆盖决定记录在本 spec 与 summary。

---

## 5. 实现细节（关键代码草案）

### 5.1 `QuestionFragmentMergePolicy`

```swift
enum QuestionFragmentMergePolicy {
    static let completionDelay: TimeInterval = 0.8

    private static let englishContinuationOpeners: [String] = [
        "and", "or", "but", "also", "so", "then", "plus", "moreover", "furthermore",
        "in addition", "what about", "how about", "the", "a", "an",
        "that", "which", "who", "whom", "whose", "where", "when", "why", "how", "what",
        "between", "among", "in", "on", "at", "for", "with", "without", "about", "of",
        "to", "from", "by", "into", "through", "during", "including", "such as", "like",
        "as", "than", "versus", "vs", "compared", "especially", "particularly",
        "if", "whether", "because", "since", "while", "although", "though",
        "unless", "until", "after", "before", "however", "therefore", "thus", "hence"
    ]

    private static let chineseContinuationOpeners: [String] = [
        "并且", "而且", "以及", "和", "与", "或", "或者", "但", "但是", "不过",
        "所以", "因此", "然后", "接着", "同时", "另外", "此外", "比如", "例如",
        "包括", "关于", "对于", "在", "当", "如果", "是否", "因为", "由于",
        "虽然", "尽管", "以及", "的"
    ]

    static func endsWithQuestionMark(english: String, chinese: String) -> Bool {
        let en = english.trimmingCharacters(in: .whitespacesAndNewlines)
        let zh = chinese.trimmingCharacters(in: .whitespacesAndNewlines)
        return en.hasSuffix("?") || zh.hasSuffix("？")
    }

    static func relation(existingEnglish: String, existingChinese: String, newEnglish: String, newChinese: String) -> QuestionFragmentRelation {
        let existingEn = RuntimeTextNormalizer.normalize(existingEnglish)
        let newEn = RuntimeTextNormalizer.normalize(newEnglish)
        if !existingEn.isEmpty, !newEn.isEmpty {
            if existingEn == newEn { return .duplicate }
            if newEn.contains(existingEn), existingEn.count >= 3 { return .revision }
            if existingEn.contains(newEn), newEn.count >= 3 { return .duplicate }
        }
        let existingZh = RuntimeTextNormalizer.normalize(existingChinese)
        let newZh = RuntimeTextNormalizer.normalize(newChinese)
        if !existingZh.isEmpty, !newZh.isEmpty {
            if existingZh == newZh { return .duplicate }
            if newZh.contains(existingZh), existingZh.count >= 2 { return .revision }
            if existingZh.contains(newZh), newZh.count >= 2 { return .duplicate }
        }
        return .append
    }

    static func merge(existingEnglish: String, existingChinese: String, newEnglish: String, newChinese: String) -> (english: String, chinese: String) {
        (mergeLanguage(existing: existingEnglish, new: newEnglish, separator: " "),
         mergeLanguage(existing: existingChinese, new: newChinese, separator: ""))
    }

    private static func mergeLanguage(existing: String, new: String, separator: String) -> String {
        let old = existing.trimmingCharacters(in: .whitespacesAndNewlines)
        let incoming = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !old.isEmpty else { return incoming }
        guard !incoming.isEmpty else { return old }
        let oldNorm = RuntimeTextNormalizer.normalize(old)
        let newNorm = RuntimeTextNormalizer.normalize(incoming)
        if !oldNorm.isEmpty, !newNorm.isEmpty {
            if newNorm.contains(oldNorm) { return incoming }
            if oldNorm.contains(newNorm) { return old }
        }
        return old + separator + incoming
    }

    static func isClearlyUnrelatedNextSentence(pendingEnglish: String, pendingChinese: String, newEnglish: String, newChinese: String) -> Bool {
        let en = newEnglish.trimmingCharacters(in: .whitespacesAndNewlines)
        let zh = newChinese.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !en.isEmpty || !zh.isEmpty else { return false }
        let startsWithContinuation = startsWithContinuationOpener(english: en, chinese: zh)
        if QuestionDetector.isQuestion(english: en, chinese: zh) {
            return !startsWithContinuation
        }
        if startsWithContinuation { return false }
        return endsWithSentencePunctuation(english: en, chinese: zh)
    }
}
```

### 5.2 `RuntimeTextSimilarity.readingEchoProgress`

```swift
static let minimumReadingEchoTokenCount = 2
static let minimumReadingEchoNormalizedLength = 4

static func readingEchoProgress(captionEnglish: String, answerEnglish: String) -> AnswerEchoProgress {
    let strong = echoProgress(captionEnglish: captionEnglish, answerEnglish: answerEnglish)
    if strong.isEcho { return strong }
    let caption = RuntimeTextNormalizer.normalize(captionEnglish)
    let answer = RuntimeTextNormalizer.normalize(answerEnglish)
    let answerTokens = RuntimeTextNormalizer.tokens(answer)
    let total = answerTokens.count
    let miss = AnswerEchoProgress(isEcho: false, matchedTokenCount: 0, lastMatchedTokenIndex: nil, totalTokenCount: total, progress: 0)
    guard !caption.isEmpty, !answer.isEmpty, total > 0 else { return miss }
    let captionTokens = RuntimeTextNormalizer.tokens(caption)
    guard captionTokens.count >= minimumReadingEchoTokenCount,
          caption.count >= minimumReadingEchoNormalizedLength else { return miss }
    let maxMismatch = readingEchoMaximumMismatch(for: captionTokens.count)
    var best: (distance: Int, endIndex: Int)?
    let minWindow = max(1, captionTokens.count - 1)
    let maxWindow = min(total, captionTokens.count + 1)
    guard minWindow <= maxWindow else { return miss }
    for windowLength in minWindow...maxWindow {
        let maxStart = total - windowLength
        guard maxStart >= 0 else { continue }
        for start in 0...maxStart {
            let window = Array(answerTokens[start..<(start + windowLength)])
            let distance = tokenEditDistance(captionTokens, window, limit: maxMismatch)
            guard distance <= maxMismatch else { continue }
            let endIndex = start + windowLength - 1
            if best == nil || distance < best!.distance || (distance == best!.distance && endIndex > best!.endIndex) {
                best = (distance, endIndex)
            }
        }
    }
    guard let best else { return miss }
    let matched = max(1, captionTokens.count - best.distance)
    let progress = min(1, max(0, Double(best.endIndex + 1) / Double(total)))
    return AnswerEchoProgress(
        isEcho: true,
        matchedTokenCount: matched,
        lastMatchedTokenIndex: best.endIndex,
        totalTokenCount: total,
        progress: progress
    )
}

private static func readingEchoMaximumMismatch(for tokenCount: Int) -> Int {
    if tokenCount < 4 { return 0 }
    return min(2, max(1, tokenCount / 4))
}

private static func tokenEditDistance(_ lhs: [String], _ rhs: [String], limit: Int) -> Int {
    guard !lhs.isEmpty else { return rhs.count }
    guard !rhs.isEmpty else { return lhs.count }
    var previous = Array(0...rhs.count)
    var current = [Int](repeating: 0, count: rhs.count + 1)
    for i in 1...lhs.count {
        current[0] = i
        var rowMin = i
        for j in 1...rhs.count {
            let cost = lhs[i - 1] == rhs[j - 1] ? 0 : 1
            current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            rowMin = min(rowMin, current[j])
        }
        if rowMin > limit { return rowMin }
        previous = current
    }
    return previous[rhs.count]
}
```

### 5.3 `AIAnswerColumn` 关键改动

```swift
VStack(alignment: .leading, spacing: 10) {
    Color.clear
        .frame(height: 1)
        .id(topAnchorID)
    if let answer = latestAnswer {
        answerCard(answer)
            .id(answer.id)
    }
}
...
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
```

---

## 6. 边界条件与异常处理

- **空片段/空文本**：规范化后为空不判回声、不判重复；pending question 合并空片段不追加不丢原文；全空不产生 proposal。
- **重复快照**：相同 id 的 final 重复仍被 `captions` final 不可变保护忽略；不同 id 的相同/子集文本在 pending question 期间不新增卡片、不重复追加；partial 重复同样不重复显示。
- **revision 快照**：新快照包含完整旧文本（如 ASR 重发更完整问句）时原地替换为更完整文本，不重复拼接。
- **问句终止**：英文 `?` / 中文 `？` 立即完成；否则 0.8s 静默完成；明显无关下一句（独立问句或带句末标点的非续接陈述）先完成上一问句；切后台/停止/重置丢弃 pending，不补发。
- **既有陈述聚合**：非问句 final 仍走 `ParagraphAggregator.ingest` 的 2.2s / 25s / 900 字符逻辑；面试模式陈述禁用不变。
- **问答检索**：合并后的 `targetEnglish` 与 `targetChinese` 同时进入 `AnswerJob` / prompt，不丢任一语言。
- **回声过滤**：
  - 朗读态：强回声或低阈值连续/近似片段命中 → 更新进度、续期 2.0s、移除同 id 字幕（含 final）、清理 aggregator/pendingQuestion/管线回声任务、return，不进入 QuestionDetector/aggregator；
  - 非朗读态：仅强回声进入朗读态并过滤；短片段（如 “I have”）不误杀正常语音；
  - 回声已短暂进入 `captions` / aggregator / AnswerJob：final 也移除；aggregator pending/finalHistory 丢弃；pending/streaming AnswerJob 取消并标 `.cancelled`；不覆盖当前 completed 最终答案；
  - 无关问句：final 明显无关问句退出朗读态并照常显示/回答；
  - 无回声超时：2.0s 后退出朗读态；
  - 新答案替换：清空 `answerReadProgress` 与朗读态；旧答案进度不驱动新答案滚动；
  - 60 秒重复问题保护保持。
- **滚屏**：
  - 初始/新答案：顶部 anchor 在内容上方，`scrollTo(topAnchorID, .top)` 真正回顶，中文开头可见；
  - 内容不溢出（`contentHeight <= viewportHeight + 1`）绝不滚动；
  - 仅溢出 + 当前答案回声进度 + `answerID` 匹配 + 未手动滚动才滚到当前英文句；
  - 手动滚动阈值 16pt 且纵向主导，系统微小触摸/横向滑动不误判；新答案重置 `userScrolled`；
  - 只显示 completed 最终答案或 failed 错误行，旧未完成答案绝不显示。
- **生命周期**：切后台取消定时器/pending 问句/朗读态；回前台不重放；`start`/`resetSession` 清空缓冲与进度；`stop` 清理。
- **安全/隐私**：不打印密钥、不新增网络端点、不引入第三方库；新增纯逻辑文件 Foundation only；测试只用合成文本与 Fake 替身。
- **兼容性**：iPad 与 iPhone 共用同一逻辑；不改 Bundle ID / 签名 / deployment target；新增 Swift 文件由同步根组自动入 target。

---

## 7. 数据流路径

1. **问句合并**：
   `CaptionSnapshot`（final 片段）→ `AutoSessionCoordinator.ingest` → 回声过滤 → `PendingQuestion` 判定（duplicate / revision / 续接 / 无关下一句）→ 原地更新逻辑 caption（`captions[logicalCaptionID]`）→ `?`/`？` 立即或 0.8s 定时 `flushPendingQuestion` → `ParagraphAggregator.ingestMergedQuestion` → `AnswerProposal(.question)`（合并英文+中文）→ 去重 → 一次 `AnswerJob` → `AnswerPipeline` 一次 LLM 请求。
2. **朗读态回声**：
   `CaptionSnapshot` → `AutoSessionCoordinator.ingest` → `answerEcho(for:)`（朗读态 `readingEchoProgress` / 非朗读态强 `echoProgress`）→ 命中：`updateAnswerReadProgress`（只前进）→ `enterReadingState`（2.0s 定时）→ 移除同 id caption（含 final）→ `cleanupEchoArtifacts`（captions / aggregator / pendingQuestion / pipeline `cancelEchoTriggeredJobs`）→ return；无关 final 问句或 2.0s 超时 → `exitReadingState` → 正常显示/回答。
3. **滚屏**：
   `AutoSessionCoordinator.answerReadProgress` → `SubtitleStageView` → `AIAnswerColumn(readProgress:)` → 顶部 anchor 在答案前；新答案 `scrollTo(topAnchorID, .top)`；`performAutoScroll` → `AnswerAutoScrollPlan.action`（溢出 + 回声 + answerID 匹配 + 未手动滚动）→ `ScrollViewReader` 滚到 `answer-en-\(index)`；手势经 `AnswerManualScrollDetector` 才置 `userScrolled`。

---

## 8. 测试计划

### 8.1 新增/更新单元测试

- `RuntimeTextGuardTests`：
  - `testReadingEchoAcceptsShortPrefixAndSingleMisreadWord`：答案 `"I have found that mitosis produces two genetically identical body cells."`；强 `echoProgress("I have", ...)` 为 false，而 `readingEchoProgress("I have", ...)` 为 true；`"found that mitosis produces two genetic identical body cells"`（1 词识错）为 true；progress 合理。
  - `testReadingEchoRejectsUnrelatedAndTooShortText`：无关句、单字 `"I"`、空文本为 false。
  - 保留既有强回声/相似度/显著不同测试。
- `AutoSessionCoordinatorTests`：
  - `testQuestionFragmentsMergeIntoSingleCaptionAndEnqueueOnce`：3 段 final（`"Can you explain the difference"` / `"between mitosis and meiosis"` / `"and how it affects genetic diversity"`，无 `?`）→ `captions.count == 1` 原地更新、合并英文/中文无丢失、0.8s 前 `answers.isEmpty`、`scheduler.advance(by: 0.8)` 后 `answers.count == 1` 且 `targetEnglish`/`targetChinese` 为合并文本、`requestCount == 1`、请求同时含中英文。
  - `testQuestionWithQuestionMarkCompletesImmediatelyOnce`：`"Why does sleep matter for memory?"` final → 同步 `answers.count == 1` `.queued`、`captions.count == 1`、无 0.8s 定时器；完成后重复同快照不新增；`requestCount == 1`。
  - `testConsecutiveDifferentQuestionsAreNotMerged`：先 `"Can you explain mitosis"`（无 `?`）pending；再 `"How do cells repair DNA damage?"` → 先完成第一问句，再独立完成第二问句；`answers.count == 2`、目标分别为两问句原文、`captions.count == 2`、不拼接；最终 `requestCount == 2`。
  - `testDuplicateQuestionSnapshotDoesNotRepeatDisplay`：pending 期间发送相同文本的新 id final、同 id final → `captions.count == 1`、不重复追加；发送包含前文的更完整 revision `"Can you explain the difference between mitosis and meiosis?"` → 原地替换为 revision，不出现重复前缀，`answers.count == 1`、目标为 revision。
  - `testPendingQuestionFlushesWhenUnrelatedNextSentenceArrives`：pending 问句后收到 `"Sleep supports memory consolidation."` → 先完成问句（`answers.count == 1`, `.question`），陈述进入 2.2s pending；`scheduler.advance(by: 2.2)` 后 `answers.count == 2` 且第二条为 `.statement`。
  - `testReadingStateFiltersShortPrefixAndMisreadEchoFragments`：先完成答案；发送强回声片段进入朗读态（`isReadingAnswer == true`）；发送短片段 `"I have"` → 不显示、不入队、不调 LLM；发送错一词片段 → 仍过滤；`scheduler.advance(by: 2.1)` 后 `isReadingAnswer == false`。
  - `testFinalEchoCaptionIsRemovedAndEchoTriggeredJobIsCancelled`：
    - 先完成答案（含 `?` 句子或 `"I have..."` 开头）；发送未达强阈值的 final `"I have"`（或 `"Why does?"`）→ 短暂进入 `captions` / aggregator / AnswerJob；随后强回声 final 到达 → `captions` 不含该 final（即使 `isFinal == true` 也移除）、aggregator pending 丢弃（推进 5s 不生成陈述回答）、回声触发的 queued/streaming 任务变 `.cancelled`、当前 `visibleAnswers` 仍为原答案、请求数不覆盖当前答案。
  - `testReadingStateExitsOnUnrelatedQuestionAndNewQuestionStillAnswers`：朗读态中发送真正新问题 final → `isReadingAnswer == false`、新问题字幕正常显示、新答案完成并替换当前展示答案。
  - `testReadingStateTimesOutWithoutEcho`：进入朗读态后无回声，`scheduler.advance(by: 2.0)`（或 2.1）→ `isReadingAnswer == false`，之后短片段恢复显示。
- `AnswerReadingLayoutTests`：
  - `testInitialLongAnswerScrollsToTopBeforeReading`：`previousAnswerID: nil` + 新答案 → `.scrollToTop`（中文开头可见的纯逻辑前提）。
  - `testReadingProgressScrollsToSecondAndThirdEnglishSegments`：长答案 3 句，第二句回声进度 → `.scrollToSegment(1)`，第三句 → `.scrollToSegment(2)`。
  - `testNewAnswerResetsToTopAfterReadingProgress`：朗读进度到第三句后答案 id 变化 → `.scrollToTop`。
  - `testManualScrollDetectorIgnoresSmallSystemTouches`：`(0, 5)` false、`(0, 20)` true、`(100, 20)` false、`(0, -20)` true、非有限值 false。
  - 保留既有测试。
- `ParagraphAggregatorTests`：
  - `testIngestMergedQuestionEmitsQuestionWithPriorContext`：先 ingest 一条陈述（pending），再 `ingestMergedQuestion` 合并问句 → 同步产生 `.question` proposal，目标为合并文本，上下文含先前陈述，pending 清空（推进 2.2s 不再产生 statement）。
- 总计：当前 562 个测试方法，本轮新增 16 个，预计 ≥ 578（以静态脚本实际计数为准）。

### 8.2 静态验证

- 新建 `.comate/specs/jingyi-runtime-caption-stability/verify_static.py`，全部检查通过；
- 同步更新受影响的旧脚本（至少 `jingyi-runtime-echo-guard`、`jingyi-spoken-answer-autoscroll`，以及运行后暴露的其他脚本）；
- 运行全仓 16 个 `verify_static.py`，期望 `FAILED=0`。

### 8.3 真实构建与测试（Codemagic）

- 运行 `iOS Simulator Build and Test`（iPad 与 iPhone 模拟器全量测试），确认两者均 `** TEST SUCCEEDED **`；
- 运行 `iOS Unsigned IPA`，确认 `UIDeviceFamily` 含 1 和 2、方向无倒置、`lipo -info` 含 arm64，输出 `VERIFIED`；
- 人工/模拟器视觉验收：长答案初始顶部中文可见、朗读进度到第二/三句滚屏、新答案回顶、手动滚动后不被拉回；问句碎片合并为一张字幕卡；朗读时提问区不出现回声短片段；真实 V2/DeepSeek 实机与 gated live 测试保持待验证；不开始 M6。

---

## 9. 预期结果

1. 连续问句 final 碎片合并为同一张逻辑字幕（原地更新，不新增碎片卡片），只有完整问句生成一个 `AnswerProposal` / `AnswerJob`；英文 `?` 或中文 `？` 立即完成，否则最后片段后 0.8s 静默完成；明显无关下一句先完成上一问句；重复/revision 快照不重复追加且不丢内容；问句仍用英文+中文检索；陈述 2.2s 聚合与面试模式陈述禁用不变。
2. 一次强回声命中进入“正在朗读当前最终答案”状态，朗读期间低阈值过滤连续/近似片段（含短片段与少量识错词），不作为字幕显示、不进入 QuestionDetector/aggregator；final 回声也会从 `captions` 移除；已进入 aggregator/AnswerJob 的回声任务被丢弃/取消且不覆盖当前答案；无关问句或约 2.0s 无回声退出；真正新问题照常显示并回答；近期重复问题保护保留。
3. `AIAnswerColumn` 顶部锚点在答案内容上方，新答案真正滚回顶部、中文开头可见；仅当内容溢出 + 当前答案回声进度 + `answerID` 匹配 + 未手动滚动时按已读句子滚到当前英文片段；微小触摸/横向滑动不误判为手动滚动；内容放得下不滚、新答案重置顶部、旧未完成答案绝不显示。
4. 新增/更新单元测试与静态校验全部通过；推送后由用户在 Codemagic 运行 `iOS Simulator Build and Test` 与 `iOS Unsigned IPA` 并以回传日志为准；不开始 M6。
