# 静译 iPad · M1 纯逻辑与单元测试（jingyi-m1-pure-logic）

日期：2026-12-27
范围：M1（无网络、无音频、无麦克风、无钥匙串；纯逻辑 + 单元测试）。
唯一规格基线：`JingYi-iPad-Framework-v1.2/JingYi-iPad-Framework/`（v1.1 已废弃，不再采用）。
已确认决策：v1.2 README §9（R3 half-covered 夹具；R4 锁定全屏不支持 Split View；R5 切后台取消任务并显示「已暂停」；R8 不自动清空 Keychain）。

## 1. 需求场景与处理逻辑

按 docs/06 M1 与已批准的 M1 计划，本轮交付以下可在 iPad 模拟器无网络运行的纯逻辑模块与对应单元测试：

1. Domain 值类型：`CaptionSnapshot`、`CaptionSegment`、`AIAnswer`、`AnswerKind`、`AnswerSourceMode`、`AnswerStatus`、`AnswerProposal`、`PreparedDocument`、`KnowledgeChunk`、`KnowledgeHit`、`AutoAnswerPolicy`。
2. `QuestionDetector`：问号 / wh 词 / 助动词 / 请求祈使句 / 短语规则；中文只认「？」。
3. `ParagraphAggregator`：问句立即、陈述 2.2s 停顿（可注入调度器/时钟）、连续 final 重置计时、25s / 900 字符强制 flush、pending 并入 question 上下文且不单独回答、duplicate final id 防御、`suspend()`/`reset()` 丢弃 pending。
4. `AnswerTagParser`：逐字符/任意分块解析 `<use>/<sources>/<zh>/<en>`；容错与尾部分片标签剥离；`finish` 来源校验与降级（含 M1 强制要求的来源校验/降级测试）。
5. `SSEDecoder`：增量 SSE 行解析（CRLF、多行 data、注释、分片 JSON、`[DONE]`、无 `[DONE]` EOF、空 delta/推理内容忽略、错误帧、非流式 JSON 回退、行过长终止、AsyncThrowingStream 适配与取消）。
6. URL 归一化（`LLMURLNormalizer`）+ `XunfeiAuth`（RFC1123 日期、HMAC-SHA256 签名、签名 URL query）+ `XunfeiResultAssembler`（apd/rpl/rg、全量/增量识别、中英 final 对齐窗口、不重复 final、id 稳定）。
7. `KnowledgeImporter`（JSON KnowledgePackV1 解析校验、Markdown/TXT 分块、10MB 限制、错误中文可读；使用 v1.2 samples 与新增 half-covered 夹具）。
8. `AnswerPromptBuilder`（按 docs/05 逐字使用 system prompt 与 user 模板，候选块、context、截断预算）。
9. 测试目标 `JingYiTests` 覆盖以上全部内容；Windows 上另做静态校验（无法运行 Swift/Xcode 时明确标「待验证」）。

不在本轮：任何网络请求、音频采集、讯飞 WebSocket、真实 LLM 调用、BM25/向量检索、UI、Keychain、设置向导。

## 2. 架构与技术方案

- 全部为纯 Swift 值类型/无状态函数；不依赖 UIKit/SwiftUI（`ParagraphAggregator` 标 `@MainActor`，与 docs/02 §5.4 一致）。
- 外部协议与领域模型解耦：讯飞 assembler 只消费归一化 fragment；解码真实 wire JSON 留到 M2（字段集中 `XunfeiWireModels`，以控制台真实文档为准）。
- `ParagraphAggregator` 通过 `@MainActor protocol SessionScheduling` 注入定时能力：生产实现 `TaskSessionScheduler`（`Task.sleep`）；测试实现 `ManualSessionScheduler`（手动 `advance(by:)`），不真实等待 2.2s/25s。
- `SSEDecoder` 核心为同步增量状态机（按 String chunk 输入，任意分片安全），另提供 `textStream(from:contentType:) -> AsyncThrowingStream<String, Error>` 异步适配（取消时结束流并取消内部任务）。
- 模块文件按 docs/02 建议目录放置，Xcode 同步文件夹分组会自动把新增 Swift 文件加入 `JingYi` / `JingYiTests` target，无需改 `project.pbxproj`。
- 不引入任何第三方依赖；CryptoKit 用于 HMAC-SHA256 / SHA-256 stableID。

