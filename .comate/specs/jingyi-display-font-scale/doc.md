# 静译 iPad · 字幕文字大小（显示设置 / 统一 fontScale / 共享文字样式）

日期：2026-12-27
范围：仅实现用户已确认的「字幕文字大小」功能；**不开始 M3（DeepSeek / 回答队列 / AIAnswerColumn 实现）**，不接真实讯飞/DeepSeek，不做真机验收。
前置事实（本轮已先完成文档状态更新，随本功能一起提交）：Codemagic macOS + Xcode 16.4 + iPad Pro 11-inch (M4) 模拟器，提交 `0f8c40e`，254 个测试全部通过（`TEST SUCCEEDED`），README 与各阶段 summary 已把 M1、M2 离线阶段更新为「已完成真实编译与全量单测」；真机音频采集与真实讯飞接口保持「待验证」。

## 1. 需求场景与处理逻辑

### 1.1 场景

用户长时间在 iPad 上阅读双语字幕与 AI 回答，需要在不重启 App、不进入运行态控件的前提下调整文字大小：

- 所有字号调整只出现在**设置页的「显示设置」**；运行态字幕舞台（`SubtitleStageView`）不得出现任何字号控件（无 Slider / Stepper / Button / 菜单）。
- 修改后立即影响舞台与设置页预览，并通过 `UserDefaults` 持久化，下次启动继续生效。
- 之后 M3 的 `AIAnswerColumn` 必须复用同一缩放与共享样式类型，不得各自定义字号。

### 1.2 处理逻辑（逐条对应确认需求）

1. **范围与档位**
   - 默认 `1.0`；允许范围 `0.80...1.60`；步进 `0.05`。
   - 快捷档位：`紧凑 0.85`、`标准 1.0`、`大 1.25`、`特大 1.5`。
   - 显示当前缩放百分比（如 `85%`、`100%`、`125%`、`150%`）。
   - 「恢复标准字号」一键回到 `1.0`。
2. **统一 scale 作用于五类角色**
   - 英文原文（字幕）基准 `30pt`（`.medium`，`.serif`）。
   - 中文翻译（字幕）基准 `32pt`（`.semibold`，系统默认设计）。
   - 中文回答基准 `26pt`（`.medium`）。
   - English answer 基准 `25pt`（`.regular`，`.serif`，保持与英文字幕同一英文家族）。
   - 标签（`label`，如「演示模式」/未来来源标签）与状态（`status`，如「正在聆听…」/错误提示）基准 `15pt`：`max(15, 15 × scale)`，**不低于 15pt**。
   - 计算结果 `base × clamp(scale)`；所有角色共用一个 `DisplayStyle` 共享类型。
3. **持久化**
   - `UserDefaults` key：`display.fontScale`，存 `Double`。
   - 读取规则：缺失 key、非数字（如旧版字符串 `"standard"`）、非有限值（NaN/Inf）→ `1.0`；数值越界 → clamp 到 `0.80...1.60`。
   - 写入规则：先 clamp 再写入并更新可观察状态；修改后 Observing 视图立即刷新。
   - 现有 `PrivacyInfo.xcprivacy` 已声明 UserDefaults reason `CA92.1`，无需新增隐私声明；README 中「M1–M4 尚未调用 UserDefaults」需同步修正。
4. **换行、不截断、自动滚动**
   - 字幕文本不设 `lineLimit`、不使用省略号、不固定高度；使用 `.frame(maxWidth: .infinity, alignment: .leading)` + `.fixedSize(horizontal: false, vertical: true)` 自动换行增高。
   - 舞台保持 `ScrollViewReader` + 不可手动滚动；在字幕更新、条目数量变化以及**字号变化**时都滚动到底部锚点，确保放大后最新字幕仍可见。
5. **共享样式类型**
   - 新增 `JingYi/UI/Display/DisplayStyle.swift`：角色枚举、基准字号、缩放/下限计算、SwiftUI `Font` 工厂、百分比文本、快捷档位、暖纸白/墨绿配色、旧字幕透明度。
   - 临时 `SubtitleStageView` 立即接入，不再保留硬编码的 `size: 30` / `size: 32` / `15`。
   - M3 的 `AIAnswerColumn` 直接复用 `DisplayStyle.font(for: .chineseAnswer / .englishAnswer, scale:)` 与同一个 `DisplaySettingsStore.fontScale`。
