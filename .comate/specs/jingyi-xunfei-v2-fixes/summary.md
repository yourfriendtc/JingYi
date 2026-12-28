# 静译 iPad · 讯飞 V2 适配器修正（UTC 补 T + WebSocket 协议级 ping）总结

日期：2026-12-28
范围：按用户对 `9ac9f36` 的复核意见完成两处必须修正：`XunfeiV2Auth.utcString` 日期格式补 `T`；删除业务 JSON `{"ping":true}` 文本 ping，改为 WebSocket 协议级 ping（`URLSessionWebSocketTask.sendPing`）。未修改 V1 占位文件/测试，未修改 `.github/workflows/ios-test.yml` 与 `codemagic.yaml`，未开始 M6，未接入真实 Key；真实短英文测试与 Codemagic 构建保持待验证。

## 1. 修正内容

| 文件 | 修改 |
|---|---|
| `JingYi/Engines/XunfeiV2/XunfeiV2Auth.swift` | `utcString` 的 `dateFormat` 由 `"yyyy-MM-dd HH:mm:ssZ"` 改为 `"yyyy-MM-dd'T'HH:mm:ssZ"`（UTC/`en_US_POSIX`/`gregorian`，`Z` 输出 `+0000`）；注释同步为 `yyyy-MM-dd'T'HH:mm:ss+0000` |
| `JingYiTests/XunfeiV2AuthTests.swift` | `dummyUTC` 改为 `2026-01-02T03:04:05+0000`；`expectedCanonical` 更新为含 `utc=2026-01-02T03%3A04%3A05%2B0000`；`expectedSignature` 更新为 `XzpqXhhIaSjPRJz30xAxhPBHe5A=`；`expectedSignedURL` 更新为 `&signature=XzpqXhhIaSjPRJz30xAxhPBHe5A%3D`；`testUTCFormatUsesPlusZeroZeroZeroZero` 期望带 `T`；`testSignedURLUsesDistinctUUIDAndUTCValues` 的 utc 字符串与编码断言同步带 `T` |
| `JingYi/Engines/XunfeiV2/XunfeiV2WireModels.swift` | 删除 `XunfeiV2WireRequest.pingMessage` 与 `{"ping":true}`；`XunfeiV2WireRequest` 仅保留 `endMessage = "{\"end\":true}"`，注释说明空闲心跳使用协议级 ping |
| `JingYi/Engines/XunfeiV2/XunfeiV2TranslationEngine.swift` | `XunfeiV2Socket` 新增 `func sendPing() async throws`；`URLSessionXunfeiV2Socket.sendPing()` 用 `task.sendPing { error in ... }` + `withCheckedThrowingContinuation` 包装；`pingLoop` 空闲时改调 `try await socket.sendPing()` 并更新 `lastActivityAt`，失败仍取消 socket 触发重连；正常发送音频期间不发 ping |
| `JingYiTests/Helpers/XunfeiV2TestDoubles.swift` | `FakeXunfeiV2Socket` 实现 `sendPing()`，增加 `pingCount`（`sendError` 时抛出）；ping 不再计入 `sentTexts` |
| `JingYiTests/XunfeiV2WireModelsTests.swift` | `testControlMessagesEndAndPing` 改为 `testControlMessageEndOnly`，仅断言 `endMessage`（`pingMessage` 已移除，由静态脚本断言 wire 源码不含该标识符） |
| `JingYiTests/XunfeiV2TranslationEngineTests.swift` | `testSendsBinaryPCMAt40msCadence` 断言发送音频期间 `pingCount == 0`；`testIdlePingEveryFiveSeconds` 改为断言 `pingCount`（5s→1、+4s→1、+1s→2）且 `sentTexts.isEmpty`；`testFinishSendsEndMessageAndCloses` 断言 `sentTexts == [endMessage]` 且 `pingCount == 0` |
| `.comate/specs/jingyi-xunfei-v2-adapter/verify_static.py` | 更新 `dateFormat` 断言为带 `T`；更新 dummy canonical/signature/URL/UTC 断言；新增 `func sendPing() async throws`、`task.sendPing`、`withCheckedThrowingContinuation`、`try await socket.sendPing()`、fake `pingCount`、wire/engine 不含 `pingMessage` 断言；更新测试方法名与 ping 断言 |
| `README.md`、`.comate/specs/jingyi-xunfei-v2-adapter/doc.md`、`summary.md` | 同步 `utc` 格式为 `yyyy-MM-dd'T'HH:mm:ss+0000`、dummy 向量新签名、空闲心跳为 WebSocket 协议级 ping；旧文档加修正注记指向本 spec |
| `.comate/specs/jingyi-xunfei-v2-fixes/doc.md`、`tasks.md`、`summary.md` | 本轮修正规格、任务计划与总结 |

