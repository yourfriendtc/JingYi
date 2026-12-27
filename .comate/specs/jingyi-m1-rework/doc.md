# 静译 iPad · M1 返工（jingyi-m1-rework）

日期：2026-12-27
范围：**仅 M1 返工**，不进入 M2；不新增网络/音频/UI/Keychain 代码。
唯一规格基线：`JingYi-iPad-Framework-v1.2/JingYi-iPad-Framework/`（v1.1 不再采用）。
流程说明：用户已明确指令「先做 M1 返工……完成后报告实际修改文件、静态校验结果……等返工确认后再讨论 M2」，
因此本轮按该指令连续完成 doc → tasks → 实现 → 静态校验 → summary，不在中间停下等待确认；
「Xcode 编译 / XCTest 未运行」的未验证标记保持不变。

## 1. 需求场景与处理逻辑

用户对 M1 的评审结论为「暂不验收」，要求返工以下 5 组问题（含 6 个 P1）：

1. **R1 `XunfeiResultAssembler` 句子状态机**
   - 禁止按「文本相同」忽略 final（删除 `incoming == last.english` / `incoming == last.chinese` 这类文本判重）。
   - 识别与翻译片段都带句身份 `sentenceKey`；识别/翻译按 `sentenceKey` 归并到同一句。
   - 同文本不同句（不同 `sentenceKey`）必须各自产生自己的 final（不同 caption id）。
   - 新句开始后，迟到的旧句译文（旧 `sentenceKey`）不得进入新句；旧句识别/重复帧同样按 key 丢弃。
   - 非法 `rpl`（缺 `rg`、`rg.count != 2`、`start < 0`、`end < start`、`end > 当前英文长度`）整帧忽略，
     **不得改变状态、不得设置 final、不得触发 final**。
   - 同一句 final 只发一次（按句身份/关闭集合抑制重复 final，而不是按文本）。
2. **R2 JSON note 必须走 `KnowledgeChunker` 分块**
   - JSON `note` 条目的 `text` 不再整段生成单个 chunk，而是调用 `KnowledgeChunker.chunk`。
   - 每个 note chunk：正文 ≤ 1500 字符；继承标题（`draft.sectionTitle ?? item.title`，无 item 标题时
     `documentTitle` 仍为知识包标题）；chunk ID 唯一；`order` 在整包内连续（从 0 递增，跨 item 不重置）。
3. **R3 统一上下文**
   - 用户决策：**总 context 最多 4 条，包含 pending**（覆盖 v1.2 docs/02 §5.4 与 docs/05 §3.4 中
     「4 条更早 final + pending」的旧表述）。
   - `ParagraphAggregator` 生成 question 时仅取 `finalsBefore(question.id).suffix(contextCount)`；
     pending 陈述本身已在 final 历史中，因此自然包含在最近 4 条内，不再额外追加 pending。
   - statement 继续取目标之前最近 `contextCount` 条 final；总条数 ≤ 4。
   - 更新相关测试与注释。
4. **R4 `XunfeiAuth` 查询参数 `+` 编码**
   - 保证 URL query 中的 `+` 一定编码为 `%2B`（base64 的 `+`、`/`、`=` 及日期中的空格/逗号/冒号都可安全编码）。
   - 实现方式：对 query 的 name/value 使用严格 RFC 3986 unreserved 百分号编码（只保留 `A-Z a-z 0-9 - . _ ~`），
     写入 `URLComponents.percentEncodedQuery`，不依赖 `URLComponents.queryItems` 对 `+` 的默认处理。
   - 用包含 `+` 的 dummy 凭证计算出的 `authorization` base64（`test-key~` / `test-api-secret`）断言**原始 URL 字符串**
     含 `%2B` 且 query 中无裸 `+`；并断言完整 raw URL 与 Python 独立计算值一致。
