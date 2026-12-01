import Combine
import Foundation
import KshiftCore

@MainActor
public final class KshiftSourceReaderWindowRegistry: ObservableObject {
    @Published public private(set) var activeValues: [SourceReaderWindowValue] = []

    private var valueByInstanceID: [UUID: SourceReaderWindowValue] = [:]
    private var defaultInstanceIDByIdentity: [SourceReaderIdentity: UUID] = [:]

    public init() {}

    public var activeWindowCount: Int { activeValues.count }

    public func windowValue(
        for identity: SourceReaderIdentity,
        mode: SourceReaderOpenMode
    ) -> SourceReaderWindowValue {
        if mode == .focusExisting,
           let instanceID = defaultInstanceIDByIdentity[identity],
           let existing = valueByInstanceID[instanceID]
        {
            return existing
        }

        let value = SourceReaderWindowValue(identity: identity)
        register(value)
        return value
    }

    public func register(_ value: SourceReaderWindowValue) {
        valueByInstanceID[value.instanceID] = value
        let defaultIsActive = defaultInstanceIDByIdentity[value.identity].flatMap {
            valueByInstanceID[$0]
        } != nil
        if !defaultIsActive {
            defaultInstanceIDByIdentity[value.identity] = value.instanceID
        }
        rebuildActiveValues()
    }

    public func unregister(instanceID: UUID) {
        guard let value = valueByInstanceID.removeValue(forKey: instanceID) else { return }
        if defaultInstanceIDByIdentity[value.identity] == instanceID {
            defaultInstanceIDByIdentity[value.identity] = valueByInstanceID.values
                .filter { $0.identity == value.identity }
                .sorted { $0.instanceID.uuidString < $1.instanceID.uuidString }
                .first?
                .instanceID
        }
        rebuildActiveValues()
    }

    public func reset() {
        valueByInstanceID.removeAll()
        defaultInstanceIDByIdentity.removeAll()
        rebuildActiveValues()
    }

    private func rebuildActiveValues() {
        activeValues = valueByInstanceID.values.sorted {
            if $0.identity == $1.identity {
                return $0.instanceID.uuidString < $1.instanceID.uuidString
            }
            return $0.identity.id < $1.identity.id
        }
    }
}