## 3. 受影响文件（全部新建）

| 绝对路径 | 说明 |
|---|---|
| `JingYi/Domain/CaptionSegment.swift` | `CaptionSnapshot`、`CaptionSegment` |
| `JingYi/Domain/AIAnswer.swift` | `AnswerKind`、`AnswerSourceMode`、`AnswerStatus`、`AIAnswer` |
| `JingYi/Domain/AnswerProposal.swift` | `AnswerProposal` |
| `JingYi/Domain/PreparedDocument.swift` | `PreparedDocument` |
| `JingYi/Domain/KnowledgeChunk.swift` | `KnowledgeChunk`、`KnowledgeHit` |
| `JingYi/Session/QuestionDetector.swift` | 问句检测 |
| `JingYi/Session/AutoAnswerPolicy.swift` | `AutoAnswerPolicy` |
| `JingYi/Session/SessionScheduling.swift` | `SessionScheduling` 协议 + `TaskSessionScheduler` |
| `JingYi/Session/ParagraphAggregator.swift` | 段落聚合与计时 |
| `JingYi/AI/AnswerTagParser.swift` | `ParsedAnswer`、`AnswerTagParser` |
| `JingYi/AI/SSEDecoder.swift` | SSE 增量解析 + AsyncThrowingStream 适配 + `SSEStreamError` |
| `JingYi/AI/LLMURLNormalizer.swift` | baseURL 归一化 + 配置错误 |
| `JingYi/AI/AnswerPromptBuilder.swift` | `ChatRole`、`ChatMessage`、`ContextCaption`、`AnswerPromptInput`、system/user prompt 构造 |
| `JingYi/Engines/Xunfei/XunfeiAuth.swift` | RFC1123 / 签名 / signed URL |
| `JingYi/Engines/Xunfei/XunfeiResultAssembler.swift` | 归一化 fragment 类型 + 合并状态机 |
| `JingYi/Knowledge/KnowledgePackV1.swift` | schema 校验模型与错误 |
| `JingYi/Knowledge/KnowledgeChunker.swift` | Markdown/TXT 分块纯函数 |
| `JingYi/Knowledge/KnowledgeImporter.swift` | JSON/MD/TXT 导入入口 |
| `JingYiTests/QuestionDetectorTests.swift` | 问句规则全覆盖 |
| `JingYiTests/ParagraphAggregatorTests.swift` | 计时/聚合/上下文/去重/suspend |
| `JingYiTests/AnswerTagParserTests.swift` | 逐字符、降级、容错 |
| `JingYiTests/SSEDecoderTests.swift` | SSE 全场景 + 异步取消 |
| `JingYiTests/URLNormalizationTests.swift` | baseURL 表 + 错误 |
| `JingYiTests/XunfeiAuthTests.swift` | 固定 dummy 值签名断言 + query |
| `JingYiTests/XunfeiResultAssemblerTests.swift` | 合成 fixture 驱动全部合并规则 |
| `JingYiTests/KnowledgeImporterTests.swift` | 主 sample、half-covered、Markdown、错误 |
| `JingYiTests/AnswerPromptBuilderTests.swift` | 模板、候选、上下文、截断 |
| `JingYiTests/Helpers/ManualSessionScheduler.swift` | 可控调度器 |
| `JingYiTests/Helpers/TestFixtures.swift` | fixture 定位（bundle → #filePath 回退） |
| `JingYiTests/Fixtures/*` | 复制 v1.2 samples（sample JSON、half-covered JSON、lecture-notes.md） |
| `.comate/specs/jingyi-m1-pure-logic/*` | 本规格、tasks、summary、静态校验脚本 |

## 4. 实现细节

### 4.1 Domain

