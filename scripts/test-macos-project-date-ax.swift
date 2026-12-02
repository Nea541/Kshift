import ApplicationServices
import Foundation

// Read-only UI regression for an already-running Kshift macOS process. Pass the
// expected localized spoken value for every date field visible in the chosen view.
var expected: [String: String] = [:]
let labels = [
    "planner-date-picker": "选择日期",
    "task-start-date": "开始日期",
    "task-due-date": "截止日期",
]
func die(_ message: String, code: Int32 = 2) -> Never {
    FileHandle.standardError.write(Data("\(message)\n".utf8))
    exit(code)
}
let args = CommandLine.arguments
let usage = "usage: swift scripts/test-macos-project-date-ax.swift <pid> '<date-control-id>=<expected localized AX value>' [...]"
guard args.count >= 3, let pid = Int32(args[1]), pid > 0 else { die(usage) }
for arg in args.dropFirst(2) {
    let pair = arg.split(separator: "=", maxSplits: 1).map(String.init)
    guard pair.count == 2, labels[pair[0]] != nil, expected[pair[0]] == nil else { die(usage) }
    expected[pair[0]] = pair[1]
}
guard AXIsProcessTrusted() else { die("Accessibility permission is required for the probe process") }

func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}

func actionNames(_ element: AXUIElement) -> [String] {
    var values: CFArray?
    guard AXUIElementCopyActionNames(element, &values) == .success else { return [] }
    return values as? [String] ?? []
}

var results: [String: [[String: Any]]] = [:]
var mismatches: [String] = []
var visited = Set<AXUIElement>()
func visit(_ element: AXUIElement, depth: Int = 0) {
    guard depth < 60, visited.count < 10_000, visited.insert(element).inserted else { return }
    let role = attribute(element, "AXRole") as? String
    if role == "AXDateTimeArea", let id = attribute(element, "AXIdentifier") as? String,
       let want = expected[id], let label = labels[id] {
        let actions = actionNames(element).sorted()
        let description = attribute(element, "AXDescription") as? String ?? ""
        let enabled = attribute(element, "AXEnabled") as? Bool ?? false
        let focused = attribute(element, "AXFocused") as? Bool
        let rawValue = attribute(element, "AXValue")
        let value = rawValue as? String
        let valueType = rawValue.map { CFGetTypeID($0) == CFDateGetTypeID() ? "CFDate" : "other" } ?? "missing"
        results[id, default: []].append([
            "role": role ?? "",
            "description": description,
            "enabled": enabled,
            "focused": focused.map { $0 as Any } ?? NSNull(),
            "actions": actions,
            "value_type": value == nil ? valueType : "string",
            "value": value.map { $0 as Any } ?? rawValue.map { String(describing: $0) as Any } ?? NSNull(),
        ])
        if value != want { mismatches.append("\(id): expected string value \(want)") }
        if !description.contains(label) { mismatches.append("\(id): missing accessible label \(label)") }
        if !description.contains(want) { mismatches.append("\(id): accessible label does not include \(want)") }
        if !enabled || focused == nil { mismatches.append("\(id): missing enabled/focus state") }
        if !Set(["AXIncrement", "AXDecrement"]).isSubset(of: actions) {
            mismatches.append("\(id): missing native adjustable actions")
        }
    }
    for child in attribute(element, "AXChildren") as? [AXUIElement] ?? [] {
        visit(child, depth: depth + 1)
    }
}
visit(AXUIElementCreateApplication(pid))
for id in expected.keys.sorted() where results[id]?.count != 1 {
    mismatches.append("\(id): expected exactly one native date control, found \(results[id]?.count ?? 0)")
}
let report = try JSONSerialization.data(withJSONObject: [
    "pid": pid,
    "expected": expected,
    "date_fields": results,
    "issues": mismatches.sorted(),
], options: [.prettyPrinted, .sortedKeys])
FileHandle.standardOutput.write(report)
print()
exit(mismatches.isEmpty ? 0 : 1)
