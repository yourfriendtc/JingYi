# 静译 iPad · M5 设置向导、Keychain、配置持久化、测试连接与全生命周期

日期：2026-12-28
范围：按用户指令，在讯飞 V2 两处修正（UTC 补 `T`、WebSocket 协议级 ping，已提交 `d59884f`/`82f44d3` 并推送）之后，推进 **M5 中不依赖真实接口的部分**：

1. 完整首次设置向导（6 步 + 残留 Keychain 显式选择）；
2. `KeychainStore`（Security 框架、四个凭证项、R8 残留旧值处理、清除全部密钥）；
3. `AppConfigStore` 非机密配置持久化（`Application Support/JingYi/config.json`）；
4. 讯飞 / DeepSeek 两个「测试连接」按钮及可注入测试服务（真实网络请求不在本轮执行，测试用假实现）；
5. 全屏自动运行（AppModel 驱动 setup / runtime / settings 三态根视图、`isIdleTimerDisabled`、隐藏系统 UI、四指长按隐藏入口）；
6. 生命周期与恢复（冷启动自动进入运行态、切后台暂停/回前台恢复、音频中断/路由变化重连、配置/Keychain/权限异常回设置向导、错误分类与恢复）。

**明确不做 / 保持 gated**：不询问用户要密钥；不把任何真实密钥写入代码、测试、日志或仓库；本轮不执行真实讯飞/DeepSeek 网络请求；不开始 M6；不改 V1 占位文件；不改 `.github/workflows/ios-test.yml` 与 `codemagic.yaml`；不把 Codemagic/真机/真实接口/人工视觉验收标为通过。真实 V2/DeepSeek 测试连接与 live smoke 继续通过环境变量/用户手动触发，等用户告知讯飞免费包已开通后再执行。

基线：`82f44d3`（`main`，干净工作树）；静态发现 412 个测试方法、88 个 Swift 文件；8 个静态校验脚本通过；讯飞 V2 适配器与两处修正尚未经 Codemagic 编译验证（待用户手动触发）。

---

## 0. 待确认的设计决定（确认 doc 时请指出是否调整）

1. **显示设置范围**：M5 复用已验收的 `DisplaySettingsStore`（`display.fontScale`，UserDefaults）与 `DisplaySettingsView`；**深浅色主题、是否显示来源标题**不在本轮实现（现有 `DisplayStyle` 只有暖纸白/墨绿一套）。设置首页与向导第 5 步提供「显示设置」入口。若需要本轮加主题/来源标题开关，请在确认时指出。
2. **讯飞测试连接方式**：按 docs/01 §1「内置 2 秒英文样例或真实麦克风」与 docs/03 §1.4，实现为：真实 V2 引擎握手成功 → 请求/检查麦克风权限 → 采集约 2 秒麦克风音频推给 V2 引擎 → 在超时内等待至少一条同时含非空英文与中文的 `.caption`；成功才显示「测试成功：已收到识别/翻译结果」，超时/错误显示中文失败原因。**设置向导第 2 步允许请求麦克风权限**（权限仍只在设置向导/设置页触发，运行态绝不弹权限框）；设置页内测试只使用已授权麦克风，不弹权限框。测试服务通过协议注入，单测不访问真实网络/麦克风。
3. **向导推进门槛**：讯飞步骤与 AI 步骤的「下一步」要求对应测试连接已通过；测试通过后若表单字段发生变化，通过状态失效需重新测试；知识库可留空但必须显示「留空时所有回答都会是 AI 综合回答」；最后一步要求麦克风已授权。测试不通过不允许完成设置（docs/01 §1）。
4. **配置持久化分工**：非机密配置写 `Application Support/JingYi/config.json`（`.atomic`，schemaVersion 1）；四个凭证只写 Keychain（service `com.jingyi.ipad`）；`display.fontScale` 继续沿用既有 `DisplaySettingsStore` 的 UserDefaults key，避免破坏已验收的显示设置测试。`config.json` 保留 `autoAnswer.questions/statements` 字段（默认 true，本轮不提供运行态开关，也不改变现有回答行为）。
5. **DEBUG 入口**：正式流程由 `AppModel` 驱动；`#if DEBUG` 保留 `-showDemoStage`（Mock 翻译 + Mock LLM，明显「演示模式」）与既有 `-showKnowledgeBase` / `-showDisplaySettings` 直达设置子页的启动参数（仅启动参数，不是界面按钮；Release 无 Mock、无调试入口）。M5 不新增任何运行态按钮/输入。
6. **讯飞 endpoint**：固定为 V2 endpoint `wss://office-api-ast-dx.iflyaisol.com/ast/communicate/si`（存于 config 但设置页不提供可编辑输入，避免误填）；讯飞凭证只填 AppID / APIKey / APISecret。
7. **设置页「隐私与数据」**：P0 无历史归档；提供隐私说明、「清空当前会话」（清空字幕/回答）与「清除全部密钥」（确认后删除四个 Keychain 项并把 `setupCompleted` 置 false，回到设置向导）。不实现历史记录页。

---

## 1. 需求场景与处理逻辑

### 1.1 首次设置向导（docs/01 §1）

- 首次启动 `setupCompleted == false` 进入设置向导；向导是独立根视图，使用 `NavigationStack` + `Form`，可以有按钮/输入；运行态仍是独立根视图，不隐藏按钮假装全屏。
- 步骤顺序：
  1. **欢迎与模式说明**：说明静译只收音、不发声，英文声音来自另一台设备；首次需要授权麦克风；按钮「开始设置」。
  2. **残留凭证显式选择（仅当发现旧 Keychain 值）**：文案「发现本机钥匙串里有之前保存的凭证」，两个按钮「使用这些凭证继续」/「清除旧凭证并重新填写」；不得静默沿用（R8）。
  3. **讯飞凭证与测试**：AppID 普通输入；APIKey / APISecret 使用 `SecureField`；显示/隐藏切换可选；「测试连接」异步显示「正在连接…」「测试成功：已收到识别/翻译结果」「失败：中文可读错误」；测试通过才允许下一步；测试绝不能把密钥写进日志或错误文本。
  4. **DeepSeek / OpenAI 兼容服务**：服务商预设 DeepSeek / OpenAI / 自定义（仅影响预填 Base URL 与默认模型）；Base URL、模型名、API Key；默认 DeepSeek：Base URL `https://api.deepseek.com`，默认模型 `deepseek-flash`（按既有 2026-12-27 覆盖决定，可选 `deepseek-v4-pro` 由用户手填）；「测试连接」发送最小流式请求并确认收到非空文本；测试通过才允许下一步。
  5. **备课资料**：显示当前知识库状态/条目数，可打开 `KnowledgeBaseView` 导入 JSON/Markdown/TXT、快速添加问答、测试检索；可留空，但明确显示「留空时所有回答都会是 AI 综合回答」。
  6. **显示与规则确认**：显示默认规则（停顿 2.2 秒成段、最长 25 秒或 900 字符强制成段、问句立即回答、备课优先）；提供自动回答规则编辑（2.2 / 25 / 900，恢复默认）与显示设置入口；确认后可下一步。
  7. **授权与全屏准备**：麦克风权限状态与「授权麦克风」/「去系统设置」；展示专注模式与引导式访问说明（逐字包含 docs/01 §3.6 文案）；可打开全屏字幕预览；最后按钮「开始全自动字幕」，写入 `setupCompleted = true` 并进入运行态。
- 向导底部提供「上一步 / 下一步」；`canAdvanceSetup` 统一控制按钮可用性，AppModel 的 `advanceSetup()` 再次校验，防止绕过。
- 设置向导退出/重进时保留已保存的 Keychain/配置；已保存的凭证可预填（但 `setupCompleted == false` 时先走显式选择步骤）。

### 1.2 已配置后的冷启动与自动运行（docs/01 §2.1、docs/02 §6.1）

- `AppModel.bootstrap()` 检查：
  - `setupCompleted == true`；
  - Keychain 读取成功且讯飞三要素（`xunfei.appId` / `xunfei.apiKey` / `xunfei.apiSecret`）非空；
  - LLM 配置存在且有效（`llm.apiKey` 非空、`llmBaseURL` 通过 `LLMURLNormalizer` 的 https 校验、`llmModel` 非空）；
  - 麦克风权限为 `.granted`。
