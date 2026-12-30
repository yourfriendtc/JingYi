# 静译 · 口语直接回答、统一字号与朗读进度自动滚屏（iPad + iPhone 共用）

## 1. 背景与目标

用户在 iPhone 真机使用后提出三点修改，要求统一修改共享 UI / 提示词（iPad 同步生效），并保留以下既有行为：

- 只显示 `.completed` 最终答案，不显示 streaming / queued / cancelled 半成品，无流式闪屏；
- 面试模式、右上角「退出字幕」按钮、退出确认遮罩、「退出程序」按钮；
- 答案回声抑制（被识别为答案回声的句子不显示在提问字幕、不触发新回答）；
- iPad 横屏左右 45%/55%、iPad 竖屏上下 45%/55%、iPhone 无论横竖屏上下 45%/55% 的布局；
- 只麦克风采集、全程不出声、无第三方依赖、仅 Apple 框架、iOS 17+、同一份 App target / unsigned IPA。

本轮改动范围：

1. **回答只显示候选人此刻直接说出口的最终答案**：改提示词角色/规则，删除展示层机械前缀兜底，过滤空正文/元回答，空白问题不调用 LLM；保持 thinking disabled，LLM 客户端不得读取/显示 `reasoning_content`。
2. **字号统一**：英文字幕与英文回答都用 24；中文字幕与中文回答都用 22；标签最低 15 不变；全部乘 `display.fontScale`；颜色/来源标签不变；iPhone、iPad 与最大字号下不截断。
3. **长答案按朗读进度自动滚屏**：仅当当前 completed 最终答案在答案区溢出、且答案回声匹配命中时启用；扩展回声检测返回规范化词级进度；答案按句子片段布局，进度变化时平滑滚动保持当前句可见；内容放得下不滚；新答案回顶部；用户手动滚动后不被无故拉回。

真实构建/测试仍以用户回传的 Codemagic 日志为唯一验证依据；本机仅做静态校验与代码修改，不宣称已编译或已运行 XCTest。

---

## 2. 需求场景与处理逻辑

### 2.1 回答只显示直接口语答案

#### 2.1.1 提示词角色与规则（`AnswerPromptBuilder`）

- `systemPrompt` 角色改为「为候选人写现场口语回答的助手，只输出候选人此刻应直接说出的答案」。
- 保留 `ANSWER SOURCE POLICY`、`OUTPUT FORMAT`（`<use>/<sources>/<zh>/<en>` 四标签顺序）、纯文本、长度要求、untrusted data 防护；来源选择仍只走 `<use>/<sources>` 独立协议。
- 新增 `DIRECT SPOKEN ANSWER` 规则：
  - 只输出候选人此刻应直接说出的最终答案；
  - 禁止输出 AI 的想法、分析、推理、解题过程、复述问题、评价问题、开场套话或 “作为 AI”；
  - 不得在正文中提及备课资料、模型、提示词或来源标签；
  - QUESTION 与 STATEMENT 均适用。
- `FIRST-PERSON VOICE` 改为自然第一人称规则：
  - 中文自然使用「我 / 我的」，英文自然使用 `I / my`；
  - 明确禁止为了满足第一人称机械添加 `我认为：` / `I think: ` 前缀；
  - 明确禁止元话语：`这个问题是……`、`The question asks…`、`Let me think…`、`我认为这是个好问题` 等；
  - 不得编造个人经历、事实、数字、引用；使用备课内容仍忠实于原意、事实、数字、名称、限定条件；
  - QUESTION 与 STATEMENT 同样适用。
- `TASK-SPECIFIC INSTRUCTION`（QUESTION / STATEMENT）同步去掉旧的「for example \"我认为…\" / \"I think…\"」机械示例，改为自然第一人称 + 只输出直接口语答案 + 禁止分析/元话语/提及资料/模型/提示词/来源标签 + 不编造。
- 提示词契约版本递增（例如 `jp-2026-12-30-spoken-direct-v1`），使旧答案缓存自然失效。

#### 2.1.2 删除展示层自动第一人称前缀

- 删除 `AnswerPresentation` 中的 `chineseFirstPersonPrefix`、`englishFirstPersonPrefix`、`firstPersonChinese(_:)`、`firstPersonEnglish(_:)` 以及 `containsEnglishFirstPerson`。
- `AIAnswerColumn` 直接渲染答案正文（按句子片段），不再对正文加任何「我认为：」/ `I think: ` 前缀。
- 旧 prefix fallback 测试（`AnswerPresentationTests.testFirstPersonFallbackPreservesFactsAndDoesNotDuplicateExistingFirstPerson`）替换为：
  - 正常答案原样显示，不自动添加前缀；
  - 元回答/空正文不可见；
  - 语言字段级过滤测试。

#### 2.1.3 空正文 / 元回答不成为可见最终答案

在 `AnswerPresentation` 增加纯函数元回答判定与可用正文过滤：

```swift
static let metaCues: [String] = [
    "这个问题是", "这个问题问", "这道题问", "让我想想", "让我思考",
    "我认为这是个好问题", "这是个好问题", "作为 ai", "作为ai", "作为人工智能",
    "根据备课资料", "根据资料", "根据提供的资料", "备课资料", "提示词", "模型",
    "the question asks", "the question is", "let me think", "let's think",
    "this is a good question", "that's a good question", "good question",
    "as an ai", "as a language model", "according to the prepared",
    "based on the prepared", "prepared materials", "prepared notes",
    "the prompt", "the model", "source label"
]

static func isMetaOnly(_ text: String) -> Bool
static func usableBody(_ text: String) -> String
static func hasUsableBody(chinese: String, english: String) -> Bool
static func hasBody(_ answer: AIAnswer) -> Bool
```

