# 静译 iPhone 支持（jingyi-iphone-support）总结

本轮实现：同一 App target / 同一份 unsigned IPA 同时支持 iPhone 与 iPad（iOS 17.0+），不改变 Bundle ID、翻译方案、DeepSeek/讯飞调用、回答管线与既有行为。提交 `17bc57b` 已推送 main。

## 变更清单

| 文件 | 修改类型 | 内容 |
|---|---|---|
| `JingYi.xcodeproj/project.pbxproj` | 修改 | 4 处 `TARGETED_DEVICE_FAMILY = "1,2"`；保留 `UIRequiresFullScreen = YES`、iOS 17.0、Bundle ID、基础方向键（Portrait/LandscapeLeft/LandscapeRight，无倒置）与 `_iPad` 方向键不变；无新增签名/依赖 |
| `JingYi/UI/Display/StageLayout.swift` | 新增 | 纯逻辑 `StageAxis`、`StageLayout`：45%/55%、iPhone 始终 `.stacked`、iPad 横屏 `.sideBySide` / 竖屏 `.stacked`、`captionExtent(total:)` |
| `JingYi/UI/Runtime/SubtitleStageView.swift` | 修改 | `import UIKit` + `UIDevice.current.userInterfaceIdiom == .phone` 判定 iPhone；iPhone 上按 `geometry.safeAreaInsets` 收缩前景（避开灵动岛/刘海/Home 指示条），iPad 不额外加 inset；用 `StageLayout` 切换分栏并传入 `compact`；保留演示模式、runtimeNotice、四指手势、右上角 44pt 退出按钮、确认遮罩、隐藏系统 UI、`coordinator.start()` |
| `JingYi/UI/Runtime/LiveCaptionColumn.swift` | 修改 | 新增 `compact: Bool = false`；紧凑内边距 20/52/16（iPad 默认 44/64/56）；保持自动滚底、不截断、无控件 |
| `JingYi/UI/Runtime/AIAnswerColumn.swift` | 修改 | 新增 `compact: Bool = false`；紧凑内边距 18/52/24（iPad 默认 36/64/56）；保持仅 completed/failed 可见、手动滚动、第一人称兜底 |
| `JingYi/UI/Runtime/RuntimeExitGestureView.swift` | 修改 | 退出确认遮罩按钮组 `ViewThatFits(in: .horizontal)`（HStack 优先，iPhone 竖屏回退 VStack）；三个按钮 `minWidth/minHeight 44` |
| `JingYi/UI/Setup/StagePreviewView.swift` | 修改 | 预览同步使用 `StageLayout` + `compact`，与运行态一致（不再有 0.6/0.55） |
| `JingYi/UI/Setup/SetupFlowView.swift` | 修改 | 底部栏「上一步/开始设置/开始全自动字幕/下一步」按钮补 `minWidth/minHeight 44` |
| `JingYi/UI/Settings/DisplaySettingsView.swift` | 修改 | 快捷档位按钮补 `minWidth/minHeight 44` |
| `JingYiTests/StageLayoutTests.swift` | 新增 | 6 个测试：iPad 横屏左右、iPad 竖屏上下、iPhone 横屏仍上下、iPhone 竖屏上下、45/55 比例、负/零尺寸保护 |
| `JingYiTests/JingYiSkeletonTests.swift` | 修改 | 新增 `testSupportedDeviceFamiliesIncludeIPhoneAndIPad` 与 `testSupportedInterfaceOrientationsExcludeUpsideDown`（基础键与 `~ipad` 键） |
| `codemagic.yaml` | 修改 | `ios-simulator-test` 增加 iPhone 模拟器全量 `xcodebuild test` 步骤（`DerivedData-iPhone`、`TestResults-iPhone.xcresult`、`ci-logs/iphone-test.log`）；`ios-unsigned-ipa` 增加校验步骤：打印并断言 `UIDeviceFamily` 含 1 和 2、方向列表无倒置、`lipo -info` 含 arm64，日志 `ci-logs/ios-unsigned-ipa-verify.log` |
| `README.md` | 修改 | 改为同时支持 iPhone 与 iPad（iOS 17+）；工程配置表更新为 `"1,2"`、方向、全屏与 iPhone 布局说明；补充 iPhone 模拟器测试与 IPA 校验说明；已知限制同步 |
| `.comate/specs/jingyi-m0-skeleton/verify_static.py` | 修改 | 设备族断言改为 4 处 `"1,2"`；新增基础方向键与无倒置断言 |
| `.comate/specs/jingyi-m3-offline-pipeline/verify_static.py` | 修改 | 舞台断言同步为 `StageLayout`、安全区、`compact` |
| `.comate/specs/jingyi-m5-setup-lifecycle/verify_static.py` | 修改 | 舞台/预览/遮罩断言同步；UIKit 导入白名单增加 `SubtitleStageView` 与 `StagePreviewView` |
| `.comate/specs/jingyi-display-font-scale/verify_static.py` | 修改 | 舞台列调用断言加入 `compact: compact` |
| `.comate/specs/jingyi-interview-mode-insights/verify_static.py` | 修改 | 既有布局检查改为检查 `StageLayout.swift` 的 `0.45` 与舞台 `StageLayout.captionExtent` |
| `.comate/specs/jingyi-iphone-support/verify_static.py` | 新增 | 20 项本特性静态校验（工程设置、StageLayout、舞台/列/遮罩/预览、触控区、Codemagic、测试、README） |

