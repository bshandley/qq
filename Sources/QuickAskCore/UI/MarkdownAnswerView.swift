import AppKit
import SwiftUI

struct MarkdownListItem: Identifiable, Equatable {
    let id: Int
    let indentLevel: Int
    let marker: String
    let text: String
}

enum MarkdownBlockKind: Equatable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case unorderedList([MarkdownListItem])
    case orderedList([MarkdownListItem])
    case blockquote(String)
    case code(language: String, content: String)
    case table(headers: [String], rows: [[String]])
    case divider
}

struct MarkdownBlock: Identifiable, Equatable {
    let id: Int
    let kind: MarkdownBlockKind
}

public struct MarkdownAnswerView: View {
    public let markdown: String

    public init(markdown: String) {
        self.markdown = markdown
    }

    private var blocks: [MarkdownBlock] {
        Self.parseBlocks(markdown)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(blocks.enumerated()), id: \.element.id) { index, block in
                blockView(block.kind, isFirst: index == 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    @ViewBuilder
    private func blockView(_ kind: MarkdownBlockKind, isFirst: Bool) -> some View {
        switch kind {
        case .heading(let level, let text):
            InlineMarkdownText(text)
                .font(headingFont(for: level))
                .foregroundStyle(.primary)
                .lineSpacing(3)
                .padding(.top, isFirst ? 0 : (level <= 2 ? 8 : 5))
                .padding(.bottom, 1)

        case .paragraph(let text):
            InlineMarkdownText(text)
                .font(.system(size: 14.5, weight: .regular))
                .foregroundStyle(.primary.opacity(0.95))
                .lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true)

        case .unorderedList(let items):
            VStack(alignment: .leading, spacing: 7) {
                ForEach(items) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(item.indentLevel > 0 ? "◦" : "•")
                            .font(.system(size: item.indentLevel > 0 ? 13 : 14, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 12, alignment: .center)

                        InlineMarkdownText(item.text)
                            .font(.system(size: 14.5, weight: .regular))
                            .foregroundStyle(.primary.opacity(0.95))
                            .lineSpacing(4.5)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, CGFloat(min(item.indentLevel, 3)) * 16)
                }
            }
            .padding(.vertical, 2)

        case .orderedList(let items):
            VStack(alignment: .leading, spacing: 7) {
                ForEach(items) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(item.marker)
                            .font(.system(size: 13.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 20, alignment: .trailing)

                        InlineMarkdownText(item.text)
                            .font(.system(size: 14.5, weight: .regular))
                            .foregroundStyle(.primary.opacity(0.95))
                            .lineSpacing(4.5)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, CGFloat(min(item.indentLevel, 3)) * 16)
                }
            }
            .padding(.vertical, 2)

        case .blockquote(let text):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Color.accentColor.opacity(0.65))
                    .frame(width: 3)

