# 静译 iPad · 讯飞同声传译 V2.0 独立适配器（XunfeiV2Auth / XunfeiV2WireModels / XunfeiV2TranslationEngine）总结

日期：2026-12-28
范围：按用户提供的讯飞同声传译 V2.0 官方文档摘要，新增**独立 V2 模块**；**未修改 V1 占位文件与测试、未改字段名假装兼容 V1、未切换其他翻译方案**。真实短英文测试与脱敏 fixture 因当前环境无真实凭证/测试音频/Mac 未执行；真机音频、真实 DeepSeek 接口/Key、M5/M6 继续待验证/未开始；真实 key 未进入代码、测试、日志或仓库。
前置事实：M4 离线阶段与 M3 thinking 修正已通过 Codemagic `56f3ea0` 构建（`** TEST SUCCEEDED **`，2026-12-28 01:51:47）；当前基线 `0795e53`（仅文档），静态发现 383 个测试方法、79 个 Swift 文件；8 个静态校验脚本在改动前通过。

> **后续修正（2026-12-28，见 `.comate/specs/jingyi-xunfei-v2-fixes/`）**：用户复核指出两处必须修正，本文档对应内容已同步：`utc` 格式补 `T` 为 `yyyy-MM-dd'T'HH:mm:ss+0000`（dummy 向量 canonical/签名/URL 更新，签名 `XzpqXhhIaSjPRJz30xAxhPBHe5A=`）；删除 `{"ping":true}`/`pingMessage` 业务文本，空闲心跳改为 WebSocket 协议级 ping（`URLSessionWebSocketTask.sendPing`）。

## 1. 实现内容