- `CaptionSnapshot { id: UUID, english, chinese, isFinal }`（Sendable/Equatable）。
- `CaptionSegment { id, english, chinese, isFinal, createdAt, updatedAt }`（Identifiable/Codable/Equatable/Sendable）。
- `AnswerKind: String, Codable { question, statement }`；`AnswerSourceMode: String, Codable { prepared, mixed, general }`；`AnswerStatus: String, Codable { queued, streaming, completed, failed, cancelled }`。
- `AIAnswer` 字段与 docs/02 §3.2 一致（`mode` 默认 nil；`chinese`/`english` 默认空串；`sourceTitles` 默认空；`status` 默认 `.queued`；`errorMessage`/`completedAt` 可选）。
- `AnswerProposal { kind, targetEnglish, targetChinese, anchorCaptionIDs: [UUID], contextCaptionIDs: [UUID] }`。
- `PreparedDocument` 与 `KnowledgeChunk` 字段与 docs/04 §4 一致；`KnowledgeHit { chunk, fusedScore, lexicalScore: Double?, semanticScore: Double?, promptID: String }`，`id == chunk.id`。
- `AutoAnswerPolicy(statementFlushDelay: 2.2, maxParagraphDuration: 25, maxParagraphChars: 900, contextCount: 4)`，可全部注入覆盖，Equatable/Sendable。

### 4.2 QuestionDetector（docs/01 §5）

`enum QuestionDetector { static func isQuestion(english:chinese:) -> Bool }`，按顺序：

1. 英文 trim 后以 `?` 结尾，或中文 trim 后以 `？` 结尾；
2. 英文 trim + lowercase 后以 wh/助动词开头且后接词边界：`what, why, how, when, where, who, whom, whose, which, do, does, did, is, are, was, were, can, could, should, would, will, shall, may, might, have, has, had`（边界 = 结束或下一字符不是字母/数字/下划线）；
3. 请求/祈使开头（同样有词边界）：`explain, describe, define, tell us, tell me, give an example, compare, contrast, discuss, answer, solve, calculate, show how`；
4. 小写英文包含：`any questions`, `does anyone know`, `who can tell`, `can someone`, `could someone`, `do you know`, `what do you think`, `please answer`, `please explain`, `question:`；
5. 否则 false。中文只看「？」，不看「为什么/怎么/什么/吗」。

### 4.3 ParagraphAggregator（docs/01 §4、docs/02 §5.4、docs/06）

- `@MainActor final class ParagraphAggregator`，依赖 `AutoAnswerPolicy` 与 `SessionScheduling`，回调 `onProposal: (AnswerProposal) -> Void`。
- `ingest(_ segment: CaptionSegment)`：忽略 `!isFinal`；对相同 `id` 只 ingest 一次（去重）；维护 `finalHistory`（保留最近 200 条）用于上下文。
- 问句（`QuestionDetector.isQuestion` 为 true）：
  - 取消 flush 计时器；pending 陈述全部并入本问题的 context 末尾；清空 pending；
  - context 先取 `finalsBefore(question)` 中排除 pending 后的最近 `contextCount` 条，再追加 pending（旧→新）；
  - 立即回调 `AnswerProposal(kind: .question, target = question)`；pending 不单独回答；不等待计时器。
- 陈述：
  - 追加到 pending；若 pending 之前为空记录 `pendingStartedAt = scheduler.now()`；
  - 重置 2.2s 计时器（每次 final 重置；delay = min(statementFlushDelay, maxParagraphDuration - elapsed)，保证 25s 硬上限也会触发）；
  - 若 pending 英文+中文字符总数 `> maxParagraphChars` 或已过 `>= maxParagraphDuration` → 立即 flush statement；
  - flush statement：target 为 pending 按旧→新以 `\n` 拼接（trim）；context = 最早 anchor 之前的最近 `contextCount` 条 final；anchorCaptionIDs = pending ids。
- `suspend()`：取消计时器、清空 pending 与 pendingStartedAt（回前台不补发旧 pending）；保留历史与已见 id。
- `reset()`：在 `suspend()` 基础上清空历史与已见 id。
- 不抢占/不触达 LLM；只产生 `AnswerProposal`。

### 4.4 AnswerTagParser（docs/05 §5）

