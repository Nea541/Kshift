import ApplicationServices
import CoreGraphics
import Foundation

guard CommandLine.arguments.count == 3,
      let pid = pid_t(CommandLine.arguments[1])
else {
    fputs("usage: audit-pipeline-accessibility <pid> <output.json>\n", stderr)
    exit(2)
}

let projectID = CommandLine.arguments.count > 3 ? CommandLine.arguments[3] : ""
let anchorObjectID = CommandLine.arguments.count > 4 ? CommandLine.arguments[4] : ""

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

func actionNames(_ element: AXUIElement) -> [String] {
    var names: CFArray?
    guard AXUIElementCopyActionNames(element, &names) == .success else { return [] }
    return names as? [String] ?? []
}

func label(_ element: AXUIElement) -> String {
    [
        stringAttribute(element, "AXTitle"),
        stringAttribute(element, "AXDescription"),
        stringAttribute(element, "AXHelp"),
        stringAttribute(element, "AXValue"),
    ].first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? ""
}

let actionableRoles: Set<String> = [
    "AXButton", "AXCheckBox", "AXLink", "AXMenuButton", "AXMenuItem", "AXPopUpButton", "AXRadioButton",
]
var visited = Set<CFHashCode>()
var elementCount = 0

func walk(_ element: AXUIElement, depth: Int = 0, body: (AXUIElement) -> Void) {
    guard depth <= 50, elementCount < 30_000 else { return }
    let hash = CFHash(element)
    guard visited.insert(hash).inserted else { return }
    elementCount += 1
    body(element)
    if let children = attribute(element, "AXChildren") as? [AXUIElement] {
        for child in children { walk(child, depth: depth + 1, body: body) }
    }
}

func resetWalk() {
    visited.removeAll(keepingCapacity: true)
    elementCount = 0
}

func allElements() -> [AXUIElement] {
    resetWalk()
    var values: [AXUIElement] = []
    walk(AXUIElementCreateApplication(pid)) { values.append($0) }
    return values
}

func find(identifier: String) -> AXUIElement? {
    allElements().first { stringAttribute($0, "AXIdentifier") == identifier }
}

func waitForIdentifier(_ identifier: String, timeout: TimeInterval) -> AXUIElement? {
    let deadline = Date().addingTimeInterval(timeout)
    repeat {
        if let value = find(identifier: identifier) { return value }
        Thread.sleep(forTimeInterval: 0.2)
    } while Date() < deadline
    return nil
}

func press(_ element: AXUIElement) -> Bool {
    _ = AXUIElementPerformAction(element, "AXScrollToVisible" as CFString)
    Thread.sleep(forTimeInterval: 0.1)
    return AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
}

func regexCapture(_ pattern: String, in text: String, group: Int = 1) -> String? {
    guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
        return nil
    }
    let range = NSRange(text.startIndex..<text.endIndex, in: text)
    guard let match = expression.firstMatch(in: text, options: [], range: range),
          group < match.numberOfRanges,
          let resultRange = Range(match.range(at: group), in: text)
    else { return nil }
    return String(text[resultRange])
}

