# 静译 iPad · M3 离线阶段（回答队列/管线、LLMClient、聚合器接入、AIAnswerColumn、Mock 演示链）总结

日期：2026-12-27（第三次 Codemagic 构建结果确认于 2026-12-28）
范围：用户指定的 M3 离线阶段；**不接真实讯飞、不接真实 DeepSeek（无真实 Key）、不做 M4 检索/备课优先、不做 M5 设置/Keychain、不做真机验收**；不把 M1/M2 真机或真实接口项标为通过。
前置事实：`fb41bfc` 的 Codemagic 构建已确认 `** TEST SUCCEEDED **`（字号功能自动化验证通过，人工视觉验收仍为待验证）；M3 开始前 HEAD 为 `a029457`，测试方法 268、Swift 文件 51。

## 1. 实现内容

| 文件 | 类型 | 内容 |
|---|---|---|
| `JingYi/AI/LLMClient.swift` | 新增 | `LLMConfiguration`（默认 `https://api.deepseek.com` / `deepseek-flash`（后续按 2026-12-27 官方文档由 `deepseek-chat` 更新，另预留 `proModel = "deepseek-v4-pro"`）/ temperature 0.2 / maxTokens 800 / `allowInsecureHTTP=false`；`redactedDescription` 不含 apiKey）、`LLMChatRequest`（`max_tokens`、`stream: true`）、`LLMClientError`（configuration/authentication/insufficientBalance/notFound/rateLimited/server/transport/invalidResponse/streamError/emptyResponse/cancelled；`isRetryable`、`isConfigurationPause`、中文 `userMessage`、`mapHTTPStatus`、`mapConfigurationError`、`mapTransportError`）、`LLMRequestBuilder`（POST `/chat/completions`、Bearer/Content-Type/Accept、请求超时 60s、资源超时 600s、错误体上限 64KB）、`LLMClient` 协议、`OpenAICompatibleLLMClient`（`URLSession.bytes(for:)` 逐字节按 CR/LF/CRLF 切行并保留空行喂 `SSEDecoder`；`[DONE]`/无 `[DONE]` EOF/非流式 JSON/SSE 错误帧；非 2xx 只映射状态码） |
| `JingYi/AI/MockLLMClient.swift` | 新增（整文件 `#if DEBUG`） | `MockLLMClient`：`scriptedAnswer(for:)` 覆盖 prepared（目标含 mitosis/meiosis + 候选）/ mixed（目标含 ATP + 候选）/ general（问句睡眠示例、陈述要点）；`targetEnglish(in:)` 只取 `ENGLISH TRANSCRIPT:` 下一行做关键词判断，避免候选资料关键词误触发；分块流式（默认 5 字符、可注入 chunkSize/chunkDelay/sleep、`onTermination` 取消）；`requests` 线程安全记录；`Mode.automatic/.fixed`；`chunked` 纯函数 |
| `JingYi/AI/AnswerJobQueue.swift` | 新增 | `AnswerJob`（id/kind/targetEnglish/targetChinese/context/anchorCaptionIDs/createdAt）；`AnswerJobQueue`：`maxPendingStatements = 2`、`enqueue` 返回被丢弃的最旧 statement（question 永不丢）、`dequeue` question 优先/同类 FIFO、`removeAll`、`removePendingStatements` |
| `JingYi/AI/AnswerPipeline.swift` | 新增 | `@MainActor @Observable`：单 worker（`workerTask` + `workerGeneration`）、`answers`（最多 50）、`visibleAnswers`（过滤后最多 3）、`enqueue`（同步建 `.queued` 回答、裁剪旧 statement 标 `.cancelled`）、`run`（`candidatesProvider` → `AnswerPromptBuilder.build` → `client.stream` → `AnswerTagParser.ingest` → `applyPartial` → `finish(validSourceIDs:titles:)` → `applyFinal`；空回答 `.failed("AI 返回了空回答")`）、可重试错误重试一次（先标「AI 回答暂时不可用，正在重试…」保留正文 → `clearBody` 复用同 id → 1s + 0–20% 抖动等待）、401/403/402/404/配置错误置 `pausedErrorMessage` 并清空未开始陈述、后续任务快速失败、`cancelAllForSuspend` 保留正文、`reset`、`resumeAfterConfigurationFix`；全局 `defaultAnswerPipelineSleep` |
| `JingYi/Domain/AnswerPresentation.swift` | 新增 | 纯函数：`sourceLabel`（`备课资料` / `备课资料 + AI 补充` / `AI 综合回答`；prepared/mixed 附 ` · 标题`；general 不附标题；nil 返回 nil）、`pausedSuffix`（仅 cancelled 且有正文 → `（已暂停）`）、`errorText`（仅 failed）、`isVisible`（queued 不显示；空正文 cancelled 不显示）、`hasBody` |
| `JingYi/Session/AutoSessionCoordinator.swift` | 新增 | `@MainActor @Observable` 取代 `SubtitleStageModel`：`captions`（最多 50、`visibleCaptions` 最近 3）、`answers`/`visibleAnswers`、`connectionState`/`runtimeNotice`、`isRunning`/`isSuspended`/`isDemo`；`start`/`stop`/`suspendForBackground`（`aggregator.suspend()` + `pipeline.cancelAllForSuspend()` + `await engine.finish()`）/`resumeIfNeeded`（`await engine.connect()`，不重放）/`resetSession`；`handle(_:)` / `ingest(_:)` 同步 upsert、final 不可变且仅首次 `aggregator.ingest`；`onProposal` 同步解析 context → `AnswerJob` → `pipeline.enqueue` |
| `JingYi/UI/Runtime/LiveCaptionColumn.swift` | 新增 | 字幕列：最近 3 条、英文在上中文在下、旧句 0.6 透明度、`fixedSize` 自动换行不截断、无 `lineLimit`、`.scrollDisabled(true)`、更新/数量/scale 变化自动滚底、无控件 |
| `JingYi/UI/Runtime/AIAnswerColumn.swift` | 新增 | 回答列：最近 3 条可见回答；来源标签（单行截断）+ `（已暂停）` 小字 + 中文回答/English answer（`fixedSize`、无 `lineLimit`）+ 错误行；`DisplayStyle.font(for: .chineseAnswer / .englishAnswer / .label / .status, scale:)`；回答/scale 变化自动滚底；无控件 |
| `JingYi/UI/Runtime/SubtitleStageView.swift` | 修改 | 改为 `coordinator: AutoSessionCoordinator` + `displaySettings: DisplaySettingsStore`；`GeometryReader` 横屏 HStack 60/40、竖屏 VStack 55/45、1pt 8% 分隔线；保留 `演示模式`、`runtimeNotice`、隐藏系统 UI、`.task` 启动；无控件 |
| `JingYi/UI/Runtime/SubtitleStageModel.swift` | 删除 | 被 `AutoSessionCoordinator` 取代 |
| `JingYi/App/RootView.swift` | 修改 | DEBUG 演示改为 `AutoSessionCoordinator(engine: MockTranslationEngine(stepDelay: 0.45, simulateReconnect: true), llmClient: MockLLMClient(), isDemo: true)` + `SubtitleStageView(coordinator:displaySettings:)`；保留 `-showDisplaySettings` 与 Release 占位 |
| `JingYiTests/SubtitleStageModelTests.swift` | 删除 | 7 个测试同名移植到 `AutoSessionCoordinatorTests` |
| `JingYiTests/AutoSessionCoordinatorTests.swift` | 新增（16） | 移植 7 个舞台测试 + 问句同步建任务不等待 AI、陈述 2.2s 后建任务、maxParagraphChars/maxParagraphDuration 强制成段、重复 final 去重、问句 context 含 pending、后台取消保留正文/恢复不重放、AI 失败不影响字幕、Mock 引擎 + MockLLMClient 完整演示链（`#if DEBUG`） |
| `JingYiTests/AnswerJobQueueTests.swift` | 新增（7） | question 优先、同类 FIFO、statement 最多 2 丢最旧、question 永不丢、空 dequeue、removeAll、removePendingStatements |
| `JingYiTests/LLMClientTests.swift` | 新增（15） | 请求 URL/头/体/超时、非法 baseURL、配置默认与脱敏描述、HTTP 状态映射、重试/暂停矩阵、中文提示不泄漏、transport 映射、配置错误映射、`URLProtocol` 桩（SSE 增量、401 不泄漏、429、非流式 JSON、SSE 错误帧、无 `[DONE]` EOF、传输失败） |
| `JingYiTests/AnswerPipelineTests.swift` | 新增（15） | 同步入队 `.queued` 与完成、question 不抢占且随后优先、question 跳过 pending statement、statement 裁剪取消、question 永不丢、单 worker `maxActiveCount == 1`、429 重试一次复用同 id 清空正文、500 两次失败、401 不重试暂停快速失败与恢复、401 丢弃 pending statement、空回答失败、取消保留正文/不重放/新任务可执行、可见回答最近 3、候选进 prompt 与 sourceTitles、流式部分更新 |
| `JingYiTests/MockLLMClientTests.swift` | 新增（5，`#if DEBUG`） | 三种标签预置输出、分块流式重组与请求记录、fixed 模式、chunked 纯函数、与 `AnswerTagParser` 联调 |
| `JingYiTests/AnswerPresentationTests.swift` | 新增（6） | 标签映射、来源标题仅 prepared/mixed、`（已暂停）`、错误行、可见性、回答列字号角色 × 0.85/1.25/1.5 |
| `JingYiTests/Helpers/LLMTestDoubles.swift` | 新增 | `AsyncGate`、`FakeLLMStep`、`FakeLLMClient`（脚本步骤/请求记录/最大并发）、`waitUntilCondition` |
| `.comate/specs/jingyi-m3-offline-pipeline/*` | 新增 | 本 doc / tasks / summary / verify_static.py |
| 既有静态脚本（M0/M1/rework/M2/display） | 修改 | 允许 `URLSession` 仅出现在 `JingYi/AI/LLMClient.swift`；适配 `AutoSessionCoordinator`/`LiveCaptionColumn`/`AIAnswerColumn`/新 RootView；继续禁止 Speech/WebSocket/播放/TTS/真实密钥 |
| `README.md` | 修改 | M3 状态、文件树、Mac 验证（双栏 Mock 演示链）、测试总数 325、静态校验 6 个脚本、验证矩阵、待验证清单、里程碑表 |