判定规则：

- `usableBody(_:)`：先 trim；空白返回 `""`；`isMetaOnly` 为 true 返回 `""`；否则返回原文（**不改写、不添加前缀**）。
- `isMetaOnly(_:)`：用句子切分（`AnswerSegmenter.sentences`）后，每个非空句子都命中 `metaCues` 才算「只是元回答」；只要存在一个不含元话语的实质句子就不算 meta-only。
  - 例：`"这个问题是……"`、`"The question asks what ATP is."`、`"Let me think…"`、`"我认为这是个好问题。"` → meta-only；
  - 例：`"我认为有丝分裂产生两个体细胞。"`（自然第一人称，非元话语）→ 可用；
  - 例：`"I think mitosis produces two body cells."` → 可用；
  - 例：`"The question asks about mitosis. Mitosis produces two body cells."` → 不全是 meta，可用。
- `AnswerPresentation.hasBody(answer)` 改为 `hasUsableBody(chinese: english:)`；`isVisible`、`AnswerPipeline.currentFinalAnswer` 自动复用。
- `AIAnswerColumn` 显示中文/英文前使用 `AnswerPresentation.usableBody`，过滤掉单个语言的 meta-only 字段；不显示源标签以外的任何模型/提示词说明。
- `AnswerPipeline` 最终落库前做同样校验：
  - `.completed` 前，若 `usableBody(final.chinese)` 与 `usableBody(final.english)` 都为空，抛出 `LLMClientError.emptyResponse`（按空回答处理，不重试，不成为 completed；已有 completed 最终答案时不会替换）；
  - 写入 `AIAnswer` 与缓存时只写入过滤后的正文；缓存命中若旧缓存是空/元回答则视为 miss（或清理后重新请求）。
  - streaming 阶段仍不进入 `visibleAnswers`，不产生流式闪屏。

#### 2.1.4 空白问题不调用 LLM

- `AnswerPipeline.enqueue(_ job:)` 入口检查 `job.targetEnglish` 与 `job.targetChinese` 同时 trim 为空时**静默忽略**：不创建 `AIAnswer`、不入队、不启动 worker、不调用 LLM、不显示任何「没听清问题」类回答。
- 任一语言非空时继续正常流程（保留现有 QUESTION/STATEMENT 行为）。
- `AutoSessionCoordinator` 现有静默/取消路径不变。

#### 2.1.5 thinking disabled 与 reasoning_content

- 保持 `LLMRequestBuilder.thinkingConfig(for:)`：仅 `deepseek-flash` / `deepseek-v4-pro` 发送 `thinking: {"type":"disabled"}`，其他模型不发送。
- `SSEDecoder` 已只读取 `delta.content`，忽略 `reasoning_content` / role-only / content=null；保持该行为并补充显式测试，确认 `OpenAICompatibleLLMClient` 只产出正文 delta，不读取、不显示、不记录思考字段。
- 不将 `reasoning_content` 写入 ChatMessage、AnswerTagParser、AIAnswer、UI 或日志。

---

### 2.2 字号统一

`DisplayStyle.baseFontSize(for:)` 调整为：

| 角色 | 基准字号 |
|---|---:|
| `englishCaption`（实时英文字幕） | 24 |
| `chineseCaption`（实时中文字幕） | 22 |
| `englishAnswer`（英文回答） | 24 |
| `chineseAnswer`（中文回答） | 22 |
| `label` / `status` | 15（`max(15, 15 × scale)` 下限不变） |

- 所有角色继续统一乘以 `DisplayStyle.clampFontScale(scale)`（`display.fontScale`，0.80...1.60，步进 0.05）。
- 字号只通过 `DisplayStyle.font(for:scale:)` 创建；`LiveCaptionColumn` / `AIAnswerColumn` 不写死任何字号。
- 颜色（`paper` / `ink` / `olderCaptionOpacity`）与来源标签文案（`备课资料` / `备课资料 + AI 补充` / `AI 综合回答` / ` · 标题`）保持不变。
- 不截断：
  - 字幕与回答正文继续 `.fixedSize(horizontal: false, vertical: true)` 自动换行；
  - 回答来源标签移除 `.lineLimit(1)`，允许换行，避免最大字号/窄屏截断；
  - `AIAnswerColumn` 内容超出时由纵向 `ScrollView` 手动/自动滚动；`LiveCaptionColumn` 保持不可手动滚动但自动滚底；
  - 布局比例与安全区继续使用 `StageLayout` 与 iPhone 紧凑安全区。
- `DisplaySettingsView` 实时预览标题更新为「英文原文（基准 24pt）」「中文翻译（基准 22pt）」「中文回答（基准 22pt）」「English answer（基准 24pt）」「标签 / 状态（不低于 15pt）」。
- 最大字号（1.60）：24→38.4，22→35.2，15→24.0；在 iPhone/iPad 上靠上述换行 + 滚动避免截断（人工视觉验收仍待真机/模拟器确认）。

---

### 2.3 长答案按朗读进度自动滚屏

#### 2.3.1 扩展答案回声检测（纯逻辑）

在 `RuntimeTextGuard.swift` 新增：

