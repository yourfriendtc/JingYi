# 面试模式、向量缓存、并行检索、答案缓存与运行统计任务计划

- [x] Task 1: 配置与设置入口（面试模式 / 运行统计）
    - 1.1: `AppConfig` 新增 `interviewMode: Bool = false`，补齐 init/CodingKeys/decodeIfPresent/encode/sanitized
    - 1.2: `AppModel` 新增 `interviewMode` 派生属性、`setInterviewMode(_:)` 持久化与错误提示；`RuntimeConfigSnapshot` 增加 interviewMode；`enterRuntime` 透传 coordinator
    - 1.3: `AppModel` 注入 `metricsStore`，创建 coordinator 后设置 `pipeline.onAnswerMetric` 回调与 answer cache environment / knowledgeVersion provider
    - 1.4: `SettingsHomeView` 增加「面试模式」Section（Toggle + 简短说明）与「运行统计」NavigationLink
    - 1.5: 新建 `UsageStatisticsView`：空状态、最近记录、来源模式统计、平均/中位首字延迟、平均总耗时、token、answer cache 命中率

- [x] Task 2: ParagraphAggregator 与 AutoSessionCoordinator 面试模式
    - 2.1: `ParagraphAggregator` 增加 `var interviewMode: Bool = false`；面试模式 statement 仍入 finalHistory 但不进入 pending/不回调 proposal
    - 2.2: `AutoSessionCoordinator` 增加 `let interviewMode: Bool`、透传 `interviewMode` / cache environment / knowledgeVersion provider / now 参数；创建 aggregator 后设置 interviewMode
    - 2.3: 保持课堂模式默认行为与既有生命周期/R5/音频/回声/重复问题抑制逻辑

- [x] Task 3: AnswerPipeline 面试模式抢占
    - 3.1: `AnswerPipeline` 增加 `interviewMode`、`now`、缓存/指标参数（默认值保持旧测试构造不变）
    - 3.2: `enqueue` 在面试模式且 `.question` 时抢占：generation++、cancel worker、清空 queue 并 markCancelled 旧 pending、markCancelled running、不改 displayedAnswerID
    - 3.3: `runWorker`/`run` 加入 generation/jobID 守卫，旧任务迟到 delta/final/error 不得改新回答或覆盖 cancelled
    - 3.4: 保持课堂模式不抢占、single worker、重试、暂停、R5、回声与替换规则

- [x] Task 4: 持久化语义向量缓存基础（EmbeddingCache / SemanticIndex / PreparedRetriever）
    - 4.1: 新建 `EmbeddingCache.swift`：`CachedEmbedding`、`EmbeddingCacheFile`、算法版本、FNV-1a textHash、isValid
    - 4.2: `SemanticIndex` 支持 `cachedEmbeddings` 复用（textHash 匹配才复用）、暴露 `cacheEntries`、保持 embedder 不可用 fallback
    - 4.3: `PreparedRetriever` 支持传入 cachedEmbeddings 并暴露 `embeddingCacheEntries`

- [x] Task 5: KnowledgeStore knowledgeVersion 与向量缓存持久化
    - 5.1: `PersistedKnowledge`/`KnowledgeStore` 增加 knowledgeVersion（缺省 "0"）与整数自增函数；每次 apply 变更版本
    - 5.2: `KnowledgeStore` 加载 `embeddings-cache.json`（validate algorithmVersion/embedderIdentifier/knowledgeVersion），有效则复用向量
    - 5.3: `apply` 重建 retriever 并原子写 documents.json + embeddings-cache.json，成功后再替换内存（事务化）；NLEmbedding 不可用时仅 BM25
    - 5.4: 保持 `documents.json`/cache 均在 knowledge 应用支持目录内，无第三方依赖

- [x] Task 6: BM25 字段权重集中与并行检索
    - 6.1: `BM25Index` 新增 `BM25FieldWeights`（question 3.0/aliases 2.5/keywords 2.0/title 1.5/body 1.0），`weightedTermCounts` 从单一权重来源取值，保持确定性排序
    - 6.2: `PreparedRetriever.retrieve` 并行执行 BM25 与语义检索（DispatchGroup+NSLock 结果收集），保持 RRF/top8/6000/promptID/召回门槛不变
    - 6.3: 保持 query = 英文原问句 + 中文译文、semanticQuery = 英文；不使用历史回答/上下文

- [x] Task 7: 答案缓存（AnswerCache）
    - 7.1: 新建 `AnswerCache.swift`：`AnswerCacheEnvironment`、`CachedAnswer`、LRU `AnswerCache`（容量 64）
    - 7.2: 实现 `AnswerCacheKeyBuilder`（kind + 规范化中英文 + knowledgeVersion + model/baseURL/promptVersion + 上下文摘要）
    - 7.3: `AnswerPipeline` run 前查缓存；命中构造新 completed id、forceReplace、跳过检索/LLM、保留 mode/sourceTitles、metrics cacheHit；仅完成答案写缓存
    - 7.4: `AnswerPromptBuilder` 新增 `promptVersion`；失败/取消/流式不写缓存

