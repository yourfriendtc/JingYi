# 静译 iPhone 支持（同一份 unsigned IPA 同时支持 iPad 与 iPhone）

目标：在不改变 Bundle ID、翻译方案、DeepSeek/讯飞调用、回答管线与既有行为的前提下，让同一份 App target / unsigned IPA 支持 iPhone + iPad（iOS 17.0+），为 iPhone 提供紧凑的上下分栏布局与安全区适配，并补齐测试、Codemagic 校验与 README。

## 1. 需求场景与处理逻辑

### 1.1 工程设置：iPhone + iPad
- `JingYi.xcodeproj/project.pbxproj` 中 App target 与测试 target 的 4 个构建配置（Debug/Release × JingYi/JingYiTests）全部改为 `TARGETED_DEVICE_FAMILY = "1,2";`（1=iPhone，2=iPad）。
- 保持 `IPHONEOS_DEPLOYMENT_TARGET = 17.0`、`SWIFT_VERSION = 5.0`、`SUPPORTS_MACCATALYST = NO`、`PRODUCT_BUNDLE_IDENTIFIER = com.jingyi.ipad` / `com.jingyi.ipad.tests` 不变；不引入签名配置（无 `DEVELOPMENT_TEAM`），不新增依赖。
- `INFOPLIST_KEY_UIRequiresFullScreen = YES;` 保留（iPad 生效，iPhone 系统会忽略该键，不影响 iPhone 使用）。
- 方向：
  - iPhone 使用 Info.plist 基础键 `UISupportedInterfaceOrientations`，现有值已是 `UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight`（竖屏 + 横屏左/右，不含倒置），保留并用测试和静态检查锁定；
  - iPad 的 `INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad` 保持原值不变。
- 生成的 Info.plist 中 `UIDeviceFamily` 自动包含 `1` 与 `2`（Xcode 根据 `TARGETED_DEVICE_FAMILY` 生成）；Codemagic unsigned IPA 流程增加校验并打印 `UIDeviceFamily`、方向列表与 `lipo -info` 的 `arm64` 输出。

### 1.2 iPhone 紧凑布局
- 新增纯逻辑 `StageLayout`，集中决定分栏方向与比例：
  - iPad（`isPhone == false`）：横屏（`width >= height`）左右分栏，字幕宽 45% / 回答 55%；竖屏上下分栏，字幕高 45% / 回答 55%（与现状一致）；
  - iPhone（`isPhone == true`）：无论横屏/竖屏一律上下分栏，字幕高 45% / 回答 55%。
- `SubtitleStageView`：
  - 使用 `UIDevice.current.userInterfaceIdiom == .phone` 判定 iPhone（不用 size class 判断，保证不影响 iPad）；
  - iPhone 上读取 `GeometryReader` 的 `safeAreaInsets`，对舞台前景内容做安全区 inset（顶部避开灵动岛/刘海，底部避开 Home 指示条，横屏左右避开刘海侧安全区），内容宽高按安全区后的可用区域计算；iPad 保持原行为（不额外加 inset）；
  - 上下分栏时字幕 `.frame(height: contentHeight * 0.45)`，回答 `.frame(maxHeight: .infinity)`（约占 55%）；左右分栏时字幕 `.frame(width: contentWidth * 0.45)`，回答 `.frame(maxWidth: .infinity)`；
  - 字号仍统一来自 `DisplayStyle` × `displaySettings.fontScale`：英文字幕 30 / 中文字幕 28，English answer 25 / 中文回答 23，标签/状态最低 15；不在 View 中写死字号；
  - 保留只显示 completed 最终答案（或 failed 错误行）、不自动滚动回答、不显示 streaming 半成品、第一人称兜底、面试模式、右上角退出按钮、退出确认遮罩（含「退出程序」）、四指长按备用入口、演示模式标识、runtimeNotice、隐藏系统 UI、`coordinator.start()` 等全部现有行为；
  - 退出按钮触控区保持 `minWidth: 44, minHeight: 44`，位于安全区内右上角；iPhone 上下分栏时字幕/回答列使用紧凑内边距，顶部预留足够空间（52pt）避免“退出字幕”按钮盖住文字；底部留出安全距离，允许手动滚动的回答列可滚动，字幕列继续自动滚底不截断。
