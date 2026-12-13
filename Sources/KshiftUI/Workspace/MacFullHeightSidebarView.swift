import KshiftCore
import SwiftUI

struct MacFullHeightSidebarView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var workspace: WorkspaceModel
    let project: ProjectSummary?
    var workflowEntryTitle: String?
    var onOpenWorkflow: (() -> Void)?
    var onOpenPlanDepth: (() -> Void)?
    var onOpenProjectAudit: (() -> Void)?
    @State private var isShowingSettings = false

    var body: some View {
        VStack(spacing: 0) {
            ProjectSwitcherButton(workspace: workspace, project: project)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)

            Divider()
                .opacity(0.55)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    fixedNavigationSection
                    if !favoriteItems.isEmpty {
                        sidebarDivider
                        favoritesSection
                    }
                    sidebarDivider
                    TimelineSummaryCard(model: model)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 10)
            }
            .scrollIndicators(.never)

            Divider()
                .opacity(0.55)

            profileRow
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mac-full-height-sidebar")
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

    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            SidebarSectionTitle("收藏")

            ForEach(favoriteItems) { item in
                SidebarNavigationItem(
                    title: item.title,
                    symbol: item.symbol,
                    count: nil,
                    isSelected: false,
                    keyboardShortcut: item.keyboardShortcut,
                    action: item.action
                )
                .accessibilityIdentifier(item.identifier)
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

            Button {
                isShowingSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(KshiftCompactGlassButtonStyle())
            .help("设置")
            .accessibilityLabel("设置")
            .accessibilityIdentifier("settings-button")
            .sheet(isPresented: $isShowingSettings) {
                KshiftAppSettingsView(model: model)
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 54)
    }

    private var sidebarDivider: some View {
        Divider()
            .opacity(0.45)
            .padding(.horizontal, 4)
    }

    private var favoriteItems: [SidebarFavoriteItem] {
        var items: [SidebarFavoriteItem] = []
        if model.viewMode != .peopleSchedule, let onOpenPlanDepth {
            items.append(
                SidebarFavoriteItem(
                    title: "计划深度",
                    symbol: "chart.bar.doc.horizontal",
                    identifier: "sidebar-plan-depth",
                    action: onOpenPlanDepth
                )
            )
        }
        if let onOpenProjectAudit {
            items.append(
                SidebarFavoriteItem(
                    title: "项目审计",
                    symbol: "clock.arrow.circlepath",
                    identifier: "project-audit",
                    action: onOpenProjectAudit
                )
            )
        }
        if let workflowEntryTitle, let onOpenWorkflow {
            items.append(
                SidebarFavoriteItem(
                    title: workflowEntryTitle,
                    symbol: "point.3.connected.trianglepath.dotted",
                    identifier: "sidebar-workflow",
                    keyboardShortcut: KeyboardShortcut("w", modifiers: [.command, .option]),
                    action: onOpenWorkflow
                )
            )
        }
        return items
    }
}

private struct SidebarFavoriteItem: Identifiable {
    let title: String
    let symbol: String
    let identifier: String
    var keyboardShortcut: KeyboardShortcut? = nil
    let action: () -> Void

    var id: String { identifier }
}

private struct SidebarSectionTitle: View {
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

private struct SidebarNavigationItem: View {
    let title: String
    let symbol: String
    let count: Int?
    let isSelected: Bool
    var keyboardShortcut: KeyboardShortcut? = nil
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
        .modifier(OptionalKeyboardShortcutModifier(shortcut: keyboardShortcut))
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct OptionalKeyboardShortcutModifier: ViewModifier {
    let shortcut: KeyboardShortcut?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let shortcut {
            content.keyboardShortcut(shortcut)
        } else {
            content
        }
    }
}

private struct TimelineSummaryCard: View {
    @ObservedObject var model: AppModel

    var body: some View {
        TimelineSummary(model: model)
            .padding(10)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(.separator.opacity(0.42), lineWidth: 0.5)
            }
    }
}
