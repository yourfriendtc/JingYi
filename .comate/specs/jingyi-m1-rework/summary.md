# 静译 iPad · M1 返工总结（jingyi-m1-rework）

日期：2026-12-27
状态更新（2026-12-27）：**M1 已完成真实编译与全量单测** —— Codemagic macOS + Xcode 16.4 + iPad Pro 11-inch (M4) 模拟器，提交 `0f8c40e`，254 个测试全部通过（254/254），日志 `TEST SUCCEEDED`；真机音频与真实讯飞接口仍待验证。
范围：仅 M1 返工（按用户评审意见），**未进入 M2**。
历史结论（当时）：全部返工项已改完并补充测试；Windows 上静态校验通过；Xcode 编译与 XCTest 尚未运行。M1 暂不验收，等待返工确认后再讨论 M2。
规格基线：`JingYi-iPad-Framework-v1.2/JingYi-iPad-Framework/`（v1.1 不再采用）。

## 1. 返工项与实现结果

### 1.1 R1 `XunfeiResultAssembler` 句子状态机（按 `sentenceKey`）

修改文件：`JingYi/Engines/Xunfei/XunfeiResultAssembler.swift`

- `XunfeiRecognitionFragment` / `XunfeiTranslationFragment` 增加必填 `sentenceKey: String`（同一句识别与翻译必须同 key；不同句必须不同；M2 wire decoder 从真实协议字段/句序生成，合成 fixture 使用 `s1`/`s2`）。
- 删除扁平字段与按文本判重的 `lastFinalized`（不再有 `incoming == last.english` / `last.chinese` 之类的文本比较）。
- 新状态机：`current: SentenceState?`（key、id、english、chinese、englishFinal、chineseFinal、englishFinalAt、lastEmitted）+ `draining: [SentenceState]`（新句已开始、仍在等待迟到译文/对齐窗口的旧句）+ `closedKeys: Set<String>`。
- 规则：
  - 已关闭句（曾发 final）的迟到/重复识别或翻译一律按 key 丢弃；
  - 同文本不同 `sentenceKey` 各自走完 partial → final，id 不同；
  - 识别/翻译片段按 key 合并；翻译可先于识别到达（按 key 建句等待）；
  - 新句开始（不同 key 的识别/译文）时 `retireCurrent(now:)`：旧句无英文直接关闭丢弃；有英文则补标记 `englishFinal`，若译文已 final 或对齐窗口已过则立刻发旧句 final 并关闭，否则移入 `draining`；
  - 旧句（draining）的迟到译文/识别按旧 key 归并回旧句自身，**绝不进入当前新句**；旧句中英均 final 或窗口到期（`tick`）时发旧句 final；新句成句前先 `flushAllDraining()` 保持句序；
  - `rpl` 统一走 `isValidReplacement`（`rg` 必须为 2 元素、`0 <= start <= end <= 当前英文 Character 数`），非法 `rpl` 整帧忽略：不合并、不切换句子、不设置 final、不触发对齐；
  - `mergeRecognition` 返回 `RecognitionMergeOutcome`（`.merged(String)` / `.rejectedReplacement`）；
  - 保留对齐窗口 `tick(now:)`、`finish()`、`isLast`、`reset()`（reset 清空 current/draining/closedKeys 以支持重连复用 key）与兼容计算属性 `english`/`chinese`/`currentID`/`currentSentenceKey`/`drainingCount`。
- 测试：`JingYiTests/Fixtures/XunfeiSyntheticFixtures.swift` 全部片段加 key；`JingYiTests/XunfeiResultAssemblerTests.swift` 既有用例全部适配并新增：
  - `testSameTextDifferentSentenceKeysEachEmitFinal`
  - `testDuplicateFinalForClosedSentenceKeyIsIgnoredByIdentity`
  - `testLateTranslationForOldSentenceDoesNotEnterNewSentence`
  - `testLateOldTranslationFinalizesOldSentenceWithoutLeakingIntoNewSentence`
  - `testRetiredSentenceFinalizesByAlignmentWindowIfTranslationNeverArrives`
  - `testNewerSentenceFinalFlushesOlderDrainingSentenceFirst`
  - `testLateRecognitionForClosedSentenceIsIgnored`
  - `testInvalidReplacementNeverSetsFinal`
  - `testTranslationBeforeRecognitionMergesBySentenceKey`

