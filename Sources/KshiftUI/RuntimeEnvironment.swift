import Foundation
import KshiftCore
import KshiftPresentation

@MainActor
public enum KshiftRuntimeEnvironment {
    public static func makeReadOnlyWorkflowProvider(
        client: any KshiftClientProtocol
    ) -> (any WorkflowCockpitReadProviding)? {
        client as? any WorkflowCockpitReadProviding
    }

    public static func isWorkflowCockpitDemo(
        client: any KshiftClientProtocol,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        #if DEBUG
        environment["KSHIFT_WORKFLOW_COCKPIT_DEMO"] == "1" && client is DemoKshiftClient
        #else
        false
        #endif
    }

    public static func makeSourceReaderIdentity(
        from request: KshiftOpenSourceRequest,
        project: ProjectSummary?
    ) -> SourceReaderIdentity? {
        guard request.itemID.provider == .github else { return nil }
        let kind: SourceReaderKind = switch request.itemID.kind {
        case .issue: .issue
        case .pullRequest: .pullRequest
        case .discussion: .discussion
        case .commit: .commit
        case .review: .review
        case .checkRun: .checkRun
        case .task: .unknown
        }

        let url = request.webURL.flatMap(URL.init(string:))
        let pathComponents = url?.path.split(separator: "/").map(String.init) ?? []
        let repository = pathComponents.count >= 2
            ? "\(pathComponents[0])/\(pathComponents[1])"
            : nil
        let externalObjectID = pathComponents.last ?? request.itemID.objectID

        return SourceReaderIdentity(
            project: SourceReaderProjectContext(
                projectID: request.projectID,
                projectName: project?.name ?? request.projectID,
                repositoryFullName: repository,
                host: url?.host ?? "github.com"
            ),
            bindingID: request.bindingID ?? "",
            objectID: request.objectID,
            kind: kind,
            externalObjectID: externalObjectID,
            title: nil,
            sourceURL: request.webURL ?? "",
            sourceVersion: request.sourceVersion ?? ""
        )
    }

