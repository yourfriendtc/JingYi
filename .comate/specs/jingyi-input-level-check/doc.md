# 静译 · 设置页输入电平检查（麦克风灵敏度下方）

## 1. 背景与目标

用户在设置页「麦克风灵敏度」下方需要直接判断当前输入增益/麦克风音量是否合适，避免灵敏度过低导致讯飞收不到声音、或过高导致 16k PCM 削波影响识别。要求：

- 设置页新增「开始检测输入电平」按钮；点击后收音约 5 秒自动停止；
- **不连接讯飞、不调用 LLM、不保存音频、不播放音频**，只统计内存中的 PCM 采样；
- 复用已有麦克风权限与 `AudioCaptureService`（使用**当前** `inputGain`，即实际送讯飞的 16 kHz PCM16 增益后数据）；
- 安全启停：不能在运行态（全自动字幕）同时占用麦克风；离开设置/切后台/进运行态/退出程序时停止并释放麦克风，不残留采集；
- 显示音量条、RMS dBFS、峰值、削波比例，以及「太小 / 合适 / 过响（削波）」判定与简短建议；
- 阈值集中为常量，可用合成正弦 / 静音 / 满幅样本做纯逻辑单测；
- 文案提示：正常说话音量条在绿色且不频繁变红即可；线路输入一般 1.0×–1.5×，手机麦克风约 2.0×；
- 增加无障碍标签，处理无权限 / 启动失败 / 未采集到音频；
- 不改翻译方案 / 模型 / 讯飞 V2 / LLM 配置 / 提示词 / 回答与字幕逻辑。

### 按钮放置位置（最终需告知用户）

设置首页（`SettingsHomeView`）从上到下：

1. 状态摘要
2. 面试模式
3. **麦克风**（「麦克风灵敏度」滑块与说明）
4. **输入电平检查**（新增 Section，紧接「麦克风」区块正下方，即「麦克风灵敏度」下方）
5. 开始全自动字幕 / 授权麦克风 / 去系统设置
6. 设置子页入口（讯飞/AI/知识库/规则/显示/统计/隐私/使用说明）
7. 清除全部密钥 / 退出程序

「开始检测输入电平」按钮位于「输入电平检查」Section 第一行；检测中点同一位置变为「停止检测」。

---

## 2. 需求场景与处理逻辑

### 2.1 纯逻辑电平分析（不依赖硬件，可单测）

新增 `JingYi/Audio/InputLevelAnalyzer.swift`（仅 `import Foundation`），包含阈值、指标、分类与累加器。

#### 2.1.1 集中阈值常量 `InputLevelThresholds`

```swift
enum InputLevelThresholds {
    /// 单次检测时长（秒）；到时自动停止并释放麦克风。
    static let checkDuration: TimeInterval = 5.0
    /// 低于该 RMS dBFS 判为「太小」。
    static let quietRmsDBFS: Double = -50.0
    /// 达到/超过该 RMS dBFS 判为「过响（削波）」。
    static let tooLoudRmsDBFS: Double = -3.0
    /// 削波采样比例达到该值判为「过响（削波）」。
    static let clippingRatioThreshold: Double = 0.001
    /// 峰值接近满幅（0.98）时音量条变红/判为削波预警。
    static let clipWarningPeakFraction: Double = 0.98
    /// 音量条映射下限（-60 dBFS → 0%，0 dBFS → 100%）。
    static let meterFloorDBFS: Double = -60.0
    /// RMS/峰值为 0 时的显示下限，避免 -Infinity。
    static let silenceFloorDBFS: Double = -120.0
}
```

阈值集中在此；UI 与 AppModel 不写死任何数字阈值。

#### 2.1.2 分类与建议 `InputLevelClassification`

```swift
enum InputLevelClassification: String, Equatable, Sendable {
    case tooQuiet
    case good
    case tooLoud

    var title: String {
        switch self {
        case .tooQuiet: return "太小"
        case .good: return "合适"
        case .tooLoud: return "过响（削波）"
        }
    }

    var suggestion: String {
        switch self {
        case .tooQuiet:
            return "声音太小：靠近麦克风，或适当调高麦克风灵敏度（线路输入一般 1.0×–1.5×，手机麦克风约 2.0×）。"
        case .good:
            return "音量合适：正常说话时音量条保持绿色、不频繁变红即可。"
        case .tooLoud:
            return "过响（削波）：调低麦克风灵敏度（线路输入一般 1.0×–1.5×，手机麦克风约 2.0×）或远离麦克风。"
        }
    }
}
```

#### 2.1.3 指标 `InputLevelMetrics`