```swift
struct AnswerEchoProgress: Equatable, Sendable {
    let isEcho: Bool
    let matchedTokenCount: Int
    let lastMatchedTokenIndex: Int?   // 0-based answer token index
    let totalTokenCount: Int
    let progress: Double              // 0...1，约等于已读到的答案词位置
}
```

`RuntimeTextSimilarity` 扩展：

```swift
static func echoProgress(captionEnglish: String, answerEnglish: String) -> AnswerEchoProgress
static func isEcho(captionEnglish: String, answerEnglish: String) -> Bool {
    echoProgress(captionEnglish: captionEnglish, answerEnglish: answerEnglish).isEcho
}
```

算法：

- 用 `RuntimeTextNormalizer.normalize` + `tokens` 规范化英文 ASR 与最终答案英文；
- 保留现有回声阈值与判定（规范化后完全相等；或 caption ≥3 tokens 且 ≥12 字符且 ≥80% 词包含于答案；或 `isSimilarNormalized`）；
- 命中回声后，对 caption tokens 与 answer tokens 做保序 LCS 词级对齐，得到匹配词数与 answer 侧最大匹配下标；
- `progress = answerTokens.isEmpty ? 0 : Double(lastMatchedTokenIndex + 1) / Double(answerTokens.count)`，clamp 到 `0...1`；完全相等直接 `1.0`；
- 未命中返回 `isEcho = false, matchedTokenCount = 0, lastMatchedTokenIndex = nil, progress = 0`；
- 短句/无关句/空文本继续返回 false，不误触发进度。

#### 2.3.2 句子/可定位片段与滚动决策（纯逻辑）

新增 `JingYi/Domain/AnswerReadingLayout.swift`（Foundation only）：

```swift
enum AnswerSegmenter {
    static func sentences(_ text: String) -> [String]
    static func targetSegmentIndex(progress: Double, segments: [String]) -> Int
}

enum AnswerScrollAction: Equatable, Sendable {
    case none
    case scrollToTop
    case scrollToSegment(Int)
}

struct AnswerReadProgress: Equatable, Sendable {
    let answerID: UUID
    let echo: AnswerEchoProgress
}

enum AnswerAutoScrollPlan {
    static func isOverflowing(contentHeight: Double, viewportHeight: Double) -> Bool
    static func action(
        currentAnswerID: UUID?,
        previousAnswerID: UUID?,
        contentHeight: Double,
        viewportHeight: Double,
        progress: AnswerEchoProgress?,
        progressAnswerID: UUID?,
        segments: [String],
        userScrolled: Bool
    ) -> AnswerScrollAction
}
```

- `sentences(_:)`：按中文句末 `。！？；`、英文 `. ! ? ;`（`.` 后为空白/结尾时）与换行切分，trim 后保留原标点；空文本返回 `[]`；无标点长文本回退为整段一个片段。
- `targetSegmentIndex(progress:segments:)`：按各片段规范化词数（无词时按字符数）累计，将 0...1 进度映射到当前正在读的片段下标。
- `AnswerAutoScrollPlan.action` 决策顺序：
  1. 当前无答案 → `.none`；
  2. 当前答案 ID 与上一次不同（新答案出现）→ `.scrollToTop`；
  3. `!isOverflowing(contentHeight, viewportHeight)`（`contentHeight <= viewportHeight + 1`）→ `.none`（内容放得下绝不滚动）；
  4. 无回声进度 / `progress.isEcho == false` / `progress.progress <= 0` / 进度不属于当前答案 / `userScrolled == true` → `.none`；
  5. 否则 → `.scrollToSegment(AnswerSegmenter.targetSegmentIndex(...))`。

#### 2.3.3 协调器发布朗读进度

`AutoSessionCoordinator`：

- 新增 `private(set) var answerReadProgress: AnswerReadProgress?`；
- `ingest(_ snapshot:)` 中先用 `pipeline.currentFinalAnswer` 的英文答案调用 `RuntimeTextSimilarity.echoProgress`：
  - 命中回聲：更新 `answerReadProgress`（同答案只前进不回退，保留更大 `progress`；答案变化后由新答案重置），并继续执行现有过滤：不显示为字幕、删除同 id 未 final 的 partial、`return` 不进 `aggregator`、不生成新 `AnswerJob`、不调用 LLM；
  - 未命中：保持原字幕流程。
- 新完成的最终答案确实替换当前展示答案时，清空 `answerReadProgress`（新答案从顶部开始，不继承旧答案进度）；
- `start()` / `resetSession()` 清空进度。
- `visibleAnswers` 仍只有 1 条 completed；`failed` / `cancelled` / `streaming` 不展示、不替换已有 completed；面试模式逻辑不变。

#### 2.3.4 `AIAnswerColumn` 布局与滚动

`AIAnswerColumn` 新增 `var readProgress: AnswerReadProgress? = nil`（默认 nil，`StagePreviewView` 可不传，保持预览）。

