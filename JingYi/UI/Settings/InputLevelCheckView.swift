import SwiftUI

/// 设置首页「输入电平检查」区块：约 5 秒本地电平统计，不连接讯飞、不调用 LLM、不保存或播放音频。
@MainActor
struct InputLevelCheckView: View {
    let model: AppModel

    private var isRunning: Bool {
        model.inputLevelCheckState.isRunning
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(isRunning ? "停止检测" : "开始检测输入电平") {
                if isRunning {
                    model.stopInputLevelCheck()
                } else {
                    model.startInputLevelCheck()
                }
            }
            .accessibilityLabel(isRunning ? "停止检测输入电平" : "开始检测输入电平")
            .accessibilityHint("采集约 5 秒麦克风输入，只显示电平统计，不保存或播放音频")

            if isRunning {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("正在检测…约 5 秒后自动停止")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("正在检测输入电平，约 5 秒后自动停止")
            }

            if let metrics = model.inputLevelCheckState.metrics {
                metricsView(metrics)
            }

            if case .failed(let message) = model.inputLevelCheckState {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("输入电平检测失败：\(message)")
            }

            Text("正常说话时音量条应在绿色且不频繁变红即可。线路输入一般 1.0×–1.5×，手机麦克风约 2.0×。检测约 5 秒自动停止；只统计电平，不连接讯飞、不调用 AI，也不保存或播放音频。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func metricsView(_ metrics: InputLevelMetrics) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            levelBar(metrics)
            HStack(spacing: 12) {
                Text("RMS \(metrics.rmsText)")
                    .font(.subheadline)
                    .monospacedDigit()
                    .accessibilityLabel("RMS 电平 \(metrics.rmsText)")
                Spacer(minLength: 0)
                Text("峰值 \(metrics.peakText)")
                    .font(.subheadline)
                    .monospacedDigit()
                    .accessibilityLabel("峰值 \(metrics.peakText)")
            }
            Text("削波比例 \(metrics.clippingRatioText)")
                .font(.subheadline)
                .monospacedDigit()
                .accessibilityLabel("削波比例 \(metrics.clippingRatioText)")

            if isRunning && metrics.sampleCount == 0 {
                Text("正在检测，请正常说话…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Text("状态：\(metrics.classification.title)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(statusColor(for: metrics))
                    .accessibilityLabel("输入电平状态：\(metrics.classification.title)")
                Text(metrics.classification.suggestion)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("建议：\(metrics.classification.suggestion)")
            }
        }
    }

    private func levelBar(_ metrics: InputLevelMetrics) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(DisplayStyle.ink.opacity(0.10))
                Capsule()
                    .fill(metrics.isClipping ? Color.red : Color.green)
                    .frame(width: max(0, geometry.size.width * CGFloat(metrics.levelFraction)))
            }
        }
        .frame(height: 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("输入电平音量条")
        .accessibilityValue("\(metrics.classification.title)，\(Int((metrics.levelFraction * 100).rounded()))%")
    }

    private func statusColor(for metrics: InputLevelMetrics) -> Color {
        switch metrics.classification {
        case .tooQuiet:
            return .secondary
        case .good:
            return .green
        case .tooLoud:
            return .red
        }
    }
}