func pipelineIdentity(from elements: [AXUIElement]) -> [String: Any] {
    let labels = elements.map(label).filter { !$0.isEmpty }
    let combined = labels.joined(separator: "\n")
    let footer = elements
        .first { stringAttribute($0, "AXIdentifier") == "delivery-pipeline-identity" }
        .map(label) ?? combined
    let result = regexCapture(#"result\s+(sha256:[0-9a-fA-F]{64})"#, in: footer)
        ?? regexCapture(#"result\s+(sha256:[0-9a-fA-F]{64})"#, in: combined)
    let rulesetKey = regexCapture(#"ruleset\s+([^\s]+)\s+v[0-9]+"#, in: footer)
        ?? regexCapture(#"ruleset\s+([^\s]+)\s+v[0-9]+"#, in: combined)
    let rulesetVersion = regexCapture(#"ruleset\s+[^\s]+\s+v([0-9]+)"#, in: footer)
        ?? regexCapture(#"ruleset\s+[^\s]+\s+v([0-9]+)"#, in: combined)
    let rulesetHash = regexCapture(#"ruleset\s+[^\s]+\s+v[0-9]+\s+·\s+([0-9a-fA-F]{8})"#, in: footer)
        ?? regexCapture(#"ruleset\s+[^\s]+\s+v[0-9]+\s+·\s+([0-9a-fA-F]{8})"#, in: combined)
    let templateKey = regexCapture(#"template\s+([^\s]+)\s+v[0-9]+"#, in: footer)
        ?? regexCapture(#"template\s+([^\s]+)\s+v[0-9]+"#, in: combined)
    let templateVersion = regexCapture(#"template\s+[^\s]+\s+v([0-9]+)"#, in: footer)
        ?? regexCapture(#"template\s+[^\s]+\s+v([0-9]+)"#, in: combined)
    let templateHash = regexCapture(#"template\s+[^\s]+\s+v[0-9]+\s+·\s+([0-9a-fA-F]{8})"#, in: footer)
        ?? regexCapture(#"template\s+[^\s]+\s+v[0-9]+\s+·\s+([0-9a-fA-F]{8})"#, in: combined)
    let facts = regexCapture(#"facts\s*revision[^0-9]*[rR]?([0-9]+)"#, in: combined)
    return [
        "project_id": projectID,
        "anchor_object_id": anchorObjectID,
        "result_version": result ?? "",
        "facts_revision": facts.flatMap(Int.init) ?? 0,
        "ruleset_key": rulesetKey ?? "",
        "ruleset_version": rulesetVersion.flatMap(Int.init) ?? 0,
        "ruleset_hash": rulesetHash ?? "",
        "template_key": templateKey ?? "",
        "template_version": templateVersion.flatMap(Int.init) ?? 0,
        "template_hash": templateHash ?? "",
        "raw": footer,
    ]
}

struct Audit {
    var issues: [String] = []
    var details: [[String: Any]] = []
    var nativeScrollControls = 0

    mutating func inspect(_ element: AXUIElement, scope: String) {
        guard actionableRoles.contains(stringAttribute(element, "AXRole")) else { return }
        let identifier = stringAttribute(element, "AXIdentifier")
        let text = label(element)
        let actions = actionNames(element)
        var detail: [String: Any] = [
            "scope": scope,
            "identifier": identifier,
            "role": stringAttribute(element, "AXRole"),
            "label": text,
            "actions": actions,
        ]
        if let size = sizeAttribute(element) {
            detail["width"] = Double(size.width)
            detail["height"] = Double(size.height)
            if identifier.isEmpty, text.isEmpty, size.width <= 8 || size.height <= 8 {
                nativeScrollControls += 1
                detail["native_scroll_control"] = true
                details.append(detail)
                return
            }
            if size.width < 44 || size.height < 44 {
                issues.append("\(scope) \(identifier.isEmpty ? text : identifier) is smaller than 44x44: \(Int(size.width))x\(Int(size.height))")
            }
        } else {
            issues.append("\(scope) \(identifier.isEmpty ? text : identifier) has no AXSize")
        }
        if text.isEmpty {
            issues.append("\(scope) \(identifier.isEmpty ? "<no-id>" : identifier) has no accessible label")
        }
        if actions.isEmpty {
            issues.append("\(scope) \(identifier.isEmpty ? text : identifier) exposes no accessibility action")
        }
        details.append(detail)
    }
}

var audit = Audit()

guard let opener = waitForIdentifier("work-item-open-pipeline", timeout: 60) else {
    let elements = allElements().map { element -> [String: Any] in
        [
            "identifier": stringAttribute(element, "AXIdentifier"),
            "label": label(element),
            "role": stringAttribute(element, "AXRole"),
        ]
    }
    let data = try JSONSerialization.data(
        withJSONObject: ["error": "Work List pipeline opener was not exposed", "elements": elements],
        options: [.prettyPrinted, .sortedKeys]
    )
    try data.write(to: URL(fileURLWithPath: CommandLine.arguments[2]), options: .atomic)
    fputs("Work List pipeline opener was not exposed\n", stderr)
    exit(1)
}
audit.inspect(opener, scope: "work-list-opener")
guard press(opener) else {
    fputs("Work List pipeline opener could not be pressed\n", stderr)
    exit(1)
}
guard let pipelineRoot = waitForIdentifier("delivery-pipeline-view", timeout: 30) else {
    fputs("Pipeline HostView did not open from Work List\n", stderr)
    exit(1)
}

let pipelineElements = allElements().filter {
    var cursor: AXUIElement? = $0
    for _ in 0..<30 {
        if let current = cursor, CFEqual(current, pipelineRoot) { return true }
        guard let current = cursor, let parent = attribute(current, "AXParent") as! AXUIElement? else { return false }
        cursor = parent
    }
    return false
}
for element in pipelineElements { audit.inspect(element, scope: "pipeline") }

let identityWaitDeadline = Date().addingTimeInterval(30)
var identity: [String: Any] = [:]
repeat {
    identity = pipelineIdentity(from: allElements())
    if identity["result_version"] as? String != "",
       identity["facts_revision"] as? Int ?? 0 > 0,
       identity["ruleset_key"] as? String != "",
       identity["template_key"] as? String != "" {
        break
    }
    Thread.sleep(forTimeInterval: 0.2)
} while Date() < identityWaitDeadline
if identity["result_version"] as? String == "" || identity["facts_revision"] as? Int ?? 0 <= 0 {
    audit.issues.append("delivery-pipeline-identity did not expose result and facts revision")
}
if identity["ruleset_key"] as? String == "" || identity["template_key"] as? String == "" {
    audit.issues.append("delivery-pipeline-identity did not expose ruleset/template identities")
}
if let identityElement = waitForIdentifier("delivery-pipeline-identity", timeout: 1) {
    _ = AXUIElementPerformAction(identityElement, "AXScrollToVisible" as CFString)
}

func auditPopover(
    triggerIdentifier: String,
    requiredLabels: Set<String>,
    scope: String
) -> Bool {
    guard let trigger = find(identifier: triggerIdentifier), press(trigger) else { return false }
    var elements: [AXUIElement] = []
    var found = Set<String>()
    let deadline = Date().addingTimeInterval(3)
    repeat {
        Thread.sleep(forTimeInterval: 0.2)
        elements = allElements()
        found = Set(elements.map(label)).intersection(requiredLabels)
    } while found != requiredLabels && Date() < deadline
    for element in elements {
        let text = label(element)
        if requiredLabels.contains(text) { audit.inspect(element, scope: scope) }
    }
    let missing = requiredLabels.subtracting(found)
    if !missing.isEmpty {
        let sampleLabels = Array(Set(elements.map(label).filter { !$0.isEmpty })).sorted().prefix(30)
        audit.issues.append("\(scope) missing options: \(missing.sorted().joined(separator: ", ")); visible labels: \(sampleLabels.joined(separator: " | "))")
    }
    _ = press(trigger)
    Thread.sleep(forTimeInterval: 0.2)
    return missing.isEmpty
}

let nodeLabels: Set<String> = [
    "全部节点", "1. 需求补充", "2. 自动建群", "3. 需求评审", "4. 方案确认", "5. 责任确认",
    "6. 需求单与权限", "7. Issue 工单", "8. 修复及 Review", "9. PR 验收", "10. Merge",
    "11. 构建", "12. 构建产物验收", "13. 发布上传", "14. 一致性复核与文档", "15. 归档关闭",
]
let resultLabels: Set<String> = ["全部结果", "PASS", "FAIL", "UNKNOWN", "STALE", "WAITING"]
let nodesCovered = auditPopover(
    triggerIdentifier: "delivery-pipeline-node-filter",
    requiredLabels: nodeLabels,
    scope: "node-filter-popover"
)
let resultsCovered = auditPopover(
    triggerIdentifier: "delivery-pipeline-result-filter",
    requiredLabels: resultLabels,
    scope: "result-filter-popover"
)

let windows = allElements().filter { stringAttribute($0, "AXRole") == "AXWindow" }
if windows.isEmpty { audit.issues.append("application exposes no accessibility window") }
if !nodesCovered || !resultsCovered { audit.issues.append("not all filter controls were exposed") }

let requiredIdentifiers: Set<String> = [
    "work-item-open-pipeline",
    "delivery-pipeline-view",
    "delivery-pipeline-refresh",
    "delivery-pipeline-close",
    "delivery-pipeline-node-filter",
    "delivery-pipeline-result-filter",
    "delivery-stage-rail",
    "delivery-node-rail",
    "delivery-pipeline-matrix",
    "delivery-pipeline-identity",
]
let identifiers = Set(allElements().compactMap { value -> String? in
    let identifier = stringAttribute(value, "AXIdentifier")
    return identifier.isEmpty ? nil : identifier
})
let missingIdentifiers = requiredIdentifiers.subtracting(identifiers).sorted()
for identifier in missingIdentifiers { audit.issues.append("pipeline identifier missing: \(identifier)") }

let pipelineRootSize = sizeAttribute(pipelineRoot).map {
    ["width": Double($0.width), "height": Double($0.height)]
} ?? [:]
let payload: [String: Any] = [
    "audit_passed": audit.issues.isEmpty,
    "details": audit.details,
    "element_count": elementCount,
    "issues": Array(Set(audit.issues)).sorted(),
    "identity": identity,
    "pipeline_view_size": pipelineRootSize,
    "project_id": projectID,
    "anchor_object_id": anchorObjectID,
    "visible_texts": Array(Set(allElements().map(label).filter { !$0.isEmpty })).sorted(),
    "missing_identifiers": missingIdentifiers,
    "native_scroll_controls_exempted": audit.nativeScrollControls,
    "node_filter_covered": nodesCovered,
    "result_filter_covered": resultsCovered,
    "window_count": windows.count,
    "work_list_opener_covered": true,
]
let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
try data.write(to: URL(fileURLWithPath: CommandLine.arguments[2]), options: .atomic)
print(String(decoding: data, as: UTF8.self))
if !audit.issues.isEmpty { exit(1) }
