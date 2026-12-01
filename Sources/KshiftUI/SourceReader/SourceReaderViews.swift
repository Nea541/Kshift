import KshiftCore
import SwiftUI

public struct KshiftSourceReaderWindowRoot: View {
    private let value: SourceReaderWindowValue
    private let boundary: any KshiftSourceReaderBoundary
    private let registry: KshiftSourceReaderWindowRegistry
    private let controller: KshiftSourceReaderController?

    @StateObject private var model: KshiftSourceReaderViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openURL) private var openURL

    public init(
        value: SourceReaderWindowValue,
        boundary: any KshiftSourceReaderBoundary,
        registry: KshiftSourceReaderWindowRegistry,
        controller: KshiftSourceReaderController? = nil
    ) {
        self.value = value
        self.boundary = boundary
        self.registry = registry
        self.controller = controller
        _model = StateObject(wrappedValue: KshiftSourceReaderViewModel(
            identity: value.identity,
            boundary: boundary
        ))
    }

    public var body: some View {
        HStack(spacing: 0) {
            reader
            Divider()
            SourceReaderContextSidebar(
                identity: value.identity,
                page: model.page,
                bodyMarkdown: model.page?.bodyMarkdown ?? ""
            )
            .frame(width: 280)
        }
        .frame(minWidth: 860, minHeight: 560)
        .navigationTitle(windowTitle)
        .accessibilityIdentifier("source-reader-window")
        .onAppear {
            registry.register(value)
            controller?.select(value.identity)
        }
        .onDisappear {
            registry.unregister(instanceID: value.instanceID)
        }
        .task {
            await model.loadInitialIfNeeded()
        }
    }

    private var reader: some View {
        SourceReaderReaderPane(
            model: model,
            compact: false,
            onRefresh: { await model.refresh() },
            onOpenURL: openSourceURL,
            onDuplicate: duplicateWindow,
            onClose: { dismiss() }
        )
    }

    private var windowTitle: String {
        let object = model.page?.object
        let state = object?.freshness.title ?? "正在加载"
        let kind = object?.kind.title ?? value.identity.kind.title
        let number = object?.externalObjectID ?? value.identity.externalObjectID
        return "\(kind) #\(number) · \(value.identity.project.projectName) · \(state)"
    }

    private func openSourceURL() {
        guard let url = URL(string: model.page?.object.sourceURL ?? value.identity.sourceURL) else {
            return
        }
        openURL(url)
    }

    private func duplicateWindow() {
        let duplicate = registry.windowValue(for: value.identity, mode: .duplicate)
        openWindow(value: duplicate)
    }
}

public struct KshiftSourceReaderCompactRoot: View {
    private let value: SourceReaderWindowValue
    private let boundary: any KshiftSourceReaderBoundary
    @StateObject private var model: KshiftSourceReaderViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var isShowingContext = false
    private let onClose: (() -> Void)?

    public init(
        value: SourceReaderWindowValue,
        boundary: any KshiftSourceReaderBoundary,
        onClose: (() -> Void)? = nil
    ) {
        self.value = value
        self.boundary = boundary
        self.onClose = onClose
        _model = StateObject(wrappedValue: KshiftSourceReaderViewModel(
            identity: value.identity,
            boundary: boundary
        ))
    }

    public var body: some View {
        NavigationStack {
            SourceReaderReaderPane(
                model: model,
                compact: true,
                onRefresh: { await model.refresh() },
                onOpenURL: openSourceURL,
                onDuplicate: nil,
                onClose: { dismiss() }
            )
            .navigationTitle(navigationTitle)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { close() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        isShowingContext = true
                    } label: {
                        Label("Kshift 上下文", systemImage: "sidebar.right")
                    }
                    .accessibilityIdentifier("source-reader-context")

                    Button {
                        Swift.Task { await model.refresh() }
                    } label: {
                        Label("刷新原文", systemImage: "arrow.clockwise")
                    }
                    .disabled(model.isLoadingInitial)
                }
            }
            .sheet(isPresented: $isShowingContext) {
                NavigationStack {
                    SourceReaderContextSidebar(
                        identity: value.identity,
                        page: model.page,
                        bodyMarkdown: model.page?.bodyMarkdown ?? ""
                    )
                    .navigationTitle("Kshift 上下文")
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { isShowingContext = false }
                        }
                    }
                }
                .presentationDetents([.medium, .large])
            }
        }
        .task {
            await model.loadInitialIfNeeded()
        }
        .accessibilityIdentifier("source-reader-compact")
    }

    private var navigationTitle: String {
        let kind = model.page?.object.kind.title ?? value.identity.kind.title
        let number = model.page?.object.externalObjectID ?? value.identity.externalObjectID
        return "\(kind) #\(number)"
    }

    private func openSourceURL() {
        guard let url = URL(string: model.page?.object.sourceURL ?? value.identity.sourceURL) else {
            return
        }
        openURL(url)
    }

    private func close() {
        if let onClose {
            onClose()
        } else {
            dismiss()
        }
    }
}

