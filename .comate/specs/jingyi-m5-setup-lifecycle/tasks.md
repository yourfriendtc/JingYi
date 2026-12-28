# 静译 iPad · M5 设置向导、Keychain、配置持久化、测试连接与全生命周期任务计划

- [x] Task 1: 实现 `KeychainStore` 与测试替身
    - 1.1: 新建 `JingYi/Config/KeychainStore.swift`：`KeychainAccount`（`xunfei.appId`/`xunfei.apiKey`/`xunfei.apiSecret`/`llm.apiKey`）、`KeychainError`（仅状态码/中文简述，不含值）、`XunfeiCredentials`（`isComplete`）、`KeychainBackend` 协议、`SecurityKeychainBackend`（`kSecClassGenericPassword`、service `com.jingyi.ipad`、`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`、读取区分 `errSecItemNotFound`、写入 `SecItemUpdate`→未找到 `SecItemAdd`、删除 `errSecItemNotFound` 成功、不设置 `kSecAttrSynchronizable`）
    - 1.2: `KeychainStore` 封装：`read`/`save`/`delete`/`deleteAll`/`hasAnyCredentials`/`loadXunfeiCredentials`/`saveXunfeiCredentials`/`loadLLMAPIKey`/`saveLLMAPIKey`；不实现 `CustomStringConvertible`，无 print/OSLog/NSLog
    - 1.3: 新建 `JingYiTests/Helpers/M5TestDoubles.swift` 中的 `FakeKeychainBackend`（内存字典、可注入 read/write/delete 错误、记录 service/account/value）
    - 1.4: 新建 `JingYiTests/KeychainStoreTests.swift`：service/accounts 常量、读写更新删除/deleteAll、not found 返回 nil、其他错误抛错、错误描述不含值、`hasAnyCredentials` 残留检测、讯飞三要素/LLM key 存取、不访问真实钥匙串

- [x] Task 2: 实现 `AppConfig` / `AppConfigStore` 与测试
    - 2.1: 新建 `JingYi/Config/AppConfig.swift`：`AppConfigError`、`AppConfig`（`schemaVersion`/`setupCompleted`/`xunfeiEndpoint`/`llmBaseURL`/`llmModel`/`policy`/`autoAnswerQuestions`/`autoAnswerStatements`；自定义 `init(from:)` 使用 `decodeIfPresent` 缺省回退；`sanitized` 对 policy 范围 0.5–10 / 5–120 / 200–3000 / 1–10 做 clamp/非有限回退；无任何密钥字段）
    - 2.2: `AppConfigStore`（`@MainActor @Observable`）：默认目录 `Application Support/JingYi/config.json`（测试可注入目录与 `FileManager`）；缺失文件默认配置；损坏 JSON 回退默认并记录 `lastLoadError = "配置文件损坏，已使用默认配置"`；`update` 副本修改→sanitize→`data.write(to:options:.atomic)` 成功后才替换内存；写失败抛 `persistenceFailed`
    - 2.3: 新建 `JingYiTests/AppConfigStoreTests.swift`：默认值、round-trip、缺字段默认、损坏文件回退、policy clamp/NaN/Inf、原子写与失败不替换内存、setupCompleted 持久化

