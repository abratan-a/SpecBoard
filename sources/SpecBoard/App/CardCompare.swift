import Foundation

/// A card the branch changed, compared with what it was when the branch copied it
/// (`specboard://SpecBoard/Docs/Design:UI` §5「カードを比べる形」): what each card editor and the property panel put on
/// it, worked out from the two versions and what the core says changed between them (`ComparePart`).
enum CardCompare {

    /// What the card is compared with: main as the branch copied it, or main before a merge looked at.
    enum Against: Equatable { case copied, main }

    /// The card compared: as it is, as it was, what changed, and the places the arrows go to in order.
    struct Compared: Equatable {
        var card: SchemaNode
        var base: SchemaNode
        var parts: [ComparePart]
        var mainChanged: Bool
        var against: Against
        var counts: Counts
        var stops: [Stop]

        /// What the band says it is compared with.
        var band: String {
            against == .copied ? L10n[.CardEditor.compareBandCopied] : L10n[.CardEditor.compareBandMain]
        }

        /// Where the arrows are, from 1: `1 / 7`.
        func position(_ stop: Int) -> String {
            guard !stops.isEmpty else { return "" }
            return "\(min(max(stop, 0), stops.count - 1) + 1) / \(stops.count)"
        }
    }

    /// How many places were added, changed and removed, the lines apart.
    struct Counts: Equatable {
        var added = 0, changed = 0, removed = 0
        var linesAdded = 0, linesChanged = 0, linesRemoved = 0

        /// `+1 ~2 −1`, what is none left out.
        var said: String { Self.said(added, changed, removed) }
        /// `線 +1 −1`; nil when no line changed.
        var lines: String? {
            linesAdded + linesChanged + linesRemoved == 0
                ? nil : L10n[.CardEditor.compareLines] + " " + Self.said(linesAdded, linesChanged, linesRemoved)
        }

        private static func said(_ added: Int, _ changed: Int, _ removed: Int) -> String {
            [("+", added), ("~", changed), ("−", removed)].filter { $0.1 > 0 }.map { "\($0.0)\($0.1)" }
                .joined(separator: " ")
        }
    }

    /// A place the arrows go to: what changed there, and where it is drawn (`row:<path>`, `gone:<path>` for a row
    /// taken out, `field:<name>`, `line:<id>`, `key:<key>`).
    struct Stop: Equatable {
        var anchor: String
        var part: ComparePart
    }

    /// A field of an entity or a value as the editor draws it compared: as it is (or was, taken out), what
    /// changed, the type it had and the badges it took on or let go.
    struct FieldLine: Equatable, Identifiable {
        var path: String
        var depth: Int
        var field: FieldNode
        var change: ComparePart.Change?
        var oldType: String? = nil
        var addedBadges: [String] = []
        var removedBadges: [String] = []

        /// Where it is drawn: one taken out apart from one made again under its name.
        var anchor: String { CardCompare.rowAnchor(path, change) }
        var id: String { anchor }
    }

    /// A data card's value that changed, and what it was.
    struct ValueMark: Equatable {
        var change: ComparePart.Change
        var was: String?
    }

    /// A page side by side: its heading and its text.
    struct Side: Equatable {
        var title: String
        var text: String
    }

    /// A value the property panel shows changed, and what it was.
    struct Shown: Equatable {
        var change: ComparePart.Change
        var was: String
    }

    /// The card's lines as the panel splits them: those added, by id, and those taken out, as they were.
    struct Lines: Equatable {
        var added: [String] = []
        var removed: [Connection] = []
    }

    /// A place of a card whose editor marks nothing, listed in the panel: + ~ −, its name, what it was and is.
    struct ChangeItem: Equatable, Identifiable {
        var sign: String
        var name: String
        var was: String?
        var now: String?
        var stop: Int

        var id: Int { stop }
    }

    // MARK: - Made

    /// The table a stackdoc's versions are the rows of, as the core names it.
    static let versionRows = "versions"

    /// Where a row is drawn: `gone:` for one taken out, which may share its path with one made again.
    static func rowAnchor(_ path: String, _ change: ComparePart.Change?) -> String {
        (change == .remove ? "gone:" : "row:") + path
    }

