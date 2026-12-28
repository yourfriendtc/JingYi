# 静译 iPad · 讯飞 V2 Live Smoke Workflow 任务计划

- [✓] Task 1: 新增 `codemagic.yaml` workflow `xunfei-v2-live-smoke`
    - 1.1: 保留现有 `ios-simulator-test` 不变，追加 `xunfei-v2-live-smoke`（`name: Xunfei V2 Live Smoke`、`mac_mini_m2`、`environment.groups: [xunfei_live]`、`xcode: 16.4`）
    - 1.2: 增加变量校验、macOS `say`+`afconvert`+Python `wave` 生成 `live-fixture/sample.pcm`、删除 TTS AIFF/WAV、iPad 模拟器选择、`TEST_RUNNER_` 环境变量副本、`-only-testing:JingYiTests/XunfeiV2LiveSmokeTests`、skip 检测、清理 `live-fixture`、artifact 日志/xcresult
- [✓] Task 2: 增强 `XunfeiV2LiveSmokeTests` 脱敏诊断
    - 2.1: 兼容 `TEST_RUNNER_` 前缀环境变量
    - 2.2: 输出握手状态、ASR/trans 帧计数；失败输出脱敏 code/message 与 sanitized `.failed` 状态；保持原断言与「不切换方案」文案；无密钥/完整 URL 输出
- [✓] Task 3: 验证与提交推送
    - 3.1: PyYAML 解析 `codemagic.yaml` 并确认两个 workflow 结构；运行 V2/M5/M0 等静态校验
    - 3.2: 更新 README 冒烟测试说明；提交并推送至 `main`；告知用户 Codemagic → Start new build → 选择 `Xunfei V2 Live Smoke`，真实结果待用户触发后回传

- [✓] Task 4: 记录真实 live smoke 成功并新增 `ios-unsigned-ipa` workflow
    - 4.1: 在 README/summary 记录 2026-12-28 10:58:27 UTC 真实成功：`rawUpgrade=status=101`、`handshake=success state=listening`、`asrFrames=12 transFrames=1`、`TEST SUCCEEDED`（1 test/0 failures）；注明目前 1 条短英文、1 条 trans，后续可保存脱敏 fixture
    - 4.2: `codemagic.yaml` 新增独立 workflow `ios-unsigned-ipa`（`iOS Unsigned IPA`）：Xcode 16.4、Release、`sdk iphoneos`、`generic/platform=iOS`、`DerivedData-unsigned`、`CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=""`、`Payload/JingYi.app` → `JingYi-unsigned.ipa`、artifact 与大小日志；无证书/TestFlight/App Store/新密钥
    - 4.3: PyYAML 校验 `codemagic.yaml` 三个 workflow；提交并推送（含未推送的 `f05345a`）