- [x] Task 3: 实现生命周期支撑与两个测试连接服务
    - 3.1: 新建 `JingYi/App/LifecycleSupport.swift`：`AudioChunkSource` 协议（`chunks`/`events`/`start`/`stop`/`suspendForBackground`/`resumeIfSuspended`）及 `extension AudioCaptureService: AudioChunkSource {}`；`MicrophonePermissionProviding` + `SystemMicrophonePermissionProvider`；`IdleTimerControlling` + `SystemIdleTimerController`（`UIApplication.shared.isIdleTimerDisabled`）；`SystemSettingsURL`（`UIApplication.openSettingsURLString`）；`UIKit` 仅此文件导入 `UIApplication`
    - 3.2: 新建 `JingYi/App/ConnectionTesting.swift`：`ConnectionTestResult`、`LLMConnectionTesting`/`LLMConnectionTester`（复制配置 `maxTokens = 8`、system `Reply with OK.`、user `ping`、收到非空 delta 成功、空流/错误映射 `LLMClientError.userMessage`、不触碰知识库/不修改正式配置）
    - 3.3: `XunfeiConnectionTesting`/`XunfeiConnectionTester`：校验三要素；按 `requestMicrophone` 请求/检查麦克风权限；真实工厂创建 `XunfeiV2TranslationEngine`；`engine.connect()` 握手 → `audio.start()` → 采集 2 秒推流 → `audio.stop()` → 在 6 秒内等待同时含非空英文与中文的 `.caption`；失败/超时中文消息；最后 `engine.finish()`/`disconnect()` 清理；不降级、不打印密钥/query；`captureDuration`/`translationTimeout`/sleep 可注入
    - 3.4: 在 `M5TestDoubles.swift` 增加 `FakeAudioChunkSource`、`FakeMicrophonePermissionProvider`、`FakeIdleTimerController`、`FakeLLMConnectionTester`、`FakeXunfeiConnectionTester`、`FakeSpeechTranslationEngine`（可记录 connect/push/finish/disconnect、注入连接错误、yield 事件）
    - 3.5: 新建 `JingYiTests/ConnectionTestingTests.swift`：LLM 测试消息/maxTokens 8/成功/空流/401/429/网络错误/无检索/无密钥泄漏；讯飞测试握手+中英 caption 成功、握手失败不降级、无翻译超时、权限拒绝/仅允许时请求、始终 stop audio/finish engine、结果不含密钥/完整 query

- [x] Task 4: 实现 `AppModel` 的启动、设置向导与配置/凭证流程
    - 4.1: 新建 `JingYi/App/AppModel.swift` 基础类型与依赖注入：`AppMode`/`SetupStep`/`AppScenePhase`/`ConnectionTestState`/`LLMProviderPreset`；`@MainActor @Observable final class AppModel`；注入 `AppConfigStore`/`KeychainStore`/`KnowledgeStore`/`DisplaySettingsStore`/`AudioChunkSource`/`MicrophonePermissionProviding`/`IdleTimerControlling`/engineFactory/llmClientFactory/xunfeiTester/llmTester/now；草稿字段与只读状态
    - 4.2: 实现 `bootstrap()`：读取 config/Keychain/权限；`setupCompleted == true` 且配置/凭证/权限完整 → `.runtime` 并启动；`setupCompleted == false` → `.setup(.welcome)`（旧 Keychain 值只标记残留不静默预填）；缺少讯飞/LLM/麦克风 → 对应步骤并提示；Keychain 读取错误 → `.setup(.xunfei)` + 「读取本机凭证失败，请重新填写」；损坏配置回退默认；加载中 `.loading`
    - 4.3: 实现向导动作：`advanceSetup`/`goBackSetup`/`canAdvanceSetup`（讯飞/LLM 测试通过门槛、字段修改自动失效、知识库可留空、最后一步需麦克风授权）；`useResidualCredentials`（预填并继续）/`clearResidualCredentials`（`deleteAll` 并清空）；R8 文案与决策状态
    - 4.4: 实现凭证/配置保存与测试：`saveXunfeiCredentials`/`saveLLMConfiguration`（Keychain 写失败抛错并显示中文，不进入下一步）、`runXunfeiTest`/`runLLMTest`（状态 `.idle/.testing/.success/.failure`、已测试快照比较）、`applyLLMProviderPreset`（DeepSeek `https://api.deepseek.com`/`deepseek-flash`、OpenAI `https://api.openai.com`/`gpt-4o-mini`、自定义）、`updatePolicy`（持久化/clamp）、`requestMicrophonePermission`、`refreshMicrophoneStatus`、`completeSetupAndEnterRuntime`（`setupCompleted = true` 原子保存→runtime）
    - 4.5: 新建 `JingYiTests/AppModelTests.swift` 覆盖 bootstrap 全分支（未完成/残留 R8/使用与清除/缺凭证/缺 LLM/缺权限/Keychain 读错误/损坏配置）、向导门槛与字段修改失效、保存失败阻断、provider 预设、policy 更新、完成设置进入 runtime（使用 fake 工厂/权限/Keychain/临时配置目录）