    /// Where the editor draws a place the arrows go to: a line at the row it leaves, which a line taken out
    /// with its row leaves where that row was; nil for a line from the card itself, which only the panel shows.
    /// Every other place is drawn where it is.
    static func place(_ anchor: String, in compared: Compared) -> String? {
        guard anchor.hasPrefix("line:") else { return anchor }
        let id = String(anchor.dropFirst(5))
        let removed = compared.parts.contains { $0.line == id && $0.change == .remove }
        let line = (removed ? compared.base : compared.card).connections.first { $0.id == id }
        guard let from = line?.from, !from.isEmpty else { return nil }
        let rowGone = removed && compared.parts.contains { $0.rows != nil && $0.change == .remove && $0.path == from }
        return rowAnchor(from, rowGone ? .remove : nil)
    }

    /// The card compared, from what the core read of it (`card_compare`); nil where nothing is compared — a card
    /// made, or not changed.
    static func make(_ card: SchemaNode, _ read: CardComparison, against: Against, in detail: ProjectDetail?) -> Compared? {
        guard read.changed, let base = read.base else { return nil }
        var compared = Compared(card: card, base: base, parts: read.parts, mainChanged: read.mainChanged,
                                against: against, counts: counts(read.parts), stops: [])
        compared.stops = stops(compared, detail)
        return compared
    }

    /// How many places changed, as the button counts them: each part one, a data card's values one each.
    static func count(_ parts: [ComparePart]) -> Int {
        parts.reduce(0) { $0 + max($1.data?.count ?? 1, 1) }
    }

    private static func counts(_ parts: [ComparePart]) -> Counts {
        var counts = Counts()
        for part in parts {
            if part.line != nil {
                switch part.change {
                case .add: counts.linesAdded += 1
                case .change: counts.linesChanged += 1
                case .remove: counts.linesRemoved += 1
                }
                continue
            }
            for change in part.data.map({ $0.map(\.change) }) ?? [part.change] {
                switch change {
                case .add: counts.added += 1
                case .change: counts.changed += 1
                case .remove: counts.removed += 1
                }
            }
        }
        return counts
    }

    /// The places in the order they are drawn: the head, the rows as they stand (what was taken out where it
    /// was), a data card's values, the lines (those taken out after those that stay).
    private static func stops(_ compared: Compared, _ detail: ProjectDetail?) -> [Stop] {
        let parts = compared.parts
        var head: [Stop] = []
        var rows: [Stop] = []
        for part in parts where part.line == nil {
            if let values = part.data, part.field == "data", !values.isEmpty {
                for value in values {
                    var one = part
                    one.change = value.change
                    one.path = value.path
                    rows.append(Stop(anchor: "row:\(value.path)", part: one))
                }
            } else if part.rows != nil, let path = part.path {
                rows.append(Stop(anchor: rowAnchor(path, part.change), part: part))
            } else if let field = part.field {
                head.append(Stop(anchor: "field:\(field)", part: part))
            } else if let key = part.key {
                head.append(Stop(anchor: "key:\(key)", part: part))
            }
        }
        let order = rowOrder(compared, detail)
        let place = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        rows = rows.enumerated().sorted { a, b in
            let (x, y) = (place[a.element.anchor] ?? Int.max, place[b.element.anchor] ?? Int.max)
            return x == y ? a.offset < b.offset : x < y
        }.map(\.element)
        let lineParts = parts.filter { $0.line != nil }
        let staying = compared.card.connections.compactMap { line in lineParts.first { $0.line == line.id && $0.change != .remove } }
        let gone = compared.base.connections.compactMap { line in lineParts.first { $0.line == line.id && $0.change == .remove } }
        let rest = lineParts.filter { part in !staying.contains(part) && !gone.contains(part) }
        let lines = (staying + gone + rest).map { Stop(anchor: "line:\($0.line ?? "")", part: $0) }
        return head + rows + lines
    }

    /// The rows' anchors in the order the editor draws them compared.
    private static func rowOrder(_ compared: Compared, _ detail: ProjectDetail?) -> [String] {
        switch compared.card.kind {
        case .structdoc, .spec:
            guard let (now, was) = documents(compared, detail, refs: nil) else { return [] }
            return merged(compared, now: RowMarks.parse(now)?.blocks ?? [], was: RowMarks.parse(was)?.blocks ?? [])
                .map { rowAnchor($0.block.mark.row, $0.change) }
        case .stackdoc:
            // The versions as they stand, those taken out after them.
            let now = compared.card.versions.map(\.name)
            return now.map { "row:\($0)" }
                + compared.base.versions.map(\.name).filter { !now.contains($0) }.map { "gone:\($0)" }
        case .instance:
            return valueOrder(compared, detail).map { "row:\($0)" }
        default:
            return fieldLines(compared).map(\.anchor)
        }
    }

