import KshiftPresentation
import SwiftUI

private struct KshiftAdaptiveLayoutModeKey: EnvironmentKey {
  static let defaultValue: KshiftAdaptiveLayoutMode = .desktop
}

extension EnvironmentValues {
  var kshiftAdaptiveLayoutMode: KshiftAdaptiveLayoutMode {
    get { self[KshiftAdaptiveLayoutModeKey.self] }
    set { self[KshiftAdaptiveLayoutModeKey.self] = newValue }
  }
}
