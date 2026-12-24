import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

func fail(_ message: String, code: Int32 = 2) -> Never {
    FileHandle.standardError.write(Data("\(message)\n".utf8))
    exit(code)
}

let args = CommandLine.arguments
let usage = "usage: kshift-board-card-verify <pid> <observe|expect-popover|expect-details> <report.json> [screenshot.png]"
guard args.count >= 4, let pid = pid_t(args[1]), pid > 0 else { fail(usage) }
let mode = args[2]
guard ["observe", "expect-popover", "expect-details"].contains(mode) else { fail(usage) }
let reportPath = args[3]
let screenshotPath = args.count >= 5 ? args[4] : nil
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

func actionNames(_ element: AXUIElement) -> [String] {
    var values: CFArray?
    guard AXUIElementCopyActionNames(element, &values) == .success else { return [] }
    return (values as? [String] ?? []).sorted()
}

func customActionNames(_ element: AXUIElement) -> [String] {
    guard let raw = attribute(element, "AXCustomActions") as? [AXUIElement] else { return [] }
    return raw.map { item in
        let title = stringAttribute(item, "AXTitle")
        let description = stringAttribute(item, "AXDescription")
        return !title.isEmpty ? title : description
    }.filter { !$0.isEmpty }.sorted()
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

func find(role: String, title: String) -> AXUIElement? {
    allElements().first {
        stringAttribute($0, "AXRole") == role
            && (stringAttribute($0, "AXTitle") == title
                || stringAttribute($0, "AXDescription") == title)
    }
}

func waitFor(_ identifier: String, timeout: TimeInterval) -> AXUIElement? {
    let deadline = Date().addingTimeInterval(timeout)
    repeat {
        if let element = find(identifier: identifier) { return element }
        usleep(120_000)
    } while Date() < deadline
    return nil
}

func waitForAbsence(_ identifier: String, timeout: TimeInterval) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    repeat {
        if find(identifier: identifier) == nil { return true }
        usleep(120_000)
    } while Date() < deadline
    return find(identifier: identifier) == nil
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

func click(at point: CGPoint, right: Bool = false) {
    postMouse(.mouseMoved, at: point)
    usleep(180_000)
    if right {
        postMouse(.rightMouseDown, at: point, button: .right)
        usleep(60_000)
        postMouse(.rightMouseUp, at: point, button: .right)
    } else {
        postMouse(.leftMouseDown, at: point)
        usleep(60_000)
        postMouse(.leftMouseUp, at: point)
    }
}

func press(_ element: AXUIElement) {
    _ = AXUIElementPerformAction(element, "AXScrollToVisible" as CFString)
    let result = AXUIElementPerformAction(element, kAXPressAction as CFString)
    if result != .success { fail("AXPress failed for \(stringAttribute(element, "AXIdentifier")): \(result.rawValue)") }
}

func windowRect() -> CGRect? {
    allElements()
        .filter { stringAttribute($0, "AXRole") == "AXWindow" }
        .compactMap(frame)
        .max { $0.width * $0.height < $1.width * $1.height }
}

func captureRegion(for popover: AXUIElement?, to path: String) {
    let screen = NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    var region = windowRect() ?? screen
    if let popover, let popoverFrame = frame(popover) {
        region = region.union(popoverFrame)
    }
    region = region.insetBy(dx: -36, dy: -36).intersection(screen)
    let output = URL(fileURLWithPath: path)
    try? FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    process.arguments = [
        "-x",
        "-R", "\(Int(region.origin.x)),\(Int(region.origin.y)),\(Int(region.width)),\(Int(region.height))",
        path,
    ]
    try? process.run()
    process.waitUntilExit()
    if process.terminationStatus != 0 { fail("screencapture failed with exit code \(process.terminationStatus)") }
}

func writeReport(_ payload: [String: Any]) {
    let data = try! JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
    try! data.write(to: URL(fileURLWithPath: reportPath))
}

if let app = NSRunningApplication(processIdentifier: pid) {
    _ = app.activate(options: [.activateAllWindows])
}
usleep(450_000)

guard let card = waitFor("task-task-launch-brief", timeout: 12), let cardFrame = frame(card) else {
    fail("Unable to find board task card task-task-launch-brief")
}
_ = AXUIElementPerformAction(card, "AXScrollToVisible" as CFString)
let appElement = AXUIElementCreateApplication(pid)
_ = AXUIElementSetAttributeValue(appElement, "AXFrontmost" as CFString, kCFBooleanTrue)
if let mainWindow = allElements().first(where: { stringAttribute($0, "AXRole") == "AXWindow" }) {
    _ = AXUIElementPerformAction(mainWindow, "AXRaise" as CFString)
}
usleep(700_000)
let refreshedCardFrame = frame(card) ?? cardFrame
let clickPoint = CGPoint(
    x: refreshedCardFrame.midX + refreshedCardFrame.width * 0.08,
    y: refreshedCardFrame.midY
)

let cardActions = actionNames(card)
let cardCustomActions = customActionNames(card)
click(at: clickPoint, right: false)
let primaryDeadline = Date().addingTimeInterval(8)
var popoverAfterPrimaryClick: AXUIElement?
var detailAfterPrimaryClick: AXUIElement?
repeat {
    popoverAfterPrimaryClick = find(identifier: "task-editor-popover")
    detailAfterPrimaryClick = find(identifier: "task-detail")
    if popoverAfterPrimaryClick != nil || detailAfterPrimaryClick != nil { break }
    usleep(150_000)
} while Date() < primaryDeadline
usleep(350_000)
var popover = popoverAfterPrimaryClick
let primaryPopoverIdentifier: Any = popoverAfterPrimaryClick.map { stringAttribute($0, "AXIdentifier") } ?? NSNull()
let primaryPopoverRole: Any = popoverAfterPrimaryClick.map { stringAttribute($0, "AXRole") } ?? NSNull()
let namedDetailsActionExposed = cardActions.contains { $0.contains("查看详情") } || !cardCustomActions.isEmpty
var screenshotError = ""

if screenshotPath != nil {
    if let popover {
        let main = windowRect()?.insetBy(dx: -36, dy: -36) ?? .zero
        let pop = frame(popover)?.insetBy(dx: -48, dy: -48) ?? .zero
        let union = main.union(pop)
        let screen = NSScreen.main?.frame ?? union
        let region = union.intersection(screen)
        let output = URL(fileURLWithPath: screenshotPath!)
        try? FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-R", "\(Int(region.origin.x)),\(Int(region.origin.y)),\(Int(region.width)),\(Int(region.height))", screenshotPath!]
        try? process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 { screenshotError = "exit \(process.terminationStatus)" }
    } else if detailAfterPrimaryClick != nil {
        captureRegion(for: nil, to: screenshotPath!)
    }
}

var explicitDetailsOpened = false
var popoverDismissedByCancel = false
var contextMenuItemPresent = false

if mode == "expect-details" {
    if popover != nil {
        if let cancel = find(role: "AXButton", title: "取消") {
            press(cancel)
            popoverDismissedByCancel = waitForAbsence("task-editor-popover", timeout: 4)
        }
        if !popoverDismissedByCancel {
            // Escape is the standard macOS popover dismissal fallback.
            if let down = CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: true),
               let up = CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: false) {
                down.post(tap: .cghidEventTap)
                up.post(tap: .cghidEventTap)
            }
            popoverDismissedByCancel = waitForAbsence("task-editor-popover", timeout: 3)
        }
    }
    if let currentCard = waitFor("task-task-launch-brief", timeout: 4), let currentFrame = frame(currentCard) {
        let menuPoint = CGPoint(x: currentFrame.midX, y: currentFrame.midY)
        click(at: menuPoint, right: true)
        let menuDeadline = Date().addingTimeInterval(4)
        var detailMenuItem: AXUIElement?
        repeat {
            detailMenuItem = find(role: "AXMenuItem", title: "查看历史和详情")
            if detailMenuItem != nil { break }
            usleep(150_000)
        } while Date() < menuDeadline
        if let item = detailMenuItem {
            contextMenuItemPresent = true
            press(item)
            _ = waitFor("task-detail", timeout: 5)
            usleep(350_000)
            explicitDetailsOpened = find(identifier: "task-detail") != nil
        }
    }
    if explicitDetailsOpened, let screenshotPath {
        captureRegion(for: nil, to: screenshotPath)
    }
}