5. **R5 其余 P1**
   - **文字入口 10MB 检查**：`importMarkdown` / `importText` 在分块前检查 `text.utf8.count <= 10 MB`，超限抛
     `.fileTooLarge`。
   - **可选字段类型校验**：KnowledgePackV1 中 item 的 `title`、`aliases`、`keywords`（所有 item）与
     `answerZh`、`answerEn`（qa）在存在但不是正确类型（字符串 / 字符串数组）时，抛
     `.invalidItem(index:reason:)` 明确中文原因；required 字段（`id`/`type`/`question`/`text`）类型错误也用明确原因，
     不再静默当缺失/忽略。未知字段继续忽略。
   - **chunk ID 冲突**：同一知识包内维护 `seenChunkIDs`；QA 与 note 分块生成的每个 chunk ID 必须唯一；
     note 拆分后产生的 `packID/itemID#chunk-N` 若与其它 item 的显式 ID 冲突，抛
     `.chunkIDConflict(index:id:)`，整包拒绝导入（不半导入）。
   - **overlap 预算**：`KnowledgeChunker` 打包时为相邻块重叠预留预算（默认 `hardMax - (overlapMax + 1)`），
     应用重叠时按「当前块剩余硬上限预算」裁剪可重叠长度；剩余预算 < `overlapMinChars` 时不加重叠；任何块仍 ≤ 1500；重叠长度落在 80–120（或剩余预算）内。
   - **context 协议标签清洗**：`AnswerPromptBuilder` 渲染 LIVE CONTEXT 前剥离 `<use>…</use>`、`<sources>…</sources>`、
     `<zh>…</zh>`、`<en>…</en>` 块及残留协议标签（大小写不敏感），保留普通 `<`（如 `x < y`）与正文。
   - **空壳候选**：`AnswerPromptBuilder.renderCandidates` 过滤没有实质内容的候选（QA：question 为空或
     answers/body 全空；note：body 为空/纯空白），先过滤再取前 8 个，避免空壳占用候选位/预算；全部为空写 `none`。

## 2. 架构与技术方案

- 全部改动仍位于纯逻辑模块，无新增依赖、无网络/音频/UI 代码；只用 Foundation / CryptoKit（已有）。
- **XunfeiResultAssembler**：由「单句可变字段 + 按文本 lastFinalized 判重」重构为「当前句 `SentenceState` + draining 旧句队列 + 已关闭句 key 集合」：
  - `XunfeiRecognitionFragment`、`XunfeiTranslationFragment` 增加必填 `sentenceKey: String`（由 M2 wire decoder
    从协议句标识/句序生成；同一句识别与翻译必须使用相同 key；M1 合成 fixture 使用 `"s1"`/`"s2"`）。
  - 状态：`current: SentenceState?`（key、id、english、chinese、englishFinal、chineseFinal、englishFinalAt、lastEmitted）、
    `draining: [SentenceState]`（新句已开始、但仍在等待迟到译文/对齐窗口的旧句，旧→新）、`closedKeys: Set<String>`。
  - 每个 fragment 先判 closed（迟到/重复）→ key 命中 draining 时归并回旧句（不进入新句）→ 校验 rpl →
    必要时 `retireCurrent(now:)` 切换句子 → 按 key 合并 → 发射 partial/final。
  - `mergeRecognition` 返回 `.merged(String)` / `.rejectedReplacement`；rpl 合法性统一用 `isValidReplacement`。
- **KnowledgePackV1**：note 分支调用 `KnowledgeChunker.chunk`，为每个 draft 生成 chunk；维护 `seenChunkIDs`；
  可选字段用抛错式读取器（`readOptionalString` / `readOptionalStringArray` / `readRequiredString`）。
- **KnowledgeChunker**：`pack` 使用 `packMaxChars = max(minChars, hardMax - (overlapMax + 1))` 作为合并上限
  （单块仍受 hardMax 约束）；`applyOverlap` 计算 `remaining = hardMax - body.count - 1`，仅当
  `remaining >= overlapMinChars` 时，以 `maxChars = min(overlapMaxChars, remaining)` 提取前块后缀重叠。
- **ParagraphAggregator**：question 上下文改为 `Array(finalsBefore(question.id).suffix(contextLimit))`。
- **XunfeiAuth**：`percentEncodeQueryComponent` 按 UTF-8 字节对 unreserved 之外字符输出 `%XX`（大写十六进制）；
  query name/value 全部经此编码后写入 `components.percentEncodedQuery`。
- **AnswerPromptBuilder**：新增 `stripProtocolTags`；`renderCandidates` 先 `filter(hasUsableContent)` 再 `prefix(8)`；
  `renderCandidate` 对空 question 走 NOTE 分支。

## 3. 受影响文件

