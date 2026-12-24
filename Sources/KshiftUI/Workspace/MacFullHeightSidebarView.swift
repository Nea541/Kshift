import KshiftCore
import SwiftUI

struct MacFullHeightSidebarView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var workspace: WorkspaceModel

    var body: some View {
        VStack(spacing: 0) {
            WorkspaceSwitcherButton(workspace: workspace, style: .macSidebar)
                .padding(.horizontal, 8)
                .padding(.top, 4)

            Divider()
                .opacity(0.55)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if isPersonalWorkspace {
                        PersonalWorkspaceSidebarSections(
                            workspace: workspace,
                            selectedMode: model.viewMode
                        ) { mode in
                            model.viewMode = mode
                        }
                    } else {
                        fixedNavigationSection
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 10)
            }
            .scrollIndicators(.never)

            Divider()
                .opacity(0.55)

            if isPersonalWorkspace {
                PersonalProfileSettingsButton(
                    workspace: workspace,
                    actor: model.currentActor
                )
            } else {
                profileRow
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mac-full-height-sidebar")
    }

    private var isPersonalWorkspace: Bool {
        workspace.currentWorkspace?.kind == .personal
    }

    private var fixedNavigationSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            SidebarSectionTitle("固定导航")

            ForEach(PlannerViewMode.allCases) { mode in
                SidebarNavigationItem(
                    title: mode.title,
                    symbol: mode.symbol,
                    count: mode == .peopleSchedule ? model.people.count : nil,
                    isSelected: model.viewMode == mode
                ) {
                    model.viewMode = mode
                }
                .accessibilityIdentifier("sidebar-view-mode-\(mode.rawValue)")
            }

            SidebarSectionTitle("当前团队", isSubheading: true)

            VStack(spacing: 2) {
                ForEach(model.people) { person in
                    HStack(spacing: 9) {
                        PersonAvatar(person: person, size: 20)
                        Text(person.name)
                            .font(.callout)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .frame(minHeight: 30)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(person.name)，\(person.role.title)")
                }
            }
        }
    }

    private var profileRow: some View {
        HStack(spacing: 10) {
            if let actor = model.currentActor {
                PersonAvatar(person: actor, size: 30)
                Text(actor.name)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            SettingsGearButton(model: model)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 54)
    }
}

struct PersonalWorkspaceSidebarSections: View {
    @ObservedObject var workspace: WorkspaceModel
    let selectedMode: PlannerViewMode?
    let onSelectMode: (PlannerViewMode) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                SidebarSectionTitle("工作视图")

                ForEach(PlannerViewMode.allCases) { mode in
                    SidebarNavigationItem(
                        title: mode.title,
                        symbol: mode.symbol,
                        count: nil,
                        isSelected: selectedMode == mode
                    ) {
                        onSelectMode(mode)
                    }
                    .accessibilityIdentifier("sidebar-view-mode-\(mode.rawValue)")
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                SidebarSectionTitle("项目", isSubheading: true)

                if workspace.personalAccessibleProjects.isEmpty {
                    Text("还没有可访问的项目")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .accessibilityIdentifier("personal-projects-empty")
                } else {
                    ForEach(workspace.personalAccessibleProjects) { project in
                        PersonalWorkspaceProjectRow(
                            project: project,
                            isSelected: workspace.activeTab?.projectID == project.id
                        ) {
                            Swift.Task {
                                await workspace.openProject(project, behavior: .currentTab)
                            }
                        }
                    }
                }

                Button {
                    if let launcher = workspace.tabs.first(where: { $0.state == .launcher }) {
                        Swift.Task { await workspace.activateTab(launcher.id) }
                    } else {
                        workspace.openLauncherInNewTab()
                    }
                } label: {
                    Label("打开项目启动器…", systemImage: "rectangle.stack.badge.plus")
                        .font(.callout)
                        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                        .padding(.horizontal, 10)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("打开项目启动器")
                .accessibilityIdentifier("personal-project-launcher")
            }
        }
    }
}

private struct PersonalWorkspaceProjectRow: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false

    let project: ProjectSummary
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 20, height: 20)
                    .foregroundStyle(isSelected ? Color.accentColor : Color(hex: project.colorHex))

                Text(project.name)
                    .font(.callout.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .contentShape(Capsule(style: .continuous))
            .background {
                if isSelected || isHovering {
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(rowFillOpacity))
                }
            }
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(project.name)
        .accessibilityLabel(project.name)
        .accessibilityValue(isSelected ? "已选择" : "未选择")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("personal-project-\(project.id)")
    }

    private var rowFillOpacity: Double {
        if isSelected {
            return colorScheme == .dark ? 0.13 : 0.075
        }
        return colorScheme == .dark ? 0.07 : 0.04
    }
}

struct SidebarSectionTitle: View {
    let title: String
    var isSubheading = false

    init(_ title: String, isSubheading: Bool = false) {
        self.title = title
        self.isSubheading = isSubheading
    }

    var body: some View {
        Text(title)
            .font(.system(size: isSubheading ? 9.5 : 10.5, weight: .semibold))
            .foregroundStyle(.secondary)
            .textCase(nil)
            .padding(.horizontal, 10)
            .padding(.top, isSubheading ? 8 : 6)
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }
}

struct SidebarNavigationItem: View {
    let title: String
    let symbol: String
    let count: Int?
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 20, height: 20)
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)

                Text(title)
                    .font(.callout.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if let count {
                    Text(String(count))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .contentShape(Capsule(style: .continuous))
            .background {
                if isSelected {
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.13 : 0.075))
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
