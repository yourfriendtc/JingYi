# 静译 iPad · 讯飞 V2 适配器修正（UTC 补 T + WebSocket 协议级 ping）任务计划

- [x] Task 1: 修正 `XunfeiV2Auth.utcString` 为 `yyyy-MM-dd'T'HH:mm:ssZ` 并同步 dummy 向量测试与文档
    - 1.1: 修改 `JingYi/Engines/XunfeiV2/XunfeiV2Auth.swift`：`dateFormat` 改为 `"yyyy-MM-dd'T'HH:mm:ssZ"`，注释同步为 `yyyy-MM-dd'T'HH:mm:ss+0000`
    - 1.2: 修改 `JingYiTests/XunfeiV2AuthTests.swift`：`dummyUTC` 改为 `2026-01-02T03:04:05+0000`；更新 `expectedCanonical`（`utc=2026-01-02T03%3A04%3A05%2B0000`）、`expectedSignature`（`XzpqXhhIaSjPRJz30xAxhPBHe5A=`）、`expectedSignedURL`（`signature=XzpqXhhIaSjPRJz30xAxhPBHe5A%3D`）、`testUTCFormatUsesPlusZeroZeroZeroZero` 期望、`testSignedURLUsesDistinctUUIDAndUTCValues` 的 utc 字符串与编码断言
    - 1.3: 更新 `.comate/specs/jingyi-xunfei-v2-adapter/verify_static.py`：`dateFormat`、dummy canonical/signature/URL/UTC 断言全部改为带 `T` 的新值
    - 1.4: 更新 `README.md` 与既有 `.comate/specs/jingyi-xunfei-v2-adapter/doc.md`/`summary.md` 中 `utc` 格式说明为 `yyyy-MM-dd'T'HH:mm:ss+0000`（历史记录可注明后续修正指向 `jingyi-xunfei-v2-fixes`）

- [x] Task 2: 删除 `{"ping":true}` 业务文本，改为 WebSocket 协议级 ping
    - 2.1: 修改 `JingYi/Engines/XunfeiV2/XunfeiV2WireModels.swift`：删除 `XunfeiV2WireRequest.pingMessage`，仅保留 `endMessage = "{\"end\":true}"`，移除相关注释
    - 2.2: 修改 `JingYi/Engines/XunfeiV2/XunfeiV2TranslationEngine.swift`：`XunfeiV2Socket` 增加 `func sendPing() async throws`；`URLSessionXunfeiV2Socket.sendPing()` 用 `task.sendPing { ... }` + `withCheckedThrowingContinuation` 包装；`pingLoop` 空闲时改调 `try await socket.sendPing()`，失败仍取消 socket；发送音频/发送 ping 均更新 `lastActivityAt`
    - 2.3: 修改 `JingYiTests/Helpers/XunfeiV2TestDoubles.swift`：`FakeXunfeiV2Socket` 实现 `sendPing()` 并记录 `pingCount`（`sendError` 时抛出），不再把 ping 计入 `sentTexts`
    - 2.4: 修改 `JingYiTests/XunfeiV2WireModelsTests.swift`：`testControlMessagesEndAndPing` 改为 `testControlMessageEndOnly`（断言 `endMessage`，并断言 wire 模型不含 `pingMessage`）
    - 2.5: 修改 `JingYiTests/XunfeiV2TranslationEngineTests.swift`：`testIdlePingEveryFiveSeconds` 改用 `socket.pingCount` 断言（5s→1、+4s→1、+1s→2，且 `sentTexts` 无 ping 文本）；`testSendsBinaryPCMAt40msCadence` 断言发送音频期间 `pingCount == 0`；`testFinishSendsEndMessageAndCloses` 断言 `pingCount == 0` 且 `sentTexts` 仅含 `{"end":true}`
    - 2.6: 更新 `.comate/specs/jingyi-xunfei-v2-adapter/verify_static.py`：移除 `pingMessage` 断言；新增 `func sendPing() async throws`、`task.sendPing`、`try await socket.sendPing()`、fake `pingCount`、wire 无 `pingMessage` 断言；更新测试方法名
    - 2.7: 更新 `README.md` 与 `.comate/specs/jingyi-xunfei-v2-adapter/doc.md`/`summary.md`：空闲 5s 改为 WebSocket 协议级 ping（非业务 JSON），`end` 仍为 `{"end":true}`

- [ ] Task 3: 运行全部静态校验、更新 summary、提交推送并通知 Codemagic
    - 3.1: 运行全部 8 个静态校验脚本（V2/M4/M3/M2/display/rework/M1/M0），确认 0 失败并记录通过数、测试方法总数与 Swift 文件数
    - 3.2: 编写 `.comate/specs/jingyi-xunfei-v2-fixes/summary.md`：记录修正内容、新 dummy 向量、静态校验结果、未验证项与 Codemagic 状态
    - 3.3: 提交本轮修正并推送一次到 `main`；不修改 `.github/workflows/ios-test.yml` 与 `codemagic.yaml`，不轮询 GitHub Actions；真实 key 不进入代码/测试/日志/仓库
    - 3.4: 告知用户手动在 Codemagic 触发 `iOS Simulator Build and Test` 新构建并回传日志（含 `Executed … tests` 与 `TEST SUCCEEDED`）；获得前标注「Codemagic 新构建结果待验证」；真实凭证可用后再跑 gated live smoke 验证 `lang=en`/`target_lang=cn` 与脱敏 fixture；不开始 M6
