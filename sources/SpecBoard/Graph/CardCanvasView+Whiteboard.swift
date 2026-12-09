import AppKit
import UniformTypeIdentifiers
import QuartzCore

extension CardCanvasView {
    // MARK: - Whiteboard

    /// Whether `id` is drawn as a whiteboard draws it: a sketch or a note of the whiteboard drawn — not another
    /// section's, a card ghost's box, nor one a merge looked at takes away.
    func isSketch(_ id: String) -> Bool {
        guard drawsSketches, let card = schemasById[id], !outsideCards.contains(id), !ghostCards.contains(id),
              !goneCards.contains(id) else { return false }
        return card.kind == .sketch || card.kind == .note || card.kind == .image
    }

    /// Whether a card is one thing pressed anywhere: a ui part or a whiteboard's sketch, moved by any point
    /// and with no rows to aim at.
    func isWhole(_ id: String) -> Bool { isPart(id) || isSketch(id) }

    func drawSketch(_ id: String, _ schema: SchemaNode, layer: CALayer, scale: CGFloat) {
        // The core measures a sketch's text on the standard column: on a narrower one it is drawn there and
        // fitted down, so it is not cut off; on a wider one it is drawn as it is, its rows being as tall.
        let fit = min(1, unit.width / (CardGeometry.cardWidth / 10))
        let box = boxes[id]?.size ?? .zero
        let size = CGSize(width: box.width / fit, height: box.height / fit)
        let dark = theme.isDark
        let selected = selectedSchemaId == id || picks.contains(id)
        let mark = marks.mark(for: id), grip = selected && resizable(id)
        switch schema.kind {
        case .note:
            layer.contents = SketchPicture.sticky(schema.body, size: size, dark: dark, scale: scale * fit,
                                                  selected: selected, mark: mark, grip: grip)
        case .image:
            // Its picture read once for the window: until it is in, its outline — and drawn again once it is.
            let picture = imagePicture?(schema, { [weak self] in self?.redrawDocument(id) })
            if picture == nil, schema.customFields["image"] != nil { docPending.insert(id) } else { docPending.remove(id) }
            layer.contents = SketchPicture.picture(picture, size: box, dark: dark, scale: scale, selected: selected,
                                                   mark: mark, grip: grip)
            layer.contentsScale = scale
            return
        default:
            layer.contents = SketchPicture.image(Sketch(schema), size: size, dark: dark, scale: scale * fit,
                                                 selected: selected, mark: mark, grip: grip)
        }
        layer.contentsScale = scale
        docPending.remove(id)
    }

    /// A part's face drawn: its picture in its whole box, nothing round it; while it has none, a thin dashed
    /// outline with its name.
    func drawPart(_ id: String, _ schema: SchemaNode, layer: CALayer, scale: CGFloat) {
        let (picture, settled) = partPicture(schema)
        if let picture {
            layer.contents = picture.image
        } else {
            layer.contents = placeholder(schema, size: boxes[id]?.size ?? .zero)
        }
        layer.contentsScale = scale
        if settled { docPending.remove(id) } else { docPending.insert(id) }
        drawDecor(id)
    }

    /// A part's picture now, and whether it is the one of its current face (what a picture of the map waits for).
    private func partPicture(_ schema: SchemaNode) -> (DocSnapshots.Picture?, settled: Bool) {
        let id = schema.id
        guard let partFace else { return (partShown[id], true) }
        let asking = partAwaiting.insert(id).inserted
        let answer = partFace(schema, asking ? { [weak self] in
            self?.partAwaiting.remove(id)
            self?.redrawDocument(id)
        } : nil)
        let face: PartFace
        let current: Bool
        switch answer {
        case .none:
            if asking { partAwaiting.remove(id) }
            return (partShown[id], true)
        case .reading:
            return (partShown[id], false)
        case .face(let read, let now):
            if asking, now { partAwaiting.remove(id) }
            face = read
            current = now
        }
        partFaces[id] = face
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let sharp = partSharpness(id, face)
        partSharp[id] = sharp
        let urgent = bounds.width > 0 && bounds.height > 0 ? boxes[id].map(visibleArea.intersects) ?? false : true
        let taken = DocSnapshots.shared.picture(face.page, width: CGFloat(face.width), height: CGFloat(face.height),
                                                dark: dark, scale: sharp, urgent: urgent, owner: self, card: id,
                                                ready: { [weak self] in self?.redrawDocument(id) })
        if let taken { partShown[id] = taken }
        return (taken ?? partShown[id], current && taken != nil)
    }

