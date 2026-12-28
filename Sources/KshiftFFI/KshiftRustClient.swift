import CKshiftFFI
import Foundation

public enum KshiftFFIStatus {
    public static let invalidArgument = KSHIFT_STATUS_INVALID_ARGUMENT.rawValue
    public static let invalidState = KSHIFT_STATUS_INVALID_STATE.rawValue
    public static let deadlineExceeded = KSHIFT_STATUS_DEADLINE_EXCEEDED.rawValue
    public static let cancelled = KSHIFT_STATUS_CANCELLED.rawValue
    public static let unauthenticated = KSHIFT_STATUS_UNAUTHENTICATED.rawValue
    public static let permissionDenied = KSHIFT_STATUS_PERMISSION_DENIED.rawValue
    public static let notFound = KSHIFT_STATUS_NOT_FOUND.rawValue
    public static let conflict = KSHIFT_STATUS_CONFLICT.rawValue
    public static let resourceExhausted = KSHIFT_STATUS_RESOURCE_EXHAUSTED.rawValue
    public static let unavailable = KSHIFT_STATUS_UNAVAILABLE.rawValue
    public static let protocolError = KSHIFT_STATUS_PROTOCOL_ERROR.rawValue
    public static let internalError = KSHIFT_STATUS_INTERNAL.rawValue
}

public struct KshiftCFFIError: Error, LocalizedError, Sendable {
    public let status: UInt32
    public let code: String
    public let message: String
    public let retryable: Bool
    public let currentRevision: UInt64?
    public let entityID: String?
    public let entityVersion: UInt64?
    public let workspaceID: String?
    public let currentWorkspaceVersion: UInt64?
    public let workspaceInviteError: String?

    public var errorDescription: String? { message }
}

private struct ErrorEnvelope: Decodable {
    let code: String
    let message: String
    let retryable: Bool
    let current_revision: UInt64?
    let entity_id: String?
    let entity_version: UInt64?
    let workspace_id: String?
    let current_workspace_version: UInt64?
    let workspace_invite_error: String?
}

func decodeCFFIError(_ data: Data, status: KshiftStatus) -> KshiftCFFIError {
    let envelope = try? JSONDecoder().decode(ErrorEnvelope.self, from: data)
    return KshiftCFFIError(
        status: status.rawValue,
        code: envelope?.code ?? "unknown",
        message: envelope?.message ?? "Kshift operation failed",
        retryable: envelope?.retryable ?? false,
        currentRevision: envelope?.current_revision,
        entityID: envelope?.entity_id,
        entityVersion: envelope?.entity_version,
        workspaceID: envelope?.workspace_id,
        currentWorkspaceVersion: envelope?.current_workspace_version,
        workspaceInviteError: envelope?.workspace_invite_error
    )
}

private func lastError(status: KshiftStatus) -> KshiftCFFIError {
    var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
    var data: Data?
    if kshift_last_error_json(&buffer) == KSHIFT_STATUS_OK {
        data = copyBuffer(&buffer)
    }
    return decodeCFFIError(data ?? Data(), status: status)
}

func copyBuffer(_ buffer: inout KshiftBuffer) -> Data? {
    guard let pointer = buffer.data else {
        _ = kshift_buffer_free(&buffer)
        return nil
    }
    let count = buffer.len
    let ownedBuffer = UnsafeMutablePointer<KshiftBuffer>.allocate(capacity: 1)
    ownedBuffer.initialize(to: buffer)
    buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
    return Data(
        bytesNoCopy: UnsafeMutableRawPointer(pointer),
        count: count,
        deallocator: .custom { _, _ in
            var owned = ownedBuffer.pointee
            _ = kshift_buffer_free(&owned)
            ownedBuffer.deinitialize(count: 1)
            ownedBuffer.deallocate()
        }
    )
}

private func check(_ status: KshiftStatus) throws {
    if status != KSHIFT_STATUS_OK {
        throw lastError(status: status)
    }
}

