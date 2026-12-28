# 静译 iPad · 讯飞 V2 Live Smoke Codemagic Workflow

日期：2026-12-28
范围：按用户直接指令（免费包已领取、凭证将放入 Codemagic 变量组 `xunfei_live`，不要求把密钥发到聊天），新增 `codemagic.yaml` workflow `xunfei-v2-live-smoke`（显示名 `Xunfei V2 Live Smoke`），不改坏现有 `ios-simulator-test`；增强 gated `XunfeiV2LiveSmokeTests` 的脱敏诊断输出。真实 live smoke 由用户手动触发，不在本地执行；不写入/打印任何真实密钥或完整签名 URL。

## 1. Workflow 要求

- id：`xunfei-v2-live-smoke`；`name: Xunfei V2 Live Smoke`；`instance_type: mac_mini_m2`；`max_build_duration: 30`。
- `environment.groups: [xunfei_live]`；`xcode: 16.4`。
- 脚本：
  1. 校验 `XUNFEI_V2_APP_ID`/`XUNFEI_V2_API_KEY`/`XUNFEI_V2_API_SECRET` 非空（只输出变量名，不输出值）。
  2. 用 macOS 自带 `say` 生成英文短语音 `Why does sleep matter for memory? Sleep helps the brain consolidate new information.`（优先 Samantha，失败回退默认语音），`afconvert -f WAVE -d LEI16@16000 -c 1` 转 16 kHz/16-bit/mono WAV，Python `wave` 提取 raw PCM 到 `live-fixture/sample.pcm`；校验时长 3–12 秒；立即删除 AIFF/WAV。
  3. 选择可用 iPad 模拟器，`simctl boot`/`bootstatus`，导出 `XUNFEI_V2_TEST_PCM_PATH` 及 `TEST_RUNNER_` 前缀副本，运行 `xcodebuild -only-testing:JingYiTests/XunfeiV2LiveSmokeTests test`，日志 tee 到 `ci-logs/xunfei-v2-live-smoke.log`；若测试被 skip 则失败；退出时删除 `live-fixture`（不保存 TTS 音频）。
- artifacts：`ci-logs/xunfei-v2-live-smoke.log`、`XunfeiV2LiveSmokeResults.xcresult`。
- 现有 `ios-simulator-test` 内容保持不变。

## 2. 测试脱敏诊断

- `XunfeiV2LiveSmokeTests` 读取环境变量时兼容原名与 `TEST_RUNNER_` 前缀副本。
- 输出 `XUNFEI_V2_LIVE_SMOKE handshake=...`、`asrFrames=...`、`transFrames=...`；失败时仅输出脱敏 `XunfeiV2EngineError` 码/消息（`transNotAvailable code=35020`、`serverError code=...` 等）及 recorder 的 sanitized `.failed` 消息；不输出密钥/完整签名 URL/原始响应。
- 保持原有断言与“不切换方案”说明；无 trans 帧时明确报告 ASR/trans 计数。

## 3. 验证

- PyYAML 解析 `codemagic.yaml` 成功，确认两个 workflow 及新 workflow 的 groups/xcode/instance_type/scripts/artifacts。
- 运行既有静态校验（V2/M5/M0 等）确认 0 失败。
- 真实 live smoke 结果待用户手动在 Codemagic 触发后回传日志；未声称已通过。
