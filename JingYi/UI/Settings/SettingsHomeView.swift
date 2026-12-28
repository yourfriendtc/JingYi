import SwiftUI

@MainActor
struct SettingsHomeView: View {
    let model: AppModel
    @Environment(\.openURL) private var openURL
    @State private var showClearKeysAlert = false

    var body: some View {
        NavigationStack {
            Form {
                if let notice = model.settingsNotice {
                    Section {
                        Text(notice)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("状态摘要") {
                    Text("讯飞同传：\(model.xunfeiConfigured ? "已配置" : "未配置")")
                    Text("AI 回答：\(model.llmConfigured ? "已配置" : "未配置")")
                    Text("备课知识库：已启用 \(model.knowledgeStore.enabledQACount) 条问答 · \(model.knowledgeStore.enabledNoteCount) 段笔记")
                    Text("麦克风权限：\(model.microphoneStatus == .granted ? "已授权" : "未授权")")
                }

                Section {
                    Button("开始全自动字幕") {
                        Task { await model.enterRuntime() }
                    }
                    .disabled(!model.canEnterRuntime)
                    if model.microphoneStatus != .granted {
                        Button("授权麦克风") {
                            Task { await model.requestMicrophonePermission() }
                        }
                        Button("去系统设置") {
                            if let url = URL(string: SystemSettingsURL.settingsURLString) {
                                openURL(url)
                            }
                        }
                    }
                }

                Section("设置") {
                    NavigationLink("讯飞同传设置") {
                        XunfeiSettingsView(model: model)
                    }
                    NavigationLink("AI 回答设置") {
                        LLMSettingsView(model: model)
                    }
                    NavigationLink("备课知识库") {
                        KnowledgeBaseView(store: model.knowledgeStore, embedded: true)
                    }
                    NavigationLink("自动回答规则") {
                        AutoAnswerRulesView(model: model)
                    }
                    NavigationLink("显示设置") {
                        DisplaySettingsView(store: model.displaySettings, embedded: true)
                    }
                    NavigationLink("隐私与数据") {
                        PrivacySettingsView(model: model)
                    }
                    NavigationLink("使用说明") {
                        UsageInstructionsView()
                    }
                }

                Section {
                    Button("清除全部密钥", role: .destructive) {
                        showClearKeysAlert = true
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(DisplayStyle.paper.ignoresSafeArea())
            .navigationTitle("设置")
            .alert("清除全部密钥？", isPresented: $showClearKeysAlert) {
                Button("取消", role: .cancel) {}
                Button("清除", role: .destructive) {
                    Task { await model.clearAllCredentials() }
                }
            } message: {
                Text("将删除讯飞 AppID、APIKey、APISecret 与 AI API Key，并回到设置向导。")
            }
        }
    }
}