private func withSlice<T>(_ data: Data, _ body: (KshiftSlice) throws -> T) rethrows -> T {
    try data.withUnsafeBytes { rawBuffer in
        let pointer = rawBuffer.bindMemory(to: UInt8.self).baseAddress
        return try body(KshiftSlice(data: pointer, len: rawBuffer.count))
    }
}

private func readBuffer(_ status: KshiftStatus, _ buffer: inout KshiftBuffer) throws -> Data {
    try check(status)
    guard let data = copyBuffer(&buffer) else {
        return Data()
    }
    return data
}

public final class KshiftCancelToken: @unchecked Sendable {
    private var handle: UnsafeMutableRawPointer?

    public init() throws {
        var handle: UnsafeMutableRawPointer?
        try check(kshift_cancel_token_create(&handle))
        self.handle = handle
    }

    public func cancel() {
        guard let handle else { return }
        _ = kshift_cancel_token_cancel(handle)
    }

    deinit {
        guard let handle else { return }
        _ = kshift_cancel_token_destroy(handle)
    }
}

public final class KshiftClient: @unchecked Sendable {
    private var handle: UnsafeMutableRawPointer?

    public init(
        endpoint: String,
        caPEM: Data,
        tlsDomain: String? = nil,
        defaultDeadlineMilliseconds: UInt64 = 10_000,
        maxResponseBytes: Int = 16 * 1024 * 1024
    ) throws {
        let endpointData = Data(endpoint.utf8)
        let domainData = Data((tlsDomain ?? "").utf8)
        var handle: UnsafeMutableRawPointer?
        let status = endpointData.withUnsafeBytes { endpointRaw in
            caPEM.withUnsafeBytes { caRaw in
                domainData.withUnsafeBytes { domainRaw in
                    var config = KshiftClientConfig(
                        endpoint_utf8: KshiftSlice(
                            data: endpointRaw.bindMemory(to: UInt8.self).baseAddress,
                            len: endpointRaw.count
                        ),
                        ca_pem: KshiftSlice(
                            data: caRaw.bindMemory(to: UInt8.self).baseAddress,
                            len: caRaw.count
                        ),
                        tls_domain_utf8: KshiftSlice(
                            data: domainRaw.bindMemory(to: UInt8.self).baseAddress,
                            len: domainRaw.count
                        ),
                        default_deadline_ms: defaultDeadlineMilliseconds,
                        max_response_bytes: maxResponseBytes
                    )
                    return withUnsafePointer(to: &config) { configPointer in
                        kshift_client_create(configPointer, &handle)
                    }
                }
            }
        }
        try check(status)
        self.handle = handle
    }

    public func updateToken(_ token: String) throws {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        try withSlice(Data(token.utf8)) { slice in
            try check(kshift_client_update_token(handle, slice))
        }
    }

    public func clearToken() throws {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        try check(kshift_client_clear_token(handle))
    }

    public func clearCaches() throws {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        try check(kshift_client_clear_caches(handle))
    }

    public func cacheAttachment(sha256Hex: String, bytes: Data) throws {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        let keyData = Data(sha256Hex.utf8)
        try keyData.withUnsafeBytes { keyRaw in
            try bytes.withUnsafeBytes { valueRaw in
                let keySlice = KshiftSlice(
                    data: keyRaw.bindMemory(to: UInt8.self).baseAddress,
                    len: keyRaw.count
                )
                let valueSlice = KshiftSlice(
                    data: valueRaw.bindMemory(to: UInt8.self).baseAddress,
                    len: valueRaw.count
                )
                try check(kshift_client_cache_attachment(handle, keySlice, valueSlice))
            }
        }
    }