### 1.2 R2 JSON `note` 走 `KnowledgeChunker` 分块 + chunk ID 冲突

修改文件：`JingYi/Knowledge/KnowledgePackV1.swift`

- `note` 分支不再整段生成一个 chunk：调用 `KnowledgeChunker.chunk(markdown: text, documentTitle: packTitle)`，对每个 draft 生成一个 `KnowledgeChunk`：
  - 首块 ID = `packID/itemID`，后续 = `packID/itemID#chunk-{draftIndex}`；
  - `itemTitle = draft.sectionTitle ?? item.title`（继承标题；无标题时 `documentTitle` 仍为知识包标题）；
  - `order = chunks.count`（跨 item 连续从 0 递增）；`body = draft.body`（≤ 1500）；`aliases`/`keywords` 继承；
  - draft 为空 → `.invalidItem(index:reason:"text 无法分块")`。
- 新增 `KnowledgeImportError.chunkIDConflict(index:id:)`（中文说明）；整包维护 `seenChunkIDs`，QA 与 note 的每个 chunk ID 都会登记，任何冲突整包拒绝导入（不半导入）。
- 测试（`KnowledgeImporterTests`）：
  - `testJSONNoteIsChunkedWithHardLimitInheritedTitleUniqueIDsAndContinuousOrder`（4 段长 note → 多块、≤1500、标题继承、ID 唯一且按 `#chunk-N` 递增、order 连续、含 overlap）；
  - `testJSONNoteChunkIDConflictWithExplicitItemIDRejected`（长 note 的 `#chunk-1` 与显式 item id 冲突 → `.chunkIDConflict`）。

### 1.3 R3 统一上下文：总 4 条（含 pending）

修改文件：`JingYi/Session/ParagraphAggregator.swift`

- `emitQuestion` 删除「排除 pending 的最近 4 条 + 追加 pending」逻辑，改为 `Array(finalsBefore(question.id).suffix(contextLimit))`；pending 陈述本身已在 `finalHistory` 中，因此自然包含在最近 4 条内，总数不超过 `contextCount`（默认 4）。
- statement 仍为 `finalsBefore(firstAnchor.id).suffix(contextLimit)`。
- 测试（`ParagraphAggregatorTests`）：
  - 用 `testQuestionContextIsCappedAtFourIncludingPending` 替换旧用例（5 条已 flush + 2 条 pending + question → 恰好 `[flushed[3], flushed[4], pendingA, pendingB]`，共 4 条）；
  - 新增 `testQuestionContextIncludesPendingWithinFourWhenEarlierFinalsExist`（3 条已 flush + 3 条 pending → 最近 4 条 `[flushed[2], pA, pB, pC]`）；
  - 既有 `testPendingStatementsBecomeQuestionContextAndAreNotAnsweredSeparately` 保持通过语义（2 条 pending → context 就是这 2 条）。
- 说明：该规则按用户 2026-12-27 返工指令执行，覆盖 v1.2 docs/02 §5.4 / docs/05 §3.4 的旧表述；未修改规格原文，已记录在 rework doc 与 README。

### 1.4 R4 `XunfeiAuth` 查询参数 `+` → `%2B`

修改文件：`JingYi/Engines/Xunfei/XunfeiAuth.swift`

- 新增私有 `queryUnreservedBytes` 与 `static func percentEncodeQueryComponent(_:)`：按 UTF-8 字节编码，仅保留 `A-Z a-z 0-9 - . _ ~`，其余输出大写 `%XX`（`+` → `%2B`、`/` → `%2F`、`=` → `%3D`、空格 → `%20`、`日` 等 → `%XX`）。
- `signedURL` 用严格编码后的 `name=value&...` 写入 `components.percentEncodedQuery`，不再直接 `components.queryItems = items`（避免 Foundation 允许 query 中出现裸 `+`）。
- 向量（Python 独立计算，见 `.comate/specs/jingyi-m1-rework/compute_rework_vectors.py` / `vectors.json`）：
  - dummy `test-api-key` / `test-api-secret`（无 `+`）：原始 URL 与 Python 完全一致；
  - 含 `+` dummy `test-key~` / `test-api-secret`：`authorization` base64 为 `YXBpX2tleT0idGVzdC1rZXl+Iiwg...`，原始 URL 中编码为 `...dGVzdC1rZXl%2BIiw...`，query 中无裸 `+`。
