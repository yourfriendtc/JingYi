import SwiftUI

@MainActor
struct LLMSettingsView: View {
    let model: AppModel

    var body: some View {
        Form {
            LLMConfigurationFormSection(model: model)
            Section {
                Button("保存 AI 配置") {
                    do {
                        try model.saveLLMConfiguration()
                        model.setSettingsNotice("已保存 AI 配置")
                    } catch {
                        model.setSettingsNotice((error as? LocalizedError)?.errorDescription ?? "保存失败")
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(DisplayStyle.paper.ignoresSafeArea())
        .navigationTitle("AI 回答设置")
    }
}