    // MARK: - The button and the band

    /// The words of the button with how many places changed: `± 変更 4`.
    static func buttonTitle(_ count: Int) -> String { L10n[.CardEditor.compareButton(count)] }

    /// What the band says under it when main changed the card too.
    static var mainChangedWords: String { L10n[.CardEditor.compareMainChanged] }

    // MARK: - Documents

    /// How many compared pages have been made: what a test counts, as a page is made on the main thread.
    nonisolated(unsafe) static var pagesMade = 0

    /// The page a document's card editor draws compared; nil for a card that is not drawn as a document.
    static func page(_ compared: Compared, in detail: ProjectDetail, refs: MarkdownRefs? = nil,
                     size: CGFloat = 13, version: String? = nil) -> String? {
        pagesMade += 1
        let card = compared.card
        switch card.kind {
        case .structdoc, .spec:
            guard let (now, was) = documents(compared, detail, refs: refs) else { return nil }
            return rowsPage(compared, now: now, was: was, size: size)
        case .stackdoc:
            // The version shown: the one open, or the one the arrows went to; one taken out, as main has it.
            guard let name = version ?? card.openVersion?.name else { return nil }
            let now = card.versions.first { $0.name == name }
            let before = compared.base.versions.first { $0.name == name }
            guard now != nil || before != nil else { return nil }
            let anchor = compared.stops.first { $0.part.rows == versionRows && $0.part.path == name }?.anchor
                ?? rowAnchor(name, now == nil ? .remove : nil)
            let resolve = { (text: String) in refs?.resolve(text) ?? text }
            return MarkdownPage.compared(TextCompare.body(resolve(before?.page ?? ""), resolve(now?.page ?? ""),
                                                          anchor: anchor), size: size)
        default:
            guard isNote(card) else { return nil }
            let resolve = { (text: String) in refs?.resolve(text) ?? text }
            return MarkdownPage.compared(TextCompare.body(resolve(compared.base.body), resolve(card.body),
                                                          anchor: "field:body"), size: size)
        }
    }

    /// Whether the card is drawn as a note's body is.
    private static func isNote(_ card: SchemaNode) -> Bool {
        switch card.kind {
        case .note, .freedoc, .task: true
        case .custom: card.kindDef?.opensAsNote == true
        default: false
        }
    }

    /// A structdoc's or a spec's text with its rows marked, now and before, written out as its card editor reads it.
    private static func documents(_ compared: Compared, _ detail: ProjectDetail?,
                                  refs: MarkdownRefs?) -> (now: String, was: String)? {
        let resolve = { (text: String) in refs?.resolve(text) ?? text }
        switch compared.card.kind {
        case .structdoc:
            // The rows that draw other cards are drawn from the project as it is; the base's rows say what it
            // held then.
            guard let detail else { return nil }
            return (resolve(FormatDocEditor.document(compared.card, in: detail)),
                    resolve(FormatDocEditor.document(compared.base, in: detail)))
        case .spec:
            return (resolve(SpecDocument.markdown(compared.card)), resolve(SpecDocument.markdown(compared.base)))
        default:
            return nil
        }
    }

    /// A row's block in the page compared: as it reads now (or did, taken out), what became of it, and what it
    /// read before.
    private struct MergedBlock {
        var block: RowMarks.Block
        var change: ComparePart.Change?
        var was: RowMarks.Block?
    }

