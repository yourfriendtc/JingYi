import Foundation
import SwiftUI

/// 测试检索（docs/04 §8）：只调用同一 `PreparedRetriever`，不调用大模型；
/// 显示候选数量、前 5 个标题/分数/摘要，无候选显示明确提示。
@MainActor
struct KnowledgeRetrievalTestView: View {
    let store: KnowledgeStore

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var hits: [KnowledgeHit] = []
    @State private var didSearch = false

    var body: some View {
        NavigationStack {
            Form {
                Section("测试检索") {
                    TextField("输入问题文本", text: $query, axis: .vertical)
                    Button("检索") {
                        runSearch()
                    }
                }

                Section("结果") {
                    if !didSearch {
                        Text("输入问题后点击检索，不会调用大模型。")
                            .foregroundStyle(.secondary)
                    } else if hits.isEmpty {
                        Text("没有找到可能相关的备课内容，将使用 AI 综合回答")
                            .foregroundStyle(.secondary)
                    } else {
                        Text("候选数量：\(hits.count)")
                        ForEach(Array(hits.prefix(5))) { hit in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(hit.chunk.itemTitle ?? hit.chunk.documentTitle)
                                    .font(.headline)
                                Text(scoreText(hit))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(summary(hit.chunk))
                                    .font(.subheadline)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(DisplayStyle.paper.ignoresSafeArea())
            .navigationTitle("测试检索")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        dismiss()
                    }
                }
            }
        }
    }

    private func runSearch() {
        hits = store.retrieve(query: query)
        didSearch = true
    }

    private func scoreText(_ hit: KnowledgeHit) -> String {
        "lexical \(formatScore(hit.lexicalScore)) · semantic \(formatScore(hit.semanticScore)) · fused \(formatScore(hit.fusedScore))"
    }

    private func formatScore(_ value: Double?) -> String {
        guard let value else { return "-" }
        return String(format: "%.3f", value)
    }

    private func summary(_ chunk: KnowledgeChunk) -> String {
        let text = chunk.question ?? chunk.body
        if text.count <= 120 {
            return text
        }
        return String(text.prefix(120)) + "…"
    }
}
