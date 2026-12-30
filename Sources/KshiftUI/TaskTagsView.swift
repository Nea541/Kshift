import Foundation
import SwiftUI

struct TaskTagList: View {
    let tags: [String]

    var body: some View {
        TagFlowLayout(spacing: 6) {
            ForEach(tags, id: \.self) { tag in
                TaskTagChip(tag: tag)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct TaskTagEditor: View {
    @Binding var tags: [String]
    @Binding var input: String
    var showsContainer = true
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @FocusState private var isInputFocused: Bool

    private var inputMinimumHeight: CGFloat {
        horizontalSizeClass == .compact ? 44 : 28
    }

    var body: some View {
        TagFlowLayout(spacing: 7, expandsLastItem: true) {
            ForEach(tags, id: \.self) { tag in
                TaskTagChip(tag: tag) {
                    remove(tag)
                }
            }

            HStack(spacing: 6) {
                Image(systemName: "plus")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)

                TextField("添加标签", text: $input)
                    .textFieldStyle(.plain)
                    .font(.callout)
                    .focused($isInputFocused)
                    .onSubmit(commitInput)
                    .onChange(of: input) { _, value in
                        guard value.contains(where: { $0 == "," || $0 == "，" || $0 == "\n" }) else {
                            return
                        }
                        commitInput()
                    }
                    .frame(minWidth: 150)
                    .accessibilityLabel("添加任务标签")
                    .accessibilityIdentifier("task-tag-input")
            }
            .padding(.horizontal, 10)
            .frame(minHeight: inputMinimumHeight)
            .background(.primary.opacity(0.05), in: Capsule())
        }
        .padding(showsContainer ? 10 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            .primary.opacity(showsContainer ? 0.025 : 0),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.separator.opacity(showsContainer ? 1 : 0), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    private func commitInput() {
        tags = TaskTagValues.adding(input, to: tags)
        input = ""
    }

    private func remove(_ tag: String) {
        tags.removeAll { $0 == tag }
    }
}

struct TaskTagPicker: View {
    @Binding var tags: [String]
    let availableTags: [String]
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var isShowingPicker = false
    @State private var input = ""

    private var rowHeight: CGFloat {
        horizontalSizeClass == .compact ? 44 : 28
    }

    private var allTags: [String] {
        TaskTagValues.options(available: availableTags, selected: tags)
    }

    private var fullSummary: String {
        tags.isEmpty ? "无标签" : tags.map { "#\($0)" }.joined(separator: "，")
    }

    var body: some View {
        Group {
            if horizontalSizeClass == .compact {
                pickerButton
                    .mobileSheet(isPresented: $isShowingPicker) {
                        pickerContent
                            .frame(idealWidth: 380, idealHeight: 460)
                            .presentationDetents([.medium, .large])
                    }
            } else {
                pickerButton
                    .popover(isPresented: $isShowingPicker, arrowEdge: .bottom) {
                        pickerContent.frame(width: 280)
                    }
            }
        }
        .onChange(of: input) { _, value in
            guard value.contains(where: { $0 == "," || $0 == "，" || $0 == "\n" }) else { return }
            addInputTags()
        }
    }

    private var pickerContent: some View {
        TaskTagPickerPopover(
            tags: $tags,
            allTags: allTags,
            input: $input,
            rowHeight: rowHeight,
            compact: horizontalSizeClass == .compact,
            onAdd: addInputTags,
            onToggle: toggle,
            onClear: { tags.removeAll() },
            onDone: {
                if horizontalSizeClass == .compact { addInputTags() }
                isShowingPicker = false
            }
        )
    }

    private var pickerButton: some View {
        Button {
            isShowingPicker = true
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(tags.isEmpty ? Color.secondary.opacity(0.28) : Color.accentColor)
                    .frame(width: 8, height: 8)
                    .frame(width: 18, height: rowHeight)
                    .accessibilityHidden(true)

                TaskTagSummary(tags: tags)
                    .layoutPriority(1)

                Spacer(minLength: 6)

                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("标签")
        .accessibilityValue(fullSummary)
        .accessibilityHint("打开标签选择器")
        .accessibilityIdentifier("task-tags-picker")
        .help(fullSummary)
    }

    private func addInputTags() {
        tags = TaskTagValues.adding(input, to: tags)
        input = ""
    }

    private func toggle(_ tag: String) {
        tags = TaskTagValues.toggling(tag, in: tags)
    }
}

private struct TaskTagSummary: View {
    let tags: [String]

    var body: some View {
        if tags.isEmpty {
            Text("无标签")
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        } else {
            ViewThatFits(in: .horizontal) {
                ForEach((0...tags.count).reversed(), id: \.self) { visibleCount in
                    HStack(spacing: 6) {
                        ForEach(Array(tags.prefix(visibleCount).enumerated()), id: \.offset) { _, tag in
                            Text("#\(tag)")
                                .font(.callout)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }

                        if visibleCount < tags.count {
                            Text("+\(tags.count - visibleCount)")
                                .font(.callout.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
            }
        }
    }
}

private struct TaskTagPickerPopover: View {
    @Binding var tags: [String]
    let allTags: [String]
    @Binding var input: String
    let rowHeight: CGFloat
    let compact: Bool
    let onAdd: () -> Void
    let onToggle: (String) -> Void
    let onClear: () -> Void
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if compact {
                HStack {
                    Text("任务标签").font(.headline)
                    Spacer()
                    doneButton
                }
            }
            HStack(spacing: 6) {
                TextField("新建标签", text: $input)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(onAdd)
                    .frame(minHeight: rowHeight)
                    .accessibilityLabel("新建标签")
                    .accessibilityIdentifier("task-tag-input")

                Button(action: onAdd) {
                    Image(systemName: "plus")
                        .frame(width: compact ? 44 : 24, height: compact ? 44 : 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.bordered)
                .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("添加标签")
                .accessibilityIdentifier("task-tag-add")
            }

            Divider()

            if allTags.isEmpty {
                Text("暂无标签，输入名称创建")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(allTags, id: \.self) { tag in
                            let selected = tags.contains { $0.caseInsensitiveCompare(tag) == .orderedSame }
                            Button {
                                onToggle(tag)
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                                        .accessibilityHidden(true)
                                    Text("#\(tag)")
                                        .font(.callout)
                                        .lineLimit(compact ? nil : 1)
                                        .multilineTextAlignment(.leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 8)
                                .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("标签 \(tag)")
                            .accessibilityValue(selected ? "已选择" : "未选择")
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .accessibilityIdentifier("task-tag-option-\(tag)")
                        }
                    }
                }
                .frame(maxHeight: compact ? .infinity : 220)
                .scrollDismissesKeyboard(.interactively)
            }

            Divider()

            HStack {
                if !tags.isEmpty {
                    Button(role: .destructive, action: onClear) {
                        Text("清除").frame(minHeight: compact ? 44 : nil)
                    }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("task-tags-clear")
                }
                Spacer()
                if !compact { doneButton }
            }
        }
        .padding(compact ? 16 : 12)
    }

    @ViewBuilder
    private var doneButton: some View {
        if compact {
            Button(action: onDone) {
                Text("完成")
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            .accessibilityIdentifier("task-tags-done")
        } else {
            Button("完成", action: onDone)
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("task-tags-done")
        }
    }
}

enum TaskTagValues {
    static func adding(_ input: String, to tags: [String]) -> [String] {
        var result = tags
        for value in normalized(input) where !contains(value, in: result) {
            result.append(value)
        }
        return result
    }

    static func normalized(_ input: String) -> [String] {
        input
            .components(separatedBy: CharacterSet(charactersIn: ",，\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    static func options(available: [String], selected: [String]) -> [String] {
        var merged = available
        for tag in selected where !contains(tag, in: merged) {
            merged.append(tag)
        }
        return merged.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    static func contains(_ value: String, in tags: [String]) -> Bool {
        tags.contains { $0.caseInsensitiveCompare(value) == .orderedSame }
    }

    static func toggling(_ tag: String, in tags: [String]) -> [String] {
        let normalizedTag = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedTag.isEmpty else { return tags }
        if let index = tags.firstIndex(where: { $0.caseInsensitiveCompare(normalizedTag) == .orderedSame }) {
            var updated = tags
            updated.remove(at: index)
            return updated
        }
        return tags + [normalizedTag]
    }
}

private struct TaskTagChip: View {
    let tag: String
    var onRemove: (() -> Void)?
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var chipHeight: CGFloat {
        onRemove != nil && horizontalSizeClass == .compact ? 44 : 28
    }

    var body: some View {
        HStack(spacing: 4) {
            Text("#\(tag)")
                .font(.caption.weight(.medium))
                .lineLimit(1)

            if let onRemove {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                        .frame(
                            width: horizontalSizeClass == .compact ? 34 : 18,
                            height: chipHeight
                        )
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("移除标签 \(tag)")
            }
        }
        .foregroundStyle(.tint)
        .padding(.leading, 10)
        .padding(.trailing, onRemove == nil ? 10 : 5)
        .frame(minHeight: chipHeight)
        .background(.tint.opacity(0.1), in: Capsule())
    }
}

private struct TagFlowLayout: Layout {
    var spacing: CGFloat
    var expandsLastItem = false

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let arrangement = arrange(subviews: subviews, availableWidth: proposal.width)
        return CGSize(
            width: proposal.width ?? arrangement.width,
            height: arrangement.height
        )
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        let arrangement = arrange(subviews: subviews, availableWidth: bounds.width)
        for (index, frame) in arrangement.frames.enumerated() {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: frame.width, height: frame.height)
            )
        }
    }

    private func arrange(
        subviews: Subviews,
        availableWidth: CGFloat?
    ) -> (frames: [CGRect], width: CGFloat, height: CGFloat) {
        let maximumWidth = availableWidth ?? .infinity
        var frames: [CGRect] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var contentWidth: CGFloat = 0

        for (index, subview) in subviews.enumerated() {
            let measured = subview.sizeThatFits(.unspecified)
            var itemWidth = min(measured.width, maximumWidth)
            let itemHeight = measured.height

            if x > 0, x + itemWidth > maximumWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }

            if expandsLastItem, index == subviews.count - 1, maximumWidth.isFinite {
                itemWidth = max(itemWidth, maximumWidth - x)
            }

            frames.append(CGRect(x: x, y: y, width: itemWidth, height: itemHeight))
            x += itemWidth + spacing
            rowHeight = max(rowHeight, itemHeight)
            contentWidth = max(contentWidth, x - spacing)
        }

        return (frames, contentWidth, y + rowHeight)
    }
}