## 2. 关键行为

- 字幕事件处理（upsert、final 不可变、`aggregator.ingest`、`onProposal` → `pipeline.enqueue`）全部同步，不 `await` AI；测试 `testQuestionFinalSynchronouslyCreatesQueuedJobWithoutAwaitingAI` 断言同步调用后已有 `.queued` 回答且 LLM 请求数为 0。
- 队列：question 优先于 statement、同类 FIFO、不抢占当前 streaming；pending statement 最多 2（丢最旧并标 `.cancelled`，空正文不显示）；question 永不丢。
- 单 worker：`workerTask` + `workerGeneration`，`FakeLLMClient.maxActiveCount == 1` 断言并发恒为 1；被取消的旧 worker 不覆盖新 worker 状态。
- 重试：429/5xx/transport 首次失败先标「AI 回答暂时不可用，正在重试…」并保留已显示正文，等待（1s + 0–20% 抖动，可注入）后 `clearBody` 并复用同一 `AIAnswer.id` 重试一次；第二次失败标映射后的中文提示。401/403/402/404/配置错误不重试，置 `pausedErrorMessage`、清空未开始陈述，后续任务快速失败且不再发请求，`resumeAfterConfigurationFix()` 恢复。
- 切后台：`suspendForBackground()` 幂等，取消聚合器计时/pending、pipeline 未开始与当前 streaming；已显示正文保留并标 `.cancelled`，UI 显示 `（已暂停）`；空正文 cancelled 不显示；`resumeIfNeeded()` 自动重连且不重放旧任务，新字幕继续回答。
- LLMClient：真实 SSE 解析复用 `SSEDecoder`；非 2xx 读取 ≤64KB 错误体但不放入错误/UI/日志（`.streamError` 也只保留通用中文提示，丢弃服务端原文）；`URLSession` 仅存在于 `LLMClient.swift`。
- 来源标签：`mode == nil` 不显示；`general` 恒为 `AI 综合回答` 且不附标题；`prepared`/`mixed` 可附首个来源标题（` · 标题`）；`（已暂停）` 仅 cancelled 且有正文；失败显示简短错误行；UI 不出现任何协议标签。
- 字号：字幕列与回答列均通过 `DisplayStyle.font(for:scale:)` 使用 `DisplaySettingsStore.fontScale`（英文原文 30 / 中文翻译 32 / 中文回答 26 / English answer 25 / 标签与状态 ≥15pt）；字号变化两栏自动滚底。

