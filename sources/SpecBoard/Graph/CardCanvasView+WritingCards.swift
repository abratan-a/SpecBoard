import AppKit
import QuartzCore

extension CardCanvasView {
    // MARK: - Writing cards

    /// How many document cards drawn over `area` (diagram points) still say their page is being
    /// drawn: what a picture of it waits for.
    func documentsPending(in area: CGRect) -> Int {
        docPending.filter { drawnIds.contains($0) && boxes[$0]?.intersects(area) == true }.count
    }

    /// A document card's body: its picture when taken — asked for otherwise, and the
    /// card drawn again once it is — zoomed and moved as far as it was.
    func documentBody(_ schema: SchemaNode, size: CGSize) -> CardRenderer.DocumentBody? {
        let id = schema.id
        guard let documentText else { return nil }
        let asking = docAwaiting.insert(id).inserted
        let face = documentText(schema, asking ? { [weak self] in
            self?.docAwaiting.remove(id)
            self?.redrawDocument(id)
        } : nil)
        let area = documentArea(id, size)
        let page: DocumentPage
        switch face {
        case .none:
            if asking { docAwaiting.remove(id) }
            return nil
        case .drawing:
            return CardRenderer.DocumentBody(image: nil, size: area.size)
        case .page(let made, let current):
            // Nothing to wait for: no call back was left.
            if asking, current { docAwaiting.remove(id) }
            page = made
        }
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let width = Int(area.width.rounded())
        // A card on screen is drawn before those that are not.
        let urgent = bounds.width > 0 && bounds.height > 0 ? boxes[id].map(visibleArea.intersects) ?? false : true
        // An SVG or HTML card's page fills the area, so it is drawn at its height too.
        let taken = DocSnapshots.shared.picture(page, width: area.width, height: area.height, dark: dark,
                                                scale: docSharp[id] ?? 1, urgent: urgent, owner: self, card: id,
                                                ready: { [weak self] in self?.redrawDocument(id) })
        guard let picture = taken ?? docShown[id].flatMap({ $0.width == width && $0.dark == dark ? $0.picture : nil }) else {
            return CardRenderer.DocumentBody(image: nil, size: area.size)
        }
        docShown[id] = (width, dark, picture)
        let shown = CGSize(width: area.width, height: picture.height)
        docPages[id] = shown
        let zoom = docZoom[id] ?? 1
        let offset = Self.clamp(docScroll[id] ?? .zero, page: shown, zoom: zoom, area: area.size)
        return CardRenderer.DocumentBody(image: picture.image, size: shown, zoom: zoom, offset: offset, cut: picture.cut,
                                         picture: picture.number)
    }

    /// Draw a document card again at the scale its layer has now.
    func redrawDocument(_ id: String) {
        guard let layer = cardLayers[id] else { return }
        withoutAnimation { drawCard(id, scale: layer.contentsScale) }
    }

    /// Whether a card is drawn as a document, to be moved and zoomed in with Option held.
    func isDocument(_ id: String) -> Bool { rows[id]?.content.document == true }

    /// Where a document card's picture is, in a card of `size`: under its header, or under the
    /// fields its kind's face puts above it.
    private func documentArea(_ id: String, _ size: CGSize) -> CGRect {
        CardRenderer.documentArea(size, rows: rows[id]?.content.rows.count ?? 0)
    }

    /// An offset kept to where the zoomed page still covers the card.
    static func clamp(_ offset: CGPoint, page: CGSize, zoom: CGFloat, area: CGSize) -> CGPoint {
        CGPoint(x: min(max(0, offset.x), max(0, page.width * zoom - area.width)),
                y: min(max(0, offset.y), max(0, page.height * zoom - area.height)))
    }

    /// The zoom and offset after zooming by `factor` about `anchor` (in the card's area):
    /// what is under the pointer stays under it. Never below the page across the card.
    static func zoomed(_ offset: CGPoint, zoom: CGFloat, by factor: CGFloat, about anchor: CGPoint,
                       page: CGSize, area: CGSize) -> (offset: CGPoint, zoom: CGFloat) {
        let next = min(max(1, zoom * factor), DocSnapshots.scales.last ?? 8)
        let ratio = next / zoom
        let moved = CGPoint(x: (offset.x + anchor.x) * ratio - anchor.x, y: (offset.y + anchor.y) * ratio - anchor.y)
        return (clamp(moved, page: page, zoom: next, area: area), next)
    }

