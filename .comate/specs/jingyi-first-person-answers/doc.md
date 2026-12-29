# 回答区第一人称统一（jingyi-first-person-answers）

## 1. 需求场景与处理逻辑

目标：让右栏回答区的中文/英文最终答案统一使用回答者第一人称单数表述。主流程（字幕识别、问答/陈述回答、最终答案展示、字号、布局、退出、回声/重复问题抑制）保持不变。

### 场景 A：System Prompt 规则
在 `AnswerPromptBuilder.systemPrompt` 原有内容（v1.2 docs/05 §2 原文）**末尾追加** first-person 规则，不删改原有来源策略、标签格式、长度要求：
- 标题明确：`FIRST-PERSON VOICE — first person singular, required for both QUESTION and STATEMENT`
- 中文答案必须用「我 / 我的」；英文答案必须用「I / my」
- 直接作为回答者自己的表述，示例「我认为…」「我的理解是…」「I think…」「My answer is…」
- QUESTION 与 STATEMENT 两种任务都适用
- 第一人称只是措辞规则：不允许编造个人经历、轶事、事实、数字、引用；使用备课时仍忠实于候选资料原意、事实、数字、名称和限定条件
- 不改变 `<use>/<sources>/<zh>/<en>` 标签格式、来源策略、长度要求

> v1.2 规格文档保持冻结不改；本轮规则作为用户明确覆盖追加在 system prompt 末尾，静态校验改为「保留 docs/05 §2 原文逐字前缀 + 追加 first-person 覆盖」。

### 场景 B：TASK-SPECIFIC INSTRUCTION 强调
- QUESTION 与 STATEMENT 的 `TASK-SPECIFIC INSTRUCTION` 末尾都追加：
  `Use the first person singular in both languages: write the Chinese answer with "我" or "我的" and the English answer with "I" or "my" (for example "我认为…" / "I think…"), as your own direct response. Do not invent personal experiences, facts, numbers, or citations.`
- 原有指令内容与模板标签顺序不变。

### 场景 C：解析后 zh/en 的轻量第一人称兜底（展示层）
- 在 `AnswerPresentation` 新增纯函数：
  - `firstPersonChinese(_ text: String) -> String`：空白文本返回原样；已包含「我」则原样返回；否则前缀 `我认为：`（不修改原事实内容）。
  - `firstPersonEnglish(_ text: String) -> String`：空白文本返回原样；按词 token 检查是否已有 `i` 或 `my`（大小写不敏感，整词匹配，避免 `mitosis` 误判断）则原样返回；否则前缀 `I think: `（不修改原事实内容）。
- `AIAnswerColumn` 渲染中文/英文正文时分别调用上述纯函数；不修改 `AIAnswer` 存储内容、不修改 `<zh>/<en>` 协议标签、不修改 `AnswerTagParser`/`AnswerPipeline`/回调与最终答案替换/回声比较逻辑。
- 兜底只加第一人称前缀，不编造经历、数字、引用，不重复已有第一人称。
- 选在展示层而非解析器落库的原因：不改已有解析/管线/Mock 测试与原始事实数据；UI 仍统一第一人称；回声比较使用 raw answer 时由于相似度采用 min-token overlap，`I think: ...` 仍可识别为回声。

### 场景 D：既有能力保持
- 只展示 completed 最终答案（无 completed 时 failed 兜底）；字号 30/28 与 25/23；横竖屏 45/55；退出字幕确认遮罩、退出并进入设置后重建、退出程序按钮；答案回声与 60 秒重复问题抑制——全部保持不变并有既有测试覆盖。
- 完成后由用户在 Codemagic 运行 `iOS Simulator Build and Test` 与 `iOS Unsigned IPA`。

## 2. 架构与技术方案

```
AnswerPromptBuilder.systemPrompt
  = v1.2 docs/05 §2 原文逐字前缀 + FIRST-PERSON VOICE 追加段
AnswerPromptBuilder.userMessage
  = 原模板 + QUESTION/STATEMENT instruction 末尾 first-person 句
        │
        ▼
LLM（DeepSeek/OpenAI 兼容）输出 <use>/<sources>/<zh>/<en>
        │
        ▼
AnswerTagParser → ParsedAnswer（原始 zh/en 不变）
        │
        ▼
AnswerPipeline / AutoSessionCoordinator（最终答案展示、回声、重复问题抑制不变）
        │
        ▼
AIAnswerColumn
  Text(AnswerPresentation.firstPersonChinese(answer.chinese))
  Text(AnswerPresentation.firstPersonEnglish(answer.english))
```