    /// The rows now with those taken out put back where they were: after the row that was before them, past
    /// the rows inside it.
    private static func merged(_ compared: Compared, now: [RowMarks.Block], was: [RowMarks.Block]) -> [MergedBlock] {
        // What became of the rows now, and the paths of those taken out: a row made again under the name of one
        // taken out is both.
        var change: [String: ComparePart.Change] = [:]
        var gone: Set<String> = []
        var renamed: [String: String] = [:]
        for part in compared.parts where part.rows != nil {
            guard let path = part.path else { continue }
            if part.change == .remove {
                gone.insert(path)
            } else {
                change[path] = part.change
                if let before = part.was { renamed[before] = path }
            }
        }
        let nowRows = Set(now.map(\.mark.row))
        func stays(_ row: String) -> String? {
            if let to = renamed[row] { return to }
            return nowRows.contains(row) && !gone.contains(row) ? row : nil
        }
        let wasByNow = Dictionary(was.compactMap { block in stays(block.mark.row).map { ($0, block) } },
                                  uniquingKeysWith: { first, _ in first })
        var out = now.map { MergedBlock(block: $0, change: change[$0.mark.row], was: wasByNow[$0.mark.row]) }
        var after = -1
        for block in was {
            if let row = stays(block.mark.row),
               let at = out.firstIndex(where: { $0.block.mark.row == row && $0.change != .remove }) {
                after = at
                continue
            }
            var at = after + 1
            while at < out.count, out[at].block.mark.depth > block.mark.depth, out[at].change != .remove { at += 1 }
            out.insert(MergedBlock(block: block, change: .remove, was: block), at: at)
            after = at
        }
        return out
    }

    /// A structdoc's or a spec's page compared: each row's block marked by what became of it, a row taken out
    /// where it was, the text of a row changed compared block by block (`TextCompare`).
    private static func rowsPage(_ compared: Compared, now: String, was: String, size: CGFloat) -> String {
        guard let marked = RowMarks.parse(now) else {
            return MarkdownPage.compared(TextCompare.body(RowMarks.plain(was), now), size: size)
        }
        let before = RowMarks.parse(was)
        let blocks = merged(compared, now: marked.blocks, was: before?.blocks ?? [])
        var drawn: [String: String] = [:]
        func key(_ name: String) -> String { "\u{1F}\(name)" }
        let headKey = key("head")
        let headAnchor = compared.stops.first { $0.anchor.hasPrefix("field:") || $0.anchor.hasPrefix("key:") }?.anchor
        if let wasHead = before?.head, wasHead != marked.head {
            drawn[headKey] = TextCompare.body(wasHead, marked.head, anchor: headAnchor)
        } else {
            drawn[headKey] = Markdown.html(marked.head)
        }
        var shown: [RowMarks.Block] = []
        var changes: [String: ComparePart.Change] = [:]
        for (index, merged) in blocks.enumerated() {
            let name = key("\(index)")
            switch merged.change {
            case .change?:
                if let was = merged.was, was.markdown != merged.block.markdown {
                    drawn[name] = TextCompare.body(was.markdown, merged.block.markdown)
                } else {
                    drawn[name] = Markdown.html(merged.block.markdown)
                }
            default:
                drawn[name] = Markdown.html(merged.block.markdown)
            }
            // By the block's own name: a row taken out and one made again under its name are two blocks of one path.
            if let change = merged.change { changes[name] = change }
            shown.append(RowMarks.Block(mark: merged.block.mark, markdown: name))
        }
        let page = RowMarks.Marked(head: marked.head.isEmpty ? "" : headKey, blocks: shown)
        let body = RowMarks.html(page, render: { drawn[$0] ?? Markdown.html($0) }) { block in
            guard let change = changes[block.markdown] else { return nil }
            let (name, sign) = switch change {
            case .add: ("cmp-add", "+")
            case .change: ("cmp-chg", "~")
            case .remove: ("cmp-del", "−")
            }
            let anchor = RowMarks.attribute(rowAnchor(block.mark.row, change))
            return RowMarks.Decoration(classes: name, attributes: "data-cmp=\"\(anchor)\"",
                                       lead: "<span class=\"cmp-sign\" aria-hidden=\"true\">\(sign)</span>")
        }
        return MarkdownPage.compared(body, size: size, marked: page)
    }

    // MARK: - Fields

