import Foundation
import SwiftUI

enum MarkdownFormattingCommand: String, CaseIterable, Identifiable, Sendable {
    case bold
    case italic
    case strikethrough
    case inlineCode
    case heading
    case bulletList
    case numberedList
    case todoList
    case orderedTodoList
    case quote
    case link

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bold: "粗体"
        case .italic: "斜体"
        case .strikethrough: "删除线"
        case .inlineCode: "行内代码"
        case .heading: "标题"
        case .bulletList: "无序列表"
        case .numberedList: "有序列表"
        case .todoList: "待办事项"
        case .orderedTodoList: "有序待办"
        case .quote: "引用"
        case .link: "链接"
        }
    }

    var symbol: String {
        switch self {
        case .bold: "bold"
        case .italic: "italic"
        case .strikethrough: "strikethrough"
        case .inlineCode: "chevron.left.forwardslash.chevron.right"
        case .heading: "textformat.size.larger"
        case .bulletList: "list.bullet"
        case .numberedList: "list.number"
        case .todoList: "checklist"
        case .orderedTodoList: "list.number"
        case .quote: "quote.opening"
        case .link: "link"
        }
    }

    var accessibilityIdentifier: String { "markdown-format-\(rawValue)" }

    var keyboardShortcut: KeyEquivalent? {
        switch self {
        case .bold: "b"
        case .italic: "i"
        case .strikethrough: "x"
        case .inlineCode: "`"
        default: nil
        }
    }
}

enum MarkdownLivePreviewKind: Hashable, Sendable {
    case heading(level: Int)
    case bullet
    case numbered
    case todo(checked: Bool)
    case orderedTodo(checked: Bool)
    case quote
    case codeBlock
    case codeFence
    case divider
    case bold
    case italic
    case strikethrough
    case inlineCode
    case link
}

struct MarkdownLivePreviewSpan: Equatable, Sendable {
    let kind: MarkdownLivePreviewKind
    let contentRange: Range<Int>
    let markerRanges: [Range<Int>]
    let lineRange: Range<Int>
}

struct MarkdownLivePreviewDocument: Equatable, Sendable {
    let sourceLength: Int
    let spans: [MarkdownLivePreviewSpan]

    static func parse(_ source: String) -> MarkdownLivePreviewDocument {
        var spans: [MarkdownLivePreviewSpan] = []
        var lineStart = 0
        var isInCodeBlock = false

        for substring in source.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(substring)
            let lineLength = line.count
            let lineRange = lineStart..<(lineStart + lineLength)

            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                spans.append(
                    MarkdownLivePreviewSpan(
                        kind: .codeFence,
                        contentRange: lineRange,
                        markerRanges: [lineRange],
                        lineRange: lineRange
                    )
                )
                isInCodeBlock.toggle()
                lineStart += lineLength + 1
                continue
            }

            if isInCodeBlock {
                if lineLength > 0 {
                    spans.append(
                        MarkdownLivePreviewSpan(
                            kind: .codeBlock,
                            contentRange: lineRange,
                            markerRanges: [],
                            lineRange: lineRange
                        )
                    )
                }
                lineStart += lineLength + 1
                continue
            }