- 字幕/回答列紧凑内边距（通过 `compact: Bool = false` 参数显式传入，默认值保持 iPad 现状）：
  - `LiveCaptionColumn`：紧�横内边距 20（iPad 44）、上 52（iPad 64）、下 16（iPad 56）；
  - `AIAnswerColumn`：紧凑横内边距 18（iPad 36）、上 52（iPad 64）、下 24（iPad 56）。
- `StagePreviewView`（设置向导“预览全屏字幕画面”）同步使用 `StageLayout` 与紧凑参数，与运行态一致（iPad 横屏左右 45/55、竖屏上下 45/55，iPhone 始终上下 45/55）。
- 退出确认遮罩 `RuntimeExitConfirmationOverlay`：
  - 按钮组使用 `ViewThatFits(in: .horizontal)`：优先横向 `HStack`（iPad / iPhone 横屏），放不下时退回纵向 `VStack`（iPhone 竖屏），避免窄屏三按钮被裁切；
  - 三个按钮均 `frame(minWidth: 44, minHeight: 44)`，保证触控区 ≥ 44×44pt。
- 其他页面（首次设置、设置首页、知识库、显示设置、运行统计、运行统计、测试检索、快速添加、隐私、使用说明）：均为 `NavigationStack` + `Form`/`List`/`ScrollView` 自适应布局，在 iPhone 竖屏/横屏下可滚动可用；为若干非 Form 行的按钮补足 44pt 最小高度（设置页快捷档位按钮、首次设置底部“上一步/下一步/开始全自动字幕”按钮），表单行按钮本身高度已 ≥ 44pt。不改动页面业务逻辑。

### 1.3 测试与构建
- 新增 `JingYiTests/StageLayoutTests.swift`：覆盖 iPad 横屏左右、iPad 竖屏上下、iPhone 横屏仍上下、iPhone 竖屏上下、45/55 比例之和与取值。
- `JingYiTests/JingYiSkeletonTests.swift` 新增：
  - `UIDeviceFamily` 同时包含 1 与 2；
  - `UISupportedInterfaceOrientations`（iPhone 基础键）含 Portrait / LandscapeLeft / LandscapeRight 且不含 PortraitUpsideDown；`~ipad` 方向保持不变。
- Codemagic `codemagic.yaml`：
  - `ios-simulator-test`：保留现有 iPad 模拟器构建与全量测试，新增「Run unit tests on iPhone Simulator」步骤（选择可用 `^iPhone` 模拟器，`simctl boot`/`bootstatus`，`xcodebuild test`，独立 `DerivedData-iPhone` 与 `TestResults-iPhone.xcresult`），确保 iPhone 模拟器上编译并通过同一套单测；artifacts 增加 `TestResults-iPhone.xcresult`；
  - `ios-unsigned-ipa`：打包后新增「Verify Info.plist device families and architectures」步骤，用 `/usr/libexec/PlistBuddy` 校验并打印 `UIDeviceFamily`（必须含 1 和 2）、方向数组（含 portrait/landscapeLeft/landscapeRight，不含 PortraitUpsideDown），用 `lipo -info` 校验二进制包含 `arm64`；失败则构建失败；日志写入 `ci-logs/ios-unsigned-ipa-verify.log` 并作为 artifact。
- 静态检查更新：
  - `.comate/specs/jingyi-m0-skeleton/verify_static.py`：`TARGETED_DEVICE_FAMILY` 断言改为 4 处全部 `"1,2"`；新增 iPhone 基础方向键断言（不含倒置）；
  - `.comate/specs/jingyi-m3-offline-pipeline/verify_static.py`、`.comate/specs/jingyi-m5-setup-lifecycle/verify_static.py`、`.comate/specs/jingyi-display-font-scale/verify_static.py`：更新 `SubtitleStageView` / `StagePreviewView` / 列调用与布局断言，改为验证 `StageLayout`、45/55、iPhone 紧凑布局、安全区、退出按钮 44pt、遮罩 `ViewThatFits` 等，同时继续禁止运行态额外控件与写死字号；
  - 新增 `.comate/specs/jingyi-iphone-support/verify_static.py` 汇总本特性所有静态校验。
