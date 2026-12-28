import Foundation
import SwiftUI

@MainActor
struct XunfeiCredentialsFormSection: View {
    let model: AppModel
    let allowsMicrophonePrompt: Bool

    private func binding<T>(_ keyPath: ReferenceWritableKeyPath<AppModel, T>) -> Binding<T> {
        Binding(
            get: { model[keyPath: keyPath] },
            set: { model[keyPath: keyPath] = $0 }
        )
    }

    var body: some View {
        Section("讯飞同声传译") {
            TextField("AppID", text: binding(\.xunfeiAppId))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            SecureField("APIKey", text: binding(\.xunfeiAPIKey))
            SecureField("APISecret", text: binding(\.xunfeiAPISecret))
            Text("点测试连接后，请立即对麦克风用英文说一句话")
                .font(.footnote)
                .foregroundStyle(DisplayStyle.ink)
            Button("测试连接") {
                Task { await model.runXunfeiTest(requestMicrophone: allowsMicrophonePrompt) }
            }
            .disabled(model.xunfeiTestState == .testing)
            testStatus
        }
    }

    @ViewBuilder
    private var testStatus: some View {
        switch model.xunfeiTestDisplayState {
        case .idle:
            EmptyView()
        case .testing:
            Text("正在连接…")
                .font(.footnote)
                .foregroundStyle(.secondary)
        case .success(let message):
            Text(message.isEmpty ? "测试成功：已收到识别/翻译结果" : message)
                .font(.footnote)
                .foregroundStyle(DisplayStyle.ink)
        case .failure(let message):
            Text("失败：\(message)")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

@MainActor
struct LLMConfigurationFormSection: View {
    let model: AppModel

    private func binding<T>(_ keyPath: ReferenceWritableKeyPath<AppModel, T>) -> Binding<T> {
        Binding(
            get: { model[keyPath: keyPath] },
            set: { model[keyPath: keyPath] = $0 }
        )
    }

    var body: some View {
        Section("AI 回答服务（OpenAI 兼容）") {
            Picker("服务商预设", selection: Binding(
                get: { model.llmProviderPreset },
                set: { model.applyLLMProviderPreset($0) }
            )) {
                ForEach(LLMProviderPreset.allCases) { preset in
                    Text(preset.title).tag(preset)
                }
            }
            TextField("Base URL", text: binding(\.llmBaseURL))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            TextField("模型名", text: binding(\.llmModel))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            SecureField("API Key", text: binding(\.llmAPIKey))
            Text("默认 DeepSeek：Base URL https://api.deepseek.com，模型 deepseek-flash（可选 deepseek-v4-pro）。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button("测试连接") {
                Task { await model.runLLMTest() }
            }
            .disabled(model.llmTestState == .testing)
            testStatus
        }
    }

    @ViewBuilder
    private var testStatus: some View {
        switch model.llmTestDisplayState {
        case .idle:
            EmptyView()
        case .testing:
            Text("正在连接…")
                .font(.footnote)
                .foregroundStyle(.secondary)
        case .success(let message):
            Text(message.isEmpty ? "测试成功：已收到 AI 回复" : message)
                .font(.footnote)
                .foregroundStyle(DisplayStyle.ink)
        case .failure(let message):
            Text("失败：\(message)")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

@MainActor
struct AutoAnswerRulesSection: View {
    let model: AppModel

    private func update(_ mutate: (inout AutoAnswerPolicy) -> Void) {
        var policy = model.configStore.config.policy
        mutate(&policy)
        do {
            try model.updatePolicy(policy)
        } catch {
            model.setSettingsNotice((error as? LocalizedError)?.errorDescription ?? "保存规则失败")
        }
    }

    private var policy: AutoAnswerPolicy {
        model.configStore.config.policy
    }

    var body: some View {
        Section("自动回答规则") {
            Text("默认：停顿 2.2 秒成段、最长 25 秒或 900 字符强制成段；问句立即回答；备课优先。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Stepper(
                "停顿等待：\(String(format: "%.1f", policy.statementFlushDelay)) 秒",
                value: Binding(
                    get: { policy.statementFlushDelay },
                    set: { value in update { $0.statementFlushDelay = value } }
                ),
                in: 0.5...10,
                step: 0.1
            )
            Stepper(
                "最长成段：\(Int(policy.maxParagraphDuration)) 秒",
                value: Binding(
                    get: { policy.maxParagraphDuration },
                    set: { value in update { $0.maxParagraphDuration = value } }
                ),
                in: 5...120,
                step: 1
            )
            Stepper(
                "最大字符：\(policy.maxParagraphChars) 字符",
                value: Binding(
                    get: { policy.maxParagraphChars },
                    set: { value in update { $0.maxParagraphChars = value } }
                ),
                in: 200...3000,
                step: 50
            )
            Button("恢复默认规则") {
                update { $0 = AutoAnswerPolicy() }
            }
        }
    }
}
