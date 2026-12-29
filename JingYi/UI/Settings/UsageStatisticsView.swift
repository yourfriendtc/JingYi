import Foundation
import SwiftUI

/// 设置页「运行统计」：只展示脱敏指标（不含问题/回答全文、密钥或完整 URL）。
@MainActor
struct UsageStatisticsView: View {
    let store: AnswerMetricsStore

    private var summary: AnswerMetricsSummary {
        store.summary
    }

    private var recentRecords: [AnswerMetricRecord] {
        store.recentRecords(limit: 50)
    }

    var body: some View {
        Form {
            if store.records.isEmpty {
                Section {
                    Text("暂无运行统计记录")
                        .foregroundStyle(.secondary)
                } footer: {
                    Text("开始全自动字幕后，每次回答会记录检索、首字延迟、总耗时、token 与缓存命中情况（不记录问题/回答全文）。")
                }
            } else {
                Section("汇总") {
                    Text("累计回答：\(summary.totalCount) 次")
                    Text("Answer 缓存命中率：\(percentText(summary.answerCacheHitRate))（\(summary.answerCacheHitCount)/\(summary.totalCount)）")
                    Text("平均首字延迟：\(latencyText(summary.averageFirstTokenLatency))")
                    Text("中位首字延迟：\(latencyText(summary.medianFirstTokenLatency))")
                    Text("平均总耗时：\(latencyText(summary.averageTotalDuration))")
                    Text("累计 prompt_tokens：\(summary.totalPromptTokens)")
                    Text("累计 completion_tokens：\(summary.totalCompletionTokens)")
                    Text("累计 prompt_cache_hit_tokens：\(summary.totalPromptCacheHitTokens)")
                }

                Section("来源模式") {
                    ForEach(modeKeys, id: \.self) { key in
                        Text("\(modeLabel(key))：\(summary.sourceModeCounts[key] ?? 0)")
                    }
                }

                Section("最近记录") {
                    ForEach(recentRecords.indices, id: \.self) { index in
                        recordRow(recentRecords[index])
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(DisplayStyle.paper.ignoresSafeArea())
        .navigationTitle("运行统计")
    }

    @ViewBuilder
    private func recordRow(_ record: AnswerMetricRecord) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(record.sourceMode.map { modeLabel($0) } ?? "未完成")
                Spacer()
                if record.answerCacheHit {
                    Text("缓存命中")
                        .foregroundStyle(.green)
                }
            }
            Text("首字 \(latencyText(record.firstTokenLatency)) · 总耗时 \(latencyText(record.totalDuration))")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text("prompt \(record.promptTokens.map { String($0) } ?? "—") · completion \(record.completionTokens.map { String($0) } ?? "—") · cache_hit \(record.promptCacheHitTokens.map { String($0) } ?? "—")")
                .font(.footnote)
                .foregroundStyle(.secondary)
            if record.failed || record.cancelled {
                Text(record.cancelled ? "已取消" : "失败")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }
    }

    private var modeKeys: [String] {
        ["prepared", "mixed", "general", "unknown"] + summary.sourceModeCounts.keys
            .filter { !["prepared", "mixed", "general", "unknown"].contains($0) }
            .sorted()
    }

    private func modeLabel(_ key: String) -> String {
        switch key {
        case "prepared": return "备课资料"
        case "mixed": return "备课资料 + AI 补充"
        case "general": return "AI 综合回答"
        default: return "未知/未完成"
        }
    }

    private func latencyText(_ value: TimeInterval?) -> String {
        guard let value else { return "—" }
        return String(format: "%.2f 秒", value)
    }

    private func percentText(_ value: Double) -> String {
        String(format: "%.1f%%", value * 100)
    }
}
