import Combine
import Foundation
import KshiftPresentation

@MainActor
public final class KshiftUpdateController: ObservableObject {
    public static let defaultCheckInterval: TimeInterval = 50 * 60
    public static let defaultAutomaticDownloadRetryDelays: [TimeInterval] = [60, 600, 3_600]

    @Published public private(set) var state: KshiftUpdateState = .idle
    @Published public private(set) var lastCheckedAt: Date?
    @Published public private(set) var automaticInstallScheduled = false
    @Published public private(set) var automaticInstallUnavailableReason: String?
    @Published public var automaticallyChecksForUpdates: Bool {
        didSet {
            guard automaticallyChecksForUpdates != oldValue else { return }
            preferences.automaticallyChecksForUpdates = automaticallyChecksForUpdates
            if automaticallyChecksForUpdates {
                activateAutomaticChecks(checkImmediately: true)
            } else {
                cancelAutomaticChecks()
                cancelAutomaticInstall()
                preferences.pendingUpdateVersion = nil
            }
        }
    }

    public let service: KshiftUpdateService
    public let platform: any KshiftPlatformCapabilities

    private let preferences: KshiftUpdatePreferences
    private let now: () -> Date
    private let checkInterval: TimeInterval
    private let allowsAutomaticChecks: Bool
    private let automaticDownloadRetryDelays: [TimeInterval]
    private var verifiedCandidate: KshiftUpdateCandidate?
    private var verifiedData: Data?
    private var automaticLoopTask: Task<Void, Never>?
    private var foregroundCheckTask: Task<Void, Never>?
    private var isPerformingOperation = false

    public init(
        service: KshiftUpdateService,
        platform: any KshiftPlatformCapabilities,
        preferences: KshiftUpdatePreferences = KshiftUpdatePreferences(),
        allowsAutomaticChecks: Bool = true,
        checkInterval: TimeInterval = KshiftUpdateController.defaultCheckInterval,
        automaticDownloadRetryDelays: [TimeInterval] = KshiftUpdateController.defaultAutomaticDownloadRetryDelays,
        now: @escaping () -> Date = Date.init
    ) {
        self.service = service
        self.platform = platform
        self.preferences = preferences
        self.allowsAutomaticChecks = allowsAutomaticChecks
        self.checkInterval = max(1, checkInterval)
        self.automaticDownloadRetryDelays = automaticDownloadRetryDelays.filter { $0 >= 0 }
        self.now = now
        self.lastCheckedAt = preferences.lastCheckedAt
        self.automaticallyChecksForUpdates = preferences.automaticallyChecksForUpdates
        if let pending = preferences.pendingUpdateVersion,
           let version = try? KshiftVersion(pending),
           version <= service.configuration.installed.version {
            preferences.pendingUpdateVersion = nil
        }
    }

    deinit {
        automaticLoopTask?.cancel()
        foregroundCheckTask?.cancel()
    }

    public var installed: KshiftInstalledAppInfo {
        service.configuration.installed
    }

    public func activateAutomaticChecks(checkImmediately: Bool = false) {
        guard allowsAutomaticChecks, automaticallyChecksForUpdates else { return }
        if automaticLoopTask == nil {
            let interval = checkInterval
            automaticLoopTask = Task { [weak self] in
                while !Task.isCancelled {
                    if let self {
                        await self.checkIfDue()
                    } else {
                        break
                    }
                    try? await Task.sleep(for: .seconds(interval))
                }
            }
        }
        if checkImmediately {
            foregroundCheckTask?.cancel()
            foregroundCheckTask = Task { [weak self] in
                guard let self else { return }
                await self.performCheck(automatic: true)
            }
        }
        if let candidate = verifiedCandidate, case .ready = state {
            Task { [weak self] in
                await self?.scheduleAutomaticInstallIfNeeded(candidate)
            }
        }
    }

    public func checkIfDue() async {
        guard allowsAutomaticChecks, automaticallyChecksForUpdates else { return }
        guard !isPerformingOperation, !state.isBusy else { return }
        guard isCheckDue(now: now()) else { return }
        await performCheck(automatic: true)
    }

