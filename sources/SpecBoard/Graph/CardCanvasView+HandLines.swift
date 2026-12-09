import AppKit
import QuartzCore

extension CardCanvasView {
    // MARK: - Lines picked and drawn by hand (overview §13)

    /// The handle shown on the row or header under the pointer, where a line may leave it —
    /// kept while the pointer is on it, half of which sits outside the card.
    func updateHandle(at content: CGPoint, over id: String?) {
        if let shown = handleAt, hypot(content.x - shown.point.x, content.y - shown.point.y) <= handleReach { return }
        guard zoom >= rowPickZoom, connectDrag == nil, drag == nil, groupDrag == nil, resizing == nil,
              let id, let canConnect else {
            hideHandle()
            return
        }
        let hit = RowHit(card: id, row: aimedRow(at: content, in: id))
        guard canConnect(hit), let point = anchor(of: hit) else {
            hideHandle()
            return
        }
        handleAt = (hit, point)
        withoutAnimation {
            handleLayer.position = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
            handleLayer.isHidden = false
        }
    }

    func hideHandle() {
        guard handleAt != nil || !handleLayer.isHidden else { return }
        handleAt = nil
        withoutAnimation { handleLayer.isHidden = true }
    }

    /// Where a row's or a header's handle sits: on the card's right edge, at its middle.
    func anchor(of hit: RowHit) -> CGPoint? {
        guard let box = boxes[hit.card] else { return nil }
        guard let row = hit.row else { return CGPoint(x: box.maxX, y: GraphEdges.headerAnchor(of: box)) }
        guard let card = rows[hit.card],
              let index = card.content.rows.firstIndex(where: { Self.rowKey($0) == Self.rowKey(row) }) else { return nil }
        return CGPoint(x: box.maxX, y: box.minY + rowOffset(index, in: card.content))
    }

    /// Where a row's or a header's handle sits, in the view: where つなぐ is shown from it.
    func anchorInView(of hit: RowHit) -> CGPoint? { anchor(of: hit).map(toView) }

    /// The line drawn nearest a point where no card is, within a few points of the view: the
    /// one its kind is drawn as, or another of the edge that is a card's line (what a text
    /// names is not one to pick).
    func line(at content: CGPoint) -> Relation? {
        let local = CGPoint(x: content.x - origin.x, y: content.y - origin.y)
        let reach = max(3, 6 / zoom)
        for edge in edges.reversed() {
            // A line waiting for its way is not drawn: where it ran before is not where it is.
            guard let shape = edgeLayers[edge.key], !shape.isHidden, let path = shape.path else { continue }
            // The band stroked below lies inside the line's box grown by the reach: a point outside it is not on
            // the line, and stroking every line on each press goes with the number of lines.
            guard path.boundingBoxOfPath.insetBy(dx: -reach, dy: -reach).contains(local) else { continue }
            let drawn = edge.vias.first { $0.fromSchemaId == edge.from } ?? edge.vias[0]
            guard let line = drawn.connection != nil ? drawn : edge.vias.first(where: { $0.connection != nil }) else { continue }
            linesStroked += 1
            let band = path.copy(strokingWithWidth: reach * 2, lineCap: .round, lineJoin: .round, miterLimit: 1)
            if band.contains(local) { return line }
        }
        return nil
    }

    /// The line `id` marked as picked — thicker, glowing — and the card picked here before
    /// let go; nil, none.
    func showLine(_ id: String?) {
        guard id != pickedLine else { return }
        if id != nil, let previous = selectedSchemaId {
            selectedSchemaId = nil
            withoutAnimation {
                drawCard(previous, scale: wantedScale(previous))
                syncPartOutlines()
            }
            selectField(previous, nil)
        }
        let before = pickedLine
        pickedLine = id
        // Only the line let go of and the one picked look different.
        withoutAnimation { restyleEdges(only: Set([before, id].compactMap { $0 })) }
    }

