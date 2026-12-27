# 03 · 音频与外部服务接入规范

本文把最容易「写起来能编译、真机却不通」的部分单独钉死：麦克风采集、讯飞 WebSocket、DeepSeek 流式接口。

## 1. 麦克风采集（AudioCaptureService）

### 1.1 权限

- 使用 `AVAudioApplication.requestRecordPermission`（iOS 17+）请求麦克风权限。
- 只在设置向导中请求；运行态不得弹出权限框。权限被拒绝时设置页显示中文说明和「去系统设置」按钮（打开 `UIApplication.openSettingsURLString`）。
- Info.plist 的 `NSMicrophoneUsageDescription` 必填。因为完全不用 Apple Speech，不需要 `NSSpeechRecognitionUsageDescription`。

### 1.2 音频会话

建议配置，并按真机结果微调常量，但保持「只输入、不输出」：

```swift
let session = AVAudioSession.sharedInstance()
try session.setCategory(
    .playAndRecord,
    mode: .default,
    options: [.mixWithOthers, .allowBluetoothHFP]
)
try session.setPreferredSampleRate(16_000)
try session.setPreferredIOBufferDuration(0.04)
try session.setActive(true)
```

说明：

- 选择 `.playAndRecord` 主要是兼容蓝牙/USB 麦克风；**绝不创建 AVAudioPlayer、AVSpeechSynthesizer，绝不把任何 buffer 写入 output node，绝不播放讯飞 tts_results**。App 的静音属性靠「没有播放路径」保证，不是靠把音量调成 0。
- 如果真机上 `.playAndRecord` 导致路由/音量异常，可改 `.record`；代价是蓝牙麦克风支持受限。不要添加 `defaultToSpeaker`。
- iPad 自带的远场麦克风通常够用；设置页可提示外接 USB 麦克风/领夹麦效果更稳。P0 不实现音频输入源选择器。
- 无后台音频：App 进后台就停。

### 1.3 采集与 16 kHz PCM16 转换

硬件输入格式因设备和音频路由而异（常见 48 kHz Float32 单声道）。**绝不能假设 inputNode 格式就是 16k/Int16。**

流程：

1. `let input = audioEngine.inputNode`
2. `let format = input.inputFormat(forBus: 0)`（若该格式无效则报错/重试；不要用 outputFormat 代替 inputFormat）
3. `input.installTap(onBus: 0, bufferSize: 1024, format: format)` 收集 `AVAudioPCMBuffer`
4. 把 buffer 的拷贝交给 `AudioChunker` 的专用串行队列（不要直接在实时 tap 回调里做网络或复杂 JSON）
5. 用 `AVAudioConverter` 转为：

```text
AVAudioFormat(commonFormat: .pcmFormatInt16,
              sampleRate: 16_000,
              channels: 1,
              interleaved: true)
```

6. 把 Int16 采样以小端序写入 `Data`，每 640 个采样（40 ms）打包成一个 `AudioChunk`（1280 字节）。最后不足 40ms 的 remainder 留在缓冲里；会话结束时用零填充或丢弃短尾（不得漏发整块）。
7. 用递增 `sequence` 标识 chunk；时间戳只用于诊断。
8. 检查转换结果的 `frameLength`；重采样器有时返回不足请求的帧数，必须循环喂数据直到凑齐 640 个输出帧。不要假定一次 `convert` 就得到一块。

`installTap` 的 `bufferSize` 只是提示值，chunker 必须自己重新分块。移除 tap 时使用 `input.removeTap(onBus: 0)`，重启前调用 `audioEngine.stop()` + `audioEngine.reset()`（按需）并重新安装 tap；避免「tap already installed」崩溃。

### 1.4 中断与路由变化

观察：

- `AVAudioSession.interruptionNotification`：`.began` → 停采集、通知 coordinator 显示恢复状态；`.ended` → 若 App 仍 active/running，自动重启采集与讯飞连接。不要求用户点击。
- `AVAudioSession.routeChangeNotification`：旧设备不可用、新设备可用等 → 自动重启 audio engine 与讯飞会话，重建格式和 converter。
- `AVAudioSession.mediaServicesWereResetNotification` → 全部重建。
- App 进 inactive/background：主动 `suspendForBackground()`，停止 tap、停止 engine、engine.finish/disconnect；回 active 自动重新开始。

