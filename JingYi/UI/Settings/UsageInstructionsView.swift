import SwiftUI

@MainActor
struct UsageInstructionsView: View {
    var body: some View {
        Form {
            Section("退出字幕与进入设置") {
                Text("运行态右上角始终显示低对比度「退出字幕」按钮；点击后确认「暂停字幕并进入设置？」，选择「退出并进入设置」即可暂停麦克风、断开讯飞并进入设置。")
                Text("备用入口：四指长按屏幕任意位置约 2.5 秒，也会弹出同一确认遮罩。")
                    .foregroundStyle(.secondary)
                Text("「退出程序」会先停止麦克风与讯飞/AI 任务、恢复自动锁屏，再终止 App 进程；该自行退出方式仅适合个人侧载使用，不适合 App Store 上架。")
                    .foregroundStyle(.secondary)
            }
            Section("引导式访问与专注模式") {
                Text("建议打开「专注模式」并开启「引导式访问」锁定静译。打开引导式访问：设置 → 辅助功能 → 引导式访问。在静译中连按三次侧边按钮开始/结束。需要时可在引导式访问里关闭触控。")
                Text("系统通知横幅和辅助触控无法被 App 隐藏；开启专注模式可减少打扰。")
                    .foregroundStyle(.secondary)
            }
            Section("已知限制") {
                Text("锁屏、切到其他 App 或设备重启后，App 无法自行回到前台；再次打开静译后会自动运行。")
                Text("不申请后台音频，不做后台常驻录音；切后台会暂停字幕与回答，回前台自动恢复。")
                Text("删除 App 后钥匙串可能保留旧凭证；App 不会自动清空，可在设置页使用「清除全部密钥」。")
            }
        }
        .scrollContentBackground(.hidden)
        .background(DisplayStyle.paper.ignoresSafeArea())
        .navigationTitle("使用说明")
    }
}
