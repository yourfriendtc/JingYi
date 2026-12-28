import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// 设置页「知识库」（docs/04 §8）：导入、快速添加、启用/禁用、删除、测试检索；不实现完整 M5 设置向导。
/// 运行态字幕舞台不得出现这里的任何控件。
@MainActor
struct KnowledgeBaseView: View {
    let store: KnowledgeStore
    var embedded: Bool = false

    @State private var showFileImporter = false
    @State private var showQuickAdd = false
    @State private var showRetrievalTest = false
    @State private var activeAlert: KnowledgeAlert?

    private struct PendingReplacement: Identifiable {
        let id = UUID()
        let url: URL
        let existingTitle: String
    }

    private enum KnowledgeAlert: Identifiable {
        case message(String)
        case replace(PendingReplacement)
        case clearAll

        var id: String {
            switch self {
            case .message(let text):
                return "message-\(text)"
            case .replace(let pending):
                return "replace-\(pending.id.uuidString)"
            case .clearAll:
                return "clear-all"
            }
        }
    }

    private var importTypes: [UTType] {
        var types: [UTType] = [.json, .plainText, .text]
        for ext in ["md", "markdown"] {
            if let type = UTType(filenameExtension: ext), !types.contains(type) {
                types.append(type)
            }
        }
        return types
    }

    var body: some View {
        if embedded {
            content
        } else {
            NavigationStack {
                content
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        Form {
                Section("知识库状态") {
                    Text("已启用 \(store.enabledQACount) 条问答 · \(store.enabledNoteCount) 段笔记")
                    Text(store.indexStatusText)
                        .foregroundStyle(.secondary)
                }

                Section("操作") {
                    Button("导入文件") {
                        showFileImporter = true
                    }
                    Button("添加问答") {
                        showQuickAdd = true
                    }
                    Button("测试检索") {
                        showRetrievalTest = true
                    }
                }

                Section("文档") {
                    if store.documents.isEmpty {
                        Text("知识库为空，所有回答将标为「AI 综合回答」。")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(store.documents) { document in
                            documentRow(document)
                        }
                    }
                }

                Section {
                    Button("清空知识库", role: .destructive) {
                        activeAlert = .clearAll
                    }
                    .disabled(store.documents.isEmpty)
                }

                Section("隐私说明") {
                    Text("备课资料保存在本机；生成回答时，最多 top 8 候选片段会发送给配置的 AI 服务商；不会把全部资料上传为训练数据。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .scrollContentBackground(.hidden)
            .background(DisplayStyle.paper.ignoresSafeArea())
            .navigationTitle("知识库")
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: importTypes,
                allowsMultipleSelection: false
            ) { result in
                handleFileImport(result)
            }
            .sheet(isPresented: $showQuickAdd) {
                QuickAddQAView(store: store)
            }
            .sheet(isPresented: $showRetrievalTest) {
                KnowledgeRetrievalTestView(store: store)
            }
            .alert(item: $activeAlert) { alert in
                makeAlert(alert)
            }
    }

    private func documentRow(_ document: PreparedDocument) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(document.title)
                Text("\(store.chunkCount(forDocumentID: document.id)) 条")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Toggle("启用", isOn: Binding(
                    get: { document.isEnabled },
                    set: { newValue in
                        do {
                            try store.setEnabled(newValue, forDocumentID: document.id)
                        } catch {
                            activeAlert = .message(error.localizedDescription)
                        }
                    }
                ))
                Spacer()
                Button("删除", role: .destructive) {
                    do {
                        try store.deleteDocument(id: document.id)
                    } catch {
                        activeAlert = .message(error.localizedDescription)
                    }
                }
            }
        }
    }

    private func makeAlert(_ alert: KnowledgeAlert) -> Alert {
        switch alert {
        case .message(let text):
            return Alert(
                title: Text("知识库"),
                message: Text(text),
                dismissButton: .default(Text("好"))
            )
        case .replace(let pending):
            return Alert(
                title: Text("覆盖已有文档？"),
                message: Text("已存在「\(pending.existingTitle)」，继续导入会替换旧版本。"),
                primaryButton: .destructive(Text("覆盖")) {
                    performImport(url: pending.url, replaceExisting: true)
                },
                secondaryButton: .cancel(Text("取消"))
            )
        case .clearAll:
            return Alert(
                title: Text("清空知识库？"),
                message: Text("清空后所有回答会标为「AI 综合回答」，此操作不可撤销。"),
                primaryButton: .destructive(Text("清空")) {
                    do {
                        try store.deleteAll()
                        activeAlert = .message("已清空知识库；之后所有回答会标为「AI 综合回答」。")
                    } catch {
                        activeAlert = .message(error.localizedDescription)
                    }
                },
                secondaryButton: .cancel(Text("取消"))
            )
        }
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            performImport(url: url, replaceExisting: false)
        case .failure(let error):
            activeAlert = .message(error.localizedDescription)
        }
    }

    private func performImport(url: URL, replaceExisting: Bool) {
        do {
            let result = try store.importFile(at: url, replaceExisting: replaceExisting)
            var message = "已导入「\(result.document.title)」（\(result.chunks.count) 个片段）"
            if !result.warnings.isEmpty {
                message += "\n" + result.warnings.joined(separator: "\n")
            }
            activeAlert = .message(message)
        } catch let error as KnowledgeStoreError {
            if case .duplicateDocument(let title) = error {
                activeAlert = .replace(PendingReplacement(url: url, existingTitle: title))
            } else {
                activeAlert = .message(error.errorDescription ?? "导入失败")
            }
        } catch {
            activeAlert = .message(error.localizedDescription)
        }
    }
}
