import CoreGraphics
import Foundation

extension AppModel {
    // MARK: - A card of a kind the project defines

    /// One of its fields written, as its kind holds it (a number, a check, a list…); nil, or
    /// what says nothing, takes it off.
    func setOwnField(_ id: String, _ name: String, _ value: JSONValue?) {
        write { try tool("card_update", target: cardPath(id), value: [name: value?.any ?? NSNull()]) }
    }

    /// All the rows of one of its kinds of row, in MCP's form (`OwnRows.wire`), written whole.
    func setOwnRows(_ id: String, _ kind: String, _ rows: [Any]) {
        write { try tool("card_update", target: cardPath(id), value: [kind: rows]) }
    }

    /// A row's check (its kind's first checkbox) turned over.
    func toggleOwnRow(_ card: SchemaNode, at path: String) {
        guard let def = card.kindDef, let row = OwnRows.walk(def, card.ownRows).first(where: { $0.path == path }),
              let check = row.kind.check,
              let changed = OwnRows.changing(card.ownRows, at: row.places, { fields in
                  var fields = fields
                  fields[check] = .bool(fields[check] != .bool(true))
                  return fields
              }) else { return }
        setOwnRows(card.id, changed.kind, changed.rows)
    }

    /// What its definition no longer has (「定義に無いフィールド」) let go of: the one at `at`, or all.
    func dropStrays(_ id: String, at: String? = nil) {
        let which: Any = at.map { [$0: NSNull()] } ?? NSNull()
        write { try tool("card_update", target: cardPath(id), value: ["strayFields": which]) }
    }

    /// A card made inside a container (a goal, or one of the project's own kind): `<container>.<name>`,
    /// of `kind`, at the end of what it holds. Picked once it is there, the container still open — and
    /// brought into view on `map`, its card map, once drawn.
    func addInside(_ containerId: String, kind: String, name: String, label: String = "",
                   showingOn map: CardCanvasController? = nil) {
        guard let detail, let container = schema(containerId) else { return }
        var value: [String: Any] = ["kind": kind]
        let label = label.trimmingCharacters(in: .whitespaces)
        if !label.isEmpty { value["label"] = label }
        let name = PathText.trimmed(name)
        write { try tool("card_create", target: PathText.member(detail.directory.full(container), name), value: value) } then: { [weak self] in
            guard let made = self?.detail?.schemas.first(where: { $0.name == name && $0.container == containerId }) else { return }
            self?.selectSchema(made.id, follow: false)
            map?.revealAfterNextShow(GoalCardMap.id(made.id))
        }
    }

    /// A custom card's field set — empty takes it off (`specboard://SpecBoard/Docs/Design:DesignBoard` §3).
    func setCustomField(_ id: String, _ name: String, _ value: String) {
        write { try tool("card_update", target: cardPath(id), value: [name: value]) }
    }

    /// A field of a card's kind that is a check (a task's `done`), written as one.
    func setCustomFlag(_ id: String, _ name: String, _ on: Bool) {
        write { try tool("card_update", target: cardPath(id), value: [name: on]) }
    }

    /// A field of a card's kind that is a merge request's number (a goal's `MR`), written as a
    /// number — the core takes no words for it; nil takes it off.
    func setCustomNumber(_ id: String, _ name: String, _ number: Int?) {
        let written: Any
        if let number { written = number } else { written = "" }
        write { try tool("card_update", target: cardPath(id), value: [name: written]) }
    }

    /// A task done or not.
    func setTaskDone(_ id: String, _ done: Bool) {
        setCustomFlag(id, "done", done)
    }

