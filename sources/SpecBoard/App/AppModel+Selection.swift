import CoreGraphics
import Foundation

extension AppModel {
    // MARK: - What is selected, and finding cards

    /// The schema currently in the property panel.
    var selectedSchema: SchemaNode? {
        guard let selectedSchemaId else { return nil }
        return detail?.schemas.first { $0.id == selectedSchemaId }
    }

    /// The field currently in the property panel, with the schema and path that name it.
    var selectedField: FieldLocation? {
        guard let selectedFieldId, let detail else { return nil }
        if let kept = fieldKept, kept.stamp == detail.stamp, kept.id == selectedFieldId { return kept.location }
        let found = locateField(detail.schemas, id: selectedFieldId)
        fieldKept = (detail.stamp, selectedFieldId, found)
        return found
    }

    /// Where a field sits, by id — the same lookup `selectedField` makes, for callers
    /// holding an id rather than a selection.
    func fieldLocation(_ id: String) -> FieldLocation? {
        guard let detail else { return nil }
        return locateField(detail.schemas, id: id)
    }

    /// What this schema points at, and what points at it. Both directions, because
    /// "who depends on this" is the question a change is usually asking.
    /// A flow's lines are its nodes' too, and a goal's the cards' inside it.
    func references(of schemaId: String) -> (outgoing: [Relation], incoming: [Relation]) {
        guard let detail else { return ([], []) }
        let held = detail.heldIn()
        func holder(_ id: String) -> String { held[id] ?? id }
        return (detail.relations.filter { holder($0.fromSchemaId) == schemaId && holder($0.toSchemaId) != schemaId },
                detail.relations.filter { holder($0.toSchemaId) == schemaId && holder($0.fromSchemaId) != schemaId })
    }

    /// Where a card's line goes, as a path is written: the card (or card ghost) it reaches
    /// in full, and where it lands there; nil for a line whose card is gone.
    func linePath(_ line: Connection) -> String? {
        guard let detail else { return nil }
        let at = line.at ?? ""
        if PathText.hasSection(at) { return at }
        let directory = detail.directory
        guard let to = line.to else { return nil }
        let head = directory.schema(id: to).map(directory.full) ?? directory.ghost(id: to).map(directory.full)
        guard let head else { return nil }
        return at.isEmpty ? head : "\(head).\(at)"
    }

    /// What a store keeps, as paths: its `holds` lines, in their order.
    func holds(of store: SchemaNode) -> [String] {
        store.connections.filter { $0.line == Line.holds && $0.from.isEmpty }.map { linePath($0) ?? "" }
    }

    /// A card's lines as `card_update` writes them (`connections`): each as it is, its card by
    /// its id — the core keeps an id a card, a card ghost or a flow's node card of the project has,
    /// as the window wrote it (`tools/lines.rs`) — one whose card is gone kept as it was read
    /// (`to: null`).
    func wire(_ line: Connection) -> [String: Any] {
        var out: [String: Any] = ["line": line.line]
        if !line.from.isEmpty { out["from"] = line.from }
        if let to = line.to {
            // Main's cards, from the board, are outside the tree open: there too.
            let there = [detail, outsideDetail].contains { read in
                read.map { project in
                    project.schemas.contains { $0.id == to } || project.ghosts.contains { $0.id == to }
                        || project.inner.contains { $0.id == to }
                } ?? false
            }
            out["to"] = there ? to : NSNull()
        }
        if let at = line.at { out["at"] = at }
        if let description = line.description { out["description"] = description }
        if !line.fields.isEmpty { out["fields"] = line.fields.mapValues { OJSON($0).foundation } }
        return out
    }

    /// A card's lines of one kind from its head put in place of the ones it has, the rest
    /// kept: what `card_update` writes (`connections`) — those taken away and those added, not the
    /// card's lines again, so a line written meanwhile stays.
    func lines(_ card: SchemaNode, replacing kind: String, with paths: [String]) -> [String: Any] {
        ["remove": card.connections.filter { $0.line == kind && $0.from.isEmpty }.map(wire),
         "add": made(kind, paths, from: card)]
    }

    /// Lines of one kind from a card's head to these paths, read from the card's section. The
    /// kinds written so (a store's `holds`, a task's `link`) land on a card's head: a path that
    /// reads here as landing inside a card — one not there yet, made in the same write, named
    /// as a place in its container — is written whole, for the core to find the card it names.
    func made(_ kind: String, _ paths: [String], from card: SchemaNode) -> [[String: Any]] {
        paths.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map { path -> [String: Any] in
            let end = detail?.directory.lineEnd(path, from: detail?.directory.sectionId(of: card)) ?? (to: path, at: nil)
            return ["line": kind, "to": end.at == nil ? end.to : path]
        }
    }

    /// A card of the project open, by its id — or, while what a merge would leave is looked at, one
    /// it takes away, as main has it (only read there).
    func schema(_ id: String) -> SchemaNode? {
        detail?.cardsById[id] ?? resultView?.gone.first { $0.id == id }
            ?? branchMarks.gone.cards.first { $0.id == id }
    }

    /// A card ghost of the project open, by its id.
    func ghost(_ id: String) -> CardGhost? { detail?.ghosts.first { $0.id == id } }

    /// A card by its id, or the card a ghost of that id leads to — what a `ref` written
    /// through a ghost names (it holds the ghost's id).
    func card(through id: String) -> SchemaNode? { detail?.directory.card(through: id) }

    /// `pointsAt` names its target rather than pointing at an id, so a rename is
    /// visible instead of silently still resolving. Read from `holder`'s section —
    /// a bare name inside a schema is one of its own section's.
    func schemaNamed(_ name: String, from holder: SchemaNode? = nil) -> SchemaNode? {
        guard let detail else { return nil }
        let directory = detail.directory
        return directory.schema(name, from: holder.map(directory.sectionId(of:)) ?? shownSectionKey)
    }
}
