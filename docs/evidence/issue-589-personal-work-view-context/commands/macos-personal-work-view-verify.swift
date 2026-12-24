import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

func fail(_ message: String, code: Int32 = 2) -> Never {
    FileHandle.standardError.write(Data("\(message)\n".utf8))
    exit(code)
}

let args = CommandLine.arguments
let usage = "usage: kshift-personal-work-view-verify <pid> <observe-before|verify-after> <report.json> [screenshot-dir] [screenshot-prefix]"
guard args.count >= 4, let pid = pid_t(args[1]), pid > 0 else { fail(usage) }
let mode = args[2]
guard mode == "observe-before" || mode == "verify-after" else { fail(usage) }
let reportPath = args[3]
let screenshotDirectory = args.count >= 5 ? args[4] : nil
let screenshotPrefix = args.count >= 6 ? args[5] : mode
guard AXIsProcessTrusted() else { fail("Accessibility permission is required for the verifier process") }

func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}

func stringAttribute(_ element: AXUIElement, _ name: String) -> String {
    attribute(element, name) as? String ?? ""
}

func boolAttribute(_ element: AXUIElement, _ name: String) -> Bool {
    (attribute(element, name) as? NSNumber)?.boolValue ?? false
}

func pointAttribute(_ element: AXUIElement, _ name: String) -> CGPoint? {
    guard let raw = attribute(element, name), CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
    var point = CGPoint.zero
    guard AXValueGetValue(raw as! AXValue, .cgPoint, &point) else { return nil }
    return point
}

func sizeAttribute(_ element: AXUIElement, _ name: String) -> CGSize? {
    guard let raw = attribute(element, name), CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
    var size = CGSize.zero
    guard AXValueGetValue(raw as! AXValue, .cgSize, &size) else { return nil }
    return size
}

func frame(_ element: AXUIElement) -> CGRect? {
    guard let position = pointAttribute(element, "AXPosition"),
          let size = sizeAttribute(element, "AXSize")
    else { return nil }
    return CGRect(origin: position, size: size)
}

func allElements() -> [AXUIElement] {
    var result: [AXUIElement] = []
    var visited = Set<CFHashCode>()
    func visit(_ element: AXUIElement, _ depth: Int) {
        guard depth <= 40, result.count < 20_000, visited.insert(CFHash(element)).inserted else { return }
        result.append(element)
        for child in attribute(element, "AXChildren") as? [AXUIElement] ?? [] {
            visit(child, depth + 1)
        }
    }
    visit(AXUIElementCreateApplication(pid), 0)
    return result
}

func find(identifier: String) -> AXUIElement? {
    allElements().first { stringAttribute($0, "AXIdentifier") == identifier }
}

func waitFor(_ identifier: String, timeout: TimeInterval = 12) -> AXUIElement? {
    let deadline = Date().addingTimeInterval(timeout)
    repeat {
        if let element = find(identifier: identifier) { return element }
        usleep(120_000)
    } while Date() < deadline
    return nil
}

func waitUntil(timeout: TimeInterval = 12, _ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    repeat {
        if condition() { return true }
        usleep(150_000)
    } while Date() < deadline
    return condition()
}

func postMouse(_ type: CGEventType, at point: CGPoint, button: CGMouseButton = .left) {
    guard let event = CGEvent(
        mouseEventSource: nil,
        mouseType: type,
        mouseCursorPosition: point,
        mouseButton: button
    ) else { fail("Unable to create mouse event") }
    event.post(tap: .cghidEventTap)
}

func click(at point: CGPoint) {
    postMouse(.mouseMoved, at: point)
    usleep(160_000)
    postMouse(.leftMouseDown, at: point)
    usleep(60_000)
    postMouse(.leftMouseUp, at: point)
}

func activateAndRaise() {
    if let app = NSRunningApplication(processIdentifier: pid) {
        _ = app.activate(options: [.activateAllWindows])
    }
    let appElement = AXUIElementCreateApplication(pid)
    _ = AXUIElementSetAttributeValue(appElement, "AXFrontmost" as CFString, kCFBooleanTrue)
    if let mainWindow = allElements().first(where: { stringAttribute($0, "AXRole") == "AXWindow" }) {
        _ = AXUIElementPerformAction(mainWindow, "AXRaise" as CFString)
    }
    usleep(500_000)
}

