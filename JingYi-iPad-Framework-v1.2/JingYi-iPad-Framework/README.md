# 静译 iPad · 全自动双语字幕软件框架

版本：1.2（交给 Comate 实现用的开发基线；仅 iPad 原生 App；已固化 R3/R4/R5/R8 决策）  
日期：2026-12-27  
运行设备：**仅 iPad 原生 App**（iPadOS 17.0 及以上，横屏全屏为主；不是 iPhone 布局、不是网页/PWA、不是 Mac Catalyst）

## 1. 一句话定义

**静译是一台放在桌上的「无声双语字幕屏」：英文声音来自另一台设备，App 自动收音、自动识别英文、自动显示中文翻译；老师提问时自动优先从备课资料里找答案，没有现成答案再用 AI 结合上下文回答，并同时显示中文回答和 English answer。整个使用过程不需要碰 iPad。**

## 2. 已确认的需求

| 项目 | 决定 |
|---|---|
| 设备 | 仅在 iPad 上运行的原生 App；最终使用形态是全屏横屏，同时支持竖屏 |
| 英文音源 | 另一台设备或现场扬声器；本 App 只用麦克风收音 |
| 使用过程 | 自动开始、自动断句、自动回答、自动恢复，不出现任何需要点击的控件 |
| 屏幕 | 全屏只显示英文原文、中文翻译、中文回答、English answer；无按钮、输入框、标签栏、键盘、状态栏 |
| 声音 | App 绝不播放 TTS、提示音或任何音频 |
| 第一段 | 英文语音 → 英文原文 + 中文翻译，实时上屏 |
| 第二段 | 问句/老师提问：立即自动回答；普通陈述：停顿后自动给出简短的双语要点解释 |
| 回答来源 | **先查预先准备的备课内容**；有就优先用；只覆盖一部分就补充；没有才用通用知识 + 当前上下文给出最佳回答 |
| 操作 | 首次安装、授权、配置由设置者完成一次；之后日常使用零操作 |
| 代码实现 | 由 Comate 编写，按本文件夹的规范交付；不要求在本机生成已签名安装包 |

## 3. 最终推荐技术组合

| 层 | 选择 | 原因 |
|---|---|---|
| 客户端 | 原生 SwiftUI（iPadOS 17+），零第三方依赖 | 系统级麦克风、后台生命周期、全屏控制、上架路径都最稳 |
| 第一段：英文识别 + 英译中 | **讯飞开放平台「同声传译」流式 API**，只消费文字结果 | 专门做连续流式语音同传，自动断句和中间/最终结果，比拿通用大模型逐段翻译更稳 |
| 第二段：回答 | **DeepSeek `deepseek-chat`**，走 OpenAI 兼容的 `/chat/completions` 流式接口 | 中文好、成本低、可换成任意 OpenAI 兼容服务 |
| 第二段备课优先 | 本地 RAG：混合检索 + 大模型判断是否可用 + 输出处标明来源 | 既不漏掉备课内容，也不会硬套无关的备课资料 |
| 密钥 | iPad 钥匙串 Keychain；设置页录入，绝不写死进代码 | 个人自用安全够用；公开上架前再加令牌代理后端 |
| 数据 | 全部本机：配置、备课资料、索引、可选历史记录 | 不搭服务器也能完成核心功能 |

> 备选第一段引擎：Apple Speech 识别 + DeepSeek 翻译。**不要和讯飞版同时做。**先做讯飞适配器，协议层留好替换接口即可。

## 4. 总体数据流

```text
另一台设备/现场的英文语音
        │ 麦克风
        ▼
AudioCaptureService ── 16kHz / 16bit / mono PCM，每 40ms 一块
        │
        ▼
XunfeiTranslationEngine（WebSocket + 签名）
        │ 归一化事件：partial/final CaptionSnapshot { id, english, chinese, isFinal }
        ▼
AutoSessionCoordinator  ──────────────────────────────┐
        │ 把 final 片段交给 ParagraphAggregator          │
        ▼                                               │
问句？ ── 是 ─► 立即生成 question 任务（高优先级）        │ 字幕始终独立更新
陈述？ ── 停顿 2.2s / 到强制上限 ─► 生成 statement 任务   │
        │                                               │
        ▼                                               │
PreparedRetriever（BM25 + 英文句向量 → top K 备课片段）     │
        │                                               │
        ▼                                               │
AnswerPromptBuilder → LLMClient（DeepSeek SSE 流） → AnswerTagParser
        │                                               │
        ▼                                               ▼
AIAnswer 状态更新（中文 / English / 来源标签） ◄──── 字幕永不等待回答
        │
        ▼
SubtitleStageView：全屏，只显示字幕和回答
```

## 5. 运行时必须始终成立的四条规则

