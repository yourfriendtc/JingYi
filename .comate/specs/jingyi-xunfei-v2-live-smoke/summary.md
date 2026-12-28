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
