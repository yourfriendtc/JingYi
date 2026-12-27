# 静译 iPad · M0 工程骨架与规格踏勘（jingyi-m0-skeleton）

日期：2026-12-27
范围：仅 M0。**不写业务代码**，不接入讯飞 / DeepSeek，不创建 Domain/Audio/AI/Knowledge 等业务模块。
输入依据：`JingYi-iPad-Framework-v1.1/JingYi-iPad-Framework/` 下 README.md、docs/01–06、samples 与 COMBATE_PROMPT.md。

## 1. 需求场景与处理逻辑

本轮要交付的 M0 内容：

1. 完整阅读全部规格文档与样例，输出需求/架构摘要（≤10 行）、歧义/冲突/待确认项、当前环境情况、M0→M6 分阶段计划。
2. 建立可被 Xcode 16+ 直接打开的工程骨架：
   - `JingYi.xcodeproj`；
   - App target `JingYi`（仅 iPad：`TARGETED_DEVICE_FAMILY = 2`，Deployment Target iPadOS 17.0，Swift 5 语言模式，零第三方依赖）；
   - 单元测试 target `JingYiTests`（host app 为 `JingYi.app`）；
   - 共享 scheme `JingYi`（可直接 `xcodebuild -scheme JingYi build/test`）；
   - M0 占位 App 入口、占位根视图、冒烟测试；
   - `Assets.xcassets`（AppIcon / AccentColor）、`PrivacyInfo.xcprivacy`；
   - 根目录 `README.md`（环境、构建/测试命令、M0 验证状态、待验证清单）。
3. 当前环境为 Windows 11（无 Xcode / Swift / 模拟器），**不声称构建或测试通过**；只做静态校验（plist/XML/JSON/pbxproj 引用完整性/资源文件头），并给出在 Mac 上的验证命令。
4. 完成后停下，等待用户确认后再开始 M1。

## 2. 架构与技术方案

### 2.1 工程目录（本轮新建）

```text
面试软件/
├─ JingYi.xcodeproj/
│  ├─ project.pbxproj
│  ├─ project.xcworkspace/contents.xcworkspacedata
│  └─ xcshareddata/xcschemes/JingYi.xcscheme
├─ JingYi/
│  ├─ App/
│  │  ├─ JingYiApp.swift              # @main 占位入口（M1 起接入 AppModel）
│  │  └─ RootView.swift               # 占位根视图（M1 起改为 setup / runtime 双根视图）
│  └─ Resources/
│     ├─ Assets.xcassets/
│     │  ├─ Contents.json
│     │  ├─ AccentColor.colorset/Contents.json
│     │  └─ AppIcon.appiconset/Contents.json + AppIcon-1024.png
│     └─ PrivacyInfo.xcprivacy
├─ JingYiTests/
│  └─ JingYiSkeletonTests.swift       # M0 冒烟测试（bundle id / 麦克风文案 / 模块可链接）
├─ .gitignore
├─ README.md
└─ .comate/specs/jingyi-m0-skeleton/  # 本规格、任务、验证脚本与总结
```

后续里程碑按 docs/02 的建议目录在 `JingYi/` 下增量添加 `Domain/ Audio/ Engines/ AI/ Session/ Knowledge/ Persistence/ UI/`；`JingYiTests/` 下按 docs/02 添加各单测与 `Fixtures/`。

### 2.2 关键技术决定