- 全部满足：模式切到 `.runtime`，直接显示 `SubtitleStageView`，自动启动音频采集、V2 引擎与协调器，不显示「开始」按钮/确认弹窗；字幕/回答从空开始。
- 任一不满足：进入 `.setup(route)` 对应步骤并显示缺少项的中文提示（不闪设置页、不崩溃）：
  - `setupCompleted == false` → 欢迎步（若有旧 Keychain 值，下一步先显示残留凭证选择）；
  - 缺少讯飞凭证 → 讯飞步骤；缺少/无效 LLM 配置 → AI 步骤；缺少麦克风权限 → 授权与全屏准备步骤；
  - `setupCompleted == true` 但 Keychain 读取抛错（重装/迁移/钥匙串错误）→ 讯飞步骤并提示「读取本机凭证失败，请重新填写」（不显示原始错误/密钥）。
- 冷启动加载期间显示纯色暖纸白空舞台（`.loading`），不先显示设置再闪切。

### 1.3 Keychain（docs/02 §9.1、R8）

- `KeychainStore` 使用 Security 框架 `kSecClassGenericPassword`；`service = "com.jingyi.ipad"`；account：
  - `xunfei.appId`
  - `xunfei.apiKey`
  - `xunfei.apiSecret`
  - `llm.apiKey`
- 安全属性：`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`；不设置 iCloud 同步（不传 `kSecAttrSynchronizable`）。
- 读取区分 `errSecItemNotFound`（返回 nil）与其他错误（抛 `KeychainError`）；写入先 `SecItemUpdate`，未找到再 `SecItemAdd`；删除 `errSecItemNotFound` 视为成功。
- 错误只包含状态码与中文简述，绝不包含密钥值；`KeychainStore` 不实现 `CustomStringConvertible`，不打印/不写 OSLog。
- 测试通过 `KeychainBackend` 协议注入内存假实现，单元测试不访问真实钥匙串（满足 docs/02 §8「没有钥匙串的模拟器环境」）。
- R8：
  - `setupCompleted == true` 正常启动时照常读取，不自动清空；
  - `setupCompleted == false` 首次向导若 `hasAnyCredentials()` 为真，不静默沿用，显示显式选择；「使用这些凭证继续」预填并继续，「清除旧凭证并重新填写」调用 `deleteAll()` 并清空表单；
  - 设置页始终提供「清除全部密钥」，二次确认后删除四个 Keychain 项并将 `setupCompleted` 置 false。

### 1.4 非机密配置持久化（docs/02 §9.2、§9.3）

- `AppConfig`（Codable/Equatable/Sendable）：
  ```swift
  struct AppConfig: Codable, Equatable, Sendable {
      var schemaVersion: Int = 1
      var setupCompleted: Bool = false
      var xunfeiEndpoint: String = XunfeiV2Auth.endpointURLString
      var llmBaseURL: String = LLMConfiguration.defaultBaseURL
      var llmModel: String = LLMConfiguration.defaultModel
      var policy: AutoAnswerPolicy = AutoAnswerPolicy()
      var autoAnswerQuestions: Bool = true
      var autoAnswerStatements: Bool = true
  }
  ```
  - 不含任何密钥字段；`llmBaseURL` / `llmModel` / endpoint / policy 可持久化。
  - 解码使用 `decodeIfPresent` 缺省回退默认值，兼容旧/缺字段 JSON；`policy` 校验范围：`statementFlushDelay` 0.5–10（默认 2.2）、`maxParagraphDuration` 5–120（默认 25）、`maxParagraphChars` 200–3000（默认 900）、`contextCount` 1–10（默认 4）；非有限数/越界 clamp 或回退默认。
- `AppConfigStore`（`@MainActor @Observable`）：
  - 路径 `Application Support/JingYi/config.json`（测试可注入临时目录）；`FileManager` 可注入；
  - 读取：文件不存在 → 默认配置；JSON 损坏/解码失败 → 回退默认配置并记录 `lastLoadError = "配置文件损坏，已使用默认配置"`，不崩溃；
  - 写入：先创建目录，`JSONEncoder` 编码，`data.write(to:options:.atomic)`；失败抛 `AppConfigError.persistenceFailed`，不静默吞掉；
  - `update(_:)` 事务化：在副本上修改 → sanitize → 原子写盘成功后才替换内存 `config`，UI 通过 Observation 刷新。
- 显示字号仍由 `DisplaySettingsStore`（`display.fontScale`，UserDefaults）负责，不改其语义与测试。

### 1.5 测试连接（docs/01 §6.2、docs/03 §3.4）

- 统一结果类型：
  ```swift
  struct ConnectionTestResult: Equatable, Sendable {
      let success: Bool
      let message: String
  }
  ```
  成功/失败消息只含中文简述，不含密钥、完整 URL query、原始服务端响应。
- **LLM 测试连接** `LLMConnectionTester: LLMConnectionTesting`：
  - 输入 `LLMConfiguration`；复制配置并把 `maxTokens` 设为 8（其余 baseURL/model/apiKey 保持；`allowInsecureHTTP` 保持 false）；
  - 通过注入的 `LLMClientFactory` 创建**同一个** `OpenAICompatibleLLMClient` 类型（真实实现），发送：
    - system：`Reply with OK.`
    - user：`ping`
  - 收集流式 delta，只要收到非空（trim 后非空）文本即成功；空流/错误映射为中文失败消息（使用 `LLMClientError.userMessage`）；
  - 不经过 `KnowledgeStore`/`PreparedRetriever`，不影响索引；不修改正式配置。
  - 单测注入 `FakeLLMClient` 验证消息、maxTokens=8、成功/空流/401/429/网络错误映射；不访问真实网络。
- **讯飞测试连接** `XunfeiConnectionTester: XunfeiConnectionTesting`：
  - 输入 `XunfeiCredentials`（AppID/APIKey/APISecret）+ `requestMicrophone: Bool`；
  - 校验三要素非空；
  - 麦克风权限：若 `.undetermined` 且 `requestMicrophone == true`（设置向导第 2 步）则请求授权；若拒绝/未授权返回「麦克风权限未授权，请先授权麦克风」（设置页传 `requestMicrophone: false`，未授权时提示去设置向导授权，不弹框）；
  - 用注入的 `XunfeiV2EngineConfiguration` 工厂创建真实 `XunfeiV2TranslationEngine`（默认实现）与注入的 `AudioChunkSource`（默认 `AudioCaptureService`）；
  - 流程：`engine.connect()` 校验握手 `extra_func.trans.code == 0` → `audio.start()` → 采集约 2 秒（`captureDuration = 2.0`）推给引擎 → `audio.stop()` → 继续监听引擎事件，最多 `translationTimeout = 6.0` 秒，等待至少一条同时满足 `english` 非空且 `chinese` 非空的 `.caption` → 成功「测试成功：已收到识别/翻译结果」；握手失败/超时/引擎 `.failed` 返回中文失败消息（如「测试超时：未收到翻译结果」），最后 `engine.finish()`/`disconnect()` 清理；
  - 不切换其他方案；不读取/打印完整 query/密钥/原始响应；测试通过协议注入假引擎/假音频流，不访问真实网络/麦克风。
  - 依赖：`AudioChunkSource` 协议（`chunks` / `events` / `start()` / `stop()` / `suspendForBackground()` / `resumeIfSuspended()`），`AudioCaptureService` 通过扩展遵循；测试用 `FakeAudioChunkSource`。

### 1.6 AppModel 状态机与依赖装配（docs/02 §6、§10）

```swift
enum AppMode: Equatable {
    case loading
    case setup(SetupStep)
    case runtime
    case settings
}

enum SetupStep: Equatable {
    case welcome
    case recoveredCredentials
    case xunfei
    case llm
    case knowledge
    case displayAndRules
    case permissionsAndReady
}

enum AppScenePhase: Equatable {
    case active
    case inactive
    case background
}
```

`AppModel`（`@MainActor @Observable final class`）持有：
- `AppConfigStore`、`KeychainStore`、`KnowledgeStore`、`DisplaySettingsStore`；
- `AudioChunkSource`（默认 `AudioCaptureService`）、`MicrophonePermissionProviding`（默认系统 `AVAudioApplication` 包装）、`IdleTimerControlling`（默认 `UIApplication.shared.isIdleTimerDisabled` 包装）；
- 工厂：`engineFactory: (XunfeiV2EngineConfiguration) -> SpeechTranslationEngine`（默认 `XunfeiV2TranslationEngine`）、`llmClientFactory: (LLMConfiguration) -> LLMClient`（默认 `OpenAICompatibleLLMClient`）；
- 测试服务：`xunfeiTester: XunfeiConnectionTesting`、`llmTester: LLMConnectionTesting`；
- 运行时对象：`engine`、`coordinator: AutoSessionCoordinator?`、`chunkTask`、`audioEventTask`、`activeRuntimeConfig`（用于判断设置修改后是否重建）；
- 表单草稿：`xunfeiAppId` / `xunfeiAPIKey` / `xunfeiAPISecret`、`llmBaseURL` / `llmModel` / `llmAPIKey`（只存内存，不写日志/不实现 CustomStringConvertible）；
- 测试状态：`xunfeiTestState` / `llmTestState`（`.idle` / `.testing` / `.success(String)` / `.failure(String)`）及已测试快照（当前字段与快照不一致时通过状态自动失效）；
- 通知/错误：`setupNotice`、`settingsNotice`、`lastRuntimeError`（仅中文简述）；
- 只读状态：`mode`、`microphoneStatus`、`hasResidualCredentials`、`residualDecisionMade`、`canEnterRuntime`、`xunfeiConfigured`、`llmConfigured` 等。

