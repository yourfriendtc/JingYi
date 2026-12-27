# M1 返工任务计划（jingyi-m1-rework）

- [x] Task 1: 重构 XunfeiResultAssembler 为按 sentenceKey 的句子状态机
    - 1.1: 为 XunfeiRecognitionFragment / XunfeiTranslationFragment 增加必填 sentenceKey
    - 1.2: 增加 current SentenceState + draining 旧句队列 + closedKeys，替换扁平字段与按文本 lastFinalized 判重
    - 1.3: 识别/翻译按 sentenceKey 合并；新句开始 retireCurrent（就绪立即 final / 否则 draining）；旧句迟到片段归并回旧句，已关闭句忽略
    - 1.4: rpl 合法性校验（isValidReplacement），非法 rpl 整帧忽略且不设置 final
    - 1.5: 保持对齐窗口 tick、finish、isLast、reset、兼容计算属性
    - 1.6: 更新合成 fixture 与全部既有测试，新增同文本不同句、迟到旧译文、非法 rpl 等测试

- [x] Task 2: 修复 KnowledgePackV1（JSON note 分块、字段类型校验、chunk ID 冲突）
    - 2.1: note 调用 KnowledgeChunker 分块，生成唯一 ID（首块 packID/itemID，后续 #chunk-N）、继承标题、order 连续
    - 2.2: 新增 chunkIDConflict 错误并维护 seenChunkIDs（QA 与 note 都检查）
    - 2.3: 可选字段（title/aliases/keywords/answerZh/answerEn）与必填字段类型校验，中文错误可读
    - 2.4: 更新/新增 KnowledgeImporterTests 覆盖分块、冲突、类型错误

- [x] Task 3: 修复文字入口 10MB 检查与 KnowledgeChunker overlap 预算
    - 3.1: importMarkdown/importText 按 utf8.count 检查 10MB
    - 3.2: pack 预留 overlap 预算（hardMax - overlapMax - 1）
    - 3.3: applyOverlap 按当前块剩余硬上限裁剪/跳过 overlap，overlapSuffix 接收 maxChars 并校验 min/max
    - 3.4: 新增 10MB 文字入口与 overlap 预算测试；同步既有 note body 断言

- [x] Task 4: 统一 context 为最近 4 条 final（含 pending）并修复 PromptBuilder P1
    - 4.1: ParagraphAggregator question 上下文改为 finalsBefore(question.id).suffix(contextCount)
    - 4.2: 更新/新增 ParagraphAggregatorTests（总数 4 含 pending）
    - 4.3: AnswerPromptBuilder 增加 stripProtocolTags 并在 renderContext 应用
    - 4.4: 过滤空壳候选（先过滤再取前 8），空 question 走 NOTE 分支
    - 4.5: 新增 context 标签清洗与空壳候选测试

- [x] Task 5: XunfeiAuth 查询参数严格编码（+ → %2B）
    - 5.1: 实现 percentEncodeQueryComponent（unreserved 之外全部 %XX）
    - 5.2: signedURL 使用 percentEncodedQuery 构建，不依赖 queryItems 默认编码
    - 5.3: Python 独立计算含 + dummy 的授权与 raw URL 向量
    - 5.4: 新增含 + dummy 的 raw URL/%2B 断言测试

- [x] Task 6: 静态校验脚本、复跑与文档收尾
    - 6.1: 新增 jingyi-m1-rework/verify_static.py（关键实现/测试/无文本判重/向量复算/审计）
    - 6.2: 同步更新 jingyi-m1-pure-logic/verify_static.py 测试方法清单
    - 6.3: 运行 M0/M1/rework 三个静态校验脚本并记录结果
    - 6.4: 更新 README 状态与验证矩阵，写 summary.md，报告修改文件与未验证项