| 决定 | 选择 | 理由 |
|---|---|---|
| pbxproj 格式 | `objectVersion = 77` + `PBXFileSystemSynchronizedRootGroup` | Xcode 16+ 原生同步文件夹分组；M1–M6 新增源文件自动进入 target，避免手工维护 pbxproj 模块清单 |
| Info.plist | `GENERATE_INFOPLIST_FILE = YES` + `INFOPLIST_KEY_*` | 不手写 Info.plist 文件；避免同步分组误把 Info.plist 当资源打包 |
| Bundle ID | `com.jingyi.ipad`（测试 target：`com.jingyi.ipad.tests`） | 与 docs/02 §9.1 Keychain service `com.jingyi.ipad` 对齐 |
| 显示名 | `静译` | 产品名；`CFBundleName` 保持 `JingYi` |
| 全屏 | `UIRequiresFullScreen = YES` | 运行态全屏锁定；代价是禁用 Split View（需在 README 写明）。若用户希望支持 Split View，可改为 NO |
| 屏幕方向 | Portrait / LandscapeLeft / LandscapeRight（无 UpsideDown） | 与 docs/01、docs/02 §10 一致，横屏为主、竖屏可用 |
| 后台模式 | 不写 `UIBackgroundModes` | 不做后台常驻 / 后台音频 |
| 麦克风文案 | `INFOPLIST_KEY_NSMicrophoneUsageDescription` 使用 docs/02 §10 指定中文文案 | 仅请求麦克风；不使用 Speech 框架，不写 `NSSpeechRecognitionUsageDescription` |
| 依赖 | 仅系统框架，无 Package 引用、无 `Package.resolved` | 硬性约束：零第三方依赖 |
| 密钥/凭证 | 工程内不出现任何真实或示例性密钥 | docs/03 §5；真实值由用户在设置页录入并进 Keychain（M5） |
| 测试宿主 | `TEST_HOST = $(BUILT_PRODUCTS_DIR)/JingYi.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/JingYi` | 单元测试可 `@testable import JingYi`，测试运行于 iPad 模拟器 |
| 系统 UI 隐藏（运行态） | 本轮占位视图仅用 `.statusBarHidden(true)` 验证 API；完整全屏隐藏（`.persistentSystemOverlays`、idle timer 等）在 M5 | 本轮不实现运行态逻辑 |
| App 图标 | 用 Python 生成 1024×1024 PNG（暖纸白底 + 墨绿字幕条），single-size iOS universal AppIcon | 骨架即可通过 Asset Catalog 编译；M6 可替换正式图标 |

### 2.3 对规格的遵守

- 只做 iPad：`TARGETED_DEVICE_FAMILY = 2`，`SUPPORTS_MACCATALYST = NO`，无 iPhone target、无 Catalyst、无 visionOS。
- Swift 5 语言模式：`SWIFT_VERSION = 5.0`；Xcode 16+。
- 不出现任何音频输出符号（`AVSpeechSynthesizer` / `AVAudioPlayer` / output node 写入）；骨架仅 `import SwiftUI`。
- Mock 仅 DEBUG/测试：本轮不引入任何 Mock 或业务协议。
- 不修改文档约定的核心规则（字幕管线、队列、混合检索、标签解析、运行态约束）。

## 3. 受影响文件

均为**新建**，本轮无既有源码可改。

