import ApplicationServices
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 4,
      let pid = pid_t(CommandLine.arguments[1]),
      let width = Double(CommandLine.arguments[3]),
      let height = Double(CommandLine.arguments[4])
else {
    fputs("usage: capture-macos-window <pid> <output.png> <width> <height>\n", stderr)
    exit(2)
}
let output = CommandLine.arguments[2]

func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}

func children(_ element: AXUIElement) -> [AXUIElement] {
    attribute(element, "AXChildren") as? [AXUIElement] ?? []
}

func findWindow(_ element: AXUIElement, depth: Int = 0) -> AXUIElement? {
    guard depth < 40 else { return nil }
    if attribute(element, "AXRole") as? String == "AXWindow" { return element }
    for child in children(element) {
        if let window = findWindow(child, depth: depth + 1) { return window }
    }
    return nil
}

let app = AXUIElementCreateApplication(pid)
guard let window = findWindow(app) else {
    fputs("application window not found\n", stderr)
    exit(1)
}
var size = CGSize(width: width, height: height)
let sizeValue = AXValueCreate(.cgSize, &size)!
let setSize = AXUIElementSetAttributeValue(window, "AXSize" as CFString, sizeValue)
if setSize != .success {
    fputs("could not resize application window: \(setSize.rawValue)\n", stderr)
    exit(1)
}
Thread.sleep(forTimeInterval: 0.5)

let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
    as? [[String: Any]] ?? []
let candidates = windows.filter { info in
    (info[kCGWindowOwnerPID as String] as? pid_t) == pid &&
    (info[kCGWindowLayer as String] as? Int) == 0
}
guard let selected = candidates.first,
      let windowNumber = selected[kCGWindowNumber as String] as? CGWindowID
else {
    fputs("core graphics window not found for pid \(pid)\n", stderr)
    exit(1)
}
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
process.arguments = ["-x", "-l", String(windowNumber), output]
do {
    try process.run()
    process.waitUntilExit()
} catch {
    fputs("screencapture launch failed: \(error)\n", stderr)
    exit(1)
}
guard process.terminationStatus == 0, FileManager.default.fileExists(atPath: output) else {
    fputs("screencapture failed\n", stderr)
    exit(1)
}
print("{\"pid\":\(pid),\"window_number\":\(windowNumber),\"width\":\(width),\"height\":\(height),\"output\":\"\(output)\"}")
