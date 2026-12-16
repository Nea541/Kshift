import SwiftUI
import XCTest
@testable import KshiftUI

@MainActor
final class MarkdownEditorTests: XCTestCase {
    func testPlaceholderShowsOnlyForUnfocusedEmptyEditorAndHidesOnFocusOrText() {
        XCTAssertTrue(MarkdownEditorView.shouldShowPlaceholder(for: "", isFocused: false))
        XCTAssertFalse(MarkdownEditorView.shouldShowPlaceholder(for: "", isFocused: true))
        XCTAssertFalse(MarkdownEditorView.shouldShowPlaceholder(for: "Description", isFocused: false))
        XCTAssertTrue(MarkdownEditorView.shouldShowLivePlaceholder(for: "", isFocused: false))
        XCTAssertFalse(MarkdownEditorView.shouldShowLivePlaceholder(for: "", isFocused: true))
        XCTAssertFalse(MarkdownEditorView.shouldShowLivePlaceholder(for: "Description", isFocused: false))
        XCTAssertFalse(MarkdownEditorView.shouldShowLivePlaceholder(for: "Description", isFocused: true))
    }

    func testMarkdownTodoCommandTitlesAndAccessibilityIdentifiers() {
        XCTAssertEqual(MarkdownFormattingCommand.todoList.title, "待办事项")
        XCTAssertEqual(MarkdownFormattingCommand.orderedTodoList.title, "有序待办")
        XCTAssertEqual(MarkdownFormattingCommand.todoList.accessibilityIdentifier, "markdown-format-todoList")
        XCTAssertEqual(MarkdownFormattingCommand.orderedTodoList.accessibilityIdentifier, "markdown-format-orderedTodoList")
    }

    func testMarkdownBlockParserPreservesTodoAndOrderedTodoState() {
        let blocks = MarkdownBlockParser.parse(
            """
            - [ ] First
            * [x] Second
            1. [ ] Third
            2. [X] Fourth
            """
        )

        XCTAssertEqual(blocks, [
            .todo(checked: false, text: "First"),
            .todo(checked: true, text: "Second"),
            .orderedTodo(number: "1", checked: false, text: "Third"),
            .orderedTodo(number: "2", checked: true, text: "Fourth"),
        ])
    }

    func testDurationUnitGroupsHoursAndDaysUsingEightHourWorkday() {
        XCTAssertEqual(TaskDurationUnit.hoursPerDay, 8)
        XCTAssertEqual(TaskDurationUnit.days.displayValue(days: 4), 4)
        XCTAssertEqual(TaskDurationUnit.hours.displayValue(days: 4), 32)
        XCTAssertEqual(TaskDurationUnit.days.days(forDisplayValue: 4), 4)
        XCTAssertEqual(TaskDurationUnit.hours.days(forDisplayValue: 32), 4)
        XCTAssertEqual(TaskDurationUnit.hours.days(forDisplayValue: 20), 3)
        XCTAssertEqual(TaskDurationUnit.hours.days(forDisplayValue: 0), 1)
        XCTAssertEqual(TaskDurationUnit.hours.title, "小时")
        XCTAssertEqual(TaskDurationUnit.days.title, "天")
    }

    func testMarkdownModeTitlesAndToolbarMetricsUseCompactChineseContract() {
        XCTAssertEqual(MarkdownViewMode.livePreview.title, "实时预览")
        XCTAssertEqual(MarkdownViewMode.source.title, "源码")
        XCTAssertEqual(MarkdownToolbarMetrics.itemSpacing, 2)
        XCTAssertEqual(MarkdownToolbarMetrics.groupDividerHeight, 16)
        XCTAssertEqual(MarkdownToolbarMetrics.groupDividerPadding, 4)
        XCTAssertEqual(MarkdownToolbarMetrics.groupDividerOpacity, 0.28, accuracy: 0.0001)
        XCTAssertEqual(MarkdownToolbarMetrics.inactiveForegroundOpacity, 0.86, accuracy: 0.0001)
        XCTAssertEqual(MarkdownToolbarMetrics.hoverBackgroundOpacity, 0.065, accuracy: 0.0001)
        XCTAssertEqual(MarkdownToolbarMetrics.pointer.buttonHitSize, 32)
        XCTAssertEqual(MarkdownToolbarMetrics.pointer.buttonVisualSize, 26)
        XCTAssertEqual(MarkdownToolbarMetrics.pointer.rowHeight, 32)
        XCTAssertEqual(MarkdownToolbarMetrics.touch.buttonHitSize, 44)
        XCTAssertEqual(MarkdownToolbarMetrics.touch.buttonVisualSize, 32)
        XCTAssertEqual(MarkdownToolbarMetrics.touch.rowHeight, 44)
    }

