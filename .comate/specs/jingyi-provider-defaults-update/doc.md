# 静译 iPad · 服务商默认配置更新（DeepSeek 默认模型 `deepseek-flash` + 讯飞同声传译 V2.0 备注）

日期：2026-12-28
范围：用户提供的外部文档变更同步——只更新默认模型、测试、静态校验与文档/注释；**不接真实 DeepSeek Key/接口、不实现真实讯飞 adapter、不开始 M4/M5、不做真机验收**；不修改冻结的 v1.2 规格原文与 samples。
前置事实：M3 离线实现已提交并推送（`78b27e6`，`main == origin/main`），6 个静态校验脚本全部通过（M3 32 / M2 34 / display 28 / rework 57 / M1 22 / M0 50），静态发现 325 个测试方法、64 个 Swift 文件；`78b27e6` 的 Codemagic 新构建结果仍待用户提供日志。

## 1. 需求

1. **DeepSeek 默认模型更新**（用户提供 2026-12-27 官方文档）：
   - 官方模型改为 `deepseek-flash`（默认）与 `deepseek-v4-pro`；Base URL 仍为 `https://api.deepseek.com`；
   - 把代码默认模型从过时的 `deepseek-chat` 改为 `deepseek-flash`；保留 `https://api.deepseek.com` 与 OpenAI 兼容 `/chat/completions` 不变；
   - 记录 `deepseek-v4-pro` 为可选的更高质量模型（常量预留，M5 设置页可选；本轮不增加 UI）；
   - 同步更新单测、静态校验断言、README 与 summary；冻结的 v1.2 规格中仍写 `deepseek-chat`，**不修改规格原文**，在 README 记录该覆盖决定。
2. **讯飞同声传译 V2.0 备注**：
   - 讯飞当前产品页为**同声传译 V2.0**；真实 adapter 实现前必须依据控制台 V2.0 文档（endpoint / 鉴权 / serviceId / 请求帧 / 响应字段 / `sentenceKey` 映射 / 方向参数），**不能照抄 V1 占位参数**；
   - 本轮不实现真实 adapter、不改现有 V1 占位配置值（M1/M2 合成测试仍保持通过），只把 `XunfeiWireModels.swift` / `XunfeiAuth.swift` 注释与 README 待验证清单明确标注为「V1 占位、禁止直接用于真实 adapter；真实接入前必须按控制台 V2.0 文档复核/重写」；
   - 同步在 M2/M3 静态校验中增加 V2.0 备注断言，防止后续误把 V1 占位当已验证参数。

## 2. 受影响文件

| 绝对路径 | 类型 | 内容 |
|---|---|---|
| `C:\Users\15986\ComateProjects\面试软件\JingYi\AI\LLMClient.swift` | 修改 | `LLMConfiguration.defaultModel = "deepseek-flash"`；新增 `static let proModel = "deepseek-v4-pro"`（注释说明默认与可选模型来源 2026-12-27 官方文档）；Base URL 保持 `https://api.deepseek.com` |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\LLMClientTests.swift` | 修改 | 请求体/默认值/脱敏描述断言改为 `deepseek-flash`；新增断言 `LLMConfiguration.proModel == "deepseek-v4-pro"` |
| `C:\Users\15986\ComateProjects\面试软件\JingYiTests\SSEDecoderTests.swift` | 修改 | 容错 JSON 测试样例中的 `"model":"deepseek-chat"` 改为 `"deepseek-flash"`（仅字符串样例，不涉及逻辑） |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\Engines\Xunfei\XunfeiWireModels.swift` | 修改（仅注释） | 顶部与 `XunfeiRequestConfig` 注释改为：当前产品页为同声传译 V2.0；本文件字段为 V1 占位，**禁止直接用于真实 adapter**；真实 adapter 前必须以控制台 V2.0 文档重写 endpoint/serviceId/参数/响应字段 |
| `C:\Users\15986\ComateProjects\面试软件\JingYi\Engines\Xunfei\XunfeiAuth.swift` | 修改（仅注释） | 标注 V1 鉴权/路径/serviceId 为占位；V2.0 的 endpoint、鉴权头/签名与 serviceId 待控制台 V2.0 文档确认 |
| `C:\Users\15986\ComateProjects\面试软件\.comate\specs\jingyi-m3-offline-pipeline\verify_static.py` | 修改 | `defaultModel` 断言改为 `deepseek-flash`；新增 `proModel` 断言；测试方法名不变 |
| `C:\Users\15986\ComateProjects\面试软件\.comate\specs\jingyi-m2-offline-stage\verify_static.py` | 修改 | Wire 配置集中断言增加「V2.0 待复核/禁止照抄 V1」备注检查（保持现有 34 项通过或 +1 项） |
| `C:\Users\15986\ComateProjects\面试软件\README.md` | 修改 | M3 条目默认模型改为 `deepseek-flash`（可选 `deepseek-v4-pro`）；DeepSeek 验证矩阵/待验证清单更新；讯飞待验证第 1 条改为「同声传译 V2.0，真实 adapter 前以控制台 V2.0 文档为准，禁止照抄 V1 占位」；规格决策区记录本次覆盖；文件树/静态校验项数同步 |
| `C:\Users\15986\ComateProjects\面试软件\.comate\specs\jingyi-provider-defaults-update\*` | 新增 | 本 doc / tasks / summary |

