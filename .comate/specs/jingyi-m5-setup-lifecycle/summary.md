# 静译 iPad · M5 设置向导、Keychain、配置持久化、测试连接与全生命周期总结

日期：2026-12-28
范围：在讯飞 V2 两处修正（UTC 补 `T`、WebSocket 协议级 ping，提交 `d59884f`/`82f44d3` 已推送）之后，按用户指令完成 M5 中不依赖真实接口的部分：完整设置向导、Keychain、配置持久化、测试连接按钮、全屏自动运行、生命周期与恢复、四指长按隐藏入口。未询问/写入任何真实密钥，未执行真实讯飞/DeepSeek 网络请求；真实 V2/DeepSeek 测试保持 gated，等用户告知讯飞免费包开通后再通过安全环境变量执行 live smoke；未开始 M6；未修改 `.github/workflows/ios-test.yml` 与 `codemagic.yaml`。

基线：`82f44d3`（干净工作树）；V2 时 412 个测试方法、88 个 Swift 文件；8 个静态脚本通过。

## 1. 实现内容

| 文件 | 类型 | 内容 |
|---|---|---|
| `JingYi/Config/KeychainStore.swift` | 新增 | `KeychainAccount`（`xunfei.appId`/`xunfei.apiKey`/`xunfei.apiSecret`/`llm.apiKey`）、`KeychainError`（仅状态码/中文简述）、`XunfeiCredentials`、`KeychainBackend`、`SecurityKeychainBackend`（`kSecClassGenericPassword`、service `com.jingyi.ipad`、`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`、`SecItemCopyMatching`/`SecItemUpdate`/`SecItemAdd`/`SecItemDelete`、not found 区分、不同步 iCloud、无日志/无字符串描述协议）、`KeychainStore`（read/save/delete/deleteAll/hasAnyCredentials/load/save 讯飞凭证/LLM Key） |
| `JingYi/Config/AppConfig.swift` | 新增 | `AppConfig`（schemaVersion 1、setupCompleted、xunfeiEndpoint、llmBaseURL/llmModel、policy、autoAnswerQuestions/Statements；`decodeIfPresent` 缺省解码；`sanitized` 对 policy 0.5–10 / 5–120 / 200–3000 / 1–10 clamp/非有限回退；无密钥字段）；`AppConfigStore`（`@MainActor @Observable`、`Application Support/JingYi/config.json`、`.atomic`、损坏回退默认并记录 `lastLoadError`、写盘成功才替换内存）；`AutoAnswerPolicy` 增加 `Codable` 兼容缺字段解码 |
| `JingYi/App/LifecycleSupport.swift` | 新增 | `AudioChunkSource` 协议 + `extension AudioCaptureService: AudioChunkSource {}`；`MicrophonePermissionProviding`/`SystemMicrophonePermissionProvider`；`IdleTimerControlling`/`SystemIdleTimerController`（`UIApplication.shared.isIdleTimerDisabled`）；`SystemSettingsURL`（`UIApplication.openSettingsURLString`） |
| `JingYi/App/ConnectionTesting.swift` | 新增 | `ConnectionTestResult`；`LLMConnectionTester`（复用 `LLMClient`，`maxTokens = 8`，system `Reply with OK.`、user `ping`，收到非空文本成功，不经过知识库/不改配置）；`XunfeiConnectionTester`（校验三要素、按 `requestMicrophone` 权限、真实 V2 引擎握手、2 秒音频推流、6 秒内等待同时含非空英文与中文的 `.caption`、超时/失败中文提示、清理 audio/engine、不切换方案） |
| `JingYi/App/AppModel.swift` | 新增 | `@MainActor @Observable AppModel`：`AppMode`（loading/setup/runtime/settings）、`SetupStep`（welcome/recoveredCredentials/xunfei/llm/knowledge/displayAndRules/permissionsAndReady）、`AppScenePhase`、`ConnectionTestState`、`LLMProviderPreset`；`bootstrap()`、向导推进与门槛、R8 残留凭证显式选择、保存凭证/配置、测试连接、provider 预设、policy 更新、权限请求、完成设置、runtime 装配（engine/LLMClient/coordinator/音频转发/事件监听）、`scenePhase` 生命周期、音频中断/路由重连、`showSettingsFromRuntime`、`clearAllCredentials`、`resetCurrentSession`、idle timer |
| `JingYi/Session/AutoSessionCoordinator.swift` | 修改 | 增加 `audioNotice`/`setAudioNotice` 并优先于 `runtimeNotice`；增加 `reconnectEngineForAudioChange()`（finish 后 connect 新会话，不清空字幕/回答）；保持既有 R5/取消/重连语义 |
| `JingYi/App/RootView.swift` | 修改 | 创建唯一 `AppModel`；`@Environment(\.scenePhase)` 映射为 `AppScenePhase`；`.task { await model.bootstrap() }`；按 mode 切换 loading/setup/runtime/settings；DEBUG 保留 `-showDemoStage`（Mock 演示舞台）与 `-showKnowledgeBase`/`-showDisplaySettings`；Release 无 Mock/无占位「静译」 |
| `JingYi/UI/Runtime/RuntimeExitGestureView.swift` | 新增 | 左上角 64×64 透明四指长按 2.5s（`UILongPressGestureRecognizer`，`numberOfTouchesRequired = 4`）+ 确认遮罩（「继续字幕」/「进入设置」）；平时不可见 |
| `JingYi/UI/Runtime/SubtitleStageView.swift` | 修改 | 增加 `onExitRequested` 与 `RuntimeExitGestureView` 覆盖；保留无控件/双栏/共享字号/隐藏系统 UI/`await coordinator.start()`；`onDisappear` 仅停止 DEBUG demo |
| `JingYi/UI/Setup/SetupFlowView.swift` | 新增 | 向导 6 步 + 残留凭证显式选择；欢迎、讯飞、LLM、知识库（留空警告）、规则/显示、授权与全屏准备（专注模式/引导式访问文案、预览入口）；上一步/下一步/开始全自动字幕；`canAdvanceSetup` 禁用 |
| `JingYi/UI/Setup/StagePreviewView.swift` | 新增 | 固定示例字幕/回答复用 `LiveCaptionColumn`/`AIAnswerColumn` 预览双栏；无网络/无 LLM |
| `JingYi/UI/Settings/CredentialFormSections.swift` | 新增 | `XunfeiCredentialsFormSection`、`LLMConfigurationFormSection`、`AutoAnswerRulesSection`（SecureField、预设 Picker、测试连接/状态、2.2s/25s/900 编辑/恢复默认） |
| `JingYi/UI/Settings/SettingsHomeView.swift` | 新增 | 设置首页状态摘要、开始全自动字幕、讯飞/LLM/知识库/规则/显示/隐私/使用说明入口、清除全部密钥二次确认 |
| `JingYi/UI/Settings/XunfeiSettingsView.swift`、`LLMSettingsView.swift` | 新增 | 设置子页：复用表单 Section、保存到 Keychain/配置、中文成功/失败提示、测试连接不弹麦克风权限框 |
| `JingYi/UI/Settings/AutoAnswerRulesView.swift`、`PrivacySettingsView.swift`、`UsageInstructionsView.swift` | 新增 | 自动回答规则页；隐私说明/清空当前会话/清除全部密钥；引导式访问/专注模式步骤与已知限制 |
| `JingYi/UI/Settings/KnowledgeBaseView.swift`、`DisplaySettingsView.swift` | 修改 | 增加 `embedded: Bool = false`，嵌入时不重复包 `NavigationStack`；默认保留既有全部控件/文案/NavigationStack |
| `JingYiTests/Helpers/M5TestDoubles.swift` | 新增 | `FakeKeychainBackend`、`FakeAudioChunkSource`、`FakeMicrophonePermissionProvider`、`FakeIdleTimerController`、`FakeSpeechTranslationEngine`、`RecordingEngineFactory`、`RebuildingEngineFactory`、`RecordingLLMClientFactory`、`FakeXunfeiConnectionTester`、`FakeLLMConnectionTester`、`makeM5AudioChunk` |
| `JingYiTests/KeychainStoreTests.swift` | 新增（8） | service/accounts、读写更新删除/deleteAll、not found vs error、残留检测、讯飞凭证/LLM key、错误不含值、写/删错误传播 |
| `JingYiTests/AppConfigStoreTests.swift` | 新增（7） | 缺失默认、round-trip、缺字段默认、损坏回退、policy clamp/NaN/Inf、原子写、写失败保留旧配置 |
| `JingYiTests/ConnectionTestingTests.swift` | 新增（12） | LLM 消息/maxTokens 8/成功/空流/错误映射/无检索/前置校验；讯飞成功/握手失败/超时/权限/清理/不完整凭证/无密钥泄漏 |
| `JingYiTests/AppModelTests.swift` | 新增（20） | bootstrap 全分支、R8 使用/清除、缺项路由、Keychain 读错误、损坏配置、向导门槛与字段失效、保存失败阻断、provider 预设、policy、runtime 启动/转发、后台暂停/回前台、idle timer、音频中断/路由重连、隐藏手势进设置/返回恢复/重建、清除全部密钥、清空会话 |
| `JingYiTests/AutoSessionCoordinatorTests.swift` | 修改（+2） | audioNotice 优先级/清除、reconnectEngineForAudioChange 保留字幕/回答 |
| `.comate/specs/jingyi-m5-setup-lifecycle/verify_static.py` | 新增 | 40 项 M5 静态校验（文件/结构/import/无声/网络/AVFoundation/Security/UIKit/UIApplication/手势文件审计、Keychain/配置/连接测试/AppModel/协调器/向导/设置/RootView/运行态/测试方法与数量） |
| 既有 8 个静态脚本（M0/M1/rework/M2/display/M3/M4/V2） | 修改 | allowed_imports 加入 `Security`/`UIKit`；RootView 断言适配 AppModel + DEBUG 入口；M0 占位断言更新；测试计数下限；M1 pure 保持其子集计数下限 200；保持无声/网络/密钥/AVFoundation 审计 |
| `README.md` | 修改 | 当前状态、M5 实现细节、文件树、验证矩阵、待验证清单、已知限制、里程碑、安装说明更新 |