- 测试（`XunfeiAuthTests`）新增：
  - `testSignedURLRawStringMatchesDummyVector`（完整原始 URL 断言）；
  - `testSignedURLPercentEncodesPlusAs2BInRawURL`（`%2B`、无裸 `+`、完整原始 URL、URLComponents 解码还原含 `+` 授权）；
  - `testPercentEncodeQueryComponentEncodesPlusAndReservedCharacters`。

### 1.5 R5 其余 P1

| P1 项 | 修改文件 | 实现 | 新增测试 |
|---|---|---|---|
| 文字入口 10MB 检查 | `JingYi/Knowledge/KnowledgeImporter.swift` | `importMarkdown` 入口 `guard text.utf8.count <= maxFileSize else { throw .fileTooLarge }`；`importText` 委托 `importMarkdown` 同样受限 | `testMarkdownAndTextEntryRejectOver10MBByUTF8Bytes`（含 3 字节中文字符验证按 UTF-8 字节而不是 Character 数） |
| 可选/必填字段类型校验 | `JingYi/Knowledge/KnowledgePackV1.swift` | 新增 `requiredString` / `optionalString` / `optionalStringArray`：`title`、`aliases`、`keywords`（所有 item）与 `answerZh`、`answerEn`（qa）存在但类型错误（含 null、数组元素非字符串）抛 `.invalidItem` 明确中文原因；`id`/`type`/`question`/`text` 类型错误也给明确原因；未知字段仍忽略 | `testOptionalFieldTypeErrors`、`testRequiredFieldTypeErrors` |
| chunk ID 冲突 | `JingYi/Knowledge/KnowledgePackV1.swift` | 见 1.2 `seenChunkIDs` / `chunkIDConflict` | `testJSONNoteChunkIDConflictWithExplicitItemIDRejected` |
| overlap 预算 | `JingYi/Knowledge/KnowledgeChunker.swift` | `pack` 预留 `overlapMax + 1` 预算（`packMaxChars = max(minChars, hardMax - overlapReserve)`，`targetLimit = min(targetMaxChars, packMaxChars)`）；`applyOverlap` 计算 `remainingBudget = hardMax - body.count - 1`，不足 `overlapMinChars` 跳过，否则以 `min(overlapMaxChars, remainingBudget)` 作为 `maxChars` 提取前块后缀（`overlapSuffix(from:maxChars:config:)` 最终校验 `overlapMin <= count <= maxChars`），保证任何块 ≤ 1500 | `testOverlapRespectsRemainingHardLimitBudget`（1399 + 1389 → overlap 80–110、总长 ≤1500、重叠为前块后缀）、`testOverlapSkippedWhenRemainingBudgetBelowMinimum`（1399 + 1449 → 预算 50 <80，不加重叠） |
| context 协议标签清洗 | `JingYi/AI/AnswerPromptBuilder.swift` | 新增 `stripProtocolTags(_:)`：用大小写不敏感正则移除 `<use>/<sources>/<zh>/<en>` 完整配对块，再移除残留开/闭标签；`renderContext` 对英文/中文先清洗再单行化与 300 字符截断；`x < y` 等普通文本保留 | `testContextStripsProtocolTagsButPreservesOrdinaryAngleBrackets`、`testStripProtocolTagsHandlesStrayAndUnclosedTags` |
| 空壳候选 | `JingYi/AI/AnswerPromptBuilder.swift` | 新增 `hasUsableContent(_:)`：QA（question 非空）需至少一个非空 answerZh/answerEn/body；note（question nil 或空白）需 body 非空；`renderCandidates` 先 `filter` 再 `prefix(8)`；`renderCandidate` 对空白 question 走 NOTE 分支 | `testEmptyShellCandidatesAreOmitted`、`testAllEmptyShellCandidatesRenderNone`、`testCandidateWithBlankQuestionRendersAsNote`、`testCandidateLimitAppliesAfterFilteringEmptyShells` |

