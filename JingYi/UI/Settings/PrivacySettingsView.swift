import SwiftUI

@MainActor
struct PrivacySettingsView: View {
    let model: AppModel
    @State private var showClearKeysAlert = false

    var body: some View {
        Form {
            if let notice = model.settingsNotice {
                Section {
                    Text(notice)
                        .foregroundStyle(.secondary)
                }
            }
            Section("隐私说明") {
                Text("静译只在本机处理麦克风音频与备课资料；不会保存录音、不会播放声音。生成回答时，最多 top 8 候选片段会发送给配置的 AI 服务商；凭证只保存在本机钥匙串，不写入配置或日志。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section("数据") {
                Button("清空当前会话") {
                    model.resetCurrentSession()
                }
                Button("清除全部密钥", role: .destructive) {
                    showClearKeysAlert = true
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(DisplayStyle.paper.ignoresSafeArea())
        .navigationTitle("隐私与数据")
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
