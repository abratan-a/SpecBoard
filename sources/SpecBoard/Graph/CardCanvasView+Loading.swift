import AppKit
import QuartzCore

extension CardCanvasView {
    // MARK: - Loading a project

    /// How the section ghost `id` drawn now has its head drawn.
    func sectionGhostLook(of id: String) -> SectionGhosts.Look? { sectionGhostLooks[id] }
    /// `keepIfSame`: nothing rebuilt when all it draws from is what it drew last (`drawsSame`) — a project read
    /// again for a write elsewhere (the board, another branch) brings back the same section; only the cards whose
    /// faces are read from the whole tree are asked again (`keepDrawing`).
    func show(_ detail: ProjectDetail, filters: GraphFilters = GraphFilters(), fit: Bool = false,
              surroundings: Surroundings = Surroundings(), settings: LayoutSettings = .standard,
              cardWidth: CGFloat = CardGeometry.cardWidth, marks: BranchMarks = BranchMarks(), keepIfSame: Bool = false) {
        if keepIfSame, !fit, drawsSame(detail, filters: filters, surroundings: surroundings, settings: settings,
                                       cardWidth: cardWidth, marks: marks) {
            keepDrawing(detail)
            return
        }
        DiagramTimes.measure("show") {
            showing(detail, filters: filters, fit: fit, surroundings: surroundings, settings: settings,
                    cardWidth: cardWidth, marks: marks)
        }
    }

    /// Whether `show` would draw from what it drew from last: every one of its inputs the same — the project's
    /// update time aside, which is not drawn and changes with a write in any tree — and nothing moved or sized
    /// here by hand since, which a write not read back yet (or refused) would otherwise leave drawn. An input
    /// `show` takes is compared here too, or a change to it alone would not be drawn.
    private func drawsSame(_ detail: ProjectDetail, filters: GraphFilters, surroundings: Surroundings,
                           settings: LayoutSettings, cardWidth: CGFloat, marks: BranchMarks) -> Bool {
        guard let shown = self.detail, !heldByHand, shownParts == drawsParts,
              shownSketches == drawsSketches else { return false }
        return settings == self.settings && cardWidth == self.cardWidth && marks == self.marks
            && Self.effective(filters).drawing(with: detail.lineKinds) == self.filters
            && surroundings == self.surroundings
            && Self.drawnAlike(shown, detail)
    }

    /// Two reads of a project alike in all a diagram draws: all but the time it was last written.
    static func drawnAlike(_ a: ProjectDetail, _ b: ProjectDetail) -> Bool {
        guard a.project.id == b.project.id else { return false }
        var (a, b) = (a, b)
        a.project.updatedAt = ""
        b.project.updatedAt = ""
        return a == b
    }

    /// The same drawn again, from a read alike (`drawsSame`): the read kept, and the cards drawn as their
    /// documents' pages or as ui parts asked for their faces again, as a redraw would — those are read from the
    /// whole tree and may name what changed.
    private func keepDrawing(_ detail: ProjectDetail) {
        self.detail = detail
        withoutAnimation {
            for id in drawnIds where isDocument(id) || isPart(id) { drawCard(id, scale: wantedScale(id)) }
        }
    }

