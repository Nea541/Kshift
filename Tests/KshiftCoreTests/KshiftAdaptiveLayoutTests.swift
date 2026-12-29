import KshiftPresentation
import XCTest

final class KshiftAdaptiveLayoutTests: XCTestCase {
  func testModeIsDesktopByDefault() {
    let state = KshiftAdaptiveLayoutState()

    XCTAssertEqual(state.mode, .desktop)
    XCTAssertFalse(state.mode.usesCompactLayout)
  }

  func testEnteringMobileUsesInclusive768Threshold() {
    var state = KshiftAdaptiveLayoutState(mode: .desktop)

    let atThreshold = state.update(width: 768)

    XCTAssertTrue(atThreshold.didChange)
    XCTAssertEqual(atThreshold.previousMode, .desktop)
    XCTAssertEqual(atThreshold.currentMode, .mobile)
    XCTAssertEqual(state.mode, .mobile)
  }

  func testHysteresisKeepsCurrentModeBetween769And799() {
    var desktop = KshiftAdaptiveLayoutState(mode: .desktop)
    for width in [799.0, 780.0, 769.0] {
      let transition = desktop.update(width: width)
      XCTAssertFalse(transition.didChange, "desktop must not enter mobile at \(width)")
      XCTAssertEqual(desktop.mode, .desktop)
    }

    var mobile = KshiftAdaptiveLayoutState(mode: .mobile)
    for width in [769.0, 780.0, 799.0] {
      let transition = mobile.update(width: width)
      XCTAssertFalse(transition.didChange, "mobile must not return to desktop at \(width)")
      XCTAssertEqual(mobile.mode, .mobile)
    }
  }

  func testExitToDesktopUsesInclusive800Threshold() {
    var state = KshiftAdaptiveLayoutState(mode: .mobile)

    let transition = state.update(width: 800)

    XCTAssertTrue(transition.didChange)
    XCTAssertEqual(transition.previousMode, .mobile)
    XCTAssertEqual(transition.currentMode, .desktop)
    XCTAssertEqual(state.mode, .desktop)
  }

  func testResolvedModeDoesNotMutateStoredMode() {
    let state = KshiftAdaptiveLayoutState(mode: .desktop)

    XCTAssertEqual(state.resolvedMode(forWidth: 402), .mobile)
    XCTAssertEqual(state.mode, .desktop)
  }

  func testSystemCompactTraitOverridesWideLandscapeWidth() {
    var state = KshiftAdaptiveLayoutState(mode: .desktop)

    let transition = state.update(width: 900, systemCompactOverride: true)

    XCTAssertTrue(transition.didChange)
    XCTAssertEqual(transition.currentMode, .mobile)
    XCTAssertEqual(state.resolvedMode(forWidth: 1_200, systemCompactOverride: true), .mobile)
  }

  func testStandardMobileViewportAndHeightClamp() {
    XCTAssertEqual(KshiftAdaptiveViewportMetrics.enterMobileMaximumWidth, 768)
    XCTAssertEqual(KshiftAdaptiveViewportMetrics.exitMobileMinimumWidth, 800)
    XCTAssertEqual(KshiftAdaptiveViewportMetrics.hysteresisWidthRange, 769...799)
    XCTAssertEqual(KshiftAdaptiveViewportMetrics.standardMobileViewport.width, 402)
    XCTAssertEqual(KshiftAdaptiveViewportMetrics.standardMobileViewport.height, 874)

    XCTAssertEqual(
      KshiftAdaptiveViewportMetrics.mobileViewport(availableContentHeight: 1_000),
      KshiftViewportSize(width: 402, height: 874)
    )
    XCTAssertEqual(
      KshiftAdaptiveViewportMetrics.mobileViewport(availableContentHeight: 720),
      KshiftViewportSize(width: 402, height: 720)
    )
    XCTAssertEqual(
      KshiftAdaptiveViewportMetrics.mobileViewport(availableContentHeight: 200),
      KshiftViewportSize(width: 402, height: 480)
    )
  }

  func testStateContractClassifiesRetainedAndResettableState() {
    XCTAssertEqual(
      Set(KshiftAdaptiveLayoutTransition.retainedState),
      ["route", "formDraft", "scrollAnchor"]
    )
    XCTAssertEqual(
      Set(KshiftAdaptiveLayoutTransition.resettableState),
      ["popover", "temporaryMenu", "unpinnedSidebar"]
    )
  }
}