    /// A point of the drawn line `id` where no card covers it — its middle, else the nearest
    /// to it — in the view: for the tests, which press it.
    func viewPoint(ofLine id: String) -> CGPoint? {
        guard let edge = edges.first(where: { $0.vias.contains { $0.connection == id } }),
              let wire = wires[edge.key] else { return nil }
        func at(_ t: CGFloat) -> CGPoint {
            let p = wire.point(at: t)
            return CGPoint(x: p.x + origin.x, y: p.y + origin.y)
        }
        let tries: [CGFloat] = [0.5, 0.45, 0.55, 0.4, 0.6, 0.35, 0.65, 0.3, 0.7, 0.25, 0.75, 0.2, 0.8, 0.15, 0.85]
        let free = tries.map(at).first { point in !boxes.values.contains { $0.insetBy(dx: -4, dy: -4).contains(point) } }
        return free.map(toView)
    }

    /// Whether the line `id` is drawn marked as picked — for the tests.
    func isMarked(line id: String) -> Bool {
        edges.contains { edge in
            edge.vias.contains { $0.connection == id } && (edgeLayers[edge.key]?.lineWidth ?? 0) > 2
        }
    }

    /// The card under this point: the one in front, by the same order the drawing
    /// uses.
    /// What was removed is drawn where it was, never pressed: a press goes through it.
    func schema(at content: CGPoint) -> String? {
        if let part = partNote(at: content) { return part }
        return stack.last { boxes[$0]?.contains(content) == true && !goneCards.contains($0) }
    }

    /// Where a card sits, in content coordinates.
    func frame(ofCard id: String) -> CGRect? { boxes[id] }

    /// The mark a card's header and frame are drawn with: what the open branch did to it.
    func changeMark(ofCard id: String) -> ChangeMark? {
        goneCards.contains(id) ? .removed : marks.mark(for: id)
    }

    /// How a card is drawn, with what the open branch did to its rows marked on them: not on a card it made,
    /// which its frame says whole, nor on one it took away.
    func markedForm(_ card: SchemaNode) -> CardForm {
        var form = cardForm(card, settings: settings, cardWidth: cardWidth)
        if let parts = marks.parts[card.id], marks.changed.contains(card.id), !marks.made.contains(card.id) {
            form.marks = FaceMarks(parts)
        }
        return form
    }

    /// How many pairs of the boxes drawn overlap: what 整える would part. A ui section's parts may lie on one
    /// another, so none there; a group's frame is not a box.
    var overlaps: Int {
        guard !drawsParts else { return 0 }
        let drawn = boxes.filter { !goneCards.contains($0.key) }.map(\.value).map { $0.insetBy(dx: 0.5, dy: 0.5) }
        var count = 0
        for (i, a) in drawn.enumerated() {
            for b in drawn[(i + 1)...] where a.intersects(b) { count += 1 }
        }
        return count
    }

    func tellOverlaps() {
        let now = overlaps
        guard now != toldOverlaps else { return }
        toldOverlaps = now
        onOverlapsChanged?(now)
    }

    /// The rows a card draws now, and where its window is.
    func drawnRows(ofCard id: String) -> CardContent? { rows[id]?.content }

    /// The card under a point of the view, for the tests.
    func schemaAtViewPoint(_ point: CGPoint) -> String? { schema(at: toContent(point)) }

    /// Where a point of the content is in the view, for the tests.
    func viewPoint(ofContent point: CGPoint) -> CGPoint { toView(point) }

    /// Where a point of the view is in the content, for the tests.
    func contentPoint(ofView point: CGPoint) -> CGPoint { toContent(point) }

    /// Where a press on a drawn row's words lands — past its fold mark, left of any switch
    /// on its right — in the view, by the row's `rowKey`; nil when it is not drawn. For the
    /// tests, which press rows as a person does.
    func viewPoint(ofRow key: String, in id: String) -> CGPoint? {
        guard let box = boxes[id], let card = rows[id],
              let index = card.content.rows.firstIndex(where: { Self.rowKey($0) == key }) else { return nil }
        let row = card.content.rows[index]
        return toView(CGPoint(x: box.minX + 26 + CGFloat(row.depth) * 13, y: box.minY + rowOffset(index, in: card.content)))
    }

