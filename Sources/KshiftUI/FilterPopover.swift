import KshiftCore
import SwiftUI

struct FilterPopover: View {
    @ObservedObject var model: AppModel
    let adaptsToSheet: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private let contentWidth: CGFloat = 300

    init(model: AppModel, adaptsToSheet: Bool = false) {
        _model = ObservedObject(wrappedValue: model)
        self.adaptsToSheet = adaptsToSheet
    }

    private var chipHeight: CGFloat {
        dynamicTypeSize.isAccessibilitySize ? 44 : 34
    }

    private var controlCornerRadius: CGFloat {
        dynamicTypeSize.isAccessibilitySize ? 10 : 8
    }

    var body: some View {
        Group {
            if adaptsToSheet {
                MobileUtilityPage(
                    title: "筛选与排序", isMac: model.platformCapabilities.platform == .macOS,
                    leading: MobileBarAction(
                        title: "重置", identifier: "reset-filters", disabled: !hasActiveConditions
                    ) { resetFilters() },
                    trailing: MobileBarAction(title: "完成", identifier: "close-filter-popover") { dismiss() }
                ) {
                    mobileFilterForm
                }
            } else {
                VStack(spacing: 0) {
                    header
                    Divider()
                    content
                    Divider()
                    footer
                }
                .frame(width: contentWidth, height: 580)
                .background(popoverBackground)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("filter-popover")
    }

    private var mobileFilterForm: some View {
        Form {
            Section {
                Picker("排序", selection: $model.sortOption) {
                    ForEach(TaskSortOption.allCases) { option in
                        Text(option.title).tag(option)
                            .accessibilityIdentifier("filter-sort-\(option.rawValue)")
                    }
                }
                .pickerStyle(.menu)
                .frame(minHeight: 44)
                .accessibilityIdentifier("mobile-filter-sort")
            } header: {
                Text("\(model.filteredTasks.count) 项匹配 · \(activeFilterCount) 个筛选条件")
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("mobile-filter-summary")
            } footer: {
                if !model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("正在筛选“\(model.searchText)”的搜索结果。重置会保留搜索词。")
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("mobile-filter-search-context")
                } else if model.filteredTasks.isEmpty && model.filter.isActive {
                    Text("没有匹配的任务。取消部分条件，或轻点“重置”查看全部。")
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("mobile-filter-no-matches")
                }
            }
            mobileGroup("负责人", selection: $model.filter.assigneeIDs, identifier: "assignees") {
                ForEach(model.people) { person in
                    mobileOption(person.name, selection: assigneeBinding(person.id))
                        .accessibilityIdentifier("filter-assignee-\(person.id)")
                }
                mobileOption("未分配", selection: assigneeBinding("unassigned"))
                    .accessibilityIdentifier("filter-assignee-unassigned")
            }
            mobileGroup("状态", selection: $model.filter.statuses, identifier: "statuses") {
                ForEach(TaskStatus.allCases) { status in
                    mobileOption(status.title, selection: statusBinding(status))
                        .accessibilityIdentifier("filter-status-\(status.rawValue)")
                }
            }
            mobileGroup("优先级", selection: $model.filter.priorities, identifier: "priorities") {
                ForEach(priorityOrder) { priority in
                    mobileOption("\(priority.code) \(priority.title)", selection: priorityBinding(priority))
                        .accessibilityIdentifier("filter-priority-\(priority.rawValue)")
                }
            }
            if !model.availableTags.isEmpty {
                mobileGroup("标签", selection: $model.filter.tags, identifier: "tags") {
                    ForEach(model.availableTags, id: \.self) { tag in
                        mobileOption("#\(tag)", selection: tagBinding(tag))
                            .accessibilityIdentifier("filter-tag-\(tag)")
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func mobileGroup<Value: Hashable, Options: View>(
        _ title: String,
        selection: Binding<Set<Value>>,
        identifier: String,
        @ViewBuilder options: () -> Options
    ) -> some View {
        Section {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: dynamicTypeSize.isAccessibilitySize ? 1 : 2),
                alignment: .leading, spacing: 4
            ) {
                options()
            }
        } header: {
            HStack(spacing: 8) {
                Text(title)
                    .fixedSize(horizontal: false, vertical: true)
                if !selection.wrappedValue.isEmpty {
                    Text("\(selection.wrappedValue.count)")
                        .monospacedDigit()
                        .accessibilityLabel("已选择 \(selection.wrappedValue.count) 项")
                    Spacer(minLength: 4)
                    Button {
                        selection.wrappedValue = []
                    } label: {
                        Text("清除")
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                    .accessibilityLabel("清除\(title)筛选")
                    .accessibilityIdentifier("mobile-filter-clear-\(identifier)")
                }
            }
            .frame(minHeight: 44)
        }
    }

    private func mobileOption(_ title: String, selection: Binding<Bool>) -> some View {
        Button {
            selection.wrappedValue.toggle()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: selection.wrappedValue ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selection.wrappedValue ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
                Text(title)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(selection.wrappedValue ? "已选择" : "未选择")
        .accessibilityAddTraits(selection.wrappedValue ? .isSelected : [])
    }

    @ViewBuilder
    private var popoverBackground: some View {
        if reduceTransparency {
            Color.primary.opacity(0.02)
        } else {
            Rectangle().fill(.regularMaterial)
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("筛选与排序")
                    .font(.headline.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)

                Text(activeFilterCount == 0 ? "未启用筛选" : "已启用 \(activeFilterCount) 个条件")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Button {
                resetFilters()
            } label: {
                Text("重置")
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 26, minHeight: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(!hasActiveConditions)
            .accessibilityIdentifier("reset-filters")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                peopleSection
                statusSection
                prioritySection

                if !model.availableTags.isEmpty {
                    tagsSection
                }

                sortSection
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 16)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var peopleSection: some View {
        filterSection(
            "负责人",
            systemImage: "person.2",
            selectedCount: model.filter.assigneeIDs.count
        ) {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 112), spacing: 8)],
                spacing: 8
            ) {
                ForEach(model.people) { person in
                    filterChip(
                        title: person.name,
                        systemImage: nil,
                        isSelected: model.filter.assigneeIDs.contains(person.id),
                        tint: .accentColor
                    ) {
                        PersonAvatar(person: person, size: 20)
                    } action: {
                        toggle(binding: assigneeBinding(person.id))
                    }
                    .accessibilityIdentifier("filter-assignee-\(person.id)")
                }

                filterChip(
                    title: "未分配",
                    systemImage: "person.crop.circle.badge.questionmark",
                    isSelected: model.filter.assigneeIDs.contains("unassigned"),
                    tint: .accentColor
                ) {
                    EmptyView()
                } action: {
                    toggle(binding: assigneeBinding("unassigned"))
                }
                .accessibilityIdentifier("filter-assignee-unassigned")
            }
        }
    }

    private var statusSection: some View {
        filterSection(
            "状态",
            systemImage: "circle.dashed",
            selectedCount: model.filter.statuses.count
        ) {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4),
                spacing: 6
            ) {
                ForEach(TaskStatus.allCases) { status in
                    compactChip(
                        title: status.title,
                        systemImage: status.symbol,
                        isSelected: model.filter.statuses.contains(status),
                        tint: status.tint
                    ) {
                        statusBinding(status).wrappedValue.toggle()
                    }
                    .accessibilityIdentifier("filter-status-\(status.rawValue)")
                }
            }
        }
    }

    private var prioritySection: some View {
        filterSection(
            "优先级",
            systemImage: "flag",
            selectedCount: model.filter.priorities.count
        ) {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4),
                spacing: 6
            ) {
                ForEach(priorityOrder, id: \.self) { priority in
                    compactChip(
                        title: priority.code,
                        systemImage: nil,
                        isSelected: model.filter.priorities.contains(priority),
                        tint: priority.tint
                    ) {
                        priorityBinding(priority).wrappedValue.toggle()
                    }
                    .accessibilityLabel("\(priority.code) \(priority.title)")
                    .accessibilityIdentifier("filter-priority-\(priority.rawValue)")
                }
            }
        }
    }