| 绝对路径 | 修改类型 | 修改内容 |
|---|---|---|
| `C:\Users\15986\ComateProjects\面试软件\JingYi\Engines\Xunfei\XunfeiResultAssembler.swift` | 重构 | fragment 增加 `sentenceKey`；句子状态机；非法 rpl 忽略；移除文本判重 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\Knowledge\KnowledgePackV1.swift` | 修改 | note 分块、chunk ID 唯一性/冲突错误、可选/必填字段类型校验 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\Knowledge\KnowledgeChunker.swift` | 修改 | overlap 预算预留与剩余预算裁剪 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\Knowledge\KnowledgeImporter.swift` | 修改 | `importMarkdown`/`importText` 10MB UTF-8 检查 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\Session\ParagraphAggregator.swift` | 修改 | question 上下文统一为最近 4 条 final（含 pending），不再 4 + pending |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\Engines\Xunfei\XunfeiAuth.swift` | 修改 | query 组件严格百分号编码，`+` → `%2B` |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\AI\AnswerPromptBuilder.swift` | 修改 | context 协议标签清洗；空壳候选过滤；空 question 走 NOTE |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\Fixtures\XunfeiSyntheticFixtures.swift` | 修改 | 片段增加 `sentenceKey`（s1/s2） |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\XunfeiResultAssemblerTests.swift` | 修改+新增 | 全部片段补 key；新增同文本不同句、迟到旧译文、非法 rpl、迟到旧识别等测试 |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\KnowledgeImporterTests.swift` | 修改+新增 | note 分块/标题/ID/order、10MB 文字入口、可选字段类型、chunk ID 冲突、overlap 预算 |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\ParagraphAggregatorTests.swift` | 修改+新增 | 统一 4 条（含 pending）断言 |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\XunfeiAuthTests.swift` | 修改+新增 | 含 `+` dummy 的原始 URL / `%2B` 断言、完整 raw URL 断言 |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\AnswerPromptBuilderTests.swift` | 修改+新增 | context 标签清洗、空壳候选过滤、过滤后仍取前 8 |
| `C:\Users\15986\ComateProjects\面试软件\.comate\specs\jingyi-m1-rework\*` | 新增 | doc.md、tasks.md、summary.md、verify_static.py、compute_rework_vectors.py |
| `C:\Users\15986\ComateProjects\面试软件\README.md` | 修改 | 状态/验证矩阵更新为 M1 返工完成（Xcode 仍待验证），记录用户决策 |

不改：v1.2 规格目录、M0 工程配置、v1.2 samples、测试 target 结构、`XunfeiAuth` 签名算法本身。

## 4. 实现细节

### 4.1 XunfeiResultAssembler（R1）

```swift
struct XunfeiRecognitionFragment: Equatable, Sendable {
    var sentenceKey: String
    var text: String
    var pgs: String?
    var rg: [Int]?
    var isFinal: Bool
    var isLast: Bool
    init(sentenceKey: String, text: String, pgs: String? = nil, rg: [Int]? = nil, isFinal: Bool = false, isLast: Bool = false)
}

struct XunfeiTranslationFragment: Equatable, Sendable {
    var sentenceKey: String
    var src: String?
    var dst: String
    var isFinal: Bool
    init(sentenceKey: String, src: String? = nil, dst: String, isFinal: Bool = false)
}
```

状态与规则：

```text
SentenceState { key, id: UUID?, english, chinese, englishFinal, chineseFinal, englishFinalAt, lastEmitted }
current: SentenceState?          // 最新句，可发 partial
draining: [SentenceState]        // 新句已开始、仍在等待迟到译文/对齐窗口的旧句（旧→新）
closedKeys: Set<String>          // 已发 final / 已关闭的句 key；reset() 清空
```

`ingestRecognition(fragment, now)`：

1. `fragment.sentenceKey` 已在 `closedKeys` → 返回 `[]`（按句身份的重复/迟到抑制，绝不比较文本）。
2. 规范化 `incoming`；`requestsReplacement = pgs.lowercased() == "rpl"`。
3. 若 key 在 `draining`（旧句迟到识别）：按旧句英文校验 rpl（非法 → `[]`）；合并到旧句状态；`isFinal` 标记旧句英文 final；
   `isLast` → `finish()`；旧句中英均 final → 发旧句 final；否则不产生事件（不进入当前新句）。
4. 若 `requestsReplacement`：目标句当前英文 = `current?.key == key ? current.english : ""`；
   用 `isValidReplacement(rg:currentCount:)` 校验；非法 → **直接返回 `[]`**（不改状态、不设 final、不关闭/切换句子）。
5. 无内容（非 rpl、incoming 空）且 `!isFinal && !isLast` → `[]`。
6. 无内容、`!isLast`、且 `current?.key != key`（该 key 无任何句子状态）→ `[]`（避免空 final 造出空句）。
7. 若 `isLast && 无内容 && current?.key != key` → 视作流结束标记：`finish()`（按句序收尾 draining 与 current）。
8. 若 `current != nil && current.key != key` → 新句开始：`retireCurrent(now:)`：
   - 旧句无英文（仅中文/空）→ 直接关闭丢弃（不产出 final）；
   - 旧句有英文：若尚未 `englishFinal` 则标记为 true（`englishFinalAt ??= now`）；
     若 `chineseFinal` 或对齐窗口已过 → 立刻发旧句 final 并关闭；否则移入 `draining` 等待迟到译文/窗口。
