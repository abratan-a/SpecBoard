import CoreGraphics
import Foundation

extension AppModel {
    // MARK: - Sections

    /// The same three for the window, which parks a refusal in `lastError` rather
    /// than throwing it — and opens what it makes, like a new project. `type`: one of the kinds the
    /// parent's lists (the parent's first when nil), an actor's `figure`, and its own mark (`icon`),
    /// all in the one `section_create`.
    func createSection(name: String, parentId: String? = nil, type: String? = nil, figure: ActorFigure? = nil,
                       icon: SectionMark? = nil) {
        guard core != nil, let projectId = detail?.project.id, let detail else { return }
        do {
            let parent = parentId ?? detail.directory.home
            let name = PathText.trimmed(name)
            let path = detail.sections.contains(where: { $0.id == parent && $0.parentId == nil })
                ? PathText.quote(name) : PathText.child(detail.directory.full(section: parent), name)
            var value: [String: Any] = [:]
            if let type { value["type"] = type }
            if let written = figure?.written { value["figure"] = written }
            if let icon { value["icon"] = Self.written(icon) }
            try undoable { _ = try tool("section_create", target: path, value: value.isEmpty ? nil : value) }
            lastError = nil
            readWritten(projectId) { [weak self] in
                if let made = self?.detail?.sections.first(where: { $0.name == name && ($0.parentId ?? "") == parent }) {
                    self?.selectSection(made.id)
                }
            }
        } catch {
            lastError = ErrorText.said(error)
        }
    }

