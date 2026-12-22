import Combine
import Foundation
import KshiftPresentation

@MainActor
public final class KshiftUpdateController: ObservableObject {
    public static let defaultCheckInterval: TimeInterval = 50 * 60

    @Published public private(set) var state: KshiftUpdateState = .idle
    @Published public private(set) var lastCheckedAt: Date?
    @Published public var automaticallyChecksForUpdates: Bool {
        didSet {
            guard automaticallyChecksForUpdates != oldValue else { return }
            preferences.automaticallyChecksForUpdates = automaticallyChecksForUpdates
            if automaticallyChecksForUpdates {
                activateAutomaticChecks()
            } else {
                cancelAutomaticChecks()
            }
        }
    }

    public let service: KshiftUpdateService
    public let platform: any KshiftPlatformCapabilities

    private let preferences: KshiftUpdatePreferences
    private let now: () -> Date
    private let checkInterval: TimeInterval
    private let allowsAutomaticChecks: Bool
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
        now: @escaping () -> Date = Date.init
    ) {
        self.service = service
        self.platform = platform
        self.preferences = preferences
        self.allowsAutomaticChecks = allowsAutomaticChecks
        self.checkInterval = max(1, checkInterval)
        self.now = now
        self.lastCheckedAt = preferences.lastCheckedAt
        self.automaticallyChecksForUpdates = preferences.automaticallyChecksForUpdates
    }

    deinit {
        automaticLoopTask?.cancel()
        foregroundCheckTask?.cancel()
    }

    public var installed: KshiftInstalledAppInfo {
        service.configuration.installed
    }

    public func activateAutomaticChecks() {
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
        } else {
            foregroundCheckTask?.cancel()
            foregroundCheckTask = Task { [weak self] in
                await self?.checkIfDue()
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
        await performDownload(candidate)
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
            clearVerifiedUpdate()
            state = .installed
            platform.perform(.success)
        case .opened:
            clearVerifiedUpdate()
            state = .opened
            platform.perform(.success)
        case let .rejected(message), let .unsupported(message):
            state = .failed(message)
            platform.perform(.error)
        }
    }

    public func reset() {
        cancelAutomaticChecks()
        clearVerifiedUpdate()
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
        let checkedAt = now()
        lastCheckedAt = checkedAt
        preferences.lastCheckedAt = checkedAt
        switch result {
        case let .available(candidate):
            if let ready = verifiedCandidate, ready.version == candidate.version {
                state = .ready(ready)
                return
            }
            clearVerifiedUpdate()
            state = .available(candidate)
            guard platform.platform == .macOS, automaticallyChecksForUpdates else { return }
            if Task.isCancelled {
                state = .available(candidate)
                return
            }
            await performDownload(candidate)
        case .noUpdate:
            restoreReadyOrIdle(.noUpdate)
        case let .incompatible(version, reason):
            clearVerifiedUpdate()
            state = .incompatible(version: version, reason: reason)
        case let .failed(message):
            if let ready = verifiedCandidate {
                state = .ready(ready)
            } else {
                state = .failed(message)
            }
        }
    }

    private func performDownload(_ candidate: KshiftUpdateCandidate) async {
        state = .downloading(candidate)
        do {
            let data = try await service.downloadAndVerify(candidate)
            if Task.isCancelled {
                state = .available(candidate)
                return
            }
            verifiedCandidate = candidate
            verifiedData = data
            state = .ready(candidate)
            platform.perform(.success)
        } catch {
            if Task.isCancelled {
                state = .available(candidate)
                return
            }
            clearVerifiedUpdate()
            state = .failed(error.localizedDescription)
            platform.perform(.error)
        }
    }

    private func isCheckDue(now: Date) -> Bool {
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
    }

    private func cancelAutomaticChecks() {
        automaticLoopTask?.cancel()
        automaticLoopTask = nil
        foregroundCheckTask?.cancel()
        foregroundCheckTask = nil
    }
}
