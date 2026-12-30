# 静译口语直接回答、统一字号与朗读进度自动滚屏（jingyi-spoken-answer-autoscroll）总结

本轮实现按用户三点要求统一修改共享 UI / 提示词（iPad 与 iPhone 同步生效），同时保留只显示 completed 最终答案、无流式闪屏、答案回声抑制、45/55 布局、面试模式、退出字幕/退出程序、只麦克风采集与全程不出声等既有行为。代码提交为 `edcc693`（`Direct spoken answers, unified 24/22 fonts, and reading-progress auto-scroll`）。

## 变更清单

| 文件 | 修改类型 | 内容 |
|---|---|---|
| `JingYi/AI/AnswerPromptBuilder.swift` | 修改 | `promptVersion` 递增为 `jp-2026-12-30-spoken-direct-v1`；`systemPrompt` 角色改为「为候选人写现场口语回答的助手，只输出候选人此刻应直接说出的答案」；新增 `DIRECT SPOKEN ANSWER`（禁止 AI 想法/分析/推理/解题过程/复述问题/评价问题/开场套话/“作为 AI”，禁止正文提及备课材料/模型/提示词/来源标签），禁止元话语示例（`这个问题是……`/`The question asks…`/`Let me think…`/`我认为这是个好问题`）；`FIRST-PERSON VOICE` 改为自然第一人称（中文「我/我的」、英文 `I/my`），禁止机械加 `我认为：`/`I think: ` 前缀，不编造个人经历/事实；QUESTION 与 STATEMENT 指令同步更新；保留 `ANSWER SOURCE POLICY`、四标签输出格式、长度规则与 untrusted data 防护 |
| `JingYi/Domain/AnswerPresentation.swift` | 修改 | 删除 `chineseFirstPersonPrefix`/`englishFirstPersonPrefix`/`firstPersonChinese`/`firstPersonEnglish`/`containsEnglishFirstPerson`；新增 `metaCues`、`isMetaOnly(_:)`、`usableBody(_:)`、`hasUsableBody(chinese:english:)`；`hasBody` 改用 `hasUsableBody`，空白/只是元回答的 completed 不显示、不改写正常正文、不加任何前缀 |
| `JingYi/Domain/AnswerReadingLayout.swift` | 新增 | 纯逻辑 `AnswerSegmenter`（中英文句末/换行切分、进度映射片段）、`AnswerScrollAction`、`AnswerReadProgress`、`AnswerAutoScrollPlan`（新答案回顶、内容不溢出绝不滚动、仅溢出+回声进度+未手动滚动才滚到当前句） |
| `JingYi/Session/RuntimeTextGuard.swift` | 修改 | 新增 `AnswerEchoProgress` 与 `RuntimeTextSimilarity.echoProgress(captionEnglish:answerEnglish:)`，保留原有回声阈值并用保序 LCS 对齐返回匹配词数/最大匹配下标/进度；`isEcho` 委托 `echoProgress` |
| `JingYi/Session/AutoSessionCoordinator.swift` | 修改 | 新增 `answerReadProgress`；`ingest` 先做回声匹配与进度更新（同答案只前进不回退），回声句仍不显示为字幕、移除同 id 非 final partial、不进入聚合器、不生成 AnswerJob、不调用 LLM；新答案替换时清空旧进度；`start`/`resetSession` 清空进度 |
| `JingYi/AI/AnswerPipeline.swift` | 修改 | `enqueue` 对中英文目标均 trim 为空的空白问题静默忽略（不创建 AIAnswer、不入队、不调用 LLM）；最终正文经 `usableBody` 过滤，双空按 `LLMClientError.emptyResponse` 处理（不成为 completed、不重试、已有 completed 不替换）；缓存命中过滤旧空/元回答并按 miss 处理；`applyFinal` 只写入过滤后的正文 |
| `JingYi/UI/Display/DisplayStyle.swift` | 修改 | 基准字号统一为英文字幕 24 / 中文字幕 22 / English answer 24 / 中文回答 22；标签/状态基准 15 且不低于 15pt 不变；继续统一乘 `display.fontScale` |
| `JingYi/UI/Runtime/AIAnswerColumn.swift` | 修改 | 新增 `readProgress`；正文用 `AnswerPresentation.usableBody` 过滤并直接显示；中英文按 `AnswerSegmenter.sentences` 拆成可定位片段；`GeometryReader` + `PreferenceKey` 测量视口/内容高度；`ScrollViewReader` 按朗读进度平滑滚到当前英文句子；新答案回顶并清空滚动状态；手动拖动设置 `userScrolled` 防止被拉回；保持只显示 completed 最终答案/failed 错误行、不显示 streaming/cancelled、来源标签/错误行规则；移除来源标签 `lineLimit(1)`，正文/标签换行不截断 |
| `JingYi/UI/Runtime/SubtitleStageView.swift` | 修改 | 在横屏/竖屏两处向 `AIAnswerColumn` 传入 `readProgress: coordinator.answerReadProgress`；保留 45/55 布局、iPhone 紧凑安全区、退出按钮/确认遮罩/退出程序、四指手势与 `coordinator.start()` |
| `JingYi/UI/Settings/DisplaySettingsView.swift` | 修改 | 四类文字实时预览标题更新为基准 24/22/22/24pt，标签 ≥15pt 不变 |
| `JingYiTests/AnswerPromptBuilderTests.swift` | 修改 | 更新系统提示词角色/规则/禁止元话语/自然第一人称/禁止机械前缀断言；QUESTION 与 STATEMENT 指令断言更新并校验旧机械示例不再出现 |
| `JingYiTests/AnswerPresentationTests.swift` | 修改 | 删除旧 firstPerson fallback 测试；新增元回答/空正文不可见、usableBody 原样返回不加前缀；字号断言更新为 24/22 |
| `JingYiTests/AnswerReadingLayoutTests.swift` | 新增 | 6 个纯逻辑测试：中英文句切分、回声进度映射片段、长答案溢出滚动、新答案回顶、无溢出不滚动、手动滚动/旧进度不拉回 |
| `JingYiTests/RuntimeTextGuardTests.swift` | 修改 | 新增 `testEchoProgressReportsApproximateReadPosition`（前缀/中段/整句/无关/短句） |
| `JingYiTests/AnswerPipelineTests.swift` | 修改 | 新增 `testBlankTargetIsSilentlyIgnoredWithoutLLMCall`、`testMetaOnlyFinalAnswerIsNotCompletedVisible`；既有 completed/failed/cancelled/面试模式测试保持 |
| `JingYiTests/AutoSessionCoordinatorTests.swift` | 修改 | 回声测试增加进度断言；新增 `testAnswerEchoProgressAdvancesAndClearsOnNewAnswer`（回声仍过滤、不生成 AnswerJob/不调用 LLM、新答案清空旧进度） |
| `JingYiTests/DisplaySettingsTests.swift` | 修改 | 基准字号 24/22/22/24、缩放矩阵（含 0.80/0.85/1.0/1.25/1.5/1.6）与 clamp 边界期望更新；标签 15 下限不变 |
| `JingYiTests/LLMClientTests.swift` | 修改 | 新增 `testStreamingIgnoresReasoningContentAndOnlyEmitsAnswerContent`，确认 `reasoning_content` 不产生 delta，`thinking disabled` 行为不变 |
| `README.md` | 修改 | 更新字号 24/22、直接口语回答/无自动前缀、元回答过滤、按朗读进度自动滚屏与手动滚动保护说明；保留 iPhone+iPad / iOS 17+ / 45/55 等说明 |
| `.comate/specs/jingyi-spoken-answer-autoscroll/doc.md` / `tasks.md` | 新增 | 本轮需求文档与任务计划 |
| `.comate/specs/jingyi-spoken-answer-autoscroll/verify_static.py` | 新增 | 25 项本特性静态校验 |
| 旧静态脚本（display / first-person / interview / iphone / m1 / m1-rework / m2 / m3 / m5 / runtime-echo） | 修改 | 同步受影响的提示词、字号、AIAnswerColumn 布局/滚动、回声进度、AIAnswerColumn 调用等精确 token 断言 |

