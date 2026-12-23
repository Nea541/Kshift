import Foundation

struct MarkdownListContext: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case bullet(marker: Character)
        case numbered(number: Int)
        case todo(marker: Character, checked: Bool)
        case orderedTodo(number: Int, checked: Bool)
        case quote
    }

    let lineStart: Int
    let lineEnd: Int
    let indent: String
    let kind: Kind
    let prefixLength: Int

    var contentStart: Int { lineStart + prefixLength }
    var markerRange: Range<Int> { lineStart..<contentStart }
    var contentRange: Range<Int> { contentStart..<lineEnd }

    var continuationPrefix: String {
        switch kind {
        case let .bullet(marker):
            return "\(indent)\(marker) "
        case let .numbered(number):
            return "\(indent)\(number + 1). "
        case let .todo(marker, _):
            return "\(indent)\(marker) [ ] "
        case let .orderedTodo(number, _):
            return "\(indent)\(number + 1). [ ] "
        case .quote:
            return "\(indent)> "
        }
    }
}

enum MarkdownLivePreviewEditing {
    static func context(in text: String, at offset: Int) -> MarkdownListContext? {
        let characters = Array(text)
        let clampedOffset = min(max(offset, 0), characters.count)

        var lineStart = clampedOffset
        while lineStart > 0, characters[lineStart - 1] != "\n" {
            lineStart -= 1
        }

        var lineEnd = clampedOffset
        while lineEnd < characters.count, characters[lineEnd] != "\n" {
            lineEnd += 1
        }

        guard !isInsideFencedCode(characters, lineStart: lineStart) else { return nil }

        let line = Array(characters[lineStart..<lineEnd])
        var indentLength = 0
        while indentLength < line.count, line[indentLength] == " " || line[indentLength] == "\t" {
            indentLength += 1
        }
        let rest = Array(line[indentLength..<line.count])
        guard let parsed = parseListPrefix(rest) else { return nil }

        return MarkdownListContext(
            lineStart: lineStart,
            lineEnd: lineEnd,
            indent: String(line[0..<indentLength]),
            kind: parsed.kind,
            prefixLength: indentLength + parsed.prefixLength
        )
    }

    static func handleReturn(
        in text: String,
        selection: Range<Int>
    ) -> MarkdownFormattingResult? {
        guard selection.isEmpty else { return nil }
        let characters = Array(text)
        let offset = min(max(selection.lowerBound, 0), characters.count)
        guard let context = context(in: text, at: offset),
              offset >= context.contentStart
        else { return nil }

        if isEmptyContent(context, in: characters) {
            var result = characters
            result.removeSubrange(context.lineStart..<context.contentStart)
            let caret = context.lineStart
            return MarkdownFormattingResult(
                text: String(result),
                selection: caret..<caret
            )
        }

        let prefix = Array(context.continuationPrefix)
        var result = characters
        result.insert(contentsOf: ["\n"] + prefix, at: offset)
        let caret = offset + 1 + prefix.count
        return MarkdownFormattingResult(
            text: String(result),
            selection: caret..<caret
        )
    }

    static func handleInsertedNewline(
        previousText: String,
        previousSelection: Range<Int>,
        currentText: String
    ) -> MarkdownFormattingResult? {
        guard previousSelection.isEmpty else { return nil }
        let previous = Array(previousText)
        let current = Array(currentText)
        let offset = min(max(previousSelection.lowerBound, 0), previous.count)

        guard current.count == previous.count + 1,
              current.indices.contains(offset),
              current[offset] == "\n"
        else { return nil }

        var reconstructed = current
        reconstructed.remove(at: offset)
        guard reconstructed == previous else { return nil }

        guard let context = context(in: previousText, at: offset),
              offset >= context.contentStart
        else { return nil }

        if isEmptyContent(context, in: previous) {
            let prefixLength = context.contentStart - context.lineStart
            var result = current
            result.removeSubrange(context.lineStart..<context.contentStart)
            let insertedNewlineIndex = offset - prefixLength
            guard result.indices.contains(insertedNewlineIndex),
                  result[insertedNewlineIndex] == "\n"
            else { return nil }
            result.remove(at: insertedNewlineIndex)
            let caret = context.lineStart
            return MarkdownFormattingResult(
                text: String(result),
                selection: caret..<caret
            )
        }

        let prefix = Array(context.continuationPrefix)
        var result = current
        let insertion = offset + 1
        result.insert(contentsOf: prefix, at: insertion)
        let caret = insertion + prefix.count
        return MarkdownFormattingResult(
            text: String(result),
            selection: caret..<caret
        )
    }

    static func handleDeleteBackward(
        in text: String,
        selection: Range<Int>
    ) -> MarkdownFormattingResult? {
        guard selection.isEmpty else { return nil }
        let characters = Array(text)
        let cursor = min(max(selection.lowerBound, 0), characters.count)
        guard let context = context(in: text, at: cursor) else { return nil }

        let atContentStart = cursor == context.contentStart
        let emptyAtEnd = cursor == context.lineEnd
            && isEmptyContent(context, in: characters)
        guard atContentStart || emptyAtEnd else { return nil }

        var result = characters
        result.removeSubrange(context.lineStart..<context.contentStart)
        let caret = context.lineStart
        return MarkdownFormattingResult(
            text: String(result),
            selection: caret..<caret
        )
    }