关键流程：
- `bootstrap()`：只执行一次；读取 Keychain/配置/权限状态；决定 `.runtime` 或 `.setup(step)`；若 runtime 立即 `startRuntime()`；若 `.setup` 预填已保存的非残留凭证/配置（`setupCompleted == false` 且有旧凭证时不预填，先显式选择）。
- 设置向导动作：`advanceSetup()` / `goBackSetup()` / `useResidualCredentials()` / `clearResidualCredentials()` / `runXunfeiTest(requestMicrophone:)` / `runLLMTest()` / `saveXunfeiCredentials()` / `saveLLMConfiguration()` / `requestMicrophonePermission()` / `completeSetupAndEnterRuntime()`；Keychain 写失败/配置写失败抛错并显示中文错误，不进入下一步。
- `startRuntime()`：
  1. 校验配置/凭证/权限；若不可用回到 `.setup` 对应步骤；
  2. 用当前配置创建 `XunfeiV2EngineConfiguration` 与 `LLMConfiguration`（apiKey 从 Keychain 内存读取）；
  3. 若已有 coordinator 且配置相同且处于挂起状态 → 恢复（见生命周期）；否则 `await` 停止旧 coordinator、`audioCapture.stop()`、取消旧任务，新建 engine + LLMClient + `AutoSessionCoordinator`（`policy: config.policy`、`candidatesProvider: knowledge.candidates(for:)`）；
  4. 设置 `idleTimer.setIdleTimerDisabled(true)`；`try audioCapture.start()`（失败 → 回 `.setup(.permissions)` 并提示，运行态不弹权限框）；
  5. 启动音频转发任务（`for await chunk in audioCapture.chunks { await engine.push(chunk) }`）与音频事件监听任务；
  6. `await coordinator.start()`（连接 V2 引擎；失败由 coordinator 显示 `.failed` 中文提示，不切其他方案）。
- 配置变更后重新进入运行态：比较 `XunfeiV2EngineConfiguration` + `LLMConfiguration` + `AutoAnswerPolicy`，不同则重建 coordinator/engine/client 并从空舞台开始；相同则恢复挂起会话。
- `handleScenePhase(_:)`：
  - `.active`：若 `.runtime` 且未运行 → `startRuntime()`；若挂起 → 恢复音频采集与 `coordinator.resumeIfNeeded()`；更新 idle timer；若 `.setup`/`.settings` 不启动运行态；
  - `.inactive` / `.background`：若 `.runtime` → `audioCapture.suspendForBackground()` + `await coordinator.suspendForBackground()`（R5：取消计时器/pending/未开始与 streaming 回答、保留已显示正文、`engine.finish()`）；不重放旧任务；更新 idle timer。
- `showSettingsFromRuntime()`（隐藏手势确认后）：暂停会话（同上 suspend 语义）、取消音频转发/事件任务（保留 coordinator 挂起态）、切 `.settings`、`idleTimer.setIdleTimerDisabled(false)`；从设置返回运行态时按配置是否变更决定恢复或重建。
- 音频事件处理：
  - `.interrupted`：若 runtime active → `await coordinator.suspendForBackground()` 并 `coordinator.setAudioNotice("音频中断，正在恢复…")`；
  - `.resumed`：若 runtime active 且非后台挂起 → `try? audioCapture.resumeIfSuspended()`、`coordinator.setAudioNotice(nil)`、`await coordinator.resumeIfNeeded()`；
  - `.routeChanged` / `.mediaServicesReset`：若 runtime active → `await coordinator.reconnectEngineForAudioChange()`（`engine.finish()` 后 `engine.connect()` 新会话/新 uuid/utc；不清空字幕/回答）；
  - 后台挂起期间忽略音频事件，避免与 scenePhase 暂停竞争。
- `clearAllCredentials()`：确认后 `keychain.deleteAll()`、配置 `setupCompleted = false` 原子保存、停止运行态、清空草稿与测试状态、切 `.setup(.welcome)`；Keychain 删除失败显示中文错误且不静默吞掉。
- `resetCurrentSession()`（隐私页「清空当前会话」）：`coordinator.resetSession()` + `audioCapture`/engine 按需重置；仅清空当前字幕/回答，不删知识库/配置/Keychain。

### 1.7 根视图与全屏运行（docs/01 §2、§3.6、§6）

- `JingYiApp` 保持唯一入口，`RootView` 创建唯一 `AppModel`：
  ```swift
  switch model.mode {
  case .loading: DisplayStyle.paper.ignoresSafeArea()
  case .setup: SetupFlowView(model: model)
  case .runtime: SubtitleStageView(coordinator: ..., displaySettings: model.displaySettings, onExitRequested: ...)
  case .settings: SettingsHomeView(model: model)
  }
  ```
- `RootView` 监听 `scenePhase`，把 SwiftUI `ScenePhase` 映射为 `AppScenePhase` 调用 `model.handleScenePhase`；`.task { await model.bootstrap() }`。
- 运行态根视图直接是 `SubtitleStageView`（无 `NavigationStack`/`TabView`/工具栏/状态栏/键盘）；`statusBarHidden(true)`、`persistentSystemOverlays(.hidden)`、`DisplayStyle.paper.ignoresSafeArea()`；`AppModel` 在 runtime 时设置 `isIdleTimerDisabled = true`，离开 runtime 恢复 false。
- 隐藏入口（docs/01 §2.3）：`RuntimeExitGestureView.swift` 独立文件实现左上角 64×64pt 透明区域四指长按 2.5 秒（`UILongPressGestureRecognizer`，`numberOfTouchesRequired = 4`，`minimumPressDuration = 2.5`）；触发后显示极简确认遮罩（「进入设置」/「继续字幕」）；确认后调用 `onExitRequested` 暂停会话进入设置。遮罩只在手势触发后出现，平时不可见、不显示图标；确认遮罩代码放在独立文件，`SubtitleStageView` 本身仍通过无控件静态审计。
- `SubtitleStageView` 保持 `let coordinator` / `let displaySettings`、双栏布局、演示标识、`await coordinator.start()`（AppModel 已启动时 coordinator 幂等返回；DEBUG Mock 演示由它启动）；新增 `onExitRequested: () -> Void = {}` 与隐藏手势覆盖层；不在运行态增加任何常驻控件。
- DEBUG：
  - `-showDemoStage` 显示 Mock 翻译引擎 + MockLLMClient 的演示舞台（`isDemo: true`，明显「演示模式」，不进入正式流程）；
  - 保留 `-showKnowledgeBase` / `-showDisplaySettings` 直达设置子页的调试启动参数（仅 DEBUG 分支）；
  - Release 无 Mock、无调试入口；正式冷启动按 AppModel 自动进入 setup 或 runtime。
- `SettingsHomeView`（从隐藏手势进入或配置不完整时）：
  - 状态摘要：讯飞（已配置/未配置）、AI 回答（已配置/未配置）、备课知识库（N 条）、麦克风权限（已授权/未授权）；
  - 主按钮「开始全自动字幕」（配置完整且已授权后可用；点击 `enterRuntime` 或 `completeSetupAndEnterRuntime`）；
  - 子页：`讯飞同传设置`、`AI 回答设置`、`备课知识库`、`自动回答规则`、`显示设置`、`隐私与数据`、`使用说明`；
  - 每个设置页保存成功/失败有中文提示；密钥输入用 `SecureField`，保存写入 Keychain；测试连接状态展示「正在连接…」/成功/失败；测试不写日志/不泄露密钥；
  - 「隐私与数据」：隐私说明、「清空当前会话」、「清除全部密钥」（二次确认）；
  - 「使用说明」：引导式访问/专注模式步骤（逐字包含 docs/01 §3.6 文案）、已知限制（锁屏/切其他 App/重启无法自行恢复；再次打开 App 自动运行；无后台常驻录音；系统通知/辅助触控无法隐藏；不会自动清空 Keychain）。

### 1.8 设置向导/设置页视图拆分