重启后，讯飞要开一个新会话（新的签名 URL/新 sid），不要复用旧连接。音频格式重新从新 input format 取得。

## 2. 讯飞：同声传译流式 API

### 2.1 官方参考与前提

官方文档（以你开通服务当天控制台看到的版本为准）：

- 同声传译 API 文档：<https://www.xfyun.cn/doc/nlp/simultaneous-interpretation/API.html>
- 平台产品页：<https://www.xfyun.cn/services/msi>

公开文档当前可见的 V1 信息：

- WebSocket 地址：`wss://ws-api.xf-yun.com/v1/private/simult_interpretation`
- 鉴权：APIKey + APISecret + AppID，HMAC-SHA256 签名后拼进 URL query；**每次新建连接都要重新签名**
- 音频：16 kHz、16-bit、单声道 PCM；建议每 40ms 送 1280 字节
- 返回：`recognition_results.text`（Base64 后是 ASR JSON 文本）和 `streamtrans_results.text`（Base64 后是翻译 JSON 文本）；可能附带 `tts_results` 音频
- 公开页面说明支持中英互译，但示例代码是中文→英文；**英文→简体中文所需的 `from/to`、语言/识别域、服务版本必须以当前控制台文档为准，不能直接照抄示例**

**先做 M0 接口验证（真实凭证，不写进仓库）：**

1. 在讯飞控制台开通「同声传译」并创建应用；
2. 用一段 16k/16bit/mono PCM 的英文 WAV 或 PCM 跑通 WebSocket；
3. 记录：实际 endpoint、请求参数（`from/to`、识别 language/accent/domain）、首包状态/末包状态、是否必须传 `tts`、最大连接时长、返回中英文原文/译文片段字段、是否有试用额度；
4. 把脱敏后的**响应 JSON** 保存为单元测试 fixture（不含密钥、sid 可截断）；
5. 把确认的参数填进 `XunfeiWireModels` 的配置常量，不要散落在代码各处。

若控制台只给「实时语音转写 + 机器翻译」而没有同声传译，可按同样协议先做“实时转写”，再用单独翻译接口/LLM 翻译；但这属于接入变更，应先停下告知需求方，不能悄悄改成让 DeepSeek 每 0.5 秒翻译 partial（成本和延迟模型不同）。

### 2.2 鉴权（CryptoKit 实现，单独文件 + 测试）

参考 V1 文档的签名方式：

```text
host = ws-api.xf-yun.com
date = 当前 UTC 时间，RFC 1123 格式（例如 Mon, 13 Dec 2021 03:37:23 GMT）
requestLine = GET /v1/private/simult_interpretation HTTP/1.1

signatureOrigin = "host: \(host)\ndate: \(date)\n\(requestLine)"
signature = Base64(HMAC-SHA256(key: apiSecret, data: signatureOrigin))
authorizationOrigin =
  "api_key=\"\(apiKey)\", algorithm=\"hmac-sha256\", headers=\"host date request-line\", signature=\"\(signature)\""
authorization = Base64(authorizationOrigin)
```

URL query 至少包含：`authorization`、`date`、`host`、`serviceId=simult_interpretation`。用 `URLComponents` 生成 query，避免手工拼接时 `+ / =` 等编码出错。`DateFormatter` 必须 `Locale(identifier: "en_US_POSIX")`、`TimeZone(secondsFromGMT: 0)`，格式 `EEE, dd MMM yyyy HH:mm:ss 'GMT'`。

服务端允许约 5 分钟时钟偏差。每次连接新建签名。单元测试用固定 `date` 和固定 dummy secret 验证签名原串/结果稳定（可用 Python/文档示例计算期望值）；真实密钥不进入测试文件。

### 2.3 请求帧