| 绝对路径 | 修改类型 | 说明 |
|---|---|---|
| `C:\Users\15986\ComateProjects\面试软件\JingYi.xcodeproj\project.pbxproj` | 新建 | 工程对象、两个 target、同步分组、构建配置 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi.xcodeproj\project.xcworkspace\contents.xcworkspacedata` | 新建 | workspace 元数据 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi.xcodeproj\xcshareddata\xcschemes\JingYi.xcscheme` | 新建 | 共享 scheme（build/test/run） |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\App\JingYiApp.swift` | 新建 | `@main` 占位入口 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\App\RootView.swift` | 新建 | 占位根视图（暖纸白底 + 纯文字，无控件） |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\Resources\Assets.xcassets\...` | 新建 | AppIcon（含 1024 PNG）、AccentColor、根 Contents.json |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\Resources\PrivacyInfo.xcprivacy` | 新建 | 隐私清单（无跟踪、无收集；声明 UserDefaults reason `CA92.1`，M5 配置存储使用） |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\JingYiSkeletonTests.swift` | 新建 | M0 冒烟测试（3 条） |
| `C:\Users\15986\ComateProjects\面试软件\.gitignore` | 新建 | 忽略 DerivedData / xcuserdata / 构建产物 |
| `C:\Users\15986\ComateProjects\面试软件\README.md` | 新建 | 项目说明、Mac 验证命令、M0 状态与待验证清单 |
| `C:\Users\15986\ComateProjects\面试软件\.comate\specs\jingyi-m0-skeleton\*` | 新建 | SDD 产物（doc.md / tasks.md / summary.md / verify_static.py） |

## 4. 实施细节

### 4.1 pbxproj 对象清单

| UUID | 对象 | 说明 |
|---|---|---|
| `A10000000000000000000001` | PBXProject | rootObject，`preferredProjectObjectVersion = 77` |
| `A10000000000000000000002` / `...03` | PBXGroup | 主分组 / Products 分组 |
| `A10000000000000000000004` / `...05` | PBXFileReference | `JingYi.app` / `JingYiTests.xctest`（BUILT_PRODUCTS_DIR） |
| `A10000000000000000000006` / `...07` | PBXFileSystemSynchronizedRootGroup | `JingYi/` / `JingYiTests/` |
| `A10000000000000000000008` | PBXNativeTarget | `JingYi`（`com.apple.product-type.application`） |
| `A10000000000000000000009` | PBXNativeTarget | `JingYiTests`（`com.apple.product-type.bundle.unit-test`），依赖 App target |
| `...0A`–`...0F` | Build phases | 两个 target 的 Sources / Frameworks / Resources（files 为空，文件由同步分组提供） |
| `...10` / `...11` | ContainerItemProxy / TargetDependency | 测试 target → App target |
| `...12`–`...14` | Project config list | Debug / Release |
| `...15`–`...17` | App config list | Debug / Release |
| `...18`–`...1A` | Test config list | Debug / Release |

### 4.2 关键 Build Settings

Project 级（Debug/Release 共用）：`IPHONEOS_DEPLOYMENT_TARGET = 17.0`、`SDKROOT = iphoneos`、`SWIFT_VERSION = 5.0`、`ENABLE_USER_SCRIPT_SANDBOXING = YES`、`GCC_C_LANGUAGE_STANDARD = gnu17`、`CLANG_CXX_LANGUAGE_STANDARD = gnu++20`，Debug 有 `ENABLE_TESTABILITY = YES`、`SWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG $(inherited)`、`SWIFT_OPTIMIZATION_LEVEL = -Onone`；Release 有 `SWIFT_COMPILATION_MODE = wholemodule`、`VALIDATE_PRODUCT = YES`。

App target 级（Debug/Release 共用）：

```text
ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;
ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor;
CODE_SIGN_STYLE = Automatic;
CURRENT_PROJECT_VERSION = 1;
ENABLE_PREVIEWS = YES;
GENERATE_INFOPLIST_FILE = YES;
INFOPLIST_KEY_CFBundleDisplayName = "静译";
INFOPLIST_KEY_NSMicrophoneUsageDescription = "静译需要使用麦克风，将英文讲话实时转为屏幕字幕。不会保存录音，也不会播放声音。";
INFOPLIST_KEY_UIApplicationSceneManifest_Generation = YES;
INFOPLIST_KEY_UIApplicationSupportsIndirectInputEvents = YES;
INFOPLIST_KEY_UILaunchScreen_Generation = YES;
INFOPLIST_KEY_UIRequiresFullScreen = YES;
INFOPLIST_KEY_UISupportedInterfaceOrientations = "UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight";
INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad = "UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight";
MARKETING_VERSION = 1.0;
PRODUCT_BUNDLE_IDENTIFIER = com.jingyi.ipad;
PRODUCT_NAME = "$(TARGET_NAME)";
SUPPORTED_PLATFORMS = "iphoneos iphonesimulator";
SUPPORTS_MACCATALYST = NO;
SWIFT_VERSION = 5.0;
TARGETED_DEVICE_FAMILY = 2;
```

Test target 级（Debug/Release 共用）：

```text
BUNDLE_LOADER = "$(TEST_HOST)";
CODE_SIGN_STYLE = Automatic;
CURRENT_PROJECT_VERSION = 1;
GENERATE_INFOPLIST_FILE = YES;
IPHONEOS_DEPLOYMENT_TARGET = 17.0;
MARKETING_VERSION = 1.0;
PRODUCT_BUNDLE_IDENTIFIER = com.jingyi.ipad.tests;
PRODUCT_NAME = "$(TARGET_NAME)";
SUPPORTED_PLATFORMS = "iphoneos iphonesimulator";
SWIFT_VERSION = 5.0;
TARGETED_DEVICE_FAMILY = 2;
TEST_HOST = "$(BUILT_PRODUCTS_DIR)/JingYi.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/JingYi";
```

### 4.3 占位源码

`JingYiApp.swift`：

```swift
import SwiftUI

