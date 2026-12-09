import CoreGraphics
import Foundation

extension AppModel {
    // MARK: - Placing, sizing and arranging cards

    /// A card a person dropped on a cell, in grid units (§12). Not a design change,
    /// so not in the change history — a locked main takes it too, whatever the box: the
    /// section's own cards and card ghosts, another section's cards and the cards summing a
    /// section up (`specboard://SpecBoard/Docs/Design:DesignBranches` §8). Another section's card is
    /// put where this section wants it, and nowhere else: its own section keeps its own place for it.
    func moveByHand(_ id: String, to point: GridPoint) {
        let spot = CGPoint(x: point.x, y: point.y)
        // A section ghost, and another section's card: where this section's diagram has it.
        if SectionGhosts.isGhost(id) || isOutside(id) {
            let section = shownSectionKey
            sectionPositions[section, default: [:]][id] = spot
            surroundings.positions[id] = spot
            if SectionGhosts.isGhost(id) {
                pinnedGhosts[section, default: []].insert(id)
                surroundings.pinned.insert(id)
            }
            try? place([box(id, on: section, at: point, pinned: true)])
            return
        }
        do {
            // The canvas has put the card there itself; re-reading would fight the hand. A
            // card ghost sits on its section's diagram as a card does (`places`, view "").
            try place([["item": id, "x": point.x, "y": point.y, "pinned": true]])
            if let index = detail?.schemas.firstIndex(where: { $0.id == id }) {
                detail?.schemas[index].posX = Double(point.x)
                detail?.schemas[index].posY = Double(point.y)
                detail?.schemas[index].pinned = true
            }
            if let index = detail?.ghosts.firstIndex(where: { $0.id == id }) {
                detail?.ghosts[index].posX = Double(point.x)
                detail?.ghosts[index].posY = Double(point.y)
                detail?.ghosts[index].pinned = true
            }
            if let index = surroundings.ghosts.firstIndex(where: { $0.id == id }) {
                surroundings.ghosts[index].posX = Double(point.x)
                surroundings.ghosts[index].posY = Double(point.y)
                surroundings.ghosts[index].pinned = true
            }
            lastError = nil
        } catch {
            lastError = ErrorText.said(error)
        }
    }

    /// What the diagram of `section` put by itself where it had no place — another section's
    /// card, a section ghost — kept there: what is drawn and what is kept stay the same, and MCP
    /// reads it (`section_read`'s `places`). Not pinned: a hand's place is. Not in a project that
    /// cannot be written (archived, or held by MCP); a locked main takes it, as it takes a box moved
    /// by hand.
    func keepPlaced(_ placed: [String: GridPoint], on section: String) {
        guard !isArchived, heldByMCP.isEmpty, section == shownSectionKey else { return }
        var boxes: [[String: Any]] = []
        for (id, at) in placed.sorted(by: { $0.key < $1.key }) {
            let spot = CGPoint(x: at.x, y: at.y)
            guard sectionPositions[section]?[id] != spot else { continue }
            sectionPositions[section, default: [:]][id] = spot
            surroundings.positions[id] = spot
            pinnedGhosts[section]?.remove(id)
            surroundings.pinned.remove(id)
            boxes.append(box(id, on: section, at: at, pinned: false))
        }
        guard !boxes.isEmpty else { return }
        try? place(boxes)
    }

    /// A box on a section's diagram as the window puts it (`places`): a section ghost by the
    /// section it sums up, a card by its id.
    private func box(_ id: String, on section: String, at: GridPoint, pinned: Bool) -> [String: Any] {
        guard SectionGhosts.isGhost(id) else {
            return ["view": section, "item": id, "x": at.x, "y": at.y, "pinned": pinned]
        }
        return ["view": section, "kind": "section", "item": String(id.dropFirst(SectionGhosts.prefix.count)),
                "x": at.x, "y": at.y, "pinned": pinned]
    }