    /// The middle of a card's header, in the view — for the tests.
    func viewPoint(ofHeader id: String) -> CGPoint? {
        guard let box = boxes[id] else { return nil }
        return toView(CGPoint(x: box.minX + 30, y: box.minY + CardGeometry.headerHeight / 2))
    }

    /// How far forward a card is drawn.
    func drawnDepth(ofCard id: String) -> CGFloat? { cardLayers[id]?.zPosition }

    /// How far forward the selected row's mark is drawn, while it shows.
    var selectedRowDepth: CGFloat? { selectedRowLayer.isHidden ? nil : selectedRowLayer.zPosition }

    func restyleHighlights() {
        let theme = self.theme
        hoverRowLayer.backgroundColor = theme.ink.withAlphaComponent(0.10).cgColor
        selectedRowLayer.backgroundColor = theme.selection.cgColor
        selectedRowLayer.borderColor = theme.brass.cgColor
        selectedRowLayer.borderWidth = 1
        handleLayer.fillColor = theme.brass.cgColor
        handleLayer.strokeColor = theme.background.cgColor
        handleMark.strokeColor = theme.background.cgColor
        connectLayer.strokeColor = theme.brass.cgColor
        marqueeLayer.strokeColor = theme.brass.cgColor
        marqueeLayer.fillColor = theme.brass.withAlphaComponent(0.08).cgColor
    }

    /// Which drawn row sits under this point, if any. Rows past the cut are not
    /// drawn, so they cannot be pointed at.
    /// What a press at `content` does on a custom card's form, when it lands on
    /// a switch or an option — where the card draws them (`CardRenderer.drawForm`).
    func formPress(at content: CGPoint, in id: String) -> FormPress? {
        guard !isWhole(id), let box = boxes[id], let card = rows[id], let index = row(at: content, in: id),
              let form = card.content.rows[index].form else { return nil }
        let local = CGPoint(x: content.x - box.minX, y: content.y - box.minY)
        let rect = CGRect(x: 1.5, y: listTop(card.content) + CGFloat(index) * CardGeometry.rowHeight,
                          width: box.width - 3, height: CardGeometry.rowHeight)
        switch form {
        case .toggle:
            return CardRenderer.toggleRect(in: rect).insetBy(dx: -4, dy: -4).contains(local)
                ? .toggle(card.content.rows[index].path) : nil
        case .segments(let field, let options, _, let labels):
            // Said by its label, as it is drawn; where the options do not fit, a menu (`formMenu`).
            let label = Self.formLabel(card.content.rows[index], field)
            let shown = options.map { CardForm.Control.shown($0, labels) }
            guard CardRenderer.segmentsFit(in: rect, label: label, options: shown) else { return nil }
            let boxes = CardRenderer.segmentRects(in: rect, label: label, count: options.count)
            guard let at = boxes.firstIndex(where: { $0.contains(local) }) else { return nil }
            return .choose(field, options[at])
        case .menu:
            return nil
        }
    }

    /// What a row's control is said by: its label, else its field's name.
    private static func formLabel(_ row: CardRow, _ field: String) -> String {
        guard let label = row.step?.label, !label.isEmpty else { return field }
        return label
    }

    /// A menu a press opens on a card: a face's dropdown list, or a choice
    /// whose options do not fit its row — its field, its options, the one chosen, and its button
    /// in the card's content. Where the card draws it (`CardRenderer.drawMenu`).
    struct FormMenu: Equatable {
        var field: String
        var options: [String]
        var chosen: String
        var button: CGRect
        /// How each option is shown, when not as it is.
        var labels: [String: String] = [:]
    }

