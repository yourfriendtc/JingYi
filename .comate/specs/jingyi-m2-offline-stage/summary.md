# 静译 iPad · M2 离线阶段总结（jingyi-m2-offline-stage）

日期：2026-12-27
范围：仅用户指定的 M2 无密钥、离线部分；**不接真实讯飞接口，不做 DeepSeek、检索、真机验收；M1 未标正式通过**。

## 1. 已完成模块

### 1.1 AudioCaptureService（`JingYi/Audio/`）

| 文件 | 内容 |
|---|---|
| `AudioChunk.swift` | `AudioChunk`（16k/16-bit/LE/单声道，40ms = 640 采样 = 1280 字节）；`PCM16Chunker` 纯逻辑分块、跨 append 累计、sequence 递增、剩余零填充、小端 PCM16 编码、reset |
| `MicrophonePermission.swift` | `AVAudioApplication` 权限状态/请求包装；运行态只检查状态不弹窗 |
| `AudioCaptureService.swift` | `AudioCaptureConfiguration`（16k、0.04s IO、tap 1024、bufferingNewest 50、`.playAndRecord`/`.default`/`.mixWithOthers` + 蓝牙输入选项；Xcode 26 用 `.allowBluetoothHFP`，Xcode 16 用 `.allowBluetooth`；无默认扬声器选项）；inputNode tap 同步拷贝 → 专用串行队列 `AVAudioConverter` → 16k PCM16 mono → `PCM16Chunker` → `AsyncStream<AudioChunk>`；中断/路由变化/mediaServicesWereReset 自动重建；`suspendForBackground()` / `resumeIfSuspended()`；`stop()`；仅采集、无播放/输出/文件 |

- 静音保证：源码不包含 `AVSpeechSynthesizer`、`AVAudioPlayer`、`AVAudioPlayerNode`、`AVAudioOutputNode`、`outputNode`、`mainMixerNode`、`AVAudioFile`、`AVAudioRecorder`、`AudioServicesPlaySystemSound`。

### 1.2 SpeechTranslationEngine + MockTranslationEngine

| 文件 | 内容 |
|---|---|
| `Engines/SpeechTranslationEngine.swift` | `EngineConnectionState`、`TranslationEngineEvent`、`SpeechTranslationEngine` 协议 |
| `Engines/MockTranslationEngine.swift` | 整个类在 `#if DEBUG` 内；`AsyncStream.makeStream` 事件流；可注入 `sleep`；`connect()` 启动脚本并取消旧脚本；脚本产出 `.connecting` → `.listening` → 问句 partial（英文）→ partial（中英）→ final →（可选模拟重连 `.reconnecting(attempt:1)` + `.listening`）→ 陈述 1/2 partial+final；每句新 UUID；`finish()`/`disconnect()` 幂等发 `.idle`；`waitForCompletion()` 供测试 |

### 1.3 临时字幕舞台

| 文件 | 内容 |
|---|---|
| `UI/Runtime/SubtitleStageModel.swift` | `@MainActor @Observable`；订阅 engine events；按 id upsert 字幕、final 后忽略更新；最多保存 50 条、`visibleCaptions` 最近 3 条；状态文案（正在连接…/正在聆听…/正在恢复字幕连接…/failed）；`isDemo` |
| `UI/Runtime/SubtitleStageView.swift` | 暖纸白 `#F6F2E9` / 墨绿 `#15231D`；英文 serif 30 medium、中文 32 semibold；旧句 opacity 0.6；中文为空不显示中文行；自动滚动到底部且禁用用户滚动；无任何按钮/输入/导航；左上角「演示模式」；隐藏状态栏与系统覆盖层 |
| `App/RootView.swift` | `#if DEBUG` 用 `MockTranslationEngine` 驱动 `SubtitleStageView`（`isDemo: true`）；Release 保留占位「静译」 |

### 1.4 XunfeiWireModels 骨架

`JingYi/Engines/Xunfei/XunfeiWireModels.swift`：
- `XunfeiRequestConfig` 集中所有占位参数（`en_us`/`mandarin`/`ist_ed_open`/vto/eos/`from=en,to=cn`/`includeTTS=false`/可选 TTS 配置），注释明确**全部待验证**（公开示例是 zh→en）。
- `XunfeiFrameStatus`（0/1/2）、`XunfeiRequestFrame`、`XunfeiWireRequest.frame/encodeFrame`（header.app_id/status、parameter.ist/streamtrans/可选 tts、payload.data.audio Base64/sample_rate/seq/status）。
- `XunfeiResponseEnvelope`/`XunfeiResponseHeader`/`XunfeiResponsePayload`/`XunfeiTextResultPayload`：宽松数字/字符串解码；`tts_results` 不在 CodingKeys，完全忽略。
- `XunfeiWireError`（invalidFrame / invalidBase64 / invalidResultJSON / business(code:message:sid)，errorDescription 不泄露 message/sid）。
- `XunfeiWireDecoder`：信封 → 归一化 `XunfeiRecognitionFragment` / `XunfeiTranslationFragment`；`header.code != 0` 抛业务错误；`header.status == 2` 或 `ls` 标记 `serverFinished`；识别 `text`/`ws` 提取；`sn` 优先 `"sn-N"`，否则按句序回退 `"sN"`（`sentenceKey` 真实映射与响应结构**待真实 fixture 验证**）。

