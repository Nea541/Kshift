import AppKit
import ApplicationServices
import Foundation

// Drive the already launched fixture app; never target an arbitrary foreground window.
guard (4...5).contains(CommandLine.arguments.count), let pid = pid_t(CommandLine.arguments[1]),
      AXIsProcessTrusted() else {
    fputs("Usage: drive-macos-live-write <pid> <title> <receipt>; requires Accessibility permission\n", stderr)
    exit(2)
}
let app = AXUIElementCreateApplication(pid)
let title = CommandLine.arguments[2]
let receipt = CommandLine.arguments[3]
let undoCompletion = CommandLine.arguments.dropFirst(4).first == "todo"
let initialStatus = undoCompletion ? "已完成" : "待处理"
let finalStatus = undoCompletion ? "待处理" : "已完成"

func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
    return value as? T
}

func find(_ element: AXUIElement, matching predicate: (AXUIElement) -> Bool, depth: Int = 0) -> AXUIElement? {
    guard depth < 32 else { return nil }
    if predicate(element) { return element }
    let children: [AXUIElement] = attribute(element, "AXChildren") ?? []
    for child in children {
        if let match = find(child, matching: predicate, depth: depth + 1) { return match }
    }
    return nil
}

func require(_ label: String, matching predicate: (AXUIElement) -> Bool) -> AXUIElement {
    let deadline = Date().addingTimeInterval(15)
    repeat {
        if let element = find(app, matching: predicate) { return element }
        Thread.sleep(forTimeInterval: 0.2)
    } while Date() < deadline
    fail("Missing AX element: \(label)")
}

func fail(_ message: String) -> Never {
    fputs("macOS live UI: \(message)\n", stderr)
    exit(1)
}

func capture(_ phase: String) {
    let directory = URL(fileURLWithPath: receipt).deletingLastPathComponent()
    var rows = [[String: String]]()
    func walk(_ element: AXUIElement, depth: Int) {
        guard depth < 30, rows.count < 1_000 else { return }
        var row = ["depth": String(depth)]
        for field in ["AXRole", "AXIdentifier", "AXTitle", "AXDescription"] {
            if let value: String = attribute(element, field), !value.isEmpty { row[field] = value }
        }
        rows.append(row)
        for child in (attribute(element, "AXChildren") as [AXUIElement]? ?? []) {
            walk(child, depth: depth + 1)
        }
    }
    walk(app, depth: 0)
    do {
        let data = try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: directory.appendingPathComponent("macos-\(phase)-ax.json"), options: .atomic)
    } catch {
        fail("Cannot save \(phase) AX capture: \(error)")
    }
}

NSRunningApplication(processIdentifier: pid)?.activate()
let card = require(title) {
    let description: String = attribute($0, "AXDescription") ?? ""
    let id: String = attribute($0, "AXIdentifier") ?? ""
    return description.hasPrefix(title + "，" + initialStatus) && id.hasPrefix("task-")
}
let id: String = attribute(card, "AXIdentifier") ?? ""
let toggleID = "toggle-" + id
let toggle = require(toggleID) { attribute($0, "AXIdentifier") == toggleID }
capture("before")
let result = AXUIElementPerformAction(toggle, kAXPressAction as CFString)
guard result == .success else { fail("Cannot press \(toggleID): \(result)") }
let deadline = Date().addingTimeInterval(15)
repeat {
    if FileManager.default.fileExists(atPath: receipt) {
        _ = require("updated task accessibility label") {
            let description: String = attribute($0, "AXDescription") ?? ""
            return attribute($0, "AXIdentifier") == id && description.hasPrefix(title + "，" + finalStatus)
        }
        capture("after")
        print("AX pressed task status toggle for \(id); GUI receipt and updated AX label present")
        exit(0)
    }
    Thread.sleep(forTimeInterval: 0.2)
} while Date() < deadline
fail("No commit/refresh receipt after pressing status toggle")