    func formMenu(at content: CGPoint, in id: String) -> FormMenu? {
        guard !isWhole(id), let box = boxes[id], let card = rows[id], let index = row(at: content, in: id),
              let form = card.content.rows[index].form else { return nil }
        let local = CGPoint(x: content.x - box.minX, y: content.y - box.minY)
        let rect = CGRect(x: 1.5, y: listTop(card.content) + CGFloat(index) * CardGeometry.rowHeight,
                          width: box.width - 3, height: CardGeometry.rowHeight)
        let (field, options, chosen, labels): (String, [String], String, [String: String])
        switch form {
        case .menu(let f, let o, let c, let l): (field, options, chosen, labels) = (f, o, c, l)
        case .segments(let f, let o, let c, let l)
            where !CardRenderer.segmentsFit(in: rect, label: Self.formLabel(card.content.rows[index], f),
                                            options: o.map { CardForm.Control.shown($0, l) }):
            (field, options, chosen, labels) = (f, o, c, l)
        default: return nil
        }
        let button = CardRenderer.menuRect(in: rect, label: Self.formLabel(card.content.rows[index], field))
        guard button.insetBy(dx: -2, dy: -3).contains(local) else { return nil }
        return FormMenu(field: field, options: options, chosen: chosen, button: button.offsetBy(dx: box.minX, dy: box.minY),
                        labels: labels)
    }

    /// The menu of `menu`'s options under its button, the one chosen checked: one chosen is
    /// pressed as an option is (`FormPress.choose`).
    func popUpFormMenu(_ menu: FormMenu, of id: String,
                               _ press: @escaping (String, FormPress) -> Void) {
        let list = NSMenu()
        for option in menu.options {
            list.addItem(ActionMenuItem(CardForm.Control.shown(option, menu.labels), on: option == menu.chosen) {
                press(id, .choose(menu.field, option))
            })
        }
        let under = viewPoint(ofContent: CGPoint(x: menu.button.minX, y: menu.button.maxY))
        list.popUp(positioning: nil, at: CGPoint(x: under.x, y: under.y + 2), in: self)
    }

    func row(at content: CGPoint, in schemaId: String) -> Int? {
        guard let box = boxes[schemaId], let card = rows[schemaId] else { return nil }
        let top = box.minY + listTop(card.content)
        let index = Int(((content.y - top) / CardGeometry.rowHeight).rounded(.down))
        guard index >= 0, index < card.content.rows.count else { return nil }
        return index
    }

    /// Give every untouched card its resting folds: each value object and enum it
    /// holds folded to one row with its name (`restingFolds`). A card someone has
    /// folded or opened keeps what they did.
    func applyFoldDefault(to schemas: [SchemaNode], lookup: @escaping SchemaLookup) {
        for s in schemas where !touchedCards.contains(s.id) {
            let resting = restingFolds(s, lookup: lookup)
            if resting.isEmpty { cardFolds.removeValue(forKey: s.id) }
            else { cardFolds[s.id] = resting }
        }
    }

    /// Fold or unfold one row of a card.
    ///
    /// The rows below it come and go, so the card is redrawn and its lines recut —
    /// a line whose row folded away lands on the row that hides it, which
    /// `nearestRow` already arranges.
    func toggleFold(_ schemaId: String, path: String) {
        var folds = cardFolds[schemaId] ?? []
        let opening = folds.contains(path)
        if opening { folds.remove(path) } else { folds.insert(path) }
        setFolds(schemaId, folds, reveal: opening ? path : nil)
    }

    /// Every row that has anything under it, or none at all.
    func foldAll(_ schemaId: String, _ folded: Bool) {
        guard let card = rows[schemaId] else { return }
        // Read off `all`, not the window: folding what is on screen and leaving the
        // rest is not what "すべて" means. Once folded, the rows that were expandable
        // deeper down are gone from `all` — so this is taken from the *unfolded*
        // shape, which is what the card would look like with nothing folded at all.
        let open = openRows(schemaId)
        setFolds(schemaId, folded ? Set(open.filter(\.expandable).map(\.path)) : [])
    }

    /// The card's rows with nothing folded, for deciding what "fold everything" means.
    private func openRows(_ schemaId: String) -> [CardRow] {
        guard let schema = drawnCard(schemaId) else { return [] }
        let lookup = self.lookup
        return cardRows(schema, lookup: lookup,
                        inlineReuse: filters.nesting.nests(schemaId), tree: tree).all
    }