## 3. 实际运行的静态校验（Windows）

| 命令 | 结果 |
|---|---|
| `python .comate/specs/jingyi-m3-offline-pipeline/verify_static.py` | **33 passed, 0 failed**；325 个测试方法、64 个 Swift 文件；退出码 0 |
| `python .comate/specs/jingyi-m2-offline-stage/verify_static.py` | **34 passed, 0 failed**；退出码 0 |
| `python .comate/specs/jingyi-display-font-scale/verify_static.py` | **28 passed, 0 failed**；退出码 0 |
| `python .comate/specs/jingyi-m1-rework/verify_static.py` | **57 passed, 0 failed**；退出码 0 |
| `python .comate/specs/jingyi-m1-pure-logic/verify_static.py` | **22 passed, 0 failed**；退出码 0 |
| `python .comate/specs/jingyi-m0-skeleton/verify_static.py` | **50 passed, 0 failed**；退出码 0 |

测试方法总数 325 = 原 268 + 新增 64 - 删除旧 `SubtitleStageModelTests` 7。静态校验不等同于编译/XCTest 实跑。

## 4. 与 doc.md 的差异说明

- `LLMClientError` 增加 `mapConfigurationError(_:)`：把 `LLMConfigurationError` 映射为非重试、进入配置暂停态的 `.configuration`（原 doc 只写了 transport 映射）。
- `.streamError` 不保留服务端 message（统一「AI 服务返回错误」），避免任何响应原文进入 UI/错误；`LLMClientTests` 断言不泄漏。
- 默认重试等待改为全局 `defaultAnswerPipelineSleep`（避免 `@MainActor` 类型静态属性在默认参数中的隔离风险）。
- `MockLLMClient` 测试新增 `testConfigurationErrorMappingIsNonRetryableAndPauses`（LLMClientTests）后 LLMClient 测试为 15 个；总计新增 64 个测试。
- 第二次 Codemagic 构建后修正：`OpenAICompatibleLLMClient` 不再使用 `AsyncLineSequence`（多事件 SSE 的空行未被保留，导致事件无法按空行派发），改为对 `URLSession.AsyncBytes` 逐字节按 CR/LF/CRLF 切行并保留空行、每行补 `\n` 喂 `SSEDecoder`；`MockLLMClient` 的关键词判断改为只看目标英文（`targetEnglish(in:)`）；`LLMClientTests.testStreamingSSEWithStubProtocol` 不再在 `URLProtocol` 桩请求上断言 Authorization/Accept（请求构造测试已覆盖），`testStubProtocolEOFWithoutDoneCompletesWithBody` 改为两事件 SSE 固件。