private struct SourceReaderReaderPane: View {
    @ObservedObject var model: KshiftSourceReaderViewModel
    let compact: Bool
    let onRefresh: @MainActor () async -> Void
    let onOpenURL: @MainActor () -> Void
    let onDuplicate: (@MainActor () -> Void)?
    let onClose: @MainActor () -> Void

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                header

                if let availability = model.availability {
                    SourceReaderStatusBanner(
                        availability: availability,
                        freshness: model.page?.object.freshness ?? .unknown,
                        lastSyncedAt: model.page?.object.lastSyncedAt
                    )
                }

                if let error = model.error, model.page != nil {
                    HStack(alignment: .center, spacing: 10) {
                        Label("刷新原文失败：\(error.localizedDescription)", systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                            .font(.caption)
                        Spacer()
                        if error.isRetryable {
                            Button("重试") {
                                Swift.Task { await onRefresh() }
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(10)
                    .background(.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
                    .accessibilityIdentifier("source-reader-refresh-error")
                }

                if model.isLoadingInitial, model.page == nil {
                    SourceReaderLoadingView()
                } else if let error = model.error, model.page == nil {
                    SourceReaderFailureView(error: error, retry: onRefresh)
                } else if let page = model.page {
                    sourceContent(page)
                }
            }
            .frame(maxWidth: 860, alignment: .leading)
            .padding(compact ? 18 : 28)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .background(.background)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: objectKind.symbol)
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 32, height: 32)
                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 7) {
                        Text(objectKind.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text("#\(externalObjectID)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        SourceReaderFreshnessDot(freshness: model.page?.object.freshness)
                    }

                    Text(model.page?.object.title ?? model.identity.title ?? "GitHub 原文")
                        .font(compact ? .title2.weight(.semibold) : .title.weight(.semibold))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                if !compact {
                    controls
                }
            }

            HStack(spacing: 14) {
                Label(model.page?.object.authorLogin ?? "未知作者", systemImage: "person.crop.circle")
                if let updated = model.page?.object.externalUpdatedAt {
                    Label(Self.displayTimestamp(updated), systemImage: "clock")
                }
                Button(action: onOpenURL) {
                    Label("在 GitHub 打开", systemImage: "arrow.up.right.square")
                }
                .buttonStyle(.borderless)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .contain)
    }

    private var controls: some View {
        HStack(spacing: 8) {
            Button {
                Swift.Task { await onRefresh() }
            } label: {
                Label("刷新", systemImage: "arrow.clockwise")
            }
            .disabled(model.isLoadingInitial)
            .help("刷新 GitHub 原文和一页评论")

            if let onDuplicate {
                Button(action: onDuplicate) {
                    Label("复制窗口", systemImage: "plus.rectangle.on.rectangle")
                }
                .help("为当前 Source 打开第二个窗口")
            }

            Button(action: onClose) {
                Label("关闭", systemImage: "xmark")
            }
            .labelStyle(.iconOnly)
            .help("关闭原文窗口")
        }
        .buttonStyle(.bordered)
        .labelStyle(.iconOnly)
    }

    @ViewBuilder
    private func sourceContent(_ page: SourceReaderPage) -> some View {
        switch page.availability {
        case .unauthorized:
            ContentUnavailableView(
                "GitHub 原文不可用",
                systemImage: "lock.shield",
                description: Text(page.permission.reason.title)
            )
            .frame(maxWidth: .infinity, minHeight: 260)
            .accessibilityIdentifier("source-reader-unauthorized")
        case .deleted:
            ContentUnavailableView(
                "GitHub 对象已删除",
                systemImage: "trash",
                description: Text("已保留 tombstone 状态，不展示已删除对象的正文。")
            )
            .frame(maxWidth: .infinity, minHeight: 260)
            .accessibilityIdentifier("source-reader-deleted")
        case .available, .backfilling, .stale, .error:
            article(page)
        }
    }

    private func article(_ page: SourceReaderPage) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 10) {
                Label("GitHub 原文", systemImage: "doc.plaintext")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)

