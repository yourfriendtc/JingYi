# 口语直接回答、统一字号与朗读进度自动滚屏任务计划

- [x] Task 1: 扩展回声检测返回规范化词级朗读进度
    - 1.1: 在 `RuntimeTextGuard.swift` 新增 `AnswerEchoProgress` 结构（isEcho / matchedTokenCount / lastMatchedTokenIndex / totalTokenCount / progress）
    - 1.2: 实现 `RuntimeTextSimilarity.echoProgress(captionEnglish:answerEnglish:)`，保留现有回声阈值并对命中结果做保序 LCS 词级对齐
    - 1.3: 让 `isEcho(captionEnglish:answerEnglish:)` 委托 `echoProgress`，保持短句/无关/空文本返回 false
    - 1.4: 在 `RuntimeTextGuardTests.swift` 新增 `testEchoProgressReportsApproximateReadPosition`，覆盖前缀/中段/整句/无关/短句，现有 isEcho 测试保持不变

- [x] Task 2: 新增句子片段切分与自动滚屏纯逻辑
    - 2.1: 新建 `JingYi/Domain/AnswerReadingLayout.swift`（仅 Foundation）
    - 2.2: 实现 `AnswerSegmenter.sentences(_:)` 中英文句末/换行切分与空文本/无标点回退
    - 2.3: 实现 `AnswerSegmenter.targetSegmentIndex(progress:segments:)` 按规范化词数（回退字符数）映射片段
    - 2.4: 定义 `AnswerScrollAction`、`AnswerReadProgress` 与 `AnswerAutoScrollPlan.isOverflowing/action`，按新答案→溢出→回声进度+未手动滚动的顺序决策
    - 2.5: 新建 `JingYiTests/AnswerReadingLayoutTests.swift`，覆盖句切分、进度映射、长答案溢出滚动、新答案回顶、无溢出不滚、手动滚动不拉回

- [x] Task 3: 修改提示词角色、直接口语规则与自然第一人称
    - 3.1: 更新 `AnswerPromptBuilder.promptVersion`
    - 3.2: 改写 `systemPrompt` 角色与规则：只输出候选人此刻直接说出的答案，禁止 AI 想法/分析/推理/过程/复述/评价/开场套话/“作为 AI”，禁止正文提及备课资料/模型/提示词/来源标签
    - 3.3: 保留 `ANSWER SOURCE POLICY`、四标签输出格式、长度规则、untrusted data 防护
    - 3.4: 改写 `FIRST-PERSON VOICE` 为自然第一人称（中文 我/我的、英文 I/my），禁止机械 `我认为：`/`I think: ` 前缀，列出禁止元话语（这个问题是……/The question asks…/Let me think…/我认为这是个好问题）
    - 3.5: 更新 QUESTION 与 STATEMENT 的 `TASK-SPECIFIC INSTRUCTION`，移除旧机械示例并加入直接口语/禁止元话语/自然第一人称要求
    - 3.6: 更新 `AnswerPromptBuilderTests.swift` 的系统提示词与两种任务指令断言，并校验旧机械示例不再出现

- [x] Task 4: 删除展示层第一人称前缀兜底并增加元回答/空正文过滤
    - 4.1: 从 `AnswerPresentation.swift` 删除 firstPerson 前缀常量与 `firstPersonChinese/English/containsEnglishFirstPerson`
    - 4.2: 增加 `metaCues`、`isMetaOnly(_:)`、`usableBody(_:)`、`hasUsableBody(chinese:english:)` 纯函数
    - 4.3: `hasBody` 改为 `hasUsableBody`，使 `isVisible`/`currentFinalAnswer` 不把空正文或元回答当 completed 最终答案
    - 4.4: 更新 `AnswerPresentationTests.swift`：移除旧 prefix fallback 测试，新增元回答/空正文不可见、usableBody 不改写不加前缀、单语言可用测试

- [x] Task 5: 回答管线空白问题忽略与最终正文校验
    - 5.1: `AnswerPipeline.enqueue` 在 targetEnglish 与 targetChinese 同时 trim 为空时静默返回（不创建 AIAnswer/不入队/不调用 LLM）
    - 5.2: 最终流结束后对 zh/en 做 `usableBody` 过滤，双空时按 `LLMClientError.emptyResponse` 处理（不提交 completed）
    - 5.3: `applyFinal` 与答案缓存只写入过滤后的正文；缓存命中遇到空/元回答时视为 miss（按需为 `AnswerCache` 增加最小清理能力）
    - 5.4: 在 `AnswerPipelineTests.swift` 新增 `testBlankTargetIsSilentlyIgnoredWithoutLLMCall` 与 `testMetaOnlyFinalAnswerIsNotCompletedVisible`，保持既有 completed/failed/cancelled/面试模式测试