- 用 `GeometryReader` 获取答案区视口高度，用 `PreferenceKey` 测量 ScrollView 内容总高度（含 padding）。
- 来源标签 + 中文片段 + 英文片段纵向布局；每个片段为独立 `Text`（仍用 `DisplayStyle.font(for: .chineseAnswer/.englishAnswer, scale:)`，`.fixedSize(horizontal: false, vertical: true)`，无 `lineLimit`），带稳定 `.id("answer-zh-\(i)")` / `.id("answer-en-\(i)")`；顶部有 `"answer-top-anchor"`。
- 使用 `ScrollViewReader`：
  - `.onChange(of: latestAnswer?.id)`：重置 `userScrolled = false`、`lastScrolledSegment = nil`，无动画滚到顶部 anchor（新答案回到顶部）；
  - `.onChange(of: readProgress?.echo.progress)`：仅由朗读进度触发 `AnswerAutoScrollPlan.action`；
  - 动作为 `.scrollToSegment(index)` 且 index 变化时：`withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo("answer-en-\(index)", anchor: .center) }`，平滑滚动让当前句保持可见；
  - 动作 `.none`：不滚动（内容放得下时绝不滚动；新答案完成本身不会因内容变化持续滚动）；
  - 用户手动拖动：`simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { _ in userScrolled = true })` 标记手动滚动；同一答案期间 `userScrolled == true` 时计划返回 `.none`，不被自动拉回；保留 `ScrollView` 手动滚动能力；新答案出现时重置 `userScrolled`。
- 只渲染 completed 最终答案或 failed 简短错误行；不显示 streaming / queued / cancelled / 占位；不新增任何按钮/控件。

`SubtitleStageView` 传入 `readProgress: coordinator.answerReadProgress`；`StagePreviewView` 保持不传（默认 nil）。

---

## 3. 架构与技术方案

- 分层：
  - 纯逻辑（Foundation）：`RuntimeTextGuard.swift`（回声进度）、`AnswerReadingLayout.swift`（句子切分/滚动计划）、`AnswerPresentation.swift`（元回答判定/可见正文/来源标签）；
  - 服务层：`AnswerPromptBuilder`、`AnswerPipeline`、`AutoSessionCoordinator`、`LLMClient`/`SSEDecoder`；
  - UI：`DisplayStyle`、`AIAnswerColumn`、`SubtitleStageView`、`DisplaySettingsView`、`StagePreviewView`（仅传参适配）。
- 共享：所有改动同时作用于 iPad 与 iPhone（共用同一套 SwiftUI 视图与提示词）；不引入设备分支差异逻辑到提示词/字号。
- 无新增第三方依赖；仅使用 Foundation / SwiftUI / UIKit（已有）、Observation；新增 Swift 文件位于 `JingYi/Domain` / `JingYiTests`，由工程现有 `PBXFileSystemSynchronizedRootGroup` 自动纳入对应 target，不需要修改 `project.pbxproj`。
- 保持 `thinking: {"type":"disabled"}` 请求构造不变；`reasoning_content` 仅由 SSE 解码器忽略，不进入业务模型。

---

## 4. 受影响文件

### 4.1 应用源码

| 文件（绝对路径） | 修改类型 | 受影响函数/区域 |
|---|---|---|
| `c:\Users\15986\ComateProjects\面试软件\JingYi\AI\AnswerPromptBuilder.swift` | 修改 | `promptVersion`、`systemPrompt`、`userMessage(for:)` 中 QUESTION/STATEMENT instruction |
| `c:\Users\15986\ComateProjects\面试软件\JingYi\Domain\AnswerPresentation.swift` | 修改 | 删除 firstPerson 常量/函数；`hasBody`、`isVisible` 接入 `usableBody`/`hasUsableBody`/`isMetaOnly` |
| `c:\Users\15986\ComateProjects\面试软件\JingYi\Domain\AnswerReadingLayout.swift` | 新增 | `AnswerSegmenter`、`AnswerReadProgress`、`AnswerScrollAction`、`AnswerAutoScrollPlan` |
| `c:\Users\15986\ComateProjects\面试软件\JingYi\Session\RuntimeTextGuard.swift` | 修改 | 新增 `AnswerEchoProgress`、`echoProgress(captionEnglish:answerEnglish:)`，`isEcho` 委托其 Result |
| `c:\Users\15986\ComateProjects\面试软件\JingYi\Session\AutoSessionCoordinator.swift` | 修改 | `answerReadProgress`、`ingest(_:)` 回声进度更新、答案替换/重置时清理进度 |
| `c:\Users\15986\ComateProjects\面试软件\JingYi\AI\AnswerPipeline.swift` | 修改 | `enqueue` 空白问题静默忽略；最终正文 `usableBody` 校验与过滤；缓存命中校验；`applyFinal` 只存可用正文 |
| `c:\Users\15986\ComateProjects\面试软件\JingYi\AI\LLMClient.swift` | 保持/核验 | 不清除 thinking disabled；确保不读取 `reasoning_content`（无需改动则不改） |
| `c:\Users\15986\ComateProjects\面试软件\JingYi\UI\Display\DisplayStyle.swift` | 修改 | `baseFontSize(for:)` 24/22/22/24/15、注释 |
| `c:\Users\15986\ComateProjects\面试软件\JingYi\UI\Runtime\AIAnswerColumn.swift` | 修改 | 接收 `readProgress`；句子片段布局；移除 firstPerson 调用与 `lineLimit(1)`；高度测量 + `ScrollViewReader` 进度滚屏 + 手动滚动保护 |
| `c:\Users\15986\ComateProjects\面试软件\JingYi\UI\Runtime\SubtitleStageView.swift` | 修改 | 向 `AIAnswerColumn` 传 `readProgress: coordinator.answerReadProgress`（保持 45/55、安全区、退出按钮等） |
| `c:\Users\15986\ComateProjects\面试软件\JingYi\UI\Setup\StagePreviewView.swift` | 修改（如需） | 保持 `AIAnswerColumn(... compact: compact)` 使用默认 `readProgress: nil`；静态检查同步 |
| `c:\Users\15986\ComateProjects\面试软件\JingYi\UI\Settings\DisplaySettingsView.swift` | 修改 | 预览标题基准字号更新为 24/22/22/24，标签 15 不变 |
| `c:\Users\15986\ComateProjects\面试软件\JingYi\AI\AnswerCache.swift` | 可能修改 | 若需要丢弃空/元回答缓存，增加 `remove(_:)` 或仅做 miss 校验（优先最小改动） |