    /// How fine a part's picture is taken: as fine as the screen shows it where the view looks, within what
    /// a picture may hold; the page's own points elsewhere.
    func partSharpness(_ id: String, _ face: PartFace) -> CGFloat {
        guard bounds.width > 0, bounds.height > 0, boxes[id]?.intersects(settleArea) == true else { return 1 }
        let wanted = zoom * (window?.backingScaleFactor ?? 2)
        return DocSnapshots.scale(wanted, width: CGFloat(face.width), height: CGFloat(face.height))
    }

    /// A part with no picture yet: a thin dashed outline and its name, so where it lies is seen.
    private func placeholder(_ schema: SchemaNode, size: CGSize) -> CGImage? {
        let scale: CGFloat = 2
        let width = Int((size.width * scale).rounded(.up)), height = Int((size.height * scale).rounded(.up))
        guard width > 0, height > 0,
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        defer { NSGraphicsContext.current = previous }
        let theme = self.theme
        ctx.setStrokeColor(theme.ink3.cgColor)
        ctx.setLineWidth(1)
        ctx.setLineDash(phase: 0, lengths: [4, 3])
        ctx.stroke(CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5))
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        (schema.name as NSString).draw(in: CGRect(x: 6, y: max(0, size.height / 2 - 8), width: max(0, size.width - 12), height: 16),
                                       withAttributes: [.font: Typeface.mono(11, .medium),
                                                        .foregroundColor: theme.ink3, .paragraphStyle: style])
        return ctx.makeImage()
    }

    /// The layers over the parts made for the parts drawn now, and let go for the others.
    func syncPartLayers() {
        let parts = Set(cardLayers.keys.filter(isPart))
        for (id, layer) in partDecorLayers where !parts.contains(id) {
            layer.removeFromSuperlayer()
            partDecorLayers[id] = nil
            partDecorLayouts[id] = nil
            partDecorDrawn[id] = nil
        }
        partFaces = partFaces.filter { parts.contains($0.key) }
        partSharp = partSharp.filter { parts.contains($0.key) }
        for id in parts where partDecorLayers[id] == nil {
            let layer = CALayer()
            layer.anchorPoint = .zero
            layer.contentsGravity = .resize
            layer.actions = ["position": NSNull(), "bounds": NSNull(), "contents": NSNull(), "hidden": NSNull()]
            partDecorLayers[id] = layer
            contentLayer.addSublayer(layer)
        }
        if partHoverLayer.superlayer == nil {
            setUpOutline(partHoverLayer)
            partHoverLayer.zPosition = Depth.hoverOutline
            contentLayer.addSublayer(partHoverLayer)
        }
        if let hovered = hoveredPart, !parts.contains(hovered) { hoveredPart = nil }
        syncPartOutlines()
    }

    /// A part's tag, note and dot drawn, as the bar's switches say, where its box is now.
    func drawDecor(_ id: String) {
        guard let layer = partDecorLayers[id], let schema = schemasById[id], let box = boxes[id] else { return }
        let layout = PartDecor.layout(schema, size: box.size, tags: partLook.tags, notes: partLook.notes)
        let scale = max(2, min(4, zoom * (window?.backingScaleFactor ?? 2)).rounded(.up))
        var look = Hasher()
        look.combine(schema.name)
        look.combine(schema.label)
        look.combine(schema.kind)
        look.combine(schema.customFields["note"])
        look.combine(schema.customFields["notePlace"])
        look.combine(schema.customFields["headerPlace"])
        look.combine(schema.showsReviewDot)
        look.combine(box.width)
        look.combine(box.height)
        look.combine(partLook.tags)
        look.combine(partLook.notes)
        look.combine(scale)
        let drawn = look.finalize()
        partDecorLayouts[id] = layout
        if partDecorDrawn[id] != drawn {
            partDecorDrawn[id] = drawn
            layer.contents = PartDecor.image(schema, layout, scale: scale)
            layer.contentsScale = scale
        }
        placeDecor(id)
    }

    /// A part's layers put where its box is now: moved with it as it is dragged.
    private func placeDecor(_ id: String) {
        guard let layer = partDecorLayers[id], let layout = partDecorLayouts[id] else { return }
        let box = layerFrame(id)
        layer.frame = layout.bounds.offsetBy(dx: box.minX, dy: box.minY)
    }

    private func setUpOutline(_ layer: CALayer) {
        layer.anchorPoint = .zero
        layer.borderColor = NSColor.controlAccentColor.cgColor
        layer.isHidden = true
        layer.actions = ["position": NSNull(), "bounds": NSNull(), "hidden": NSNull(), "borderColor": NSNull(),
                         "borderWidth": NSNull()]
        // The corner a part is sized by: shown only on the part under the pointer and those picked.
        let grip = CAShapeLayer()
        grip.anchorPoint = .zero
        grip.fillColor = nil
        grip.strokeColor = NSColor.controlAccentColor.cgColor
        grip.lineWidth = 1
        let size = CardRenderer.gripSize
        let path = CGMutablePath()
        for step in [CGFloat(4), 8, 12] {
            path.move(to: CGPoint(x: size - 3, y: size - 3 - step))
            path.addLine(to: CGPoint(x: size - 3 - step, y: size - 3))
        }
        grip.path = path
        grip.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        grip.actions = ["position": NSNull(), "bounds": NSNull(), "hidden": NSNull(), "lineWidth": NSNull()]
        layer.addSublayer(grip)
    }

    /// An outline round `id`'s box, its corner's grip shown when the part may be sized.
    private func placeOutline(_ layer: CALayer, on id: String) {
        let frame = layerFrame(id)
        layer.frame = frame
        layer.isHidden = false
        if let grip = layer.sublayers?.first {
            grip.isHidden = !resizable(id)
            grip.frame = CGRect(x: frame.width - CardRenderer.gripSize, y: frame.height - CardRenderer.gripSize,
                                width: CardRenderer.gripSize, height: CardRenderer.gripSize)
        }
    }

    /// The parts picked now: the one selected and those a region took.
    var pickedParts: Set<String> {
        Set(([selectedSchemaId].compactMap { $0 } + picks).filter(isPart))
    }

    /// The outlines of the part under the pointer and of the parts picked, where their boxes are now.
    func syncPartOutlines() {
        let picked = pickedParts
        for (id, layer) in partPickLayers where !picked.contains(id) {
            layer.removeFromSuperlayer()
            partPickLayers[id] = nil
        }
        for id in picked {
            let layer = partPickLayers[id] ?? {
                let made = CALayer()
                setUpOutline(made)
                made.zPosition = Depth.pickOutline
                contentLayer.addSublayer(made)
                partPickLayers[id] = made
                return made
            }()
            placeOutline(layer, on: id)
        }
        if let hovered = hoveredPart, boxes[hovered] != nil {
            placeOutline(partHoverLayer, on: hovered)
        } else {
            partHoverLayer.isHidden = true
        }
        outlineWidths()
    }

    /// How thick the outlines are drawn: as many points of the screen whatever the zoom.
    private static let hoverWidth: CGFloat = 1
    private static let pickWidth: CGFloat = 2

    func outlineWidths() {
        partHoverLayer.borderWidth = Self.hoverWidth / zoom
        for layer in partPickLayers.values { layer.borderWidth = Self.pickWidth / zoom }
        for layer in [partHoverLayer] + Array(partPickLayers.values) {
            (layer.sublayers?.first as? CAShapeLayer)?.lineWidth = 1 / zoom
        }
    }

    /// The part under the pointer, outlined.
    func hoverPart(_ id: String?) {
        let part = id.flatMap { isPart($0) ? $0 : nil }
        guard part != hoveredPart else { return }
        hoveredPart = part
        withoutAnimation { syncPartOutlines() }
    }

    /// The card picked here let go of: its outline, or its picked border, gone.
    func letGoOfPick() {
        guard let previous = selectedSchemaId else { return }
        selectedSchemaId = nil
        withoutAnimation {
            drawCard(previous, scale: wantedScale(previous))
            syncPartOutlines()
        }
        selectField(previous, nil)
    }

    /// A part's layers moved with its box.
    func followPart(_ id: String) {
        guard isPart(id) else { return }
        placeDecor(id)
        if let layer = partPickLayers[id] { placeOutline(layer, on: id) }
        if hoveredPart == id { placeOutline(partHoverLayer, on: id) }
    }

    /// The part whose note lies under `content`, the latest in the section's order first: a note lies
    /// over every part, and stands for its own.
    func partNote(at content: CGPoint) -> String? {
        guard drawsParts else { return nil }
        return stack.last { id in
            guard let note = partDecorLayouts[id]?.note, let box = boxes[id] else { return false }
            return note.offsetBy(dx: box.minX, dy: box.minY).contains(content)
        }
    }

    /// Where a part's tag, note and dot lie in its box, as drawn now: for the tests.
    func decor(of id: String) -> PartDecor.Layout? { partDecorLayouts[id] }

    /// The outline round the part under the pointer while it shows — its box in content points, its width in
    /// the screen's —: for the tests.
    var hoverOutline: (frame: CGRect, width: CGFloat, depth: CGFloat)? {
        guard !partHoverLayer.isHidden, let id = hoveredPart, let box = boxes[id] else { return nil }
        return (box, (partHoverLayer.borderWidth * zoom * 100).rounded() / 100, partHoverLayer.zPosition)
    }

    /// The outline round a part picked while it shows — its width in the screen's points —: for the tests.
    func pickOutline(of id: String) -> (width: CGFloat, depth: CGFloat, grip: Bool)? {
        guard let layer = partPickLayers[id], !layer.isHidden else { return nil }
        return ((layer.borderWidth * zoom * 100).rounded() / 100, layer.zPosition, layer.sublayers?.first?.isHidden == false)
    }

    /// Whether the hover outline shows the corner's grip: for the tests.
    var hoverGrip: Bool { !partHoverLayer.isHidden && partHoverLayer.sublayers?.first?.isHidden == false }

    /// How far forward a part's tag, note and dot are drawn: for the tests.
    func decorDepth(of id: String) -> CGFloat? { partDecorLayers[id]?.zPosition }

    /// Which picture a part is drawn with now (`DocSnapshots.Picture.number`), nil for its outline: for the
    /// tests, which see whether it was taken again.
    func partPictureNumber(_ id: String) -> Int? {
        guard isPart(id), let layer = cardLayers[id], let shown = partShown[id],
              (layer.contents as AnyObject?) === (shown.image as AnyObject) else { return nil }
        return shown.number
    }

    /// The face a part was last drawn from: for the tests.
    func drawnFace(of id: String) -> PartFace? { partFaces[id] }

    /// The pointer over a point of the view, as a move there puts it: for the tests.
    func hover(atViewPoint point: CGPoint) {
        let content = toContent(point)
        let id = schema(at: content)
        applyHover(id)
        hoverPart(id)
    }
}

