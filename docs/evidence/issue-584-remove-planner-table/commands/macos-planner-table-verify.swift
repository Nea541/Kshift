import AppKit
import ApplicationServices
import Foundation

func fail(_ message: String, code: Int32 = 2) -> Never {
    FileHandle.standardError.write(Data("\(message)\n".utf8))
    exit(code)
}

let args = CommandLine.arguments
let usage = "usage: kshift-planner-table-verify <pid> <expect-present|expect-removed> <report.json>"
guard args.count == 4, let pid = pid_t(args[1]), pid > 0 else { fail(usage) }
let mode = args[2]
guard mode == "expect-present" || mode == "expect-removed" else { fail(usage) }
let reportPath = args[3]
guard AXIsProcessTrusted() else { fail("Accessibility permission is required for the verifier process") }

func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}

func stringAttribute(_ element: AXUIElement, _ name: String) -> String {
    attribute(element, name) as? String ?? ""
}

func allElements() -> [AXUIElement] {
    var result: [AXUIElement] = []
    var visited = Set<CFHashCode>()
    func visit(_ element: AXUIElement, _ depth: Int) {
        guard depth <= 40, result.count < 30_000, visited.insert(CFHash(element)).inserted else { return }
        result.append(element)
        for child in attribute(element, "AXChildren") as? [AXUIElement] ?? [] {
            visit(child, depth + 1)
        }
    }
    visit(AXUIElementCreateApplication(pid), 0)
    return result
}

func waitFor(identifier: String, timeout: TimeInterval) -> AXUIElement? {
    let deadline = Date().addingTimeInterval(timeout)
    repeat {
        if let hit = allElements().first(where: { stringAttribute($0, "AXIdentifier") == identifier }) {
            return hit
        }
        usleep(150_000)
    } while Date() < deadline
    return nil
}

func activateAndRaise() {
    let appElement = AXUIElementCreateApplication(pid)
    _ = AXUIElementSetAttributeValue(appElement, "AXFrontmost" as CFString, kCFBooleanTrue)
    if let window = allElements().first(where: { stringAttribute($0, "AXRole") == "AXWindow" }) {
        _ = AXUIElementPerformAction(window, "AXRaise" as CFString)
    }
    if let app = NSRunningApplication(processIdentifier: pid) {
        _ = app.activate(options: [.activateAllWindows])
    }
    usleep(600_000)
}

activateAndRaise()
guard waitFor(identifier: "board-view", timeout: 15) != nil
    || waitFor(identifier: "sidebar-view-mode-board", timeout: 2) != nil
else {
    fail("Kshift board view did not load")
}
activateAndRaise()
let elements = allElements()

let sidebarModes = Set(elements.compactMap { element -> String? in
    let identifier = stringAttribute(element, "AXIdentifier")
    return identifier.hasPrefix("sidebar-view-mode-") ? identifier : nil
}).sorted()

func flattenedText(_ element: AXUIElement) -> [String] {
    ["AXTitle", "AXDescription", "AXLabel", "AXValue"]
        .map { stringAttribute(element, $0).trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
}

let tableTitledElements = elements.filter { element in
    flattenedText(element).contains("表格")
}.map { element -> [String: String] in
    [
        "role": stringAttribute(element, "AXRole"),
        "identifier": stringAttribute(element, "AXIdentifier"),
        "title": stringAttribute(element, "AXTitle"),
        "description": stringAttribute(element, "AXDescription"),
    ]
}

let tableIdentifiers = Set(elements.compactMap { element -> String? in
    let identifier = stringAttribute(element, "AXIdentifier")
    if identifier == "sidebar-view-mode-table"
        || identifier == "table-view"
        || identifier.hasPrefix("table-task-")
        || identifier.hasPrefix("table-edit-task-") {
        return identifier
    }
    return nil
}).sorted()

let plannerViewPickerElements = elements.filter { element in
    let label = stringAttribute(element, "AXDescription") + " " + stringAttribute(element, "AXTitle")
    return label.contains("规划视图") || label.contains("切换规划视图")
}.map { element -> [String: String] in
    [
        "role": stringAttribute(element, "AXRole"),
        "identifier": stringAttribute(element, "AXIdentifier"),
        "title": stringAttribute(element, "AXTitle"),
        "description": stringAttribute(element, "AXDescription"),
        "value": stringAttribute(element, "AXValue"),
    ]
}

let expectedAfter = [
    "sidebar-view-mode-board",
    "sidebar-view-mode-calendar",
    "sidebar-view-mode-people_schedule",
    "sidebar-view-mode-work_list",
]
let expectedBefore = expectedAfter + ["sidebar-view-mode-table"]
let payload: [String: Any] = [
    "pid": pid,
    "mode": mode,
    "sidebar_view_modes": sidebarModes,
    "table_mode_identifier_present": sidebarModes.contains("sidebar-view-mode-table") || tableIdentifiers.contains("sidebar-view-mode-table"),
    "table_surface_identifiers": tableIdentifiers,
    "table_titled_element_count": tableTitledElements.count,
    "table_titled_elements": tableTitledElements,
    "planner_view_picker_elements": plannerViewPickerElements,
]

let data = try! JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
try! data.write(to: URL(fileURLWithPath: reportPath))

var issues: [String] = []
if mode == "expect-removed" {
    if sidebarModes != expectedAfter {
        issues.append("expected sidebar modes \(expectedAfter), got \(sidebarModes)")
    }
    if !tableIdentifiers.isEmpty {
        issues.append("removed table identifiers still present: \(tableIdentifiers)")
    }
    if !tableTitledElements.isEmpty {
        issues.append("found \(tableTitledElements.count) accessibility elements titled 表格")
    }
} else {
    if !expectedBefore.allSatisfy({ sidebarModes.contains($0) }) {
        issues.append("expected before sidebar modes \(expectedBefore), got \(sidebarModes)")
    }
    if !sidebarModes.contains("sidebar-view-mode-table") {
        issues.append("before app did not expose sidebar-view-mode-table")
    }
}

if !issues.isEmpty {
    FileHandle.standardError.write(Data((issues.joined(separator: "\n") + "\n").utf8))
    exit(1)
}
