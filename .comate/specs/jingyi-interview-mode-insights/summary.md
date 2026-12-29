# 面试模式、向量缓存、并行检索、答案缓存与运行统计 完成总结（jingyi-interview-mode-insights）

## 1. 完成内容

已按 `doc.md` 与 `tasks.md` 完成全部任务并推送：

- 代码提交：`c4f3ce0`（`Add interview mode, embedding cache, parallel retrieval, answer cache and usage metrics`）
- 分支：`main`

### 一、面试模式
- `AppConfig.interviewMode`（默认 false，`config.json` 持久化，缺省解码 false）。
- `SettingsHomeView` 设置首页「面试模式」Section（位于「状态摘要」与「麦克风」之间）提供可见 Toggle 与简短说明；`AppModel.setInterviewMode` 持久化，失败显示提示。
- `AppModel.RuntimeConfigSnapshot` 包含 `interviewMode`，`enterRuntime` 重建 coordinator 时透传。
- `ParagraphAggregator.interviewMode = true` 时：陈述仍入 `finalHistory`（字幕照常显示、仍可作为问句上下文），但不进入 pending、不生成 statement AnswerJob。
- `AutoSessionCoordinator` 暴露 `interviewMode` 并透传 pipeline/aggregator。
- `AnswerPipeline` 面试模式新的最终 `.question` 入队时抢占：`preemptForNewQuestion()` 递增 generation、取消旧 worker、清空 queue 并 markCancelled 全部旧 pending（含旧问题/陈述）、markCancelled 当前 running；旧答案 `.cancelled` 不显示，`displayedAnswerID` 保留上一条 completed；`run`/`runWorker` 用 generation + jobID 双重守卫防止迟到 delta/final/error 污染；ASR partial 不产生 AnswerJob、不触发抢占；课堂模式 `interviewMode=false` 保持既有行为。

### 二、持久化语义向量缓存
- 新 `EmbeddingCache.swift`：`CachedEmbedding`、`EmbeddingCacheFile`（`currentAlgorithmVersion = "semantic-index-v1"`、`embedderIdentifier`、`knowledgeVersion`、`entries`、FNV-1a `textHash`、`isValid`）。
- `SemanticIndex` 支持 `cachedEmbeddings` 复用（textHash 匹配才复用）、暴露 `cacheEntries`；NLEmbedding 不可用仍返回不可用并由 BM25 fallback。
- `PreparedRetriever` 支持缓存向量透传并暴露 `embeddingCacheEntries`。
- `KnowledgeStore`：`documents.json` 持久化 `knowledgeVersion`（缺省 `"0"`，每次 `apply` 自增）；`embeddings-cache.json` 与 `documents.json` 同目录，校验 algorithmVersion/embedderIdentifier/knowledgeVersion 后直接复用向量；导入/覆盖/快速添加/启用禁用/删除/清空均递增版本并重建/失效向量缓存；写入 `.atomic`，事务化保持成功后才替换内存。

### 三、BM25 字段加权 + 并行检索
- `BM25FieldWeights` 集中默认权重（question 3.0 / aliases 2.5 / keywords 2.0 / title 1.5 / body 1.0），`BM25Index` 从 `weights` 取值；k1=1.5、b=0.75、top12、IDF、同分 chunkID 升序不变。
- `PreparedRetriever.retrieve` 用 `DispatchGroup` + `DispatchQueue` + 锁结果容器并行执行 BM25 与语义检索，再 RRF 融合；top8、1500 截断、6000 预算、promptID P1…P8、召回门槛与确定性排序不变；query 仍为英文原问句 + 中文译文，semanticQuery 仍为英文原问句。