9. 取得/创建目标句状态；若有内容则 `mergeRecognition`（合法 rpl 或普通合并）。
10. 若 `isFinal` 且句中有内容（英文或中文非空）→ `englishFinal = true`、`englishFinalAt ??= now`。
11. 若 `isLast` → `finish()`；否则 `emitOrFinalize(now:)`。

`ingestTranslation(fragment, now)`：

1. `key` 已关闭 → 返回 `[]`（**新句开始后迟到的旧句译文不得进入当前新句**）。
2. 规范化 `incoming`。
3. 若 key 在 `draining`（旧句迟到译文）：`dst` 快照合并回旧句自身；`isFinal` 标记旧句 `chineseFinal`；
   旧句中英均 final → 发旧句 final；否则只更新旧句状态、不产生事件。
4. `incoming.isEmpty` 且 `!isFinal` → `[]`；`incoming.isEmpty` 且 `!known` → `[]`。
5. 若 `current != nil && current.key != key` → `retireCurrent(now:)`。
6. 若无 `current` → 创建该 key 的句子状态（支持翻译先于识别到达，按 key 等待识别合并）。
7. 非空 incoming → `chinese = mergeTranslation(current:incoming:)`（快照替换语义不变）。
8. 若 `isFinal` 且（中文或英文非空）→ `chineseFinal = true`。
9. `emitOrFinalize(now:)`。

`emitOrFinalize` / `tick` / `finish`：

- `englishFinal && chineseFinal` → `flushAllDraining()`（旧句 final 在前）+ `finalizeCurrent()`。
- 仅 `englishFinal` 且距 `englishFinalAt >= alignmentWindow` 且英文非空 → 同上（先 flush draining，再 finalize current）。
- 否则 `emitPartialIfChanged()`（同句同内容不重复发 partial；句 id 懒分配，同句 partial/final 共用）。
- `tick(now:)`：先按对齐窗口收尾到期 draining 旧句（旧→新），再检查 `current` 的对齐超时；
  `current` 超时成句前先 `flushAllDraining()` 以保持句序。
- `finish()` = `flushAllDraining()` + `finalizeCurrent()`（有英文才发 final；所有 key 关闭）。
- `reset()`：清空 `current`、`draining` 与 `closedKeys`（新连接可复用句 key）。
- 兼容属性：`english` / `chinese` / `currentID` / `currentSentenceKey` 读取 `current`；`drainingCount` 读取 `draining.count`。
- `mergeRecognition(current:incoming:pgs:rg:) -> RecognitionMergeOutcome`：
  - rpl：非法 → `.rejectedReplacement`；合法 → 替换 Character `[start, end)` 并规范化空白；
  - 其余保持既有快照/增量规则，返回 `.merged(text)`。

### 4.2 KnowledgePackV1（R2 + R5 类型校验 / chunk ID 冲突）

- 新增错误 `chunkIDConflict(index: Int, id: String)`，中文：`第 N 个条目：生成的 chunk ID "…" 与已有 chunk 冲突`。
- 读取器：
  - `requiredString(item[field], field:, index:)`：缺失/空 → 对应「缺少 field」；非 String →「field 必须为字符串」。
  - `optionalString(item[field], field:, index:)`：不存在 → nil；存在但非 String / 为 NSNull →「field 必须为字符串」；
    空白清理后为空 → nil。
  - `optionalStringArray(item[field], field:, index:)`：不存在 → []；非数组或任一元素非 String →「field 必须为字符串数组」；
    空字符串元素仍过滤。
- 应用字段：所有 item：`id`、`type`、`title`、`aliases`、`keywords`；qa：`question`、`answerZh`、`answerEn`；
  note：`text`。未知字段忽略。
- `seenChunkIDs: Set<String>` 贯穿整个包；QA 生成 `packID/itemID`；note 先 `KnowledgeChunker.chunk(markdown: text, documentTitle: packTitle)`：
  - draft 0 id = `packID/itemID`；draft i>0 id = `packID/itemID#chunk-i`；
  - 每个 id 查/写 `seenChunkIDs`，冲突抛 `.chunkIDConflict`；
  - `order = chunks.count`（连续）；`itemTitle = draft.sectionTitle ?? itemTitle`；`body = draft.body`；
    `aliases`/`keywords` 继承；`documentTitle = packTitle`；draft 为空 → `.invalidItem(index:reason:"text 无法分块")`。