    static func handleDeletedCharacter(
        previousText: String,
        previousSelection: Range<Int>,
        currentText: String
    ) -> MarkdownFormattingResult? {
        guard previousSelection.isEmpty else { return nil }
        let previous = Array(previousText)
        let current = Array(currentText)
        let cursor = min(max(previousSelection.lowerBound, 0), previous.count)
        guard cursor > 0, current.count == previous.count - 1 else { return nil }

        var reconstructed = current
        reconstructed.insert(previous[cursor - 1], at: cursor - 1)
        guard reconstructed == previous else { return nil }

        guard let context = context(in: previousText, at: cursor) else { return nil }
        let boundary = cursor == context.contentStart
            || (cursor == context.lineEnd && isEmptyContent(context, in: previous))
        let deletedOffset = cursor - 1
        guard boundary,
              deletedOffset >= context.lineStart,
              deletedOffset < context.contentStart
        else { return nil }

        var result = current
        let removeEnd = min(deletedOffset, result.count)
        guard removeEnd >= context.lineStart else { return nil }
        result.removeSubrange(context.lineStart..<removeEnd)
        let caret = context.lineStart
        return MarkdownFormattingResult(
            text: String(result),
            selection: caret..<caret
        )
    }

    private static func parseListPrefix(
        _ rest: [Character]
    ) -> (kind: MarkdownListContext.Kind, prefixLength: Int)? {
        guard !rest.isEmpty else { return nil }

        if rest[0] == ">", rest.count == 1 || rest[1] == " " {
            return (.quote, rest.count >= 2 ? 2 : 1)
        }

        if rest.count >= 5,
           isBulletMarker(rest[0]),
           rest[1] == " ",
           rest[2] == "[",
           rest[4] == "]",
           let checked = checkedState(rest[3]) {
            let prefixLength = rest.count > 5 && rest[5] == " " ? 6 : 5
            return (.todo(marker: rest[0], checked: checked), prefixLength)
        }

        var digitEnd = 0
        while digitEnd < rest.count, rest[digitEnd].isNumber {
            digitEnd += 1
        }
        if digitEnd > 0,
           let number = Int(String(rest[0..<digitEnd])),
           rest.count > digitEnd + 4,
           rest[digitEnd] == ".",
           rest[digitEnd + 1] == " ",
           rest[digitEnd + 2] == "[",
           rest[digitEnd + 4] == "]",
           let checked = checkedState(rest[digitEnd + 3]) {
            let afterBracket = digitEnd + 5
            let prefixLength = rest.count > afterBracket && rest[afterBracket] == " "
                ? afterBracket + 1
                : afterBracket
            return (.orderedTodo(number: number, checked: checked), prefixLength)
        }

        if rest.count >= 2, isBulletMarker(rest[0]), rest[1] == " " {
            return (.bullet(marker: rest[0]), 2)
        }

        if digitEnd > 0,
           let number = Int(String(rest[0..<digitEnd])),
           rest.count > digitEnd + 1,
           rest[digitEnd] == ".",
           rest[digitEnd + 1] == " " {
            return (.numbered(number: number), digitEnd + 2)
        }

        return nil
    }

    private static func isBulletMarker(_ character: Character) -> Bool {
        character == "-" || character == "*" || character == "+"
    }

    private static func checkedState(_ character: Character) -> Bool? {
        switch character {
        case " ": false
        case "x", "X": true
        default: nil
        }
    }

    private static func isEmptyContent(
        _ context: MarkdownListContext,
        in characters: [Character]
    ) -> Bool {
        characters[context.contentStart..<context.lineEnd]
            .allSatisfy { $0 == " " || $0 == "\t" }
    }

    private static func isInsideFencedCode(
        _ characters: [Character],
        lineStart targetLineStart: Int
    ) -> Bool {
        var inFence = false
        var lineStart = 0
        var index = 0
        repeat {
            var lineEnd = index
            while lineEnd < characters.count, characters[lineEnd] != "\n" {
                lineEnd += 1
            }
            let line = String(characters[lineStart..<lineEnd])
            let isFence = line.trimmingCharacters(in: .whitespaces).hasPrefix("```")
            if lineStart == targetLineStart {
                return inFence || isFence
            }
            if isFence {
                inFence.toggle()
            }
            if lineEnd >= characters.count {
                break
            }
            lineStart = lineEnd + 1
            index = lineStart
        } while index <= characters.count
        return inFence
    }
}

struct MarkdownEditSnapshot: Equatable, Sendable {
    let text: String
    let selection: Range<Int>
}

struct MarkdownEditHistory: Equatable, Sendable {
    private(set) var undoStack: [MarkdownEditSnapshot] = []
    private(set) var redoStack: [MarkdownEditSnapshot] = []
    let limit: Int

    init(limit: Int = 100) {
        self.limit = max(limit, 1)
    }

    mutating func record(_ snapshot: MarkdownEditSnapshot) {
        guard undoStack.last != snapshot else { return }
        undoStack.append(snapshot)
        if undoStack.count > limit {
            undoStack.removeFirst(undoStack.count - limit)
        }
        redoStack.removeAll()
    }

    mutating func undo(current: MarkdownEditSnapshot) -> MarkdownEditSnapshot? {
        guard let previous = undoStack.popLast() else { return nil }
        redoStack.append(current)
        if redoStack.count > limit {
            redoStack.removeFirst(redoStack.count - limit)
        }
        return previous
    }

    mutating func redo(current: MarkdownEditSnapshot) -> MarkdownEditSnapshot? {
        guard let next = redoStack.popLast() else { return nil }
        undoStack.append(current)
        if undoStack.count > limit {
            undoStack.removeFirst(undoStack.count - limit)
        }
        return next
    }
}
