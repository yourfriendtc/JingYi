# 静译 iPad · 字幕文字大小（显示设置 / 统一 fontScale / 共享样式）任务计划

- [✓] Task 1: 创建共享显示样式类型 DisplayStyle
    - 1.1: 新建 `JingYi/UI/Display/DisplayStyle.swift`，定义 `DisplayTextRole`（englishCaption / chineseCaption / chineseAnswer / englishAnswer / label / status）与 `DisplayFontPreset`
    - 1.2: 集中常量：min 0.80、max 1.60、step 0.05、default 1.0、minimumLabelFontSize 15；四档预设 紧凑0.85 / 标准1.0 / 大1.25 / 特大1.5
    - 1.3: 实现 `clampFontScale`（越界 clamp，NaN/Inf → 1.0）与 `percentageText`（取整百分比）
    - 1.4: 实现 `baseFontSize`（30/32/26/25/15）、`scaledFontSize`（label/status 不低于 15pt）、`font(for:scale:)`（CGFloat 转换与 weight/design 映射）
    - 1.5: 迁入共享配色 `paper`/`ink` 与 `olderCaptionOpacity`，供舞台与设置页预览复用

- [✓] Task 2: 实现持久化与可观察状态 DisplaySettingsStore
    - 2.1: 新建 `JingYi/UI/Display/DisplaySettingsStore.swift`，`@MainActor @Observable`，注入 `UserDefaults`，key `display.fontScale`
    - 2.2: 实现 `readFontScale(from:)`：缺失/非数字/非有限 → 1.0，数值越界 → clamp
    - 2.3: 实现 `setFontScale(_:)`（先 clamp 再持久化并更新可观察属性）与 `resetToDefault()`

- [✓] Task 3: 创建设置页「显示设置」DisplaySettingsView
    - 3.1: 新建 `JingYi/UI/Settings/DisplaySettingsView.swift`：`NavigationStack` + `Form`，标题「显示设置」，背景暖纸白
    - 3.2: 「字幕文字大小」区：当前百分比显示、Slider（0.80–1.60，步进 0.05，绑定 store）、无障碍标签/值、「恢复标准字号」按钮
    - 3.3: 「快捷档位」区：自适应网格展示 紧凑 0.85 / 标准 1.0 / 大 1.25 / 特大 1.5，点击写入 store 并高亮当前档位
    - 3.4: 「实时预览」区：英文原文、中文翻译、中文回答、English answer 四类文字实时按 store.fontScale 渲染；附标签/状态小字预览；全部自动换行不截断

- [✓] Task 4: 临时字幕舞台接入共享样式与实时缩放
    - 4.1: `SubtitleStageView` 增加 `displaySettings: DisplaySettingsStore` 属性，body 读取 `fontScale`，配色改用 `DisplayStyle`
    - 4.2: 英文字幕/中文字幕/「演示模式」/状态提示改用 `DisplayStyle.font`，移除硬编码 30/32/15 字号
    - 4.3: 保持自动换行不截断（`fixedSize`，无 `lineLimit`）与不可手动滚动，新增字号变化时自动滚到底部
    - 4.4: 确认舞台不出现任何 Button/Slider/Stepper/Toggle/菜单/输入等控件

- [✓] Task 5: RootView 接入共享 Store 与 DEBUG 设置页入口
    - 5.1: `RootView` 持有 `@State displaySettings = DisplaySettingsStore()`，DEBUG 通过启动参数 `-showDisplaySettings` 切换显示 `DisplaySettingsView` / `SubtitleStageView(model:displaySettings:)`
    - 5.2: Release 保持占位画面（使用 `DisplayStyle.paper/ink`），不包含设置页入口

- [✓] Task 6: 新增纯逻辑与持久化单元测试
    - 6.1: 新建 `JingYiTests/DisplaySettingsTests.swift`，`DisplayStyleTests`：常量、clamp（范围内/越界/非有限）、四档预设、百分比文本、四类基准字号、四类缩放表、标签/状态 ≥15pt、越界 scale 先 clamp 再计算
    - 6.2: `@MainActor DisplaySettingsStoreTests`：持久化 round-trip、旧配置缺字段/旧字符串默认 1.0、读取越界 clamp、写入 clamp/NaN/恢复标准字号持久化

- [✓] Task 7: 更新静态校验并运行全部校验
    - 7.1: 更新 `.comate/specs/jingyi-m2-offline-stage/verify_static.py` 的舞台与 RootView 断言（共享样式、无控件、DEBUG 设置入口）
    - 7.2: 新建 `.comate/specs/jingyi-display-font-scale/verify_static.py`（文件/结构/import/无声/密钥审计 + 字号/持久化/控件边界/测试方法断言）
    - 7.3: 运行 M0、M1、M1-rework、M2、display-font-scale 五个静态校验脚本，确认全部 0 失败并记录测试方法总数

- [✓] Task 8: 更新 README 并编写 summary.md
    - 8.1: README 补充「字幕文字大小」功能与设置页启动参数、文件树、测试总数（预期 268）、静态校验项、验证矩阵；修正 UserDefaults 已实际使用（CA92.1）
    - 8.2: 编写 `.comate/specs/jingyi-display-font-scale/summary.md`，如实记录修改文件、静态校验结果、Codemagic 状态与未验证项（真机音频/真实讯飞/人工视觉验收保持待验证，M3 未开始）

- [✓] Task 9: 提交推送并确认 Codemagic 新构建结果
    - 9.1: 提交本次状态文档更新 + 功能实现，推送一次到 `main`；不修改 `.github/workflows/ios-test.yml` 与 `codemagic.yaml`
    - 9.2: 获取 Codemagic 新构建实际日志，确认 `TEST SUCCEEDED` 且全部测试通过（预期 268）；未获得日志前在 summary/README 明确标注「Codemagic 新构建结果待验证」，获得后写入实际结果（`8b0813f` 首次构建：App target 编译通过，测试 target 因 `DisplaySettingsTests.swift` 4 处 `cleanUp(defaults, suiteName)` 缺少参数标签编译失败；`fb41bfc` 修复并加静态防回归断言后，新构建日志 `** TEST SUCCEEDED **`，粘贴片段未含 `Executed` 计数行）