- 无新增网络/第三方/权限；无协议标签改动；无新状态或持久化。

## 3. 受影响文件

| 文件（绝对路径） | 修改类型 | 受影响函数/内容 |
| --- | --- | --- |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\AI\AnswerPromptBuilder.swift` | 修改 | `systemPrompt` 末尾追加 FIRST-PERSON VOICE 规则；QUESTION/STATEMENT `instruction` 末尾追加 first-person 句；更新注释 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\Domain\AnswerPresentation.swift` | 修改 | 新增 `firstPersonChinese`、`firstPersonEnglish`、`containsEnglishFirstPerson` 及前缀常量 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\UI\Runtime\AIAnswerColumn.swift` | 修改 | 中文/英文正文渲染改用 `AnswerPresentation.firstPersonChinese/English` |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\AnswerPromptBuilderTests.swift` | 修改 | 更新 QUESTION/STATEMENT 指令精确断言；systemPrompt 增加 first-person 规则断言；新增两种任务指令 first-person 断言测试 |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\AnswerPresentationTests.swift` | 修改 | 新增第一人称兜底测试：第三人称加前缀、已有我/I/my 不重复、事实内容保留、英文整词匹配、空文本原样 |
| `C:\Users\15986\ComateProjects\面试软件\.comate\specs\jingyi-m1-pure-logic\verify_static.py` | 修改 | systemPrompt 校验改为「docs/05 §2 原文逐字前缀 + first-person 覆盖」；builder 指令片段更新为新指令并断言 first person/我/我的/I/my |
| `C:\Users\15986\ComateProjects\面试软件\.comate\specs\jingyi-m1-rework\verify_static.py` | 修改 | systemPrompt 校验同步为原文前缀 + first-person 覆盖 |
| `C:\Users\15986\ComateProjects\面试软件\.comate\specs\jingyi-m3-offline-pipeline\verify_static.py` | 修改 | AIAnswerColumn 断言补充 `AnswerPresentation.firstPersonChinese/English`（如需要） |
| `C:\Users\15986\ComateProjects\面试软件\.comate\specs\jingyi-display-font-scale\verify_static.py` | 修改 | AIAnswerColumn 断言补充第一人称展示函数 token |
| `C:\Users\15986\ComateProjects\面试软件\.comate\specs\jingyi-first-person-answers\verify_static.py` | 新增 | 本功能静态校验（prompt/展示兜底/测试方法/总数） |
| `C:\Users\15986\ComateProjects\面试软件\README.md` | 修改 | 记录第一人称规则、兜底策略、测试数量与待验证项 |

## 4. 实现细节

### 4.1 `AnswerPromptBuilder.systemPrompt` 追加段

```text
FIRST-PERSON VOICE — first person singular, required for both QUESTION and STATEMENT:
- Write both answers as the responder speaking directly in the first person singular: the Chinese answer MUST use "我" or "我的" (for example "我认为…", "我的理解是…"); the English answer MUST use "I" or "my" (for example "I think…", "My answer is…").
- This is a wording rule only. Do NOT invent personal experiences, anecdotes, facts, numbers, or citations to sound personal. When using prepared content, stay faithful to the candidate's original meaning, facts, numbers, names, and qualifications while phrasing the answer in the first person.
- Apply the same first person singular voice to both QUESTION and STATEMENT tasks.
```

追加在原有最后一行 `- sources may list only candidate IDs that actually appear above...` 之后，前面用换行衔接；原有所有行逐字不变。

### 4.2 TASK-SPECIFIC INSTRUCTION 更新

QUESTION：
```swift
instruction = "Answer the latest question or request directly. If prepared candidates contain the answer, follow the ANSWER SOURCE POLICY. Address every part of the question that can be answered reliably, in at most two short paragraphs for each language. Use the first person singular in both languages: write the Chinese answer with \"我\" or \"我的\" and the English answer with \"I\" or \"my\" (for example \"我认为…\" / \"I think…\"), as your own direct response. Do not invent personal experiences, facts, numbers, or citations."
```

STATEMENT：
```swift
instruction = "Give a concise bilingual key-point explanation of the latest statement. Do not merely repeat the translation. If a prepared candidate directly explains it, use that candidate under the ANSWER SOURCE POLICY; otherwise explain from the live context and reliable general knowledge. Use the first person singular in both languages: write the Chinese answer with \"我\" or \"我的\" and the English answer with \"I\" or \"my\" (for example \"我认为…\" / \"I think…\"), as your own direct response. Do not invent personal experiences, facts, numbers, or citations."
```

### 4.3 `AnswerPresentation` 第一人称兜底

```swift
static let chineseFirstPersonPrefix = "我认为："
static let englishFirstPersonPrefix = "I think: "