func click(_ element: AXUIElement) {
    _ = AXUIElementPerformAction(element, "AXScrollToVisible" as CFString)
    activateAndRaise()
    guard let refreshed = allElements().first(where: {
        stringAttribute($0, "AXIdentifier") == stringAttribute(element, "AXIdentifier")
    }), let targetFrame = frame(refreshed) else {
        fail("Unable to locate clickable frame for \(stringAttribute(element, "AXIdentifier"))")
    }
    click(at: CGPoint(x: targetFrame.midX, y: targetFrame.midY))
}

func windowRect() -> CGRect? {
    allElements()
        .filter { stringAttribute($0, "AXRole") == "AXWindow" }
        .compactMap(frame)
        .max { $0.width * $0.height < $1.width * $1.height }
}

func capture(_ step: String) -> String? {
    guard let screenshotDirectory else { return nil }
    let screen = NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    let region = (windowRect() ?? screen).insetBy(dx: -10, dy: -10).intersection(screen)
    let output = URL(fileURLWithPath: screenshotDirectory, isDirectory: true)
        .appendingPathComponent("\(screenshotPrefix)-\(step).png")
    try? FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    process.arguments = [
        "-x",
        "-R", "\(Int(region.origin.x)),\(Int(region.origin.y)),\(Int(region.width)),\(Int(region.height))",
        output.path,
    ]
    try? process.run()
    process.waitUntilExit()
    if process.terminationStatus != 0 { fail("screencapture failed with exit code \(process.terminationStatus)") }
    return output.path
}

func tabState() -> [[String: Any]] {
    allElements()
        .filter { stringAttribute($0, "AXIdentifier").hasPrefix("project-tab-") }
        .compactMap { element in
            let id = stringAttribute(element, "AXIdentifier")
            guard !id.isEmpty else { return nil }
            let f = frame(element)
            return [
                "identifier": id,
                "label": stringAttribute(element, "AXDescription"),
                "value": stringAttribute(element, "AXValue"),
                "selected": boolAttribute(element, "AXSelected"),
                "frame": f.map { ["x": $0.origin.x, "y": $0.origin.y, "width": $0.width, "height": $0.height] } ?? [:],
            ] as [String: Any]
        }
        .sorted {
            let lhsX = ($0["frame"] as? [String: CGFloat])?["x"] ?? 0
            let rhsX = ($1["frame"] as? [String: CGFloat])?["x"] ?? 0
            return lhsX < rhsX
        }
}

func sidebarModeState() -> [[String: Any]] {
    allElements()
        .filter { stringAttribute($0, "AXIdentifier").hasPrefix("sidebar-view-mode-") }
        .map { element in
            [
                "identifier": stringAttribute(element, "AXIdentifier"),
                "label": stringAttribute(element, "AXDescription"),
                "value": stringAttribute(element, "AXValue"),
                "selected": boolAttribute(element, "AXSelected"),
            ] as [String: Any]
        }
        .sorted { ($0["identifier"] as? String ?? "") < ($1["identifier"] as? String ?? "") }
}

let projectSurfaceIdentifiers = Set([
    "project-launcher",
    "calendar-view",
    "calendar-view-mode",
    "calendar-day-view",
    "calendar-three-day-view",
    "calendar-week-view",
    "calendar-month-view",
    "board-view",
    "work-list-view",
    "people-schedule-view",
])

func snapshot(_ step: String) -> [String: Any] {
    let elements = allElements()
    let identifiers = Set(elements.map { stringAttribute($0, "AXIdentifier") }.filter { !$0.isEmpty })
    let tabs = tabState()
    let activeTabs = tabs.filter { ($0["value"] as? String) == "已激活" }
    var payload: [String: Any] = [
        "step": step,
        "workspace_switcher": elements.first(where: { stringAttribute($0, "AXIdentifier") == "workspace-switcher" })
            .map { stringAttribute($0, "AXDescription") } ?? "",
        "tabs": tabs,
        "active_tab_ids": activeTabs.compactMap { $0["identifier"] as? String },
        "active_tab_labels": activeTabs.compactMap { $0["label"] as? String },
        "sidebar_modes": sidebarModeState(),
        "launcher_present": identifiers.contains("project-launcher"),
        "calendar_present": identifiers.contains("calendar-view"),
        "project_surface_identifiers": projectSurfaceIdentifiers.intersection(identifiers).sorted(),
        "has_project_tab": tabs.contains { ($0["identifier"] as? String)?.hasPrefix("project-tab-project-") == true },
    ]
    if let screenshotPath = capture(step) {
        payload["screenshot"] = screenshotPath
    }
    return payload
}

