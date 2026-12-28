# 运行态答案回声 / 重复问题抑制 完成总结（jingyi-runtime-echo-guard）

## 1. 完成内容

已按 `doc.md` 与 `tasks.md` 完成全部任务，提交并推送：

- Commit：`487d0ab`（`Suppress answer echoes and duplicate questions; guard final answer replacement`）
- 分支：`main`（已推送至 origin）

### 新增文件
| 文件 | 说明 |
| --- | --- |
| `JingYi/Session/RuntimeTextGuard.swift` | 纯本地 `RuntimeTextNormalizer`（小写/去标点/压空白/CJK token）与 `RuntimeTextSimilarity`（高相似、答案回声、显著不同判定）；仅 `import Foundation`，无联网/声纹/第三方依赖 |
| `JingYiTests/RuntimeTextGuardTests.swift` | 5 个纯函数测试：规范化、回声相等/包含、短文本/无关文本不命中、重复问句相似度、显著不同判定 |
| `.comate/specs/jingyi-runtime-echo-guard/doc.md` | 需求与实现规格 |
| `.comate/specs/jingyi-runtime-echo-guard/tasks.md` | 任务计划（全部勾选） |
| `.comate/specs/jingyi-runtime-echo-guard/verify_static.py` | 本功能静态校验（11 项） |

### 修改文件
| 文件 | 修改 |
| --- | --- |
| `JingYi/Session/AutoSessionCoordinator.swift` | 保存注入 `scheduler`；`ingest` 顶部答案回声过滤（命中时不入 captions/aggregator，移除同 id 非 final 部分）；question proposal 60 秒内相同/高相似或与活跃 queued/streaming 问句相似则跳过入队；`pipeline.onAnswerCompleted` 记录 completed question 时间；`start()`/`resetSession()` 清空记录 |
| `JingYi/AI/AnswerPipeline.swift` | 新增 `displayedAnswerID`、`currentFinalAnswer`、`onAnswerCompleted`；`visibleAnswers` 优先返回当前展示答案；`applyFinal` 仅当新 completed 与当前最终答案显著不同才替换；`markFailed` 仅在无 completed 展示答案时兜底展示；`reset()` 清空展示答案 |
| `JingYiTests/AutoSessionCoordinatorTests.swift` | 新增 5 个测试：答案回声被忽略、60 秒内重复问句不重复回答（61 秒后可再次回答）、真正新问题正常回答、failed 不替换当前答案、cancelled 不替换当前答案 |
| `JingYiTests/AnswerPipelineTests.swift` | 新增 2 个测试：相似 completed 不替换当前答案、failed 不替换 completed 当前答案 |
| `README.md` | 记录运行态回声/重复问题抑制规则、测试数量与待验证项 |
| `.comate/specs/jingyi-m3-offline-pipeline/verify_static.py` | 同步 `ParagraphAggregator(policy: policy, scheduler: resolvedScheduler)` 静态断言 token |

## 2. 关键行为确认

- **答案回声**：对每个新到 `CaptionSnapshot` 英文做规范化，与当前 completed 最终答案英文正文比较；相等、≥ 3 token/≥ 12 字符且 ≥ 80% token 包含于答案、或高相似时，不生成 `AnswerJob`、不调用 LLM、不替换答案、不显示该句字幕。
- **重复问题**：60 秒内相同/高相似英文问句，或与当前 queued/streaming 问句高相似时，不重复生成回答，当前最终答案保留；仅 completed question 记录时间，失败/取消不记录（后台取消后回前台仍可重新提问）。
- **最终答案替换**：只有显著不同的 completed 最终答案才替换当前展示答案；streaming、failed、cancelled 不替换；相似 completed 仍保留在历史 `answers` 中但不展示。
- **既有能力保持**：最终答案仅展示 completed（无 completed 时兜底 failed 错误行）、字号 30/28 与 25/23、横竖屏 45% / 55% 布局、退出字幕确认遮罩、退出并进入设置后重建会话、退出程序按钮均未改动。
- **合规**：无新增联网服务/声纹模型/第三方库/系统权限；无真实密钥、录音、sid 写入代码/测试/日志。

## 3. 验证结果（静态）

Windows 本地运行 10 个静态校验脚本，全部通过：

- `jingyi-display-font-scale`：29/29
- `jingyi-m0-skeleton`：50/50
- `jingyi-m1-pure-logic`：22/22
- `jingyi-m1-rework`：57/57
- `jingyi-m2-offline-stage`：37/37
- `jingyi-m3-offline-pipeline`：35/35
- `jingyi-m4-offline-retrieval`：34/34
- `jingyi-m5-setup-lifecycle`：41/41
- `jingyi-runtime-echo-guard`：11/11
- `jingyi-xunfei-v2-adapter`：24/24

Swift 测试方法静态发现总数：**490**；Swift 文件总数：**110**。

## 4. 待用户验证

本机未执行 Xcode 编译或 XCTest 实跑，需在 Codemagic 运行：

1. `iOS Simulator Build and Test`
2. `iOS Unsigned IPA`

如日志出现编译或测试失败，请回传日志继续修复。真实讯飞 V2 / DeepSeek 接口与真机验收仍保持 gated / 待验证；未开始 M6。