- `JingYi/UI/Setup/SetupFlowView.swift`：向导容器（`NavigationStack` + `Form` + 底部上一步/下一步按钮），按 `model.mode` 的 `SetupStep` 切换内容；步骤标题/进度；失败/提示文案；残留凭证显式选择；权限授权按钮与去系统设置按钮；全屏准备文案；`StagePreviewView` 预览入口；完成按钮。
- `JingYi/UI/Settings/CredentialFormSections.swift`：可复用 `XunfeiCredentialsFormSection(model:allowsMicrophonePrompt:)`、`LLMConfigurationFormSection(model:)`（字段、SecureField、预设 Picker、测试连接按钮、状态文案、`SecureField` 输入）；向导第 2/3 步与设置页共用，避免重复。
- `JingYi/UI/Settings/SettingsHomeView.swift`：`NavigationStack` + `Form` 首页与状态摘要、开始按钮、子页 NavigationLink、清除全部密钥入口/确认。
- `JingYi/UI/Settings/XunfeiSettingsView.swift`、`LLMSettingsView.swift`：设置子页（无嵌套 NavigationStack，作为 NavigationLink 目标），保存按钮调用 AppModel。
- `JingYi/UI/Settings/AutoAnswerRulesView.swift`：2.2s / 25s / 900 字符编辑（Stepper/TextField 约束范围）、恢复默认；复用 `AutoAnswerRulesSection` 供向导第 5 步。
- `JingYi/UI/Settings/PrivacySettingsView.swift`、`UsageInstructionsView.swift`：隐私/清空当前会话/清除全部密钥；使用说明与限制。
- `JingYi/UI/Setup/StagePreviewView.swift`：用固定示例字幕/回答 + `LiveCaptionColumn`/`AIAnswerColumn` 预览全屏双栏，无网络/无控件（仅导航返回）。
- `KnowledgeBaseView` / `DisplaySettingsView`：增加 `var embedded: Bool = false`，`embedded == true` 时不包裹 `NavigationStack`，供 `SettingsHomeView`/`SetupFlowView` 的 NavigationLink 使用；默认仍保留 `NavigationStack` 兼容既有入口与静态检查。

---

## 2. 架构与数据流

```text
JingYiApp
  └─ RootView (scenePhase → AppModel.handleScenePhase)
       ├─ .loading  → 暖纸白空舞台
       ├─ .setup(step) → SetupFlowView(model)
       │     ├─ 欢迎/残留凭证显式选择
       │     ├─ 讯飞凭证 + 测试连接 → XunfeiConnectionTester → XunfeiV2TranslationEngine + AudioCaptureService
       │     ├─ LLM 配置 + 测试连接 → LLMConnectionTester → OpenAICompatibleLLMClient (maxTokens 8)
       │     ├─ 知识库（KnowledgeBaseView embedded）
       │     ├─ 规则/显示（AutoAnswerRulesSection / DisplaySettingsView embedded）
       │     └─ 权限/全屏准备/预览 → 开始全自动字幕
       ├─ .runtime → SubtitleStageView(coordinator, displaySettings, onExitRequested)
       │     ├─ 隐藏手势 RuntimeExitGestureView（独立文件，四指长按 2.5s → 确认遮罩）
       │     └─ AppModel 管理 AudioCaptureService.chunks → engine.push；engine.events → coordinator
       └─ .settings → SettingsHomeView(model)
             ├─ XunfeiSettingsView / LLMSettingsView（测试连接/保存）
             ├─ KnowledgeBaseView(embedded) / AutoAnswerRulesView / DisplaySettingsView(embedded)
             ├─ PrivacySettingsView（清空当前会话 / 清除全部密钥）
             └─ UsageInstructionsView

持久化：
  Keychain (Security, service com.jingyi.ipad)
    ├─ xunfei.appId / xunfei.apiKey / xunfei.apiSecret / llm.apiKey
  Application Support/JingYi/config.json (atomic, schemaVersion 1)
    └─ setupCompleted / xunfeiEndpoint / llmBaseURL / llmModel / policy / autoAnswer
  Application Support/JingYi/knowledge/documents.json (既有 KnowledgeStore)
  UserDefaults display.fontScale (既有 DisplaySettingsStore)
```

设计决定：
- **单一 AppModel 装配**：engine/LLMClient/coordinator 由 AppModel 按当前配置创建；`AutoSessionCoordinator` 不直接创建真实网络依赖；测试注入假工厂/假音频/假权限/假时钟。
- **真实网络仍只在既有两处**：`URLSession` 仅在 `LLMClient.swift` 与 `XunfeiV2TranslationEngine.swift`；M5 新增代码不引入新的网络客户端；测试连接复用这两个真实客户端类型，但单测注入假实现。
- **无密钥泄漏**：`AppConfig` 无密钥字段；`KeychainStore` 错误/描述无值；`XunfeiCredentials`/`LLMConfiguration` 不实现 `CustomStringConvertible`；任何 `notice`/测试结果只含中文简述与状态码。
- **运行态无控件**：`SubtitleStageView`/`LiveCaptionColumn`/`AIAnswerColumn` 仍不含 `Button`/`TextField`/`SecureField`/`NavigationStack`/`TabView`/`Slider`/`Stepper`/`Toggle`/`Link`/`Menu`/`toolbar`；确认遮罩与四指手势在独立 `RuntimeExitGestureView.swift`。
- **生命周期唯一入口**：`AppModel` 处理 `scenePhase`、音频事件、idle timer、进入/离开 runtime；`SubtitleStageView` 不负责 stop，避免与 AppModel 竞争。

---

## 3. 受影响文件

> 路径均为绝对路径（工作区根 `C:\Users\15986\ComateProjects\面试软件`）。