                KshiftMarkdownText(source: page.bodyMarkdown, isPlaceholder: page.bodyMarkdown.isEmpty)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("source-reader-body")

                if page.bodyIsTruncated {
                    Label(
                        "正文超过 512 KiB，当前仅为有界投影。请使用“在 GitHub 打开”查看 provider 原文。",
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(.caption)
                    .foregroundStyle(.orange)
                }
            }
            .padding(18)
            .background(.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .stroke(.separator.opacity(0.45), lineWidth: 0.5)
            }

            commentsSection(page)
        }
    }

    private func commentsSection(_ page: SourceReaderPage) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Comments", systemImage: "bubble.left")
                    .font(.headline)
                Text("\(model.comments.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Text("GitHub provider order")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            if model.comments.isEmpty {
                Text(page.availability == .backfilling ? "评论正在回填。" : "暂无评论。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 12)
            } else {
                ForEach(model.comments) { comment in
                    SourceReaderCommentView(comment: comment)
                }
            }

            if let paginationError = model.paginationError {
                HStack {
                    Label(paginationError.localizedDescription, systemImage: "exclamationmark.triangle")
                    Spacer()
                    Button("重试") {
                        Swift.Task { await model.loadMoreComments() }
                    }
                }
                .font(.caption)
                .foregroundStyle(.orange)
            }

            if model.canLoadMoreComments {
                Button {
                    Swift.Task { await model.loadMoreComments() }
                } label: {
                    if model.isLoadingMore {
                        ProgressView()
                    } else {
                        Label("加载更多评论", systemImage: "chevron.down.circle")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(model.isLoadingMore)
            }
        }
    }

    private var objectKind: SourceReaderKind {
        model.page?.object.kind ?? model.identity.kind
    }

    private var externalObjectID: String {
        model.page?.object.externalObjectID ?? model.identity.externalObjectID
    }

    private static func displayTimestamp(_ value: String) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = formatter.date(from: value) ?? {
            formatter.formatOptions = [.withInternetDateTime]
            return formatter.date(from: value)
        }()
        guard let date else { return value }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}

private struct SourceReaderContextSidebar: View {
    let identity: SourceReaderIdentity
    let page: SourceReaderPage?
    let bodyMarkdown: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Kshift 上下文")
                        .font(.headline)
                    Text("不是 GitHub 原文")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                }

                SourceReaderContextSection(title: "项目") {
                    contextRow("项目", identity.project.projectName)
                    contextRow("Repository", identity.project.repositoryFullName ?? "未知")
                    contextRow("Host", identity.project.host)
                }

                SourceReaderContextSection(title: "来源身份") {
                    contextRow("类型", page?.object.kind.title ?? identity.kind.title)
                    contextRow("外部 ID", page?.object.externalObjectID ?? identity.externalObjectID)
                    contextRow("Kshift object ID", identity.objectID, monospaced: true)
                    contextRow("Binding", identity.bindingID, monospaced: true)
                    contextRow("Source version", page?.object.sourceVersion ?? identity.sourceVersion, monospaced: true)
                }

                if let page {
                    SourceReaderContextSection(title: "同步") {
                        contextRow("Freshness", page.object.freshness.title)
                        contextRow("Last sync", page.object.lastSyncedAt ?? "未知")
                        contextRow("Visibility", page.object.visibility.rawValue)
                        if let state = page.object.workflowState {
                            contextRow("GitHub state", state)
                        }
                    }

                    SourceReaderContextSection(title: "权限") {
                        contextRow("Allowed", page.permission.allowed ? "Yes" : "No")
                        contextRow("Access", page.permission.effectiveAccess.rawValue)
                        contextRow("Reason", page.permission.reason.title)
                        if let checkedAt = page.permission.checkedAt {
                            contextRow("Checked", checkedAt)
                        }
                    }

                    let links = SourceReaderMarkdownLinks.extract(from: bodyMarkdown)
                    if !links.isEmpty {
                        SourceReaderContextSection(title: "正文内链接") {
                            ForEach(links, id: \.absoluteString) { link in
                                Link(link.lastPathComponent.isEmpty ? link.host ?? link.absoluteString : link.lastPathComponent, destination: link)
                                    .font(.caption)
                                    .lineLimit(1)
                            }
                        }
                    }
                }

                Text("Kshift 不在此区域注入摘要、AI 结论、关系推断或进度。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(18)
        }
        .background(.primary.opacity(0.025))
        .accessibilityIdentifier("source-reader-kshift-context")
    }

    private func contextRow(_ title: String, _ value: String, monospaced: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
            Text(value)
                .font(monospaced ? .caption.monospaced() : .caption)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct SourceReaderContextSection<Content: View>: View {
    let title: String
    let content: Content

    init(title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            content
        }
        .padding(.bottom, 2)
    }
}

