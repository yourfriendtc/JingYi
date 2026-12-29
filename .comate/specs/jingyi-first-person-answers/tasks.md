# 回答区第一人称统一实现任务计划

- [x] Task 1: 更新 AnswerPromptBuilder 提示词
    - 1.1: 在 `systemPrompt` 末尾追加 FIRST-PERSON VOICE 规则（中英第一人称单数、示例、QUESTION/STATEMENT 均适用、不编造经历/事实/数字/引用、备课忠实原意）
    - 1.2: 保持原 systemPrompt 来源策略、`<use>/<sources>/<zh>/<en>` 标签格式与长度规则逐字不变
    - 1.3: QUESTION 与 STATEMENT 的 `TASK-SPECIFIC INSTRUCTION` 末尾追加 first person singular 要求（我/我的、I/my、不编造）
    - 1.4: 更新 `AnswerPromptBuilder` 注释，说明 v1.2 原文 + first-person 覆盖

- [x] Task 2: 增加展示层第一人称轻量兜底
    - 2.1: `AnswerPresentation` 新增 `chineseFirstPersonPrefix` / `englishFirstPersonPrefix` 与 `firstPersonChinese` / `firstPersonEnglish`
    - 2.2: 空文本原样返回；中文已含「我」原样返回；英文按整词匹配已有 `i`/`my` 原样返回，否则仅加前缀
    - 2.3: `AIAnswerColumn` 中文/英文正文渲染改用 `AnswerPresentation.firstPersonChinese/English`
    - 2.4: 不修改解析器、管线、回声/替换逻辑与协议标签

- [x] Task 3: 更新 AnswerPromptBuilderTests
    - 3.1: systemPrompt 断言 FIRST-PERSON VOICE、first person singular、我/我的、I/my、示例词、不编造、忠实备课、QUESTION/STATEMENT 均适用
    - 3.2: 更新 QUESTION/STATEMENT 精确指令断言为新文本
    - 3.3: 新增 `testBothTaskInstructionsRequireFirstPersonSingular` 断言两种任务指令都要求 first person 且中文为 我/我的、英文为 I/my
    - 3.4: 保持原有标签/候选/截断/顺序测试通过

- [x] Task 4: 更新 AnswerPresentationTests
    - 4.1: 新增 `testFirstPersonFallbackPreservesFactsAndDoesNotDuplicateExistingFirstPerson`
    - 4.2: 覆盖中文第三人称加前缀、已有我/我的原样、空文本；英文第三人称加前缀、已有 I/my 原样、`Mitosis` 不误判、空文本

- [x] Task 5: 更新静态校验与 README
    - 5.1: 更新 `jingyi-m1-pure-logic/verify_static.py`：systemPrompt 为 docs/05 §2 逐字前缀 + first-person 覆盖；builder 指令片段更新并断言 first person/我/我的/I/my
    - 5.2: 更新 `jingyi-m1-rework/verify_static.py` 的 systemPrompt 校验
    - 5.3: 视需要更新 `jingyi-m3-offline-pipeline` / `jingyi-display-font-scale` 中 AIAnswerColumn 断言
    - 5.4: 新增 `jingyi-first-person-answers/verify_static.py`
    - 5.5: 更新 README 记录第一人称规则、兜底策略、测试数量与待验证项
    - 5.6: 运行全部静态校验脚本通过，确认既有字号 30/28、25/23、45/55、退出重建、退出程序、回声/重复问题抑制保持

- [ ] Task 6: 提交并推送供 Codemagic 验证
    - 6.1: 检查 `git diff` 与密钥/日志脱敏
    - 6.2: 提交并推送 `main`
    - 6.3: 告知用户运行 `iOS Simulator Build and Test` 与 `iOS Unsigned IPA` 并等待日志
