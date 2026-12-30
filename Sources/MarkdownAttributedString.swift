import AppKit
import BerthCore
import BerthUI
import CoreText
import SwiftUI

extension NSAttributedString.Key {
    static let markdownCodeBlock = NSAttributedString.Key("berth.markdownCodeBlock")
    static let markdownTable = NSAttributedString.Key("berth.markdownTable")
    static let markdownQuote = NSAttributedString.Key("berth.markdownQuote")
    static let markdownInlineCode = NSAttributedString.Key("berth.markdownInlineCode")
}

extension NSAttributedString {
    var leadingSpace: CGFloat {
        guard length > 0, let style = attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle else { return 0 }

        return style.paragraphSpacingBefore
    }
}

enum MarkdownAttributedString {
    static let blockPadding = 12.0
    static let quoteIndent = 14.0
    static let codeLabelHeight = 16.0

    static let codeLineLimit = 12

    struct Unit {
        var content: NSAttributedString
        var terminator: [NSAttributedString.Key: Any]
    }

    struct TableLayout {
        let text = NSMutableAttributedString()
        private var spans: [(source: NSRange, display: NSRange)] = []

        mutating func append(_ source: NSAttributedString, range: NSRange) {
            guard range.length > 0 else { return }

            spans.append((range, NSRange(location: text.length, length: range.length)))
            text.append(source.attributedSubstring(from: range))
        }

        func sourceOffset(for offset: Int) -> Int {
            guard let span = spans.first(where: { offset <= NSMaxRange($0.display) }) else {
                return spans.last.map { NSMaxRange($0.source) } ?? 0
            }

            return span.source.location + max(0, offset - span.display.location)
        }

        func sourceRange(for range: NSRange) -> NSRange {
            var start: Int?
            var end = 0
            for span in spans {
                let overlap = NSIntersectionRange(range, span.display)
                guard overlap.length > 0 else { continue }

                let location = span.source.location + overlap.location - span.display.location
                start = min(start ?? location, location)
                end = max(end, location + overlap.length)
            }
            guard let start else { return NSRange(location: sourceOffset(for: range.location), length: 0) }

            return NSRange(location: start, length: end - start)
        }

        func displayRanges(for range: NSRange) -> [NSRange] {
            var ranges: [NSRange] = []
            for span in spans {
                let overlap = NSIntersectionRange(range, span.source)
                guard overlap.length > 0 else { continue }

                let display = NSRange(location: span.display.location + overlap.location - span.source.location, length: overlap.length)
                if let last = ranges.last, NSMaxRange(last) == display.location {
                    ranges[ranges.count - 1].length += display.length
                } else {
                    ranges.append(display)
                }
            }
            return ranges
        }
    }

    private final class Table: NSObject {
        let rows: [[NSAttributedString]]
        let font: NSFont
        let natural: [CGFloat]
        static let gutter = 20.0

        init(rows: [[NSAttributedString]], font: NSFont) {
            self.rows = rows
            self.font = font
            let columns = rows.map(\.count).max() ?? 0
            natural = (0..<columns).map { column in rows.map { column < $0.count ? $0[column].size().width : 0 }.max() ?? 0 }
        }

        func columns(fitting width: CGFloat) -> (widths: [CGFloat], gutter: CGFloat)? {
            let gaps = Double(max(0, natural.count - 1))
            let available = width - 2 * blockPadding
            guard available > 1, natural.reduce(0, +) + Self.gutter * gaps > available else { return nil }

            var minimums = Array(repeating: CGFloat.zero, count: natural.count)
            for row in rows {
                for (column, cell) in row.enumerated() {
                    let string = cell.string
                    for word in string.matches(of: /\S+/) {
                        let width = cell.attributedSubstring(from: NSRange(word.range, in: string)).size().width
                        minimums[column] = max(minimums[column], width)
                    }
                }
            }

            let minimum = minimums.reduce(0, +)
            let usable = available - 1
            let gutter = if gaps > 0 {
                min(Self.gutter, max((usable - minimum) / gaps, min(2, usable / (2 * gaps))))
            } else {
                0.0
            }
            let budget = usable - gutter * gaps
            if minimum > budget { return (minimums.map { $0 * budget / minimum }, gutter) }

            var widths = minimums
            var remaining = budget - minimum
            var flexible = natural.indices.filter { widths[$0] < natural[$0] }
            while remaining > 0.001, !flexible.isEmpty {
                let share = remaining / flexible.reduce(0) { $0 + natural[$1] }
                for column in flexible {
                    let extra = min(natural[column] - widths[column], natural[column] * share)
                    widths[column] += extra
                    remaining -= extra
                }
                flexible.removeAll { widths[$0] >= natural[$0] }
            }

            return (widths, gutter)
        }