    private func showing(_ detail: ProjectDetail, filters: GraphFilters, fit: Bool, surroundings: Surroundings,
                         settings: LayoutSettings, cardWidth: CGFloat, marks: BranchMarks) {
        heldByHand = false
        droppedAt = [:]
        shownParts = drawsParts
        shownSketches = drawsSketches
        self.marks = marks
        // Only a different project is worth fitting to. Re-reading the same one happens
        // after every write, and pulling the view back to the whole diagram each time
        // takes it away from whatever was being worked on.
        let arrived = self.detail?.project.id != detail.project.id
        self.detail = detail
        let directory = detail.directory
        tree = detail.schemas.first.map { directory.treeWord(of: $0) }
        self.settings = settings
        self.cardWidth = cardWidth
        CardGeometry.maxRows = settings.size.rows
        self.filters = Self.effective(filters).drawing(with: detail.lineKinds)
        schemasById = Dictionary(uniqueKeysWithValues: detail.schemas.map { ($0.id, $0) })
        self.surroundings = surroundings
        outsiders = Dictionary(surroundings.schemas.map { schema in
            var named = schema
            named.name = surroundings.names[schema.id] ?? schema.name
            return (schema.id, named)
        }, uniquingKeysWith: { first, _ in first })
        let reals = Dictionary((detail.schemas + surroundings.schemas).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        throughGhosts = Dictionary(surroundings.everyGhost.compactMap { ghost in
            guard let card = ghost.resolvesTo.flatMap({ reals[$0] }) else { return nil }
            var named = card
            named.name = surroundings.ghostNames[ghost.id] ?? ghost.name
            return (ghost.id, named)
        }, uniquingKeysWith: { first, _ in first })
        ghostNodes = Dictionary(surroundings.ghosts.map { ghost in
            (ghost.id, Self.box(for: ghost, reals: reals, problem: surroundings.ghostProblems[ghost.id]))
        }, uniquingKeysWith: { first, _ in first })
        goneNodes = Dictionary(surroundings.gone.filter { schemasById[$0.id] == nil }.map { ($0.id, $0) },
                               uniquingKeysWith: { first, _ in first })
        ghostLooks = Dictionary(surroundings.ghosts.map { ghost in
            (ghost.id, CardRenderer.GhostLook(title: surroundings.ghostTitles[ghost.id] ?? ghost.name,
                                              broken: ghost.resolvesTo.flatMap { reals[$0] } == nil))
        }, uniquingKeysWith: { first, _ in first })
        rebuild()
        if arrived || fit { fitToView() }
        layoutInPlace()
        drawUndrawn()
        // The pages of the cards it no longer shows are not drawn for it, nor their pictures held.
        DocSnapshots.shared.withdraw(owner: self, keeping: drawnIds)
        docShown = docShown.filter { drawnIds.contains($0.key) }
        partShown = partShown.filter { drawnIds.contains($0.key) && isPart($0.key) }
    }

    /// The filters as the canvas applies them: every card holds its value objects
    /// and enums in place (`Nesting.always`), whatever the filters were given.
    static func effective(_ filters: GraphFilters) -> GraphFilters {
        var out = filters
        out.nesting = .always
        return out
    }

    func apply(_ filters: GraphFilters) {
        let filters = Self.effective(filters).drawing(with: detail?.lineKinds ?? LineKinds())
        guard filters != self.filters else { return }
        let cardsMayHaveChanged = filters.frameKey != self.filters.frameKey
        self.filters = filters
        rebuild()
        // Switching which cards exist rearranges the whole diagram, so the old
        // viewport is pointing at nothing in particular. Only then is it worth
        // moving the view out from under the user.
        if cardsMayHaveChanged { fitToView() }
        drawUndrawn()
    }

    /// Where the view looks, to come back to: the diagram point in the middle
    /// of the panel, and the zoom — kept apart from the panel's size, which may differ
    /// when it comes back.
    struct Look: Hashable {
        var center: CGPoint
        var zoom: CGFloat
    }

    /// Where it looks now; nil before it has a size, when it is looking at nothing yet.
    var look: Look? {
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        return Look(center: toContent(CGPoint(x: bounds.midX, y: bounds.midY)), zoom: zoom)
    }

    /// Look where it looked before — at once, or once the panel has its size.
    func restore(_ look: Look) {
        guard bounds.width > 0, bounds.height > 0 else { pendingLook = look; return }
        center(on: look.center, zoom: look.zoom)
    }

    /// Select a card, moving the view only when it is not on screen — coming back to a
    /// diagram from the card's editor leaves the view where it was. `whole`: moved unless all of
    /// it is on screen, as little as takes it in, the zoom kept — a card just put on the diagram is
    /// seen entire where it went, and what was being looked at stays as near as it can.
    func reveal(_ schemaId: String, whole: Bool = false) {
        guard bounds.width > 0, bounds.height > 0, pendingLook == nil else { pendingReveal = (schemaId, whole); return }
        guard let box = boxes[schemaId] else { return }
        let previous = selectedSchemaId
        selectedSchemaId = schemaId
        raise(schemaId)
        selectField(schemaId, nil)
        withoutAnimation {
            if let previous, previous != schemaId {
                drawCard(previous, scale: wantedScale(previous))
            }
            drawCard(schemaId, scale: wantedScale(schemaId))
            syncPartOutlines()
        }
        if whole {
            if !visibleArea.contains(box) { scrollToWhole(box) }
        } else if !visibleArea.intersects(box) {
            center(on: CGPoint(x: box.midX, y: box.midY), zoom: zoom)
        }
    }

    /// The view moved, at the zoom it is at, as little as takes `box` in on each side it is off —
    /// `revealMargin` in, where there is room for it; its top or left end in view where it is longer
    /// than the panel, so its header is what is seen.
    private func scrollToWhole(_ box: CGRect) {
        let seen = visibleArea
        let margin = revealMargin / zoom
        // How far the part on screen moves along one side (content points).
        func shift(_ low: CGFloat, _ high: CGFloat, _ seenLow: CGFloat, _ seenHigh: CGFloat) -> CGFloat {
            let room = seenHigh - seenLow
            let pad = max(0, min(margin, (room - (high - low)) / 2))
            if high - low > room || low < seenLow { return low - pad - seenLow }
            if high > seenHigh { return high + pad - seenHigh }
            return 0
        }
        offset.x -= shift(box.minX, box.maxX, seen.minX, seen.maxX) * zoom
        offset.y -= shift(box.minY, box.maxY, seen.minY, seen.maxY) * zoom
        commitViewport()
    }

    /// Bring a card into view and select it — and mark `row` (`rowKey`) when one is given.
    /// References are the main way to move around a project, so following one has to actually
    /// go there.
    func focus(_ schemaId: String, row: String? = nil) {
        guard bounds.width > 0, bounds.height > 0, pendingLook == nil else {
            pendingFocus = (schemaId, row)
            return
        }
        guard let box = boxes[schemaId] else { return }
        let previous = selectedSchemaId
        selectedSchemaId = schemaId
        raise(schemaId)
        selectField(schemaId, row)

        // Close in if the diagram is zoomed out past reading distance, but never
        // pull back from a closer look the reader already chose.
        if zoom < rowPickZoom { zoom = rowPickZoom }
        offset = CGPoint(x: bounds.midX - (box.midX - origin.x) * zoom,
                         y: bounds.midY - (box.midY - origin.y) * zoom)

        withoutAnimation {
            if let previous, previous != schemaId {
                drawCard(previous, scale: wantedScale(previous))
            }
            drawCard(schemaId, scale: wantedScale(schemaId))
            syncPartOutlines()
            applyViewport()
        }
        onZoomChanged?(zoom)
        scheduleSettle()
    }

    /// Zoom a step about the middle of the viewport, for the toolbar's ± buttons.
    func nudgeZoom(_ factor: CGFloat) {
        setZoom(zoom * factor, anchor: CGPoint(x: bounds.midX, y: bounds.midY))
    }

    /// Everything derived from the project. Called when the project or the filters change —
    /// never when the viewport does.
    private func rebuild() {
        rebuilds += 1
        DiagramTimes.measure("rebuild") { rebuilding() }
        tellOverlaps()
    }

    private func rebuilding() {
        guard let detail else { return }
        let lookup = self.lookup
        mapGroups = surroundings.groups
        if let picked = pickedGroup, MapGroups.named(picked, in: mapGroups) == nil { pickedGroup = nil }
        if let receiving = receivingGroup, MapGroups.named(receiving, in: mapGroups) == nil { receivingGroup = nil }

        // Value objects and enums have no card of their own; the ones this section
        // placed — kept or for now — are drawn whole.
        let placedHere = detail.schemas.filter { surroundings.here.contains($0.id) }
        let own = visibleSchemas(detail, filters) + placedHere
        let ownIds = Set(own.map(\.id))
        // Its card ghosts: boxes of its own, where each sits, the card it leads to drawn
        // whole — as that card's kind is let in by the switches. The card each leads to is
        // drawn there, not again beside the section; the lines to it land on the ghost.
        let ghostBoxes = surroundings.ghosts.compactMap { ghost -> SchemaNode? in
            guard let box = ghostNodes[ghost.id] else { return nil }
            return ghostLooks[ghost.id]?.broken == true || filters.kinds.contains(box.kind) ? box : nil
        }
        let ghostIds = Set(ghostBoxes.map(\.id))
        var standIns: [String: String] = [:]
        for ghost in surroundings.ghosts where ghostIds.contains(ghost.id) {
            guard let card = ghost.resolvesTo, !ownIds.contains(card), standIns[card] == nil else { continue }
            standIns[card] = ghost.id
        }
        // The other sections' cards: the references and consumers the switches let
        // in. Another section's value object or enum is inside the card that holds
        // it, like this section's own: it comes as a card only when placed.
        // In a section with sections inside, also its children's cards that link to
        // one another's: the line between them is drawn too (design-sections §6).
        let childLinks = surroundings.across.filter {
            !surroundings.references.contains($0) && !surroundings.consumers.contains($0)
        }
        let shown = ((filters.outsideReferences ? surroundings.references : [])
            + (filters.outsideConsumers ? surroundings.consumers : []) + childLinks)
            .filter { outsiders[$0].map { $0.kind != .value && $0.kind != .enum } ?? false }
            .filter { standIns[$0] == nil }
        let outsideIds = surroundings.forNow.filter { !shown.contains($0) && standIns[$0] == nil } + shown
        // What the merge takes away: where main puts it, as the cards of the section are.
        let goneBoxes = surroundings.gone.compactMap { goneNodes[$0.id] }
        let goneIds = Set(goneBoxes.map(\.id))
        visible = own + ghostBoxes + goneBoxes + outsideIds.compactMap { outsiders[$0] }
        applyFoldDefault(to: visible, lookup: lookup)
        forms = Dictionary(visible.map { ($0.id, markedForm($0)) },
                           uniquingKeysWith: { a, _ in a })
        rows = GraphEdges.index(visible, lookup: lookup, filters: filters,
                                scroll: cardScroll, folds: cardFolds, tree: tree, forms: forms)
        // Read back what each card settled on. `cardRows` clamps, so a card that
        // lost rows to a filter keeps a legal offset instead of an empty window.
        for (id, card) in rows where cardScroll[id] != nil {
            cardScroll[id] = card.content.first
        }
        cardScroll = cardScroll.filter { rows[$0.key] != nil && $0.value > 0 }

        // Lines are about this section: one end on its own card — or, in a section
        // with sections inside, between two of its children. Resolved against the
        // whole project, with the names each card's own section gives them.
        let everything = detail.schemas + surroundings.schemas
        let childOf = surroundings.children
        // The section's own names: its cards, and its card ghosts — between two of them a
        // line is about the section too.
        let named = ownIds.union(ghostIds)
        func aboutHere(_ relation: Relation) -> Bool {
            if ownIds.contains(relation.fromSchemaId) || ownIds.contains(relation.toSchemaId) { return true }
            if named.contains(relation.fromSchemaId) && named.contains(relation.toSchemaId) { return true }
            guard let from = childOf[relation.fromSchemaId], let to = childOf[relation.toSchemaId] else { return false }
            return from != to
        }
        // The project's lines, put on what is drawn here (`GraphEdges.placed`).
        let holders = GraphEdges.Holders(detail, more: everything + surroundings.inside)
        // The section's own lines and the rest of the project's (`Surroundings.lines`).
        let lines = detail.relations + surroundings.lines
        // None to or from what the merge takes away: it is gone, and its lines with it.
        func notGone(_ relation: Relation) -> Bool {
            !goneIds.contains(relation.fromSchemaId) && !goneIds.contains(relation.toSchemaId)
        }
        var relations = GraphEdges.placed(lines, visible: visible, rows: rows, filters: filters,
                                          holders: holders, standIns: standIns)
            .filter(aboutHere).filter(notGone)
        // Asked with nothing hidden, before the other sections' cards are folded: the kinds
        // the legend can switch. With nothing hidden, the same lines as above.
        var unfiltered = filters
        unfiltered.hiddenLines = []
        let nothingHidden = unfiltered == filters
        let unfilteredLines = nothingHidden ? relations
            : GraphEdges.placed(lines, visible: visible, rows: rows, filters: unfiltered, holders: holders, standIns: standIns)
                .filter(aboutHere).filter(notGone)
        let available = Set(unfilteredLines.map(\.line))
        // How tall a section ghost is stacked: by the kinds drawn from the start, as the core counts it.
        let stacking = filters.forStacking(with: detail.lineKinds)
        let stackedAsDrawn = stacking == filters
        let stackingLines = stackedAsDrawn ? relations
            : GraphEdges.placed(lines, visible: visible, rows: rows, filters: stacking, holders: holders, standIns: standIns)
                .filter(aboutHere).filter(notGone)
        // Another section's card is there for its line. With the line switched off
        // it would stand alone saying nothing. A card ghost, and a card put there for a
        // look, stays whether or not a line reaches it, and is drawn whole.
        let whole = Set(surroundings.forNow).union(ghostIds)
        let linked = Set(relations.flatMap { [$0.fromSchemaId, $0.toSchemaId] }).union(whole)
        visible.removeAll { !ownIds.contains($0.id) && !linked.contains($0.id) && !goneIds.contains($0.id) }
        // The rest go into one card per section, holding only what is pointed at,
        // nested under the card it belongs to.
        let folded = SectionGhosts.fold(relations, own: ownIds, whole: whole, schemas: everything,
                                       names: surroundings.names, projectId: detail.project.id,
                                       groups: childOf, titles: surroundings.childNames)
        relations = folded.relations
        // The same folded with the kinds drawn from the start: how tall each section ghost is stacked.
        let wholeFold = stackedAsDrawn ? folded
            : SectionGhosts.fold(stackingLines, own: ownIds, whole: whole, schemas: everything,
                                 names: surroundings.names, projectId: detail.project.id,
                                 groups: childOf, titles: surroundings.childNames)
        sectionGhostRows = Dictionary(wholeFold.cards.map { card in
            let content = cardRows(card, lookup: lookup, inlineReuse: filters.nesting.nests(card.id),
                                   folded: cardFolds[card.id] ?? [], tree: tree,
                                   form: cardForm(card, settings: settings, cardWidth: cardWidth))
            return (card.id, Grid.rows(forHeight: Double(CardRenderer.height(of: content))))
        }, uniquingKeysWith: { a, _ in a })
        // A working directory's folders: a box each, whether or not a line reaches into it.
        let foldedIds = Set(folded.cards.map(\.id))
        let folderBoxes = surroundings.folders.filter { !foldedIds.contains($0.id) }.map { folder in
            var box = SchemaNode(id: folder.id, projectId: detail.project.id, name: folder.name, label: "", kind: .entity,
                                 description: "", tags: [], metadata: [:], rules: [], absentFields: [],
                                 discriminator: nil, enumOpen: false, posX: nil, posY: nil, pinned: false,
                                 sortOrder: 0, fields: [], values: [])
            box.ownKind = WorkDirIds.directoryKind
            return box
        }
        missingFolders = surroundings.missingFolders
        visible = visible.filter { ownIds.contains($0.id) || whole.contains($0.id) || goneIds.contains($0.id) }
            + folded.cards + folderBoxes
        sectionGhostNodes = Dictionary((folded.cards + folderBoxes).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        sectionGhostSides = folded.referenced
        sectionGhostLooks = Dictionary(folded.cards.compactMap { card in
            SectionGhosts.look(of: card.id, in: detail).map { (card.id, $0) }
        }, uniquingKeysWith: { a, _ in a })
        forms = Dictionary(visible.map { ($0.id, markedForm($0)) },
                           uniquingKeysWith: { a, _ in a })
        rows = GraphEdges.index(visible, lookup: lookup, filters: filters,
                                scroll: cardScroll, folds: cardFolds, tree: tree, forms: forms)
        outsideCards = Set(visible.map(\.id)).subtracting(ownIds).subtracting(ghostIds).subtracting(goneIds)
        // What a region picked and is no longer drawn, let go.
        picks.formIntersection(Set(visible.map(\.id)))
        ghostCards = ghostIds.intersection(visible.map(\.id))
        goneCards = goneIds.intersection(visible.map(\.id))

        var contents: [String: CardContent] = [:]
        for s in visible {
            contents[s.id] = rows[s.id]?.content ?? cardRows(
                s, lookup: lookup, inlineReuse: filters.nesting.nests(s.id), tree: tree)
        }
        // Where each card sits, in grid units (§12): its own place — drawn there as it
        // is, however tall it has grown — or, for one with none yet, the first free
        // cell. That one is drawn there, not written.
        boxes = [:]
        var taken: [GridRect] = []
        var unplaced: [SchemaNode] = []
        // A card with no place keeps out of the groups' frames: it does not join one by itself.
        let frames = mapGroups.map(\.cells)
        // A card ghost sits where it was put, as a card does.
        for s in visible where ownIds.contains(s.id) || ghostIds.contains(s.id) || goneIds.contains(s.id) {
            guard let content = contents[s.id] else { continue }
            // Dropped here since it was last read: where it was let go, not where the read still has it.
            let at: GridPoint
            if let dropped = droppedAt[s.id] {
                at = dropped
            } else if let x = s.posX, let y = s.posY {
                at = Grid.nearest(x: x, y: y)
            } else {
                unplaced.append(s)
                continue
            }
            let size = boxSize(s.id, content)
            boxes[s.id] = CGRect(origin: points(at), size: size)
            taken.append(gridRect(of: boxes[s.id]!))
        }
        for s in unplaced {
            guard let content = contents[s.id] else { continue }
            let at = settings.nextSpot(avoiding: taken + frames)
            let size = boxSize(s.id, content)
            boxes[s.id] = CGRect(origin: points(at), size: size)
            taken.append(gridRect(of: boxes[s.id]!))
        }
        placeOutsideCards(contents, taken: taken)

        edges = GraphEdges.merge(relations)
        buildNeighbours()

        let bounds = GraphEdges.bounds(extentBoxes)
        origin = bounds.origin
        contentSize = bounds.size

        withoutAnimation {
            contentLayer.bounds = CGRect(origin: .zero, size: contentSize)
            syncGrid()
            syncCardLayers()
            syncFrameLayers()
            syncGroupLayers()
            syncEdgeLayers()
            // Both point at a row that may no longer be where it was, or exist.
            hoverRowLayer.isHidden = true
            selectedRowLayer.isHidden = true
            hoveredRow = nil
            hideHandle()
            connectLayer.frame = CGRect(origin: .zero, size: contentSize)
            applyViewport()
        }
        if let id = selectedSchemaId { selectField(id, selectedFieldId) }
        onEdgeCountChanged?(edges.count)
        onKindsChanged?(available)
    }

    /// The grid, faintly, like a spreadsheet's (§12): a line at every unit across
    /// and down, over what is on screen. Zoomed out until units are too close to
    /// tell apart, every fifth or tenth line only.
    func syncGrid() {
        guard detail != nil, !boxes.isEmpty else {
            gridLayer.path = nil
            return
        }
        gridLayer.frame = bounds
        let across = unit.width * zoom, down = unit.height * zoom
        func every(_ spacing: CGFloat) -> Int { [1, 2, 5, 10, 20, 50].first { spacing * CGFloat($0) >= 6 } ?? 100 }
        let stepX = every(across), stepY = every(down)
        // View x = (unit x - origin) * zoom + offset.
        let firstX = Int(((0 - offset.x) / zoom + origin.x) / unit.width / CGFloat(stepX)).advanced(by: -1) * stepX
        let firstY = Int(((0 - offset.y) / zoom + origin.y) / unit.height / CGFloat(stepY)).advanced(by: -1) * stepY
        let path = CGMutablePath()
        var column = firstX
        while true {
            let x = ((CGFloat(column) * unit.width - origin.x) * zoom + offset.x).rounded() + 0.5
            if x > bounds.width { break }
            if x >= 0 {
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: bounds.height))
            }
            column += stepX
        }
        var row = firstY
        while true {
            let y = ((CGFloat(row) * unit.height - origin.y) * zoom + offset.y).rounded() + 0.5
            if y > bounds.height { break }
            if y >= 0 {
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: bounds.width, y: y))
            }
            row += stepY
        }
        gridLayer.path = path
    }

    func restyleGrid() {
        gridLayer.strokeColor = theme.line2.withAlphaComponent(theme.isDark ? 0.28 : 0.4).cgColor
    }

    /// Where the other sections' cards go (§12): where this section's reader last
    /// put one, or else beside the section — the ones it points at down the right,
    /// the ones pointing at it down the left, in project order, at their own height —
    /// with room between for the lines.
    private func placeOutsideCards(_ contents: [String: CardContent], taken own: [GridRect]) {
        var taken = own
        let margin = settings.margin, aside = max(4, settings.margin)
        let rightX = own.isEmpty ? 0 : own.map { $0.x + $0.w }.max()! + aside
        let leftX = own.isEmpty ? -(Grid.cardColumns + aside) : own.map(\.x).min()! - aside - Grid.cardColumns
        let top = own.map(\.y).min() ?? 0
        var rightY = top, leftY = top
        func stack(at x: Int, from y: inout Int, height: Int) -> GridPoint {
            var at = GridPoint(x: x, y: y)
            while let hit = taken.first(where: {
                $0.intersects(settings.withMargin(GridRect(x: at.x, y: at.y, w: Grid.cardColumns, h: height)))
            }) {
                at.y = hit.y + hit.h + margin
            }
            y = at.y + height + margin
            return at
        }
        let cardGhostOnly = surroundings.forNow.filter {
            !surroundings.references.contains($0) && !surroundings.consumers.contains($0)
        }
        // Section cards: the ones this section points into on the right, the ones
        // pointing into it on the left, like the cards they stand for.
        let sectionGhosts = visible.map(\.id).filter(SectionGhosts.isGhost)
        let rightCards = sectionGhosts.filter { sectionGhostSides.contains($0) }
        let leftCards = sectionGhosts.filter { !sectionGhostSides.contains($0) }
        let order = surroundings.references + cardGhostOnly + rightCards + surroundings.consumers + leftCards
        func height(_ id: String) -> CGFloat { contents[id] == nil ? 0 : boxSize(id, contents[id]).height }
        /// Grid rows a box takes: a section ghost as tall as its rows with the kinds of line drawn from the start
        /// (`forStacking`), however it is drawn now — a kind switched on by hand moves no ghost and writes no place.
        func rows(_ id: String) -> Int {
            sectionGhostRows[id] ?? Grid.rows(forHeight: Double(height(id)))
        }
        var placed: [String: GridPoint] = [:]
        // Kept places first, so the others go around them — but not on this section's own cards: a card
        // placed since where one was kept (made through MCP, given the first free cell of the section's)
        // keeps its place, and the other goes beside the section again, as one with none kept does. A
        // section ghost this diagram stacked itself that has grown into a box before it goes down its
        // column under that box, and is kept there; one a hand put stays (the check says the overlap, and
        // tidying clears it).
        for id in order where outsideCards.contains(id) {
            let dropped = droppedAt[id]
            guard contents[id] != nil,
                  var at = dropped ?? surroundings.positions[id].map({ Grid.nearest(x: Double($0.x), y: Double($0.y)) })
            else { continue }
            let box = CGRect(origin: points(at), size: boxSize(id, contents[id]))
            var cell = gridRect(of: box)
            guard !own.contains(where: { $0.intersects(cell) }) else { continue }
            if SectionGhosts.isGhost(id) {
                cell.h = rows(id)
                if dropped == nil, !surroundings.pinned.contains(id) {
                    let from = at.y
                    while let hit = taken.first(where: { $0.intersects(settings.withMargin(cell)) }) {
                        cell.y = hit.y + hit.h + margin
                    }
                    at.y = cell.y
                    if at.y != from, !surroundings.temporary.contains(id) { placed[id] = at }
                }
            }
            boxes[id] = CGRect(origin: points(at), size: box.size)
            taken.append(cell)
        }
        for id in order where outsideCards.contains(id) && boxes[id] == nil && contents[id] != nil {
            let tall = rows(id)
            let right = surroundings.references.contains(id) || cardGhostOnly.contains(id) || rightCards.contains(id)
            let at = right ? stack(at: rightX, from: &rightY, height: tall) : stack(at: leftX, from: &leftY, height: tall)
            boxes[id] = CGRect(origin: points(at), size: boxSize(id, contents[id]))
            taken.append(gridRect(of: boxes[id]!))
            if !surroundings.temporary.contains(id) { placed[id] = at }
        }
        if !placed.isEmpty { onPlaceOutside?(placed) }
    }

    private func buildNeighbours() {
        var near: [String: Set<String>] = [:]
        for edge in edges {
            near[edge.from, default: []].insert(edge.to)
            near[edge.to, default: []].insert(edge.from)
        }
        neighbours = near
    }
}
