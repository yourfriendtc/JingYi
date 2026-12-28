# 静译 iPad · 讯飞 V2 适配器修正（UTC 时间格式补 T + 协议级 WebSocket ping）

日期：2026-12-28
范围：用户复核 `9ac9f36` 后要求修正两处：`XunfeiV2Auth.utcString` 的日期格式缺 `T`；删除业务 JSON `{"ping":true}` 文本 ping，改为 WebSocket 协议级 ping（`URLSessionWebSocketTask.sendPing`）。不改变 V2 其他协议假设/字段；不开始 M6；不接真实 Key；真实短英文测试与 Codemagic 继续待验证。
基线：`9ac9f36`（V2 适配器首次实现），静态发现 412 个测试方法、88 个 Swift 文件；8 个静态校验脚本通过。

---

## 1. 修正一：`utc` 格式改为 `yyyy-MM-dd'T'HH:mm:ssZ`

### 1.1 需求与处理逻辑

- 官方示例：`2024-04-11T08:00:00+0000`；当前 `DateFormatter.dateFormat = "yyyy-MM-dd HH:mm:ssZ"` 缺 `T`，导致 `utc` 参数与签名全部错误。
- 改为 `dateFormat = "yyyy-MM-dd'T'HH:mm:ssZ"`（UTC、`en_US_POSIX`、`gregorian`）；`Z` 在 UTC 下输出 `+0000`。
- 用户提供的正确 dummy 向量（已用 Python HMAC-SHA1 独立复核一致）：
  - `dummyUTC = "2026-01-02T03:04:05+0000"`
  - `canonical = "accessKeyId=test-access-key-id&appId=test-app-id&codec=pcm&lang=en&samplerate=16000&target_lang=cn&trans_type=normal&use_tts=false&utc=2026-01-02T03%3A04%3A05%2B0000&uuid=00000000-0000-0000-0000-000000000000"`
  - `signature = "XzpqXhhIaSjPRJz30xAxhPBHe5A="`
  - 编码后 signature：`XzpqXhhIaSjPRJz30xAxhPBHe5A%3D`
  - 完整 URL：`wss://office-api-ast-dx.iflyaisol.com/ast/communicate/si?accessKeyId=test-access-key-id&appId=test-app-id&codec=pcm&lang=en&samplerate=16000&target_lang=cn&trans_type=normal&use_tts=false&utc=2026-01-02T03%3A04%3A05%2B0000&uuid=00000000-0000-0000-0000-000000000000&signature=XzpqXhhIaSjPRJz30xAxhPBHe5A%3D`

### 1.2 受影响文件

| 文件 | 修改 |
|---|---|
| `JingYi/Engines/XunfeiV2/XunfeiV2Auth.swift` | `utcString` 的 `dateFormat` 改为 `"yyyy-MM-dd'T'HH:mm:ssZ"`；注释改为 `yyyy-MM-dd'T'HH:mm:ss+0000` |
| `JingYiTests/XunfeiV2AuthTests.swift` | `dummyUTC`、`expectedCanonical`、`expectedSignature`、`expectedSignedURL`、`testUTCFormatUsesPlusZeroZeroZeroZero` 期望、`testSignedURLUsesDistinctUUIDAndUTCValues` 的 utc 字符串与编码断言全部同步为带 `T` 的新值 |
| `.comate/specs/jingyi-xunfei-v2-adapter/verify_static.py` | `dateFormat` 断言改为带 `T`；dummy canonical/signature/URL/UTC 断言同步更新 |
| `README.md`、`.comate/specs/jingyi-xunfei-v2-fixes/summary.md` | 文档中 `utc` 格式说明更新为 `yyyy-MM-dd'T'HH:mm:ss+0000` |
| `.comate/specs/jingyi-xunfei-v2-adapter/doc.md` / `summary.md` | 如仍写旧格式，补注修正指向本 spec 或同步更新关键说明（不改历史验证事实） |

### 1.3 测试断言更新要点

- `testDummyVectorCanonicalQueryOrderAndEncoding`：canonical 含 `utc=2026-01-02T03%3A04%3A05%2B0000`。
- `testDummyVectorSignatureAndSignedURL`：签名 `XzpqXhhIaSjPRJz30xAxhPBHe5A=`；URL 含 `&signature=XzpqXhhIaSjPRJz30xAxhPBHe5A%3D`；无原始 `+0000`；无未编码 `/`/`=` 签名。
- `testUTCFormatUsesPlusZeroZeroZeroZero`：`utcString(fixedDate()) == "2026-01-02T03:04:05+0000"`。
- `testSignedURLUsesDistinctUUIDAndUTCValues`：`utc=2026-01-02T03%3A04%3A05%2B0000` / `utc=2026-01-02T03%3A04%3A06%2B0000`。

---

## 2. 修正二：删除 `{"ping":true}` 文本，改用 WebSocket 协议级 ping

### 2.1 需求与处理逻辑