    /// The fields as the editor draws them compared, what was taken out where it was.
    static func fieldLines(_ compared: Compared) -> [FieldLine] {
        let now = flattened(compared.card.fields), was = flattened(compared.base.fields)
        // A field keeps its id in a branch's copy; matched by path where the two share none.
        let byId = !Set(was.map(\.field.id)).isDisjoint(with: now.map(\.field.id))
        func key(_ row: (path: String, depth: Int, field: FieldNode)) -> String { byId ? row.field.id : row.path }
        // What became of the fields now; those taken out are put back below, apart from one made again under its name.
        var change: [String: ComparePart.Change] = [:]
        for part in compared.parts where part.rows == "fields" && part.change != .remove {
            if let path = part.path { change[path] = part.change }
        }
        let before = Dictionary(was.map { (key($0), $0.field) }, uniquingKeysWith: { first, _ in first })
        var lines: [FieldLine] = now.map { row in
            var line = FieldLine(path: row.path, depth: row.depth, field: row.field, change: change[row.path])
            if line.change == .change, let old = before[key(row)] {
                let (then, is_) = (typeWord(old), typeWord(row.field))
                if then != is_ { line.oldType = then }
                let (had, has) = (badges(old), badges(row.field))
                line.addedBadges = has.filter { !had.contains($0) }
                line.removedBadges = had.filter { !has.contains($0) }
            }
            return line
        }
        let staying = Set(now.map(key))
        var after = -1
        for row in was {
            if staying.contains(key(row)),
               let at = lines.firstIndex(where: { $0.change != .remove && (byId ? $0.field.id == row.field.id : $0.path == row.path) }) {
                after = at
                continue
            }
            var at = after + 1
            while at < lines.count, lines[at].depth > row.depth, lines[at].change != .remove { at += 1 }
            lines.insert(FieldLine(path: row.path, depth: row.depth, field: row.field, change: .remove), at: at)
            after = at
        }
        return lines
    }

    /// Every field down the tree with its path in the card and its depth.
    private static func flattened(_ fields: [FieldNode]) -> [(path: String, depth: Int, field: FieldNode)] {
        var out: [(path: String, depth: Int, field: FieldNode)] = []
        func walk(_ list: [FieldNode], _ depth: Int, _ trail: String) {
            for field in list {
                let path = trail.isEmpty ? PathText.quote(field.name) : PathText.member(trail, field.name)
                out.append((path, depth, field))
                walk(field.children, depth + 1, path)
            }
        }
        walk(fields, 0, "")
        return out
    }

    /// A field's type as its row says it.
    static func typeWord(_ field: FieldNode) -> String { field.type.rawValue + (field.isArray ? "[]" : "") }

    /// The badges a field's row shows besides its type (`FieldRow`), by their words.
    static func badges(_ field: FieldNode) -> [String] {
        var out: [String] = []
        if field.isPk { out.append(BuiltinWords.recordField("primaryKey")) }
        if field.isUnique { out.append(BuiltinWords.recordField("unique")) }
        if field.isRequired { out.append(BuiltinWords.recordField("required")) }
        if field.isNullable { out.append(BuiltinWords.recordField("nullable")) }
        if let value = field.constValue, !value.isNull { out.append("= \(value.display)") }
        out += FieldRow.constraintBadges(field)
        if !field.rules.isEmpty { out.append("\(BuiltinWords.recordField("rules")) \(field.rules.count)") }
        if !field.variants.isEmpty { out.append(field.variants.joined(separator: ",")) }
        if let also = field.also, !also.isEmpty { out.append("\(BuiltinWords.recordField("also")): \(also.joined(separator: ","))") }
        return out
    }

    /// The description before and now, when it changed.
    static func description(_ compared: Compared) -> (was: String, now: String)? {
        compared.base.description == compared.card.description ? nil : (compared.base.description, compared.card.description)
    }

    // MARK: - Data

    /// A data card's values that changed, by their rows' paths.
    static func values(_ compared: Compared) -> [String: ValueMark] {
        let was = dataValues(compared.base.data)
        var out: [String: ValueMark] = [:]
        for part in compared.parts where part.field == "data" {
            for value in part.data ?? [] {
                out[value.path] = ValueMark(change: value.change, was: value.change == .add ? nil : was[value.path]?.display)
            }
        }
        return out
    }

