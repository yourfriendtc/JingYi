# 静译 iPad · M1 返工遗留修复与 iOS CI（jingyi-m1-rework-2）

日期：2026-12-27
范围：M1 最终 3 个遗留问题 + 运行 GitHub Actions「iOS Build & Test」；**不进入 M2**。
流程说明：用户明确要求「修完并补测试后，去跑 GitHub Actions……报告实际编译/测试结果与未验证项；M1 正式通过后再开始 M2」，
因此按指令连续完成 doc → tasks → 实现 → 静态校验 → commit/push → GitHub Actions 轮询 → summary。

## 1. 需求与处理逻辑

1. **稳定 ID 无歧义**
   - Markdown/TXT 文档 stableID 原为 `md-<title>-<hash>`，未包含扩展名/格式：`notes.md` 与 `notes.txt` 同内容会同 ID。
     改为包含格式与转义标题的命名空间 ID：`text/<format>/<encoded title>/<contentHash>`；chunk ID 为
     `<documentStableID>/chunk-<order>`。
   - JSON chunk ID 原为 `packID/itemID`，跨包可冲突（`a`+`b/c` 与 `a/b`+`c` 都得到 `a/b/c`）。
     改为命名空间 + 组件转义：`json/<encoded packID>/<encoded itemID>`；note 分块追加 `#chunk-<index>`
     （组件已转义 `#`/`/`/`%`，显式 itemID `n#chunk-1` → `n%23chunk-1`，不会与拆分后缀冲突）。
   - 组件编码只保留 RFC 3986 unreserved `A-Z a-z 0-9 - . _ ~`，其余 UTF-8 字节输出大写 `%XX`；
     `/` 仅作为命名空间/组件分隔符，因此编码结构可逆、全局无歧义。
2. **截断候选必须保留实质正文**
   - `AnswerPromptBuilder.renderCandidates` 在总预算剩余 `remaining > 40` 时仍可能把下一个候选截成仅含
     `[Pn]/TITLE/...` 头部的空壳（QA 没有答案正文 / NOTE 没有 TEXT 正文）。
   - `renderCandidate` 改为返回 `RenderedCandidate { text, substantiveRanges }`：QA 记录非空 `answerZh`/`answerEn`
     在渲染文本中的 Character 范围；NOTE 记录 `body` 范围。
   - 预算截断追加前检查：按 `limit` 截断后保留的前缀中，是否与任一实质正文范围有交集且非纯空白；
     有才追加截断候选，否则不追加并停止。`remaining <= 40` 保持原停止条件。
3. **所有发 final 的路径先 flush 更老的 draining**
   - `retireCurrent`：当旧句因 `chineseFinal` 或对齐窗口到期立即成句时，先 `flushAllDraining()`（旧句按句序 final），
     再发当前句 final。
   - `finalizeDraining(at:)`：当某个 draining 句（如中间句）迟到译文就绪时，先按序 final 更老的 `0..<index`
     draining 句，再发目标句 final。
   - 其余路径（`emitOrFinalize`、`tick`、`finish`）已先 flush draining；补三句顺序测试。

## 2. 受影响文件

| 绝对路径 | 修改类型 | 修改内容 |
|---|---|---|
| `JingYi/Knowledge/KnowledgeID.swift` | 新增 | 命名空间 + 组件百分号转义；jsonChunkBase / noteChunkID / textDocumentStableID / textChunkID |
| `JingYi/Knowledge/KnowledgeImporter.swift` | 修改 | Markdown/TXT stableID 包含 format（扩展名）并用 `KnowledgeID`；chunk ID 用 `textChunkID` |
| `JingYi/Knowledge/KnowledgePackV1.swift` | 修改 | chunk ID base 用 `KnowledgeID.jsonChunkBase`；note 分块用 `KnowledgeID.noteChunkID` |
| `JingYi/AI/AnswerPromptBuilder.swift` | 修改 | `RenderedCandidate` + `substantiveRanges`；`retainsSubstantiveContent`；预算截断仅在保留实质正文时追加 |
| `JingYi/Engines/Xunfei/XunfeiResultAssembler.swift` | 修改 | `retireCurrent` ready 分支与 `finalizeDraining` 先 flush 更老 draining |
| `JingYiTests/KnowledgeIDTests.swift` | 新增 | 组件转义、命名空间、跨包/格式/note 后缀无歧义 5 个测试 |
| `JingYiTests/KnowledgeImporterTests.swift` | 修改+新增 | 更新新 ID 断言；跨包冲突/note 显式 `%23`/md vs txt 格式测试 |
| `JingYiTests/AnswerPromptBuilderTests.swift` | 修改+新增 | 4 个预算截断实质正文边界测试 |
| `JingYiTests/XunfeiResultAssemblerTests.swift` | 修改+新增 | 2 个三句 final 顺序测试 |
| `.comate/specs/jingyi-m1-rework/verify_static.py` | 修改 | 同步新 ID/截断/顺序静态断言与测试方法清单 |
| `.comate/specs/jingyi-m1-rework-2/*` | 新增 | 本 doc / tasks / summary |

