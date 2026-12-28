# 静译 iPad · 讯飞同声传译 V2.0 真实适配器（独立 V2 模块）任务计划

- [✓] Task 1: 实现独立 V2 鉴权 `XunfeiV2Auth` 与 dummy 向量测试
    - 1.1: 新建 `JingYi/Engines/XunfeiV2/XunfeiV2Auth.swift`：`XunfeiV2AuthError`、`XunfeiV2AuthParams`（`appId`/`accessKeyId`/`uuid`/`utc`/`lang`/`target_lang`/`codec`/`samplerate`/`trans_type`/`use_tts` + 可选 `transStrategy`）、`defaultParams`（默认 `lang=en`、`target_lang=cn`、`codec=pcm`、`samplerate=16000`、`trans_type=normal`、`use_tts=false`、不传 `trans_strategy`）
    - 1.2: 实现 `utcString`（`yyyy-MM-dd HH:mm:ss+0000`，en_US_POSIX/UTC）、`queryItems`（过滤空值 + key UTF-8 ASCII 升序）、`percentEncode`（严格 RFC3986 unreserved）、`canonicalQuery`、`signature`（`HMAC<Insecure.SHA1>` + Base64）、`signedURL`（endpoint 校验 wss + `percentEncodedQuery = canonical + &signature=...`）、`redactedURLDescription`（不含 query/密钥）
    - 1.3: 新建 `JingYiTests/XunfeiV2AuthTests.swift`：独立计算的 dummy canonical query 与 HMAC-SHA1 Base64 期望（Python 独立计算，不用 Swift 生成期望）、默认参数断言（无 `trans_strategy`/`audio_encode`）、空值过滤、`utc` 精确 `+0000` 格式、参数化新 uuid/新时间、非法 endpoint/scheme、脱敏描述不含 apiKey/apiSecret/完整 query

- [✓] Task 2: 实现 V2 协议模型 `XunfeiV2WireModels`、合成 fixture 与测试
    - 2.1: 新建 `JingYi/Engines/XunfeiV2/XunfeiV2WireModels.swift`：`XunfeiV2EngineConfiguration`（endpoint/appId/apiKey/apiSecret/lang/targetLang/codec/sampleRate/transType/useTTS/transStrategy/audioInterval 40ms/pingInterval 5s/maxQueuedAudioChunks 38/`redactedDescription`）、`XunfeiV2WireRequest`（`endMessage = {"end":true}`、`pingMessage = {"ping":true}` 假设常量）、`XunfeiV2WireError`、`XunfeiV2ASRFragment`/`XunfeiV2TransFragment`/`XunfeiV2DecodedMessage`
    - 2.2: 实现 `XunfeiV2WireModels.decode(text:)`/`decode(data:)`：握手 `msg_type=action`/`action=started`（兼容 `msg_type=started`）→ `extra_func.trans.code`；`res_type=tts` 在解析 data 前直接返回 `.ttsIgnored` 且结构不含/不读 `data.audio`；`res_type=asr` 解析 `seg_id`/`type`/`end`/`text`（兼容 `src`）；`res_type=trans` 解析 `segId`/`type`/`end`/`src`/`dst`；`end==true && dst` 空 → `.completionMarkerIgnored`；`seg_id`/`segId` 归一化同一 `seg-<id>`；`type "0"/0` final、`"1"/1` intermediate；缺失 seg/空帧/未知类型安全忽略；非法 JSON 抛 `.invalidMessage`
    - 2.3: 新建 `JingYiTests/Fixtures/XunfeiV2SyntheticFixtures.swift`（明确标注 SYNTHETIC，非真实响应）：握手成功/非 0、ASR 中间/最终、trans 中间/最终、`end=true && dst=""` 完成标记、tts（含非法 `data.audio`）、缺 seg、非法 JSON
    - 2.4: 新建 `JingYiTests/XunfeiV2WireModelsTests.swift`：`testActionStartedWithTransCodeZero`、`testActionStartedNonZeroOrMissingTransCode`、`testASRFinalAndIntermediateStringAndNumericTypes`、`testTransFinalIntermediateAndSegIDMatchesASRKey`、`testCompletionMarkerEndTrueWithEmptyDstIsIgnored`、`testTTSFrameIsIgnoredWithoutReadingAudio`、`testInvalidJSONAndMissingSegIDIgnoredOrThrow`、`testControlMessagesEndAndPing`、`testFlexibleTypeEndParsing`