- QA 也查 `seenChunkIDs` 再写入，`order = chunks.count`。

### 4.3 KnowledgeChunker overlap 预算（R5）

- `pack`：
  ```swift
  let overlapReserve = max(0, config.overlapMaxChars) + 1
  let packMaxChars = max(config.minChars, config.hardMaxChars - overlapReserve)
  let targetLimit = min(config.targetMaxChars, packMaxChars)
  // combined <= targetLimit → append
  // 否则 combined <= packMaxChars && (current < minChars || unit < overlapMinChars) → append
  ```
- `applyOverlap`：
  ```swift
  let remaining = config.hardMaxChars - body.count - 1
  guard remaining >= config.overlapMinChars else { 不加重叠; continue }
  let maxOverlap = min(config.overlapMaxChars, remaining)
  if let overlap = overlapSuffix(from: previousBody, maxChars: maxOverlap, config: config) {
      finalBody = overlap + "\n" + body   // 由 maxOverlap 保证 <= hardMax
  }
  ```
- `overlapSuffix(from:maxChars:config:)`：`maxChars < overlapMinChars` 或前块长度不足 overlapMin → nil；
  在 `maxChars` 窗口内优先句子边界，其次词边界；最终重叠长度须 ≥ overlapMin 且 ≤ maxChars，否则 nil。
- `hardSplit` 仍按 `hardMaxChars`，保证超长句硬切块 ≤ 1500。

### 4.4 KnowledgeImporter（R5 文字入口 10MB）

```swift
static func importMarkdown(text: String, fileName: String, now: Date = Date()) throws -> KnowledgeImportResult {
    guard text.utf8.count <= maxFileSize else { throw KnowledgeImportError.fileTooLarge }
    ...
}
```
`importText` 委托 `importMarkdown`，同样受限；`importJSON`/`importFile` 保持已有 data/file 大小检查。

### 4.5 ParagraphAggregator（R3）

```swift
private func emitQuestion(_ question: CaptionSegment) {
    cancelFlushTimer()
    pending.removeAll()
    pendingStartedAt = nil
    let contextLimit = max(0, policy.contextCount)
    let context = Array(finalsBefore(question.id).suffix(contextLimit))
    onProposal?(AnswerProposal(
        kind: .question,
        targetEnglish: question.english.trimmingCharacters(in: .whitespacesAndNewlines),
        targetChinese: question.chinese.trimmingCharacters(in: .whitespacesAndNewlines),
        anchorCaptionIDs: [question.id],
        contextCaptionIDs: context.map(\.id)
    ))
}
```
`flushPendingStatement` 不变（已是 `finalsBefore(firstAnchor.id).suffix(contextLimit)`）。

### 4.6 XunfeiAuth（R4）

```swift
private static let queryUnreservedBytes: Set<UInt8> = {
    var set = Set<UInt8>()
    for byte in UInt8(ascii: "A")...UInt8(ascii: "Z") { set.insert(byte) }
    for byte in UInt8(ascii: "a")...UInt8(ascii: "z") { set.insert(byte) }
    for byte in UInt8(ascii: "0")...UInt8(ascii: "9") { set.insert(byte) }
    for byte in "-._~".utf8 { set.insert(byte) }
    return set
}()

private static func percentEncodeQueryComponent(_ value: String) -> String {
    var result = ""
    result.reserveCapacity(value.utf8.count)
    for byte in value.utf8 {
        if queryUnreservedBytes.contains(byte) {
            result.unicodeScalars.append(UnicodeScalar(byte))
        } else {
            result += String(format: "%%%02X", byte)
        }
    }
    return result
}
```
`signedURL` 中 append managed items 后：
```swift
let encodedQuery = items.map { item in
    "\(percentEncodeQueryComponent(item.name))=\(percentEncodeQueryComponent(item.value ?? ""))"
}.joined(separator: "&")
components.percentEncodedQuery = encodedQuery
guard let url = components.url else { throw XunfeiAuthError.invalidEndpoint }
```
（不再依赖 `components.queryItems = items` 的默认编码；`URLComponents` 仍用于 base URL 解析与最终 URL 生成。）
预期 raw URL（Python 独立计算，固定日期 `Mon, 13 Dec 2021 03:37:23 GMT`）：
- dummy `test-api-key` / `test-api-secret`：
  `wss://ws-api.xf-yun.com/v1/private/simult_interpretation?authorization=YXBpX2tleT0idGVzdC1hcGkta2V5IiwgYWxnb3JpdGhtPSJobWFjLXNoYTI1NiIsIGhlYWRlcnM9Imhvc3QgZGF0ZSByZXF1ZXN0LWxpbmUiLCBzaWduYXR1cmU9ImMwM3RzSW9pTmxIMHlnS2xxenFTMDRnOU5FdlFSTlNTbHUyWHNVR0ZQOEk9Ig%3D%3D&date=Mon%2C%2013%20Dec%202021%2003%3A37%3A23%20GMT&host=ws-api.xf-yun.com&serviceId=simult_interpretation`