## 3. 实现细节

### 3.1 KnowledgeID

```swift
enum KnowledgeID {
    static let jsonNamespace = "json"
    static let textNamespace = "text"
    static func encodeComponent(_ value: String) -> String   // unreserved 保留，其余 %XX
    static func jsonChunkBase(packID: String, itemID: String) -> String
        // "json/<encoded packID>/<encoded itemID>"
    static func noteChunkID(base: String, index: Int) -> String
        // index == 0 ? base : "\(base)#chunk-\(index)"
    static func textDocumentStableID(format: String, title: String, contentHash: String) -> String
        // "text/<encoded format>/<encoded title>/<contentHash>"
    static func textChunkID(documentStableID: String, order: Int) -> String
        // "\(documentStableID)/chunk-\(order)"
}
```
- `KnowledgeImporter.importMarkdown`：`format = pathExtension.lowercased()`（空则 `"md"`）；
  `stableID = KnowledgeID.textDocumentStableID(format:title:contentHash:)`。
- `KnowledgePackV1.parse`：`chunkIDBase = KnowledgeID.jsonChunkBase(packID:itemID:)`；
  note chunk `KnowledgeID.noteChunkID(base:index:)`；保留 `seenChunkIDs` / `chunkIDConflict` 作为防御性检查。
- 示例：`(pack "a", item "b/c")` → `json/a/b%2Fc`；`(pack "a/b", item "c")` → `json/a%2Fb/c`；
  `(pack "a%2Fb", item "c")` → `json/a%252Fb/c`；`notes.md` → `text/md/notes/<hash>`，
  `notes.txt` → `text/txt/notes/<hash>`；显式 item `long-note#chunk-1` → `json/test-pack/long-note%23chunk-1`。

### 3.2 AnswerPromptBuilder 预算截断

```swift
private struct RenderedCandidate {
    let text: String
    let substantiveRanges: [Range<Int>]   // QA: 非空 answerZh / answerEn；NOTE: body
}
```
- `truncationPrefixLength(for:limit:)` 计算 `truncateWithMarker` 实际保留的前缀长度（`limit - marker.count`，若未超长则全长）。
- `retainsSubstantiveContent(candidate, displayedTextCount:, limit:)`：取候选 `substantiveRanges` 与保留前缀的交集，
  只要存在非纯空白文本即返回 true。
- `renderCandidates` 总预算 else 分支：仅当 `remaining > 40 && retainsSubstantiveContent(...)` 时追加
  `truncateWithMarker(block, limit: remaining)`，否则不追加并 `break`。
- 完整候选与第一个候选路径保持既有行为（空壳候选已由 `hasUsableContent` 过滤）。

### 3.3 XunfeiResultAssembler 句序

- `retireCurrent` 的 `updated.chineseFinal || windowElapsed` 分支：
  `var events = flushAllDraining(); closedKeys.insert(updated.key); events.append(final)`。
- `finalizeDraining(at index:)`：
  `older = draining.prefix(index)` + `target = draining[index]`；`removeFirst(index + 1)`；
  依次输出 `older + [target]` 的 final（含英文者）并关闭 key。
- `emitOrFinalize` / `tick` / `finish` 原有 `flushAllDraining()` 后再 `finalizeCurrent()` 不变。

## 4. 测试

- `KnowledgeIDTests`：`testEncodeComponentEscapesDelimitersAndNonASCII`、`testJSONChunkBaseIsNamespacedAndInjective`、
  `testNoteChunkID`、`testTextDocumentStableIDIncludesFormatAndEscapedTitle`、`testTextChunkIDUsesSlashAndOrder`。
- `KnowledgeImporterTests`：更新主 sample/half-covered/note 分块/Markdown 的 ID 断言；新增
  `testCrossPackChunkIDsAreUnambiguousAndEscaped`、
  `testNoteChunkSuffixDoesNotCollideWithExplicitEscapedItemID`、
  `testSameContentDifferentFileFormatsHaveDifferentStableAndChunkIDs`。
- `AnswerPromptBuilderTests`：`testTruncatedCandidateWithoutSubstantiveAnswerIsNotAppended`、
  `testTruncatedCandidateWithOnlyNoteHeaderIsNotAppended`、
  `testTruncatedCandidateRetainingSubstantiveBodyIsAppended`、`testRemainingBudgetAtMost40StopsAppending`。
- `XunfeiResultAssemblerTests`：`testThreeSentenceFinalOrderFlushesOlderDrainingBeforeCurrentFinal`、
  `testLateTranslationForMiddleDrainingSentenceFlushesOlderDrainingFirst`。

## 5. 验证与 CI

- 静态校验：rework / M1 / M0 三个 `verify_static.py` 需全部通过（结果记录在 summary）。
- GitHub Actions：`.github/workflows/ios-test.yml`（name `iOS Build & Test`，`runs-on: macos-15`，
  `xcodebuild build` generic iOS Simulator + 选 iPad 模拟器 `xcodebuild test`）。通过 Git push 触发，
  实际编译/测试结果与未验证项记录在 summary。
- **M2 不得在 M1 正式通过前开始。**