- `ParsedAnswer { mode: AnswerSourceMode?, sourceIDs: [String], sourceTitles: [String], chinese: String, english: String, warning: String? }`。
- `mutating func ingest(_ delta: String) -> ParsedAnswer` 累积 raw 后调用纯解析。
- 解析步骤：去除开头代码围栏（```xml/```text/```；开头围栏未换行时先不当作正文）；`<use>` 取第一个完整且合法值（trim 小写 match prepared/mixed/general）；`<sources>` 取第一个完整标签内容，按 `,`/`，`/空白拆分，过滤空与 `none`，只保留形如 `P<数字>`（归一化为大写），保序保留重复留给 finish；中文取 `<zh>` 之后到最早的 `</zh>` 或 `<en>` 或末尾；英文取 `<en>` 之后到 `</en>` 或末尾；正文清理（CRLF 归一、去行首 `#`、去 `**`、去掉末尾 ` ``` ` 行、合并 3+ 换行为 2 个、trim、剥离末尾「已知标签严格前缀」如 `<`、`</z`、`</en` 但不误删 `x < y`）。
- `finish(validSourceIDs:titles:)`：调用解析后校验：
  - 只保留 validSourceIDs 中的 ID，去重保序，最多 3 个；无效/超限记 warning；
  - `.prepared`/`.mixed` 无合法来源 → `.general` + 清空 sources/sourceTitles + warning；
  - `.general` → 清空 sources/sourceTitles；
  - `mode == nil` → `.general` + 清空 + warning（不根据 sources 猜）；
  - sourceTitles 仅对合法 source 由 titles 映射、去重保序，未知标题不显示；
  - 仅缺一种语言：保留已有正文并记 warning；
  - 两种语言都为空：从 raw 去掉 `<use>...</use>`、`<sources>...</sources>` 块与已知标签后的纯文本容错（含 CJK → chinese，否则 english），mode 仍为 `.general`；仍为空则保持双空（由 pipeline 标失败）。
- 任何情况下不向 UI 暴露协议标签；finish 幂等。

### 4.5 SSEDecoder（docs/03 §3.1–3.2、docs/06）

- `struct SSEDecoder`，`init(contentType: String? = nil)`；模式：contentType 含 `text/event-stream` → SSE；含 `json` → 非流式 JSON；否则自动检测（首个非空白字符为 `{` → JSON，否则按 SSE）。
- `mutating func consume(_ chunk: String) -> [SSEEvent]`，`mutating func finish() -> [SSEEvent]`；`enum SSEEvent { case delta(String), serverError(String), done }`。
- SSE 行处理：按字符状态机处理 `\r`、`\n`、`\r\n`（跨 chunk 安全）；空行 dispatch 累积的 `data:` 行（多行以 `\n` 连接）；`: ...` 注释忽略；`data:` 后可选一个空格；`data == [DONE]` → `.done` 并终止；JSON 解析 `choices[].delta.content`（忽略 null/空/`reasoning_content`/未知字段）；`{"error": {"message": ...}}` → `.serverError(message)`；无法识别的 JSON 忽略；单行超过 `maxLineLength = 262_144` 字符 → 终止并 `.serverError("SSE line too long")`。
- 无 `[DONE]`：`finish()` dispatch 残留 data 后返回 `.done`；已 done 后不再产出。
- 非流式 JSON：缓存全部文本，`finish()` 解析 `choices[0].message.content` 一次性产出 delta（非空时）再 `.done`；`error` → `.serverError`；非 JSON/空 → 仅 `.done`。
- `deltas<S: AsyncSequence>(from chunks: S, contentType: String? = nil) -> AsyncThrowingStream<String, Error> where S.Element == String`：把 `.delta` yield、`.serverError` 作为 `SSEStreamError.serverError` 抛出、`.done`/EOF 结束；`onTermination` 取消内部 Task；Task 检查 `Task.isCancelled`。

### 4.6 URL 归一化、XunfeiAuth、XunfeiResultAssembler

**LLMURLNormalizer**（docs/03 §3.1）：trim；空 → `.emptyBaseURL`；scheme 必须 `https`（`allowInsecureHTTP` 开启时允许 `http`，仅 DEBUG 本地 mock）；host 非空；去除路径末尾 `/` 后，若已以 `/chat/completions` 结尾则原样，否则追加 `/chat/completions`；保留 query/fragment。错误中文可读且不包含密钥。表驱动测试覆盖文档表格 5 种输入。