    public func checkForUpdates() async {
        guard !isPerformingOperation, !state.isBusy else { return }
        await performCheck(automatic: false)
    }

    public func prepareDownload() async {
        guard case let .available(candidate) = state,
              !isPerformingOperation,
              !state.isBusy
        else { return }
        isPerformingOperation = true
        defer { isPerformingOperation = false }
        await performDownload(candidate, automatic: false)
    }

    public func installAvailableUpdate() async {
        guard !isPerformingOperation, !state.isBusy else { return }
        let candidate: KshiftUpdateCandidate
        let data: Data
        switch state {
        case let .ready(ready):
            candidate = ready
            data = verifiedData ?? Data()
        case let .available(available) where platform.platform == .iOS:
            candidate = available
            data = Data()
        default:
            return
        }
        if platform.platform == .macOS, data.isEmpty {
            state = .failed("已验证的更新包不可用，请重新检查更新。")
            platform.perform(.error)
            return
        }
        isPerformingOperation = true
        defer { isPerformingOperation = false }
        state = .installing
        let result = await platform.installUpdate(candidate, data: data)
        switch result {
        case .installed:
            automaticInstallScheduled = false
            automaticInstallUnavailableReason = nil
            clearVerifiedUpdate()
            preferences.pendingUpdateVersion = nil
            state = .installed
            platform.perform(.success)
        case .opened:
            automaticInstallScheduled = false
            automaticInstallUnavailableReason = nil
            clearVerifiedUpdate()
            preferences.pendingUpdateVersion = nil
            state = .opened
            platform.perform(.success)
        case .scheduled:
            automaticInstallScheduled = true
            automaticInstallUnavailableReason = nil
            preferences.pendingUpdateVersion = candidate.version.description
            state = .ready(candidate)
            platform.perform(.success)
        case let .rejected(message), let .unsupported(message):
            cancelAutomaticInstall()
            preferences.pendingUpdateVersion = nil
            state = .failed(message)
            platform.perform(.error)
        }
    }

    public func reset() {
        cancelAutomaticChecks()
        cancelAutomaticInstall()
        clearVerifiedUpdate()
        preferences.pendingUpdateVersion = nil
        state = .idle
    }

    private func performCheck(automatic: Bool) async {
        guard !isPerformingOperation, !state.isBusy else { return }
        if automatic {
            guard allowsAutomaticChecks, automaticallyChecksForUpdates else { return }
        }
        isPerformingOperation = true
        defer { isPerformingOperation = false }
        state = .checking
        let result = await service.checkForUpdates()
        if Task.isCancelled {
            restoreReadyOrIdle()
            return
        }

        switch result {
        case let .available(candidate):
            if let ready = verifiedCandidate, ready.version == candidate.version {
                state = .ready(ready)
                if automaticallyChecksForUpdates, platform.platform == .macOS {
                    await scheduleAutomaticInstallIfNeeded(ready)
                }
                recordCheck(at: now())
                return
            }
            cancelAutomaticInstall()
            clearVerifiedUpdate()
            state = .available(candidate)

            let quietUpdate = automaticallyChecksForUpdates && platform.platform == .macOS
            if quietUpdate {
                await performDownload(candidate, automatic: true)
                if Task.isCancelled {
                    restoreReadyOrIdle()
                    return
                }
            }
            recordCheck(at: now())
        case .noUpdate:
            cancelAutomaticInstall()
            clearVerifiedUpdate()
            preferences.pendingUpdateVersion = nil
            state = .noUpdate
            recordCheck(at: now())
        case let .incompatible(version, reason):
            cancelAutomaticInstall()
            clearVerifiedUpdate()
            preferences.pendingUpdateVersion = nil
            state = .incompatible(version: version, reason: reason)
            recordCheck(at: now())
        case let .failed(message):
            if let ready = verifiedCandidate {
                state = .ready(ready)
            } else {
                state = .failed(message)
            }
            recordCheck(at: now())
        }
    }

