import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

func fail(_ message: String, code: Int32 = 2) -> Never {
    FileHandle.standardError.write(Data("\(message)\n".utf8))
    exit(code)
}

let args = CommandLine.arguments
let usage = "usage: macos-personal-work-view-details-verify <pid> <report.json> [screenshot-dir] [prefix]"
guard args.count >= 3, let pid = pid_t(args[1]), pid > 0 else { fail(usage) }
let reportPath = args[2]
let screenshotDirectory = args.count >= 4 ? args[3] : nil
let screenshotPrefix = args.count >= 5 ? args[4] : "verify"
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

func children(_ element: AXUIElement) -> [AXUIElement] {
    attribute(element, "AXChildren") as? [AXUIElement] ?? []
}

func descendants(of root: AXUIElement) -> [AXUIElement] {
    var result: [AXUIElement] = []
    var visited = Set<CFHashCode>()
    func visit(_ element: AXUIElement, _ depth: Int) {
        guard depth <= 40, result.count < 12_000, visited.insert(CFHash(element)).inserted else { return }
        result.append(element)
        for child in children(element) { visit(child, depth + 1) }
    }
    visit(root, 0)
    return result
}

func allElements() -> [AXUIElement] {
    descendants(of: AXUIElementCreateApplication(pid))
}

func find(identifier: String, in elements: [AXUIElement]? = nil) -> AXUIElement? {
    (elements ?? allElements()).first { stringAttribute($0, "AXIdentifier") == identifier }
}

func waitFor(_ identifier: String, timeout: TimeInterval = 12) -> AXUIElement? {
    let deadline = Date().addingTimeInterval(timeout)
    repeat {
        if let element = find(identifier: identifier) { return element }
        usleep(120_000)
    } while Date() < deadline
    return nil
}

func waitForPrefix(_ prefix: String, timeout: TimeInterval = 12) -> AXUIElement? {
    let deadline = Date().addingTimeInterval(timeout)
    repeat {
        if let element = allElements().first(where: { stringAttribute($0, "AXIdentifier").hasPrefix(prefix) }) {
            return element
        }
        usleep(120_000)
    } while Date() < deadline
    return nil
}

func waitUntil(timeout: TimeInterval = 15, _ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    repeat {
        if condition() { return true }
        usleep(150_000)
    } while Date() < deadline
    return condition()
}

