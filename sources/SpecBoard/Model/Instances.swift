import Foundation

/// A data card (`instance`,
/// `specboard://SpecBoard/Docs/Design:CardKinds`「データ（instance）と定義のセクション」) read against its
/// shape: the entity or value its line `of` goes to, whose fields are its rows — each its name, its
/// type's badge and its value — the values held as one JSON as nested as the shape (`data`). What a
/// value is held to is the core's to say (`card_update`), not the window's.
extension SchemaNode {
    /// A data card's shape, by id: where its line `of` goes.
    var instanceOf: String? {
        kind == .instance ? connections.first { $0.line == Line.shapeOf }?.to : nil
    }

    /// The shape a data card is of, or whose data a table gathers: where its line
    /// `of` goes.
    var shapeOf: String? {
        kind == .instance || kind == .table ? connections.first { $0.line == Line.shapeOf }?.to : nil
    }
}

/// A data card's row as its card draws it: the field's name, its type's badge — drawn as the nav
/// panel's branch badge is, so it is not read as the value — and its value in a line (none for one
/// not written, and for an object unfolded under it); marked when a required field has none.
struct InstanceDatum: Hashable {
    var name: String
    var badge: String
    var text: String?
    var missing: Bool = false
}

enum InstanceRows {
    /// How deep the shapes a data card's fields embed are unfolded.
    static let maxDepth = 6

    /// A field's type as its badge says it: its type, an object's `object`, the name of what a `ref`
    /// embeds (an enum's, a value's) — its own name, though the diagram names a card of another section
    /// by its section too (`Schemas:Status`); `[]` after it for an array. A union's, the member `read`
    /// (the one its value is read by), else every member (`A | B`).
    static func badge(_ field: FieldNode, lookup: SchemaLookup?, read: SchemaNode? = nil) -> String {
        if field.type.isRef, field.union != nil {
            if let read, !field.isArray { return named(read) }
            let names = field.shapeIds.compactMap { lookup?($0) }.map(named)
            let all = names.isEmpty ? "ref" : names.joined(separator: " | ")
            return field.isArray ? (names.count > 1 ? "(\(all))[]" : all + "[]") : all
        }
        let embedded = field.embeds.flatMap { lookup?($0) }.map(named)
        let base = field.type.isRef ? (embedded ?? "ref")
            : field.type.isObject ? "object" : field.type.rawValue
        return field.isArray ? base + "[]" : base
    }

    /// A card as a badge names it: its own name, without the section the diagram names it by.
    static func named(_ card: SchemaNode) -> String {
        let (section, rest) = PathText.splitSection(card.name)
        return section == nil ? card.name : PathText.unquote(rest)
    }

    /// The card a `ref` field's value (or an element of it) at `path` on a data card is read by: the one
    /// it embeds — a union's, the member the core picks (`reads`, the card's `unionReads`;
    /// `specboard://SpecBoard/Docs/Design:CardKinds`「形どうしの和」), so what is drawn is what the core counts
    /// and checks. None for a union value no member takes, or none written (but a `when` field's).
    static func member(_ field: FieldNode, at path: String, reads: [String: String],
                       lookup: SchemaLookup?) -> SchemaNode? {
        guard field.type.isRef else { return nil }
        guard field.union != nil else { return field.embeds.flatMap { lookup?($0) } }
        return reads[path].flatMap { lookup?($0) }
    }

    /// Whether a field is in the branch its holder's values are of: a field whose embedding lines say
    /// `when`, in a branch one of them names; any other field, in all.
    static func inBranch(_ field: FieldNode, holder: [String: JSONValue]?) -> Bool {
        guard let union = field.union, let by = union.lazy.compactMap(\.field).first else { return true }
        guard let branch = holder?[by]?.stringValue else { return false }
        return union.contains { $0.equals == branch }
    }

    /// The card a `ref` field's path goes on in: the one it embeds — a union's first member (in its
    /// lines' order) that has the next name, else its first.
    static func member(_ field: FieldNode, named next: String?, card: (String) -> SchemaNode?) -> SchemaNode? {
        guard let union = field.union else { return field.embeds.flatMap(card) }
        let members = union.compactMap { card($0.id) }
        let base = next.map { PathNames.picked($0).base }
        return members.first { member in member.fields.contains { $0.name == base } } ?? members.first
    }

