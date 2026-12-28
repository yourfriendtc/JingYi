# 静译 iPad · 讯飞同声传译 V2.0 真实适配器（独立 V2 模块）

日期：2026-12-28
范围：按用户提供的讯飞同声传译 V2.0 官方文档摘要，**新增独立的 V2 模块**（`XunfeiV2Auth`、`XunfeiV2WireModels`、`XunfeiV2TranslationEngine`）；**不修改 V1 占位文件、不改字段名假装兼容 V1、不改用其他翻译方案**。真机音频采集、真实 DeepSeek 接口/Key、M5 设置向导/Keychain、M6 真机验收继续保持待验证。
前置事实：M4 离线阶段与 M3 thinking 修正已通过 Codemagic `56f3ea0` 构建（日志片段 `** TEST SUCCEEDED **`，2026-12-28 01:51:47；静态发现 383 个测试方法、79 个 Swift 文件）；当前 HEAD `0795e53`（仅文档）。仓库内没有任何真实讯飞 AppID/APIKey/APISecret、真实 sid 或真实录音。

> **后续修正（2026-12-28，见 `.comate/specs/jingyi-xunfei-v2-fixes/`）**：用户复核指出两处必须修正，本文档对应内容已同步：`utc` 格式补 `T` 为 `yyyy-MM-dd'T'HH:mm:ss+0000`（dummy 向量 canonical/签名/URL 同步更新，签名 `XzpqXhhIaSjPRJz30xAxhPBHe5A=`）；删除 `{"ping":true}`/`pingMessage` 业务文本，空闲心跳改为 WebSocket 协议级 ping（`URLSessionWebSocketTask.sendPing`）。

> **真实接口验证前置说明（必须如实告知）**：当前工作环境没有真实讯飞凭证与短英文测试音频，也没有 Xcode/iOS 运行环境，无法在这里完成真实 WebSocket 短音频测试与脱敏 fixture 落盘。本轮先完成 V2 模块、纯逻辑/假 socket 单测与可手动运行的真实冒烟测试入口（环境变量提供凭证，仓库不保存密钥）；真实短英文音频测试与脱敏 fixture 保存需用户在 Mac/真机环境执行或提供本地凭证/音频后完成。**若真实测试中 `lang=en`、`target_lang=cn` 返回额外错误或始终没有 `res_type=trans` 帧，立即停止并报告，不自行切换 V1/DeepSeek 翻译或其他方案。**

---

## 0. 待确认的官方文档细节（请在确认 doc 时核对）

用户摘要已明确：endpoint、查询参数列表、过滤空值 → ASCII 升序 → key/value 严格 URL 编码 → HMAC-SHA1(APISecret) → Base64、`uuid` 每次新值、`utc` 使用 `+0000` 格式、CryptoKit `Insecure.SHA1`、40ms/1280 字节二进制 PCM、空闲 5s ping、结束 `{"end":true}`、`msg_type=action/started` 与 `extra_func.trans.code==0`、`res_type=asr/trans` 且忽略 `tts` 不读 `data.audio`、`seg_id`/`segId` 对应、`type "0"/0` 最终、`"1"/1` 中间、`data.end==true && dst 为空` 忽略、`codec=pcm/samplerate=16000/trans_type=normal/use_tts=false`、不传 `trans_strategy`。

摘要未给出的精确细节，本轮按以下假设实现并**集中在 V2 常量/解码器中**，待官方示例或真实脱敏 fixture 核对后只改一处：

1. **签名串与签名字段**：
   - 签名原文 = 过滤空值后按 key ASCII 升序、对 key 和 value 分别做严格 RFC 3986 百分号编码、以 `&` 连接的 query 串（含 `utc` 编码后的 `%20`/`%3A`/`%2B` 等）；
   - `signature = Base64(HMAC-SHA1(key: APISecret, data: 上述签名原文 UTF-8))`；
   - 最终 URL = `endpoint?<签名原文>&signature=<严格编码后的 Base64>`；签名字段名固定 `signature`。
   - 若官方文档的签名原文是未编码原文、或签名字段名/位置不同，需在确认 doc 时指出，避免用错误算法跑真实接口。
2. **`utc` 格式**：`yyyy-MM-dd'T'HH:mm:ss+0000`（UTC，`Locale(identifier: "en_US_POSIX")`，`TimeZone(secondsFromGMT: 0)`）；`uuid` 使用 `UUID().uuidString`（每次 `connect`/重连重新生成）。初版误写为 `yyyy-MM-dd HH:mm:ss+0000`，已于 2026-12-28 复核修正补 `T`（见 `jingyi-xunfei-v2-fixes`）。
3. **握手消息结构**：假设为 `{"msg_type":"action","action":"started","extra_func":{"trans":{"code":0}}}`（同时容忍 `msg_type=="started"` 的等价形态，不做 V1 兼容）；`extra_func.trans.code` 缺失或非 0 视为失败并报告。
4. **ASR / 翻译消息字段**：假设 ASR 为 `data: {seg_id, type, end, text}`，翻译为 `data: {segId, type, end, src, dst}`；`seg_id`/`segId`/`type` 兼容字符串或数字（`"0"`/0、`"1"`/1）；`end` 兼容 Bool/`"true"`/1；ASR 文本优先 `data.text`（缺失时兼容 `data.src`）。若官方字段名不同（例如 ASR 用 `result`/`src`），请确认时指出。
5. **ping 方式**：使用 WebSocket 协议级 ping（`URLSessionWebSocketTask.sendPing`），不发送业务 JSON 文本；初版假设的 `{"ping":true}` 与 `pingMessage` 已于 2026-12-28 复核删除（见 `jingyi-xunfei-v2-fixes`）。
6. **`audio_encode` 与 `codec` 冲突**：按用户要求先用 `codec=pcm`、`samplerate=16000`，不发送 `audio_encode`，不发送 `trans_strategy`；真实测试结果（服务端是否接受、是否需要 `audio_encode`）记录到 summary 与 README。