| 文件 | 类型 | 内容 |
|---|---|---|
| `JingYi/Engines/XunfeiV2/XunfeiV2Auth.swift` | 新增 | 独立 `XunfeiV2Auth`（endpoint `wss://office-api-ast-dx.iflyaisol.com/ast/communicate/si`、`signature` 参数）、`XunfeiV2AuthParams`（`appId`/`accessKeyId`/`uuid`/`utc`/`lang`/`target_lang`/`codec`/`samplerate`/`trans_type`/`use_tts` + 可选 `transStrategy`）、默认 `lang=en`/`target_lang=cn`/`codec=pcm`/`samplerate=16000`/`trans_type=normal`/`use_tts=false`；`utcString`（`yyyy-MM-dd'T'HH:mm:ss+0000`，en_US_POSIX/UTC）；`queryItems` 过滤空值 + key UTF-8 ASCII 升序；`percentEncode` 严格 RFC3986；`canonicalQuery`；`signature` = Base64(HMAC<Insecure.SHA1>(APISecret, canonicalQuery UTF-8))；`signedURL`（仅 wss、`percentEncodedQuery = canonical + &signature=...`）；`redactedURLDescription`（仅 endpoint + `（参数已脱敏）`） |
| `JingYi/Engines/XunfeiV2/XunfeiV2WireModels.swift` | 新增 | `XunfeiV2EngineConfiguration`（endpoint/appId/apiKey/apiSecret/lang/targetLang/codec/sampleRate/transType/useTTS/transStrategy/audioInterval 40ms/pingInterval 5s/maxQueuedAudioChunks 38/handshakeTimeout/finishTimeout/`redactedDescription`）；`XunfeiV2WireRequest.endMessage = {"end":true}`（仅此控制文本；空闲心跳使用 WebSocket 协议级 ping，不含 `pingMessage`）；`XunfeiV2WireError`；`XunfeiV2ASRFragment`/`XunfeiV2TransFragment`/`XunfeiV2DecodedMessage`；`decode(text:)`/`decode(data:)`：握手 `msg_type=action`+`action=started`（兼容 `msg_type=started`）读取 `extra_func.trans.code`；`res_type=tts` 在解析 data 前直接 `.ttsIgnored` 且不访问任何音频字段；`asr` 解析 `seg_id`/`type`/`end`/`text`（兼容 `src`）；`trans` 解析 `segId`/`type`/`end`/`src`/`dst`；`end==true && dst` 空 → `.completionMarkerIgnored`；`seg_id`/`segId` 归一化同一 `seg-<id>`；`type "0"/0` final、`"1"/1` intermediate；缺 seg/空帧/未知类型忽略；非法 JSON 抛 `.invalidMessage` |
| `JingYi/Engines/XunfeiV2/XunfeiV2TranslationEngine.swift` | 新增 | `XunfeiV2SocketMessage`/`XunfeiV2Socket` 协议；`URLSessionXunfeiV2Socket`（`URLSessionWebSocketTask` 真实实现，`URLSession` 仅此文件 + `LLMClient.swift`）；`XunfeiV2EngineError`（中文 `userMessage` 不含密钥/完整 query/原始 message）；`XunfeiV2TranslationEngine: SpeechTranslationEngine`：connect（新 uuid/utc 签名、握手 `extra_func.trans.code==0`、`.connecting`→`.listening`，非 0/缺失 `.failed` 不降级）、push（有界队列 38 块丢最旧）、发送循环（40ms/帧、1280B 二进制 PCM）、空闲 5s WebSocket 协议级 ping（`sendPing()`）、`finish`（发送 `{"end":true}`、等待/超时、assembler 收尾、关闭、`.idle`、幂等）、`disconnect`（幂等）、接收循环（asr/trans→`XunfeiResultAssembler`→`.caption`；tts/完成标记忽略；非法帧 `.failed`）、传输错误 `.reconnecting(attempt:)` + 新 uuid/utc 重签 + 退避重连、assembler 重连 reset、诊断计数 `receivedASRFrameCount`/`receivedTransFrameCount` |
| `JingYiTests/XunfeiV2AuthTests.swift` | 新增（8） | 独立 dummy 向量（canonical query / Base64 签名 / 完整 signed URL 由 Python hmac/hashlib/base64 独立计算）、默认参数（无 `trans_strategy`/`audio_encode`）、空值过滤、`utc` 精确 `+0000`、不同 uuid/utc 生成不同 URL、非法 scheme/缺 path、脱敏描述 |
| `JingYiTests/XunfeiV2WireModelsTests.swift` | 新增（10） | 握手 code 0/非 0/缺失/`msg_type=started`、ASR final/intermediate 字符串/数字 type、trans final/intermediate 与 `seg_id`/`segId` 同 key、`end=true && dst` 空忽略、tts 帧不读 audio、非法 JSON/缺 seg/未知类型、`{"end":true}` 常量、灵活 type/end、配置默认与脱敏 |
| `JingYiTests/XunfeiV2TranslationEngineTests.swift` | 新增（10） | 假 socket：握手成功/非 0 失败不降级、40ms 二进制节奏与 1280B/顺序、空闲 5s 协议级 ping（发送后重置，`sentTexts` 无 ping 文本）、finish 发送 `{"end":true}`/幂等/`.idle`、asr+trans 同句字幕（中间→最终不重复、同 caption id）、tts 无字幕、完成标记不产生空 final、传输错误重连使用新 uuid/新签名 URL、错误/诊断不含密钥/完整 query |
| `JingYiTests/XunfeiV2LiveSmokeTests.swift` | 新增（gated） | 读取 `XUNFEI_V2_APP_ID`/`XUNFEI_V2_API_KEY`/`XUNFEI_V2_API_SECRET`/`XUNFEI_V2_TEST_PCM_PATH`，缺失 `XCTSkip`；按 40ms/1280B 推送短英文 PCM；断言握手成功 + 至少一条 `asr` + 至少一条 `trans`；失败只输出脱敏信息；不打印密钥/完整 query |
| `JingYiTests/Helpers/XunfeiV2TestDoubles.swift` | 新增 | `FakeXunfeiV2Socket`（连接 URL/文本/二进制/取消/入站队列/错误）、`FakeXunfeiV2SocketFactory`、`RecordingXunfeiV2Sleeper`、`ManualXunfeiV2Sleeper`（可取消）、`FakeXunfeiV2Clock`、`SequentialXunfeiV2UUIDProvider`、`XunfeiV2EventRecorder`、`makeXunfeiV2AudioChunk` |
| `JingYiTests/Fixtures/XunfeiV2SyntheticFixtures.swift` | 新增 | 明确标注 SYNTHETIC / NOT real Xunfei responses：握手成功/非 0/缺 code、actionOther、ASR 中间/最终/非法 type/缺 seg/空中间、trans 中间/最终/完成标记（含空白 dst）/缺 seg/空 dst、tts（含非法 `data.audio`）、未知 res_type、空对象、非法 JSON |
| 既有静态脚本（M0/M1/rework/M2/M3/display/M4） | 修改 | `URLSession` 白名单扩为 `LLMClient.swift` + `XunfeiV2TranslationEngine.swift`；`URLSessionWebSocketTask` 仅允许 V2 engine；继续禁止 `import Speech`、旧 `XunfeiTranslationEngine`、`URLSession.shared`、播放/TTS/真实密钥；M2 V1 占位检查保持 |
| `.comate/specs/jingyi-xunfei-v2-adapter/*` | 新增 | 本 doc / tasks / summary / verify_static.py（23 项） |
| `README.md` | 修改 | V2 独立适配器状态/参数/假设/真实测试步骤/待验证清单/文件树/验证矩阵/里程碑/规格决策补充 |

