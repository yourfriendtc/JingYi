import SwiftUI

/// 快速添加问答表单（docs/04 §3.1、§8）：问题必填，别名选填，中文/英文答案至少一个。
@MainActor
struct QuickAddQAView: View {
    let store: KnowledgeStore

    @Environment(\.dismiss) private var dismiss
    @State private var question = ""
    @State private var aliases = ""
    @State private var answerZh = ""
    @State private var answerEn = ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("问题") {
                    TextField("问题（必填）", text: $question, axis: .vertical)
                }
                Section("别名（选填，逗号或换行分隔）") {
                    TextField("别名（选填，逗号或换行分隔）", text: $aliases, axis: .vertical)
                        .lineLimit(2...4)
                }
                Section("中文标准答案") {
                    TextEditor(text: $answerZh)
                        .frame(minHeight: 90)
                }
                Section("English answer") {
                    TextEditor(text: $answerEn)
                        .frame(minHeight: 90)
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(DisplayStyle.paper.ignoresSafeArea())
            .navigationTitle("添加问答")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        save()
                    }
                }
            }
        }
    }

    private func save() {
        do {
            _ = try store.quickAddQA(
                question: question,
                aliasesText: aliases,
                answerZh: answerZh,
                answerEn: answerEn
            )
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
