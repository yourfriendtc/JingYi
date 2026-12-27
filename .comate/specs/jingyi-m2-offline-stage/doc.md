# 静译 iPad · M2 离线阶段（AudioCapture / Mock / 临时字幕舞台 / XunfeiWireModels）

日期：2026-12-27
范围：用户指定的 M2 无密钥、离线部分；**不接真实讯飞接口、不做 DeepSeek / 检索 / 真机验收，不把 M1 标为正式通过**。
前置事实：M1 返工遗留 3 项已修复并推送（commit `2118b5a`）；GitHub Actions `iOS Build & Test` 因 GitHub-hosted macOS runner 容量问题排队未分配（提交 `2c77552` 的 run 仍在排队；按用户要求停止轮询、保留提交与 workflow、不重复触发）。M1 尚未由 CI 编译/测试确认，仍为「待验证」。

## 1. 需求

1. **AudioCaptureService**（docs/03 §1）：麦克风权限（`AVAudioApplication`，运行时不弹窗）、`AVAudioSession` `.playAndRecord` 只输入（`.mixWithOthers` + `.allowBluetoothHFP`，不加 `defaultToSpeaker`）、`AVAudioEngine` inputNode tap、串行队列拷贝 + `AVAudioConverter` 转 16 kHz PCM16 mono、40ms/640 采样/1280 字节 `AudioChunk`、序列号递增、中断/路由变化/mediaServicesWereReset、后台 `suspendForBackground()` 与恢复。**绝不创建播放器/TTS/输出节点。**
2. **MockTranslationEngine**（docs/02 §4、docs/03 §4）：仅在 `DEBUG` 编译；按脚本产出至少 3 条字幕（1 条 partial→final 问句 + 2 条陈述），含中文；支持模拟重连状态事件；每次 connect 生成新字幕 id；`finish()`/`disconnect()` 幂等；测试可注入 sleep 不真实等待。
3. **临时字幕舞台**（docs/01 §3、docs/06 M2）：暖纸白 `#F6F2E9` / 墨绿 `#15231D`，英文 serif 30 medium、中文 32 semibold；只显示最近 3 条字幕，英文在上中文在下，旧句降低透明度；无按钮/输入/导航；明显「演示模式」标识；DEBUG 下由 Mock 驱动自动开始，Release 仍保留占位画面（不启用 Mock）。
4. **XunfeiWireModels 骨架及测试**（docs/03 §2.3/2.4）：请求配置常量集中（方向/`ist`/`streamtrans`/可选 `tts` 全部标「待验证」）、请求帧 Codable（header.status 0/1/2、payload.data.audio Base64/seq/status）、响应信封与文本结果解码（`tts_results` 完全忽略不解码）、错误映射（业务 code/message/sid、Base64/JSON 错误）、归一化 fragment 解码（`sentenceKey` 假设与回退规则，待真实 fixture 复核）；全部用合成 fixture / dummy 值测试，**不接真实接口**。

## 2. 受影响文件

