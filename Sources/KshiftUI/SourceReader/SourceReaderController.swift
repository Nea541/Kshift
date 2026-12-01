import Combine
import KshiftCore
import SwiftUI

public struct KshiftSourceReaderOpenRequest: Identifiable, Equatable {
    public let id: UUID
    public let value: SourceReaderWindowValue

    public init(value: SourceReaderWindowValue) {
        id = UUID()
        self.value = value
    }
}

@MainActor
public final class KshiftSourceReaderController: ObservableObject {
    @Published public var selectedIdentity: SourceReaderIdentity?
    @Published public private(set) var commandRequest: KshiftSourceReaderOpenRequest?
    @Published public var compactPresentation: SourceReaderWindowValue?

    public let registry: KshiftSourceReaderWindowRegistry

    public init(
        registry: KshiftSourceReaderWindowRegistry = KshiftSourceReaderWindowRegistry(),
        selectedIdentity: SourceReaderIdentity? = nil
    ) {
        self.registry = registry
        self.selectedIdentity = selectedIdentity
    }

    public func select(_ identity: SourceReaderIdentity) {
        selectedIdentity = identity
    }

    public func windowValue(
        for identity: SourceReaderIdentity,
        mode: SourceReaderOpenMode
    ) -> SourceReaderWindowValue {
        select(identity)
        return registry.windowValue(for: identity, mode: mode)
    }

    public func requestCommandOpen(mode: SourceReaderOpenMode) {
        guard let selectedIdentity else { return }
        let value = registry.windowValue(for: selectedIdentity, mode: mode)
        commandRequest = KshiftSourceReaderOpenRequest(value: value)
    }

    public func consume(_ request: KshiftSourceReaderOpenRequest) {
        guard commandRequest?.id == request.id else { return }
        commandRequest = nil
    }

    public func presentCompact(_ identity: SourceReaderIdentity) {
        select(identity)
        compactPresentation = registry.windowValue(for: identity, mode: .focusExisting)
    }

    public func dismissCompact() {
        if let value = compactPresentation {
            registry.unregister(instanceID: value.instanceID)
        }
        compactPresentation = nil
    }
}
