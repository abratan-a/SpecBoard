import AppKit
import QuartzCore

extension CardCanvasView {
    // MARK: - The selection mode

    /// The selection mode on or off; off, what was picked is let go.
    func setSelecting(_ on: Bool) {
        guard selecting != on else { return }
        selecting = on
        marquee = nil
        withoutAnimation { marqueeLayer.isHidden = true }
        if !on { pick([]) }
        onSelectingChanged?(on)
    }

    /// The boxes picked now, drawn so.
    func pick(_ ids: Set<String>) {
        let changed = picks.symmetricDifference(ids)
        picks = ids
        withoutAnimation {
            for id in changed where cardLayers[id] != nil { drawCard(id, scale: wantedScale(id)) }
            syncPartOutlines()
        }
    }

    /// The boxes the region from `a` to `b` takes (content coordinates): any of each, or with
    /// `whole` the whole of each. Not what a merge looked at takes away.
    func regionPicks(_ a: CGPoint, _ b: CGPoint, whole: Bool) -> Set<String> {
        let rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
        return Set(boxes.filter { id, box in
            !goneCards.contains(id) && (whole ? rect.contains(box) : rect.intersects(box))
        }.map(\.key))
    }

    /// The region drawn to where the pointer is now.
    func stretchMarquee() {
        guard let region = marquee, let dragPoint else { return }
        let to = toContent(dragPoint)
        marquee = (region.from, to)
        let rect = CGRect(x: min(region.from.x, to.x) - origin.x, y: min(region.from.y, to.y) - origin.y,
                          width: abs(to.x - region.from.x), height: abs(to.y - region.from.y))
        withoutAnimation {
            marqueeLayer.path = CGPath(rect: rect, transform: nil)
            marqueeLayer.isHidden = false
        }
    }

    /// The picked boxes put back under the pointer, as they were among themselves.
    func moveGroup() {
        guard let group = groupDrag, let dragPoint else { return }
        let content = toContent(dragPoint)
        let (dx, dy) = (content.x - group.grab.x, content.y - group.grab.y)
        for (id, was) in group.boxes { boxes[id] = was.offsetBy(dx: dx, dy: dy) }
        withoutAnimation {
            for id in group.boxes.keys {
                cardLayers[id]?.frame = layerFrame(id)
                followPart(id)
            }
            cutEdges(curved: true, moving: Set(group.boxes.keys))
            updateOffscreenHints()
        }
    }

    /// The picked boxes let go: on the cells nearest where they were dropped, kept as they were among
    /// themselves — or, too close to a box left where it is, the nearest place clear of them all (as
    /// MCP's `move` puts them; not where the diagram keeps places as written) — each written as a card
    /// dropped by hand is.
    func dropGroup(_ group: (grab: CGPoint, boxes: [String: CGRect])) {
        guard let (first, was) = group.boxes.first, let now = boxes[first] else { return }
        let wanted = Grid.nearest(x: Double(now.minX / unit.width), y: Double(now.minY / unit.height))
        let start = gridRect(of: was)
        let moving = group.boxes.values.map { gridRect(of: $0) }
        let others = boxes.filter { group.boxes[$0.key] == nil && !goneCards.contains($0.key) }.map { gridRect(of: $0.value) }
        let by = (wanted.x - start.x, wanted.y - start.y)
        let (dx, dy) = keepsPlaces ? by : clearOffset(moving, avoiding: others, by: by)
        var placed: [(String, GridPoint)] = []
        for (id, was) in group.boxes {
            let at = GridPoint(x: gridRect(of: was).x + dx, y: gridRect(of: was).y + dy)
            boxes[id] = CGRect(origin: points(at), size: was.size)
            placed.append((id, at))
        }
        withoutAnimation {
            for id in group.boxes.keys {
                cardLayers[id]?.frame = layerFrame(id)
                followPart(id)
            }
            cutEdges()
        }
        heldByHand = true
        for (id, at) in placed {
            droppedAt[id] = at
            onMoveByHand?(id, at)
        }
    }

