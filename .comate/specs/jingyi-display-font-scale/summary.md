# 静译 iPad · 字幕文字大小（显示设置 / 统一 fontScale / 共享样式）总结

日期：2026-12-27
范围：M1/M2 状态文档更新 + 已确认的「字幕文字大小」功能；**未开始 M3**，不接真实讯飞/DeepSeek，不做真机验收；真机音频与真实讯飞接口保持「待验证」。
前置事实（已写入 README 与各阶段 summary）：M1、M2 离线阶段已完成真实编译与全量单测 —— Codemagic macOS + Xcode 16.4 + iPad Pro 11-inch (M4) 模拟器，提交 `0f8c40e`，254 个测试全部通过（`TEST SUCCEEDED`）。

## 1. 实现内容

| 文件 | 类型 | 内容 |
|---|---|---|
| `JingYi/UI/Display/DisplayStyle.swift` | 新增 | 共享样式 `DisplayStyle`：`DisplayTextRole`（englishCaption / chineseCaption / chineseAnswer / englishAnswer / label / status）、范围 0.80–1.60 / 步进 0.05 / 默认 1.0、快捷键位 紧凑 0.85 / 标准 1.0 / 大 1.25 / 特大 1.5、`clampFontScale`（越界 clamp，NaN/±Inf → 1.0）、`baseFontSize`（30/32/26/25，标签/状态 15）、`scaledFontSize`（标签/状态 `max(15, 15 × scale)`）、`font(for:scale:)`（CGFloat + weight/design）、`percentageText`、`paper`/`ink`/`olderCaptionOpacity` |
| `JingYi/UI/Display/DisplaySettingsStore.swift` | 新增 | `@MainActor @Observable DisplaySettingsStore`：`UserDefaults` key `display.fontScale`；`readFontScale` 缺字段/非数字/非有限 → 1.0、越界 clamp；`setFontScale` 先 clamp 再持久化并更新可观察属性；`resetToDefault` |
| `JingYi/UI/Settings/DisplaySettingsView.swift` | 新增 | 设置页「显示设置」：`NavigationStack` + `Form`、暖纸白背景；当前百分比 + Slider（0.80–1.60，步进 0.05）+ 无障碍标签/值 +「恢复标准字号」；四档快捷按钮；四类文字实时预览（英文原文/中文翻译/中文回答/English answer）+ 标签/状态预览，全部按 `store.fontScale` 渲染并自动换行 |
| `JingYi/UI/Runtime/SubtitleStageView.swift` | 修改 | 新增 `displaySettings: DisplaySettingsStore`；`body` 读取 `fontScale`；字幕/演示模式/状态提示使用 `DisplayStyle.font` 与 `DisplayStyle` 配色；无硬编码 30/32/15；无 `lineLimit`、`fixedSize` 自动换行不截断；新增 `.onChange(of: displaySettings.fontScale)` 自动滚到底部；仍无任何交互/字号控件 |
| `JingYi/App/RootView.swift` | 修改 | 持有 `@State displaySettings = DisplaySettingsStore()`；DEBUG 下 `-showDisplaySettings` 打开 `DisplaySettingsView`，否则 `SubtitleStageView(model:displaySettings:)`；Release 占位改用 `DisplayStyle.paper/ink` |
| `JingYiTests/DisplaySettingsTests.swift` | 新增 | `DisplayStyleTests`（10 个纯逻辑测试）+ `@MainActor DisplaySettingsStoreTests`（4 个持久化测试，独立 UserDefaults suite，测试结束清理） |
| `.comate/specs/jingyi-display-font-scale/verify_static.py` | 新增 | 本功能静态校验 28 项（含 1 项 `cleanUp` 参数标签防回归断言） |
| `.comate/specs/jingyi-m2-offline-stage/verify_static.py` | 修改 | 舞台/RootView 断言适配共享样式、无控件与 DEBUG 设置入口 |
| `README.md`、`.comate/specs/*/summary.md` | 修改 | 更新 M1/M2 真实构建与全量单测状态（Codemagic + Xcode 16.4 + iPad Pro 11-inch (M4) 模拟器，`0f8c40e`，254/254 `TEST SUCCEEDED`）；README 增加显示设置功能、启动参数、文件树、测试总数 268、静态校验与验证矩阵；修正 UserDefaults 已实际使用（CA92.1） |

M3 复用契约：`AIAnswerColumn` 必须读取同一个 `DisplaySettingsStore.fontScale`，并通过 `DisplayStyle.font(for: .chineseAnswer / .englishAnswer, scale:)` 取字体（26pt / 25pt × scale），不得另行硬编码或缩放。

## 2. 关键行为