```swift
struct InputLevelMetrics: Equatable, Sendable {
    let sampleCount: Int
    let rmsDBFS: Double        // 静音/无样本时为 -120
    let peakDBFS: Double       // 静音/无样本时为 -120
    let peakFraction: Double   // 0...1（相对 32768 满幅）
    let clippingRatio: Double  // 0...1
    let levelFraction: Double  // 0...1，音量条填充比例
    let isClipping: Bool       // 削波比例超阈值或峰值 >= 0.98
    let classification: InputLevelClassification

    var rmsText: String        // 例："-9.0 dBFS"
    var peakText: String       // 例："-6.0 dBFS"
    var clippingRatioText: String // 例："0.00%"
}
```

计算规则：

- 采样按 Int16（−32768…32767）处理，满幅基准 `32768.0`；
- `rmsLinear = sqrt(sumSquares / sampleCount) / 32768`；`rmsDBFS = rmsLinear > 0 ? max(-120, 20*log10(rmsLinear)) : -120`；
- `peakFraction = peakAbsolute / 32768`（`Int16.min` 的绝对值按 32768 计）；`peakDBFS` 同 `dbfs` 规则；
- 削波采样：`sample == Int16.max || sample == Int16.min`（增益饱和后的满幅点）；`clippingRatio = clippedCount / sampleCount`；
- `isClipping = clippingRatio >= clippingRatioThreshold || peakFraction >= clipWarningPeakFraction`；
- 判定顺序：`isClipping || rmsDBFS >= tooLoudRmsDBFS` → `.tooLoud`；否则 `rmsDBFS < quietRmsDBFS` → `.tooQuiet`；否则 `.good`；
- `levelFraction = clamp((rmsDBFS - meterFloorDBFS) / (0 - meterFloorDBFS), 0, 1)`；
- 无样本（`sampleCount == 0`）时：rms/peak 为 −120 dBFS、削波 0、音量条 0、分类 `.tooQuiet`（UI 在 running 且无样本时显示“正在检测，请正常说话…”，不显示分类）。

#### 2.1.4 累加器 `InputLevelAccumulator`

```swift
struct InputLevelAccumulator: Equatable, Sendable {
    private(set) var sampleCount: Int
    private var sumSquares: Double
    private var peakAbsolute: Int
    private var clippedSampleCount: Int

    mutating func append(_ samples: [Int16])
    mutating func append(pcm16LEData data: Data) // 按小端 Int16 解码；奇数尾字节忽略
    mutating func reset()
    var metrics: InputLevelMetrics { ... }
}
```

- 只保留累计统计量（采样数、平方和、峰值、削波计数），不保留原始音频，不写文件、不播放、不建网络连接；
- `append(pcm16LEData:)` 用于直接消费 `AudioChunk.pcm16kLE`（已过 `inputGain` 的 16 kHz PCM16 数据）。

#### 2.1.5 状态 `InputLevelCheckState`

```swift
enum InputLevelCheckState: Equatable, Sendable {
    case idle
    case running(InputLevelMetrics)
    case finished(InputLevelMetrics)
    case failed(String)

    var isRunning: Bool
    var metrics: InputLevelMetrics?
}
```

### 2.2 AppModel 安全启停与生命周期

在 `AppModel` 增加：

```swift
private(set) var inputLevelCheckState: InputLevelCheckState = .idle
var isInputLevelCheckRunning: Bool { inputLevelCheckState.isRunning }
func startInputLevelCheck()
func stopInputLevelCheck()
```

内部属性（`@ObservationIgnored`）：`inputLevelAccumulator`、`inputLevelChunkTask`、`inputLevelTimeoutTask`、`inputLevelCheckDuration`（默认 `InputLevelThresholds.checkDuration`）、注入的 `inputLevelSleep`（测试可替换，默认 `Task.sleep`）。

`startInputLevelCheck()` 流程：

1. 若已在检测中：直接返回（防重复启动）。
2. 取消上一个超时/读取任务并清空引用。
3. 冲突检查：`guard mode != .runtime, coordinator == nil`，否则 `inputLevelCheckState = .failed("正在运行全自动字幕，请先退出字幕再检测输入电平")` 且不启动麦克风。
4. `refreshMicrophoneStatus()`；若 `microphoneStatus != .granted`：`inputLevelCheckState = .failed("麦克风权限未授权，请先点击下方「授权麦克风」")`，**不弹权限框**（只使用已有权限；设置页已有「授权麦克风」入口）。
5. `audioCapture.stop()` 清理残留采集 → 重置累加器 → 发布 `.running(空指标)`。
6. `do { try audioCapture.start() } catch { audioCapture.stop(); 状态 = .failed(错误本地化文案) }`。
7. 启动 chunk 消费任务：`for await chunk in audioCapture.chunks`（start 后取流，拿到新流）→ 取消检查 → `inputLevelAccumulator.append(pcm16LEData: chunk.pcm16kLE)` → 更新 `.running(accumulator.metrics)`。
8. 启动超时任务：`await inputLevelSleep(duration)` → 若未取消 → `finishInputLevelCheck()`。

