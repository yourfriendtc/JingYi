# 静译 iPad · 讯飞 V2 Live Smoke Workflow 总结

日期：2026-12-28
范围：按用户指令新增 Codemagic workflow `xunfei-v2-live-smoke`（`Xunfei V2 Live Smoke`），保留现有 `ios-simulator-test` 不变；增强 `XunfeiV2LiveSmokeTests` 脱敏诊断；未要求用户发送密钥，未写入/打印任何真实密钥或完整签名 URL。

## 修改

- `codemagic.yaml`：追加 `xunfei-v2-live-smoke` workflow：
  - `name: Xunfei V2 Live Smoke`、`instance_type: mac_mini_m2`、`max_build_duration: 30`、`environment.groups: [xunfei_live]`、`xcode: 16.4`；
  - 校验 `XUNFEI_V2_APP_ID`/`XUNFEI_V2_API_KEY`/`XUNFEI_V2_API_SECRET` 存在（只输出变量名）；
  - macOS `say` 生成英文短语音，`afconvert -f WAVE -d LEI16@16000 -c 1` 转 16 kHz/16-bit/mono WAV，Python `wave` 提取 raw PCM 到 `live-fixture/sample.pcm`，校验时长并删除 AIFF/WAV；
  - 选择可用 iPad 模拟器，设置 `XUNFEI_V2_TEST_PCM_PATH` 与 `TEST_RUNNER_` 前缀副本，仅运行 `xcodebuild -only-testing:JingYiTests/XunfeiV2LiveSmokeTests test`，日志写入 `ci-logs/xunfei-v2-live-smoke.log`；skip 视为失败；退出清理 `live-fixture`；
  - artifacts：`ci-logs/xunfei-v2-live-smoke.log`、`XunfeiV2LiveSmokeResults.xcresult`。
- `JingYiTests/XunfeiV2LiveSmokeTests.swift`：环境变量兼容 `TEST_RUNNER_` 前缀；输出 `XUNFEI_V2_LIVE_SMOKE` 脱敏诊断（握手状态、ASR/trans 帧计数、失败 code/message、recorder `.failed` sanitized 消息）；保留原断言与「不切换方案」说明；无密钥/完整 URL 日志。
- `README.md`：更新 live smoke 说明（Codemagic workflow `Xunfei V2 Live Smoke` 与变量组 `xunfei_live`、TTS 不保存、artifact、脱敏诊断）。
- `.comate/specs/jingyi-xunfei-v2-live-smoke/`：本 doc/tasks/summary。

## 验证

- `python` + PyYAML 解析 `codemagic.yaml` 成功：`ios-simulator-test` 与 `xunfei-v2-live-smoke` 两个 workflow；新 workflow 的 groups/xcode/instance_type/scripts/artifacts 符合要求。
- 静态校验：V2 23 项通过、M5 40 项通过、M0 50 项通过；全仓 461 测试方法、108 Swift 文件（未新增 Swift 测试方法）。
- 真实 live smoke **未执行**：需用户在 Codemagic 创建变量组 `xunfei_live` 后手动 Start new build → 选择 `Xunfei V2 Live Smoke`；结果待用户回传日志。若返回 35020/35032/35002 或没有 trans 帧，停止并报告，不切换方案。

## 首次 Codemagic 构建失败与修复（2026-12-28，用户回传日志）

- 日志显示 `JingYiTests`/App target 编译失败：`JingYi/App/AppModel.swift:509:56: error: cannot convert value of type 'any Error' to expected argument type 'LLMConfigurationError'`（`catch` 未绑定具体错误类型就传给 `LLMClientError.mapConfigurationError`）；测试未运行（`Testing failed: Testing cancelled because the build failed` / `** TEST FAILED **`）。因此 live smoke 的握手/ASR/trans 结果尚未产生。
- 修复：`saveLLMConfiguration()` 改为 `catch let error as LLMConfigurationError` 后调用 `mapConfigurationError`，其他错误映射为 `LLMClientError.configuration("AI 服务地址格式无效")`。
- 同时清理日志中的新代码 Swift 6 警告：`ConnectionTesting.swift` 移除 `@MainActor` 类上的静态默认值引用（默认参数改为字面量/内联 sleep 闭包）；`RuntimeExitGestureView.Coordinator.handle` 标注 `@MainActor`；`XunfeiV2TranslationEngine` 默认 `now` 改为 `{ Date() }`。既有 `NSLock` async 警告暂未重构（非本轮编译失败原因）。
- 静态校验重新运行 9 个脚本全部通过（461 测试方法、108 Swift 文件）；需用户重新在 Codemagic 触发 `Xunfei V2 Live Smoke` 并回传日志。