- [x] Task 5: 实现 `AppModel` 运行态装配、生命周期与恢复
    - 5.1: 实现 `enterRuntime`/`startRuntime`：校验配置/凭证/权限；按配置创建 `XunfeiV2EngineConfiguration`/`LLMConfiguration`/engine/LLMClient/`AutoSessionCoordinator(policy:candidatesProvider:)`；`idleTimer.setIdleTimerDisabled(true)`；`audioCapture.start()` 失败回 `.setup(.permissions)`；启动音频转发任务（`chunks → engine.push`）与音频事件监听任务；`await coordinator.start()`；配置相同且挂起时恢复，否则重建
    - 5.2: 实现 `handleScenePhase`：`.active` 启动/恢复音频与 `coordinator.resumeIfNeeded()`；`.inactive/.background` 调用 `audioCapture.suspendForBackground()` + `coordinator.suspendForBackground()`（R5 语义，不重放）；idle timer 仅在 runtime 为 true；后台期间忽略音频事件避免竞争
    - 5.3: 实现音频事件恢复：`.interrupted` → suspend + `coordinator.setAudioNotice("音频中断，正在恢复…")`；`.resumed` → 恢复音频、清 notice、`resumeIfNeeded()`；`.routeChanged`/`.mediaServicesReset` → `coordinator.reconnectEngineForAudioChange()`（保留字幕/回答）
    - 5.4: 实现 `showSettingsFromRuntime`（暂停会话、取消音频任务、切 `.settings`、idle timer false）、`clearAllCredentials`（二次确认由 UI 调用；删除四 key、`setupCompleted = false` 原子保存、停止运行态、清空草稿/测试状态、回 `.setup(.welcome)`；失败显示中文错误）、`resetCurrentSession`（仅清 coordinator 字幕/回答）
    - 5.5: 在 `AutoSessionCoordinator.swift` 增加 `audioNotice`/`setAudioNotice` 并让 `runtimeNotice` 优先返回 audioNotice；增加 `reconnectEngineForAudioChange()`（guard isRunning && !isSuspended，finish 后 connect 新会话，不清空 captions/answers，失败 `.failed("字幕连接失败")`）
    - 5.6: 扩充 `JingYiTests/AppModelTests.swift`：runtime 启动音频/转发 chunks/连接 engine、后台暂停/回前台恢复不重放、idle timer 仅 runtime、音频中断/恢复、路由变化重连不清字幕、隐藏手势进设置与返回恢复/重建、配置变更重建、清除全部密钥、清空会话；在 `AutoSessionCoordinatorTests.swift` 增加 audioNotice 优先级/清除与 reconnectEngineForAudioChange 测试

- [x] Task 6: 实现设置向导视图与共享表单组件
    - 6.1: 新建 `JingYi/UI/Settings/CredentialFormSections.swift`：`XunfeiCredentialsFormSection(model:allowsMicrophonePrompt:)`（AppID 普通输入、APIKey/APISecret `SecureField`、测试连接按钮、`正在连接…`/成功/失败状态、空值校验提示）、`LLMConfigurationFormSection(model:)`（预设 Picker DeepSeek/OpenAI/自定义、Base URL、模型、API Key `SecureField`、测试按钮/状态）、`AutoAnswerRulesSection(model:)`（2.2s/25s/900 编辑与恢复默认、约束范围）
    - 6.2: 新建 `JingYi/UI/Setup/SetupFlowView.swift`：`NavigationStack` + `Form`；按 `model.mode` 的 `SetupStep` 显示欢迎、残留凭证显式选择（「发现本机钥匙串里有之前保存的凭证」+「使用这些凭证继续」/「清除旧凭证并重新填写」）、讯飞、LLM、知识库（状态/条目数、打开 `KnowledgeBaseView`、留空警告「留空时所有回答都会是 AI 综合回答」）、显示与规则（默认规则说明 + 规则编辑 + 打开 `DisplaySettingsView`）、授权与全屏准备（麦克风状态/授权/去系统设置、专注模式与引导式访问说明、全屏字幕预览入口、开始全自动字幕）；底部上一步/下一步/完成按钮，`canAdvanceSetup` 禁用并二次校验
    - 6.3: 新建 `JingYi/UI/Setup/StagePreviewView.swift`：固定示例 `CaptionSegment`/`AIAnswer` 复用 `LiveCaptionColumn`/`AIAnswerColumn` 预览双栏全屏；无网络/无 LLM/无控件（仅导航返回）
    - 6.4: 调整 `KnowledgeBaseView.swift` 与 `DisplaySettingsView.swift`：增加 `var embedded: Bool = false`，嵌入时不重复 `NavigationStack`；默认保留既有 `NavigationStack`/全部控件/文案；`KnowledgeBaseView` 保持现有导入/快速添加/测试检索/启停/删除/清空行为

