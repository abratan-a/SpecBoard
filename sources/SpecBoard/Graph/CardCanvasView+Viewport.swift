import AppKit
import QuartzCore

extension CardCanvasView {
    // MARK: - Viewport, for agents

    /// What an agent asks for is a view it can reason about: which part of the
    /// diagram, at what size. These take and give diagram coordinates — the same
    /// ones the cards' frames are in — and redraw at once rather than after the
    /// usual pause, because the next thing asked for is usually a picture of it.

    /// The zoom an agent may ask for: as far out as 全体表示 goes, as far in as a pinch.
    var zoomLimits: ClosedRange<CGFloat> { fitMinZoom...maxZoom }

    /// The part of the diagram on screen, in diagram coordinates.
    var visibleArea: CGRect {
        CGRect(origin: toContent(.zero),
               size: CGSize(width: bounds.width / zoom, height: bounds.height / zoom))
    }

    /// Every card drawn, and exactly what they cover together — without the margin
    /// the layers keep around them, so "the diagram's top-left" is the first card's.
    var cardFrames: [String: CGRect] { boxes }
    var diagramExtent: CGRect { boxes.values.reduce(CGRect.null) { $0.union($1) } }

    /// Show `area` as large as fits with `margin` points around it, no closer than `cap`.
    func show(area: CGRect, margin: CGFloat, cap: CGFloat) {
        let room = CGSize(width: max(1, bounds.width - 2 * margin),
                          height: max(1, bounds.height - 2 * margin))
        let scale = min(room.width / max(area.width, 1), room.height / max(area.height, 1))
        zoom = clampForAgent(min(scale, cap))
        offset = CGPoint(x: bounds.midX - (area.midX - origin.x) * zoom,
                         y: bounds.midY - (area.midY - origin.y) * zoom)
        commitViewport()
    }

    /// Put `point` at the panel's top-left corner, `margin` points in.
    func place(_ point: CGPoint, atTopLeftWith margin: CGFloat, zoom next: CGFloat) {
        zoom = clampForAgent(next)
        offset = CGPoint(x: margin - (point.x - origin.x) * zoom,
                         y: margin - (point.y - origin.y) * zoom)
        commitViewport()
    }

    /// Put `point` at the middle of the panel.
    func center(on point: CGPoint, zoom next: CGFloat) {
        zoom = clampForAgent(next)
        offset = CGPoint(x: bounds.midX - (point.x - origin.x) * zoom,
                         y: bounds.midY - (point.y - origin.y) * zoom)
        commitViewport()
    }

    private func clampForAgent(_ value: CGFloat) -> CGFloat {
        min(zoomLimits.upperBound, max(zoomLimits.lowerBound, value))
    }

    func commitViewport() {
        settleWork?.cancel()
        withoutAnimation { applyViewport() }
        onZoomChanged?(zoom)
        settle()
    }

    /// Move the view. Pure transform — nothing is recomputed, nothing is redrawn.
    func panBy(dx: CGFloat, dy: CGFloat) {
        offset.x += dx
        offset.y += dy
        withoutAnimation { applyViewport() }
    }

    /// How far out a person can zoom: to where every card fits, and no further —
    /// past that the diagram only shrinks into the middle of an empty panel. A small
    /// diagram that fits above 100% still goes down to 100%, or actual size would be
    /// out of reach; a huge one goes below the pinch floor, as 全体表示 does.
    var zoomFloor: CGFloat {
        let extent = liveExtent
        guard extent.width > 0, extent.height > 0, bounds.width > 0 else { return minZoom }
        let fits = min(bounds.width / extent.width, bounds.height / extent.height)
        return min(1, max(fitMinZoom, fits))
    }

    /// Change zoom while pinning the content point under `anchor` (a view point).
    func setZoom(_ next: CGFloat, anchor: CGPoint) {
        let clamped = min(maxZoom, max(zoomFloor, next))
        guard clamped != zoom else { return }
        let content = toContent(anchor)
        zoom = clamped
        offset = CGPoint(x: anchor.x - (content.x - origin.x) * zoom,
                         y: anchor.y - (content.y - origin.y) * zoom)
        withoutAnimation { applyViewport() }
        onZoomChanged?(zoom)
        scheduleSettle()
    }
}