| 绝对路径 | 类型 | 内容 |
|---|---|---|
| `JingYi/Audio/AudioChunk.swift` | 新增 | `AudioChunk`、`PCM16Chunker`（纯逻辑分块、剩余零填充、小端 PCM16） |
| `JingYi/Audio/MicrophonePermission.swift` | 新增 | `AVAudioApplication` 权限状态/请求包装（仅设置阶段使用） |
| `JingYi/Audio/AudioCaptureService.swift` | 新增 | `AudioCaptureConfiguration`、`AudioCaptureState/Event/Error`、AVAudioEngine 采集/转换/分包/中断路由处理 |
| `JingYi/Engines/SpeechTranslationEngine.swift` | 新增 | `EngineConnectionState`、`TranslationEngineEvent`、`SpeechTranslationEngine` 协议 |
| `JingYi/Engines/MockTranslationEngine.swift` | 新增 | `#if DEBUG` Mock 引擎（脚本字幕、模拟重连、可注入 sleep） |
| `JingYi/Engines/Xunfei/XunfeiWireModels.swift` | 新增 | 请求配置/请求帧、响应信封/文本 payload、错误、`XunfeiWireDecoder`、业务错误映射 |
| `JingYi/UI/Runtime/SubtitleStageModel.swift` | 新增 | `@MainActor @Observable` 舞台模型：订阅 engine events、upsert 字幕、final 不可变、状态文案、演示模式标识 |
| `JingYi/UI/Runtime/SubtitleStageView.swift` | 新增 | 临时字幕舞台视图（仅文字、自动底部锚点、演示模式小字） |
| `JingYi/App/RootView.swift` | 修改 | DEBUG 下显示临时字幕舞台（Mock 驱动）；Release 保留占位画面 |
| `JingYiTests/AudioCaptureTests.swift` | 新增 | PCM16 分块/序列/零填充/小端字节/错误文案/配置常量（不启动真实音频） |
| `JingYiTests/MockTranslationEngineTests.swift` | 新增 | 3 条字幕、问句 partial→final、中文、模拟重连、新会话新 id、finish/disconnect |
| `JingYiTests/SubtitleStageModelTests.swift` | 新增 | upsert、final 不可变、最近 3 条、状态文案、start/stop 调用 |
| `JingYiTests/XunfeiWireModelsTests.swift` | 新增 | 请求帧 JSON 字段/状态 0/1/2/tts 可选、响应解码/tts 忽略、错误、sentenceKey、与 assembler 合成联调 |
| `.comate/specs/jingyi-m2-offline-stage/*` | 新增 | 本 doc / tasks / summary / verify_static.py |
| 既有静态校验脚本 | 修改 | M0/M1/rework 的 import 与无声审计适配 M2 采集符号（允许 AVFoundation 采集，继续禁止播放/TTS/输出节点） |
| `README.md` | 修改 | 记录 M2 离线进度、CI 排队状态、未验证项；M1 仍标待验证 |

不修改：`.github/workflows/ios-test.yml`（按用户要求不重复触发 workflow）；v1.2 规格、samples。

## 3. 实现细节

### 3.1 Audio（docs/03 §1）

- `AudioChunk { sequence: UInt64; pcm16kLE: Data; capturedAt: Date }`（Sendable/Equatable）。
- `PCM16Chunker` 纯值类型：`samplesPerChunk = 640`、`bytesPerChunk = 1280`；`append(samples:capturedAt:)` 累积并切出完整 640 采样块，`sequence` 从 0 递增；`flushRemainderByZeroPadding(capturedAt:)` 将不足 640 的剩余采样补 0 成一块（会话结束用）；`pcm16LEData(from:)` 小端序 Int16 → Data；`reset()`。
- `AudioCaptureConfiguration`：`sampleRate = 16_000`、`ioBufferDuration = 0.04`、`tapBufferSize = 1024`、`chunkSamples = 640`、`chunkBytes = 1280`、`maxBufferedChunks = 50`、session `.playAndRecord`/`.default`/`[.mixWithOthers, .allowBluetoothHFP]`。
- `AudioCaptureService`：
  - `chunks: AsyncStream<AudioChunk>`（bufferingNewest 50）、`events: AsyncStream<AudioCaptureEvent>`（state/interrupted/resumed/routeChanged/mediaServicesReset）。
  - `start()`：仅当权限已授权（否则抛 `.permissionDenied`，不弹权限框）；配置 session 并 active；新建 `AVAudioEngine`，读取 `inputNode.inputFormat(forBus: 0)` 校验 sampleRate/channelCount；创建 `AVAudioConverter(from: inputFormat, to: targetFormat 16k Int16 mono interleaved)`；`installTap(onBus:0, bufferSize:1024, format: inputFormat)`，tap 中拷贝 buffer 后丢到专用串行 `processingQueue`；串行队列上用 `AVAudioConverter.convert(to:error:withInputFrom:)` 转 16k Int16 并喂 `PCM16Chunker`，产出的 chunk `yield` 到 `chunks`；`try engine.start()`；state `.running`。
  - 静音保证：只访问 `inputNode` + tap；**不访问 outputNode/mainMixerNode、不创建 AVAudioPlayer/AVSpeechSynthesizer/AVAudioFile、不写音频文件**。
  - `stop()` / `suspendForBackground()`：removeTap、stop、reset、deactivate session；suspend 记录挂起状态并发出 `.suspended`；`resumeIfSuspended()` 重新 start。
  - 通知：`interruptionNotification`（began → 停引擎/发 interrupted；ended → 如仍想运行且未后台挂起则自动重启并发 resumed）、`routeChangeNotification`（重建引擎/converter，发 routeChanged）、`mediaServicesWereResetNotification`（重建 session/engine，发 mediaServicesReset 并在需要时重启）。
  - 线程安全：状态用 `NSLock` 保护；stream continuation 线程安全；converter/chunker 只在串行队列访问。