---

## 1. 需求与验收目标

1. **独立 V2 鉴权 `XunfeiV2Auth`**：
   - endpoint：`wss://office-api-ast-dx.iflyaisol.com/ast/communicate/si`；
   - 查询参数：`appId`、`accessKeyId`（APIKey）、`uuid`、`utc`、`lang`、`target_lang`、`codec`、`samplerate`、`trans_type`、`use_tts`（`trans_strategy` 本轮不传，空值全部过滤）；
   - 流程：过滤空值 → key ASCII 升序 → key/value 严格 URL 编码 → `HMAC-SHA1(APISecret)` → Base64 → 追加 `signature`；
   - `uuid` 每次连接新值；`utc` 使用 `+0000` 格式；使用 `CryptoKit` 的 `Insecure.SHA1`（`HMAC<Insecure.SHA1>`）；
   - 独立 dummy 向量测试（与 Swift 实现独立计算的期望 canonical query / signature / URL），不依赖 V1 的 `XunfeiAuth`；
   - 日志/错误/描述绝不包含 APIKey、APISecret、完整请求查询串或真实 sid。
2. **V2 协议模型 `XunfeiV2WireModels`**：
   - 请求控制消息：仅结束 `{"end":true}`；空闲心跳使用 WebSocket 协议级 ping（非业务 JSON）；音频帧为二进制 1280 字节 PCM（不 base64、不 JSON 包 JSON）；
   - 响应解码：`msg_type=action/started` 握手；检查 `extra_func.trans.code == 0`；`res_type=asr/trans` 归一化；`res_type=tts` **直接忽略，不读取 `data.audio`**；
   - 句身份：ASR `data.seg_id` 与翻译 `data.segId` 归一化为同一 `sentenceKey`（如 `seg-<id>`）；`type "0"/0` 为 final，`"1"/1` 为 intermediate；`data.end == true` 且 `dst` 为空是仅完成标记，整帧忽略；不重复/不错误拼接；
   - 不把 V2 JSON 字段塞进 V1 `XunfeiResponseEnvelope`/`XunfeiRequestFrame`；V2 解码后映射到既有归一化 `XunfeiRecognitionFragment`/`XunfeiTranslationFragment` 交给 `XunfeiResultAssembler`（只复用归一化句子状态机，不复用 V1 wire 字段）。
3. **V2 引擎 `XunfeiV2TranslationEngine: SpeechTranslationEngine`**：
   - 连接前用 `XunfeiV2Auth` 生成一次性签名 URL（新 uuid/utc）；
   - WebSocket 连接后等待并校验握手（`extra_func.trans.code == 0`），成功后发出 `.state(.listening)`；
   - 握手成功后按 **40ms 节奏**发送 1280 字节二进制 PCM（`AudioChunk.pcm16kLE`），不阻塞音频采集；积压上限约 1.5s，超出丢最旧；
   - 空闲（连续 5s 未发送音频）发送 WebSocket 协议级 ping；恢复发送后重置空闲计时；
   - `finish()` 发送 `{"end":true}`，等待服务端结束/短暂超时后关闭并收尾；`disconnect()` 幂等关闭；切后台由协调器调用 `finish()` 时停止发送并释放 socket；
   - 接收循环处理 asr/trans → `XunfeiResultAssembler` → `.caption` 事件；tts 帧不产生任何事件/不读 audio；完成标记忽略；
   - 传输错误触发 `.reconnecting(attempt:)`，使用**新 uuid/utc 重新签名**重连（退避 0.5s/1s/2s/4s/8s/10s + 抖动，可注入 sleep/clock）；握手 `extra_func.trans.code != 0`、鉴权/业务/协议不可恢复错误 → `.state(.failed(中文提示))`，**不切换其他翻译方案**；
   - 可注入 `XunfeiV2Socket` 协议 + 假 socket 做单元测试，真实实现使用 `URLSessionWebSocketTask`（`URLSession`/WebSocket 仅允许出现在 V2 engine 文件，`LLMClient.swift` 仍保留 HTTP SSE 的 `URLSession`）；
   - 错误/诊断不包含密钥、完整 query、原始响应体；只保留简短中文提示与必要错误 code。
4. **真实短英文音频测试与脱敏 fixture**：
   - 提供 gated 真实冒烟测试入口（仅当环境变量提供 `XUNFEI_V2_APP_ID` / `XUNFEI_V2_API_KEY` / `XUNFEI_V2_API_SECRET` 与短英文 PCM 路径时运行；否则 XCTSkip；密钥不写入代码/测试/日志/仓库）；
   - 使用 `lang=en`、`target_lang=cn`、`codec=pcm`、`samplerate=16000`、`trans_type=normal`、`use_tts=false`、不传 `trans_strategy`；
   - 真实测试成功后把脱敏响应保存为测试 fixture（移除/替换 sid、密钥、完整请求串、个人音频内容；只保留必要协议结构与短文本或脱敏占位）；
   - 若英文→中文返回额外错误或始终没有 `res_type=trans` 帧：立即停止，在 summary/README 如实报告，**不自行改用 V1、DeepSeek 翻译或其他方案**；
   - 真实测试执行受当前环境限制（无凭证/无音频/无 Mac），本轮先完成代码与合成 fixture 单测，真实测试与脱敏 fixture 标记「待用户 Mac/凭证环境执行」。
