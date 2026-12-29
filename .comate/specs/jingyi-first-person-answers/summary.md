# 回答区第一人称统一 完成总结（jingyi-first-person-answers）

## 1. 完成内容

已按 `doc.md` 与 `tasks.md` 完成全部任务并推送：

- 代码提交：`c749fb2`（`Require first-person answer voice and add display fallback`）
- 分支：`main`

### 修改内容
| 文件 | 修改 |
| --- | --- |
| `JingYi/AI/AnswerPromptBuilder.swift` | `systemPrompt` 保留 v1.2 docs/05 §2 原文逐字前缀，末尾追加 `FIRST-PERSON VOICE — first person singular, required for both QUESTION and STATEMENT` 规则（中文「我/我的」、英文「I/my」、示例、不编造个人经历/事实/数字/引用、备课忠实原意）；QUESTION 与 STATEMENT 的 `TASK-SPECIFIC INSTRUCTION` 末尾均追加 first person singular 要求；来源策略、`<use>/<sources>/<zh>/<en>` 标签格式、长度规则未改 |
| `JingYi/Domain/AnswerPresentation.swift` | 新增 `chineseFirstPersonPrefix = "我认为："`、`englishFirstPersonPrefix = "I think: "`、`firstPersonChinese`、`firstPersonEnglish`、`containsEnglishFirstPerson`（整词匹配 `i`/`my`，不误判 `Mitosis`；空文本原样、已有「我」/`I`/`my` 原样、只加前缀不改事实） |
| `JingYi/UI/Runtime/AIAnswerColumn.swift` | 中文/英文正文渲染改用 `AnswerPresentation.firstPersonChinese/English`；不修改解析器/管线/协议标签/回声/替换逻辑 |
| `JingYiTests/AnswerPromptBuilderTests.swift` | systemPrompt 增加 first-person 规则断言；更新 QUESTION/STATEMENT 精确指令断言；新增 `testBothTaskInstructionsRequireFirstPersonSingular` 断言两种任务指令都要求 first person 且中文为 我/我的、英文为 I/my |
| `JingYiTests/AnswerPresentationTests.swift` | 新增 `testFirstPersonFallbackPreservesFactsAndDoesNotDuplicateExistingFirstPerson`：中文/英文第三人称加前缀、已有第一人称原样、空文本、事实后缀保留 |
| `.comate/specs/jingyi-m1-pure-logic/verify_static.py` | systemPrompt 校验改为「docs/05 §2 原文逐字前缀 + first-person 覆盖」；builder 指令片段更新并新增两种任务指令 first-person/我/我的/I/my 断言 |
| `.comate/specs/jingyi-m1-rework/verify_static.py` | systemPrompt 校验同步为原文前缀 + first-person 覆盖 |
| `.comate/specs/jingyi-m3-offline-pipeline/verify_static.py`、`.comate/specs/jingyi-display-font-scale/verify_static.py` | AIAnswerColumn 断言补充 `AnswerPresentation.firstPersonChinese/English` |
| `.comate/specs/jingyi-first-person-answers/verify_static.py` | 新增本功能静态校验（10 项） |
| `README.md` | 记录第一人称规则、展示层兜底、测试数量与待验证项 |

## 2. 验证结果（静态）

Windows 本地运行 11 个静态校验脚本，全部通过：

- `jingyi-display-font-scale`：29/29
- `jingyi-first-person-answers`：10/10
- `jingyi-m0-skeleton`：50/50
- `jingyi-m1-pure-logic`：23/23
- `jingyi-m1-rework`：57/57
- `jingyi-m2-offline-stage`：37/37
- `jingyi-m3-offline-pipeline`：35/35
- `jingyi-m4-offline-retrieval`：34/34
- `jingyi-m5-setup-lifecycle`：41/41
- `jingyi-runtime-echo-guard`：11/11
- `jingyi-xunfei-v2-adapter`：24/24

Swift 测试方法静态发现总数：**492**；Swift 文件总数：**110**。

## 3. 既有能力确认

- 只展示 completed 最终答案（无 completed 时 failed 兜底）、字号 30/28 与 25/23、横竖屏 45/55、退出字幕确认遮罩、退出并进入设置后重建、退出程序按钮、答案回声与 60 秒重复问题抑制均保持不变。
- 无新增联网服务/第三方库/系统权限；无真实密钥、录音、sid 写入代码/测试/日志。
- v1.2 规格文档保持冻结未改，本轮规则作为用户覆盖追加并记录在 spec 与 README。

## 4. 待用户验证

本机未执行 Xcode 编译或 XCTest 实跑，请在 Codemagic 运行：

1. `iOS Simulator Build and Test`
2. `iOS Unsigned IPA`

如日志出现编译或测试失败，请回传日志继续修复；真实接口与真机验收保持 gated / 待验证；未开始 M6。