    /// Whether a card pressed twice on the relation panel is written where it is: its kind says
    /// so (`on_double_click: edit_in_place`, a note) and the project may be
    /// written there. Otherwise the press goes where it points, as on any card.
    func canEditInPlace(_ id: String) -> Bool {
        guard !isReadOnly, let card = schema(id), let detail else { return false }
        return detail.cardKinds[card.kindName]?.onDoubleClick == "edit_in_place"
    }

    /// A flow's node dropped by hand on its canvas: where it sits, and nothing else of the
    /// flow — a locked main takes it too (`specboard://SpecBoard/Docs/Design:DesignBranches` §8, §11). On the cell
    /// asked for, or the nearest that keeps the margin clear of the other nodes.
    func moveNodeByHand(_ flowId: String, _ name: String, to point: GridPoint) {
        guard let flow = schema(flowId),
              let node = detail?.inner.first(where: { $0.container == flowId && $0.name == name }),
              let moved = FlowEditing.move(name, to: point, in: flow.nodes, margin: defaultSettings.margin)
                .first(where: { $0.name == name }),
              let at = moved.topLeft else { return }
        // A node is a card inside its flow: its box on the flow's card map, by its id.
        placeOnCardMap(flowId, kind: "card", item: node.id, at: at, moved: at != point)
    }

    /// A card a goal holds dropped by hand on the goal's card map (`GoalCardMap`): where it
    /// sits there — on the cell the canvas found clear — and nothing else of either card.
    func moveOnGoalMap(_ goalId: String, _ cardId: String, to point: GridPoint) {
        placeOnCardMap(goalId, kind: "card", item: cardId, at: point)
    }

    /// What sits on a card's own diagram — a flow's node, a goal's card — put where it was
    /// dropped (`places`, the card's id as the view): no history, and a locked main takes it
    /// too. Not read again: the canvas has put it there itself, as on a section's diagram
    /// (`moveByHand`); only what the window holds of where it is follows. `moved`: whether the
    /// canvas put it elsewhere — a node is put on the nearest cell clear of the others — and
    /// is to be drawn again where it is kept.
    private func placeOnCardMap(_ owner: String, kind: String, item: String, at: GridPoint, moved: Bool = false) {
        do {
            try ownWrite { try place([["view": owner, "kind": kind, "item": item, "x": at.x, "y": at.y, "pinned": true]]) }
            lastError = nil
        } catch {
            lastError = ErrorText.said(error)
            return
        }
        guard let index = detail?.schemas.firstIndex(where: { $0.id == owner }) else { return }
        if detail?.schemas[index].kind == .flow {
            if let inner = detail?.inner.firstIndex(where: { $0.id == item }) {
                detail?.inner[inner].posX = Double(at.x)
                detail?.inner[inner].posY = Double(at.y)
                if let name = detail?.inner[inner].name,
                   let node = detail?.schemas[index].nodes.firstIndex(where: { $0.name == name }) {
                    detail?.schemas[index].nodes[node].topLeft = at
                }
            }
        } else {
            detail?.schemas[index].itemPlaces[item] = at
        }
        if moved { dataGeneration += 1 }
    }

    /// A card sized by its corner on the diagram: its width alone, or both. The canvas has sized
    /// it itself; re-reading would only draw it again.
    func resizeByHand(_ id: String, to size: GridSize) {
        do {
            try ownWrite { _ = try tool("card_update", target: cardPath(id), value: ["size": ScreenWire.size(size)]) }
            if let index = detail?.schemas.firstIndex(where: { $0.id == id }) {
                detail?.schemas[index].size = size
            }
            lastError = nil
        } catch {
            lastError = ErrorText.said(error)
        }
    }

    /// A card's size from the property panel or the menu: nil, the project's.
    func setCardSize(_ id: String, _ size: GridSize?) {
        write { try tool("card_update", target: cardPath(id), value: ["size": ScreenWire.size(size)]) }
    }