5. **测试与静态校验**：
   - `XunfeiV2AuthTests`（独立 dummy 向量、参数过滤、默认参数、uuid 新值、utc `+0000`、非法 endpoint、脱敏描述）；
   - `XunfeiV2WireModelsTests`（握手成功/非 0、asr/trans final/intermediate、seg_id/segId 字符串/数字对齐、end+dst 空忽略、tts 不读 audio、未知/非法帧、仅 `end` 常量）；
   - `XunfeiV2TranslationEngineTests`（假 socket：握手、40ms 二进制节奏、空闲 5s 协议级 ping、finish `{"end":true}`、字幕事件/句身份/不重复、tts 忽略、握手错误失败不降级、传输错误新签名重连、无密钥日志）；
   - 更新静态校验：允许 `URLSessionWebSocketTask`/`URLSession` 仅在 V2 engine 文件（以及 `LLMClient.swift` 的 HTTP）；保留无声审计（无播放/TTS/录音文件）；继续禁止真实密钥样式；V1 文件保持原样，M2 对 V1 占位注释的检查继续通过；
   - 运行全部静态脚本、提交推送一次、用户手动 Codemagic 新构建确认 `TEST SUCCEEDED`；真机音频继续标待验证。

---

## 2. 架构与数据流

```text
XunfeiV2EngineConfiguration（appId / apiKey / apiSecret / endpoint / lang / target_lang / codec / samplerate / trans_type / use_tts / ping / 40ms）
        │
        ▼
XunfeiV2Auth.signedURL(config, date, uuid)
  参数过滤空值 → ASCII 升序 → 严格 URL 编码 → HMAC<SHA1>(APISecret) → Base64 → &signature=...
        │ wss URL（日志只输出脱敏描述）
        ▼
XunfeiV2TranslationEngine
  ├─ XunfeiV2Socket（真实 URLSessionWebSocketTask；测试 FakeXunfeiV2Socket）
  ├─ connect(): open → 等待 msg_type=action/started → extra_func.trans.code==0 → .listening
  ├─ 发送循环：每 40ms 从队列取 1280B PCM 二进制帧发送；队列上限约 1.5s；空闲 5s 发 WebSocket 协议级 ping
  ├─ finish(): 发送 {"end":true} → 等待结束/短暂超时 → assembler.finish() → 关闭
  ├─ 接收循环：文本帧 → XunfeiV2WireModels.decode
  │      ├─ action/started（握手/重复）
  │      ├─ res_type=asr  → XunfeiRecognitionFragment(sentenceKey: seg-<id>, text, isFinal: type==0)
  │      ├─ res_type=trans→ 若 end==true && dst 为空 → 忽略；
  │      │                  否则 XunfeiTranslationFragment(sentenceKey: seg-<id>, src, dst, isFinal: type==0)
  │      ├─ res_type=tts  → 直接忽略（不读取 data.audio）
  │      └─ 其他/空 → 忽略
  │                 │
  │                 ▼
  │        XunfeiResultAssembler（复用归一化句子状态机：句身份、快照/增量、final 顺序、对齐窗口）
  │                 │ .caption(CaptionSnapshot)
  │                 ▼
  │        events: AsyncStream<TranslationEngineEvent> → AutoSessionCoordinator（现有）
  └─ 传输错误：.reconnecting(attempt:) → 新 uuid/utc 重新签名 → 重连（可注入 sleep）
```

设计决定：
- **完全独立 V2 目录** `JingYi/Engines/XunfeiV2/`：不改 V1 `XunfeiAuth`/`XunfeiWireModels`/`XunfeiResultAssembler` 的字段与测试；V2 只复用 `XunfeiResultAssembler` 的归一化句子合并逻辑（输入为 V2 解码后生成的归一化 fragment）。
- **Socket 抽象**：`XunfeiV2Socket` 协议隔离 `URLSessionWebSocketTask`，测试用假 socket 完整驱动握手/收发/错误/重连，不访问真实网络；真实实现集中在 V2 engine 文件，便于静态审计白名单。
- **发送节奏与空闲 ping 可注入**：`sleep`/`now`/`uuid`/`utc` 可注入，测试不真实等待 40ms/5s；真实默认用 `Task.sleep` 与系统时钟。
- **握手失败与协议不可用不降级**：`extra_func.trans.code != 0` 或握手缺失 → `.failed("同声传译服务不可用（code …）")`（不暴露原始 message），不尝试 V1/DeepSeek 翻译。
- **TTL/密钥安全**：`XunfeiV2EngineConfiguration.redactedDescription` 仅含 endpoint 与模型参数，不含 apiKey/apiSecret/uuid/完整 query；`XunfeiV2AuthError`/`XunfeiV2EngineError` 只含中文简述与 code；DEBUG 日志最多记录 `msg_type/res_type/segId/type/code`，不记录完整 JSON、密钥或 query。
- **真实 fixture 策略**：本轮新增 `XunfeiV2SyntheticFixtures.swift`（明确 SYNTHETIC）；真实短英文测试由 gated 测试/手动运行产生脱敏 fixture 后再加入 `JingYiTests/Fixtures/`，未完成前 README/summary 标注待验证。

---

## 3. 模块设计细节

### 3.1 `JingYi/Engines/XunfeiV2/XunfeiV2Auth.swift`（新增）

```swift
enum XunfeiV2AuthError: Error, Equatable, LocalizedError {
    case invalidEndpoint
    case unsupportedScheme(String)
    case missingHost
    case missingPath
    case invalidConfiguration(String)
}

struct XunfeiV2AuthParams: Equatable, Sendable {
    var appId: String
    var accessKeyId: String
    var uuid: String
    var utc: String
    var lang: String
    var targetLang: String
    var codec: String
    var sampleRate: Int
    var transType: String
    var useTTS: Bool
    var transStrategy: String? = nil   // 本轮不传，过滤空值

    static func defaultParams(
        appId: String,
        accessKeyId: String,
        uuid: String,
        utc: String,
        lang: String = "en",
        targetLang: String = "cn",
        codec: String = "pcm",
        sampleRate: Int = 16_000,
        transType: String = "normal",
        useTTS: Bool = false,
        transStrategy: String? = nil
    ) -> XunfeiV2AuthParams
}

enum XunfeiV2Auth {
    static let endpointURLString = "wss://office-api-ast-dx.iflyaisol.com/ast/communicate/si"
    static let signatureParameterName = "signature"

    static func utcString(_ date: Date) -> String        // yyyy-MM-dd'T'HH:mm:ss+0000, en_US_POSIX, UTC
    static func queryItems(for params: XunfeiV2AuthParams) -> [(name: String, value: String)]
    static func canonicalQuery(for params: XunfeiV2AuthParams) -> String
    static func signature(canonicalQuery: String, apiSecret: String) -> String // Base64(HMAC<Insecure.SHA1>)
    static func percentEncode(_ value: String) -> String // 严格 RFC3986 unreserved
    static func signedURL(
        endpoint: URL? = nil,
        params: XunfeiV2AuthParams,
        apiSecret: String
    ) throws -> URL
    static func redactedURLDescription(endpoint: URL? = nil) -> String // 不含 query/密钥
}
```