// MARK: - Pictures pasted and dropped on a whiteboard

extension CardCanvasView {
    /// What a whiteboard takes dropped: files, and pictures as they are.
    static let pictureTypes: [NSPasteboard.PasteboardType] = [.fileURL, .png, .tiff]

    /// The cell a point of the diagram lies in.
    func cell(at content: CGPoint) -> GridPoint {
        GridPoint(x: Int((content.x / gridUnit.width).rounded(.down)), y: Int((content.y / gridUnit.height).rounded(.down)))
    }

    /// The files of pictures on `pasteboard`, what a whiteboard reads one from.
    private static let pictureFiles: [NSPasteboard.ReadingOptionKey: Any] = [
        .urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: [UTType.image.identifier]]

    /// Whether `pasteboard` holds a picture: a picture's file, or a picture itself — told without reading either.
    static func holdsPicture(_ pasteboard: NSPasteboard) -> Bool {
        pasteboard.canReadObject(forClasses: [NSURL.self], options: pictureFiles)
            || pasteboard.availableType(from: [.png, .tiff]) != nil
    }

    /// The pictures on `pasteboard`: each picture file's contents — none past ten times what the core takes, which
    /// no conversion brings under it —, or the picture it holds itself.
    static func pictures(on pasteboard: NSPasteboard) -> [Data] {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: pictureFiles) as? [URL] ?? []
        if !urls.isEmpty {
            return urls.compactMap { url in
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                return size <= 10 * AppModel.mostPictureBytes ? try? Data(contentsOf: url) : nil
            }
        }
        return [NSPasteboard.PasteboardType.png, .tiff].lazy.compactMap { pasteboard.data(forType: $0) }.first.map { [$0] } ?? []
    }

    @objc func paste(_ sender: Any?) {
        guard drawsSketches, let onPicture, let data = Self.pictures(on: .general).first else { return }
        let seen = CGRect(origin: toContent(.zero), size: CGSize(width: bounds.width / zoom, height: bounds.height / zoom))
        onPicture(data, cell(at: lastPointer.flatMap { seen.contains($0) ? $0 : nil } ?? CGPoint(x: seen.midX, y: seen.midY)))
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        drawsSketches && onPicture != nil && Self.holdsPicture(sender.draggingPasteboard) ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard drawsSketches, let onPicture else { return false }
        let at = cell(at: toContent(convert(sender.draggingLocation, from: nil)))
        let dropped = Self.pictures(on: sender.draggingPasteboard)
        for (offset, data) in dropped.enumerated() {
            onPicture(data, GridPoint(x: at.x + offset * 2, y: at.y + offset * 2))
        }
        return !dropped.isEmpty
    }
}

extension CardCanvasView: NSMenuItemValidation {
    /// Paste is a whiteboard's, which takes a picture pasted; any other menu item as AppKit says.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(paste(_:)) { return drawsSketches && onPicture != nil }
        return true
    }
}