    /// Whether 「中身に合わせて幅を決める」 measures `schema`: a card drawn as rows, whose rows the
    /// screen's fonts say the width of. Not a document, a page, a card its kind's face draws, nor a sketch or
    /// an image, which their text and their picture size.
    func fitsWidth(_ schema: SchemaNode) -> Bool {
        schema.sizable && schema.face == nil && schema.kind != .sketch && schema.kind != .image && !drawnAsDocument(schema, docView: defaultSettings.docView)
    }

    /// A card as wide as its header and every row it shows now, measured once in the screen's
    /// fonts and written as its width in cells (its height of its own kept): what it holds later
    /// does not change it.
    func fitWidth(_ id: String) {
        guard let detail, let schema = schema(id), fitsWidth(schema) else { return }
        let byId = Dictionary(detail.schemas.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let lookup: SchemaLookup = { byId[$0] }
        let content = cardRows(schema, lookup: lookup, inlineReuse: true,
                               folded: restingFolds(schema, lookup: lookup), tree: detail.directory.treeWord(of: schema))
        let natural = CardRenderer.naturalWidth(schema, content: content)
        setCardSize(id, GridSize(w: Self.cellsWide(natural, cardWidth: cardWidth), h: schema.size?.h))
    }

    /// How many cells across `points` takes on a map whose cards are `cardWidth` wide, rounded up,
    /// within what a card may be.
    static func cellsWide(_ points: CGFloat, cardWidth: CGFloat) -> Int {
        let cells = Int((points / CGFloat(Grid.unitWidth(cardWidth: Double(cardWidth)))).rounded(.up))
        return min(max(cells, GridSize.widths.lowerBound), GridSize.widths.upperBound)
    }

    /// How a structdoc reads on the diagram: rows, a document, or nil for the project's.
    func setDocView(_ id: String, _ view: String?) {
        write { try tool("card_update", target: cardPath(id), value: ["view": view ?? NSNull()]) }
    }

    /// An enum's 網羅でない (`open`): its values known, not all there are.
    func setEnumOpen(_ id: String, _ open: Bool) {
        write { try tool("card_update", target: cardPath(id), value: ["open": open]) }
    }

    /// Cards with no place yet — new, moved from another section, or copied onto a
    /// card — get one where there is room in their section (§12), under the
    /// shortest column at their real height, and it is written: an agent reads it
    /// next. A project that cannot be written keeps none; the canvas finds them room.
    func placeUnplaced() {
        guard let detail, core != nil,
              detail.schemas.contains(where: { $0.container == nil && ($0.posX == nil || $0.posY == nil) }) else { return }
        let byId = Dictionary(detail.schemas.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let lookup: SchemaLookup = { byId[$0] }
        let rows = defaultSettings.size.rows
        let directory = detail.directory
        var places: [(id: String, at: GridPoint)] = []
        // A card inside a container sits on its container's card map, not on the section's.
        let bySection = Dictionary(grouping: detail.schemas.filter { $0.container == nil }) { directory.sectionId(of: $0) }
        for (section, cards) in bySection {
            let docView = defaultSettings.docView
            var taken = cards.compactMap { card -> GridRect? in
                guard let x = card.posX, let y = card.posY else { return nil }
                return GridRect(x: Grid.units(x), y: Grid.units(y), w: cardGridColumns(card),
                                h: cardGridRows(card, lookup: lookup, rows: rows, docView: docView))
            }
            // Its card ghosts sit there too, each as big as the card it leads to.
            taken += directory.ghosts(in: section).compactMap { ghost -> GridRect? in
                guard let x = ghost.posX, let y = ghost.posY, let card = directory.reached(ghost) else { return nil }
                return GridRect(x: Grid.units(x), y: Grid.units(y), w: cardGridColumns(card),
                                h: cardGridRows(card, lookup: lookup, rows: rows, docView: docView))
            }
            // Its groups' frames too: a card given a place does not join one by itself.
            taken += (mapGroups[section] ?? []).map(\.cells)
            for card in cards where card.posX == nil || card.posY == nil {
                let at = defaultSettings.nextSpot(avoiding: taken, width: cardGridColumns(card))
                taken.append(GridRect(x: at.x, y: at.y, w: cardGridColumns(card),
                                      h: cardGridRows(card, lookup: lookup, rows: rows, docView: docView)))
                places.append((card.id, at))
            }
        }
        guard (try? place(places.map { ["item": $0.id, "x": $0.at.x, "y": $0.at.y, "pinned": false] })) != nil else { return }
        for (id, at) in places {
            guard let index = self.detail?.schemas.firstIndex(where: { $0.id == id }) else { continue }
            self.detail?.schemas[index].posX = Double(at.x)
            self.detail?.schemas[index].posY = Double(at.y)
        }
    }

    /// The cards goals hold with no place on their card maps — a project moved in, or not
    /// written since — given one by the core in the order each goal holds them
    /// (`place_unplaced`), and the project read again. A project that cannot be written keeps
    /// none; the canvas finds them room.
    func placeUnplacedOnGoalMaps(_ projectId: String, branch tree: String?) {
        guard let core, let detail,
              detail.schemas.contains(where: { goal in
                  goal.kind == .goal && goal.inside.contains { $0 != goal.id && goal.itemPlaces[$0] == nil }
              }),
              (try? core.request("place_unplaced", ["project": projectId, "branch": tree ?? ""])) != nil,
              let read = try? core.detail(projectId, branch: tree) else { return }
        // What the window placed itself is kept: only the goals' maps are taken from the core.
        var next = detail
        let maps = Dictionary(read.schemas.map { ($0.id, $0.itemPlaces) }, uniquingKeysWith: { a, _ in a })
        for index in next.schemas.indices where next.schemas[index].kind == .goal {
            next.schemas[index].itemPlaces = maps[next.schemas[index].id] ?? next.schemas[index].itemPlaces
        }
        self.detail = next
    }

    /// Every card as wide as the widest, as it first shows — for `auto` (§12). A card measured
    /// before and the same now keeps its width, while nothing it can show of another card changed:
    /// the names, the value objects it puts in its rows, the way documents are drawn.
    func measureCards() {
        guard let detail else { return }
        let settings = defaultSettings
        if let width = settings.size.width {
            cardWidth = CGFloat(width)
            return
        }
        var names = Hasher()
        names.combine(settings.docView)
        for schema in detail.schemas {
            names.combine(schema.id)
            names.combine(schema.name)
            if schema.kind == .value { names.combine(schema) }
        }
        let shown = names.finalize()
        let before = measured.shown == shown ? measured.widths : [:]
        let byId = Dictionary(detail.schemas.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let lookup: SchemaLookup = { byId[$0] }
        let directory = detail.directory
        var widths: [String: (node: SchemaNode, width: CGFloat)] = [:]
        var widest: CGFloat = 0
        for schema in detail.schemas
        where !CompactBox.isCompact(schema)
            && !(schema.sizable && schema.size != nil)
            && !(schema.kind.isWriting && drawnAsDocument(schema, docView: settings.docView))
            && !(schema.face != nil && schema.faceDrawsPage) {
            let width: CGFloat
            if let kept = before[schema.id], kept.node == schema {
                width = kept.width
            } else {
                let content = cardRows(schema, lookup: lookup, inlineReuse: true,
                                       folded: restingFolds(schema, lookup: lookup),
                                       tree: directory.treeWord(of: schema))
                width = CardRenderer.naturalWidth(schema, content: content)
            }
            widths[schema.id] = (schema, width)
            widest = max(widest, width)
        }
        measured = (shown, widths)
        cardWidth = min(max(widest, CGFloat(CardSize.widthRange.lowerBound)), CGFloat(CardSize.widthRange.upperBound))
    }

    /// How wide every card of `detail` is drawn by `settings`: the width set, or for `auto` the widest
    /// card's — the same for the window and for a picture (`MapPicture`).
    static func cardWidth(of detail: ProjectDetail, settings: LayoutSettings) -> CGFloat {
        if let width = settings.size.width { return CGFloat(width) }
        let byId = Dictionary(detail.schemas.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let lookup: SchemaLookup = { byId[$0] }
        let directory = detail.directory
        var widest: CGFloat = 0
        // A card with a width of its own keeps it (in cells, so it follows the measure); a writing
        // card drawn as a document is as wide as it is, so is a card its kind's face draws as a page,
        // and a working directory's file (`CompactBox`).
        for schema in detail.schemas
        where !CompactBox.isCompact(schema)
            && !(schema.sizable && schema.size != nil)
            && !(schema.kind.isWriting && drawnAsDocument(schema, docView: settings.docView))
            && !(schema.face != nil && schema.faceDrawsPage) {
            let content = cardRows(schema, lookup: lookup, inlineReuse: true,
                                   folded: restingFolds(schema, lookup: lookup), tree: directory.treeWord(of: schema))
            widest = max(widest, CardRenderer.naturalWidth(schema, content: content))
        }
        return min(max(widest, CGFloat(CardSize.widthRange.lowerBound)), CGFloat(CardSize.widthRange.upperBound))
    }

    /// 「整える」 and 「線に沿って並べ直す」 where they can run (`DiagramActions`, the band's 「整列」): nil where they
    /// cannot — not a section's map (a card's content map, a root, the settings), a ui section's or a working
    /// directory's map (the core does not tidy those), an archived project, a tree another hand holds, a merge
    /// looked at — and while one of them is running.
    var arrangeActions: ArrangeActions {
        guard canArrange else { return ArrangeActions() }
        return ArrangeActions(tidy: { [weak self] in self?.tidy() },
                              arrangeByLines: { [weak self] in self?.arrangeByLines() })
    }

    /// Whether the map on screen can be tidied or arranged now (`arrangeActions`).
    var canArrange: Bool {
        guard !arranging, detail != nil, let key = mapShownSection, canWriteGroups else { return false }
        guard let section = detail?.directory.section(id: key) else { return true }
        return section.kind != .ui && section.kindName != WorkDirIds.workdirKind
            && section.kindName != WorkDirIds.directoryKind
    }

    /// 「整える」: the core's `section_update` `tidy` on the map on screen, asked off the main thread so the window
    /// does not stop on a large map, then the project read again. The task, for what waits for it to be done.
    @discardableResult
    func tidy() -> Task<Void, Never>? {
        arrange(["tidy": true])
    }

    /// 「線に沿って並べ直す」: the core's `section_update` `arrange` along the lines on the map on screen — every box
    /// of it whatever a filter hides, or only what the group picked on it holds — asked off the main thread, then
    /// the project read again.
    @discardableResult
    func arrangeByLines() -> Task<Void, Never>? {
        arrange(["arrange": arrangeByLinesValue])
    }

    /// What 「線に沿って並べ直す」 asks the core to arrange: `by: lines`, with the group picked on the map on screen.
    var arrangeByLinesValue: [String: Any] {
        var value: [String: Any] = ["by": "lines"]
        if let picked = selectedGroup, picked.view == shownSectionKey {
            value["group"] = picked.name
        }
        return value
    }

    /// One `section_update` of the map on screen with `value`, asked off the main thread, then the project read
    /// again and the map drawn anew.
    private func arrange(_ value: [String: Any]) -> Task<Void, Never>? {
        guard canArrange, let core, let projectId = detail?.project.id,
              let target = try? sectionPath(shownSectionKey) else { return nil }
        var arguments = openTreeArgument
        arguments["project"] = projectId
        arguments["target"] = target
        arguments["value"] = value
        let call = arguments
        arranging = true
        return Task { [weak self] in
            do {
                _ = try await Task.detached(priority: .userInitiated) {
                    try core.request("tool", ["name": "section_update", "arguments": call])
                }.value
                guard let self else { return }
                self.arranging = false
                self.lastError = nil
                self.layoutGeneration += 1
                self.readWritten(projectId, now: true)
            } catch {
                self?.arranging = false
                self?.lastError = ErrorText.said(error)
            }
        }
    }
}