- [x] Task 7: 实现设置首页与各设置子页
    - 7.1: 新建 `JingYi/UI/Settings/SettingsHomeView.swift`：`NavigationStack` + `Form`；状态摘要（讯飞/AI 配置状态、知识库条目数、麦克风权限）、主按钮「开始全自动字幕」（`canEnterRuntime` 可用，点击 `enterRuntime`/`completeSetupAndEnterRuntime`）、子页 NavigationLink（讯飞同传设置/AI 回答设置/备课知识库/自动回答规则/显示设置/隐私与数据/使用说明）、清除全部密钥入口与二次确认
    - 7.2: 新建 `JingYi/UI/Settings/XunfeiSettingsView.swift`、`LLMSettingsView.swift`：复用共享表单 Section；保存按钮调用 AppModel 并显示成功/失败中文提示；密钥只经 `SecureField`→Keychain，不打印/不写日志；测试连接使用 `requestMicrophone: false` 并展示状态
    - 7.3: 新建 `JingYi/UI/Settings/AutoAnswerRulesView.swift`、`PrivacySettingsView.swift`、`UsageInstructionsView.swift`：规则编辑/恢复默认；隐私说明/清空当前会话/清除全部密钥（确认）；引导式访问/专注模式步骤与已知限制（锁屏/切其他 App/重启不自动恢复、无后台常驻、系统通知/辅助触控无法隐藏、不自动清空 Keychain）
    - 7.4: 检查所有设置页与向导的 `Binding`/`Observable` 写法使用 iOS 17 安全 API，不引入第三方库、不新增 `URLSession`、不在视图中直接访问 Security/UIKit（去系统设置 URL 通过 `SystemSettingsURL`）

- [x] Task 8: 接入根视图、全屏运行与隐藏手势
    - 8.1: 新建 `JingYi/UI/Runtime/RuntimeExitGestureView.swift`：左上角 64×64 透明区域 `UIViewRepresentable` + `UILongPressGestureRecognizer`（`numberOfTouchesRequired = 4`、`minimumPressDuration = 2.5`）；触发后显示极简确认遮罩（「进入设置」/「继续字幕」）；确认调用 `onExitRequested`；平时不可见
    - 8.2: 修改 `JingYi/UI/Runtime/SubtitleStageView.swift`：增加 `onExitRequested: () -> Void = {}` 与 `RuntimeExitGestureView` 覆盖；保留双栏布局、`DisplayStyle`、`statusBarHidden(true)`、`persistentSystemOverlays(.hidden)`、`await coordinator.start()`、演示标识；不引入 `Button`/`TextField`/`SecureField`/`NavigationStack`/`TabView`/`Slider`/`Stepper`/`Toggle`/`Link`/`Menu`/`toolbar`；`onDisappear` 仅在 `coordinator.isDemo` 时停止 demo
    - 8.3: 修改 `JingYi/App/RootView.swift`：创建唯一 `AppModel`；`@Environment(\.scenePhase)` 映射为 `AppScenePhase`；`.task { await model.bootstrap() }`；按 `model.mode` 切换 `.loading`（暖纸白空舞台）/`.setup(SetupFlowView)`/`.runtime(SubtitleStageView(coordinator, displaySettings, onExitRequested))`/`.settings(SettingsHomeView)`；DEBUG 分支保留 `-showDemoStage`（MockTranslationEngine + MockLLMClient + `isDemo: true` + 演示舞台）、`-showKnowledgeBase`、`-showDisplaySettings`；Release 无 Mock/调试入口
    - 8.4: 确认 `JingYiApp.swift` 仍只有唯一 `WindowGroup { RootView() }`，`@main` 数量为 1；运行态无 NavigationStack/TabView/toolbar/键盘；`isIdleTimerDisabled` 仅经 `IdleTimerControlling` 设置

