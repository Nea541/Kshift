import ApplicationServices
import CoreGraphics
import Foundation

let arguments = CommandLine.arguments
let isSelfTest = arguments.count >= 2 && arguments[1] == "--self-test"
let defaultMode = !isSelfTest && arguments.count == 6 && arguments[5] == "--default-mode"
let usage = "usage: audit-pipeline-accessibility <pid> <output.json> <project_id> <anchor_object_id> [--default-mode] | --self-test [output.json project_id anchor_object_id]"
func validInvocation(_ values: [String]) -> Bool {
    (values.count == 5 || (values.count == 6 && values[5] == "--default-mode"))
        && pid_t(values[1]) != nil && !values[2].isEmpty
        && !values[3].isEmpty && !values[4].isEmpty
}
guard isSelfTest || validInvocation(arguments)
else {
    fputs("\(usage)\n", stderr)
    exit(2)
}

let pid: pid_t = isSelfTest ? 0 : pid_t(arguments[1])!
let invocationProjectID = arguments.count <= 3 ? "" : arguments[3]
let invocationAnchorObjectID = arguments.count <= 4 ? "" : arguments[4]
let environment = ProcessInfo.processInfo.environment
let windowWaitSeconds = max(0, Double(environment["KSHIFT_AX_WINDOW_TIMEOUT_SECONDS"] ?? "") ?? 60)
let openerWaitSeconds = max(0, Double(environment["KSHIFT_AX_OPENER_TIMEOUT_SECONDS"] ?? "") ?? 60)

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

func includesAccessibilityWindow(_ roles: [String]) -> Bool {
    roles.contains("AXWindow")
}

func accessibilityWindow() -> AXUIElement? {
    let windows = allElements().filter { stringAttribute($0, "AXRole") == "AXWindow" }
    return windows.first { (attribute($0, "AXMain") as? Bool) == true } ?? windows.first
}

func waitForAccessibilityWindow(timeout: TimeInterval) -> AXUIElement? {
    let deadline = Date().addingTimeInterval(timeout)
    repeat {
        if let window = accessibilityWindow() { return window }
        Thread.sleep(forTimeInterval: 0.2)
    } while Date() < deadline
    return nil
}

func press(_ element: AXUIElement) -> Bool {
    _ = AXUIElementPerformAction(element, "AXScrollToVisible" as CFString)
    Thread.sleep(forTimeInterval: 0.1)
    return AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
}

func doubleAttribute(_ element: AXUIElement, _ name: String) -> Double? {
    guard let value = attribute(element, name) as? NSNumber else { return nil }
    return value.doubleValue
}

func descendant(of root: AXUIElement, matching predicate: (AXUIElement) -> Bool) -> AXUIElement? {
    resetWalk()
    var found: AXUIElement?
    walk(root) { element in
        if found == nil, predicate(element) { found = element }
    }
    return found
}

func pipelineScrollArea(containing pipelineRoot: AXUIElement) -> AXUIElement? {
    resetWalk()
    var areas: [AXUIElement] = []
    walk(pipelineRoot) { element in
        if stringAttribute(element, "AXRole") == "AXScrollArea" { areas.append(element) }
    }
    return areas.first { verticalScrollBar(in: $0) != nil } ?? areas.first
}

func verticalScrollBar(in scrollArea: AXUIElement) -> AXUIElement? {
    descendant(of: scrollArea) { element in
        let role = stringAttribute(element, "AXRole")
        if role == "AXVerticalScrollBar" { return true }
        guard role == "AXScrollBar" else { return false }
        let orientation = stringAttribute(element, "AXOrientation")
        return orientation.isEmpty || orientation.localizedCaseInsensitiveContains("vertical")
    }
}

func scrollValueChanged(before: Double?, after: Double?, target: Double) -> Bool {
    guard let before, let after else { return false }
    return abs(after - target) <= 0.001 && abs(after - before) > 0.001
}

