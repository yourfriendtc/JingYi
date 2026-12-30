import Foundation

/// 输入电平检查的集中阈值（只用于设置页本地电平统计，不参与讯飞/LLM 逻辑）。
/// 所有数字阈值统一在此，UI 与 AppModel 不写死阈值。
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

/// 输入电平判定：太小 / 合适 / 过响（削波）。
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

/// 输入电平统计指标（仅统计值，不含原始音频）。
struct InputLevelMetrics: Equatable, Sendable {
    let sampleCount: Int
    let rmsDBFS: Double
    let peakDBFS: Double
    let peakFraction: Double
    let clippingRatio: Double
    let levelFraction: Double
    let isClipping: Bool
    let classification: InputLevelClassification

    var rmsText: String {
        String(format: "%.1f dBFS", rmsDBFS)
    }

    var peakText: String {
        String(format: "%.1f dBFS", peakDBFS)
    }

    var clippingRatioText: String {
        String(format: "%.2f%%", clippingRatio * 100)
    }
}

/// 只保留累计统计量的 PCM16 累加器：不保留原始音频、不写文件、不播放。
struct InputLevelAccumulator: Equatable, Sendable {
    private(set) var sampleCount: Int = 0
    private var sumSquares: Double = 0
    private var peakAbsolute: Int = 0
    private var clippedSampleCount: Int = 0

    mutating func append(_ samples: [Int16]) {
        for sample in samples {
            appendSample(sample)
        }
    }

    /// 按小端序解码 16-bit PCM；奇数尾字节忽略。
    mutating func append(pcm16LEData data: Data) {
        let bytes = [UInt8](data)
        let limit = bytes.count - (bytes.count % 2)
        guard limit > 0 else { return }
        var index = 0
        while index < limit {
            let raw = UInt16(bytes[index]) | (UInt16(bytes[index + 1]) << 8)
            appendSample(Int16(bitPattern: raw))
            index += 2
        }
    }

    mutating func reset() {
        sampleCount = 0
        sumSquares = 0
        peakAbsolute = 0
        clippedSampleCount = 0
    }

    var metrics: InputLevelMetrics {
        let fullScale = 32_768.0
        let rmsLinear = sampleCount > 0
            ? (sumSquares / Double(sampleCount)).squareRoot() / fullScale
            : 0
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

    private mutating func appendSample(_ sample: Int16) {
        let value = Int(sample)
        let magnitude = value == Int(Int16.min) ? 32_768 : abs(value)
        if magnitude > peakAbsolute {
            peakAbsolute = magnitude
        }
        if sample == Int16.max || sample == Int16.min {
            clippedSampleCount += 1
        }
        sumSquares += Double(value) * Double(value)
        sampleCount += 1
    }

    private static func dbFS(_ fraction: Double) -> Double {
        guard fraction > 0 else { return InputLevelThresholds.silenceFloorDBFS }
        return max(InputLevelThresholds.silenceFloorDBFS, 20 * log10(fraction))
    }
}

/// 设置页输入电平检查状态。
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