| 文件 | 类型 | 内容 |
|---|---|---|
| `C:\Users\15986\ComateProjects\面试软件\JingYi\Config\KeychainStore.swift` | 新增 | `KeychainAccount`（4 项）、`KeychainError`、`KeychainBackend`、`SecurityKeychainBackend`、`KeychainStore`、`XunfeiCredentials`；Security 读写/更新/删除/删除全部；R8 查询辅助；无密钥日志/描述 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\Config\AppConfig.swift` | 新增 | `AppConfig`（Codable 缺省解码 + policy 校验）、`AppConfigStore`（`config.json` 原子持久化/损坏回退/`update` 事务）、`AppConfigError` |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\App\LifecycleSupport.swift` | 新增 | `AudioChunkSource` 协议（`AudioCaptureService` 扩展遵循）、`MicrophonePermissionProviding`/`SystemMicrophonePermissionProvider`、`IdleTimerControlling`/`SystemIdleTimerController`（`UIApplication.shared.isIdleTimerDisabled`）、`SystemSettingsURL`（`UIApplication.openSettingsURLString`）；仅此文件导入 UIKit 使用 `UIApplication` |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\App\ConnectionTesting.swift` | 新增 | `ConnectionTestResult`、`LLMConnectionTesting`/`LLMConnectionTester`、`XunfeiConnectionTesting`/`XunfeiConnectionTester`；LLM 最小流式测试（system `Reply with OK.` / user `ping` / `max_tokens: 8`）；讯飞 V2 握手 + 2s 麦克风/注入音频 + 等待中英 `.caption`；无检索/无降级/无密钥泄漏 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\App\AppModel.swift` | 新增 | `@MainActor @Observable final class AppModel`、`AppMode`/`SetupStep`/`AppScenePhase`/`ConnectionTestState`；bootstrap、setup 推进与门槛、Keychain/配置保存、测试连接、runtime 装配与音频转发、scenePhase 生命周期、音频事件恢复、隐藏手势进设置、清除全部密钥、清空会话、idle timer |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\Session\AutoSessionCoordinator.swift` | 修改 | 增加 `audioNotice`/`setAudioNotice(_:)` 并纳入 `runtimeNotice`；增加 `reconnectEngineForAudioChange()`（finish 后 connect 新会话，不清空字幕/回答）；保持既有 R5/取消/重连语义与测试 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\App\RootView.swift` | 修改 | 由 `AppModel` 驱动 `.loading`/`.setup`/`.runtime`/`.settings` 根视图；`scenePhase` 映射；DEBUG 仅保留 `-showDemoStage` 与既有 `-showKnowledgeBase`/`-showDisplaySettings` 直达参数；Release 无 Mock/无占位 `静译`（或仅 loading 空舞台） |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\UI\Runtime\SubtitleStageView.swift` | 修改 | 增加 `onExitRequested` 与 `RuntimeExitGestureView` 覆盖；保留无控件、双栏、共享字号、`statusBarHidden`/`persistentSystemOverlays`/`coordinator.start()`；不增加 Button/TextField 等标识符 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\UI\Runtime\RuntimeExitGestureView.swift` | 新增 | 左上角 64×64 透明四指长按 2.5s（UIKit `UILongPressGestureRecognizer`）与极简确认遮罩（「进入设置」/「继续字幕」）；平时不可见 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\UI\Setup\SetupFlowView.swift` | 新增 | 6 步向导 + 残留凭证显式选择 + 底部上一步/下一步/开始全自动字幕；步骤门槛与提示；权限按钮/去系统设置；全屏准备文案；预览入口 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\UI\Setup\StagePreviewView.swift` | 新增 | 用示例字幕/回答复用 `LiveCaptionColumn`/`AIAnswerColumn` 预览全屏双栏；无网络 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\UI\Settings\CredentialFormSections.swift` | 新增 | 可复用 `XunfeiCredentialsFormSection`、`LLMConfigurationFormSection`、`AutoAnswerRulesSection`（SecureField/预设/测试按钮/状态/规则编辑） |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\UI\Settings\SettingsHomeView.swift` | 新增 | 设置首页：状态摘要、主按钮「开始全自动字幕」、子页导航、清除全部密钥确认 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\UI\Settings\XunfeiSettingsView.swift` | 新增 | 讯飞凭证设置页（表单、测试连接、保存 Keychain、状态/错误） |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\UI\Settings\LLMSettingsView.swift` | 新增 | AI 回答设置页（预设、Base URL/模型/API Key、测试连接、保存配置与 Keychain） |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\UI\Settings\AutoAnswerRulesView.swift` | 新增 | 自动回答规则页（2.2s/25s/900、恢复默认） |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\UI\Settings\PrivacySettingsView.swift` | 新增 | 隐私说明、清空当前会话、清除全部密钥（二次确认） |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\UI\Settings\UsageInstructionsView.swift` | 新增 | 引导式访问/专注模式步骤与已知限制 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\UI\Settings\KnowledgeBaseView.swift` | 修改 | 增加 `var embedded: Bool = false`，嵌入时不重复包 `NavigationStack`；默认保持 `NavigationStack` 与既有全部文案/行为 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\UI\Settings\DisplaySettingsView.swift` | 修改 | 增加 `var embedded: Bool = false`，嵌入时不重复包 `NavigationStack`；默认保持 `NavigationStack` 与既有全部控件/预览 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\App\JingYiApp.swift` | 保持/小改 | 保持唯一 `WindowGroup { RootView() }`；RootView 内创建 AppModel（若需显式初始化再微调） |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\Helpers\M5TestDoubles.swift` | 新增 | `FakeKeychainBackend`、`FakeAudioChunkSource`、`FakeMicrophonePermissionProvider`、`FakeIdleTimerController`、`FakeXunfeiConnectionTester`、`FakeLLMConnectionTester`、`FakeSpeechTranslationEngine`（如与现有私有 fake 不冲突）等 |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\KeychainStoreTests.swift` | 新增 | 四个 account、service 常量、读写/更新/删除/deleteAll、not found vs error、错误不含值、R8 残留检测、XunfeiCredentials 存取 |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\AppConfigStoreTests.swift` | 新增 | 默认配置、round-trip、原子写文件位置、缺字段/损坏回退、policy clamp/非法值、update 失败不替换内存、setupCompleted |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\ConnectionTestingTests.swift` | 新增 | LLM 测试：消息/`max_tokens 8`/成功/空流/错误映射/无检索；讯飞测试：握手成功+中英 caption 成功、握手失败、无翻译超时、权限拒绝、清理/无降级、无密钥泄漏 |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\AppModelTests.swift` | 新增 | bootstrap 全部分支（未完成/残留 R8/缺凭证/缺 LLM/权限拒绝/损坏配置/Keychain 错误）、向导门槛与测试失效、保存失败、完成设置进入 runtime、runtime 启动音频/引擎/协调器、scenePhase 后台暂停/回前台恢复、音频中断/路由重连、隐藏手势进设置、配置变更重建、清除全部密钥、清空会话、idle timer 仅 runtime |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\AutoSessionCoordinatorTests.swift` | 修改 | 增加 audioNotice 优先级/清除、reconnectEngineForAudioChange 测试；既有测试保持 |
| `C:\Users\15986\ComateProjects\面试软件\.comate\specs\jingyi-m5-setup-lifecycle\verify_static.py` | 新增 | M5 静态校验（详见 §6） |
| 既有 8 个静态脚本（M0/M1/rework/M2/display/M3/M4/V2） | 修改 | `allowed_imports` 加入 `Security`/`UIKit`；RootView 断言更新为 AppModel + DEBUG 入口；M0 placeholder 断言更新；测试计数下限；M3 `SubtitleStageView` 保持 `await coordinator.start()`；M4/display `NavigationStack` 仍存在（embedded 参数） |
| `C:\Users\15986\ComateProjects\面试软件\README.md` | 修改 | M5 状态、文件树、验证矩阵、待验证清单、调试入口、配置/Keychain/测试连接说明；不修改冻结 v1.2 原文 |

不改：`JingYi/Engines/Xunfei/**` V1 占位文件与测试、`XunfeiV2` 协议实现（除不改；M5 只调用）、`KnowledgeStore` 持久化路径/检索逻辑、`LLMClient` 核心请求/SSE 逻辑（测试连接复用）、`JingYi-iPad-Framework-v1.2/**`、`.github/workflows/ios-test.yml`、`codemagic.yaml`。

---

## 4. 实现细节（关键接口与代码骨架）

### 4.1 `KeychainStore.swift`

```swift
import Foundation
import Security

enum KeychainAccount: String, CaseIterable, Sendable {
    case xunfeiAppId = "xunfei.appId"
    case xunfeiAPIKey = "xunfei.apiKey"
    case xunfeiAPISecret = "xunfei.apiSecret"
    case llmAPIKey = "llm.apiKey"
}

enum KeychainError: Error, Equatable, LocalizedError {
    case unexpectedStatus(OSStatus)
    case invalidUTF8Data
    var errorDescription: String? {
        switch self {
        case .unexpectedStatus(let status): return "钥匙串操作失败（\(status)）"
        case .invalidUTF8Data: return "钥匙串数据格式无效"
        }
    }
}

struct XunfeiCredentials: Equatable, Sendable {
    var appId: String
    var apiKey: String
    var apiSecret: String
    var isComplete: Bool { !appId.trimmed.isEmpty && !apiKey.trimmed.isEmpty && !apiSecret.trimmed.isEmpty }
}

protocol KeychainBackend: AnyObject {
    func read(service: String, account: String) throws -> String?
    func write(service: String, account: String, value: String) throws
    func delete(service: String, account: String) throws
}

final class SecurityKeychainBackend: KeychainBackend {
    // kSecClassGenericPassword + kSecAttrService + kSecAttrAccount
    // 写入：SecItemUpdate；errSecItemNotFound → SecItemAdd + kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    // 读取：SecItemCopyMatching(kSecReturnData/kSecMatchLimitOne)；errSecItemNotFound → nil
    // 删除：SecItemDelete；errSecItemNotFound → 成功
    // 错误只抛 KeychainError.unexpectedStatus(status)
}

final class KeychainStore {
    static let service = "com.jingyi.ipad"
    private let backend: KeychainBackend
    init(backend: KeychainBackend = SecurityKeychainBackend()) { self.backend = backend }

    func read(_ account: KeychainAccount) throws -> String?
    func save(_ value: String, for account: KeychainAccount) throws
    func delete(_ account: KeychainAccount) throws
    func deleteAll() throws
    func hasAnyCredentials() throws -> Bool
    func loadXunfeiCredentials() throws -> XunfeiCredentials?
    func saveXunfeiCredentials(_ credentials: XunfeiCredentials) throws
    func loadLLMAPIKey() throws -> String?
    func saveLLMAPIKey(_ apiKey: String) throws
}
```

### 4.2 `AppConfig.swift`

```swift
enum AppConfigError: Error, Equatable, LocalizedError {
    case persistenceFailed
    var errorDescription: String? { "配置保存失败，请稍后重试" }
}

struct AppConfig: Codable, Equatable, Sendable {
    var schemaVersion: Int = 1
    var setupCompleted: Bool = false
    var xunfeiEndpoint: String = XunfeiV2Auth.endpointURLString
    var llmBaseURL: String = LLMConfiguration.defaultBaseURL
    var llmModel: String = LLMConfiguration.defaultModel
    var policy: AutoAnswerPolicy = AutoAnswerPolicy()
    var autoAnswerQuestions: Bool = true
    var autoAnswerStatements: Bool = true

    init(from decoder: Decoder) throws { /* decodeIfPresent + defaults */ }
    static func sanitized(_ config: AppConfig) -> AppConfig { /* policy clamp/fallback */ }
}

@MainActor
@Observable
final class AppConfigStore {
    static let fileName = "config.json"
    @ObservationIgnored private let directoryURL: URL
    @ObservationIgnored private let fileURL: URL
    @ObservationIgnored private let fileManager: FileManager
    private(set) var config: AppConfig
    private(set) var lastLoadError: String?

    init(directory: URL? = nil, fileManager: FileManager = .default)
    func update(_ mutate: (inout AppConfig) -> Void) throws
}
```