static func firstPersonChinese(_ text: String) -> String {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return text }
    if trimmed.contains("我") { return trimmed }
    return chineseFirstPersonPrefix + trimmed
}

static func firstPersonEnglish(_ text: String) -> String {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return text }
    if containsEnglishFirstPerson(trimmed) { return trimmed }
    return englishFirstPersonPrefix + trimmed
}

private static func containsEnglishFirstPerson(_ text: String) -> Bool {
    let tokens = text.lowercased().split(whereSeparator: { !$0.isLetter })
    return tokens.contains(where: { $0 == "i" || $0 == "my" })
}
```

`AIAnswerColumn`：
```swift
if !answer.chinese.isEmpty {
    Text(AnswerPresentation.firstPersonChinese(answer.chinese))
}
if !answer.english.isEmpty {
    Text(AnswerPresentation.firstPersonEnglish(answer.english))
}
```

边界：
- 空文本/纯空白：返回原值，不生成前缀。
- 中文已有「我」/「我的」/「我认为」/「我的理解是」：原样返回。
- 英文已有整词 `I`/`i`/`my`/`My`：原样返回；`Mitosis` 中的 `i` 不算，仍加前缀。
- 前缀只加在正文开头，不改动原句事实/数字/引用内容；不触碰 `<use>/<sources>/<zh>/<en>` 标签。
- 不影响 `AnswerTagParser`、`AnswerPipeline`、`AutoSessionCoordinator` 的存储/比较/回声/替换逻辑。

### 4.4 测试

`AnswerPromptBuilderTests`：
- `testSystemPromptIsVerbatimAndBuildReturnsSystemAndUser` 增加断言：`FIRST-PERSON VOICE`、`first person singular`、`"我"`、`"我的"`、`"I"`、`"my"`、`我认为`、`我的理解是`、`I think`、`My answer is`、`Do NOT invent personal experiences`、`prepared content` 忠实原意、`QUESTION and STATEMENT`。
- 更新 `testQuestionPromptContainsAllBlocksInOrder` / `testStatementPromptUsesStatementTemplateAndDoesNotDuplicateTargetInContext` 的精确指令断言。
- 新增 `testBothTaskInstructionsRequireFirstPersonSingular`：分别构造 `.question` 与 `.statement`，断言各自 `TASK-SPECIFIC INSTRUCTION:` 指令含 `first person singular`、`"我"`、`"我的"`、`"I"`、`"my"`，且不改变原有标签顺序、长度/标签规则仍存在。

`AnswerPresentationTests`：
- 新增 `testFirstPersonFallbackPreservesFactsAndDoesNotDuplicateExistingFirstPerson`：
  - `firstPersonChinese("有丝分裂产生两个体细胞。") == "我认为：有丝分裂产生两个体细胞。"`
  - `firstPersonChinese("我认为有丝分裂产生两个体细胞。")` 原样
  - `firstPersonChinese("我的理解是：有丝分裂产生两个体细胞。")` 原样
  - `firstPersonChinese("") == ""`
  - `firstPersonEnglish("Mitosis produces two body cells.") == "I think: Mitosis produces two body cells."`
  - `firstPersonEnglish("I think mitosis produces two body cells.")` 原样
  - `firstPersonEnglish("My answer is that mitosis produces two body cells.")` 原样
  - `firstPersonEnglish("") == ""`

## 5. 预期结果

- 模型收到明确 first-person 规则，QUESTION 和 STATEMENT 的中文答案使用「我/我的」，英文使用「I/my」；不编造个人经历/事实/数字/引用，备课内容仍忠实原意。
- 模型偶发第三人称时，右栏展示仍以 `我认为：` / `I think: ` 轻量兜底，不重复已有第一人称、不改事实、不改协议标签。
- 既有最终答案展示、回声/重复问题抑制、字号 30/28 与 25/23、45/55 布局、退出重建、退出程序按钮全部保持。
- 静态校验脚本全部通过（含 `jingyi-first-person-answers/verify_static.py`）；由用户在 Codemagic 运行 `iOS Simulator Build and Test` 与 `iOS Unsigned IPA`。
