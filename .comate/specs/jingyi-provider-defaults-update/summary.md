# 静译 iPad · 服务商默认配置更新（DeepSeek 默认模型 `deepseek-flash` + 讯飞同声传译 V2.0 备注）总结

日期：2026-12-28
范围：用户提供的外部文档变更同步（DeepSeek 2026-12-27 官方文档：默认模型 `deepseek-flash`、可选 `deepseek-v4-pro`、Base URL 不变；讯飞当前产品页为同声传译 V2.0，真实 adapter 前必须以控制台 V2.0 文档为准、禁止照抄 V1 占位）。**不接真实 DeepSeek Key/接口、不实现真实讯飞 adapter、不开始 M4/M5、不做真机验收**；不修改冻结的 v1.2 规格原文与 samples。
前置事实：M3 离线实现已提交推送（`78b27e6`）；本次改动前 6 个静态校验脚本通过（M3 32 / M2 34 / display 28 / rework 57 / M1 22 / M0 50），325 个测试方法、64 个 Swift 文件；`78b27e6` 的 Codemagic 新构建结果仍待用户日志。

## 1. 修改文件

| 文件 | 类型 | 内容 |
|---|---|---|
| `JingYi/AI/LLMClient.swift` | 修改 | `LLMConfiguration.defaultModel = "deepseek-flash"`；新增 `static let proModel = "deepseek-v4-pro"`；注释注明来源为 DeepSeek 2026-12-27 官方文档、v1.2 规格中的 `deepseek-chat` 已过时并按用户指令覆盖；`defaultBaseURL` 保持 `https://api.deepseek.com`；请求构造/SSE/错误映射/重试逻辑不变 |
| `JingYiTests/LLMClientTests.swift` | 修改 | 请求构造测试显式使用并断言 `deepseek-flash`；默认配置测试断言 `model == "deepseek-flash"`、`LLMConfiguration.proModel == "deepseek-v4-pro"`、`redactedDescription` 含 `deepseek-flash` 且不含 apiKey；Base URL/temperature/maxTokens/allowInsecureHTTP 断言保持 |
| `JingYiTests/SSEDecoderTests.swift` | 修改 | 容错 JSON 样例字符串 `"model":"deepseek-chat"` → `"deepseek-flash"`（仅样例文本，断言逻辑不变） |
| `JingYi/Engines/Xunfei/XunfeiWireModels.swift` | 修改（仅注释） | 标注当前产品页为同声传译 V2.0；本文件为 V1 占位、**禁止直接用于真实 adapter**；真实 adapter 前必须以控制台 V2.0 文档重写 endpoint/serviceId/鉴权/参数/响应字段；配置值与测试不变 |
| `JingYi/Engines/Xunfei/XunfeiAuth.swift` | 修改（仅注释） | 标注 V1 endpoint/host/path/serviceId 与签名仅为占位与合成向量；V2.0 地址/鉴权头/签名算法/serviceId 待控制台 V2.0 文档确认 |
| `.comate/specs/jingyi-m3-offline-pipeline/verify_static.py` | 修改 | `defaultModel` 断言改为 `deepseek-flash`，新增 `proModel = "deepseek-v4-pro"` 断言（检查项仍 32 项） |
| `.comate/specs/jingyi-m2-offline-stage/verify_static.py` | 修改 | Wire 配置集中断言增加「同声传译 V2.0 / 禁止直接用于真实 adapter / 不得照抄进真实连接」备注检查（检查项仍 34 项） |
| `README.md` | 修改 | M3 条目默认模型与 Base URL 更新；验证矩阵讯飞/DeepSeek 行更新；待验证清单第 1 条改为同声传译 V2.0（禁止照抄 V1 占位）、新增第 9 条记录本次默认配置覆盖；规格决策区增加「补充（2026-12-28）」行；文件树同步 |
| `.comate/specs/jingyi-provider-defaults-update/*` | 新增 | 本 doc / tasks / summary |

未修改：`JingYi-iPad-Framework-v1.2/**`（冻结规格，其中仍写 `deepseek-chat` 与 V1 描述）、`JingYi-iPad-Framework-v1.1/**`（已废弃）、`MockLLMClient.swift`、`XunfeiRequestConfig` 现有配置值、`XunfeiAuth` 现有常量、`.github/workflows/ios-test.yml`、`codemagic.yaml`。

## 2. 关键行为