            if let block = blockSpan(for: line, lineStart: lineStart, lineRange: lineRange) {
                spans.append(block)
            }
            spans.append(contentsOf: inlineSpans(in: line, lineStart: lineStart, lineRange: lineRange))
            lineStart += lineLength + 1
        }

        return MarkdownLivePreviewDocument(sourceLength: source.count, spans: spans)
    }

    func activeMarkerRanges(for selections: [Range<Int>]) -> Set<Range<Int>> {
        guard !selections.isEmpty else { return [] }
        var result: Set<Range<Int>> = []
        for span in spans {
            let range: Range<Int>
            switch span.kind {
            case .bold, .italic, .strikethrough, .inlineCode, .link:
                range = span.contentRange
            default:
                range = span.lineRange
            }
            if selections.contains(where: { Self.intersects($0, range) || Self.intersects($0, span.markerRanges) }) {
                result.formUnion(span.markerRanges)
            }
        }
        return result
    }

    func activeFormats(for selections: [Range<Int>]) -> Set<MarkdownFormattingCommand> {
        guard !selections.isEmpty else { return [] }
        var formats: Set<MarkdownFormattingCommand> = []
        for span in spans where selections.contains(where: {
            Self.intersects($0, span.contentRange) || Self.intersects($0, span.markerRanges)
        }) {
            switch span.kind {
            case .bold: formats.insert(.bold)
            case .italic: formats.insert(.italic)
            case .strikethrough: formats.insert(.strikethrough)
            case .inlineCode: formats.insert(.inlineCode)
            case .heading: formats.insert(.heading)
            case .bullet: formats.insert(.bulletList)
            case .numbered: formats.insert(.numberedList)
            case .todo: formats.insert(.todoList)
            case .orderedTodo: formats.insert(.orderedTodoList)
            case .quote: formats.insert(.quote)
            case .link: formats.insert(.link)
            case .codeBlock, .codeFence, .divider: break
            }
        }
        return formats
    }

    func activeSpan(for command: MarkdownFormattingCommand, in selection: Range<Int>) -> MarkdownLivePreviewSpan? {
        spans.first { span in
            guard Self.command(command, matches: span.kind) else { return false }
            let rangeMatches: Bool
            switch command {
            case .bold, .italic, .strikethrough, .inlineCode, .link:
                rangeMatches = Self.intersects(selection, span.contentRange)
                    || Self.intersects(selection, span.markerRanges)
            case .heading, .bulletList, .numberedList, .todoList, .orderedTodoList, .quote:
                rangeMatches = Self.intersects(selection, span.lineRange)
                    || Self.intersects(selection, span.markerRanges)
            }
            return rangeMatches
        }
    }

    private static func blockSpan(
        for line: String,
        lineStart: Int,
        lineRange: Range<Int>
    ) -> MarkdownLivePreviewSpan? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }

        let leadingWhitespace = line.prefix { $0 == " " || $0 == "\t" }.count
        if trimmed == "---" || trimmed == "***" {
            return MarkdownLivePreviewSpan(
                kind: .divider,
                contentRange: lineRange,
                markerRanges: [lineRange],
                lineRange: lineRange
            )
        }
        if let heading = headingLevel(in: trimmed) {
            let markerStart = lineStart + leadingWhitespace
            let markerEnd = markerStart + heading + 1
            return MarkdownLivePreviewSpan(
                kind: .heading(level: heading),
                contentRange: markerEnd..<(lineStart + line.count),
                markerRanges: [markerStart..<markerEnd],
                lineRange: lineRange
            )
        }
        if let task = taskPrefix(in: trimmed) {
            let markerStart = lineStart + leadingWhitespace
            return MarkdownLivePreviewSpan(
                kind: task.kind,
                contentRange: (markerStart + task.length)..<(lineStart + line.count),
                markerRanges: [markerStart..<(markerStart + task.length)],
                lineRange: lineRange
            )
        }
        if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
            let markerStart = lineStart + leadingWhitespace
            return MarkdownLivePreviewSpan(
                kind: .bullet,
                contentRange: (markerStart + 2)..<(lineStart + line.count),
                markerRanges: [markerStart..<(markerStart + 2)],
                lineRange: lineRange
            )
        }
        if let numbered = numberedPrefix(in: trimmed) {
            let markerStart = lineStart + leadingWhitespace
            return MarkdownLivePreviewSpan(
                kind: .numbered,
                contentRange: (markerStart + numbered)..<(lineStart + line.count),
                markerRanges: [markerStart..<(markerStart + numbered)],
                lineRange: lineRange
            )
        }
        if trimmed.hasPrefix("> ") {
            let markerStart = lineStart + leadingWhitespace
            return MarkdownLivePreviewSpan(
                kind: .quote,
                contentRange: (markerStart + 2)..<(lineStart + line.count),
                markerRanges: [markerStart..<(markerStart + 2)],
                lineRange: lineRange
            )
        }
        return nil
    }

    private static func taskPrefix(
        in line: String
    ) -> (kind: MarkdownLivePreviewKind, length: Int)? {
        let characters = Array(line)

        if characters.count >= 5,
           let bullet = characters.first,
           bullet == "-" || bullet == "*" || bullet == "+",
           characters[1] == " ",
           characters[2] == "[",
           characters[4] == "]",
           let checked = taskChecked(characters[3]) {
            let length = characters.count > 5 && characters[5] == " " ? 6 : 5
            return (.todo(checked: checked), length)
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
              let checked = taskChecked(characters[bracketIndex + 1]) else { return nil }
        let afterBracket = bracketIndex + 3
        let length = characters.indices.contains(afterBracket) && characters[afterBracket] == " "
            ? afterBracket + 1
            : afterBracket
        return (.orderedTodo(checked: checked), length)
    }

    private static func taskChecked(_ character: Character) -> Bool? {
        switch character {
        case " ": false
        case "x", "X": true
        default: nil
        }
    }

    private static func inlineSpans(
        in line: String,
        lineStart: Int,
        lineRange: Range<Int>
    ) -> [MarkdownLivePreviewSpan] {
        let definitions: [(MarkdownLivePreviewKind, String, Int, Int)] = [
            (.link, #"\[([^\]\n]+)\]\(([^) \n]+)\)"#, 1, 2),
            (.bold, #"\*\*([^\n]+?)\*\*"#, 1, 0),
            (.strikethrough, #"~~([^\n]+?)~~"#, 1, 0),
            (.inlineCode, #"`([^`\n]+)`"#, 1, 0),
            (.italic, #"(?<!\*)\*([^*\n]+)\*(?!\*)"#, 1, 0),
        ]
        var result: [MarkdownLivePreviewSpan] = []
        for (kind, pattern, _, _) in definitions {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let nsRange = NSRange(line.startIndex..<line.endIndex, in: line)
            for match in regex.matches(in: line, range: nsRange) {
                guard let full = Range(match.range, in: line) else { continue }
                let fullStart = lineStart + line.distance(from: line.startIndex, to: full.lowerBound)
                let fullEnd = lineStart + line.distance(from: line.startIndex, to: full.upperBound)
                let contentGroup = match.numberOfRanges > 1 ? 1 : 0
                guard let content = Range(match.range(at: contentGroup), in: line) else { continue }
                let contentStart = lineStart + line.distance(from: line.startIndex, to: content.lowerBound)
                let contentEnd = lineStart + line.distance(from: line.startIndex, to: content.upperBound)
                let markers = [fullStart..<contentStart, contentEnd..<fullEnd]
                result.append(
                    MarkdownLivePreviewSpan(
                        kind: kind,
                        contentRange: contentStart..<contentEnd,
                        markerRanges: markers.filter { !$0.isEmpty },
                        lineRange: lineRange
                    )
                )
            }
        }
        return result
    }

    private static func headingLevel(in line: String) -> Int? {
        let level = line.prefix { $0 == "#" }.count
        guard (1...6).contains(level) else { return nil }
        let remainder = line.dropFirst(level)
        return remainder.first == " " ? level : nil
    }

    private static func numberedPrefix(in line: String) -> Int? {
        guard let dot = line.firstIndex(of: ".") else { return nil }
        let number = line[..<dot]
        guard !number.isEmpty, number.allSatisfy(\.isNumber) else { return nil }
        let remainder = line[line.index(after: dot)...]
        return remainder.first == " " ? line.distance(from: line.startIndex, to: line.index(after: dot)) + 1 : nil
    }

    private static func command(_ command: MarkdownFormattingCommand, matches kind: MarkdownLivePreviewKind) -> Bool {
        switch (command, kind) {
        case (.bold, .bold), (.italic, .italic), (.strikethrough, .strikethrough),
             (.inlineCode, .inlineCode), (.heading, .heading), (.bulletList, .bullet),
             (.numberedList, .numbered), (.todoList, .todo), (.orderedTodoList, .orderedTodo),
             (.quote, .quote), (.link, .link):
            true
        default:
            false
        }
    }

    private static func intersects(_ lhs: Range<Int>, _ rhs: Range<Int>) -> Bool {
        if lhs.isEmpty {
            return rhs.lowerBound <= lhs.lowerBound && lhs.lowerBound <= rhs.upperBound
        }
        return lhs.lowerBound < rhs.upperBound && rhs.lowerBound < lhs.upperBound
    }

    private static func intersects(_ lhs: Range<Int>, _ rhs: [Range<Int>]) -> Bool {
        rhs.contains(where: { intersects(lhs, $0) })
    }
}

struct MarkdownFormattingResult: Equatable, Sendable {
    let text: String
    let selection: Range<Int>
}

enum MarkdownFormattingEngine {
    static func apply(
        _ command: MarkdownFormattingCommand,
        to text: String,
        selection: Range<Int>
    ) -> MarkdownFormattingResult {
        let selection = clamped(selection, to: text.count)
        let document = MarkdownLivePreviewDocument.parse(text)
        switch command {
        case .bold, .italic, .strikethrough, .inlineCode:
            return applyInline(command, to: text, selection: selection, document: document)
        case .link:
            return applyLink(to: text, selection: selection, document: document)
        case .heading, .bulletList, .numberedList, .todoList, .orderedTodoList, .quote:
            return applyBlock(command, to: text, selection: selection, document: document)
        }
    }

    private static func applyInline(
        _ command: MarkdownFormattingCommand,
        to text: String,
        selection: Range<Int>,
        document: MarkdownLivePreviewDocument
    ) -> MarkdownFormattingResult {
        let marker: String
        switch command {
        case .bold: marker = "**"
        case .italic: marker = "*"
        case .strikethrough: marker = "~~"
        case .inlineCode: marker = "`"
        default: return MarkdownFormattingResult(text: text, selection: selection)
        }
        if let span = document.activeSpan(for: command, in: selection) {
            let result = removing(ranges: span.markerRanges, from: text, selection: selection)
            return result
        }

        let selected = substring(text, range: selection)
        let placeholder = selected.isEmpty ? "文本" : selected
        let replacement = "\(marker)\(placeholder)\(marker)"
        let insertionStart = selection.lowerBound + marker.count
        let insertionEnd = insertionStart + placeholder.count
        return replacing(text, range: selection, with: replacement, selection: insertionStart..<insertionEnd)
    }

    private static func applyLink(
        to text: String,
        selection: Range<Int>,
        document: MarkdownLivePreviewDocument
    ) -> MarkdownFormattingResult {
        if let span = document.activeSpan(for: .link, in: selection) {
            return removing(ranges: span.markerRanges, from: text, selection: selection)
        }
        let selected = substring(text, range: selection)
        let label = selected.isEmpty ? "链接文本" : selected
        let replacement = "[\(label)](https://)"
        let labelStart = selection.lowerBound + 1
        let labelEnd = labelStart + label.count
        return replacing(text, range: selection, with: replacement, selection: labelStart..<labelEnd)
    }

    private static func applyBlock(
        _ command: MarkdownFormattingCommand,
        to text: String,
        selection: Range<Int>,
        document: MarkdownLivePreviewDocument
    ) -> MarkdownFormattingResult {
        let lines = lineRanges(in: text, selection: selection)
        if lines.isEmpty {
            return MarkdownFormattingResult(text: text, selection: selection)
        }

        let active = lines.allSatisfy { line in
            document.spans.contains { span in
                documentKind(span.kind, matches: command) && span.lineRange == line
            }
        }
        if active {
            let markers = document.spans
                .filter { documentKind($0.kind, matches: command) && lines.contains($0.lineRange) }
                .flatMap(\.markerRanges)
            return removing(ranges: markers, from: text, selection: selection)
        }

        var updated = text
        var selectionStart = selection.lowerBound
        var selectionEnd = selection.upperBound
        for (index, line) in lines.enumerated().reversed() {
            let prefix = blockPrefix(command, itemIndex: index + 1)
            let lineStart = line.lowerBound
            let existingMarkers = document.spans
                .filter { $0.lineRange == line && isBlockKind($0.kind) }
                .flatMap(\.markerRanges)
                .sorted { $0.lowerBound < $1.lowerBound }
            for marker in existingMarkers.reversed() {
                updated.removeSubrange(stringRange(marker, in: updated))
                if marker.upperBound <= selectionStart { selectionStart -= marker.count }
                if marker.upperBound <= selectionEnd { selectionEnd -= marker.count }
            }
            let insertion = stringIndex(updated, offset: min(lineStart, updated.count))
            updated.insert(contentsOf: prefix, at: insertion)
            if lineStart <= selectionStart { selectionStart += prefix.count }
            if lineStart <= selectionEnd { selectionEnd += prefix.count }
        }
        return MarkdownFormattingResult(text: updated, selection: selectionStart..<selectionEnd)
    }

    private static func blockPrefix(_ command: MarkdownFormattingCommand, itemIndex: Int) -> String {
        switch command {
        case .heading: "## "
        case .bulletList: "- "
        case .numberedList: "\(itemIndex). "
        case .todoList: "- [ ] "
        case .orderedTodoList: "\(itemIndex). [ ] "
        case .quote: "> "
        default: ""
        }
    }

    private static func documentKind(
        _ kind: MarkdownLivePreviewKind,
        matches command: MarkdownFormattingCommand
    ) -> Bool {
        switch (command, kind) {
        case (.heading, .heading), (.bulletList, .bullet),
             (.numberedList, .numbered), (.todoList, .todo), (.orderedTodoList, .orderedTodo),
             (.quote, .quote):
            true
        default:
            false
        }
    }

    private static func isBlockKind(_ kind: MarkdownLivePreviewKind) -> Bool {
        switch kind {
        case .heading, .bullet, .numbered, .todo, .orderedTodo, .quote: true
        default: false
        }
    }

    private static func removing(
        ranges: [Range<Int>],
        from text: String,
        selection: Range<Int>
    ) -> MarkdownFormattingResult {
        var updated = text
        var start = selection.lowerBound
        var end = selection.upperBound
        for range in ranges.sorted(by: { $0.lowerBound > $1.lowerBound }) {
            guard range.lowerBound >= 0, range.upperBound <= updated.count else { continue }
            updated.removeSubrange(stringRange(range, in: updated))
            if range.upperBound <= start { start = max(0, start - range.count) }
            if range.upperBound <= end { end = max(start, end - range.count) }
        }
        return MarkdownFormattingResult(text: updated, selection: start..<end)
    }

    private static func replacing(
        _ text: String,
        range: Range<Int>,
        with replacement: String,
        selection: Range<Int>
    ) -> MarkdownFormattingResult {
        var updated = text
        updated.replaceSubrange(stringRange(range, in: updated), with: replacement)
        return MarkdownFormattingResult(text: updated, selection: selection)
    }

    private static func lineRanges(in text: String, selection: Range<Int>) -> [Range<Int>] {
        guard !text.isEmpty else { return [0..<0] }
        let characters = Array(text)
        let start = min(selection.lowerBound, characters.count)
        let end = min(max(selection.upperBound, start), characters.count)
        var lower = start
        while lower > 0, characters[lower - 1] != "\n" {
            lower -= 1
        }
        var upper = min(max(end, start), characters.count)
        while upper < characters.count, characters[upper] != "\n" {
            upper += 1
        }
        var result: [Range<Int>] = []
        var cursor = lower
        var index = lower
        while index < upper {
            if characters[index] == "\n" {
                result.append(cursor..<index)
                cursor = index + 1
            }
            index += 1
        }
        result.append(cursor..<upper)
        return result
    }

    private static func clamped(_ range: Range<Int>, to count: Int) -> Range<Int> {
        let lower = min(max(range.lowerBound, 0), count)
        let upper = min(max(range.upperBound, lower), count)
        return lower..<upper
    }

    private static func substring(_ text: String, range: Range<Int>) -> String {
        String(text[stringRange(range, in: text)])
    }

    private static func stringRange(_ range: Range<Int>, in text: String) -> Range<String.Index> {
        let lower = stringIndex(text, offset: min(max(range.lowerBound, 0), text.count))
        let upper = stringIndex(text, offset: min(max(range.upperBound, range.lowerBound), text.count))
        return lower..<upper
    }

    private static func stringIndex(_ text: String, offset: Int) -> String.Index {
        text.index(text.startIndex, offsetBy: min(max(offset, 0), text.count))
    }
}

enum MarkdownLivePreviewDisplayText {
    static func source(from presentation: String) -> String {
        presentation
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                var characters = Array(line)
                if let index = characters.firstIndex(where: { $0 != " " && $0 != "\t" }) {
                    switch characters[index] {
                    case "•": characters[index] = "-"
                    case "◦": characters[index] = "*"
                    case "▪": characters[index] = "+"
                    default: break
                    }
                    if let checkbox = renderedCheckboxIndex(in: characters, startingAt: index) {
                        characters[checkbox] = "["
                    }
                }
                return String(characters)
            }
            .joined(separator: "\n")
    }

    private static func renderedCheckboxIndex(
        in characters: [Character],
        startingAt first: Int
    ) -> Int? {
        if isBullet(characters[first]),
           characters.indices.contains(first + 2),
           characters[first + 1] == " ",
           isCheckbox(characters[first + 2]) {
            return first + 2
        }

        var cursor = first
        while characters.indices.contains(cursor), characters[cursor].isNumber {
            cursor += 1
        }
        if cursor > first,
           characters.indices.contains(cursor + 2),
           characters[cursor] == ".",
           characters[cursor + 1] == " ",
           isCheckbox(characters[cursor + 2]) {
            return cursor + 2
        }
        return nil
    }

    private static func isBullet(_ character: Character) -> Bool {
        character == "-" || character == "*" || character == "+"
    }

    private static func isCheckbox(_ character: Character) -> Bool {
        character == "☐" || character == "☑"
    }
}

enum MarkdownLivePreviewStyler {
    private struct PreparedPresentation {
        let document: MarkdownLivePreviewDocument
        let activeMarkers: Set<Range<Int>>
        let characters: [Character]
    }

    @MainActor
    static func style(
        _ source: String,
        selections: [Range<Int>]
    ) -> AttributedString {
        guard source.count <= 200_000 else {
            var plain = AttributedString(source)
            plain.font = .body
            plain.foregroundColor = .primary
            return plain
        }

        let prepared = prepare(source, selections: selections)
        var result = AttributedString(String(prepared.characters))
        applyAttributes(source: source, prepared: prepared, to: &result)
        return result
    }

    @MainActor
    static func applyPresentation(
        to result: inout AttributedString,
        source: String,
        selections: [Range<Int>]
    ) -> Bool {
        guard source.count <= 200_000 else { return false }
        let prepared = prepare(source, selections: selections)
        guard Array(result.characters) == prepared.characters else { return false }
        applyAttributes(source: source, prepared: prepared, to: &result)
        return true
    }

    private static func prepare(
        _ source: String,
        selections: [Range<Int>]
    ) -> PreparedPresentation {
        let document = MarkdownLivePreviewDocument.parse(source)
        let activeMarkers = document.activeMarkerRanges(for: selections)
        let sourceCharacters = Array(source)
        var presentationCharacters = sourceCharacters
        for span in document.spans {
            guard let marker = span.markerRanges.first,
                  !activeMarkers.contains(marker)
            else { continue }

            switch span.kind {
            case .bullet:
                guard presentationCharacters.indices.contains(marker.lowerBound),
                      presentationCharacters[marker.lowerBound] == "-"
                        || presentationCharacters[marker.lowerBound] == "*"
                        || presentationCharacters[marker.lowerBound] == "+"
                else { continue }
                presentationCharacters[marker.lowerBound] = switch presentationCharacters[marker.lowerBound] {
                case "*": "◦"
                case "+": "▪"
                default: "•"
                }
            case .todo(let checked), .orderedTodo(let checked):
                guard let bracket = checkboxBracketIndex(
                    in: marker,
                    sourceCharacters: sourceCharacters
                ) else { continue }
                presentationCharacters[bracket] = checked ? "☑" : "☐"
            default:
                continue
            }
        }
        return PreparedPresentation(
            document: document,
            activeMarkers: activeMarkers,
            characters: presentationCharacters
        )
    }

    private static func applyAttributes(
        source: String,
        prepared: PreparedPresentation,
        to result: inout AttributedString
    ) {
        let document = prepared.document
        let activeMarkers = prepared.activeMarkers
        result.font = .body
        result.foregroundColor = .primary

        for span in document.spans {
            guard let range = attributedRange(span.contentRange, in: result) else { continue }
            switch span.kind {
            case let .heading(level):
                let content = plainSubstring(source, range: span.contentRange)
                applyPresentationAttributes(
                    fromMarkdown: "\(String(repeating: "#", count: level)) \(content)",
                    to: range,
                    in: &result
                )
                result[range].font = headingFont(level)
                result[range].foregroundColor = .primary
            case .bullet:
                let content = plainSubstring(source, range: span.contentRange)
                applyPresentationAttributes(
                    fromMarkdown: "- \(content)",
                    to: range,
                    in: &result
                )
                result[range].font = .body
            case .numbered:
                let content = plainSubstring(source, range: span.contentRange)
                applyPresentationAttributes(
                    fromMarkdown: "1. \(content)",
                    to: range,
                    in: &result
                )
                result[range].font = .body
            case .todo(let checked), .orderedTodo(let checked):
                let content = plainSubstring(source, range: span.contentRange)
                applyPresentationAttributes(
                    fromMarkdown: "- \(content)",
                    to: range,
                    in: &result
                )
                result[range].font = .body
                if checked {
                    result[range].strikethroughStyle = .single
                    result[range].foregroundColor = .secondary
                }
            case .quote:
                let content = plainSubstring(source, range: span.contentRange)
                applyPresentationAttributes(
                    fromMarkdown: "> \(content)",
                    to: range,
                    in: &result
                )
                result[range].foregroundColor = .secondary
            case .codeBlock:
                result[range].font = .system(.body, design: .monospaced)
                result[range].backgroundColor = Color.primary.opacity(0.06)
            case .codeFence:
                result[range].foregroundColor = .secondary
            case .divider:
                result[range].foregroundColor = .secondary
                result[range].strikethroughStyle = .single
            case .bold:
                result[range].font = .body.bold()
            case .italic:
                result[range].font = .body.italic()
            case .strikethrough:
                result[range].strikethroughStyle = .single
            case .inlineCode:
                result[range].font = .system(.body, design: .monospaced)
                result[range].backgroundColor = Color.primary.opacity(0.08)
            case .link:
                result[range].foregroundColor = .accentColor
                result[range].underlineStyle = .single
            }
        }

        for span in document.spans {
            for markerRange in span.markerRanges {
                guard let range = attributedRange(markerRange, in: result) else { continue }
                switch span.kind {
                case .bullet, .numbered:
                    result[range].foregroundColor = .secondary
                    result[range].font = .body
                case .todo(let checked), .orderedTodo(let checked):
                    if activeMarkers.contains(markerRange) {
                        result[range].foregroundColor = .secondary
                        result[range].font = .body
                    } else {
                        styleRenderedCheckbox(
                            markerRange: markerRange,
                            checked: checked,
                            ordered: {
                                if case .orderedTodo = span.kind { return true }
                                return false
                            }(),
                            in: &result
                        )
                    }
                default:
                    if activeMarkers.contains(markerRange) {
                        result[range].foregroundColor = .secondary
                        result[range].font = .system(.body, design: .monospaced)
                    } else {
                        result[range].foregroundColor = .clear
                        result[range].font = .system(size: 0.1)
                    }
                }
            }
        }
    }

    private static func checkboxBracketIndex(
        in marker: Range<Int>,
        sourceCharacters: [Character]
    ) -> Int? {
        marker.first { sourceCharacters.indices.contains($0) && sourceCharacters[$0] == "[" }
    }

    private static func styleRenderedCheckbox(
        markerRange: Range<Int>,
        checked: Bool,
        ordered: Bool,
        in result: inout AttributedString
    ) {
        let resultCharacters = Array(result.characters)
        guard let bracketIndex = resultCharacters.indices.first(where: {
            markerRange.contains($0) && (resultCharacters[$0] == "☐" || resultCharacters[$0] == "☑")
        }) else { return }

        if !ordered,
           bracketIndex > markerRange.lowerBound,
           let prefix = attributedRange(markerRange.lowerBound..<bracketIndex, in: result) {
            result[prefix].foregroundColor = .clear
            result[prefix].font = .system(size: 0.1)
        }

        if let checkbox = attributedRange(bracketIndex..<(bracketIndex + 1), in: result) {
            result[checkbox].foregroundColor = checked ? .accentColor : .secondary
            result[checkbox].font = .body.weight(.semibold)
        }

        var trailingSpace = markerRange.upperBound - 1
        if trailingSpace >= bracketIndex + 1,
           resultCharacters.indices.contains(trailingSpace),
           resultCharacters[trailingSpace] == " " {
            trailingSpace -= 1
        }
        let hiddenStart = bracketIndex + 1
        let hiddenEnd = max(hiddenStart, trailingSpace + 1)
        if hiddenStart < hiddenEnd,
           let hidden = attributedRange(hiddenStart..<hiddenEnd, in: result) {
            result[hidden].foregroundColor = .clear
            result[hidden].font = .system(size: 0.1)
        }
    }

    @MainActor
    static func selection(
        for ranges: [Range<Int>],
        in attributedString: AttributedString
    ) -> AttributedTextSelection {
        guard let first = ranges.first else {
            return AttributedTextSelection(
                insertionPoint: attributedString.startIndex
            )
        }
        var rangeSet = RangeSet<AttributedString.Index>()
        for range in ranges {
            guard let attributedRange = attributedRange(range, in: attributedString) else { continue }
            rangeSet.insert(contentsOf: attributedRange)
        }
        if rangeSet.isEmpty {
            let offset = min(first.lowerBound, attributedString.characters.count)
            let index = attributedString.characters.index(attributedString.startIndex, offsetBy: offset)
            return AttributedTextSelection(insertionPoint: index)
        }
        return AttributedTextSelection(ranges: rangeSet)
    }

    @MainActor
    static func characterRanges(
        from selection: AttributedTextSelection,
        in attributedString: AttributedString
    ) -> [Range<Int>] {
        switch selection.indices(in: attributedString) {
        case let .insertionPoint(index):
            let offset = attributedString.characters.distance(
                from: attributedString.startIndex,
                to: index
            )
            return [offset..<offset]
        case let .ranges(rangeSet):
            return rangeSet.ranges.compactMap { range in
                let lower = attributedString.characters.distance(
                    from: attributedString.startIndex,
                    to: range.lowerBound
                )
                let upper = attributedString.characters.distance(
                    from: attributedString.startIndex,
                    to: range.upperBound
                )
                return lower..<upper
            }
        }
    }

    private static func attributedRange(
        _ range: Range<Int>,
        in attributedString: AttributedString
    ) -> Range<AttributedString.Index>? {
        guard range.lowerBound >= 0,
              range.upperBound <= attributedString.characters.count,
              range.lowerBound <= range.upperBound else {
            return nil
        }
        let lower = attributedString.characters.index(
            attributedString.startIndex,
            offsetBy: range.lowerBound
        )
        let upper = attributedString.characters.index(
            attributedString.startIndex,
            offsetBy: range.upperBound
        )
        return lower..<upper
    }

    private static func plainSubstring(_ source: String, range: Range<Int>) -> String {
        guard range.lowerBound >= 0,
              range.upperBound <= source.count,
              range.lowerBound <= range.upperBound else { return "" }
        let lower = source.index(source.startIndex, offsetBy: range.lowerBound)
        let upper = source.index(source.startIndex, offsetBy: range.upperBound)
        return String(source[lower..<upper])
    }

    private static func applyPresentationAttributes(
        fromMarkdown markdown: String,
        to range: Range<AttributedString.Index>,
        in attributedString: inout AttributedString
    ) {
        guard let parsed = try? AttributedString(markdown: markdown),
              let run = parsed.runs.first else { return }
        attributedString[range].setAttributes(run.attributes)
    }

    private static func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: .largeTitle.bold()
        case 2: .title.bold()
        case 3: .title2.bold()
        default: .headline.bold()
        }
    }

}