规则：
- 查询参数键名严格：`appId`、`accessKeyId`、`uuid`、`utc`、`lang`、`target_lang`、`codec`、`samplerate`、`trans_type`、`use_tts`（`use_tts` 值 `"true"`/`"false"`；`samplerate` 十进制字符串；`trans_strategy` 为 nil/空时不出现）。
- 过滤空值（`trimmingCharacters(in: .whitespacesAndNewlines).isEmpty`）后，按 key 的 UTF-8 字节 ASCII 升序排序；key/value 均用严格 RFC3986 unreserved 编码（`A-Z a-z 0-9 - . _ ~`，其余 `%XX` 大写）；以 `&` 连接为 `canonicalQuery`。
- `signature = Base64(HMAC<Insecure.SHA1>.authenticationCode(for: Data(canonicalQuery.utf8), using: SymmetricKey(data: Data(apiSecret.utf8))))`；`import CryptoKit`，明确使用 `Insecure.SHA1`。
- `signedURL`：校验 endpoint 为 `wss`（拒绝 `http`/空 host/空 path），用 `URLComponents` + `percentEncodedQuery = canonicalQuery + "&signature=" + percentEncode(signature)`，避免 Foundation 对 `+` 等二次处理；返回 URL。
- `utcString`：`DateFormatter` `locale=en_US_POSIX`、`calendar=gregorian`、`timeZone=UTC`、`dateFormat="yyyy-MM-dd'T'HH:mm:ssZ"`（UTC 下 `Z` 输出 `+0000`）；测试固定日期断言精确字符串。
- `uuid` 由 engine 每次 `connect`/重连生成新值；`XunfeiV2AuthParams` 仅接收传入的 uuid/utc，纯函数可测。
- 脱敏：`redactedURLDescription` 只返回 endpoint（如 `wss://office-api-ast-dx.iflyaisol.com/ast/communicate/si（参数已脱敏）`），不包含 query、apiKey、apiSecret、uuid。

### 3.2 `JingYi/Engines/XunfeiV2/XunfeiV2WireModels.swift`（新增）

```swift
struct XunfeiV2EngineConfiguration: Equatable, Sendable {
    var endpointURLString: String = XunfeiV2Auth.endpointURLString
    var appId: String
    var apiKey: String
    var apiSecret: String
    var lang: String = "en"
    var targetLang: String = "cn"
    var codec: String = "pcm"
    var sampleRate: Int = 16_000
    var transType: String = "normal"
    var useTTS: Bool = false
    var transStrategy: String? = nil       // 本轮不传
    var audioInterval: TimeInterval = 0.04 // 40ms
    var pingInterval: TimeInterval = 5.0
    var maxQueuedAudioChunks: Int = 38     // 约 1.5s
    var redactedDescription: String { ... } // 不含 apiKey/apiSecret/完整 query
}

enum XunfeiV2WireRequest {
    static let endMessage = "{\"end\":true}"
    // 空闲心跳使用 WebSocket 协议级 ping（URLSessionWebSocketTask.sendPing），不发送业务 JSON 文本
}

enum XunfeiV2WireError: Error, Equatable, LocalizedError {
    case invalidMessage
    case missingSegID
    case invalidSegmentType(String?)
    case invalidEndFlag
    // errorDescription 仅中文简述，不含原始响应/密钥
}

struct XunfeiV2ASRFragment: Equatable, Sendable {
    let sentenceKey: String   // "seg-<normalized seg_id>"
    let text: String
    let isFinal: Bool         // type "0"/0
    let isEnd: Bool           // data.end == true
}

struct XunfeiV2TransFragment: Equatable, Sendable {
    let sentenceKey: String   // "seg-<normalized segId>"
    let src: String?
    let dst: String
    let isFinal: Bool         // type "0"/0
    let isEnd: Bool
}

enum XunfeiV2DecodedMessage: Equatable, Sendable {
    case actionStarted(transCode: Int?)
    case actionOther(msgType: String?, action: String?)
    case asr(XunfeiV2ASRFragment)
    case trans(XunfeiV2TransFragment)
    case ttsIgnored
    case completionMarkerIgnored
    case ignored
}

enum XunfeiV2WireModels {
    static func sentenceKey(segID: String) -> String  // "seg-\(segID.trimmed)"
    static func decode(text: String) throws -> XunfeiV2DecodedMessage
    static func decode(data: Data) throws -> XunfeiV2DecodedMessage
}
```

解码规则（基于用户摘要，字段名集中在 `XunfeiV2WireModels`）：
- 顶层必须是 JSON object；解析 `msg_type`、`action`、`res_type`、`extra_func`、`data`。
- **握手**：`msg_type == "action"` 且 `action == "started"`（或 `msg_type == "started"`）→ `.actionStarted(transCode: extra_func.trans.code)`；`transCode` 支持 Int/String，缺失为 nil；不读取/不保留 `extra_func` 里的其他文本。
- **TTS 完全忽略**：`res_type == "tts"` 时**直接返回 `.ttsIgnored`**，在解析 `data` 之前返回；`XunfeiV2` 数据解码结构不包含 `audio` 字段，绝不读取 `data.audio`。
- **ASR**：`res_type == "asr"`：
  - `seg_id` 支持 Int/String，缺失/空 → `.ignored`（不生成 fallback ordinal，避免错配）；
  - `type` 支持 `"0"`/0 → final，`"1"`/1 → intermediate；其他值 → 抛出/忽略（不当作 final）；`end` 支持 Bool/`"true"`/1；
  - 文本取 `data.text`，若 nil 则兼容 `data.src`；空文本且非 final → `.ignored`；
  - 返回 `.asr(...)`，`sentenceKey = "seg-<segID>"`。