- `MicrophonePermission`：`currentStatus()` / `request()`（`AVAudioApplication`，只在设置阶段调用）。

### 3.2 SpeechTranslationEngine 协议 + MockTranslationEngine

- `EngineConnectionState: Sendable, Equatable { idle, connecting, listening, reconnecting(attempt: Int), failed(String) }`。
- `TranslationEngineEvent: Sendable, Equatable { state(EngineConnectionState), caption(CaptionSnapshot), diagnostic(String) }`。
- `SpeechTranslationEngine: AnyObject { events: AsyncStream<TranslationEngineEvent>; connect() async throws; push(_:) async; finish() async; disconnect() async }`。
- `MockTranslationEngine`（`#if DEBUG`）：
  - `events` 由 `AsyncStream.makeStream(bufferingPolicy: .unbounded)` 创建；`stepDelay` 与 `sleep` 可注入（默认 `Task.sleep`），测试用 0 / 立即返回。
  - `connect()`：取消旧脚本任务并启动新脚本（线程安全）；脚本发出 `.state(.connecting)` → `.state(.listening)` → 问句 partial（英文）→ partial（英文+中文）→ final →（可选模拟重连 `.reconnecting(attempt:1)` + `.listening`）→ 陈述 1 partial/final → 陈述 2 partial/final；每句使用新 `UUID`，两次 connect 不复用 id。
  - `push` no-op；`finish`/`disconnect` 取消脚本并发出 `.state(.idle)`，幂等；`waitForCompletion()` 仅供测试等待脚本结束。

### 3.3 临时字幕舞台

- `SubtitleStageModel`（`@MainActor @Observable`）：`engine`、`captions`（最近 50，`visibleCaptions` 取 suffix(3)）、`connectionState`、`isDemo`、`runtimeNotice`；`start()` 清空本次字幕、启动一次事件消费 Task、调用 `engine.connect()`；`stop()` 调用 `engine.disconnect()` 并取消事件 Task；`ingest(_ event:)` 处理：
  - `.state`：更新 connectionState；`.reconnecting` → notice「正在恢复字幕连接…」，`.failed(msg)` → msg，`.listening` 且无字幕 → 「正在聆听…」，`.connecting` → 「正在连接…」；
  - `.caption(snapshot)`：按 id upsert；已 final 的 id 不再被修改；更新 `updatedAt`；维持最近 50 条；
  - `.diagnostic`：忽略（不显示）。
- `SubtitleStageView`：暖纸白/墨绿；最近 3 条字幕，英文 serif 30 medium、中文 32 semibold；旧句 opacity 0.6；中文为空不显示中文行；ScrollViewReader 自动滚动到底部；无按钮/输入/导航/状态栏；`isDemo` 时左上显示小号「演示模式」；底部显示 `runtimeNotice`（若有）。
- `RootView`：`#if DEBUG` 持有 `@State` 的 `SubtitleStageModel(engine: MockTranslationEngine(stepDelay: 0.45, simulateReconnect: true), isDemo: true)` 并显示 `SubtitleStageView`；`#else` 保留原占位「静译」画面。

### 3.4 XunfeiWireModels（骨架，全部参数标「待验证」）