    func testMarkdownBlockParserPreservesDocumentStructure() {
        let blocks = MarkdownBlockParser.parse(
            """
            # Heading

            Paragraph with **bold** text.

            - First
            1. Second

            > Quote

            ---

            ```swift
            let value = 1
            ```
            """
        )

        XCTAssertEqual(blocks[0], .heading(level: 1, text: "Heading"))
        XCTAssertEqual(blocks[1], .paragraph("Paragraph with **bold** text."))
        XCTAssertEqual(blocks[2], .bullet("First"))
        XCTAssertEqual(blocks[3], .numbered("1", "Second"))
        XCTAssertEqual(blocks[4], .quote("Quote"))
        XCTAssertEqual(blocks[5], .divider)
        XCTAssertEqual(blocks[6], .code("let value = 1"))
    }

    func testLivePreviewDocumentParsesInlineAndBlockSpans() {
        let source = """
        # Title
        - Item with **bold**
        > [Link](https://example.com)
        """
        let document = MarkdownLivePreviewDocument.parse(source)

        XCTAssertTrue(document.spans.contains { $0.kind == .heading(level: 1) })
        XCTAssertTrue(document.spans.contains { $0.kind == .bullet })
        XCTAssertTrue(document.spans.contains { $0.kind == .quote })
        XCTAssertTrue(document.spans.contains { $0.kind == .bold })
        XCTAssertTrue(document.spans.contains { $0.kind == .link })
    }

    func testMarkerVisibilityFollowsCaretAndSelection() {
        let source = "# A\n**B**"
        let document = MarkdownLivePreviewDocument.parse(source)

        let headingMarkers = document.activeMarkerRanges(for: [0..<0])
        XCTAssertTrue(headingMarkers.contains(0..<2))
        XCTAssertFalse(headingMarkers.contains(4..<6))

        let boldMarkers = document.activeMarkerRanges(for: [7..<7])
        XCTAssertTrue(boldMarkers.contains(4..<6))
        XCTAssertTrue(boldMarkers.contains(7..<9))
        XCTAssertFalse(boldMarkers.contains(0..<2))
    }

    func testBoldCommandWrapsSelectionAndTogglesOff() {
        let wrapped = MarkdownFormattingEngine.apply(.bold, to: "hello", selection: 0..<5)
        XCTAssertEqual(wrapped.text, "**hello**")
        XCTAssertEqual(wrapped.selection, 2..<7)

        let unwrapped = MarkdownFormattingEngine.apply(
            .bold,
            to: wrapped.text,
            selection: wrapped.selection
        )
        XCTAssertEqual(unwrapped.text, "hello")
        XCTAssertEqual(unwrapped.selection, 0..<5)
    }

    func testInlineCommandDoesNotToggleAnotherSpanOnTheSameLine() {
        let result = MarkdownFormattingEngine.apply(
            .bold,
            to: "**bold** plain",
            selection: 9..<14
        )
        XCTAssertEqual(result.text, "**bold** **plain**")
    }

    func testInlineCommandWithoutSelectionInsertsReusablePlaceholder() {
        let result = MarkdownFormattingEngine.apply(.italic, to: "", selection: 0..<0)
        XCTAssertEqual(result.text, "*文本*")
        XCTAssertEqual(result.selection, 1..<3)
    }

    func testHeadingAndQuoteCommandsToggleLinePrefixes() {
        let heading = MarkdownFormattingEngine.apply(.heading, to: "Title", selection: 0..<0)
        XCTAssertEqual(heading.text, "## Title")
        let plainHeading = MarkdownFormattingEngine.apply(
            .heading,
            to: heading.text,
            selection: heading.selection
        )
        XCTAssertEqual(plainHeading.text, "Title")

        let quote = MarkdownFormattingEngine.apply(.quote, to: "Body", selection: 0..<0)
        XCTAssertEqual(quote.text, "> Body")
        let plainQuote = MarkdownFormattingEngine.apply(
            .quote,
            to: quote.text,
            selection: quote.selection
        )
        XCTAssertEqual(plainQuote.text, "Body")
    }

    func testTodoCommandsInsertToggleAndConvertListPrefixes() {
        let todo = MarkdownFormattingEngine.apply(.todoList, to: "One", selection: 0..<0)
        XCTAssertEqual(todo.text, "- [ ] One")
        XCTAssertEqual(todo.selection, 6..<6)

        let toggled = MarkdownFormattingEngine.apply(
            .todoList,
            to: todo.text,
            selection: todo.selection
        )
        XCTAssertEqual(toggled.text, "One")

        let ordered = MarkdownFormattingEngine.apply(
            .orderedTodoList,
            to: "One\nTwo",
            selection: 0..<7
        )
        XCTAssertEqual(ordered.text, "1. [ ] One\n2. [ ] Two")
        let orderedToggled = MarkdownFormattingEngine.apply(
            .orderedTodoList,
            to: ordered.text,
            selection: ordered.selection
        )
        XCTAssertEqual(orderedToggled.text, "One\nTwo")

        let numbered = MarkdownFormattingEngine.apply(
            .numberedList,
            to: "One\nTwo",
            selection: 0..<7
        )
        let converted = MarkdownFormattingEngine.apply(
            .todoList,
            to: numbered.text,
            selection: numbered.selection
        )
        XCTAssertEqual(converted.text, "- [ ] One\n- [ ] Two")

        let orderedConverted = MarkdownFormattingEngine.apply(
            .orderedTodoList,
            to: converted.text,
            selection: converted.selection
        )
        XCTAssertEqual(orderedConverted.text, "1. [ ] One\n2. [ ] Two")
    }

