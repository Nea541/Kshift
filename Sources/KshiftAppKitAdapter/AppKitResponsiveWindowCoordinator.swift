#if canImport(AppKit)
  import AppKit
  import Combine
  import Foundation
  import KshiftPresentation

  /// Coordinates the macOS host window with the viewport-driven adaptive shell.
  ///
  /// The coordinator owns only native window geometry and screen bounds. The
  /// layout decision remains in `KshiftAdaptiveLayoutState`, so the SwiftUI
  /// root and AppKit window never maintain two competing breakpoint states.
  @MainActor
  public final class AppKitResponsiveWindowCoordinator: NSObject, ObservableObject {
    public private(set) var layoutMode: KshiftAdaptiveLayoutMode = .desktop

    private weak var observedWindow: NSWindow?
    private var hasObservedLayoutMode = false
    private var lastDesktopContentSize: NSSize?
    private var minimumSizeGeneration = 0

    public override init() {
      super.init()
    }

    public func attach(to window: NSWindow?) {
      guard window !== observedWindow else { return }
      removeResizeObserver()
      observedWindow = window
      guard let window else {
        hasObservedLayoutMode = false
        return
      }

      if !hasObservedLayoutMode {
        layoutMode = KshiftAdaptiveLayoutState()
          .resolvedMode(forWidth: Double(window.contentLayoutRect.width))
        hasObservedLayoutMode = true
      }

      NotificationCenter.default.addObserver(
        self,
        selector: #selector(windowDidResize(_:)),
        name: NSWindow.didResizeNotification,
        object: window
      )

      if layoutMode == .desktop {
        applyMinimumSize(for: .desktop, to: window, reassertAfterLayout: true)
        let current = window.contentLayoutRect.size
        if current.width >= KshiftAdaptiveViewportMetrics.exitMobileMinimumWidth {
          lastDesktopContentSize = current
        }
      } else {
        applyMobileViewport(to: window)
      }
      trace("attach", window: window)
    }

    public func update(layoutMode newMode: KshiftAdaptiveLayoutMode) {
      guard let window = observedWindow else {
        layoutMode = newMode
        hasObservedLayoutMode = true
        return
      }

      if !hasObservedLayoutMode {
        hasObservedLayoutMode = true
        layoutMode = newMode
        if newMode == .mobile {
          applyMobileViewport(to: window)
        } else {
          applyMinimumSize(for: .desktop, to: window, reassertAfterLayout: true)
          let current = window.contentLayoutRect.size
          if current.width >= KshiftAdaptiveViewportMetrics.exitMobileMinimumWidth {
            lastDesktopContentSize = current
          }
        }
        trace("initial-layout", window: window)
        return
      }

      guard newMode != layoutMode else { return }
      let previousMode = layoutMode
      layoutMode = newMode

      if newMode == .mobile {
        if previousMode == .desktop, lastDesktopContentSize == nil {
          let current = window.contentLayoutRect.size
          if current.width >= KshiftAdaptiveViewportMetrics.exitMobileMinimumWidth {
            lastDesktopContentSize = current
          } else {
            lastDesktopContentSize = defaultDesktopContentSize()
          }
        }
        applyMobileViewport(to: window)
      } else {
        applyDesktopViewport(to: window)
      }
      trace("mode-\(newMode.rawValue)", window: window)
    }

    @objc private func windowDidResize(_ notification: Notification) {
      guard let window = notification.object as? NSWindow,
            window === observedWindow,
            layoutMode == .desktop
      else { return }
      let size = window.contentLayoutRect.size
      guard size.width >= KshiftAdaptiveViewportMetrics.exitMobileMinimumWidth,
            size.height >= KshiftAdaptiveViewportMetrics.minimumWindowHeight
      else { return }
      lastDesktopContentSize = size
      trace("desktop-resize", window: window)
    }

    private func applyMobileViewport(to window: NSWindow) {
      let viewport = KshiftAdaptiveViewportMetrics.mobileViewport(
        availableContentHeight: availableContentHeight(for: window)
      )
      applyMinimumSize(for: .mobile, to: window, reassertAfterLayout: true)
      setContentSize(
        NSSize(width: viewport.width, height: viewport.height),
        on: window
      )
    }

    private func applyDesktopViewport(to window: NSWindow) {
      applyMinimumSize(for: .desktop, to: window, reassertAfterLayout: true)
      let desired = lastDesktopContentSize ?? defaultDesktopContentSize()
      let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
      let maximum = contentSize(fitting: visible, for: window)
      let target = NSSize(
        width: min(
          max(desired.width, CGFloat(KshiftAdaptiveViewportMetrics.exitMobileMinimumWidth)),
          maximum.width
        ),
        height: min(
          max(desired.height, CGFloat(KshiftAdaptiveViewportMetrics.minimumWindowHeight)),
          maximum.height
        )
      )
      setContentSize(target, on: window)
    }

    private func setContentSize(_ size: NSSize, on window: NSWindow) {
      guard !window.styleMask.contains(.fullScreen) else { return }
      let oldFrame = window.frame
      let proposedFrame = window.frameRect(
        forContentRect: NSRect(origin: .zero, size: size)
      )
      var targetFrame = proposedFrame
      targetFrame.origin.x = oldFrame.midX - proposedFrame.width / 2
      targetFrame.origin.y = oldFrame.maxY - proposedFrame.height

      if let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
        let clampedX = min(
          max(targetFrame.origin.x, visible.minX),
          max(visible.minX, visible.maxX - targetFrame.width)
        )
        let clampedY = min(
          max(targetFrame.origin.y, visible.minY),
          max(visible.minY, visible.maxY - targetFrame.height)
        )
        targetFrame.origin = NSPoint(x: clampedX, y: clampedY)
      }

      // Apply the viewport lock synchronously. Animated frame changes can be
      // interrupted by SwiftUI's own layout pass, leaving a mobile shell stuck
      // at the old desktop width.
      window.setFrame(targetFrame, display: true, animate: false)
    }

    private func availableContentHeight(for window: NSWindow) -> CGFloat {
      let visibleHeight = window.screen?.visibleFrame.height
        ?? NSScreen.main?.visibleFrame.height
        ?? CGFloat(KshiftAdaptiveViewportMetrics.standardMobileViewport.height)
      let desired = NSSize(
        width: CGFloat(KshiftAdaptiveViewportMetrics.standardMobileViewport.width),
        height: CGFloat(KshiftAdaptiveViewportMetrics.standardMobileViewport.height)
      )
      let frameHeight = window.frameRect(forContentRect: NSRect(origin: .zero, size: desired)).height
      let chromeHeight = max(0, frameHeight - desired.height)
      let verticalMargin: CGFloat = 16
      return max(0, visibleHeight - chromeHeight - verticalMargin)
    }

    private func contentSize(fitting visibleFrame: NSRect?, for window: NSWindow) -> NSSize {
      guard let visibleFrame else {
        return NSSize(
          width: CGFloat(KshiftAdaptiveViewportMetrics.defaultDesktopViewport.width),
          height: CGFloat(KshiftAdaptiveViewportMetrics.defaultDesktopViewport.height)
        )
      }
      let contentRect = window.contentRect(forFrameRect: visibleFrame)
      return NSSize(
        width: max(
          CGFloat(KshiftAdaptiveViewportMetrics.exitMobileMinimumWidth),
          contentRect.width
        ),
        height: max(
          CGFloat(KshiftAdaptiveViewportMetrics.minimumWindowHeight),
          contentRect.height
        )
      )
    }

    private func defaultDesktopContentSize() -> NSSize {
      NSSize(
        width: CGFloat(KshiftAdaptiveViewportMetrics.defaultDesktopViewport.width),
        height: CGFloat(KshiftAdaptiveViewportMetrics.defaultDesktopViewport.height)
      )
    }

    private func applyMinimumSize(
      for mode: KshiftAdaptiveLayoutMode,
      to window: NSWindow,
      reassertAfterLayout: Bool
    ) {
      minimumSizeGeneration += 1
      let generation = minimumSizeGeneration
      applyMinimumSizeNow(for: mode, to: window)
      guard reassertAfterLayout else { return }

      Task { @MainActor [weak self, weak window] in
        guard let self, let window else { return }
        await Task.yield()
        guard self.minimumSizeGeneration == generation else { return }
        self.applyMinimumSizeNow(for: mode, to: window)
        try? await Task.sleep(for: .milliseconds(200))
        guard !Task.isCancelled, self.minimumSizeGeneration == generation else { return }
        self.applyMinimumSizeNow(for: mode, to: window)
      }
    }

    private func applyMinimumSizeNow(
      for mode: KshiftAdaptiveLayoutMode,
      to window: NSWindow
    ) {
      let contentMinimum = contentMinSize(for: mode)
      window.contentMinSize = contentMinimum
      window.minSize = window.frameRect(
        forContentRect: NSRect(origin: .zero, size: contentMinimum)
      ).size
    }

    private func trace(_ event: String, window: NSWindow?) {
      #if DEBUG
        guard ProcessInfo.processInfo.environment["KSHIFT_ADAPTIVE_WINDOW_TRACE"] == "1",
              let window
        else { return }
        let content = window.contentLayoutRect
        let line = String(
          format: "adaptive-window event=%@ mode=%@ content=%.1fx%.1f contentMin=%.1fx%.1f minSize=%.1fx%.1f frame=%.1fx%.1f\n",
          event,
          layoutMode.rawValue,
          content.width,
          content.height,
          window.contentMinSize.width,
          window.contentMinSize.height,
          window.minSize.width,
          window.minSize.height,
          window.frame.width,
          window.frame.height
        )
        FileHandle.standardError.write(Data(line.utf8))
      #endif
    }

    private func contentMinSize(for mode: KshiftAdaptiveLayoutMode) -> NSSize {
      switch mode {
      case .desktop:
        return NSSize(
          width: CGFloat(KshiftAdaptiveViewportMetrics.minimumWindowWidth),
          height: CGFloat(KshiftAdaptiveViewportMetrics.minimumWindowHeight)
        )
      case .mobile:
        return NSSize(
          width: CGFloat(KshiftAdaptiveViewportMetrics.mobileMinimumWidth),
          height: CGFloat(KshiftAdaptiveViewportMetrics.minimumWindowHeight)
        )
      }
    }

    private func removeResizeObserver() {
      guard let observedWindow else { return }
      NotificationCenter.default.removeObserver(
        self,
        name: NSWindow.didResizeNotification,
        object: observedWindow
      )
    }
  }
#endif