6. **设置页入口（当前阶段，不提前做 M5 隐藏手势）**
   - 新建 `DisplaySettingsView` 作为设置页「显示设置」独立页面（`NavigationStack` + `Form`，`navigationTitle("显示设置")`），M5 设置首页可直接挂载。
   - M5 尚未实现，DEBUG 下通过启动参数 `-showDisplaySettings`（`ProcessInfo.processInfo.arguments.contains("-showDisplaySettings")`）在 `RootView` 直接展示 `DisplaySettingsView`；无该参数时仍展示现有 Mock 字幕舞台。Release 保持占位「静译」画面，**运行态舞台代码中不加入任何入口控件或手势**。
   - 设置页含四类文字的实时预览（英文原文 / 中文翻译 / 中文回答 / English answer，另附标签/状态小字预览），全部按当前 `store.fontScale` 渲染。
7. **测试与验证**
   - 新增纯逻辑/持久化单元测试（见 §4.6），覆盖范围 clamp、持久化 round-trip、旧配置缺字段默认值、读取越界 clamp、四类文字基准字号 × scale、标签/状态不低于 15pt、快捷档位与百分比。
   - 更新 M2 静态校验脚本（舞台不再包含硬编码字号与颜色字面量、RootView 新签名与 DEBUG 设置入口）；新增 `.comate/specs/jingyi-display-font-scale/verify_static.py`。
   - 完成后运行全部静态校验、commit + push 一次，等待 Codemagic 新构建**实际日志**确认仍 `TEST SUCCEEDED`；未拿到日志前不得声称通过。

## 2. 架构与技术方案

### 2.1 模块关系

```text
DisplaySettingsStore（@MainActor @Observable，UserDefaults key display.fontScale）
        │  fontScale (read) / setFontScale(_:) → clamp → 持久化 + 通知
        ├──────────────► SubtitleStageView（运行态：只读，无控件；DisplayStyle.font + 自动换行/滚底）
        └──────────────► DisplaySettingsView（设置页「显示设置」：Slider/档位/百分比/恢复标准/四类实时预览）
DisplayStyle（共享样式类型）
        ├─ DisplayTextRole：englishCaption / chineseCaption / chineseAnswer / englishAnswer / label / status
        ├─ baseFontSize / scaledFontSize / font(for:scale:) / percentageText / fontPresets / clampFontScale
        └─ paper / ink / olderCaptionOpacity
未来 M3：AIAnswerColumn 读取同一 DisplaySettingsStore.fontScale，调用 DisplayStyle.font(for: .chineseAnswer / .englishAnswer, scale:)
```

### 2.2 关键决策

- **统一类型命名**：`DisplayStyle`（共享样式：排版 + 配色 + 缩放规则）与 `DisplaySettingsStore`（持久化/可观察状态）分离，纯逻辑与 SwiftUI 渲染/持久化边界清晰，测试不依赖视图渲染。
- **持久化实现**：当前无 `AppConfig`/`AppConfigStore`（M5 范围），故使用 `UserDefaults` 单 key `display.fontScale`，并以可注入的 `UserDefaults` 支持测试与未来 AppConfig 迁移。旧配置缺 `display.fontScale` 字段/键时读取为 `1.0`。
- **非有限值策略**：`clampFontScale` 对 `NaN`/±Inf 返回默认 `1.0`（避免传播成非法 SwiftUI 字号）。
- **标签/状态下限**：`max(15, 15 × scale)`；`scale = 0.80/0.85/1.0` 时为 `15pt`，`scale > 1.0` 时按比例放大（如 `1.25 → 18.75pt`、`1.5 → 22.5pt`、`1.6 → 24pt`）。
- **DA 入口**：`DisplaySettingsView` 不嵌入舞台；DEBUG 仅通过启动参数切换根视图。M5 再把 `DisplaySettingsView` 放进设置首页/隐藏手势导航。
- **字体设计**：English answer 使用 `.serif` 与英文字幕保持英文家族一致；其余中文角色使用系统默认设计（`Font.Design.default`），与 docs/01 §3.5 一致。

## 3. 受影响文件