let payload: [String: Any] = [
    "pid": pid,
    "mode": mode,
    "click_method": "CGEvent left click at card content center",
    "card_identifier": "task-task-launch-brief",
    "card_frame": [
        "x": refreshedCardFrame.origin.x,
        "y": refreshedCardFrame.origin.y,
        "width": refreshedCardFrame.width,
        "height": refreshedCardFrame.height,
    ],
    "click_point": ["x": clickPoint.x, "y": clickPoint.y],
    "card_actions": cardActions,
    "card_custom_actions": cardCustomActions,
    "named_details_accessibility_action_exposed": namedDetailsActionExposed,
    "quick_edit_popover_present": popoverAfterPrimaryClick != nil,
    "task_detail_present_after_primary_click": detailAfterPrimaryClick != nil,
    "quick_edit_popover_identifier": primaryPopoverIdentifier,
    "quick_edit_popover_role": primaryPopoverRole,
    "popover_dismissed_by_cancel": popoverDismissedByCancel,
    "context_menu_detail_item_present": contextMenuItemPresent,
    "explicit_details_sheet_opened": explicitDetailsOpened,
    "screenshot_path": screenshotPath ?? NSNull(),
    "screenshot_error": screenshotError.isEmpty ? NSNull() : screenshotError,
]
writeReport(payload)

var failures: [String] = []
switch mode {
case "expect-popover":
    if popoverAfterPrimaryClick == nil { failures.append("task-editor-popover did not open after clicking card") }
    if detailAfterPrimaryClick != nil { failures.append("task-detail opened after clicking card") }
case "expect-details":
    if popoverAfterPrimaryClick == nil { failures.append("quick-edit popover did not open on primary click") }
    if detailAfterPrimaryClick != nil { failures.append("detail sheet opened on primary click") }
    if !popoverDismissedByCancel { failures.append("quick-edit popover could not be dismissed") }
    if !contextMenuItemPresent { failures.append("context menu did not expose 查看历史和详情") }
    if !explicitDetailsOpened { failures.append("explicit details action did not open task-detail") }
case "observe":
    break
default:
    break
}
if !failures.isEmpty {
    FileHandle.standardError.write(Data((failures.joined(separator: "\n") + "\n").utf8))
    exit(1)
}
