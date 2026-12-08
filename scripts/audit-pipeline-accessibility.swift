import ApplicationServices
import CoreGraphics
import Foundation

guard CommandLine.arguments.count == 3,
      let pid = pid_t(CommandLine.arguments[1])
else {
    fputs("usage: audit-pipeline-accessibility <pid> <output.json>\n", stderr)
    exit(2)
}

func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}

func stringAttribute(_ element: AXUIElement, _ name: String) -> String {
    attribute(element, name) as? String ?? ""
}

func sizeAttribute(_ element: AXUIElement) -> CGSize? {
    guard let value = attribute(element, "AXSize"),
          CFGetTypeID(value) == AXValueGetTypeID()
    else { return nil }
    var size = CGSize.zero
    guard AXValueGetValue(value as! AXValue, .cgSize, &size) else { return nil }
    return size
}

func actions(_ element: AXUIElement) -> [String] {
    var names: CFArray?
    guard AXUIElementCopyActionNames(element, &names) == .success else { return [] }
    return names as? [String] ?? []
}

let expectedIdentifiers: Set<String> = [
    "delivery-pipeline-close",
    "delivery-pipeline-node-filter",
    "delivery-pipeline-refresh",
    "delivery-pipeline-result-filter",
    "delivery-pipeline-view",
    "delivery-stage-rail",
    "delivery-node-rail",
]
let actionableRoles: Set<String> = [
    "AXButton", "AXCheckBox", "AXLink", "AXMenuButton", "AXPopUpButton", "AXRadioButton",
]
var identifiers = Set<String>()
var issues: [String] = []
var visited = Set<CFHashCode>()
var elementCount = 0
var windowCount = 0
var actionablePipelineElements = 0
var actionableDetails: [[String: Any]] = []

func visit(_ element: AXUIElement, depth: Int) {
    guard depth <= 40, elementCount < 20_000 else { return }
    let hash = CFHash(element)
    guard visited.insert(hash).inserted else { return }
    elementCount += 1
    let role = stringAttribute(element, "AXRole")
    let identifier = stringAttribute(element, "AXIdentifier")
    if !identifier.isEmpty { identifiers.insert(identifier) }
    if role == "AXWindow" { windowCount += 1 }

    if actionableRoles.contains(role) {
        var detail: [String: Any] = [
            "identifier": identifier,
            "role": role,
            "label": [
                stringAttribute(element, "AXTitle"),
                stringAttribute(element, "AXDescription"),
                stringAttribute(element, "AXHelp"),
                stringAttribute(element, "AXValue"),
            ].first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? "",
            "actions": actions(element),
        ]
        if let size = sizeAttribute(element) {
            detail["width"] = Double(size.width)
            detail["height"] = Double(size.height)
        }
        actionableDetails.append(detail)
    }
    if actionableRoles.contains(role), identifier.hasPrefix("delivery-") {
        actionablePipelineElements += 1
        let label = [
            stringAttribute(element, "AXTitle"),
            stringAttribute(element, "AXDescription"),
            stringAttribute(element, "AXHelp"),
            stringAttribute(element, "AXValue"),
        ].first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? ""
        if label.isEmpty {
            issues.append("\(role) id=\(identifier) has no accessible label")
        }
        if actions(element).isEmpty {
            issues.append("\(role) id=\(identifier) exposes no accessibility action")
        }
        if let size = sizeAttribute(element), size.width < 44 || size.height < 44 {
            issues.append("\(role) id=\(identifier) is smaller than 44x44: \(Int(size.width))x\(Int(size.height))")
        }
    }

    if let children = attribute(element, "AXChildren") as? [AXUIElement] {
        for child in children { visit(child, depth: depth + 1) }
    }
}

visit(AXUIElementCreateApplication(pid), depth: 0)
if windowCount == 0 { issues.append("application exposes no accessibility window") }
let missing = expectedIdentifiers.subtracting(identifiers).sorted()
for identifier in missing { issues.append("pipeline identifier missing: \(identifier)") }
if actionablePipelineElements == 0 { issues.append("no actionable pipeline controls found") }

let payload: [String: Any] = [
    "audit_passed": issues.isEmpty,
    "actionable_details": actionableDetails,
    "actionable_pipeline_elements": actionablePipelineElements,
    "element_count": elementCount,
    "expected_identifiers": expectedIdentifiers.sorted(),
    "identifier_count": identifiers.count,
    "identifiers": identifiers.sorted(),
    "issue_count": issues.count,
    "issues": Array(Set(issues)).sorted(),
    "missing_identifiers": missing,
    "window_count": windowCount,
]
let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
try data.write(to: URL(fileURLWithPath: CommandLine.arguments[2]), options: .atomic)
print(String(decoding: data, as: UTF8.self))