    /// Every value of a data card's data by its path, as its editor's rows name them: `qty`, `ship.zip`, `tags[1]`.
    private static func dataValues(_ data: JSONValue?) -> [String: JSONValue] {
        var out: [String: JSONValue] = [:]
        func walk(_ value: JSONValue, _ path: String) {
            if !path.isEmpty { out[path] = value }
            switch value {
            case .object(let fields):
                for (name, held) in fields {
                    walk(held, path.isEmpty ? PathText.quote(name) : PathText.member(path, name))
                }
            case .array(let items):
                for (index, item) in items.enumerated() { walk(item, "\(path)[\(index)]") }
            default:
                break
            }
        }
        if let data { walk(data, "") }
        return out
    }

    /// The paths of a data card's values that changed in the order its editor draws them: its shape's fields as
    /// they stand, each followed by what changed inside it by path (`InstanceEditor`); without a shape, its values'.
    private static func valueOrder(_ compared: Compared, _ detail: ProjectDetail?) -> [String] {
        guard let shape = compared.card.instanceOf.flatMap({ detail?.directory.schema(id: $0) }) else {
            return dataPaths(compared.card.data)
        }
        let changed = compared.parts.flatMap { $0.data?.map(\.path) ?? [] }
        return shape.fields.flatMap { field in
            let key = PathText.quote(field.name)
            return [key] + changed.filter { $0.hasPrefix(key + ".") || $0.hasPrefix(key + "[") }.sorted()
        }
    }

    /// A data card's values' paths, its objects' keys in order.
    private static func dataPaths(_ data: JSONValue?) -> [String] {
        var out: [String] = []
        func walk(_ value: JSONValue, _ path: String) {
            if !path.isEmpty { out.append(path) }
            switch value {
            case .object(let fields):
                for (name, held) in fields.sorted(by: { $0.key < $1.key }) {
                    walk(held, path.isEmpty ? PathText.quote(name) : PathText.member(path, name))
                }
            case .array(let items):
                for (index, item) in items.enumerated() { walk(item, "\(path)[\(index)]") }
            default:
                break
            }
        }
        if let data { walk(data, "") }
        return out
    }

    // MARK: - Pages

    /// A page's text before and now, side by side.
    static func sides(_ compared: Compared) -> [Side] {
        func page(_ card: SchemaNode) -> String { card.facePage == nil ? card.body : card.facePageText }
        return [Side(title: "main", text: page(compared.base)),
                Side(title: compared.against == .copied ? L10n[.CardEditor.compareSideBranch] : L10n[.CardEditor.compareSideMerged],
                     text: page(compared.card))]
    }

    // MARK: - The property panel

    /// The card's values in the property panel that changed, by the panel's row (`panelRow`): where the card is
    /// said as main had it in its path's row.
    static func properties(_ compared: Compared, in detail: ProjectDetail? = nil) -> [String: Shown] {
        var out: [String: Shown] = [:]
        for part in compared.parts where part.rows == nil && part.line == nil {
            guard let name = part.field ?? part.key, let row = panelRow(name) else { continue }
            let was = row == placeRow
                ? detail?.directory.full(compared.base) ?? compared.base.name
                : value(compared.base, name) ?? ""
            out[row] = Shown(change: part.change, was: was)
        }
        return out
    }

    /// One value of a list the panel shows in a group of its own (rules, indexes, absent fields, metadata,
    /// a field's variants): what it says, and what became of it.
    struct Entry: Equatable {
        var text: String
        var detail = ""
        var change: ComparePart.Change?
        var was: String?
    }

    /// The values of the card's list `name` as its panel group marks them; nil where it did not change.
    static func entries(_ compared: Compared, _ name: String) -> [Entry]? {
        let now = listed(compared.card, name), was = listed(compared.base, name)
        guard now != was else { return nil }
        return name == "metadata" ? keyed(now, was: was) : marked(now, was: was)
    }

    /// The values of a field's list `name` as its panel group marks them; nil where it did not change (or the
    /// field was made or taken out whole).
    static func fieldEntries(_ compared: Compared, path: String, _ name: String) -> [Entry]? {
        guard let (field, before) = changedField(compared, path: path) else { return nil }
        let now = listed(field, name), was = listed(before, name)
        guard now != was else { return nil }
        return marked(now, was: was)
    }

    /// A rule as the panel writes it: its kind, then its parameters by name.
    static func entry(_ rule: Rule) -> Entry {
        Entry(text: rule.kind, detail: rule.params.sorted { $0.key < $1.key }
            .map { "\($0.key): \($0.value.display)" }.joined(separator: "  "))
    }