- [x] Task 8: LLM usage 解析与 stream_options
    - 8.1: `LLMUsage`（prompt_tokens/completion_tokens/prompt_cache_hit_tokens，缺失 nil）、`LLMStreamEvent`、`SSEDecoder` 解析 usage（仅可识别字段）
    - 8.2: `LLMClient` 新增 `streamEvents` 默认包装旧 `stream`；`OpenAICompatibleLLMClient` 实现 streamEvents 并保持 stream 过滤 delta 兼容旧测试
    - 8.3: `LLMChatRequest` 增加 `stream_options.include_usage=true`，仅 DeepSeek 默认 host 发送；保持 temperature 0.2、max_tokens 800、stream true、thinking disabled

- [x] Task 9: 脱敏指标与 AnswerPipeline 采集
    - 9.1: 新建 `AnswerMetrics.swift`：`AnswerMetricRecord`（无问题/回答/密钥/URL）、`AnswerMetricsSummary` 平均/中位/命中率/token、`AnswerMetricsStore` JSONL 读写
    - 9.2: `AnswerPipeline` 记录检索命中/候选数/耗时、mode、首字延迟、总耗时、usage、cacheHit、failed/cancelled；每 job 只记录一次
    - 9.3: 缓存命中、无 usage 缺失记 nil、失败/取消仍记录；重试重置首字/usage 计时

- [x] Task 10: 面试模式与配置测试
    - 10.1: `AppConfigStoreTests` 增加 interviewMode 默认 false、round-trip、缺省字段测试
    - 10.2: `AppModelTests` 增加 setInterviewMode 持久化与重建 coordinator 使用 interviewMode 测试
    - 10.3: `ParagraphAggregatorTests` 增加面试模式陈述不产生 proposal、课堂模式保持
    - 10.4: `AutoSessionCoordinatorTests` 增加面试模式陈述不回答、新 final question 抢占旧 streaming/queued、partial 不抢占、旧答案保留到新答案完成
    - 10.5: `AnswerPipelineTests` 增加抢占 + 旧半成品隐藏 + 迟到 delta 不污染 + queued 旧任务 cancelled + 课堂模式不抢占

- [x] Task 11: 向量缓存 / 检索测试
    - 11.1: `KnowledgeStoreTests` 增加重建 store 复用向量（chunk embed 调用 0）、内容变化失效重建、算法/embedder/版本变化失效、knowledgeVersion 导入/快速添加/禁用/删除/清空均变化
    - 11.2: `SemanticIndexTests` 增加缓存复用、textHash 不匹配失效、不可用 fallback
    - 11.3: `BM25IndexTests` 增加中文 alias/keyword 命中、字段权重排序与 `BM25FieldWeights` 数值测试
    - 11.4: `PreparedRetrieverTests` 增加并行检索确定性/候选数量/top8/预算/中文 alias 测试

- [x] Task 12: 答案缓存测试
    - 12.1: 新建 `AnswerCacheTests`：LRU 淘汰/命中顺序、key 规范化大小写/标点、上下文不同/知识版本/模型/BaseURL/promptVersion 不同不命中
    - 12.2: `AnswerPipelineTests` 增加同题重复命中跳过 LLM、新 completed id、mode/sourceTitles 保留、cacheHit 标记
    - 12.3: 增加 failed/cancelled/streaming 不缓存、知识版本变化后失效、导入/删除/禁用后不命中

- [x] Task 13: usage / 指标 / 统计测试
    - 13.1: `SSEDecoderTests` / `LLMClientTests` 增加 usage 解析（含 prompt_cache_hit_tokens、cached_tokens、缺失 nil）、stream_options DeepSeek 发送与自定义不发送、请求体参数保持
    - 13.2: `FakeLLMClient` 支持可选 usage 与 streamEvents（默认 nil 不影响旧测试）
    - 13.3: 新建 `AnswerMetricsTests`：首字延迟计时、检索信息、缓存命中标记、失败/取消、汇总平均/中位/命中率/token、JSONL 重载、空状态汇总

- [ ] Task 14: 静态校验、README 与提交推送
    - 14.1: 按实现更新 m3/m4/m5/runtime-echo static token（保持语义检查不弱化）
    - 14.2: 新增 `jingyi-interview-mode-insights/verify_static.py` 覆盖五项功能与测试方法
    - 14.3: 运行全部静态校验通过，确认既有功能（completed 展示/字号/布局/第一人称/回声/退出/增益）保持
    - 14.4: 更新 README 与相关注释
    - 14.5: 检查 diff/脱敏，提交并推送 `main`
    - 14.6: 告知用户运行 `iOS Simulator Build and Test` 与 `iOS Unsigned IPA`
