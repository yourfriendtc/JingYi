# M1 返工遗留修复与 iOS CI 任务计划（jingyi-m1-rework-2）

- [x] Task 1: 无歧义全局知识 ID（Markdown 格式 + JSON 命名空间/转义）
    - 1.1: 新增 KnowledgeID（encodeComponent / jsonChunkBase / noteChunkID / textDocumentStableID / textChunkID）
    - 1.2: KnowledgeImporter Markdown/TXT stableID 包含 format 并改用 KnowledgeID
    - 1.3: KnowledgePackV1 chunk ID 改用 KnowledgeID.jsonChunkBase / noteChunkID
    - 1.4: 新增 KnowledgeIDTests 与跨包/格式/note 后缀测试，更新既有 ID 断言

- [x] Task 2: 截断候选仅保留实质正文
    - 2.1: AnswerPromptBuilder RenderedCandidate + substantiveRanges
    - 2.2: truncationPrefixLength / retainsSubstantiveContent；预算 else 分支检查后追加或停止
    - 2.3: 新增 4 个预算边界测试（QA 无答案正文、NOTE 仅头部、保留正文、remaining<=40）

- [x] Task 3: 发 final 前先 flush 更老 draining
    - 3.1: retireCurrent ready 分支先 flushAllDraining 再发当前句 final
    - 3.2: finalizeDraining(at:) 先 flush 0..<index 更老 draining 再发目标句
    - 3.3: 新增三句顺序与中间 draining 迟到译文顺序测试

- [x] Task 4: 静态校验与 GitHub Actions
    - 4.1: 更新 rework verify_static.py 并复跑 rework/M1/M0
    - 4.2: commit + push 触发 iOS Build & Test
    - 4.3: 轮询 Actions，记录实际 build/test 结果与未验证项到 summary
