import AppKit
import QuartzCore

extension CardCanvasView {
    // MARK: - Cards off screen

    /// A faint band on each edge past which there are cards, with how many. Reading
    /// zoomed in, it says which way there is still more; clicking it goes to the
    /// nearest one. Only cards wholly outside count — one cut by the edge is visible.
    enum Side: CaseIterable { case left, right, top, bottom }

    /// The cards wholly outside the view, by side. A card off a corner counts on both.
    var offscreen: [Side: [String]] {
        let visible = visibleArea
        var out: [Side: [String]] = [:]
        for (id, box) in boxes {
            if box.maxX < visible.minX { out[.left, default: []].append(id) }
            if box.minX > visible.maxX { out[.right, default: []].append(id) }
            if box.maxY < visible.minY { out[.top, default: []].append(id) }
            if box.minY > visible.maxY { out[.bottom, default: []].append(id) }
        }
        return out
    }

    private func hintFrame(_ side: Side) -> CGRect {
        switch side {
        case .left: return CGRect(x: 0, y: 0, width: hintThickness, height: bounds.height)
        case .right: return CGRect(x: bounds.maxX - hintThickness, y: 0,
                                   width: hintThickness, height: bounds.height)
        case .top: return CGRect(x: 0, y: 0, width: bounds.width, height: hintThickness)
        case .bottom: return CGRect(x: 0, y: bounds.maxY - hintThickness,
                                    width: bounds.width, height: hintThickness)
        }
    }

    /// Put at once, wherever it is called from: on a resize — a side panel opened or
    /// shut — an implicit animation slid the bands across the panel's old room.
    func updateOffscreenHints() {
        withoutAnimation { placeOffscreenHints() }
    }

    private func placeOffscreenHints() {
        guard showsOffscreenHints, bounds.width > 0, !boxes.isEmpty else {
            for (band, label) in hintLayers.values { band.isHidden = true; label.isHidden = true }
            return
        }
        let counts = offscreen
        let tint = NSColor.controlAccentColor
        let scale = window?.backingScaleFactor ?? 2
        for side in Side.allCases {
            guard let (band, label) = hintLayers[side] else { continue }
            let count = counts[side]?.count ?? 0
            band.isHidden = count == 0
            label.isHidden = count == 0
            guard count > 0 else { continue }
            band.frame = hintFrame(side)
            band.colors = [tint.withAlphaComponent(0.22).cgColor, tint.withAlphaComponent(0).cgColor]
            switch side {
            case .left: band.startPoint = CGPoint(x: 0, y: 0.5); band.endPoint = CGPoint(x: 1, y: 0.5)
            case .right: band.startPoint = CGPoint(x: 1, y: 0.5); band.endPoint = CGPoint(x: 0, y: 0.5)
            case .top: band.startPoint = CGPoint(x: 0.5, y: 0); band.endPoint = CGPoint(x: 0.5, y: 1)
            case .bottom: band.startPoint = CGPoint(x: 0.5, y: 1); band.endPoint = CGPoint(x: 0.5, y: 0)
            }
            let arrow: String
            switch side {
            case .left: arrow = "◀"
            case .right: arrow = "▶"
            case .top: arrow = "▲"
            case .bottom: arrow = "▼"
            }
            label.string = side == .left || side == .right ? "\(arrow)\n\(count)" : "\(arrow) \(count)"
            label.foregroundColor = tint.cgColor
            label.contentsScale = scale
            let size = side == .left || side == .right
                ? CGSize(width: hintThickness, height: 34) : CGSize(width: 70, height: 16)
            let frame = hintFrame(side)
            label.frame = CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2,
                                 width: size.width, height: size.height)
        }
    }

    /// A click on a band goes to the nearest card that way, at the zoom already chosen.
    func followHint(at point: CGPoint) -> Bool {
        let counts = offscreen
        for side in Side.allCases {
            guard let ids = counts[side], !ids.isEmpty, hintFrame(side).contains(point) else { continue }
            let visible = visibleArea
            let middle = CGPoint(x: visible.midX, y: visible.midY)
            let nearest = ids.compactMap { boxes[$0] }.min {
                hypot($0.midX - middle.x, $0.midY - middle.y) < hypot($1.midX - middle.x, $1.midY - middle.y)
            }
            guard let nearest else { return false }
            center(on: CGPoint(x: nearest.midX, y: nearest.midY), zoom: zoom)
            return true
        }
        return false
    }

    /// Content point → view point.
    func toView(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x - origin.x) * zoom + offset.x,
                y: (point.y - origin.y) * zoom + offset.y)
    }

    /// View point → content point.
    func toContent(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x - offset.x) / zoom + origin.x,
                y: (point.y - offset.y) / zoom + origin.y)
    }

    /// What the cards cover now, with the usual room around it. From the cards
    /// themselves rather than `contentSize`: a drag writes a position without
    /// rebuilding, and a card carried past the old edge still has to be in 全体表示
    /// and within reach of zooming out.
    var liveExtent: CGRect { GraphEdges.bounds(extentBoxes) }

    /// The boxes and the groups' frames: what the diagram covers.
    var extentBoxes: [String: CGRect] {
        var out = boxes
        for group in mapGroups { out["\u{0}group:" + group.name] = groupRect(group.cells) }
        return out
    }

    func fitToView() {
        let extent = liveExtent
        guard extent.width > 0, bounds.width > 0 else { return }
        let scale = min(bounds.width / extent.width, bounds.height / extent.height)
        zoom = min(maxZoom, max(fitMinZoom, scale))
        offset = CGPoint(x: bounds.midX - (extent.midX - origin.x) * zoom,
                         y: bounds.midY - (extent.midY - origin.y) * zoom)
        withoutAnimation { applyViewport() }
        onZoomChanged?(zoom)
        scheduleSettle()
    }
}