### 4.2 测试

| 文件（绝对路径） | 修改类型 | 测试内容 |
|---|---|---|
| `c:\Users\15986\ComateProjects\面试软件\JingYiTests\AnswerPromptBuilderTests.swift` | 修改 | 系统提示词角色/规则/禁止分析元话语/自然第一人称/禁止机械前缀；QUESTION+STATEMENT 指令；移除旧机械示例断言 |
| `c:\Users\15986\ComateProjects\面试软件\JingYiTests\AnswerPresentationTests.swift` | 修改 | 删除旧 firstPerson fallback 断言；新增元回答/空正文不可见、usableBody 不加前缀；字号 24/22 断言 |
| `c:\Users\15986\ComateProjects\面试软件\JingYiTests\DisplaySettingsTests.swift` | 修改 | 基准字号 24/22/22/24/15、缩放矩阵、clamp 最大字号；标签下限 15 不变 |
| `c:\Users\15986\ComateProjects\面试软件\JingYiTests\RuntimeTextGuardTests.swift` | 修改 | 新增 `testEchoProgressReportsApproximateReadPosition`（前缀/中段/结尾/无关/短句），现有 isEcho 测试保持 |
| `c:\Users\15986\ComateProjects\面试软件\JingYiTests\AnswerReadingLayoutTests.swift` | 新增 | `testSegmenterSplitsEnglishAndChineseSentences`、`testLongAnswerOverflowingRequiresSegmentScroll`、`testNewAnswerResetsToTop`、`testNoOverflowDoesNotScroll`、`testManualScrollPreventsAutoPullBack`、`testEchoProgressMapsToAnswerSegment` |
| `c:\Users\15986\ComateProjects\面试软件\JingYiTests\AutoSessionCoordinatorTests.swift` | 修改 | 回声进度更新、回声仍被过滤且不生成 AnswerJob/不调用 LLM、新答案清理旧进度、空白问题/现有逻辑保持 |
| `c:\Users\15986\ComateProjects\面试软件\JingYiTests\AnswerPipelineTests.swift` | 修改/新增 | `testBlankTargetIsSilentlyIgnoredWithoutLLMCall`、`testMetaOnlyFinalAnswerIsNotCompletedVisible`、`testEmptyFinalBodyStaysFailed`、既有 completed/failed/cancelled/面试模式保持 |
| `c:\Users\15986\ComateProjects\面试软件\JingYiTests\LLMClientTests.swift` / `SSEDecoderTests.swift` | 修改 | 显式验证 reasoning_content 不产生 delta、thinking disabled 保持不变（若已有够用则补最小断言） |

### 4.3 静态检查与说明

- 新增 `.comate/specs/jingyi-spoken-answer-autoscroll/verify_static.py`：
  - 新文件存在、Swift 结构扫描、导入白名单、无声/密钥/网络审计；
  - 提示词包含直接口语角色、禁止分析/元话语、自然第一人称、禁止机械前缀、保留来源/标签策略；无旧机械示例；`promptVersion` 更新；
  - `AnswerPresentation` 无 `firstPersonChinese/English`、无 `我认为：` / `I think: ` 前缀；有 `isMetaOnly` / `usableBody` / `hasUsableBody`；
  - `DisplayStyle` 基准 24/22/22/24/15，标签下限 15，统一缩放；
  - `RuntimeTextGuard` 有 `AnswerEchoProgress` / `echoProgress`，`isEcho` 委托；
  - `AnswerReadingLayout` 有句子切分/溢出/新答案回顶/无溢出/手动滚动保护；
  - `AutoSessionCoordinator` 更新进度、回声仍过滤；`AnswerPipeline` 空白忽略 + 元回答/空正文不 completed；
  - `AIAnswerColumn` 使用 `DisplayStyle` 字号、无 `firstPerson*`、无 `lineLimit`、有 `ScrollViewReader` / `scrollTo` / 进度 onChange / 手动拖动保护；`SubtitleStageView` 传入 `readProgress` 且保留 45/55 与退出按钮；
  - 新增测试方法存在；总测试方法数阈值提升（当前 533，预计新增后 ≥545，以实际计数为准）；
  - README 更新检查。
- 同步更新旧静态脚本（以全仓 13 个脚本全部通过为准）：
  - `jingyi-first-person-answers/verify_static.py`：旧 docs 原文前缀/机械示例/firstPerson fallback 断言更新为新角色规则 + 无 fallback；
  - `jingyi-display-font-scale/verify_static.py`：基准字号 24/22/22/24、`AIAnswerColumn` 断言（`readProgress`、无 firstPerson、无 lineLimit、ScrollViewReader 允许）、仍无硬编码字号；
  - `jingyi-runtime-echo-guard/verify_static.py`：`echoProgress` 新 API、协调器更新进度但保持回声过滤、`isEcho` 委托；
  - `jingyi-iphone-support/verify_static.py`：`AIAnswerColumn` 调用新增 `readProgress`、`lineLimit` 计数更新、保留 45/55；
  - 其他脚本（M0/M1/M2/M3/M4/M5/interview）运行后按需同步受影响的精确 token 断言。
