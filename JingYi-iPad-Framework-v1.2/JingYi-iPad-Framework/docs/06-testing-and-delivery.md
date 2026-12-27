# 06 · 验收测试、里程碑与 Comate 交付规范
## 1. 交付物清单（Definition of Done）
Comate 最终应交付：
1. **可编译的 Xcode 工程**：target `JingYi`（iPad App）+ `JingYiTests`（单元测试）。建议同时提供 `project.yml`（XcodeGen）并生成 `.xcodeproj`；不把 XcodeGen 变成 App 的运行时依赖。
2. **源码**：按 [02-architecture-and-modules.md](02-architecture-and-modules.md) 的模块组织；真实引擎（讯飞、DeepSeek、NLEmbedding）+ DEBUG/测试专用 Mock。
3. **一次性设置流程**：配置、测试连接、权限、备课资料导入、显示选项、启动全自动字幕。
4. **全自动运行态**：全屏、无控件、无声音、自动开始/恢复；问句立即回答、陈述停顿后解释；备课优先。
5. **备课知识库**：导入 sample JSON/Markdown/TXT、快速添加、混合检索、测试检索、来源标签与降级。
6. **单元测试**及测试报告；至少所有纯逻辑/Mock 管线测试可在模拟器无网络运行通过。
7. **README.md**（中文）：环境要求、Xcode 运行步骤、真机签名/TestFlight 提醒、讯飞与 DeepSeek 配置、如何准备 JSON 备课包、如何开启引导式访问/专注模式、已知限制、真机未验证项列表。
8. **验收记录**：明确区分 `已验证（模拟器/单元测试）`、`已验证（真机 + 真实密钥）`、`待验证`。没有真机或密钥时不得写“全部通过”。
9. **隐私清单** `PrivacyInfo.xcprivacy`、App 图标、麦克风用途文案。
## 2. 测试分层
### 2.1 纯单元测试（必须稳定、快、不联网）
至少覆盖以下（更细的用例见各专题文档）：
| 模块 | 必须验证的内容 |
|---|---|
| `QuestionDetector` | 问号、wh 词、助动词、请求祈使句、中文疑问词组合；无反例误伤；无标点问句 |
| `ParagraphAggregator` | 2.2s 等待、连续 final 重置计时、25s/900 字符强制 flush、问句立即、pending 进入问题上下文且不重复回答；reset/切后台丢弃 pending；使用可控时间/注入周期，不能让测试真等 25 秒 |
| `AnswerTagParser` | 逐字符/任意分块的 `<use>/<sources>/<zh>/<en>`；容错；非法 source 降级；finish 时 mode nil → general；不泄露标签 |
| `SSEDecoder` | 多行 data、分片 JSON、注释、空 delta、推理内容、`[DONE]`、无 `[DONE]` EOF、错误帧、非流式回退、取消 |
| `XunfeiAuth` | RFC1123 日期格式、签名字符串、URL query 编码；用固定 dummy 值做稳定断言 |
| `XunfeiResultAssembler` | 以真实脱敏 fixture 测试 partial/final、apd/rpl/rg、中英对齐、不重复 final、id 稳定 |
| `AnswerPromptBuilder` | 两种任务模板、候选 ID/格式、无候选 none、context 截断、不泄露内部 UUID |
| `KnowledgeImporter` | sample JSON 解析与校验、Markdown 分块、错误信息、禁用/删除 |
| `PreparedRetriever` | 分词、BM25、cosine、RRF、top K、6000 字符预算、prompt ID、语义不可用时降级 |
| `AnswerJobQueue` | question 优先、单 worker、pending statement 最多 2、取消不泄漏、重试复用同 id |
| `AppConfig` / URL 归一化 | 密钥 Keychain 存取、缺键处理、baseURL 拼接表、无效配置提示 |
### 2.2 Mock 管线测试
用 `MockTranslationEngine` + `MockLLMClient` 驱动整个 `AutoSessionCoordinator`：
- App 进入 runtime → 自动开始 → 字幕出现 → 问句立刻生成回答 → 陈述在 2.2s 后成段 → 右栏出现两条回答；
- 模拟字幕 WS 断开/恢复 → 字幕恢复，不重复回答旧 final；
- 模拟 LLM 429 → 重试一次成功；401 → 回答区出现错误提示、字幕仍继续更新；
- 切后台 → 音频/任务暂停；回前台 → 自动恢复（无按钮）。
UI 层可以不写完整 XCUITest，但至少要有可在模拟器运行的 Debug「演示模式」来人工检查布局；演示模式必须有明显标识，且 release 不可启用。
### 2.3 真实服务集成测试（需要密钥；不进 CI）
**先做讯飞 M0 验证**（见 03 的 2.1），结果写进实现 README，不要凭猜测锁定接口字段。
- 讯飞英文→中文：实际英文音频/现场说话 → 收到英文/中文 partial → final；长句多段；连续 10 分钟连接稳定。
- DeepSeek：标准聊天流式可解析；测试连接成功；无效 key 的中文错误正确。
- 带备课包的端到端场景：[04 的 9.2](04-prepared-knowledge.md) 的 8 个场景。
- 网络切换：Wi-Fi 关闭/开启、飞行模式；重连不重复回答、不崩。
## 3. 真机验收清单（iPad + 另一台设备出声）
目标硬件只有 iPad：用 iPad 模拟器/真机验收；不要用 iPhone 尺寸或 Mac 窗口下的表现代替 iPad 验收。
每条都应记录实际结果；无法测试必须写“未验证”。
### 3.1 零操作和全屏
- [ ] 全新安装完成设置向导后，从桌面重新打开 App：直接进入全屏字幕舞台并开始监听；不需要点击开始。
- [ ] App 进入后台再回来：自动恢复监听/字幕，不停在设置页。
- [ ] 运行态没有任何可点按钮、输入框、键盘、标签栏、导航栏、菜单、状态栏文字；只剩字幕/回答/纯文字提示。
- [ ] App 运行 30 分钟屏幕保持常亮（测试时先不要手动锁屏）。
- [ ] 隐藏的退出/设置手势不会在正常听课时误触；确认后能进入设置。
- [ ] 横屏和竖屏布局都不裁切、不溢出；iPad 横屏为主验收形态。
- [ ] 通知/专注模式建议在设置页有说明；开启专注模式后无通知横幅。
### 3.2 无声
- [ ] 全程没有任何 TTS、音效、提示音、朗读；代码搜索无 `AVSpeechSynthesizer`、`AVAudioPlayer`。
- [ ] 讯飞响应中的 `tts_results` 被丢弃，不写音频文件，不播放。
- [ ] 系统音量/静音开关不影响字幕功能；App 本身始终不出声。
- [ ] 插拔耳机、切换蓝牙/USB 麦克风后能恢复采集（不要求支持所有蓝牙设备，失败时设置页有说明）。
### 3.3 实时字幕
- [ ] 英文开始后，第一条英文 partial 上屏；随后中文更新上屏；最终文本稳定。
- [ ] 一句接一句时中文不会把上一句/中间重复片段错误拼接；新句新 id。
- [ ] 说话时的文字变化和自动滚动在正常阅读下不抖动；旧句自动离开；不截断最新句。
- [ ] 网络断开 10 秒再恢复：显示恢复提示，自动重连，字幕继续；已显示内容保留。
- [ ] 从 1 米到 4–5 米声源距离、正常教室音量下识别可用；若不行，设置页的麦克风位置建议/外接麦提示有帮助。
### 3.4 自动回答与备课优先
- [ ] 老师问句（含没有问号的 what/why/how 开头）→ 不等 2.2 秒，立即创建 question 任务。
- [ ] 老师普通陈述：2.2s 左右静默后出现要点解释；连续陈述超过 25s 或超长有防护，不无限等。
- [ ] 备课包中有的问题：出现「备课资料」标签，答案要点/数字与备课一致；中文和 English answer 等价。
- [ ] 换个问法仍能用备课内容；只有备课里才有的“课堂约定说法”被正确使用。
- [ ] 备课只覆盖一部分：出现「备课资料 + AI 补充」；未覆盖部分才是通用知识。
- [ ] 备课没有相关问题：出现「AI 综合回答」；不得出现“根据备课资料”。
- [ ] 删除或禁用该备课资料后再问：回答降级为「AI 综合回答」。
- [ ] 备课库为空：全部是「AI 综合回答」，流程正常。
- [ ] AI 回答慢/失败/断网：左栏字幕照常实时滚动；右栏出现纯文字错误提示并自动重试一次；没有弹窗/按钮。
- [ ] 连续快速提问：question 任务按顺序优先处理；旧陈述不会拖住新问题；屏幕阅读顺序不混乱。
- [ ] 流式回答不会露出 `<use>`、`<zh>` 等标签或 Markdown 星号。
### 3.5 稳定性
- [ ] 连续 60 分钟真实课堂式音频（含停顿、问句、长陈述）+ 回答：不崩溃、不卡死、不出现内存持续增长。
- [ ] 音频中断（来电/Siri/控制中心）、路由变化、切后台/回前台循环 20 次，能自动恢复。
- [ ] 重启 App 后配置/备课库仍在；未配置/Keychain 缺项时能回设置页，不崩溃。
- [ ] 设备旋转后仍在运行态，布局正确。
### 3.6 安全
- [ ] 仓库无任何真实密钥；设置页输入内容在日志中不可见。
- [ ] 清除 App 沙盒后 Keychain 仍可能有旧值，首次启动逻辑不会误用别人的 Key（个人设备可接受，重装时需明确覆盖/清空入口）。
- [ ] 外部文本仅按纯文本显示，未使用 WebView/Markdown HTML 渲染。
## 4. 性能目标（建议，不拿来做虚假宣传）
- App 进入 active 到音频采集启动：≤ 1s；到讯飞连接成功：取决于网络，通常 ≤ 2–3s。
- 引擎事件到 UI 更新：≤ 100ms（主线程不做重计算）。
- 问句 final → 创建 AI 任务：≤ 100ms；问题任务排在所有未开始的陈述任务之前。
- 陈述 final → 2.2s ± 0.2s 后成段；后台操作不影响这个计时精度到肉眼明显程度。
- 第一段字幕不因 LLM 网络请求产生可感知卡顿；任意时刻 LLM 未完成不应阻塞 audio tap/WS 收包。
- 运行 60 分钟内存无持续增长；缓存/旧字幕/旧回答都有界。
- 检索在 2000 个 chunk 的本地知识库上单次 top-8 检索（含查询 embedding）建议 ≤ 200ms；如明显更慢，再优化缓存/索引，不阻塞字幕线程。
## 5. 分阶段里程碑（按顺序让 Comate 干活）
### M0 · 规格与接口踏勘
- 读完全部 docs 和 sample；列出发现的假设/冲突；确认 Xcode 版本和目标设备。
- 在用户提供凭证时完成讯飞真实接口 spike：英文→中文方向、参数、fixture；未提供凭证时先输出明确 `待验证` 清单，不能猜成既定事实。
- 建立 Xcode 工程骨架和测试 target，能运行空测试。
- 通过门：`xcodebuild build` 成功（按用户 Mac 环境）；docs 中待确认项列入 README。
### M1 · 纯逻辑与测试
- Domain 模型、QuestionDetector、ParagraphAggregator、AnswerTagParser、SSEDecoder、KnowledgeImporter 的 schema 解析（先不接网络）。
- 写对应单元测试，全部通过。
- 通过门：所有纯逻辑测试通过；parser 逐字符测试通过。
### M2 · 第一段：音频 + 讯飞 + 实时字幕
- AudioCaptureService、XunfeiAuth/WireModels/ResultAssembler/TranslationEngine、MockTranslationEngine。
- `SubtitleStageView` 的临时版本（可以先用调试按钮启动）显示 live captions；验证音频分块到 16k PCM16、WS 断线重连。
- 通过门：有凭证时真实英文音频跑通；无凭证时 Mock 事件到 UI 通过且真实 adapter 的签名/fixture 单测通过。
### M3 · 第二段：触发、队列、LLM、回答 UI
- ParagraphAggregator 接入、AnswerJobQueue/Pipeline、LLMClient/SSEDecoder、AnswerPromptBuilder/AnswerTagParser 接入、MockLLMClient。
- `AIAnswerColumn` 流式显示、来源标签暂时可全是 general。
- 通过门：问句立即、陈述 2.2s 后、队列优先级、失败不阻塞字幕的自动化/Mock 测试；真实 DeepSeek 测试连接成功（若密钥可用）。
### M4 · 备课优先
- KnowledgeStore/Importer/Chunker/BM25Index/SemanticIndex/PreparedRetriever。
- Prompt 组装候选项；source 校验与标签渲染；设置页的导入、快速添加、测试检索。
- 通过门：sample 解析和检索单测；[04 的 9.2](04-prepared-knowledge.md) 真实端到端场景（若有密钥）；没密钥时 mock 测试覆盖三种 mode 与降级。
### M5 · 设置向导、无人值守运行、生命周期、恢复
- 完整设置向导与 Keychain、配置持久化、权限流程、auto-start、全屏隐藏系统 UI、屏幕常亮、切后台暂停/回前台自动恢复、隐藏手势、错误分类和重试。
- 移除所有临时调试按钮；只留 DEBUG Mock 演示入口。
- 通过门：在模拟器/真机上从冷启动到自动运行无需点击；运行态 UI 审计通过；无声 grep 审计；后台/回前台循环通过。
### M6 · 加固与交付
- README、隐私清单、App 图标、验收记录、真机套件（有设备时）、修复发现的问题。
- 通过门：06 的 3.1–3.6 在真机上逐项记录（可标未验证）；没有谎报；Xcode 测试方案全部通过。
## 6. 给 Comate 的工作约束（必须遵守）
1. **不要一次写完全部**。按 M0→M6 推进，每个里程碑留下能运行的工程和测试；每轮报告：已完成、如何验证、未验证/风险。
2. **不要改需求边界**：不能把运行态做成有按钮的聊天界面；不能增加语音播报；不能用自研模型；不能让 LLM 直接翻译每一段 partial。
3. **不要凭记忆猜外部接口**：讯飞请求字段/方向/服务版本必须由 M0 对照官方文档和真实响应验证；将不确定项放 README 的“待验证”清单。DeepSeek 请求/响应也需可容错。
4. **不要提交密钥/私人录音/真实 sid**。真实凭证只放本机设置（Keychain），测试 fixture 脱敏。
5. **不能假装测试过**：Windows/无可运行环境时只写代码与可运行的测试，明确列出等待用户在 Mac/真机上验证的项。模拟器 Mock 通过不等于真机真实服务通过。
6. **写小步、可测试的代码**：业务规则在纯类型/函数中；协议 adapter 不包含 SwiftUI；UI 不在 body 里做网络/解析。不要复制粘贴大段逻辑到多个文件。
7. **不添加依赖**：只用 SwiftUI/Foundation/AVFoundation/CryptoKit/NaturalLanguage/Security 等系统框架。不要引入 Alamofire、Starscream、MarkdownUI、SwiftData 或第三方 RAG 库。
8. **文本渲染安全**：字幕/回答一律纯文本；不解析 HTML；不需要完整 Markdown 渲染。
9. **演示标识**：Mock/Debug 演示必须在屏幕明显处标注「演示模式」；不能进入正式用户流程。
10. **先读再写**：每轮开始前检查现有代码，不要覆盖之前已验收的模块；更新 README 的验证矩阵。
## 7. 已知风险与对应处理
| 风险 | 处理 |
|---|---|
| 讯飞公开 V1 例子是中文→英文 | M0 对照控制台/最新文档确认英文→中文参数；不要照抄 |
| 讯飞结果可能重复或为增量替换 | 纯 `XunfeiResultAssembler` + 真 fixture 测试；禁止直接 `dst` 拼接 |
| 讯飞 TTS 是否必传不确定 | 能省则省；必传则忽略音频，不写文件不播放，监控费用 |
| 长连接断开、音频积压 | 自动重连、只留最近 1.5s 队列、丢弃旧块、保留显示字幕 |
| LLM 慢/挂导致字幕卡 | 三条独立管线：audio/WS、aggregator、LLM；LLM 不阻塞前两者；statement 任务可丢弃旧任务 |
| LLM 不用备课内容或乱引来源 | 结构化候选 + 强制 priority prompt + 客户端源校验降级 + 三种模式的真实回归 |
| 普通 iPad 无法开机自启 | 在 README/设置页写明：日常只需打开一次 App；全无人值守开机需 MDM 监督模式（范围外） |
| 系统通知遮字幕 | 设置向导引导开启专注模式/引导式访问；不是 App 代码能完全解决的 |
| 无 Mac/真机导致无法验证 | 明确标注；交付可编译工程与测试计划，不声称已上真机 |
## 8. 建议给使用者的安装/部署说明（README 模板大纲）
- 环境：Mac + Xcode 16+；iPadOS 17+；Apple ID（免费个人 Team 可装自己设备，7 天需重新签名；TestFlight/上架需付费 Apple Developer）。
- 步骤：打开工程 → Signing & Capabilities 选 Team → 连 iPad 运行 → 首次配置讯飞/AI/备课 → 授权麦克风 → 开启引导式访问/专注模式 → 开始全自动字幕。
- 配置项从哪里取：讯飞控制台 AppID/APIKey/APISecret；DeepSeek 控制台 API Key；Base URL `https://api.deepseek.com`，Model `deepseek-chat`。
- 备课 JSON 的写法与 sample 位置；推荐给 ChatGPT 的“把资料整理成这个 schema”的提示词可由使用者自行准备（不是 App 功能）。
- 常见问题：无法连接、没有中文、没有回答、麦克风权限被拒、需要退出全屏等。
- 未验证项与限制清单。