## 第二次 Codemagic 构建（2026-12-28，用户回传日志）

- 编译已通过（上一轮 `AppModel.swift:509` 错误已修复），`XunfeiV2LiveSmokeTests` 实际运行，但测试失败（`Test case 'XunfeiV2LiveSmokeTests.testLiveShortEnglishAudioReceivesASRAndTransFrames()' failed on 'Clone 1 ...' (17.985 seconds)`，`** TEST FAILED **`，退出码 65）。
- 日志同时显示 `Clone 2 of iPad Pro 11-inch (M4)` 启动 `com.jingyi.ipad` 被 `SBMainWorkspace` 拒绝（`FBProcessExit Code=64` / `RequestDenied`），疑似 Xcode 默认并行测试 clone 启动问题；且粘贴日志未包含 XCTest 失败断言/测试 stdout，因此尚不能判断是握手错误码（35020/35032/35002）还是无 trans 帧。
- 修复/增强：
  - `codemagic.yaml` live smoke 的 `xcodebuild` 增加 `-parallel-testing-enabled NO`，避免并行 clone 启动失败；
  - `codemagic.yaml` 在测试后从 xcresult 提取仅含测试名/结果/脱敏 `failureText` 的摘要到 `ci-logs/xunfei-v2-live-smoke-summary.log`，并导出 XCTest 附件中的 `XUNFEI_V2_LIVE_SMOKE` 脱敏诊断到 `ci-logs/xunfei-v2-live-smoke-diagnostics.log`（均作为 artifact，不 dump 原始 xcresult/环境变量）；
  - `XunfeiV2LiveSmokeTests.logDiagnostic` 同时 `print` 并添加 `XCTAttachment`（`keepAlways`），确保成功/失败的握手状态与 ASR/trans 帧计数可从 xcresult 取得。
- 待用户重新触发 Codemagic `Xunfei V2 Live Smoke` 并回传新日志；若出现 35020/35032/35002 或没有 trans 帧，停止并报告，不切换方案。

## 第三次 Codemagic 构建与官方协议修正（2026-12-28，用户回传日志）

- 第三次日志显示编译通过、live smoke 实际运行，但握手阶段失败：
  - `XUNFEI_V2_LIVE_SMOKE handshake=connecting pcmBytes=169416`；
  - OS 日志出现 `NSURLErrorDomain Code=-1001 "The request timed out."`（约 15 秒后）；
  - `XUNFEI_V2_LIVE_SMOKE handshake=failure message=字幕连接中断 asrFrames=0 transFrames=0`，测试失败（16.669 秒）。
- 对照讯飞官方 V2 文档发现此前解码路径错误：
  - 首帧为 `{"msg_type":"action","data":{"action":"started",...,"extra_func":{"trans":{"code":0,"type":"stream"},"tts":{"code":0}}}}`，`action`/`extra_func` 位于 `data` 而非根级；异常首帧为 `{"msg_type":"action","data":{"action":"end","code":"37005",...}}`；
  - ASR 文本位于 `data.cn.st.rt[].ws[].cw[].w`，句类型位于 `data.cn.st.type`（`"0"` 最终 / `"1"` 中间），结束标记为 `data.ls`；
  - 翻译为 `res_type=trans`，`data.segId/type/end/src/dst`。
  - 因此旧解码器忽略了服务端首帧，等待握手直至 URLSession 超时（-1001），并非服务端拒绝或网络不可达。
- 修复：
  - `XunfeiV2WireModels` 按官方协议解析 `data.action/started`、`data.extra_func.trans.code` 与嵌套 ASR；新增 `.actionEnded(code:)`；保留旧合成 fixture 的兼容回退；
  - `XunfeiV2TranslationEngine` 对 `.actionEnded(code:)` 直接映射为 `.serverError(code:)`（握手和监听阶段均不重连、不降级）；
  - 合成 fixtures 与单元测试新增官方握手/异常首帧/官方 ASR/trans 用例（465 个测试方法）。
