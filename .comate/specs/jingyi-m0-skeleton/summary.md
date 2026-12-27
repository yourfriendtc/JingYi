# 静译 iPad · M0 交付总结（jingyi-m0-skeleton）

日期：2026-12-27
里程碑：M0（规格踏勘 + 工程骨架）——已完成，等待用户确认后进入 M1。
结论：**工程骨架文件已创建，Windows 上静态校验 50/50 通过；Xcode 构建与单元测试未运行，标为「待验证」。**

## 1. 本轮完成内容

1. 通读 README.md、docs/01–06、samples、COMBATE_PROMPT.md，整理：
   - 需求/架构 10 行摘要；
   - 风险与待确认项 R1–R8（含讯飞协议待验证、mixed 夹具缺口、UIRequiresFullScreen、切后台流式处理）；
   - 当前环境情况；
   - M0→M6 计划（doc.md §9）。
2. 创建 Xcode 工程 `JingYi.xcodeproj`：
   - App target `JingYi`：仅 iPad（`TARGETED_DEVICE_FAMILY = 2`，`SUPPORTS_MACCATALYST = NO`）、iPadOS 17.0、Swift 5、零第三方依赖；
   - 测试 target `JingYiTests`：host app = `JingYi.app`，可 `@testable import JingYi`；
   - 共享 scheme `JingYi`（Build / Test / Run，`TestAction` 包含 `JingYiTests`）；
   - `objectVersion = 77` + `PBXFileSystemSynchronizedRootGroup`（Xcode 16+ 同步文件夹，后续新文件自动入 target）；
   - 生成的 Info.plist 配置：显示名「静译」、麦克风用途文案、Portrait/LandscapeLeft/LandscapeRight、`UIRequiresFullScreen = YES`、无 `UIBackgroundModes`、无 `NSSpeechRecognitionUsageDescription`。
3. M0 占位源码（无业务逻辑）：
   - `JingYi/App/JingYiApp.swift`（`@main`，`WindowGroup { RootView() }`）；
   - `JingYi/App/RootView.swift`（暖纸白背景 + 居中「静译」，无控件、无音频符号，`.statusBarHidden(true)`）；
   - `JingYiTests/JingYiSkeletonTests.swift`（3 条冒烟测试：bundle id、麦克风用途文案、模块可链接）。
4. 资源与隐私：
   - `Assets.xcassets`（根 Contents.json、AccentColor、AppIcon.appiconset + 1024×1024 PNG，由 `make_icon.py` 生成，5266 字节）；
   - `PrivacyInfo.xcprivacy`（无跟踪、无收集；声明 UserDefaults reason `CA92.1`，M5 `AppConfigStore` 使用）。
5. 工程外围：`.gitignore`、根目录 `README.md`（含 Mac 验证命令、状态矩阵、风险清单、已知限制）。
6. SDD 产物：`doc.md`、`tasks.md`、`summary.md`、`verify_static.py`、`make_icon.py`。

## 2. 实际文件树（本轮新建）

```text
面试软件/
├─ .comate/specs/jingyi-m0-skeleton/
│  ├─ doc.md
│  ├─ tasks.md
│  ├─ summary.md
│  ├─ verify_static.py
│  └─ make_icon.py
├─ .gitignore
├─ README.md
├─ JingYi.xcodeproj/
│  ├─ project.pbxproj
│  ├─ project.xcworkspace/contents.xcworkspacedata
│  └─ xcshareddata/xcschemes/JingYi.xcscheme
├─ JingYi/
│  ├─ App/
│  │  ├─ JingYiApp.swift
│  │  └─ RootView.swift
│  └─ Resources/
│     ├─ Assets.xcassets/
│     │  ├─ Contents.json
│     │  ├─ AccentColor.colorset/Contents.json
│     │  └─ AppIcon.appiconset/Contents.json
│     │     └─ AppIcon-1024.png
│     └─ PrivacyInfo.xcprivacy
├─ JingYiTests/
│  └─ JingYiSkeletonTests.swift
└─ JingYi-iPad-Framework-v1.1/   # 原始规格文档，未修改
```

## 3. 实际运行的命令与结果