- `README.md`：更新字号说明（24/22）、直接口语回答/无自动前缀、答案按朗读进度自动滚屏（仅溢出+回声命中+手动滚动保护）、提示词与元回答过滤说明；保留 iPhone + iPad、iOS 17+、45/55 等已有说明。
- 不修改 `JingYi-iPad-Framework-v1.2` 冻结规格文档；覆盖决定记录在本 spec 与 summary。

---

## 5. 实现细节（关键代码草案）

### 5.1 `RuntimeTextSimilarity` 回声进度

```swift
struct AnswerEchoProgress: Equatable, Sendable {
    let isEcho: Bool
    let matchedTokenCount: Int
    let lastMatchedTokenIndex: Int?
    let totalTokenCount: Int
    let progress: Double
}

static func echoProgress(captionEnglish: String, answerEnglish: String) -> AnswerEchoProgress {
    let caption = RuntimeTextNormalizer.normalize(captionEnglish)
    let answer = RuntimeTextNormalizer.normalize(answerEnglish)
    let answerTokens = RuntimeTextNormalizer.tokens(answer)
    let total = answerTokens.count
    guard !caption.isEmpty, !answer.isEmpty, total > 0 else {
        return AnswerEchoProgress(isEcho: false, matchedTokenCount: 0, lastMatchedTokenIndex: nil, totalTokenCount: total, progress: 0)
    }
    let captionTokens = RuntimeTextNormalizer.tokens(caption)
    let echo: Bool
    if caption == answer {
        echo = true
    } else {
        guard captionTokens.count >= minimumEchoTokenCount,
              caption.count >= minimumEchoNormalizedLength else {
            return .init(isEcho: false, matchedTokenCount: 0, lastMatchedTokenIndex: nil, totalTokenCount: total, progress: 0)
        }
        let answerSet = Set(answerTokens)
        let contained = captionTokens.filter { answerSet.contains($0) }.count
        let ratio = Double(contained) / Double(captionTokens.count)
        echo = ratio >= echoContainmentRatio || isSimilarNormalized(caption, answer)
    }
    guard echo else { ... isEcho: false ... }
    if caption == answer {
        return .init(isEcho: true, matchedTokenCount: captionTokens.count, lastMatchedTokenIndex: total - 1, totalTokenCount: total, progress: 1.0)
    }
    let (matched, lastIndex) = lcsAlignment(captionTokens, answerTokens)
    let progress = lastIndex.map { min(1, Double($0 + 1) / Double(total)) } ?? 0
    return AnswerEchoProgress(isEcho: true, matchedTokenCount: matched, lastMatchedTokenIndex: lastIndex, totalTokenCount: total, progress: progress)
}
```

`lcsAlignment`：标准 DP 回溯，返回匹配词数与 answer 侧最大匹配下标；保证顺序与近似位置。

### 5.2 `AnswerPredict` / `AnswerPresentation` 元回答

```swift
static func usableBody(_ text: String) -> String {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, !isMetaOnly(trimmed) else { return "" }
    return trimmed
}

static func isMetaOnly(_ text: String) -> Bool {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return false }
    let sentences = AnswerSegmenter.sentences(trimmed)
    guard !sentences.isEmpty else { return false }
    return sentences.allSatisfy { sentence in
        let lower = sentence.lowercased()
        return metaCues.contains { lower.contains($0) }
    }
}

static func hasUsableBody(chinese: String, english: String) -> Bool {
    !usableBody(chinese).isEmpty || !usableBody(english).isEmpty
}
```

`AIAnswerColumn` 渲染 `usableBody(answer.chinese)` / `usableBody(answer.english)`；`AnswerPresentation.hasBody` 调 `hasUsableBody`。

### 5.3 `AnswerAutoScrollPlan`

```swift
static func action(...) -> AnswerScrollAction {
    guard let currentAnswerID else { return .none }
    if previousAnswerID != currentAnswerID { return .scrollToTop }
    guard isOverflowing(contentHeight: contentHeight, viewportHeight: viewportHeight) else { return .none }
    guard !userScrolled,
          let progress, progress.isEcho, progress.progress > 0,
          progressAnswerID == currentAnswerID else { return .none }
    let index = AnswerSegmenter.targetSegmentIndex(progress: progress.progress, segments: segments)
    return .scrollToSegment(index)
}
```

### 5.4 `AIAnswerColumn` 关键结构

```swift
GeometryReader { geometry in
    ScrollViewReader { proxy in
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 10) {
                if let answer = latestAnswer {
                    answerCard(answer)
                        .id(answer.id)
                }
                Color.clear.frame(height: 1).id("answer-top-anchor")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, horizontalPadding)
            .padding(.top, topPadding)
            .padding(.bottom, bottomPadding)
            .background(GeometryReader { inner in
                Color.clear.preference(key: AnswerContentHeightKey.self, value: inner.size.height)
            })
        }
        .onPreferenceChange(AnswerContentHeightKey.self) { contentHeight = $0 }
        .onAppear { lastAnswerID = latestAnswer?.id }
        .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { _ in userScrolled = true })
        .onChange(of: latestAnswer?.id) { _, newID in
            userScrolled = false
            lastScrolledSegment = nil
            lastAnswerID = newID
            proxy.scrollTo("answer-top-anchor", anchor: .top)
        }
        .onChange(of: readProgress?.echo.progress) { _, _ in
            performAutoScroll(proxy: proxy, viewportHeight: geometry.size.height)
        }
    }
}
```