    /// A value in a line: text as it is (its first line), a number, `true`・`false`・`null`, an
    /// array or an object as JSON.
    static func text(_ value: JSONValue) -> String {
        switch value {
        case .null: return "null"
        case .bool(let on): return on ? "true" : "false"
        case .number: return OwnFieldText.short(value)
        case .string(let text): return text.split(separator: "\n", omittingEmptySubsequences: false).first.map(String.init) ?? ""
        case .array, .object: return value.jsonText
        }
    }

    /// The fields a field unfolds into: an object's own, a value's or an entity's it embeds — not an
    /// array's (its elements are rows of their own) nor an enum's. A union's, the member its value at
    /// `path` is read by (`member`).
    static func inner(_ field: FieldNode, lookup: SchemaLookup?, at path: String = "",
                      reads: [String: String] = [:]) -> (fields: [FieldNode], shape: SchemaNode?) {
        guard !field.isArray else { return ([], nil) }
        return element(field, lookup: lookup, at: path, reads: reads)
    }

    /// The fields an element of a field has — the field's own when it is not an array. A union's
    /// element, the member the element at `path` is read by (`member`).
    static func element(_ field: FieldNode, lookup: SchemaLookup?, at path: String = "",
                        reads: [String: String] = [:]) -> (fields: [FieldNode], shape: SchemaNode?) {
        if field.type.isObject { return (field.children, nil) }
        guard let target = member(field, at: path, reads: reads, lookup: lookup), target.kind.holdsFields else {
            return ([], nil)
        }
        return (target.fields, target)
    }

    /// The fields a shape's path may name inside a field (a table's rule, `ports[].number`): an element's —
    /// a union's members' together, a name in more than one the first member's, as a shape's path goes
    /// into the first member that has the name.
    static func shapeFields(_ field: FieldNode, lookup: SchemaLookup?) -> [FieldNode] {
        guard field.type.isRef, field.union != nil else { return element(field, lookup: lookup).fields }
        var out: [FieldNode] = []
        for shape in field.shapeIds.compactMap({ lookup?($0) }) where shape.kind.holdsFields {
            out += shape.fields.filter { field in !out.contains { $0.name == field.name } }
        }
        return out
    }

    /// A data card's rows: its shape's fields, nested as the shape is, each its value from `data`; a
    /// field of a discriminator's branch only when it is written. An array's elements are rows under
    /// it, each named by its place (`ports[0]`) with its fields under it; folded, the array says its
    /// value in a line. None when its shape is gone.
    static func rows(_ card: SchemaNode, lookup: SchemaLookup?, folded: Set<String>) -> [CardRow] {
        guard let shape = card.instanceOf.flatMap({ lookup?($0) }), shape.kind.holdsFields else { return [] }
        // Its shape says it is drawn as a list of records: a row an element (`ListFaceRows`).
        if let face = card.listFace { return ListFaceRows.rows(card, face: face, lookup: lookup, folded: folded) }
        return tree(shape.fields, values: card.data?.asObject, depth: 0, prefix: "", seen: [shape.id],
                    lookup: lookup, folded: folded, reads: card.unionReads)
    }