    private static func listed(_ card: SchemaNode, _ name: String) -> [Entry] {
        switch name {
        case "rules": card.rules.map(entry)
        case "indexes": card.indexes.map {
            Entry(text: $0.fields.joined(separator: ", "), detail: $0.unique ? BuiltinWords.recordField("unique") : "")
        }
        case "absentFields": card.absentFields.map { Entry(text: $0.name, detail: $0.reason) }
        case "metadata": card.metadata.sorted { $0.key < $1.key }.map { Entry(text: $0.key, detail: $0.value) }
        default: []
        }
    }

    private static func listed(_ field: FieldNode, _ name: String) -> [Entry] {
        switch name {
        case "rules": field.rules.map(entry)
        case "variants": field.variants.map { Entry(text: $0) }
        default: []
        }
    }

    /// A list's values as they stand, each added unless main had it, then main's that are not there, taken out:
    /// a list has no names to pair its values by, so one changed is the old taken out and the new added.
    private static func marked(_ now: [Entry], was: [Entry]) -> [Entry] {
        var left = was
        var out = now.map { entry -> Entry in
            if let at = left.firstIndex(of: entry) {
                left.remove(at: at)
                return entry
            }
            var added = entry
            added.change = .add
            return added
        }
        out += left.map { entry in
            var gone = entry
            gone.change = .remove
            return gone
        }
        return out
    }

    /// Values by their keys: one whose key main had with another value changed, with main's value.
    private static func keyed(_ now: [Entry], was: [Entry]) -> [Entry] {
        let then = Dictionary(was.map { ($0.text, $0.detail) }, uniquingKeysWith: { first, _ in first })
        let keys = Set(now.map(\.text))
        var out = now.map { entry -> Entry in
            var marked = entry
            if let old = then[entry.text] {
                if old != entry.detail {
                    marked.change = .change
                    marked.was = old
                }
            } else {
                marked.change = .add
            }
            return marked
        }
        out += was.filter { !keys.contains($0.text) }.map { entry in
            var gone = entry
            gone.change = .remove
            return gone
        }
        return out
    }

    /// A field the branch changed, as it stands and as main had it (by id, or by the path it had).
    private static func changedField(_ compared: Compared, path: String) -> (FieldNode, FieldNode)? {
        let named = compared.parts.filter { $0.rows == "fields" && $0.path == path }
        guard let part = named.first(where: { $0.change != .remove }) ?? named.first, part.change == .change,
              let field = flattened(compared.card.fields).first(where: { $0.path == path })?.field else { return nil }
        let was = flattened(compared.base.fields)
        guard let before = was.first(where: { $0.field.id == field.id })?.field
            ?? was.first(where: { $0.path == (part.was ?? path) })?.field else { return nil }
        return (field, before)
    }

    /// The panel's row of a value of the card's own, by a place's anchor (`field:label`, `key:section`) or the
    /// value's name; nil where the panel has none — the body and a data card's values, drawn in the editor.
    static func panelRow(_ anchor: String) -> String? {
        let name: Substring
        if anchor.hasPrefix("field:") {
            name = anchor.dropFirst(6)
        } else if anchor.hasPrefix("key:") {
            name = anchor.dropFirst(4)
        } else if anchor.contains(":") {
            return nil
        } else {
            name = Substring(anchor)
        }
        switch name {
        case "section", "in", "order": return placeRow
        case "body", "data", "": return nil
        default: return String(name)
        }
    }

    /// The id the property panel gives a row or group of values, to scroll to it when the band's arrows go there.
    static func panelId(_ row: String) -> String { "compare-panel-\(row)" }

    /// The panel's row of where the card is: moved to another section or container, or elsewhere among its cards.
    private static let placeRow = "path"