同时更新既有断言：`testUnknownFieldsIgnoredAndTextCleaned` 的 note body 改为分块器输出 `"line 1\nline 2"`，并断言 `itemTitle == "Note"`；`testErrorDescriptionsAreNonEmpty` 加入 `chunkIDConflict`。

## 2. 实际修改文件清单

源码（`JingYi/`）：
- `JingYi/Engines/Xunfei/XunfeiResultAssembler.swift`（重构）
- `JingYi/Engines/Xunfei/XunfeiAuth.swift`（严格 query 编码）
- `JingYi/Knowledge/KnowledgePackV1.swift`（note 分块、chunkIDConflict、字段类型校验）
- `JingYi/Knowledge/KnowledgeChunker.swift`（overlap 预算）
- `JingYi/Knowledge/KnowledgeImporter.swift`（文字入口 10MB 检查）
- `JingYi/Session/ParagraphAggregator.swift`（统一 context 4 条含 pending）
- `JingYi/AI/AnswerPromptBuilder.swift`（protocol tag 清洗、空壳候选过滤、空 question 分支）

测试（`JingYiTests/`）：
- `JingYiTests/Fixtures/XunfeiSyntheticFixtures.swift`（句 key）
- `JingYiTests/XunfeiResultAssemblerTests.swift`（适配 + 9 个新测试）
- `JingYiTests/KnowledgeImporterTests.swift`（更新 + 7 个新测试 + 2 个 helper）
- `JingYiTests/ParagraphAggregatorTests.swift`（替换 1 个 + 新增 1 个测试）
- `JingYiTests/XunfeiAuthTests.swift`（3 个新测试 + 独立向量常量）
- `JingYiTests/AnswerPromptBuilderTests.swift`（6 个新测试）

文档 / 校验：
- `README.md`（状态、验证矩阵、项目树、静态校验命令、待验证清单、里程碑表）
- `.comate/specs/jingyi-m1-rework/doc.md`、`tasks.md`、`summary.md`、`verify_static.py`、`compute_rework_vectors.py`、`vectors.json`
- `.comate/specs/jingyi-m1-pure-logic/verify_static.py`（同步测试方法清单：重命名 context 测试、补充新增鉴权测试）

未修改：v1.2 规格目录、v1.2 samples、`project.pbxproj` / plist / scheme、`JingYi-iPad-Framework-v1.1`。

## 3. 实际运行的命令与结果

| 命令 | 结果 |
|---|---|
| `python .comate/specs/jingyi-m1-rework/verify_static.py` | **49 passed, 0 failed**；发现 208 个测试方法（205 个 M1 测试 + 3 条 M0 冒烟）、33 个 Swift 文件；退出码 0 |
| `python .comate/specs/jingyi-m1-pure-logic/verify_static.py` | **21 passed, 0 failed**；发现 205 个 M1 测试方法；退出码 0 |
| `python .comate/specs/jingyi-m0-skeleton/verify_static.py` | **50 passed, 0 failed**；退出码 0 |
| `python .comate/specs/jingyi-m1-rework/compute_rework_vectors.py` | 生成 `vectors.json`：dummy 与 plus dummy 的 signature / authorizationOrigin / authorization / raw URL；确认 plus authorization 含 `+`、raw URL 含 `%2B` 且 query 无裸 `+` |
| 环境检查（前序已确认） | Windows 11 + Python 3.13.17；`xcodebuild` / `xcrun` / `swift` / `swiftc` 均 MISSING；无真实凭证 |