## 2. 测试（新增 31 个方法）

- `AudioCaptureTests`（9）：常量、小端编码、单块/跨 append/多块 sequence、剩余零填充、reset、配置为只输入、服务初始 idle、错误中文描述。
- `MockTranslationEngineTests`（5）：问句 + 两条陈述/中文/partial→final、模拟重连、新会话不复用 final id、finish/disconnect 幂等 idle、push no-op。
- `SubtitleStageModelTests`（7）：start 订阅 + stop、upsert/final 不可变、最近 3 条、上限 50、状态文案、diagnostic 忽略、connect 失败提示。
- `XunfeiWireModelsTests`（10）：配置集中、请求帧 0/1/2 与字段、tts 可选、响应解码 + tts 非法数据忽略、serverFinished/回退 key 与 assembler 合成联调、宽松字段、decoder reset、业务错误不泄露、格式错误、错误描述。

## 3. 实际运行的静态校验（Windows）

| 命令 | 结果 |
|---|---|
| `python .comate/specs/jingyi-m2-offline-stage/verify_static.py` | **34 passed, 0 failed**；发现 252 个测试方法、47 个 Swift 文件；退出码 0 |
| `python .comate/specs/jingyi-m1-rework/verify_static.py` | **57 passed, 0 failed**（无声/import 审计已适配 M2 采集符号）；退出码 0 |
| `python .comate/specs/jingyi-m1-pure-logic/verify_static.py` | **22 passed, 0 failed**；退出码 0 |
| `python .comate/specs/jingyi-m0-skeleton/verify_static.py` | **50 passed, 0 failed**；退出码 0 |

测试方法总数 252 = M0 3 + M1 218 + M2 离线 31。M0/M1/rework 脚本已更新为：允许 AVFoundation 采集（仅限 `JingYi/Audio/`），继续禁止播放/TTS/输出节点/录音文件/Speech/网络符号。

## 4. GitHub Actions 状态（实际构建日志反馈）

- `df37309` 的 `iOS Build & Test` 已进入构建（Xcode 16.4 / iPhoneSimulator18.5 SDK / Debug / x86_64），结果 **BUILD FAILED**，失败编译命令位于 `JingYi/Engines/MockTranslationEngine.swift`（同批分组还包括 `SubtitleStageModel.swift`、`AIAnswer.swift`、`SpeechTranslationEngine.swift`）。日志片段未包含具体 error 行，测试步骤未执行。
- 代码定位并修复：
  1. `connect()` 中 `Task { [weak self] in await self?.runScript() }` 单表达式闭包会被推断为返回 `Void?` → `Task<Void?, Never>`，与 `Task<Void, Never>?` 不匹配；改为显式 `let task: Task<Void, Never>` + `_ = await self?.runScript()`；
  2. 默认 `sleep` 参数改为显式 `@Sendable` 静态闭包 `MockTranslationEngine.defaultSleep`，避免 `@Sendable` 函数转换问题。
- 修复后 M2/rework/M1/M0 静态校验全部通过；已再次 commit + push 触发一次新运行；未修改 workflow、未轮询。**尚未获得修复后的编译结果；全部测试仍未运行。**
- 说明：GitHub API 对 `df37309` 的 job 元数据一度显示未获取 runner，但用户提供的构建日志明确来自 Xcode 16.4 构建机，故以实际构建日志为准。

## 5. 未验证项

| 项目 | 状态 |
|---|---|
| Xcode 16/26 `xcodebuild build`、`xcodebuild test`（全部 252 测试） | **待验证**（CI runner 未分配；无实际编译结果）；本轮新增 Swift 代码未编译，AVFoundation API/条件编译/`@Observable`/SwiftUI 细节可能有编译错误 |
| AudioCaptureService 真机/模拟器：权限、`.playAndRecord` 路由、inputFormat、AVAudioConverter 16k 重采样块边界、tap 拷贝安全、中断/路由/mediaServicesReset、后台挂起恢复 | **待验证**（仅静态检查与纯 PCM16Chunker 测试） |
| 临时字幕舞台模拟器视觉/自动滚动/演示模式标识 | **待验证** |
| 真实讯飞接口（endpoint/参数/响应 JSON/`sentenceKey` 映射/脱敏 fixture/tts 是否必传） | **待验证**（M2 未接真实接口；Wire 配置全为占位） |
| DeepSeek、备课检索、设置向导、真机验收（docs/06 §3.1–3.6） | 未开始（M3–M6） |

## 6. 下一步

按用户指示继续等待或推进下一离线阶段；不接真实讯飞、不做 DeepSeek/检索/真机验收；M1 正式通过以实际 CI/本机编译测试结果为准。