    /// A field's values in the property panel that changed, by the panel's row.
    static func fieldProperties(_ compared: Compared, path: String) -> [String: Shown] {
        // A field made again under the name of one taken out is the one made.
        let named = compared.parts.filter { $0.rows == "fields" && $0.path == path }
        guard let part = named.first(where: { $0.change != .remove }) ?? named.first else { return [:] }
        let was = flattened(compared.base.fields)
        switch part.change {
        case .add:
            return ["name": Shown(change: .add, was: "")]
        case .remove:
            return ["name": Shown(change: .remove, was: was.first { $0.path == path }?.field.name ?? path)]
        case .change:
            guard let (field, before) = changedField(compared, path: path) else { return [:] }
            var out: [String: Shown] = [:]
            func check(_ name: String, _ then: String, _ now: String) {
                if then != now { out[name] = Shown(change: .change, was: then) }
            }
            func flag(_ on: Bool) -> String { on ? L10n[.CardEditor.wordYes] : L10n[.CardEditor.wordNo] }
            check("name", before.name, field.name)
            check("label", before.label, field.label)
            check("type", before.type.rawValue, field.type.rawValue)
            check("required", flag(before.isRequired), flag(field.isRequired))
            check("nullable", flag(before.isNullable), flag(field.isNullable))
            check("array", flag(before.isArray), flag(field.isArray))
            check("unique", flag(before.isUnique), flag(field.isUnique))
            check("primaryKey", flag(before.isPk), flag(field.isPk))
            check("description", before.description, field.description)
            check("default", before.defaultValue?.jsonText ?? "", field.defaultValue?.jsonText ?? "")
            check("minimum", before.minimum?.display ?? "", field.minimum?.display ?? "")
            check("maximum", before.maximum?.display ?? "", field.maximum?.display ?? "")
            check("minItems", before.minItems.map(String.init) ?? "", field.minItems.map(String.init) ?? "")
            check("maxItems", before.maxItems.map(String.init) ?? "", field.maxItems.map(String.init) ?? "")
            check("minLength", before.minLength.map(String.init) ?? "", field.minLength.map(String.init) ?? "")
            check("maxLength", before.maxLength.map(String.init) ?? "", field.maxLength.map(String.init) ?? "")
            check("also", (before.also ?? []).joined(separator: ", "), (field.also ?? []).joined(separator: ", "))
            check("const", before.constValue?.display ?? "", field.constValue?.display ?? "")
            return out
        }
    }

    /// The card's lines added and taken out.
    static func lines(_ compared: Compared) -> Lines {
        let parts = compared.parts.filter { $0.line != nil }
        let added = Set(parts.filter { $0.change == .add }.compactMap(\.line))
        let removed = Set(parts.filter { $0.change == .remove }.compactMap(\.line))
        return Lines(added: compared.card.connections.map(\.id).filter(added.contains),
                     removed: compared.base.connections.filter { removed.contains($0.id) })
    }

    /// Whether the card's editor marks nothing and the panel lists what changed: a table, a card of a kind the
    /// project defines (one not read as a note), a flow, an enum and a store.
    static func listsChanges(_ card: SchemaNode) -> Bool {
        switch card.kind {
        case .table, .flow, .action, .enum, .store, .goal: true
        case .custom: card.kindDef?.opensAsNote != true
        default: false
        }
    }

    /// What changed, as the panel lists it.
    static func changes(_ compared: Compared) -> [ChangeItem] {
        compared.stops.enumerated().map { index, stop in
            let part = stop.part
            let sign = switch part.change {
            case .add: "+"
            case .change: "~"
            case .remove: "−"
            }
            if let line = part.line {
                let connection = compared.card.connections.first { $0.id == line }
                    ?? compared.base.connections.first { $0.id == line }
                return ChangeItem(sign: sign, name: connection.map { "\($0.line) → \($0.to ?? "")" } ?? line,
                                  was: nil, now: nil, stop: index)
            }
            if part.rows != nil || part.field == "data" {
                return ChangeItem(sign: sign, name: part.path ?? part.unit, was: nil, now: nil, stop: index)
            }
            let name = part.field ?? part.key ?? part.unit
            return ChangeItem(sign: sign, name: name,
                              was: part.change == .add ? nil : value(compared.base, name),
                              now: part.change == .remove ? nil : value(compared.card, name), stop: index)
        }
    }

    /// A value of the card's own by its key, as a person reads it; nil where the card has none to show.
    private static func value(_ card: SchemaNode, _ key: String) -> String? {
        switch key {
        case "name": return card.name
        case "label": return card.label
        case "description": return card.description
        case "body": return card.body
        case "tags": return card.tags.joined(separator: ", ")
        default:
            if let text = card.customFields[key] { return text }
            if let value = card.ownFields[key] { return value.display }
            return card.metadata[key]
        }
    }
}
