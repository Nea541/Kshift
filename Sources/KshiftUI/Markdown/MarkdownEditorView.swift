import SwiftUI

enum MarkdownViewMode: String, CaseIterable, Identifiable, Sendable {
    case livePreview
    case source

    var id: String { rawValue }

    var title: String {
        switch self {
        case .livePreview: "实时预览"
        case .source: "源码"
        }
    }

    var symbol: String {
        switch self {
        case .livePreview: "doc.richtext"
        case .source: "chevron.left.forwardslash.chevron.right"
        }
    }
}

enum MarkdownModeControlStyle: Sendable {
    case segmented
    case menu
}

struct MarkdownToolbarMetrics: Equatable, Sendable {
    let buttonHitSize: CGFloat
    let buttonVisualSize: CGFloat
    let iconSize: CGFloat

    static let pointer = MarkdownToolbarMetrics(
        buttonHitSize: 32,
        buttonVisualSize: 26,
        iconSize: 13
    )
    static let touch = MarkdownToolbarMetrics(
        buttonHitSize: 44,
        buttonVisualSize: 32,
        iconSize: 14
    )

    static let keyboard = MarkdownToolbarMetrics(buttonHitSize: 44, buttonVisualSize: 34, iconSize: 18)

    static let itemSpacing: CGFloat = 2
    static let groupDividerHeight: CGFloat = 16
    static let groupDividerPadding: CGFloat = 4
    static let groupDividerOpacity: Double = 0.28
    static let inactiveForegroundOpacity: Double = 0.86
    static let activeBackgroundOpacity: Double = 0.16
    static let hoverBackgroundOpacity: Double = 0.065

    var rowHeight: CGFloat { buttonHitSize }
}

struct MarkdownEditorView: View {
    @Binding var text: String
    @Binding var mode: MarkdownViewMode
    let title: String
    var showsHeader = true
    var showsToolbar = true
    var paneHeight: CGFloat = 176
    var showsBackground = true
    var modeControlStyle: MarkdownModeControlStyle = .segmented
    var toolbarMetrics: MarkdownToolbarMetrics = .pointer
    var headerLeadingInset: CGFloat = 12
    private let activeFormatsBinding: Binding<Set<MarkdownFormattingCommand>>?
    private let formatCommandBinding: Binding<MarkdownFormattingCommand?>?
    private let onFocusChange: ((Bool) -> Void)?
    private let dismissFocusRequest: Bool
    private let isQuickEntry: Bool

    @State private var liveText: AttributedString
    @State private var liveSelection = AttributedTextSelection()
    @State private var activeFormats: Set<MarkdownFormattingCommand> = []
    @State private var stylingTask: Task<Void, Never>?
    @State private var lastKnownSource: String
    @State private var lastKnownSourceSelection = 0..<0
    @State private var editHistory = MarkdownEditHistory()
    @State private var isModeControlHovered = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FocusState private var isLiveFocused: Bool
    @FocusState private var isSourceFocused: Bool

    init(
        text: Binding<String>,
        mode: Binding<MarkdownViewMode>,
        title: String = "描述",
        showsHeader: Bool = true,
        showsToolbar: Bool = true,
        paneHeight: CGFloat = 176,
        isQuickEntry: Bool = false,
        showsBackground: Bool = true,
        modeControlStyle: MarkdownModeControlStyle = .segmented,
        toolbarMetrics: MarkdownToolbarMetrics = .pointer,
        headerLeadingInset: CGFloat = 12,
        activeFormatsBinding: Binding<Set<MarkdownFormattingCommand>>? = nil,
        formatCommandBinding: Binding<MarkdownFormattingCommand?>? = nil,
        dismissFocusRequest: Bool = false,
        onFocusChange: ((Bool) -> Void)? = nil
    ) {
        _text = text
        _mode = mode
        self.title = title
        self.showsHeader = showsHeader
        self.showsToolbar = showsToolbar
        self.paneHeight = paneHeight
        self.isQuickEntry = isQuickEntry
        self.showsBackground = showsBackground
        self.modeControlStyle = modeControlStyle
        self.toolbarMetrics = toolbarMetrics
        self.headerLeadingInset = headerLeadingInset
        self.activeFormatsBinding = activeFormatsBinding
        self.formatCommandBinding = formatCommandBinding
        self.onFocusChange = onFocusChange
        self.dismissFocusRequest = dismissFocusRequest
        _liveText = State(
            initialValue: MarkdownLivePreviewStyler.style(
                text.wrappedValue,
                selections: []
            )
        )
        _lastKnownSource = State(initialValue: text.wrappedValue)
    }

