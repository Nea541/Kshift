import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

func fail(_ message: String, code: Int32 = 2) -> Never {
    FileHandle.standardError.write(Data("\(message)\n".utf8))
    exit(code)
}

let args = CommandLine.arguments
let usage = "usage: kshift-project-switcher-verify <pid> <report.json> [screenshot-dir]"
guard args.count >= 3, let pid = pid_t(args[1]), pid > 0 else { fail(usage) }
let reportPath = args[2]
let screenshotDirectory = args.count >= 4 ? args[3] : nil
guard AXIsProcessTrusted() else { fail("Accessibility permission is required for the verifier process") }

func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}

func stringAttribute(_ element: AXUIElement, _ name: String) -> String {
    attribute(element, name) as? String ?? ""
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

func allElements() -> [AXUIElement] {
    var result: [AXUIElement] = []
    var visited = Set<CFHashCode>()
    func visit(_ element: AXUIElement, _ depth: Int) {
        guard depth <= 40, result.count < 20_000, visited.insert(CFHash(element)).inserted else { return }
        result.append(element)
        for child in children(element) {
            visit(child, depth + 1)
        }
    }
    visit(AXUIElementCreateApplication(pid), 0)
    return result
}

func descendants(of root: AXUIElement) -> [AXUIElement] {
    var result: [AXUIElement] = []
    var visited = Set<CFHashCode>()
    func visit(_ element: AXUIElement, _ depth: Int) {
        guard depth <= 40, result.count < 8_000, visited.insert(CFHash(element)).inserted else { return }
        result.append(element)
        for child in children(element) {
            visit(child, depth + 1)
        }
    }
    visit(root, 0)
    return result
}

func find(identifier: String, in elements: [AXUIElement]? = nil) -> AXUIElement? {
    let source = elements ?? allElements()
    return source.first { stringAttribute($0, "AXIdentifier") == identifier }
}

func waitFor(_ identifier: String, timeout: TimeInterval = 12) -> AXUIElement? {
    let deadline = Date().addingTimeInterval(timeout)
    repeat {
        if let element = find(identifier: identifier) { return element }
        usleep(120_000)
    } while Date() < deadline
    return nil
}

func waitForAbsence(_ identifier: String, timeout: TimeInterval = 8) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    repeat {
        if find(identifier: identifier) == nil { return true }
        usleep(120_000)
    } while Date() < deadline
    return find(identifier: identifier) == nil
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
    activateAndRaise()
    guard let refreshed = find(identifier: stringAttribute(element, "AXIdentifier")),
          let targetFrame = frame(refreshed)
    else {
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
    var region = windowRect() ?? screen
    for element in allElements() where stringAttribute(element, "AXRole") == "AXPopover" {
        if let popoverFrame = frame(element) {
            region = region.union(popoverFrame)
        }
    }
    region = region.insetBy(dx: -18, dy: -18).intersection(screen)
    let output = URL(fileURLWithPath: screenshotDirectory, isDirectory: true)
        .appendingPathComponent("\(step).png")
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

let forbiddenSidebarPrefixes = [
    "personal-project-",
    "launcher-project-",
    "launcher-open-",
    "project-search",
    "project-create-entry",
    "project-github-import-entry",
    "project-launcher",
]

func isApplicationIdentifier(_ value: String) -> Bool {
    guard let first = value.first, first.isLowercase else { return false }
    return value.contains("-") || value.contains("_")
}

func snapshot(_ step: String) -> [String: Any] {
    let elements = allElements()
    let sidebar = find(identifier: "mac-full-height-sidebar", in: elements)
    let sidebarElements = sidebar.map(descendants) ?? []
    let sidebarIDs = sidebarElements.map { stringAttribute($0, "AXIdentifier") }.filter { !$0.isEmpty }
    let forbiddenSidebarIDs = sidebarIDs.filter { id in
        forbiddenSidebarPrefixes.contains { id == $0 || id.hasPrefix($0) }
    }.sorted()
    let sidebarStaticTexts = sidebarElements.filter { stringAttribute($0, "AXRole") == "AXStaticText" }.map { element in
        let text = [
            stringAttribute(element, "AXTitle"),
            stringAttribute(element, "AXDescription"),
            stringAttribute(element, "AXValue"),
        ].first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? ""
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }.filter { !$0.isEmpty }
    let sidebarProjectHeaders = sidebarStaticTexts.filter { $0 == "项目" }
    let sidebarRoleTexts = sidebarStaticTexts.filter { text in
        text.contains("个人 · 所有者")
            || text.contains("个人 · 兼容模式")
            || text.contains("团队 · 所有者")
            || text.contains("团队 · 成员")
    }
    let titlebar = find(identifier: "mac-workspace-titlebar", in: elements)
    let titlebarElements = titlebar.map(descendants) ?? []
    let titlebarProjectSwitchers = titlebarElements.filter { stringAttribute($0, "AXIdentifier") == "project-switcher" }
    let allProjectSwitchers = elements.filter { stringAttribute($0, "AXIdentifier") == "project-switcher" }
    let projectTabs = elements.filter { stringAttribute($0, "AXIdentifier").hasPrefix("project-tab-") }.map { element in
        [
            "identifier": stringAttribute(element, "AXIdentifier"),
            "label": stringAttribute(element, "AXDescription"),
            "value": stringAttribute(element, "AXValue"),
        ] as [String: Any]
    }
    let workspaceSwitcher = find(identifier: "workspace-switcher", in: elements)
    let workspaceSwitcherDescendants = workspaceSwitcher.map(descendants) ?? []
    let workspaceTriggerRoleTexts = workspaceSwitcherDescendants.filter { element in
        guard stringAttribute(element, "AXRole") == "AXStaticText" else { return false }
        let text = [
            stringAttribute(element, "AXDescription"),
            stringAttribute(element, "AXValue"),
        ].joined(separator: " ")
        return text.contains("所有者") || text.contains("兼容模式")
    }.count
    let workspaceMenu = find(identifier: "workspace-switcher-menu", in: elements)
    let workspaceMenuElements = workspaceMenu.map(descendants) ?? []
    let workspaceMenuRoleTexts = workspaceMenuElements.filter { element in
        guard stringAttribute(element, "AXRole") == "AXStaticText" else { return false }
        let text = [
            stringAttribute(element, "AXDescription"),
            stringAttribute(element, "AXValue"),
        ].joined(separator: " ")
        return text.contains("所有者") || text.contains("兼容模式")
    }.count
    let workspaceMenuItems = workspaceMenuElements.filter { element in
        stringAttribute(element, "AXIdentifier").hasPrefix("workspace-switcher-item-")
    }.map { element in
        [
            "identifier": stringAttribute(element, "AXIdentifier"),
            "label": stringAttribute(element, "AXDescription"),
            "value": stringAttribute(element, "AXValue"),
        ] as [String: Any]
    }

    var payload: [String: Any] = [
        "step": step,
        "sidebar_identifier_count": sidebarIDs.count,
        "sidebar_forbidden_project_identifiers": forbiddenSidebarIDs,
        "sidebar_has_project_header": !sidebarProjectHeaders.isEmpty,
        "sidebar_visible_role_descriptions": sidebarRoleTexts,
        "workspace_trigger_visible_role_text_count": workspaceTriggerRoleTexts,
        "workspace_switcher_label": workspaceSwitcher.map { stringAttribute($0, "AXDescription") } ?? "",
        "workspace_menu_visible_role_text_count": workspaceMenuRoleTexts,
        "workspace_menu_items": workspaceMenuItems,
        "titlebar_project_switcher_count": titlebarProjectSwitchers.count,
        "all_project_switcher_count": allProjectSwitchers.count,
        "project_tabs": projectTabs,
        "project_switcher_list_present": find(identifier: "project-switcher-list", in: elements) != nil,
        "project_search_present": find(identifier: "project-search", in: elements) != nil,
        "launcher_project_focus_present": find(identifier: "launcher-project-project-focus", in: elements) != nil,
        "launcher_project_customer_present": find(identifier: "launcher-project-project-customer", in: elements) != nil,
        "team_launcher_hint_present": find(identifier: "mac-launcher-sidebar-empty", in: elements) != nil,
    ]
    if let path = capture(step) {
        payload["screenshot"] = path
    }
    return payload
}

var issues: [String] = []
var snapshots: [[String: Any]] = []

activateAndRaise()
guard waitFor("workspace-switcher", timeout: 15) != nil,
      waitFor("project-switcher", timeout: 10) != nil,
      waitFor("sidebar-view-mode-calendar", timeout: 10) != nil,
      waitFor("project-launcher", timeout: 10) != nil
else {
    fail("Kshift personal workspace did not load")
}

let initial = snapshot("personal-home")
snapshots.append(initial)
if (initial["sidebar_forbidden_project_identifiers"] as? [String] ?? []).isEmpty == false {
    issues.append("personal sidebar still contains project browsing identifiers")
}
if (initial["sidebar_has_project_header"] as? Bool) == true {
    issues.append("personal sidebar still renders the 项目 heading")
}
if (initial["sidebar_visible_role_descriptions"] as? [String] ?? []).isEmpty == false {
    issues.append("personal sidebar still renders visible workspace role descriptions")
}
if (initial["titlebar_project_switcher_count"] as? Int) != 1 {
    issues.append("ready/launcher titlebar must expose exactly one project-switcher")
}

guard let projectSwitcher = find(identifier: "project-switcher") else { fail("Missing project-switcher") }
click(projectSwitcher)
guard waitFor("project-switcher-list", timeout: 8) != nil else { fail("Project switcher list did not open") }
usleep(400_000)
let popover = snapshot("project-switcher-popover")
snapshots.append(popover)
if (popover["project_switcher_list_present"] as? Bool) != true { issues.append("project switcher list identifier missing") }
if (popover["launcher_project_focus_present"] as? Bool) != true || (popover["launcher_project_customer_present"] as? Bool) != true {
    issues.append("project switcher list does not expose current workspace projects")
}
if (popover["project_search_present"] as? Bool) != true { issues.append("project switcher list search is missing") }

guard let openFocus = find(identifier: "launcher-open-project-focus") else { fail("Missing Launch Room open button") }
click(openFocus)
let openedFocus = waitUntil(timeout: 15) {
    let activeTabs = allElements().filter { stringAttribute($0, "AXIdentifier").hasPrefix("project-tab-") }
        .filter { stringAttribute($0, "AXValue") == "已激活" }
        .map { stringAttribute($0, "AXDescription") }
    return activeTabs.contains { $0.contains("Launch Room") } && find(identifier: "project-switcher-list") == nil
}
usleep(450_000)
let opened = snapshot("project-opened")
snapshots.append(opened)
if !openedFocus { issues.append("explicit project selection did not open Launch Room") }
if (opened["sidebar_forbidden_project_identifiers"] as? [String] ?? []).isEmpty == false {
    issues.append("ready personal sidebar contains project browsing identifiers")
}
if (opened["all_project_switcher_count"] as? Int) != 1 {
    issues.append("ready titlebar does not expose exactly one project-switcher")
}

// Switch to another project through the same project switcher list.
guard let switcherAgain = find(identifier: "project-switcher") else { fail("Missing project-switcher after open") }
click(switcherAgain)
guard waitFor("launcher-open-project-customer", timeout: 8) != nil else { fail("Customer project did not appear in switcher") }
click(find(identifier: "launcher-open-project-customer")!)
let switched = waitUntil(timeout: 15) {
    let activeTabs = allElements().filter { stringAttribute($0, "AXIdentifier").hasPrefix("project-tab-") }
        .filter { stringAttribute($0, "AXValue") == "已激活" }
        .map { stringAttribute($0, "AXDescription") }
    return activeTabs.contains { $0.contains("Customer Follow-up") } && find(identifier: "project-switcher-list") == nil
}
usleep(400_000)
let switchedSnapshot = snapshot("project-switched")
snapshots.append(switchedSnapshot)
if !switched {
    issues.append("project switcher did not switch to Customer Follow-up")
}

// Open a launcher tab, inspect the workspace switcher menu, then switch to a team workspace.
guard let newTab = find(identifier: "new-project-tab") else { fail("Missing new-project-tab") }
click(newTab)
guard waitFor("project-launcher", timeout: 10) != nil else { fail("Launcher tab did not open") }
guard let workspaceSwitcher = find(identifier: "workspace-switcher") else { fail("Missing workspace switcher") }
click(workspaceSwitcher)
guard waitFor("workspace-switcher-menu", timeout: 8) != nil else { fail("Workspace menu did not open") }
usleep(350_000)
let workspaceMenu = snapshot("workspace-switcher-menu")
snapshots.append(workspaceMenu)
if (workspaceMenu["workspace_trigger_visible_role_text_count"] as? Int) != 0 {
    issues.append("workspace switcher trigger still renders visible role/type text")
}
if (workspaceMenu["workspace_menu_visible_role_text_count"] as? Int) != 0 {
    issues.append("workspace switcher menu still renders visible role/type text")
}

guard let clientReview = find(identifier: "workspace-switcher-item-33333333-3333-4333-8333-333333333333") else {
    fail("Missing Client Review workspace")
}
click(clientReview)
let switchedWorkspace = waitUntil(timeout: 15) {
    guard let switcher = find(identifier: "workspace-switcher") else { return false }
    return stringAttribute(switcher, "AXDescription").contains("Client Review")
}
if !switchedWorkspace { issues.append("workspace did not switch to Client Review") }

guard let teamNewTab = waitFor("new-project-tab", timeout: 8) else { fail("Missing new-project-tab in team workspace") }
click(teamNewTab)
guard waitFor("mac-launcher-sidebar-empty", timeout: 10) != nil else { fail("Team launcher state did not appear") }
usleep(450_000)
let teamLauncher = snapshot("team-launcher")
snapshots.append(teamLauncher)
if (teamLauncher["team_launcher_hint_present"] as? Bool) != true {
    issues.append("team launcher sidebar is missing the non-project state hint")
}
if (teamLauncher["sidebar_forbidden_project_identifiers"] as? [String] ?? []).isEmpty == false {
    issues.append("team launcher sidebar still contains project browsing identifiers")
}
if (teamLauncher["titlebar_project_switcher_count"] as? Int) != 1 {
    issues.append("team launcher titlebar must expose exactly one project-switcher")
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