**XunfeiAuth**（docs/03 §2.2）：
- `rfc1123Date(_:)`：`en_US_POSIX` + UTC + `EEE, dd MMM yyyy HH:mm:ss 'GMT'`。
- `signatureOrigin(host:date:requestLine:)` = `"host: \(host)\ndate: \(date)\n\(requestLine)"`，`requestLine = "GET \(path) HTTP/1.1"`。
- `signature(apiSecret:signatureOrigin:)` = Base64(HMAC-SHA256(secret UTF-8, origin UTF-8))。
- `authorizationOrigin(apiKey:signature:)` = `api_key="...", algorithm="hmac-sha256", headers="host date request-line", signature="..."`；`authorization` = Base64(authorizationOrigin)。
- `signedURL(endpoint:apiKey:apiSecret:date:serviceId:)` 用 URLComponents 在 endpoint 上设置 query：`authorization`、`date`、`host`、`serviceId`（默认 `simult_interpretation`）；每次新建签名。
- 测试使用固定 dummy 值（无真实密钥）：固定 `Date(timeIntervalSince1970: 1639366643)` → `Mon, 13 Dec 2021 03:37:23 GMT`；期望签名用 Python 对同一 dummy 输入独立计算后硬编码；另测单数字日期补零、URL query 解码、路径/日期变化导致签名变化、http endpoint 拒绝。默认 endpoint 常量 `wss://ws-api.xf-yun.com/v1/private/simult_interpretation` 与 `serviceId` 集中在 `XunfeiAuth`/M2 `XunfeiWireModels`，并标注「待真实控制台文档复核」。

**XunfeiResultAssembler**（docs/03 §2.4；真实 wire 字段待 M2 fixture 验证）：
- 输入归一化 fragment：`XunfeiRecognitionFragment { text, pgs: String?, rg: [Int]?, isFinal, isLast }`、`XunfeiTranslationFragment { src: String?, dst, isFinal }`（`text`/`dst` 为解码清洗前文本；`pgs == "rpl"` 时 `rg = [start, end)` 为当前英文的 Character 区间）。
- 输出 `[CaptionSnapshot]`：同一句共享稳定 `id`；下一句新 `UUID`；非 final 只发 partial；满足结束条件发一次 final 后重置；状态相同不重复发。
- 识别合并：`rpl` + 合法 `rg` → 替换区间；否则 `incoming == current` 忽略；`incoming.hasPrefix(current)` → 视为全量快照替换；`current.hasPrefix(incoming)` → 视为旧快照忽略；其余按需自动补一个空格后追加（增量）。清洗：trim + 连续空白合并单空格。
- 翻译合并：`dst` 视为当前句译文快照；空忽略；`incoming.hasPrefix(current)` → 更新；`current.hasPrefix(incoming)` → 忽略旧；其余用新快照替换（**绝不直接字符串拼接**）。清洗同上。
- final 规则：`isFinal` 分别标记 English/Chinese 完成；两者都完成且英文非空 → 发 final 并重置；仅英文 final 且超过 `alignmentWindow`（默认 0.25s，`tick(now:)` 检查）→ 用当前已有的译文（可为空）强制 final，避免无限等待；仅中文 final 时继续等英文 final，绝不把半句英文与整句中文配对成 final；`finish(now:)` 在流结束时把当前句以 final 发出（有内容时）；`reset()` 清空。
- fixture：`JingYiTests/Fixtures/XunfeiSyntheticFixtures.swift`（标注 synthetic；无密钥/无真实 sid），覆盖 apd/rpl/rg、全量重发、增量、重复帧、翻译快照/旧快照、识别先 final / 翻译先 final、对齐超时、`finish`、id 稳定与下一句新 id。**真实脱敏 fixture 待 M2 凭证验证后替换/补充。**

### 4.7 KnowledgeImporter / KnowledgePackV1 / KnowledgeChunker（docs/04 §3–§4）