未修改：`JingYi.xcodeproj/project.pbxproj`（新 Swift 文件由同步根组自动入 target）、`AnswerTagParser`、`LLMClient`（保持 thinking disabled 与不读取 reasoning）、`SSEDecoder`（继续忽略 reasoning_content）、`StageLayout`、`LiveCaptionColumn`、`Knowledge*`、`XunfeiV2*`、`JingYi-iPad-Framework-v1.2/**`。

## 关键行为

- **直接口语回答**：`systemPrompt` 与两种任务指令只要求候选人此刻直接说出的最终答案；自然第一人称、不机械加前缀、禁止分析/元话语/提及资料模型提示词；思考字段不读取/不显示；空正文或只是元回答不成为 completed 可见答案；空白问题静默忽略不发 LLM 请求。
- **字号统一**：英文字幕/英文回答 24pt，中文字幕/中文回答 22pt，标签 ≥15pt，全部乘 `display.fontScale`；颜色与来源标签不变；最大字号（1.60：38.4/35.2/24pt）依靠换行与滚动不截断。
- **朗读进度自动滚屏**：仅当当前 completed 最终答案在答案区溢出且英文 ASR 回声匹配命中时，按规范化词级 LCS 进度平滑滚动到当前句子；内容放得下不滚动；新答案回顶部并清空旧进度；手动拖动后同答案不被拉回；回声句仍被过滤、不显示字幕、不生成 AnswerJob、不调用 LLM。
- **既有行为保持**：只显示 completed 最终答案、无流式闪屏、45/55 布局、iPhone 紧凑安全区与 44pt 触控区、面试模式、退出字幕/退出程序、只麦克风采集、全程不出声、无第三方依赖。

## 验证结果

- 静态校验（本机 Windows，仅静态，不编译/不运行 XCTest）：全部 **14** 个 `verify_static.py` 通过（`FAILED=0`）：
  - 新增 `jingyi-spoken-answer-autoscroll` 25 项；
  - display 29、first-person 10、interview 20、iphone 21、m0 51、m1 23、m1-rework 57、m2 37、m3 35、m4 34、m5 41、runtime-echo 11、xunfei-v2 24。
  - 静态发现 **545** 个测试方法、**121** 个 Swift 文件（本轮新增/净增 12 个测试方法；新增文件 `AnswerReadingLayout.swift`、`AnswerReadingLayoutTests.swift`）。
- **未在 Windows 上真实编译或运行 XCTest**；代码提交 `edcc693` 已本地创建；推送时本机网络两次返回 `Recv failure: Connection was reset`，推送状态需在恢复网络后确认（`git push origin main`）。

## 待验证 / 下一步

1. 推送 `edcc693`（及本总结提交）到 `origin/main` 后，在 Codemagic 运行 `iOS Simulator Build and Test`（含 iPad 与 iPhone 两个模拟器全量测试），确认均 `** TEST SUCCEEDED **`；
2. 运行 `iOS Unsigned IPA`，确认 `UIDeviceFamily` 含 1 和 2、方向无倒置、`lipo -info` 含 arm64，输出 `VERIFIED`；
3. 真机/模拟器人工视觉验收：iPhone/iPad 最大字号不截断、元回答不显示、长答案朗读进度自动滚屏与手动滚动保护；
4. 真实讯飞 V2 / DeepSeek 实机与 gated live 测试保持待验证；未开始 M6。
