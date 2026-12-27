# 静译 iPad · M1 交付总结（jingyi-m1-pure-logic）

日期：2026-12-27
里程碑：M1（纯逻辑与单元测试）——代码与测试已写完。**状态更新（2026-12-27）：M1 已完成真实编译与全量单测** —— Codemagic macOS + Xcode 16.4 + iPad Pro 11-inch (M4) 模拟器，提交 `0f8c40e`，254 个测试全部通过（254/254），日志 `TEST SUCCEEDED`；真机音频与真实讯飞接口仍待验证。此前 Windows 静态校验记录与「待验证」清单保留作历史记录。
规格基线：`JingYi-iPad-Framework-v1.2/JingYi-iPad-Framework/`（v1.1 已废弃，不再采用）。
已落实 v1.2 决策：R3（half-covered 夹具，主 sample 未改）、R4（仅工程配置沿用锁定全屏，不涉及 M1 逻辑）、R5（Domain 已有 `.cancelled` 状态；取消逻辑在 M3）、R8（M1 不涉及 Keychain）。

## 1. 本轮完成内容

### 1.1 新增源码（`JingYi/`）

| 文件 | 内容 |
|---|---|
| `Domain/CaptionSegment.swift` | `CaptionSnapshot`、`CaptionSegment` |
| `Domain/AIAnswer.swift` | `AnswerKind`、`AnswerSourceMode`、`AnswerStatus`（含 `.cancelled`）、`AIAnswer` |
| `Domain/AnswerProposal.swift` | `AnswerProposal` |
| `Domain/PreparedDocument.swift` | `PreparedDocument` |
| `Domain/KnowledgeChunk.swift` | `KnowledgeChunk`、`KnowledgeHit` |
| `Session/AutoAnswerPolicy.swift` | 默认 2.2s / 25s / 900 / 4 |
| `Session/SessionScheduling.swift` | `@MainActor protocol SessionScheduling` + `TaskSessionScheduler`（Task.sleep 生产实现） |
| `Session/QuestionDetector.swift` | 问号 / wh 与助动词词边界 / 请求祈使 / 短语；中文仅认「？」 |
| `Session/ParagraphAggregator.swift` | 问句立即；陈述 pending、2.2s 重置、25s/900 字符强制 flush；pending 并入 question 上下文且不单独回答；重复 id 忽略；`suspend()`/`reset()`；上下文最近 4 条；`@MainActor` 回调 |
| `AI/AnswerTagParser.swift` | 逐字符安全解析 `<use>/<sources>/<zh>/<en>`；代码围栏；尾部分片标签剥离；正文轻清洗；`finish` 来源校验/去重/最多 3 个/降级 `general`/标题映射/纯文本容错；幂等 |
| `AI/SSEDecoder.swift` | 增量 SSE 行状态机（CRLF 跨 chunk、多行 data、注释、空行、`[DONE]`、EOF、错误帧、行长度上限）；非流式 JSON 回退；自动检测；`deltas(from:contentType:) -> AsyncThrowingStream`（取消安全） |
| `AI/LLMURLNormalizer.swift` | baseURL trim → https 校验 → `/chat/completions` 归一化；错误类型中文说明 |
| `AI/AnswerPromptBuilder.swift` | docs/05 §2 system prompt 逐字；QUESTION/STATEMENT user 模板；QA/NOTE 候选块；target 1500、context 4×300、候选 8×1500/总 6000 防御截断；`ChatMessage` Codable |
| `Engines/Xunfei/XunfeiAuth.swift` | RFC1123（en_US_POSIX + UTC）、签名字符串、HMAC-SHA256、authorization、URLComponents 签名 URL；endpoint/serviceId 常量标注待验证 |
| `Engines/Xunfei/XunfeiResultAssembler.swift` | 归一化 fragment 类型；apd/rpl/rg；全量/增量识别；翻译快照（不拼接 dst）；中英 final 对齐（250ms 默认窗口 + tick）；finish/isLast；重复 final 防御；稳定/新 id |
| `Knowledge/KnowledgePackV1.swift` | `KnowledgeImportError`（中文可读）；JSON 知识包校验（schemaVersion=1、必填、重复 id、类型、QA/note 规则、未知字段忽略、10MB、2000 条警告）；chunk 构造（id=`packID/itemID`） |
| `Knowledge/KnowledgeChunker.swift` | 标题分节、段落合并、600–1000 目标、1500 硬上限、句子边界优先、超长句硬切、80–120 重叠、空块过滤 |
| `Knowledge/KnowledgeImporter.swift` | `importJSON` / `importMarkdown` / `importText` / `importFile`（扩展名分派、10MB、空内容、stableID=md-文件名-SHA256 前 16 hex） |

### 1.2 新增测试（`JingYiTests/`）