### 四、答案缓存
- 新 `AnswerCache.swift`：`AnswerCacheEnvironment`、`CachedAnswer`、内存 LRU `AnswerCache`（默认 64）、`AnswerCacheKeyBuilder`（kind + 规范化中英文目标 + knowledgeVersion + model/baseURL/promptVersion + 上下文摘要）。
- `AnswerPromptBuilder.promptVersion = "jp-2026-12-29-fp1"`；`AppModel` 注入 cache environment 与 knowledgeVersion provider。
- `AnswerPipeline` run 前查缓存：命中构造新 completed id（`forceReplace: true`）跳过检索/LLM，保留中英文/mode/sourceTitles，记录 `answerCacheHit`；仅 completed 写入缓存，failed/cancelled/streaming 不写；知识版本变化自然失效。

### 五、延迟/用量测量
- `LLMUsage`/`SSEEvent.usage`：解析 `prompt_tokens`/`completion_tokens`/`prompt_cache_hit_tokens`，缺失回退 `prompt_tokens_details.cached_tokens`，仍缺失为 nil；仅 `total_tokens` 的旧帧不产生 usage 事件。
- `LLMClient.streamEvents`（默认包装旧 `stream` 兼容），`OpenAICompatibleLLMClient` 实现并保持 `stream` 过滤 delta；DeepSeek 默认 host 发送 `stream_options.include_usage=true`，自定义 host 不发送；保持 temperature 0.2、max_tokens 800、stream true、thinking disabled。
- 新 `AnswerMetrics.swift`：脱敏 `AnswerMetricRecord`（检索命中/候选数/耗时、mode、首字延迟、总耗时、prompt/completion/prompt_cache_hit tokens、answerCacheHit、failed、cancelled；不含问题/回答全文/密钥/URL）、`AnswerMetricsSummary`（平均/中位首字延迟、平均总耗时、来源模式计数、token 累计、缓存命中率）、`AnswerMetricsStore`（`Application Support/JingYi/metrics/answer-metrics.jsonl` JSONL 追加/重载/坏行跳过/最近记录）。
- `AnswerPipeline` 记录 run 指标：检索计时/候选、首字延迟、usage、总耗时；每 job 只记录一次；缓存命中/失败/取消均记录；`AppModel` 注入 `metricsStore` 并绑定 pipeline 回调。
- 新 `UsageStatisticsView` + `SettingsHomeView`「运行统计」导航：空状态「暂无运行统计记录」、汇总、来源模式、最近记录。

## 2. 既有能力确认
- 不改翻译方案/讯飞 V2 协议；不改 deepseek-flash / thinking disabled；无额外 LLM 相关性调用。
- 保留只显示 completed 最终答案（无 completed 时 failed 兜底）、字号 30/28 与 25/23、45/55 布局、第一人称回答、回声/60 秒重复问题抑制、退出程序按钮、设置返回后重建、输入增益及既有测试。
- 无新增联网服务/第三方库/系统权限；无真实密钥/录音/sid 进入代码/测试/日志。

## 3. 验证结果（静态）

Windows 本地运行 12 个静态校验脚本，全部通过（新增 `jingyi-interview-mode-insights` 20 项）：

- `jingyi-display-font-scale` 29、`jingyi-first-person-answers` 10、`jingyi-interview-mode-insights` 20、`jingyi-m0-skeleton` 50、`jingyi-m1-pure-logic` 23、`jingyi-m1-rework` 57、`jingyi-m2-offline-stage` 37、`jingyi-m3-offline-pipeline` 35、`jingyi-m4-offline-retrieval` 34、`jingyi-m5-setup-lifecycle` 41、`jingyi-runtime-echo-guard` 11、`jingyi-xunfei-v2-adapter` 24。

Swift 测试方法静态发现总数：**525**；Swift 文件总数：**117**。

## 4. 待用户验证
本机未执行 Xcode 编译或 XCTest 实跑，请在 Codemagic 运行：
1. `iOS Simulator Build and Test`
2. `iOS Unsigned IPA`

如日志出现编译或测试失败，请回传日志继续修复。真实接口/真机验收保持 gated / 待验证；未开始 M6。

> **面试模式开关位置**：设置首页（`SettingsHomeView`）顶部「状态摘要」下方、「麦克风」上方的「面试模式」Section 内 Toggle。