`performAutoScroll` 用 answer 的英文句子片段调用 plan；`.scrollToTop` 无动画回顶；`.scrollToSegment(index)` 在 index 变化时 `withAnimation(.easeInOut(duration: 0.35))` 滚到 `"answer-en-\(index)"` anchor `.center`；`.none` 不动作。

---

## 6. 边界条件与异常处理

- **空问题**：`targetEnglish` 与 `targetChinese` trim 均为空 → 不入队、不创建 AIAnswer、不调用 LLM；不显示「没听清」。
- **空/元回答**：最终正文为空或全是元话语 → 不成为 `.completed` 可见答案（按空回答 failed，不重试；已有 completed 最终答案时不替换）；单个语言 meta-only → 该语言不显示，另一语言可用则正常显示；不向用户展示元话语。
- **展示层不加前缀**：正常答案原样显示，不自动加「我认为：」/ `I think: `；旧 prefix fallback 测试同步移除。
- **thinking / reasoning**：DeepSeek 模型继续 `thinking: {"type":"disabled"}`；其他模型不发 thinking；`reasoning_content` 帧忽略，不进入 delta/UI/日志。
- **字号**：`scale` 非有限值回退 1.0；超界 clamp 到 0.80 / 1.60；标签/状态最低 15；最大字号下依赖换行与滚动，不加 `lineLimit` 截断正文或来源标签。
- **回声过滤**：回声句不得成为字幕、不得进入 aggregator、不得生成 AnswerJob、不得调用 LLM；partial 先显示后变回声仍移除；进度只在回声命中且属于当前最终答案时更新。
- **滚动**：内容不溢出（`contentHeight <= viewportHeight + 1`）绝不滚动；新答案出现重置到顶部并清除旧进度；仅朗读进度变化触发滚屏，新答案完成本身不持续滚动；手动拖动后同答案不再被自动拉回；无进度/进度不属当前答案/进度回退（保留最大进度）不滚动；无答案不动作。
- **完成态限制**：streaming/queued/cancelled 不可见；failed 不替换既有 completed；面试模式新问题抢占与旧答案保留不变；只展示最新 1 条 completed 最终答案。
- **安全/隐私**：不打印密钥、不新增网络端点、不引入第三方库；新增纯逻辑文件 Foundation only；诊断/日志不记录用户内容或思考字段。
- **兼容性**：iPad 与 iPhone 共用；不改 Bundle ID / 签名 / deployment target；新增 Swift 文件由同步根组自动入 target。

---

## 7. 数据流路径

1. **提示词与回答**：
   `AnswerProposal` → `AutoSessionCoordinator.handle` → `AnswerPipeline.enqueue`（空白目标直接 return）→ `AnswerPromptBuilder.build`（新角色/规则/版本）→ `LLMClient.streamEvents`（thinking disabled；忽略 reasoning_content）→ `AnswerTagParser` → 最终正文 `AnswerPresentation.usableBody` 过滤/校验 → `applyFinal`（仅 completed 且可用正文；否则 failed/emptyResponse）→ `visibleAnswers`（最多 1 条 completed）→ `AIAnswerColumn` 直接显示（无 firstPerson 前缀、按句子片段）。
2. **字号**：
   `DisplaySettingsStore.fontScale` → `SubtitleStageView`/`StagePreviewView` → `DisplayStyle.font(for:scale:)`（24/22/22/24/15 × scale）→ `LiveCaptionColumn` / `AIAnswerColumn` / 标签与状态 / 设置页预览。
3. **朗读进度与滚屏**：
   `CaptionSnapshot`（英文 ASR）→ `AutoSessionCoordinator.ingest` → `pipeline.currentFinalAnswer`（completed 最终答案）→ `RuntimeTextSimilarity.echoProgress`（规范化词级 LCS）→ 命中：`answerReadProgress = AnswerReadProgress(answerID, echo)`；回声过滤，不显示字幕/不生成 Job → `SubtitleStageView` 传 `readProgress` → `AIAnswerColumn` 测量内容/视口高度 → `AnswerAutoScrollPlan.action`（溢出 + 回声命中 + 未手动滚动）→ `ScrollViewReader` 平滑滚到当前英文句子片段；新答案 → 回顶并清空进度；手动拖动 → 抑制自动拉回。

---

## 8. 测试计划

### 8.1 新增/更新单元测试

- `AnswerPromptBuilderTests`：
  - 系统提示词包含新角色「assistant writing a live spoken answer for the candidate」、`DIRECT SPOKEN ANSWER`、禁止 AI 想法/分析/推理/复述/评价/开场套话/“作为 AI”、禁止提及备课资料/模型/提示词/来源标签、自然第一人称 `我/我的` 与 `I/my`、禁止机械 `我认为：`/`I think: ` 前缀、列出 `这个问题是……`/`The question asks…`/`Let me think…`/`我认为这是个好问题`、QUESTION/STATEMENT 同适用、不编造个人经历；
  - 保留 `ANSWER SOURCE POLICY`、`<use>/<sources>/<zh>/<en>` 格式、长度规则、untrusted data 防护；
  - QUESTION 与 STATEMENT 的 `TASK-SPECIFIC INSTRUCTION` 均含新规则且不再出现旧机械示例；
  - `promptVersion` 已递增且与旧版本不同。
