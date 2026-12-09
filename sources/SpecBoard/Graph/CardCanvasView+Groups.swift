import AppKit
import QuartzCore

extension CardCanvasView {
    // MARK: - Frames round groups

    /// How far a group's frame stands off its cards, and the strip at its top its title is in.
    static let framePad = CGSize(width: 14, height: 12)
    static let frameTitle: CGFloat = 24

    /// A frame's box and title for each of `surroundings.frames`, and none for what is gone.
    func syncFrameLayers() {
        let wanted = Set(surroundings.frames.map(\.id))
        for (id, layers) in frameLayers where !wanted.contains(id) {
            layers.box.removeFromSuperlayer()
            layers.title.removeFromSuperlayer()
            frameLayers.removeValue(forKey: id)
        }
        for frame in surroundings.frames where frameLayers[frame.id] == nil {
            let box = CAShapeLayer()
            box.anchorPoint = .zero
            box.lineWidth = 1.2
            box.lineDashPattern = [5, 4]
            box.zPosition = Depth.frame
            let title = CATextLayer()
            title.anchorPoint = .zero
            title.truncationMode = .end
            title.contentsScale = 2
            title.zPosition = Depth.frame
            for layer in [box, title] as [CALayer] {
                layer.actions = ["position": NSNull(), "bounds": NSNull(), "path": NSNull(), "hidden": NSNull(),
                                 "contents": NSNull()]
                contentLayer.insertSublayer(layer, at: 0)
            }
            frameLayers[frame.id] = (box, title)
        }
        restyleFrames()
    }

    /// Each frame round the cards of its group drawn now, where they are.
    func placeFrames() {
        groupFrames = [:]
        for frame in surroundings.frames {
            guard let layers = frameLayers[frame.id] else { continue }
            let drawn = frame.cards.compactMap { boxes[$0] }
            guard let first = drawn.first else {
                layers.box.isHidden = true
                layers.title.isHidden = true
                continue
            }
            let around = drawn.dropFirst().reduce(first) { $0.union($1) }
                .insetBy(dx: -Self.framePad.width, dy: -Self.framePad.height)
            let rect = CGRect(x: around.minX, y: around.minY - Self.frameTitle,
                              width: around.width, height: around.height + Self.frameTitle)
            groupFrames[frame.id] = rect
            let local = rect.offsetBy(dx: -origin.x, dy: -origin.y)
            layers.box.isHidden = false
            layers.title.isHidden = false
            layers.box.frame = local
            layers.box.path = CGPath(roundedRect: CGRect(origin: .zero, size: local.size).insetBy(dx: 0.6, dy: 0.6),
                                     cornerWidth: 10, cornerHeight: 10, transform: nil)
            layers.title.frame = CGRect(x: local.minX + 12, y: local.minY + 6, width: max(0, local.width - 24), height: 18)
        }
    }