- 含 `+` dummy `test-key~` / `test-api-secret`：authorization 为 `YXBpX2tleT0idGVzdC1rZXl+IiwgYWxnb3JpdGhtPSJobWFjLXNoYTI1NiIsIGhlYWRlcnM9Imhvc3QgZGF0ZSByZXF1ZXN0LWxpbmUiLCBzaWduYXR1cmU9ImMwM3RzSW9pTmxIMHlnS2xxenFTMDRnOU5FdlFSTlNTbHUyWHNVR0ZQOEk9Ig==`；原始 URL 为 `wss://ws-api.xf-yun.com/v1/private/simult_interpretation?authorization=YXBpX2tleT0idGVzdC1rZXl%2BIiwgYWxnb3JpdGhtPSJobWFjLXNoYTI1NiIsIGhlYWRlcnM9Imhvc3QgZGF0ZSByZXF1ZXN0LWxpbmUiLCBzaWduYXR1cmU9ImMwM3RzSW9pTmxIMHlnS2xxenFTMDRnOU5FdlFSTlNTbHUyWHNVR0ZQOEk9Ig%3D%3D&date=Mon%2C%2013%20Dec%202021%2003%3A37%3A23%20GMT&host=ws-api.xf-yun.com&serviceId=simult_interpretation`（query 中含 `%2B`、无裸 `+`）。

### 4.7 AnswerPromptBuilder（R5）

- `stripProtocolTags(_:)`：对 `use`、`sources`、`zh`、`en` 循环移除完整 `<tag>…</tag>` 块（大小写不敏感），
  再移除残留 `<tag>`/`</tag>`；不触碰 `x < y` 等非协议文本。
- `renderContext`：对每条 `caption.english` / `caption.chinese` 先 `stripProtocolTags`，再 `singleLine`、截断 300。
- `hasUsableContent(chunk)`：
  - `question` 非 nil 且 trim 后非空（QA）：`answerZh` / `answerEn` / `body` 至少一个 trim 后非空；
  - 否则（note 或空 question）：`body` trim 后非空。
- `renderCandidates`：`candidates.filter { hasUsableContent($0.chunk) }.prefix(maxCandidateCount)`；为空返回 `none`。
- `renderCandidate`：question 仅在 trim 后非空时走 QA 分支，否则走 NOTE 分支。

## 5. 边界条件与异常处理

- Assembler：
  - 同 key 重复 final / 重复 partial：不重复发 final/partial；不同 key 同文本：各自正常 final。
  - 识别先 final、翻译先 final、对齐窗口超时、流结束（`isLast`/`finish`）、`reset` 复用 key：保持原有语义并按 key 隔离。
  - 非法 rpl 包括：`rg == nil`、`rg.count != 2`、负数 start、`end < start`、`end > 当前句 Character 数`；
    全部无事件返回且不改变 final/对齐状态。
  - 新句开始（新 key 识别或译文）：旧句有英文时 `retireCurrent(now:)`：译文已 final 或对齐窗口已过则立刻 final 并关闭，
    否则移入 `draining` 等待迟到译文/窗口；旧句迟到译文按旧 key 归并回旧句（不会进入新句），就绪或窗口到期时发旧句 final；
    新句先成句时会先 flush draining 旧句（保持句序）。已发 final 的旧句再收到任何片段按 closed 丢弃。
  - 翻译先于识别到达：按 key 建句，后续同 key 识别并入；新 key 切换时旧句按上述规则处理。
- Knowledge：
  - note 分块后单块 ≤ 1500，`itemTitle` 继承；order 连续；同包 chunk ID 永远唯一，冲突整包失败。
  - 可选字段类型错误给「第 N 个条目：<field> 必须为字符串/字符串数组」；未知字段仍忽略；空字符串可选字段视为未提供。
  - 文字导入 10MB 按 UTF-8 字节数判断（不是 Character 数）。
  - overlap 后组合块不超过 1500；剩余预算不足 overlapMin 时不强行加；前块过短（< overlapMin）不加。