    func canFold(_ schemaId: String) -> Bool {
        openRows(schemaId).contains(where: \.expandable)
    }

    /// `reveal`: the row just opened. A row opened at the foot of the window would open into the strip below
    /// it, so the window moves down to show what it opened, as far as it fits, the row staying in sight.
    private func setFolds(_ schemaId: String, _ folded: Set<String>, reveal: String? = nil) {
        touchedCards.insert(schemaId)
        guard cardFolds[schemaId] ?? [] != folded else { return }
        if folded.isEmpty { cardFolds.removeValue(forKey: schemaId) }
        else { cardFolds[schemaId] = folded }

        guard let schema = drawnCard(schemaId) else { return }
        let lookup = self.lookup
        var content = cardRows(schema, lookup: lookup,
                               inlineReuse: filters.nesting.nests(schemaId),
                               from: cardScroll[schemaId] ?? 0, folded: folded, tree: tree,
                               form: forms[schemaId] ?? CardForm())
        if let reveal, let index = content.all.firstIndex(where: { $0.path == reveal }) {
            let depth = content.all[index].depth
            let under = content.all[(index + 1)...].prefix { $0.depth > depth }.count
            content = content.scrolled(to: content.first(showing: index, through: index + under))
        }
        rows[schemaId] = CardIndex(content)
        cardScroll[schemaId] = content.first
        boxes[schemaId]?.size = boxSize(schemaId, content)
        withoutAnimation {
            cardLayers[schemaId]?.frame = layerFrame(schemaId)
            drawCard(schemaId, scale: CardRenderer.baseScale)
            cutEdges()
            selectField(schemaId, selectedFieldId)
            showHoveredRow(nil, nil)
        }
    }

    /// Whether this point is on a row's disclosure mark rather than on the row.
    func disclosure(at content: CGPoint, in schemaId: String) -> String? {
        guard zoom >= rowPickZoom, !isWhole(schemaId),
              let box = boxes[schemaId], let card = rows[schemaId],
              let index = row(at: content, in: schemaId),
              index < card.content.rows.count else { return nil }
        let candidate = card.content.rows[index]
        guard candidate.expandable else { return nil }

        let left = candidate.discloseLeft(from: box.minX)
        guard content.x >= left, content.x <= left + CardGeometry.discloseWidth else {
            return nil
        }
        return candidate.path
    }

    /// Move one card's window. Returns whether it had anywhere to go, so a card
    /// already at its end hands the gesture back rather than swallowing it.
    @discardableResult
    func scrollCard(_ schemaId: String, by delta: CGFloat) -> Bool {
        guard let card = rows[schemaId], card.content.hidden > 0 else { return false }

        // Swiping up reveals what is below, the way it does everywhere else.
        let carry = (cardScrollCarry[schemaId] ?? 0) - delta
        let steps = Int((carry / CardGeometry.rowHeight).rounded(.towardZero))
        cardScrollCarry[schemaId] = carry - CGFloat(steps) * CardGeometry.rowHeight
        guard steps != 0 else { return true }

        let next = min(max(0, card.content.first + steps), card.content.maxScroll)
        guard next != card.content.first else { return true }
        cardScroll[schemaId] = next

        guard let schema = drawnCard(schemaId) else { return false }
        let lookup = self.lookup
        let content = cardRows(schema, lookup: lookup,
                               inlineReuse: filters.nesting.nests(schemaId), from: next,
                               folded: cardFolds[schemaId] ?? [], tree: tree,
                               form: forms[schemaId] ?? CardForm())
        rows[schemaId] = CardIndex(content)
        // The half rows are kept whichever way rows are out of sight, so the box stays as it was; it is asked again
        // so that it is always the one the rows give.
        boxes[schemaId]?.size = boxSize(schemaId, content)
        withoutAnimation {
            cardLayers[schemaId]?.frame = layerFrame(schemaId)
            drawCard(schemaId, scale: CardRenderer.baseScale)
            // The rows moved, so every line anchored to one of them has to be recut —
            // and the two highlights are positions in the window, not in the field
            // list, so they have to be asked again too.
            cutEdges()
            selectField(schemaId, selectedFieldId)
            if let hoveredRow, hoveredRow.schemaId == schemaId {
                showHoveredRow(nil, nil)
            }
        }
        return true
    }

