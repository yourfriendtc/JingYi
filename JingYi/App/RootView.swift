import SwiftUI

/// M0 占位根视图。M1 起替换为 AppModel 驱动的 setup / runtime 双根视图。
struct RootView: View {
    var body: some View {
        Color(red: 0xF6 / 255.0, green: 0xF2 / 255.0, blue: 0xE9 / 255.0)
            .ignoresSafeArea()
            .overlay {
                Text("静译")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(Color(red: 0x15 / 255.0, green: 0x23 / 255.0, blue: 0x1D / 255.0))
            }
            .statusBarHidden(true)
    }
}