下面的结构仅表达字段关系，**最终字段值以 M0 验证到的官方文档为准**：

```json
{
  "header": {
    "app_id": "<AppID>",
    "status": 0
  },
  "parameter": {
    "ist": {
      "language": "en_us",
      "accent": "mandarin",
      "domain": "ist_ed_open",
      "vto": 15000,
      "eos": 150000
    },
    "streamtrans": { "from": "en", "to": "cn" },
    "tts": {
      "vcn": "x2_xiaoguo",
      "tts_results": {
        "encoding": "raw",
        "sample_rate": 16000,
        "channels": 1,
        "bit_depth": 16,
        "frame_size": 0
      }
    }
  },
  "payload": {
    "data": {
      "audio": "<Base64 PCM>",
      "encoding": "raw",
      "sample_rate": 16000,
      "seq": 1,
      "status": 0
    }
  }
}
```

**警告：以上示例里的 `language=en_us`、`streamtrans.from=en`、`to=cn` 是示意，不是已验证值；公开 V1 示例里是 `zh_cn → en`。Comate 必须按 M0 拿到的当前文档修正并集中配置，不能盲信本代码块。**

发送状态：

- 第一帧：`header.status = 0`、`payload.data.status = 0`；
- 中间帧：`header.status = 1`、`payload.data.status = 1`，`seq` 递增；
- 最后一帧：`header.status = 2`、`payload.data.status = 2`（音频可空或最后一小块），然后等待服务端结束响应再关闭；
- 重连后 `seq` 从 0/1 重新开始；**连接与帧状态机要单独写测试**。

如果控制台允许不传 `tts`，就不传；如果必传，就填入合法参数但**完全丢弃 `tts_results`**，不做 Base64 解码写文件，更不播放。不要因为 TTS 导致费用或内存占用增加。

### 2.4 接收帧与归一化

统一 JSON 信封，V1 大致是：

```json
{
  "header": { "code": 0, "message": "success", "sid": "…", "status": 1 },
  "payload": {
    "recognition_results": {
      "text": "<Base64>",
      "status": 1,
      "format": "json",
      "encoding": "utf8"
    },
    "streamtrans_results": {
      "text": "<Base64>",
      "seq": "5",
      "status": 1,
      "format": "json",
      "encoding": "utf8"
    },
    "tts_results": { "audio": "<Base64> — 忽略，不消费>" }
  }
}
```

- `header.code != 0` 时转成 `XunfeiError(code, userMessage, sid)`；日志最多写 code/message/sid。
- Base64 解码后是 UTF-8 JSON。不要假设一条 WebSocket 文本消息只包含一种结果或只包含整句。
- `recognition_results` 内部（V1）包含 `ws` 词列表、`pgs`（`apd`/`rpl`）、`rg`（被替换范围）、`sub_end`、`ls` 等；`streamtrans_results` 的 `src`、`dst`、`is_final` 是翻译的原/译文与最终标记。**字段可能随版本变化，务必以 M0 fixture 为准。**
- 必须实现 `XunfeiResultAssembler`（纯值类型、可单测）而不是在视图或 coordinator 里 `dst` 直接拼接：
  - 根据 `pgs == "rpl"` 和 `rg` 正确处理中间结果的替换；根据 `apd` 追加稳定前缀；
  - 识别结果要同时适配「每次全量重发」和「增量返回」两种形态（用真实 fixture 确认到底是哪种）；
  - 每个口语句子对应一个稳定的 `captionID`；同一句的中间结果发 `.caption(partial)`，最终结果发一次 `.caption(final)`；下一句换新 UUID；
  - final 的英文和中文必须来自同一句已完成的结果。若供应商的翻译 final 与识别 final 到达时间不同，以供应商的 `is_final`/`sub_end` 语义组合，确保不把半句英文和整句中文配对成一条 final。实现可留 100–300ms 对齐窗口，但不要无限等待；
  - `ls == true`/`header.status == 2` 表示流结束，处理完最后一条 final 后关闭/重连。