未修改：V1 `JingYi/Engines/Xunfei/XunfeiAuth.swift`、`XunfeiWireModels.swift`、`XunfeiResultAssembler.swift` 字段与测试；`MockTranslationEngine`；`AutoSessionCoordinator`/`RootView`（V2 接入 UI/真实运行在 M5）；`JingYi-iPad-Framework-v1.2/**`；`.github/workflows/ios-test.yml`；`codemagic.yaml`。

## 2. 关键行为与假设

- **独立鉴权**：V2 不引用 V1 `XunfeiAuth`；`uuid` 每次 `connect`/重连由 `uuidProvider` 新生成；`utc` 为 `yyyy-MM-dd'T'HH:mm:ss+0000`（2026-12-28 复核修正补 `T`）；过滤空值后按 key UTF-8 字节升序；key/value 严格 RFC3986 编码；`HMAC<Insecure.SHA1>` + Base64；签名字段 `signature` 也严格编码后追加；默认参数 `lang=en`/`target_lang=cn`/`codec=pcm`/`samplerate=16000`/`trans_type=normal`/`use_tts=false`，不传 `trans_strategy`/`audio_encode`。
- **Dummy 向量（独立 Python 计算，2026-12-28 复核修正后）**：`appId=test-app-id`、`accessKeyId=test-access-key-id`、`apiSecret=test-api-secret`、`uuid=00000000-0000-0000-0000-000000000000`、`utc=2026-01-02T03:04:05+0000`；canonical = `accessKeyId=test-access-key-id&appId=test-app-id&codec=pcm&lang=en&samplerate=16000&target_lang=cn&trans_type=normal&use_tts=false&utc=2026-01-02T03%3A04%3A05%2B0000&uuid=00000000-0000-0000-0000-000000000000`；签名 = `XzpqXhhIaSjPRJz30xAxhPBHe5A=`；URL 中签名为 `XzpqXhhIaSjPRJz30xAxhPBHe5A%3D`。
- **协议模型**：`tts` 在解析 `data` 前直接忽略、不读 `data.audio`；`end==true && dst` 空整帧忽略；`seg_id`/`segId` 归一化同一 `seg-<id>`；`type "0"/0` final、`"1"/1` intermediate；V2 解码后映射为归一化 `XunfeiRecognitionFragment`/`XunfeiTranslationFragment` 复用 `XunfeiResultAssembler`（V1 wire 字段不复用）。
- **引擎**：握手成功才启动 40ms 发送循环（每帧 1280B 二进制 PCM，队列上限 38 块丢最旧）；空闲 5s 发送 WebSocket 协议级 ping（`URLSessionWebSocketTask.sendPing`）；`finish()` 发送 `{"end":true}` 后短暂等待/超时、assembler 收尾、`.idle`；传输错误 `.reconnecting(attempt:)` + 退避 + 新 uuid/utc 重签；握手非 0/缺失、非法消息、鉴权/协议错误直接 `.failed`，**不降级到 V1/DeepSeek/其他方案**；错误/诊断只含中文简述与 code，不含密钥/完整 query/原始 message/sid。
- **真实测试前置**：当前工作环境无真实凭证、无短英文 PCM、无 Xcode/Mac，无法执行真实 WebSocket 测试与保存真实脱敏 fixture；`XunfeiV2LiveSmokeTests` 默认 `XCTSkip`，仅在本地环境变量提供凭证/音频时运行。**未伪造真实脱敏 fixture**；若真实测试 `lang=en`/`target_lang=cn` 返回额外错误或始终没有 `trans` 帧，立即停止并报告，不切换方案。