`finishInputLevelCheck()`（自动 5 秒结束）：

- 取消防超时任务、取消 chunk 任务、`audioCapture.stop()` 释放麦克风/音频会话；
- 有样本 → `.finished(metrics)`；无样本 → `.failed("未采集到音频，请检查麦克风后重试")`。

`stopInputLevelCheck()`（用户手动点「停止检测」）：

- 仅在 `.running` 时生效；取消两个任务、`audioCapture.stop()`；
- 有样本 → `.finished(metrics)`（显示已采集结果）；无样本 → `.idle`。

`cancelInputLevelCheck(resetState:)` 内部清理：

- 取消任务；若检测中则 `audioCapture.stop()`；`resetState` 时状态回 `.idle`。

生命周期接入：

- `stopRuntimeComponents()` 开头调用 `cancelInputLevelCheck(resetState: true)`：`enterRuntime()` / `showSettingsFromRuntime()` / `clearAllCredentials()` / `exitApplication()` 都先停止检测并释放麦克风，再启停运行态，**杜绝与运行态同时占用**。
- `handleScenePhase(.inactive/.background)` 且不在运行态时：若正在检测，`cancelInputLevelCheck(resetState: true)`（切后台释放麦克风、不残留采集）。
- 检测期间拖动「麦克风灵敏度」仍走 `setAudioInputGain` → 更新持久化配置并 `(audioCapture as? AudioInputGainControlling)?.setInputGain`；`AudioCaptureService` 每次转换读取 `currentInputGain`，因此后续 PCM 立即使用新增益（不重启采集）。

### 2.3 设置页 UI

新增 `JingYi/UI/Settings/InputLevelCheckView.swift`（`import SwiftUI`），由 `SettingsHomeView` 在「麦克风」Section 之后的新 Section 中挂载：

```swift
Section("输入电平检查") {
    InputLevelCheckView(model: model)
}
```

`InputLevelCheckView` 内容：

- 按钮：
  - 非 running：`Button("开始检测输入电平") { model.startInputLevelCheck() }`
  - running：`Button("停止检测") { model.stopInputLevelCheck() }`
  - `.accessibilityLabel` + `.accessibilityHint`（说明只做本地电平统计、不保存/不播放音频、约 5 秒自动停止）。
- running 提示：`ProgressView()` + `Text("正在检测…约 5 秒后自动停止")`，无障碍标签「正在检测输入电平，约 5 秒后自动停止」。
- 电平显示（running 或 finished 且有 `metrics`）：
  - 音量条：`Capsule` 背景 + 按 `levelFraction` 填充的 `Capsule`；正常/安静为绿色，`metrics.isClipping == true` 时红色（不频繁变红即合适）；`.accessibilityElement(children: .ignore)` + `.accessibilityLabel("输入电平音量条")` + `.accessibilityValue("\(classification.title)，\(百分比)%")`。
  - `Text("RMS \(metrics.rmsText)")`、`Text("峰值 \(metrics.peakText)")`、`Text("削波比例 \(metrics.clippingRatioText)")`，各自显式无障碍标签（`RMS 电平 ...`、`峰值 ...`、`削波比例 ...`）。
  - running 且 `sampleCount == 0`：`Text("正在检测，请正常说话…")`；否则显示 `Text("状态：\(metrics.classification.title)")`（无障碍标签「输入电平状态：…」）与 `Text(metrics.classification.suggestion)`（无障碍标签「建议：…」）。
- failed：红色 `Text(message)`，无障碍标签「输入电平检测失败：\(message)」。
- idle：仅按钮 + 下方说明。
- 固定说明文案：
  - 「正常说话时音量条应在绿色且不频繁变红即可。线路输入一般 1.0×–1.5×，手机麦克风约 4.0×」→ 按需求写为 **1.0×–1.5× / 约 2.0×**；
  - 「检测约 5 秒自动停止；只统计电平，不连接讯飞、不调用 AI，也不保存或播放音频。」

不引入 `lineLimit`，文本可换行；不添加任何字号/播放/保存控件。

### 2.4 不改动范围

- 不修改 `XunfeiV2TranslationEngine`、`XunfeiV2WireModels`、`LLMClient`、`AnswerPromptBuilder`、`AnswerPipeline`、字幕/回答 UI、显示字号、回声抑制、45/55 布局；
- 不修改 `AudioCaptureService` 的采集/增益/16k PCM 管线（直接复用现有 `chunks`，chunk 内 PCM 已应用当前 `inputGain`）；
- 不新增权限弹窗文案、不修改 `NSMicrophoneUsageDescription`；
- 不把原始音频写入内存以外的任何存储，不创建播放路径。

---

## 3. 受影响文件清单