    /// A card inside `container`, by its name, pressed on the container's row: one of its choices set
    /// (`field`, `option`), or, with none, its check turned over as its kind's `as_row` says.
    func pressInside(_ container: SchemaNode, name: String, set field: String?, to option: String?) {
        // The row's path: the card's name, as a path writes it.
        let names = PathText.names(name.hasPrefix(ContainerRows.prefix) ? String(name.dropFirst(ContainerRows.prefix.count)) : name)
        guard names.count == 1, let name = names.first,
              let card = container.inside.compactMap({ schema($0) }).first(where: { $0.name == name }) else { return }
        if let field, let option {
            setCustomField(card.id, field, option)
            return
        }
        guard let def = card.definition, let check = def.rowCheck,
              let row = container.customRows.first(where: { $0.name == name }),
              let written = def.rowCheckValue(!row.done) else { return }
        write { try tool("card_update", target: cardPath(card.id), value: [check.name: written.wire]) }
    }

    /// A card inside a container (a goal's task) one place earlier or later among the cards
    /// beside it there (`card_update`'s `position`): a task's order — the order it is done in — is
    /// its place in its goal, numbered on its card map and its goal's rows. Nothing where it would
    /// go past either end.
    func moveInside(_ id: String, by offset: Int) {
        guard let card = schema(id), let container = card.container, let holder = schema(container),
              let index = holder.inside.firstIndex(of: id), holder.inside.indices.contains(index + offset) else { return }
        write { try tool("card_update", target: cardPath(id), value: ["position": index + offset]) }
    }

    /// A task made in a goal (「task を足す」 on its card map): named `name`, inside the goal,
    /// at the end of what it holds — one write, one commit (`card_create` of
    /// `<goal>.<name>`). Picked once it is there, the goal still open — and brought into view on `map`,
    /// the goal's card map, once drawn.
    func addTask(to goalId: String, name: String, label: String = "", showingOn map: CardCanvasController? = nil) {
        guard let detail, let goal = schema(goalId) else { return }
        var value: [String: Any] = ["kind": "task"]
        let label = label.trimmingCharacters(in: .whitespaces)
        if !label.isEmpty { value["label"] = label }
        let name = PathText.trimmed(name)
        write { try tool("card_create", target: PathText.member(detail.directory.full(goal), name), value: value) } then: { [weak self] in
            guard let made = self?.detail?.schemas.first(where: { $0.name == name && $0.container == goalId }) else { return }
            self?.selectSchema(made.id, follow: false)
            map?.revealAfterNextShow(GoalCardMap.id(made.id))
        }
    }