- **翻译**：`res_type == "trans"`：
  - `segId` 支持 Int/String，缺失/空 → `.ignored`；`type`/`end` 同上；
  - 取 `data.src`（可选）与 `data.dst`（String，缺失为空）；
  - **若 `end == true` 且 `dst` 为空 → `.completionMarkerIgnored`**（整帧忽略，不送入 assembler，不产生 final/空句）；
  - `dst` 为空且非 end → `.ignored`；
  - 返回 `.trans(...)`，`sentenceKey = "seg-<segId>"`。
- 其他 `res_type` / 空帧 / 无关键字段 → `.ignored`；非法 JSON → 抛 `.invalidMessage`。
- `type` 兼容字符串与数字（`NSNumber`/Int/String），`end` 兼容 Bool/NSNumber/String；`seg_id` 与 `segId` 归一化后必须完全相等才能对齐（例如 12 与 "12" 都归一化为 `"12"`）。

映射到 assembler（engine 内）：
- `.asr(f)` → `XunfeiRecognitionFragment(sentenceKey: f.sentenceKey, text: f.text, pgs: nil, rg: nil, isFinal: f.isFinal, isLast: false)`
- `.trans(f)` → `XunfeiTranslationFragment(sentenceKey: f.sentenceKey, src: f.src, dst: f.dst, isFinal: f.isFinal)`
- 复用 `XunfeiResultAssembler` 的句身份状态机、快照/增量合并、final 顺序与对齐窗口；不修改 assembler 的 V1 语义与测试。

### 3.3 `JingYi/Engines/XunfeiV2/XunfeiV2TranslationEngine.swift`（新增）

```swift
protocol XunfeiV2Socket: AnyObject {
    func connect(url: URL) async throws
    func sendText(_ text: String) async throws
    func sendBinary(_ data: Data) async throws
    func receive() async throws -> XunfeiV2SocketMessage // .text(String) / .binary(Data)
    func cancel() async
}

final class URLSessionXunfeiV2Socket: XunfeiV2Socket {
    // 内部使用 URLSessionWebSocketTask；URLSession 仅此文件出现（+ LLMClient.swift 的 HTTP）
}

final class XunfeiV2TranslationEngine: SpeechTranslationEngine {
    let events: AsyncStream<TranslationEngineEvent>

    init(
        configuration: XunfeiV2EngineConfiguration,
        socketFactory: @escaping (URL) -> XunfeiV2Socket = { URLSessionXunfeiV2Socket(url: $0) },
        uuidProvider: @escaping () -> String = { UUID().uuidString },
        now: @escaping () -> Date = Date.init,
        sleep: @escaping @Sendable (TimeInterval) async -> Void = defaultSleep,
        assembler: XunfeiResultAssembler = XunfeiResultAssembler()
    )

    func connect() async throws
    func push(_ chunk: AudioChunk) async
    func finish() async
    func disconnect() async
}
```

关键行为：
- **connect**：
  1. 生成 `uuid = uuidProvider()`、`utc = XunfeiV2Auth.utcString(now())`、params（`lang=en`、`target_lang=cn`、`codec=pcm`、`samplerate=16000`、`trans_type=normal`、`use_tts=false`、不传 `trans_strategy`），调用 `XunfeiV2Auth.signedURL`；日志只写脱敏描述；
  2. 通过 socketFactory 创建 socket 并 `connect(url:)`；发出 `.state(.connecting)`；
  3. 等待握手文本帧（最多到可配置握手超时/接收返回），解码为 `.actionStarted(transCode:)`；`transCode == 0` 才成功；否则抛 `XunfeiV2EngineError.transNotAvailable(code:)`（不降级）；成功发 `.state(.listening)`，启动发送循环、ping 循环、接收循环（或 connect 返回后由内部 Task 持续接收）。
- **push(_ chunk: AudioChunk)**：
  - 仅在 `.listening`/已握手后接收；把 `chunk.pcm16kLE`（应为 1280 字节，非 1280 按原样/校验）加入有界队列；队列超过 `maxQueuedAudioChunks`（默认 38 ≈1.5s）丢最旧；不阻塞调用方。
- **发送循环**：
  - 等待音频队列非空；每发送一帧二进制 `Data` 后 `sleep(configuration.audioInterval)`（默认 40ms）再发送下一帧；若队列空则等待（`AsyncStream`/continuation），不空转；发送成功后更新 lastSendAt；取消/断开时退出。
  - 每帧直接 `sendBinary(pcm16kLE)`（不 base64、不包 JSON），顺序与 chunk 顺序一致。
- **空闲 ping**：
  - 独立循环每 `pingInterval`（默认 5s）检查 `now().timeIntervalSince(lastActivityAt) >= pingInterval` 且仍 listening，则 `socket.sendPing()` 发送 WebSocket 协议级 ping（非业务 JSON）；发送音频或 ping 更新 `lastActivityAt`；测试注入 `now/sleep` 驱动。
- **finish / disconnect**：
  - `finish()`：若已连接且未结束，发送 `XunfeiV2WireRequest.endMessage`（`{"end":true}`），等待服务端结束/短暂超时（可注入，默认约 1s；收到结束/关闭或超时后），调用 `assembler.finish()` 发出剩余 final，取消发送/接收/ping 任务并关闭 socket，emit `.state(.idle)`；幂等。
  - `disconnect()`：取消所有任务并关闭 socket（若仍连接可先尝试发送 end，不等待），emit `.state(.idle)`；幂等；deinit 取消任务并 finish continuation。