                InlineMarkdownText(text)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(.secondary)
                    .lineSpacing(4.5)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.055))
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

        case .code(let language, let content):
            CodeBlockView(language: language, code: content)
                .padding(.vertical, 2)

        case .table(let headers, let rows):
            MarkdownTableView(headers: headers, rows: rows)
                .padding(.vertical, 2)

        case .divider:
            Divider()
                .opacity(0.35)
                .padding(.vertical, 4)
        }
    }

    private func headingFont(for level: Int) -> Font {
        switch level {
        case 1: return .system(size: 18, weight: .bold)
        case 2: return .system(size: 16, weight: .semibold)
        case 3: return .system(size: 15, weight: .semibold)
        default: return .system(size: 14, weight: .semibold)
        }
    }

    // MARK: - Block Markdown Parser

    nonisolated static func parseBlocks(_ input: String) -> [MarkdownBlock] {
        let normalized = input
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var blocks: [MarkdownBlock] = []
        var nextID = 0
        var i = 0

        func appendBlock(_ kind: MarkdownBlockKind) {
            blocks.append(MarkdownBlock(id: nextID, kind: kind))
            nextID += 1
        }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Skip blank lines
            if trimmed.isEmpty {
                i += 1
                continue
            }

            // 1. Fenced code block (``` or ~~~)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                let fence = trimmed.hasPrefix("```") ? "```" : "~~~"
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var codeLines: [String] = []
                i += 1
                while i < lines.count {
                    let codeLine = lines[i]
                    if codeLine.trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                        i += 1
                        break
                    }
                    codeLines.append(codeLine)
                    i += 1
                }
                appendBlock(.code(language: lang, content: codeLines.joined(separator: "\n")))
                continue
            }

            // 2. Horizontal rule (---, ***, ___)
            if isHorizontalRule(trimmed) {
                appendBlock(.divider)
                i += 1
                continue
            }

            // 3. ATX Heading (# ... ######)
            if let (level, headingText) = parseHeading(trimmed) {
                appendBlock(.heading(level: level, text: headingText))
                i += 1
                continue
            }

            // 4. Markdown Table (header row + separator row like | --- | --- |)
            if i + 1 < lines.count,
               isTableRow(trimmed),
               isTableSeparator(lines[i + 1].trimmingCharacters(in: .whitespaces)) {
                let headers = splitTableRow(trimmed)
                i += 2
                var rows: [[String]] = []
                while i < lines.count {
                    let rowTrimmed = lines[i].trimmingCharacters(in: .whitespaces)
                    if rowTrimmed.isEmpty || !isTableRow(rowTrimmed) {
                        break
                    }
                    rows.append(splitTableRow(rowTrimmed))
                    i += 1
                }
                appendBlock(.table(headers: headers, rows: rows))
                continue
            }

            // 5. Blockquote (> ...)
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while i < lines.count {
                    let qt = lines[i].trimmingCharacters(in: .whitespaces)
                    guard qt.hasPrefix(">") else { break }
                    var content = String(qt.dropFirst())
                    if content.hasPrefix(" ") { content = String(content.dropFirst()) }
                    quoteLines.append(content)
                    i += 1
                }
                appendBlock(.blockquote(quoteLines.joined(separator: "\n")))
                continue
            }

            // 6. Unordered List (-, *, •)
            if parseUnorderedListLine(line) != nil {
                var items: [MarkdownListItem] = []
                var itemID = 0
                while i < lines.count {
                    if let parsed = parseUnorderedListLine(lines[i]) {
                        items.append(MarkdownListItem(id: itemID, indentLevel: parsed.indent, marker: "•", text: parsed.text))
                        itemID += 1
                        i += 1
                    } else if lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                        // Look ahead: keep list contiguous across a single blank line if next line continues list
                        if i + 1 < lines.count && parseUnorderedListLine(lines[i + 1]) != nil {
                            i += 1
                        } else {
                            break
                        }
                    } else if let last = items.last, (lines[i].hasPrefix("  ") || lines[i].hasPrefix("\t")) {
                        // Continuation line indented under previous bullet
                        let cont = lines[i].trimmingCharacters(in: .whitespaces)
                        items[items.count - 1] = MarkdownListItem(
                            id: last.id,
                            indentLevel: last.indentLevel,
                            marker: last.marker,
                            text: last.text + " " + cont
                        )
                        i += 1
                    } else {
                        break
                    }
                }
                appendBlock(.unorderedList(items))
                continue
            }

            // 7. Ordered List (1. / 1))
            if parseOrderedListLine(line) != nil {
                var items: [MarkdownListItem] = []
                var itemID = 0
                while i < lines.count {
                    if let parsed = parseOrderedListLine(lines[i]) {
                        items.append(MarkdownListItem(id: itemID, indentLevel: parsed.indent, marker: parsed.marker, text: parsed.text))
                        itemID += 1
                        i += 1
                    } else if lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                        if i + 1 < lines.count && parseOrderedListLine(lines[i + 1]) != nil {
                            i += 1
                        } else {
                            break
                        }
                    } else if let last = items.last, (lines[i].hasPrefix("  ") || lines[i].hasPrefix("\t")) {
                        let cont = lines[i].trimmingCharacters(in: .whitespaces)
                        items[items.count - 1] = MarkdownListItem(
                            id: last.id,
                            indentLevel: last.indentLevel,
                            marker: last.marker,
                            text: last.text + " " + cont
                        )
                        i += 1
                    } else {
                        break
                    }
                }
                appendBlock(.orderedList(items))
                continue
            }

            // 8. Paragraph — collect contiguous prose lines until blank line or another block starts
            var paraLines: [String] = []
            while i < lines.count {
                let cur = lines[i]
                let curTrimmed = cur.trimmingCharacters(in: .whitespaces)
                if curTrimmed.isEmpty { break }
                if !paraLines.isEmpty {
                    if curTrimmed.hasPrefix("```") || curTrimmed.hasPrefix("~~~")
                        || isHorizontalRule(curTrimmed)
                        || parseHeading(curTrimmed) != nil
                        || curTrimmed.hasPrefix(">")
                        || parseUnorderedListLine(cur) != nil
                        || parseOrderedListLine(cur) != nil {
                        break
                    }
                    if i + 1 < lines.count && isTableRow(curTrimmed) && isTableSeparator(lines[i + 1].trimmingCharacters(in: .whitespaces)) {
                        break
                    }
                }
                paraLines.append(curTrimmed)
                i += 1
            }
            let joined = paraLines.joined(separator: "\n")
            if !joined.isEmpty {
                appendBlock(.paragraph(joined))
            }
        }

        return blocks
    }

    private nonisolated static func isHorizontalRule(_ trimmed: String) -> Bool {
        let stripped = trimmed.replacingOccurrences(of: " ", with: "")
        guard stripped.count >= 3 else { return false }
        let chars = Set(stripped)
        return chars.count == 1 && (chars.contains("-") || chars.contains("*") || chars.contains("_"))
    }

    private nonisolated static func parseHeading(_ trimmed: String) -> (Int, String)? {
        var level = 0
        for ch in trimmed {
            if ch == "#" {
                level += 1
            } else {
                break
            }
        }
        guard level >= 1 && level <= 6 else { return nil }
        let rest = trimmed.dropFirst(level)
        guard rest.first == " " else { return nil }
        let text = rest.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : (level, text)
    }

    private nonisolated static func leadingIndentLevel(_ line: String) -> Int {
        var spaces = 0
        for ch in line {
            if ch == " " { spaces += 1 }
            else if ch == "\t" { spaces += 2 }
            else { break }
        }
        return spaces / 2
    }

    private nonisolated static func parseUnorderedListLine(_ line: String) -> (indent: Int, text: String)? {
        let indent = leadingIndentLevel(line)
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2 else { return nil }
        let first = trimmed.first!
        guard first == "-" || first == "*" || first == "•" else { return nil }
        let secondIdx = trimmed.index(after: trimmed.startIndex)
        guard trimmed[secondIdx] == " " else { return nil }
        // Make sure `---` horizontal rule isn't mistaken for list
        if isHorizontalRule(trimmed) { return nil }
        let text = String(trimmed[trimmed.index(after: secondIdx)...]).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : (indent, text)
    }

    private nonisolated static func parseOrderedListLine(_ line: String) -> (indent: Int, marker: String, text: String)? {
        let indent = leadingIndentLevel(line)
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        var idx = trimmed.startIndex
        while idx < trimmed.endIndex && trimmed[idx].isNumber {
            idx = trimmed.index(after: idx)
        }
        guard idx > trimmed.startIndex, idx < trimmed.endIndex else { return nil }
        let delim = trimmed[idx]
        guard delim == "." || delim == ")" else { return nil }
        let afterDelim = trimmed.index(after: idx)
        guard afterDelim < trimmed.endIndex, trimmed[afterDelim] == " " else { return nil }
        let numberPart = String(trimmed[..<idx])
        let text = String(trimmed[trimmed.index(after: afterDelim)...]).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : (indent, "\(numberPart).", text)
    }

    private nonisolated static func isTableRow(_ trimmed: String) -> Bool {
        trimmed.contains("|") && trimmed.split(separator: "|").count >= 2
    }

    private nonisolated static func isTableSeparator(_ trimmed: String) -> Bool {
        guard trimmed.contains("|") && trimmed.contains("-") else { return false }
        let allowed = CharacterSet(charactersIn: "|-: ")
        return trimmed.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private nonisolated static func splitTableRow(_ trimmed: String) -> [String] {
        var s = trimmed
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") { s.removeLast() }
        return s.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }
}

