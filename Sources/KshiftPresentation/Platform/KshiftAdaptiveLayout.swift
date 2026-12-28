import Foundation

/// Viewport-driven layout mode shared by the macOS and iOS SwiftUI shells.
///
/// The mode is derived only from available container width. It never depends on
/// hardware identity, device name, or the platform's default size class.
public enum KshiftAdaptiveLayoutMode: String, CaseIterable, Equatable, Sendable {
  case desktop
  case mobile

  public var usesCompactLayout: Bool { self == .mobile }
}

public struct KshiftViewportSize: Equatable, Sendable {
  public let width: Double
  public let height: Double

  public init(width: Double, height: Double) {
    self.width = width
    self.height = height
  }
}

public enum KshiftAdaptiveViewportMetrics {
  /// Enter mobile when the container crosses down to this width or below.
  public static let enterMobileMaximumWidth: Double = 768
  /// Return to desktop only when the container grows to this width or above.
  public static let exitMobileMinimumWidth: Double = 800
  public static let hysteresisWidthRange: ClosedRange<Double> = 769...799

  /// Standard iPhone-like logical viewport used for desktop-side mobile preview.
  public static let standardMobileViewport = KshiftViewportSize(width: 402, height: 874)
  public static let defaultDesktopViewport = KshiftViewportSize(width: 1_180, height: 800)
  public static let minimumWindowWidth: Double = 360
  public static let minimumWindowHeight: Double = 480
  public static let mobileMinimumWidth: Double = standardMobileViewport.width

  public static func clampedMobileHeight(availableContentHeight: Double) -> Double {
    guard availableContentHeight.isFinite, availableContentHeight > 0 else {
      return standardMobileViewport.height
    }
    return max(minimumWindowHeight, min(standardMobileViewport.height, availableContentHeight))
  }

  public static func mobileViewport(availableContentHeight: Double) -> KshiftViewportSize {
    KshiftViewportSize(
      width: standardMobileViewport.width,
      height: clampedMobileHeight(availableContentHeight: availableContentHeight)
    )
  }
}

public struct KshiftAdaptiveLayoutTransition: Equatable, Sendable {
  public let previousMode: KshiftAdaptiveLayoutMode
  public let currentMode: KshiftAdaptiveLayoutMode

  public var didChange: Bool { previousMode != currentMode }

  /// State that survives a shell transition. The owner lives outside the shell
  /// (WorkspaceModel, AppModel, ProjectTabSession, WorkListSession).
  public static let retainedState = ["route", "formDraft", "scrollAnchor"]

  /// One-shot UI chrome that may be dismissed when the shell changes shape.
  public static let resettableState = ["popover", "temporaryMenu", "unpinnedSidebar"]
}

public struct KshiftAdaptiveLayoutState: Equatable, Sendable {
  public private(set) var mode: KshiftAdaptiveLayoutMode

  public init(mode: KshiftAdaptiveLayoutMode = .desktop) {
    self.mode = mode
  }

  /// Resolves the current mode without mutating state. A desktop shell entered
  /// at 790pt stays desktop; a mobile shell dragged to 790pt stays mobile.
  ///
  /// On iOS, a system compact trait (for example an iPhone in landscape or an
  /// iPad Split View) is authoritative and must not become desktop merely
  /// because the physical window is wider than the macOS breakpoint.
  public func resolvedMode(
    forWidth width: Double,
    systemCompactOverride: Bool = false
  ) -> KshiftAdaptiveLayoutMode {
    if systemCompactOverride {
      return .mobile
    }
    guard width.isFinite, width > 0 else { return mode }
    if width <= KshiftAdaptiveViewportMetrics.enterMobileMaximumWidth {
      return .mobile
    }
    if width >= KshiftAdaptiveViewportMetrics.exitMobileMinimumWidth {
      return .desktop
    }
    return mode
  }

  @discardableResult
  public mutating func update(
    width: Double,
    systemCompactOverride: Bool = false
  ) -> KshiftAdaptiveLayoutTransition {
    let previous = mode
    mode = resolvedMode(forWidth: width, systemCompactOverride: systemCompactOverride)
    return KshiftAdaptiveLayoutTransition(previousMode: previous, currentMode: mode)
  }
}