        func lineRanges(in cell: NSAttributedString, width: CGFloat) -> [NSRange] {
            guard cell.length > 0 else { return [] }

            let string = cell.string as NSString
            let typesetter = CTTypesetterCreateWithAttributedString(cell)
            var lines: [NSRange] = []
            var start = 0
            while start < cell.length {
                let count = CTTypesetterSuggestLineBreak(typesetter, start, width)
                let length = count > 0 ? count : string.rangeOfComposedCharacterSequence(at: start).length
                let line = NSRange(location: start, length: length)
                let last = string.rangeOfCharacter(from: .whitespaces.inverted, options: .backwards, range: line)
                if last.location != NSNotFound { lines.append(NSRange(location: start, length: NSMaxRange(last) - start)) }
                start = NSMaxRange(line)
            }
            return lines
        }
    }

    static func codeBlocks(in blocks: [MarkdownBlock]) -> [(language: String, code: String)] {
        blocks.compactMap { block in
            guard case let .code(language) = block.kind else { return nil }

            return (language, block.lines.joined(separator: "\n"))
        }
    }

    static func highlightKey(language: String, code: String) -> String { "\(language)\n\(code)" }

    static func render(_ blocks: [MarkdownBlock], theme: GhosttyTheme, highlighted: [String: NSAttributedString] = [:], proseFont: NSFont? = nil, itemID: String? = nil, expanded: Set<String> = []) -> NSAttributedString {
        let font = proseFont ?? theme.conversationNSFont()
        let gap: [NSAttributedString.Key: Any] = [.font: font.withSize(font.fontDescriptor.symbolicTraits.contains(.monoSpace) ? 4 : (font.pointSize * 0.5).rounded())]
        var units: [Unit] = []
        var codeIndex = 0
        for (index, block) in blocks.enumerated() {
            if index > 0 {
                let isItemRun = if case .item = block.kind, case .item = blocks[index - 1].kind { true } else { false }
                if !isItemRun { units.append(Unit(content: NSAttributedString(), terminator: gap)) }
            }
            switch block.kind {
            case let .code(language):
                let code = block.lines.joined(separator: "\n")
                let key = itemID.map { "\($0)#code\(codeIndex)" }
                units += codeUnits(code, language: language, theme: theme, highlighted: highlighted[highlightKey(language: language, code: code)], key: key, expanded: expanded)
                codeIndex += 1

            case .table:
                units += tableUnits(block.lines, theme: theme)

            default:
                units.append(proseUnit(block, font: font, theme: theme))
            }
        }

        return assemble(units)
    }

