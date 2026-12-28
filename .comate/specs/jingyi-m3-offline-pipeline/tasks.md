# 静译 iPad · M3 离线阶段（回答队列/管线、LLMClient、聚合器接入、AIAnswerColumn、Mock 演示链）任务计划

- [✓] Task 1: 实现 OpenAI 兼容流式 LLMClient（真实 SSE 解析）
    - 1.1: 新建 `JingYi/AI/LLMClient.swift`，定义 `LLMConfiguration`（默认 `https://api.deepseek.com` / `deepseek-chat` / temperature 0.2 / maxTokens 800 / allowInsecureHTTP false；`redactedDescription` 不含 apiKey）
    - 1.2: 定义 `LLMChatRequest`（CodingKeys `max_tokens`、`stream: true`）与 `LLMRequestBuilder.makeRequest`（POST、Bearer/Content-Type/Accept 头、`timeoutInterval` 60、资源超时常量 600、复用 `LLMURLNormalizer`）
    - 1.3: 定义 `LLMClientError`（configuration/authentication/insufficientBalance/notFound/rateLimited/server/transport/invalidResponse/streamError/emptyResponse/cancelled）、`isRetryable`、`isConfigurationPause`、中文 `userMessage`、`mapHTTPStatus`、`mapTransportError`
    - 1.4: 定义 `LLMClient` 协议与 `OpenAICompatibleLLMClient`：`URLSession.bytes(for:)` + `bytes.lines` 喂 `SSEDecoder`；非 2xx 读取 ≤64KB 错误体后只映射状态码；`[DONE]`/无 `[DONE]` EOF/非流式 JSON/SSE 错误帧处理；取消与 `onTermination` 清理；不把响应体/密钥写入错误或日志

- [✓] Task 2: 实现 MockLLMClient（仅 DEBUG/测试）
    - 2.1: 新建 `JingYi/AI/MockLLMClient.swift`（整文件 `#if DEBUG` 包裹），实现 `LLMClient` 协议
    - 2.2: 实现 `scriptedAnswer(for:)`：问句无候选 → general（睡眠示例）；问句含 `[P1]` + mitosis → prepared；问句含 `[P1]` + ATP → mixed；陈述 → general 要点解释；全部带 `<use>…</use><sources>…</sources><zh>…</zh><en>…</en>`
    - 2.3: 实现分块流式（默认 5 字符、可注入 chunkSize/chunkDelay/sleep、`onTermination` 取消）、`requests` 线程安全记录、`Mode.automatic/.fixed`

- [✓] Task 3: 实现 AnswerJobQueue 与 AnswerPresentation 纯逻辑
    - 3.1: 新建 `JingYi/AI/AnswerJobQueue.swift`：`AnswerJob`（id/kind/targetEnglish/targetChinese/context/anchorCaptionIDs/createdAt）
    - 3.2: 实现 `AnswerJobQueue`：`maxPendingStatements = 2`；`enqueue` 返回被丢弃的最旧 statement（question 永不丢）；`dequeue` question 优先、同类 FIFO；`removeAll`、`removePendingStatements`；计数属性
    - 3.3: 新建 `JingYi/Domain/AnswerPresentation.swift`：`sourceLabel`（`备课资料` / `备课资料 + AI 补充` / `AI 综合回答`；prepared/mixed 附 ` · 标题`；general 不附标题；nil 返回 nil）、`pausedSuffix`（仅 cancelled 且有正文 → `（已暂停）`）、`errorText`（仅 failed）、`isVisible`（queued 不显示；空正文 cancelled 不显示）、`hasBody`