## 5. 提交与 Codemagic 验证状态

- 状态文档与 M3 实现一起提交并推送一次到 `main`（`78b27e6`）；随后服务商默认配置更新提交 `b3681d8` 也已推送（`main == origin/main`）；未修改 `.github/workflows/ios-test.yml` 与 `codemagic.yaml`，未轮询。
- **`b3681d8`（含 M3）首次 Codemagic 构建实际结果（用户提供日志，2026-12-27 16:18 UTC / 2026-12-28 北京时间）**：环境为 Xcode 16.4 + iPad Pro 11-inch (M4) 模拟器；App target 编译通过；`JingYiTests` 仅 `MockLLMClientTests.swift:150/171` 报 `error: call can throw, but the error is not handled`（`for await` 遍历 `AsyncThrowingStream<String, Error>` 未写 `try await`，测试函数 `testMockOutputFlowsThroughAnswerTagParser` 未标 `throws`），测试未运行，日志 `** TEST FAILED **`、`Step 4 script 'Run unit tests' exited with status code 65`。
- **修复**：测试函数改为 `async throws`，两处循环改为 `for try await chunk in ...`（commit `f161152`）；`verify_static.py` 增加 1 项防回归断言（要求 `async throws` + `for try await` 且不存在 `for await chunk in`），M3 静态校验 33/34/28/57/22/50 全部通过。
- **`f161152` 第二次 Codemagic 构建实际结果（用户提供日志，2026-12-27 16:27 UTC）**：环境为 Xcode 16.4 + iPad Pro 11-inch (M4) 模拟器；构建通过、测试实际运行；325 个测试中 2 个失败（日志 `** TEST FAILED **`、退出码 65；粘贴日志未含 `Executed` 汇总行）：① `LLMClientTests.testStreamingSSEWithStubProtocol`（`AsyncLineSequence` 未保留 SSE 空行，多事件 SSE 被合并，`[DONE]` 前无 delta）；② `MockLLMClientTests.testScriptedAnswerCoversPreparedMixedAndGeneral`（`scriptedAnswer` 在整段 user prompt 中匹配关键词，候选资料含 mitosis 使 ATP 问句误判为 prepared）。
- **第二次修复**：`OpenAICompatibleLLMClient` 改为逐字节 CR/LF/CRLF 切行并保留空行喂 `SSEDecoder`；`MockLLMClient` 新增 `targetEnglish(in:)` 仅对目标英文匹配关键词；EOF 测试改为两事件固件；M3 静态校验同步断言（M3 33 项，全部通过）。
- **`9fac131` 第三次 Codemagic 构建实际结果（用户提供日志片段，2026-12-28 01:12:59）**：环境为 Xcode 16.4 + iPad Pro 11-inch (M4) 模拟器；日志显示 `Testing started completed`（55.008 秒）与 **`** TEST SUCCEEDED **`**，构建与测试运行完成。粘贴片段只含尾部结果行，未包含 `Executed … tests` 计数行，因此测试计数未在日志中直接看到（静态发现 325 个测试方法）。**M3 离线阶段已完成真实编译与全量单测**；真实 DeepSeek 接口/Key、真实讯飞 V2.0、真机音频、人工视觉验收仍为待验证。