### 4.3 `ConnectionTesting.swift`

```swift
struct ConnectionTestResult: Equatable, Sendable {
    let success: Bool
    let message: String
    static func success(_ message: String) -> ConnectionTestResult
    static func failure(_ message: String) -> ConnectionTestResult
}

protocol LLMConnectionTesting: AnyObject {
    @MainActor func test(configuration: LLMConfiguration) async -> ConnectionTestResult
}

final class LLMConnectionTester: LLMConnectionTesting {
    private let clientFactory: (LLMConfiguration) -> LLMClient
    init(clientFactory: @escaping (LLMConfiguration) -> LLMClient)
    @MainActor func test(configuration: LLMConfiguration) async -> ConnectionTestResult {
        var testConfig = configuration
        testConfig.maxTokens = 8
        let client = clientFactory(testConfig)
        let messages = [
            ChatMessage(role: .system, content: "Reply with OK."),
            ChatMessage(role: .user, content: "ping")
        ]
        // 遍历 stream；收到 trim 后非空 delta → success；空流 → failure("AI 返回了空回答")；错误 → failure(LLMClientError.userMessage)
    }
}

protocol XunfeiConnectionTesting: AnyObject {
    @MainActor func test(credentials: XunfeiCredentials, requestMicrophone: Bool) async -> ConnectionTestResult
}

final class XunfeiConnectionTester: XunfeiConnectionTesting {
    // 依赖：endpoint/appId/apiKey/apiSecret → XunfeiV2EngineConfiguration 工厂；
    // AudioChunkSource；MicrophonePermissionProviding；captureDuration=2.0；translationTimeout=6.0；sleep 可注入
    // 1) 校验三要素；2) 权限检查/按需请求；3) engine.connect() 握手；4) audio.start() + 2s 推流；
    // 5) 监听 events 等待同时含非空英文与中文的 .caption；6) 成功/超时/失败中文消息；7) 清理 audio/engine
}
```

### 4.4 `LifecycleSupport.swift`

```swift
import Foundation
import UIKit

protocol AudioChunkSource: AnyObject {
    var chunks: AsyncStream<AudioChunk> { get }
    var events: AsyncStream<AudioCaptureEvent> { get }
    func start() throws
    func stop()
    func suspendForBackground()
    func resumeIfSuspended() throws
}
extension AudioCaptureService: AudioChunkSource {}

protocol MicrophonePermissionProviding: AnyObject {
    func currentStatus() -> MicrophonePermissionStatus
    func request() async -> Bool
}
final class SystemMicrophonePermissionProvider: MicrophonePermissionProviding { ... }

protocol IdleTimerControlling: AnyObject {
    func setIdleTimerDisabled(_ disabled: Bool)
}
final class SystemIdleTimerController: IdleTimerControlling {
    func setIdleTimerDisabled(_ disabled: Bool) {
        UIApplication.shared.isIdleTimerDisabled = disabled
    }
}

enum SystemSettingsURL {
    static var settingsURLString: String { UIApplication.openSettingsURLString }
}
```

### 4.5 `AppModel.swift`（核心 API 摘要）

```swift
@MainActor
@Observable
final class AppModel {
    enum ConnectionTestState: Equatable { case idle, testing, success(String), failure(String) }

    private(set) var mode: AppMode = .loading
    private(set) var coordinator: AutoSessionCoordinator?
    let configStore: AppConfigStore
    let knowledgeStore: KnowledgeStore
    let displaySettings: DisplaySettingsStore
    // 草稿（@Observable 属性，供表单绑定；不写日志）
    var xunfeiAppId: String = ""
    var xunfeiAPIKey: String = ""
    var xunfeiAPISecret: String = ""
    var llmBaseURL: String = LLMConfiguration.defaultBaseURL
    var llmModel: String = LLMConfiguration.defaultModel
    var llmAPIKey: String = ""
    private(set) var xunfeiTestState: ConnectionTestState = .idle
    private(set) var llmTestState: ConnectionTestState = .idle
    private(set) var microphoneStatus: MicrophonePermissionStatus = .undetermined
    private(set) var hasResidualCredentials = false
    private(set) var residualDecisionMade = false
    private(set) var setupNotice: String?
    private(set) var settingsNotice: String?

    var xunfeiConfigured: Bool { ... }        // 已保存 Keychain 三要素完整
    var llmConfigured: Bool { ... }           // 已保存 Keychain key + 合法 baseURL/model
    var canEnterRuntime: Bool { ... }         // 配置完整 + 麦克风已授权 + setupCompleted
    var canAdvanceSetup: Bool { ... }         // 按当前 SetupStep 判断（见 §1.1/§0.3）
    var llmProviderPreset: LLMProviderPreset { ... }

    func bootstrap() async
    func handleScenePhase(_ phase: AppScenePhase) async
    func advanceSetup()
    func goBackSetup()
    func useResidualCredentials()
    func clearResidualCredentials()
    func runXunfeiTest(requestMicrophone: Bool) async
    func runLLMTest() async
    func saveXunfeiCredentials() throws
    func saveLLMConfiguration() throws
    func applyLLMProviderPreset(_ preset: LLMProviderPreset)
    func requestMicrophonePermission() async
    func updatePolicy(_ policy: AutoAnswerPolicy) throws
    func completeSetupAndEnterRuntime() async
    func enterRuntime() async
    func showSettingsFromRuntime() async
    func clearAllCredentials() async
    func resetCurrentSession()
    func refreshMicrophoneStatus()
}
```

### 4.6 `RootView.swift`（目标骨架）

```swift
@MainActor
struct RootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: AppModel

    init() { _model = State(initialValue: AppModel()) }

    var body: some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-showDemoStage") {
            demoStage // MockTranslationEngine + MockLLMClient + isDemo: true
        } else if ProcessInfo.processInfo.arguments.contains("-showKnowledgeBase") {
            KnowledgeBaseView(store: model.knowledgeStore)
        } else if ProcessInfo.processInfo.arguments.contains("-showDisplaySettings") {
            DisplaySettingsView(store: model.displaySettings)
        } else {
            appRoot
        }
        #else
        appRoot
        #endif
    }

    private var appRoot: some View {
        Group {
            switch model.mode {
            case .loading:
                DisplayStyle.paper.ignoresSafeArea()
            case .setup:
                SetupFlowView(model: model)
            case .runtime:
                if let coordinator = model.coordinator {
                    SubtitleStageView(
                        coordinator: coordinator,
                        displaySettings: model.displaySettings,
                        onExitRequested: { Task { await model.showSettingsFromRuntime() } }
                    )
                } else {
                    DisplayStyle.paper.ignoresSafeArea()
                }
            case .settings:
                SettingsHomeView(model: model)
            }
        }
        .task { await model.bootstrap() }
        .onChange(of: scenePhase) { _, phase in
            Task { await model.handleScenePhase(AppScenePhase(phase)) }
        }
    }
}
```

`AppScenePhase` 由 SwiftUI `ScenePhase` 映射（`RootView.swift` 内 `init(_ phase: ScenePhase)`）。

### 4.7 `AutoSessionCoordinator` 增量

```swift
private(set) var audioNotice: String?
var runtimeNotice: String? {
    if let audioNotice { return audioNotice }
    // 既有 connectionState 映射
}
func setAudioNotice(_ notice: String?) { audioNotice = notice }

func reconnectEngineForAudioChange() async {
    guard isRunning, !isSuspended else { return }
    connectionState = .connecting
    await engine.finish()
    do { try await engine.connect() }
    catch {
        guard !Task.isCancelled else { return }
        handle(.state(.failed("字幕连接失败")))
    }
}
```

### 4.8 静态校验脚本更新（既有 8 个）