    private func performDownload(
        _ candidate: KshiftUpdateCandidate,
        automatic: Bool
    ) async {
        state = .downloading(candidate)
        let retryDelays = automatic ? automaticDownloadRetryDelays : []
        var retryIndex = 0

        while true {
            do {
                let data = try await service.downloadAndVerify(candidate)
                if Task.isCancelled {
                    state = .available(candidate)
                    return
                }
                verifiedCandidate = candidate
                verifiedData = data
                if automaticallyChecksForUpdates, platform.platform == .macOS {
                    await scheduleAutomaticInstallIfNeeded(candidate)
                    if case .failed = state { return }
                } else {
                    automaticInstallScheduled = false
                    automaticInstallUnavailableReason = nil
                    preferences.pendingUpdateVersion = nil
                }
                if case .failed = state { return }
                state = .ready(candidate)
                platform.perform(.success)
                return
            } catch {
                if Task.isCancelled {
                    state = .available(candidate)
                    return
                }
                if retryIndex < retryDelays.count,
                   automaticallyChecksForUpdates {
                    let delay = retryDelays[retryIndex]
                    retryIndex += 1
                    if delay > 0 {
                        try? await Task.sleep(for: .seconds(delay))
                    }
                    if Task.isCancelled || !automaticallyChecksForUpdates {
                        state = .available(candidate)
                        return
                    }
                    continue
                }
                cancelAutomaticInstall()
                clearVerifiedUpdate()
                preferences.pendingUpdateVersion = nil
                state = .failed(error.localizedDescription)
                platform.perform(.error)
                return
            }
        }
    }

    private func scheduleAutomaticInstallIfNeeded(
        _ candidate: KshiftUpdateCandidate
    ) async {
        guard automaticallyChecksForUpdates,
              platform.platform == .macOS,
              let data = verifiedData
        else { return }
        if automaticInstallScheduled { return }

        let result = await platform.prepareAutomaticInstall(candidate, data: data)
        guard automaticallyChecksForUpdates else {
            cancelAutomaticInstall()
            preferences.pendingUpdateVersion = nil
            return
        }
        switch result {
        case .scheduled, .installed:
            automaticInstallScheduled = true
            automaticInstallUnavailableReason = nil
            preferences.pendingUpdateVersion = candidate.version.description
        case .opened:
            automaticInstallScheduled = false
            automaticInstallUnavailableReason = "该更新需要打开已批准的发布页面完成安装。"
            preferences.pendingUpdateVersion = nil
        case let .unsupported(message):
            automaticInstallScheduled = false
            automaticInstallUnavailableReason = message
            preferences.pendingUpdateVersion = nil
        case let .rejected(message):
            cancelAutomaticInstall()
            clearVerifiedUpdate()
            preferences.pendingUpdateVersion = nil
            automaticInstallUnavailableReason = nil
            state = .failed(message)
            platform.perform(.error)
        }
    }

    private func recordCheck(at date: Date) {
        lastCheckedAt = date
        preferences.lastCheckedAt = date
    }

    private func isCheckDue(now: Date) -> Bool {
        if verifiedCandidate == nil,
           let pending = preferences.pendingUpdateVersion,
           let pendingVersion = try? KshiftVersion(pending),
           pendingVersion > installed.version {
            return true
        }
        guard let last = lastCheckedAt else { return true }
        if now < last { return true }
        return now.timeIntervalSince(last) >= checkInterval
    }

    private func restoreReadyOrIdle(_ fallback: KshiftUpdateState = .idle) {
        state = verifiedCandidate.map(KshiftUpdateState.ready) ?? fallback
    }

    private func clearVerifiedUpdate() {
        verifiedCandidate = nil
        verifiedData = nil
        automaticInstallScheduled = false
        automaticInstallUnavailableReason = nil
    }

    private func cancelAutomaticInstall() {
        platform.cancelAutomaticInstall()
        automaticInstallScheduled = false
        automaticInstallUnavailableReason = nil
    }

    private func cancelAutomaticChecks() {
        automaticLoopTask?.cancel()
        automaticLoopTask = nil
        foregroundCheckTask?.cancel()
        foregroundCheckTask = nil
    }
}