    private var tagsSection: some View {
        filterSection(
            "标签",
            systemImage: "tag",
            selectedCount: model.filter.tags.count
        ) {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 82), spacing: 6)],
                spacing: 6
            ) {
                ForEach(model.availableTags, id: \.self) { tag in
                    compactChip(
                        title: "#\(tag)",
                        systemImage: nil,
                        isSelected: model.filter.tags.contains(tag),
                        tint: .accentColor
                    ) {
                        tagBinding(tag).wrappedValue.toggle()
                    }
                    .accessibilityIdentifier("filter-tag-\(tag)")
                }
            }
        }
    }

    private var sortSection: some View {
        filterSection(
            "排序",
            systemImage: "arrow.up.arrow.down",
            selectedCount: model.sortOption == .manual ? 0 : 1
        ) {
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                spacing: 8
            ) {
                ForEach(TaskSortOption.allCases) { option in
                    compactChip(
                        title: option.title,
                        systemImage: option == model.sortOption ? "checkmark" : nil,
                        isSelected: option == model.sortOption,
                        tint: .accentColor
                    ) {
                        model.sortOption = option
                    }
                    .accessibilityIdentifier("filter-sort-\(option.rawValue)")
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Label("\(model.filteredTasks.count) 项匹配", systemImage: "checklist")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer(minLength: 8)

            Button {
                dismiss()
            } label: {
                Text("完成")
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("close-filter-popover")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private func filterSection<Content: View>(
        _ title: String,
        systemImage: String,
        selectedCount: Int,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label(title, systemImage: systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Spacer(minLength: 8)

                if selectedCount > 0 {
                    Text("\(selectedCount)")
                        .font(.caption2.monospacedDigit().weight(.bold))
                        .foregroundStyle(.tint)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.tint.opacity(0.10), in: Capsule())
                        .accessibilityLabel("已选择 \(selectedCount) 项")
                }
            }

            content()
        }
    }

    private func filterChip<Leading: View>(
        title: String,
        systemImage: String?,
        isSelected: Bool,
        tint: Color,
        @ViewBuilder leading: () -> Leading,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                leading()

                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isSelected ? tint : .secondary)
                        .accessibilityHidden(true)
                }

                Text(title)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)

                Spacer(minLength: 2)

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(tint)
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 9)
            .frame(maxWidth: .infinity, minHeight: chipHeight, alignment: .leading)
            .background(
                isSelected ? tint.opacity(colorScheme == .dark ? 0.24 : 0.14) : Color.primary.opacity(0.045),
                in: Capsule()
            )
            .overlay {
                Capsule()
                    .strokeBorder(
                        isSelected ? tint.opacity(0.72) : Color.primary.opacity(0.10),
                        lineWidth: isSelected ? 1.5 : 1
                    )
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(isSelected ? "已选择" : "未选择")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func compactChip(
        title: String,
        systemImage: String?,
        isSelected: Bool,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(isSelected ? tint : .secondary)
                        .accessibilityHidden(true)
                }

                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)

                if isSelected && systemImage == nil {
                    Image(systemName: "checkmark")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(tint)
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, minHeight: chipHeight)
            .padding(.horizontal, 5)
            .background(
                isSelected ? tint.opacity(colorScheme == .dark ? 0.24 : 0.14) : Color.primary.opacity(0.045),
                in: RoundedRectangle(cornerRadius: controlCornerRadius, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: controlCornerRadius, style: .continuous)
                    .strokeBorder(
                        isSelected ? tint.opacity(0.72) : Color.primary.opacity(0.10),
                        lineWidth: isSelected ? 1.5 : 1
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: controlCornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(isSelected ? "已选择" : "未选择")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var hasActiveConditions: Bool {
        model.filter.isActive || model.sortOption != .manual
    }

    private var activeFilterCount: Int {
        model.filter.assigneeIDs.count
            + model.filter.statuses.count
            + model.filter.priorities.count
            + model.filter.tags.count
    }

    private var priorityOrder: [TaskPriority] {
        [.urgent, .high, .medium, .low]
    }

    private func resetFilters() {
        model.filter.reset()
        model.sortOption = .manual
    }

    private func toggle(binding: Binding<Bool>) {
        binding.wrappedValue.toggle()
    }

    private func assigneeBinding(_ id: String) -> Binding<Bool> {
        Binding(
            get: { model.filter.assigneeIDs.contains(id) },
            set: { enabled in
                if enabled {
                    model.filter.assigneeIDs.insert(id)
                } else {
                    model.filter.assigneeIDs.remove(id)
                }
            }
        )
    }

    private func statusBinding(_ status: TaskStatus) -> Binding<Bool> {
        Binding(
            get: { model.filter.statuses.contains(status) },
            set: { enabled in
                if enabled {
                    model.filter.statuses.insert(status)
                } else {
                    model.filter.statuses.remove(status)
                }
            }
        )
    }

    private func priorityBinding(_ priority: TaskPriority) -> Binding<Bool> {
        Binding(
            get: { model.filter.priorities.contains(priority) },
            set: { enabled in
                if enabled {
                    model.filter.priorities.insert(priority)
                } else {
                    model.filter.priorities.remove(priority)
                }
            }
        )
    }

    private func tagBinding(_ tag: String) -> Binding<Bool> {
        Binding(
            get: { model.filter.tags.contains(tag) },
            set: { enabled in
                if enabled {
                    model.filter.tags.insert(tag)
                } else {
                    model.filter.tags.remove(tag)
                }
            }
        )
    }
}