- 测试类：`QuestionDetectorTests`、`ParagraphAggregatorTests`、`AnswerTagParserTests`、`SSEDecoderTests`、`URLNormalizationTests`、`XunfeiAuthTests`、`XunfeiResultAssemblerTests`、`KnowledgeImporterTests`、`AnswerPromptBuilderTests`（共 179 个 `func test…` 方法）。
- Helpers：`ManualSessionScheduler`（手动时钟，不真实 sleep）、`TestFixtures`（bundle → `#filePath` 回退）。
- Fixtures：
  - `XunfeiSyntheticFixtures.swift`：**SYNTHETIC**，依据 docs/03 §2.4 文字描述构造，非真实讯飞响应；
  - `prepared-content.sample.json`、`prepared-content.half-covered.sample.json`、`lecture-notes.sample.md`：从 v1.2 复制，SHA256 与源文件一致（脚本校验）。
- 关键覆盖：
  - `AnswerTagParser` 逐字符/1–7 分块稳定；prepared/mixed/general；sources none/未知/部分合法/重复去重/超 3 个/非法 token；`.prepared`/`.mixed` 无合法来源 → `.general`；`mode == nil` → `.general`；缺语言保留；无标签纯文本容错；代码围栏；`zh` 未闭合接 `en`；`x < y` 保留；协议标签不泄露；`finish` 幂等；
  - `ParagraphAggregator` 2.2s 重置、25s 墙钟强制（1s 连续 final 场景，最后等待被截为 1.0s）、900 字符强制、问句立即、pending 成为 question 上下文且不单独回答、上下文最多 4 条 + pending、重复 final 忽略、suspend/reset；
  - `SSEDecoder` 全部 docs/03/06 场景 + 异步取消；
  - `XunfeiAuth` 固定 dummy 值对 Python 独立计算向量做稳定断言（`c03tsIoiNlH0ygKlqzqS04g9NEvQRNSSlu2XsUGFP8I=` 等，无真实密钥）；
  - `KnowledgeImporter` 主 sample 7 chunks + bio-q12、half-covered 1 chunk + half-q1 且主 sample 未改、Markdown 分块与重叠、全部错误分支、importFile 分派；
  - `AnswerPromptBuilder` system prompt 逐字、两种任务模板、候选与上下文预算、不泄露内部 ID、可疑指令仅位于数据段。

## 2. 实际运行的命令与结果

| 命令 | 结果 |
|---|---|
| `python .comate/specs/jingyi-m1-pure-logic/verify_static.py` | **21 passed, 0 failed**；发现 33 个 Swift 文件、179 个测试方法；退出码 0 |
| `python .comate/specs/jingyi-m0-skeleton/verify_static.py` | **50 passed, 0 failed**（M1 新增文件未破坏工程骨架）；退出码 0 |
| `python .comate/specs/jingyi-m1-pure-logic/compute_xunfei_expected.py` | 生成 dummy 签名期望值（TS 1639366643 → `Mon, 13 Dec 2021 03:37:23 GMT`、SIG `c03tsIoiNlH0ygKlqzqS04g9NEvQRNSSlu2XsUGFP8I=`；单数字日期补零向量 `CO/Mrux9gh5vHgqXfBZsSMX1IGm8pPOmuPXuKTKcqg0=`；自定义路径向量 `fZDe6SBkO2c8IihrgfSgZxGHd55r3meVfEEWziAsQmU=`）；确认两个 v1.2 sample JSON 可解析（7 items / 1 item） |
| 环境检查 | `xcodebuild` MISSING、`xcrun` MISSING、`swift` MISSING、`swiftc` MISSING；Python 3.13.17；Windows 11；无真实凭证 |

M1 静态校验通过项（摘要）：必需文件、fixture 与 v1.2 字节哈希一致、JSON 可解析、全部 Swift 注释/字符串（含多行与插值）/括号结构扫描、仅 Apple 框架 import（Foundation/CryptoKit/SwiftUI/XCTest）、无第三方依赖 import、无声审计（无 `AVSpeechSynthesizer`/`AVAudioPlayer`/`AVAudioEngine`/`AVAudioSession`/`AVAudioPCMBuffer`/`AVAudioFile`/`AudioServicesPlaySystemSound`/`Speech`；无 `AVFoundation`/`Speech` import；无 `URLSession`）、无密钥样式字面量（仅 `test-api-key`/`test-api-secret` 测试 dummy）、**systemPrompt 与 docs/05 §2 逐字完全一致**、user 模板/指令与 docs/05 §3 一致、关键测试方法全部存在。

**再次强调**：以上是静态检查，不是 Swift 编译或 XCTest 执行结果。

## 3. 未运行 / 待验证项

