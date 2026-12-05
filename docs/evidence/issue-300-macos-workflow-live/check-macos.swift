import AppKit
import ApplicationServices
import Darwin
import Foundation

let args = CommandLine.arguments
func fail(_ message: String) -> Never { fputs("\(message)\n", stderr); exit(1) }
guard args.count >= 4, ["demo", "live", "prepare-conflict", "finish-conflict", "dump"].contains(args[1]), let pid = pid_t(args[2]) else {
    fail("Usage: check-macos <demo|live|prepare-conflict|finish-conflict> <pid> <output-dir> [project-id workflow-id]")
}
guard AXIsProcessTrusted() else { fail("Accessibility trust unavailable") }
let axOnly = ProcessInfo.processInfo.environment["KSHIFT_AX_ONLY"] == "1"
guard axOnly || CGPreflightScreenCaptureAccess() else { fail("Screen Recording permission unavailable") }
let application = AXUIElementCreateApplication(pid)
let output = URL(fileURLWithPath: args[3], isDirectory: true)

func attr<T>(_ element: AXUIElement, _ key: String) -> T? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
    return value as? T
}
func tree(_ element: AXUIElement, depth: Int = 0, visited: inout [AXUIElement]) -> [AXUIElement] {
    guard depth < 30, !visited.contains(where: { CFEqual($0, element) }) else { return [] }
    visited.append(element)
    return [element] + (attr(element, "AXChildren") as [AXUIElement]? ?? []).flatMap {
        tree($0, depth: depth + 1, visited: &visited)
    }
}
func tree(_ element: AXUIElement) -> [AXUIElement] {
    var visited: [AXUIElement] = []
    return tree(element, visited: &visited)
}
func identifier(_ element: AXUIElement) -> String { attr(element, "AXIdentifier") ?? "" }
func label(_ element: AXUIElement) -> String {
    ["AXTitle", "AXDescription", "AXValue"].compactMap { attr(element, $0) as String? }.joined(separator: " ")
}
func find(_ query: String) -> AXUIElement? {
    let elements = tree(application)
    if let identified = elements.first(where: { identifier($0) == query }) {
        return identified
    }
    return elements.first { label($0) == query }
}
func node(_ query: String) -> AXUIElement {
    for _ in 0..<40 {
        if let item = find(query) { return item }
        Thread.sleep(forTimeInterval: 0.15)
    }
    print(tree(application).map { "\(identifier($0)) \(label($0))" }.joined(separator: "\n"))
    fail("Missing \(query)")
}
func expect(_ query: String, contains text: String) {
    for _ in 0..<30 {
        if let item = find(query), label(item).contains(text) {
            print("PASS \(query): \(text)")
            return
        }
        Thread.sleep(forTimeInterval: 0.15)
    }
    fail("Expected \(query) to contain \(text); got \(find(query).map(label) ?? "(missing)")")
}
func settle() { Thread.sleep(forTimeInterval: 0.4) }
func press(_ query: String) {
    guard AXUIElementPerformAction(node(query), kAXPressAction as CFString) == .success else { fail("Cannot press \(query)") }
    settle()
}
func key(_ code: CGKeyCode, flags: CGEventFlags = []) {
    for down in [true, false] {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)!
        event.flags = flags
        event.postToPid(pid)
    }
    settle()
}
func resize(width: Int, height: Int) {
    guard let window = (attr(application, "AXWindows") as [AXUIElement]?)?.first else { fail("Missing app window") }
    var size = CGSize(width: width, height: height)
    guard AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &size)!) == .success else {
        fail("Could not resize the app")
    }
    settle()
}
func scrollBar(_ query: String, horizontal: Bool) -> AXUIElement {
    let area: AXUIElement
    if query == "workspace" {
        guard let scrollView = tree(application).first(where: { element in
            attr(element, "AXRole") == "AXScrollArea" && tree(element).contains { identifier($0) == "workflow-selected-stage" }
        }) else { fail("Missing workspace scroll view") }
        area = scrollView
    } else { area = node(query) }
    guard let bar: AXUIElement = attr(area, horizontal ? "AXHorizontalScrollBar" : "AXVerticalScrollBar") else {
        fail("Missing scroll bar in \(query)")
    }
    return bar
}
func scroll(_ query: String, horizontal: Bool = false, to value: Double) {
    let bar = scrollBar(query, horizontal: horizontal)
    guard AXUIElementSetAttributeValue(bar, kAXValueAttribute as CFString, NSNumber(value: value)) == .success else {
        fail("Could not scroll \(query)")
    }
    settle()
    guard let current: Double = attr(bar, "AXValue"), abs(current - value) < 0.03 else {
        fail("Scroll position did not change in \(query)")
    }
    print("PASS \(query) scrolled to \(value)")
}
typealias GetAXWindowID = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

