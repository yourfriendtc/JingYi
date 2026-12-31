# 静译 · 运行态问句合并 / 朗读回声状态 / 长答案顶部滚屏修复完成总结

## 1. 需求与实现概览

针对真机反馈的三个共享运行态问题（iPad / iPhone 共用逻辑）完成定位与修复，保持既有只显示 completed 最终答案、陈述 2.2 秒聚合、面试模式陈述禁用、60 秒重复问题保护、45/55 布局、无声采集与密钥零泄漏等约束，不开始 M6。

| 文件 | 变更 |
|---|---|
| `JingYi/Session/QuestionMergePolicy.swift` | 新增纯逻辑（仅 Foundation）：`QuestionFragmentRelation`（append / duplicate / revision）、`QuestionFragmentMergePolicy`（0.8 秒静默完成、英文 `?`/中文 `？` 立即完成、重复/包含前文快照不重复追加、revision 原地替换、英文单空格/中文直接连接合并、续接词与明显无关下一句判定） |
| `JingYi/Session/RuntimeTextGuard.swift` | 保留强 `echoProgress` 阈值与签名不变；新增 `minimumReadingEchoTokenCount = 2`、`minimumReadingEchoNormalizedLength = 4`、`readingEchoProgress`、`isReadingEcho`、`readingEchoMaximumMismatch`、`tokenEditDistance`：朗读状态下在答案 tokens 上滑动窗口（长度 ±1）做 token 级 Levenshtein 近似匹配，允许少量识错词 |
| `JingYi/Session/ParagraphAggregator.swift` | 新增 `ingestMergedQuestion(_:)`（强制 question 路径 + 写入历史 + 复用上下文/pending 清理）与 `discardEchoSegments(where:)`（丢弃已短暂进入 pending/finalHistory 的回声片段）；原陈述 2.2s / 25s / 900 字符聚合、面试模式与问句直接路径不变 |
| `JingYi/Session/AutoSessionCoordinator.swift` | 问句合并缓冲：`PendingQuestion` + 0.8s 定时器；`ingest` 先回声过滤，再按 duplicate / revision / 续接 / 明显无关下一句处理，原地更新同一张逻辑字幕；`flushPendingQuestion` 只经 `ingestMergedQuestion` 生成一个 proposal/AnswerJob；`start`/`stop`/`suspendForBackground`/`resetSession` 清空 pending 不补发；朗读状态：`isReadingAnswer`、2.0s 超时、`answerEcho` 在朗读态使用低阈值 `readingEchoProgress`；命中后移除同 id caption（含 `isFinal == true`）并 `cleanupEchoArtifacts` 清理 captions/aggregator/pendingQuestion/管线回声任务；明显无关 final 问句或无回声 2.0s 退出；保留 `answerReadProgress` 只前进与 60 秒去重 |
| `JingYi/AI/AnswerJobQueue.swift` | 新增 `removePending(where:)` |
| `JingYi/AI/AnswerPipeline.swift` | 新增 `cancelEchoTriggeredJobs(against:since:)`：取消 `createdAt >= since` 且目标匹配当前答案回声的 pending 与 queued/streaming 任务并标 `.cancelled`，不触碰 `displayedAnswerID` 与已展示 completed 最终答案 |
| `JingYi/Domain/AnswerReadingLayout.swift` | 新增 `AnswerManualScrollDetector`（纵向 ≥16pt 且纵向主导才判定手动滚动）；既有 `AnswerSegmenter` / `AnswerAutoScrollPlan` 不变 |
| `JingYi/UI/Runtime/AIAnswerColumn.swift` | 顶部 `topAnchorID` 的 `Color.clear` 移到 `answerCard` 之前，新答案 `scrollTo(topAnchorID, .top)` 真正回到顶部、中文开头可见；手势改用 `AnswerManualScrollDetector.isManualScroll`，避免微小触摸/横向滑动误置 `userScrolled`；保留中文在英文前、进度滚屏、不溢出绝不滚、新答案重置顶部、只显示 completed/failed、共享字号、无 `lineLimit` |
| `JingYiTests/RuntimeTextGuardTests.swift` | 新增 2 个测试：短片段 `"I have"` 与单错词 `"mitosis produces two genetic"` 在朗读态命中而强回声不命中；无关/过短/空文本拒绝 |
| `JingYiTests/AutoSessionCoordinatorTests.swift` | 新增 10 个测试：3 段碎片合并为一张字幕并只入队一次（0.8s）、带 `?` 即时一次、连续不同问句不误合并、重复快照不重复显示且 revision 原地替换、无关下一句先完成上一问句；朗读态短片段/错词过滤、final 回声移除、回声触发 AnswerJob 取消不覆盖当前答案、无关问句退出并正常回答、2.0s 无回声超时退出 |
| `JingYiTests/AnswerReadingLayoutTests.swift` | 新增 4 个测试：初始长答案回顶、朗读进度到第二/第三句滚屏、新答案回顶、手动滚动检测忽略微小触摸/横向滑动 |
| `JingYiTests/ParagraphAggregatorTests.swift` | 新增 `testIngestMergedQuestionEmitsQuestionWithPriorContext`（合并问句强制 question、上下文含先前陈述、pending 清理） |
| `.comate/specs/jingyi-runtime-caption-stability/verify_static.py` | 新增静态校验脚本（19 项）：文件、结构扫描、导入/静音/网络/密钥审计、QuestionMergePolicy、readingEchoProgress、AnswerManualScrollDetector、聚合器/管线/队列、协调器合并与朗读态、AIAnswerColumn 顶部锚点顺序与中文在英文前、测试方法、测试总数与 README |
| `.comate/specs/jingyi-runtime-echo-guard/verify_static.py`、`.comate/specs/jingyi-spoken-answer-autoscroll/verify_static.py` | 同步旧静态断言：final 回声移除（`removeCaption(withID:)`）、朗读态低阈值与 cleanup/取消 token；移除过时的 `!captions[index].isFinal` 与旧 caption 查找 token |
| `README.md` | 新增本轮功能段落、目录树（`QuestionMergePolicy.swift`、spec 目录）、静态校验命令与验证矩阵行 |