- 诊断与日志安全：
  - 引擎新增 `lastTransportDiagnostic`，只输出 `URLError(<code>)`/`TransportError(<code>)`，不含 URL/query/密钥；live smoke 握手失败日志附带该诊断；
  - `codemagic.yaml` 设置 `OS_ACTIVITY_MODE=disable` 与 `TEST_RUNNER_OS_ACTIVITY_MODE=disable`，并在模拟器内 `simctl spawn launchctl setenv OS_ACTIVITY_MODE disable`，抑制 URLSession OS 日志打印完整签名 URL（第三次日志中 `signature`/`uuid` 泄漏到 OS log）；
  - 新增无凭证的 endpoint reachability probe（DNS/TCP/TLS/HTTP GET 状态）并作为 artifact `ci-logs/xunfei-v2-live-smoke-endpoint-probe.log`，用于区分 Codemagic 网络不可达与协议/鉴权错误。
- 静态验证：9 个 `verify_static.py` 全部通过（V2 23 项），PyYAML 解析 `codemagic.yaml` 通过（两个 workflow、live smoke 4 个 scripts / 5 个 artifacts）；真实 live smoke 仍未执行，待用户重新触发 `Xunfei V2 Live Smoke` 并回传日志。若返回 `serverError code=35020` 等错误码，停止并报告，不切换方案。

## 第四次 live smoke 与模拟器内握手诊断（2026-12-28）

- 第四次日志确认新解码代码已进入测试（失败位置 `XunfeiV2LiveSmokeTests.swift:68`，`transport=URLError(-1001)`），握手仍约 15 秒超时、`asrFrames=0 transFrames=0`；OS 日志不再出现完整签名 URL。
- 用户回传 Step 4 probe：`DNS_OK 2`、`TCP_OK 162.128.228.147 0.26s`、`TLS_OK TLSv1.3`、`HTTP_STATUS 37000`，说明 Codemagic 主机到讯飞端点网络可达，普通 HTTP 37000 为正常响应；问题需在模拟器/WebSocket 握手阶段定位。
- 本轮诊断增强（不切换协议/方案，不修改 `lang=en`/`target_lang=cn`/`codec=pcm`/`use_tts=false`）：
  - `URLSessionXunfeiV2Socket` 配强引用 `XunfeiV2WebSocketDelegate`，记录 `didOpenWithProtocol` 是否触发、`didCloseWith` close code、`didCompleteWithError` 错误码、`task.response` HTTP 状态码，聚合成脱敏 `connectionDiagnostic`（`open/httpStatus/closeCode/complete/错误码`），绝不输出 URL/query/密钥/close reason；
  - `XunfeiV2TranslationEngine` 暴露 `lastSocketDiagnostic`、`receivedHandshakeMessageCount`、`ignoredHandshakeMessageCount`，握手失败/成功日志附带；`receiveHandshake` 记录文本/二进制帧与忽略帧计数；
  - `XunfeiV2LiveSmokeTests` 在连接前执行模拟器内同 host/path 无凭证 HTTPS GET 预检（`preflight=ok httpStatus=37000` 或 `failure URLError(code)`）；
  - 进入签名前对 AppID/APIKey/APISecret 做首尾空白 trim，live 日志只打印原始/trim 后长度（`credentials rawAppIdLen=... appIdLen=...` 等），不输出内容；
  - 新增单元测试 `testCredentialsAreTrimmedBeforeSigning`、`testSocketDiagnosticIsCapturedOnHandshakeFailure`；测试方法共 467 个。
- 静态验证：9 个静态脚本全部通过（V2 24 项、M0 50 项等）；待用户运行新构建并回传 `preflight=`、`socket=open=...,httpStatus=...,closeCode=...,complete=...`、`handshakeMessages=` 等诊断输出。

## 第五次 live smoke 与原始 TLS Upgrade 探测（2026-12-28）

- 第五次日志确认编译通过、凭证 trim 无变化（`rawAppIdLen=8 appIdLen=8 rawApiKeyLen=32 apiKeyLen=32 rawApiSecretLen=32 apiSecretLen=32`）；`preflight=ok httpStatus=0`；握手失败诊断 `transport=URLError(-1001)`、`socket=open=false,httpStatus=nil,closeCode=nil,complete=true,URLError(-1001)`、`handshakeMessages=0 ignoredHandshake=0`。
- 结论：模拟器内普通 HTTPS 到同一 host 可达（preflight ok），但 `URLSessionWebSocketTask` Upgrade 阶段未触发 `didOpen`、无 HTTP 状态、15 秒超时；不是语言/凭证 trim 问题。
- 本地无凭证探测证实讯飞服务端把鉴权/参数错误编码为非标准 HTTP 状态行（例如 `HTTP/1.1 37000`、`HTTP/1.1 35010`，附 `error:` 响应头），`URLSession` 会将 `37000` 解析为 `httpStatus=0`（WebSocket 任务则挂起至 -1001），因此 `URLSession` 无法给出真实错误码。
- 本轮新增：
  - `XunfeiV2LiveSmokeTests` 导入 Apple `Network` 框架，在模拟器内用原始 TLS `NWConnection` 发送同 host/path、同参数签名的 WebSocket Upgrade 请求，只解析并输出首行状态码与本地映射标签：`rawUpgrade=status=<code> label=<label>`（覆盖 101/350xx/37000/100002 等），绝不打印 URL/query/header 原文/密钥；
  - 9 个静态脚本的 import 白名单加入 `Network`；V2 脚本增加 rawUpgrade 静态断言；测试方法仍为 467 个，9 个脚本全部通过。
