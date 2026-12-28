import SwiftUI

@MainActor
struct AutoAnswerRulesView: View {
    let model: AppModel

    var body: some View {
        Form {
            AutoAnswerRulesSection(model: model)
        }
        .scrollContentBackground(.hidden)
        .background(DisplayStyle.paper.ignoresSafeArea())
        .navigationTitle("自动回答规则")
    }
}