### 3.1 环境检查（已验证）

| 检查 | 结果 |
|---|---|
| `xcodebuild` | MISSING |
| `xcrun` | MISSING |
| `swift` / `swiftc` | MISSING |
| Python | Python 3.13.17 可用 |
| OS | Windows NT 10.0.26300.0（Windows 11） |
| 讯飞 / DeepSeek 凭证 | 无；仓库内无任何密钥 |

### 3.2 图标生成（已验证）

命令：`python .comate/specs/jingyi-m0-skeleton/make_icon.py`
结果：`wrote .../AppIcon-1024.png (5266 bytes)`，退出码 0。

### 3.3 静态校验（已验证）

命令：`python .comate/specs/jingyi-m0-skeleton/verify_static.py`
结果：**50 passed, 0 failed**，退出码 0。校验内容包括：

- 必需文件存在；
- `PrivacyInfo.xcprivacy` 用 plistlib 解析并通过字段断言（含 UserDefaults `CA92.1`）；
- 3 个 `Contents.json` JSON 解析；AppIcon single-size 1024×1024；PNG 签名与 IHDR 尺寸/RGB/8-bit；
- workspace XML、scheme XML 解析；scheme 中 target UUID 与 pbxproj 一致，TestAction 包含 `JingYiTests`；
- pbxproj：UTF-8 头、`objectVersion = 77`、`preferredProjectObjectVersion = 77`、括号配对、对象定义无重复、所有被引用 UUID 均有定义、rootObject 已定义、两个同步分组、App/测试 product type 正确；
- Build Settings：`TARGETED_DEVICE_FAMILY = 2`（4 处 target 配置全部一致）、`IPHONEOS_DEPLOYMENT_TARGET = 17.0`（全部）、`SWIFT_VERSION = 5.0`（全部）、`SUPPORTS_MACCATALYST = NO`、麦克风文案、`UIRequiresFullScreen = YES`、iPad 三方向、bundle id、`TEST_HOST`/`BUNDLE_LOADER`；
- 负向断言：无 `UIBackgroundModes`、无 `NSSpeechRecognitionUsageDescription`、无 Swift Package 引用、无 `PBXBuildFile`、无硬编码 `DEVELOPMENT_TEAM`；
- 源码审计：仅 `SwiftUI`/`XCTest` import；无 `AVSpeechSynthesizer` / `AVAudioPlayer` / `AVAudioEngine` / `AVAudioSession` / `AVAudioPCMBuffer` / `AudioServicesPlaySystemSound` / `AVAudioFile`；无密钥样式字面量；占位 RootView 无 Button/TextField/SecureField/NavigationStack/TabView；README 非空。

**限制**：以上只是静态一致性检查，不等于 Xcode 编译或测试通过。

### 3.4 未运行 / 待验证（重要）

| 项目 | 状态 | 原因 |
|---|---|---|
| `xcodebuild -list` / 打开工程 | **待验证** | 当前 Windows 环境无 Xcode |
| `xcodebuild build`（iPad Simulator） | **待验证** | 同上 |
| `xcodebuild test`（JingYiTests 3 条冒烟测试） | **待验证** | 无 Xcode / 无 iPad 模拟器 |
| App 在 iPad 模拟器启动与占位界面 | **待验证** | 同上 |
| 真机签名运行 | **待验证** | 无 Mac / 无 Team |
| 讯飞英文→中文真实接口 | **待验证** | 无凭证、无 Mac、无控制台文档确认；参数全部待验证 |
| DeepSeek 流式接口 | **待验证** | M3 才接入 |
| 全量无声审计 | 部分完成 | M0 骨架源码已审计；按约定 **M2 起每轮执行** |
| 真机验收 docs/06 §3.1–3.6 | **待验证** | M6 执行并逐项记录 |

## 4. Mac 上待验证命令

```bash
xcodebuild -version
xcodebuild -project JingYi.xcodeproj -list
xcodebuild -project JingYi.xcodeproj -scheme JingYi -showdestinations
xcodebuild -project JingYi.xcodeproj -scheme JingYi \
  -destination 'generic/platform=iOS Simulator' build
xcrun simctl list devices available | grep -i ipad
xcodebuild -project JingYi.xcodeproj -scheme JingYi \
  -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M4)' test
```