## 2. 关键设计决策

- **问句合并**：第一片段建立逻辑字幕（id 即逻辑 id），后续片段原地更新 `captions[logicalID]`，不新增碎片卡片；`?`/`？` 立即完成，否则最后片段后 0.8s 静默完成；重复/子集快照忽略，包含前文的更长快照按 revision 原地替换；独立问句或带句末标点且非续接词开头的陈述视为明显无关下一句，先完成上一问句；合并后英文+中文一起进入检索与 prompt。
- **朗读回声**：一次强回声命中进入朗读状态（2.0s 无回声自动退出）；朗读期间低阈值按连续/近似片段过滤（≥2 tokens/≥4 字符，允许 1–2 个错词）；final 回声也移除；回声已进入 aggregator/AnswerJob 时丢弃/取消且不覆盖当前 completed 答案；明显无关 final 问句立即退出并正常显示/回答。
- **滚屏**：顶部锚点移到答案内容上方；仅当内容溢出 + 当前答案回声进度 + answerID 匹配 + 未手动滚动时按已读句子滚到英文片段；手动滚动判定要求纵向位移 ≥16pt 且纵向主导，避免系统微小触摸误判。

## 3. 静态验证结果

本机 Windows 环境无法编译 Swift / 运行 XCTest，仅执行静态校验：

- 新增 `.comate/specs/jingyi-runtime-caption-stability/verify_static.py`：**19 passed, 0 failed**；
- 全仓 **16 个** `verify_static.py` 全部通过（含既有 15 个脚本，`TOTAL_FAILED=0`）；
- 静态发现全仓 **579** 个测试方法（562 + 17）、**125** 个 Swift 文件（新增 `QuestionMergePolicy.swift`）；
- 未在 Windows 上编译或运行 XCTest；真实构建/测试结果以用户回传的 Codemagic 日志为唯一依据。

## 4. 待用户执行的真实验证

1. 推送后运行 Codemagic **`iOS Simulator Build and Test`**：需 iPad 与 iPhone 模拟器均输出 `** TEST SUCCEEDED **`；
2. 运行 Codemagic **`iOS Unsigned IPA`**：确认 `UIDeviceFamily` 含 1 和 2、方向无倒置、`lipo -info` 含 arm64，输出 `VERIFIED`；
3. 模拟器/真机人工视觉与交互验收：长答案初始顶部中文可见、朗读进度到第二/三句滚屏、新答案回顶、手动滚动后不被拉回；长问句碎片合并为一张字幕卡且只回答一次；朗读时提问区不出现回声短片段/短词；真正新问题照常显示并回答；无回声约 2 秒后退出朗读状态；真实讯飞 V2 / DeepSeek 实机与 gated live 测试仍待用户凭证环境验证；不开始 M6。