| 文件（绝对路径） | 修改类型 | 说明 |
|---|---|---|
| `c:\Users\15986\ComateProjects\面试软件\JingYi\Audio\InputLevelAnalyzer.swift` | 新增 | `InputLevelThresholds`、`InputLevelClassification`、`InputLevelMetrics`、`InputLevelAccumulator`、`InputLevelCheckState`（纯逻辑，Foundation only） |
| `c:\Users\15986\ComateProjects\面试软件\JingYi\App\AppModel.swift` | 修改 | 增加 `inputLevelCheckState`、`startInputLevelCheck()`、`stopInputLevelCheck()`、chunk/超时任务、生命周期清理与冲突保护；新增 init 参数 `inputLevelCheckDuration` / `inputLevelSleep`（带默认值） |
| `c:\Users\15986\ComateProjects\面试软件\JingYi\UI\Settings\InputLevelCheckView.swift` | 新增 | 按钮、音量条、RMS/峰值/削波文字、状态与建议、失败/运行提示、无障碍标签 |
| `c:\Users\15986\ComateProjects\面试软件\JingYi\UI\Settings\SettingsHomeView.swift` | 修改 | 「麦克风」Section 下方新增 `Section("输入电平检查") { InputLevelCheckView(model: model) }` |
| `c:\Users\15986\ComateProjects\面试软件\JingYiTests\InputLevelCheckTests.swift` | 新增 | 纯逻辑单测：合成正弦/静音/满幅/削波/增益饱和、PCM16 小端解码、阈值与分类文案、音量条映射、无样本状态 |
| `c:\Users\15986\ComateProjects\面试软件\JingYiTests\AppModelTests.swift` | 修改 | AppModelHarness 增加时长注入；新增启停/自动停止/手动停止/无权限/启动失败/运行态冲突/切后台/无 LLM 与讯飞调用/实时增益测试 |
| `c:\Users\15986\ComateProjects\面试软件\.comate\specs\jingyi-input-level-check\verify_static.py` | 新增 | 静态校验脚本（结构/导入/静音/网络/密钥/阈值/UI/无障碍/测试/README） |
| `c:\Users\15986\ComateProjects\面试软件\README.md` | 修改 | 记录输入电平检查入口、行为、阈值/文案、按钮位置、验证方式 |

Xcode 工程使用 `PBXFileSystemSynchronizedRootGroup`，新增 Swift 文件自动进入 App/Test target，无需修改 `project.pbxproj`。

---

## 4. 实现细节

### 4.1 纯逻辑核心（`InputLevelAnalyzer.swift`）