| 绝对路径 | 类型 | 内容 / 受影响符号 |
|---|---|---|
| `C:\Users\15986\ComateProjects\面试软件\JingYi\UI\Display\DisplayStyle.swift` | 新增 | `DisplayTextRole`、`DisplayFontPreset`、`DisplayStyle`（常量/快捷档位/配色/`clampFontScale`/`baseFontSize`/`scaledFontSize`/`font(for:scale:)`/`percentageText`） |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\UI\Display\DisplaySettingsStore.swift` | 新增 | `@MainActor @Observable DisplaySettingsStore`（`fontScaleKey = "display.fontScale"`、`init(defaults:)`、`setFontScale(_:)`、`resetToDefault()`、`readFontScale(from:)`） |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\UI\Settings\DisplaySettingsView.swift` | 新增 | 设置页「显示设置」：Slider 0.80–1.60 步进 0.05、百分比、四档快捷按钮、恢复标准字号、四类文字实时预览（+ 标签/状态预览） |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\UI\Runtime\SubtitleStageView.swift` | 修改 | 增加 `displaySettings: DisplaySettingsStore` 属性；`body` 读取 `displaySettings.fontScale`；`captionColumn`/`captionBlock` 改用 `DisplayStyle.font`、`DisplayStyle.paper/ink/olderCaptionOpacity`；新增 `.onChange(of: displaySettings.fontScale)` 滚底；保持无控件、自动换行不截断 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\App\RootView.swift` | 修改 | 持有 `@State displaySettings = DisplaySettingsStore()`；DEBUG 按 `-showDisplaySettings` 切换 `DisplaySettingsView(store:)` / `SubtitleStageView(model:displaySettings:)`；Release 占位改用 `DisplayStyle.paper/ink` |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\DisplaySettingsTests.swift` | 新增 | `DisplayStyleTests`（纯逻辑）+ `@MainActor DisplaySettingsStoreTests`（UserDefaults suite 注入、清理） |
| `C:\Users\15986\ComateProjects\面试软件\.comate\specs\jingyi-display-font-scale\doc.md` | 新增 | 本文件 |
| `C:\Users\15986\ComateProjects\面试软件\.comate\specs\jingyi-display-font-scale\tasks.md` | 新增 | 任务清单（doc 确认后生成） |
| `C:\Users\15986\ComateProjects\面试软件\.comate\specs\jingyi-display-font-scale\summary.md` | 新增 | 完成后总结（含静态校验、Codemagic 实际结果、未验证项） |
| `C:\Users\15986\ComateProjects\面试软件\.comate\specs\jingyi-display-font-scale\verify_static.py` | 新增 | 本功能静态校验（文件/结构/import/无声/密钥审计 + 字号常量/角色/持久化/控件边界/测试方法断言） |
| `C:\Users\15986\ComateProjects\面试软件\.comate\specs\jingyi-m2-offline-stage\verify_static.py` | 修改 | 舞台/根视图断言改为共享样式与 DEBUG 设置入口（不再要求舞台文件里出现硬编码 `size: 30/32` 与颜色字面量） |
| `C:\Users\15986\ComateProjects\面试软件\README.md` | 修改（本轮已先改状态，后续随功能补充） | 已完成 M1/M2 状态更新；功能完成后补充文件树、设置页启动参数、新测试数、静态校验与 Codemagic 结果；修正「M1–M4 尚未调用 UserDefaults」 |
| `C:\Users\15986\ComateProjects\面试软件\.comate\specs\jingyi-m2-offline-stage\summary.md`、`jingyi-m1-pure-logic\summary.md`、`jingyi-m1-rework\summary.md`、`jingyi-m1-rework-2\summary.md` | 修改（本轮已完成） | M1/M2 离线阶段状态更新为 Codemagic 真实编译与全量单测通过；真机音频/真实讯飞保持待验证 |

不修改：`JingYi-iPad-Framework-v1.2/` 规格原文与 samples、`.github/workflows/ios-test.yml`、`codemagic.yaml`、`JingYi.xcodeproj`（同步文件夹分组会自动纳入新增 Swift 文件）、M1/M2 既有纯逻辑实现。

## 4. 实现细节

### 4.1 `DisplayStyle.swift`（共享类型）

```swift
import SwiftUI

enum DisplayTextRole: String, CaseIterable, Sendable {
    case englishCaption
    case chineseCaption
    case chineseAnswer
    case englishAnswer
    case label
    case status
}

struct DisplayFontPreset: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let scale: Double
    let scaleText: String
}

enum DisplayStyle {
    static let minFontScale: Double = 0.80
    static let maxFontScale: Double = 1.60
    static let fontScaleStep: Double = 0.05
    static let defaultFontScale: Double = 1.0
    static let fontScaleRange: ClosedRange<Double> = minFontScale...maxFontScale
    static let minimumLabelFontSize: Double = 15

    static let fontPresets: [DisplayFontPreset] = [
        .init(id: "compact", title: "紧凑", scale: 0.85, scaleText: "0.85"),
        .init(id: "standard", title: "标准", scale: 1.0, scaleText: "1.0"),
        .init(id: "large", title: "大", scale: 1.25, scaleText: "1.25"),
        .init(id: "extraLarge", title: "特大", scale: 1.5, scaleText: "1.5")
    ]