- [x] Task 9: 新增 M5 静态校验脚本并更新既有 8 个脚本
    - 9.1: 新建 `.comate/specs/jingyi-m5-setup-lifecycle/verify_static.py`：必需文件、结构扫描、import 白名单（含 `Security`/`UIKit`）、无声/Speech/旧 V1/URLSession/WebSocket/AVFoundation 审计、Keychain 审计（Security 仅 KeychainStore、四项 account、service、属性、SecItem 调用、无同步/无日志/无 CustomStringConvertible）、配置审计（config.json/Application Support/JingYi/.atomic/decodeIfPresent/policy/无密钥字段）、连接测试审计（LLM 最小请求 maxTokens 8/无检索；讯飞握手+2s+中英 caption+清理+无降级）、AppModel 审计（状态机/向导门槛/R8 文案/生命周期/音频/清除/重置/idle timer）、生命周期审计（UIKit/UIApplication 仅 LifecycleSupport）、运行态审计（三文件无控件、隐藏手势独立文件四指 2.5s/64/确认文案）、向导/设置 UI 审计、RootView 新结构与 DEBUG 入口、测试方法与总数下限
    - 9.2: 更新既有 8 个脚本（M0/M1/rework/M2/display/M3/M4/V2）：`allowed_imports` 加入 `Security`/`UIKit`；M0 placeholder RootView 断言改为 AppModel 驱动 + Release 无 Mock/调试入口；M2/M3/M4/display RootView 断言适配新结构（保留 `SubtitleStageView` 的 `await coordinator.start()` 与 `KnowledgeBaseView`/`DisplaySettingsView` 的 `NavigationStack` 断言）；测试计数下限更新为 M5 实际值；保持 URLSession/WebSocket/无声/密钥/AVFoundation 审计与 V1 文件检查
    - 9.3: 运行全部 9 个静态校验脚本（M5 + 既有 8 个），修复所有失败直至 0 失败；记录通过数、全仓测试方法总数与 Swift 文件数（不伪造，按实际输出）

- [x] Task 10: 更新文档、编写总结、提交推送并通知 Codemagic
    - 10.1: 更新 `README.md`：M5 完成内容（Keychain/配置/向导/测试连接/全屏自动运行/生命周期/隐藏手势）、文件树、验证矩阵、测试计数、静态脚本列表、DEBUG 入口、待验证项；明确真实 V2/DeepSeek 测试连接/Keychain 真机/音频/视觉验收/Codemagic 仍待验证
    - 10.2: 编写 `.comate/specs/jingyi-m5-setup-lifecycle/summary.md`：修改文件、关键行为、测试与静态校验实际结果、未验证项与风险、Codemagic 状态、未开始 M6
    - 10.3: 提交本轮修改并推送至 `main`（网络失败时重试循环）；不修改 `.github/workflows/ios-test.yml` 与 `codemagic.yaml`，不轮询 GitHub Actions；真实密钥不进入代码/测试/日志/仓库
    - 10.4: 告知用户手动在 Codemagic 触发 `iOS Simulator Build and Test` 并回传包含 `Executed … tests` 与 `TEST SUCCEEDED` 的日志；在获得前标注「Codemagic 新构建结果待验证」；真实 V2/DeepSeek 测试保持 gated，等用户告知讯飞免费包开通后再通过安全环境变量执行 live smoke；不开始 M6