- 输入文字清洗：去掉首尾空白和冗余换行；保留正常标点。`CaptionSnapshot.english`、`.chinese` 使用原始语义文本，不显示供应商 JSON 状态。

### 2.5 连接与重连（engine 内部）

- 同一时刻只存在一个 WebSocket；新连接建立前先关闭旧连接并丢弃旧消息。
- 连接建立 = 收到 first response（或至少 WS 握手成功且可以发送），状态 `connecting` → `listening`。
- 断开/网络错误 → `reconnecting(attempt: n)`；退避 0.5s,1s,2s,4s,8s,10s… + 小随机抖动；重连期间不弹窗，coordinator 显示 `正在恢复字幕连接…`。
- 最多无限重试仅对瞬时网络错误；鉴权/余额/服务未开通等业务错误立即停止并上报不可恢复错误，进入 `.failed`，不刷屏重试。
- 发送 backpressure：最多积压约 1.5 秒的音频；满时丢最旧块，不累积延迟。重连期间不重放旧音频（丢到重连成功后的新音频开始）。
- 可选心跳：每 20–30 秒 `sendPing`；或依赖 WS 本身。若服务端对空闲连接超时，按 provider 文档设置。
- 达到供应商单连接最长时长前主动轮换（若 M0 查到上限；未查到则依赖服务端关闭后重连）。
- `disconnect()` 必须幂等；`finish()` 发结束帧并等待/限时关闭，确保不泄漏 `URLSessionWebSocketTask` 和回调。
- 不要在 WebSocket 的 `receive` 回调闭包里递归阻塞；用 async 循环 + `try await receive()`，并把事件通过 `AsyncStream.Continuation.yield` 抛出。continuation 的 `onTermination` 要释放任务。

### 2.6 诊断

设置页提供「测试讯飞」按钮；成功标准是收到至少一条识别文本和一条翻译文本（不是仅仅握手成功）。不要暴露原始密钥。DEBUG 可查看最近 5 条 WS 错误码，不记录音频原文。

## 3. DeepSeek / OpenAI 兼容 Chat Completions

### 3.1 URL 与认证

输入为用户设置的 `baseURL`（如 `https://api.deepseek.com` 或 `https://api.openai.com/v1`）。

归一化函数（纯函数 + 测试）：

1. trim 空白；
2. 若 URL 路径已经以 `/chat/completions` 结尾：直接使用；
3. 否则去掉末尾 `/`，追加 `/chat/completions`。

请对以下输入测试：

| 输入 | 最终 URL |
|---|---|
| `https://api.deepseek.com` | `https://api.deepseek.com/chat/completions` |
| `https://api.deepseek.com/` | 同上 |
| `https://api.openai.com/v1` | `https://api.openai.com/v1/chat/completions` |
| `https://x.example/v1/chat/completions` | 原样 |
| 空、非 http(s) | 报配置错误 |

只允许 https（DEBUG 的本地 mock server 除外）。请求头：

```http
Authorization: Bearer <apiKey>
Content-Type: application/json
Accept: text/event-stream
```

请求体：

```json
{
  "model": "deepseek-chat",
  "messages": [
    { "role": "system", "content": "…见 05…" },
    { "role": "user", "content": "…见 05…" }
  ],
  "stream": true,
  "temperature": 0.2,
  "max_tokens": 800
}
```

- 模型返回文字在 SSE 的 `choices[0].delta.content` 中；只消费它，忽略 `reasoning_content`、`tool_calls` 等。
- 收到 `data: [DONE]` 结束；流可能无 `[DONE]` 直接 EOF，正常结束也算 completed（如有正文）。
- 用 `URLSessionConfiguration`：`timeoutIntervalForRequest = 60`（连接/等待响应头）、`timeoutIntervalForResource = 600`；整体包在可取消 `Task` 里。
- HTTP 非 2xx：读取完整错误 JSON（有大小上限，如 64KB），解析 `error.message` 但**只展示脱敏后的简短中文映射**。不要将原始响应打进 UI 或 release 日志。常见映射：
  - 401/403 → `AI 服务鉴权失败，请检查设置`
  - 402 → `AI 服务余额不足`
  - 404 → `AI 地址或模型不存在`
  - 429 → 可重试（退避）
  - 5xx → 可重试
  - 超时/连接中断 → 可重试