    /// The frames in the theme's colours, each titled with its name and how many cards it holds.
    func restyleFrames() {
        let theme = self.theme
        let byId = Dictionary(surroundings.frames.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for (id, layers) in frameLayers {
            layers.box.strokeColor = theme.ink3.withAlphaComponent(0.8).cgColor
            layers.box.fillColor = theme.panel.withAlphaComponent(theme.isDark ? 0.16 : 0.32).cgColor
            guard let frame = byId[id] else { continue }
            let title = NSMutableAttributedString(string: frame.title, attributes: [
                .font: Typeface.mono(12, .semibold),
                .foregroundColor: theme.ink2,
            ])
            title.append(NSAttributedString(string: "  \(frame.cards.count)", attributes: [
                .font: Typeface.digits(12, .regular),
                .foregroundColor: theme.ink3,
            ]))
            layers.title.string = title
        }
    }

    // MARK: - Groups on the diagram

    /// A group's frame in content points, from its cells.
    func groupRect(_ cells: GridRect) -> CGRect {
        CGRect(x: CGFloat(cells.x) * unit.width, y: CGFloat(cells.y) * unit.height,
               width: CGFloat(cells.w) * unit.width, height: CGFloat(cells.h) * unit.height)
    }

    /// A group's frame as drawn: its cells, reaching right and down round what is in it and a cell past it — a box
    /// is in by its top-left cell, so the rest of it may stick out of the cells. Only drawn: the cells written stay.
    private func drawnRect(_ group: MapGroup) -> CGRect {
        let cells = group.cells
        let key = "\(group.name)\u{1}\(cells.x),\(cells.y),\(cells.w),\(cells.h)\u{1}\(unit.width)"
        if let kept = drawnRects[key] { return kept }
        let rect = drawnRectNow(group)
        drawnRects[key] = rect
        return rect
    }

    private func drawnRectNow(_ group: MapGroup) -> CGRect {
        var rect = groupRect(group.cells)
        let reach = { (box: CGRect) in
            rect.size.width = max(rect.width, box.maxX + self.unit.width - rect.minX)
            rect.size.height = max(rect.height, box.maxY + self.unit.height - rect.minY)
        }
        for id in MapGroups.members(of: group, boxes: boxCells) {
            if let box = boxes[id] { reach(box) }
        }
        for inner in MapGroups.nested(in: group, among: mapGroups) {
            reach(drawnRect(inner))
        }
        return rect
    }

    /// The strip a group is picked and moved by, a row tall: where its name is — at its foot for a name in a bottom
    /// corner — or its top row when its name is hidden.
    private func stripRect(_ group: MapGroup) -> CGRect {
        let rect = drawnRect(group)
        let top = group.headerPlace.onTop ? rect.minY : rect.maxY - unit.height
        return CGRect(x: rect.minX, y: top, width: rect.width, height: unit.height)
    }

    private func groupKey(_ name: String) -> String { name.lowercased() }

    /// A layer for each group, none for what is gone, each laid where its cells are and stacked the larger behind.
    func syncGroupLayers() {
        let wanted = Set(mapGroups.map { groupKey($0.name) })
        for (key, layers) in groupLayers where !wanted.contains(key) {
            layers.remove()
            groupLayers.removeValue(forKey: key)
        }
        for group in mapGroups where groupLayers[groupKey(group.name)] == nil {
            let layers = GroupFrameLayers()
            contentLayer.insertSublayer(layers.root, at: 0)
            groupLayers[groupKey(group.name)] = layers
        }
        let order = MapGroups.drawingOrder(mapGroups)
        for (rank, group) in order.enumerated() {
            groupLayers[groupKey(group.name)]?.root.zPosition = Depth.group + CGFloat(rank) / CGFloat(order.count + 1)
            layGroup(group)
        }
        restyleGroups()
    }

    /// `group`'s layers where its cells are, or moved by `offset` (content points) while it is dragged.
    private func layGroup(_ group: MapGroup, offset: CGSize = .zero) {
        let rect = drawnRect(group).offsetBy(dx: offset.width - origin.x, dy: offset.height - origin.y)
        groupLayers[groupKey(group.name)]?.lay(group, frame: rect, unit: unit, strip: unit.height)
    }

    /// Every group in the theme's colours, the picked one marked and the one taking what is dragged glowing.
    func restyleGroups() {
        let theme = self.theme
        withoutAnimation {
            for group in mapGroups {
                groupLayers[groupKey(group.name)]?.style(
                    group, theme: theme,
                    picked: pickedGroup.map { MapGroups.same($0, group.name) } ?? false,
                    glowing: receivingGroup.map { MapGroups.same($0, group.name) } ?? false,
                    sizable: onResizeGroup != nil)
            }
            if let naming { naming.layers.style(naming.group, theme: theme, picked: true, glowing: false, sizable: false) }
        }
    }

    /// Where a group is drawn now, in content points — for the tests and a picture's frame.
    func frame(ofGroup name: String) -> CGRect? {
        guard let group = MapGroups.named(name, in: mapGroups) else { return nil }
        if let layers = groupLayers[groupKey(name)] {
            return layers.root.frame.offsetBy(dx: origin.x, dy: origin.y)
        }
        return drawnRect(group)
    }

    /// Every group's frame, as drawn.
    var mapGroupFrames: [CGRect] { mapGroups.compactMap { frame(ofGroup: $0.name) } }

    /// The middle of a group's strip in the view, where it is pressed — for the tests.
    func viewPoint(ofGroupStrip name: String) -> CGPoint? {
        guard let group = MapGroups.named(name, in: mapGroups) else { return nil }
        let strip = stripRect(group)
        return toView(CGPoint(x: strip.midX, y: strip.midY))
    }

    /// The corner of a group in the view, where it is sized — for the tests.
    func viewPoint(ofGroupCorner name: String) -> CGPoint? {
        guard let group = MapGroups.named(name, in: mapGroups) else { return nil }
        let rect = drawnRect(group)
        return toView(CGPoint(x: rect.maxX - 3, y: rect.maxY - 3))
    }

    /// The group whose strip is under `content`: the one in front.
    func groupStrip(at content: CGPoint) -> String? {
        MapGroups.drawingOrder(mapGroups).last { stripRect($0).contains(content) }?.name
    }

    /// Whether `content` is on the corner of the group picked, where it is sized.
    func onGroupGrip(_ content: CGPoint) -> Bool {
        guard onResizeGroup != nil, let name = pickedGroup, let group = MapGroups.named(name, in: mapGroups) else { return false }
        let rect = drawnRect(group)
        let reach = CardRenderer.gripSize + 4
        return rect.contains(content) && content.x >= rect.maxX - reach && content.y >= rect.maxY - reach
    }

    /// The group `name` marked as picked — its outline and its corner — and the card picked here before let go;
    /// nil, none.
    func showGroup(_ name: String?) {
        let found = name.flatMap { MapGroups.named($0, in: mapGroups)?.name }
        guard found != pickedGroup else { return }
        if found != nil {
            letGoOfPick()
            showLine(nil)
        }
        pickedGroup = found
        restyleGroups()
    }

    /// A group pressed: picked here, and told.
    func pickGroup(_ name: String) {
        showGroup(name)
        onPickGroup?(name)
    }

    /// The group that takes what is dragged glowing: nil, none.
    func showReceiving(_ name: String?) {
        guard name != receivingGroup else { return }
        receivingGroup = name
        restyleGroups()
    }

    /// The top-left cell of a box as drawn now: the cell a group counts it by.
    private func topLeftCell(_ box: CGRect) -> GridPoint {
        GridPoint(x: Int((box.minX / unit.width).rounded()), y: Int((box.minY / unit.height).rounded()))
    }

    /// The top-left cell of every box drawn, but what a merge takes away.
    private var boxCells: [String: GridPoint] {
        boxes.filter { !goneCards.contains($0.key) }.mapValues(topLeftCell)
    }

    /// The groups inside the group picked, and the boxes in them, as the screen counts them now — for the tests.
    func members(ofGroup name: String) -> [String] {
        guard let group = MapGroups.named(name, in: mapGroups) else { return [] }
        return MapGroups.members(of: group, boxes: boxCells)
    }

    /// A group being moved by its strip: its name, where it was and where the pointer took hold, the groups it carries
    /// (its own among them) as they were, and how far it has gone (content points). The boxes it carries ride on
    /// `groupDrag`, as boxes picked together do.
    struct FrameDrag {
        var name: String
        var grab: CGPoint
        var start: GridRect
        var groups: [String: GridRect]
        var moved = CGSize.zero
    }

    /// Starts moving the group `group`: what it carries taken hold of with it.
    func beginFrameDrag(_ group: MapGroup, at content: CGPoint) {
        let carried = MapGroups.carried(group, groups: mapGroups, boxes: boxCells)
        var held: [String: GridRect] = [:]
        for name in carried.groups {
            if let inner = MapGroups.named(name, in: mapGroups) { held[groupKey(inner.name)] = inner.cells }
        }
        frameDrag = FrameDrag(name: group.name, grab: content, start: group.cells, groups: held)
        groupDrag = (content, Dictionary(uniqueKeysWithValues: carried.boxes.compactMap { id in boxes[id].map { (id, $0) } }))
        hideHandle()
    }

    /// The group being moved and the groups it carries put back under the pointer, the group that would take it
    /// glowing (the boxes go with `moveGroup`).
    func moveFrames() {
        guard var drag = frameDrag, let dragPoint else { return }
        let content = toContent(dragPoint)
        drag.moved = CGSize(width: content.x - drag.grab.x, height: content.y - drag.grab.y)
        frameDrag = drag
        withoutAnimation {
            for group in mapGroups where drag.groups[groupKey(group.name)] != nil { layGroup(group, offset: drag.moved) }
        }
        let cell = Grid.nearest(x: Double((CGFloat(drag.start.x) * unit.width + drag.moved.width) / unit.width),
                                y: Double((CGFloat(drag.start.y) * unit.height + drag.moved.height) / unit.height))
        let carried = mapGroups.filter { drag.groups[groupKey($0.name)] != nil }.map(\.name)
        showReceiving(MapGroups.receiver(at: cell, among: mapGroups, moving: carried, larger: drag.start.w * drag.start.h)?.name)
    }

    /// The group let go of: on the cells nearest where it was dropped, what it carries the same cells along — drawn
    /// so until the diagram is read again, and written as one move of the group (the core carries the rest, and
    /// shifts them all where they would land on a box outside). Let go where it was: picked, nothing written.
    func dropFrames(_ drag: FrameDrag, boxes held: [String: CGRect]) {
        let by = (Int((drag.moved.width / unit.width).rounded()), Int((drag.moved.height / unit.height).rounded()))
        for index in mapGroups.indices where drag.groups[groupKey(mapGroups[index].name)] != nil {
            mapGroups[index].cells.x += by.0
            mapGroups[index].cells.y += by.1
        }
        for (id, was) in held {
            boxes[id] = was.offsetBy(dx: CGFloat(by.0) * unit.width, dy: CGFloat(by.1) * unit.height)
        }
        withoutAnimation {
            for group in mapGroups where drag.groups[groupKey(group.name)] != nil { layGroup(group) }
            for id in held.keys {
                cardLayers[id]?.frame = layerFrame(id)
                followPart(id)
            }
            cutEdges()
            updateOffscreenHints()
        }
        showReceiving(nil)
        guard by != (0, 0) else { return }
        heldByHand = true
        onMoveGroup?(drag.name, GridPoint(x: drag.start.x + by.0, y: drag.start.y + by.1))
    }

    /// The group being sized put to the pointer, cell by cell, no smaller than a group may be.
    func resizeFrame(to content: CGPoint) {
        guard var resize = frameResize, let index = mapGroups.firstIndex(where: { MapGroups.same($0.name, resize.name) }) else { return }
        let rect = groupRect(resize.start)
        let w = min(max(Int(((content.x - rect.minX) / unit.width).rounded()), MapGroups.least.w), MapGroups.most)
        let h = min(max(Int(((content.y - rect.minY) / unit.height).rounded()), MapGroups.least.h), MapGroups.most)
        guard w != resize.now.w || h != resize.now.h else { return }
        resize.now.w = w
        resize.now.h = h
        frameResize = resize
        mapGroups[index].cells = resize.now
        withoutAnimation { layGroup(mapGroups[index]) }
    }

    /// The group that takes the card being dragged, if it were let go now, glowing: the innermost holding its
    /// top-left cell.
    func showReceiving(of box: CGRect?) {
        guard let box, !mapGroups.isEmpty else { return showReceiving(nil) }
        showReceiving(MapGroups.receiver(at: topLeftCell(box), among: mapGroups)?.name)
    }

    // MARK: - Naming a group where it goes

    /// The field a group is named in now — for the tests.
    var namingField: NSTextField? { naming?.field }

    /// 「グループを追加」: a frame as big as a new group at `cell`, its name written in a field over its strip.
    func beginNamingGroup(at cell: GridPoint) {
        beginNaming(GridRect(x: cell.x, y: cell.y, w: MapGroups.made.w, h: MapGroups.made.h), around: nil)
    }

    /// 「選んだカードをグループにする」: the frame round the boxes picked, as the core makes it, named the same way.
    func beginNamingGroup(around ids: [String]) {
        let cells = ids.compactMap { boxes[$0].map(gridRect(of:)) }
        guard let frame = MapGroups.around(cells, beside: mapGroups) else { return }
        beginNaming(frame, around: ids.filter { boxes[$0] != nil })
    }

    private func beginNaming(_ cells: GridRect, around: [String]?) {
        endNaming(keep: false)
        endInPlace(keep: true)
        let group = MapGroup(name: "", cells: cells)
        let layers = GroupFrameLayers()
        layers.root.zPosition = Depth.group + 0.99
        contentLayer.addSublayer(layers.root)
        withoutAnimation { layers.lay(group, frame: groupRect(cells).offsetBy(dx: -origin.x, dy: -origin.y), unit: unit, strip: unit.height) }
        let field = NSTextField(string: "")
        field.placeholderString = L10n[.Diagram.groupNamePlaceholder]
        field.isBordered = true
        field.bezelStyle = .roundedBezel
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self
        field.setAccessibilityLabel(L10n[.Diagram.groupNamePlaceholder])
        addSubview(field)
        naming = (group, around, field, layers)
        restyleGroups()
        layoutNaming()
        window?.makeFirstResponder(field)
    }

    /// The field over its strip, as the diagram is zoomed and moved now.
    func layoutNaming() {
        guard let naming else { return }
        withoutAnimation {
            naming.layers.lay(naming.group, frame: groupRect(naming.group.cells).offsetBy(dx: -origin.x, dy: -origin.y),
                              unit: unit, strip: unit.height)
        }
        let strip = stripRect(naming.group)
        let from = toView(CGPoint(x: strip.minX + 6, y: strip.minY + 2))
        let to = toView(CGPoint(x: strip.maxX - 6, y: strip.maxY - 2))
        naming.field.font = Typeface.mono(max(9, 12 * zoom), .semibold)
        naming.field.frame = CGRect(x: from.x, y: from.y, width: max(80, to.x - from.x), height: max(20, to.y - from.y))
    }

    /// Naming ended: kept, the group made with the name written (none when nothing was written), or let go.
    func endNaming(keep: Bool) {
        guard let current = naming else { return }
        naming = nil
        current.field.delegate = nil
        current.field.removeFromSuperview()
        current.layers.remove()
        window?.makeFirstResponder(self)
        let name = current.field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard keep, !name.isEmpty else { return }
        if let ids = current.around {
            onFrameGroup?(name, ids)
        } else {
            onAddGroup?(name, GridPoint(x: current.group.cells.x, y: current.group.cells.y))
        }
    }

    /// `only`: the edges of these lines (`Relation.connection`) alone, and not the labels.
    func restyleEdges(only: Set<String>? = nil) {
        let theme = self.theme
        for edge in edges {
            if let only, !edge.vias.contains(where: { $0.connection.map(only.contains) ?? false }) { continue }
            guard let shape = edgeLayers[edge.key] else { continue }
            linesRestyled += 1
            // How it is drawn is its kind's definition's (`look`): no setting of the screen's.
            let look = self.look(of: edge)
            let colour = look.ink.color(dark: theme.isDark).cgColor
            // The line picked: thicker, glowing in its own colour, above the other lines.
            let picked = pickedLine.map { id in edge.vias.contains { $0.connection == id } } ?? false
            shape.strokeColor = colour
            shape.lineWidth = picked ? 3 : 1.25
            shape.shadowColor = colour
            shape.shadowOffset = .zero
            shape.shadowRadius = picked ? 4 : 0
            shape.shadowOpacity = picked ? 0.7 : 0
            shape.zPosition = picked ? Depth.edge + 0.5 : Depth.edge
            shape.lineDashPattern = look.dash.pattern?.map { NSNumber(value: Double($0)) }
            shape.shadowPath = picked ? Self.glow(of: shape) : nil

            // Filled says "this is inside me"; hollow says "I only name it". The background
            // shows through an open one so the two never blur; an arrowhead is strokes.
            for (layer, mark) in [(capLayers[edge.key], look.begin), (headLayers[edge.key], look.end)] {
                guard let layer else { continue }
                layer.fillColor = mark.isFilled ? colour : mark.isClosed ? theme.background.cgColor : nil
                layer.strokeColor = colour
                layer.lineWidth = picked ? 2 : 1.25
                layer.zPosition = picked ? Depth.edge + 0.5 : Depth.edge
            }
        }
        guard only == nil else { return }
        for label in labelLayers.values {
            label.foregroundColor = theme.ink3.cgColor
            label.backgroundColor = theme.background.withAlphaComponent(0.85).cgColor
        }
    }

    /// The picked line's glow as a shape for Core Animation (`shadowPath`), so that it is not found
    /// from what the layer draws: the line's stroke as drawn, dashes and all.
    static func glow(of shape: CAShapeLayer) -> CGPath? {
        guard var path = shape.path else { return nil }
        if let dash = shape.lineDashPattern?.map({ CGFloat($0.doubleValue) }), !dash.isEmpty {
            path = path.copy(dashingWithPhase: shape.lineDashPhase, lengths: dash)
        }
        return path.copy(strokingWithWidth: shape.lineWidth, lineCap: .round, lineJoin: .miter,
                         miterLimit: shape.miterLimit)
    }
}

// MARK: - The field a group is named in

extension CardCanvasView: NSTextFieldDelegate {
    /// Return makes the group, Esc lets it go.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard let field = namingField, control === field else { return false }
        if selector == #selector(NSResponder.insertNewline(_:)) {
            endNaming(keep: true)
            return true
        }
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            endNaming(keep: false)
            return true
        }
        return false
    }

    /// Left for somewhere else: let go, as Esc does — only Return makes it.
    func controlTextDidEndEditing(_ note: Notification) {
        guard let field = namingField, note.object as? NSTextField === field else { return }
        endNaming(keep: false)
    }
}