| 项目 | 状态 | 原因 |
|---|---|---|
| `xcodebuild build`（iPad Simulator） | **待验证** | 当前 Windows 环境无 Xcode/Swift |
| `xcodebuild test`（3 条 M0 冒烟 + 179 个 M1 测试方法） | **待验证** | 同上；可能存在未发现的 Swift 类型/语法/隔离细节错误 |
| App 在 iPad 模拟器启动 | **待验证** | 同上（App 仍是占位画面） |
| 讯飞真实响应的 JSON 解码（wire → 归一化 fragment） | **待验证** | M1 未实现 wire decoder（M2）；无凭证/无真实脱敏 fixture；`XunfeiSyntheticFixtures` 为合成数据 |
| 讯飞真实接口参数（方向、`ist.*`、`streamtrans.from/to`、`tts` 是否必传、serviceId） | **待验证** | 以用户控制台当天文档为准；M2 做真实 spike 后固化到 `XunfeiWireModels` |
| 讯飞翻译 `dst` 快照语义与 `rg` 为 Character 区间 | **待验证** | 当前按 docs/03 文字描述假设；M2 真实 fixture 复核并修正 |
| DeepSeek 流式 / 测试连接 | **待验证** | M3 接入 |
| 备课检索（BM25 + NLEmbedding + RRF）、mixed 端到端 | **待验证** | M4；M1 仅解析 half-covered schema 并保留夹具 |
| 无音频播放的全量审计 | 已验证（M1 静态） | 按约定 M2 起每轮继续执行 |
| 真机验收 docs/06 §3.1–3.6 | **待验证** | M6 |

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

预期（**尚未验证**）：`BUILD SUCCEEDED`；`TEST SUCCEEDED`，3 条冒烟 + 9 个 M1 测试类全部通过。若出现编译/测试失败，以 Mac 实际输出为准修复；不得视为已通过。

## 5. 风险与假设

| 编号 | 内容 | 处理 |
|---|---|---|
| M1-1 | 无 Swift 编译器：类型推断、协议隔离（`@MainActor` 测试类）、`SSEDecoder` 泛型 async 捕获、CryptoKit 调用、XCTest API 均未经编译验证 | 已做人工审阅 + Python 结构扫描；**待 Mac `xcodebuild build/test`** |
| M1-2 | 讯飞真实响应字段（`ws`/`pgs`/`rg`/`sub_end`/`ls`/`src`/`dst`/`is_final`）未验证 | M2 实现 `XunfeiWireModels` 解码并保存脱敏真实 fixture，替换/补充合成 fixture |
| M1-3 | `XunfeiAuth` 期望签名由 Python 独立计算，Swift CryptoKit 输出未实际运行核对 | Mac 测试运行后确认；算法为标准 HMAC-SHA256 + RFC1123 UTC |
| M1-4 | `rg` 按 Character 区间、`dst` 按当前句快照合并 | 已在代码注释与 doc.md 标注假设；M2 真 fixture 验证 |
| M1-5 | `XunfeiResultAssembler` 对重复 trailing final 的抑制仅覆盖「当前无新句」场景；协议级重复帧（相同 sid/sn）由 M2 adapter 去重 | docs/03 §2.5 要求 adapter 去重；M2 实现 |
| M1-6 | `KnowledgeChunk` id 采用 `packID/itemID` 前缀（docs/04 允许加前缀避免冲突）；Markdown stableID 为 `md-文件名-内容哈希前16位` | 后续 M4 检索测试按 `hasSuffix`/包含匹配；如用户希望 chunk id 直接等于 itemID 可在 M4 前调整 |
| M1-7 | `TaskSessionScheduler` 使用 `Task.sleep` 生产调度；`Task` 随会话生命周期取消 | M2/M3 接入 coordinator 时验证后台取消；测试使用 `ManualSessionScheduler` |

## 6. 下一步（M2，待用户确认后开始）

1. 收到用户确认/凭证后：先做讯飞真实接口 spike（以控制台当天文档为准），记录方向/参数/响应形态，保存脱敏 fixture。
2. 实现 `XunfeiWireModels`（请求帧配置集中：方向、`ist`、`streamtrans`、是否传 `tts`、首/中/末帧状态）+ wire 解码（Base64 → 归一化 fragment → `XunfeiResultAssembler`）+ `XunfeiTranslationEngine`（WebSocket、重连退避、backpressure、丢弃 `tts_results`）。
3. 实现 `AudioCaptureService`（AVAudioApplication 权限、AVAudioSession `.playAndRecord` 只输入、AVAudioConverter → 16k PCM16 40ms 1280 字节 chunk、中断/路由变化）与 `MockTranslationEngine`。
4. 临时 `SubtitleStageView` 接入 Mock/真实字幕；**开始全量无声审计**并更新 README 验证矩阵。