- `KnowledgeImportError`（中文 `errorDescription`）：`fileTooLarge`、`unreadableText`、`invalidJSON`、`invalidSchemaVersion`、`missingRootField(String)`、`emptyPack`、`invalidItem(index:reason:)`、`duplicateItemID(index:id:)`、`unsupportedFileType(String)`、`emptyContent`。
- `KnowledgeImporter.importJSON(data:sourceFileName:now:)`：
  - `data.count ≤ 10 MB`；UTF-8 解码失败 → `.unreadableText`；JSON 对象解析失败 → `.invalidJSON`；
  - `schemaVersion == 1`；`id`/`title` 非空字符串；`items` 非空数组；未知字段忽略；
  - 每个 item（1 起始序号错误文案「第 N 个条目：…」）：`id` 非空且包内唯一；`type` ∈ {qa, note}；`qa` 需非空 `question` 且 `answerZh`/`answerEn` 至少一个非空；`note` 需非空 `text`；`aliases`/`keywords` 可选字符串数组（trim 去空）；`title` 可选；全部文本 trim + 压缩连续空行；
  - 生成 `PreparedDocument`（stableID = 包 id，rawText = 原始 JSON 字符串，`isEnabled = true`，`importedAt = now`）与 `[KnowledgeChunk]`：chunk id = `"\(pack.id)/\(item.id)"`（全局唯一前缀，保留稳定可读后缀）；QA body = 非空 answerZh/answerEn 以 `\n` 合并；note body = text；`order` = 原顺序；`documentID` = document.id；
  - > 2000 item 不崩溃，接受并附 warning（`KnowledgeImportResult.warnings`）。
- `KnowledgeImporter.importMarkdown(text:fileName:now:)` / `importText`：标题 = 去扩展名文件名；统一换行；按 `#`/`##`（及更深 `#` 标题）分节，节标题作为 `itemTitle`（无节标题时用文档标题）；节内按空行拆段，合并行；去行首 `#` 与 `**`/`__`/反引号；合并小段到 600–1000 字符目标、单块硬上限 1500 字符，优先段落/句子边界（`。！？.!?`），超长段按句拆分，超长句硬切；相邻块保留约 80–120 字符重叠（优先整句，必要时按词/字符截取），合并后仍 ≤1500；不产生空块；chunk id = `"\(stableID)#chunk-\(order)"`，stableID 使用 `文件名 + SHA256(内容) 前 16 hex`（稳定）；`rawText` 保存清洗前原文；`sourceFileName` 保存文件名。
- `KnowledgeImporter.importFile(at:now:)`：扩展名 json/md/markdown/txt 分派；>10MB 报错；其余扩展名 `.unsupportedFileType`；文本导入空内容 → `.emptyContent`。
- `KnowledgeChunker` 纯函数可直接测试；`KnowledgeImportResult { document, chunks, warnings }`。
- 测试 fixture 从 v1.2 复制：`prepared-content.sample.json`、`prepared-content.half-covered.sample.json`、`lecture-notes.sample.md`（不修改原文件）。断言：主 sample 解析为 7 chunks、`bio-q12` 字段/aliases 保留；half-covered 解析为 1 chunk（half-q1，question 为 ATP 问题）且不改主 sample；Markdown sample 得到多个有效块、全部 ≤1500 字符、无空块；grill 错误（缺 question、重复 id、schemaVersion 错、空 items、文件过大、unsupported ext）。

### 4.8 AnswerPromptBuilder（docs/05 §1–§3）

- 类型：`ChatMessage { role: ChatRole, content: String }`（Codable/Equatable/Sendable）、`ChatRole: String, Codable { system, user, assistant }`、`ContextCaption { english, chinese }`、`AnswerPromptInput { kind, targetEnglish, targetChinese, context, candidates }`。
- `systemPrompt`：docs/05 §2 原文逐字（英文，不翻译，不删减）；静态测试比对关键短语与标签行。
- `build(_ input:) -> [ChatMessage]` 返回 `[system, user]`；user 模板严格按 docs/05 §3.1/§3.2，候选块按 §3.3（QA 含 TITLE/TYPE/QUESTION/ALIASES/KEYWORDS/两个 PREPARED ANSWER；NOTE 含 TITLE/TYPE/TEXT）。
- 截断：target 每语言 ≤1500 字符，保留末尾、中间 `…`；context 只取最后 4 条、每条 EN/ZH 各 ≤300 字符并清洗换行/空白为单空格；候选最多 8 个（用 hit.promptID），单候选 ≤1500（超长加 `…（已截断）`），总候选文本 ≤6000（防御性截断，至少保留 1 个的截断内容）；无 context 写 `none`，无候选写 `none`；不输出内部 UUID/文件名/密钥。

## 5. 边界条件与异常处理