func jsonOptionalNumber(_ value: Double?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

func setScrollBarValue(_ scrollBar: AXUIElement, target: Double) -> (before: Double?, after: Double?, changed: Bool) {
    let before = doubleAttribute(scrollBar, "AXValue")
    _ = AXUIElementSetAttributeValue(scrollBar, "AXValue" as CFString, NSNumber(value: target))
    let deadline = Date().addingTimeInterval(3)
    var after = doubleAttribute(scrollBar, "AXValue")
    repeat {
        after = doubleAttribute(scrollBar, "AXValue")
        if scrollValueChanged(before: before, after: after, target: target) {
            return (before, after, true)
        }
        Thread.sleep(forTimeInterval: 0.1)
    } while Date() < deadline
    return (before, after, false)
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

func pipelineIdentity(from labels: [String]) -> [String: Any] {
    let combined = labels.joined(separator: "\n")
    let footer = combined
    let projectID = regexCapture(#"project_id=([^\s;]+)"#, in: combined) ?? ""
    let anchorObjectID = regexCapture(#"anchor_object_id=([^\s;]+)"#, in: combined) ?? ""
    let result = regexCapture(#"result\s*=?\s*(sha256:[0-9a-fA-F]{64})"#, in: footer)
        ?? regexCapture(#"result\s*=?\s*(sha256:[0-9a-fA-F]{64})"#, in: combined)
    let rulesetKey = regexCapture(#"ruleset\s*=?\s*([^\s]+)\s+v[0-9]+"#, in: footer)
        ?? regexCapture(#"ruleset\s*=?\s*([^\s]+)\s+v[0-9]+"#, in: combined)
    let rulesetVersion = regexCapture(#"ruleset\s*=?\s*[^\s]+\s+v([0-9]+)"#, in: footer)
        ?? regexCapture(#"ruleset\s*=?\s*[^\s]+\s+v([0-9]+)"#, in: combined)
    let rulesetHash = regexCapture(#"ruleset\s*=?\s*[^\s]+\s+v[0-9]+\s+·\s+([0-9a-fA-F]{8})"#, in: footer)
        ?? regexCapture(#"ruleset\s*=?\s*[^\s]+\s+v[0-9]+\s+·\s+([0-9a-fA-F]{8})"#, in: combined)
    let templateKey = regexCapture(#"template\s*=?\s*([^\s]+)\s+v[0-9]+"#, in: footer)
        ?? regexCapture(#"template\s*=?\s*([^\s]+)\s+v[0-9]+"#, in: combined)
    let templateVersion = regexCapture(#"template\s*=?\s*[^\s]+\s+v([0-9]+)"#, in: footer)
        ?? regexCapture(#"template\s*=?\s*[^\s]+\s+v([0-9]+)"#, in: combined)
    let templateHash = regexCapture(#"template\s*=?\s*[^\s]+\s+v[0-9]+\s+·\s+([0-9a-fA-F]{8})"#, in: footer)
        ?? regexCapture(#"template\s*=?\s*[^\s]+\s+v[0-9]+\s+·\s+([0-9a-fA-F]{8})"#, in: combined)
    let facts = regexCapture(#"facts[_ ]*revision\s*=?\s*[rR]?([0-9]+)"#, in: combined)
    let factsRevision = facts.flatMap(UInt64.init)
    return [
        "project_id": projectID,
        "anchor_object_id": anchorObjectID,
        "result_version": result ?? "",
        "facts_revision": factsRevision.map { $0 as Any } ?? NSNull(),
        "ruleset_key": rulesetKey ?? "",
        "ruleset_version": rulesetVersion.flatMap(Int.init) ?? 0,
        "ruleset_hash": rulesetHash ?? "",
        "template_key": templateKey ?? "",
        "template_version": templateVersion.flatMap(Int.init) ?? 0,
        "template_hash": templateHash ?? "",
        "raw": footer,
    ]
}

func identityFromElements(_ elements: [AXUIElement]) -> [String: Any] {
    pipelineIdentity(from: elements.map(label).filter { !$0.isEmpty })
}

func identityIsReady(_ identity: [String: Any], identifier: String?, defaultMode: Bool) -> Bool {
    if defaultMode {
        return identifier == "delivery-pipeline-identity"
    }
    return identifier == "delivery-pipeline-acceptance-identity"
        && identity["result_version"] as? String != ""
        && identity["ruleset_key"] as? String != ""
        && identity["template_key"] as? String != ""
        && ((identity["facts_revision"] as? UInt64) ?? 0) > 0
}

if isSelfTest {
    let identity = pipelineIdentity(from: [
        "project_id=project-1 anchor_object_id=anchor-1 facts_revision=42 result=sha256:" + String(repeating: "a", count: 64) +
        " ruleset=delivery_pipeline_criteria v1 · 12345678 template=delivery_pipeline v1 · 87654321",
    ])
    let largeIdentity = pipelineIdentity(from: ["facts_revision=12328096674945167526"])
    let maxIdentity = pipelineIdentity(from: ["facts_revision=18446744073709551615"])
    let largeJSONPreserved: Bool = {
        guard let value = largeIdentity["facts_revision"],
              let data = try? JSONSerialization.data(withJSONObject: ["facts_revision": value], options: [.sortedKeys])
        else { return false }
        return String(decoding: data, as: UTF8.self) == "{\"facts_revision\":12328096674945167526}"
    }()
    let maxJSONPreserved: Bool = {
        guard let value = maxIdentity["facts_revision"],
              let data = try? JSONSerialization.data(withJSONObject: ["facts_revision": value], options: [.sortedKeys])
        else { return false }
        return String(decoding: data, as: UTF8.self) == "{\"facts_revision\":18446744073709551615}"
    }()
    let invocationValid = validInvocation(["audit-pipeline-accessibility", "42", "out.json", "project-1", "anchor-1"])
        && !validInvocation(["audit-pipeline-accessibility", "42", "out.json", "project-1"])
    let valid = (arguments.count == 2 || arguments.count == 5)
        && invocationValid
        && validInvocation(["audit-pipeline-accessibility", "42", "out.json", "project-1", "anchor-1", "--default-mode"])
        && identity["project_id"] as? String == "project-1"
        && identity["anchor_object_id"] as? String == "anchor-1"
        && identity["facts_revision"] as? UInt64 == 42
        && identity["result_version"] as? String == "sha256:" + String(repeating: "a", count: 64)
        && identity["ruleset_key"] as? String == "delivery_pipeline_criteria"
        && identity["ruleset_hash"] as? String == "12345678"
        && identity["template_key"] as? String == "delivery_pipeline"
        && identityIsReady([:], identifier: "delivery-pipeline-identity", defaultMode: true)
        && !identityIsReady([:], identifier: "delivery-pipeline-identity", defaultMode: false)
        && identityIsReady(identity, identifier: "delivery-pipeline-acceptance-identity", defaultMode: false)
        && largeIdentity["facts_revision"] as? UInt64 == 12_328_096_674_945_167_526
        && maxIdentity["facts_revision"] as? UInt64 == UInt64.max
        && largeJSONPreserved
        && maxJSONPreserved
        && !includesAccessibilityWindow(["AXApplication", "AXMenuBar"])
        && includesAccessibilityWindow(["AXApplication", "AXMenuBar", "AXWindow"])
        && scrollValueChanged(before: 0, after: 1, target: 1)
        && !scrollValueChanged(before: 1, after: 1, target: 1)
        && !scrollValueChanged(before: nil, after: 1, target: 1)
    guard valid else {
        fputs("audit-pipeline-accessibility self-test: FAIL\n", stderr)
        exit(1)
    }
    print("audit-pipeline-accessibility self-test: PASS")
    exit(0)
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

guard waitForAccessibilityWindow(timeout: windowWaitSeconds) != nil else {
    let elements = allElements().map { element -> [String: Any] in
        [
            "identifier": stringAttribute(element, "AXIdentifier"),
            "label": label(element),
            "role": stringAttribute(element, "AXRole"),
        ]
    }
    let payload: [String: Any] = [
        "error": "application exposed no AXWindow within \(Int(windowWaitSeconds))s",
        "elements": elements,
    ]
    if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) {
        try? data.write(to: URL(fileURLWithPath: CommandLine.arguments[2]), options: .atomic)
    }
    fputs("application exposed no AXWindow within \(Int(windowWaitSeconds))s\n", stderr)
    exit(1)
}

guard let opener = waitForIdentifier("work-item-open-pipeline", timeout: openerWaitSeconds) else {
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

// Acceptance must verify the user-visible refresh path. The first live read can
// legitimately observe a binding while its projection is still truncated; the
// refresh button re-reads the same locked project/anchor after the projection is
// stable. Capture identity only after this second request has settled.
Thread.sleep(forTimeInterval: 0.5)
guard let refresh = waitForIdentifier("delivery-pipeline-refresh", timeout: 30) else {
    fputs("Pipeline refresh control was not exposed\n", stderr)
    exit(1)
}
guard press(refresh) else {
    fputs("Pipeline refresh control could not be pressed\n", stderr)
    exit(1)
}
Thread.sleep(forTimeInterval: 0.5)
let refreshDeadline = Date().addingTimeInterval(30)
while find(identifier: "delivery-pipeline-refreshing") != nil && Date() < refreshDeadline {
    Thread.sleep(forTimeInterval: 0.1)
}
guard find(identifier: "delivery-pipeline-refreshing") == nil else {
    fputs("Pipeline refresh did not complete within 30s\n", stderr)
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

var pipelineScroll: [String: Any] = [:]
var identityScrollBar: AXUIElement?
if let scrollArea = pipelineScrollArea(containing: pipelineRoot) {
    if let scrollBar = verticalScrollBar(in: scrollArea) {
        identityScrollBar = scrollBar
        let bottom = setScrollBarValue(scrollBar, target: 1)
        pipelineScroll["bottom_before"] = jsonOptionalNumber(bottom.before)
        pipelineScroll["bottom_after"] = jsonOptionalNumber(bottom.after)
        pipelineScroll["bottom_changed"] = bottom.changed
        if !bottom.changed {
            audit.issues.append("pipeline vertical scrollbar AXValue did not change to 1")
        }
    } else {
        audit.issues.append("pipeline scroll area exposed no vertical scrollbar")
    }
} else {
    audit.issues.append("pipeline delivery-pipeline-view exposed no AXScrollArea")
}

let acceptanceIdentity = waitForIdentifier("delivery-pipeline-acceptance-identity", timeout: 30)
let defaultIdentity = waitForIdentifier("delivery-pipeline-identity", timeout: defaultMode ? 30 : 0.2)
let identityIdentifier = acceptanceIdentity != nil
    ? "delivery-pipeline-acceptance-identity"
    : (defaultIdentity != nil ? "delivery-pipeline-identity" : nil)
let acceptanceIdentifierPresent = acceptanceIdentity != nil
if identityIdentifier == nil {
    audit.issues.append("pipeline identity accessibility element missing after scroll to bottom")
} else if defaultMode && identityIdentifier != "delivery-pipeline-identity" {
    audit.issues.append("default mode did not expose delivery-pipeline-identity after scroll")
} else if !defaultMode && identityIdentifier != "delivery-pipeline-acceptance-identity" {
    audit.issues.append("acceptance mode did not expose delivery-pipeline-acceptance-identity after scroll")
}

let identityWaitDeadline = Date().addingTimeInterval(30)
var identity: [String: Any] = [:]
repeat {
    identity = identityFromElements(allElements())
    if identityIsReady(identity, identifier: identityIdentifier, defaultMode: defaultMode) {
        break
    }
    Thread.sleep(forTimeInterval: 0.2)
} while Date() < identityWaitDeadline
if !defaultMode {
    if identity["result_version"] as? String == "" || ((identity["facts_revision"] as? UInt64) ?? 0) == 0 {
        audit.issues.append("delivery-pipeline-identity did not expose result and facts revision")
    }
    if identity["ruleset_key"] as? String == "" || identity["template_key"] as? String == "" {
        audit.issues.append("delivery-pipeline-identity did not expose ruleset/template identities")
    }
}

if let identityScrollBar {
    let top = setScrollBarValue(identityScrollBar, target: 0)
    pipelineScroll["top_before"] = jsonOptionalNumber(top.before)
    pipelineScroll["top_after"] = jsonOptionalNumber(top.after)
    pipelineScroll["top_changed"] = top.changed
    if !top.changed {
        audit.issues.append("pipeline vertical scrollbar AXValue did not return to 0")
    }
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
let axProjectID = identity["project_id"] as? String ?? ""
let axAnchorObjectID = identity["anchor_object_id"] as? String ?? ""
if !defaultMode && (axProjectID.isEmpty || axAnchorObjectID.isEmpty) {
    audit.issues.append("delivery-pipeline-identity did not expose project_id/anchor_object_id")
}
if !defaultMode && !invocationProjectID.isEmpty && invocationProjectID != axProjectID {
    audit.issues.append("invocation project_id does not match actual App AX identity")
}
if !defaultMode && !invocationAnchorObjectID.isEmpty && invocationAnchorObjectID != axAnchorObjectID {
    audit.issues.append("invocation anchor_object_id does not match actual App AX identity")
}
if defaultMode {
    if identityIdentifier != "delivery-pipeline-identity" {
        audit.issues.append("default mode did not expose delivery-pipeline-identity")
    }
    if acceptanceIdentifierPresent {
        audit.issues.append("default mode exposed the acceptance-only AX identifier")
    }
    if axProjectID.isEmpty || axAnchorObjectID.isEmpty {
        let technical = allElements().map(label).contains { $0.contains("project_id=") || $0.contains("anchor_object_id=") }
        if technical {
            audit.issues.append("default mode exposed acceptance-only technical identifiers")
        }
    }
}
let payload: [String: Any] = [
    "pid": pid,
    "mode": defaultMode ? "default" : "acceptance",
    "audit_passed": audit.issues.isEmpty,
    "details": audit.details,
    "element_count": elementCount,
    "issues": Array(Set(audit.issues)).sorted(),
    "identity": identity,
    "identity_identifier": identityIdentifier ?? "",
    "acceptance_identifier_present": acceptanceIdentifierPresent,
    "pipeline_view_size": pipelineRootSize,
    "pipeline_scroll": pipelineScroll,
    "project_id": axProjectID,
    "anchor_object_id": axAnchorObjectID,
    "invocation_project_id": invocationProjectID,
    "invocation_anchor_object_id": invocationAnchorObjectID,
    "visible_texts": Array(Set(allElements().map(label).filter { !$0.isEmpty })).sorted(),
    "missing_identifiers": missingIdentifiers,
    "native_scroll_controls_exempted": audit.nativeScrollControls,
    "node_filter_covered": nodesCovered,
    "result_filter_covered": resultsCovered,
    "window_count": windows.count,
    "work_list_opener_covered": true,
    "refresh_invoked": true,
]
let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
try data.write(to: URL(fileURLWithPath: CommandLine.arguments[2]), options: .atomic)
print(String(decoding: data, as: UTF8.self))
if !audit.issues.isEmpty { exit(1) }
