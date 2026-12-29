import Foundation
import Observation

/// 单次回答的脱敏指标（不含问题/回答全文、密钥或完整 URL）。
struct AnswerMetricRecord: Codable, Equatable, Sendable {
    let timestamp: Date
    let retrievalHit: Bool
    let retrievalCandidateCount: Int
    let retrievalDuration: TimeInterval
    let sourceMode: String?
    let firstTokenLatency: TimeInterval?
    let totalDuration: TimeInterval
    let promptTokens: Int?
    let completionTokens: Int?
    let promptCacheHitTokens: Int?
    let answerCacheHit: Bool
    let failed: Bool
    let cancelled: Bool

    init(
        timestamp: Date = Date(),
        retrievalHit: Bool = false,
        retrievalCandidateCount: Int = 0,
        retrievalDuration: TimeInterval = 0,
        sourceMode: String? = nil,
        firstTokenLatency: TimeInterval? = nil,
        totalDuration: TimeInterval = 0,
        promptTokens: Int? = nil,
        completionTokens: Int? = nil,
        promptCacheHitTokens: Int? = nil,
        answerCacheHit: Bool = false,
        failed: Bool = false,
        cancelled: Bool = false
    ) {
        self.timestamp = timestamp
        self.retrievalHit = retrievalHit
        self.retrievalCandidateCount = retrievalCandidateCount
        self.retrievalDuration = retrievalDuration
        self.sourceMode = sourceMode
        self.firstTokenLatency = firstTokenLatency
        self.totalDuration = totalDuration
        self.promptTokens = promptTokens
        self.completionTokens = completionTokens
        self.promptCacheHitTokens = promptCacheHitTokens
        self.answerCacheHit = answerCacheHit
        self.failed = failed
        self.cancelled = cancelled
    }
}

/// 运行统计汇总。
struct AnswerMetricsSummary: Equatable, Sendable {
    let totalCount: Int
    let sourceModeCounts: [String: Int]
    let averageFirstTokenLatency: TimeInterval?
    let medianFirstTokenLatency: TimeInterval?
    let averageTotalDuration: TimeInterval?
    let totalPromptTokens: Int
    let totalCompletionTokens: Int
    let totalPromptCacheHitTokens: Int
    let answerCacheHitCount: Int
    let answerCacheHitRate: Double

    init(records: [AnswerMetricRecord]) {
        totalCount = records.count

        var modes: [String: Int] = [:]
        var latencies: [TimeInterval] = []
        var totalDurationSum: Double = 0
        var promptTokens = 0
        var completionTokens = 0
        var promptCacheHitTokens = 0
        var cacheHits = 0

        for record in records {
            let modeKey = record.sourceMode ?? "unknown"
            modes[modeKey, default: 0] += 1
            if let latency = record.firstTokenLatency {
                latencies.append(latency)
            }
            totalDurationSum += max(0, record.totalDuration)
            promptTokens += record.promptTokens ?? 0
            completionTokens += record.completionTokens ?? 0
            promptCacheHitTokens += record.promptCacheHitTokens ?? 0
            if record.answerCacheHit { cacheHits += 1 }
        }

        sourceModeCounts = modes
        if latencies.isEmpty {
            averageFirstTokenLatency = nil
            medianFirstTokenLatency = nil
        } else {
            averageFirstTokenLatency = latencies.reduce(0, +) / Double(latencies.count)
            let sorted = latencies.sorted()
            let middle = sorted.count / 2
            if sorted.count % 2 == 0 {
                medianFirstTokenLatency = (sorted[middle - 1] + sorted[middle]) / 2
            } else {
                medianFirstTokenLatency = sorted[middle]
            }
        }
        averageTotalDuration = records.isEmpty ? nil : totalDurationSum / Double(records.count)
        totalPromptTokens = promptTokens
        totalCompletionTokens = completionTokens
        totalPromptCacheHitTokens = promptCacheHitTokens
        answerCacheHitCount = cacheHits
        answerCacheHitRate = records.isEmpty ? 0 : Double(cacheHits) / Double(records.count)
    }
}

/// 本地 JSONL 指标存储：`Application Support/JingYi/metrics/answer-metrics.jsonl`。
@MainActor
@Observable
final class AnswerMetricsStore {
    static let directoryName = "metrics"
    static let fileName = "answer-metrics.jsonl"
    static let maxInMemoryRecords = 500

    @ObservationIgnored private let directoryURL: URL
    @ObservationIgnored private let fileURL: URL
    @ObservationIgnored private let fileManager: FileManager

    private(set) var records: [AnswerMetricRecord] = []

    init(directory: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        let resolved = directory ?? Self.defaultDirectory(fileManager: fileManager)
        self.directoryURL = resolved
        self.fileURL = resolved.appendingPathComponent(Self.fileName, isDirectory: false)
        reload()
    }

    static func defaultDirectory(fileManager: FileManager = .default) -> URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return base
            .appendingPathComponent("JingYi", isDirectory: true)
            .appendingPathComponent(directoryName, isDirectory: true)
    }

    var fileURLForTesting: URL { fileURL }

    var summary: AnswerMetricsSummary {
        AnswerMetricsSummary(records: records)
    }

    func recentRecords(limit: Int = 50) -> [AnswerMetricRecord] {
        guard limit > 0 else { return [] }
        return Array(records.suffix(limit).reversed())
    }

    func reload() {
        guard let data = try? Data(contentsOf: fileURL),
              let text = String(data: data, encoding: .utf8) else {
            records = []
            return
        }
        let decoder = JSONDecoder()
        var loaded: [AnswerMetricRecord] = []
        for line in text.split(whereSeparator: { $0.isNewline }) {
            let trimmed = String(line).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let lineData = trimmed.data(using: .utf8) else { continue }
            if let record = try? decoder.decode(AnswerMetricRecord.self, from: lineData) {
                loaded.append(record)
            }
        }
        if loaded.count > Self.maxInMemoryRecords {
            loaded = Array(loaded.suffix(Self.maxInMemoryRecords))
        }
        records = loaded
    }

    func record(_ record: AnswerMetricRecord) {
        records.append(record)
        if records.count > Self.maxInMemoryRecords {
            records.removeFirst(records.count - Self.maxInMemoryRecords)
        }
        appendToDisk(record)
    }

    private func appendToDisk(_ record: AnswerMetricRecord) {
        do {
            try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true, attributes: nil)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            var data = try encoder.encode(record)
            data.append(0x0A)
            if fileManager.fileExists(atPath: fileURL.path) {
                let handle = try FileHandle(forWritingTo: fileURL)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
            } else {
                try data.write(to: fileURL, options: .atomic)
            }
        } catch {
            // 指标写入失败不影响回答主流程。
        }
    }
}