## 3. 实际运行的静态校验（Windows）

| 命令 | 结果 |
|---|---|
| `python .comate/specs/jingyi-xunfei-v2-adapter/verify_static.py` | **23 passed, 0 failed**；412 个测试方法、88 个 Swift 文件；退出码 0 |
| `python .comate/specs/jingyi-m4-offline-retrieval/verify_static.py` | **33 passed, 0 failed**；退出码 0 |
| `python .comate/specs/jingyi-m3-offline-pipeline/verify_static.py` | **34 passed, 0 failed**；退出码 0 |
| `python .comate/specs/jingyi-m2-offline-stage/verify_static.py` | **34 passed, 0 failed**；退出码 0 |
| `python .comate/specs/jingyi-display-font-scale/verify_static.py` | **28 passed, 0 failed**；退出码 0 |
| `python .comate/specs/jingyi-m1-rework/verify_static.py` | **57 passed, 0 failed**；退出码 0 |
| `python .comate/specs/jingyi-m1-pure-logic/verify_static.py` | **22 passed, 0 failed**；退出码 0 |
| `python .comate/specs/jingyi-m0-skeleton/verify_static.py` | **50 passed, 0 failed**；退出码 0 |

测试方法总数 412 = 原 383 + 新增 29（`XunfeiV2AuthTests` 8、`XunfeiV2WireModelsTests` 10、`XunfeiV2TranslationEngineTests` 10、`XunfeiV2LiveSmokeTests` 1 gated）。静态校验不等同于编译/XCTest 实跑。

## 4. 待确认的官方文档细节（本轮按假设集中实现，待真实 fixture 核对）

1. 签名原文是否为「过滤空值 → ASCII 升序 → key/value 严格 URL 编码 → `&` 连接」的编码串；签名字段名是否为 `signature`（当前实现如此，最终 URL 为 `canonical + &signature=<encoded Base64>`）；
2. `utc` 精确格式已按用户 2026-12-28 复核修正为 `yyyy-MM-dd'T'HH:mm:ss+0000`；`uuid` 大小写是否影响待真实 fixture 核对；
3. 握手 JSON 是否确为 `{"msg_type":"action","action":"started","extra_func":{"trans":{"code":0}}}`（当前也兼容 `msg_type:"started"`）；
4. ASR/trans `data` 字段名是否为 `seg_id`/`segId`/`type`/`end`/`text`/`src`/`dst`（当前 ASR 文本优先 `data.text`，缺失兼容 `data.src`）；
5. 空闲心跳已按用户 2026-12-28 复核改为 WebSocket 协议级 ping（`URLSessionWebSocketTask.sendPing`），删除 `{"ping":true}`/`pingMessage` 业务文本；服务端是否接受协议级 ping 待真实测试核对；
6. `codec=pcm` 与文档 `audio_encode` 冲突：当前按用户要求用 `codec=pcm`、不发送 `audio_encode`/`trans_strategy`，真实结果待记录。