- README 更新：说明现在同时支持 iPhone 与 iPad（仍为 iOS 17+），同一份 unsigned IPA 含 `UIDeviceFamily = 1,2`，iPhone 采用上下 45/55 紧凑布局，更新关键工程配置表、构建/测试说明与已知限制。

## 2. 架构与技术方案

- 布局判定提取为纯逻辑 `StageLayout`（`Foundation` only），便于单测且不依赖 UIKit/SwiftUI 环境。
- 设备类型判定使用 `UIDevice.current.userInterfaceIdiom == .phone`（`import UIKit` 已在运行态可用且 `allowed_imports` 已包含 `UIKit`），不改变 iPad 的 `isLandscape` 行为。
- 安全区仅在 iPhone 上通过 `GeometryReader` 的 `geometry.safeAreaInsets` 计算内容矩形，避免改变 iPad 现有布局；背景 `DisplayStyle.paper.ignoresSafeArea()` 继续铺满全屏。
- 紧凑内边距通过列组件新增默认参数 `compact: Bool = false` 注入，既有调用方（测试/静态检查/其他预览）不受影响；运行态与预览在 iPhone 上传 `true`。
- 所有 UI 改动不涉及 `AnswerPipeline`、`AutoSessionCoordinator`、`LLMClient`、`XunfeiV2TranslationEngine`、提示词与缓存逻辑；保持现有数据流。

## 3. 受影响文件

| 文件（绝对路径） | 修改类型 | 受影响函数/内容 |
|---|---|---|
| `C:\Users\15986\ComateProjects\面试软件\JingYi.xcodeproj\project.pbxproj` | 修改 | 4 处 `TARGETED_DEVICE_FAMILY` 改为 `"1,2"`；保留方向键与 `UIRequiresFullScreen` |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\UI\Display\StageLayout.swift` | 新增 | `StageAxis`、`StageLayout.axis(width:height:isPhone:)`、`captionFraction`、`answerFraction`、`captionExtent(total:)` |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\UI\Runtime\SubtitleStageView.swift` | 修改 | 设备判定、安全区 inset、`StageLayout` 分栏、紧凑参数传递、退出按钮与遮罩布局保持/增强 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\UI\Runtime\LiveCaptionColumn.swift` | 修改 | 新增 `compact: Bool = false`，按紧凑/常规计算内边距；保持自动滚底、不截断、无控件 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\UI\Runtime\AIAnswerColumn.swift` | 修改 | 新增 `compact: Bool = false`，按紧凑/常规计算内边距；保持仅 completed、手动滚动、无自动滚动 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\UI\Runtime\RuntimeExitGestureView.swift` | 修改 | 确认遮罩按钮组 `ViewThatFits` 横/纵切换，按钮 `minWidth/minHeight 44` |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\UI\Setup\StagePreviewView.swift` | 修改 | 使用 `StageLayout` 与 `compact`，与运行态一致 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\UI\Setup\SetupFlowView.swift` | 修改 | 底部栏按钮补 `minHeight: 44`（不改流程） |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\UI\Settings\DisplaySettingsView.swift` | 修改 | 快捷档位按钮补 `minHeight: 44`（不改字号逻辑） |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\StageLayoutTests.swift` | 新增 | 5 个布局纯逻辑测试 |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\JingYiSkeletonTests.swift` | 修改 | 新增 `UIDeviceFamily` 与方向断言测试 |
| `C:\Users\15986\ComateProjects\面试软件\codemagic.yaml` | 修改 | 新增 iPhone 模拟器测试步骤；IPA 流程新增 Info.plist / 架构校验 |
| `C:\Users\15986\ComateProjects\面试软件\README.md` | 修改 | 更新设备支持、布局、构建测试说明 |
| `C:\Users\15986\ComateProjects\面试软件\.comate\specs\jingyi-m0-skeleton\verify_static.py` | 修改 | 设备族断言改为 1,2；增加 iPhone 方向断言 |
| `C:\Users\15986\ComateProjects\面试软件\.comate\specs\jingyi-m3-offline-pipeline\verify_static.py` | 修改 | 舞台布局断言同步为新实现 |
| `C:\Users\15986\ComateProjects\面试软件\.comate\specs\jingyi-m5-setup-lifecycle\verify_static.py` | 修改 | 舞台/预览/遮罩断言同步为新实现 |
| `C:\Users\15986\ComateProjects\面试软件\.comate\specs\jingyi-display-font-scale\verify_static.py` | 修改 | 列调用与布局断言同步为新实现 |
| `C:\Users\15986\ComateProjects\面试软件\.comate\specs\jingyi-iphone-support\verify_static.py` | 新增 | 本特性静态校验脚本 |