- **接收处理**：
  - 文本消息 → `XunfeiV2WireModels.decode(text:)`；
  - `.asr`/`.trans` → 映射归一化 fragment → `assembler.ingestRecognition/ingestTranslation` → 发出 `.caption`；`.ttsIgnored`/`.completionMarkerIgnored`/`.ignored` 不产生字幕；
  - 收到重复握手 `.actionStarted` 时若 transCode != 0 按错误处理，否则忽略；
  - 非法 JSON/协议错误：发出 sanitized `.diagnostic` 并继续或按错误处理（默认 `.failed("字幕服务返回了无法解析的消息")`，避免静默错配；测试覆盖）；
  - 结束：收到服务端结束/关闭后调用 `assembler.finish()`，emit final，关闭；若尚未发 `.state(.idle)` 则补发。
- **重连**：
  - 接收/发送遇到传输错误（非取消/非主动 finish）→ emit `.state(.reconnecting(attempt: n))`，退避等待（0.5,1,2,4,8,10… 秒 + 小抖动，可注入 sleep），用**新 uuid/utc 重新签名**重新 `connect`/握手；成功后 `.listening` 并重置重连计数；`transCode != 0`/鉴权/业务错误立即 `.failed` 并停止（不切换其他方案）。
  - 重连期间不重放旧音频；清空/丢弃旧队列（新连接只发送新音频）；`assembler` 在会话重连时重置还是保留？为避免旧句错配，重连新会话调用 `assembler.reset()`（旧已显示字幕由 coordinator 保留；新句 key 从新连接 seg 重新开始）。
- **错误映射**：
  - `XunfeiV2EngineError`：`invalidConfiguration`、`invalidEndpoint`、`handshakeFailed`、`transNotAvailable(code: Int?)`、`serverError(code: String?)`、`invalidMessage`、`transport`、`cancelled`；`userMessage` 中文简短（如 `同声传译服务不可用（code 12345）` 只含 code，不含原始 message/sid/密钥）；不把完整 URL/query/apiKey/apiSecret 写入任何错误或日志。
- **真实 socket**：
  - `URLSessionXunfeiV2Socket` 使用 `URLSession(configuration: .ephemeral)` + `webSocketTask(with: url)`，`resume()`；`receive()` 使用 `try await task.receive()` 映射 `.string`/`.data`；`sendText` 使用 `.string`，`sendBinary` 使用 `.data`；`sendPing()` 用 `task.sendPing { error in ... }` + `withCheckedThrowingContinuation` 包装；`cancel()` 调用 `cancel(with: .goingAway, reason: nil)`；不使用自定义 TLS 绕过；`URLSession` 仅此文件出现。

### 3.4 真实冒烟测试与脱敏 fixture

- 新增 `JingYiTests/XunfeiV2LiveSmokeTests.swift`（默认 `XCTSkip`）：
  - 读取环境变量 `XUNFEI_V2_APP_ID`、`XUNFEI_V2_API_KEY`、`XUNFEI_V2_API_SECRET`、`XUNFEI_V2_TEST_PCM_PATH`（或 `XUNFEI_V2_TEST_WAV_PATH`）；任一缺失 `throw XCTSkip("未提供真实讯飞 V2 凭证/测试音频，跳过真实冒烟测试")`；
  - 使用短英文 PCM（16k/16-bit/mono；由用户本地提供，不入库）按 40ms/1280B 推送；打印/记录只含脱敏事件（不使用完整 URL/密钥）；
  - 断言：握手 `extra_func.trans.code == 0`、至少收到一条 `res_type=asr` 与至少一条 `res_type=trans`（`lang=en`、`target_lang=cn`）；若返回额外错误或没有 trans 帧，测试失败并输出脱敏错误信息；不切换方案；
  - 真实测试后人工把脱敏响应 JSON 保存到 `JingYiTests/Fixtures/XunfeiV2RedactedFixtures.swift`（去掉 sid、密钥、完整请求串与个人音频内容；保留字段结构与脱敏文本），并把真实测试结果（是否需 `audio_encode`、`codec=pcm` 是否被接受、trans 帧/错误）写入 summary/README。
- 本轮先新增 `JingYiTests/Fixtures/XunfeiV2SyntheticFixtures.swift`（明确标注 SYNTHETIC，非真实响应），供 wire/engine 单测；真实脱敏 fixture 等待真实测试后补充，README/summary 如实标「待验证」。

---

## 4. 受影响文件