```swift
import Foundation

enum InputLevelThresholds {
    static let checkDuration: TimeInterval = 5.0
    static let quietRmsDBFS: Double = -50.0
    static let tooLoudRmsDBFS: Double = -3.0
    static let clippingRatioThreshold: Double = 0.001
    static let clipWarningPeakFraction: Double = 0.98
    static let meterFloorDBFS: Double = -60.0
    static let silenceFloorDBFS: Double = -120.0
}

enum InputLevelClassification: String, Equatable, Sendable {
    case tooQuiet
    case good
    case tooLoud

    var title: String { ... }       // "太小" / "合适" / "过响（削波）"
    var suggestion: String { ... }  // 见 2.1.2
}

struct InputLevelMetrics: Equatable, Sendable {
    let sampleCount: Int
    let rmsDBFS: Double
    let peakDBFS: Double
    let peakFraction: Double
    let clippingRatio: Double
    let levelFraction: Double
    let isClipping: Bool
    let classification: InputLevelClassification

    var rmsText: String { String(format: "%.1f dBFS", rmsDBFS) }
    var peakText: String { String(format: "%.1f dBFS", peakDBFS) }
    var clippingRatioText: String { String(format: "%.2f%%", clippingRatio * 100) }
}

struct InputLevelAccumulator: Equatable, Sendable {
    private(set) var sampleCount: Int = 0
    private var sumSquares: Double = 0
    private var peakAbsolute: Int = 0
    private var clippedSampleCount: Int = 0

    mutating func append(_ samples: [Int16]) {
        for sample in samples { appendSample(sample) }
    }

    mutating func append(pcm16LEData data: Data) {
        let bytes = [UInt8](data)
        let limit = bytes.count - (bytes.count % 2)
        var index = 0
        while index < limit {
            let raw = UInt16(bytes[index]) | (UInt16(bytes[index + 1]) << 8)
            appendSample(Int16(bitPattern: raw))
            index += 2
        }
    }

    private mutating func appendSample(_ sample: Int16) {
        let value = Int(sample)
        let magnitude = value == Int(Int16.min) ? 32_768 : abs(value)
        if magnitude > peakAbsolute { peakAbsolute = magnitude }
        if sample == Int16.max || sample == Int16.min { clippedSampleCount += 1 }
        sumSquares += Double(value) * Double(value)
        sampleCount += 1
    }

    mutating func reset() {
        sampleCount = 0
        sumSquares = 0
        peakAbsolute = 0
        clippedSampleCount = 0
    }

    var metrics: InputLevelMetrics {
        let fullScale = 32_768.0
        let rmsLinear = sampleCount > 0 ? (sumSquares / Double(sampleCount)).squareRoot() / fullScale : 0
        let rmsDBFS = Self.dbFS(rmsLinear)
        let peakFraction = min(1.0, Double(peakAbsolute) / fullScale)
        let peakDBFS = Self.dbFS(peakFraction)
        let clippingRatio = sampleCount > 0 ? Double(clippedSampleCount) / Double(sampleCount) : 0
        let isClipping = clippingRatio >= InputLevelThresholds.clippingRatioThreshold
            || peakFraction >= InputLevelThresholds.clipWarningPeakFraction
        let classification: InputLevelClassification
        if isClipping || rmsDBFS >= InputLevelThresholds.tooLoudRmsDBFS {
            classification = .tooLoud
        } else if rmsDBFS < InputLevelThresholds.quietRmsDBFS {
            classification = .tooQuiet
        } else {
            classification = .good
        }
        let span = 0 - InputLevelThresholds.meterFloorDBFS
        let levelFraction = min(1, max(0, (rmsDBFS - InputLevelThresholds.meterFloorDBFS) / span))
        return InputLevelMetrics(
            sampleCount: sampleCount,
            rmsDBFS: rmsDBFS,
            peakDBFS: peakDBFS,
            peakFraction: peakFraction,
            clippingRatio: clippingRatio,
            levelFraction: levelFraction,
            isClipping: isClipping,
            classification: classification
        )
    }

    private static func dbFS(_ fraction: Double) -> Double {
        guard fraction > 0 else { return InputLevelThresholds.silenceFloorDBFS }
        return max(InputLevelThresholds.silenceFloorDBFS, 20 * log10(fraction))
    }
}

enum InputLevelCheckState: Equatable, Sendable {
    case idle
    case running(InputLevelMetrics)
    case finished(InputLevelMetrics)
    case failed(String)

    var isRunning: Bool {
        if case .running = self { return true }
        return false
    }

    var metrics: InputLevelMetrics? {
        switch self {
        case .running(let metrics), .finished(let metrics):
            return metrics
        case .idle, .failed:
            return nil
        }
    }
}
```

### 4.2 AppModel 关键实现

```swift
// 存储属性
private(set) var inputLevelCheckState: InputLevelCheckState = .idle
@ObservationIgnored private var inputLevelAccumulator = InputLevelAccumulator()
@ObservationIgnored private var inputLevelChunkTask: Task<Void, Never>?
@ObservationIgnored private var inputLevelTimeoutTask: Task<Void, Never>?
@ObservationIgnored private let inputLevelCheckDuration: TimeInterval
@ObservationIgnored private let inputLevelSleep: @Sendable (TimeInterval) async -> Void

// init 末尾参数（均有默认值，兼容现有调用与测试）
inputLevelCheckDuration: TimeInterval = InputLevelThresholds.checkDuration,
inputLevelSleep: @escaping @Sendable (TimeInterval) async -> Void = { seconds in
    guard seconds > 0 else { return }
    try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
}
```