- 官方文档要求 WebSocket 协议级 ping（`URLSessionWebSocketTask.sendPing`），不是业务 JSON 文本。
- 删除 `XunfeiV2WireRequest.pingMessage` 常量及 `pingLoop` 中 `sendText(...pingMessage)` 逻辑；`XunfeiV2WireRequest` 仅保留 `endMessage = "{\"end\":true}"`。
- `XunfeiV2Socket` 协议增加 `func sendPing() async throws`：
  - 真实实现 `URLSessionXunfeiV2Socket.sendPing()` 使用 `URLSessionWebSocketTask.sendPing(pongReceiveHandler:)`，用 `withCheckedThrowingContinuation` 包装为 async throws；回调有 error 时抛出，无 error 时成功返回。
  - 假实现 `FakeXunfeiV2Socket.sendPing()` 记录 `pingCount`（可选 `sendError` 抛出）；不再把 ping 计入 `sentTexts`。
- 引擎空闲 ping：每 `pingInterval`（5s）检查 `now - lastActivityAt >= pingInterval` 且处于 `.listening`，调用 `try await socket.sendPing()` 并更新 `lastActivityAt`；发送音频/发送 ping 都会更新活动时间，因此正常持续发送音频时不会发 ping；ping 失败按传输错误处理（取消 socket 触发重连）。
- 保持 5s 空闲节奏与测试可注入 `pingSleep`/`now` 不变。

### 2.2 受影响文件

| 文件 | 修改 |
|---|---|
| `JingYi/Engines/XunfeiV2/XunfeiV2WireModels.swift` | 删除 `pingMessage`；注释移除 `{"ping":true}` 说明 |
| `JingYi/Engines/XunfeiV2/XunfeiV2TranslationEngine.swift` | `XunfeiV2Socket` 增加 `func sendPing() async throws`；`URLSessionXunfeiV2Socket` 实现 `sendPing()`（`task.sendPing { ... }` + continuation）；`pingLoop` 改调 `socket.sendPing()`；`pingLoop` 失败处理不变（取消 socket） |
| `JingYiTests/Helpers/XunfeiV2TestDoubles.swift` | `FakeXunfeiV2Socket` 实现 `sendPing()`，增加 `pingCount` 记录；不再记录 ping 文本 |
| `JingYiTests/XunfeiV2WireModelsTests.swift` | `testControlMessagesEndAndPing` 改为 `testControlMessageEndOnly`（只断言 `endMessage`，并断言 `pingMessage` 已移除/不存在于 wire 模型） |
| `JingYiTests/XunfeiV2TranslationEngineTests.swift` | `testIdlePingEveryFiveSeconds` 断言 `socket.pingCount`（不再断言 `sentTexts` 含 ping 文本）；`testSendsBinaryPCMAt40msCadence` 断言发送音频期间 `pingCount == 0`；其他 sentTexts 断言只保留 `endMessage` |
| `.comate/specs/jingyi-xunfei-v2-adapter/verify_static.py` | 删除 `pingMessage` 断言；增加 `func sendPing() async throws`、`task.sendPing`、`try await socket.sendPing()`、fake `pingCount`、wire 文件无 `pingMessage` 的断言；更新测试方法名 |
| `README.md`、`.comate/specs/jingyi-xunfei-v2-fixes/summary.md` | 说明空闲 5s 使用 WebSocket 协议级 ping（非业务 JSON）；更新测试计数（若新增测试） |

### 2.3 测试更新要点

- `testIdlePingEveryFiveSeconds`：时钟推进 5s → `socket.pingCount == 1`；再推进 4s → 仍为 1；再推进 1s → 2；`sentTexts` 不含任何 ping 文本。
- `testSendsBinaryPCMAt40msCadence`：3 个音频块发送完成后 `socket.pingCount == 0`。
- `testFinishSendsEndMessageAndCloses`：`sentTexts` 仍包含 `{"end":true}`；`pingCount == 0`（未空闲）。
- `testControlMessageEndOnly`：`XunfeiV2WireRequest.endMessage == "{\"end\":true}"`；wire 模型不再包含 `pingMessage`。
- `FakeXunfeiV2Socket.sendPing()` 计数与真实 `URLSessionXunfeiV2Socket.sendPing` 的协议级能力均由静态校验覆盖。

---

## 3. 验证与交付

1. 修改后运行全部 8 个静态校验脚本（V2 脚本预期检查项数更新，其他 7 个保持通过）；记录通过数、测试方法总数与 Swift 文件数。
2. 提交并推送一次到 `main`；不修改 `.github/workflows/ios-test.yml` 与 `codemagic.yaml`，不轮询 GitHub Actions。
3. 告知用户手动在 Codemagic 触发 `iOS Simulator Build and Test` 新构建并回传日志（含 `Executed … tests` 与 `TEST SUCCEEDED`）；获得前标注「Codemagic 新构建结果待验证」。
4. 真实凭证可用后再运行 gated `XunfeiV2LiveSmokeTests` 验证 `lang=en`/`target_lang=cn` 与真实脱敏 fixture；若额外错误或无 `trans` 帧立即报告，不切换方案；不开始 M6；真实 key 不进入代码/测试/日志/仓库。

## 4. 预期结果

- `utc` 输出 `2026-01-02T03:04:05+0000`；dummy 向量签名 `XzpqXhhIaSjPRJz30xAxhPBHe5A=`、URL 签名 `...He5A%3D` 与用户提供值一致。
- 空闲 5s 使用 `URLSessionWebSocketTask.sendPing` 协议级 ping；正常发送音频期间不发 ping；业务 JSON 只有 `{"end":true}`。
- 8 个静态脚本全部 0 失败；提交推送完成；Codemagic 与真实短英文测试保持待验证。