func postMouse(_ type: CGEventType, at point: CGPoint) {
    guard let event = CGEvent(
        mouseEventSource: nil,
        mouseType: type,
        mouseCursorPosition: point,
        mouseButton: .left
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
    if let window = allElements().first(where: { stringAttribute($0, "AXRole") == "AXWindow" }) {
        _ = AXUIElementPerformAction(window, "AXRaise" as CFString)
    }
    usleep(450_000)
}

func click(_ element: AXUIElement) {
    _ = AXUIElementPerformAction(element, "AXScrollToVisible" as CFString)
    activateAndRaise()
    let identifier = stringAttribute(element, "AXIdentifier")
    let refreshed = identifier.isEmpty
        ? element
        : (allElements().first { stringAttribute($0, "AXIdentifier") == identifier } ?? element)
    guard let targetFrame = frame(refreshed) else {
        fail("Unable to locate clickable frame for \(identifier)")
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
    let region = (windowRect() ?? screen).insetBy(dx: -8, dy: -8).intersection(screen)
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
        .map { element in
            let f = frame(element)
            return [
                "identifier": stringAttribute(element, "AXIdentifier"),
                "label": stringAttribute(element, "AXDescription"),
                "value": stringAttribute(element, "AXValue"),
                "selected": boolAttribute(element, "AXSelected"),
                "frame": f.map { ["x": $0.origin.x, "y": $0.origin.y, "width": $0.width, "height": $0.height] } ?? [:],
            ] as [String: Any]
        }
        .sorted { lhs, rhs in
            let lhsX = (lhs["frame"] as? [String: CGFloat])?["x"] ?? 0
            let rhsX = (rhs["frame"] as? [String: CGFloat])?["x"] ?? 0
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

func isApplicationAccessibilityIdentifier(_ value: String) -> Bool {
    guard let first = value.first, first.isLowercase else { return false }
    guard value.contains("-") || value.contains("_") else { return false }
    return value.allSatisfy {
        $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "."
    }
}

func duplicateIdentifiers(_ elements: [AXUIElement]) -> [String] {
    var counts: [String: Int] = [:]
    for element in elements {
        let identifier = stringAttribute(element, "AXIdentifier")
        if isApplicationAccessibilityIdentifier(identifier) { counts[identifier, default: 0] += 1 }
    }
    return counts.filter { $0.value > 1 }.keys.sorted()
}

func visibleText(_ elements: [AXUIElement]) -> [String] {
    Array(Set(elements.flatMap { element -> [String] in
        [stringAttribute(element, "AXValue"), stringAttribute(element, "AXDescription"), stringAttribute(element, "AXTitle")]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    })).sorted()
}

let sharedTemplateIdentifiers = Set([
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

let modes: [(raw: String, component: String, markers: [String])] = [
    ("people_schedule", "people-schedule-view", ["Mia Chen", "Noah Li", "未分配", "Ship brief", "Call customer", "VoiceOver"]),
    ("work_list", "work-list-view", ["全部事项", "Ship brief", "Call customer", "VoiceOver"]),
    ("board", "board-view", ["待处理", "进行中", "受阻", "已完成", "Ship brief", "Call customer", "VoiceOver"]),
    ("calendar", "calendar-view", ["Ship brief", "Call customer", "VoiceOver", "Done item"]),
]

func snapshot(_ step: String, mode: (raw: String, component: String, markers: [String])? = nil) -> [String: Any] {
    let elements = allElements()
    let identifiers = Set(elements.map { stringAttribute($0, "AXIdentifier") }.filter { !$0.isEmpty })
    let tabs = tabState()
    let activeTabs = tabs.filter { ($0["value"] as? String) == "已激活" }
    let root = mode.flatMap { find(identifier: "personal-work-view-\($0.raw)", in: elements) }
    let rootTexts = root.map { visibleText(descendants(of: $0)) } ?? []
    var payload: [String: Any] = [
        "step": step,
        "workspace_switcher": find(identifier: "workspace-switcher", in: elements)
            .map { stringAttribute($0, "AXDescription") } ?? "",
        "tabs": tabs,
        "active_tab_ids": activeTabs.compactMap { $0["identifier"] as? String },
        "active_tab_labels": activeTabs.compactMap { $0["label"] as? String },
        "sidebar_modes": sidebarModeState(),
        "has_project_tab": tabs.contains { ($0["identifier"] as? String)?.hasPrefix("project-tab-project-") == true },
        "project_launcher_present": identifiers.contains("project-launcher"),
        "shared_template_identifiers": sharedTemplateIdentifiers.intersection(identifiers).sorted(),
        "personal_detail_identifiers": identifiers.filter { $0.hasPrefix("personal-work-view-") }.sorted(),
        "personal_aggregate_status_identifiers": identifiers.filter { $0.hasPrefix("personal-work-aggregate-") }.sorted(),
        "duplicate_identifiers": duplicateIdentifiers(elements),
    ]
    if let mode {
        payload["mode"] = mode.raw
        payload["detail_root_present"] = root != nil
        payload["detail_content_present"] = identifiers.contains(mode.component)
        payload["expected_texts_present"] = mode.markers.filter { marker in
            rootTexts.contains { $0.localizedCaseInsensitiveContains(marker) }
        }
        payload["missing_texts"] = mode.markers.filter { marker in
            !rootTexts.contains { $0.localizedCaseInsensitiveContains(marker) }
        }
        payload["detail_text_count"] = rootTexts.count
    }
    if let screenshotPath = capture(step) {
        payload["screenshot"] = screenshotPath
    }
    return payload
}

func activeTabLabels(_ snapshot: [String: Any]) -> [String] {
    snapshot["active_tab_labels"] as? [String] ?? []
}

func activeTabIDs(_ snapshot: [String: Any]) -> [String] {
    snapshot["active_tab_ids"] as? [String] ?? []
}

func tabIdentities(_ snapshot: [String: Any]) -> [String] {
    (snapshot["tabs"] as? [[String: Any]] ?? []).compactMap { $0["identifier"] as? String }
}

func isPersonalHome(_ snapshot: [String: Any]) -> Bool {
    activeTabLabels(snapshot).contains { $0.contains("个人空间，个人空间主页") }
}

func currentActiveTabLabels() -> [String] {
    tabState()
        .filter { ($0["value"] as? String) == "已激活" }
        .compactMap { $0["label"] as? String }
}

func isPersonalHomeNow() -> Bool {
    currentActiveTabLabels().contains { $0.contains("个人空间，个人空间主页") }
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
      waitFor("sidebar-view-mode-people_schedule", timeout: 8) != nil
else { fail("Kshift personal workspace did not load") }

let initial = snapshot("initial-home")
snapshots.append(initial)
if !(initial["workspace_switcher"] as? String ?? "").contains("个人空间") {
    issues.append("initial workspace is not personal")
}
if activeTabIDs(initial).count != 1 || !isPersonalHome(initial) {
    issues.append("initial tab must be exactly one personal home tab")
}
if (initial["has_project_tab"] as? Bool) == true {
    issues.append("fresh personal home unexpectedly contains a project tab")
}
let initialTabIDs = activeTabIDs(initial)
let initialTabIdentities = tabIdentities(initial)

for mode in modes {
    guard let trigger = waitFor("sidebar-view-mode-\(mode.raw)", timeout: 6) else {
        fail("Missing sidebar work view \(mode.raw)")
    }
    click(trigger)
    guard waitFor("personal-work-view-\(mode.raw)", timeout: 12) != nil,
          waitFor(mode.component, timeout: 12) != nil
    else {
        issues.append("\(mode.raw): aggregate detail did not render")
        continue
    }
    _ = waitUntil(timeout: 10) {
        let root = find(identifier: "personal-work-view-\(mode.raw)")
        let texts = root.map { visibleText(descendants(of: $0)) } ?? []
        return mode.markers.allSatisfy { marker in texts.contains { $0.localizedCaseInsensitiveContains(marker) } }
    }
    usleep(350_000)
    let state = snapshot("detail-\(mode.raw)", mode: mode)
    snapshots.append(state)
    if state["detail_root_present"] as? Bool != true { issues.append("\(mode.raw): missing detail root") }
    if state["detail_content_present"] as? Bool != true { issues.append("\(mode.raw): missing detail content slot") }
    if (state["missing_texts"] as? [String] ?? []).isEmpty == false {
        issues.append("\(mode.raw): missing detail texts \((state["missing_texts"] as? [String] ?? []).joined(separator: ","))")
    }
    if activeTabIDs(state) != initialTabIDs || !isPersonalHome(state) {
        issues.append("\(mode.raw): clicking personal detail changed active tab/project")
    }
    if tabIdentities(state) != initialTabIdentities {
        issues.append("\(mode.raw): clicking personal detail changed the tab set")
    }
    if (state["project_launcher_present"] as? Bool) == true {
        issues.append("\(mode.raw): project launcher leaked into personal detail")
    }
    let shared = state["shared_template_identifiers"] as? [String] ?? []
    if shared.contains(mode.component) == false {
        issues.append("\(mode.raw): shared project work-view component \(mode.component) is missing")
    }
    if (state["personal_aggregate_status_identifiers"] as? [String] ?? []).isEmpty == false {
        issues.append("\(mode.raw): unexpected loading/empty/error state in demo aggregate")
    }
    if (state["duplicate_identifiers"] as? [String] ?? []).isEmpty == false {
        issues.append("\(mode.raw): duplicate accessibility identifiers present")
    }
    let selected = sidebarSelection(state)
    if !selected.isEmpty && selected != ["sidebar-view-mode-\(mode.raw)"] {
        issues.append("\(mode.raw): unexpected sidebar selection \(selected)")
    }
}

// Re-select calendar, then explicitly open the project. The pending mode must be
// applied inside the real project without any personal detail being mistaken for
// project content.
guard let calendarTrigger = waitFor("sidebar-view-mode-calendar", timeout: 5) else {
    fail("Missing calendar trigger before explicit project open")
}
click(calendarTrigger)
_ = waitFor("personal-work-view-calendar", timeout: 10)

guard let projectSwitcher = waitFor("project-switcher", timeout: 8) else {
    fail("Missing titlebar project switcher")
}
click(projectSwitcher)
guard waitFor("project-switcher-list", timeout: 8) != nil,
      let openProject = waitForPrefix("launcher-open-project-", timeout: 8)
else { fail("Project switcher did not expose Launch Room open action") }
click(openProject)
if !waitUntil(timeout: 15, {
    currentActiveTabLabels().contains { $0.contains("Launch Room") }
        && find(identifier: "calendar-view") != nil
}) {
    issues.append("explicit project open did not apply pending calendar work view")
}
usleep(400_000)
let explicitOpen = snapshot("explicit-project-applies-calendar")
snapshots.append(explicitOpen)
if !activeTabLabels(explicitOpen).contains(where: { $0.contains("Launch Room") }) {
    issues.append("explicit project open did not activate Launch Room")
}
if (explicitOpen["shared_template_identifiers"] as? [String] ?? []).contains("calendar-view") == false {
    issues.append("explicit project open did not render calendar-view")
}
if (explicitOpen["personal_detail_identifiers"] as? [String] ?? []).isEmpty == false {
    issues.append("personal aggregate detail remained visible after explicit project open")
}

let existingHomeTab = allElements().first(where: {
    stringAttribute($0, "AXIdentifier").hasPrefix("project-tab-")
        && stringAttribute($0, "AXDescription").contains("个人空间")
})
if let existingHomeTab {
    click(existingHomeTab)
} else if let newTab = waitFor("new-project-tab", timeout: 6) {
    click(newTab)
} else {
    fail("Missing personal home or new project-tab action after explicit project open")
}
if !waitUntil(timeout: 10, { isPersonalHomeNow() && find(identifier: "project-launcher") != nil }) {
    issues.append("could not return to personal home after explicit project open")
}
usleep(350_000)
let returnedHome = snapshot("returned-personal-home")
snapshots.append(returnedHome)

guard let boardTrigger = waitFor("sidebar-view-mode-board", timeout: 6) else {
    fail("Missing board trigger after returning home")
}
click(boardTrigger)
if waitFor("personal-work-view-board", timeout: 12) == nil
    || waitFor("board-view", timeout: 12) == nil {
    issues.append("board aggregate detail did not render with an inactive ready project tab")
}
usleep(350_000)
let boardWithInactiveReady = snapshot("board-with-inactive-ready-project", mode: modes[2])
snapshots.append(boardWithInactiveReady)
if !isPersonalHome(boardWithInactiveReady) || activeTabLabels(boardWithInactiveReady).contains(where: { $0.contains("Launch Room") }) {
    issues.append("clicking board with an inactive ready project switched away from personal home")
}
if (boardWithInactiveReady["tabs"] as? [[String: Any]] ?? []).count != 2 {
    issues.append("clicking board unexpectedly created or removed tabs")
}
if (boardWithInactiveReady["project_launcher_present"] as? Bool) == true {
    issues.append("project launcher leaked into board detail with inactive ready project")
}
if (boardWithInactiveReady["shared_template_identifiers"] as? [String] ?? []).contains("board-view") == false {
    issues.append("shared board-view component disappeared with an inactive ready project")
}
if (boardWithInactiveReady["personal_detail_identifiers"] as? [String] ?? []).contains("personal-work-view-board") == false {
    issues.append("board aggregate detail disappeared with an inactive ready project")
}

let payload: [String: Any] = [
    "pid": pid,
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
