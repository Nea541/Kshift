import AppKit
import ApplicationServices
import Foundation

let args = CommandLine.arguments
func fail(_ message: String) -> Never { fputs("\(message)\n", stderr); exit(1) }
guard args.count == 4, ["before", "after"].contains(args[1]), let pid = pid_t(args[2]),
      AXIsProcessTrusted(), CGPreflightScreenCaptureAccess() else {
    fail("Usage: check-macos <before|after> <demo-app-pid> <output-dir>; requires Accessibility and Screen Recording")
}
let application = AXUIElementCreateApplication(pid)
let output = URL(fileURLWithPath: args[3], isDirectory: true)

func attr<T>(_ element: AXUIElement, _ key: String) -> T? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
    return value as? T
}
func tree(_ element: AXUIElement, depth: Int = 0) -> [AXUIElement] {
    guard depth < 30 else { return [] }
    return [element] + (attr(element, "AXChildren") as [AXUIElement]? ?? []).flatMap { tree($0, depth: depth + 1) }
}
func identifier(_ element: AXUIElement) -> String { attr(element, "AXIdentifier") ?? "" }
func label(_ element: AXUIElement) -> String {
    ["AXTitle", "AXDescription", "AXValue"].compactMap { attr(element, $0) as String? }.joined(separator: " ")
}
func find(_ query: String) -> AXUIElement? {
    tree(application).first { identifier($0) == query || label($0) == query }
}
func node(_ query: String) -> AXUIElement {
    for _ in 0..<40 {
        if let item = find(query) { return item }
        Thread.sleep(forTimeInterval: 0.15)
    }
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
func capture(_ name: String) {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    guard let window = windows.first(where: {
        ($0[kCGWindowOwnerPID as String] as? Int) == Int(pid) && ($0[kCGWindowLayer as String] as? Int) == 0
    }), let id = window[kCGWindowNumber as String] as? Int else { fail("Missing on-screen fixture window") }
    let image = output.appendingPathComponent("macos-\(name).png")
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    process.arguments = ["-x", "-o", "-l", String(id), image.path]
    do { try process.run() } catch { fail("screencapture failed: \(error)") }
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { fail("screencapture returned \(process.terminationStatus)") }
    print("Captured \(image.lastPathComponent)")
}

NSRunningApplication(processIdentifier: pid)?.activate()
_ = node("project-switcher")
resize(width: 1180, height: 840)
if args[1] == "before" {
    guard find("workflow-open") == nil else { fail("Before app already contains the cockpit") }
    capture("before-desktop")
    resize(width: 940, height: 680)
    capture("before-narrow")
    exit(0)
}

press("workflow-open")
expect("workflow-selected-stage", contains: "需求评审")
let reviewRows = tree(application).filter { identifier($0).hasPrefix("workflow-item-review-") }
guard reviewRows.count == 7 else { fail("Expected seven accessible review rows, found \(reviewRows.count)") }
expect("workflow-item-review-0", contains: "已锁定，DRI：产品负责人，协同：数据分析")
expect("workflow-item-review-4", contains: "macOS · iOS · Windows · Server")
expect("workflow-stage-solution", contains: "锁定")
var names: CFArray?
AXUIElementCopyActionNames(node("workflow-stage-solution"), &names)
guard !(names as? [String] ?? []).contains(kAXPressAction as String) else { fail("Downstream stage exposes AXPress") }
settle()
capture("after-desktop")

guard AXUIElementSetAttributeValue(node("workflow-stage-review"), kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success else {
    fail("The active rail node could not receive accessibility focus")
}
key(123) // Left: completed node.
expect("workflow-selected-stage", contains: "需求补充")
key(124) // Right: active node again.
expect("workflow-selected-stage", contains: "需求评审")
key(124) // The next node is locked.
expect("workflow-selected-stage", contains: "需求评审")

scroll("workspace", to: 1)
expect("workflow-source-status", contains: "最新")
let source = "https://example.invalid/workflow-sample/review"
let copiedLinks = tree(application).map(label).filter { $0.contains("来源深链（可复制）") }
guard copiedLinks == [source, source + "#comment-1", source + "#comment-2"].map({ "来源深链（可复制）：\($0)" }) else {
    fail("Expected provider body and comments in their native order")
}
capture("after-source")
scroll("workspace", to: 0)
press("workflow-perform")
expect("workflow-selected-stage", contains: "方案确认")
expect("workflow-item-solution-0", contains: "技术可行性 / 基准")
expect("workflow-latest-writeback", contains: "需求评审已写回 Discussion")
scroll("workspace", to: 1)
capture("after-writeback")
scroll("workspace", to: 0)

for (mode, status) in [("过期", "缓存已过期"), ("读取失败", "读取失败"), ("未授权", "提供方未授权"), ("权限不足", "权限不足"), ("无原文", "无原文"), ("加载中", "加载中")] {
    press("workflow-scenario")
    press(mode)
    expect("workflow-selected-stage", contains: "需求评审")
    expect("workflow-source-status", contains: status)
    if ["过期", "读取失败", "未授权"].contains(mode) {
        scroll("workspace", to: 1)
    }
    if mode != "过期" && tree(application).map(label).contains(where: { $0.contains("来源深链") }) {
        fail("Unexpected provider document for \(mode)")
    }
    if mode == "未授权" || mode == "权限不足" {
        guard find("workflow-perform") == nil else { fail("Restricted state exposes a transition") }
    }
    if ["过期", "读取失败", "未授权"].contains(mode) {
        capture("after-" + (mode == "过期" ? "stale" : mode == "读取失败" ? "error" : "unauthorized"))
    }
}

key(53) // Escape restores the existing Workspace.
settle()
guard find("workflow-selected-stage") == nil else { fail("Escape did not dismiss the cockpit") }
resize(width: 940, height: 680)
key(13, flags: [.maskCommand, .maskAlternate]) // Command-Option-W opens the demo.
expect("workflow-selected-stage", contains: "需求评审")
capture("after-narrow")
scroll("workflow-rail", horizontal: true, to: 1)
scroll("workflow-matrix", horizontal: true, to: 1)
capture("after-narrow-scrolled")
scroll("workflow-matrix", horizontal: true, to: 0)
for title in ["方案确认", "Issue 工单", "PR 验收", "Merge", "构建", "构建产物验收", "交付", "一致性复核", "归档"] {
    press("workflow-perform")
    expect("workflow-selected-stage", contains: title)
}
let rail = scrollBar("workflow-rail", horizontal: true)
guard (attr(rail, "AXValue") as Double? ?? 0) > 0.9 else { fail("The newly selected Archive stage did not scroll into view") }
print("PASS auto-revealed the late active stage at narrow width")
