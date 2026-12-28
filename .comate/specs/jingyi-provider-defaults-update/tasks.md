# 静译 iPad · 服务商默认配置更新（DeepSeek 默认模型 `deepseek-flash` + 讯飞同声传译 V2.0 备注）任务计划

- [✓] Task 1: 更新 LLMConfiguration 默认模型为 deepseek-flash 并预留 deepseek-v4-pro
    - 1.1: 修改 `JingYi/AI/LLMClient.swift`：`defaultModel = "deepseek-flash"`，新增 `static let proModel = "deepseek-v4-pro"`，注释注明来源为 2026-12-27 DeepSeek 官方文档且 v1.2 规格中的 `deepseek-chat` 已过时
    - 1.2: 确认 `defaultBaseURL = "https://api.deepseek.com"`、`init(model: = defaultModel)`、请求构造/SSE/错误映射逻辑保持不变

- [✓] Task 2: 更新相关单元测试
    - 2.1: 修改 `JingYiTests/LLMClientTests.swift`：请求构造测试显式使用并断言 `deepseek-flash`；默认配置测试断言 `model == "deepseek-flash"`、`LLMConfiguration.proModel == "deepseek-v4-pro"`、`redactedDescription` 含 `deepseek-flash` 且不含 apiKey；Base URL 仍为 `https://api.deepseek.com`
    - 2.2: 修改 `JingYiTests/SSEDecoderTests.swift`：容错 JSON 样例字符串 `"model":"deepseek-chat"` 改为 `"deepseek-flash"`（不改断言逻辑）
    - 2.3: 确认其他测试无 `deepseek-chat` 依赖

- [✓] Task 3: 标注讯飞同声传译 V2.0 待复核（仅注释）
    - 3.1: 修改 `JingYi/Engines/Xunfei/XunfeiWireModels.swift` 顶部与 `XunfeiRequestConfig` 注释：当前产品页为同声传译 V2.0，本文件为 V1 占位、禁止直接用于真实 adapter，真实 adapter 前必须以控制台 V2.0 文档重写 endpoint/serviceId/参数/响应字段
    - 3.2: 修改 `JingYi/Engines/Xunfei/XunfeiAuth.swift` 顶部注释：V1 的 endpoint/host/path/serviceId 与签名仅为占位与合成向量，V2.0 地址、鉴权与 serviceId 待控制台 V2.0 文档确认
    - 3.3: 保持 `XunfeiRequestConfig` 现有值、`XunfeiAuth` 现有常量与测试不变（确保 M1/M2 测试与静态校验不受影响）

- [✓] Task 4: 更新静态校验脚本
    - 4.1: 修改 `.comate/specs/jingyi-m3-offline-pipeline/verify_static.py`：`defaultModel` 断言改为 `deepseek-flash`，新增 `proModel = "deepseek-v4-pro"` 断言，保留其他检查
    - 4.2: 修改 `.comate/specs/jingyi-m2-offline-stage/verify_static.py`：Wire 配置集中断言增加 V2.0 待复核/禁止照抄 V1 占位备注检查

- [✓] Task 5: 更新 README 与编写 summary.md
    - 5.1: 更新 `README.md`：M3 条目默认模型改为 `deepseek-flash`（可选 `deepseek-v4-pro`）；DeepSeek 验证矩阵与待验证清单更新；讯飞待验证第 1 条改为「同声传译 V2.0，真实 adapter 前以控制台 V2.0 文档为准，禁止照抄 V1 占位」；规格决策区记录本次覆盖（不修改 v1.2 原文）；静态校验项数与文件树同步
    - 5.2: 编写 `.comate/specs/jingyi-provider-defaults-update/summary.md`，如实记录修改文件、静态校验结果、未验证项与 Codemagic 状态

- [✓] Task 6: 运行全部静态校验、提交推送并等待 Codemagic 新构建结果
    - 6.1: 运行 M3/M2/display/rework/M1/M0 六个静态校验脚本，确认 0 失败并记录通过数与测试方法总数（预期 325）
    - 6.2: 提交本次改动并推送一次到 `main`；不修改 `.github/workflows/ios-test.yml` 与 `codemagic.yaml`，不轮询
    - 6.3: 获取用户提供的 Codemagic 新构建日志，确认构建通过、全部测试通过并出现 `TEST SUCCEEDED` 与 `Executed` 计数，把实际结果写入 README/summary；若日志暴露失败则修复后重跑静态校验并再推送一次（`b3681d8` 首次构建：测试 target 因 `MockLLMClientTests.swift:150/171` `for await` 编译失败；`f161152` 第二次构建：编译通过、测试运行、2 个失败为 M3 多事件 SSE 空行与 Mock 关键词误判，均已修复；`9fac131` 第三次构建日志 `** TEST SUCCEEDED **`（2026-12-28 01:12:59，`Testing started completed` 55.008 秒；粘贴片段未含 `Executed` 计数行，静态发现 325 个测试方法），已写入 README 与本 summary）
