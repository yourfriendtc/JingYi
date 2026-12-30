# 静译 · 设置页输入电平检查任务计划

- [x] Task 1: 新增纯逻辑电平分析模块 `JingYi/Audio/InputLevelAnalyzer.swift`
    - 1.1: 定义集中阈值常量 `InputLevelThresholds`（5 秒、-50 dBFS、-3 dBFS、削波比例 0.001、峰值预警 0.98、音量条下限 -60、静音下限 -120）
    - 1.2: 定义 `InputLevelClassification`（标题「太小 / 合适 / 过响（削波）」与含 1.0×–1.5×、2.0×、绿色/不频繁变红的建议文案）
    - 1.3: 定义 `InputLevelMetrics`（sampleCount、rmsDBFS、peakDBFS、peakFraction、clippingRatio、levelFraction、isClipping、classification 与格式化文本）
    - 1.4: 实现 `InputLevelAccumulator`（append 采样、小端 PCM16 Data 解码、平方和/峰值/削波统计、reset、metrics 计算与静音下限）
    - 1.5: 定义 `InputLevelCheckState`（idle / running / finished / failed，isRunning、metrics 计算属性）

- [x] Task 2: 新增纯逻辑单测 `JingYiTests/InputLevelCheckTests.swift`
    - 2.1: 合成静音样本测试（-120 dBFS、音量条 0、削波 0、判定太小）
    - 2.2: 合成正常正弦样本测试（合适、不削波、音量条映射、文本格式）
    - 2.3: 合成满幅/满幅交替样本测试（削波比例 1.0、isClipping、过响（削波）、音量条红色条件）
    - 2.4: 合成过小正弦与经 `PCM16GainProcessor` 增益饱和后的样本测试
    - 2.5: 小端 PCM16 Data 解码、奇数尾字节与 reset 测试
    - 2.6: 阈值集中常量关系与建议文案测试（含线路输入 1.0×–1.5×、手机麦克风约 2.0×、绿色/不频繁变红）

- [x] Task 3: 在 `AppModel` 增加输入电平检查状态与启停逻辑
    - 3.1: 新增 `inputLevelCheckState`、`isInputLevelCheckRunning`、累加器/任务/注入时长与 sleep 属性
    - 3.2: 实现 `startInputLevelCheck()`：防重复、运行态冲突拒绝、仅使用已有权限（不弹权限框）并提示、残留清理、启动失败释放、启动 chunk 消费与超时任务
    - 3.3: 实现 `stopInputLevelCheck()`、`finishInputLevelCheck()`、`cancelInputLevelCheck(resetState:)` 与 chunk 累加更新（5 秒自动停止、无样本失败、手动停止保留结果）
    - 3.4: 接入生命周期：`stopRuntimeComponents()` 先取消检测并停止音频；`handleScenePhase` 非运行态切后台/失活时停止检测并释放麦克风；进入运行态前不重叠占用

- [x] Task 4: 新增设置页输入电平检查视图 `JingYi/UI/Settings/InputLevelCheckView.swift`
    - 4.1: 实现「开始检测输入电平」/「停止检测」按钮、运行中 ProgressView 与「正在检测…约 5 秒后自动停止」提示
    - 4.2: 实现音量条（绿色、削波时红色、按 levelFraction 填充）、RMS、峰值、削波比例与「状态：太小/合适/过响（削波）」及建议显示
    - 4.3: 处理 running 无样本提示、failed 红色错误文案与固定说明文案（绿色且不频繁变红、1.0×–1.5×、约 2.0×、约 5 秒、不连接讯飞/不调用 AI/不保存或播放音频）
    - 4.4: 为按钮、进度、音量条、RMS、峰值、削波比例、状态、建议、失败文案添加无障碍标签

- [x] Task 5: 在设置首页挂载输入电平检查入口
    - 5.1: `SettingsHomeView` 在「麦克风」Section（麦克风灵敏度滑块及说明）正下方增加 `Section("输入电平检查")` 内嵌 `InputLevelCheckView(model: model)`
    - 5.2: 确认既有设置首页内容（状态摘要、面试模式、开始全自动字幕、授权麦克风、子页链接、清除密钥、退出程序）保持不变

- [x] Task 6: 在 `JingYiTests/AppModelTests.swift` 增加输入电平检查行为测试
    - 6.1: `AppModelHarness` 增加 `inputLevelCheckDuration` 注入并传入 `AppModel`
    - 6.2: 权限不足不启动采集/不弹权限框、启动失败释放麦克风测试
    - 6.3: 采集增益后 PCM、自动 5 秒（测试短时长）结束、无样本失败、手动停止保留结果且只停一次测试
    - 6.4: 运行态拒绝启动且进入运行态前取消检测、切后台释放麦克风、检测中调整灵敏度更新音频服务不重启测试
    - 6.5: 断言输入电平检查不创建讯飞引擎、不调用 LLM

- [x] Task 7: 新增静态校验脚本并复核既有脚本
    - 7.1: 新建 `.comate/specs/jingyi-input-level-check/verify_static.py`（文件/结构扫描、导入与静音/网络/密钥审计、阈值与文案、累加器、AppModel 启停与生命周期、UI 无障碍、SettingsHomeView 挂载、测试方法、README）
    - 7.2: 运行全部 `.comate/specs/*/verify_static.py`，修复因新文件/修改导致的旧脚本断言不一致（保持原功能断言不削弱）

- [x] Task 8: 更新 `README.md` 与需求说明
    - 8.1: 记录输入电平检查入口位置、按钮文案、检测时长、指标/阈值/状态与建议、隐私（不连接讯飞/LLM、不保存/播放音频）、运行态冲突与切后台释放
    - 8.2: 更新目录树与验证矩阵说明（静态校验 + 待用户 Codemagic 验证）

- [ ] Task 9: 执行静态校验、提交并汇总
    - 9.1: 运行新增与既有全部静态校验脚本并确认全部通过
    - 9.2: 生成 `.comate/specs/jingyi-input-level-check/summary.md`，给出按钮位置说明与 Codemagic 验证步骤
    - 9.3: 本地提交并尝试 `git push origin main`；记录若网络失败需用户回传 Codemagic `iOS Simulator Build and Test`（iPad 与 iPhone）与 `iOS Unsigned IPA` 日志
