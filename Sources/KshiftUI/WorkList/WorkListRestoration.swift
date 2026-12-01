import KshiftPresentation
import SwiftUI

private struct WorkListScrollRestorationKey: Hashable {
    let layout: WorkListLayout
    let revision: Int
    let anchorID: WorkItemID?
}

private struct WorkBoardColumnRestorationKey: Hashable {
    let status: WorkItemStatus
    let revision: Int
    let anchorID: WorkItemID?
}

struct WorkListScrollRestorationModifier: ViewModifier {
    @ObservedObject var session: WorkListSession
    let layout: WorkListLayout

    @State private var position: WorkItemID?
    @State private var isArmed = false
    @State private var lastSelection: WorkItemID?

    func body(content: Content) -> some View {
        content
            .scrollPosition(id: $position, anchor: .center)
            .task(id: restorationKey) {
                await restorePosition()
            }
            .onChange(of: position) { _, newPosition in
                guard isArmed, let newPosition else { return }
                session.recordScrollAnchor(newPosition, for: layout)
            }
            .onChange(of: session.selectedItemID) { _, newSelection in
                guard isArmed,
                      newSelection != lastSelection,
                      let newSelection
                else { return }
                let rows = session.presentation.flatRows
                guard rows.contains(where: { $0.id == newSelection }) else { return }
                lastSelection = newSelection
                position = newSelection
            }
    }

    private var restorationKey: WorkListScrollRestorationKey {
        WorkListScrollRestorationKey(
            layout: layout,
            revision: session.restorationRevision,
            anchorID: session.resolvedScrollAnchorID(for: layout)
        )
    }

    @MainActor
    private func restorePosition() async {
        isArmed = false
        position = session.resolvedScrollAnchorID(for: layout)
        lastSelection = session.selectedItemID
        try? await Task.sleep(for: .milliseconds(40))
        isArmed = true
    }
}

struct WorkBoardColumnRestorationModifier: ViewModifier {
    @ObservedObject var session: WorkListSession
    let status: WorkItemStatus

    @State private var position: WorkItemID?
    @State private var isArmed = false
    @State private var lastSelection: WorkItemID?

    func body(content: Content) -> some View {
        content
            .scrollPosition(id: $position, anchor: .center)
            .task(id: restorationKey) {
                await restorePosition()
            }
            .onChange(of: position) { _, newPosition in
                guard isArmed, let newPosition else { return }
                session.recordBoardColumnAnchor(newPosition, for: status)
            }
            .onChange(of: session.selectedItemID) { _, newSelection in
                guard isArmed,
                      newSelection != lastSelection,
                      let newSelection
                else { return }
                let rows = session.boardPresentation.groups
                    .first(where: { $0.key == status.rawValue })?
                    .rows ?? []
                guard rows.contains(where: { $0.id == newSelection }) else { return }
                lastSelection = newSelection
                position = newSelection
            }
    }

    private var restorationKey: WorkBoardColumnRestorationKey {
        WorkBoardColumnRestorationKey(
            status: status,
            revision: session.restorationRevision,
            anchorID: session.resolvedBoardColumnAnchorID(for: status)
        )
    }

    @MainActor
    private func restorePosition() async {
        isArmed = false
        position = session.resolvedBoardColumnAnchorID(for: status)
        lastSelection = session.selectedItemID
        try? await Task.sleep(for: .milliseconds(40))
        isArmed = true
    }
}