不修改：`JingYi-iPad-Framework-v1.2/**`（冻结规格）、`JingYi-iPad-Framework-v1.1/**`（已废弃）、`JingYi/AI/MockLLMClient.swift`（无模型名）、`JingYi/Engines/Xunfei` 的现有配置值与测试逻辑、`.github/workflows/ios-test.yml`、`codemagic.yaml`。

## 3. 实现细节

### 3.1 `LLMClient.swift`

```swift
struct LLMConfiguration: Equatable, Sendable {
    ...
    /// DeepSeek 官方 2026-12-27 文档：默认模型 `deepseek-flash`，可选更高质量 `deepseek-v4-pro`；
    /// Base URL 仍为 `https://api.deepseek.com`。v1.2 规格中的 `deepseek-chat` 已过时，本实现按用户指令覆盖。
    static let defaultBaseURL = "https://api.deepseek.com"
    static let defaultModel = "deepseek-flash"
    static let proModel = "deepseek-v4-pro"
    ...
}
```

说明：`init(model: String = LLMConfiguration.defaultModel, ...)` 自动取新默认值；`LLMRequestBuilder` / `OpenAICompatibleLLMClient` 逻辑不变；`redactedDescription` 现在显示 `deepseek-flash @ https://api.deepseek.com`。

### 3.2 测试更新

- `LLMClientTests.testRequestBuilderNormalizesURLAndSetsHeadersAndBody`：显式传入 `model: "deepseek-flash"` 并断言请求体 `model == "deepseek-flash"`。
- `LLMClientTests.testConfigurationDefaultsAndRedactedDescriptionHidesAPIKey`：断言 `configuration.model == "deepseek-flash"`、`LLMConfiguration.proModel == "deepseek-v4-pro"`、`redactedDescription` 含 `deepseek-flash` 且不含 apiKey；`baseURL` 仍为 `https://api.deepseek.com`、temperature 0.2、maxTokens 800、allowInsecureHTTP false。
- `SSEDecoderTests`：仅把容错 JSON 样例字符串中的 `"model":"deepseek-chat"` 改为 `"deepseek-flash"`。
- 其他测试（`MockLLMClientTests` 等）不依赖模型名，不变。

### 3.3 讯飞 V2.0 备注（仅注释与文档）

`XunfeiWireModels.swift` 顶部注释改为：

```swift
// MARK: - 请求配置（V1 占位值；当前产品页为同声传译 V2.0，真实 adapter 前必须按控制台 V2.0 文档重写）

/// 讯飞同声传译 V1 请求参数占位（**禁止直接用于真实 adapter**）。
///
/// 用户 2026-12-27 告知：讯飞当前产品页为**同声传译 V2.0**。真实 adapter 实现前必须以控制台
/// V2.0 文档确认 endpoint / serviceId / 鉴权方式 / `ist.*`、`streamtrans.*`、`tts` 是否必传 /
/// 响应 JSON 字段与 `sentenceKey` 映射；本文件的 `language`、`accent`、`domain`、`streamtransFrom/To`
/// 等只是 V1 公开示例占位，不得照抄进真实连接。
```

`XunfeiAuth.swift` 顶部注释补充：V1 的 `endpointURLString` / `host` / `path` / `serviceId` 与 RFC1123 + HMAC-SHA256 签名仅为 M1 合成向量与占位；V2.0 的地址、鉴权头/签名算法与 `serviceId` 待控制台 V2.0 文档确认，真实 adapter 不得直接复用 V1 占位值。

配置值与现有测试保持不变（`XunfeiAuthTests` 的固定向量、`XunfeiWireModelsTests` 的合成 fixture 继续通过）。

## 4. 边界条件与异常处理

- 仅默认值/文档/注释变化，不改变请求 URL、头、超时、SSE 解析、错误映射与重试逻辑。
- 旧配置兼容：当前无持久化 LLM 模型（M5 才有配置存储）；若未来读到旧值 `deepseek-chat`，按用户输入原样使用并由服务端报错映射为中文提示（不在本轮增加迁移逻辑）。
- `LLMConfiguration.proModel` 仅作为常量预留，不自动切换；用户可在设置中（M5）改为 `deepseek-v4-pro`。
- 不调用真实 DeepSeek / 讯飞接口；不修改 v1.2 规格原文；不把 V2.0 备注当作已完成接入。

## 5. 验证与交付

- 更新 M3/M2 静态校验脚本断言并运行全部 6 个脚本（M3 32、M2 34、display 28、rework 57、M1 22、M0 50；测试方法仍为 325、Swift 文件 64）。
- 提交并推送一次到 `main`；由用户在 Codemagic 手动新构建（该提交与 M3 改动一起进入新构建），确认 `TEST SUCCEEDED` 与 `Executed` 计数；未获得前 README/summary 继续标注「Codemagic 新构建结果待验证」。
- 不开始 M4/M5；真实 DeepSeek、真实讯飞 V2.0、真机音频、人工视觉验收保持「待验证」。

## 6. 预期结果

- `LLMConfiguration()` 默认模型为 `deepseek-flash`，Base URL 为 `https://api.deepseek.com`；`LLMConfiguration.proModel == "deepseek-v4-pro"`；相关单测与静态校验通过。
- README/注释明确：讯飞当前为同声传译 V2.0，真实 adapter 前必须以控制台 V2.0 文档为准，不得照抄 V1 占位参数。
- 仓库中除冻结的 v1.2 规格（与已废弃 v1.1）外，代码/测试/README 不再把 `deepseek-chat` 作为当前默认模型。