- [✓] Task 4: 实现 AnswerPipeline（单 worker、重试、取消/暂停）
    - 4.1: 新建 `JingYi/AI/AnswerPipeline.swift`：`@MainActor @Observable`，注入 `client`/`candidatesProvider`/`retryDelay`/`sleep`，`answers`（最多 50）、`visibleAnswers`（过滤后最多 3）、`runningJobID`、`pausedErrorMessage`、`pendingJobCount`、`isWorking`
    - 4.2: 实现 `enqueue`：创建 `.queued` AIAnswer、入队、把被裁剪 statement 标 `.cancelled`、按需启动 worker；`workerTask` + `workerGeneration` 保证单 worker 且旧 worker 不覆盖新状态
    - 4.3: 实现 `run(job)`：暂停态快速失败；`candidatesProvider` → `AnswerPromptBuilder.build` → `client.stream` → 逐 delta `AnswerTagParser.ingest` → `applyPartial`（mode 非 nil 才覆盖）→ `finish(validSourceIDs:titles:)` → 空回答 `.failed("AI 返回了空回答")` → `applyFinal`
    - 4.4: 实现错误路径：可重试错误（429/5xx/transport）先 `.failed("AI 回答暂时不可用，正在重试…")` 保留正文，等待（1s + 0–20% 抖动，可注入 0）后 `clearBody` 复用同 id 重试一次；401/403/402/404/配置错误不重试、置 `pausedErrorMessage`、清空未开始陈述并标 `.cancelled`；取消保留正文标 `.cancelled`
    - 4.5: 实现 `cancelAllForSuspend`（取消未开始与当前 streaming、保留正文、清队列）与 `reset`、`resumeAfterConfigurationFix`

- [✓] Task 5: 实现 AutoSessionCoordinator 并接入 ParagraphAggregator 与 Pipeline
    - 5.1: 新建 `JingYi/Session/AutoSessionCoordinator.swift`：`@MainActor @Observable`，持有 engine、pipeline、aggregator（`onProposal` 同步回调）、eventTask；`captions`（最多 50）、`visibleCaptions`（最近 3）、`answers`、`visibleAnswers`、`connectionState`、`runtimeNotice`、`isRunning`、`isSuspended`、`isDemo`
    - 5.2: 实现 `start`（清空本次 captions/aggregator/pipeline、启动事件循环、`engine.connect()`；失败 → `.failed("字幕连接失败")`）、`stop`、`resetSession`
    - 5.3: 实现同步字幕处理：`handle(_:)` / `ingest(_:)` upsert、final 不可变、final 首次才 `aggregator.ingest`；`handle(proposal)` 从 captions 解析 context → 创建 `AnswerJob` → `pipeline.enqueue`；字幕路径不得出现 `await`
    - 5.4: 实现 `suspendForBackground`（聚合器 `suspend` + pipeline `cancelAllForSuspend` + `engine.finish`，保留已显示内容）与 `resumeIfNeeded`（自动重连，不重放旧任务）

- [✓] Task 6: 实现 LiveCaptionColumn / AIAnswerColumn 双栏舞台并接入 RootView
    - 6.1: 新建 `JingYi/UI/Runtime/LiveCaptionColumn.swift`：最近 3 条字幕、英文在上中文在下、旧句 0.6 透明度、`fixedSize` 自动换行不截断、无 `lineLimit`、不可手动滚动、更新/数量/scale 变化自动滚底、无控件
    - 6.2: 新建 `JingYi/UI/Runtime/AIAnswerColumn.swift`：最近 3 条可见回答；来源标签（单行截断）+ `（已暂停）` 小字 + 中文回答/English answer（`fixedSize` 自动换行、无 `lineLimit`）+ 错误行；复用 `DisplayStyle.font(for: .chineseAnswer / .englishAnswer / .label / .status, scale:)`；回答变化/scale 变化自动滚底；无控件
    - 6.3: 修改 `JingYi/UI/Runtime/SubtitleStageView.swift`：改为 `coordinator: AutoSessionCoordinator` + `displaySettings: DisplaySettingsStore`；横屏 HStack 60/40、竖屏 VStack 55/45、1pt 8% 分隔线；保留 `演示模式`、`runtimeNotice`、`.statusBarHidden(true)`、`.persistentSystemOverlays(.hidden)`、`.task` 启动、无任何按钮/输入/导航
    - 6.4: 修改 `JingYi/App/RootView.swift`：DEBUG 用 `AutoSessionCoordinator(engine: MockTranslationEngine(stepDelay: 0.45, simulateReconnect: true), llmClient: MockLLMClient(), isDemo: true)` + `SubtitleStageView(coordinator:displaySettings:)`；保留 `-showDisplaySettings` 与 Release 占位
    - 6.5: 删除 `JingYi/UI/Runtime/SubtitleStageModel.swift`（被协调器取代）