| 文件 | 类型 | 内容 |
|---|---|---|
| `JingYi/Engines/XunfeiV2/XunfeiV2Auth.swift` | 新增 | V2 endpoint、参数模型、过滤/ASCII 排序/严格编码/HMAC-SHA1(Insecure.SHA1)/Base64、signedURL、utc/uuid、脱敏描述、独立 dummy 向量测试目标 |
| `JingYi/Engines/XunfeiV2/XunfeiV2WireModels.swift` | 新增 | 配置、仅 `end` 控制消息、响应解码、握手 `extra_func.trans.code`、ASR/trans 归一化、`seg_id`/`segId` → sentenceKey、final/intermediate、end+dst 空忽略、tts 忽略且不读 audio |
| `JingYi/Engines/XunfeiV2/XunfeiV2TranslationEngine.swift` | 新增 | `XunfeiV2Socket` 协议、`URLSessionXunfeiV2Socket`（含 `sendPing()` 协议级 ping）、`XunfeiV2TranslationEngine: SpeechTranslationEngine`（握手、40ms 发送、5s 协议级 ping、`{"end":true}`、接收/assembler、重连、错误映射、可注入依赖） |
| `JingYiTests/XunfeiV2AuthTests.swift` | 新增 | 独立 dummy 向量、参数默认/过滤/排序/编码/签名、utc/uuid、非法 endpoint、脱敏 |
| `JingYiTests/XunfeiV2WireModelsTests.swift` | 新增 | 握手/错误 code、ASR/trans 字符串/数字 type、seg 对齐、end+dst 空、tts 不读 audio、非法/未知帧、仅 `end` 常量 |
| `JingYiTests/XunfeiV2TranslationEngineTests.swift` | 新增 | 假 socket 驱动握手、40ms 节奏、空闲协议级 ping、finish end、字幕事件、tts 忽略、握手错误不降级、传输错误重连新签名、日志脱敏 |
| `JingYiTests/XunfeiV2LiveSmokeTests.swift` | 新增（gated） | 环境变量提供凭证/短英文 PCM 时运行真实冒烟；默认 `XCTSkip`；不写密钥/完整 query |
| `JingYiTests/Helpers/XunfeiV2TestDoubles.swift` | 新增 | `FakeXunfeiV2Socket`、可控时钟/睡眠、消息队列、断言辅助 |
| `JingYiTests/Fixtures/XunfeiV2SyntheticFixtures.swift` | 新增 | SYNTHETIC 握手/asr/trans/tts/完成标记/错误 fixture（非真实响应） |
| `JingYiTests/Fixtures/XunfeiV2RedactedFixtures.swift` | 待真实测试后新增 | 真实短英文测试脱敏 fixture（不含密钥/sid/完整请求串/个人音频） |
| 既有静态脚本（M0/M1/rework/M2/M3/display/M4） | 修改 | 允许 `URLSession`/`URLSessionWebSocketTask` 仅出现在 V2 engine（及 `LLMClient.swift` 的 HTTP）；继续禁止旧 V1 真实引擎/播放/TTS/真实密钥；M2 V1 占位检查保持 |
| `README.md` | 修改 | V2 模块、真实测试待验证、脱敏 fixture 状态、静态脚本、验证矩阵、待验证清单 |
| `.comate/specs/jingyi-xunfei-v2-adapter/*` | 新增 | 本 doc / tasks / summary / verify_static.py |

不修改：V1 `JingYi/Engines/Xunfei/XunfeiAuth.swift`、`XunfeiWireModels.swift`、`XunfeiResultAssembler.swift` 字段与测试；`MockTranslationEngine`；`AutoSessionCoordinator`/`RootView`（V2 接入 UI/真实运行在 M5）；`JingYi-iPad-Framework-v1.2/**`；`.github/workflows/ios-test.yml`；`codemagic.yaml`。

---

## 5. 边界条件与异常处理

| 场景 | 处理 |
|---|---|
| 查询参数有空值/`trans_strategy=nil` | 过滤空值，不输出该 key；默认参数严格为 `lang=en`/`target_lang=cn`/`codec=pcm`/`samplerate=16000`/`trans_type=normal`/`use_tts=false` |
| `+`/`:`/空格/中文等在 query 中 | 严格 RFC3986 编码（`+`→`%2B`、空格→`%20`），`percentEncodedQuery` 赋值避免二次编码；签名 Base64 也严格编码后追加 |
| 非法/非 wss endpoint、缺 host/path | `XunfeiV2AuthError` 中文错误，不生成 URL |
| 握手 `extra_func.trans.code != 0` / 缺失 | 抛 `XunfeiV2EngineError.transNotAvailable(code:)`，`.state(.failed(...))`，不降级其他方案；真实测试时立即报告 |
| 握手前收到无关帧 / 非法 JSON | 忽略无关帧直到握手；非法 JSON 握手失败；后续非法 JSON 失败并 sanitized 诊断，不崩溃 |
| `res_type=tts`（即使 `data.audio` 很大/非法） | 解码前直接 `.ttsIgnored`，不读取 `data.audio`、不产生字幕/事件/日志正文 |
| `data.end == true` 且 `dst` 为空 | `.completionMarkerIgnored`，不送入 assembler，不产生空 final/重复 final |
| `type` 为 `"0"`/0 vs `"1"`/1；`seg_id`/`segId` 数字/字符串 | 统一归一化；final 才标记 `isFinal`；seg 缺失/为空不生成 fallback key（忽略并诊断，避免错配） |
| 同一句中间帧/最终帧重复、迟到、乱序 | 复用 `XunfeiResultAssembler` 的 closedKeys/draining/快照合并规则；不按文本相同抑制不同句 final |
| 音频队列积压 | 上限约 1.5s（38 块），超限丢最旧，不累积延迟；重连期间丢弃旧队列不重放 |
| 空闲 5s | 发送 WebSocket 协议级 ping；发送音频/收到活动重置；取消/结束停止 |
| `finish()` 时服务端不结束 | 发送 `{"end":true}` 后最多等待约 1s，随后取消任务/关闭 socket，`assembler.finish()` 发出剩余 final；幂等 |
| 传输错误/断开 | `.reconnecting(attempt:)` + 退避 + 新 uuid/utc 重新签名；握手业务错误/鉴权错误直接 `.failed` |
| 日志/错误 | 不含 apiKey/apiSecret、完整 query、uuid（可选脱敏）、原始响应 message/sid；只保留 code 与中文简述 |
| 真实测试 `lang=en,target_lang=cn` 异常 | 立即报告并停止，不自行改用 V1/DeepSeek/其他参数方案 |

---

## 6. 测试计划（离线单测 + gated 真实测试）

- **`XunfeiV2AuthTests`**：
  - `testDummyVectorCanonicalQueryOrderAndEncoding`（独立计算的 dummy canonical query，验证 ASCII 排序与严格编码）；
  - `testDummyVectorSignatureAndSignedURL`（固定 dummy secret/uuid/utc，期望 Base64 签名与最终 URL；期望值由独立 Python HMAC-SHA1 计算，不调用 Swift 实现生成期望）；
  - `testDefaultsMatchConfirmedParams`（`lang=en`、`target_lang=cn`、`codec=pcm`、`samplerate=16000`、`trans_type=normal`、`use_tts=false`、无 `trans_strategy`/`audio_encode`）；
  - `testEmptyParamsFilteredAndTransStrategyOmitted`；
  - `testUTCFormatUsesPlusZeroZeroZeroZero`（固定日期精确字符串）；
  - `testSignedURLCreatesNewUUIDEachTime`（注入 uuid/时钟，验证参数化）；
  - `testInvalidEndpointAndSchemeRejected`；
  - `testRedactedDescriptionHidesKeysAndQuery`（不含 apiKey/apiSecret/完整 query）。