    static func assemble(_ units: [Unit]) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for (index, unit) in units.enumerated() {
            result.append(unit.content)
            if index < units.count - 1 { result.append(NSAttributedString(string: "\n", attributes: unit.terminator)) }
        }
        return result
    }

    static func inline(_ source: String, font: NSFont, theme: GhosttyTheme, traits: NSFontDescriptor.SymbolicTraits = []) -> NSMutableAttributedString {
        let parsed = (try? AttributedString(markdown: source, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(source)
        let result = NSMutableAttributedString()
        let isProportional = !font.fontDescriptor.symbolicTraits.contains(.monoSpace)
        for run in parsed.runs {
            let intent = run.inlinePresentationIntent ?? []
            var runTraits = traits
            if intent.contains(.stronglyEmphasized) { runTraits.insert(.bold) }
            if intent.contains(.emphasized) { runTraits.insert(.italic) }

            let codePoints = isProportional ? (font.pointSize * 0.9).rounded() : font.pointSize
            let runFont = intent.contains(.code) ? theme.conversationCodeNSFont().withSize(codePoints) : font
            var attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont(descriptor: runFont.fontDescriptor.withSymbolicTraits(runFont.fontDescriptor.symbolicTraits.union(runTraits)), size: runFont.pointSize) ?? runFont,
                .foregroundColor: NSColor(theme.foreground),
            ]
            if intent.contains(.code), isProportional {
                attributes[.markdownInlineCode] = true
            } else if intent.contains(.code) {
                attributes[.foregroundColor] = NSColor(theme.inlineCode)
            }
            if intent.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let link = run.link {
                attributes[.link] = link
                attributes[.foregroundColor] = NSColor(theme.unread)
            }
            result.append(NSAttributedString(string: String(parsed[run.range].characters), attributes: attributes))
        }
        return result
    }

    private static func proseUnit(_ block: MarkdownBlock, font base: NSFont, theme: GhosttyTheme) -> Unit {
        let source = block.lines.joined(separator: "\n")
        let style = NSMutableParagraphStyle()
        style.lineHeightMultiple = theme.lineHeightMultiple
        var content: NSMutableAttributedString
        var terminator: [NSAttributedString.Key: Any] = [.font: base]
        switch block.kind {
        case let .heading(level):
            let increase: CGFloat = level == 1 ? 4 : level == 2 ? 2 : 1
            content = inline(source, font: base.withSize(base.pointSize + increase), theme: theme, traits: .bold)

        case let .item(marker, depth):
            let prefix = NSMutableAttributedString(string: String(repeating: " ", count: depth * 2) + marker + " ", attributes: [.font: base, .foregroundColor: NSColor(theme.secondary)])
            style.headIndent = prefix.size().width
            content = prefix
            content.append(inline(source, font: base, theme: theme))

        case .quote:
            style.firstLineHeadIndent = quoteIndent
            style.headIndent = quoteIndent
            content = inline(source, font: base, theme: theme)
            content.addAttribute(.markdownQuote, value: true, range: NSRange(location: 0, length: content.length))

        default:
            content = inline(source, font: base, theme: theme)
        }
        content.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: content.length))
        terminator[.paragraphStyle] = style
        return Unit(content: content, terminator: terminator)
    }

    static func expansionLink(_ title: String, key: String, copyText: String, attributes: [NSAttributedString.Key: Any], color: NSColor) -> NSAttributedString {
        var components = URLComponents()
        components.scheme = "berth-expand"
        components.host = "toggle"
        components.queryItems = [URLQueryItem(name: "key", value: key)]
        var attributes = attributes
        attributes[.link] = components.url
        attributes[.foregroundColor] = color
        attributes[.conversationCopyText] = copyText
        return NSAttributedString(string: title, attributes: attributes)
    }

    static func codeUnits(_ code: String, language: String, theme: GhosttyTheme, highlighted: NSAttributedString? = nil, key: String? = nil, expanded: Set<String> = []) -> [Unit] {
        let review = theme.code
        let font = review.font
        let rowPadding = ((review.lineHeight - (font.ascender - font.descender + font.leading)) / 2).rounded()
        let whole = NSMutableAttributedString(string: code, attributes: [.font: font, .foregroundColor: review.foreground])
        highlighted?.enumerateAttributes(in: NSRange(location: 0, length: min(highlighted?.length ?? 0, whole.length))) { attributes, range, _ in
            whole.addAttributes(attributes, range: range)
        }

        let nsCode = code as NSString
        var lineRanges: [NSRange] = []
        nsCode.enumerateSubstrings(in: NSRange(location: 0, length: nsCode.length), options: [.byLines, .substringNotRequired]) { _, range, _, _ in lineRanges.append(range) }
        if lineRanges.isEmpty || code.last?.isNewline == true { lineRanges.append(NSRange(location: nsCode.length, length: 0)) }

        let toggleKey = lineRanges.count > codeLineLimit ? key : nil
        let isCollapsed = toggleKey.map { !expanded.contains($0) } ?? false
        let visible = isCollapsed ? codeLineLimit : lineRanges.count
        let top = blockPadding + (language.isEmpty ? 0 : codeLabelHeight) + 1
        return (0..<(visible + (toggleKey == nil ? 0 : 1))).map { index in
            let style = NSMutableParagraphStyle()
            style.firstLineHeadIndent = blockPadding
            style.headIndent = blockPadding
            style.tailIndent = -blockPadding
            style.minimumLineHeight = review.lineHeight - rowPadding
            style.maximumLineHeight = review.lineHeight - rowPadding
            style.paragraphSpacing = rowPadding
            if index == 0 { style.paragraphSpacingBefore = top }
            if index == visible || index == visible - 1 && toggleKey == nil { style.paragraphSpacing = blockPadding + 1 }

            let lineAttributes: [NSAttributedString.Key: Any] = [.paragraphStyle: style, .markdownCodeBlock: language]
            let attributes = lineAttributes.merging([.font: font]) { $1 }
            if index == visible, let toggleKey {
                let hidden = isCollapsed ? lineRanges.dropFirst(visible).map { nsCode.substring(with: $0) }.joined(separator: "\n") : ""
                let title = isCollapsed ? "Show \(lineRanges.count - visible) more lines" : "Show less"
                let link = expansionLink(title, key: toggleKey, copyText: isCollapsed ? "\n" + hidden : "", attributes: attributes, color: review.secondary)
                return Unit(content: link, terminator: attributes)
            }

            let content = NSMutableAttributedString(attributedString: whole.attributedSubstring(from: lineRanges[index]))
            let range = NSRange(location: 0, length: content.length)
            content.addAttributes(lineAttributes, range: range)
            if isCollapsed, index >= visible - 3 {
                let alpha = [0.70, 0.45, 0.25][index - (visible - 3)]
                content.enumerateAttribute(.foregroundColor, in: range) { value, run, _ in
                    if let color = value as? NSColor { content.addAttribute(.foregroundColor, value: color.withAlphaComponent(color.alphaComponent * alpha), range: run) }
                }
            }
            var terminator = attributes
            if index == visible - 1, toggleKey != nil { terminator[.conversationCopyText] = "" }
            return Unit(content: content, terminator: terminator)
        }
    }

    private static func tableUnits(_ lines: [String], theme: GhosttyTheme) -> [Unit] {
        let rows = lines
            .map { line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                return trimmed.dropFirst(trimmed.hasPrefix("|") ? 1 : 0).dropLast(trimmed.hasSuffix("|") ? 1 : 0)
                    .components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            }
            .filter { row in !row.allSatisfy { !$0.isEmpty && $0.allSatisfy { "-: ".contains($0) } } }
        let base = theme.conversationNSFont(0)
        let cells = rows.enumerated().map { index, row in row.map { inline($0, font: base, theme: theme, traits: index == 0 ? .bold : []) } }
        let table = Table(rows: cells, font: base)
        let stops = table.natural.indices.dropFirst().map { column in
            NSTextTab(textAlignment: .left, location: blockPadding + table.natural[..<column].reduce(0, +) + Table.gutter * Double(column), options: [:])
        }
        return cells.enumerated().map { index, row in
            let style = NSMutableParagraphStyle()
            style.firstLineHeadIndent = blockPadding
            style.headIndent = blockPadding
            style.tailIndent = -blockPadding
            style.tabStops = stops
            style.defaultTabInterval = 0
            if index == 0 { style.paragraphSpacingBefore = blockPadding + 1 }
            style.paragraphSpacing = index == cells.count - 1 ? blockPadding + 1 : 6

            let content = NSMutableAttributedString()
            for (column, cell) in row.enumerated() {
                if column > 0 { content.append(NSAttributedString(string: "\t", attributes: [.font: base])) }
                content.append(cell)
            }
            let attributes: [NSAttributedString.Key: Any] = [.paragraphStyle: style, .markdownTable: table]
            content.addAttributes(attributes, range: NSRange(location: 0, length: content.length))
            return Unit(content: content, terminator: attributes.merging([.font: base]) { $1 })
        }
    }

    static func fitTables(in source: NSAttributedString, width: CGFloat) -> TableLayout? {
        var layout = TableLayout()
        var cursor = 0
        source.enumerateAttribute(.markdownTable, in: NSRange(location: 0, length: source.length)) { value, range, _ in
            guard let table = value as? Table, let (widths, gutter) = table.columns(fitting: width) else { return }

            layout.append(source, range: NSRange(location: cursor, length: range.location - cursor))
            let stops = widths.indices.dropFirst().map { column in
                NSTextTab(textAlignment: .left, location: blockPadding + widths[..<column].reduce(0, +) + gutter * Double(column), options: [:])
            }
            let separator: [NSAttributedString.Key: Any] = [.font: table.font]
            var rowStart = range.location
            for row in table.rows {
                guard rowStart < NSMaxRange(range),
                      let style = (source.attribute(.paragraphStyle, at: rowStart, effectiveRange: nil) as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle
                else { break }

                style.tabStops = stops
                style.lineBreakMode = .byClipping
                let displayStart = layout.text.length
                var rowEnd = rowStart
                var cells: [(start: Int, lines: [NSRange])] = []
                for (column, cell) in row.enumerated() {
                    if column > 0 { rowEnd += 1 }
                    cells.append((rowEnd, table.lineRanges(in: cell, width: widths[column])))
                    rowEnd += cell.length
                }
                let lineCount = max(1, cells.map(\.lines.count).max() ?? 0)
                for line in 0..<lineCount {
                    if line > 0 { layout.text.append(NSAttributedString(string: "\u{2028}", attributes: separator)) }
                    let columnCount = line == 0 ? cells.count : (cells.lastIndex { line < $0.lines.count } ?? -1) + 1
                    for column in 0..<columnCount {
                        let cell = cells[column]
                        if column > 0 {
                            if line == 0 {
                                layout.append(source, range: NSRange(location: cell.start - 1, length: 1))
                            } else {
                                layout.text.append(NSAttributedString(string: "\t", attributes: separator))
                            }
                        }
                        guard line < cell.lines.count else { continue }

                        let piece = cell.lines[line]
                        layout.append(source, range: NSRange(location: cell.start + piece.location, length: piece.length))
                    }
                }
                if rowEnd < NSMaxRange(range) { layout.append(source, range: NSRange(location: rowEnd, length: 1)) }
                layout.text.addAttributes([.paragraphStyle: style, .markdownTable: table], range: NSRange(location: displayStart, length: layout.text.length - displayStart))
                rowStart = rowEnd + 1
            }
            cursor = NSMaxRange(range)
        }
        guard cursor > 0 else { return nil }

        layout.append(source, range: NSRange(location: cursor, length: source.length - cursor))
        return layout
    }
}