- 默认 1.0，范围 0.80–1.60，步进 0.05；百分比显示（85% / 100% / 125% / 150%）；恢复标准字号回 1.0。
- 四类文字基准：英文原文 30、中文翻译 32、中文回答 26、English answer 25；标签/状态 15 且永不低于 15pt。
- 持久化 `display.fontScale`：旧配置缺字段/旧字符串/NaN/Inf → 1.0；读取越界 → clamp；写入先 clamp 再持久化。
- 设置页修改立即通过同一个 `@Observable` store 影响舞台；DEBUG 启动参数 `-showDisplaySettings` 可进入设置页（运行态舞台无任何入口控件或手势）。
- 字幕放大自动换行、不截断；字幕更新、条目数变化、字号变化均自动滚到底部；保留不可手动滚动。

## 3. 实际运行的静态校验（Windows）

| 命令 | 结果 |
|---|---|
| `python .comate/specs/jingyi-display-font-scale/verify_static.py` | **28 passed, 0 failed**；268 个测试方法、51 个 Swift 文件；退出码 0 |
| `python .comate/specs/jingyi-m2-offline-stage/verify_static.py` | **34 passed, 0 failed**；退出码 0 |
| `python .comate/specs/jingyi-m1-rework/verify_static.py` | **57 passed, 0 failed**；退出码 0 |
| `python .comate/specs/jingyi-m1-pure-logic/verify_static.py` | **22 passed, 0 failed**；退出码 0 |
| `python .comate/specs/jingyi-m0-skeleton/verify_static.py` | **50 passed, 0 failed**；退出码 0 |

测试方法总数 268 = 原有 254 + 显示设置 14。静态校验不等同于编译/XCTest 实跑。

## 4. 提交与 Codemagic 验证状态

- 状态文档更新（README + M1/M2 summary）与显示设置功能一起提交并推送一次到 `main`（commit `8b0813f`）；未修改 `.github/workflows/ios-test.yml` 与 `codemagic.yaml`。
- **`8b0813f` 首次 Codemagic 构建实际结果（用户提供日志，2026-12-27）**：环境为 Xcode 16.4 + iPad Pro 11-inch (M4) 模拟器（UDID `6799AEA1-…`）；App target 编译通过（日志仅 4 个 error、1 个无关 destination warning）；`JingYiTests` 编译失败，4 处错误均为 `DisplaySettingsTests.swift:124/144/160/171: error: missing argument label 'suiteName:' in call`——私有辅助函数 `cleanUp(_ defaults: UserDefaults, suiteName: String)` 第二参数带标签，但 4 处调用写成 `cleanUp(defaults, suiteName)`；测试未运行，日志 `** TEST FAILED **`、`Step 4 script 'Run unit tests' exited with status code 65`。
- **修复**：把辅助函数改为 `private func cleanUp(_ defaults: UserDefaults, _ suiteName: String)`，调用点不变；`verify_static.py` 增加 1 项防回归断言（签名必须为无标签第二参数且调用为 `cleanUp(defaults, suiteName)`），静态校验 28/34/57/22/50 全部通过。修复提交 `fb41bfc` 已推送。
- **修复后 Codemagic 新构建实际结果（用户提供日志片段，2026-12-27 15:44:44）**：日志尾部显示 `** TEST SUCCEEDED **`，测试会话 34.122 秒完成（`Testing started completed`）。粘贴片段只包含尾部结果行，未包含 `Executed … tests` 计数行，因此测试计数（静态发现 268 个测试方法）未在日志中直接看到。

## 5. 未验证项

| 项目 | 状态 |
|---|---|
| Codemagic 新构建（`fb41bfc`，显示设置改动） | **已通过：日志 `** TEST SUCCEEDED **`**（粘贴片段未含 `Executed` 计数行，268 为静态发现数） |
| Xcode 16.4 编译新增 SwiftUI / Observation 代码（`Slider` 绑定、`LazyVGrid`、`onChange(of:)`、`@Observable` store、`CGFloat` 转换） | **已通过**（App target 在 `8b0813f` 构建中 0 错误 0 警告；`fb41bfc` 新构建 `TEST SUCCEEDED`） |
| 设置页「显示设置」模拟器视觉与交互（四类预览实时变化、换行、四档按钮、恢复标准） | **待验证**（未做模拟器人工验收） |
| 舞台在 0.80–1.60 放大后的实际布局、自动换行、自动滚底、无截断 | **待验证**（仅静态校验与纯逻辑测试） |
| 真机音频采集（麦克风权限、AVAudioConverter、中断/路由/切后台） | **待验证**（保持） |
| 真实讯飞同声传译接口与参数/响应字段/`sentenceKey` 映射 | **待验证**（保持） |
| M3（DeepSeek 回答队列 / `AIAnswerColumn` 复用显示 scale）/ M4–M6 | 未开始 |