    public static func makeSourceReaderBoundary(
        client: any KshiftClientProtocol,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> any KshiftSourceReaderBoundary {
        if environment["KSHIFT_SOURCE_READER_DEMO"] == "1" || environment["KSHIFT_DEMO_MODE"] == "1" {
            return DemoSourceReaderBoundary()
        }
        if let boundary = client as? any KshiftSourceReaderBoundary {
            return boundary
        }
        return DemoSourceReaderBoundary()
    }

    public static func makeSourceReaderController(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> KshiftSourceReaderController {
        let usesDemo = environment["KSHIFT_SOURCE_READER_DEMO"] == "1"
            || environment["KSHIFT_DEMO_MODE"] == "1"
        return KshiftSourceReaderController(
            selectedIdentity: usesDemo ? KshiftSourceReaderDemo.issue : nil
        )
    }

    public static func makeSourceReaderEvidenceWindows(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [SourceReaderWindowValue] {
        switch environment["KSHIFT_SOURCE_READER_EVIDENCE_MODE"] {
        case "single":
            [SourceReaderWindowValue(identity: KshiftSourceReaderDemo.issue)]
        case "multi":
            [
                SourceReaderWindowValue(identity: KshiftSourceReaderDemo.issue),
                SourceReaderWindowValue(identity: KshiftSourceReaderDemo.issue),
                SourceReaderWindowValue(identity: KshiftSourceReaderDemo.pullRequest),
                SourceReaderWindowValue(identity: KshiftSourceReaderDemo.staleIssue),
            ]
        case "projects":
            [
                SourceReaderWindowValue(identity: KshiftSourceReaderDemo.issue),
                SourceReaderWindowValue(identity: KshiftSourceReaderDemo.pullRequest),
                SourceReaderWindowValue(identity: KshiftSourceReaderDemo.staleIssue),
            ]
        default:
            []
        }
    }

    public static func makeSourceReaderEvidenceIdentity(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> SourceReaderIdentity? {
        environment["KSHIFT_SOURCE_READER_EVIDENCE_MODE"] == nil
            ? nil
            : KshiftSourceReaderDemo.issue
    }

    public static func makeModel(
        client: any KshiftClientProtocol,
        platform: any KshiftPlatformCapabilities,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> WorkspaceModel {
        let configuredTimeZone = environment["KSHIFT_USER_TIME_ZONE"]
        let userTimeZone = configuredTimeZone.flatMap(TimeZone.init(identifier:))
        let fallbackToProject = configuredTimeZone != nil && userTimeZone == nil
        let fixedNow = environment["KSHIFT_NOW"].flatMap(parseTimestamp)
        let initialViewMode = environment["KSHIFT_INITIAL_VIEW_MODE"].flatMap(PlannerViewMode.init(rawValue:))
        let initialCalendarPresentation = environment["KSHIFT_INITIAL_CALENDAR_PRESENTATION"]
            .flatMap(CalendarPresentation.init(rawValue:))
        let defaults: UserDefaults
        if let suiteName = environment["KSHIFT_UI_TEST_DEFAULTS_SUITE"],
           let persistentDefaults = UserDefaults(suiteName: suiteName) {
            if environment["KSHIFT_RESET_PLANNER_VIEW_STATE"] == "1" {
                persistentDefaults.removePersistentDomain(forName: suiteName)
            }
            defaults = persistentDefaults
        } else if environment["KSHIFT_RESET_PLANNER_VIEW_STATE"] == "1",
                  let isolatedDefaults = UserDefaults(suiteName: "kshift.ui-test.\(UUID().uuidString)") {
            defaults = isolatedDefaults
        } else {
            defaults = .standard
        }

        let preferencesStore = PlannerViewPreferencesStore(defaults: defaults)
        let workspacePreferencesStore = WorkspacePreferencesStore(defaults: defaults)
        let workspaceSelectionStore = WorkspaceSelectionStore(defaults: defaults)
        let workspaceOnboardingStore = WorkspaceOnboardingStore(defaults: defaults)
        let workspaceGuideStore = WorkspaceGuideStore(defaults: defaults)
        let explicitOnboarding = environment["KSHIFT_PERSONAL_ONBOARDING"]
        let isAutomatedStateReset = environment["KSHIFT_DEMO_MODE"] == "1"
            || environment["KSHIFT_UI_TEST_DEFAULTS_SUITE"] != nil
            || environment["KSHIFT_RESET_PLANNER_VIEW_STATE"] == "1"
        if explicitOnboarding == "0" || (explicitOnboarding == nil && isAutomatedStateReset) {
            workspaceOnboardingStore.markCompleted(actorID: client.actorID)
        }
        let explicitGuide = environment["KSHIFT_WORKSPACE_GUIDE"]
        if explicitGuide == "0" || (explicitGuide == nil && isAutomatedStateReset) {
            workspaceGuideStore.suppress(actorID: client.actorID)
        }
        let workListPreferencesStore = WorkListPreferencesStore(defaults: defaults)
        let updateService = KshiftUpdateService(
            configuration: KshiftUpdateConfiguration.from(platform: platform.platform, environment: environment),
            fetch: platform.fetchReleaseResource,
            download: { url, progress in
                try await platform.downloadReleaseResource(url, onProgress: progress)
            }
        )
        let updateStore = environment["KSHIFT_UPDATE_STORE_ROOT"].flatMap { path -> KshiftUpdateStore? in
            guard !path.isEmpty else { return nil }
            return KshiftUpdateStore(root: URL(fileURLWithPath: path, isDirectory: true))
        }
        let updateController = KshiftUpdateController(
            service: updateService,
            platform: platform,
            preferences: KshiftUpdatePreferences(defaults: defaults),
            store: updateStore,
            allowsAutomaticChecks: environment["KSHIFT_AUTO_UPDATE_CHECK"] != "0"
        )
        let gitHubImportBoundary: any GitHubImportBoundary
        if environment["KSHIFT_DEMO_MODE"] == "1", environment["KSHIFT_USE_FFI"] != "1" {
            let mode = environment["KSHIFT_GITHUB_IMPORT_DEMO_STATE"]
                .flatMap(DemoGitHubImportState.init(rawValue:))
                ?? .active
            gitHubImportBoundary = DemoGitHubImportBoundary(
                mode: mode,
                demoClient: client as? DemoKshiftClient
            )
        } else if let client = client as? any GitHubImportClientProtocol {
            gitHubImportBoundary = LiveGitHubImportBoundary(client: client)
        } else {
            gitHubImportBoundary = DemoGitHubImportBoundary(mode: .unauthorized)
        }

        return WorkspaceModel(
            client: client,
            platform: platform,
            scopedTabModelFactory: { workspaceID, tabID, projectID in
                AppModel(
                    client: client,
                    platform: platform,
                    workspaceID: workspaceID,
                    tabID: tabID,
                    userTimeZone: userTimeZone,
                    fallbackUserTimeZoneToProject: fallbackToProject,
                    now: fixedNow.map { value in { value } } ?? Date.init,
                    initialViewMode: initialViewMode,
                    initialCalendarPresentation: initialCalendarPresentation,
                    preferencesStore: preferencesStore,
                    updateController: updateController
                )
            },
            preferencesStore: workspacePreferencesStore,
            selectionStore: workspaceSelectionStore,
            onboardingStore: workspaceOnboardingStore,
            guideStore: workspaceGuideStore,
            workListPreferencesStore: workListPreferencesStore,
            updateController: updateController,
            gitHubImportBoundary: gitHubImportBoundary
        )
    }

    private static func parseTimestamp(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) {
            return date
        }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)
    }
}