    static let paper = Color(red: 0xF6 / 255.0, green: 0xF2 / 255.0, blue: 0xE9 / 255.0)
    static let ink = Color(red: 0x15 / 255.0, green: 0x23 / 255.0, blue: 0x1D / 255.0)
    static let olderCaptionOpacity: Double = 0.6

    static func clampFontScale(_ value: Double) -> Double {
        guard value.isFinite else { return defaultFontScale }
        return min(max(value, minFontScale), maxFontScale)
    }

    static func baseFontSize(for role: DisplayTextRole) -> Double {
        switch role {
        case .englishCaption: return 30
        case .chineseCaption: return 32
        case .chineseAnswer: return 26
        case .englishAnswer: return 25
        case .label, .status: return 15
        }
    }

    static func scaledFontSize(for role: DisplayTextRole, scale: Double) -> Double {
        let clamped = clampFontScale(scale)
        let scaled = baseFontSize(for: role) * clamped
        switch role {
        case .label, .status: return max(minimumLabelFontSize, scaled)
        default: return scaled
        }
    }

    static func font(for role: DisplayTextRole, scale: Double) -> Font {
        let size = CGFloat(scaledFontSize(for: role, scale: scale))
        switch role {
        case .englishCaption: return .system(size: size, weight: .medium, design: .serif)
        case .chineseCaption: return .system(size: size, weight: .semibold)
        case .chineseAnswer: return .system(size: size, weight: .medium)
        case .englishAnswer: return .system(size: size, weight: .regular, design: .serif)
        case .label: return .system(size: size, weight: .semibold)
        case .status: return .system(size: size, weight: .regular)
        }
    }

    static func percentageText(for scale: Double) -> String {
        let percent = Int((clampFontScale(scale) * 100).rounded())
        return "\(percent)%"
    }
}
```

计算示例（基准 × scale，标签/状态下限 15）：

| role | base | 0.80 | 0.85 | 1.00 | 1.25 | 1.50 | 1.60 |
|---|---|---|---|---|---|---|---|
| englishCaption | 30 | 24.0 | 25.5 | 30.0 | 37.5 | 45.0 | 48.0 |
| chineseCaption | 32 | 25.6 | 27.2 | 32.0 | 40.0 | 48.0 | 51.2 |
| chineseAnswer | 26 | 20.8 | 22.1 | 26.0 | 32.5 | 39.0 | 41.6 |
| englishAnswer | 25 | 20.0 | 21.25 | 25.0 | 31.25 | 37.5 | 40.0 |
| label / status | 15 | 15.0 | 15.0 | 15.0 | 18.75 | 22.5 | 24.0 |

### 4.2 `DisplaySettingsStore.swift`（持久化 + 可观察）

```swift
import Foundation
import Observation

@MainActor
@Observable
final class DisplaySettingsStore {
    static let fontScaleKey = "display.fontScale"