    /// Say what a section holds — and so what the sections inside it hold.
    /// A flow's nodes as the canvas left them: kept though unfinished — what is left
    /// to do is shown on the nodes — and refused only when wrong.
    /// `renamed`: a node renamed by this edit, from which name to which — the paths
    /// into it from elsewhere follow.
    ///
    /// Each node is a card inside the flow (`specboard://SpecBoard/Docs/Design:CardKinds`「flow のノード」), written
    /// with the tools one at a time — renamed (`card_update` of its `name`: the ways to it
    /// and the paths into it follow), made (`card_create` of `<flow>.<node>`), changed
    /// (`card_update` of what changed, its ways and what its rows name as its lines), let go
    /// of (`card_delete`: the ways to it from the others go with it).
    func setFlowNodes(_ flowId: String, _ nodes: [FlowNode], renamed: (from: String, to: String)? = nil,
                      then: (() -> Void)? = nil) {
        guard let flow = schema(flowId) else { return }
        // What the flow had, as this edit sees it: a node renamed by its new name and the ways
        // to it with it, the ways to a node let go of gone with it (the core takes them away).
        var before = flow.nodes
        if let renamed { before = (try? FlowEditing.rename(renamed.from, to: renamed.to, in: before)) ?? before }
        let wanted = Set(nodes.map(\.name))
        let removed = before.map(\.name).filter { !wanted.contains($0) }
        for name in removed { before = FlowEditing.remove(name, from: before) }
        let was = Dictionary(before.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        write {
            let flowPath = try cardPath(flowId)
            if let renamed, renamed.from != renamed.to {
                try tool("card_update", target: PathText.member(flowPath, renamed.from), value: ["name": renamed.to])
            }
            // Each new node made with its lines to what is there (what it reads and writes,
            // whom it sends to, its keys, the nodes already in the flow); a way to a node not
            // made yet is written once that node is (the core refuses a line to a card that is
            // not there).
            var there = Set(was.keys)
            var waiting: Set<String> = []
            for node in nodes where was[node.name] == nil {
                var value = nodeMade(flow, node)
                let lines = value["connections"] as? [[String: Any]] ?? []
                let ready = lines.filter { NodeWrite.ready($0, there: there) }
                if ready.isEmpty { value.removeValue(forKey: "connections") } else { value["connections"] = ready }
                if ready.count < lines.count { waiting.insert(node.name) }
                try tool("card_create", target: PathText.member(flowPath, node.name), value: value)
                there.insert(node.name)
            }
            for node in nodes {
                let value: [String: Any]?
                if let old = was[node.name] {
                    value = try nodeChange(flow, from: old, to: node)
                } else if waiting.contains(node.name) {
                    value = nodeMade(flow, node)["connections"].map { ["connections": $0] }
                } else {
                    value = nil
                }
                guard let value else { continue }
                try tool("card_update", target: PathText.member(flowPath, node.name), value: value)
            }
            for name in removed {
                try tool("card_delete", target: PathText.member(flowPath, name))
            }
        } then: { [weak self] in
            self?.followNodes(flowId, renamed: renamed)
            then?()
        }
    }

    /// A node of `kind` put on a flow's card map by hand (`FlowEditing.add`): right of `after`, or in the
    /// first free place; picked, and brought into view on `map` once drawn. Returns its name.
    @discardableResult
    func addNode(_ kind: String, after: String?, to flow: SchemaNode, showingOn map: CardCanvasController? = nil) -> String {
        let added = FlowEditing.add(kind, after: after, to: flow.nodes, margin: defaultSettings.margin)
        setFlowNodes(flow.id, added.nodes) { map?.revealAfterNextShow(FlowCardMap.id(added.name)) }
        selectNode(flow.id, added.name)
        return added.name
    }

    /// The flow's nodes as written, read: a node renamed takes its picked row and its draft along; one no
    /// longer there lets go of them.
    private func followNodes(_ flowId: String, renamed: (from: String, to: String)?) {
        guard selectedSchemaId == flowId || rowsDraft?.schemaId == flowId else { return }
        let names = Set(schema(flowId)?.nodes.map(\.name) ?? [])
        if let renamed {
            if case .node(renamed.from)? = selectedRow { selectedRow = .node(renamed.to) }
            if case .nodeStep(renamed.from, let path)? = selectedRow { selectedRow = .nodeStep(renamed.to, path) }
            if rowsDraft?.schemaId == flowId, rowsDraft?.node == renamed.from { rowsDraft?.node = renamed.to }
        }
        switch selectedRow {
        case .node(let name)? where selectedSchemaId == flowId && !names.contains(name),
             .nodeStep(let name, _)? where selectedSchemaId == flowId && !names.contains(name):
            selectedRow = nil
        default:
            break
        }
        if let draft = rowsDraft, draft.schemaId == flowId, !names.contains(draft.node) { rowsDraft = nil }
    }

    /// A flow's node as its card is made (`NodeWrite.made`), the paths its lines go to read
    /// from the flow's section.
    private func nodeMade(_ flow: SchemaNode, _ node: FlowNode) -> [String: Any] {
        guard let directory = detail?.directory else { return NodeWrite.made(node) { ($0, nil) } }
        let base = directory.sectionId(of: flow)
        return NodeWrite.made(node) { directory.lineEnd($0, from: base) }
    }

    /// What changed of a flow's node, as `card_update` writes it on the node's card.
    func nodeChange(_ flow: SchemaNode, from was: FlowNode, to now: FlowNode) throws -> [String: Any]? {
        guard let directory = detail?.directory else { return nil }
        let base = directory.sectionId(of: flow)
        return NodeWrite.changed(from: was, to: now) { directory.lineEnd($0, from: base) }
    }

    /// The shape a flow is drawn in unless asked otherwise.
    func setDiagram(_ flowId: String, _ shape: String) {
        write { try tool("card_update", target: cardPath(flowId), value: ["diagram": shape]) }
    }

    /// Picked on the flow's diagram, or let go of.
    func selectNode(_ flowId: String, _ name: String?) {
        if let name { selectRow(flowId, .node(name)) } else { clearRow() }
    }

    func renameSection(_ id: String, to name: String) {
        write { try tool("section_update", target: sectionPath(id), value: ["name": name]) }
    }

    /// A section's kind changed, from the property panel: one the kind of its parent lists. What is in it
    /// stays; an actor's figure goes once it is no actor.
    func setSectionType(_ id: String, to kind: String) {
        write { try tool("section_update", target: sectionPath(id), value: ["type": kind]) }
    }

    /// What an actor is, from the property panel.
    func setSectionFigure(_ id: String, to figure: ActorFigure) {
        write { try tool("section_update", target: sectionPath(id), value: ["figure": figure.rawValue]) }
    }

    /// A section's own mark, from the property panel: each part as given, a part not given taken off;
    /// nil takes the whole mark off, so it is drawn with its kind's.
    func setSectionMark(_ id: String, to mark: SectionMark?) {
        let empty = mark.map { $0.icon == nil && $0.color == nil } ?? true
        let icon: Any = empty ? NSNull() : Self.written(mark ?? SectionMark(), clearing: true)
        write { try tool("section_update", target: sectionPath(id), value: ["icon": icon]) }
    }

    /// A mark as `section_create` and `section_update` take it (`{name, color}`): a part not said left out,
    /// or — `clearing` — written null to take it off what is there.
    static func written(_ mark: SectionMark, clearing: Bool = false) -> [String: Any] {
        var out: [String: Any] = [:]
        for (key, part) in [("name", mark.icon), ("color", mark.color)] {
            if let part { out[key] = part } else if clearing { out[key] = NSNull() }
        }
        return out
    }

    /// A section's description, from the property panel.
    func describeSection(_ id: String, _ text: String) {
        write { try tool("section_update", target: sectionPath(id), value: ["description": text]) }
    }
}