未修改：V1 `XunfeiAuth`/`XunfeiWireModels`/`XunfeiResultAssembler` 与 V1 测试；M4/M3/M2/显示设置业务代码；`JingYi-iPad-Framework-v1.2/**`；`.github/workflows/ios-test.yml`；`codemagic.yaml`。

## 2. 修正后的 dummy 向量（独立 Python 复核一致）

- `dummyUTC = "2026-01-02T03:04:05+0000"`
- `canonical = "accessKeyId=test-access-key-id&appId=test-app-id&codec=pcm&lang=en&samplerate=16000&target_lang=cn&trans_type=normal&use_tts=false&utc=2026-01-02T03%3A04%3A05%2B0000&uuid=00000000-0000-0000-0000-000000000000"`
- `signature = "XzpqXhhIaSjPRJz30xAxhPBHe5A="`（`HMAC-SHA1(test-api-secret, canonical)` → Base64）
- 编码后 signature：`XzpqXhhIaSjPRJz30xAxhPBHe5A%3D`
- 完整 URL：`wss://office-api-ast-dx.iflyaisol.com/ast/communicate/si?accessKeyId=test-access-key-id&appId=test-app-id&codec=pcm&lang=en&samplerate=16000&target_lang=cn&trans_type=normal&use_tts=false&utc=2026-01-02T03%3A04%3A05%2B0000&uuid=00000000-0000-0000-0000-000000000000&signature=XzpqXhhIaSjPRJz30xAxhPBHe5A%3D`

独立复核命令（Python `hmac`/`hashlib`/`base64`）输出 `XzpqXhhIaSjPRJz30xAxhPBHe5A=`，与测试常量一致。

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

测试方法总数 412、Swift 文件 88 与修正前一致（本轮未新增测试方法，仅修改断言）。静态校验不等同于 Xcode 编译或 XCTest 运行。

## 4. 提交与 Codemagic 状态

- 本轮修正已提交并推送至 `main`（提交 `d59884f`，提交信息：`Fix Xunfei V2 UTC format and use protocol-level ping`）；未修改 CI 工作流文件，未轮询 GitHub Actions；真实 key 未进入代码/测试/日志/仓库。
- **Codemagic 新构建结果：待验证**。请用户手动在 Codemagic 触发 `iOS Simulator Build and Test`（Xcode 16.4、iPad Pro 11-inch (M4) 模拟器），回传含 `Executed … tests` 与 `TEST SUCCEEDED` 的日志；在此之前不声称编译/测试通过。

## 5. 未验证项（保持）

| 项目 | 状态 |
|---|---|
| Codemagic 新构建（含本轮修正） | **待验证**（等待用户手动触发并回传日志） |
| Xcode 16.4 编译 `URLSessionWebSocketTask.sendPing` 包装与 `HMAC<Insecure.SHA1>` | **待验证**（本轮仅静态校验） |
| 真实讯飞 V2.0 短英文测试（`lang=en`/`target_lang=cn`、握手、asr/trans、协议级 ping、`codec` vs `audio_encode`） | **待验证**（无真实凭证/音频/Mac；凭证可用后运行 gated `XunfeiV2LiveSmokeTests`；若额外错误或无 trans 帧立即停止报告，不切换方案） |
| 真实脱敏 fixture `JingYiTests/Fixtures/XunfeiV2RedactedFixtures.swift` | **待验证/未创建**（真实测试后人工保存；未伪造） |
| 真实 DeepSeek（`deepseek-flash`/`deepseek-v4-pro`、thinking disabled）接口与 Key | **待验证**（保持） |
| 真机音频采集（麦克风权限、`AVAudioConverter`、中断/路由/切后台） | **待验证**（保持） |
| 知识库设置页/测试检索/双栏舞台人工视觉验收；`NLEmbedding` 实际召回质量 | **待验证**（保持） |
| M5（设置向导/Keychain/生命周期/测试连接 UI、V2 接入 App/真实运行）/ M6（加固/真机验收） | 未开始（用户明确不要开始 M6） |