- Context：
  - 总 context ≤ 4；pending 与其他 final 一视同仁；
  - 标签清洗不破坏普通 `<`；清洗后为空串行仍按 `EN: ` / `ZH: ` 输出（与既有格式一致）。
- 空壳候选被过滤后 promptID 保留原 `hit.promptID`（不重排）；最多 8 个按过滤后的顺序取。
- 全部仍为纯逻辑；Windows 上仅静态检查，不谎称已运行 XCTest。

## 6. 数据流

```text
Recognition/Translation fragment(sentenceKey) ─► XunfeiResultAssembler（按 sentenceKey 句子状态机）
    ─► [CaptionSnapshot partial/final]（同文本不同句各自 final；旧句迟到译文归并回旧句，不进入新句）

final captions ─► ParagraphAggregator
    ├─ question: context = finalsBefore(question).suffix(4)（含 pending，总数 ≤4）─► AnswerProposal
    └─ statement: pending ──2.2s/25s/900──► context = finalsBefore(firstAnchor).suffix(4)

JSON note ─► KnowledgeChunker（≤1500、标题继承、overlap 预算）─► 多个 KnowledgeChunk（ID 唯一、order 连续）
Markdown/TXT ─► 10MB 检查 ─► KnowledgeChunker ─► KnowledgeChunk[]

AnswerPromptInput(context, candidates)
    ├─ context: stripProtocolTags ─► singleLine ─► 300 chars ─► 最多 4 条
    └─ candidates: filter(hasUsableContent) ─► prefix(8) ─► 1500/候选、6000 总预算 ─► Prompt

XunfeiAuth: endpoint + dummy/real credentials + date ─► 严格 percentEncode query ─► signed URL（+ → %2B）
```

## 7. 测试与验证

新增/修改测试（全部需 Mac 运行，Windows 上只做静态存在性/结构检查）：

- `XunfeiResultAssemblerTests`：
  - 既有全部用例适配 `sentenceKey`；
  - `testSameTextDifferentSentenceKeysEachEmitFinal`（同文本不同句各自 final，id 不同）；
  - `testDuplicateFinalForClosedSentenceKeyIsIgnoredByIdentity`（同 key 重复 final 不重复，且非文本判重）；
  - `testLateTranslationForOldSentenceDoesNotEnterNewSentence`（旧句已 final 后，新句开始后旧 key 译文不污染新句）；
  - `testLateOldTranslationFinalizesOldSentenceWithoutLeakingIntoNewSentence`（旧句英文 final 后新句开始 → 旧句进入 draining；旧句迟到译文 partial 不产生事件、final 归并回旧句并发旧句 final；新句保持干净）；
  - `testRetiredSentenceFinalizesByAlignmentWindowIfTranslationNeverArrives`（draining 旧句在窗口到期后由 `tick` 以已有内容 final）；
  - `testNewerSentenceFinalFlushesOlderDrainingSentenceFirst`（新句成句时先 flush 旧 draining 句再发新句 final，保持句序）；
  - `testLateRecognitionForClosedSentenceIsIgnored`；
  - `testInvalidReplacementNeverSetsFinal`（三类非法 rpl + `isFinal:true`，无 final、`tick` 不强制 final、随后合法 final 正常）；
  - `testTranslationBeforeRecognitionMergesBySentenceKey`（翻译先到，同 key 识别合并）。
- `KnowledgeImporterTests`：
  - 既有 sample 断言保持（主 sample 7 chunks、half-covered 1 chunk、bio-q12/bio-n7 不变）；
  - `testJSONNoteIsChunkedWithHardLimitInheritedTitleUniqueIDsAndContinuousOrder`（长 note 拆多块、≤1500、标题继承、ID 唯一、order 连续）；
  - `testJSONNoteChunkIDConflictWithExplicitItemIDRejected`（`.chunkIDConflict`）；
  - `testOptionalFieldTypeErrors`（title/aliases/keywords/answerZh/answerEn 错类型 → `.invalidItem` 明确原因）；
  - `testRequiredFieldTypeErrors`（id/type/question/text 错类型）；
  - `testMarkdownAndTextEntryRejectOver10MBByUTF8Bytes`（含 3 字节中文字符验证按字节）；
  - `testOverlapRespectsRemainingHardLimitBudget`（剩余预算 80–120 内裁剪 overlap，块 ≤1500）；
  - `testOverlapSkippedWhenRemainingBudgetBelowMinimum`（预算 <80 时不加 overlap，块 ≤1500）；
  - 更新 `testUnknownFieldsIgnoredAndTextCleaned` 的 note body 断言为分块器输出 `line 1\nline 2`。