```swift
var isInputLevelCheckRunning: Bool { inputLevelCheckState.isRunning }

func startInputLevelCheck() {
    guard !inputLevelCheckState.isRunning else { return }
    inputLevelTimeoutTask?.cancel()
    inputLevelTimeoutTask = nil
    inputLevelChunkTask?.cancel()
    inputLevelChunkTask = nil

    guard mode != .runtime, coordinator == nil else {
        inputLevelCheckState = .failed("正在运行全自动字幕，请先退出字幕再检测输入电平")
        return
    }
    refreshMicrophoneStatus()
    guard microphoneStatus == .granted else {
        inputLevelCheckState = .failed("麦克风权限未授权，请先点击下方「授权麦克风」")
        return
    }

    audioCapture.stop()
    inputLevelAccumulator = InputLevelAccumulator()
    inputLevelCheckState = .running(inputLevelAccumulator.metrics)

    do {
        try audioCapture.start()
    } catch {
        audioCapture.stop()
        let message = (error as? LocalizedError)?.errorDescription ?? "麦克风启动失败"
        inputLevelCheckState = .failed(message)
        return
    }

    let stream = audioCapture.chunks
    inputLevelChunkTask = Task { @MainActor [weak self] in
        for await chunk in stream {
            if Task.isCancelled { break }
            self?.appendInputLevelChunk(chunk)
        }
    }
    let duration = inputLevelCheckDuration
    let sleep = inputLevelSleep
    inputLevelTimeoutTask = Task { @MainActor [weak self] in
        await sleep(duration)
        if Task.isCancelled { return }
        self?.finishInputLevelCheck()
    }
}

func stopInputLevelCheck() {
    guard inputLevelCheckState.isRunning else { return }
    inputLevelTimeoutTask?.cancel()
    inputLevelTimeoutTask = nil
    inputLevelChunkTask?.cancel()
    inputLevelChunkTask = nil
    audioCapture.stop()
    let metrics = inputLevelAccumulator.metrics
    inputLevelCheckState = metrics.sampleCount > 0 ? .finished(metrics) : .idle
}

private func appendInputLevelChunk(_ chunk: AudioChunk) {
    guard inputLevelCheckState.isRunning else { return }
    inputLevelAccumulator.append(pcm16LEData: chunk.pcm16kLE)
    inputLevelCheckState = .running(inputLevelAccumulator.metrics)
}

private func finishInputLevelCheck() {
    guard inputLevelCheckState.isRunning else { return }
    inputLevelTimeoutTask = nil
    inputLevelChunkTask?.cancel()
    inputLevelChunkTask = nil
    audioCapture.stop()
    let metrics = inputLevelAccumulator.metrics
    inputLevelCheckState = metrics.sampleCount > 0
        ? .finished(metrics)
        : .failed("未采集到音频，请检查麦克风后重试")
}

private func cancelInputLevelCheck(resetState: Bool) {
    inputLevelTimeoutTask?.cancel()
    inputLevelTimeoutTask = nil
    inputLevelChunkTask?.cancel()
    inputLevelChunkTask = nil
    if inputLevelCheckState.isRunning {
        audioCapture.stop()
    }
    if resetState {
        inputLevelCheckState = .idle
    }
}
```

生命周期接入点：

- `private func stopRuntimeComponents() async` 开头：`cancelInputLevelCheck(resetState: true)`；
- `handleScenePhase` 的 `.inactive, .background` 分支，`mode != .runtime` 时：
  ```swift
  idleTimer.setIdleTimerDisabled(false)
  if inputLevelCheckState.isRunning {
      cancelInputLevelCheck(resetState: true)
  }
  ```
- `enterRuntime()` 无需额外代码：其 `await stopRuntimeComponents()` 会停止检测并释放麦克风，随后再启动运行态采集。

### 4.3 设置页视图（`InputLevelCheckView.swift`）

```swift
import SwiftUI

@MainActor
struct InputLevelCheckView: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            buttonRow
            if case .running = model.inputLevelCheckState {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("正在检测…约 5 秒后自动停止")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("正在检测输入电平，约 5 秒后自动停止")
            }
            if let metrics = model.inputLevelCheckState.metrics {
                metricsView(metrics)
            }
            if case .failed(let message) = model.inputLevelCheckState {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("输入电平检测失败：\(message)")
            }
            Text("正常说话时音量条应在绿色且不频繁变红即可。线路输入一般 1.0×–1.5×，手机麦克风约 2.0×。检测约 5 秒自动停止；只统计电平，不连接讯飞、不调用 AI，也不保存或播放音频。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
    }
}
```

- 按钮切换「开始检测输入电平」/「停止检测」，带 `.accessibilityLabel` 与 `.accessibilityHint("采集约 5 秒麦克风输入，只显示电平统计，不保存或播放音频")`。
- 音量条用 `GeometryReader` + `Capsule`，填充色 `metrics.isClipping ? Color.red : Color.green`；填充宽度 = `geometry.size.width * CGFloat(metrics.levelFraction)`；高度约 14。
- 指标文本行 + 状态/建议；running 且 `sampleCount == 0` 只显示「正在检测，请正常说话…」。
- 所有组件显式无障碍标签，不依赖颜色单独传达状态（同时有文字「状态：过响（削波）」）。

---

## 5. 边界条件与异常处理