1. **第一段不被第二段阻断。** AI 慢、断网、超时，英文原文和中文翻译照常上屏、照常滚动。
2. **备课优先，来源诚实。** 备课内容能回答才标「备课资料」；只用了一部分就标「备课资料 + AI 补充」；没有可靠相关内容必须标「AI 综合回答」，绝不允许假装引用。
3. **零操作。** 配置完成并授权后，打开 App 即自动运行；运行界面没有任何可点击控件、输入框或导航。界面只有字幕、回答和必要的纯文字状态提示。
4. **无声。** 代码中不出现语音播报、音频播放、提示音；不把讯飞 TTS 音频解码或播放。

## 6. 文档地图（按顺序读）

| 文件 | 作用 |
|---|---|
| [01-product-and-ux.md](docs/01-product-and-ux.md) | 产品流程、无人值守模式、屏幕布局、显示规则、首次设置页 |
| [02-architecture-and-modules.md](docs/02-architecture-and-modules.md) | SwiftUI 工程目录、模块边界、协议、状态机、并发与生命周期 |
| [03-provider-integration.md](docs/03-provider-integration.md) | 音频采集、讯飞 WebSocket 接入、DeepSeek SSE 接入、密钥与重试 |
| [04-prepared-knowledge.md](docs/04-prepared-knowledge.md) | 备课内容格式、导入、混合检索、备课优先判定、来源标签 |
| [05-prompts-and-parsing.md](docs/05-prompts-and-parsing.md) | 可直接使用的系统提示词、用户消息模板、输出标签与流式解析器 |
| [06-testing-and-delivery.md](docs/06-testing-and-delivery.md) | 可执行验收标准、单元测试清单、真机测试矩阵、分阶段交付顺序 |
| [COMBATE_PROMPT.md](COMBATE_PROMPT.md) | 复制给 Comate 的第一条任务指令 |
| [samples/prepared-content.sample.json](samples/prepared-content.sample.json) | 备课知识包示例，可直接让 Comate 写解析器和测试 |
| [samples/prepared-content.half-covered.sample.json](samples/prepared-content.half-covered.sample.json) | 只覆盖部分问题的测试夹具，用来稳定验证 `mixed` 来源模式 |
| [samples/lecture-notes.sample.md](samples/lecture-notes.sample.md) | Markdown 笔记导入的测试样例 |

## 7. 最重要的范围边界

- **不抓 iPad 自身播放的音频。** 需求已明确英文声音来自另一台设备。系统音频采集、ReplayKit、DRM 内容都不在 P0，也不要为了实现它增加每次弹窗确认，破坏零操作。
- **不保证关机/重启后自动打开 App。** 普通 App 做不到；使用期间保持前台并禁止自动锁屏即可。若要开机自动进入，需要受监督 iPad + MDM 单应用模式，这是部署选项，不是代码功能。
- **不保证所有通知都能被 App 屏蔽。** 引导使用者开启专注模式，或用「引导式访问」锁定 App；设置页写清楚。
- **不使用自研或本地语音模型。** 第一段用讯飞，第二段用大模型。没有模型权重、没有 Core ML。
- **不做运行时聊天。** 使用者不操作，输入只有麦克风；备课资料只能由设置者在设置页预装或导入。

## 8. 给 Comate 的交付目标

Comate 交付一个可打开的 Xcode 工程 `JingYi.xcodeproj`（iPad App target `JingYi` + 单元测试 target `JingYiTests`），包含：

- 能跑通全流程的 Swift 源码（真实引擎 + 仅 DEBUG/测试用的 Mock 引擎）
- Info.plist 权限说明、麦克风用途文案、App 图标、隐私清单
- 用示例 JSON 初始化的备课库解析与检索单元测试
- `README.md`：配置、运行、真机验收步骤、已知限制
- 测试报告：哪些通过了自动化测试，哪些必须在真机 + 真正密钥下验证（不能谎称已验证）

**开始编码前先读 [COMBATE_PROMPT.md](COMBATE_PROMPT.md)。**

## 9. 已确认的实现决策（补充）

| 编号 | 决定 |
|---|---|
| R3 | 同意新增 half-covered 测试夹具验证 `mixed`，不改产品规则，也不改主 sample 的 `bio-q12` |
| R4 | P0 锁定全屏，`UIRequiresFullScreen = YES`，不支持 Split View；横屏/竖屏都要适配 |
| R5 | 切后台时取消未开始任务和当前 streaming 回答；保留已显示正文并标 `.cancelled`，UI 显示 `（已暂停）`；回前台不补发/不重放旧任务 |
| R8 | 不自动清空 Keychain；首次设置向导发现残留旧密钥时显式让用户选择「使用旧凭证」或「清除重填」，设置页始终有「清除全部密钥」 |