- 待用户运行新构建并回传 `rawUpgrade=` 行；若返回 35001/100002/35020/35032/35002 等，按对应错误处理，不切换方案。

## 第六次 live smoke：定位到 35010 accessKeyIdNotFound（2026-12-28）

- 原始 TLS Upgrade 探测成功拿到服务端真实状态：`rawUpgrade=status=35010 label=accessKeyIdNotFound`；同时 `preflight=ok httpStatus=0`、`socket=open=false,httpStatus=nil,closeCode=nil,complete=true,URLError(-1001)`、`handshakeMessages=0`。
- 结论：网络与模拟器均可达；卡在讯飞鉴权阶段，服务端判定请求中的 `accessKeyId`（来自 `XUNFEI_V2_API_KEY`）不存在。凭证长度 `appId=8 / apiKey=32 / apiSecret=32` 与常见格式一致，trim 后长度未变，因此不是空白字符导致，而是 Codemagic `xunfei_live` 中的 APIKey 值与讯飞控制台不匹配（常见为 APIKey 与 APISecret 填反、使用旧/已重置/其他应用的 key 或变量值有误）。
- 代码侧无需改动；需用户在不发送密钥到聊天/仓库的前提下，在 Codemagic 的 `xunfei_live` 变量组中核对并重填 `XUNFEI_V2_APP_ID` / `XUNFEI_V2_API_KEY`（APIKey，对应 accessKeyId）/ `XUNFEI_V2_API_SECRET`（APISecret），确认三者属于同一应用且已开通同声传译 V2.0 免费包，然后重新触发 `Xunfei V2 Live Smoke`；若 rawUpgrade=101 则握手协议可继续验证，若出现 35032/35002/35020 等则按对应错误处理，不切换方案。

## 第七次 live smoke：真实成功（2026-12-28 10:58:27 UTC）

- 用户回传 Codemagic `Xunfei V2 Live Smoke` 成功日志：
  - `rawUpgrade=status=101`
  - `handshake=success state=listening`
  - `result handshakeListening=true asrFrames=12 transFrames=1`
  - `TEST SUCCEEDED`（1 test，0 failures）
- 验证范围：workflow 生成的短英文 16 kHz/16-bit/mono PCM → 讯飞 V2 真实握手 → 至少 1 条 ASR 与 1 条 trans 帧已通过。当前为 1 条短英文、1 条 trans 样本；真实脱敏 fixture 尚未保存，后续可保存到 `JingYiTests/Fixtures/XunfeiV2RedactedFixtures.swift`。
- 代码侧握手/解码/诊断修复（`ff40db8`、`3307fd9`、`a6dc0a8`）与凭证修正后真实链路已验证；继续不切换 V1/DeepSeek 翻译方案。本次推送一并包含未推送的 `f05345a`。

## 新增 `ios-unsigned-ipa` workflow（2026-12-28）

- `codemagic.yaml` 追加独立 workflow `ios-unsigned-ipa`（显示名 `iOS Unsigned IPA`）：
  - Xcode 16.4、`Release`、`sdk iphoneos`、`destination='generic/platform=iOS'`；
  - `xcodebuild build` 设置 `CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=""`，固定 `-derivedDataPath DerivedData-unsigned`；
  - 将 `DerivedData-unsigned/Build/Products/Release-iphoneos/JingYi.app` 放入 `Payload/JingYi.app`，压缩为 `JingYi-unsigned.ipa`，日志打印实际路径与字节大小；
  - artifact 上传 `JingYi-unsigned.ipa` 与 `ci-logs/ios-unsigned-ipa-build.log`；不配置签名证书、不做 TestFlight/App Store 上传、不引入任何新密钥。
- README 已记录该 workflow 与 Windows Sideloadly + 免费 Apple ID 自签（7 天）用法；PyYAML 校验 `codemagic.yaml` 三个 workflow 结构。