- `XunfeiRequestConfig`（集中常量）：`language="en_us"`、`accent="mandarin"`、`domain="ist_ed_open"`、`vto=15000`、`eos=150000`、`streamtransFrom="en"`、`streamtransTo="cn"`、`includeTTS=false`、`tts` 占位、`audioEncoding="raw"`、`audioSampleRate=16000`；注释明确：**公开示例是 zh_cn→en，英文→中文参数待控制台真实文档 + 真实响应验证**。
- `XunfeiFrameStatus`（0 first / 1 middle / 2 last）；`XunfeiRequestFrame`（header.app_id/status、parameter.ist/streamtrans/可选 tts、payload.data.audio(Base64)/encoding/sample_rate/seq/status）；`XunfeiWireRequest.frame(...)` / `encodeFrame(...)`。
- `XunfeiResponseEnvelope` / `XunfeiResponseHeader` / `XunfeiResponsePayload` / `XunfeiTextResultPayload`：自定义 Decodable 对数字/字符串做宽松解析；`tts_results` 不在 CodingKeys 中，完全不读取/不解码。
- `XunfeiWireError`：`.invalidFrame`、`.invalidBase64(stream:)`、`.invalidResultJSON(stream:)`、`.business(code:message:sid:)`；`errorDescription` 仅中文简短提示（不泄露服务端 message/sid/密钥）；`.business` 字段留给 DEBUG 日志。
- `XunfeiWireDecoder`：解码信封；`header.code != 0` 抛 `.business`；`header.status == 2` 标记 `serverFinished`；recognition_results / streamtrans_results Base64 → JSON；识别 JSON 支持 `text` 字符串或 `ws` 词列表（`[{"cw":[{"w": ...}]}]` / `[String]`），提取 `pgs`/`rg`/`sub_end`(或 `is_final`)/`ls`/`sn`；翻译 JSON 提取 `src`/`dst`/`is_final`/`sn`；`sentenceKey` 优先 `sn` → `"sn-N"`，否则按句序回退 `"s<N>"`（识别按 sub_end/ls 递增，翻译按 is_final 递增；与真实协议字段的映射待 M2 真 fixture 复核）。
- `XunfeiDecodedFrame { headerStatus, recognition, translation, serverFinished }`。

## 4. 边界条件与异常处理

- PCM16 分块：空输入不产生块；跨多次 append 累积；一次 append 多块全部按序产出；剩余不足 640 时 session 结束零填充；sequence 连续；小端负值/边界值编码正确。
- 采集：权限未授权直接抛错不弹窗；input format 无效报 `.invalidInputFormat`；tap 回调不做转换/网络/UI；重启用 `removeTap` 避免重复安装崩；中断 ended 仅在仍想运行且未后台挂起时自动重启；后台挂起不自动恢复直到 coordinator 调用 resume。
- Mock：`finish`/`disconnect` 后脚本不再发字幕；重复调用幂等；重新 connect 取消旧任务并换新 id；测试不真实 sleep。
- 舞台模型：同一 id 后续快照整体替换；final 之后更新忽略；最近 3 条可见；诊断事件不显示；无按钮/输入。
- Wire：`header.code != 0` 不尝试解码 payload；tts 字段即使存在也不解码；Base64/内部 JSON 错误转明确错误；宽松数字/字符串字段；解码器可 `reset()` 重新开始会话。
- 全部新增代码未在 Mac 编译/真机运行，iOS AVFoundation 具体调用与真实讯飞 JSON 结构均为「待验证」。

## 5. 验证

- 新增 `.comate/specs/jingyi-m2-offline-stage/verify_static.py`：文件/结构扫描/import 审计（含 AVFoundation/Observation）/无声审计（禁止播放/TTS/输出节点/录音文件，允许采集符号）/`#if DEBUG` Mock 审计/演示模式标识/无交互控件审计/Wire 配置集中与待验证注释/测试方法存在/无网络代码（无 URLSession/WebSocketTask/XunfeiTranslationEngine 实现）。
- 更新 M0/M1/rework 静态校验脚本以适配 M2 采集符号，仍保持无声审计（禁止 `AVAudioPlayer`、`AVSpeechSynthesizer`、`AVAudioOutputNode`、`outputNode`、`mainMixerNode`、`AVAudioFile`、`AVAudioRecorder`、`AudioServicesPlaySystemSound` 等）。
- GitHub Actions：按用户要求停止轮询、不修改 workflow、不重复触发；仅在本阶段完成后查询一次状态（结果如实记录在 summary；runner 若仍未分配则继续离线推进）。
- 不运行真实讯飞/DeepSeek/真机验收；不把 M1 标为正式通过。