// MARK: - Inline Markdown with Styled Inline Code

private struct InlineMarkdownText: View {
    let raw: String

    init(_ raw: String) {
        self.raw = raw
    }

    var body: some View {
        Text(styledAttributedString)
    }

    private var styledAttributedString: AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        guard var attributed = try? AttributedString(markdown: raw, options: options) else {
            return AttributedString(raw)
        }

        for run in attributed.runs {
            if let intent = run.inlinePresentationIntent, intent.contains(.code) {
                attributed[run.range].font = .system(size: 13, design: .monospaced)
                attributed[run.range].backgroundColor = Color.primary.opacity(0.09)
            }
        }
        return attributed
    }
}

// MARK: - Code Block View

private struct CodeBlockView: View {
    let language: String
    let code: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "code" : language)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    copied = true
                    Task {
                        try? await Task.sleep(nanoseconds: 1_200_000_000)
                        copied = false
                    }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(copied ? .green : .secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.primary.opacity(0.065))

            Divider()
                .opacity(0.25)

            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(size: 12.5, design: .monospaced))
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Color.primary.opacity(0.065))
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.11), lineWidth: 0.75)
        )
    }
}

// MARK: - Markdown Table View

private struct MarkdownTableView: View {
    let headers: [String]
    let rows: [[String]]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(Array(headers.enumerated()), id: \.offset) { _, header in
                        InlineMarkdownText(header)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .background(Color.primary.opacity(0.08))

                ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                    Divider().opacity(0.25)
                    GridRow {
                        ForEach(0..<headers.count, id: \.self) { colIndex in
                            let cell = colIndex < row.count ? row[colIndex] : ""
                            InlineMarkdownText(cell)
                                .font(.system(size: 13))
                                .foregroundStyle(.primary.opacity(0.92))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .background(rowIndex.isMultiple(of: 2) ? Color.clear : Color.primary.opacity(0.03))
                }
            }
        }
        .background(Color.primary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.11), lineWidth: 0.75)
        )
    }
}
