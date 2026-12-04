import KshiftPresentation
import SwiftUI

struct WorkflowRailView: View {
    let snapshot: WorkflowCockpitSnapshot
    @Binding var selection: WorkflowStage?
    @FocusState private var focusedStage: WorkflowStage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .callout) private var nodeWidth = 120.0

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal) {
                HStack(alignment: .center, spacing: 0) {
                    ForEach(Array(snapshot.nodes.enumerated()), id: \.element.id) { index, node in
                        if index > 0 {
                            Rectangle().fill(.separator)
                                .frame(width: 12, height: 1)
                                .accessibilityHidden(true)
                        }
                        railNode(node, ordinal: index + 1)
                            .id(node.id)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 8)
            }
            .defaultScrollAnchor(.leading)
            .onChange(of: selection, initial: true) { previous, next in
                guard let next else { return }
                withAnimation(reduceMotion || previous == next ? nil : .snappy) {
                    scroll.scrollTo(next, anchor: .center)
                }
            }
        }
        .accessibilityLabel("交付阶段")
        .accessibilityIdentifier("workflow-rail")
    }

    @ViewBuilder
    private func railNode(_ node: WorkflowCockpitNode, ordinal: Int) -> some View {
        if node.railState.isSelectable {
            Button { selection = node.id } label: { tile(node, ordinal: ordinal) }
                .buttonStyle(.plain)
                .focusable()
                .focused($focusedStage, equals: node.id)
                .onKeyPress(.leftArrow) { move(from: node.id, offset: -1) }
                .onKeyPress(.rightArrow) { move(from: node.id, offset: 1) }
                .accessibilityLabel(node.id.title)
                .accessibilityValue("第 \(ordinal) 阶段，\(node.railState.rawValue)")
                .accessibilityAddTraits(selection == node.id ? .isSelected : [])
                .accessibilityIdentifier("workflow-stage-\(node.id.rawValue)")
        } else {
            tile(node, ordinal: ordinal)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(node.id.title)，第 \(ordinal) 阶段，\(node.railState.rawValue)")
                .accessibilityAddTraits(.isStaticText)
                .accessibilityIdentifier("workflow-stage-\(node.id.rawValue)")
        }
    }

    private func tile(_ node: WorkflowCockpitNode, ordinal: Int) -> some View {
        let isSelected = selection == node.id
        let isFocused = focusedStage == node.id
        let shape = RoundedRectangle(cornerRadius: 10)
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(ordinal.formatted(.number.precision(.integerLength(2))))
                    .monospacedDigit()
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Image(systemName: node.railState.symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(node.railState.tint)
            }
            Text(node.id.title).font(.callout.weight(isSelected ? .semibold : .medium))
            Text(node.railState.rawValue).font(.caption).foregroundStyle(.secondary)
        }
        .padding(9)
        .frame(minHeight: 76, alignment: .topLeading)
        .frame(width: nodeWidth, alignment: .leading)
        .background(isSelected ? Color.accentColor.opacity(0.10) : Color.secondary.opacity(0.05), in: shape)
        .overlay {
            shape.strokeBorder(isSelected || isFocused ? Color.accentColor : Color.secondary.opacity(0.24),
                               lineWidth: isFocused || contrast == .increased ? 2 : 1)
        }
        .contentShape(shape)
    }

    private func move(from stage: WorkflowStage, offset: Int) -> KeyPress.Result {
        if let next = snapshot.adjacentSelectableStage(to: stage, offset: offset) {
            selection = next
            focusedStage = next
        }
        // At the ends, do not let macOS focus a locked node.
        return .handled
    }
}

extension WorkflowRailState {
    var symbol: String {
        switch self {
        case .completed: "checkmark.circle.fill"
        case .active: "circle.inset.filled"
        case .locked: "lock.fill"
        case .unavailable: "questionmark.circle"
        }
    }

    var tint: Color {
        switch self {
        case .completed: .green
        case .active: .accentColor
        case .locked, .unavailable: .secondary
        }
    }
}