- 兼容非流式响应（有些兼容网关忽略 `stream: true` 返回 `application/json`）：检测 Content-Type 或 body 开头；解析 `choices[0].message.content` 并一次性产出全文。至少不能因此崩溃或空白。

### 3.2 SSE 解析（SSEDecoder）

实现 `AsyncThrowingStream<String, Error>`（delta 文本）。解析测试至少包括：

- 正常多行 `data:`，每行一个 JSON，中间有空行、`: keep-alive` 注释；
- `data:` 后带/不带空格，JSON 横跨网络分片（用 `URLSession.AsyncBytes.lines` 或自写行缓冲，不能假设 JSON 完整地在一次 read 内）；
- content 为 null、空 delta（role only）、只有 reasoning_content → 不产出正文、不报错；
- 最后 `[DONE]`；没有 `[DONE]` 的 EOF；
- 数字字段/未知字段忽略（Codable 解码容错或 JSONSerialization）；
- API 错误帧（有的代理会在 SSE 流中发 `{"error": {...}}`）；
- 非流式 JSON 回退；
- 行太长/流被取消时正确终止。

SSE 事件解析可以按行读取并只处理 `data:` 前缀；不需要完整实现所有 SSE 事件类型，但必须处理空行和注释。

### 3.3 重试

- 仅对可重试错误（网络/DNS/超时/429/5xx/流中途断开且还没有足够正文）自动重试 **1 次**，间隔 1s + 抖动；
- 重试复用同一个 `AIAnswer.id`；开始重试前清空该回答的 `chinese`、`english`、`mode`、`sourceTitles`，避免拼接两次输出；
- 401/403/402/404 不重试，走配置错误路径（02 的 7.2）；
- 如果流中断时已有正文，先把当前状态标为 `.failed` 并显示简短提示；重试可覆盖同一个卡片，成功后恢复。不要让用户点击重试。

### 3.4 测试连接

设置页 `测试连接` 用同一个 LLMClient 发一条最小流式请求，例如 system `"Reply with OK."`、user `"ping"`、`max_tokens: 8`，只要收到非空文本即成功；显示具体错误。此测试不经过备课检索，不影响索引。

## 4. 启用 Mock（只用于 DEBUG 和单元测试）

- `MockTranslationEngine`：按虚拟时间产出至少 3 条字幕：一条 partial→final 的问句（如 `Why does sleep matter for memory?`）、两条陈述；输出中文翻译；支持模拟重连事件。
- `MockLLMClient`：按 prompt 中的 TASK 和候选资料回放预置输出，覆盖 prepared/mixed/general 三种标签；能逐字或逐块产出 `<use>…</use><zh>…</zh><en>…</en>`，用于测 parser 和 UI。
- Mock 的 `AIAnswer` 必须标注「演示模式」小字，不能伪装真实回答；不能把 Mock 暴露成正式配置选项。只允许 Debug scheme 或单元测试注入。

## 5. 安全检查清单

- [ ] 仓库中无真实 APIKey、APISecret、AppID 示例值（使用 `<your-app-id>` 占位）。
- [ ] 无打印整个配置/Keychain 对象的代码。
- [ ] 运行日志不包含字幕原文、回答全文、Base64 音频、Authorization header。
- [ ] URLSession 使用默认 TLS 验证；不实现 `didReceive challenge` 绕过证书。
- [ ] 导入的备课文件只解码文本，不执行任何脚本；限制文件大小（如 ≤10 MB），失败给中文错误。
- [ ] 所有外部文本（字幕、备课内容、模型输出）按纯文本渲染，不用 Markdown 富文本、不解析 HTML。
- [ ] 不调用 `AVSpeechSynthesizer`、`AVAudioPlayer`、`AVAudioFile` 播放、`UIApplication.shared.open` 播放铃声等。