## 5. 真实短英文测试与脱敏 fixture 状态（待用户执行）

- **未执行**：当前环境无真实凭证/测试音频/Mac，未运行真实 WebSocket 测试，未保存 `JingYiTests/Fixtures/XunfeiV2RedactedFixtures.swift`，未伪造真实响应。
- **执行方式（Mac）**：
  - 准备 16 kHz / 16-bit signed LE / mono 短英文 PCM；
  - 设置本地环境变量（不要写入代码/仓库）：`XUNFEI_V2_APP_ID`、`XUNFEI_V2_API_KEY`、`XUNFEI_V2_API_SECRET`、`XUNFEI_V2_TEST_PCM_PATH`；
  - 运行 `XunfeiV2LiveSmokeTests`（或 xcodebuild `-only-testing:JingYiTests/XunfeiV2LiveSmokeTests`）；
  - 断言：握手 `extra_func.trans.code == 0`、至少一条 `res_type=asr`、至少一条 `res_type=trans`；若 `lang=en`/`target_lang=cn` 返回额外错误或始终没有 `trans` 帧，立即停止并报告，**不切换方案**；
  - 成功后人工把脱敏响应保存到 `JingYiTests/Fixtures/XunfeiV2RedactedFixtures.swift`（移除 sid、密钥、完整请求串、个人音频内容），并记录 `codec` vs `audio_encode` 真实结果。

## 6. 提交与 Codemagic 验证状态

- 本轮改动将提交并推送一次到 `main`；未修改 `.github/workflows/ios-test.yml` 与 `codemagic.yaml`，未轮询 GitHub Actions；真实 key 未进入代码/测试/日志/仓库。
- **Codemagic 新构建结果：待验证**（尚未获得包含 V2 适配器的日志）。需用户手动在 Codemagic 触发 `iOS Simulator Build and Test`，确认 Xcode 16.4 + iPad Pro 11-inch (M4) 模拟器构建通过、412 个测试方法全部通过（含 gated 测试跳过）并出现 `Executed … tests` 与 `TEST SUCCEEDED`；在此之前不声称本轮构建通过。

## 7. 未验证项

| 项目 | 状态 |
|---|---|
| Codemagic 新构建（讯飞 V2 适配器，静态发现 412 测试） | **待验证**（等待用户手动触发并回传日志） |
| Xcode 16.4 编译 V2 新 Swift 代码（CryptoKit `HMAC<Insecure.SHA1>`、`URLSessionWebSocketTask`、假 socket/手动 sleeper 测试） | **待验证**（本轮仅静态校验，未编译） |
| 真实讯飞同声传译 V2.0 短英文测试（`lang=en`/`target_lang=cn`、握手、asr/trans 帧、`codec` vs `audio_encode`） | **待验证**（无真实凭证/音频/Mac；需用户环境执行） |
| 真实脱敏 fixture `XunfeiV2RedactedFixtures.swift` | **待验证/未创建**（真实测试后人工保存；本轮未伪造） |
| 真实 DeepSeek（`deepseek-flash`/`deepseek-v4-pro`、thinking disabled）接口与 Key | **待验证**（保持） |
| 真机音频采集（麦克风权限、`AVAudioConverter`、中断/路由/切后台） | **待验证**（保持） |
| 知识库设置页/测试检索/双栏舞台人工视觉验收；`NLEmbedding` 实际召回质量 | **待验证**（保持） |
| M5（设置向导/Keychain/生命周期/测试连接 UI、V2 接入 App/真实运行）/ M6（加固/真机验收） | 未开始 |