    /// Move inside a document card, as the diagram is moved.
    func moveDocument(_ id: String, dx: CGFloat, dy: CGFloat) {
        guard let box = boxes[id], let page = docPages[id] else { return }
        let area = documentArea(id, box.size)
        let now = docScroll[id] ?? .zero
        let next = Self.clamp(CGPoint(x: now.x - dx, y: now.y - dy), page: page, zoom: docZoom[id] ?? 1, area: area.size)
        guard next != now else { return }
        docScroll[id] = next
        redrawDocument(id)
    }

    /// Zoom inside a document card about a point in the view. Once it settles,
    /// the picture is taken again as fine as the zoom needs.
    func zoomDocument(_ id: String, by factor: CGFloat, at point: CGPoint) {
        guard let box = boxes[id], let page = docPages[id] else { return }
        let area = documentArea(id, box.size)
        let content = toContent(point)
        let anchor = CGPoint(x: content.x - box.minX - area.minX, y: content.y - box.minY - area.minY)
        let (offset, zoom) = Self.zoomed(docScroll[id] ?? .zero, zoom: docZoom[id] ?? 1, by: factor,
                                         about: anchor, page: page, area: area.size)
        docScroll[id] = offset
        docZoom[id] = zoom
        redrawDocument(id)
        docSettle[id]?.cancel()
        let settle = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let sharp = DocSnapshots.scale(zoom, width: page.width, height: page.height)
            guard sharp != self.docSharp[id] ?? 1 else { return }
            self.docSharp[id] = sharp
            self.redrawDocument(id)
        }
        docSettle[id] = settle
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: settle)
    }

    /// Whether a document card is zoomed into or moved: the menu then offers to show it whole.
    func documentMoved(_ id: String) -> Bool {
        (docZoom[id] ?? 1) > 1.001 || (docScroll[id] ?? .zero) != .zero
    }

    /// The whole page across the card again.
    func showWholeDocument(_ id: String) {
        docZoom[id] = nil
        docScroll[id] = nil
        docSharp[id] = nil
        docSettle[id]?.cancel()
        redrawDocument(id)
    }

    /// A boxed card of this section's own (`SchemaNode.sizable`), and so sized by hand: not a card
    /// ghost, another section's card, a flow's node or a working directory's file.
    func resizable(_ id: String) -> Bool {
        guard let schema = schemasById[id], !outsideCards.contains(id) else { return false }
        return schema.sizable
    }

    /// Whether `content` is on a card's corner, where it is sized.
    func onGrip(_ content: CGPoint, of id: String) -> Bool {
        guard resizable(id), let box = boxes[id] else { return false }
        // A part's corner shows only while it is under the pointer or picked.
        if isPart(id), hoveredPart != id, !pickedParts.contains(id) { return false }
        let reach = CardRenderer.gripSize + 4
        return content.x >= box.maxX - reach && content.y >= box.maxY - reach
    }

    /// The fewest grid rows a card is sized down to by its corner: a card whose rows scroll inside it, a row and its
    /// half rows; a card drawing its Markdown under its fields, those fields whole and the strip under them
    /// (`CardForm.drawnHeight`).
    static func leastGridRows(_ schema: SchemaNode?, form: CardForm?) -> Int {
        let exact = form?.exactHeight == true || schema?.kind == .frame
        if exact { return GridSize.heights.lowerBound }
        if let face = schema?.face, face.markdown != nil, schema?.facePage == nil {
            return max(GridSize.heights.lowerBound, Grid.rows(forHeight: Double(CardForm.leastHeight(underFields: face.top.count))))
        }
        let document = form?.document == true || schema?.face?.markdown != nil
        return document ? GridSize.heights.lowerBound : max(GridSize.heights.lowerBound, CardGeometry.leastGridRows)
    }

    /// Size the card being dragged by its corner to the pointer, cell by cell.
    func resizeCard(to content: CGPoint) {
        guard var resizing else { return }
        let w = Int(((content.x - resizing.box.minX) / unit.width).rounded())
        let id = resizing.id
        let document = forms[id]?.document == true || schemasById[id]?.face?.markdown != nil
        let exact = forms[id]?.exactHeight == true || schemasById[id]?.kind == .frame
        let least = Self.leastGridRows(schemasById[id], form: forms[id])
        let h = min(max(Int(((content.y - resizing.box.minY) / unit.height).rounded()), least),
                    GridSize.heights.upperBound)
        let size = sizeAllowed(GridSize(w: min(max(w, GridSize.widths.lowerBound), GridSize.widths.upperBound), h: h),
                               for: resizing.id)
        guard size != resizing.size else { return }
        resizing.size = size
        self.resizing = resizing
        let points = CGSize(width: CGFloat(size.w) * unit.width, height: CGFloat(size.h ?? h) * unit.height)
        // A card its kind's face draws is a document under its fields once it has a size, even
        // with nothing written yet.
        let face = schemasById[id].flatMap { $0.facePage == nil ? $0.face : nil }
        forms[id] = CardForm(size: points, document: document, exactHeight: exact,
                             fieldsAbove: exact ? 0 : face?.top.count ?? 0)
        var content: CardContent?
        if let schema = schemasById[id] {
            let made = cardRows(schema, lookup: lookup, inlineReuse: filters.nesting.nests(id),
                                from: cardScroll[id] ?? 0, folded: cardFolds[id] ?? [], tree: tree,
                                form: forms[id] ?? CardForm())
            rows[id] = CardIndex(made)
            content = made
        }
        boxes[id] = CGRect(origin: resizing.box.origin, size: boxSize(id, content ?? rows[id]?.content))
        withoutAnimation {
            cardLayers[id]?.frame = layerFrame(id)
            drawCard(id, scale: CardRenderer.baseScale)
            followPart(id)
            cutEdges(curved: true, moving: [id])
            updateOffscreenHints()
        }
    }

    /// How far a drag of a card's corner may size it. Into a neighbour too: the card is drawn over
    /// it, and the inspection lists the overlap (`overlaps`) for a tidy to clear, as a size written
    /// by MCP is (`specboard://SpecBoard/Docs/Design:Overview` §12).
    private func sizeAllowed(_ size: GridSize, for id: String) -> GridSize { size }

    /// The size a drag of a card's corner writes, let go at `now` from `start`: nothing when it is
    /// where it began; its width alone when the card had no height of its own and the drag left the
    /// height where it was, so the card stays as tall as its contents; else both.
    static func sizeWritten(start: GridSize, hadHeight: Bool, now: GridSize) -> GridSize? {
        guard now != start else { return nil }
        return hadHeight || now.h != start.h ? now : GridSize(w: now.w)
    }

    /// A card drawn again with `size` as its own, without reading the project again.
    func resettle(_ id: String, size: GridSize) {
        guard var schema = schemasById[id] else { return }
        schema.size = size
        schemasById[id] = schema
        forms[id] = markedForm(schema)
        let content = cardRows(schema, lookup: lookup, inlineReuse: filters.nesting.nests(id),
                               from: cardScroll[id] ?? 0, folded: cardFolds[id] ?? [], tree: tree,
                               form: forms[id] ?? CardForm())
        rows[id] = CardIndex(content)
        boxes[id]?.size = boxSize(id, content)
        withoutAnimation {
            cardLayers[id]?.frame = layerFrame(id)
            drawCard(id, scale: CardRenderer.baseScale)
            followPart(id)
            cutEdges()
            updateOffscreenHints()
        }
    }

    func showGripCursor(_ on: Bool) {
        guard on != gripCursor else { return }
        gripCursor = on
        (on ? NSCursor.frameResize(position: .bottomRight, directions: .all) : NSCursor.arrow).set()
    }

    func redrawAllCards() {
        withoutAnimation {
            for id in cardLayers.keys { drawCard(id, scale: wantedScale(id)) }
        }
    }

    /// Every card made again from what was last shown, in the screen's language now: the pages of the
    /// documents are made again in it (`DocumentTexts`), and the cards' pictures kept are another
    /// language's.
    func speakAgain() {
        guard let detail else { return }
        show(detail, filters: filters, surroundings: surroundings, settings: settings, cardWidth: cardWidth, marks: marks)
    }

    /// Where a line lands on `to` when not on its header: the row it names, or the middle of a whiteboard's part
    /// — where a diamond's or an ellipse's outline meets its box.
    private func landingY(_ edge: GraphEdge, _ to: CGRect) -> CGFloat? {
        if isSketch(edge.to) { return to.midY }
        return edge.landingPath.map { GraphEdges.rowAnchor(rows[edge.to], path: $0, box: to) }
    }

    /// How a line is drawn: its kind's look, and an arrow's own fields over it.
    func look(of edge: GraphEdge) -> LineLook {
        let base = detail?.lineKinds.look(edge.line) ?? LineLook()
        return edge.line == Line.arrow ? ArrowLook(edge.first).applied(to: base) : base
    }

    /// The room an arrow's label takes on one line, and on two: wrapped at about half its width — nil when
    /// it does not go on two (a long word) — each with a little round it.
    private func arrowLabelSizes(_ label: CATextLayer) -> (one: CGSize, two: CGSize?) {
        let text = (label.string as? String) ?? ""
        let font = NSFont.systemFont(ofSize: 11)
        let width = (text as NSString).size(withAttributes: [.font: font]).width
        let one = CGSize(width: ceil(width) + 8, height: 15)
        let half = ceil(width / 2) + 12
        let wrapped = (text as NSString).boundingRect(with: CGSize(width: half, height: .greatestFiniteMagnitude),
                                                      options: [.usesLineFragmentOrigin], attributes: [.font: font])
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        guard ceil(wrapped.height) <= lineHeight * 2 + 1 else { return (one, nil) }
        return (one, CGSize(width: ceil(wrapped.width) + 8, height: lineHeight * 2 + 2))
    }

    func syncEdgeLayers() {
        var stale = Set(edgeLayers.keys)
        var staleLabels = Set(labelLayers.keys)

        for edge in edges {
            stale.remove(edge.key)
            let shape = edgeLayers[edge.key] ?? {
                let l = CAShapeLayer()
                l.anchorPoint = .zero
                l.fillColor = nil
                l.lineCap = .round
                l.zPosition = Depth.edge
                edgeLayers[edge.key] = l
                contentLayer.insertSublayer(l, at: 0)
                return l
            }()
            shape.frame = CGRect(origin: .zero, size: contentSize)

            for store in [\CardCanvasView.capLayers, \CardCanvasView.headLayers] {
                let layer = self[keyPath: store][edge.key] ?? {
                    let l = CAShapeLayer()
                    l.anchorPoint = .zero
                    l.lineJoin = .round
                    l.fillColor = nil
                    l.zPosition = Depth.edge
                    self[keyPath: store][edge.key] = l
                    contentLayer.insertSublayer(l, at: 0)
                    return l
                }()
                layer.frame = CGRect(origin: .zero, size: contentSize)
            }

            if edge.line == Line.arrow {
                let said = ArrowLook(edge.first).label
                if !said.isEmpty {
                    staleLabels.remove(edge.key)
                    let label = labelLayers[edge.key] ?? {
                        let l = CATextLayer()
                        l.anchorPoint = .zero
                        l.alignmentMode = .center
                        l.fontSize = 11
                        l.font = NSFont.systemFont(ofSize: 11)
                        l.contentsScale = 2
                        l.zPosition = Depth.label
                        labelLayers[edge.key] = l
                        contentLayer.addSublayer(l)
                        return l
                    }()
                    label.string = said
                }
            } else if let cardinality = edge.cardinality {
                staleLabels.remove(edge.key)
                let label = labelLayers[edge.key] ?? {
                    let l = CATextLayer()
                    l.anchorPoint = .zero
                    l.alignmentMode = .center
                    l.fontSize = 10
                    l.font = Typeface.mono(10, .medium)
                    l.contentsScale = 2
                    l.zPosition = Depth.label
                    labelLayers[edge.key] = l
                    contentLayer.addSublayer(l)
                    return l
                }()
                label.string = cardinality.rawValue
            }
        }

        for key in stale {
            edgeLayers[key]?.removeFromSuperlayer()
            edgeLayers.removeValue(forKey: key)
            capLayers[key]?.removeFromSuperlayer()
            capLayers.removeValue(forKey: key)
            headLayers[key]?.removeFromSuperlayer()
            headLayers.removeValue(forKey: key)
        }
        for key in staleLabels {
            labelLayers[key]?.removeFromSuperlayer()
            labelLayers.removeValue(forKey: key)
        }

        cutEdges()
        restyleEdges()
    }

    /// The ways round the cards searched for on another thread; the lines cut again with them once found, if
    /// nothing has asked for another search since. The same search going on already is not asked again; another
    /// going on is stopped.
    private func routeApart(_ requests: [LineRouter.Request], boxes: [String: CGRect], cell: CGSize) {
        if let routing, routing.cell == cell, routing.requests == requests, routing.boxes == boxes { return }
        stopRouting()
        routings += 1
        let number = routings
        routing = (requests, boxes, cell, number)
        routeSearches += 1
        let before = lastFound
        let all = Array(boxes.values)
        routingTask = Task.detached(priority: .userInitiated) { [weak self] in
            let found = DiagramTimes.measure("routes") {
                LineRouter.find(requests, boxes: all, cell: cell, from: before, stoppable: true)
            }
            await MainActor.run {
                guard let self else { return }
                if found.stopped {
                    self.searchesStopped += 1
                    return
                }
                guard self.routing?.number == number else { return }
                self.routing = nil
                self.routingTask = nil
                self.linesSearched += found.searched
                self.routeMemory.keep(found, for: requests, boxes: boxes, cell: cell)
                self.lastFound = found
                guard self.drag == nil, self.resizing == nil else {
                    self.cutOwed = true
                    return
                }
                self.withoutAnimation { self.cutEdges() }
            }
        }
    }

    /// The search going on apart from the main thread stopped: what it would find is not wanted now.
    private func stopRouting() {
        routingTask?.cancel()
        routingTask = nil
        routing = nil
    }

    /// Rebuild edge geometry. **Only when a card moves** — not when the viewport does.
    /// `curved`: the plain curves, while a card is being dragged or sized — the way round the
    /// cards (`LineRouter`) is found once it is let go. `moving`: the cards being dragged or sized —
    /// once every line is a curve for them, a step cuts again only the lines that touch them.
    func cutEdges(curved: Bool = false, moving: Set<String>? = nil) {
        placeFrames()
        let only = curved && moving != nil && curvedFor == moving ? moving : nil
        curvedFor = curved ? moving : nil
        let cut = only.map { ids in edges.filter { ids.contains($0.from) || ids.contains($0.to) } } ?? edges
        if only == nil { wires = [:] }
        routedNow = !curved && routesLines
        waiting = []
        cutOwed = false
        // Worked out once for the whole set: where a line lands depends on the other
        // lines landing beside it, which no single edge can know on its own.
        var shifted: [String: CGRect] = [:]
        var tails: [String: CGFloat] = [:]
        for edge in cut {
            guard let a = boxes[edge.from] else { continue }
            let from = a.offsetBy(dx: -origin.x, dy: -origin.y)
            shifted[edge.from] = from
            if let b = boxes[edge.to] {
                shifted[edge.to] = b.offsetBy(dx: -origin.x, dy: -origin.y)
            }
            let via = edge.vias.first { $0.fromSchemaId == edge.from } ?? edge.vias[0]
            // A whiteboard's part has no header or rows: its lines leave from the middle of its side.
            tails[edge.key] = isSketch(edge.from) ? from.midY
                : GraphEdges.rowAnchor(rows[edge.from], path: via.from, box: from)
        }
        // Round the cards: every line's way found at once, on the cells the cards sit
        // on, in the diagram's own points — the cards' boxes as they are, not shifted.
        var routed: [String: [CGPoint]] = [:]
        if routedNow {
            let requests: [LineRouter.Request] = edges.compactMap { edge in
                guard let from = shifted[edge.from], let to = shifted[edge.to], edge.from != edge.to else { return nil }
                let landing = landingY(edge, to) ?? GraphEdges.headerAnchor(of: to)
                return LineRouter.Request(key: edge.key, from: from.offsetBy(dx: origin.x, dy: origin.y),
                                          to: to.offsetBy(dx: origin.x, dy: origin.y),
                                          tailY: (tails[edge.key] ?? from.midY) + origin.y, landY: landing + origin.y)
            }
            let boxes = self.boxes, cell = unit
            if let kept = routeMemory.found(requests, boxes: boxes, cell: cell) {
                stopRouting()
                lastFound = kept
            } else if searchesApart, requests.count >= Self.routedApart {
                // Searched apart from the main thread, the lines cut again once it is found: until then a line
                // whose way the search keeps is drawn on it, and the others wait for theirs, not drawn.
                routeApart(requests, boxes: boxes, cell: cell)
                let found = lastFound
                let stays = LineRouter.stays(requests, boxes: Array(boxes.values), cell: cell, from: found)
                for request in requests {
                    if stays.contains(request.key), let way = found?.routes[request.key] {
                        routed[request.key] = way
                    } else {
                        waiting.insert(request.key)
                    }
                }
            } else {
                stopRouting()
                routeSearches += 1
                let before = lastFound
                let found = DiagramTimes.measure("routes") {
                    LineRouter.find(requests, boxes: Array(boxes.values), cell: cell, from: before)
                }
                linesSearched += found.searched
                routeMemory.keep(found, for: requests, boxes: boxes, cell: cell)
                lastFound = found
            }
            if routing == nil { routed = lastFound?.routes ?? [:] }
        } else {
            stopRouting()
        }

        // A line's mark keeps off the cards, as a card hides what is under it.
        let cardBoxes = boxes.values.map { $0.offsetBy(dx: -origin.x, dy: -origin.y) }
        for edge in cut {
            guard let shape = edgeLayers[edge.key],
                  let from = shifted[edge.from], let to = shifted[edge.to] else { continue }
            let hidden = waiting.contains(edge.key)
            for layer in [shape, capLayers[edge.key], headLayers[edge.key], labelLayers[edge.key]] as [CALayer?] {
                layer?.isHidden = hidden
            }
            if hidden { continue }
            let tailY = tails[edge.key] ?? from.midY

            // A `pointsAt.in` names a row in the target, so it lands there. When
            // that row is folded away past the cut, `rowAnchor` returns the "+N"
            // line standing in for it — landing on what is hiding it is the honest
            // answer, and better than landing nowhere.
            let landing = landingY(edge, to)
            let wire = routed[edge.key].map { points in
                GraphEdges.Wire.routed(points.map { CGPoint(x: $0.x - origin.x, y: $0.y - origin.y) })
            } ?? GraphEdges.wire(from: from, to: to, tailY: tailY, landing: landing)
            wires[edge.key] = wire
            wiresCut += 1
            shape.path = wire.path
            if shape.shadowOpacity > 0 { shape.shadowPath = Self.glow(of: shape) }

            // Each mark points back along the line at its own end, which is the
            // direction its nearer control point (a routed line's nearer corner) leaves in.
            func place(_ layer: CAShapeLayer?, _ mark: EdgeCap,
                       tip: CGPoint, toward: CGPoint) {
                guard let layer else { return }
                guard let shapePath = mark.path(size: 9) else { layer.path = nil; return }
                var transform = CGAffineTransform(translationX: tip.x, y: tip.y)
                    .rotated(by: atan2(toward.y - tip.y, toward.x - tip.x))
                layer.path = shapePath.copy(using: &transform)
            }
            // The marks at its ends are its kind's (`look`): what the line is at the card it
            // leaves, and — usually an arrowhead, since lines run beneath the cards and one
            // passing behind a card comes out the far side — at the one it reaches.
            let look = self.look(of: edge)
            place(capLayers[edge.key], look.begin, tip: wire.start, toward: wire.control1)
            place(headLayers[edge.key], look.end, tip: wire.end, toward: wire.control2)

            if let label = labelLayers[edge.key] {
                let size: CGSize, spot: CGPoint
                if edge.line == Line.arrow {
                    let sizes = arrowLabelSizes(label)
                    let placed = GraphEdges.arrowLabel(of: wire, oneLine: sizes.one, twoLines: sizes.two, clearOf: cardBoxes)
                    (size, spot) = (placed.size, placed.spot)
                    label.isWrapped = placed.lines > 1
                } else {
                    size = CGSize(width: 34, height: 13)
                    spot = GraphEdges.markSpot(of: wire, size: size, clearOf: cardBoxes)
                }
                label.frame = CGRect(x: spot.x - size.width / 2,
                                     y: spot.y - size.height / 2,
                                     width: size.width, height: size.height)
            }
        }
    }

    // MARK: - Writing a card where it is

    /// The card being written where it is, if one is, and the field it is written in.
    var writingInPlace: String? { inPlace?.id }
    var inPlaceField: NSTextView? { inPlace?.text }

    /// Starts writing `id` where it is (a note's `edit_in_place`): a field over the card below
    /// its header, as the diagram is zoomed, its text in it whole. Kept when the field is left
    /// — another place pressed — or on ⌘Return; let go on Esc.
    func beginInPlace(_ id: String) {
        endInPlace(keep: true)
        guard boxes[id] != nil, let text = inPlaceText?(id) else { return }
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .lineBorder
        scroll.drawsBackground = true
        let field = InPlaceTextView()
        field.isRichText = false
        field.allowsUndo = true
        field.isAutomaticQuoteSubstitutionEnabled = false
        field.isAutomaticDashSubstitutionEnabled = false
        field.isAutomaticTextReplacementEnabled = false
        field.isVerticallyResizable = true
        field.isHorizontallyResizable = false
        field.autoresizingMask = [.width]
        field.textContainer?.widthTracksTextView = true
        field.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        field.backgroundColor = theme.isDark ? NSColor(white: 0.12, alpha: 1) : .white
        field.textColor = .labelColor
        field.insertionPointColor = .labelColor
        field.string = text
        field.setAccessibilityLabel(L10n[.Diagram.canvasWriteInPlace])
        field.done = { [weak self] keep, refocus in self?.endInPlace(keep: keep, refocus: refocus) }
        field.returnKeeps = isSketch(id)
        scroll.documentView = field
        addSubview(scroll)
        inPlace = (id, scroll, field)
        layoutInPlace()
        window?.makeFirstResponder(field)
        field.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
    }

    /// The field over its card, as the diagram is zoomed and moved now (`inPlaceArea`).
    func layoutInPlace() {
        guard let inPlace else { return }
        guard let box = boxes[inPlace.id] else {
            endInPlace(keep: true)
            return
        }
        let card = isSketch(inPlace.id) ? schemasById[inPlace.id] : nil
        let area = Self.inPlaceArea(sketch: card?.kind == .sketch ? Sketch(card!).shape : nil,
                                    sticky: card?.kind == .note, box: box)
        let from = toView(area.origin), to = toView(CGPoint(x: area.maxX, y: area.maxY))
        inPlace.scroll.frame = CGRect(x: from.x, y: from.y, width: max(40, to.x - from.x), height: max(24, to.y - from.y))
        inPlace.text.font = Typeface.system(12 * zoom)
        inPlace.text.textContainerInset = NSSize(width: 6 * zoom, height: 4 * zoom)
        inPlace.text.minSize = NSSize(width: 0, height: inPlace.scroll.contentSize.height)
        inPlace.text.frame.size.width = inPlace.scroll.contentSize.width
    }

    /// Where a card's field opens, in the diagram's points: a whiteboard's sketch where its text is drawn in its
    /// shape, a sticky over the whole of it; any other card from under its header to its foot — five rows at
    /// the least, to write in.
    static func inPlaceArea(sketch shape: String?, sticky: Bool, box: CGRect) -> CGRect {
        if let shape { return SketchShape.textArea(for: shape, in: box.insetBy(dx: 1.5, dy: 1.5)) }
        if sticky { return box.insetBy(dx: 2, dy: 2) }
        let top = box.minY + CardGeometry.headerHeight
        let foot = max(box.maxY, top + 5 * CardGeometry.rowHeight)
        return CGRect(x: box.minX, y: top, width: box.width, height: foot - top)
    }

    /// Writing where it is ended: kept — what was written told (`onEditInPlace`) when it
    /// changed — or let go. `refocus`: the diagram takes the keys again (not when another
    /// view was pressed and has them).
    func endInPlace(keep: Bool, refocus: Bool = true) {
        guard let current = inPlace else { return }
        inPlace = nil
        current.text.done = nil
        let written = current.text.string
        current.scroll.removeFromSuperview()
        if refocus { window?.makeFirstResponder(self) }
        if keep, written != inPlaceText?(current.id) { onEditInPlace?(current.id, written) }
    }
}