    @ObservationIgnored private let defaults: UserDefaults
    private(set) var fontScale: Double

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.fontScale = Self.readFontScale(from: defaults)
    }

    func setFontScale(_ value: Double) {
        let clamped = DisplayStyle.clampFontScale(value)
        fontScale = clamped
        defaults.set(clamped, forKey: Self.fontScaleKey)
    }

    func resetToDefault() {
        setFontScale(DisplayStyle.defaultFontScale)
    }

    /// 缺字段 / 非数字 → 1.0；数值越界 → clamp（0.80...1.60）；NaN/Inf → 1.0。
    static func readFontScale(from defaults: UserDefaults) -> Double {
        guard let raw = defaults.object(forKey: fontScaleKey) as? NSNumber else {
            return DisplayStyle.defaultFontScale
        }
        let value = raw.doubleValue
        guard value.isFinite else { return DisplayStyle.defaultFontScale }
        return DisplayStyle.clampFontScale(value)
    }
}
```

- 读取 use case：启动时 `RootView` 创建 `@State displaySettings = DisplaySettingsStore()` → 读取 `UserDefaults.standard` key `display.fontScale` → 缺省/非法/越界按上述规则。
- 写入 use case：设置页任何操作只调用 `store.setFontScale(_:)` 或 `store.resetToDefault()`。

### 4.3 `DisplaySettingsView.swift`（设置页「显示设置」）

- 结构：`@MainActor struct DisplaySettingsView: View { let store: DisplaySettingsStore }`。
- `NavigationStack { Form { ... } .navigationTitle("显示设置") }`；`Form` 背景使用 `DisplayStyle.paper`（`.scrollContentBackground(.hidden)` + `.background(DisplayStyle.paper)`）。
- Section「字幕文字大小」：
  - 当前缩放行：`Text("当前缩放")` + `Text(DisplayStyle.percentageText(for: store.fontScale)).monospacedDigit()`；
  - `Slider(value: scaleBinding, in: DisplayStyle.fontScaleRange, step: DisplayStyle.fontScaleStep)`，`scaleBinding = Binding(get: { store.fontScale }, set: { store.setFontScale($0) })`；增加 `.accessibilityLabel("字幕文字大小")` 与 `.accessibilityValue(DisplayStyle.percentageText(for: store.fontScale))`；
  - `Button("恢复标准字号") { store.resetToDefault() }`。
- Section「快捷档位」：`LazyVGrid(columns: [GridItem(.adaptive(minimum: 92))])` + `ForEach(DisplayStyle.fontPresets)`，按钮标题 `"\(preset.title) \(preset.scaleText)"`（紧凑 0.85 / 标准 1.0 / 大 1.25 / 特大 1.5），点击 `store.setFontScale(preset.scale)`；当前值等于档位时高亮（字体加粗 / tint）。
- Section「实时预览」：四类文字行 + 一行标签/状态预览，全部实时读取 `store.fontScale`：
  - 英文原文（`englishCaption`）：`Why does sleep matter for memory?`
  - 中文翻译（`chineseCaption`）：`为什么睡眠对记忆很重要？`
  - 中文回答（`chineseAnswer`）：`睡眠帮助大脑巩固记忆，并稳定情绪。`
  - English answer（`englishAnswer`）：`Sleep helps the brain consolidate memory and stabilize mood.`
  - 标签/状态：`演示模式 · 正在聆听…`（`label` / `status`，最小 15pt）。
  - 每行标题使用 `status` 小字；正文用 `DisplayStyle.font(for: role, scale: store.fontScale)` + `DisplayStyle.ink` + `.frame(maxWidth: .infinity, alignment: .leading)` + `.fixedSize(horizontal: false, vertical: true)`，不设 `lineLimit`，放大自动换行。
- **不含任何“应用到舞台”额外步骤**：`store` 是共享 `@Observable` 实例，修改即通知所有读取 `fontScale` 的视图。

### 4.4 `SubtitleStageView.swift`（接入共享样式与实时缩放）

- 属性改为：
  ```swift
  let model: SubtitleStageModel
  let displaySettings: DisplaySettingsStore
  ```
- `body` 开头 `let scale = displaySettings.fontScale`（读取即建立 Observation 依赖）；背景/文字使用 `DisplayStyle.paper` / `DisplayStyle.ink`。
- 「演示模式」：`.font(DisplayStyle.font(for: .label, scale: scale))`；底部 `runtimeNotice`：`.font(DisplayStyle.font(for: .status, scale: scale))`。
- `captionColumn(scale:)`：
  - `captionBlock(caption, isLatest: index == visible.count - 1, scale: scale)`；
  - 保留 `.scrollDisabled(true)`；
  - 保留字幕更新与数量变化滚底；新增：
    ```swift
    .onChange(of: displaySettings.fontScale) { _, _ in
        guard !visible.isEmpty else { return }
        withAnimation(.easeOut(duration: 0.12)) {
            proxy.scrollTo("caption-bottom-anchor", anchor: .bottom)
        }
    }
    ```
- `captionBlock(_:isLatest:scale:)`：
  - 英文：`.font(DisplayStyle.font(for: .englishCaption, scale: scale))`；
  - 中文（非空才显示）：`.font(DisplayStyle.font(for: .chineseCaption, scale: scale))`；
  - 两个 `Text` 均 `.frame(maxWidth: .infinity, alignment: .leading)` + `.fixedSize(horizontal: false, vertical: true)`，不设置 `lineLimit`，确保放大后自动换行、不截断；
  - `.opacity(isLatest ? 1.0 : DisplayStyle.olderCaptionOpacity)`。
- 不新增任何 `Button`/`Slider`/`Stepper`/`Toggle`/`Menu`/`TextField`/`NavigationStack`/`TabView`/`toolbar`。

### 4.5 `RootView.swift`（DEBUG 设置入口 + 共享 Store）

```swift
import Foundation
import SwiftUI

@MainActor
struct RootView: View {
    @State private var displaySettings = DisplaySettingsStore()

