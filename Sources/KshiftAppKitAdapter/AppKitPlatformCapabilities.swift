#if canImport(AppKit)
  import AppKit
  import Foundation
  import Security
  import UniformTypeIdentifiers
  import KshiftPresentation

  @MainActor
  public final class AppKitPlatformCapabilities: KshiftPlatformCapabilities {
    public let platform: KshiftPlatform = .macOS
    public let fetchReleaseResource: KshiftUpdateService.Fetch = { url in
      let (data, response) = try await URLSession.shared.data(from: url)
      guard let response = response as? HTTPURLResponse else {
        throw KshiftUpdateError.network("Expected an HTTP release response.")
      }
      return (data, response.statusCode)
    }

    private let openURLHandler: (URL) -> Bool
    private let feedbackHandler: (KshiftPlatformFeedback) -> Void
    private let currentApplicationURL: URL
    private let currentBundleIdentifier: String
    private let launchApplication: (URL) -> Bool
    private let terminateApplication: () -> Void
    private let launchInstallHelper: @MainActor (_ current: URL, _ staged: URL, _ root: URL) throws -> Void
    private let temporaryDirectory: URL
    private var quietInstallPlan: QuietInstallPlan?

    private struct QuietInstallPlan {
      let version: KshiftVersion
      let stagedApp: URL
      let root: URL
      let observer: NSObjectProtocol
    }

    public init(
      openURLHandler: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) },
      feedbackHandler: @escaping (KshiftPlatformFeedback) -> Void = { feedback in
        let pattern: NSHapticFeedbackManager.FeedbackPattern =
          switch feedback {
          case .selection:
            .alignment
          case .success:
            .levelChange
          case .error:
            .generic
          }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
      },
      currentApplicationURL: URL = Bundle.main.bundleURL,
      currentBundleIdentifier: String = Bundle.main.bundleIdentifier ?? "com.wyz541.kshift.mac",
      launchApplication: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) },
      terminateApplication: @escaping () -> Void = { NSApp.terminate(nil) },
      launchInstallHelper: (@MainActor (_ current: URL, _ staged: URL, _ root: URL) throws -> Void)? = nil,
      temporaryDirectory: URL = FileManager.default.temporaryDirectory
    ) {
      self.openURLHandler = openURLHandler
      self.feedbackHandler = feedbackHandler
      self.currentApplicationURL = currentApplicationURL
      self.currentBundleIdentifier = currentBundleIdentifier
      self.launchApplication = launchApplication
      self.terminateApplication = terminateApplication
      self.launchInstallHelper = launchInstallHelper ?? { current, staged, root in
        try AppKitPlatformCapabilities.launchSelfInstallHelper(
          current: current,
          staged: staged,
          root: root
        )
      }
      self.temporaryDirectory = temporaryDirectory
    }

    public func installScrollWheelRouting() {
      AppKitScrollWheelRouter.shared.install()
    }

    public func openExternalURL(_ url: URL) async -> Bool {
      openURLHandler(url)
    }

    public func perform(_ feedback: KshiftPlatformFeedback) {
      feedbackHandler(feedback)
    }

    public func exportImage(_ data: Data, suggestedFilename: String) async -> Bool {
      let panel = NSSavePanel()
      panel.allowedContentTypes = [.png]
      panel.nameFieldStringValue = suggestedFilename
      panel.canCreateDirectories = true
      guard panel.runModal() == .OK, let url = panel.url else {
        return false
      }
      do {
        try data.write(to: url, options: .atomic)
        return true
      } catch {
        return false
      }
    }

    public func prepareAutomaticInstall(
      _ candidate: KshiftUpdateCandidate,
      data: Data
    ) async -> KshiftUpdateInstallationResult {
      guard hasValidMacOSSignature(candidate) else {
        return .rejected("该版本没有有效的 macOS 签名。")
      }
      guard candidate.asset.name.lowercased().hasSuffix(".zip") else {
        return .unsupported("该更新包需要手动运行安装程序，不能在退出时自动替换。")
      }
      guard canSelfInstall(candidate: candidate) else {
        return .unsupported("当前构建位于只读或开发位置，无法在退出时自动替换；请手动打开安装程序或发布页。")
      }

      do {
        if let existing = quietInstallPlan, existing.version == candidate.version {
          return .scheduled
        }
        cancelAutomaticInstall()
        let root = try writeUpdatePayload(data, name: candidate.asset.name)
        let stagedApp = try extractApplication(from: root, candidate: candidate)
        let observer = NotificationCenter.default.addObserver(
          forName: NSApplication.willTerminateNotification,
          object: nil,
          queue: .main
        ) { [weak self] _ in
          _ = MainActor.assumeIsolated {
            self?.applyQuietInstallOnTermination()
          }
        }
        quietInstallPlan = QuietInstallPlan(
          version: candidate.version,
          stagedApp: stagedApp,
          root: root,
          observer: observer
        )
        return .scheduled
      } catch {
        return .rejected(error.localizedDescription)
      }
    }

    public func cancelAutomaticInstall() {
      guard let plan = quietInstallPlan else { return }
      quietInstallPlan = nil
      NotificationCenter.default.removeObserver(plan.observer)
      try? FileManager.default.removeItem(at: plan.root)
    }

    @discardableResult
    func applyQuietInstallOnTermination() -> Bool {
      guard let plan = quietInstallPlan else { return false }
      quietInstallPlan = nil
      NotificationCenter.default.removeObserver(plan.observer)
      do {
        try launchInstallHelper(currentApplicationURL, plan.stagedApp, plan.root)
        return true
      } catch {
        try? FileManager.default.removeItem(at: plan.root)
        return false
      }
    }

    public func installUpdate(_ candidate: KshiftUpdateCandidate, data: Data) async -> KshiftUpdateInstallationResult {
      guard hasValidMacOSSignature(candidate) else {
        return .rejected("该版本没有有效的 macOS 签名。")
      }

      do {
        if candidate.asset.name.lowercased().hasSuffix(".zip"),
           let plan = quietInstallPlan,
           plan.version == candidate.version {
          guard applyQuietInstallOnTermination() else {
            return .rejected("无法启动更新安装程序，请稍后重试。")
          }
          terminateApplication()
          return .installed
        }
        if quietInstallPlan != nil {
          cancelAutomaticInstall()
        }
        let root = try writeUpdatePayload(data, name: candidate.asset.name)
        if candidate.asset.name.lowercased().hasSuffix(".zip") {
          let stagedApp = try extractApplication(from: root, candidate: candidate)
          guard canSelfInstall(candidate: candidate) else {
            try? FileManager.default.removeItem(at: root)
            guard launchApplication(candidate.distributionURL) else {
              return .rejected("macOS 无法打开已批准的发布页面。")
            }
            return .opened
          }
          try scheduleSelfInstall(stagedApp: stagedApp, root: root)
          terminateApplication()
          return .installed
        }

        let installer = root.appendingPathComponent(candidate.asset.name)
        guard verifyInstallerSignature(at: installer) else {
          try? FileManager.default.removeItem(at: root)
          return .rejected("下载的安装程序签名无效。")
        }
        guard launchApplication(installer) else {
          try? FileManager.default.removeItem(at: root)
          return .rejected("macOS 无法打开已批准的安装程序。")
        }
        return .opened
      } catch {
        return .rejected(error.localizedDescription)
      }
    }

    private func hasValidMacOSSignature(_ candidate: KshiftUpdateCandidate) -> Bool {
      let developerID =
        candidate.manifest.signingStatus == "signed"
        && ["signed", "notarized"].contains(candidate.asset.signingStatus)
      let adHoc = candidate.manifest.signingStatus == "ad-hoc" && candidate.asset.signingStatus == "ad-hoc"
      return developerID || adHoc
    }

    private func writeUpdatePayload(_ data: Data, name: String) throws -> URL {
      let safeName = URL(fileURLWithPath: name).lastPathComponent
      guard !safeName.isEmpty, safeName != ".", safeName != "..", safeName == name else {
        throw KshiftUpdateError.installationFailed("更新包文件名不安全。")
      }
      let root = temporaryDirectory
        .appendingPathComponent("KshiftUpdate-\(UUID().uuidString)", isDirectory: true)
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
      try data.write(to: root.appendingPathComponent(safeName), options: .atomic)
      return root
    }

    func extractApplication(
      from root: URL,
      candidate: KshiftUpdateCandidate
    ) throws -> URL {
      let payload = root.appendingPathComponent(candidate.asset.name)
      let staging = root.appendingPathComponent("Extracted", isDirectory: true)
      try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
      let ditto = Process()
      ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
      ditto.arguments = ["-x", "-k", payload.path, staging.path]
      try ditto.run()
      ditto.waitUntilExit()
      guard ditto.terminationStatus == 0 else {
        throw KshiftUpdateError.installationFailed("无法解压更新包。")
      }
      let children = try FileManager.default.contentsOfDirectory(
        at: staging,
        includingPropertiesForKeys: [.isDirectoryKey],
        options: [.skipsHiddenFiles]
      )
      guard let app = children.first(where: { $0.pathExtension.lowercased() == "app" }) else {
        throw KshiftUpdateError.installationFailed("更新包中不包含应用程序。")
      }
      guard let bundle = Bundle(url: app),
            bundle.bundleIdentifier == currentBundleIdentifier,
            bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
              == candidate.manifest.version.description,
            verifyCodeSignature(at: app)
      else {
        throw KshiftUpdateError.signatureInvalid(
          "解压后的应用标识、版本或代码签名与发布不匹配。"
        )
      }
      return app
    }

    func canSelfInstall(candidate: KshiftUpdateCandidate) -> Bool {
      guard currentApplicationURL.pathExtension.lowercased() == "app",
            !currentApplicationURL.path.contains("/DerivedData/"),
            !currentApplicationURL.path.contains("/.build/"),
            FileManager.default.fileExists(atPath: currentApplicationURL.path),
            FileManager.default.isWritableFile(
              atPath: currentApplicationURL.deletingLastPathComponent().path
            )
      else {
        return false
      }
      guard let bundle = Bundle(url: currentApplicationURL),
            bundle.bundleIdentifier == currentBundleIdentifier,
            (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String) != "Kshift Dev",
            let currentVersionText = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            let currentVersion = try? KshiftVersion(currentVersionText),
            candidate.manifest.version > currentVersion
      else {
        return false
      }
      return true
    }

    private func scheduleSelfInstall(stagedApp: URL, root: URL) throws {
      try launchInstallHelper(currentApplicationURL, stagedApp, root)
    }

    private static func launchSelfInstallHelper(
      current: URL,
      staged: URL,
      root: URL
    ) throws {
      let backup = root.appendingPathComponent("Previous.app", isDirectory: true)
      let script = Self.selfInstallScript()
      let process = Process()
      process.executableURL = URL(fileURLWithPath: "/bin/sh")
      process.arguments = [
        "-c",
        script,
        "kshift-update",
        String(ProcessInfo.processInfo.processIdentifier),
        current.path,
        staged.path,
        backup.path,
        root.path,
        "/usr/bin/open",
      ]
      try process.run()
    }

    static func selfInstallScript() -> String {
      """
      set -u
      pid="$1"
      current="$2"
      staged="$3"
      backup="$4"
      cleanup="$5"
      launcher="$6"
      attempts=0
      while kill -0 "$pid" 2>/dev/null; do
        attempts=$((attempts + 1))
        if [ "$attempts" -ge 600 ]; then
          exit 1
        fi
        sleep 0.2
      done
      moved_backup=0
      if [ -e "$current" ]; then
        if ! mv "$current" "$backup"; then
          exit 1
        fi
        moved_backup=1
      fi
      if /usr/bin/ditto "$staged" "$current" && "$launcher" -n "$current"; then
        rm -rf "$backup" "$cleanup"
        exit 0
      fi
      rm -rf "$current"
      if [ "$moved_backup" = "1" ] && [ -e "$backup" ]; then
        mv "$backup" "$current"
      fi
      exit 1
      """
    }

    public func printHTML(_ html: String, jobName: String) async -> Bool {
      guard let data = html.data(using: .utf8) else {
        return false
      }
      do {
        let attributed = try NSAttributedString(
          data: data,
          options: [
            .documentType: NSAttributedString.DocumentType.html,
            .characterEncoding: String.Encoding.utf8.rawValue,
          ],
          documentAttributes: nil
        )
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 612, height: 792))
        textView.textStorage?.setAttributedString(attributed)
        let operation = NSPrintOperation(view: textView)
        operation.jobTitle = jobName
        operation.showsPrintPanel = true
        operation.showsProgressPanel = true
        return operation.run()
      } catch {
        return false
      }
    }

    func verifyInstallerSignature(at url: URL) -> Bool {
      switch url.pathExtension.lowercased() {
      case "app":
        return verifyCodeSignature(at: url)
      case "dmg":
        return verifyDiskImageSignature(at: url)
      case "pkg":
        return runSecurityAssessment(at: url, type: "install")
      case "zip":
        let extractionDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KshiftUpdateExtract", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: extractionDirectory) }
        do {
          try FileManager.default.createDirectory(at: extractionDirectory, withIntermediateDirectories: true)
          let unzip = Process()
          unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
          unzip.arguments = ["-q", "-o", url.path, "-d", extractionDirectory.path]
          try unzip.run()
          unzip.waitUntilExit()
          guard unzip.terminationStatus == 0,
                let app = FileManager.default.enumerator(at: extractionDirectory, includingPropertiesForKeys: nil)?
                    .compactMap({ $0 as? URL })
                    .first(where: { $0.pathExtension == "app" })
          else { return false }
          return verifyCodeSignature(at: app)
        } catch {
          return false
        }
      default:
        return false
      }
    }

    private func verifyDiskImageSignature(at url: URL) -> Bool {
      let mountPoint = FileManager.default.temporaryDirectory
        .appendingPathComponent("KshiftUpdateMount-\(UUID().uuidString)", isDirectory: true)
      do {
        try FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)
      } catch {
        return false
      }
      defer { try? FileManager.default.removeItem(at: mountPoint) }

      let attach = Process()
      attach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
      attach.arguments = ["attach", "-nobrowse", "-readonly", "-mountpoint", mountPoint.path, url.path]
      do {
        try attach.run()
        attach.waitUntilExit()
      } catch {
        return false
      }
      guard attach.terminationStatus == 0 else { return false }
      defer {
        let detach = Process()
        detach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        detach.arguments = ["detach", mountPoint.path, "-quiet"]
        if (try? detach.run()) != nil {
          detach.waitUntilExit()
        }
      }

      guard let app = FileManager.default.enumerator(at: mountPoint, includingPropertiesForKeys: nil)?
        .compactMap({ $0 as? URL })
        .first(where: { $0.pathExtension == "app" })
      else { return false }
      return verifyCodeSignature(at: app)
    }

    private func verifyCodeSignature(at url: URL) -> Bool {
      var staticCode: SecStaticCode?
      guard SecStaticCodeCreateWithPath(url as CFURL, [], &staticCode) == errSecSuccess,
            let staticCode
      else { return false }
      return SecStaticCodeCheckValidity(staticCode, [], nil) == errSecSuccess
    }

    private func runSecurityAssessment(at url: URL, type: String) -> Bool {
      let process = Process()
      process.executableURL = URL(fileURLWithPath: "/usr/sbin/spctl")
      process.arguments = ["--assess", "--type", type, "--context", "context:primary-signature", url.path]
      do {
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus == 0
      } catch {
        return false
      }
    }
  }
#endif
