import Combine
import Foundation
import KshiftCore

@MainActor
public final class KshiftSourceReaderViewModel: ObservableObject {
    @Published public private(set) var page: SourceReaderPage?
    @Published public private(set) var comments: [SourceReaderComment] = []
    @Published public private(set) var isLoadingInitial = false
    @Published public private(set) var isLoadingMore = false
    @Published public private(set) var error: SourceReaderError?
    @Published public private(set) var paginationError: SourceReaderError?

    public let identity: SourceReaderIdentity
    private let boundary: any KshiftSourceReaderBoundary
    private let commentPageSize: UInt32

    public init(
        identity: SourceReaderIdentity,
        boundary: any KshiftSourceReaderBoundary,
        commentPageSize: UInt32 = 50
    ) {
        self.identity = identity
        self.boundary = boundary
        self.commentPageSize = commentPageSize
    }

    public var availability: SourceReaderAvailability? { page?.availability }
    public var canLoadMoreComments: Bool {
        page?.nextCommentPageToken != nil && !isLoadingMore && !isLoadingInitial
    }

    public func loadInitialIfNeeded() async {
        guard page == nil, !isLoadingInitial else { return }
        await load(reset: true, pageToken: nil)
    }

    public func refresh() async {
        guard !isLoadingInitial else { return }
        await load(reset: true, pageToken: nil)
    }

    public func loadMoreComments() async {
        guard let token = page?.nextCommentPageToken, !isLoadingMore else { return }
        await load(reset: false, pageToken: token)
    }

    private func load(reset: Bool, pageToken: String?) async {
        if reset {
            isLoadingInitial = true
            error = nil
        } else {
            isLoadingMore = true
            paginationError = nil
        }

        defer {
            isLoadingInitial = false
            isLoadingMore = false
        }

        do {
            let response = try await boundary.loadSourceDocument(
                identity: identity,
                commentPageToken: pageToken,
                commentPageSize: commentPageSize
            )
            guard response.object.objectID == identity.objectID,
                  identity.bindingID.isEmpty || response.object.bindingID == identity.bindingID
            else {
                throw SourceReaderError.invalidResponse("原文响应与当前 Source 不匹配。")
            }
            apply(response, reset: reset)
        } catch let sourceError as SourceReaderError {
            if reset {
                error = sourceError
            } else {
                paginationError = sourceError
            }
        } catch {
            let sourceError = SourceReaderError.transport(error.localizedDescription)
            if reset {
                self.error = sourceError
            } else {
                paginationError = sourceError
            }
        }
    }

    private func apply(_ response: SourceReaderPage, reset: Bool) {
        page = response
        let merged = reset ? response.comments : comments + response.comments
        comments = Self.orderedUniqueComments(merged)
        if reset {
            paginationError = nil
        }
    }

    public static func orderedUniqueComments(
        _ comments: [SourceReaderComment]
    ) -> [SourceReaderComment] {
        var seen: Set<String> = []
        return comments
            .filter { seen.insert($0.commentID).inserted }
            .sorted {
                if $0.providerPosition != $1.providerPosition {
                    return $0.providerPosition < $1.providerPosition
                }
                if $0.sourceCreatedAt != $1.sourceCreatedAt {
                    return ($0.sourceCreatedAt ?? "") < ($1.sourceCreatedAt ?? "")
                }
                return $0.externalCommentID < $1.externalCommentID
            }
    }
}