    #if DEBUG
    @State private var demoStageModel = SubtitleStageModel(
        engine: MockTranslationEngine(stepDelay: 0.45, simulateReconnect: true),
        isDemo: true
    )
    #endif

    var body: some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-showDisplaySettings") {
            DisplaySettingsView(store: displaySettings)
        } else {
            SubtitleStageView(model: demoStageModel, displaySettings: displaySettings)
        }
        #else
        DisplayStyle.paper
            .ignoresSafeArea()
            .overlay {
                Text("静译")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(DisplayStyle.ink)
            }
            .statusBarHidden(true)
        #endif
    }
}
```

- 仅 DEBUG 构建包含设置页与启动参数入口；Release 仍为占位画面。
- 启动参数用法（写入 README）：Xcode Scheme → Run → Arguments 添加 `-showDisplaySettings`，或 `xcrun simctl launch booted com.jingyi.ipad -showDisplaySettings`。

### 4.6 新增测试（`JingYiTests/DisplaySettingsTests.swift`）

`DisplayStyleTests`（纯逻辑，非 actor）：

1. `testFontScaleConstantsMatchConfirmedSpec`：`minFontScale == 0.80`、`maxFontScale == 1.60`、`fontScaleStep == 0.05`、`defaultFontScale == 1.0`、`minimumLabelFontSize == 15`、`fontScaleRange == 0.80...1.60`。
2. `testClampFontScaleKeepsInRangeValue`：`0.80`、`0.85`、`1.0`、`1.25`、`1.5`、`1.60` 原样返回。
3. `testClampFontScaleClampsBelowMinAndAboveMax`：`0.1 → 0.80`、`0.79 → 0.80`、`1.61 → 1.60`、`5.0 → 1.60`、`-1 → 0.80`。
4. `testClampFontScaleFallsBackToDefaultForNonFinite`：`NaN`、`+∞`、`-∞` → `1.0`。
5. `testFontPresetsMatchConfirmedQuickOptions`：4 个档位的 `title` / `scale` / `scaleText` 精确等于 紧凑 0.85 / 标准 1.0 / 大 1.25 / 特大 1.5。
6. `testPercentageTextRoundsClampedScale`：`0.85 → "85%"`、`1.0 → "100%"`、`1.25 → "125%"`、`1.5 → "150%"`、`1.6 → "160%"`、`2.0 → "160%"`、`0.1 → "80%"`。
7. `testBaseFontSizesForFourTextTypes`：`30 / 32 / 26 / 25`；`label` / `status` 基准 `15`。
8. `testScaledFontSizesForFourTextTypes`：对四个角色 × `[0.80, 0.85, 1.0, 1.25, 1.5, 1.6]` 断言 §4.1 表中全部数值（`accuracy: 0.0001`）。
9. `testLabelAndStatusFontSizesNeverBelow15`：`0.80/0.85/1.0 → 15`；`1.25 → 18.75`；`1.5 → 22.5`；`1.6 → 24`。
10. `testScaledFontSizeClampsOutOfRangeScaleFirst`：`scale 10.0` 与 `0.01` 分别按 `1.60` / `0.80` 计算（如 `englishCaption` → `48.0` / `24.0`）。

`@MainActor final class DisplaySettingsStoreTests: XCTestCase`（每个用例使用唯一 `UserDefaults(suiteName: "JingYiTests.display.\(UUID().uuidString)")`，测试结束 `removePersistentDomain`）：

11. `testPersistenceRoundTrip`：store A `setFontScale(1.25)` → `UserDefaults` 原始值 1.25 → 新建 store B（同 suite）读到 `1.25`；另验证 `0.85` round-trip。
12. `testLegacyMissingFieldDefaultsToOne`：空 suite → store 读 `1.0`；只含旧 key（`schemaVersion`、`display.theme`）无 `display.fontScale` → `1.0`；`display.fontScale` 为旧字符串 `"standard"` → `1.0`。
13. `testReadingOutOfRangePersistedValueIsClamped`：预写 `0.3` → store 读 `0.80`；预写 `9.0` → store 读 `1.60`。
14. `testSettingClampsAndPersistsClampedValue`：`setFontScale(0.2)` → `fontScale == 0.80` 且 JSON/`object` 存 0.80；`setFontScale(3.0)` → `1.60` 且持久化 1.60；`setFontScale(.nan)` → `1.0`；`resetToDefault()` → `1.0` 且持久化 1.0。

> 注：示例文本/角色映射均在测试中只验证纯数值与持久化；不启动 SwiftUI 渲染，不访问真实网络/麦克风/钥匙串。

### 4.7 静态校验更新

- 新增 `.comate/specs/jingyi-display-font-scale/verify_static.py`，包含：
  - 必需文件存在（3 个新源文件 + 测试 + Stage/Root 修改）；
  - 全仓 Swift 注释/字符串/括号结构扫描；
  - import 审计（仅 Foundation / SwiftUI / Observation / XCTest / JingYi 等既有允许列表，不引入 CoreGraphics 显式 import）；
  - 无声/密钥审计（复用既有规则：无 AVSpeechSynthesizer / AVAudioPlayer / 输出节点 / Speech / URLSession / 密钥样式字面量）；
  - `DisplayStyle` 常量/角色/基准字号/`max(minimumLabelFontSize, scaled)`/`CGFloat(size)`/`percentageText`/四档预设断言；
  - `DisplaySettingsStore` key `display.fontScale`、读取 `as? NSNumber`、缺省 1.0、读取 clamp、`defaults.set(clamped, ...)`、`resetToDefault` 断言；
  - `DisplaySettingsView` Slider 范围/步进、百分比、恢复标准、快捷档位、四类文字预览、`fixedSize` 换行断言；
  - `SubtitleStageView`：禁止交互控件列表（Button/TextField/SecureField/NavigationStack/TabView/Slider(/Stepper(/Toggle(/Link(/Menu/toolbar）、无 `lineLimit`、无硬编码 `size: 30` / `size: 32`、使用 `DisplayStyle.font` + `onChange(of: displaySettings.fontScale)`；
  - `RootView`：DEBUG `-showDisplaySettings` → `DisplaySettingsView`、默认 → `SubtitleStageView(model: demoStageModel, displaySettings: displaySettings)`、Release 占位保留；
  - 新测试方法存在性与全仓测试方法数量（≥ 266）。
- 修改 `.comate/specs/jingyi-m2-offline-stage/verify_static.py`：
  - 舞台断言改为共享样式接入 + 无控件 + `DisplayStyle` 配色/字号令牌；
  - `RootView` 断言更新为共享 `displaySettings` 新签名与 DEBUG 设置页入口。
- 保持 M0 / M1 / M1-rework 脚本全部通过（M0 的 RootView 无控件断言仍成立：设置页控件在独立文件）。

## 5. 边界条件与异常处理

- **读取**：`display.fontScale` 缺失、类型非数字（`"standard"`、字典/数组等）→ `1.0`；`NaN`/`±Inf` → `1.0`；`< 0.80` → `0.80`；`> 1.60` → `1.60`。
- **写入**：任何入口（Slider、档位、重置、外部调用）先 `clampFontScale`；`NaN`/Inf 写为 `1.0`；`resetToDefault` 写入 `1.0`。
- **Slider 步进**：`Slider(value:in:step:)` 使用 `0.80...1.60` 与 `0.05`；百分比显示使用取整（`85%`、`125%` 等），避免浮点尾数出现 `84.999%`。
- **标签/状态下限**：`scale < 1.0` 时保持 15pt（不随缩小变小）；`scale > 1.0` 时缩放；1.6 时最大 24pt。
- **换行与不截断**：所有正文 Text 不设 `lineLimit`、固定宽度可变高度（`fixedSize(horizontal: false, vertical: true)`）；`ScrollView` 内容自然增高。
- **自动滚底**：字幕更新、条目增减、字号变化都调用 `scrollTo("caption-bottom-anchor", anchor: .bottom)`；无字幕时不执行动画；保留 `.scrollDisabled(true)`（运行态不允许手动滚动）。
- **运行态无控件**：`SubtitleStageView` 不出现任何 Slider/Stepper/Button/菜单/输入；`-showDisplaySettings` 只在 DEBUG；Release 不含设置入口。
- **共享 store 生命周期**：`RootView` 以 `@State` 持有 `DisplaySettingsStore` 并在 DEBUG 同一实例传给舞台与设置页；M5 应用模型复用同一实例，避免多个 store 不同步。
- **持久化失败/旧数据**：`UserDefaults` 不可写时不崩溃（内存中的 `fontScale` 仍更新）；旧配置被新写入覆盖为合法数值。
- **不影响既有行为**：字幕业务模型/engine/assembler/wire 不改；M1/M2 既有测试不改（除 M2 静态脚本断言适配）；运行态无网络/音频/密钥新增代码。
- **M3 复用契约**：后续 `AIAnswerColumn` 必须只通过 `DisplaySettingsStore` 读取 scale、通过 `DisplayStyle.font(for: .chineseAnswer / .englishAnswer, scale:)` 取字体；不得再硬编码 26/25 或另建缩放。

## 6. 数据流路径

1. **启动读取**：`JingYiApp` → `RootView` 初始化 `@State displaySettings = DisplaySettingsStore()` → `readFontScale(from: .standard)` → key `display.fontScale` 缺失/非法/越界处理 → `fontScale`（默认 1.0）→ 舞台/设置页读取。
2. **设置修改**：设置页 `Slider` 拖到 1.25 / 点击「大 1.25」/「恢复标准字号」→ `store.setFontScale(_:)` → `DisplayStyle.clampFontScale` → `fontScale` 更新（Observation 通知）→ `UserDefaults.set(clamped, forKey: "display.fontScale")`；设置页四类预览因读取同一 `fontScale` 立即重绘。
3. **舞台应用**：`SubtitleStageView.body` 读取 `displaySettings.fontScale` → `DisplayStyle.font(for:scale:)` 计算英文 30 / 中文 32 / 标签 15 的实际字号 → SwiftUI 重排文字（自动换行、无截断）→ 触发 `.onChange(of: displaySettings.fontScale)` 自动滚到底部。
4. **跨启动**：下次启动从 `UserDefaults` 读回同一数值并 clamp，舞台直接以该比例渲染。
5. **M3 预期路径**：`AIAnswerColumn` 读取同一 `DisplaySettingsStore.fontScale` → `DisplayStyle.font(for: .chineseAnswer / .englishAnswer, scale:)` → 中文回答 26pt × scale / English answer 25pt × scale；来源标签与状态使用 `label`/`status`（≥15pt）。

## 7. 验证计划（完成标准）

1. 编码完成后运行：
   - `python .comate/specs/jingyi-display-font-scale/verify_static.py`（新增）；
   - `python .comate/specs/jingyi-m2-offline-stage/verify_static.py`（更新后）；
   - `python .comate/specs/jingyi-m1-rework/verify_static.py`；
   - `python .comate/specs/jingyi-m1-pure-logic/verify_static.py`；
   - `python .comate/specs/jingyi-m0-skeleton/verify_static.py`。
   全部 0 失败；记录实际通过项数与测试方法总数（预期 254 + 14 = 268）。
2. 更新 README（文件树、设置页入口说明、验证矩阵、新测试数、UserDefaults 说明）与 `.comate/specs/jingyi-display-font-scale/summary.md`。
3. `git add` + `commit` + `push` 一次；不修改 workflow / codemagic.yaml；不轮询。
4. 等待并读取 Codemagic 新构建**实际日志**：确认 `TEST SUCCEEDED` 且测试总数（268）全部通过后，才在 summary/README 写入真实结果；未获得日志前明确标注「Codemagic 新构建结果待验证」。
5. 保持未验证项：真机音频采集、真实讯飞接口、设置页/舞台的模拟器人工视觉验收、M3 及以后未开始。

## 8. 待确认的小决策（如无异议按此实现）

1. **DEBUG 设置页入口**：`RootView` 在 DEBUG 通过启动参数 `-showDisplaySettings` 进入 `DisplaySettingsView`；M5 再接入设置首页/隐藏手势。运行态舞台不加入任何入口或手势。
2. **English answer 字体设计**：使用 `.serif`（与英文字幕一致），中文回答用默认设计。
3. **标签/状态拆成两个角色**：`label`（15pt semibold，用于「演示模式」/来源标签）与 `status`（15pt regular，用于连接/错误状态），两者均按 `max(15, 15 × scale)` 缩放。
4. **百分比格式**：`Int((clampedScale * 100).rounded())` + `%`；快捷按钮文本为「紧凑 0.85 / 标准 1.0 / 大 1.25 / 特大 1.5」。

## 9. 预期结果

- 设置页「显示设置」可调 0.80–1.60（0.05 步进），四档快捷、百分比、恢复标准字号均可即时预览四类文字；越界/旧配置/缺失值均安全回退或 clamp。
- `SubtitleStageView` 无任何字号控件，字幕与标签/状态随共享 scale 缩放，放大自动换行不截断，并继续自动滚动到底部。
- M3 可直接复用 `DisplayStyle` 与 `DisplaySettingsStore`，无需再定义字号。
- 新增 14 个测试；静态校验全绿；提交推送后以 Codemagic 实际日志确认 `TEST SUCCEEDED`（未取得前如实标注待验证）。