    var body: some View {
        editorBody
            .onChange(of: dismissFocusRequest) {
                isLiveFocused = false
                isSourceFocused = false
            }
            .onChange(of: activeFormats) { _, formats in
                activeFormatsBinding?.wrappedValue = formats
            }
            .onChange(of: formatCommandBinding?.wrappedValue) { _, command in
                guard let command else { return }
                formatCommandBinding?.wrappedValue = nil
                applyFormat(command)
            }
            .onChange(of: isLiveFocused) { _, _ in
                onFocusChange?(isLiveFocused || isSourceFocused)
            }
            .onChange(of: isSourceFocused) { _, _ in
                onFocusChange?(isLiveFocused || isSourceFocused)
            }
            .onAppear {
                activeFormatsBinding?.wrappedValue = activeFormats
                onFocusChange?(isLiveFocused || isSourceFocused)
            }
    }

    private var editorBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsHeader {
                header
                    .padding(.bottom, 6)
            }
            if showsToolbar {
                Group {
                    if mode == .livePreview {
                        MarkdownFormattingToolbar(
                            activeFormats: activeFormats,
                            characterCount: showsHeader || text.isEmpty ? nil : text.count,
                            metrics: toolbarMetrics,
                            onCommand: applyFormat
                        )
                    } else {
                        sourceModeNote
                    }
                }
                Divider()
                    .opacity(0.55)
            }
            editorSurface
            if mode == .livePreview, let validation = MarkdownLivePreviewValidation.message(for: text) {
                Text(validation)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 6)
                    .accessibilityIdentifier("markdown-live-preview-validation")
            }
        }
        .padding(showsBackground ? 12 : 0)
        .background(
            .primary.opacity(showsBackground ? 0.025 : 0),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .onChange(of: text) { _, newValue in
            synchronizeExternalText(newValue)
        }
        .onChange(of: liveText) { _, _ in
            handleLiveTextChange()
        }
        .onChange(of: liveSelection) { _, _ in
            recordSelectionIfTextIsStable()
            schedulePresentationRefresh(revealingSelection: isLiveFocused)
        }
        .onChange(of: isLiveFocused) { _, _ in
            schedulePresentationRefresh(revealingSelection: isLiveFocused)
        }
        .onChange(of: mode) { _, newMode in
            if newMode == .livePreview {
                synchronizeExternalText(text)
                Task { @MainActor in
                    isLiveFocused = true
                }
            } else {
                isSourceFocused = true
            }
        }
        .onDisappear {
            stylingTask?.cancel()
        }
    }

    @ViewBuilder
    private var header: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    headerTitle
                    headerCharacterCount
                }
                modePicker
            }
        } else {
            HStack(spacing: 6) {
                headerTitle
                headerCharacterCount
                Spacer(minLength: 4)
                modePicker
                    .frame(width: modeControlStyle == .segmented ? 176 : nil)
            }
        }
    }

    private var headerTitle: some View {
        Text(title)
            .font(.caption.weight(.bold))
            .foregroundStyle(.secondary)
            .padding(.leading, headerLeadingInset)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var headerCharacterCount: some View {
        if !text.isEmpty {
            Text("\(text.count) 字符")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
        }
    }

    @ViewBuilder
    private var modePicker: some View {
        switch modeControlStyle {
        case .segmented:
            Picker("Markdown 显示模式", selection: $mode) {
                ForEach(MarkdownViewMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .accessibilityLabel("Markdown 显示模式")
            .accessibilityIdentifier("markdown-mode")
        case .menu:
            MobileMenu("Markdown 显示模式") {
                ForEach(MarkdownViewMode.allCases) { option in
                    MobileActionButton {
                        mode = option
                    } label: {
                        HStack {
                            Label(option.title, systemImage: option.symbol)
                            if mode == option {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(mode.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary.opacity(0.78))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(mode.title)
                .padding(.horizontal, 7)
                .frame(minHeight: 26)
                .background(
                    isModeControlHovered ? Color.primary.opacity(0.06) : Color.clear,
                    in: Capsule(style: .continuous)
                )
                .contentShape(Capsule(style: .continuous))
                .onHover { isModeControlHovered = $0 }
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .accessibilityLabel("Markdown 显示模式")
            .accessibilityValue(mode.title)
            .accessibilityIdentifier("markdown-mode")
        }
    }

    private var sourceModeNote: some View {
        HStack(spacing: 6) {
            Image(systemName: "chevron.left.forwardslash.chevron.right")
                .font(.system(size: 11, weight: .semibold))
            Text("源码模式 · 直接编辑 Markdown")
                .font(.caption)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.secondary)
        .frame(minHeight: toolbarMetrics.rowHeight)
        .padding(.horizontal, 2)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("markdown-source-mode-note")
    }

    @ViewBuilder
    private var editorSurface: some View {
        Group {
            switch mode {
            case .livePreview:
                livePreviewPane
            case .source:
                sourcePane
            }
        }
        .frame(maxWidth: .infinity, minHeight: paneHeight, maxHeight: paneHeight)
    }

    private var livePreviewPane: some View {
        TextEditor(text: $liveText, selection: $liveSelection)
            .font(isQuickEntry ? .subheadline : .body)
            .padding(isQuickEntry ? 0 : 8)
            .scrollContentBackground(.hidden)
            .writingToolsBehavior(.disabled)
            .focused($isLiveFocused)
            .overlay(alignment: .topLeading) {
                if Self.shouldShowLivePlaceholder(for: text, isFocused: isLiveFocused) {
                    Text(isQuickEntry ? "描述" : (showsToolbar ? "输入描述，说明背景、范围或验收标准…" : "添加描述"))
                        .font(isQuickEntry ? .subheadline : .body)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, isQuickEntry ? 5 : 11)
                        .padding(.vertical, isQuickEntry ? 8 : 14)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .onKeyPress(phases: .down) { handleKeyPress($0) }
            .background(alignment: .topLeading) {
                if isLiveFocused {
                    HStack(spacing: 0) {
                        Button("撤销 Markdown 编辑") { _ = undoLastEdit() }
                            .keyboardShortcut("z", modifiers: .command)
                        Button("重做 Markdown 编辑") { _ = redoLastEdit() }
                            .keyboardShortcut("z", modifiers: [.command, .shift])
                    }
                    .frame(width: 1, height: 1)
                    .opacity(0.001)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .accessibilityLabel("Markdown 实时预览")
            .accessibilityValue(activeFormats.map(\.title).sorted().joined(separator: "、"))
            .accessibilityIdentifier("markdown-live-preview-editor")
    }

    private var sourcePane: some View {
        TextEditor(text: $text)
            .font(.system(.body, design: .monospaced))
            .padding(isQuickEntry ? 0 : 8)
            .scrollContentBackground(.hidden)
            .writingToolsBehavior(.disabled)
            .focused($isSourceFocused)
            .overlay(alignment: .topLeading) {
                if Self.shouldShowSourcePlaceholder(for: text, isFocused: isSourceFocused) {
                    Text("输入 Markdown 源码")
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, isQuickEntry ? 5 : 11)
                        .padding(.vertical, 16)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityLabel("Markdown 源码")
            .accessibilityIdentifier("markdown-source-editor")
    }

    static func shouldShowSourcePlaceholder(for text: String, isFocused: Bool) -> Bool {
        text.isEmpty && !isFocused
    }

    static func shouldShowLivePlaceholder(for text: String, isFocused: Bool) -> Bool {
        text.isEmpty && !isFocused
    }

    static func shouldShowPlaceholder(for text: String, isFocused: Bool) -> Bool {
        shouldShowSourcePlaceholder(for: text, isFocused: isFocused)
    }

    private func applyFormat(_ command: MarkdownFormattingCommand) {
        let source = MarkdownLivePreviewDisplayText.source(from: String(liveText.characters))
        let selection = currentSourceSelection(in: source)
        let result = MarkdownFormattingEngine.apply(command, to: source, selection: selection)
        applyProgrammaticEditingResult(result)
        Task { @MainActor in
            isLiveFocused = true
        }
    }

    private func handleKeyPress(_ press: KeyPress) -> KeyPress.Result {
        let key = String(press.key.character).lowercased()
        if press.modifiers.contains(.command), key == "z" {
            if press.modifiers.contains(.shift) {
                return redoLastEdit() ? .handled : .ignored
            }
            return undoLastEdit() ? .handled : .ignored
        }

        let source = MarkdownLivePreviewDisplayText.source(from: String(liveText.characters))
        let selection = currentSourceSelection(in: source)
        if press.key == .return,
           let result = MarkdownLivePreviewEditing.handleReturn(
               in: source,
               selection: selection
           ) {
            applyProgrammaticEditingResult(result)
            return .handled
        }
        if press.key == .delete,
           let result = MarkdownLivePreviewEditing.handleDeleteBackward(
               in: source,
               selection: selection
           ) {
            applyProgrammaticEditingResult(result)
            return .handled
        }
        return .ignored
    }

    private func undoLastEdit() -> Bool {
        guard let previous = editHistory.undo(current: currentEditSnapshot()) else {
            return false
        }
        applyProgrammaticEditingResult(
            MarkdownFormattingResult(text: previous.text, selection: previous.selection),
            recordHistory: false
        )
        return true
    }

    private func redoLastEdit() -> Bool {
        guard let next = editHistory.redo(current: currentEditSnapshot()) else {
            return false
        }
        applyProgrammaticEditingResult(
            MarkdownFormattingResult(text: next.text, selection: next.selection),
            recordHistory: false
        )
        return true
    }

    private func currentEditSnapshot() -> MarkdownEditSnapshot {
        MarkdownEditSnapshot(
            text: lastKnownSource,
            selection: lastKnownSourceSelection
        )
    }

    private func handleLiveTextChange() {
        let source = MarkdownLivePreviewDisplayText.source(from: String(liveText.characters))
        guard source != lastKnownSource else { return }
        let selection = currentSourceSelection(in: source)

        if let result = MarkdownLivePreviewEditing.handleInsertedNewline(
            previousText: lastKnownSource,
            previousSelection: lastKnownSourceSelection,
            currentText: source
        ) ?? MarkdownLivePreviewEditing.handleDeletedCharacter(
            previousText: lastKnownSource,
            previousSelection: lastKnownSourceSelection,
            currentText: source
        ) {
            applyProgrammaticEditingResult(result)
            return
        }

        editHistory.record(currentEditSnapshot())
        if source != text {
            text = source
        }
        lastKnownSource = source
        lastKnownSourceSelection = selection
        schedulePresentationRefresh(
            revealingSelection: isLiveFocused,
            source: source,
            selection: selection
        )
    }

    private func applyProgrammaticEditingResult(
        _ result: MarkdownFormattingResult,
        recordHistory: Bool = true
    ) {
        if recordHistory, lastKnownSource != result.text {
            editHistory.record(currentEditSnapshot())
        }
        let styled = MarkdownLivePreviewStyler.style(
            result.text,
            selections: [result.selection]
        )
        lastKnownSource = result.text
        lastKnownSourceSelection = result.selection
        if text != result.text {
            text = result.text
        }
        if liveText != styled {
            liveText = styled
        }
        liveSelection = MarkdownLivePreviewStyler.selection(
            for: [result.selection],
            in: styled
        )
        activeFormats = MarkdownLivePreviewDocument.parse(result.text)
            .activeFormats(for: [result.selection])
    }

    private func synchronizeExternalText(_ source: String) {
        let presentationSource = MarkdownLivePreviewDisplayText.source(
            from: String(liveText.characters)
        )
        guard presentationSource != source else { return }
        let currentOffset = currentSourceSelection(in: source).lowerBound
        let offset = min(currentOffset, source.count)
        let ranges = [offset..<offset]
        let revealRanges = mode == .livePreview ? ranges : []
        let styled = MarkdownLivePreviewStyler.style(source, selections: revealRanges)
        lastKnownSource = source
        lastKnownSourceSelection = offset..<offset
        if liveText != styled {
            liveText = styled
        }
        liveSelection = MarkdownLivePreviewStyler.selection(for: ranges, in: styled)
        activeFormats = MarkdownLivePreviewDocument.parse(source).activeFormats(for: revealRanges)
    }

    private func schedulePresentationRefresh(
        revealingSelection: Bool,
        source: String? = nil,
        selection: Range<Int>? = nil
    ) {
        let resolvedSource = source ?? MarkdownLivePreviewDisplayText.source(
            from: String(liveText.characters)
        )
        let resolvedSelection = selection ?? currentSourceSelection(in: resolvedSource)
        stylingTask?.cancel()
        stylingTask = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled else { return }
            refreshPresentation(
                revealingSelection: revealingSelection,
                source: resolvedSource,
                selection: resolvedSelection
            )
        }
    }

    private func refreshPresentation(
        revealingSelection: Bool,
        source: String? = nil,
        selection: Range<Int>? = nil
    ) {
        let resolvedSource = source ?? MarkdownLivePreviewDisplayText.source(
            from: String(liveText.characters)
        )
        let resolvedSelection = selection ?? currentSourceSelection(in: resolvedSource)
        let ranges = [resolvedSelection]
        let revealRanges = revealingSelection && mode == .livePreview ? ranges : []
        let styled = MarkdownLivePreviewStyler.style(
            resolvedSource,
            selections: revealRanges
        )
        let currentRanges = MarkdownLivePreviewStyler.characterRanges(
            from: liveSelection,
            in: liveText
        )
        let charactersMatch = Array(liveText.characters) == Array(styled.characters)
        if charactersMatch {
            if styled != liveText {
                _ = MarkdownLivePreviewStyler.applyPresentation(
                    to: &liveText,
                    source: resolvedSource,
                    selections: revealRanges
                )
            }
            if currentRanges != ranges {
                liveSelection = MarkdownLivePreviewStyler.selection(for: ranges, in: liveText)
            }
        } else {
            liveText = styled
            liveSelection = MarkdownLivePreviewStyler.selection(for: ranges, in: styled)
        }
        activeFormats = MarkdownLivePreviewDocument.parse(resolvedSource)
            .activeFormats(for: revealRanges)
        lastKnownSource = resolvedSource
        lastKnownSourceSelection = resolvedSelection
    }

    private func currentSourceSelection(in source: String) -> Range<Int> {
        if let range = MarkdownLivePreviewStyler.characterRanges(
            from: liveSelection,
            in: liveText
        ).first {
            return clampedSelection(range, to: source.count)
        }
        return lastKnownSourceSelection.lowerBound..<lastKnownSourceSelection.lowerBound
    }

    private func recordSelectionIfTextIsStable() {
        let source = MarkdownLivePreviewDisplayText.source(from: String(liveText.characters))
        guard source == lastKnownSource,
              let range = MarkdownLivePreviewStyler.characterRanges(
                  from: liveSelection,
                  in: liveText
              ).first
        else { return }
        lastKnownSourceSelection = clampedSelection(range, to: source.count)
    }

    private func clampedSelection(_ range: Range<Int>, to count: Int) -> Range<Int> {
        let lower = min(max(range.lowerBound, 0), count)
        let upper = min(max(range.upperBound, lower), count)
        return lower..<upper
    }
}

struct MarkdownFormattingToolbar: View {
    let activeFormats: Set<MarkdownFormattingCommand>
    let characterCount: Int?
    let metrics: MarkdownToolbarMetrics
    let onCommand: (MarkdownFormattingCommand) -> Void

    private static let commandGroups: [[MarkdownFormattingCommand]] = [
        [.bold, .italic, .strikethrough, .inlineCode],
        [.heading, .bulletList, .numberedList, .todoList, .orderedTodoList, .quote],
        [.link],
    ]

    var body: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                commandGroups
            }

            Spacer(minLength: 4)

            if let characterCount {
                Text("\(characterCount) 字符")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
        .frame(minHeight: metrics.rowHeight)
        .padding(.horizontal, 2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("markdown-format-toolbar")
    }

    private var commandGroups: some View {
        HStack(spacing: 0) {
            ForEach(Array(Self.commandGroups.enumerated()), id: \.offset) { index, group in
                if index > 0 {
                    Rectangle()
                        .fill(Color.primary.opacity(MarkdownToolbarMetrics.groupDividerOpacity))
                        .frame(
                            width: 1,
                            height: MarkdownToolbarMetrics.groupDividerHeight
                        )
                        .padding(.horizontal, MarkdownToolbarMetrics.groupDividerPadding)
                }
                HStack(spacing: MarkdownToolbarMetrics.itemSpacing) {
                    ForEach(group) { command in
                        MarkdownFormatButton(
                            command: command,
                            isActive: activeFormats.contains(command),
                            metrics: metrics,
                            onCommand: onCommand
                        )
                    }
                }
            }
        }
    }
}

struct MobileMarkdownKeyboardToolbar: View {
    let activeFormats: Set<MarkdownFormattingCommand>
    let mode: MarkdownViewMode
    let onCommand: (MarkdownFormattingCommand) -> Void
    let onModeChange: (MarkdownViewMode) -> Void

    let onDismiss: () -> Void

    static let primaryCommands: [MarkdownFormattingCommand] = [.bold, .italic, .todoList, .bulletList]
    static let secondaryCommands: [MarkdownFormattingCommand] = [.heading, .numberedList]
    static let menuCommands: [MarkdownFormattingCommand] = [.link, .strikethrough, .inlineCode, .orderedTodoList, .quote]

    var body: some View {
        Group {
            if mode == .source {
                HStack {
                    Button("实时预览", systemImage: MarkdownViewMode.livePreview.symbol) {
                        onModeChange(.livePreview)
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("mobile-markdown-mode-live")
                    Spacer()
                    MobileKeyboardDismissButton(action: onDismiss)
                }
                .padding(.horizontal, 12)
                .frame(height: 52)
                .background(.bar)
            } else {
                MobileInputToolbar(onDismiss: onDismiss) {
                    buttons(Self.primaryCommands)
                } secondary: {
                    buttons(Self.secondaryCommands)
                    formatMenu
                    Button {
                        onModeChange(.source)
                    } label: {
                        Image(systemName: MarkdownViewMode.source.symbol)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("切换到源码")
                    .accessibilityIdentifier("mobile-markdown-mode-source")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mobile-keyboard-markdown-toolbar")
    }

    private func buttons(_ commands: [MarkdownFormattingCommand]) -> some View {
        ForEach(commands) { command in
            MarkdownFormatButton(
                command: command,
                isActive: activeFormats.contains(command),
                metrics: .keyboard,
                onCommand: onCommand
            )
            .frame(width: 44)
        }
    }

    private var formatMenu: some View {
        MobileMenu("链接与其他格式") {
            ForEach(Self.menuCommands) { command in
                MobileActionButton {
                    onCommand(command)
                } label: {
                    Label(command.title, systemImage: activeFormats.contains(command) ? "checkmark" : command.symbol)
                }
                .accessibilityIdentifier("mobile-markdown-secondary-\(command.rawValue)")
            }
        } label: {
            Image(systemName: "textformat")
                .foregroundStyle(activeFormats.isDisjoint(with: Self.menuCommands) ? Color.primary : Color.accentColor)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("链接与其他格式")
        .accessibilityIdentifier("mobile-markdown-formats")
    }
}

private struct MarkdownFormatButton: View {
    let command: MarkdownFormattingCommand
    let isActive: Bool
    let metrics: MarkdownToolbarMetrics
    let onCommand: (MarkdownFormattingCommand) -> Void

    @State private var isHovering = false

    @ViewBuilder
    var body: some View {
        if let shortcut = command.keyboardShortcut {
            button.keyboardShortcut(shortcut)
        } else {
            button
        }
    }

    private var button: some View {
        Button {
            onCommand(command)
        } label: {
            commandIcon
                .frame(
                    width: metrics.buttonVisualSize,
                    height: metrics.buttonVisualSize
                )
                .background(
                    buttonBackground,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .frame(
                    width: metrics.buttonHitSize,
                    height: metrics.buttonHitSize
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(
            isActive
                ? Color.accentColor
                : Color.primary.opacity(MarkdownToolbarMetrics.inactiveForegroundOpacity)
        )
        .onHover { isHovering = $0 }
        .help(command.title)
        .accessibilityLabel(command.title)
        .accessibilityValue(isActive ? "已应用" : "未应用")
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityIdentifier(command.accessibilityIdentifier)
    }

    @ViewBuilder
    private var commandIcon: some View {
        switch command {
        case .heading:
            Text("H")
                .font(.system(size: metrics == .keyboard ? 17 : 11, weight: .bold, design: .rounded))
        case .todoList:
            Image(systemName: "checklist")
                .font(.system(size: metrics.iconSize, weight: .semibold))
        case .orderedTodoList:
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: "list.number")
                    .font(.system(size: metrics.iconSize, weight: .semibold))
                Image(systemName: "checkmark.square.fill")
                    .font(.system(size: max(metrics.iconSize * 0.38, 7), weight: .bold))
                    .offset(x: 3, y: 3)
            }
        default:
            Image(systemName: command.symbol)
                .font(.system(size: metrics.iconSize, weight: .semibold))
        }
    }

    private var buttonBackground: Color {
        if isActive {
            return Color.accentColor.opacity(MarkdownToolbarMetrics.activeBackgroundOpacity)
        }
        if isHovering {
            return Color.primary.opacity(MarkdownToolbarMetrics.hoverBackgroundOpacity)
        }
        return .clear
    }
}

enum MarkdownLivePreviewValidation {
    static func message(for source: String) -> String? {
        guard source.count > 200_000 else { return nil }
        return "内容较长，已暂停部分富文本样式以保持输入响应。"
    }
}

enum MarkdownBlock: Equatable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case bullet(String)
    case numbered(String, String)
    case todo(checked: Bool, text: String)
    case orderedTodo(number: String, checked: Bool, text: String)
    case quote(String)
    case code(String)
    case divider
}

enum MarkdownBlockParser {
    static func parse(_ source: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraphLines: [String] = []
        var codeLines: [String] = []
        var isInCodeBlock = false

        func flushParagraph() {
            guard !paragraphLines.isEmpty else { return }
            blocks.append(.paragraph(paragraphLines.joined(separator: " ")))
            paragraphLines.removeAll()
        }

        for rawLine in source.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if isInCodeBlock {
                    blocks.append(.code(codeLines.joined(separator: "\n")))
                    codeLines.removeAll()
                } else {
                    flushParagraph()
                }
                isInCodeBlock.toggle()
                continue
            }
            if isInCodeBlock {
                codeLines.append(rawLine)
                continue
            }
            if trimmed.isEmpty {
                flushParagraph()
                continue
            }
            if trimmed == "---" || trimmed == "***" {
                flushParagraph()
                blocks.append(.divider)
                continue
            }
            if let heading = parseHeading(trimmed) {
                flushParagraph()
                blocks.append(heading)
                continue
            }
            if let task = parseTask(trimmed) {
                flushParagraph()
                if let number = task.orderedNumber {
                    blocks.append(.orderedTodo(number: number, checked: task.checked, text: task.text))
                } else {
                    blocks.append(.todo(checked: task.checked, text: task.text))
                }
                continue
            }
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
                flushParagraph()
                blocks.append(.bullet(String(trimmed.dropFirst(2))))
                continue
            }
            if let numbered = parseNumbered(trimmed) {
                flushParagraph()
                blocks.append(numbered)
                continue
            }
            if trimmed.hasPrefix("> ") {
                flushParagraph()
                blocks.append(.quote(String(trimmed.dropFirst(2))))
                continue
            }
            paragraphLines.append(trimmed)
        }
        flushParagraph()
        if isInCodeBlock, !codeLines.isEmpty {
            blocks.append(.code(codeLines.joined(separator: "\n")))
        }
        return blocks
    }

    private static func parseHeading(_ line: String) -> MarkdownBlock? {
        let level = line.prefix { $0 == "#" }.count
        guard (1...6).contains(level) else { return nil }
        let content = line.dropFirst(level)
        guard content.first == " " else { return nil }
        return .heading(
            level: level,
            text: String(content.dropFirst()).trimmingCharacters(in: .whitespaces)
        )
    }

    private struct ParsedTask {
        let orderedNumber: String?
        let checked: Bool
        let text: String
    }

    private static func parseTask(_ line: String) -> ParsedTask? {
        let characters = Array(line)

        if characters.count >= 5,
           let bullet = characters.first,
           bullet == "-" || bullet == "*" || bullet == "+",
           characters[1] == " ",
           characters[2] == "[",
           characters[4] == "]",
           let checked = parseTaskCheck(characters[3]) {
            let start = characters.count > 5 && characters[5] == " " ? 6 : 5
            let text = start < characters.count ? String(characters[start...]) : ""
            return ParsedTask(orderedNumber: nil, checked: checked, text: text)
        }

        guard let dot = characters.firstIndex(of: ".") else { return nil }
        let number = characters[..<dot]
        guard !number.isEmpty, number.allSatisfy(\.isNumber) else { return nil }
        let spaceIndex = dot + 1
        let bracketIndex = spaceIndex + 1
        guard characters.indices.contains(spaceIndex),
              characters[spaceIndex] == " ",
              characters.indices.contains(bracketIndex + 2),
              characters[bracketIndex] == "[",
              characters[bracketIndex + 2] == "]",
              let checked = parseTaskCheck(characters[bracketIndex + 1]) else { return nil }
        let start = characters.indices.contains(bracketIndex + 3) && characters[bracketIndex + 3] == " "
            ? bracketIndex + 4
            : bracketIndex + 3
        let text = start < characters.count ? String(characters[start...]) : ""
        return ParsedTask(orderedNumber: String(number), checked: checked, text: text)
    }

    private static func parseTaskCheck(_ character: Character) -> Bool? {
        switch character {
        case " ": false
        case "x", "X": true
        default: nil
        }
    }

    private static func parseNumbered(_ line: String) -> MarkdownBlock? {
        guard let dot = line.firstIndex(of: ".") else { return nil }
        let number = String(line[..<dot])
        guard !number.isEmpty, number.allSatisfy(\.isNumber) else { return nil }
        let remainder = line[line.index(after: dot)...]
        guard remainder.first == " " else { return nil }
        return .numbered(number, String(remainder.dropFirst()))
    }
}

struct KshiftMarkdownText: View {
    let source: String
    var isPlaceholder = false

    private var blocks: [MarkdownBlock] {
        MarkdownBlockParser.parse(source)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isPlaceholder || blocks.isEmpty {
                Text(source.isEmpty ? "暂无内容" : source)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            } else {
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    blockView(block)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func blockView(_ block: MarkdownBlock) -> some View {
        switch block {
        case let .heading(level, text):
            inlineText(text)
                .font(headingFont(level))
                .fontWeight(.bold)
        case let .paragraph(text):
            inlineText(text)
        case let .bullet(text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•")
                inlineText(text)
            }
        case let .numbered(number, text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(number).")
                    .monospacedDigit()
                inlineText(text)
            }
        case let .todo(checked, text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                taskCheckbox(checked: checked)
                inlineText(text)
                    .strikethrough(checked)
                    .foregroundStyle(checked ? Color.secondary : Color.primary)
            }
        case let .orderedTodo(number, checked, text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(number).")
                    .monospacedDigit()
                taskCheckbox(checked: checked)
                inlineText(text)
                    .strikethrough(checked)
                    .foregroundStyle(checked ? Color.secondary : Color.primary)
            }
        case let .quote(text):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(.tint)
                    .frame(width: 3)
                inlineText(text)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
        case let .code(code):
            ScrollView(.horizontal) {
                Text(code)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .kshiftContentBoard()
        case .divider:
            Divider()
        }
    }

    private func taskCheckbox(checked: Bool) -> some View {
        Image(systemName: checked ? "checkmark.square.fill" : "square")
            .foregroundStyle(checked ? Color.accentColor : Color.secondary)
            .accessibilityLabel(checked ? "已完成" : "未完成")
    }

    private func inlineText(_ source: String) -> Text {
        if let attributed = try? AttributedString(
            markdown: source,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace
            )
        ) {
            return Text(attributed)
        }
        return Text(source)
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: .title
        case 2: .title2
        case 3: .title3
        default: .headline
        }
    }
}
