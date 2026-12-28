import Foundation

/// 第一段引擎使用的 40ms、16 kHz、16-bit signed LE、单声道 PCM 音频块（固定 1280 字节）。
struct AudioChunk: Equatable, Sendable {
    let sequence: UInt64
    let pcm16kLE: Data
    let capturedAt: Date

    static let sampleRate: Int = 16_000
    static let samplesPerChunk: Int = 640
    static let bytesPerChunk: Int = 1_280

    init(sequence: UInt64, pcm16kLE: Data, capturedAt: Date) {
        self.sequence = sequence
        self.pcm16kLE = pcm16kLE
        self.capturedAt = capturedAt
    }
}

/// 麦克风输入增益：在 16 kHz Int16 转换后、PCM16Chunker 分包前应用；饱和限幅防溢出。
/// 只处理内存采样，不写音频文件，不创建任何输出/播放路径。
enum PCM16GainProcessor {
    static let minInputGain: Double = 1.0
    static let maxInputGain: Double = 4.0
    static let defaultInputGain: Double = 2.0

    /// 非有限值回退默认增益；其余 clamp 到 1.0–4.0x。
    static func clamp(_ gain: Double) -> Double {
        guard gain.isFinite else { return defaultInputGain }
        return Swift.min(Swift.max(gain, minInputGain), maxInputGain)
    }

    /// 对 Int16 采样应用增益并饱和限幅到 Int16.min...Int16.max。
    static func apply(_ samples: [Int16], gain: Double) -> [Int16] {
        let factor = clamp(gain)
        if factor == 1.0 {
            return samples
        }
        return samples.map { sample in
            let scaled = (Double(sample) * factor).rounded(.toNearestOrAwayFromZero)
            if scaled >= Double(Int16.max) {
                return Int16.max
            }
            if scaled <= Double(Int16.min) {
                return Int16.min
            }
            return Int16(scaled)
        }
    }
}

/// 纯逻辑 PCM16 分块器：把 16 kHz Int16 采样切成 640 采样（1280 字节）的块。
/// `AudioCaptureService` 在专用串行队列上使用；单元测试直接驱动，不依赖音频硬件。
struct PCM16Chunker: Equatable {
    private(set) var pendingSamples: [Int16] = []
    private(set) var nextSequence: UInt64 = 0
    private var pendingStartedAt: Date?

    var pendingSampleCount: Int { pendingSamples.count }

    /// 追加 16 kHz Int16 采样；每凑满 640 采样产出一个 1280 字节小端 chunk，sequence 从 0 递增。
    mutating func append(_ samples: [Int16], capturedAt: Date) -> [AudioChunk] {
        guard !samples.isEmpty else { return [] }
        if pendingSamples.isEmpty {
            pendingStartedAt = capturedAt
        }
        pendingSamples.append(contentsOf: samples)

        var chunks: [AudioChunk] = []
        while pendingSamples.count >= AudioChunk.samplesPerChunk {
            let slice = Array(pendingSamples.prefix(AudioChunk.samplesPerChunk))
            pendingSamples.removeFirst(AudioChunk.samplesPerChunk)
            let sequence = nextSequence
            nextSequence += 1
            let timestamp = pendingStartedAt ?? capturedAt
            chunks.append(AudioChunk(
                sequence: sequence,
                pcm16kLE: Self.pcm16LEData(from: slice),
                capturedAt: timestamp
            ))
            pendingStartedAt = pendingSamples.isEmpty ? nil : capturedAt
        }
        return chunks
    }

    /// 会话结束：把不足 640 的剩余采样零填充成完整一块后发出；没有剩余返回 nil。
    mutating func flushRemainderByZeroPadding(capturedAt: Date) -> AudioChunk? {
        guard !pendingSamples.isEmpty else { return nil }
        var padded = pendingSamples
        let paddingCount = AudioChunk.samplesPerChunk - padded.count
        if paddingCount > 0 {
            padded.append(contentsOf: Array(repeating: 0, count: paddingCount))
        }
        pendingSamples.removeAll()
        let sequence = nextSequence
        nextSequence += 1
        let timestamp = pendingStartedAt ?? capturedAt
        pendingStartedAt = nil
        return AudioChunk(
            sequence: sequence,
            pcm16kLE: Self.pcm16LEData(from: padded),
            capturedAt: timestamp
        )
    }

    mutating func reset() {
        pendingSamples.removeAll()
        pendingStartedAt = nil
        nextSequence = 0
    }

    /// Int16 采样 → 小端序 Data（每采样 2 字节）。
    static func pcm16LEData(from samples: [Int16]) -> Data {
        var data = Data(capacity: samples.count * MemoryLayout<Int16>.size)
        for sample in samples {
            var value = sample.littleEndian
            withUnsafeBytes(of: &value) { bytes in
                data.append(contentsOf: bytes)
            }
        }
        return data
    }
}
