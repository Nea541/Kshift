import Foundation
import KshiftCore
import KshiftPresentation

@MainActor
public enum KshiftRuntimeEnvironment {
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
        let defaults: UserDefaults
        if environment["KSHIFT_RESET_PLANNER_VIEW_STATE"] == "1",
           let isolatedDefaults = UserDefaults(suiteName: "kshift.ui-test.\(UUID().uuidString)")
        {
            defaults = isolatedDefaults
        } else {
            defaults = .standard
        }

        let preferencesStore = PlannerViewPreferencesStore(defaults: defaults)
        let workspacePreferencesStore = WorkspacePreferencesStore(defaults: defaults)
        let updateService = KshiftUpdateService(
            configuration: KshiftUpdateConfiguration.from(platform: platform.platform, environment: environment),
            fetch: platform.fetchReleaseResource
        )

        return WorkspaceModel(
            client: client,
            platform: platform,
            tabModelFactory: { projectID in
                AppModel(
                    client: client,
                    platform: platform,
                    userTimeZone: userTimeZone,
                    fallbackUserTimeZoneToProject: fallbackToProject,
                    now: fixedNow.map { value in { value } } ?? Date.init,
                    initialViewMode: initialViewMode,
                    preferencesStore: preferencesStore,
                    updateService: updateService
                )
            },
            preferencesStore: workspacePreferencesStore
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