    func testListCommandsApplyAcrossSelectedLines() {
        let bullet = MarkdownFormattingEngine.apply(
            .bulletList,
            to: "One\nTwo",
            selection: 0..<7
        )
        XCTAssertEqual(bullet.text, "- One\n- Two")

        let numbered = MarkdownFormattingEngine.apply(
            .numberedList,
            to: "One\nTwo",
            selection: 0..<7
        )
        XCTAssertEqual(numbered.text, "1. One\n2. Two")
    }

    func testLinkCommandUsesSelectedTextAndCanBeRemoved() {
        let linked = MarkdownFormattingEngine.apply(.link, to: "docs", selection: 0..<4)
        XCTAssertEqual(linked.text, "[docs](https://)")
        XCTAssertEqual(linked.selection, 1..<5)

        let plain = MarkdownFormattingEngine.apply(
            .link,
            to: linked.text,
            selection: linked.selection
        )
        XCTAssertEqual(plain.text, "docs")
        XCTAssertEqual(plain.selection, 0..<4)
    }

    func testUnicodeSelectionUsesCharacterOffsetsWithoutCorruptingText() {
        let source = "😀 hi"
        let result = MarkdownFormattingEngine.apply(.bold, to: source, selection: 0..<4)
        XCTAssertEqual(result.text, "**😀 hi**")
        XCTAssertEqual(result.selection, 2..<6)
    }

    func testLivePreviewRecognizesTodoAndOrderedTodoFormats() {
        let source = "- [ ] Open\n1. [x] Done"
        let document = MarkdownLivePreviewDocument.parse(source)

        XCTAssertTrue(document.spans.contains { $0.kind == .todo(checked: false) })
        XCTAssertTrue(document.spans.contains { $0.kind == .orderedTodo(checked: true) })
        XCTAssertTrue(document.activeFormats(for: [0..<0]).contains(.todoList))
        XCTAssertTrue(document.activeFormats(for: [11..<11]).contains(.orderedTodoList))

        let styled = MarkdownLivePreviewStyler.style(source, selections: [])
        XCTAssertEqual(String(styled.characters), source)
        let orderedSpan = document.spans.first { $0.kind == .orderedTodo(checked: true) }!
        let contentRange = styled.characters.index(
            styled.startIndex,
            offsetBy: orderedSpan.contentRange.lowerBound
        )..<styled.characters.index(
            styled.startIndex,
            offsetBy: orderedSpan.contentRange.upperBound
        )
        XCTAssertEqual(styled[contentRange].strikethroughStyle, .single)
        XCTAssertEqual(styled[contentRange].foregroundColor, .secondary)
    }

    func testActiveFormatsReflectCurrentSpan() {
        let document = MarkdownLivePreviewDocument.parse("# **Bold heading**")
        let markerOffset = 5
        let formats = document.activeFormats(for: [markerOffset..<markerOffset])
        XCTAssertTrue(formats.contains(.heading))
        XCTAssertTrue(formats.contains(.bold))
    }

    func testInactiveBulletUsesRenderedBulletWhileBackingSourceStaysMarkdown() {
        let source = "- Dash\n* Star\n+ Plus"
        let hidden = MarkdownLivePreviewStyler.style(source, selections: [])
        let activeFirst = MarkdownLivePreviewStyler.style(source, selections: [0..<0])

        XCTAssertEqual(String(hidden.characters), "• Dash\n◦ Star\n▪ Plus")
        XCTAssertEqual(String(activeFirst.characters), "- Dash\n◦ Star\n▪ Plus")
        XCTAssertEqual(
            MarkdownLivePreviewDisplayText.source(from: String(hidden.characters)),
            source
        )
    }

    func testStylerHidesInactiveMarkersAndRevealsActiveMarkers() {
        let source = "# A\n**B**"
        let hidden = MarkdownLivePreviewStyler.style(source, selections: [])
        let revealed = MarkdownLivePreviewStyler.style(source, selections: [7..<7])

        func range(_ value: Range<Int>, in text: AttributedString) -> Range<AttributedString.Index> {
            let lower = text.characters.index(text.startIndex, offsetBy: value.lowerBound)
            let upper = text.characters.index(text.startIndex, offsetBy: value.upperBound)
            return lower..<upper
        }

        XCTAssertEqual(hidden[range(0..<2, in: hidden)].foregroundColor, .clear)
        XCTAssertEqual(revealed[range(0..<2, in: revealed)].foregroundColor, .clear)
        XCTAssertEqual(revealed[range(4..<6, in: revealed)].foregroundColor, .secondary)
    }
}
