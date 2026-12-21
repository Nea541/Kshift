import ApplicationServices
import CoreGraphics
import Foundation

guard CommandLine.arguments.count == 3 || CommandLine.arguments.count == 4,
      let pid = pid_t(CommandLine.arguments[1])
else {
  fputs("usage: audit-macos-accessibility <pid> <output.json> [expected_id,expected_id]\n", stderr)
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
  else {
    return nil
  }
  var size = CGSize.zero
  guard AXValueGetValue(value as! AXValue, .cgSize, &size) else { return nil }
  return size
}

func actions(_ element: AXUIElement) -> [String] {
  var names: CFArray?
  guard AXUIElementCopyActionNames(element, &names) == .success else { return [] }
  return names as? [String] ?? []
}

func isApplicationAccessibilityIdentifier(_ value: String) -> Bool {
  guard let first = value.first, first.isLowercase else { return false }
  guard value.contains("-") || value.contains("_") else { return false }
  return value.allSatisfy {
    $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "."
  }
}

func isAppKitSystemIdentifier(_ value: String) -> Bool {
  !value.isEmpty && !isApplicationAccessibilityIdentifier(value)
}

let defaultExpectedIdentifiers: Set<String> = [
  "filter-button",
  "schedule-density",
  "schedule-next",
  "schedule-previous",
  "schedule-settings",
  "schedule-today",
  "settings-button",
  "sort-menu",
  "toolbar-add-task",
]
let expectedIdentifiers: Set<String> = {
  guard CommandLine.arguments.count == 4 else { return defaultExpectedIdentifiers }
  return Set(
    CommandLine.arguments[3]
      .split(separator: ",")
      .map(String.init)
      .filter { !$0.isEmpty }
  )
}()
let interactiveRoles: Set<String> = [
  "AXButton",
  "AXCheckBox",
  "AXLink",
  "AXMenuButton",
  "AXPopUpButton",
  "AXRadioButton",
  "AXSlider",
  "AXTextField",
]
let actionableRoles: Set<String> = [
  "AXButton",
  "AXCheckBox",
  "AXMenuButton",
  "AXPopUpButton",
  "AXRadioButton",
]
let nativeWindowChrome: Set<String> = [
  "AXCloseButton",
  "AXFullScreenButton",
  "AXMinimizeButton",
  "AXZoomButton",
]
let nativeStepper: Set<String> = ["AXDecrementArrow", "AXIncrementArrow"]
let nativeScrollChrome: Set<String> = ["AXDecrementPage", "AXIncrementPage"]

// AppKit's graphical DatePicker owns its month-navigation buttons and exposes
// them as ~7x7 controls with empty identifiers below AXDateTimeArea. They are
// system-rendered and cannot be resized; exempt only those descendants from the
// application hit-target check.

var roleCounts: [String: Int] = [:]
var issues: [String] = []
var exemptions: [String: Int] = [:]
var identifiers = Set<String>()
var identifierCounts: [String: Int] = [:]
var visited = Set<CFHashCode>()
var elementCount = 0
var interactiveElementCount = 0
var windowCount = 0

func visit(
  _ element: AXUIElement,
  depth: Int,
  parentSize: CGSize? = nil,
  insideNativeDateTimeArea: Bool = false
) {
  guard depth <= 30, elementCount < 10_000 else { return }
  let hash = CFHash(element)
  guard visited.insert(hash).inserted else { return }
  elementCount += 1

  let role = stringAttribute(element, "AXRole")
  let subrole = stringAttribute(element, "AXSubrole")
  let identifier = stringAttribute(element, "AXIdentifier")
  roleCounts[role, default: 0] += 1
  if !identifier.isEmpty {
    identifiers.insert(identifier)
    if isApplicationAccessibilityIdentifier(identifier) {
      identifierCounts[identifier, default: 0] += 1
    }
  }
  if role == "AXWindow" { windowCount += 1 }

  if interactiveRoles.contains(role) {
    interactiveElementCount += 1
    let label = [
      stringAttribute(element, "AXTitle"),
      stringAttribute(element, "AXDescription"),
      stringAttribute(element, "AXHelp"),
      stringAttribute(element, "AXValue"),
      stringAttribute(element, "AXPlaceholderValue"),
    ].first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? ""

    if nativeWindowChrome.contains(subrole) {
      exemptions["native-window-chrome", default: 0] += 1
    } else if nativeStepper.contains(subrole) {
      exemptions["native-stepper", default: 0] += 1
    } else if nativeScrollChrome.contains(subrole) {
      exemptions["native-scroll-chrome", default: 0] += 1
    } else if label.isEmpty {
      issues.append("\(role) id=\(identifier) subrole=\(subrole) has no accessible label")
    }

    if insideNativeDateTimeArea, identifier.isEmpty {
      exemptions["native-date-picker", default: 0] += 1
    } else if !nativeWindowChrome.contains(subrole), !nativeStepper.contains(subrole),
              !nativeScrollChrome.contains(subrole), !isAppKitSystemIdentifier(identifier),
              let ownSize = sizeAttribute(element) {
      let effectiveSize = (role == "AXTextField"
        && (ownSize.width < 20 || ownSize.height < 20)
        && parentSize != nil)
        ? parentSize!
        : ownSize
      if effectiveSize.width < 20 || effectiveSize.height < 20 {
        issues.append(
          "\(role) id=\(identifier) target is smaller than 20x20: "
            + "\(Int(effectiveSize.width))x\(Int(effectiveSize.height))"
        )
      }
    }

    if actionableRoles.contains(role), actions(element).isEmpty {
      issues.append("\(role) id=\(identifier) exposes no accessibility action")
    }
  }

  if let children = attribute(element, "AXChildren") as? [AXUIElement] {
    let childParentSize = sizeAttribute(element)
    let childInsideNativeDateTimeArea = insideNativeDateTimeArea || role == "AXDateTimeArea"
    for child in children {
      visit(
        child,
        depth: depth + 1,
        parentSize: childParentSize,
        insideNativeDateTimeArea: childInsideNativeDateTimeArea
      )
    }
  }
}

visit(AXUIElementCreateApplication(pid), depth: 0)
if windowCount == 0 {
  issues.append("application exposes no accessibility window")
}
let missingIdentifiers = expectedIdentifiers.subtracting(identifiers).sorted()
for identifier in missingIdentifiers {
  issues.append("core accessibility identifier is missing: \(identifier)")
}
let duplicateIdentifiers = identifierCounts
  .filter { $0.value > 1 }
  .keys
  .sorted()
for identifier in duplicateIdentifiers {
  issues.append(
    "accessibility identifier is duplicated: \(identifier) "
      + "(count \(identifierCounts[identifier, default: 0]))"
  )
}

let payload: [String: Any] = [
  "audit_passed": issues.isEmpty,
  "element_count": elementCount,
  "exemptions": exemptions,
  "expected_identifiers": expectedIdentifiers.sorted(),
  "duplicate_identifiers": duplicateIdentifiers,
  "interactive_element_count": interactiveElementCount,
  "issue_count": issues.count,
  "issues": Array(Set(issues)).sorted(),
  "missing_identifiers": missingIdentifiers,
  "role_counts": roleCounts,
  "scope": "external-ax-tree",
  "window_count": windowCount,
]
let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
try data.write(to: URL(fileURLWithPath: CommandLine.arguments[2]), options: .atomic)
print(String(data: data, encoding: .utf8)!)