## 6. 未验证项

| 项目 | 状态 |
|---|---|
| Codemagic 新构建（`9fac131`，修复多事件 SSE 空行与 Mock 关键词误判后，含 M3 与默认模型改动） | **已确认 `** TEST SUCCEEDED **`**（2026-12-28 01:12:59 用户提供日志片段；粘贴片段未含 `Executed … tests` 计数行，静态发现 325 个测试方法） |
| Xcode 16.4 编译 M3 新增 Swift 代码（`URLSession.bytes(for:)` 逐字节切行、`@Observable` pipeline/coordinator、`AsyncGate`/`FakeLLMClient`、`URLProtocol` 桩测试、SwiftUI 双栏 `GeometryReader` 布局） | **已通过**（`f161152` 编译通过、`9fac131` 构建与测试 `TEST SUCCEEDED`） |
| 真实 DeepSeek（或 OpenAI 兼容服务）流式接口、测试连接、401/402/429 真实行为 | **待验证**（无真实 Key；本轮只用 `URLProtocol` 桩测试真实客户端） |
| 真实备课检索与 `prepared`/`mixed` 来源标题映射（M3 `candidatesProvider` 默认为空，所有回答为 `AI 综合回答`） | M4 实现后验证（当前仅 Mock/单元测试覆盖三种标签） |
| 双栏舞台、回答列（来源标签/`（已暂停）`/错误行/字号缩放/自动换行/滚底）、设置页的模拟器人工视觉验收 | **待验证**（未做人工验收） |
| 真机音频采集（麦克风权限、`AVAudioConverter`、中断/路由/切后台） | **待验证**（保持） |
| 真实讯飞同声传译接口与参数/响应字段/`sentenceKey` 映射 | **待验证**（保持） |
| M4（备课检索/BM25/NLEmbedding/RRF）/ M5（设置/Keychain/生命周期接入）/ M6（真机验收） | 未开始 |
