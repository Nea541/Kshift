import SwiftUI

enum MarkdownViewMode: String, CaseIterable, Identifiable, Sendable {
    case livePreview
    case source

    var id: String { rawValue }

    var title: String {
        switch self {
        case .livePreview: "Live Preview"
        case .source: "源码"
        }
    }
}

struct MarkdownEditorView: View {
    @Binding var text: String
    @Binding var mode: MarkdownViewMode
    let title: String
    var showsHeader = true
    var showsToolbar = true
    var paneHeight: CGFloat = 220
    var showsBackground = true

    @State private var liveText: AttributedString
    @State private var liveSelection = AttributedTextSelection()
    @State private var activeFormats: Set<MarkdownFormattingCommand> = []
    @State private var stylingTask: Task<Void, Never>?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FocusState private var isLiveFocused: Bool
    @FocusState private var isSourceFocused: Bool

    init(
        text: Binding<String>,
        mode: Binding<MarkdownViewMode>,
        title: String = "描述",
        showsHeader: Bool = true,
        showsToolbar: Bool = true,
        paneHeight: CGFloat = 220,
        showsBackground: Bool = true
    ) {
        _text = text
        _mode = mode
        self.title = title
        self.showsHeader = showsHeader
        self.showsToolbar = showsToolbar
        self.paneHeight = paneHeight
        self.showsBackground = showsBackground
        _liveText = State(
            initialValue: MarkdownLivePreviewStyler.style(
                text.wrappedValue,
                selections: []
            )
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showsHeader {
                header
            }
            if mode == .livePreview && showsToolbar {
                MarkdownFormattingToolbar(
                    activeFormats: activeFormats,
                    characterCount: text.count,
                    onCommand: applyFormat
                )
            }
            editorSurface
            if mode == .livePreview, let validation = MarkdownLivePreviewValidation.message(for: text) {
                Text(validation)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("markdown-live-preview-validation")
            }
        }
        .onChange(of: text) { _, newValue in
            synchronizeExternalText(newValue)
        }
        .onChange(of: liveText) { _, _ in
            handleLiveTextChange()
        }
        .onChange(of: liveSelection) { _, _ in
            refreshPresentation(revealingSelection: true)
        }
        .onChange(of: isLiveFocused) { _, _ in
            refreshPresentation(revealingSelection: isLiveFocused)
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
                headerTitle
                modePicker
            }
        } else {
            HStack(spacing: 12) {
                headerTitle
                Spacer(minLength: 4)
                modePicker
                    .frame(width: 190)
            }
        }
    }

    private var headerTitle: some View {
        Text(title)
            .font(.callout.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
    }

    private var modePicker: some View {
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
        .background(
            .primary.opacity(showsBackground ? 0.025 : 0),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
    }

    private var livePreviewPane: some View {
        TextEditor(text: $liveText, selection: $liveSelection)
            .font(.body)
            .padding(8)
            .scrollContentBackground(.hidden)
            .writingToolsBehavior(.disabled)
            .focused($isLiveFocused)
            .overlay(alignment: .topLeading) {
                if Self.shouldShowLivePlaceholder(for: text, isFocused: isLiveFocused) {
                    Text("输入 Markdown")
                        .font(.body)
                        .foregroundStyle(showsBackground ? .tertiary : .secondary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityLabel("Markdown Live Preview")
            .accessibilityValue(activeFormats.map(\.title).sorted().joined(separator: "、"))
            .accessibilityIdentifier("markdown-live-preview-editor")
    }

    private var sourcePane: some View {
        TextEditor(text: $text)
            .font(.system(.body, design: .monospaced))
            .padding(8)
            .scrollContentBackground(.hidden)
            .writingToolsBehavior(.disabled)
            .focused($isSourceFocused)
            .overlay(alignment: .topLeading) {
                if Self.shouldShowSourcePlaceholder(for: text, isFocused: isSourceFocused) {
                    Text("输入 Markdown")
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(showsBackground ? .tertiary : .secondary)
                        .padding(.horizontal, 16)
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
        let ranges = MarkdownLivePreviewStyler.characterRanges(
            from: liveSelection,
            in: liveText
        )
        let selection = ranges.first ?? (source.count..<source.count)
        let result = MarkdownFormattingEngine.apply(command, to: source, selection: selection)
        let styled = MarkdownLivePreviewStyler.style(result.text, selections: [result.selection])
        text = result.text
        liveText = styled
        liveSelection = MarkdownLivePreviewStyler.selection(
            for: [result.selection],
            in: styled
        )
        activeFormats = MarkdownLivePreviewDocument.parse(result.text)
            .activeFormats(for: [result.selection])
        Task { @MainActor in
            isLiveFocused = true
        }
    }

    private func handleLiveTextChange() {
        let source = MarkdownLivePreviewDisplayText.source(from: String(liveText.characters))
        if source != text {
            text = source
        }
        stylingTask?.cancel()
        stylingTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            refreshPresentation(revealingSelection: isLiveFocused)
        }
    }

    private func synchronizeExternalText(_ source: String) {
        guard String(liveText.characters) != source else { return }
        let currentOffset = MarkdownLivePreviewStyler.characterRanges(
            from: liveSelection,
            in: liveText
        ).first?.lowerBound ?? source.count
        let offset = min(currentOffset, source.count)
        let selections = mode == .livePreview
            ? [offset..<offset]
            : []
        let styled = MarkdownLivePreviewStyler.style(source, selections: selections)
        liveText = styled
        liveSelection = MarkdownLivePreviewStyler.selection(for: selections, in: styled)
        activeFormats = MarkdownLivePreviewDocument.parse(source).activeFormats(for: selections)
    }

    private func refreshPresentation(revealingSelection: Bool) {
        let source = MarkdownLivePreviewDisplayText.source(from: String(liveText.characters))
        let ranges = MarkdownLivePreviewStyler.characterRanges(from: liveSelection, in: liveText)
        let selection = revealingSelection && mode == .livePreview ? ranges : []
        let styled = MarkdownLivePreviewStyler.style(source, selections: selection)
        activeFormats = MarkdownLivePreviewDocument.parse(source).activeFormats(for: selection)
        if styled != liveText {
            liveText = styled
        }
    }
}

struct MarkdownFormattingToolbar: View {
    let activeFormats: Set<MarkdownFormattingCommand>
    let characterCount: Int
    let onCommand: (MarkdownFormattingCommand) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(MarkdownFormattingCommand.allCases) { command in
                        formatButton(command)
                    }
                }
            }

            Spacer(minLength: 4)

            Text("\(characterCount) 字符")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)
                .fixedSize()
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(
            .primary.opacity(0.035),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("markdown-format-toolbar")
    }

    @ViewBuilder
    private func formatButton(_ command: MarkdownFormattingCommand) -> some View {
        let isActive = activeFormats.contains(command)
        let button = Button {
            onCommand(command)
        } label: {
            Image(systemName: command.symbol)
                .font(.callout.weight(.medium))
                .frame(width: 30, height: 30)
                .background(
                    isActive ? Color.accentColor.opacity(0.16) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
        .frame(minWidth: 44, minHeight: 44)
        .help(command.title)
        .accessibilityLabel(command.title)
        .accessibilityValue(isActive ? "已应用" : "未应用")
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityIdentifier(command.accessibilityIdentifier)

        if let shortcut = command.keyboardShortcut {
            button.keyboardShortcut(shortcut)
        } else {
            button
        }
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
