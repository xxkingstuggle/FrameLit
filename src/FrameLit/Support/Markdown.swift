// Markdown.swift
// FrameLit

import AppKit
import Foundation

enum Markdown {

    /// Render the shipping app's markdown-emphasised string.
    static func attributed(_ text: String,
                         font: NSFont = .systemFont(ofSize: 13)) -> NSAttributedString {
        var options = AttributedString.MarkdownParsingOptions()
        options.interpretedSyntax = .inlineOnlyPreservingWhitespace
        guard let parsed = try? AttributedString(markdown: text, options: options) else {
            return NSAttributedString(string: text,
                                      attributes: [.font: font, .foregroundColor: NSColor.labelColor])
        }
        let result = NSMutableAttributedString(string: String(parsed.characters))
        let ns = String(parsed.characters) as NSString
        result.addAttribute(.font, value: font, range: NSRange(location: 0, length: ns.length))
        result.addAttribute(.foregroundColor, value: NSColor.labelColor,
                            range: NSRange(location: 0, length: ns.length))
        // Apply the bold runs from the parsed markdown.
        for run in parsed.runs {
            // NSAttributedString ranges count UTF-16 units, whereas Swift
            // character distances count grapheme clusters (emoji may span many).
            let prefix = String(parsed.characters[parsed.startIndex..<run.range.lowerBound])
            let text = String(parsed.characters[run.range])
            let nsRange = NSRange(location: prefix.utf16.count, length: text.utf16.count)
            var bold = font
            if let intent = run.inlinePresentationIntent, intent.contains(.stronglyEmphasized) {
                bold = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
            }
            result.addAttribute(.font, value: bold, range: nsRange)
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        result.addAttribute(.paragraphStyle, value: paragraph,
                            range: NSRange(location: 0, length: ns.length))
        return result
    }

}
