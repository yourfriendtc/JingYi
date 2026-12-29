import SwiftUI

/// 设置页「显示设置」：字幕文字大小的唯一控件入口；运行态字幕舞台不得出现任何字号控件。
/// M5 设置首页可直接挂载本页；当前 DEBUG 通过 `RootView` 启动参数 `-showDisplaySettings` 进入。
@MainActor
struct DisplaySettingsView: View {
    let store: DisplaySettingsStore
    var embedded: Bool = false

    private var scaleBinding: Binding<Double> {
        Binding(
            get: { store.fontScale },
            set: { store.setFontScale($0) }
        )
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
                Section("字幕文字大小") {
                    HStack {
                        Text("当前缩放")
                            .font(DisplayStyle.font(for: .status, scale: store.fontScale))
                        Spacer()
                        Text(DisplayStyle.percentageText(for: store.fontScale))
                            .font(DisplayStyle.font(for: .status, scale: store.fontScale))
                            .monospacedDigit()
                    }
                    Slider(value: scaleBinding, in: DisplayStyle.fontScaleRange, step: DisplayStyle.fontScaleStep)
                        .accessibilityLabel("字幕文字大小")
                        .accessibilityValue(DisplayStyle.percentageText(for: store.fontScale))
                    Button("恢复标准字号") {
                        store.resetToDefault()
                    }
                }

                Section("快捷档位") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 10)], alignment: .leading, spacing: 10) {
                        ForEach(DisplayStyle.fontPresets) { preset in
                            Button("\(preset.title) \(preset.scaleText)") {
                                store.setFontScale(preset.scale)
                            }
                            .buttonStyle(.bordered)
                            .tint(DisplayStyle.ink.opacity(store.fontScale == preset.scale ? 1.0 : 0.55))
                            .fontWeight(store.fontScale == preset.scale ? .semibold : .regular)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("四类文字实时预览") {
                    previewRow(
                        role: .englishCaption,
                        title: "英文原文（基准 30pt）",
                        sample: "Why does sleep matter for memory?"
                    )
                    previewRow(
                        role: .chineseCaption,
                        title: "中文翻译（基准 32pt）",
                        sample: "为什么睡眠对记忆很重要？"
                    )
                    previewRow(
                        role: .chineseAnswer,
                        title: "中文回答（基准 26pt）",
                        sample: "睡眠帮助大脑巩固记忆，并稳定情绪。"
                    )
                    previewRow(
                        role: .englishAnswer,
                        title: "English answer（基准 25pt）",
                        sample: "Sleep helps the brain consolidate memory and stabilize mood."
                    )
                    labelPreview
                }
            }
            .scrollContentBackground(.hidden)
            .background(DisplayStyle.paper.ignoresSafeArea())
            .navigationTitle("显示设置")
    }

    private func previewRow(role: DisplayTextRole, title: String, sample: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(DisplayStyle.font(for: .status, scale: store.fontScale))
                .foregroundStyle(DisplayStyle.ink.opacity(0.55))
            Text(sample)
                .font(DisplayStyle.font(for: role, scale: store.fontScale))
                .foregroundStyle(DisplayStyle.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
        }
        .padding(.vertical, 4)
    }

    private var labelPreview: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("标签 / 状态（不低于 15pt）")
                .font(DisplayStyle.font(for: .status, scale: store.fontScale))
                .foregroundStyle(DisplayStyle.ink.opacity(0.55))
            HStack(spacing: 16) {
                Text("演示模式")
                    .font(DisplayStyle.font(for: .label, scale: store.fontScale))
                    .foregroundStyle(DisplayStyle.ink.opacity(0.72))
                Text("正在聆听…")
                    .font(DisplayStyle.font(for: .status, scale: store.fontScale))
                    .foregroundStyle(DisplayStyle.ink.opacity(0.55))
            }
        }
        .padding(.vertical, 4)
    }
}
