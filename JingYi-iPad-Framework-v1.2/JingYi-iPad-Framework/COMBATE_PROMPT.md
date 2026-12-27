# 复制给 Comate 的第一条指令

> 使用方式：把整个 `JingYi-iPad-Framework` 文件夹放进 Comate 能读取的工程目录（或直接上传附件），然后把下面虚线内的内容作为第一条消息发给 Comate。后续每轮只让它推进一个里程碑，不要一次让它“全部写完”。

---

你是资深 iPadOS / SwiftUI 架构师。请从零实现一个**只在 iPad 上运行**的原生 iPad App：**静译 iPad · 全自动双语字幕**。工程只做 iPad target（`TARGETED_DEVICE_FAMILY = 2`，iPadOS 17+），不要做 iPhone 布局、网页版或 Mac Catalyst 版本。

在写任何代码前，先完整阅读本目录的：
1. `README.md`
2. `docs/01-product-and-ux.md`
3. `docs/02-architecture-and-modules.md`
4. `docs/03-provider-integration.md`
5. `docs/04-prepared-knowledge.md`
6. `docs/05-prompts-and-parsing.md`
7. `docs/06-testing-and-delivery.md`
8. `samples/prepared-content.sample.json`

## 产品核心（读完后必须仍满足）

- 英文声音来自另一台设备，iPad 只通过麦克风收音；App 全程不出声：没有 TTS、没有提示音、没有音频播放。
- 第一段：讯飞开放平台同声传译流式 API → 屏幕实时显示英文原文 + 中文翻译。
- 第二段：DeepSeek（OpenAI 兼容 Chat Completions）→ 自动回答。
  - 问句/老师提问：识别为 final 后立刻进入高优先级回答队列；
  - 普通陈述：2.2 秒停顿后按段落合并，自动给出简短要点解释；
  - **回答前必须先查本地备课知识库**：有直接答案用「备课资料」，部分覆盖用「备课资料 + AI 补充」，没有可靠相关内容才用「AI 综合回答」。来源标签必须真实，不能编造引用。
- 配置完成、获得麦克风权限后，打开 App 就自动进入全屏字幕舞台，开始收音、翻译、回答；**使用过程零操作**。运行界面没有按钮、输入框、标签栏、键盘、系统状态栏；只显示字幕/回答和必要的纯文字状态。
- 运行 30 分钟保持屏幕常亮；切后台自动暂停，回前台自动恢复。处理音频中断、路由变化、讯飞重连、LLM 重试。App 不做系统音频内录，不做后台常驻。
- 技术栈：SwiftUI、iOS/iPadOS 17+、Swift 5 语言模式、Xcode 16+；仅用 Apple 系统框架（AVFoundation、CryptoKit、NaturalLanguage、Security、Observation 等）；**不引入任何第三方库**。不需要 Speech 框架。

## 工作方式（必须遵守）

1. **第一轮先不要写业务代码。** 先回复：
   - 你对需求与架构的 10 行以内摘要；
   - 发现的任何歧义、冲突或你认为需要用户确认的事项（没有就说没有）；
   - 你的 M0→M6 实施计划与当前环境（是否有 Xcode / 模拟器 / 讯飞与 DeepSeek 密钥）。
2. 然后按 `docs/06-testing-and-delivery.md` 的 M0→M6 顺序实现。每轮只完成一个里程碑，并报告：
   - 完成内容；
   - 运行了哪些测试/构建、结果如何；
   - 哪些需要在 Mac/真机/真实密钥下验证（绝不能把未验证说成已验证）。
3. 先做纯逻辑和可测试的模块，再接真实讯飞/DeepSeek。所有外部协议必须封装在 adapter 中；Mock 仅用于 DEBUG/单元测试，不能混进正式配置。
4. 讯飞公开 V1 示例是中文→英文，且要求字段可能随版本变化。不要照抄示例参数：先做接口验证或把不确定项列成 `待验证`；把方向/字段集中到 `XunfeiWireModels` 的配置里并写测试。没有凭证时，用 Mock + fixture 单测推进，不要编造“已接通”。
5. 绝不能提交真实 APIKey、APISecret、私人录音或含真实 sid 的日志。配置由用户在设置页输入，密钥存 Keychain。
6. 不要修改文档约定的核心规则：
   - 字幕管线永不等待 LLM；
   - 问句高优先级、陈述 2.2s 聚合、单 worker、不抢占当前回答；
   - 混合检索（BM25 + NLEmbedding 英文句向量 + RRF）+ 大模型判断来源 + 客户端来源校验；
   - 输出标签 `<use>…</use><sources>…</sources><zh>…</zh><en>…</en>` 与逐字符解析器；
   - 运行态无控件、无声音、无聊天输入。
7. 交付物：Xcode 工程（App + 单元测试 target）、完整 Swift 源码、资源/隐私清单、README、验证记录。测试 target 用单元测试覆盖：QuestionDetector、ParagraphAggregator、AnswerTagParser、SSEDecoder、XunfeiAuth、XunfeiResultAssembler、KnowledgeImporter、PreparedRetriever、AnswerJobQueue、URL 归一化等。
8. 如果当前环境无法运行 Xcode，就继续写代码和测试，但每轮明确列出“未运行/未验证”；不要声称构建通过。

## 本轮任务

现在只做 M0：
- 读完全部文档；
- 输出上述摘要、风险/待确认项、环境情况和分阶段计划；
- 如果环境允许，建立 Xcode 工程骨架（`JingYi` App target + `JingYiTests` 测试 target，Deployment Target iPadOS 17.0，无第三方依赖）并确认基本构建。若环境不能构建，给出完整工程文件与下一步在 Mac 上验证的命令。

完成后停下，等我确认再开始 M1。

---