未修改：V1 `XunfeiAuth`/`XunfeiWireModels`/`XunfeiResultAssembler` 与测试；V2 协议实现；`KnowledgeStore` 检索/持久化逻辑；`LLMClient` 请求/SSE 核心逻辑；冻结的 v1.2 规格原文；`.github/workflows/ios-test.yml`；`codemagic.yaml`。

## 2. 关键行为

- **Keychain**：只通过 `SecurityKeychainBackend` 访问 `kSecClassGenericPassword`；service `com.jingyi.ipad`；四个 account；`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`；不同步 iCloud；读取区分 not found 与其他错误；写失败/删失败抛错且错误文本不含密钥；单测全部使用内存 `FakeKeychainBackend`。
- **配置**：`Application Support/JingYi/config.json` 原子写；缺字段默认、损坏回退默认并记录 `lastLoadError`；policy 非法值回退/clamp；`update` 先写盘成功再替换内存；无密钥字段。显示字号仍由 `DisplaySettingsStore`（UserDefaults `display.fontScale`）负责。
- **R8**：`setupCompleted == false` 且存在旧 Keychain 值时不静默沿用，`bootstrap` 进入欢迎步，下一步显示「发现本机钥匙串里有之前保存的凭证」+「使用这些凭证继续」/「清除旧凭证并重新填写」；`setupCompleted == true` 正常启动照常读取；设置页始终有「清除全部密钥」二次确认，删除四项并把 `setupCompleted` 置 false 回向导。
- **向导门槛**：讯飞/LLM 测试通过才能下一步；测试后修改字段自动失效；知识库可留空但显示「留空时所有回答都会是 AI 综合回答」；最后一步要求麦克风授权；`completeSetupAndEnterRuntime` 写 `setupCompleted = true` 后进入 runtime。
- **测试连接**：LLM 复用 `LLMClient` 最小流式请求（`Reply with OK.`/`ping`/`max_tokens 8`，不经过检索）；讯飞真实 V2 引擎握手 + 约 2 秒音频 + 等待中英双语 `.caption`；失败/超时中文提示、不切换方案、清理资源；单测不访问真实网络/麦克风。
- **生命周期**：runtime 设置 `isIdleTimerDisabled = true`，离开恢复 false；`scenePhase` 后台调用 `audioCapture.suspendForBackground()` + `coordinator.suspendForBackground()`（R5 保留正文、不重放），回前台恢复音频与 `coordinator.resumeIfNeeded()`；音频中断显示 `音频中断，正在恢复…` 并恢复；路由/媒体服务重置调用 `reconnectEngineForAudioChange()` 新会话且保留字幕/回答；配置变更后重建 runtime；隐藏手势确认后暂停并进入 settings，返回按配置是否变更恢复/重建。
- **运行态无控件**：`SubtitleStageView`/`LiveCaptionColumn`/`AIAnswerColumn` 仍无任何交互控件；四指手势与确认遮罩在独立 `RuntimeExitGestureView.swift`；`UIApplication` 仅 `LifecycleSupport.swift`；`Security` 仅 `KeychainStore.swift`；`URLSession` 仍仅 `LLMClient.swift` 与 `XunfeiV2TranslationEngine.swift`。