- `LLMConfiguration()` 默认值：`baseURL = "https://api.deepseek.com"`、`model = "deepseek-flash"`、`temperature = 0.2`、`maxTokens = 800`、`allowInsecureHTTP = false`；`LLMConfiguration.proModel == "deepseek-v4-pro"`（常量预留，M5 设置页可选，本轮无 UI）。
- `LLMRequestBuilder` / `OpenAICompatibleLLMClient` 行为不变：请求体 `model` 取自配置（默认 `deepseek-flash`），URL 仍为 `https://api.deepseek.com/chat/completions`。
- 讯飞 V1 占位配置值与现有 `XunfeiAuthTests` / `XunfeiWireModelsTests` 不变；仅在注释、README 与 M2 静态校验中明确「当前产品页为同声传译 V2.0，真实 adapter 前必须按控制台 V2.0 文档重写，禁止照抄 V1 占位」。
- 仓库内 `deepseek-chat` 仅保留在冻结的 v1.2 规格（与已废弃 v1.1）及 README 历史/覆盖说明中，不再作为代码默认模型。

## 3. 实际运行的静态校验（Windows）

| 命令 | 结果 |
|---|---|
| `python .comate/specs/jingyi-m3-offline-pipeline/verify_static.py` | **33 passed, 0 failed**；325 个测试方法、64 个 Swift 文件 |
| `python .comate/specs/jingyi-m2-offline-stage/verify_static.py` | **34 passed, 0 failed** |
| `python .comate/specs/jingyi-display-font-scale/verify_static.py` | **28 passed, 0 failed** |
| `python .comate/specs/jingyi-m1-rework/verify_static.py` | **57 passed, 0 failed** |
| `python .comate/specs/jingyi-m1-pure-logic/verify_static.py` | **22 passed, 0 failed** |
| `python .comate/specs/jingyi-m0-skeleton/verify_static.py` | **50 passed, 0 failed** |

静态校验不等同于编译/XCTest 实跑。

## 4. 提交与 Codemagic 验证状态

- 本次改动与文档一起提交并推送一次到 `main`（`b3681d8`，与 M3 `78b27e6` 一起）；未修改 workflow / `codemagic.yaml`，未轮询。
- **`b3681d8` 首次 Codemagic 构建实际结果（用户提供日志，2026-12-27 16:18 UTC）**：App target 编译通过（包含本次 `deepseek-flash` 常量改动）；`JingYiTests` 仅 `MockLLMClientTests.swift:150/171` 因 `for await` 遍历 `AsyncThrowingStream` 未写 `try await`、测试函数未标 `throws` 编译失败（`TEST FAILED`，测试未运行）；本次服务商配置改动本身无编译错误。
- **修复**：`testMockOutputFlowsThroughAnswerTagParser` 改为 `async throws` + 两处 `for try await`（commit `f161152`），M3 静态校验增加防回归断言（M3 33 项），6 个脚本全部通过。
- **`f161152` 第二次 Codemagic 构建实际结果（用户提供日志，2026-12-27 16:27 UTC）**：构建通过、测试实际运行；325 个测试中 2 个失败（`LLMClientTests.testStreamingSSEWithStubProtocol` 多事件 SSE 空行丢失；`MockLLMClientTests.testScriptedAnswerCoversPreparedMixedAndGeneral` 候选资料关键词误判），均为 M3 新代码/测试问题，**本次服务商默认配置改动（`deepseek-flash`、V2.0 备注）无失败**。两处失败已修复（逐字节切行保留空行；Mock 关键词只匹配目标英文），M3 静态校验 33 项通过。
- **`9fac131` 第三次 Codemagic 构建实际结果（用户提供日志片段，2026-12-28 01:12:59）**：构建与测试运行完成，日志 `Testing started completed`（55.008 秒）与 **`** TEST SUCCEEDED **`**；粘贴片段未含 `Executed … tests` 计数行（静态发现 325 个测试方法）。含本次 `deepseek-flash` 默认模型与讯飞 V2.0 注释改动，已完成真实编译与全量单测。

## 5. 未验证项

| 项目 | 状态 |
|---|---|
| Codemagic 新构建（`9fac131`，含 M3 与本次默认模型改动） | **已确认 `** TEST SUCCEEDED **`**（2026-12-28 01:12:59 用户提供日志片段；粘贴片段未含 `Executed … tests` 计数行，静态发现 325 个测试方法） |
| Xcode 16.4 编译本次改动（常量/注释/测试字符串） | **已通过**（`b3681d8`/`f161152` 编译通过；`9fac131` 构建与测试 `TEST SUCCEEDED`） |
| 真实 DeepSeek（`deepseek-flash` / `deepseek-v4-pro`）流式接口与测试连接 | **待验证**（无真实 Key；官方模型名以用户提供文档为准，实际可用性待真实请求确认） |
| 真实讯飞同声传译 V2.0（endpoint/鉴权/serviceId/参数/响应字段/`sentenceKey` 映射） | **待验证**（真实 adapter 未实现；必须先依据控制台 V2.0 文档，禁止照抄 V1 占位） |
| 真机音频采集、双栏舞台/回答列/设置页人工视觉验收 | **待验证**（保持） |
| M4（备课检索/BM25/NLEmbedding/RRF）/ M5（设置/Keychain/生命周期）/ M6（真机验收） | 未开始 |