不修改：`AnswerPipeline`、`AutoSessionCoordinator`、`ParagraphAggregator`、`RuntimeTextGuard`、`AnswerPromptBuilder`、`AnswerCache`、`AnswerMetrics`、`LLMClient`、`SSEDecoder`、`XunfeiV2*`、`Knowledge*`、`AppConfig`、`AppModel`、`DisplayStyle` 字号数值、`JingYi-iPad-Framework-v1.1/**` 与 `v1.2/**`。

## 4. 实现细节

### 4.1 `StageLayout.swift`

```swift
import Foundation

/// 运行态字幕舞台分栏方向：iPad 横屏左右分栏、竖屏上下分栏；iPhone 始终上下分栏。
enum StageAxis: Equatable, Sendable {
    case sideBySide
    case stacked
}

enum StageLayout {
    static let captionFraction: Double = 0.45
    static let answerFraction: Double = 0.55

    static func axis(width: Double, height: Double, isPhone: Bool) -> StageAxis {
        if isPhone { return .stacked }
        return width >= height ? .sideBySide : .stacked
    }

    static func captionExtent(total: Double) -> Double {
        max(0, total) * captionFraction
    }
}
```

### 4.2 `SubtitleStageView` 核心结构

```swift
import SwiftUI
import UIKit

// ...
private var isPhone: Bool {
    UIDevice.current.userInterfaceIdiom == .phone
}

var body: some View {
    let scale = displaySettings.fontScale
    let compact = isPhone
    GeometryReader { geometry in
        let insets = compact ? geometry.safeAreaInsets : EdgeInsets()
        let contentWidth = max(0, geometry.size.width - insets.leading - insets.trailing)
        let contentHeight = max(0, geometry.size.height - insets.top - insets.bottom)
        let axis = StageLayout.axis(
            width: Double(contentWidth),
            height: Double(contentHeight),
            isPhone: compact
        )
        ZStack {
            Group {
                switch axis {
                case .sideBySide:
                    HStack(alignment: .top, spacing: 0) {
                        LiveCaptionColumn(captions: coordinator.visibleCaptions, scale: scale, compact: compact)
                            .frame(width: StageLayout.captionExtent(total: Double(contentWidth)).cg)
                        Rectangle().fill(DisplayStyle.ink.opacity(0.08)).frame(width: 1)
                        AIAnswerColumn(answers: coordinator.visibleAnswers, scale: scale, compact: compact)
                            .frame(maxWidth: .infinity)
                    }
                case .stacked:
                    VStack(alignment: .leading, spacing: 0) {
                        LiveCaptionColumn(captions: coordinator.visibleCaptions, scale: scale, compact: compact)
                            .frame(height: StageLayout.captionExtent(total: Double(contentHeight)).cg)
                        Rectangle().fill(DisplayStyle.ink.opacity(0.08)).frame(height: 1)
                        AIAnswerColumn(answers: coordinator.visibleAnswers, scale: scale, compact: compact)
                            .frame(maxHeight: .infinity)
                    }
                }
            }
            .frame(width: contentWidth, height: contentHeight, alignment: .topLeading)
            // 演示模式 / runtimeNotice / RuntimeExitGestureView / exitButton / 确认遮罩 同现有层序
        }
        .frame(width: contentWidth, height: contentHeight, alignment: .topLeading)
        .padding(insets)
        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
    }
    .background(DisplayStyle.paper.ignoresSafeArea())
    // statusBarHidden / persistentSystemOverlays / task / onDisappear 不变
}
```

说明：`.cg` 为内部 `Double` → `CGFloat` 辅助转换（避免静态检查禁止的写死尺寸）；比例常量只在 `StageLayout` 中定义，若需保留 `geometry` 尺寸来源，用 `contentWidth`/`contentHeight` 计算。

### 4.3 列组件紧凑内边距

`LiveCaptionColumn`：

