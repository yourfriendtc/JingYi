# 静译 iPhone 支持任务计划（iPhone + iPad 同一份 unsigned IPA）

- [x] Task 1: 工程设置改为 iPhone + iPad
    - 1.1: 修改 `JingYi.xcodeproj/project.pbxproj`，4 处 `TARGETED_DEVICE_FAMILY` 全部改为 `"1,2"`（App Debug/Release、JingYiTests Debug/Release）
    - 1.2: 保留 `INFOPLIST_KEY_UIRequiresFullScreen = YES`、`IPHONEOS_DEPLOYMENT_TARGET = 17.0`、`SUPPORTS_MACCATALYST = NO`、Bundle ID 与无签名配置不变
    - 1.3: 确认基础 `INFOPLIST_KEY_UISupportedInterfaceOrientations`（iPhone 使用）为 Portrait / LandscapeLeft / LandscapeRight 且无倒置，`_iPad` 方向键不变

- [x] Task 2: 新增 StageLayout 纯逻辑与单元测试
    - 2.1: 新建 `JingYi/UI/Display/StageLayout.swift`：`StageAxis`、`StageLayout.captionFraction = 0.45`、`answerFraction = 0.55`、`axis(width:height:isPhone:)`、`captionExtent(total:)`
    - 2.2: 新建 `JingYiTests/StageLayoutTests.swift`，覆盖 iPad 横屏左右、iPad 竖屏上下、iPhone 横屏仍上下、iPhone 竖屏上下、45/55 比例

- [x] Task 3: 运行态与预览适配 iPhone 紧凑布局
    - 3.1: 修改 `SubtitleStageView`：`import UIKit` + `UIDevice.current.userInterfaceIdiom == .phone` 判定 iPhone；iPhone 使用 `geometry.safeAreaInsets` 计算安全内容矩形，iPad 不加 inset
    - 3.2: 使用 `StageLayout.axis` 切换左右/上下分栏，字幕 45% / 回答 55%，传递 `compact` 参数
    - 3.3: 为 `LiveCaptionColumn`、`AIAnswerColumn` 增加 `compact: Bool = false` 并调整紧凑内边距（字幕 20/52/16，回答 18/52/24），保持字号、滚动与可见性行为不变
    - 3.4: 更新 `StagePreviewView` 使用 `StageLayout` 与 `compact`，与运行态一致
    - 3.5: 保留演示模式、runtimeNotice、四指手势、退出按钮、确认遮罩、隐藏系统 UI、`coordinator.start()` 等现有行为

- [x] Task 4: 退出确认遮罩与触控区适配
    - 4.1: 修改 `RuntimeExitConfirmationOverlay` 按钮组为 `ViewThatFits(in: .horizontal)`（HStack 优先，放不下改 VStack），三个按钮 `minWidth/minHeight 44`
    - 4.2: 为 `DisplaySettingsView` 快捷档位按钮与 `SetupFlowView` 底部栏按钮补 `minHeight: 44`
    - 4.3: 确认设置首页/知识库/运行统计等 Form 页面在 iPhone 竖屏与横屏可滚动可用

- [x] Task 5: 新增 Info.plist 设备族与方向单元测试
    - 5.1: 在 `JingYiSkeletonTests.swift` 新增 `testSupportedDeviceFamiliesIncludeIPhoneAndIPad`
    - 5.2: 新增 `testSupportedInterfaceOrientationsExcludeUpsideDown`，校验基础键与 `~ipad` 键

- [x] Task 6: Codemagic 增加 iPhone 模拟器测试与 IPA 校验
    - 6.1: `ios-simulator-test` 保留 iPad 构建/测试，新增 iPhone 模拟器 `xcodebuild test` 步骤（独立 DerivedData-iPhone / TestResults-iPhone.xcresult）并加入 artifacts
    - 6.2: `ios-unsigned-ipa` 打包后新增校验步骤：PlistBuddy 打印并断言 `UIDeviceFamily` 含 1 和 2、方向列表无倒置、`lipo -info` 含 arm64；日志写入 `ci-logs/ios-unsigned-ipa-verify.log` 并加入 artifacts

- [x] Task 7: 更新既有静态检查并新增本特性校验脚本
    - 7.1: 更新 `.comate/specs/jingyi-m0-skeleton/verify_static.py`：设备族断言为 4 处 `"1,2"`，增加基础方向键与无倒置断言
    - 7.2: 更新 `.comate/specs/jingyi-m3-offline-pipeline/verify_static.py`、`jingyi-m5-setup-lifecycle/verify_static.py`、`jingyi-display-font-scale/verify_static.py` 中舞台/列/预览/遮罩断言
    - 7.3: 新建 `.comate/specs/jingyi-iphone-support/verify_static.py`，校验工程设置、StageLayout、iPhone 布局、安全区、遮罩、测试、Codemagic 与 README

- [x] Task 8: 更新 README 并完成静态校验与提交
    - 8.1: 更新 README：支持 iPhone 与 iPad（iOS 17+）、设备族 `"1,2"`、iPhone 紧凑布局、构建/测试与 unsigned IPA 校验说明、已知限制
    - 8.2: 运行全部静态校验脚本确认通过
    - 8.3: 提交并推送到 main，提示用户运行 Codemagic 的 `iOS Simulator Build and Test` 与 `iOS Unsigned IPA`