## 3. 实际运行的静态校验（Windows）

| 命令 | 结果 |
|---|---|
| `python .comate/specs/jingyi-m5-setup-lifecycle/verify_static.py` | **40 passed, 0 failed**；461 个测试方法、108 个 Swift 文件；退出码 0 |
| `python .comate/specs/jingyi-xunfei-v2-adapter/verify_static.py` | **23 passed, 0 failed**；退出码 0 |
| `python .comate/specs/jingyi-m0-skeleton/verify_static.py` | **50 passed, 0 failed**；退出码 0 |
| `python .comate/specs/jingyi-m1-pure-logic/verify_static.py` | **22 passed, 0 failed**（该脚本按自身子集统计 216 个测试方法）；退出码 0 |
| `python .comate/specs/jingyi-m1-rework/verify_static.py` | **57 passed, 0 failed**；461 个测试方法；退出码 0 |
| `python .comate/specs/jingyi-m2-offline-stage/verify_static.py` | **34 passed, 0 failed**；461 个测试方法；退出码 0 |
| `python .comate/specs/jingyi-display-font-scale/verify_static.py` | **28 passed, 0 failed**；461 个测试方法；退出码 0 |
| `python .comate/specs/jingyi-m3-offline-pipeline/verify_static.py` | **34 passed, 0 failed**；461 个测试方法；退出码 0 |
| `python .comate/specs/jingyi-m4-offline-retrieval/verify_static.py` | **33 passed, 0 failed**；461 个测试方法；退出码 0 |