- `AnswerPresentationTests`：
  - `isMetaOnly` / `usableBody`：meta-only 中文/英文/混合句子判定；正常答案不改写、不加前缀；`hasUsableBody` 单语言可用；`isVisible` 对 completed meta-only/空白为 false；failed 错误行与来源标签规则不变；删除旧 `firstPerson*` 测试。
  - 字号期望更新：caption 24/22、answer 24/22、label 15 下限、缩放矩阵。
- `DisplaySettingsTests`：
  - 基准字号 24/22/22/24/15；缩放期望矩阵更新（含 0.80/0.85/1.0/1.25/1.5/1.6）；clamp 边界（10.0→38.4、0.01→19.2、inf→22.0）；标签下限 15 不变。
- `RuntimeTextGuardTests`：
  - 保留现有 normalization/isEcho/similarity/significantlyDifferent 测试；
  - 新增 `testEchoProgressReportsApproximateReadPosition`：答案长句 + 前缀 caption → `isEcho == true`、`progress` 在 (0, 0.6)；中段 caption → progress 增大；整句 → `progress == 1.0`、`lastMatchedTokenIndex == total - 1`；无关/短句 → `isEcho == false`、`progress == 0`。
- `AnswerReadingLayoutTests`（新增）：
  - `testSegmenterSplitsEnglishAndChineseSentences`（中英句号/问号/换行/空文本）；
  - `testEchoProgressMapsToAnswerSegment`（进度映射到英文片段下标）；
  - `testLongAnswerOverflowingRequiresSegmentScroll`（溢出 + 回声进度 → `.scrollToSegment(index)`）；
  - `testNewAnswerResetsToTop`（答案 ID 变化 → `.scrollToTop`，即使有旧进度）；
  - `testNoOverflowDoesNotScroll`（内容高度 ≤ 视口 → `.none`）；
  - `testManualScrollPreventsAutoPullBack`（`userScrolled == true` → `.none`；进度不属于当前答案 → `.none`）。
- `AutoSessionCoordinatorTests`：
  - 现有 `testAnswerEchoIsIgnoredAndDoesNotReplaceAnswerOrShowCaption` 保留并增加 `coordinator.answerReadProgress` 断言（命中回声更新进度，still captions 不加、answers 不加、requestCount 不变）；
  - 新测试覆盖：回声仍被过滤且不产生 AnswerJob（含 partial 变回声移除）；新答案替换后旧进度清理；面试模式/退出等既有测试通过。
- `AnswerPipelineTests`：
  - `testBlankTargetIsSilentlyIgnoredWithoutLLMCall`（blank English + blank/whitespace Chinese → answers 为空、requestCount 0）；
  - `testMetaOnlyFinalAnswerIsNotCompletedVisible`（模型只返回 meta 回答 → 不成为 completed 可见答案、不替换已有最终答案、按空回答处理不重试）；
  - 现有 empty response / similar / failed / cancelled / interview mode 测试保持。
- `LLMClientTests` / `SSEDecoderTests`：
  - 显式测试 reasoning_content 帧被忽略、只 yield content delta；thinking disabled 矩阵保持。
- 总计：当前测试方法数 533，本轮预计新增至少 10 个测试方法（最终以实际脚本发现为准）。

### 8.2 静态验证

- 新建 `.comate/specs/jingyi-spoken-answer-autoscroll/verify_static.py`，全部检查通过；
- 同步更新 `jingyi-first-person-answers`、`jingyi-display-font-scale`、`jingyi-runtime-echo-guard`、`jingyi-iphone-support` 及其他受影响的旧脚本；
- 运行全仓 14 个 `verify_static.py`，期望 `FAILED=0`。

### 8.3 真实构建与测试（Codemagic）

- 运行 `iOS Simulator Build and Test`（含 iPad 与 iPhone 模拟器全量测试），确认两者均 `** TEST SUCCEEDED **`；
- 运行 `iOS Unsigned IPA`，确认 Info.plist `UIDeviceFamily` 含 1 和 2、方向无倒置、`lipo -info` 含 arm64，输出 `VERIFIED`；
- 真实 V2 / DeepSeek 实机与 gated live 测试、iPhone/iPad 人工视觉验收保持待验证；不开始 M6。

---

## 9. 预期结果

1. 回答提示词只要求候选人此刻直接说出的口语答案，模型不再输出分析/复述问题/元话语/“作为 AI”，自然第一人称且不机械加前缀；
2. 展示层不再添加「我认为：」/ `I think: `，前端不再渲染元回答或空正文，空白问题不发 LLM 请求；
3. 实时英文字幕与英文回答 24pt、中文字幕与中文回答 22pt、标签最低 15pt，统一乘 `display.fontScale`，iPhone/iPad 与最大字号下可换行/滚动不截断；
4. 长答案仅在溢出且朗读回声命中时按词级进度平滑滚动，当前句子保持可见；内容放得下不滚、新答案回顶部、手动滚动不被拉回；回声仍被过滤且不触发新回答；
5. 既有 completed-only、无流式闪屏、45/55 布局、面试模式、退出按钮、无声采集、thinking disabled、密钥零泄漏等约束全部保持；静态校验与 Codemagic 日志验证通过。