- [✓] Task 3: 实现 `XunfeiV2TranslationEngine`、假 socket 测试替身与引擎单测
    - 3.1: 新建 `JingYi/Engines/XunfeiV2/XunfeiV2TranslationEngine.swift`：`XunfeiV2SocketMessage`/`XunfeiV2Socket` 协议、`URLSessionXunfeiV2Socket`（`URLSessionWebSocketTask` 真实实现，`URLSession` 仅此文件 + `LLMClient.swift`）、`XunfeiV2EngineError`（中文 `userMessage` 不含密钥/完整 query/原始 message）
    - 3.2: 实现 `XunfeiV2TranslationEngine`：`connect`（新 uuid/utc 签名、socket connect、等待并校验握手 `extra_func.trans.code==0`、`.connecting`→`.listening`，失败 `.failed` 不降级）、`push`（有界队列 38 块丢最旧）、发送循环（40ms/帧、1280B 二进制 PCM）、空闲 5s ping、`finish`（发送 `{"end":true}`、等待/超时、assembler 收尾、关闭、`.idle`、幂等）、`disconnect`（幂等）、接收循环（asr/trans→`XunfeiResultAssembler`→`.caption`；tts/完成标记忽略；非法帧处理）、传输错误 `.reconnecting(attempt:)` + 新 uuid/utc 重签 + 退避重连、assembler 重连重置
    - 3.3: 新建 `JingYiTests/Helpers/XunfeiV2TestDoubles.swift`：`FakeXunfeiV2Socket`（记录连接 URL、文本/二进制发送、可控入站消息/错误/关闭）、可控时钟/睡眠记录器、`waitUntilCondition` 复用
    - 3.4: 新建 `JingYiTests/XunfeiV2TranslationEngineTests.swift`：握手成功/非 0 失败不降级、40ms 二进制节奏与 1280B/顺序、空闲 5s ping、finish 发送 `{"end":true}`/幂等/`.idle`、asr+trans 同句字幕（中间→最终不重复）、tts 无字幕、完成标记不产生空 final、传输错误重连使用新 uuid/新签名 URL、错误/诊断不含密钥/完整 query

- [✓] Task 4: 真实短英文音频冒烟测试入口与脱敏 fixture 流程
    - 4.1: 新建 `JingYiTests/XunfeiV2LiveSmokeTests.swift`：读取 `XUNFEI_V2_APP_ID`/`XUNFEI_V2_API_KEY`/`XUNFEI_V2_API_SECRET`/`XUNFEI_V2_TEST_PCM_PATH`（或 WAV 路径），缺失 `XCTSkip`；按 40ms/1280B 推送短英文 PCM；断言握手 trans code 0 + 至少一条 asr + 至少一条 trans；失败只输出脱敏信息；不打印密钥/完整 query
    - 4.2: 记录真实测试执行说明与脱敏 fixture 保存规则（`XunfeiV2RedactedFixtures.swift` 待真实测试后加入；移除 sid/密钥/完整请求串/个人音频）；本轮不伪造真实 fixture，真实测试与 fixture 状态在 summary/README 标「待用户 Mac/凭证环境执行」

- [✓] Task 5: 静态校验（新增 V2 脚本并适配既有 7 个脚本）全部跑通
    - 5.1: 新建 `.comate/specs/jingyi-xunfei-v2-adapter/verify_static.py`：必需文件、结构扫描、import 白名单、V2 endpoint/参数/排序/编码/HMAC-SHA1(Insecure.SHA1)/Base64/utc/uuid/脱敏断言、wire（end/ping/action/started/extra_func.trans.code/asr/trans/tts 不读 audio/seg_id/segId/type/end+dst 空）断言、engine（40ms/5s ping/finish end/socket/URLSessionWebSocketTask/重连/错误脱敏）断言、审计（URLSession/WebSocket 仅 V2 engine 与 LLMClient；V1 文件未改；无声；无真实密钥）、测试方法存在与总数下限、SYNTHETIC 标注
    - 5.2: 更新 M0/M1/rework/M2/M3/display/M4 既有静态脚本：`URLSession`/`URLSessionWebSocketTask` 白名单仅允许 `JingYi/Engines/XunfeiV2/XunfeiV2TranslationEngine.swift` 与 `JingYi/AI/LLMClient.swift`；继续禁止旧 `XunfeiTranslationEngine`/播放/TTS/真实密钥；保持 M2 V1 占位注释检查与 V1 测试断言
    - 5.3: 运行全部 8 个静态校验脚本，确认 0 失败并记录通过数、Swift 测试方法总数与文件数

- [✓] Task 6: 更新 README 与编写 summary.md
    - 6.1: 更新 `README.md`：V2 模块独立实现与文件树、真实接口参数（endpoint/参数/签名/utc/40ms/5s ping/end/seg/type/tts 忽略）、真实短英文测试与脱敏 fixture 待验证、`codec` vs `audio_encode` 冲突待实测、静态脚本列表、验证矩阵、待验证清单、里程碑/状态
    - 6.2: 编写 `.comate/specs/jingyi-xunfei-v2-adapter/summary.md`：如实记录修改文件、dummy 向量、静态校验结果、真实测试/脱敏 fixture 未执行原因与操作步骤、未验证项、Codemagic 状态

- [ ] Task 7: 提交推送并等待 Codemagic 新构建
    - 7.1: 提交本轮 V2 改动并推送一次到 `main`；不修改 `.github/workflows/ios-test.yml` 与 `codemagic.yaml`，不轮询 GitHub Actions；真实 key 不进入代码/测试/日志/仓库
    - 7.2: 告知用户手动在 Codemagic 触发 `iOS Simulator Build and Test` 新构建并回传日志（含 `Executed … tests` 与 `TEST SUCCEEDED`）；获得前标注「Codemagic 新构建结果待验证」，若失败按日志修复、重跑静态校验并再推送一次；真实短英文音频测试与脱敏 fixture 等待用户在 Mac/凭证环境执行或提供本地凭证/音频