func activeTabIDs(_ snapshot: [String: Any]) -> [String] {
    snapshot["active_tab_ids"] as? [String] ?? []
}

func activeTabLabels(_ snapshot: [String: Any]) -> [String] {
    snapshot["active_tab_labels"] as? [String] ?? []
}

func tabIdentities(_ snapshot: [String: Any]) -> [String] {
    (snapshot["tabs"] as? [[String: Any]] ?? []).compactMap { $0["identifier"] as? String }
}

func isPersonalHome(_ snapshot: [String: Any]) -> Bool {
    activeTabLabels(snapshot).contains { $0.contains("个人空间，个人空间主页") }
}

func sidebarSelection(_ snapshot: [String: Any]) -> [String] {
    (snapshot["sidebar_modes"] as? [[String: Any]] ?? []).compactMap { mode in
        guard (mode["selected"] as? Bool) == true || (mode["value"] as? String)?.contains("选中") == true else { return nil }
        return mode["identifier"] as? String
    }
}

var issues: [String] = []
var snapshots: [[String: Any]] = []

activateAndRaise()
guard waitFor("project-tabs", timeout: 15) != nil,
      waitFor("sidebar-view-mode-people_schedule", timeout: 5) != nil
else {
    fail("Kshift workspace did not load")
}

if mode == "observe-before" {
    let initial = snapshot("initial")
    snapshots.append(initial)
    if !(initial["workspace_switcher"] as? String ?? "").contains("个人空间") {
        issues.append("before app is not in personal workspace")
    }
    if isPersonalHome(initial) {
        issues.append("before app unexpectedly opened a personal home tab")
    }
    guard let peopleSchedule = waitFor("sidebar-view-mode-people_schedule", timeout: 5) else {
        fail("Missing people schedule entry")
    }
    click(peopleSchedule)
    usleep(1_000_000)
    let afterClick = snapshot("after-click-people-schedule")
    snapshots.append(afterClick)
    if isPersonalHome(afterClick) {
        issues.append("before app did not reproduce project-tab replacement")
    }
    if activeTabIDs(afterClick).isEmpty {
        issues.append("before app has no active project tab after clicking people schedule")
    }
    if tabIdentities(afterClick) != tabIdentities(initial) {
        issues.append("before app changed tabs unexpectedly while observing bug")
    }
} else {
    let initial = snapshot("initial-home")
    snapshots.append(initial)
    guard activeTabIDs(initial).count == 1, isPersonalHome(initial) else {
        fail("After migration/default should activate exactly one personal home tab; got \(activeTabLabels(initial))")
    }
    if !(initial["workspace_switcher"] as? String ?? "").contains("个人空间") {
        issues.append("workspace switcher is not personal")
    }
    if !((initial["launcher_present"] as? Bool) ?? false) {
        issues.append("personal home does not show project launcher content")
    }

    guard let calendarButton = waitFor("sidebar-view-mode-calendar", timeout: 5) else {
        fail("Missing calendar work-view entry")
    }
    click(calendarButton)
    usleep(1_000_000)
    let afterHomeClick = snapshot("home-after-work-view-click")
    snapshots.append(afterHomeClick)
    if activeTabIDs(afterHomeClick) != activeTabIDs(initial) || !isPersonalHome(afterHomeClick) {
        issues.append("clicking calendar on personal home switched tabs/projects: \(activeTabLabels(afterHomeClick))")
    }
    if tabIdentities(afterHomeClick) != tabIdentities(initial) {
        issues.append("clicking calendar on personal home changed the tab set")
    }
    if !((afterHomeClick["launcher_present"] as? Bool) ?? false) {
        issues.append("personal launcher disappeared after clicking calendar")
    }
    if (afterHomeClick["calendar_present"] as? Bool) == true {
        issues.append("calendar view opened even though personal home owns the active tab")
    }
    let homeSidebarSelection = sidebarSelection(afterHomeClick)
    if !homeSidebarSelection.isEmpty && homeSidebarSelection != ["sidebar-view-mode-calendar"] {
        issues.append("unexpected sidebar selection after calendar click: \(homeSidebarSelection)")
    }

    let projectRow = allElements().first { stringAttribute($0, "AXIdentifier").hasPrefix("personal-project-project-") }
    guard let projectRow else { fail("Missing personal project row for explicit open test") }
    let projectName = stringAttribute(projectRow, "AXDescription")
    click(projectRow)
    let opened = waitUntil(timeout: 15) {
        let activeLabels = tabState()
            .filter { ($0["value"] as? String) == "已激活" }
            .compactMap { $0["label"] as? String }
        return activeLabels.contains { $0.contains(projectName) } && find(identifier: "calendar-view") != nil
    }
    usleep(400_000)
    let afterExplicitOpen = snapshot("after-explicit-project-open")
    snapshots.append(afterExplicitOpen)
    if !opened {
        issues.append("explicit project open did not activate \(projectName) with pending calendar view")
    }
    if activeTabLabels(afterExplicitOpen).contains(where: { $0.contains("个人空间，个人空间主页") }) {
        issues.append("personal home remained active after explicit project open")
    }
    if (afterExplicitOpen["calendar_present"] as? Bool) != true {
        issues.append("pending calendar view was not applied after explicit project open")
    }
    if tabIdentities(afterExplicitOpen).count > tabIdentities(initial).count {
        issues.append("explicit open created an extra tab instead of reusing current/existing tab")
    }

    guard let launcherButton = waitFor("personal-project-launcher", timeout: 5) else {
        fail("Missing open project launcher action")
    }
    click(launcherButton)
    let returnedHome = waitUntil(timeout: 10) {
        let labels = tabState().filter { ($0["value"] as? String) == "已激活" }.compactMap { $0["label"] as? String }
        return labels.contains { $0.contains("个人空间，个人空间主页") } && find(identifier: "project-launcher") != nil
    }
    usleep(400_000)
    let afterReturnHome = snapshot("after-return-home")
    snapshots.append(afterReturnHome)
    if !returnedHome || !isPersonalHome(afterReturnHome) {
        issues.append("opening project launcher did not return to personal home")
    }
    if (afterReturnHome["calendar_present"] as? Bool) == true {
        issues.append("calendar project content remained visible on personal home")
    }

    guard let peopleSchedule = waitFor("sidebar-view-mode-people_schedule", timeout: 5) else {
        fail("Missing people schedule work view")
    }
    click(peopleSchedule)
    usleep(1_000_000)
    let afterInactiveReadyClick = snapshot("home-after-work-view-with-inactive-ready-project")
    snapshots.append(afterInactiveReadyClick)
    if activeTabIDs(afterInactiveReadyClick) != activeTabIDs(afterReturnHome) || !isPersonalHome(afterInactiveReadyClick) {
        issues.append("clicking work view switched from personal home to an inactive ready project")
    }
    if tabIdentities(afterInactiveReadyClick) != tabIdentities(afterReturnHome) {
        issues.append("clicking work view changed tabs while a ready project was inactive")
    }
    if (afterInactiveReadyClick["calendar_present"] as? Bool) == true {
        issues.append("clicking work view opened project content on personal home")
    }
    let finalSidebarSelection = sidebarSelection(afterInactiveReadyClick)
    if !finalSidebarSelection.isEmpty && finalSidebarSelection != ["sidebar-view-mode-people_schedule"] {
        issues.append("unexpected sidebar selection after people schedule click: \(finalSidebarSelection)")
    }
}

let payload: [String: Any] = [
    "pid": pid,
    "mode": mode,
    "verification_passed": issues.isEmpty,
    "issue_count": issues.count,
    "issues": issues,
    "snapshots": snapshots,
]
let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
try data.write(to: URL(fileURLWithPath: reportPath), options: .atomic)

if !issues.isEmpty {
    FileHandle.standardError.write(Data((issues.joined(separator: "\n") + "\n").utf8))
    exit(1)
}
