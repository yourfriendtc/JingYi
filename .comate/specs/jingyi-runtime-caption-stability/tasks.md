# 运行态问句合并 / 朗读回声状态 / 长答案顶部滚屏修复任务计划

- [x] Task 1: 新增纯逻辑问句片段合并策略 QuestionMergePolicy.swift
    - 1.1: 新建 `JingYi/Session/QuestionMergePolicy.swift`（仅 `import Foundation`），定义 `QuestionFragmentRelation`（append / duplicate / revision）与 `QuestionFragmentMergePolicy`
    - 1.2: 实现 `completionDelay = 0.8`、`endsWithQuestionMark(english:chinese:)`（英文 `?` 或中文 `？`）
    - 1.3: 实现 `relation(existingEnglish:existingChinese:newEnglish:newChinese:)`（规范化相等 / 新包含旧 revision / 旧包含新 duplicate / 其他 append，含长度保护）
    - 1.4: 实现 `merge(...)`（按语言包含关系取新/取旧/追加；英文单空格连接、中文直接连接，保留原文不丢内容）
    - 1.5: 实现 `isClearlyUnrelatedNextSentence(...)`（问句非续接词开头 → 无关；陈述非续接词开头且以句末标点结尾 → 无关；中英文续接词列表）

- [x] Task 2: 扩展 RuntimeTextGuard 朗读态低阈值回声匹配
    - 2.1: 在 `JingYi/Session/RuntimeTextGuard.swift` 新增 `minimumReadingEchoTokenCount = 2`、`minimumReadingEchoNormalizedLength = 4`
    - 2.2: 实现 `readingEchoProgress(captionEnglish:answerEnglish:)`：先调用强 `echoProgress`，未命中时对 answer tokens 滑动窗口（长度 ±1）做 token 级 Levenshtein 近似匹配
    - 2.3: 实现错词上限（<4 tokens 为 0；否则 `min(2, max(1, count/4))`）与 `tokenEditDistance(_:_:limit:)`，返回 `AnswerEchoProgress`（isEcho/matchedTokenCount/lastMatchedTokenIndex/progress）
    - 2.4: 新增 `isReadingEcho(captionEnglish:answerEnglish:)`；保留既有强 `echoProgress` 签名、阈值与 `isEcho` 委托不变

- [x] Task 3: 在 AnswerReadingLayout 新增手动滚动检测器
    - 3.1: 在 `JingYi/Domain/AnswerReadingLayout.swift` 新增 `AnswerManualScrollDetector`（`minimumVerticalTranslation = 16`、`horizontalDominanceRatio = 1.5`）
    - 3.2: 实现 `isManualScroll(horizontalTranslation:verticalTranslation:)`：非有限值 false、纵向位移 <16 false、纵向未主导 false、否则 true
    - 3.3: 保留 `AnswerSegmenter`、`AnswerScrollAction`、`AnswerReadProgress`、`AnswerAutoScrollPlan` 既有决策逻辑不变

- [x] Task 4: 扩展 ParagraphAggregator 支持合并问句与回声片段丢弃
    - 4.1: 在 `JingYi/Session/ParagraphAggregator.swift` 新增 `ingestMergedQuestion(_ segment:)`：final 防护、seenFinalIDs 防护、写入 finalHistory、裁剪历史、强制 `emitQuestion(segment)`
    - 4.2: 新增 `discardEchoSegments(where predicate:)`：从 pending 与 finalHistory 移除匹配的回声片段；pending 清空时重置 `pendingStartedAt` 并取消 flush 定时器
    - 4.3: 保留原有 `ingest` 陈述 2.2s / 25s / 900 字符聚合、问句直接路径与面试模式陈述禁用不变

- [x] Task 5: 扩展 AnswerJobQueue 与 AnswerPipeline 取消回声触发任务
    - 5.1: 在 `JingYi/AI/AnswerJobQueue.swift` 新增 `removePending(where predicate:)`，返回并移除匹配的 pending 任务
    - 5.2: 在 `JingYi/AI/AnswerPipeline.swift` 新增 `cancelEchoTriggeredJobs(against:since:)`：移除 `createdAt >= since` 且 `readingEchoProgress` 命中回声的 pending 任务并 `markCancelled`
    - 5.3: 对当前 running 任务做同样匹配（状态 `.queued` / `.streaming`），命中时递增 `workerGeneration`、取消 `workerTask`、`markCancelled`、清空 `runningJobID`，并在仍有 pending 时 `startWorkerIfNeeded()`
    - 5.4: 不修改 `displayedAnswerID` 与已展示 completed 最终答案，确保回声任务不覆盖当前答案

- [x] Task 6: AutoSessionCoordinator 实现问句合并缓冲与原地字幕更新
    - 6.1: 新增 `PendingQuestion`（logicalCaptionID / english / chinese / createdAt）、`pendingQuestion`、`questionCompletionToken` 及 `scheduleQuestionCompletionTimer` / `cancelQuestionCompletionTimer` / `clearPendingQuestion`
    - 6.2: 重构 `ingest` 顺序：回声过滤 → pending question 的 duplicate（忽略并移除同 id 重复卡片）/ revision 或续接（`mergeIntoPendingQuestion` 原地更新逻辑 caption 并重排 0.8s）/ 明显无关下一句（先 `flushPendingQuestion` 再正常处理）→ 正常 upsert → `processFinalSegment`
    - 6.3: 实现 `processFinalSegment`：`QuestionDetector` 命中建 pending；`endsWithQuestionMark` 立即 `flushPendingQuestion`；否则调度 0.8s；非问句继续 `aggregator.ingest`
    - 6.4: 实现 `flushPendingQuestion`：取消定时器、清空 pending、同步逻辑 caption 文本、构造 final `CaptionSegment` 并调用 `aggregator.ingestMergedQuestion`
    - 6.5: 在 `start` / `stop` / `suspendForBackground` / `resetSession` 调用 `clearPendingQuestion`；保留陈述聚合、面试模式、去重与后台行为