- `allowed_imports` 加入 `Security`、`UIKit`（所有脚本）。
- `RootView` 断言改为：AppModel 驱动 `.loading`/`.setup`/`.runtime`/`.settings`；DEBUG 分支含 `-showDemoStage`、`MockTranslationEngine`、`MockLLMClient`、`isDemo: true`、`-showKnowledgeBase`、`-showDisplaySettings`；Release 分支不含 Mock/调试参数；`AppModel` 创建。
- M0 的 `placeholder RootView has no interactive controls` 改为检查 Release 分支无 Mock/无调试入口、RootView 由 AppModel 驱动（不再要求 RootView 无 Button，因为 setup/settings 在独立视图，RootView 本身只 switch）。
- M2/M3/M4/display 的 RootView 检查适配新结构；M3 保留 `SubtitleStageView` 的 `await coordinator.start()` 断言；M4/display 保留 `KnowledgeBaseView`/`DisplaySettingsView` 的 `NavigationStack` 与既有文案断言（`embedded` 默认 false 不破坏）。
- 测试方法总数下限更新为 M5 后实际值（见 summary）。
- 所有脚本继续禁止：`import Speech`、旧 V1 `XunfeiTranslationEngine`、`URLSession.shared`、播放/TTS/输出节点/录音文件、真实密钥样式；`URLSession` 仅 `LLMClient.swift` 与 `XunfeiV2TranslationEngine.swift`；`URLSessionWebSocketTask` 仅 V2 engine；`AVFoundation` 仅 `AudioCaptureService.swift`/`MicrophonePermission.swift`；`Security` 仅 `KeychainStore.swift`；`UIApplication` 仅 `LifecycleSupport.swift`；`UILongPressGestureRecognizer` 仅 `RuntimeExitGestureView.swift`。

---

## 5. 边界条件与异常处理

| 场景 | 处理 |
|---|---|
| Keychain 读取 not found | 返回 nil，不抛错；bootstrap 按缺失项进入对应 setup 步骤 |
| Keychain 读取/写入/删除其他错误 | 抛 `KeychainError.unexpectedStatus(status)`；UI 显示中文简述（仅状态码），不显示密钥值；不静默吞掉 |
| `setupCompleted == true` 但 Keychain 读取失败/缺项 | 进入 `.setup(.xunfei)` 并提示「读取本机凭证失败，请重新填写」；不闪退、不继续运行 |
| `setupCompleted == false` 但存在旧 Keychain 值（R8） | 不静默沿用；显示「发现本机钥匙串里有之前保存的凭证」+ 使用/清除两个显式按钮 |
| 清除全部密钥 | 二次确认；删除四个 account；配置 `setupCompleted = false`；停止运行态；回 setup 欢迎步；失败显示错误 |
| 配置文件缺失 | 使用默认配置（`setupCompleted = false`） |
| 配置文件损坏/字段缺失/类型错误 | 回退默认配置并记录 `lastConfigLoadError`；不崩溃；缺字段用默认值 |
| 配置文件写入失败 | 抛 `AppConfigError.persistenceFailed`；内存配置不替换；UI 显示中文错误 |
| policy 值越界/NaN/Inf | sanitize clamp 到范围（0.5–10 / 5–120 / 200–3000 / 1–10）或默认值 |
| 讯飞测试连接字段为空/空白 | 直接失败「请先填写讯飞 AppID、APIKey 和 APISecret」；不发起网络 |
| 讯飞测试连接握手失败/业务 code 非 0 | 失败消息含中文简述与 code（不含密钥/query/原始 message）；不降级其他方案 |
| 讯飞测试连接无麦克风权限 | setup 第 2 步可请求；拒绝后提示「麦克风权限未授权，请先授权麦克风」；设置页不弹框，提示去授权 |
| 讯飞测试连接 2s 内无音频/超时/无中英 caption | 失败「测试超时：未收到翻译结果」；清理 audio/engine；不切换方案 |
| LLM 测试连接空 key/非法 Base URL | 失败中文错误；不发起网络 |
| LLM 测试连接空流/401/402/404/429/5xx/网络错误 | 复用 `LLMClientError.userMessage` 中文提示；不泄露服务端原文/密钥；不修改正式配置/知识库 |
| 测试通过后修改字段 | 通过状态自动失效，必须重新测试才能下一步/完成 |
| 向导中返回上一步 | 保留草稿与已通过状态（字段未变时）；回到对应步骤 |
| 音频采集 start 失败/权限被撤销 | 进入 `.setup(.permissions)` 并提示；运行态不反复尝试、不弹权限框 |
| 切后台 | 停采集、`coordinator.suspendForBackground()`（取消计时器/pending/未开始与 streaming 回答、保留正文、`engine.finish()`）；不重放旧任务；保留当前 mode（回前台恢复） |
| 回前台 | 恢复音频采集、`coordinator.resumeIfNeeded()` 重连；不重放旧回答；仍在 runtime 保持全屏；idle timer 恢复 true |
| 音频中断 `.interrupted` | 若 runtime active：suspend + `audioNotice = "音频中断，正在恢复…"`；后台挂起时忽略 |
| 音频中断 `.resumed` | 若 runtime active 且非后台挂起：恢复音频、清 audioNotice、`resumeIfNeeded()` |
| 路由变化/mediaServicesReset | 音频采集自动重建；coordinator `reconnectEngineForAudioChange()` 新会话（新 uuid/utc），保留字幕/回答 |
| 隐藏手势确认进入设置 | 暂停会话、取消音频任务、切 `.settings`、idle timer false；不显示常驻按钮；返回 runtime 按配置是否变更恢复或重建 |
| 配置变更后返回 runtime | 重建 engine/LLMClient/coordinator，字幕/回答从空开始；配置未变则恢复挂起会话 |
| 运行态配置/认证错误 | 保持 `.failed` 中文提示（不含密钥）；不切 V1/DeepSeek 翻译；用户可经隐藏手势进设置修改 |
| 清空当前会话 | 清空 coordinator 字幕/回答与队列；不删知识库/配置/Keychain |
| Mock/Demo | 仅 `#if DEBUG`；`-showDemoStage` 明显「演示模式」；不进入正式流程；Release 无 Mock |
| 密钥安全 | 不询问用户要密钥；不写日志/错误/测试/仓库；测试只用 dummy 字符串（避免触发既有密钥审计模式） |

---

## 6. 测试与静态校验计划

### 6.1 新增/更新单元测试（全部离线，不访问真实网络/麦克风/钥匙串）

- `KeychainStoreTests`：
  - `testServiceAndAccountsMatchSpec`（`com.jingyi.ipad`、四个 account 字符串）
  - `testSaveReadUpdateDeleteRoundTripWithFakeBackend`
  - `testReadNotFoundReturnsNilAndOtherErrorThrows`
  - `testDeleteNotFoundIsSuccessAndDeleteAllRemovesFourAccounts`
  - `testHasAnyCredentialsAndResidualDetection`
  - `testLoadSaveXunfeiCredentialsAndLLMKey`
  - `testErrorDescriptionDoesNotContainSecretValue`
- `AppConfigStoreTests`：
  - `testDefaultsWhenFileMissing`
  - `testRoundTripPersistsSetupCompletedLLMAndPolicy`
  - `testMissingFieldsDecodeWithDefaults`
  - `testCorruptFileFallsBackToDefaultWithoutCrash`
  - `testPolicySanitizationClampsAndRejectsNonFinite`
  - `testUpdateWritesAtomicallyAndReplacesMemoryOnlyOnSuccess`
  - `testPersistenceFailureThrowsAndKeepsOldConfig`
- `ConnectionTestingTests`：
  - `testLLMTesterSendsSystemReplyWithOKUserPingAndMaxTokens8`
  - `testLLMTesterSucceedsOnNonEmptyDelta`
  - `testLLMTesterFailsOnEmptyStreamAndMapsErrorsWithoutSecrets`
  - `testLLMTesterDoesNotTouchKnowledgeRetriever`
  - `testXunfeiTesterSucceedsAfterHandshakeAndBilingualCaption`
  - `testXunfeiTesterFailsOnHandshakeErrorWithoutFallback`
  - `testXunfeiTesterFailsOnTimeoutWithoutTranslation`
  - `testXunfeiTesterRequestsPermissionOnlyWhenAllowedAndHandlesDenied`
  - `testXunfeiTesterAlwaysStopsAudioAndFinishesEngine`
  - `testConnectionResultsNeverContainSecretsOrFullQuery`
