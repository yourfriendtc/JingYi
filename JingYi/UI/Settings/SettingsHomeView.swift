import Foundation
import SwiftUI

@MainActor
struct SettingsHomeView: View {
    let model: AppModel
    @Environment(\.openURL) private var openURL
    @State private var showClearKeysAlert = false
    @State private var showExitAppAlert = false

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

                Section("面试模式") {
                    Toggle("面试模式", isOn: Binding(
                        get: { model.interviewMode },
                        set: { model.setInterviewMode($0) }
                    ))
                    Text("开：只自动回答最终问句；陈述不生成回答，但字幕照常显示；新的最终问句到来时取消正在生成或排队的旧回答并立即回答新问题。关：课堂模式（陈述自动解释；新问题不抢占当前回答）。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("麦克风") {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("麦克风灵敏度")
                            Spacer()
                            Text(String(format: "%.1f×", model.audioInputGain))
                                .monospacedDigit()
                                .foregroundStyle(DisplayStyle.ink)
                        }
                        Slider(
                            value: Binding(
                                get: { model.audioInputGain },
                                set: { model.setAudioInputGain($0) }
                            ),
                            in: AudioCaptureConfiguration.minInputGain...AudioCaptureConfiguration.maxInputGain,
                            step: 0.1
                        )
                        .accessibilityLabel("麦克风灵敏度")
                        .accessibilityValue(String(format: "%.1f 倍", model.audioInputGain))
                        Text("默认 2.0×（范围 1.0×–4.0×）。外部设备声音偏小时可调高；只放大麦克风输入，不会发声或保存录音文件。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("输入电平检查") {
                    InputLevelCheckView(model: model)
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
                    NavigationLink("运行统计") {
                        UsageStatisticsView(store: model.metricsStore)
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
                    Button("退出程序", role: .destructive) {
                        showExitAppAlert = true
                    }
                    .alert("退出程序？", isPresented: $showExitAppAlert) {
                        Button("取消", role: .cancel) {}
                        Button("退出程序", role: .destructive) {
                            Task { await model.exitApplication() }
                        }
                    } message: {
                        Text("将先停止麦克风录音与讯飞/AI 任务、恢复自动锁屏，再直接终止 App 进程。")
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