    /// A custom card's rows, all of them as they are now: a goal's are the cards inside it
    /// (`specboard://SpecBoard/Docs/Design:CardKinds`「コンテナのカード」), each written with the tools — a row made here
    /// a task made inside the goal (`card_create` of `<goal>.<name>`), one changed its card
    /// (its label, whether it is done, what it is joined to: its `link` lines), one taken out
    /// let go of (a task) or taken out of the goal (a goal under it: `in: null`), and the
    /// order the cards' (`position`).
    func setCustomRows(_ id: String, _ rows: [CustomRow]) {
        guard let goal = schema(id), let detail else { return }
        // What a kind unfolds under a row is shown only (`WholeCard.unfolded`): not written back.
        let rows = rows.map { row -> CustomRow in
            var row = row
            row.rows.removeAll { $0.type == WholeCard.unfolded }
            return row
        }
        if rows.contains(where: { !$0.rows.isEmpty }) {
            tell(error: { L10n.text(.Model.errorNoRowsUnderTask, in: $0) })
            return
        }
        let directory = detail.directory
        let inside = goal.inside.compactMap { schema($0) }
        let byName = Dictionary(inside.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        let goalPath = directory.full(goal)
        write {
            // The rows made here, every one a task in one call: their `link` lines may name one
            // another, and the cards changed below may name them, whatever order they come in
            // (the core names every card of a call before it writes their lines).
            var making: [String: Any] = [:]
            for row in rows where byName[row.name] == nil {
                var value: [String: Any] = ["kind": "task"]
                if !row.text.isEmpty { value["label"] = row.text }
                if row.done { value["done"] = true }
                if !row.links.isEmpty { value["connections"] = made(Line.link, row.links, from: goal) }
                making[PathText.member(goalPath, row.name)] = value
            }
            if !making.isEmpty { try tool("card_create", value: making) }
            for row in rows {
                guard let card = byName[row.name] else { continue }
                let was = goal.customRows.first { $0.name == row.name }
                var value: [String: Any] = [:]
                if was?.text != row.text { value["label"] = row.text }
                if was?.links != row.links { value["connections"] = lines(card, replacing: Line.link, with: row.links) }
                // Its check, as its kind's `as_row` says it (a task's 済み, a goal's 状態: 完了 or 進行中).
                if was?.done != row.done, let check = card.definition?.rowCheck,
                   let written = card.definition?.rowCheckValue(row.done) {
                    value[check.name] = written.wire
                }
                if !value.isEmpty { try tool("card_update", target: directory.full(card), value: value) }
            }
            // A row taken out: its task goes with it; a goal under it is taken out of this one.
            for card in inside where !rows.contains(where: { $0.name == card.name }) {
                if card.kind == .task {
                    try tool("card_delete", target: directory.full(card))
                } else {
                    try tool("card_update", target: directory.full(card), value: ["in": NSNull()])
                }
            }
            // In the order of the rows — always when cards were made, as one call makes them in
            // an order of its own.
            let kept = rows.map(\.name)
            let now = inside.map(\.name).filter(kept.contains)
                + rows.map(\.name).filter { name in !inside.contains { $0.name == name } }
            if now != kept || !making.isEmpty {
                // In one call, so one commit: each put at its place, in order.
                var places: [String: Any] = [:]
                for (index, name) in kept.enumerated() { places[PathText.member(goalPath, name)] = ["position": index] }
                try tool("card_update", value: places)
            }
        }
    }

    /// A custom card's switch or option pressed on the diagram: the row done or
    /// not, the field set to the option. Nothing where nothing may be written.
    /// A card drawn through a card ghost (a ghost's box) is pressed as the card it leads to.
    func pressForm(_ id: String, _ press: CardCanvasView.FormPress) {
        // A stackdoc's selector: the version open, how it looks — a locked main takes it too.
        if let card = card(through: id), card.kind == .stackdoc {
            if case .choose(StackRows.selector, let key) = press, canSetLooks,
               let version = StackRows.version(card, key: key), version.name != card.openVersion?.name {
                openVersion(card.id, version.name)
            }
            return
        }
        guard !isReadOnly, let card = card(through: id) else { return }
        // A card inside a container, pressed on the container's row (`ContainerRows`): its check
        // turned over, one of its choices set — as its kind's `as_row` says.
        if case .choose(let field, let option) = press, let inside = ContainerRows.choice(field) {
            pressInside(card, name: inside.path, set: inside.field, to: option)
            return
        }
        if card.kind == .custom, case .toggle(let path) = press, path.hasPrefix(ContainerRows.prefix) {
            pressInside(card, name: String(path.dropFirst(ContainerRows.prefix.count)), set: nil, to: nil)
            return
        }
        // A card of a kind the project defines: a check or a choice of its fields, a row's check.
        if card.kind == .custom {
            switch press {
            case .toggle(let path) where path.hasPrefix(OwnRows.fieldRow):
                let name = String(path.dropFirst(OwnRows.fieldRow.count))
                setOwnField(card.id, name, .bool(card.ownFields[name] != .bool(true)))
            case .toggle(let path):
                toggleOwnRow(card, at: path)
            case .choose(let field, let option):
                guard card.ownFields[field] != .string(option) else { return }
                setOwnField(card.id, field, .string(option))
            }
            return
        }
        // A task's check, on its goal's card map or drawn by its kind's face: done or not.
        if card.kind == .task {
            if case .toggle = press { setTaskDone(card.id, !GoalCardMap.isDone(card)) }
            return
        }
        // A field a built-in kind's face puts on the diagram: a check turned
        // over, a choice set.
        if card.face != nil, !card.kind.isCustom {
            switch press {
            case .toggle(let path) where path.hasPrefix(OwnRows.fieldRow):
                let name = String(path.dropFirst(OwnRows.fieldRow.count))
                setCustomFlag(card.id, name, card.faceValues[name] != .bool(true))
            case .choose(let field, let option):
                guard card.faceValues[field] != .string(option) else { return }
                setCustomField(card.id, field, option)
            default:
                break
            }
            return
        }
        guard card.kind.isCustom else { return }
        switch press {
        case .toggle(let path):
            setCustomRows(card.id, CustomRowEditing.update(card.customRows, at: path) { $0.done.toggle() })
        case .choose(let field, let option):
            guard card.customFields[field] != option else { return }
            setCustomField(card.id, field, option)
        }
    }

    func deleteSchema(_ id: String) {
        selectedSchemaId = nil
        selectedFieldId = nil
        write { try tool("card_delete", target: cardPath(id)) }
    }

    func addField(to schemaId: String, parentFieldId: String? = nil,
                  name: String, type: FieldType = FieldType(rawValue: "string")) {
        guard let projectId = detail?.project.id else { return }
        do {
            let under = try parentFieldId.map(fieldPath) ?? cardPath(schemaId)
            let name = PathText.trimmed(name)
            try undoable { _ = try tool("card_create", target: PathText.member(under, name), value: ["type": type.rawValue]) }
            lastError = nil
            readWritten(projectId) { [weak self] in
                guard let self else { return }
                let parentPath = parentFieldId.flatMap { self.fieldLocation($0)?.path } ?? []
                if let card = self.schema(schemaId), let made = Self.field(at: parentPath + [name], in: card) {
                    self.selectField(schemaId, made.id)
                }
            }
        } catch {
            lastError = ErrorText.said(error)
        }
    }

    /// The field at the names given, down from the card.
    private static func field(at names: [String], in card: SchemaNode) -> FieldNode? {
        var level = card.fields
        var found: FieldNode?
        for name in names {
            guard let next = level.first(where: { $0.name == name }) else { return nil }
            found = next
            level = next.children
        }
        return found
    }

    func updateField(_ id: String, _ change: FieldEdit) {
        write { try tool("card_update", target: fieldPath(id), value: change.wire) }
    }

    func deleteField(_ id: String) {
        selectedFieldId = nil
        write { try tool("card_delete", target: fieldPath(id)) }
    }

    /// One of an enum's values as its card editor writes it back: all it says, so a value moved,
    /// renamed or taken out of the list leaves the others whole.
    typealias ValueEntry = (value: String, label: String, description: String)

    /// The values as they are, to be written back changed.
    nonisolated static func entries(_ values: [EnumValue]) -> [ValueEntry] {
        values.map { ($0.value, $0.label, $0.description) }
    }

    /// The values as `card_update` writes them: what a value does not say is left out.
    nonisolated static func valuesWire(_ values: [ValueEntry]) -> [[String: Any]] {
        values.map { value in
            var entry: [String: Any] = ["name": value.value]
            if !value.label.isEmpty { entry["label"] = value.label }
            if !value.description.isEmpty { entry["description"] = value.description }
            return entry
        }
    }

    func addValue(to schemaId: String, value: String, label: String = "") {
        guard let card = schema(schemaId) else { return }
        setValues(schemaId, Self.entries(card.values) + [(value, label, "")])
    }

    func deleteValue(_ id: String) {
        if case .value(id)? = selectedRow { selectedRow = nil }
        guard let card = detail?.schemas.first(where: { $0.values.contains { $0.id == id } }) else { return }
        setValues(card.id, Self.entries(card.values.filter { $0.id != id }))
    }

    /// An enum's values, all of them, in this order — how one is changed, moved or
    /// taken out from its card editor.
    func setValues(_ schemaId: String, _ values: [ValueEntry]) {
        write {
            try tool("card_update", target: cardPath(schemaId), value: ["values": Self.valuesWire(values)])
        }
    }

    /// A flow's process node's rows as they are being written: kept here, not in the
    /// project, while the check on saving refuses them — a row just added has nothing in
    /// it yet — with why (overview §13).
    struct RowsDraft: Equatable {
        var schemaId: String
        /// The process node whose rows these are.
        var node: String
        var steps: [Step]
        var problem: String
    }

    /// A process node's rows as the flow's diagram shows them: the draft, when one is
    /// being written.
    func rows(of flow: SchemaNode, node: String) -> [Step] {
        if let draft = rowsDraft, draft.schemaId == flow.id, draft.node == node { return draft.steps }
        return saved(flow, node: node)
    }

    private func saved(_ flow: SchemaNode, node: String) -> [Step] {
        flow.nodes.first { $0.name == node }?.steps ?? []
    }

    /// A flow as its diagram draws it: a process node with its draft rows.
    func withDraft(_ flow: SchemaNode) -> SchemaNode {
        guard let draft = rowsDraft, draft.schemaId == flow.id,
              let index = flow.nodes.firstIndex(where: { $0.name == draft.node }) else { return flow }
        var drawn = flow
        drawn.nodes[index].steps = draft.steps
        return drawn
    }

    /// Change a process node's rows and save them. What the check refuses stays as a
    /// draft, with the reason, until it is put right or thrown away.
    func editRows(_ id: String, node: String, _ change: (inout [Step]) -> Void) {
        guard core != nil, let projectId = detail?.project.id, let flow = schema(id),
              var held = flow.nodes.first(where: { $0.name == node }) else { return }
        var steps = rows(of: flow, node: node)
        change(&steps)
        if steps == held.steps {
            rowsDraft = nil
            return
        }
        let was = held
        held.steps = steps
        do {
            // The node is a card inside its flow. One row's own keys are written on the row
            // (`steps[n]`, only the keys that changed); a change of the lines, or of more than one row,
            // on the node, as the lines that came and went and the rows.
            try undoable {
                guard let value = try nodeChange(flow, from: was, to: held) else { return }
                let place = try PathText.member(cardPath(id), node)
                if value.keys.allSatisfy({ $0 == "steps" }), let row = NodeWrite.rowEdit(from: was, to: held) {
                    try tool("card_update", target: "\(place).steps[\(row.index)]", value: row.value)
                } else {
                    try tool("card_update", target: place, value: value)
                }
            }
            rowsDraft = nil
            lastError = nil
            readWritten(projectId)
        } catch {
            rowsDraft = RowsDraft(schemaId: id, node: node, steps: steps, problem: ErrorText.said(error))
        }
    }

    /// One change to a process node's rows, by their places (`steps[n]`).
    enum RowChange: Equatable {
        /// A blank row of this `do`, put where `at` says; the rows from there on move one place on.
        case add(op: String, at: Int)
        /// The row at `from`, put at `to`.
        case move(from: Int, to: Int)
        /// The row at `index`, with the lines that leave it.
        case remove(at: Int)

        /// The rows after the change.
        func applied(to steps: [Step]) -> [Step] {
            var out = steps
            switch self {
            case .add(let op, let at):
                out.insert(StepEditing.blank(op), at: min(max(at, 0), out.count))
            case .move(let from, let to):
                guard out.indices.contains(from), to >= 0, to < out.count else { return out }
                out.insert(out.remove(at: from), at: to)
            case .remove(let index):
                guard out.indices.contains(index) else { return out }
                out.remove(at: index)
            }
            return out
        }
    }

    /// A process node's row added, moved or let go of, as one write of the row itself
    /// (`card_create`, `card_update` of `position`, `card_delete` on `<node>.steps[n]`): the
    /// core carries the lines that leave the rows, and the paths that name them, to their new
    /// places, which a rebuild of the node's lines here would not. While a draft is being written
    /// the change is made on the draft alone — its rows are not the project's places — and
    /// saved with the draft.
    func changeRows(_ id: String, node: String, _ change: RowChange) {
        guard core != nil, let projectId = detail?.project.id, let flow = schema(id),
              flow.nodes.contains(where: { $0.name == node }) else { return }
        let shown = rows(of: flow, node: node)
        let steps = change.applied(to: shown)
        if case .move(let from, let to) = change, from == to || !shown.indices.contains(from) || !shown.indices.contains(to) {
            return
        }
        if case .remove(let index) = change, !shown.indices.contains(index) { return }
        if let draft = rowsDraft, draft.schemaId == id, draft.node == node {
            rowsDraft = RowsDraft(schemaId: id, node: node, steps: steps, problem: draft.problem)
            return
        }
        do {
            try undoable {
                let place = try PathText.member(cardPath(id), node)
                switch change {
                case .add(let op, let at):
                    try tool("card_create", target: "\(place).steps[\(at)]", value: NodeWrite.row(StepEditing.blank(op)))
                case .move(let from, let to):
                    try tool("card_update", target: "\(place).steps[\(from)]", value: ["position": to])
                case .remove(let index):
                    try tool("card_delete", target: "\(place).steps[\(index)]")
                }
            }
            rowsDraft = nil
            lastError = nil
            readWritten(projectId)
        } catch {
            rowsDraft = RowsDraft(schemaId: id, node: node, steps: steps, problem: ErrorText.said(error))
        }
    }

    /// Back to the rows the project has.
    func discardRowsDraft() {
        if let draft = rowsDraft, let flow = schema(draft.schemaId), case .nodeStep(draft.node, let path)? = selectedRow,
           StepEditing.step(at: path, in: saved(flow, node: draft.node)) == nil {
            selectedRow = nil
        }
        rowsDraft = nil
    }

    /// A structdoc's rows, all of them, written back — with the rows that moved or were
    /// renamed, so the paths into them follow. The picked row follows too.
    func setRows(_ noteId: String, _ rows: [FormatRow], moves: [(from: [String], to: [String])] = []) {
        write {
            try tool("card_update", target: cardPath(noteId), value: ["rows": try ScreenWire.encoded(rows)],
                     ["moves": moves.map { ["from": $0.from, "to": $0.to] }])
        } then: { [weak self] in
            self?.followRow(noteId, moves: moves)
        }
    }

    /// The row picked, with the rows as written read: moved, it is followed; gone, nothing is picked.
    private func followRow(_ noteId: String, moves: [(from: [String], to: [String])]) {
        guard case .formatRow(let dotted)? = selectedRow else { return }
        let picked = PathText.names(dotted)
        if let move = moves.first(where: { picked.starts(with: $0.from) }) {
            selectedRow = .formatRow(PathText.joinNames(move.to + picked.dropFirst(move.from.count)))
        } else if let note = schema(noteId), FormatRows.row(at: picked, in: note.rows) == nil {
            selectedRow = nil
        }
    }

    /// What a store keeps, all of it, in this order: its `holds` lines in place of the ones
    /// it has (`connections`), its other lines kept.
    func setHolds(_ schemaId: String, _ holds: [String]) {
        if case .hold(let index)? = selectedRow, index >= holds.count { selectedRow = nil }
        guard let store = schema(schemaId) else { return }
        write { try tool("card_update", target: cardPath(schemaId), value: ["connections": lines(store, replacing: Line.holds, with: holds)]) }
    }

    var stats: (schemas: Int, fields: Int, relations: Int, depth: Int) {
        guard let detail else { return (0, 0, 0, 0) }
        return (detail.schemas.count,
                detail.schemas.reduce(0) { $0 + countFields($1.fields) },
                detail.relations.count,
                detail.schemas.map { maxDepth($0.fields) }.max() ?? 0)
    }
}