- 所有文本不因空字符串、纯空白、emoji/CJK、超长输入崩溃；截断按 Character 计数。
- `QuestionDetector` 仅做路由启发式，不依赖中文疑问词；`What he said was surprising.` 允许被判为问句。
- `ParagraphAggregator` 的时钟只通过 `SessionScheduling.now()` 读取；测试用 `ManualSessionScheduler` 推进时间，不真实 sleep；调度器回调在主 actor。
- `AnswerTagParser` 不泄露任何协议标签；`finish` 可重复调用结果一致；raw 含 `x < y`、正文含 `*`/`#` 非标签符号时不误删正文（行首 `# ` 轻清理除外）。
- `SSEDecoder` 必须在任意分片边界（包括 `\r\n` 跨 chunk、`data:` 跨 chunk、JSON 跨 chunk）正确；未知字段/空 delta 不报错；错误帧可被上层映射为中文提示；取消后不悬挂 Task。
- `XunfeiResultAssembler` 全部字段解析以 M1 归一化 fragment 为准；真实响应的 JSON 字段映射在 M2 以控制台文档 + 真实脱敏 fixture 实现并复核；不得据此宣称已接通讯飞。
- `KnowledgeImporter` 不执行外部脚本/HTML；只按纯文本处理；文件大小上限 10MB；错误全部为中文可读。
- 没有 Xcode/Swift 的环境下不运行测试；用 Python 静态检查补位，不谎称测试通过。

## 6. 数据流

```text
CaptionSegment(final) ─► ParagraphAggregator ─► AnswerProposal ─► (M3) AnswerJobQueue
                                 │
QuestionDetector.isQuestion ◄────┘

LLM SSE chunks ─► SSEDecoder ─► delta String ─► AnswerTagParser.ingest ─► ParsedAnswer ─► finish(validSourceIDs, titles) ─► AIAnswer 更新

JSON/Markdown/TXT ─► KnowledgeImporter ─► KnowledgePackV1 校验 / KnowledgeChunker ─► PreparedDocument + [KnowledgeChunk]

KnowledgeHit + Context ─► AnswerPromptBuilder ─► [ChatMessage(system,user)] ─► (M3) LLMClient

XunfeiAuth: endpoint + credentials + date ─► signed URL（HMAC-SHA256）
Recognition/Translation fragments ─► XunfeiResultAssembler ─► [CaptionSnapshot partial/final]
```

## 7. 预期结果与验证

- 新增所有模块与测试文件；`verify_static.py` 扩展检查（无第三方 import、无音频播放符号、system prompt 与 docs/05 逐字一致、fixture 与 v1.2 sample 一致、测试文件/测试方法存在性、pbxproj 仍有效、Swift 文件括号/引号平衡）。
- Windows 上实际运行静态校验并记录结果；**Swift/XCTest 未运行 → 全部单元测试在报告中标记「待验证（需 Mac + iPad 模拟器）」**。
- 用户在 Mac 上执行：
  - `xcodebuild -project JingYi.xcodeproj -scheme JingYi -destination 'generic/platform=iOS Simulator' build`
  - `xcodebuild -project JingYi.xcodeproj -scheme JingYi -destination 'platform=iOS Simulator,name=<iPad>' test`
- 通过门（docs/06 M1）：全部纯逻辑测试通过；`AnswerTagParser` 逐字符测试通过（待 Mac 验证）。

## 8. 风险与未验证项

| 编号 | 内容 | 状态 |
|---|---|---|
| M1-1 | 无 Mac/Xcode/Swift：无法编译 Swift 与执行 XCTest，可能存在类型/语法错误 | 静态检查 + 人工审阅；Mac 上以 `xcodebuild build/test` 为准；**所有 XCTest 待验证** |
| M1-2 | 讯飞真实响应 JSON 结构未验证（无凭证、未做真实 spike） | assembler 只对归一化 fragment 与合成 fixture 负责；真实 wire 映射与脱敏 fixture 在 M2 完成并复核 |
| M1-3 | 讯飞方向/参数值（`ist.*`、`streamtrans.from/to`、`tts` 是否必传、serviceId）未验证 | 仍为待验证；M1 只固化签名算法与 endpoint 常量；不以任何方式声称已接通 |
| M1-4 | 讯飞翻译 `dst` 是快照还是增量、识别 `rg` 是否为 Character 区间 | 当前按文档语义假设「dst 快照、rg Character 区间」；M2 真 fixture 验证并修正 |
| M1-5 | `NLEmbedding`/BM25/检索未在 M1 实现 | 按计划 M4 完成 |