- [x] Task 6: 协调器发布朗读进度并保持回声过滤
    - 6.1: `AutoSessionCoordinator` 新增 `private(set) var answerReadProgress: AnswerReadProgress?`
    - 6.2: `ingest(_:)` 用 `pipeline.currentFinalAnswer` + `echoProgress` 更新进度（同答案只前进不回退），并继续执行回声过滤（不显示字幕、移除 partial、不进 aggregator、不生成 AnswerJob）
    - 6.3: 新答案替换展示答案时清空旧进度；`start()`/`resetSession()` 清空进度
    - 6.4: 更新 `AutoSessionCoordinatorTests.swift`：现有回声测试增加进度断言，新增/覆盖回声仍被过滤且不产生 AnswerJob、新答案清理旧进度

- [x] Task 7: 统一字号并确保最大字号不截断
    - 7.1: `DisplayStyle.baseFontSize` 改为 英文字幕 24、中文字幕 22、英文回答 24、中文回答 22、label/status 15，更新注释
    - 7.2: `DisplaySettingsView` 更新四类文字实时预览基准字号标题（24/22/22/24，标签 15 不变）
    - 7.3: 更新 `DisplaySettingsTests.swift` 与 `AnswerPresentationTests.swift` 的基准字号、缩放矩阵、clamp 边界期望
    - 7.4: 移除 `AIAnswerColumn` 来源标签的 `lineLimit(1)`，保持正文 `.fixedSize` 换行与滚动，避免最大字号截断

- [x] Task 8: AIAnswerColumn 句子片段布局与进度自动滚屏
    - 8.1: `AIAnswerColumn` 新增 `readProgress: AnswerReadProgress? = nil`，渲染时用 `AnswerPresentation.usableBody` 过滤正文并直接显示（无 firstPerson 前缀）
    - 8.2: 中英文正文按 `AnswerSegmenter.sentences` 拆分渲染，保留 `DisplayStyle` 字号/颜色/来源标签，片段带稳定 id
    - 8.3: 用 `GeometryReader` + `PreferenceKey` 测量视口/内容高度，接入 `ScrollViewReader` 与 `AnswerAutoScrollPlan`
    - 8.4: 新答案出现重置顶部并清手动滚动状态；仅朗读进度变化触发平滑滚到当前句；内容不溢出/无回声/进度不属于当前答案不滚动
    - 8.5: 添加手动拖动检测设置 `userScrolled`，同答案期间不再自动拉回；保留手动滚动能力与 completed-only/failed 行为
    - 8.6: `SubtitleStageView` 向 `AIAnswerColumn` 传入 `readProgress: coordinator.answerReadProgress`；确认 `StagePreviewView` 默认 nil 兼容

- [x] Task 9: 补充 LLM reasoning_content 与既有行为测试
    - 9.1: 核验 `LLMRequestBuilder` thinking disabled 行为不变，测试矩阵保持
    - 9.2: 在 `LLMClientTests.swift`（或 `SSEDecoderTests.swift`）补显式测试：reasoning_content 帧不产生 delta、仅输出 content
    - 9.3: 检查 `AnswerTagParserTests`、`AnswerPipelineRetrievalTests`、`AutoSessionCoordinatorTests` 等既有测试不受字号/前缀/提示词文案变化影响并同步必要断言

- [x] Task 10: 更新静态检查脚本与 README
    - 10.1: 新建 `.comate/specs/jingyi-spoken-answer-autoscroll/verify_static.py`，覆盖提示词、AnswerPresentation、DisplayStyle、回声进度、AnswerReadingLayout、协调器/管线、AIAnswerColumn/SubtitleStageView、测试方法阈值与 README
    - 10.2: 同步更新 `jingyi-first-person-answers`、`jingyi-display-font-scale`、`jingyi-runtime-echo-guard`、`jingyi-iphone-support` 等受影响脚本的精确 token 断言
    - 10.3: 更新 `README.md`：字号 24/22、直接口语回答/无自动前缀、元回答过滤、朗读进度自动滚屏与手动滚动保护，保留 iPhone+iPad / iOS 17+ / 45/55 等说明
    - 10.4: 运行全仓全部 `verify_static.py` 并修复所有静态校验失败，确认 `FAILED=0`

- [ ] Task 11: 提交并等待 Codemagic 真实验证
    - 11.1: 检查 git diff 与状态，确认无密钥/录音/无关文件，提交并推送改动
    - 11.2: 在 `.comate/specs/jingyi-spoken-answer-autoscroll/summary.md` 记录完成内容、静态校验结果与待验证项
    - 11.3: 请用户运行 Codemagic `iOS Simulator Build and Test`（iPad + iPhone 均 `TEST SUCCEEDED`）与 `iOS Unsigned IPA`（`VERIFIED`）并回传日志，按日志继续修复