未修改：`AnswerPipeline`、`AutoSessionCoordinator`、`ParagraphAggregator`、`RuntimeTextGuard`、`AnswerPromptBuilder`、`AnswerCache`、`AnswerMetrics`、`LLMClient`、`SSEDecoder`、`XunfeiV2*`、`Knowledge*`、`AppConfig`、`AppModel`、`DisplayStyle` 字号数值、`JingYi-iPad-Framework-v1.1/**`、`JingYi-iPad-Framework-v1.2/**`。

## 布局与行为保持

- iPad：横屏左右 45%/55%、竖屏上下 45%/55%，不加额外安全区 inset，行为与既有实测一致。
- iPhone：横竖屏均上下分栏（上字幕 45% 高度、下回答 55% 高度）；紧凑内边距并避开灵动岛/刘海/Home 指示条；退出按钮位于安全区右上角，字幕/回答顶部预留 52pt，避免按钮遮挡。
- 字号不变：英文字幕 30 / 中文字幕 28、English answer 25 / 中文回答 23，标签/状态 ≥15，统一乘 `display.fontScale`。
- 触控区：退出按钮与确认遮罩三按钮均 ≥44×44pt；首次设置底部栏与显示设置快捷档位按钮补足 44pt；其余页面为 Form/List/ScrollView 自适应滚动。
- 保留：只显示 completed 最终答案、不自动滚动、不显示 streaming 半成品、第一人称、面试模式、退出程序按钮。

## 验证结果

- 静态校验（本机 Windows，仅静态）：全部 13 个 `verify_static.py` 通过；本特性 20/20、M0 51、M5 41、display 29、interview 20、m3 35、m4 34、m2 37、m1 23、m1-rework 57、first-person 10、echo 11、V2 24；发现 **533** 个测试方法、119 个 Swift 文件（新增 8 个测试：StageLayoutTests 6 + Skeleton 2）。
- **未在 Windows 上真实编译/运行 XCTest**；尚未获得 Codemagic 新日志。待用户运行 `iOS Simulator Build and Test`（现包含 iPad + iPhone 两个模拟器全量单测，重点确认 `JingYiSkeletonTests` 的 `UIDeviceFamily` 与方向断言在两种设备均通过）与 `iOS Unsigned IPA`（确认日志出现 `UIDeviceFamily` 含 1 和 2、方向无倒置、`lipo -info` 含 arm64），并回传日志。

## 后续修复：iPhone 模拟器方向断言（Codemagic 日志 `pasted-text-99f64724`）

- 日志事实：iPhone 16 Pro 模拟器（iOS 18.5）完整编译成功，`StageLayoutTests` 6 项全部通过，`JingYiSkeletonTests.testSupportedDeviceFamiliesIncludeIPhoneAndIPad()` 通过；唯一失败为 `JingYiSkeletonTests.testSupportedInterfaceOrientationsExcludeUpsideDown()`（3 条断言失败，`** TEST FAILED **`）。iPad 步骤此前已通过（工作流进入 iPhone 步骤），同一二进制在 iPad 上通过。
- 根因：`Bundle.object(forInfoDictionaryKey:)` 会按当前设备过滤设备修饰键，在 iPhone 上读不到 `UISupportedInterfaceOrientations~ipad`，返回空数组，导致 3 条 `XCTAssertTrue` 对 `~ipad` 键失败；生成的 Info.plist 本身并未缺失该键（Codemagic IPA 校验用 PlistBuddy 读原始 plist）。
- 修复：`JingYiTests/JingYiSkeletonTests.swift` 新增 `rawInfoPlist()`，从 `Bundle.main.bundleURL/Info.plist` 用 `PropertyListSerialization` 解析原始 plist；`testSupportedDeviceFamiliesIncludeIPhoneAndIPad` 与 `testSupportedInterfaceOrientationsExcludeUpsideDown` 均改为读取原始 plist 断言基础键与 `~ipad` 键。
- 同步：`.comate/specs/jingyi-iphone-support/verify_static.py` 锁定 `rawInfoPlist()`/`PropertyListSerialization`/`Info.plist` 读取方式，并禁止回退到 `Bundle.main.object(forInfoDictionaryKey: key)` 读取方向；全部 13 个静态脚本重跑通过。
- 待验证：需用户重新运行 `iOS Simulator Build and Test`（确认 iPad 与 iPhone 模拟器均 `** TEST SUCCEEDED **`）与 `iOS Unsigned IPA`（确认 `UIDeviceFamily` 含 1 和 2、方向无倒置、`lipo -info` 含 arm64）。