    /// The rows of `fields` holding `values`, at `depth` under the row at `prefix` (none for the card's top),
    /// nested as the shapes are — the shapes in `seen` not unfolded again; a union's value by the member
    /// `reads` says.
    static func tree(_ fields: [FieldNode], values: [String: JSONValue]?, depth: Int, prefix: String, seen: Set<String>,
                     lookup: SchemaLookup?, folded: Set<String>, reads: [String: String] = [:]) -> [CardRow] {
        var out: [CardRow] = []
        func row(_ path: String, _ depth: Int, _ datum: InstanceDatum, expandable: Bool = false, folded: Bool = false) {
            out.append(CardRow(path: path, depth: depth, field: nil, value: nil, fromType: nil,
                               expandable: expandable, folded: folded, datum: datum))
        }
        func emit(_ fields: [FieldNode], _ values: [String: JSONValue]?, _ depth: Int, _ prefix: String, _ seen: Set<String>) {
            for field in fields {
                let value = values?[field.name]
                // A branch's field where it is written; one its lines' `when` limits, in their branches.
                if value == nil, !field.variants.isEmpty || !inBranch(field, holder: values) { continue }
                let path = prefix.isEmpty ? PathText.quote(field.name) : PathText.member(prefix, field.name)
                let read = field.isArray ? nil : member(field, at: path, reads: reads, lookup: lookup)
                let label = badge(field, lookup: lookup, read: read)
                let missing = field.isRequired && value == nil
                if field.isArray {
                    let items = value?.arrayValue ?? []
                    let unfolds = !items.isEmpty && depth + 1 < maxDepth
                    let isFolded = unfolds && folded.contains(path)
                    row(path, depth, InstanceDatum(name: field.name, badge: label,
                                                   text: unfolds && !isFolded ? nil : value.map(text), missing: missing),
                        expandable: unfolds, folded: isFolded)
                    guard unfolds, !isFolded else { continue }
                    let one = element(field, lookup: lookup)
                    for (i, item) in items.enumerated() {
                        let at = "\(path)[\(i)]"
                        // A union's element is read by its own member, its badge that one's name.
                        let (inner, embedded) = field.union == nil ? one : element(field, lookup: lookup, at: at, reads: reads)
                        let kind = field.union == nil ? String(label.dropLast(2))
                            : embedded.map(named) ?? String(label.dropLast(2))
                        let opens = !inner.isEmpty && depth + 2 < maxDepth && item.asObject != nil
                            && embedded.map { !seen.contains($0.id) } != false
                        let shut = opens && folded.contains(at)
                        row(at, depth + 1, InstanceDatum(name: "[\(i)]", badge: kind, text: opens && !shut ? nil : text(item)),
                            expandable: opens, folded: shut)
                        if opens, !shut {
                            emit(inner, item.asObject, depth + 2, at, seen.union(embedded.map { [$0.id] } ?? []))
                        }
                    }
                    continue
                }
                let (inner, embedded) = inner(field, lookup: lookup, at: path, reads: reads)
                let unfolds = !inner.isEmpty && depth + 1 < maxDepth
                    && embedded.map { !seen.contains($0.id) } != false
                    && (value == nil || value?.asObject != nil)
                let isFolded = unfolds && folded.contains(path)
                row(path, depth, InstanceDatum(name: field.name, badge: label,
                                               text: unfolds ? nil : value.map(text), missing: missing),
                    expandable: unfolds, folded: isFolded)
                if unfolds, !isFolded {
                    emit(inner, value?.asObject, depth + 1, path, seen.union(embedded.map { [$0.id] } ?? []))
                }
            }
        }
        emit(fields, values, depth, prefix, seen)
        return out
    }

    /// A place in a data card's rows (`ports[0]`, `ports[0].number`) written as つなぐ keeps it: each
    /// element picked by the fields its shape keys it by (`ports[number=8200,protocol=tcp]`), so
    /// the line goes with the element when the array is put in another order. An element of a
    /// shape with no key, or of an array of plain values, by its place, as it is.
    static func keyed(_ card: SchemaNode, _ path: String, lookup: SchemaLookup?) -> String {
        guard card.kind == .instance, path.contains("["),
              let shape = card.instanceOf.flatMap({ lookup?($0) }), shape.kind.holdsFields else { return path }
        var fields = shape.fields
        var here: JSONValue? = card.data
        var out: [String] = []
        var walked: [String] = []
        for name in PathText.dots(path) {
            let (base, index) = PathNames.placed(name)
            guard let field = fields.first(where: { $0.name == base }) else { return path }
            here = here?.asObject?[base]
            let item = index.flatMap { index in here?.arrayValue.flatMap { $0.indices.contains(index) ? $0[index] : nil } }
            // A union's value (an element of it) by the member it is read by.
            let at = (walked + [index == nil ? PathText.quote(base) : name]).joined(separator: ".")
            walked.append(name)
            let (inner, _) = element(field, lookup: lookup, at: at, reads: card.unionReads)
            fields = inner
            guard let index else { out.append(name); continue }
            here = item
            // A union's elements are told apart by their place: no member's key holds them apart.
            let keys = field.union == nil ? inner.filter(\.isPk) : []
            let pairs = keys.compactMap { key in
                item?.asObject?[key.name].flatMap(PathNames.literal).map { "\(PathText.quoteKey(key.name))=\($0)" }
            }
            out.append(!keys.isEmpty && pairs.count == keys.count
                       ? "\(PathText.quote(base))[\(pairs.joined(separator: ","))]" : name)
        }
        return out.joined(separator: ".")
    }