| 场景 | 行为 |
|---|---|
| 权限未授权（denied / undetermined） | 不启动采集、不弹权限框；状态 `.failed("麦克风权限未授权，请先点击下方「授权麦克风」")`，按钮仍在 |
| `audioCapture.start()` 抛错（`.permissionDenied` / `.sessionConfigurationFailed` / `.engineStartFailed` 等） | 调用 `audioCapture.stop()` 释放资源；显示错误本地化文案 |
| 5 秒内无任何 chunk | 自动停止后 `.failed("未采集到音频，请检查麦克风后重试")` |
| 用户点「停止检测」 | 立即停止、释放麦克风；有样本显示 `.finished(metrics)`，无样本回 `.idle` |
| 运行态中直接调用启动 | 拒绝启动，`.failed("正在运行全自动字幕，请先退出字幕再检测输入电平")`，不调用 `audioCapture.start()` |
| 检测中进入运行态（点「开始全自动字幕」/ 自动进入） | `enterRuntime` → `stopRuntimeComponents()` → 先取消检测并停止音频，再启动运行态，不重叠 |
| 检测中切后台 / 失活 | 取消任务、`audioCapture.stop()`、状态 `.idle`，不残留采集 |
| 检测中清除密钥 / 退出程序 | `stopRuntimeComponents()` 先取消检测并释放麦克风 |
| 静音（全 0） | RMS/峰值 -120 dBFS、音量条 0、削波 0、判定「太小」 |
| 满幅 / 增益饱和 | 削波比例升高、`isClipping = true`、判定「过响（削波）」、音量条变红 |
| 正常音量正弦 | RMS 在 -50…-3 dBFS 之间且不削波 → 「合适」、音量条绿色 |
| PCM 数据奇数长度 / 空数据 | 忽略尾字节 / 不改变统计，不崩溃 |
| 重复点开始 | 运行中忽略，不重复 `start()`/任务 |

---

## 6. 数据流路径

```
设置页「输入电平检查」按钮
  → AppModel.startInputLevelCheck()
      → 冲突检查（mode != .runtime && coordinator == nil）
      → 权限检查（microphonePermission.currentStatus()，不弹框）
      → audioCapture.stop() 清理
      → audioCapture.start()（AudioCaptureService：麦克风 → AVAudioConverter 16k PCM16 mono
                              → PCM16GainProcessor.apply(currentInputGain) → PCM16Chunker）
      → 消费 audioCapture.chunks（AudioChunk.pcm16kLE）
      → InputLevelAccumulator.append(pcm16LEData:)
      → 每次 chunk 更新 InputLevelCheckState.running(metrics)（@Observable → SwiftUI 音量条/数值）
      → ~5 秒计时结束 → finishInputLevelCheck()
          → audioCapture.stop()（移 tap / 停引擎 / 解活会话）
          → state = .finished(metrics) 或 .failed("未采集到音频…")
```

不涉及讯飞 WebSocket、DeepSeek/LLM、知识库检索、录音文件或播放。

---

## 7. 测试计划

### 7.1 纯逻辑单测（`JingYiTests/InputLevelCheckTests.swift`）

1. `testSilenceIsTooQuietWithSilentFloor`：全 0 样本 → `sampleCount` 正确、rms/peak = -120 dBFS、clippingRatio 0、levelFraction 0、`.tooQuiet`、文案「太小」。
2. `testGoodAmplitudeSineIsClassifiedGood`：合成 440 Hz 正弦（幅度 0.5 满幅 ≈ -9 dBFS）→ `.good`、`isClipping == false`、levelFraction 在 (0.5, 1)、rmsText/peakText 格式正确、绿色条件（`!isClipping`）。
3. `testFullScaleSamplesAreTooLoudWithClipping`：全 `Int16.max`（或交替 ±32767/Int16.min）→ clippingRatio 1.0、isClipping true、`.tooLoud`、`title == "过响（削波）"`、`levelFraction` 接近/等于 1。
4. `testTooQuietSineIsClassifiedTooQuiet`：极小幅度正弦（如 30）→ `.tooQuiet`。
5. `testGainSaturationAfterGainProcessorIsTooLoud`：幅度 20000 的正弦经 `PCM16GainProcessor.apply(samples, gain: 2.0)` 饱和后 → `.tooLoud`、`isClipping == true`（证明分析的是送讯飞的增益后 PCM）。
6. `testAccumulatorDecodesLittleEndianPCM16Chunk`：`PCM16Chunker.pcm16LEData(from:)`/手写小端字节 → `append(pcm16LEData:)` 与 `append(samples)` 指标一致；奇数尾字节不崩溃。
7. `testThresholdsAreCentralizedAndConsistent`：断言 `InputLevelThresholds` 常量关系（quiet < tooLoud、阈值范围合理、checkDuration == 5.0）与建议文案包含 `1.0×–1.5×`、`2.0×`、绿色/不频繁变红提示。
8. `testResetClearsAccumulator`：reset 后 sampleCount 0、指标回到静音初始态。

### 7.2 AppModel 行为单测（追加到 `AppModelTests.swift`）

`AppModelHarness` 增加 `inputLevelCheckDuration: TimeInterval = 5.0` 参数并传入 AppModel。