测试方法总数 461 = 原 412 + 新增 49（`KeychainStoreTests` 8、`AppConfigStoreTests` 7、`ConnectionTestingTests` 12、`AppModelTests` 20、`AutoSessionCoordinatorTests` +2）；Swift 文件 108。静态校验不等同于 Xcode 编译或 XCTest 运行。

## 4. 提交与 Codemagic 状态

- 本轮修改提交并推送至 `main`（提交信息：`Implement M5 setup wizard, Keychain, config and lifecycle`）；未修改 CI 工作流文件，未轮询 GitHub Actions；真实密钥未进入代码/测试/日志/仓库。
- **Codemagic 新构建结果：待验证**（包含 V2 UTC/ping 修正与 M5）。请用户手动在 Codemagic 触发 `iOS Simulator Build and Test`（Xcode 16.4、iPad Pro 11-inch (M4) 模拟器），回传包含 `Executed … tests` 与 `TEST SUCCEEDED` 的日志；在此之前不声称编译/测试通过。

## 5. 未验证项 / 风险（保持）

| 项目 | 状态 |
|---|---|
| Codemagic 新构建（V2 修正 + M5，静态发现 461 测试方法、108 Swift 文件） | **待验证**（等待用户手动触发并回传日志） |
| Xcode 16.4 编译 M5 新 Swift 代码（Security/UIKit/`@Observable AppModel`/SwiftUI 向导与设置页/`UIViewRepresentable` 手势） | **待验证**（本轮仅静态校验，未编译） |
| 真实 Keychain（Security 后端）在模拟器/真机上的读写/更新/删除 | **待验证**（单测只用内存 `FakeKeychainBackend`；需人工真机验证） |
| 真实讯飞 V2 测试连接（握手 + 2s 麦克风 + 中英 caption）与真实 DeepSeek 测试连接 | **待验证**（实名审核中、免费包未领取；本轮未执行真实网络请求；等用户告知免费包开通后通过安全环境变量/手动验证；若额外错误或无 trans 帧立即停止报告，不切换方案） |
| 真实讯飞 V2 短英文 live smoke 与脱敏 fixture | **待验证/未执行**（`XunfeiV2LiveSmokeTests` 默认 `XCTSkip`；未伪造 fixture） |
| 真机/模拟器麦克风采集、2 秒测试连接、音频中断/路由变化、四指长按隐藏手势、全屏 idle timer | **待验证**（需真机/模拟器人工验证） |
| 设置向导/设置首页/各设置子页/全屏预览人工视觉验收 | **待验证**（未做模拟器视觉验收） |
| 真实 DeepSeek 流式接口与 thinking disabled 真实响应 | **待验证**（保持） |
| `NLEmbedding` 实际语义召回质量；双栏舞台/知识库人工视觉验收 | **待验证**（保持） |
| M6（加固、图标、隐私清单复核、真机验收） | 未开始（用户明确不要开始 M6） |