- `AppModelTests`：
  - `testBootstrapWithSetupCompletedAndValidConfigEntersRuntimeAndStarts`
  - `testBootstrapWhenSetupIncompleteEntersWelcome`
  - `testBootstrapResidualKeychainShowsExplicitChoiceStep`（R8：不静默沿用）
  - `testUseResidualCredentialsPrefillsAndClearDeletesAll`
  - `testBootstrapMissingXunfeiOrLLMOrMicrophoneRoutesToCorrectStep`
  - `testBootstrapKeychainReadErrorRoutesToSetupWithoutCrash`
  - `testBootstrapCorruptConfigFallsBackToSetup`
  - `testSetupAdvanceRequiresXunfeiAndLLMTestSuccessAndInvalidatesOnEdit`
  - `testSaveKeychainFailureBlocksAdvanceAndShowsMessage`
  - `testCompleteSetupPersistsSetupCompletedAndEntersRuntime`
  - `testRuntimeStartsAudioForwardsChunksAndConnectsEngine`
  - `testSceneBackgroundSuspendsAudioCoordinatorAndKeepsMode`
  - `testSceneActiveResumesAudioAndCoordinatorWithoutReplaying`
  - `testIdleTimerEnabledOnlyInRuntime`
  - `testAudioInterruptionSetsNoticeAndResumes`
  - `testAudioRouteChangeReconnectsEngineWithoutClearingCaptions`
  - `testShowSettingsFromRuntimeSuspendsAndReturnsResumeOrRebuild`
  - `testConfigChangeRebuildsRuntime`
  - `testClearAllCredentialsDeletesKeysResetsSetupCompletedAndReturnsToSetup`
  - `testResetCurrentSessionClearsCaptionsAndAnswersOnly`
  - `testLLMProviderPresetsFillBaseURLAndModel`
  - `testPolicyUpdatePersistsAndClamps`
- `AutoSessionCoordinatorTests` 增量：
  - `testAudioNoticeOverridesRuntimeNoticeUntilCleared`
  - `testReconnectEngineForAudioChangeFinishesAndConnectsWithoutClearingCaptions`
- 既有 412 个测试保持通过（不删除/不弱化）；如 `AutoSessionCoordinator` 新增属性不影响既有断言。

### 6.2 新静态校验脚本 `.comate/specs/jingyi-m5-setup-lifecycle/verify_static.py`

计划检查项（约 40–50 项，最终以实际脚本为准）：
1. 必需文件存在（KeychainStore/AppConfig/LifecycleSupport/ConnectionTesting/AppModel/SetupFlowView/SettingsHomeView/各设置页/RuntimeExitGestureView/StagePreviewView/M5TestDoubles/4 个测试文件）。
2. Swift 文件结构扫描、import 白名单（含 Security/UIKit）、无第三方依赖。
3. 无声审计（无播放/TTS/输出节点/录音文件）；无 Speech/旧 V1 引擎/`URLSession.shared`；`URLSession` 仅 `LLMClient.swift` 与 `XunfeiV2TranslationEngine.swift`；`URLSessionWebSocketTask` 仅 V2 engine；`AVFoundation` 仅 Audio 两文件。
4. Keychain 审计：`import Security` 仅 `KeychainStore.swift`；`kSecClassGenericPassword`、`kSecAttrService`、`kSecAttrAccount`、`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`、`SecItemCopyMatching`、`SecItemUpdate`、`SecItemAdd`、`SecItemDelete`、`service = "com.jingyi.ipad"`、四个 account 字符串；无 `kSecAttrSynchronizable`、无 `print(`/`OSLog`/`NSLog`/`CustomStringConvertible`；错误描述不含值。
5. 配置审计：`config.json`、`Application Support`、`JingYi`、`.atomic`、`decodeIfPresent`、`setupCompleted`、`policy` 默认/clamp、无 `apiKey`/`apiSecret` 字段；测试存在。
6. 连接测试审计：`LLMConnectionTester` 含 `Reply with OK.`、`ping`、`maxTokens = 8`、`LLMClientError.userMessage`、无 `KnowledgeStore`/`PreparedRetriever`；`XunfeiConnectionTester` 含 `engine.connect()`、`audio.start()`、`audio.stop()`、`engine.finish()`、2.0/6.0、中英 caption 条件、权限请求仅 `requestMicrophone`、无降级；结果/错误无密钥。
7. AppModel 审计：`@MainActor @Observable final class AppModel`、`AppMode`/`SetupStep`/`AppScenePhase`/`ConnectionTestState`；`bootstrap`、`advanceSetup`、`canAdvanceSetup`、`useResidualCredentials`、`clearResidualCredentials`、`runXunfeiTest`、`runLLMTest`、`completeSetupAndEnterRuntime`、`enterRuntime`、`showSettingsFromRuntime`、`handleScenePhase`、`suspendForBackground`、`resumeIfNeeded`、`audioCapture`、`setIdleTimerDisabled`、`clearAllCredentials`、`resetCurrentSession`、R8 文案「发现本机钥匙串里有之前保存的凭证」、`使用这些凭证继续`/`清除旧凭证并重新填写`。
8. 生命周期审计：`import UIKit`/`UIApplication` 仅 `LifecycleSupport.swift`；`isIdleTimerDisabled`、`openSettingsURLString`、`AudioCaptureService: AudioChunkSource`；`AppModel` 不直接出现 `URLSession`/`UIApplication`；`scenePhase` 映射在 `RootView`。
9. 运行态审计：`SubtitleStageView`/`LiveCaptionColumn`/`AIAnswerColumn` 仍无交互控件；`SubtitleStageView` 含 `RuntimeExitGestureView`/`onExitRequested`/`statusBarHidden(true)`/`persistentSystemOverlays(.hidden)`/`await coordinator.start()`；`RuntimeExitGestureView` 含 `numberOfTouchesRequired = 4`、`minimumPressDuration = 2.5`、`64`、`进入设置`、`继续字幕`，且四指手势/确认遮罩在独立文件。
10. 向导/设置 UI 审计：`SetupFlowView` 含 6 步标题/按钮文案、`开始设置`、`测试连接`、`测试成功：已收到识别/翻译结果`、`正在连接…`、留空警告、`开始全自动字幕`、权限/去系统设置、专注模式/引导式访问文案、预览入口；`SettingsHomeView` 含状态摘要、`开始全自动字幕`、子页链接、`清除全部密钥` 确认；`XunfeiSettingsView`/`LLMSettingsView` 含 `SecureField`、预设、测试/保存；`AutoAnswerRulesView` 含 2.2/25/900/恢复默认；`PrivacySettingsView`/`UsageInstructionsView` 文案；`RootView` 新结构 + DEBUG 入口（`-showDemoStage`、`-showKnowledgeBase`、`-showDisplaySettings`）+ Release 无 Mock。
11. 测试方法存在性与总数下限（最终以实际统计为准）；M5 新增测试类/关键测试方法存在。
12. 既有 8 个脚本全部更新并通过；全仓静态测试方法总数记录到 summary。

### 6.3 不执行的验证（明确标注）

- 真实讯飞 V2 测试连接（握手 + 2s 麦克风 + 中英 caption）与真实 DeepSeek 测试连接：**本轮不执行**（用户实名审核中、免费包未领取；DeepSeek Key 不写入；单测只用假实现）；等用户告知讯飞免费包已开通后，通过安全环境变量/手动运行 gated live smoke。
- 真实 Keychain（Security 后端）在模拟器/真机上的实际读写：本轮仅静态审计 + 假 backend 单测；真实设备验证待人工/真机验收。
- 真机/模拟器麦克风采集、音频中断/路由变化、四指长按隐藏手势、全屏 idle timer 实际效果、设置向导/设置页/预览人工视觉验收：待模拟器/真机人工验证。
- Codemagic 新构建（含 V2 修正与 M5）：待用户手动触发并回传日志；不声称编译/测试通过。

---

## 7. 数据流与预期结果

- **冷启动已配置**：`RootView.task` → `AppModel.bootstrap()` → 读 config.json + Keychain + 麦克风权限 → `.runtime` → 创建 engine/LLMClient/coordinator → `audioCapture.start()` + 转发 chunks → `coordinator.start()` → `engine.connect()` 握手 → 字幕/回答事件；屏幕为全屏双栏舞台，无控件、无状态栏、屏幕常亮。
- **冷启动未配置**：`.setup(.welcome)` → 向导 6 步（必要时残留凭证选择）→ 测试连接通过 + 权限授权 → `setupCompleted = true` 原子写盘 → 进入 runtime 自动开始。
- **切后台/回前台**：`.background` → `audioCapture.suspendForBackground()` + `coordinator.suspendForBackground()`（保留正文、取消未完成任务、`engine.finish()`）→ `.active` → 恢复音频采集 + `coordinator.resumeIfNeeded()`（新会话，不重放旧任务）。
- **隐藏手势**：四指长按左上角 64×64 2.5 秒 → 确认遮罩 → 暂停会话进入 `.settings` → 修改/测试/保存 → 「开始全自动字幕」按配置是否变更恢复或重建 runtime。
- **密钥**：只经 `SecureField` → `KeychainStore`（Security）→ 内存；任何日志/错误/配置/测试文件不含真实密钥；测试只用 dummy 字符串。
- **预期结果**：新增 M5 模块与测试、更新既有静态脚本全部通过；`README.md` 更新 M5 状态与待验证项；提交并推送后告知用户手动跑 Codemagic；真实 V2/DeepSeek 测试连接、真机音频/Keychain/视觉验收、M6 继续保持待验证/未开始。