    private func rowRect(_ schemaId: String, _ index: Int) -> CGRect? {
        guard let box = boxes[schemaId], let card = rows[schemaId] else { return nil }
        let centre = box.minY + rowOffset(index, in: card.content)
        return CGRect(x: box.minX + 2, y: centre - CardGeometry.rowHeight / 2,
                      width: box.width - 4, height: CardGeometry.rowHeight)
            .offsetBy(dx: -origin.x, dy: -origin.y)
    }

    func showHoveredRow(_ schemaId: String?, _ index: Int?) {
        let next = zip([schemaId], [index]).compactMap { id, i -> (String, Int)? in
            guard let id, let i else { return nil }
            return (id, i)
        }.first

        if next?.0 == hoveredRow?.schemaId && next?.1 == hoveredRow?.index { return }
        hoveredRow = next.map { (schemaId: $0.0, index: $0.1) }

        withoutAnimation {
            guard let hoveredRow, let rect = rowRect(hoveredRow.schemaId, hoveredRow.index) else {
                hoverRowLayer.isHidden = true
                return
            }
            hoverRowLayer.frame = rect
            hoverRowLayer.zPosition = depth(ofCard: hoveredRow.schemaId) + Depth.hoverRow * depthStep
            hoverRowLayer.isHidden = false
        }
    }

    /// Mark a row of a card as picked: a field by its id, any other row by its path
    /// (`rowKey`) — nil, none.
    func selectField(_ schemaId: String, _ fieldId: String?) {
        selectedFieldId = fieldId
        withoutAnimation {
            guard let fieldId,
                  let card = rows[schemaId],
                  let index = card.content.rows.firstIndex(where: { Self.rowKey($0) == fieldId }),
                  let rect = rowRect(schemaId, index)
            else {
                selectedRowLayer.isHidden = true
                return
            }
            selectedRowLayer.frame = rect
            selectedRowLayer.zPosition = depth(ofCard: schemaId) + Depth.selectedRow * depthStep
            selectedRowLayer.isHidden = false
        }
    }

    /// Hover is not state.
    ///
    /// In the web build, making highlight a render dependency rebuilt all 163 cards
    /// and 304 edges on every pointer move — a 216ms median frame against 16.7ms
    /// over seven cards, for a change the browser resolved to eight nodes. Here it
    /// sets `opacity` on layers that already exist, and nothing is rebuilt at all.
    func applyHover(_ id: String?) {
        guard hovered != id else { return }
        hovered = id
        // A ui section is looked at as the screen its parts make: nothing fades, the part is outlined.
        guard !drawsParts else { return }

        withoutAnimation {
            guard let id else {
                for layer in cardLayers.values { layer.opacity = 1 }
                for key in edgeLayers.keys { fade(key, to: 1) }
                return
            }
            let near = neighbours[id] ?? []
            for (key, layer) in cardLayers {
                layer.opacity = (key == id || near.contains(key)) ? 1 : 0.18
            }
            for edge in edges {
                let touches = edge.from == id || edge.to == id
                fade(edge.key, to: touches ? 1 : 0.08)
            }
        }
    }

    /// A line and everything drawn as part of it.
    ///
    /// The mark at each end and the multiplicity beside it are layers of their own —
    /// the caps have to be filled while the line is stroked, and a dash must not dash
    /// the mark. Only the line itself was being dimmed, which left the diamonds and
    /// arrowheads of every hidden line sitting at full strength over a dimmed
    /// diagram, pointing at nothing a reader could follow.
    private func fade(_ key: String, to opacity: Float) {
        edgeLayers[key]?.opacity = opacity
        capLayers[key]?.opacity = opacity
        headLayers[key]?.opacity = opacity
        labelLayers[key]?.opacity = opacity
    }
}