private struct SourceReaderCommentView: View {
    let comment: SourceReaderComment

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(comment.authorLogin ?? "未知作者", systemImage: "person.crop.circle")
                    .font(.caption.weight(.semibold))
                Spacer()
                Text(comment.sourceCreatedAt ?? "时间未知")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)
            }
            KshiftMarkdownText(source: comment.bodyMarkdown, isPlaceholder: comment.bodyMarkdown.isEmpty)
                .textSelection(.enabled)
            if comment.isTruncated {
                Label("评论超过 128 KiB，当前为有界投影。", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(14)
        .background(.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(.separator.opacity(0.45), lineWidth: 0.5)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("source-reader-comment-\(comment.externalCommentID)")
    }
}

private struct SourceReaderStatusBanner: View {
    let availability: SourceReaderAvailability
    let freshness: SourceReaderFreshness
    let lastSyncedAt: String?

    var body: some View {
        if let message {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: symbol)
                    .foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 3) {
                    Text(freshness.title)
                        .font(.caption.weight(.bold))
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let lastSyncedAt {
                    Text(lastSyncedAt)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(12)
            .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
            .accessibilityIdentifier("source-reader-status-\(availability.rawValue)")
        }
    }

    private var message: String? {
        switch availability {
        case .available: nil
        case .backfilling: "正在回填 GitHub 原文和评论，当前内容可能尚不完整。"
        case .stale: "显示最后一次成功同步的原文。刷新前不得把该内容视为当前事实。"
        case .unauthorized: "用户 GitHub 权限、Kshift 项目权限或连接权限不足，原文内容已隐藏。"
        case .deleted: "该 GitHub 对象已删除；正文与评论已隐藏。"
        case .error: "同步失败。若已有最后成功投影，仅按过期来源内容展示。"
        }
    }

    private var symbol: String {
        switch availability {
        case .available: "checkmark.circle"
        case .backfilling, .stale: "clock.badge.exclamationmark"
        case .unauthorized: "lock.shield"
        case .deleted: "trash"
        case .error: "exclamationmark.triangle"
        }
    }

    private var tint: Color {
        switch availability {
        case .available: .green
        case .backfilling: .blue
        case .stale: .orange
        case .unauthorized, .deleted, .error: .red
        }
    }
}

private struct SourceReaderFreshnessDot: View {
    let freshness: SourceReaderFreshness?

    var body: some View {
        if let freshness {
            Label(freshness.title, systemImage: "circle.fill")
                .font(.caption2)
                .labelStyle(.titleAndIcon)
                .foregroundStyle(color)
                .accessibilityLabel("同步状态：\(freshness.title)")
        }
    }

    private var color: Color {
        switch freshness {
        case .fresh: .green
        case .stale, .backfilling: .orange
        case .unauthorized, .error, .disabled: .red
        case .unknown, .none: .secondary
        }
    }
}

private struct SourceReaderLoadingView: View {
    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text("正在读取 GitHub 原文…")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 260)
    }
}

private struct SourceReaderFailureView: View {
    let error: SourceReaderError
    let retry: @MainActor () async -> Void

    var body: some View {
        ContentUnavailableView {
            Label("无法读取原文", systemImage: "exclamationmark.triangle")
        } description: {
            Text(error.localizedDescription)
        } actions: {
            if error.isRetryable {
                Button("重试") { Swift.Task { await retry() } }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 260)
        .accessibilityIdentifier("source-reader-error")
    }
}

private enum SourceReaderMarkdownLinks {
    static func extract(from markdown: String) -> [URL] {
        guard let expression = try? NSRegularExpression(
            pattern: #"https://[^\s\)\]>]+"#,
            options: [.caseInsensitive]
        ) else {
            return []
        }
        let range = NSRange(markdown.startIndex..<markdown.endIndex, in: markdown)
        var seen: Set<String> = []
        return expression.matches(in: markdown, range: range).compactMap { match in
            guard let sourceRange = Range(match.range, in: markdown) else { return nil }
            let value = String(markdown[sourceRange]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;"))
            guard seen.insert(value).inserted, let url = URL(string: value) else { return nil }
            return url
        }
    }
}
