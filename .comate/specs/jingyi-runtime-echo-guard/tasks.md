# 运行态答案回声 / 重复问题抑制实现任务计划

- [x] Task 1: 新增本地文本规范化与相似度工具
    - 1.1: 新建 `JingYi/Session/RuntimeTextGuard.swift`，仅 `import Foundation`
    - 1.2: 实现 `RuntimeTextNormalizer.normalize`（小写、去标点、压空白）与 `tokens`（英文按词、CJK 按字符）
    - 1.3: 实现 `RuntimeTextSimilarity.isSimilar/isSimilarNormalized/isEcho/isSignificantlyDifferent` 及阈值常量、短文本保护
    - 1.4: 核对无网络/第三方/系统权限依赖，无密钥/录音/sid 字面量

- [x] Task 2: 更新 AnswerPipeline 当前展示答案替换规则
    - 2.1: 增加 `displayedAnswerID`、`currentFinalAnswer` 与 `onAnswerCompleted` 回调
    - 2.2: 调整 `visibleAnswers`：优先返回当前展示答案，保留 `visibleAnswerLimit = 1` 与既有 fallback 表达式
    - 2.3: `applyFinal` 中与当前 completed 答案比较，仅显著不同才替换；streaming/queued 不改变展示答案
    - 2.4: `markFailed` 仅在无 completed 展示答案时兜底展示；`markCancelled` 不替换；`reset` 清空 `displayedAnswerID`
    - 2.5: 保持单 worker、重试、取消、R5、检索与提示词逻辑不变

- [x] Task 3: 更新 AutoSessionCoordinator 回声过滤与重复问题抑制
    - 3.1: 保存注入的 `scheduler`，新增 `questionDedupWindow = 60` 与 `recentAnsweredQuestions` 记录
    - 3.2: `init` 绑定 `pipeline.onAnswerCompleted` 记录 completed question 的规范化目标与时间
    - 3.3: `ingest` 顶部加入 `isAnswerEcho` 过滤：移除同 id 非 final 字幕并直接返回，不入 captions/aggregator
    - 3.4: `handle(_ proposal:)` 对 `.question` 执行 `isDuplicateQuestion`（近期已回答 + queued/streaming 活跃任务），命中则跳过 enqueue
    - 3.5: `start()` / `resetSession()` 清空近期已回答问题；`suspendForBackground()` 保留记录且被取消任务不算已回答

- [x] Task 4: 新增 RuntimeTextGuardTests
    - 4.1: 测试规范化小写/去标点/压空白/CJK
    - 4.2: 测试回声：相等与主要内容包含于答案命中；极短文本/无关文本不命中
    - 4.3: 测试问句相似度：相同/高相似命中；不同问句不命中
    - 4.4: 测试显著不同判定：相同/包含为不显著不同；内容不同为显著不同

- [x] Task 5: 扩充 AutoSessionCoordinatorTests
    - 5.1: `testAnswerEchoIsIgnoredAndDoesNotReplaceAnswerOrShowCaption`：回声不新增 captions/answers/请求，旧答案保留
    - 5.2: `testDuplicateQuestionWithinWindowDoesNotRegenerateAnswer`：60 秒内重复问句不重复回答；推进 61 秒后可再次回答
    - 5.3: `testNewQuestionStillGeneratesNewAnswer`：真正新问题正常回答并替换展示
    - 5.4: `testFailedOrCancelledAnswerDoesNotReplaceCurrentFinalAnswer`：failed/cancelled 不替换当前最终答案
    - 5.5: 核对既有后台暂停/恢复测试与新 60 秒去重语义兼容

- [x] Task 6: 扩充 AnswerPipelineTests
    - 6.1: `testSimilarCompletedAnswerDoesNotReplaceCurrentFinalAnswer`：相似 completed 保留旧展示答案
    - 6.2: `testFailedAnswerDoesNotReplaceCompletedFinalAnswer`：failed 不替换 completed
    - 6.3: 核对既有 streaming/cancelled 不替换与显著不同 completed 替换测试继续成立

- [x] Task 7: 更新静态校验与 README
    - 7.1: 运行全部 9 个 `verify_static.py`；按需更新 m3/m5 静态断言 token（不弱化语义检查）
    - 7.2: 新增/核对静态检查覆盖 RuntimeTextGuard 文件、回声/重复问题/替换规则及新增测试方法
    - 7.3: 更新 README 记录运行态回声/重复问题抑制规则与测试数量
    - 7.4: 确认无新增输出路径/联网服务/声纹模型，既有字号 30/28、25/23、45/55、退出重建、退出程序保持不变

- [ ] Task 8: 提交并推送供 Codemagic 验证
    - 8.1: 检查 `git diff` 与密钥/日志脱敏
    - 8.2: 提交并推送 `main`
    - 8.3: 告知用户运行 `iOS Simulator Build and Test` 与 `iOS Unsigned IPA` 并等待日志