返工静态校验覆盖（49 项摘要）：
- 文件存在、v1.2 fixture 字节哈希未变、Swift 注释/字符串/括号结构扫描、仅系统框架 import、无声审计（无 `AVSpeechSynthesizer`/`AVAudioPlayer`/`AVAudioEngine`/`AVAudioSession`/`Speech` 等；仍无 `AVFoundation`/`URLSession`）、无密钥样式字面量；
- 源码断言：`sentenceKey` 字段 ×2、`SentenceState` + `closedKeys` + `draining` + `retireCurrent`、`closedKeys.contains(key)`、无 `lastFinalized` / `incoming == last.*`、`isValidReplacement` + `.rejectedReplacement`、JSON note 调用 `KnowledgeChunker.chunk`、`#chunk-`、`chunkIDConflict`、`requiredString`/`optionalString`/`optionalStringArray`、`text.utf8.count <= maxFileSize`、`overlapReserve`/`remainingBudget`/`maxOverlap`、`finalsBefore(question.id).suffix(contextLimit)` 且无 `pendingContext`/`pendingIDs`、`percentEncodeQueryComponent` 且无 `components.queryItems = items`、`stripProtocolTags`、`hasUsableContent` + 过滤后 `prefix`；
- Python 独立复算 dummy / plus dummy 向量，并与 `XunfeiAuthTests.swift` 中 4 个常量逐字比对；
- 返工新增测试方法全部存在；`systemPrompt` 仍与 docs/05 §2 逐字一致。

**这些是静态检查与 Python 向量核对，不是 Swift 编译，也不是 XCTest 执行结果。**

## 4. 未运行 / 待验证项

| 项目 | 状态 | 说明 |
|---|---|---|
| `xcodebuild build`（iPad Simulator） | **待验证** | 当前 Windows 环境无 Xcode/Swift；本轮改动未经编译，可能存在类型/API 细节错误（例如 `UnicodeScalar(UInt8)`、`NSRegularExpression`、`percentEncodedQuery`、`@MainActor` 测试等） |
| `xcodebuild test`（3 条 M0 冒烟 + 205 个 M1 测试方法 = 208） | **待验证** | 未运行；特别是 `XunfeiResultAssembler` 状态机、`KnowledgeChunker` overlap 预算后的分块断言、`XunfeiAuth` raw URL 断言、`stripProtocolTags` 正则行为需 Mac 实际确认 |
| 讯飞真实响应字段与 `sentenceKey` 映射 | **待验证** | 无凭证、未做真实 spike；M1 仅用合成 fixture（s1/s2）验证句子状态机；M2 wire decoder 负责从真实字段/句序生成归一化 key |
| 讯飞真实接口参数/endpoint/`tts` 是否必传/最大连接时长 | **待验证** | 保持待验证；M1 未接真实网络 |
| `XunfeiAuth` 严格编码与真实服务兼容性 | **待验证** | 签名算法未变；`+`→`%2B` 为 RFC 3986 编码，真实连接待 M2 |
| 真实 DeepSeek / 备课检索 / 真机验收 | **待验证** | M3/M4/M6 范围 |
| 跨文档 / 跨知识包 chunk ID 全局冲突 | 未覆盖 | M1 仅保证单次导入内唯一（新增 `chunkIDConflict`）；M4 `KnowledgeStore` 处理同 stableID 替换与全局唯一 |
| 统一 context 与 v1.2 文档旧表述差异 | 已按用户指令实现 | 未改规格原文；记录于 rework doc 与 README，等待用户确认 |

## 5. 下一步

- **不进入 M2**。等待用户对本次 M1 返工的确认。
- 用户在 Mac 上执行验证命令（同 README）：
  ```bash
  xcodebuild -project JingYi.xcodeproj -scheme JingYi -destination 'generic/platform=iOS Simulator' build
  xcodebuild -project JingYi.xcodeproj -scheme JingYi -destination 'platform=iOS Simulator,name=<iPad 模拟器名称>' test
  ```
- 若 Mac 出现编译或测试失败，请提供 `xcodebuild` 输出，先修复 M1 再进入 M2；M2 仍按计划做讯飞真实接口 spike（有凭证时）、`XunfeiWireModels` + `XunfeiTranslationEngine` + `AudioCaptureService` + Mock + 临时字幕界面，并从 M2 起继续每轮无声审计。