- [x] Task 7: AutoSessionCoordinator 实现朗读状态与回声清理
    - 7.1: 新增 `static let readingStateTimeout: TimeInterval = 2.0`、`private(set) var isReadingAnswer`、`readingAnswerID`、`readingExitToken`
    - 7.2: 改造 `answerEcho(for:)`：朗读态且 answerID 匹配时用 `readingEchoProgress`，否则用强 `echoProgress`；保留 `guard echo.isEcho else { return nil }`
    - 7.3: 实现 `handleAnswerEcho`：`enterReadingState`、移除同 id caption（含 `isFinal == true`）、`cleanupEchoArtifacts(against:)`
    - 7.4: 实现 `cleanupEchoArtifacts`：`since = completedAt ?? createdAt`；移除 captions 中创建于 since 之后且匹配回声的条目（含 final）；调用 `aggregator.discardEchoSegments`；清理匹配回声的 pendingQuestion；调用 `pipeline.cancelEchoTriggeredJobs(against:since:)`
    - 7.5: 实现 `enterReadingState` / `exitReadingState` 与 2.0s 超时；`ingest` 中朗读态遇到 final 无关问句立即退出并正常处理；无 `currentFinalAnswer` 时清理残留朗读态
    - 7.6: `resetAnswerReadProgressIfNeeded` 同时 `exitReadingState()`；`start` / `stop` / `suspendForBackground` / `resetSession` 清理朗读态与定时器；保留 `answerReadProgress` 只前进与 60 秒重复问题保护

- [x] Task 8: 修复 AIAnswerColumn 顶部锚点与手动滚动误判
    - 8.1: 将 `Color.clear.frame(height: 1).id(topAnchorID)` 移到 `answerCard(answer)` 之前，确保新答案 `scrollTo(topAnchorID, anchor: .top)` 真正回到顶部
    - 8.2: 将 `DragGesture(minimumDistance: 8)` 的 `onChanged` 改为先经 `AnswerManualScrollDetector.isManualScroll(horizontalTranslation:verticalTranslation:)` 判断，命中才置 `userScrolled = true`
    - 8.3: 保留 `ScrollViewReader`、`AnswerAutoScrollPlan.action`、进度/内容高度/新答案 onChange、中文在英文之前、只渲染 completed/failed、共享字号、无 `lineLimit` 与无控件

- [x] Task 9: 新增/更新单元测试
    - 9.1: `RuntimeTextGuardTests` 新增 `testReadingEchoAcceptsShortPrefixAndSingleMisreadWord`、`testReadingEchoRejectsUnrelatedAndTooShortText`，保留既有测试
    - 9.2: `AutoSessionCoordinatorTests` 新增问句合并 5 项：3 段碎片合并只入队一次（0.8s 完成）、带 `?` 即时一次、连续两个不同问句不误合并、重复快照不重复显示、明显无关下一句先完成上一问句
    - 9.3: `AutoSessionCoordinatorTests` 新增朗读态 4 项：短片段 “I have…” 与错一词片段被过滤并 2.0s 超时退出、final 回声移除且回声触发 AnswerJob 取消不覆盖当前答案、真正新问题照常显示并回答、无回声超时退出
    - 9.4: `AnswerReadingLayoutTests` 新增初始长答案回顶、朗读进度到第二/三句滚屏、新答案回顶、手动滚动检测忽略微小触摸/横向滑动
    - 9.5: `ParagraphAggregatorTests` 新增 `testIngestMergedQuestionEmitsQuestionWithPriorContext`

- [x] Task 10: 新增静态校验脚本并同步旧脚本
    - 10.1: 新建 `.comate/specs/jingyi-runtime-caption-stability/verify_static.py`：文件存在、Swift 结构扫描、导入/静音/网络/密钥审计
    - 10.2: 新脚本覆盖 QuestionMergePolicy、RuntimeTextGuard.readingEchoProgress、AnswerManualScrollDetector、ParagraphAggregator 新方法、AnswerPipeline/AnswerJobQueue 新方法、AutoSessionCoordinator 合并与朗读态 token、AIAnswerColumn 顶部锚点顺序/中文在英文前/手势检测/滚屏 token
    - 10.3: 新脚本断言全部新增测试方法存在、全仓测试方法数 ≥ 578、README 新行为 token
    - 10.4: 同步更新 `jingyi-runtime-echo-guard/verify_static.py` 与 `jingyi-spoken-answer-autoscroll/verify_static.py` 等受影响的旧脚本 token（final 回声移除、朗读态、caption 移除方式）
    - 10.5: 运行全仓 16 个 `verify_static.py`，修复所有失败直到 `FAILED=0`

- [x] Task 11: 更新 README、静态复验并提交推送
    - 11.1: 在 `README.md` 新增本轮功能段落（问句合并、朗读态回声、顶部锚点/滚屏修复、测试与静态校验结果、Codemagic 待验证），更新验证矩阵与目录树
    - 11.2: 复跑全部静态校验脚本并记录测试方法数与 Swift 文件数
    - 11.3: 检查无密钥/录音/sid 入库，`git add` 并提交，尝试 `git push origin main`（网络失败则重试并如实报告）
    - 11.4: 生成 `.comate/specs/jingyi-runtime-caption-stability/summary.md`，告知用户推送后需在 Codemagic 运行 `iOS Simulator Build and Test` 与 `iOS Unsigned IPA` 并回传日志