    public func cachedAttachment(sha256Hex: String) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(Data(sha256Hex.utf8)) { slice in
            kshift_client_get_cached_attachment(handle, slice, &buffer)
        }
        return try readBuffer(status, &buffer)
    }

    public func clearAttachmentCache() throws {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        try check(kshift_client_clear_attachment_cache(handle))
    }

    public func clearProjectCache(projectID: String) throws {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        try withSlice(Data(projectID.utf8)) { slice in
            try check(kshift_client_clear_project_cache(handle, slice))
        }
    }

    public func listProjects(
        deadlineMilliseconds: UInt64 = 10_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = kshift_client_list_projects(handle, deadlineMilliseconds, cancel?.rawHandle, &buffer)
        return try readBuffer(status, &buffer)
    }

    public func listWorkspaces(
        deadlineMilliseconds: UInt64 = 10_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = kshift_client_list_workspaces(
            handle,
            deadlineMilliseconds,
            cancel?.rawHandle,
            &buffer
        )
        return try readBuffer(status, &buffer)
    }

    public func listWorkspaceProjects(
        workspaceID: String,
        deadlineMilliseconds: UInt64 = 10_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(Data(workspaceID.utf8)) { slice in
            kshift_client_list_workspace_projects(
                handle,
                slice,
                deadlineMilliseconds,
                cancel?.rawHandle,
                &buffer
            )
        }
        return try readBuffer(status, &buffer)
    }

    public func getWorkspaceSnapshot(
        workspaceID: String,
        deadlineMilliseconds: UInt64 = 10_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(Data(workspaceID.utf8)) { slice in
            kshift_client_get_workspace_snapshot(
                handle,
                slice,
                deadlineMilliseconds,
                cancel?.rawHandle,
                &buffer
            )
        }
        return try readBuffer(status, &buffer)
    }

    public func searchWorkspaceMemberCandidates(
        _ inputJSON: Data,
        deadlineMilliseconds: UInt64 = 10_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(inputJSON) { slice in
            kshift_client_search_workspace_member_candidates(
                handle,
                slice,
                deadlineMilliseconds,
                cancel?.rawHandle,
                &buffer
            )
        }
        return try readBuffer(status, &buffer)
    }

    public func executeWorkspaceCommand(
        _ commandJSON: Data,
        deadlineMilliseconds: UInt64 = 10_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(commandJSON) { slice in
            kshift_client_execute_workspace_command(
                handle,
                slice,
                deadlineMilliseconds,
                cancel?.rawHandle,
                &buffer
            )
        }
        return try readBuffer(status, &buffer)
    }

    public func createWorkspaceInviteLink(
        _ requestJSON: Data,
        deadlineMilliseconds: UInt64 = 10_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(requestJSON) { slice in
            kshift_client_create_workspace_invite_link(
                handle,
                slice,
                deadlineMilliseconds,
                cancel?.rawHandle,
                &buffer
            )
        }
        return try readBuffer(status, &buffer)
    }

    public func listWorkspaceInviteLinks(
        workspaceID: String,
        deadlineMilliseconds: UInt64 = 10_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(Data(workspaceID.utf8)) { slice in
            kshift_client_list_workspace_invite_links(
                handle,
                slice,
                deadlineMilliseconds,
                cancel?.rawHandle,
                &buffer
            )
        }
        return try readBuffer(status, &buffer)
    }

    public func revokeWorkspaceInviteLink(
        _ requestJSON: Data,
        deadlineMilliseconds: UInt64 = 10_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(requestJSON) { slice in
            kshift_client_revoke_workspace_invite_link(
                handle,
                slice,
                deadlineMilliseconds,
                cancel?.rawHandle,
                &buffer
            )
        }
        return try readBuffer(status, &buffer)
    }

    public func acceptWorkspaceInviteLink(
        _ requestJSON: Data,
        deadlineMilliseconds: UInt64 = 10_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(requestJSON) { slice in
            kshift_client_accept_workspace_invite_link(
                handle,
                slice,
                deadlineMilliseconds,
                cancel?.rawHandle,
                &buffer
            )
        }
        return try readBuffer(status, &buffer)
    }

    public func signInWithApple(
        _ requestJSON: Data,
        deadlineMilliseconds: UInt64 = 10_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(requestJSON) { slice in
            kshift_client_sign_in_with_apple(
                handle,
                slice,
                deadlineMilliseconds,
                cancel?.rawHandle,
                &buffer
            )
        }
        return try readBuffer(status, &buffer)
    }

    public func githubConnections(
        deadlineMilliseconds: UInt64 = 10_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = kshift_client_list_github_connections(
            handle,
            deadlineMilliseconds,
            cancel?.rawHandle,
            &buffer
        )
        return try readBuffer(status, &buffer)
    }

    public func githubAuthorizationStatus(
        connectionID: String,
        deadlineMilliseconds: UInt64 = 10_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(Data(connectionID.utf8)) { slice in
            kshift_client_get_github_authorization_status(
                handle,
                slice,
                deadlineMilliseconds,
                cancel?.rawHandle,
                &buffer
            )
        }
        return try readBuffer(status, &buffer)
    }

    public func githubRepositories(
        connectionID: String,
        pageSize: UInt32 = 50,
        pageToken: String? = nil,
        deadlineMilliseconds: UInt64 = 10_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var payload: [String: Any] = [
            "connection_id": connectionID,
            "page_size": pageSize,
        ]
        if let pageToken {
            payload["page_token"] = pageToken
        }
        let input = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(input) { slice in
            kshift_client_list_github_repositories(
                handle,
                slice,
                deadlineMilliseconds,
                cancel?.rawHandle,
                &buffer
            )
        }
        return try readBuffer(status, &buffer)
    }

    public func githubBindings(
        projectID: String,
        deadlineMilliseconds: UInt64 = 10_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(Data(projectID.utf8)) { slice in
            kshift_client_list_github_bindings(
                handle,
                slice,
                deadlineMilliseconds,
                cancel?.rawHandle,
                &buffer
            )
        }
        return try readBuffer(status, &buffer)
    }

    public func importGitHubRepository(
        connectionID: String,
        repositoryID: Int64,
        projectID: String,
        projectName: String,
        timeZone: String,
        clientID: String,
        commandID: String,
        deadlineMilliseconds: UInt64 = 10_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        let payload: [String: Any] = [
            "connection_id": connectionID,
            "repository_id": repositoryID,
            "project_id": projectID,
            "project_name": projectName,
            "time_zone": timeZone,
            "client_id": clientID,
            "command_id": commandID,
        ]
        let input = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(input) { slice in
            kshift_client_import_github_repository(
                handle,
                slice,
                deadlineMilliseconds,
                cancel?.rawHandle,
                &buffer
            )
        }
        return try readBuffer(status, &buffer)
    }

    public func githubSyncStatus(
        projectID: String,
        bindingID: String,
        deadlineMilliseconds: UInt64 = 10_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        let input = try JSONSerialization.data(
            withJSONObject: ["project_id": projectID, "binding_id": bindingID],
            options: [.sortedKeys]
        )
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(input) { slice in
            kshift_client_get_github_sync_status(
                handle,
                slice,
                deadlineMilliseconds,
                cancel?.rawHandle,
                &buffer
            )
        }
        return try readBuffer(status, &buffer)
    }

    public func triggerGitHubReconcile(
        projectID: String,
        bindingID: String,
        requestID: String,
        deadlineMilliseconds: UInt64 = 10_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        let input = try JSONSerialization.data(
            withJSONObject: [
                "project_id": projectID,
                "binding_id": bindingID,
                "request_id": requestID,
            ],
            options: [.sortedKeys]
        )
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(input) { slice in
            kshift_client_trigger_github_reconcile(
                handle,
                slice,
                deadlineMilliseconds,
                cancel?.rawHandle,
                &buffer
            )
        }
        return try readBuffer(status, &buffer)
    }

    public func snapshot(
        projectID: String,
        deadlineMilliseconds: UInt64 = 10_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(Data(projectID.utf8)) { slice in
            kshift_client_get_snapshot(handle, slice, deadlineMilliseconds, cancel?.rawHandle, &buffer)
        }
        return try readBuffer(status, &buffer)
    }

    public func githubWorkItems(
        projectID: String,
        deadlineMilliseconds: UInt64 = 10_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(Data(projectID.utf8)) { slice in
            kshift_client_list_github_work_items(
                handle,
                slice,
                deadlineMilliseconds,
                cancel?.rawHandle,
                &buffer
            )
        }
        return try readBuffer(status, &buffer)
    }

    public func getDeliveryPipeline(
        requestJSON: Data,
        deadlineMilliseconds: UInt64,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(requestJSON) { slice in
            kshift_client_get_delivery_pipeline(
                handle,
                slice,
                deadlineMilliseconds,
                cancel?.rawHandle,
                &buffer
            )
        }
        return try readBuffer(status, &buffer)
    }

    public enum WorkflowOperation: Sendable {
        case template, instance, gates, preview, execute, s3Preview, s3Challenge, s3Commit
    }

    public func workflow(
        _ operation: WorkflowOperation,
        input: Data,
        deadlineMilliseconds: UInt64,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(input) { slice in
            let token = cancel?.rawHandle
            switch operation {
            case .template: return kshift_client_get_workflow_template(handle, slice, deadlineMilliseconds, token, &buffer)
            case .instance: return kshift_client_get_workflow(handle, slice, deadlineMilliseconds, token, &buffer)
            case .gates: return kshift_client_explain_workflow_gates(handle, slice, deadlineMilliseconds, token, &buffer)
            case .preview: return kshift_client_preview_workflow_transition(handle, slice, deadlineMilliseconds, token, &buffer)
            case .s3Preview: return kshift_client_preview_s3_workflow_transition(handle, slice, deadlineMilliseconds, token, &buffer)
            case .s3Challenge: return kshift_client_issue_workflow_transition_challenge(handle, slice, deadlineMilliseconds, token, &buffer)
            case .s3Commit: return kshift_client_commit_s3_workflow_transition(handle, slice, deadlineMilliseconds, token, &buffer)
            case .execute: return kshift_client_execute_workflow_transition(handle, slice, deadlineMilliseconds, token, &buffer)
            }
        }
        return try readBuffer(status, &buffer)
    }

    public enum WorkflowBindingOperation: Sendable {
        case sources, preview, commit
    }

    public func workflowBinding(
        _ operation: WorkflowBindingOperation,
        input: Data,
        session: String,
        deadlineMilliseconds: UInt64,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(input) { json in
            withSlice(Data(session.utf8)) { secret in
                let token = cancel?.rawHandle
                switch operation {
                case .sources: return kshift_client_list_workflow_binding_sources(handle, json, secret, deadlineMilliseconds, token, &buffer)
                case .preview: return kshift_client_preview_workflow_binding(handle, json, secret, deadlineMilliseconds, token, &buffer)
                case .commit: return kshift_client_commit_workflow_binding(handle, json, secret, deadlineMilliseconds, token, &buffer)
                }
            }
        }
        return try readBuffer(status, &buffer)
    }

    public func githubSourceDocument(
        projectID: String,
        objectID: String,
        commentPageSize: UInt32 = 50,
        commentPageToken: String? = nil,
        deadlineMilliseconds: UInt64 = 10_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var payload: [String: Any] = [
            "project_id": projectID,
            "object_id": objectID,
            "comment_page_size": commentPageSize,
        ]
        if let commentPageToken {
            payload["comment_page_token"] = commentPageToken
        }
        let input = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(input) { slice in
            kshift_client_get_github_source_document(
                handle,
                slice,
                deadlineMilliseconds,
                cancel?.rawHandle,
                &buffer
            )
        }
        return try readBuffer(status, &buffer)
    }

    public func submitGitHubMutation(
        _ input: Data,
        deadlineMilliseconds: UInt64 = 15_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(input) { slice in
            kshift_client_submit_github_mutation(
                handle,
                slice,
                deadlineMilliseconds,
                cancel?.rawHandle,
                &buffer
            )
        }
        return try readBuffer(status, &buffer)
    }

    public func githubOperation(
        projectID: String,
        operationID: String,
        deadlineMilliseconds: UInt64 = 10_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(Data(projectID.utf8)) { projectSlice in
            withSlice(Data(operationID.utf8)) { operationSlice in
                kshift_client_get_github_operation(
                    handle,
                    projectSlice,
                    operationSlice,
                    deadlineMilliseconds,
                    cancel?.rawHandle,
                    &buffer
                )
            }
        }
        return try readBuffer(status, &buffer)
    }

    public func listGitHubOperations(
        _ input: Data,
        deadlineMilliseconds: UInt64 = 10_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(input) { slice in
            kshift_client_list_github_operations(
                handle,
                slice,
                deadlineMilliseconds,
                cancel?.rawHandle,
                &buffer
            )
        }
        return try readBuffer(status, &buffer)
    }

    public func reconcileGitHubOperation(
        projectID: String,
        operationID: String,
        deadlineMilliseconds: UInt64 = 10_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        try githubOperationAction(
            projectID: projectID,
            operationID: operationID,
            deadlineMilliseconds: deadlineMilliseconds,
            cancel: cancel,
            invoke: kshift_client_reconcile_github_operation
        )
    }

    public func retryGitHubOperation(
        projectID: String,
        operationID: String,
        deadlineMilliseconds: UInt64 = 10_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        try githubOperationAction(
            projectID: projectID,
            operationID: operationID,
            deadlineMilliseconds: deadlineMilliseconds,
            cancel: cancel,
            invoke: kshift_client_retry_github_operation
        )
    }

    public func abandonGitHubOperation(
        projectID: String,
        operationID: String,
        reason: String,
        deadlineMilliseconds: UInt64 = 10_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(Data(projectID.utf8)) { projectSlice in
            withSlice(Data(operationID.utf8)) { operationSlice in
                withSlice(Data(reason.utf8)) { reasonSlice in
                    kshift_client_abandon_github_operation(
                        handle,
                        projectSlice,
                        operationSlice,
                        reasonSlice,
                        deadlineMilliseconds,
                        cancel?.rawHandle,
                        &buffer
                    )
                }
            }
        }
        return try readBuffer(status, &buffer)
    }

    public func planDepthSnapshot(
        projectID: String,
        deadlineMilliseconds: UInt64 = 10_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(Data(projectID.utf8)) { slice in
            kshift_client_get_plan_depth_snapshot(
                handle,
                slice,
                deadlineMilliseconds,
                cancel?.rawHandle,
                &buffer
            )
        }
        return try readBuffer(status, &buffer)
    }

    public func cachedSnapshot(projectID: String) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(Data(projectID.utf8)) { slice in
            kshift_client_get_cached_snapshot(handle, slice, &buffer)
        }
        return try readBuffer(status, &buffer)
    }

    private func githubOperationAction(
        projectID: String,
        operationID: String,
        deadlineMilliseconds: UInt64,
        cancel: KshiftCancelToken?,
        invoke: (
            KshiftClientHandle,
            KshiftSlice,
            KshiftSlice,
            UInt64,
            KshiftCancelHandle?,
            UnsafeMutablePointer<KshiftBuffer>
        ) -> KshiftStatus
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(Data(projectID.utf8)) { projectSlice in
            withSlice(Data(operationID.utf8)) { operationSlice in
                invoke(
                    handle,
                    projectSlice,
                    operationSlice,
                    deadlineMilliseconds,
                    cancel?.rawHandle,
                    &buffer
                )
            }
        }
        return try readBuffer(status, &buffer)
    }

    public func executeCommand(
        _ commandJSON: Data,
        deadlineMilliseconds: UInt64 = 10_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(commandJSON) { slice in
            kshift_client_execute_command(handle, slice, deadlineMilliseconds, cancel?.rawHandle, &buffer)
        }
        return try readBuffer(status, &buffer)
    }

    public func executePlanDepthCommand(
        _ commandJSON: Data,
        deadlineMilliseconds: UInt64 = 10_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(commandJSON) { slice in
            kshift_client_execute_plan_depth_command(
                handle,
                slice,
                deadlineMilliseconds,
                cancel?.rawHandle,
                &buffer
            )
        }
        return try readBuffer(status, &buffer)
    }

    public func previewLinkedReschedule(
        _ request: Data, deadlineMilliseconds: UInt64 = 10_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(request) { slice in
            kshift_client_preview_linked_reschedule(handle, slice, deadlineMilliseconds, cancel?.rawHandle, &buffer)
        }
        return try readBuffer(status, &buffer)
    }

    public func executeLinkedReschedule(
        _ request: Data, deadlineMilliseconds: UInt64 = 10_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(request) { slice in
            kshift_client_execute_linked_reschedule(handle, slice, deadlineMilliseconds, cancel?.rawHandle, &buffer)
        }
        return try readBuffer(status, &buffer)
    }

    public func getPlanPredictions(
        _ request: Data, deadlineMilliseconds: UInt64 = 10_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(request) { slice in
            kshift_client_get_plan_predictions(handle, slice, deadlineMilliseconds, cancel?.rawHandle, &buffer)
        }
        return try readBuffer(status, &buffer)
    }

    public func planDepthReport(
        projectID: String,
        startsOn: String,
        endsOn: String,
        today: String,
        deadlineMilliseconds: UInt64 = 10_000,
        cancel: KshiftCancelToken? = nil
    ) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = withSlice(Data(projectID.utf8)) { projectSlice in
            withSlice(Data(startsOn.utf8)) { startsSlice in
                withSlice(Data(endsOn.utf8)) { endsSlice in
                    withSlice(Data(today.utf8)) { todaySlice in
                        kshift_client_get_plan_depth_report(
                            handle,
                            projectSlice,
                            startsSlice,
                            endsSlice,
                            todaySlice,
                            deadlineMilliseconds,
                            cancel?.rawHandle,
                            &buffer
                        )
                    }
                }
            }
        }
        return try readBuffer(status, &buffer)
    }

    public func watchProject(
        projectID: String,
        sinceRevision: UInt64 = 0,
        cancel: KshiftCancelToken? = nil
    ) throws -> KshiftSubscription {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var subscription: UnsafeMutableRawPointer?
        let status = withSlice(Data(projectID.utf8)) { slice in
            kshift_client_watch_project(handle, slice, sinceRevision, cancel?.rawHandle, &subscription)
        }
        try check(status)
        return KshiftSubscription(handle: subscription)
    }

    deinit {
        guard let handle else { return }
        _ = kshift_client_destroy(handle)
    }
}

public final class KshiftSubscription: @unchecked Sendable {
    private var handle: UnsafeMutableRawPointer?

    fileprivate init(handle: UnsafeMutableRawPointer?) {
        self.handle = handle
    }

    public func next(timeoutMilliseconds: UInt64 = 1_000) throws -> Data {
        guard let handle else { throw lastError(status: KSHIFT_STATUS_INVALID_HANDLE) }
        var buffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        let status = kshift_subscription_next(handle, timeoutMilliseconds, &buffer)
        return try readBuffer(status, &buffer)
    }

    deinit {
        guard let handle else { return }
        _ = kshift_subscription_destroy(handle)
    }
}

extension KshiftCancelToken {
    fileprivate var rawHandle: UnsafeMutableRawPointer? { handle }
}
