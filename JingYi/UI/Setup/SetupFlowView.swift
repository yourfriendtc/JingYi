import SwiftUI

@MainActor
struct SetupFlowView: View {
    let model: AppModel
    @Environment(\.openURL) private var openURL

    private var step: SetupStep {
        if case .setup(let step) = model.mode {
            return step
        }
        return .welcome
    }

    private var stepTitle: String {
        switch step {
        case .welcome: return "欢迎使用静译"
        case .recoveredCredentials: return "发现旧凭证"
        case .xunfei: return "讯飞凭证与测试"
        case .llm: return "AI 回答服务"
        case .knowledge: return "备课资料"
        case .displayAndRules: return "显示与规则确认"
        case .permissionsAndReady: return "授权与全屏准备"
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                if let notice = model.setupNotice {
                    Section {
                        Text(notice)
                            .foregroundStyle(.secondary)
                    }
                }
                stepContent
            }
            .scrollContentBackground(.hidden)
            .background(DisplayStyle.paper.ignoresSafeArea())
            .navigationTitle(stepTitle)
            .safeAreaInset(edge: .bottom) {
                bottomBar
            }
        }
    }

    @ViewBuilder
    private var stepContent: some View {
        switch step {
        case .welcome:
            Section("欢迎使用静译") {
                Text("静译只通过麦克风收音，不发声；英文声音来自另一台设备（教室音响、电脑、手机或现场老师）。")
                Text("首次使用需要授权麦克风，并填写讯飞同声传译与 AI 回答服务配置。")
                Text("设置完成后，以后每次打开 App 都会直接进入全屏字幕舞台并自动开始。")
                    .foregroundStyle(.secondary)
            }
        case .recoveredCredentials:
            Section("发现旧凭证") {
                Text("发现本机钥匙串里有之前保存的凭证")
                Text("请选择是否继续使用这些凭证，或清除后重新填写。")
                    .foregroundStyle(.secondary)
                Button("使用这些凭证继续") {
                    model.useResidualCredentials()
                }
                Button("清除旧凭证并重新填写") {
                    model.clearResidualCredentials()
                }
            }
        case .xunfei:
            XunfeiCredentialsFormSection(model: model, allowsMicrophonePrompt: true)
        case .llm:
            LLMConfigurationFormSection(model: model)
        case .knowledge:
            Section("备课资料") {
                Text("已启用 \(model.knowledgeStore.enabledQACount) 条问答 · \(model.knowledgeStore.enabledNoteCount) 段笔记")
                Text(model.knowledgeStore.indexStatusText)
                    .foregroundStyle(.secondary)
                Text("留空时所有回答都会是 AI 综合回答。")
                    .foregroundStyle(.secondary)
                NavigationLink("打开备课资料管理") {
                    KnowledgeBaseView(store: model.knowledgeStore, embedded: true)
                }
            }
        case .displayAndRules:
            Section("默认规则") {
                Text("停顿 2.2 秒成段；最长 25 秒或 900 字符强制成段；问句立即回答；备课优先。")
                Text("可在下一步确认前调整规则或显示字号。")
                    .foregroundStyle(.secondary)
            }
            AutoAnswerRulesSection(model: model)
            Section("显示设置") {
                NavigationLink("打开显示设置") {
                    DisplaySettingsView(store: model.displaySettings, embedded: true)
                }
            }
        case .permissionsAndReady:
            Section("麦克风权限") {
                Text(permissionStatusText)
                if model.microphoneStatus != .granted {
                    Button("授权麦克风") {
                        Task { await model.requestMicrophonePermission() }
                    }
                }
                if model.microphoneStatus == .denied {
                    Button("去系统设置") {
                        if let url = URL(string: SystemSettingsURL.settingsURLString) {
                            openURL(url)
                        }
                    }
                }
            }
            Section("全屏准备") {
                Text("建议打开「专注模式」并开启「引导式访问」锁定静译。打开引导式访问：设置 → 辅助功能 → 引导式访问。在静译中连按三次侧边按钮开始/结束。需要时可在引导式访问里关闭触控。")
                Text("系统通知横幅和辅助触控无法被 App 隐藏；锁屏、切到其他 App 或设备重启后，再次打开静译会自动运行。")
                    .foregroundStyle(.secondary)
                NavigationLink("预览全屏字幕画面") {
                    StagePreviewView(displaySettings: model.displaySettings)
                }
            }
        }
    }

    private var permissionStatusText: String {
        switch model.microphoneStatus {
        case .undetermined:
            return "麦克风权限：未授权"
        case .granted:
            return "麦克风权限：已授权"
        case .denied:
            return "麦克风权限：已拒绝，请到系统设置中允许静译使用麦克风"
        }
    }

    @ViewBuilder
    private var bottomBar: some View {
        HStack {
            if step != .welcome && step != .recoveredCredentials {
                Button("上一步") {
                    model.goBackSetup()
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            Spacer()
            switch step {
            case .welcome:
                Button("开始设置") {
                    Task { await model.advanceSetup() }
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            case .recoveredCredentials:
                EmptyView()
            case .permissionsAndReady:
                Button("开始全自动字幕") {
                    Task { await model.advanceSetup() }
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                .disabled(!model.canAdvanceSetup)
            default:
                Button("下一步") {
                    Task { await model.advanceSetup() }
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                .disabled(!model.canAdvanceSetup)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(DisplayStyle.paper)
    }
}