1. `testInputLevelCheckRequiresPermissionAndDoesNotStartAudio`：权限 `.denied` → 状态 `.failed` 含「麦克风权限未授权」，`audio.startCount == 0`，未调用 `permission.request()`。
2. `testInputLevelCheckStartFailureReleasesMicrophone`：`audio.startError = AudioCaptureError.engineStartFailed` → 状态 `.failed("音频引擎启动失败")`，`audio.stopCount` 增加，`isInputLevelCheckRunning == false`。
3. `testInputLevelCheckCollectsPostGainChunksAndStopsAfterDuration`：注入 duration 0.2；start → running；emit 合成正弦 chunk（经 `PCM16GainProcessor`/`PCM16Chunker.pcm16LEData`）→ 等待 running metrics sampleCount > 0；等待自动结束 → `.finished(metrics)`、`.good`、`audio.stopCount` 增加、不再 running；无 LLM 请求（`llmClient.requests.isEmpty`）、无引擎创建（`engineFactory.engines.isEmpty`）。
4. `testStopInputLevelCheckManuallyReleasesMicrophoneAndKeepsResult`：duration 5.0；start + emit 样本 + 等待指标 → `stopInputLevelCheck()` → `.finished`、`audio.stopCount` 增加；再次 `stopInputLevelCheck()` 不增加 stopCount。
5. `testInputLevelCheckFailsWhenNoAudioChunksArrive`：duration 0.05，不 emit → `.failed("未采集到音频，请检查麦克风后重试")`、已停止采集。
6. `testInputLevelCheckRefusedInRuntimeAndStoppedBeforeEnteringRuntime`：runtime 模式下调用 start → `.failed` 含「正在运行全自动字幕」且 `startCount` 不增加；切到 settings 后 start 成功，再 `await enterRuntime()` → 检测被取消（`.idle`）、音频先停后由运行态重新启动、同一时间只有运行态采集。
7. `testBackgroundStopsInputLevelCheckAndReleasesMicrophone`：settings 模式下 start，`await handleScenePhase(.background)` → 状态 `.idle`、`audio.stopCount` 增加。
8. `testInputGainChangeDuringCheckUpdatesAudioServiceWithoutRestart`：start 后 `setAudioInputGain(1.3)` → `audio.appliedInputGains.last == 1.3`，检测仍在运行，`startCount` 不增加。

### 7.3 静态校验（`.comate/specs/jingyi-input-level-check/verify_static.py`）

- 必需文件存在；
- Swift 结构扫描（注释/字符串/分隔符）、导入白名单（仅 Apple 框架）；
- 静音审计：全 App 无播放/TTS/输出/录音符号；新文件无 `AVAudioPlayer`/`AVAudioRecorder`/`AVAudioFile` 等；
- 网络审计：新文件与 AppModel 输入电平路径不引入 `URLSession`/LLM/讯飞调用；
- 密钥审计；
- 阈值集中断言：`InputLevelThresholds` 常量与数值；分类标题「太小」「合适」「过响（削波）」；建议含 `1.0×–1.5×`/`2.0×`/「绿色」；
- `InputLevelAccumulator`：平方和/峰值/削波计数、`append(pcm16LEData:)` 小端解码、`dbFS` 静音下限；
- AppModel：`startInputLevelCheck`/`stopInputLevelCheck`/`finishInputLevelCheck`/`cancelInputLevelCheck`、冲突 guard、权限 guard、`audioCapture.stop()` 清理、`stopRuntimeComponents` 与 `handleScenePhase` 接入、无弹权限框（无 `microphonePermission.request()` 在电平检查路径）；
- UI：`InputLevelCheckView` 含按钮文案「开始检测输入电平」「停止检测」、音量条、RMS/峰值/削波比例、状态/建议、说明文案（`1.0×–1.5×`、`2.0×`、绿色、不频繁变红、约 5 秒、不保存/不播放）、无障碍标签；`SettingsHomeView` 在「麦克风灵敏度」后挂载 `Section("输入电平检查")` 与 `InputLevelCheckView(model: model)`；
- 测试方法存在性 + 总测试方法数增长（≥ 当前 545 + 新增数量）；
- README 已记录。

### 7.4 真实验证（用户执行）

- 本机无法编译 Swift / 运行 XCTest；完成后由用户在 Codemagic 运行：
  1. `iOS Simulator Build and Test`（iPad 与 iPhone 模拟器均需 `** TEST SUCCEEDED **`）
  2. `iOS Unsigned IPA`（确认 `UIDeviceFamily` 含 1 和 2、方向无倒置、`lipo -info` 含 arm64，输出 `VERIFIED`）
- 以用户回传的 Codemagic 日志为唯一真实验证依据；如失败按日志修复。

---

## 8. 预期结果

- 设置首页「麦克风灵敏度」下方出现「输入电平检查」区块，点「开始检测输入电平」后约 5 秒自动停止并显示结果；
- 正常说话时绿色音量条随音量起伏、不频繁变红，判定「合适」并给出建议；
- 声音过小显示「太小」，过响/削波显示「过响（削波）」且音量条红色、削波比例非零；
- 无声学文件写入、无播放、无讯飞/LLM 请求、无麦克风残留占用；
- 全部既有静态校验继续通过，新增静态校验通过；等待 Codemagic 日志完成真实验证。
