import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

let args = CommandLine.arguments
guard args.count == 6, let pid = pid_t(args[1]),
      ["single", "linked", "stale", "observe"].contains(args[4]), AXIsProcessTrusted() else {
    fputs("Usage: drive-macos-live-r3 <pid> <task-id> <receipt> <single|linked|stale|observe> <reason>; requires Accessibility permission\n", stderr)
    exit(2)
}
let task = args[2]
let receipt = args[3]
let mode = args[4]
let reason = args[5]
let app = AXUIElementCreateApplication(pid)
func property<T>(_ node: AXUIElement, _ key: String) -> T? {
    var answer: CFTypeRef?
    guard AXUIElementCopyAttributeValue(node, key as CFString, &answer) == .success else { return nil }
    return answer as? T
}
func collect(_ node: AXUIElement, depth: Int = 0) -> [AXUIElement] {
    guard depth < 26 else { return [] }
    return [node] + (property(node, "AXChildren") as [AXUIElement]? ?? []).flatMap { collect($0, depth: depth + 1) }
}
func capture(_ phase: String) {
    let keys = ["AXRole", "AXIdentifier", "AXTitle", "AXDescription", "AXValue"]
    let rows = collect(app).map { node in Dictionary(uniqueKeysWithValues: keys.compactMap { key in
        (property(node, key) as String?).map { (key, $0) }
    }) }
    let file = URL(fileURLWithPath: receipt).deletingLastPathComponent().appendingPathComponent("macos-r3-\(phase)-ax.json")
    do {
        try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys])
            .write(to: file, options: .atomic)
    } catch {
        fputs("Cannot save macOS \(phase) AX capture: \(error)\n", stderr)
        exit(1)
    }
}
func captureWindow(_ phase: String) {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    // The fixture's frontmost layer-zero window is the Plan Depth sheet.
    guard CGPreflightScreenCaptureAccess(), let window = windows.first(where: {
        ($0[kCGWindowOwnerPID as String] as? Int) == Int(pid) && ($0[kCGWindowLayer as String] as? Int) == 0
    }), let id = window[kCGWindowNumber as String] as? Int else {
        fputs("Cannot locate the fixture sheet for screenshot (requires Screen Recording permission)\n", stderr)
        exit(1)
    }
    let image = URL(fileURLWithPath: receipt).deletingLastPathComponent().appendingPathComponent("macos-r3-\(phase).png")
    let capture = Process()
    capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    capture.arguments = ["-x", "-o", "-l", String(id), image.path]
    do {
        try capture.run()
        capture.waitUntilExit()
    } catch { fputs("Window capture failed: \(error)\n", stderr); exit(1) }
    guard capture.terminationStatus == 0, FileManager.default.fileExists(atPath: image.path) else {
        fputs("Window capture returned no image\n", stderr); exit(1)
    }
}

func require(_ target: String) -> AXUIElement {
    let deadline = Date().addingTimeInterval(12)
    repeat {
        for node in collect(app) {
            if (property(node, "AXIdentifier") as String?) == target
                || (["AXButton", "AXRadioButton"].contains(property(node, "AXRole") as String? ?? "")
                    && [(property(node, "AXTitle") as String?), (property(node, "AXDescription") as String?)].contains(target)) {
                return node
            }
        }
        Thread.sleep(forTimeInterval: 0.25)
    } while Date() < deadline
    capture("failure")
    fputs("macOS R3 AX target missing: \(target)\n", stderr); exit(1)
}
func press(_ target: String) {
    let code = AXUIElementPerformAction(require(target), kAXPressAction as CFString)
    guard code == .success else { fputs("Cannot press \(target): \(code)\n", stderr); exit(1) }
}
NSRunningApplication(processIdentifier: pid)?.activate()
press("open-plan-depth")
press("甘特")
_ = require("plan-depth-prediction-\(task)")
capture("predictions")
if mode == "observe" {
    captureWindow("predictions")
    exit(0)
}
if mode == "linked" { captureWindow("light-before") }
press("plan-depth-gantt-task-\(task)")
press("plan-depth-reschedule-\(task)")
press("plan-depth-shift-one-day")
let input = require("plan-depth-reschedule-reason")
let focus = AXUIElementSetAttributeValue(input, kAXFocusedAttribute as CFString, kCFBooleanTrue)
guard focus == .success else { capture("failure"); fputs("Cannot focus the reason field: \(focus)\n", stderr); exit(1) }
// AXValue alone changes the native field without updating the SwiftUI binding.
// Send key events to this fixture PID rather than to whichever app has focus.
for unit in reason.utf16 {
    var characters = [unit]
    for down in [true, false] {
        guard let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down) else {
            fputs("Cannot create keyboard event\n", stderr); exit(1)
        }
        event.keyboardSetUnicodeString(stringLength: 1, unicodeString: &characters)
        event.postToPid(pid)
    }
    Thread.sleep(forTimeInterval: 0.025)
}
let inputDeadline = Date().addingTimeInterval(4)
while (property(input, "AXValue") as String?) != reason && Date() < inputDeadline {
    Thread.sleep(forTimeInterval: 0.1)
}
guard (property(input, "AXValue") as String?) == reason else {
    capture("failure"); fputs("Reason was not accepted by the fixture GUI\n", stderr); exit(1)
}
if mode == "linked" || mode == "stale" {
    press("plan-depth-preview-linked")
    _ = require("plan-depth-confirm-linked")
    capture("preview")
    if mode == "stale" {
        do { try Data().write(to: URL(fileURLWithPath: receipt + ".ready")) }
        catch { fputs("Cannot signal stale preview: \(error)\n", stderr); exit(1) }
        let timeout = Date().addingTimeInterval(40)
        while !FileManager.default.fileExists(atPath: receipt + ".continue") && Date() < timeout {
            Thread.sleep(forTimeInterval: 0.1)
        }
        guard FileManager.default.fileExists(atPath: receipt + ".continue") else { exit(1) }
        NSRunningApplication(processIdentifier: pid)?.activate()
    } else { captureWindow("light-preview") }
    press("plan-depth-confirm-linked")
} else {
    press("plan-depth-save-reschedule")
}
let deadline = Date().addingTimeInterval(12)
repeat {
    if FileManager.default.fileExists(atPath: receipt) {
        _ = require("plan-depth-prediction-\(task)")
        capture(mode == "stale" ? "conflict" : "committed")
        if mode == "linked" { captureWindow("light-committed") }
        print("macOS R3 GUI receipt observed for \(mode)")
        exit(0)
    }
    Thread.sleep(forTimeInterval: 0.2)
} while Date() < deadline
capture("failure")
fputs("No committed GUI receipt\n", stderr); exit(1)
