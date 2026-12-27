# 静译 iPad · M0 工程骨架与规格踏勘任务清单

- [x] Task 1: 创建 Xcode 工程骨架与 M0 占位源码
    - 1.1: 写入 JingYi.xcodeproj/project.pbxproj（objectVersion 77、同步文件夹分组、JingYi App target + JingYiTests 测试 target，iPadOS 17.0、TARGETED_DEVICE_FAMILY = 2、Swift 5、无第三方依赖）
    - 1.2: 写入 project.xcworkspace/contents.xcworkspacedata 与共享 scheme JingYi.xcscheme
    - 1.3: 写入占位 App 入口 JingYiApp.swift 与占位根视图 RootView.swift（无控件、无音频输出、无业务逻辑）
    - 1.4: 写入 3 条 M0 冒烟测试 JingYiSkeletonTests.swift（bundle id、麦克风用途文案、模块可链接）
    - 1.5: 写入 Assets.xcassets（AppIcon / AccentColor / 根 Contents.json）与 PrivacyInfo.xcprivacy，并生成 AppIcon-1024.png
    - 1.6: 写入 .gitignore（DerivedData、xcuserdata、构建产物）

- [x] Task 2: 执行静态校验并记录结果
    - 2.1: 编写并运行 verify_static.py，校验文件存在性、plist / JSON / XML / PNG、pbxproj 括号与 UUID 引用、关键 Build Settings、无第三方依赖、无后台音频/语音识别键、全部 target 仅 iPad
    - 2.2: 执行源码审计（无音频播放/TTS 符号、仅系统框架 import、无密钥或真实 sid）
    - 2.3: 记录当前环境（Windows 11，无 Xcode / Swift / 模拟器）与未运行项

- [x] Task 3: 编写 README 与本轮交付总结
    - 3.1: 写入根目录 README.md（文件树、环境要求、Mac 上 xcodebuild 构建/测试命令、M0 状态、风险与待验证清单、已知限制）
    - 3.2: 更新 tasks.md 勾选状态并写入 summary.md（完成内容、实际运行了哪些静态校验及结果、未验证项、下一步）
    - 3.3: 输出 M0 报告并等待用户确认后再开始 M1
