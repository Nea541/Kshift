import SwiftUI

struct SettingsGearButton: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var updateController: KshiftUpdateController
    @State private var isShowingSettings = false

    init(model: AppModel) {
        self.model = model
        _updateController = ObservedObject(wrappedValue: model.updateController)
    }

    var body: some View {
        Button {
            isShowingSettings = true
        } label: {
            Image(systemName: "gearshape.fill")
                .frame(width: 30, height: 30)
                .overlay(alignment: .topTrailing) {
                    if updateController.state.hasUpdateNotice {
                        Circle()
                            .fill(.tint)
                            .frame(width: 8, height: 8)
                            .offset(x: 3, y: -2)
                            .accessibilityHidden(true)
                    }
                }
        }
        .buttonStyle(KshiftCompactGlassButtonStyle())
        .help(accessibilityLabel)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier("settings-button")
        .sheet(isPresented: $isShowingSettings) {
            KshiftAppSettingsView(model: model)
        }
    }

    private var accessibilityLabel: String {
        if updateController.automaticInstallScheduled {
            return "设置，更新将在退出后安装"
        }
        if updateController.state.hasUpdateNotice {
            return "设置，有可用更新"
        }
        return "设置"
    }
}
