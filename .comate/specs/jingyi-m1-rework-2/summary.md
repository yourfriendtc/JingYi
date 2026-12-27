# 静译 iPad · M1 返工遗留修复与 CI 记录（jingyi-m1-rework-2）

日期：2026-12-27
状态（后续更新）：**M1 已完成真实编译与全量单测** —— Codemagic macOS + Xcode 16.4 + iPad Pro 11-inch (M4) 模拟器，提交 `0f8c40e`，254 个测试全部通过（254/254），日志 `TEST SUCCEEDED`。真机音频与真实讯飞接口仍待验证。
历史状态（当时）：3 个遗留项已修复并推送（commit `2118b5a`）；GitHub Actions 未获得编译/测试结果（hosted macOS runner 容量问题，未分配到 runner）。

## 1. 遗留修复

1. **无歧义全局知识 ID**
   - 新增 `JingYi/Knowledge/KnowledgeID.swift`：命名空间 + 组件百分号转义（unreserved 只保留 `A-Z a-z 0-9 - . _ ~`）。
   - JSON chunk：`json/<encoded packID>/<encoded itemID>`；note 拆分追加 `#chunk-N`（组件已转义 `#`/`/`/`%`，不会与显式 itemID 冲突）。
   - Markdown/TXT：`text/<format>/<encoded title>/<contentHash>`，chunk 为 `<stableID>/chunk-<order>`；`notes.md` 与 `notes.txt` 同内容不再同 ID。
   - 测试：`KnowledgeIDTests`（5 个）+ `KnowledgeImporterTests`（跨包冲突、note `%23`、同内容不同格式）。
2. **截断候选必须保留实质正文**
   - `AnswerPromptBuilder` 新增 `RenderedCandidate { text, substantiveRanges }`、`truncationPrefixLength`、`retainsSubstantiveContent`；总预算截断分支只有保留非空白实质正文（QA answerZh/answerEn 或 NOTE body）时才追加，否则停止追加。
   - 测试：`testTruncatedCandidateWithoutSubstantiveAnswerIsNotAppended`、`testTruncatedCandidateWithOnlyNoteHeaderIsNotAppended`、`testTruncatedCandidateRetainingSubstantiveBodyIsAppended`、`testRemainingBudgetAtMost40StopsAppending`。
3. **发 final 前先 flush 更老 draining**
   - `XunfeiResultAssembler.retireCurrent` ready 分支先 `flushAllDraining()` 再发当前句 final；`finalizeDraining(at:)` 先按序 final `0..<index` 更老 draining 再发目标句。
   - 测试：`testThreeSentenceFinalOrderFlushesOlderDrainingBeforeCurrentFinal`、`testLateTranslationForMiddleDrainingSentenceFlushesOlderDrainingFirst`。

## 2. 静态校验（Windows 实际运行）

| 命令 | 结果 |
|---|---|
| `python .comate/specs/jingyi-m1-rework/verify_static.py` | 通过（遗留修复当时 56 项；M2 适配采集审计后 57 项） |
| `python .comate/specs/jingyi-m1-pure-logic/verify_static.py` | 通过 |
| `python .comate/specs/jingyi-m0-skeleton/verify_static.py` | 50 项通过 |

## 3. GitHub Actions 实际结果

- 触发方式：push (`2118b5a`) 与后续 workflow 提交（`f8a9793` → `macos-15-intel`；`2c77552` → `macos-26`）。
- Run `52111722976`（`2118b5a`, macos-15）：cancelled —— 更高优先级等待请求（concurrency）。
- Run `52112862267`（`f8a9793`, macos-15-intel）：failure —— job 未获取到 hosted runner（15 分钟后取消）。
- Run `52114747331`（`2c77552`, macos-26）：failure —— 15 分钟排队后失败；与前序同类 annotation `The job was not acquired by Runner of type hosted even after multiple attempts` 一致，没有执行任何编译/测试步骤。
- 结论：**未获得实际 `xcodebuild build` / `xcodebuild test` 结果；没有编译日志或测试日志；所有测试仍为「待验证」。**
- 按用户要求：已停止轮询；保留现有提交与 workflow（不改 workflow、不重复触发）；M2 离线改动不再 push。

## 4. 未验证项

- Xcode 16/26 编译与 XCTest 全部未运行；M1 未正式通过。
- 真实讯飞/DeepSeek/检索/真机验收均未进行。
