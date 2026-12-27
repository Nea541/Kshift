import KshiftCore
import SwiftUI

struct SettingsGearButton: View {
    @ObservedObject var workspace: WorkspaceModel
    @ObservedObject private var updateController: KshiftUpdateController

    init(workspace: WorkspaceModel) {
        self.workspace = workspace
        _updateController = ObservedObject(wrappedValue: workspace.updateController)
    }

    var body: some View {
        Button {
            workspace.openUtilityTab(.settings)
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
    }

    private var accessibilityLabel: String {
        if updateController.automaticInstallScheduled {
            return "设置，更新将在退出或 60 秒无窗口后自动安装"
        }
        if case let .downloading(candidate, progress) = updateController.state {
            if let percent = progress.percent {
                return "设置，正在后台下载 \(candidate.version.description) \(percent)%"
            }
            return "设置，正在后台下载 \(candidate.version.description)"
        }
        if updateController.state.hasUpdateNotice {
            return "设置，有可用更新"
        }
        return "设置"
    }
}

struct PersonalProfileSettingsButton: View {
    @ObservedObject var workspace: WorkspaceModel
    let actor: Person?
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false

    private var profileName: String {
        actor?.name ?? "当前用户"
    }

    var body: some View {
        Button {
            workspace.openUtilityTab(.settings)
        } label: {
            HStack(spacing: 10) {
                if let actor {
                    PersonAvatar(person: actor, size: 30)
                } else {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(profileName)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text("个人设置")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Image(systemName: "gearshape.fill")
                    .font(.callout)
                    .foregroundStyle(isHovering ? Color.primary : Color.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
            .background(
                Color.primary.opacity(isHovering ? (colorScheme == .dark ? 0.08 : 0.045) : 0),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help("个人设置")
        .accessibilityLabel("个人设置")
        .accessibilityValue(profileName)
        .accessibilityIdentifier("settings-button")
    }
}
