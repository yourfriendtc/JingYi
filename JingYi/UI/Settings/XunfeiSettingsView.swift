import SwiftUI

@MainActor
struct XunfeiSettingsView: View {
    let model: AppModel

    var body: some View {
        Form {
            XunfeiCredentialsFormSection(model: model, allowsMicrophonePrompt: false)
            Section {
                Button("保存讯飞凭证") {
                    do {
                        try model.saveXunfeiCredentials()
                        model.setSettingsNotice("已保存讯飞凭证")
                    } catch {
                        model.setSettingsNotice((error as? LocalizedError)?.errorDescription ?? "保存失败")
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(DisplayStyle.paper.ignoresSafeArea())
        .navigationTitle("讯飞同传设置")
    }
}
