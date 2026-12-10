import ApplicationServices
import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import Vision

guard CommandLine.arguments.count >= 5,
      let pid = pid_t(CommandLine.arguments[1]),
      let requestedWidth = Double(CommandLine.arguments[3]),
      let requestedHeight = Double(CommandLine.arguments[4])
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

func readSize(_ element: AXUIElement) -> CGSize? {
    guard let value = attribute(element, "AXSize"),
          CFGetTypeID(value) == AXValueGetTypeID()
    else { return nil }
    var size = CGSize.zero
    guard AXValueGetValue(value as! AXValue, .cgSize, &size) else { return nil }
    return size
}

func pngMetadata(_ path: String) -> (width: Int, height: Int, ocr: String, sha256: String)? {
    let url = URL(fileURLWithPath: path)
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? Int,
          let height = properties[kCGImagePropertyPixelHeight] as? Int,
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { return nil }

    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["zh-Hans", "en-US"]
    request.usesLanguageCorrection = true
    do {
        try VNImageRequestHandler(cgImage: image).perform([request])
    } catch {
        return nil
    }
    let text = (request.results ?? [])
        .compactMap { $0.topCandidates(1).first?.string }
        .joined(separator: "\n")
    let data = (try? Data(contentsOf: url)) ?? Data()
    let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    return (width, height, text, digest)
}

let app = AXUIElementCreateApplication(pid)
guard let window = findWindow(app) else {
    fputs("application window not found\n", stderr)
    exit(1)
}
var requested = CGSize(width: requestedWidth, height: requestedHeight)
let requestedValue = AXValueCreate(.cgSize, &requested)!
let setSize = AXUIElementSetAttributeValue(window, "AXSize" as CFString, requestedValue)
if setSize != .success {
    fputs("could not resize application window: \(setSize.rawValue)\n", stderr)
    exit(1)
}
Thread.sleep(forTimeInterval: 0.5)
guard let actual = readSize(window) else {
    fputs("could not read actual application window size\n", stderr)
    exit(1)
}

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
guard process.terminationStatus == 0, FileManager.default.fileExists(atPath: output),
      let metadata = pngMetadata(output)
else {
    fputs("screencapture or PNG metadata failed\n", stderr)
    exit(1)
}

let payload: [String: Any] = [
    "pid": pid,
    "window_number": windowNumber,
    "requested": ["width": requestedWidth, "height": requestedHeight],
    "actual_ax_size": ["width": Double(actual.width), "height": Double(actual.height)],
    "png_width": metadata.width,
    "png_height": metadata.height,
    "sha256": metadata.sha256,
    "ocr_text": metadata.ocr,
    "output": output,
]
let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
print(String(decoding: data, as: UTF8.self))