```swift
struct LiveCaptionColumn: View {
    let captions: [CaptionSegment]
    let scale: Double
    var compact: Bool = false

    private var horizontalPadding: CGFloat { compact ? 20 : 44 }
    private var topPadding: CGFloat { compact ? 52 : 64 }
    private var bottomPadding: CGFloat { compact ? 16 : 56 }
    // VStack ... .padding(.horizontal, horizontalPadding).padding(.top, topPadding).padding(.bottom, bottomPadding)
}
```

`AIAnswerColumn` 同理：`compact ? 18 : 36`、`compact ? 52 : 64`、`compact ? 24 : 56`。两者保持 `.fixedSize(horizontal: false, vertical: true)`、无 `lineLimit`（回答来源标签的 `.lineLimit(1)` 保留）、字幕 `.scrollDisabled(true)` 自动滚底、回答 `ScrollView(.vertical, showsIndicators: true)` 手动滚动。

### 4.4 退出确认遮罩

```swift
private var buttons: some View {
    Group {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 20) { buttonGroup }
            VStack(spacing: 12) { buttonGroup }
        }
    }
}

// 每个按钮:
Button("继续字幕") { onContinue() }
    .buttonStyle(.bordered)
    .frame(minWidth: 44, minHeight: 44)
    .contentShape(Rectangle())
```

（`buttonGroup` 为 `@ViewBuilder` 私有属性，包含“继续字幕 / 退出并进入设置 / 退出程序”三个按钮，文案与回调不变。）

### 4.5 测试

`StageLayoutTests.swift`：

```swift
final class StageLayoutTests: XCTestCase {
    func testIPadLandscapeUsesSideBySide() {
        XCTAssertEqual(StageLayout.axis(width: 1194, height: 834, isPhone: false), .sideBySide)
    }
    func testIPadPortraitUsesStacked() {
        XCTAssertEqual(StageLayout.axis(width: 834, height: 1194, isPhone: false), .stacked)
    }
    func testIPhoneLandscapeStillUsesStacked() {
        XCTAssertEqual(StageLayout.axis(width: 852, height: 393, isPhone: true), .stacked)
    }
    func testIPhonePortraitUsesStacked() {
        XCTAssertEqual(StageLayout.axis(width: 393, height: 852, isPhone: true), .stacked)
    }
    func testCaptionAndAnswerFractionsSumToOne() {
        XCTAssertEqual(StageLayout.captionFraction, 0.45, accuracy: 0.0001)
        XCTAssertEqual(StageLayout.answerFraction, 0.55, accuracy: 0.0001)
        XCTAssertEqual(StageLayout.captionExtent(total: 1000), 450, accuracy: 0.0001)
    }
}
```

`JingYiSkeletonTests` 新增：

```swift
func testSupportedDeviceFamiliesIncludeIPhoneAndIPad() {
    let families = (Bundle.main.object(forInfoDictionaryKey: "UIDeviceFamily") as? [Int]) ?? []
    XCTAssertTrue(families.contains(1))
    XCTAssertTrue(families.contains(2))
}

func testSupportedInterfaceOrientationsExcludeUpsideDown() {
    let keys = ["UISupportedInterfaceOrientations", "UISupportedInterfaceOrientations~ipad"]
    for key in keys {
        let values = (Bundle.main.object(forInfoDictionaryKey: key) as? [String]) ?? []
        XCTAssertTrue(values.contains("UIInterfaceOrientationPortrait"), key)
        XCTAssertTrue(values.contains("UIInterfaceOrientationLandscapeLeft"), key)
        XCTAssertTrue(values.contains("UIInterfaceOrientationLandscapeRight"), key)
        XCTAssertFalse(values.contains("UIInterfaceOrientationPortraitUpsideDown"), key)
    }
}
```

### 4.6 Codemagic 校验片段

iPhone 模拟器测试（`ios-simulator-test` 新增步骤）：

```bash
set -o pipefail
UDID=$(xcrun simctl list devices available --json | jq -r '[.devices[][] | select(.isAvailable == true) | select(.name | test("^iPhone"))][0].udid // empty')
if [ -z "$UDID" ]; then echo "No available iPhone simulator found"; exit 1; fi
echo "Using iPhone simulator: $UDID"
xcrun simctl boot "$UDID" || true
xcrun simctl bootstatus "$UDID" -b
xcodebuild \
  -project JingYi.xcodeproj -scheme JingYi \
  -destination "platform=iOS Simulator,id=$UDID" \
  -derivedDataPath DerivedData-iPhone \
  -resultBundlePath TestResults-iPhone.xcresult \
  test 2>&1 | tee ci-logs/iphone-test.log
```

