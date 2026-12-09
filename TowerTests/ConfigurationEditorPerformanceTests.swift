import SwiftUI
import UIKit
import XCTest
@testable import Tower

/// Guards the cheap paths of the configuration preview and editor: line
/// tables built without per-line allocation, selection changes that reuse the
/// cached table, a gutter that lays out only the visible region, and no extra
/// full-text accessibility copy behind the preview.
final class ConfigurationEditorPerformanceTests: XCTestCase {
    private let samples = [
        "",
        "\n",
        "one line",
        "a\nb\nc",
        "trailing\n",
        "\n\nleading blanks",
        "crlf\r\nline\r\n",
        "cr only\rnext",
        "🇯🇵 东京 01 = ss, 192.0.2.1, 443\n🇺🇸 洛杉矶 = trojan, example.com, 443\n",
        "emoji 👨‍👩‍👧 family\nnext 𝔘 line\u{2028}separator\u{0085}nel\u{2029}para",
    ]

    func testLineStartsMatchUTF16LineFeedOffsets() {
        for sample in samples {
            XCTAssertEqual(
                ConfigurationTextMetrics.lineStarts(in: sample),
                referenceLineStarts(sample),
                "line starts differ for \(sample.debugDescription)"
            )
        }
    }

    func testLineStartsHandleBridgedStrings() {
        let bridged = NSString(string: "第一行\n🇯🇵 second\nthird") as String
        XCTAssertEqual(ConfigurationTextMetrics.lineStarts(in: bridged), referenceLineStarts(bridged))
    }

    func testLineCountMatchesComponentsSeparatedByNewlines() {
        for sample in samples {
            XCTAssertEqual(
                ConfigurationTextMetrics.newlineSeparatedComponentCount(in: sample),
                sample.components(separatedBy: .newlines).count,
                "line count differs for \(sample.debugDescription)"
            )
        }
    }

    @MainActor
    func testSelectionChangesReuseTheCachedLineTable() {
        var text = "[General]\nloglevel = notify\n[Rule]\nFINAL,DIRECT"
        var focused = false
        let coordinator = ConfigurationEditorTextView.Coordinator(
            text: Binding(get: { text }, set: { text = $0 }),
            isFocused: Binding(get: { focused }, set: { focused = $0 })
        )
        let editor = ConfigurationEditorTextViewFactory.make()
        editor.textView.delegate = coordinator
        coordinator.editor = editor
        ConfigurationEditorTextViewFactory.render(text, in: editor)
        let lineNumbers = editor.lineNumberView
        XCTAssertEqual(lineNumbers.lineStarts, [0, 10, 28, 35])

        // Change the storage behind the coordinator's back: a selection
        // change must not rescan it, only move the highlighted number.
        editor.textView.textStorage.append(NSAttributedString(string: "\nextra\nlines"))
        editor.textView.selectedRange = NSRange(location: 30, length: 0)
        coordinator.textViewDidChangeSelection(editor.textView)
        XCTAssertEqual(lineNumbers.lineStarts, [0, 10, 28, 35])
        XCTAssertEqual(lineNumbers.selectedLineNumber, 3)

        editor.textView.selectedRange = NSRange(location: 0, length: 0)
        coordinator.textViewDidChangeSelection(editor.textView)
        XCTAssertEqual(lineNumbers.selectedLineNumber, 1)

        // An edit does rebuild the table.
        coordinator.textViewDidChange(editor.textView)
        XCTAssertEqual(lineNumbers.lineStarts.count, 6)
        XCTAssertEqual(text, editor.textView.text)
    }