- `ParagraphAggregatorTests`：
  - 更新为 `testQuestionContextIsCappedAtFourIncludingPending`（5 条已 flush + 2 条 pending + question → 恰好最近 4 条：`flushed[3], flushed[4], pendingA, pendingB`）；
  - 保留 `testPendingStatementsBecomeQuestionContextAndAreNotAnsweredSeparately`（2 条 pending → context 就是这 2 条）；
  - `testQuestionContextIncludesPendingWithinFourWhenEarlierFinalsExist`（3 条 flushed + 3 条 pending → 最近 4 条 = `flushed[2], pA, pB, pC`）。
- `XunfeiAuthTests`：
  - 保留既有全部签名/URL 测试；
  - `testSignedURLPercentEncodesPlusAs2BInRawURL`（`test-key~` + `test-api-secret`，断言 `%2B`、raw query 无裸 `+`、完整 raw URL 等于 Python 独立计算值）；
  - `testSignedURLRawStringMatchesDummyVector`（既有 dummy 的完整 raw URL）；
  - `testPercentEncodeQueryComponentEncodesPlusAndReservedCharacters`（`+ / = 空格 中` 与 unreserved 字符）。
- `AnswerPromptBuilderTests`：
  - `testContextStripsProtocolTagsButPreservesOrdinaryAngleBrackets`；
  - `testStripProtocolTagsHandlesStrayAndUnclosedTags`；
  - `testEmptyShellCandidatesAreOmitted`（QA 无答案无正文、note 空正文被过滤；全部为空 → none；合法候选保留原 promptID）；
  - `testAllEmptyShellCandidatesRenderNone`、`testCandidateWithBlankQuestionRendersAsNote`；
  - `testCandidateLimitAppliesAfterFilteringEmptyShells`（前 2 个空壳 + 8 个合法 → 8 个合法全部进入）；
  - 既有全部测试保持通过（含 QA `(not provided)` + body 场景）。

静态校验：
- 新 spec 目录 `verify_static.py`：检查本轮修改文件存在、关键实现/测试方法存在、无文本判重残留（`lastFinalized`/`incoming == last` 不再出现）、
  `sentenceKey` 在两类 fragment 与 fixture 中存在、`KnowledgeChunker.chunk` 在 JSON note 路径调用、`importMarkdown` 含 `utf8.count` 10MB 检查、
  `stripProtocolTags`/`hasUsableContent` 存在、`percentEncodeQueryComponent` 存在且 `queryItems = items` 不再直接赋值、Swift 结构扫描、
  import/无声/密钥审计、禁用符号检查、Python 独立向量复算（authorization 含 `+`、raw URL 一致）、测试计数。
- 复跑 M0、M1 原 `verify_static.py`（M1 脚本需同步更新被重命名的测试方法与新测试方法清单）。
- `xcodebuild build` / `xcodebuild test` 在 Windows 不可用：**保持「待验证（需 Mac + iPad 模拟器）」**。

## 8. 风险与未验证项

| 编号 | 内容 | 状态 |
|---|---|---|
| R-1 | 无 Mac/Xcode/Swift：所有 Swift 改动未经编译，XCTest 未运行 | **待验证**；Mac `xcodebuild build/test` 为准 |
| R-2 | `sentenceKey` 与真实讯飞响应字段的映射（协议句标识/句序）尚未验证 | 归一化契约已固定；M2 wire decoder 负责生成，真实 fixture 待凭证验证 |
| R-3 | `XunfeiAuth` 严格查询编码与真实服务端兼容性 | 签名算法未变；`+`→`%2B` 为标准百分号编码，真实连接待 M2 验证 |
| R-4 | `KnowledgeChunker` overlap 预算后的分块边界在真实长笔记上的召回效果 | 逻辑与单测覆盖；真实检索效果 M4 验证 |
| R-5 | 统一 context 规则（总数 4 含 pending）与 v1.2 docs/02 §5.4、docs/05 §3.4 旧表述不同 | 按用户本轮明确指令执行，记录在 README/doc；不改规格原文 |
| R-6 | 跨文档 / 跨知识包 chunk ID 全局冲突（store 层替换/合并） | M1 仅保证单次导入内唯一；M4 `KnowledgeStore` 处理同 stableID 替换与全局唯一 |