- [✓] Task 7: 编写 M3 单元测试并移植 M2 舞台测试
    - 7.1: 新建 `JingYiTests/AnswerJobQueueTests.swift`：question 优先、同类 FIFO、statement 最多 2 丢最旧、question 永不丢、空 dequeue、removeAll、removePendingStatements
    - 7.2: 新建 `JingYiTests/LLMClientTests.swift`：请求 URL/头/体/超时、非法 baseURL、HTTP 状态映射、重试/暂停矩阵、中文提示不含服务端原文/密钥、transport 映射、URLProtocol 桩（SSE 增量、401 不泄漏、429、非流式 JSON、SSE 错误帧）
    - 7.3: 新建 `JingYiTests/AnswerPipelineTests.swift`（测试内 `FakeLLMClient` + `AsyncGate`）：入队/完成、question 不抢占且之后先于 statement、单 worker 并发数恒为 1、statement 裁剪与取消、可重试重试一次同 id 清空正文、401 不重试并暂停快速失败与恢复、空回答失败、取消保留正文/不重放/新任务可执行、可见性最多 3、候选进 prompt 与 sourceTitles、流式部分更新
    - 7.4: 新建 `JingYiTests/MockLLMClientTests.swift`（`#if DEBUG`）：三种标签输出、分块重组、请求记录、与 `AnswerTagParser` 联调
    - 7.5: 新建 `JingYiTests/AnswerPresentationTests.swift`：标签/来源标题/`（已暂停）`/错误行/可见性/回答列字号角色（26/25/15 起）× 0.85/1.25/1.5
    - 7.6: 新建 `JingYiTests/AutoSessionCoordinatorTests.swift`：移植 7 个舞台测试（同名方法）；新增问句同步建任务不等待 AI、陈述 2.2s 后建任务、强制成段、重复 final 去重、问句 context 含 pending、后台取消保留正文/恢复不重放、AI 失败不影响字幕、Mock 引擎 + MockLLMClient 完整演示链；删除 `JingYiTests/SubtitleStageModelTests.swift`

- [✓] Task 8: 静态校验（新增 M3 脚本并适配既有脚本）并全部跑通
    - 8.1: 新建 `.comate/specs/jingyi-m3-offline-pipeline/verify_static.py`：文件/删除文件、结构扫描、import/无声/密钥审计、`URLSession` 仅允许 `LLMClient.swift`、禁止 WebSocket/真实讯飞引擎、MockLLMClient 严格 `#if DEBUG`、队列/pipeline/协调器/展示/两列 UI/舞台/RootView 断言、测试方法存在与总数（≥300）
    - 8.2: 更新 M0/M1/rework/M2/display 既有静态脚本：`URLSession` 白名单仅 `JingYi/AI/LLMClient.swift`；舞台/列/RootView/协调器新断言；继续禁止 Speech/WebSocket/播放/TTS/真实密钥
    - 8.3: 运行全部 6 个静态校验脚本，确认 0 失败并记录各项通过数与测试方法总数

- [✓] Task 9: 更新 README 与编写 summary.md
    - 9.1: 更新 `README.md`：M3 离线状态、功能与文件树、Mac 验证步骤（Mock 演示链）、测试总数、静态校验项数、验证矩阵、待验证清单（真实 DeepSeek 测试连接/真实讯飞/真机音频/人工视觉验收/M4–M6 保持待验证）
    - 9.2: 编写 `.comate/specs/jingyi-m3-offline-pipeline/summary.md`，如实记录修改文件、静态校验结果、未验证项与 Codemagic 状态

- [✓] Task 10: 提交推送并等待 Codemagic 新构建结果
    - 10.1: 提交 M3 离线改动并推送一次到 `main`；不修改 `.github/workflows/ios-test.yml` 与 `codemagic.yaml`，不轮询
    - 10.2: 获取用户提供的 Codemagic 新构建日志，确认构建通过、全部测试通过（含新增测试）并出现 `TEST SUCCEEDED`，把实际结果与日志计数写入 README/summary；若日志暴露失败则修复后重跑静态校验并再推送一次（`b3681d8` 首次构建：测试 target 因 `MockLLMClientTests.swift:150/171` `for await` 未写 `try await` 编译失败，已修复；`f161152` 第二次构建：编译通过、测试运行、2 个失败——`LLMClientTests.testStreamingSSEWithStubProtocol` 多事件 SSE 空行丢失、`MockLLMClientTests.testScriptedAnswerCoversPreparedMixedAndGeneral` 候选关键词误判——均已修复并加静态断言；`9fac131` 第三次构建日志 `** TEST SUCCEEDED **`（2026-12-28 01:12:59，`Testing started completed` 55.008 秒；粘贴片段未含 `Executed` 计数行，静态发现 325 个测试方法），已写入 README 与本 summary）
