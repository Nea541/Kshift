import AppKit
import SwiftUI
@testable import KshiftCore
import KshiftPresentation
@testable import KshiftUI

@main
struct Roundtrip {
    @MainActor
    static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let window = NSWindow(contentRect: NSRect(x: 20, y: 20, width: 640, height: 680), styleMask: [.titled], backing: .buffered, defer: false)
        window.alphaValue = 0
        window.isReleasedWhenClosed = false
        let environment = ProcessInfo.processInfo.environment
        let client = RustClient(actorID: environment["KSHIFT_ACTOR_ID"]!, environment: environment)
        let platform = KshiftNoopPlatformCapabilities(platform: .macOS)
        let model = AppModel(client: client, platform: platform, userTimeZone: .gmt, preferencesStore: PlannerViewPreferencesStore(keyPrefix: "kshift.test.\(UUID())"))

        func allPickers(_ view: NSView) -> [NSDatePicker] {
            if let picker = view as? NSDatePicker { return [picker] }
            return view.subviews.flatMap { allPickers($0) }
        }
        func edit(_ field: String, day: String) -> Bool {
            guard let picker = allPickers(window.contentView!).first(where: { $0.cell?.accessibilityIdentifier() == field }),
                  let value = KshiftDate.date(from: day, calendar: model.projectCalendar) else { return false }
            picker.dateValue = value
            return picker.sendAction(picker.action, to: picker.target)
        }
        Task { @MainActor in
            await model.bootstrap()
            guard let task = model.tasks.first(where: { $0.id == environment["K280_TASK_ID"] }) else {
                print("missing fixture task: \(String(describing: model.errorMessage))"); exit(2)
            }
            let draft = model.editDraft(for: task)
            let content = TaskEditorView(model: model, initialDraft: draft, presentation: .popover)
                .environment(\.locale, Locale(identifier: "th_TH"))
                .environment(\.calendar, Calendar(identifier: .buddhist))
                .frame(width: 600, height: 650)
            window.contentView = NSHostingView(rootView: content)
            window.orderBack(nil)
            window.contentView?.layoutSubtreeIfNeeded()
            print("fixture-ready version=\(task.version) start=\(task.startsOn ?? "null") due=\(task.dueDate)")
            fflush(stdout)
            try? await Task.sleep(for: .seconds(4))
            let phase = Int(environment["K280_PHASE"] ?? "0")!
            if phase == 0 {
                try? await Task.sleep(for: .seconds(20))
                exit(0)
            }
            if phase == 2, !edit("task-start-date", day: "2026-11-14") { print("start Apple native control action failed"); exit(3) }
            if !edit("task-due-date", day: phase == 1 ? "2026-11-16" : "2026-11-17") { print("due Apple native control action failed"); exit(3) }
            print("native-actions-ready")
            fflush(stdout)
            try? await Task.sleep(for: .seconds(20))
            exit(0)
        }
        app.run()
    }
}