@main
struct JingYiApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}
```

`RootView.swift`：

```swift
import SwiftUI

/// M0 占位根视图。M1 起替换为 AppModel 驱动的 setup / runtime 双根视图。
struct RootView: View {
    var body: some View {
        Color(red: 0xF6 / 255.0, green: 0xF2 / 255.0, blue: 0xE9 / 255.0)
            .ignoresSafeArea()
            .overlay {
                Text("静译")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(Color(red: 0x15 / 255.0, green: 0x23 / 255.0, blue: 0x1D / 255.0))
            }
            .statusBarHidden(true)
    }
}
```

`JingYiSkeletonTests.swift`（3 条冒烟测试，不含业务逻辑）：

```swift
import XCTest
@testable import JingYi

final class JingYiSkeletonTests: XCTestCase {
    func testBundleIdentifierMatchesKeychainService() {
        XCTAssertEqual(Bundle.main.bundleIdentifier, "com.jingyi.ipad")
    }

    func testMicrophoneUsageDescriptionIsPresent() {
        let value = Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") as? String
        XCTAssertNotNil(value)
        XCTAssertFalse((value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    func testAppModuleIsLinkable() {
        XCTAssertEqual(String(describing: JingYiApp.self), "JingYiApp")
    }
}
```

### 4.4 PrivacyInfo.xcprivacy

- `NSPrivacyTracking = false`、`NSPrivacyTrackingDomains = []`、`NSPrivacyCollectedDataTypes = []`；
- `NSPrivacyAccessedAPITypes` 声明 `NSPrivacyAccessedAPICategoryUserDefaults`，reason `CA92.1`（`AppConfigStore` 在 M5 使用 UserDefaults；不声明未用到的其他 API）。

### 4.5 资源

- `AppIcon.appiconset`：single-size iOS universal 1024×1024，`AppIcon-1024.png` 由脚本生成（暖纸白 `#F6F2E9` 底 + 墨绿 `#15231D` 字幕条）。
- `AccentColor.colorset`：universal 空颜色定义（使用系统默认），仅满足工程设置引用。

### 4.6 静态验证脚本（`.comate/specs/jingyi-m0-skeleton/verify_static.py`）

Windows 环境可执行的检查：

1. 必需文件存在性；
2. `PrivacyInfo.xcprivacy` 用 `plistlib` 解析并校验字段；
3. 所有 `Contents.json` 用 `json` 解析；AppIcon 文件名存在；PNG 头签名为 `\x89PNG` 且 IHDR 宽高 = 1024×1024；
4. `JingYi.xcscheme` 与 `contents.xcworkspacedata` 用 XML 解析；scheme 中的 target UUID 在 pbxproj 中已定义；
5. `project.pbxproj`：
   - 去除注释和字符串后检查 `{}` / `()` 配对；
   - 对象定义 UUID 去重；所有被引用的 24 位十六进制 UUID 均有定义；
   - 断言关键设置存在：`objectVersion = 77`、`TARGETED_DEVICE_FAMILY = 2`（两 target）、`IPHONEOS_DEPLOYMENT_TARGET = 17.0`、`SWIFT_VERSION = 5.0`、`SUPPORTS_MACCATALYST = NO`、麦克风文案、无 `PBXBuildFile`/Package 引用、无 `UIBackgroundModes`、无 `NSSpeechRecognitionUsageDescription`；
   - 断言 `fileSystemSynchronizedGroups` 引用 `JingYi` / `JingYiTests` 分组；
6. 源码审计：骨架源文件不含 `AVSpeechSynthesizer`、`AVAudioPlayer`、`AVAudioEngine`、`import Alamofire` 等符号/第三方 import；不含疑似密钥字符串。

该脚本只能证明文件结构与配置自洽，**不能替代 Xcode 编译**。

## 5. 边界条件与异常处理

- **Windows 无 Xcode**：本轮无法编译与运行 XCTest；所有构建/测试状态标记为「未运行/未验证」，并在 README 与总结中写明。
- **Xcode 版本**：`objectVersion = 77` 与同步分组需要 Xcode 16+；低于 16 无法打开/构建，属于规格要求（Xcode 16+）。
- **签名**：无 `DEVELOPMENT_TEAM`；模拟器无需签名，真机需用户在 Xcode 中选自己的 Team。
- **AppIcon 未提供各尺寸**：使用 single-size iOS universal 1024 由 Asset Catalog 自动派生；若用户 Xcode 版本要求完整 iPad 尺寸集合，编译会给出 warning，可在 M6 补齐或改用脚本生成多尺寸。
- **UIRequiresFullScreen**：锁定全屏、禁用 Split View；与 docs/01「Split View 可做最简自适应」存在取舍，已在决策中记录，README 说明，待用户确认。
- **隐私清单**：UserDefaults 声明为 M5 预留，M1–M4 未实际调用；若严格按「不声明未用 API」执行，可在 M5 再补（不影响编译）。
- **编码**：pbxproj 为 UTF-8（无 BOM），声明 `// !$*UTF8*$!`；中文仅出现在显示名与麦克风文案中。
- **密钥/隐私**：本轮不生成任何密钥、不含真实 sid、不包含私人录音；测试只校验配置存在性。

## 6. 数据流

M0 无业务数据流。静态校验流：

```text
Skeleton files ──► verify_static.py
                    ├─ plistlib  ──► PrivacyInfo.xcprivacy
                    ├─ json      ──► Assets Contents.json
                    ├─ PNG IHDR  ──► AppIcon-1024.png
                    ├─ ElementTree ─► xcscheme / workspace
                    └─ 文本检查 ──► project.pbxproj（UUID 引用、构建配置、无第三方依赖）
```

## 7. 预期结果（M0 通过门）

- 上述文件全部创建；`verify_static.py` 全部检查通过（在 Windows 上实际运行并记录输出）。
- 在 Mac + Xcode 16+ 上预期可执行（尚未运行，需用户验证）：

```bash
xcodebuild -project JingYi.xcodeproj -list
xcodebuild -project JingYi.xcodeproj -scheme JingYi -destination 'generic/platform=iOS Simulator' build
xcodebuild -project JingYi.xcodeproj -scheme JingYi -destination 'platform=iOS Simulator,name=<iPad 模拟器名称>' test
```

- 通过门（docs/06）：Mac 上 `xcodebuild build` 成功、`JingYiTests` 3 条冒烟测试通过；未验证前不得宣称通过。
- 本轮结束即停下，等待确认进入 M1。

## 8. 风险与待确认项

| 编号 | 类型 | 内容 | 处理 |
|---|---|---|---|
| R1 | 待验证（外部协议） | 讯飞同声传译 V1：英→中方向的 `ist.language/accent/domain`、`streamtrans.from/to`、`tts` 是否必传、`serviceId`/endpoint、响应 JSON 细节（`pgs/rg`、`src/dst/is_final`、`ls`、`sub_end`）、最大连接时长 | 当前无凭证/无 Mac，全部标 `待验证`；M2 前用真实凭证 spike 后固化到 `XunfeiWireModels` 配置 + 脱敏 fixture；不照抄公开示例 |
| R2 | 待验证（外部协议） | 讯飞识别 final 与翻译 final 到达不同步时的对齐窗口（100–300ms）与节拍 | M2 用真 fixture 测试 `XunfeiResultAssembler` 后确定；不配对半句英文 + 整句中文 |
| R3 | 规格缺口 | docs/04 §9.2 场景 4「备课只答一半」在 sample 中实际 `bio-q12` 已同时覆盖 mitosis 与 meiosis，无法稳定触发 `mixed` | 建议 M4 新增一个 half-covered 测试问题/夹具（不改产品规则），或验收时用自定义数据；需确认 |
| R4 | 需用户确认 | `UIRequiresFullScreen = YES` 锁定全屏会禁用 Split View；docs/01 提到「Split View 可做最简自适应」 | 本轮先设为 YES 并在 README 说明；如需 Split View 可改 NO |
| R5 | 需用户确认 | 切后台时正在 streaming 的回答如何处理（docs/02 交由 pipeline 决定） | 计划（M3）：取消未开始任务；当前流式任务取消并保留已显示内容、标 `.cancelled`；回前台不补发旧 pending。如希望保留流式完成可调整 |
| R6 | 外部依赖风险 | 若讯飞控制台未提供「同声传译」，只有实时转写 + 翻译 | 按 docs/03 §2.1 停下告知需求方，不私自改成 DeepSeek 翻译 partial |
| R7 | 环境风险 | 本机无 macOS/Xcode，pbxproj 为手工编写，可能存在 Xcode 兼容细节差异 | 提供静态校验 + Mac 验证命令；M0 通过门以用户 Mac 上 `xcodebuild` 结果为准 |
| R8 | 低风险 | 重装/迁移后 Keychain 可能残留旧值而 `setupCompleted` 丢失 | M5 设置页重新录入即覆盖；如需启动时显式清空入口，待确认 |

### 待确认事项（需用户答复的 3 项）

1. R4：`UIRequiresFullScreen = YES`（禁用 Split View）是否接受？默认：接受。
2. R3：mixed 验收是否允许新增 half-covered 测试夹具/问题？默认：允许，不改文档规则。
3. R5：切后台时取消进行中的 LLM 流式回答是否接受？默认：接受（保留已显示部分）。

### 技术决策（无需逐项确认，已按最佳实践选择）

- Bundle ID `com.jingyi.ipad`；显示名 `静译`；工程名 `JingYi`；共享 scheme `JingYi`。
- Xcode 16 同步文件夹分组（objectVersion 77）。
- 构建配置默认 `TARGETED_DEVICE_FAMILY = 2`、`IPHONEOS_DEPLOYMENT_TARGET = 17.0`、`SWIFT_VERSION = 5.0`。

## 9. M0→M6 实施计划

| 里程碑 | 内容 | 关键通过门 |
|---|---|---|
| **M0（本轮）** | 读文档、摘要/风险/计划、Xcode 工程骨架 + 空测试、静态校验、README | 文件齐全、静态校验通过；Mac 上 `xcodebuild build` / 空测试（待用户验证） |
| **M1** | Domain 模型；QuestionDetector、ParagraphAggregator（可注入时间）、AnswerTagParser（逐字符）、SSEDecoder、URL 归一化、XunfeiAuth、XunfeiResultAssembler（脱敏 fixture）、KnowledgeImporter schema/Markdown chunker、AnswerPromptBuilder；全部单测 | 全部纯逻辑单测在模拟器无网络通过 |
| **M2** | AudioCaptureService（16kHz PCM16 40ms 分块、中断/路由处理）、XunfeiTranslationEngine、MockTranslationEngine、临时字幕舞台；讯飞真实接口 spike（需密钥） | 有凭证：真实英文音频 → 英/中字幕；无凭证：Mock + 签名/解析 fixture 单测通过；待验证项更新 |
| **M3** | ParagraphAggregator 接入、AnswerJobQueue/AnswerPipeline、LLMClient + SSEDecoder 接入、MockLLMClient、AIAnswerColumn 流式 UI | 问句立即 / 陈述 2.2s / 队优先 / 单 worker / 失败不阻塞字幕的 Mock 测试；DeepSeek 测试连接（需密钥） |
| **M4** | KnowledgeStore/Importer/Chunker/BM25Index/SemanticIndex/PreparedRetriever、prompt 候选组装、source 校验与三种标签、设置页导入/快速添加/测试检索 | sample JSON 解析与 `bio-q12` 检索命中；source 降级测试；真实端到端 8 场景（需密钥） |
| **M5** | 完整设置向导、Keychain、配置持久化、权限流程、自动进入运行态、全屏与隐藏系统 UI、屏幕常亮、前后台/中断恢复、隐藏四指手势、错误分类与重试、DEBUG 演示模式 | 冷启动零点击自动运行；运行态 UI 审计；无声 grep 审计；前后台循环测试 |
| **M6** | 完善 README、隐私清单、App 图标、验证记录矩阵、真机验收套件、修复问题 | docs/06 §3.1–3.6 逐项记录（可标未验证）；不谎报；测试方案全部通过 |