    /// The value at a path in a data card's values (`customer.name`, `ports[0].number`, each name as
    /// a path writes it): none when it is not written. An element by its place only (a pick by
    /// values is the core's to read).
    static func value(_ data: JSONValue?, at names: [String]) -> JSONValue? {
        var here = data
        for name in names {
            let (base, index) = PathNames.placed(name)
            guard let next = here?.asObject?[base] else { return nil }
            here = next
            if let index {
                guard let items = here?.arrayValue, items.indices.contains(index) else { return nil }
                here = items[index]
            }
        }
        return here
    }

    /// The fields of a data card's shape along a path (each name as a path writes it), through what
    /// each embeds and, past an array, its element picked (`ports[number=8200].number`,
    /// `ports[0]`): none past an array with no element picked, or a name the shape does not have. A
    /// union goes on in the member the value written there is read by (`reads`, by the data card's
    /// `data`), else in its first member that has the next name — as the core walks it.
    static func fields(along names: [String], of shape: SchemaNode, card: (String) -> SchemaNode?,
                       data: JSONValue? = nil, reads: [String: String] = [:]) -> [FieldNode]? {
        var list = shape.fields
        var out: [FieldNode] = []
        var open = false
        // The member a union's written object value at the `i`th name is read by: by its place only
        // (an element picked by values is the core's to find).
        func read(_ field: FieldNode, _ i: Int) -> SchemaNode? {
            let written = Array(names[...i])
            guard field.union != nil, value(data, at: written)?.asObject != nil else { return nil }
            let at = written.map(PathText.canonicalStep).joined(separator: ".")
            return reads[at].flatMap(card)
        }
        for (i, name) in names.enumerated() {
            if open { return nil }
            let (base, picked) = PathNames.picked(name)
            guard let field = list.first(where: { $0.name == base }) else { return nil }
            if picked, !field.isArray { return nil }
            out.append(field)
            open = field.isArray && !picked
            if field.type.isObject {
                list = field.children
            } else if field.type.isRef, let target = read(field, i) ?? member(field, named: names.indices.contains(i + 1) ? names[i + 1] : nil, card: card),
                      target.kind.holdsFields {
                list = target.fields
            } else {
                list = []
            }
        }
        return out.isEmpty ? nil : out
    }
}

/// One name of a data card's path as written (`ports[0]`, `'user list'[]`), read: the name and
/// the element it picks, as the core reads them (`PathText.step`).
enum PathNames {
    /// A name with what is in its brackets: whether an element is picked (`ports[]` picks none).
    static func picked(_ written: String) -> (base: String, picked: Bool) {
        let (name, rest) = PathText.step(written)
        return (name, !inner(rest).isEmpty)
    }

    /// A name with the place its brackets pick (`ports[0]`), none for one with no place.
    static func placed(_ written: String) -> (base: String, index: Int?) {
        let (name, rest) = PathText.step(written)
        return (name, rest.isEmpty ? nil : Int(inner(rest)))
    }

    /// What is between a pick's brackets, spaces around it dropped.
    private static func inner(_ pick: String) -> String {
        guard pick.hasPrefix("["), pick.hasSuffix("]"), pick.count >= 2 else { return pick }
        return String(pick.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
    }

    /// A field's value as a pick writes it (`tools::picks::Lit::of`): a number or a truth as it is,
    /// a text bare unless it would read as more than itself, quoted then. None for anything else.
    static func literal(_ value: JSONValue) -> String? {
        switch value {
        case .number: return OwnFieldText.short(value)
        case .bool(let on): return on ? "true" : "false"
        case .string(let text):
            let plain = !text.isEmpty && text.trimmingCharacters(in: CharacterSet(charactersIn: " \t")) == text
                && !text.contains(where: { ",[]=\"\\".contains($0) })
                && Double(text) == nil && !["true", "false", "null"].contains(text)
            if plain { return text }
            return "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        default: return nil
        }
    }
}
