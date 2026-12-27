# 静译 iPad · M1 纯逻辑与单元测试任务清单

- [x] Task 1: 创建 Domain 模型与段落聚合基础设施
    - 1.1: 写入 CaptionSegment.swift（CaptionSnapshot、CaptionSegment）
    - 1.2: 写入 AIAnswer.swift（AnswerKind、AnswerSourceMode、AnswerStatus、AIAnswer）
    - 1.3: 写入 AnswerProposal.swift、PreparedDocument.swift、KnowledgeChunk.swift（含 KnowledgeHit）
    - 1.4: 写入 AutoAnswerPolicy.swift（默认 2.2s / 25s / 900 / 4）
    - 1.5: 写入 SessionScheduling.swift（@MainActor 协议 + TaskSessionScheduler 生产实现）

- [x] Task 2: 实现 QuestionDetector 并编写测试
    - 2.1: 实现 QuestionDetector.swift（问号、wh/助动词词边界、请求祈使、短语、中文仅「？」）
    - 2.2: 编写 QuestionDetectorTests.swift，覆盖 docs/01 §5 全部例句、无反例误伤、无标点问句、中文「为什么」但英文陈述反例、后缀单词边界（如 issue/dog）不误判

- [x] Task 3: 实现 ParagraphAggregator 并编写测试
    - 3.1: 实现 ParagraphAggregator.swift（问句立即、陈述 pending/计时、2.2s 重置、25s/900 强制 flush、上下文、重复 id 防御、suspend/reset）
    - 3.2: 编写 Helpers/ManualSessionScheduler.swift（手动推进时间、取消 token）
    - 3.3: 编写 ParagraphAggregatorTests.swift（不真实 sleep：问句立即、2.2s 后 flush、连续 final 重置计时、25s 强制、900 字符强制、pending 并入 question 上下文且不单独回答、上下文最多 4 条、重复 final 忽略、suspend 丢弃 pending 且不回调、reset 清空、正常/非 final 输入）

- [x] Task 4: 实现 AnswerTagParser 并编写测试
    - 4.1: 实现 AnswerTagParser.swift（逐字符解析、代码围栏、use/sources/zh/en、清洗与尾部标签前缀剥离、finish 来源校验与降级、容错正文、幂等）
    - 4.2: 编写 AnswerTagParserTests.swift（逐字符/1–7 分块稳定；prepared/mixed/general；sources none/无效/不在候选/重复去重/最多 3 个；非法 source 降级；mode nil → general；缺语言保留；无标签纯文本容错；代码围栏；zh 未闭合接 en；x < y 不误删；不泄露协议标签；finish 幂等）

- [x] Task 5: 实现 SSEDecoder 并编写测试
    - 5.1: 实现 SSEDecoder.swift（contentType/自动模式、行状态机 CRLF 跨 chunk、多行 data/注释/空行、[DONE]、无 [DONE] EOF、delta/error 帧、行长度上限、非流式 JSON 回退、AsyncThrowingStream 适配与取消）
    - 5.2: 编写 SSEDecoderTests.swift（多行 data、分片 JSON、注释、空 delta/role only/reasoning_content、[DONE]、无 [DONE] EOF、错误帧、非流式 JSON 与 JSON error、未知字段/数字字段、CRLF 跨 chunk、行过长终止、AsyncStream 正常流、取消不悬挂）

- [x] Task 6: 实现 URL 归一化、XunfeiAuth、XunfeiResultAssembler 并编写测试
    - 6.1: 实现 LLMURLNormalizer.swift（trim、https 限制、/chat/completions 归一化、错误类型中文说明）
    - 6.2: 实现 XunfeiAuth.swift（RFC1123 UTC、签名原串、HMAC-SHA256、authorization、signedURL query、endpoint/serviceId 常量）
    - 6.3: 实现 XunfeiResultAssembler.swift 与归一化 fragment 类型（apd/rpl/rg、全量/增量识别、翻译快照、中英 final 对齐窗口、finish/reset、去重）
    - 6.4: 编写 URLNormalizationTests.swift（docs/03 表格 5 种输入、http 默认拒绝、allowInsecureHTTP 本地 mock、空/非法/缺 host、尾部多斜杠与已含路径）
    - 6.5: 编写 XunfeiAuthTests.swift（固定 dummy 值与 Python 独立计算的期望签名、单数字日期补零、签名原串、query 解码、authorization 解码、日期/路径变化、拒绝 http）
    - 6.6: 编写 Fixtures/XunfeiSyntheticFixtures.swift 与 XunfeiResultAssemblerTests.swift（synthetic 标注；partial/final、apd/rpl/rg、全量重发/增量/重复帧、翻译快照/旧快照、识别先 final/翻译先 final/对齐超时、finish、id 稳定与下一句新 id；真实 fixture 待 M2）

- [x] Task 7: 实现 KnowledgePackV1 / KnowledgeChunker / KnowledgeImporter 并编写测试
    - 7.1: 复制 v1.2 samples 到 JingYiTests/Fixtures（prepared-content.sample.json、prepared-content.half-covered.sample.json、lecture-notes.sample.md，不修改源文件）
    - 7.2: 实现 KnowledgePackV1.swift（错误类型与中文描述、schema 校验、条目校验与 chunk 构造）
    - 7.3: 实现 KnowledgeChunker.swift（标题分节、段落合并、600–1000 目标、1500 硬上限、句/段边界、80–120 重叠、空块过滤）
    - 7.4: 实现 KnowledgeImporter.swift（importJSON、importMarkdown/importText、importFile、10MB 限制、警告、stableID SHA256）
    - 7.5: 编写 Helpers/TestFixtures.swift 与 KnowledgeImporterTests.swift（主 sample 7 chunks 与 bio-q12 字段/aliases、half-covered 1 chunk 与 half-q1、不篡改主 sample、Markdown 分块 ≤1500 且非空、超长文本分块与重叠、错误：缺 question/缺答案/重复 id/错误 schemaVersion/空 items/非法 JSON/过大文件/不支持扩展名/空内容、stableID 确定性、导入文件分派）

- [x] Task 8: 实现 AnswerPromptBuilder 并编写测试
    - 8.1: 实现 AnswerPromptBuilder.swift（systemPrompt 逐字复制 docs/05 §2；ChatMessage/ContextCaption/AnswerPromptInput；QUESTION/STATEMENT user 模板；候选 QA/NOTE 块；target 1500、context 4 条×300、候选 8 条×1500 且总量 6000 截断）
    - 8.2: 编写 AnswerPromptBuilderTests.swift（system 关键短语与标签、QUESTION/STATEMENT 模板、目标与上下文、候选 P1/P2 格式、无候选 none、无上下文 none、context 只取最近 4 条且截断、target 保留末尾与省略号、候选总量与单条截断、不泄露内部 UUID/文件名、可疑指令仅出现在数据段）

- [x] Task 9: 静态校验、文档更新与本轮交付总结
    - 9.1: 扩展静态校验脚本（无第三方 import、无音频播放/TTS 符号、systemPrompt 与 v1.2 docs/05 逐字一致、fixtures 与 v1.2 samples 一致、测试文件与方法存在性、Swift 花括号/引号平衡、pbxproj 仍有效）
    - 9.2: 运行静态校验并记录实际结果；环境检查确认无 Xcode/Swift（所有 XCTest 标「待验证」）
    - 9.3: 更新 README（v1.2 状态、M1 模块与验证命令、仍待验证项）与 tasks.md 勾选；写入 summary.md 并报告
