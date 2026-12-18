import KshiftCore
import SwiftUI

private enum SidebarSelection: Hashable {
    case viewMode(PlannerViewMode)
}

struct SidebarView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var workspace: WorkspaceModel
    let project: ProjectSummary?
    @State private var isShowingSettings = false

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 2) {
                WorkspaceSwitcherButton(workspace: workspace, style: .sidebar)
                ProjectSwitcherButton(workspace: workspace, project: project)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider()

            List(selection: sidebarSelectionBinding) {
                Section("规划视图") {
                    ForEach(PlannerViewMode.allCases) { mode in
                        HStack {
                            Label(mode.title, systemImage: mode.symbol)
                            Spacer()
                            if model.viewMode == mode {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.tint)
                            }
                        }
                        .contentShape(Rectangle())
                        .tag(SidebarSelection.viewMode(mode))
                        .accessibilityIdentifier("sidebar-view-mode-\(mode.rawValue)")
                    }
                }

                Section("团队") {
                    ForEach(model.people) { person in
                        HStack(spacing: 10) {
                            PersonAvatar(person: person, size: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(person.name)
                                Text(person.id == model.client.actorID ? "当前用户 · \(person.role.title)" : person.role.title)
                                    .font(.caption2)
                                    .foregroundStyle(.primary)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }

                Section {
                    TimelineSummary(model: model)
                }
            }
            .listStyle(.sidebar)
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                if let actor = model.currentActor {
                    PersonAvatar(person: actor, size: 30)
                    Text(actor.name)
                        .font(.callout.weight(.medium))
                }
                Spacer()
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
            .padding(12)
        }
    }

    private var sidebarSelectionBinding: Binding<SidebarSelection?> {
        Binding(
            get: { .viewMode(model.viewMode) },
            set: { selection in
                if case let .viewMode(mode) = selection {
                    model.viewMode = mode
                }
            }
        )
    }
}

struct TimelineSummary: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("当前快照", systemImage: "clock.arrow.circlepath")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack {
                Text("Revision")
                Spacer()
                Text(String(model.snapshot?.project.revision ?? 0))
                    .monospacedDigit()
            }
            .font(.caption)
            HStack {
                Text("今日完成")
                Spacer()
                Text("\(model.completedToday)/\(model.selectedDateTasks.count)")
                    .monospacedDigit()
            }
            .font(.caption)
            ProgressView(
                value: Double(model.completedToday),
                total: Double(max(model.selectedDateTasks.count, 1))
            )
            .tint(.green)
            .accessibilityLabel("今日任务完成进度")
            .accessibilityValue("\(model.completedToday) 项已完成，共 \(model.selectedDateTasks.count) 项")
        }
        .padding(.vertical, 4)
    }
}

struct PersonAvatar: View {
    let person: Person
    var size: CGFloat = 32

    var body: some View {
        Image(systemName: "person.fill")
            .font(.caption.weight(.bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background {
                Circle()
                    .fill(Color(hex: person.colorHex))
                    .overlay {
                        Circle().fill(.black.opacity(0.28))
                    }
            }
            .accessibilityHidden(true)
    }
}