预期（尚未验证）：列出 `JingYi` / `JingYiTests` 与 scheme `JingYi`；构建 `BUILD SUCCEEDED`；3 条测试 `TEST SUCCEEDED`。若模拟器名称不同，以 `-showdestinations` 输出为准。

## 5. 风险与待确认事项

| 编号 | 事项 | 当前处理 / 需确认 |
|---|---|---|
| R1 | 讯飞同声传译 V1 英→中参数、`tts` 是否必传、endpoint/`serviceId`、响应字段、连接时长上限 | 全部 `待验证`；M2 前用真实凭证按控制台文档 spike，固化到 `XunfeiWireModels` + 脱敏 fixture；无密钥时只能算 Mock/fixture 验证 |
| R2 | 讯飞识别 final 与翻译 final 异步到达的对齐 | M2 用真实 fixture 确定 100–300ms 对齐策略，不配对半句英文 + 整句中文 |
| R3 | sample 中 `bio-q12` 同时覆盖 mitosis/meiosis，docs/04 §9.2 场景 4「只答一半」无法稳定触发 `mixed` | 提议 M4 新增 half-covered 测试夹具/问题（不改规则）；待确认 |
| R4 | `UIRequiresFullScreen = YES` 禁用 Split View（docs/01 提到 Split View 可最简自适应） | 当前已设 YES 并在 README 说明；如需 Split View 改 NO；待确认（默认接受） |
| R5 | 切后台时正在 streaming 的回答 | 计划 M3：取消未开始任务，当前流式任务取消（保留已显示内容，标 `.cancelled`）；回前台不补发旧 pending；待确认（默认接受） |
| R6 | 若讯飞控制台未提供同声传译仅有实时转写+翻译 | 按 docs/03 停下与需求方确认，不擅自改用 DeepSeek 翻译 partial |
| R7 | pbxproj 为手工编写，未在 Xcode 实测 | 已做结构静态校验；以用户 Mac 上 `xcodebuild` 结果为准；若 Xcode 报兼容问题需现场修正 |
| R8 | 重装后 Keychain 残留旧值 | M5 设置页重新录入覆盖；是否增加启动清空入口待确认 |

用户本轮追加约束（已写入 README 与后续任务）：

- M1 必须包含 `AnswerTagParser` 的来源校验/降级测试；
- M2 讯飞参数以控制台真实文档为准，无密钥只算 Mock/fixture 验证；
- 无声审计从 M2 开始每轮执行；
- M5 零点击自动运行以完成首次设置与授权为前提；
- 全阶段仅 iPad 原生 App、无第三方依赖、不提交密钥。

## 6. 实现的工程决策（详情见 doc.md §2.2）

- Bundle ID：`com.jingyi.ipad`（与 Keychain service 一致）；测试 target `com.jingyi.ipad.tests`；
- 显示名「静译」；工程名 `JingYi`；共享 scheme `JingYi`；
- 使用 Xcode 16 同步文件夹分组，M1–M6 只增文件、不改 pbxproj 文件清单；
- 占位图标为 single-size iOS universal 1024×1024（暖纸白 + 墨绿字幕条），M6 可替换正式图标。

## 7. 下一步

M0 到此结束，等待用户确认后开始 **M1（纯逻辑与测试）**：

- Domain：`CaptionSnapshot`、`CaptionSegment`、`AIAnswer`、`AnswerKind`、`AnswerSourceMode`、`AnswerStatus`、`KnowledgeChunk` 等；
- 纯逻辑：`QuestionDetector`、`ParagraphAggregator`（可注入时钟，不真实 sleep 25s）、`AnswerTagParser`（逐字符/分片 + finish 来源校验与降级）、`SSEDecoder`、URL 归一化、`XunfeiAuth`、`XunfeiResultAssembler`（脱敏 fixture）、`AnswerPromptBuilder`、KnowledgePack schema 解析/Markdown chunker；
- 全部对应单元测试，可在 iPad 模拟器无网络运行。