- **`XunfeiV2WireModelsTests`**：
  - `testActionStartedWithTransCodeZero` / `testActionStartedNonZeroOrMissingTransCode`；
  - `testASRFinalAndIntermediateStringAndNumericTypes`；
  - `testTransFinalIntermediateAndSegIDMatchesASRKey`（`seg_id: 12` 与 `segId: "12"` 生成同一 `seg-12`）；
  - `testCompletionMarkerEndTrueWithEmptyDstIsIgnored`；
  - `testTTSFrameIsIgnoredWithoutReadingAudio`（fixture 的 `data.audio` 故意为非法/大对象也不报错）；
  - `testInvalidJSONAndMissingSegIDIgnoredOrThrow`；
  - `testControlMessageEndOnly`（仅 `{"end":true}` 常量，wire 不含 `pingMessage`）；
  - `testFlexibleTypeEndParsing`（`"0"`/0、`"1"`/1、true/`"true"`/1）。
- **`XunfeiV2TranslationEngineTests`**（`FakeXunfeiV2Socket` + 注入 sleep/now/uuid）：
  - `testConnectHandshakeTransCodeZeroEmitsListening`；
  - `testConnectTransCodeNonZeroFailsWithoutFallback`（断言 `.failed` 中文提示、无其他引擎/请求）；
  - `testSendsBinaryPCMAt40msCadence`（推入多块，断言顺序、1280B、发送间隔 40ms 记录）；
  - `testIdlePingEveryFiveSeconds`（空闲时钟推进 5s 发协议级 ping；发送音频后重置）；
  - `testFinishSendsEndMessageAndCloses`（`{"end":true}`、幂等、`.idle`、assembler 收尾）；
  - `testASRAndTransFramesEmitCaptionsWithMatchingSegIdentity`（中间→最终、中文/英文同句、不重复 final）；
  - `testTTSFramesProduceNoCaptionOrEvents`；
  - `testCompletionMarkerDoesNotProduceEmptyFinal`；
  - `testTransportErrorReconnectsWithNewSignedURLAndUUID`（重连次数/新 uuid/脱敏诊断）；
  - `testErrorsAndDiagnosticsNeverContainSecretsOrFullQuery`。
- **`XunfeiV2LiveSmokeTests`**（gated）：环境变量缺失时 `XCTSkip`；有凭证/短英文 PCM 时按 40ms 推送并断言握手成功 + 至少一条 asr + 至少一条 trans；异常时失败并报告；不打印密钥/完整 query。
- **测试数量**：预计新增 35–45 个测试方法（最终以静态统计为准）；既有 383 个测试保持通过。

---

## 7. 静态校验与文档更新

- 新增 `.comate/specs/jingyi-xunfei-v2-adapter/verify_static.py`：
  - 必需文件存在；Swift 结构扫描；import 白名单（新增 `CryptoKit` 已有；无第三方）；
  - 独立 V2 断言：endpoint、参数键名、过滤/排序/严格编码/HMAC-SHA1(Insecure.SHA1)/Base64、utc `+0000`、uuid 新值、脱敏描述；
  - Wire 断言：`{"end":true}`、ping 常量、`msg_type/action/started`、`extra_func.trans.code`、`res_type=asr/trans/tts`、tts 不读 `audio`、`seg_id`/`segId`、type 0/1、end+dst 空忽略；
  - Engine 断言：40ms 发送、5s 协议级 ping（`URLSessionWebSocketTask.sendPing` 包装）、finish end、socket 协议/真实 `URLSessionWebSocketTask`、重连新签名、错误脱敏；
  - 审计：`URLSessionWebSocketTask`/`URLSession` 仅 V2 engine 与 `LLMClient.swift`；V1 文件字段未被改动；无声审计（无播放/TTS/录音文件）；无真实密钥样式；
  - 测试方法存在与总数下限；SYNTHETIC fixture 标注；真实脱敏 fixture 状态（待验证时不伪造）。
- 更新既有静态脚本：URLSession/WebSocket 白名单与说明；保持 M2 V1 占位检查、M1 rework 等全部通过。
- 更新 `README.md` 与 `.comate/specs/jingyi-xunfei-v2-adapter/summary.md`：V2 模块状态、真实短英文测试结果（待验证）、脱敏 fixture 状态、`codec` vs `audio_encode` 实测结果（待验证）、静态校验与 Codemagic 状态、待验证清单（真实讯飞 V2 真实测试/真机音频/真实 DeepSeek/人工视觉验收）。

---

## 8. 预期结果

1. V2 模块独立实现并通过全部静态校验；V1 占位文件与测试不变；既有 7 个静态脚本适配后全部通过。
2. 独立 dummy 向量测试验证参数排序、严格编码、HMAC-SHA1(Insecure.SHA1) 与 Base64；假 socket 单测验证握手、40ms 发送、5s 协议级 ping、`{"end":true}`、句身份对齐、tts 忽略、完成标记忽略、重连与错误脱敏。
3. 提交并推送一次到 `main`，用户手动 Codemagic 新构建确认 `TEST SUCCEEDED`（含本轮新增测试）；真机音频与真实接口保持「待验证」。
4. **真实短英文音频测试与脱敏 fixture**：因当前环境无真实凭证/音频/Mac，本轮不能实际执行；提供 gated 冒烟测试入口与操作说明，等待用户在 Mac/凭证环境运行后保存脱敏 fixture 并回报；若 `lang=en`/`target_lang=cn` 返回额外错误或始终无 `trans` 帧，立即报告并停止，不自行改用其他方案。
5. 不开始 M5；不把真实接口/真机标为通过；真实 key 不进入代码、测试、日志或仓库。