IPA 校验（`ios-unsigned-ipa` 新增步骤，`APP_PATH` 同前）：

```bash
set -euo pipefail
PLIST="$APP_PATH/Info.plist"
{
  echo "UIDeviceFamily:"
  /usr/libexec/PlistBuddy -c "Print :UIDeviceFamily" "$PLIST"
  echo "UISupportedInterfaceOrientations:"
  /usr/libexec/PlistBuddy -c "Print :UISupportedInterfaceOrientations" "$PLIST"
  echo "UISupportedInterfaceOrientations~ipad:"
  /usr/libexec/PlistBuddy -c "Print :UISupportedInterfaceOrientations~ipad" "$PLIST"
  lipo -info "$APP_PATH/JingYi"
} | tee ci-logs/ios-unsigned-ipa-verify.log
/usr/libexec/PlistBuddy -c "Print :UIDeviceFamily:0" "$PLIST" | grep -qx "1"
/usr/libexec/PlistBuddy -c "Print :UIDeviceFamily:1" "$PLIST" | grep -qx "2"
lipo -info "$APP_PATH/JingYi" | grep -q "arm64"
```

## 5. 边界条件与异常处理

- 几何尺寸为 0 或极端小值：`max(0, ...)` 保护；`StageLayout.axis` 仍返回确定方向，不崩溃。
- iPhone 横屏高度很小：字幕区 45% 高度减去紧凑上/下内边距仍保证最新字幕可见；回答区可手动滚动；退出确认遮罩通过 `ViewThatFits` 在横向/纵向按钮组之间选择，避免裁切。
- 安全区：iPhone 上顶部避开灵动岛/刘海，底部避开 Home 指示条，横屏左右避开刘海侧；iPad 不额外套 inset，保持既有实测布局。
- 方向：不使用 `PortraitUpsideDown`；`UIRequiresFullScreen = YES` 保留，不新增后台模式/权限/依赖。
- 既有行为回归：不修改回答可见性（仅 completed/failed）、不自动滚动回答、不显示 streaming、第一人称兜底、回答区约 55%、面试模式、退出程序按钮；所有既有测试与静态审计继续通过。
- 测试与构建验证限制：本机无 Xcode，真实编译/测试与 unsigned IPA 生成依赖 Codemagic；日志未返回前不声称通过。

## 6. 数据流路径

```
GeometryReader (full geometry)
  └─ iPhone ? geometry.safeAreaInsets : EdgeInsets()
      └─ contentWidth/contentHeight（可用安全区域）
          └─ StageLayout.axis(width:height:isPhone:)
              ├─ .sideBySide → HStack: LiveCaptionColumn(45% width) | 1pt 线 | AIAnswerColumn(剩余 55%)
              └─ .stacked    → VStack: LiveCaptionColumn(45% height) | 1pt 线 | AIAnswerColumn(剩余 55%)
                  ├─ 列组件读取 compact → 内边距；字号来自 DisplayStyle × displaySettings.fontScale
                  └─ 叠加层：演示模式、runtimeNotice、四指手势、右上角退出按钮、确认遮罩
```

## 7. 预期结果

1. 同一 App target 与同一份 unsigned IPA 可在 iPad 与 iPhone 安装运行；Info.plist `UIDeviceFamily` 含 1 和 2，二进制为 arm64。
2. iPad 横屏左右 45/55、竖屏上下 45/55 与现有字号/行为完全保留。
3. iPhone 无论横竖屏均为上下分栏（上字幕 45%、下回答 55%），字号 30/28/25/23 × fontScale、标签 ≥15，安全区与退出按钮/遮罩/各设置页在竖屏与横屏可用，触控区 ≥44×44pt，退出按钮不遮挡字幕或回答。
4. 新增/更新的单元测试、静态校验全部通过；Codemagic 的 iPad 与 iPhone 模拟器测试、unsigned IPA 校验通过（待用户回传日志确认）。
5. README 明确说明支持 iPhone 与 iPad，仍为 iOS 17+。
