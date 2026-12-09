import Foundation
import cmark_gfm
import cmark_gfm_extensions

/// A Markdown text compared with what it was, block by block (`specboard://SpecBoard/Docs/Design:UI` §5「カードを比べる形」):
/// a paragraph, a list's item and a table's row each paired with the one it was, what is the same drawn as it
/// is, what changed drawn before and now with the words that changed marked, what was taken out and what was
/// put in drawn where they are. Code and diagrams are compared whole.
nonisolated enum TextCompare {

    /// The two texts compared, as the HTML a page's body holds. `render` makes a piece of Markdown HTML; the
    /// first place that changed carries `anchor` (`data-cmp`), for the band's arrows to light it.
    static func body(_ before: String, _ now: String, render: (String) -> String = Markdown.html,
                     anchor: String? = nil) -> String {
        draw(align(units(before), units(now)), render: render, anchor: anchor)
    }

    /// The two texts compared, as a page to draw (`MarkdownPage`).
    @MainActor
    static func page(_ before: String, _ now: String, size: CGFloat) -> String {
        MarkdownPage.compared(body(before, now), size: size)
    }

    // MARK: - Blocks

    /// What a text is compared by: a block of its own, a list's item, a table's row.
    struct Unit: Equatable {
        enum Kind: Equatable {
            case block
            /// Drawn before and now whole, its words never marked: code, a diagram, raw HTML.
            case whole
            case item(ordered: Bool, start: Int)
            /// A table's row, and the table's head it is drawn under (its first two lines).
            case row(head: String)
        }

        var kind: Kind
        /// Its Markdown as written.
        var source: String

        /// Whether two are of one kind, and so may be paired as one changed.
        func pairs(with other: Unit) -> Bool {
            switch (kind, other.kind) {
            case (.block, .block), (.whole, .whole): true
            case (.item(let a, _), .item(let b, _)): a == b
            case (.row(let a), .row(let b)): a == b
            default: false
            }
        }
    }

    /// A text's units, in order: each top-level block, a list an item at a time and a table a row at a time.
    static func units(_ text: String) -> [Unit] {
        let lines = text.components(separatedBy: "\n")
        func slice(_ from: Int32, _ to: Int32) -> String {
            let first = max(Int(from) - 1, 0), last = min(Int(to) - 1, lines.count - 1)
            guard first <= last else { return "" }
            var picked = Array(lines[first...last])
            while let end = picked.last, end.trimmingCharacters(in: .whitespaces).isEmpty { picked.removeLast() }
            return picked.joined(separator: "\n")
        }
        return parsed(text) { document in
            var out: [Unit] = []
            var node = cmark_node_first_child(document)
            while let here = node {
                let from = cmark_node_get_start_line(here), to = cmark_node_get_end_line(here)
                let type = cmark_node_get_type(here)
                let named = String(cString: cmark_node_get_type_string(here))
                if type == CMARK_NODE_LIST {
                    let ordered = cmark_node_get_list_type(here) == CMARK_ORDERED_LIST
                    var start = Int(cmark_node_get_list_start(here))
                    var item = cmark_node_first_child(here)
                    while let each = item {
                        let said = slice(cmark_node_get_start_line(each), cmark_node_get_end_line(each))
                        if !said.isEmpty { out.append(Unit(kind: .item(ordered: ordered, start: start), source: said)) }
                        start += 1
                        item = cmark_node_next(each)
                    }
                } else if named == "table" {
                    let table = slice(from, to).components(separatedBy: "\n")
                    if table.count >= 2 {
                        let head = table[0] + "\n" + table[1]
                        for row in table.dropFirst(2) where !row.trimmingCharacters(in: .whitespaces).isEmpty {
                            out.append(Unit(kind: .row(head: head), source: row))
                        }
                        if table.count == 2 { out.append(Unit(kind: .block, source: head)) }
                    }
                } else {
                    let said = slice(from, to)
                    let whole = type == CMARK_NODE_CODE_BLOCK || type == CMARK_NODE_HTML_BLOCK
                    if !said.isEmpty { out.append(Unit(kind: whole ? .whole : .block, source: said)) }
                }
                node = cmark_node_next(here)
            }
            return out
        } ?? (text.isEmpty ? [] : [Unit(kind: .block, source: text)])
    }

    /// The text parsed as `Markdown.html` parses it, read by `body` while the parse lasts.
    private static func parsed<T>(_ text: String, _ body: (UnsafeMutablePointer<cmark_node>) -> T) -> T? {
        cmark_gfm_core_extensions_ensure_registered()
        guard let parser = cmark_parser_new(CMARK_OPT_DEFAULT) else { return nil }
        defer { cmark_parser_free(parser) }
        for name in Markdown.extensions {
            if let found = cmark_find_syntax_extension(name) { cmark_parser_attach_syntax_extension(parser, found) }
        }
        let bytes = Array(text.utf8)
        bytes.withUnsafeBufferPointer { buffer in
            buffer.baseAddress?.withMemoryRebound(to: CChar.self, capacity: buffer.count) {
                cmark_parser_feed(parser, $0, buffer.count)
            }
        }
        guard let document = cmark_parser_finish(parser) else { return nil }
        defer { cmark_node_free(document) }
        return body(document)
    }

    // MARK: - Pairing

    /// What became of a unit: the same, changed (before and now), taken out, put in.
    enum Step: Equatable {
        case same(Unit)
        case changed(Unit, Unit)
        case removed(Unit)
        case added(Unit)

        var unit: Unit {
            switch self {
            case .same(let unit), .removed(let unit), .added(let unit), .changed(_, let unit): unit
            }
        }

        /// Whether it is a place that changed.
        var changes: Bool {
            if case .same = self { return false }
            return true
        }
    }

    /// How alike two units must be, by the letters of the words they share, to be read as one changed rather
    /// than one taken out and another put in.
    static let alike = 0.34

    /// The units before and now in order: those written alike kept as they are (the longest run of them),
    /// and between two kept, the rest paired by how alike their words are — the one before and the one now
    /// read as one changed where they are alike enough, or where each side has only one.
    static func align(_ before: [Unit], _ now: [Unit]) -> [Step] {
        let kept = common(before.map(\.source), now.map(\.source)) { $0 == $1 }
        var out: [Step] = []
        var (b, n) = (0, 0)
        for (i, j) in kept + [(before.count, now.count)] {
            out += pair(Array(before[b..<i]), Array(now[n..<j]))
            if i < before.count, j < now.count { out.append(.same(now[j])) }
            (b, n) = (i + 1, j + 1)
        }
        return out
    }

    /// The most units on a side between two kept that are paired by how alike their words are: past it, by their
    /// order — that is the pairs of them times the words of each, and hundreds of paragraphs changed held the
    /// window for seconds.
    static let pairedByWordsAtMost = 100

    /// The units between two kept, paired: the most alike pairs, in order.
    private static func pair(_ before: [Unit], _ now: [Unit]) -> [Step] {
        if before.isEmpty { return now.map(Step.added) }
        if now.isEmpty { return before.map(Step.removed) }
        if before.count == 1, now.count == 1, before[0].pairs(with: now[0]) { return [.changed(before[0], now[0])] }
        if before.count > pairedByWordsAtMost || now.count > pairedByWordsAtMost {
            var out: [Step] = []
            for k in 0..<max(before.count, now.count) {
                switch (k < before.count ? before[k] : nil, k < now.count ? now[k] : nil) {
                case let (was?, unit?) where was.pairs(with: unit): out.append(.changed(was, unit))
                case let (was?, unit?): out += [.removed(was), .added(unit)]
                case let (was?, nil): out.append(.removed(was))
                case let (nil, unit?): out.append(.added(unit))
                case (nil, nil): break
                }
            }
            return out
        }
        let wordsBefore = before.map { words(plain($0.source)) }, wordsNow = now.map { words(plain($0.source)) }
        // Weighed by their letters: a language written without spaces cuts short words of a letter or two
        // (を, に, い), which two unlike sentences share as often as not.
        func score(_ i: Int, _ j: Int) -> Double {
            guard before[i].pairs(with: now[j]) else { return 0 }
            let a = wordsBefore[i], b = wordsNow[j]
            let letters = a.reduce(0) { $0 + $1.count } + b.reduce(0) { $0 + $1.count }
            guard letters > 0 else { return 0 }
            let same = common(a, b) { $0 == $1 }.reduce(0) { $0 + a[$1.0].count }
            let alike = Double(2 * same) / Double(letters)
            return alike >= Self.alike ? alike : 0
        }
        // The best pairing in order: each cell the most alikeness of what is left.
        let rows = before.count, cols = now.count
        var best = Array(repeating: Array(repeating: 0.0, count: cols + 1), count: rows + 1)
        for i in stride(from: rows - 1, through: 0, by: -1) {
            for j in stride(from: cols - 1, through: 0, by: -1) {
                let paired = score(i, j)
                best[i][j] = max(best[i + 1][j], best[i][j + 1], paired > 0 ? paired + best[i + 1][j + 1] : 0)
            }
        }
        var out: [Step] = []
        var (i, j) = (0, 0)
        var removed: [Step] = [], added: [Step] = []
        func flush() { out += removed + added; removed = []; added = [] }
        while i < rows || j < cols {
            if i < rows, j < cols, score(i, j) > 0, best[i][j] == score(i, j) + best[i + 1][j + 1] {
                flush()
                out.append(.changed(before[i], now[j]))
                (i, j) = (i + 1, j + 1)
            } else if i < rows, j == cols || best[i][j] == best[i + 1][j] {
                removed.append(.removed(before[i]))
                i += 1
            } else {
                added.append(.added(now[j]))
                j += 1
            }
        }
        flush()
        return out
    }

    /// The pairs of places where `a` and `b` hold alike, the longest run of them in order.
    static func common<T>(_ a: [T], _ b: [T], _ same: (T, T) -> Bool) -> [(Int, Int)] {
        let rows = a.count, cols = b.count
        guard rows > 0, cols > 0 else { return [] }
        var length = Array(repeating: Array(repeating: 0, count: cols + 1), count: rows + 1)
        for i in stride(from: rows - 1, through: 0, by: -1) {
            for j in stride(from: cols - 1, through: 0, by: -1) {
                length[i][j] = same(a[i], b[j]) ? length[i + 1][j + 1] + 1 : max(length[i + 1][j], length[i][j + 1])
            }
        }
        var out: [(Int, Int)] = []
        var (i, j) = (0, 0)
        while i < rows, j < cols {
            if same(a[i], b[j]) {
                out.append((i, j))
                (i, j) = (i + 1, j + 1)
            } else if length[i + 1][j] >= length[i][j + 1] {
                i += 1
            } else {
                j += 1
            }
        }
        return out
    }

    // MARK: - Drawing

    /// The steps as HTML: a block in a box of its own for what changed, was taken out or put in; a run of
    /// list items in one list and a run of table rows in one table, each item and row marked.
    static func draw(_ steps: [Step], render: (String) -> String, anchor: String? = nil) -> String {
        var out = ""
        var index = 0
        var anchor = anchor
        /// What is drawn next, the anchor put just before it when it is the first place that changed: a mark
        /// of no size, which the page's lighting takes to the block after it.
        func put(_ html: String, changes: Bool) {
            if changes, let given = anchor {
                out += "<div class=\"cmp-at\" data-cmp=\"\(attribute(given))\"></div>"
                anchor = nil
            }
            out += html
        }
        while index < steps.count {
            let kind = steps[index].unit.kind
            switch kind {
            case .item(let ordered, let start):
                var items = ""
                var changes = false
                while index < steps.count, case .item(ordered, _) = steps[index].unit.kind {
                    items += item(steps[index], render: render)
                    changes = changes || steps[index].changes
                    index += 1
                }
                put(ordered ? (start == 1 ? "<ol>" : "<ol start=\"\(start)\">") + items + "</ol>\n" : "<ul>" + items + "</ul>\n",
                    changes: changes)
            case .row(let head):
                var rows = ""
                var changes = false
                while index < steps.count, case .row(head) = steps[index].unit.kind {
                    rows += row(steps[index], head: head, render: render)
                    changes = changes || steps[index].changes
                    index += 1
                }
                put("<table>" + tableHead(head, render: render) + "<tbody>" + rows + "</tbody></table>\n", changes: changes)
            case .block, .whole:
                put(block(steps[index], render: render), changes: steps[index].changes)
                index += 1
            }
        }
        return out
    }

    private static func block(_ step: Step, render: (String) -> String) -> String {
        func boxed(_ name: String, _ html: String) -> String { "<div class=\"\(name)\">\(trimmed(html))</div>\n" }
        switch step {
        case .same(let unit): return render(unit.source)
        case .added(let unit): return boxed("cmp-add", render(unit.source))
        case .removed(let unit): return boxed("cmp-del", render(unit.source))
        case .changed(let was, let now):
            let (before, after) = (render(was.source), render(now.source))
            if now.kind == .whole { return boxed("cmp-was", before) + boxed("cmp-now", after) }
            let (markedBefore, markedAfter) = marked(before, after)
            return boxed("cmp-was", markedBefore) + boxed("cmp-now", markedAfter)
        }
    }

    private static func item(_ step: Step, render: (String) -> String) -> String {
        func inner(_ unit: Unit) -> String { cut(render(unit.source), "<li", "</li>") ?? "<li></li>" }
        switch step {
        case .same(let unit): return inner(unit)
        case .added(let unit): return classed(inner(unit), "cmp-add")
        case .removed(let unit): return classed(inner(unit), "cmp-del")
        case .changed(let was, let now):
            let (before, after) = marked(inner(was), inner(now))
            return classed(before, "cmp-was") + classed(after, "cmp-now")
        }
    }

    private static func row(_ step: Step, head: String, render: (String) -> String) -> String {
        func inner(_ unit: Unit) -> String {
            let html = render(head + "\n" + unit.source)
            guard let body = html.range(of: "<tbody>") else { return "<tr></tr>" }
            return cut(String(html[body.upperBound...]), "<tr", "</tr>") ?? "<tr></tr>"
        }
        switch step {
        case .same(let unit): return inner(unit)
        case .added(let unit): return classed(inner(unit), "cmp-add")
        case .removed(let unit): return classed(inner(unit), "cmp-del")
        case .changed(let was, let now):
            let (before, after) = marked(inner(was), inner(now))
            return classed(before, "cmp-was") + classed(after, "cmp-now")
        }
    }

    private static func tableHead(_ head: String, render: (String) -> String) -> String {
        cut(render(head), "<thead", "</thead>") ?? ""
    }

    /// From the first `open` to the last `close` in `html`, both kept.
    private static func cut(_ html: String, _ open: String, _ close: String) -> String? {
        guard let start = html.range(of: open), let end = html.range(of: close, options: .backwards),
              start.lowerBound < end.upperBound else { return nil }
        return String(html[start.lowerBound..<end.upperBound])
    }

    /// The element's opening tag with the class put in.
    private static func classed(_ html: String, _ name: String) -> String {
        guard let end = html.firstIndex(of: ">") else { return html }
        let tag = String(html[..<end])
        if tag.hasSuffix("/") { return html }
        return tag + " class=\"\(name)\"" + String(html[end...])
    }

    private static func trimmed(_ html: String) -> String {
        html.trimmingCharacters(in: .newlines)
    }

    // MARK: - Words

    /// A text's words as the system reads them, a language's own way (Japanese a word at a time).
    static func words(_ text: String) -> [String] {
        pieces(text).filter(\.word).map(\.text)
    }

    /// A text cut into its words and what lies between them, in order.
    private static func pieces(_ text: String) -> [(text: String, word: Bool)] {
        let ns = text as NSString
        var out: [(String, Bool)] = []
        var last = 0
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: .byWords) { _, range, _, _ in
            if range.location > last { out.append((ns.substring(with: NSRange(location: last, length: range.location - last)), false)) }
            out.append((ns.substring(with: range), true))
            last = range.location + range.length
        }
        if last < ns.length { out.append((ns.substring(from: last), false)) }
        return out
    }

    /// What a block says, without its marks: the words compared to pair blocks.
    private static func plain(_ markdown: String) -> String {
        text(Markdown.html(markdown))
    }

    /// The text of an HTML fragment, its tags left out and its characters read back.
    private static func text(_ html: String) -> String {
        fragments(html).filter { !$0.tag }.map { decoded($0.text) }.joined()
    }

    /// An HTML fragment cut into its tags and the text between them.
    private static func fragments(_ html: String) -> [(text: String, tag: Bool)] {
        var out: [(String, Bool)] = []
        var current = ""
        var inTag = false
        for character in html {
            if character == "<", !inTag {
                if !current.isEmpty { out.append((current, false)) }
                current = "<"
                inTag = true
            } else if character == ">", inTag {
                current.append(">")
                out.append((current, true))
                current = ""
                inTag = false
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty { out.append((current, inTag)) }
        return out
    }

    private static func decoded(_ text: String) -> String {
        guard text.contains("&") else { return text }
        return text.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// A value put in an attribute between double quotes.
    private static func attribute(_ text: String) -> String {
        escaped(text).replacingOccurrences(of: "'", with: "&#39;")
    }

    /// Two HTML fragments with the words one has and the other has not marked (`mark.cmp-word`): in their
    /// text alone, never in a tag or its attributes, words next to one another marked as one.
    static func marked(_ before: String, _ now: String) -> (String, String) {
        let a = Words(before), b = Words(now)
        let kept = common(a.words, b.words) { $0 == $1 }
        return (a.marked(except: Set(kept.map(\.0))), b.marked(except: Set(kept.map(\.1))))
    }

    /// An HTML fragment's words, numbered through its text, to be marked where they were not kept.
    private struct Words {
        /// Each fragment: a tag as it is, or text as its pieces, each word numbered.
        var parts: [Part] = []
        var words: [String] = []

        enum Part {
            case tag(String)
            case text([(text: String, word: Int?)])
        }

        init(_ html: String) {
            for fragment in TextCompare.fragments(html) {
                if fragment.tag {
                    parts.append(.tag(fragment.text))
                    continue
                }
                var pieces: [(String, Int?)] = []
                for piece in TextCompare.pieces(TextCompare.decoded(fragment.text)) {
                    if piece.word {
                        pieces.append((piece.text, words.count))
                        words.append(piece.text)
                    } else {
                        pieces.append((piece.text, nil))
                    }
                }
                parts.append(.text(pieces))
            }
        }

        /// The fragment again, the words not in `kept` marked: those next to one another — nothing but space
        /// between them — under one mark.
        func marked(except kept: Set<Int>) -> String {
            var out = ""
            for part in parts {
                switch part {
                case .tag(let tag):
                    out += tag
                case .text(let pieces):
                    var open = false
                    var held = ""
                    for piece in pieces {
                        if let number = piece.word {
                            let marks = !kept.contains(number)
                            if marks {
                                if !open { out += "<mark class=\"cmp-word\">"; open = true }
                                out += held + TextCompare.escaped(piece.text)
                            } else {
                                if open { out += "</mark>"; open = false }
                                out += held + TextCompare.escaped(piece.text)
                            }
                            held = ""
                        } else if open, piece.text.allSatisfy(\.isWhitespace) {
                            held += TextCompare.escaped(piece.text)
                        } else {
                            if open { out += "</mark>"; open = false }
                            out += held + TextCompare.escaped(piece.text)
                            held = ""
                        }
                    }
                    if open { out += "</mark>" }
                    out += held
                }
            }
            return out
        }
    }
}