    /// How far a group of boxes moves: `by`, when none of them comes within the margin of `others`;
    /// else the nearest offset where all of them are clear (out to 40 cells; failing that, `by`).
    private func clearOffset(_ moving: [GridRect], avoiding others: [GridRect], by: (Int, Int)) -> (Int, Int) {
        func fits(_ dx: Int, _ dy: Int) -> Bool {
            moving.allSatisfy { r in
                let room = settings.withMargin(GridRect(x: r.x + dx, y: r.y + dy, w: r.w, h: r.h))
                return !others.contains { $0.intersects(room) }
            }
        }
        if fits(by.0, by.1) { return by }
        for ring in 1...40 {
            var best: (Int, Int)?
            var bestDistance = Int.max
            for dx in -ring...ring {
                for dy in -ring...ring where max(abs(dx), abs(dy)) == ring {
                    let distance = dx * dx + dy * dy
                    if distance < bestDistance, fits(by.0 + dx, by.1 + dy) {
                        best = (by.0 + dx, by.1 + dy)
                        bestDistance = distance
                    }
                }
            }
            if let best { return best }
        }
        return by
    }

    /// Which way the view should travel for a pointer at this point, and how fast.
    ///
    /// Zero anywhere but the margin, and ramped across it, so a card nudged near the
    /// edge creeps and one pressed into the corner moves at speed. The sign is the
    /// content's, not the pointer's: reaching past the right edge means the content
    /// has to come left.
    static func edgePull(_ point: CGPoint, in bounds: CGRect,
                         margin: CGFloat, speed: CGFloat) -> CGVector {
        func axis(_ v: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            guard high - low > margin * 2 else { return 0 }
            if v > high - margin { return -min(1, (v - (high - margin)) / margin) }
            if v < low + margin { return min(1, ((low + margin) - v) / margin) }
            return 0
        }
        return CGVector(dx: axis(point.x, bounds.minX, bounds.maxX) * speed,
                        dy: axis(point.y, bounds.minY, bounds.maxY) * speed)
    }

    /// The row aimed at in a card. A row is only a target when it is big enough to aim
    /// at; below that a press means the card, which is the thing the pointer could
    /// actually have been on.
    func aimedRow(at content: CGPoint, in id: String) -> CardRow? {
        guard zoom >= rowPickZoom, !isWhole(id), let index = row(at: content, in: id) else { return nil }
        return rows[id]?.content.rows[index]
    }

    /// Make whatever sits under this point the selection — the card, and the row aimed
    /// at marked — tell it (`onPick`), and say what it was.
    @discardableResult
    func select(at content: CGPoint) -> RowHit? {
        guard let id = schema(at: content) else { return nil }
        showLine(nil)
        showGroup(nil)

        let previous = selectedSchemaId
        selectedSchemaId = id
        withoutAnimation {
            if let previous, previous != id { drawCard(previous, scale: wantedScale(previous)) }
            drawCard(id, scale: wantedScale(id))
        }
        let hit = RowHit(card: id, row: aimedRow(at: content, in: id))
        selectField(id, hit.row.map(Self.rowKey))
        withoutAnimation { syncPartOutlines() }
        onPick?(hit)
        return hit
    }

    /// The cell the box `id` is kept at as last read, or last dropped here: a card's, a card ghost's or a gone
    /// card's own place; another section's card's or a section ghost's place on this diagram. Nil where none
    /// is kept — such a box is drawn where it would go, and is written when dragged and let go there.
    func keptCell(of id: String) -> GridPoint? {
        if let dropped = droppedAt[id] { return dropped }
        if let card = drawnCard(id) {
            guard let x = card.posX, let y = card.posY else { return nil }
            return Grid.nearest(x: x, y: y)
        }
        return surroundings.positions[id].map { Grid.nearest(x: Double($0.x), y: Double($0.y)) }
    }

    /// Put the dragged card back under the pointer.
    ///
    /// Read from the pointer's *content* position, which is why this also works while
    /// the view is scrolling underneath a hand that is holding still: the view point
    /// is the same and the content point is not.
    func moveDraggedCard() {
        guard let drag, let dragPoint else { return }
        let content = toContent(dragPoint)
        boxes[drag.id] = CGRect(x: drag.box.minX + content.x - drag.grab.x,
                                y: drag.box.minY + content.y - drag.grab.y,
                                width: drag.box.width, height: drag.box.height)
        withoutAnimation {
            cardLayers[drag.id]?.frame = layerFrame(drag.id)
            followPart(drag.id)
            cutEdges(curved: true, moving: [drag.id])          // only geometry, and only because a card moved
            dragMoved = true
            updateOffscreenHints()
        }
        showReceiving(of: boxes[drag.id])
    }