func capture(_ name: String) {
    guard !axOnly else { return }
    let windows = CGWindowListCopyWindowInfo([.excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    var id = windows.first(where: {
        ($0[kCGWindowOwnerPID as String] as? Int) == Int(pid) && ($0[kCGWindowLayer as String] as? Int) == 0
    }).flatMap { $0[kCGWindowNumber as String] as? Int }

    // WindowServer may omit otherwise-accessible app windows when screen-capture
    // metadata is restricted. Resolve the same AX window directly as a fallback.
    if id == nil,
       let axWindow = (attr(application, "AXWindows") as [AXUIElement]?)?.first,
       let handle = dlopen(nil, RTLD_LAZY),
       let symbol = dlsym(handle, "_AXUIElementGetWindow") {
        let getWindow = unsafeBitCast(symbol, to: GetAXWindowID.self)
        var windowID: CGWindowID = 0
        if getWindow(axWindow, &windowID) == .success {
            id = Int(windowID)
        }
    }
    guard let id else {
        fail("Missing Kshift window; WindowServer reports \(windows.filter { ($0[kCGWindowOwnerPID as String] as? Int) == Int(pid) })")
    }
    let image = output.appendingPathComponent("macos-\(name).png")
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    process.arguments = ["-x", "-o", "-l", String(id), image.path]
    do { try process.run() } catch { fail("screencapture failed: \(error)") }
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { fail("screencapture returned \(process.terminationStatus)") }
    print("Captured \(image.lastPathComponent)")
}

func expectLocked(_ stage: String) {
    expect(stage, contains: "锁定")
    var names: CFArray?
    AXUIElementCopyActionNames(node(stage), &names)
    guard !(names as? [String] ?? []).contains(kAXPressAction as String) else { fail("Locked stage exposed AXPress") }
    print("PASS locked stage has no AXPress")
}

NSRunningApplication(processIdentifier: pid)?.activate()
if args[1] == "dump" {
    settle()
    for item in tree(application) {
        let role: String = attr(item, "AXRole") ?? ""
        print("\(role) \(identifier(item)) \(label(item))")
    }
    exit(0)
}
if args[1] == "finish-conflict" {
    expect("workflow-preview-decision", contains: "r5")
    press("workflow-execute")
    expect("workflow-transition-error", contains: "版本冲突")
    capture("live-conflict")
    press("workflow-preview-close")
    press("workflow-refresh")
    expect("workflow-revision", contains: "r6")
    print("PASS conflict recovered with refresh; no stale command re-executed")
    exit(0)
}

if args[1] == "demo" {
    _ = node("project-switcher")
    resize(width: 1180, height: 840)
    press("workflow-open")
    expect("workflow-selected-stage", contains: "需求评审")
    _ = node("workflow-scenario")
    guard find("workflow-preview-menu") == nil, find("workflow-live-id") == nil else { fail("Fixture leaked live controls") }
    expectLocked("workflow-stage-solution")
    capture("debug-fixture")
    exit(0)
}

guard args.count == 6 else { fail("Live capture requires project and workflow UUIDs") }
if find("workflow-open") == nil && find("project-tab-\(args[4])") == nil {
    let project = node("launcher-project-\(args[4])")
    let preferred = tree(project).first { label($0).contains("打开") && (attr($0, "AXRole") as String?) == "AXButton" }
    guard AXUIElementPerformAction(preferred ?? project, kAXPressAction as CFString) == .success else { fail("Cannot activate fixture project: \(tree(project).map(label))") }
}
resize(width: 1180, height: 840)
press("workflow-open")
let id = node("workflow-live-id")
guard AXUIElementSetAttributeValue(id, kAXValueAttribute as CFString, args[5] as CFString) == .success else { fail("Cannot enter Workflow ID") }
settle()
press("workflow-live-load")
expect("workflow-revision", contains: "r5")
expect("workflow-selected-stage", contains: "需求评审")
expect("workflow-template", contains: "ios、macos")
expectLocked("workflow-stage-solution")
guard find("workflow-scenario") == nil else { fail("Sample controls leaked into live mode") }
if args[1] == "live" {
    capture("live-desktop")
    guard AXUIElementSetAttributeValue(node("workflow-stage-review"), kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success else { fail("Could not focus active rail node") }
    key(123)
    expect("workflow-selected-stage", contains: "需求补充")
    key(124)
    expect("workflow-selected-stage", contains: "需求评审")
    key(124)
    expect("workflow-selected-stage", contains: "需求评审")
    print("PASS keyboard arrows skip locked downstream stage")
    scroll("workspace", to: 1)
    expect("workflow-source-status", contains: "最新")
    _ = node("This Discussion body came from the local WorkflowService fixture.")
    capture("live-source")
    scroll("workspace", to: 0)
}
press("workflow-preview-menu")
if find("workflow-option-3:0") != nil { press("workflow-option-3:0") } else { press("完成阶段") }
press("workflow-preview")
expect("workflow-preview-decision", contains: "服务端允许 · r5")
if args[1] == "prepare-conflict" { exit(0) }
capture("live-preview")
press("workflow-execute")
expect("workflow-revision", contains: "r6")
expect("workflow-selected-stage", contains: "方案确认")
expect("workflow-stage-review", contains: "需求评审")
resize(width: 940, height: 680)
capture("live-narrow")
scroll("workspace", to: 1)
expect("workflow-latest-writeback", contains: "尚无交付回执")
capture("live-writeback")