    @MainActor
    func testGutterNumbersStayAlignedAfterScrollingDeepIntoTheDocument() throws {
        let content = (1 ... 20_000)
            .map { "DOMAIN-SUFFIX,host-\($0).example.com,🚀 节点选择" }
            .joined(separator: "\n")
        let editor = ConfigurationEditorTextViewFactory.make()
        editor.frame = CGRect(x: 0, y: 0, width: 390, height: 600)
        ConfigurationEditorTextViewFactory.render(content, spans: [], in: editor)
        editor.layoutIfNeeded()

        let textView = editor.textView
        let layoutManager = textView.layoutManager
        let gutter = editor.lineNumberView
        let target = 12_345
        let targetStart = gutter.lineStarts[target - 1]
        let glyph = layoutManager.glyphIndexForCharacter(at: targetStart)
        let fragment = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        textView.contentOffset = CGPoint(x: 0, y: fragment.minY + textView.textContainerInset.top)
        let selection = NSRange(location: targetStart + 3, length: 0)
        textView.selectedRange = selection
        gutter.updateSelection(selectedLocation: selection.location)

        let numbers = gutter.visibleLineNumbers()
        let first = try XCTUnwrap(numbers.first { $0.number == target })
        XCTAssertEqual(first.y, 0, accuracy: 0.5)
        XCTAssertTrue(first.isSelected)
        XCTAssertTrue(numbers.filter(\.isSelected).allSatisfy { $0.number == target })
        // Logical lines in order from the target down, without gaps. A line
        // that wraps repeats its number on each fragment, as before.
        let visible = numbers.filter { $0.y >= 0 }
        XCTAssertGreaterThan(visible.count, 5)
        var distinct: [Int] = []
        for line in visible where distinct.last != line.number { distinct.append(line.number) }
        XCTAssertEqual(distinct, Array(target ..< target + distinct.count))
        XCTAssertEqual(visible.map(\.y), visible.map(\.y).sorted())
        // Each number sits on its own line fragment, the same rect the text
        // view draws that line in.
        for line in visible.prefix(10) {
            let start = gutter.lineStarts[line.number - 1]
            let rect = layoutManager.lineFragmentRect(
                forGlyphAt: layoutManager.glyphIndexForCharacter(at: start),
                effectiveRange: nil
            )
            let firstFragmentY = rect.minY + textView.textContainerInset.top - textView.contentOffset.y
            XCTAssertGreaterThanOrEqual(line.y + 0.5, firstFragmentY)
        }
    }

    @MainActor
    func testPreviewKeepsOneReadableCopyForVoiceOver() {
        let preview = AccessibleConfigurationPreview(isScrollEnabled: true)
        let content = String(repeating: "🇯🇵 node = ss, 192.0.2.1, 443\n", count: 2_000)
        preview.render(content, spans: [])

        XCTAssertEqual(preview.accessibilityLabel, content)
        XCTAssertTrue(preview.isAccessibilityElement)
        XCTAssertTrue(preview.textView.accessibilityElementsHidden)
        XCTAssertNil(preview.textView.accessibilityAttributedValue)
    }

    @MainActor
    func testBatchedHighlightingAppliesEverySpan() {
        let content = (1 ... 500).map { "key\($0) = \($0)" }.joined(separator: "\n")
        let spans = ConfigurationSyntaxHighlighter.spans(in: content)
        let font = UIFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        let attributed = ConfigurationSyntaxHighlighter.attributedString(
            for: content,
            spans: spans,
            baseFont: font
        )
        XCTAssertEqual(attributed.string, content)
        let last = (content as NSString).range(of: "key500")
        let color = attributed.attribute(.foregroundColor, at: last.location, effectiveRange: nil) as? UIColor
        XCTAssertNotNil(color)
        XCTAssertNotEqual(color, UIColor.label)
    }

    func testExportDetailsSwitchToLazyStackOnlyForLongLists() {
        XCTAssertFalse(ExportResultDetailsLayout.usesLazyStack(itemCount: 0))
        XCTAssertFalse(ExportResultDetailsLayout.usesLazyStack(itemCount: ExportResultDetailsLayout.lazyStackThreshold))
        XCTAssertTrue(ExportResultDetailsLayout.usesLazyStack(itemCount: ExportResultDetailsLayout.lazyStackThreshold + 1))
    }

    private func referenceLineStarts(_ text: String) -> [Int] {
        let source = text as NSString
        var starts = [0]
        for index in 0 ..< source.length where source.character(at: index) == 10 {
            starts.append(index + 1)
        }
        return starts
    }
}