    func updateEdgeScroll() {
        guard drag != nil || marquee != nil || groupDrag != nil || frameDrag != nil, let dragPoint,
              Self.edgePull(dragPoint, in: bounds,
                            margin: edgeMargin, speed: edgeSpeed) != .zero else {
            stopEdgeScroll()
            return
        }
        guard edgeLink == nil else { return }
        let link = displayLink(target: self, selector: #selector(edgeTick))
        link.add(to: .main, forMode: .common)
        edgeLink = link
    }

    func stopEdgeScroll() {
        edgeLink?.invalidate()
        edgeLink = nil
    }

    @objc private func edgeTick() {
        let done = probe.begin()
        defer { done() }

        guard drag != nil || marquee != nil || groupDrag != nil || frameDrag != nil, let dragPoint else { stopEdgeScroll(); return }
        let pull = Self.edgePull(dragPoint, in: bounds, margin: edgeMargin, speed: edgeSpeed)
        guard pull != .zero else { stopEdgeScroll(); return }

        // The view first, then the card — the card's new home is worked out from
        // where the pointer now sits in the content, which the pan just changed. A region
        // being drawn, or the picked boxes moved, go the same way.
        panBy(dx: pull.dx, dy: pull.dy)
        if drag != nil { moveDraggedCard() }
        if marquee != nil { stretchMarquee() }
        if groupDrag != nil { moveGroup() }
        if frameDrag != nil { moveFrames() }
    }

    /// What a review dot says when the pointer is on it. A part's (or a card's) head dot: the cards that changed
    /// after the part, one to a line with when, as the mock's dot says them, and the implementation lines whose
    /// code changed since they were recorded, under a line saying so. The dot at the left of a row: the lines that
    /// leave it. The dot is small, so it is reached from a little beyond it — at least 10 points of the view
    /// across, whatever the zoom.
    func reviewTip(at content: CGPoint, over id: String?) -> String? {
        guard let id, let card = drawnCard(id), card.showsReviewDot, let box = boxes[id] else { return nil }
        let dot = CardRenderer.reviewDotRect(in: box.size).offsetBy(dx: box.minX, dy: box.minY)
        let reach = max(2, (10 / zoom - dot.width) / 2)
        if dot.insetBy(dx: -reach, dy: -reach).contains(content) {
            let code = card.codeReview.filter(\.isChanged)
            return (card.review.map(\.line) + (code.isEmpty ? [] : CardRenderer.codeTip(code))).joined(separator: "\n")
        }
        guard let shown = rows[id]?.content else { return nil }
        for (row, lines) in CardRenderer.codeRows(card, rows[id] ?? CardIndex(shown)).sorted(by: { $0.key < $1.key }) {
            let rowDot = CardRenderer.codeDotRect(row: row, in: shown).offsetBy(dx: box.minX, dy: box.minY)
            if rowDot.insetBy(dx: -reach, dy: -reach).contains(content) {
                return CardRenderer.codeTip(lines).joined(separator: "\n")
            }
        }
        return nil
    }

    /// The same for a point of the view, for the tests.
    func reviewTipAtViewPoint(_ point: CGPoint) -> String? {
        let content = toContent(point)
        return reviewTip(at: content, over: schema(at: content))
    }

    /// What a data card drawn as a list says on the pointer: over its head's counts, each role's mark, the values
    /// it stands for and how many rows wear it; over a row, all of its text and its note, which the row may cut.
    func listTip(at content: CGPoint, over id: String?) -> String? {
        guard zoom >= rowPickZoom, let id, let card = drawnCard(id), let face = card.listFace, let box = boxes[id]
        else { return nil }
        if content.y < box.minY + CardGeometry.headerHeight {
            let inset = CGRect(x: box.minX, y: box.minY, width: box.width, height: CardGeometry.headerHeight)
                .insetBy(dx: 12, dy: 0)
            let kindWidth = (CardRenderer.instanceWord(card) as NSString).size(withAttributes: [.font: Typeface.system(10)]).width
            // Counts left out for the name: the whole head says them.
            guard !face.counts.isEmpty else { return nil }
            if let counts = CardRenderer.countsRect(face, in: inset, kindWidth: kindWidth, name: card.name),
               !counts.insetBy(dx: -4, dy: 0).contains(content) { return nil }
            return ListFaceRows.countsTip(face, values: ListFaceRows.markValues(card, lookup: lookup))
        }
        guard let index = row(at: content, in: id), let listed = rows[id]?.content.rows[index].listed else { return nil }
        let said = ListFaceRows.tip(listed)
        return said.isEmpty ? nil : said
    }

    /// The same for a point of the view, for the tests.
    func listTipAtViewPoint(_ point: CGPoint) -> String? {
        let content = toContent(point)
        return listTip(at: content, over: schema(at: content))
    }
}
