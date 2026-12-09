import AppKit
import QuartzCore

/// The diagram.
///
/// The whole design follows from one measurement in the web build it replaces: at
/// 163 cards on a retina screen, a Safari profile spent 14.9 of 31.7 seconds
/// compositing and 8.0 in layout, while *painting* everything 1320 times cost 54ms
/// in total. Drawing was never the problem — moving a DOM the size of the diagram
/// was. So here:
///
///   * a card is a texture, drawn once, never re-laid-out
///   * panning and zooming set one transform and touch nothing else
///   * edge geometry is recut only when a card actually moves
///
/// None of that changes what is on screen at different zooms. The diagram is meant
/// to be read while overviewing it.
final class CardCanvasView: NSView {

    // MARK: - Callbacks

    /// What a press landed on (overview §13): a card, and the row of it that was aimed at —
    /// nil for its header, and for a card drawn too small to aim at one of its rows.
    struct RowHit: Equatable {
        var card: String
        var row: CardRow?
    }

    /// The same three for every diagram and every kind of card — the relation panel's and a
    /// card map's; what each means there is the window's (`DiagramPresses`). Pressed once: the
    /// card or row is picked, and its row marked here.
    var onPick: ((RowHit) -> Void)?
    /// Twice, or Return on what is picked: where the row points, or what the header does.
    var onFollow: ((RowHit) -> Void)?
    /// Right-clicked — picked too, so what is aimed at and what the items act on are one
    /// thing — or nil where there is no card.
    var onRowMenu: ((RowHit?) -> NSMenu?)?
    /// A card dropped by hand, on the cell it went nearest, in grid units (§12).
    var onMoveByHand: ((String, GridPoint) -> Void)?
    /// The cards picked, asked to be deleted (the Delete key).
    var onDeleteRequest: (([String]) -> Void)?
    /// Whether a card — a section ghost too — may be picked up by its header at all; one
    /// that may not is pressed like the canvas, which moves the view. Every card when not
    /// said.
    var canMoveByHand: ((String) -> Bool)?
    /// A click where there is no card — not a drag that moved the view.
    var onClickEmpty: (() -> Void)?
    /// A line pressed (overview §13「線を選ぶ」): the line it draws — `connection` is its id.
    /// It is marked here (`showLine`), and the card picked before let go.
    var onPickLine: ((Relation) -> Void)?
    /// Whether a line may be drawn by hand from this row or header: a handle shows on its
    /// right edge under the pointer, to drag to another card's header or row. Nil, nowhere.
    var canConnect: ((RowHit) -> Bool)?
    /// A line dragged from a handle and let go on a card's header or a row (つなぐ): from
    /// where, to what, and where it was let go, in the view's points.
    var onConnect: ((RowHit, RowHit, CGPoint) -> Void)?
    /// A writing card sized by hand, by its corner, in grid units.
    var onResizeByHand: ((String, GridSize) -> Void)?
    /// What stands for another section — its card, a section ghost — put where it had no
    /// place yet, on the cell it went to: to be kept there. Not what is shown
    /// for a look (`Surroundings.temporary`).
    var onPlaceOutside: (([String: GridPoint]) -> Void)?
    /// Whether pressing a card twice (or Return on it) writes it where it is, over the diagram
    /// (`beginInPlace`): its kind says so (a note's `on_double_click: edit_in_place`) and it may
    /// be written. Nil or false: the press goes where it points (`onFollow`).
    var canEditInPlace: ((String) -> Bool)?
    /// The text a card is written in place from: its body as it is.
    var inPlaceText: ((String) -> String)?
    /// What was written in place, kept: the card, and its text whole.
    var onEditInPlace: ((String, String) -> Void)?
    /// A group pressed by its name's strip (`MapGroup`), or nil when one picked is let go of here.
    var onPickGroup: ((String?) -> Void)?
    /// A group named in the field opened over its strip: made at a cell (「グループを追加」), or round the boxes
    /// picked, by their ids (「選んだカードをグループにする」). Neither offered while nil.
    var onAddGroup: ((String, GridPoint) -> Void)?
    var onFrameGroup: ((String, [String]) -> Void)?
    /// A group dropped by its strip with its top-left cell at a cell — what is in it goes with it, written as one —
    /// and a group sized by its corner, in cells. Neither moved nor sized by hand while nil.
    var onMoveGroup: ((String, GridPoint) -> Void)?
    var onResizeGroup: ((String, Int, Int) -> Void)?
    /// A custom card's form pressed on the diagram: a row's switch, or a radio
    /// field's option.
    enum FormPress: Equatable {
        case toggle(String)
        case choose(String, String)
    }
    var onFormPress: ((String, FormPress) -> Void)?
    /// What a card drawn as a document shows, its references resolved (`DocumentTexts`): asked as
    /// the card is drawn, the second argument called once a newer page is in.
    var documentText: ((SchemaNode, (() -> Void)?) -> DocumentTexts.Face)?
    /// Whether the section drawn is a ui section's (`specboard://SpecBoard/Docs/Design:CardKinds`「UI のセクションと
    /// フレーム」): its parts (html, svg, frame) drawn as the mock draws them — their faces, with no header,
    /// border or ground —, stacked in the section's order, never raised, and moved by any point of them.
    var drawsParts = false
    /// Whether the section drawn is a whiteboard (`specboard://SpecBoard/Docs/Design:CardKinds`「ホワイトボード（whiteboard）」):
    /// its sketches drawn as their shapes and its notes as stickies, with no header, each moved by any point of it.
    var drawsSketches = false {
        didSet {
            guard drawsSketches != oldValue else { return }
            if drawsSketches { registerForDraggedTypes(Self.pictureTypes) } else { unregisterDraggedTypes() }
        }
    }
    /// A picture pasted (⌘V) or dropped on a whiteboard, with the cell it goes to: where it was let go, or where
    /// the pointer last was over the diagram — the middle of what is seen when it never was.
    var onPicture: ((Data, GridPoint) -> Void)?
    /// Where the pointer last was over the diagram, in its points.
    var lastPointer: CGPoint?
    /// Called with the cell an empty spot pressed lies in, in place of `onClickEmpty`, while a whiteboard's tool
    /// is chosen to place a sketch with.
    var onPlaceAt: ((GridPoint) -> Void)?
    /// An image card's picture, read for the window: asked as the card is drawn, the second argument called once
    /// it is in.
    var imagePicture: ((SchemaNode, (() -> Void)?) -> CGImage?)?
    /// Whether the whiteboard's arrow tool is chosen: a press on a sketch, a note or an SVG draws a line from it
    /// (`onConnect`), as from a handle.
    var drawsArrow = false
    /// A part's face, read for the section drawn (`PartFaces`): asked as the part is drawn, the second
    /// argument called once a newer face is in.
    var partFace: ((SchemaNode, (() -> Void)?) -> PartFaces.Answer)?
    /// What the map lays over the parts (`PartDecor`): their tags and their notes, each shown or not.
    struct PartLook: Equatable {
        var tags = true
        var notes = true
    }
    var partLook = PartLook() {
        didSet { if partLook != oldValue { withoutAnimation { for id in cardLayers.keys where isPart(id) { drawDecor(id) } } } }
    }
    /// How big the project's cards are and the gap between cells (§12).
    var settings = LayoutSettings.standard
    /// Whether a box dropped stays on the cell it was dropped on, not moved off the margin of another
    /// or off one it lies over (`SectionKind.keepsPlaces`).
    var keepsPlaces = false
    /// Every card's width; a grid unit is a tenth of it across and a row down.
    var cardWidth = CardGeometry.cardWidth
    var unit: CGSize {
        CGSize(width: Grid.unitWidth(cardWidth: Double(cardWidth)), height: Grid.unitHeight)
    }
    /// One grid unit in diagram points: what a place on the grid is counted in.
    var gridUnit: CGSize { unit }
    func points(_ at: GridPoint) -> CGPoint {
        CGPoint(x: CGFloat(at.x) * unit.width, y: CGFloat(at.y) * unit.height)
    }
    /// A drawn card's place on the grid.
    func gridRect(of box: CGRect) -> GridRect {
        GridRect(x: Int((box.minX / unit.width).rounded()), y: Int((box.minY / unit.height).rounded()),
                 w: Int((box.width / unit.width).rounded()), h: Grid.rows(forHeight: Double(box.height)))
    }
    /// How each drawn card is drawn: its own size and whether it is a document.
    var forms: [String: CardForm] = [:]
    /// A card's box size: its form's, or its own width (the project's when it has none) and as
    /// tall as its rows.
    func boxSize(_ id: String, _ content: CardContent?) -> CGSize {
        if let form = forms[id], let size = form.size {
            return CGSize(width: size.width, height: form.drawnHeight ?? size.height)
        }
        return CGSize(width: forms[id]?.width ?? cardWidth, height: content.map(CardRenderer.height(of:)) ?? 0)
    }
    /// Fires whenever the viewport scale changes, so the toolbar can show it.
    var onZoomChanged: ((CGFloat) -> Void)?
    /// Fires when the drawn edge count changes — merging collapses reciprocal pairs,
    /// so this is smaller than the project's relation count and worth showing.
    var onEdgeCountChanged: ((Int) -> Void)?
    /// Which reference kinds this project could draw, whether or not they are switched
    /// on. The legend is built from this, and the legend is also the only way to
    /// switch one back on — so it has to list what is *available*, not what is
    /// currently visible, or a kind could be turned off and never recovered.
    var onKindsChanged: ((Set<String>) -> Void)?

    // MARK: - Model

    var detail: ProjectDetail?
    /// The tree being looked at: paths into it show on the rows without it.
    var tree: String?
    var filters = GraphFilters()
    var schemasById: [String: SchemaNode] = [:]
    /// Schemas of the project's other sections, named as this section writes them
    /// (`Core:Address`): looked up, so a row holding one names it and a nesting card
    /// can unfold it, and drawn, faded, when one is a reference or a consumer.
    var outsiders: [String: SchemaNode] = [:]
    /// Everything the section's diagram knows about the others. See `Surroundings`.
    var surroundings = Surroundings()
    /// What the open branch changed, made, or saw main change: said on each card.
    var marks = BranchMarks()
    /// The other sections' cards drawn right now.
    var outsideCards: Set<String> = []
    /// A card by its id — a ghost's id too, as the card it leads to (a `ref` written
    /// through a ghost holds the ghost's), named as this section writes the ghost.
    var lookup: SchemaLookup {
        let own = schemasById, others = outsiders, through = throughGhosts
        return { own[$0] ?? others[$0] ?? through[$0] }
    }
    /// Every card ghost of the project, by id: the card it leads to, named as the section on
    /// screen writes the ghost (`Surroundings.ghostNames`).
    var throughGhosts: [String: SchemaNode] = [:]
    /// The section's card ghosts drawn now, by id: each a box of its own, the card it
    /// leads to drawn whole in it — or a small card saying it leads nowhere.
    var ghostNodes: [String: SchemaNode] = [:]
    /// How each one's header is drawn: the shortcut's mark, its name and what it points at.
    var ghostLooks: [String: CardRenderer.GhostLook] = [:]
    /// The card ghosts drawn now.
    var ghostCards: Set<String> = []
    /// What a merge looked at would take away, drawn now where main puts them (`Surroundings.gone`):
    /// faded and struck through, no line to them, not moved.
    var goneCards: Set<String> = [] { didSet { drawnRects = [:] } }
    /// Those cards by id, as main has them.
    var goneNodes: [String: SchemaNode] = [:]
    /// How a card ghost drawn now is drawn: its header, and whether it leads nowhere.
    func ghostLook(of id: String) -> CardRenderer.GhostLook? { ghostCards.contains(id) ? ghostLooks[id] : nil }

    /// A card drawn here, its rows to lay out: the section's own, a card ghost's box, or one a
    /// merge looked at takes away.
    func drawnCard(_ id: String) -> SchemaNode? { schemasById[id] ?? ghostNodes[id] ?? goneNodes[id] }

    var visible: [SchemaNode] = []
    var rows: [String: CardIndex] = [:]
    var boxes: [String: CGRect] = [:] { didSet { drawnRects = [:] } }
    var edges: [GraphEdge] = []
    /// Content-space origin, subtracted from every coordinate so layer geometry
    /// starts at zero even when cards sit at negative coordinates.
    var origin: CGPoint = .zero
    var contentSize: CGSize = .zero

    var selectedSchemaId: String?

    /// How far each card is scrolled, in rows. Absent means the top.
    ///
    /// Kept here rather than on the project: it is where someone is looking right now,
    /// not something about the model. It survives a filter change because the card
    /// is still the same card, and is clamped on every rebuild in case the card got
    /// shorter underneath it.
    var cardScroll: [String: Int] = [:]
    /// Leftover scroll distance, so a trackpad moves rows at the speed of the hand
    /// rather than one row per event.
    var cardScrollCarry: [String: CGFloat] = [:]
    /// The card this scroll gesture belongs to, held until the next one begins.
    private var scrolling: String?

    /// Which rows are folded, per card, by path. Where someone is looking rather
    /// than something about the model, so it lives here and not on the project. A path
    /// that no longer exists simply folds nothing.
    var cardFolds: [String: Set<String>] = [:]
    /// Cards whose folding someone has set by hand. The default in the settings is
    /// about how a card *opens*; once it has been folded or opened here, saying so
    /// again on the next rebuild would undo the choice while they were looking at it.
    var touchedCards: Set<String> = []

    /// Who lights up for whom. Built once per diagram, read on every hover.
    var neighbours: [String: Set<String>] = [:]
    var hovered: String?

    // MARK: - Layers

    let contentLayer = CALayer()
    var cardLayers: [String: CALayer] = [:]

    /// Which card is in front of which, back to front.
    ///
    /// One order, read by the drawing and the pointer alike. With two — the pointer
    /// walking the project's schema order, the drawing following the order the layers
    /// happened to be created in — a card that had been filtered away and came back
    /// would be drawn on top while the pointer still treated it as wherever the project
    /// listed it. A click on the card in front would land on the one behind, and a
    /// drag would carry the wrong card off.
    private(set) var stack: [String] = []
    var edgeLayers: [String: CAShapeLayer] = [:]
    /// The mark at the owner's end. A layer of its own so it can be filled while
    /// the line is stroked, and so a dashed line does not dash the mark.
    var capLayers: [String: CAShapeLayer] = [:]
    /// The arrowhead at the target's end. Separate again because it is stroked and
    /// never filled — sharing a layer with a filled diamond would fill it too.
    var headLayers: [String: CAShapeLayer] = [:]
    var labelLayers: [String: CATextLayer] = [:]
    /// The frames drawn round groups of cards (`Surroundings.frames`), by id: the dashed box and its
    /// title. Behind the lines, so a line to a card in a group is not cut by its frame.
    var frameLayers: [String: (box: CAShapeLayer, title: CATextLayer)] = [:]
    /// Where each frame is drawn now, in content points: round its cards as they are, dragged too.
    var groupFrames: [String: CGRect] = [:]
    /// The groups put on the diagram (`Surroundings.groups`), as drawn now — moved and sized by hand too.
    var mapGroups: [MapGroup] = [] { didSet { drawnRects = [:] } }
    /// Each group's frame as drawn (`drawnRect`), by its name, while the boxes and the groups stay as they are:
    /// the pointer moving over a picked group asks for it at each step.
    var drawnRects: [String: CGRect] = [:]
    /// Each group's layers, by its name as names are compared (`MapGroups.same`).
    var groupLayers: [String: GroupFrameLayers] = [:]
    /// The group picked, by its name: its outline and its corner shown.
    var pickedGroup: String?
    /// The group that takes what is being dragged, if it were let go now: glowing.
    var receivingGroup: String?

    /// Row highlights ride above the cards as their own layers rather than being
    /// drawn into them. A card is a texture; re-cutting one to tint a single row
    /// would cost the whole card for the width of a pointer move.
    let hoverRowLayer = CALayer()
    /// The grid, faintly (§12). Drawn in the view's own coordinates for what is on
    /// screen only, and again whenever the view moves: a layer the size of the whole
    /// diagram was re-rasterised at every zoom and weighed on every frame of a drag.
    let gridLayer = CAShapeLayer()
    let selectedRowLayer = CALayer()

    var selectedFieldId: String?
    var hoveredRow: (schemaId: String, index: Int)?

    /// The line picked, by its id (`Relation.connection`): drawn thicker, glowing.
    var pickedLine: String?
    /// The handle a line is drawn by hand from (つなぐ): on the right edge of the row or
    /// header under the pointer, where a line may leave it (`canConnect`).
    let handleLayer = CAShapeLayer()
    let handleMark = CAShapeLayer()
    /// The line being dragged from a handle, to the pointer.
    let connectLayer = CAShapeLayer()
    /// The row or header the handle shows on, and where it sits (content points).
    var handleAt: (hit: RowHit, point: CGPoint)?
    /// Whether the handle is drawn now — for the tests.
    var handleShown: Bool { !handleLayer.isHidden }
    /// A line being dragged from a handle: from what, and from where.
    var connectDrag: (source: RowHit, from: CGPoint)?
    /// How near the handle a press takes it, in content points.
    let handleReach: CGFloat = 8
    /// Each drawn line's curve, by its edge's key: where a line is, for a press to find.
    var wires: [String: GraphEdges.Wire] = [:]
    /// Whether the lines were last cut round the cards: to cut them again when this
    /// Mac's setting changes (`LineRouting`).
    var routedNow = false
    /// Whether the lines go round the cards now — for the tests.
    var linesRouted: Bool { routedNow }
    /// The ways round the cards found for the diagrams shown last, and what they were found for: a cut with
    /// the same boxes, the same lines' ends and the same cells takes them rather than searching again — a
    /// search goes with the number of lines and more, and a redraw that moved nothing, or a section shown
    /// again as it was, is drawn as it was left.
    var routeMemory = RouteMemory()
    /// What was last found here: the next search starts from it, so that a card put has only the
    /// lines near it found again (`LineRouter.find`). Kept across the diagrams shown: of another
    /// diagram's, a way stands only where the line's ends and every box near it are the same.
    var lastFound: LineRouter.Found?
    /// The search going on apart from the main thread (`routeApart`): what it was asked for, and which it
    /// is — a later one makes its answer out of date, and stops it.
    var routing: (requests: [LineRouter.Request], boxes: [String: CGRect], cell: CGSize, number: Int)?
    var routings = 0
    /// That search's task: stopped when another is asked for, and when the canvas goes.
    nonisolated(unsafe) var routingTask: Task<Void, Never>?
    /// The lines waiting for the search going on: not drawn until it finds their ways.
    var waiting: Set<String> = []
    /// The search found the ways while a card was held: the lines are cut once it is let go, moved or not.
    var cutOwed = false
    /// From how many lines the ways are searched apart from the main thread: a diagram with fewer is searched
    /// in the time a frame takes, and drawn at once.
    static let routedApart = 150
    /// Whether a diagram with many lines has its ways searched apart from the main thread: the window's canvas
    /// does (`ContentView`). Another — one made for a picture (`MapPicture`) — is drawn once, as it is asked,
    /// its ways searched before it is drawn.
    var searchesApart = false
    /// While cards are dragged or sized: the cards moving, once every line has been cut as a curve for them.
    /// A line that touches none of them is where it was, so a step cuts again only the lines that do.
    var curvedFor: Set<String>?
    /// How many times, for the tests: the ways round the cards were searched, the diagram was rebuilt, a
    /// line's wire was worked out, a line's shape was stroked to find a press on it, a line was restyled.
    var routeSearches = 0
    /// How many lines a way round the cards was searched for, in all those searches.
    var linesSearched = 0
    /// How many searches apart from the main thread were stopped, another asked for before they were done.
    var searchesStopped = 0
    /// Whether a search apart from the main thread is going on — for the tests.
    var searchingApart: Bool { routing != nil }
    var rebuilds = 0
    var wiresCut = 0
    var linesStroked = 0
    var linesRestyled = 0
    /// Whether the lines stay curves whatever this Mac's setting (`LineRouting`): a card's connections
    /// map, whose lines fan in to the card in the middle from the groups round it — cut round the cards
    /// on the grid, they would zig-zag through the other groups.
    var curvesOnly = false {
        didSet { if curvesOnly != oldValue, !edges.isEmpty { withoutAnimation { cutEdges() } } }
    }
    /// Whether the lines are to go round the cards here.
    var routesLines: Bool { !curvesOnly && LineRouting.avoidsCards }
    /// The corners of the line drawn for the relation `id` (a connection's id), round the
    /// cards; empty for a curve — for the tests.
    func corners(ofLine id: String) -> [CGPoint] {
        guard let edge = edges.first(where: { $0.vias.contains { $0.connection == id } }) else { return [] }
        return (wires[edge.key]?.corners ?? []).map { CGPoint(x: $0.x + origin.x, y: $0.y + origin.y) }
    }

    /// Whether the line drawn for the relation `id` (a connection's id) is on the diagram now — for the tests.
    func isShown(line id: String) -> Bool {
        guard let edge = edges.first(where: { $0.vias.contains { $0.connection == id } }),
              let shape = edgeLayers[edge.key] else { return false }
        return !shape.isHidden && shape.path != nil
    }

    /// Below this, a field row is too small to hit on purpose, so a click means the
    /// card. Same threshold the web build uses.
    let rowPickZoom: CGFloat = 0.5

    // MARK: - Viewport

    var zoom: CGFloat = 1
    var offset: CGPoint = .zero

    /// Two floors, because "as far out as I can pinch" and "as far out as this
    /// diagram needs" are different numbers. A real project spans 9592 × 18947, which
    /// asks for 4.7% in a 1194 × 944 viewport — clamping that would put two thirds
    /// of the cards off screen and make 全体表示 look like a dead button.
    let minZoom: CGFloat = 0.1
    let fitMinZoom: CGFloat = 0.02
    let maxZoom: CGFloat = 2.5

    /// Debounce for the work that only matters once the hand stops.
    var settleWork: DispatchWorkItem?

    let probe = FrameProbe()

    var theme: GraphTheme { GraphTheme.current(for: effectiveAppearance) }

    // MARK: - Setup

    override init(frame: NSRect) {
        super.init(frame: frame)
        setUp()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUp()
    }

    /// What it listens to (`setUp`), let go of with it: a canvas made for one picture would otherwise
    /// leave them behind, run on every change of the defaults for the app's life.
    nonisolated(unsafe) private var observers: [NSObjectProtocol] = []

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        routingTask?.cancel()
    }

    private func setUp() {
        wantsLayer = true
        // This Mac's way of drawing lines changed (`LineRouting`): cut them again that way.
        observers.append(NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.drag == nil, self.resizing == nil, !self.edges.isEmpty,
                      self.routedNow != self.routesLines else { return }
                self.withoutAnimation { self.cutEdges() }
            }
        })
        // The screen's language changed: what the cards say is made again in it. Their rows, the words
        // of their ghosts and their documents' texts are kept from the last time they were made.
        observers.append(NotificationCenter.default.addObserver(forName: Language.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.speakAgain() }
        })
        // Sublayers are positioned in content coordinates, which run top-left down.
        // `isFlipped` below only settles drawing and event coordinates for the view
        // itself; manually added sublayers keep the layer's own bottom-left origin
        // until this is set.
        layer?.isGeometryFlipped = true
        layer?.backgroundColor = theme.background.cgColor
        // The canvas is a window onto a diagram far larger than itself, so the root
        // layer has to clip. `contentLayer` deliberately does not — its children sit
        // wherever the layout put them, well outside its own bounds — which means
        // without this the cards draw straight over the toolbar above.
        layer?.masksToBounds = true
        contentLayer.anchorPoint = .zero
        contentLayer.masksToBounds = false
        layer?.addSublayer(contentLayer)
        gridLayer.fillColor = nil
        gridLayer.lineWidth = 1
        gridLayer.anchorPoint = .zero
        gridLayer.actions = ["path": NSNull(), "bounds": NSNull(), "position": NSNull(), "hidden": NSNull()]
        layer?.insertSublayer(gridLayer, below: contentLayer)
        restyleGrid()

        for highlight in [selectedRowLayer, hoverRowLayer] {
            highlight.anchorPoint = .zero
            highlight.isHidden = true
            highlight.cornerRadius = 3
            contentLayer.addSublayer(highlight)
        }
        // Above every card: the handle sits on a card's edge, the line dragged crosses them.
        handleLayer.bounds = CGRect(x: 0, y: 0, width: 12, height: 12)
        handleLayer.path = CGPath(ellipseIn: CGRect(x: 1, y: 1, width: 10, height: 10), transform: nil)
        handleLayer.lineWidth = 1.5
        handleLayer.isHidden = true
        handleLayer.zPosition = Depth.card + Depth.cardBand + 1
        let plus = CGMutablePath()
        plus.move(to: CGPoint(x: 6, y: 3.5))
        plus.addLine(to: CGPoint(x: 6, y: 8.5))
        plus.move(to: CGPoint(x: 3.5, y: 6))
        plus.addLine(to: CGPoint(x: 8.5, y: 6))
        handleMark.path = plus
        handleMark.lineWidth = 1.4
        handleMark.lineCap = .round
        handleMark.frame = handleLayer.bounds
        handleLayer.addSublayer(handleMark)
        contentLayer.addSublayer(handleLayer)
        connectLayer.anchorPoint = .zero
        connectLayer.fillColor = nil
        connectLayer.lineWidth = 1.5
        connectLayer.lineDashPattern = [5, 3]
        connectLayer.lineCap = .round
        connectLayer.isHidden = true
        connectLayer.zPosition = Depth.card + Depth.cardBand + 1
        contentLayer.addSublayer(connectLayer)
        // The region drawn in the selection mode.
        marqueeLayer.anchorPoint = .zero
        marqueeLayer.lineWidth = 1
        marqueeLayer.lineDashPattern = [4, 3]
        marqueeLayer.isHidden = true
        marqueeLayer.zPosition = Depth.card + Depth.cardBand + 1
        contentLayer.addSublayer(marqueeLayer)
        for layer in [handleLayer, handleMark, connectLayer, marqueeLayer] {
            layer.actions = ["position": NSNull(), "path": NSNull(), "hidden": NSNull(), "bounds": NSNull()]
        }
        restyleHighlights()

        let area = NSTrackingArea(
            rect: .zero,
            options: [.activeInKeyWindow, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited],
            owner: self)
        addTrackingArea(area)
    }

    /// What sits in front of what.
    ///
    /// Sublayer order would decide this otherwise, and sublayer order is creation
    /// order — which changes as cards and edges come and go with the project. Left to
    /// that, a cardinality label could sit on top of a card whose own line ran behind
    /// it, reading as though the label belonged to the field it happened to land on.
    ///
    /// A line runs *behind* the cards it connects. It is the cards that are being
    /// read; a line crossing one would take a row away to say something about two
    /// other cards. Its label goes with it.
    ///
    /// Cards share a band, one step each in `stack` order. A row highlight sits a
    /// fraction of a step above the card it marks — not above every card, where the
    /// selected row of a card behind would show through the card in front of it, as
    /// a bar across somebody else's fields.
    enum Depth {
        /// The groups, the larger behind, each below the frames a connections map draws (none draws both).
        static let group: CGFloat = -3
        static let frame: CGFloat = -1
        static let edge: CGFloat = 0
        static let label: CGFloat = 1
        static let card: CGFloat = 5
        static let cardBand: CGFloat = 4
        static let selectedRow: CGFloat = 0.25
        static let hoverRow: CGFloat = 0.5
        /// A ui part's tag, note and dot: above every card, as the mock lays them over every part; and
        /// the outlines of the part under the pointer and of those picked above them, so a part picked
        /// under others is still seen.
        static let decor: CGFloat = card + cardBand + 0.1
        static let decorBand: CGFloat = 0.4
        static let hoverOutline: CGFloat = card + cardBand + 0.6
        static let pickOutline: CGFloat = card + cardBand + 0.7
    }

    var depthStep: CGFloat { Depth.cardBand / CGFloat(max(stack.count, 1)) }

    func depth(ofCard id: String) -> CGFloat {
        Depth.card + CGFloat(stack.firstIndex(of: id) ?? 0) * depthStep
    }

    /// Put every card, and the two highlights, at the depth `stack` gives them.
    private func restack() {
        let step = depthStep
        for (rank, id) in stack.enumerated() {
            cardLayers[id]?.zPosition = Depth.card + CGFloat(rank) * step
            partDecorLayers[id]?.zPosition = Depth.decor + CGFloat(rank) * Depth.decorBand / CGFloat(max(stack.count, 1))
        }
        if let id = hoveredRow?.schemaId {
            hoverRowLayer.zPosition = depth(ofCard: id) + Depth.hoverRow * step
        }
        if let id = selectedSchemaId {
            selectedRowLayer.zPosition = depth(ofCard: id) + Depth.selectedRow * step
        }
    }

    /// Bring a card to the front — the one being handled is the one being looked at,
    /// and a card dragged across another should not slide underneath it.
    /// Never in a ui section: its order is the section's, as the mock stacks it.
    func raise(_ id: String) {
        guard !drawsParts, let at = stack.firstIndex(of: id), at != stack.count - 1 else { return }
        stack.append(stack.remove(at: at))
        withoutAnimation { restack() }
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    /// Return or Enter on what is picked does what a double-click on it does (overview §13); Delete asks
    /// whether to delete it.
    override func keyDown(with event: NSEvent) {
        // Esc: out of the selection mode.
        if event.keyCode == 53, selecting {
            setSelecting(false)
            return
        }
        // Delete and Forward Delete: asked whether to delete what is picked, as the menu's 「カードを削除…」 asks.
        let deleteKeys: Set<UInt16> = [51, 117]
        if deleteKeys.contains(event.keyCode) {
            let ids = picks.isEmpty ? (picked.map { [$0.card] } ?? []) : picks.sorted()
            if !ids.isEmpty, let onDeleteRequest {
                onDeleteRequest(ids)
                return
            }
        }
        let returnKeys: Set<UInt16> = [36, 76]
        if returnKeys.contains(event.keyCode), let hit = picked {
            if canEditInPlace?(hit.card) == true {
                beginInPlace(hit.card)
            } else {
                onFollow?(hit)
            }
            return
        }
        super.keyDown(with: event)
    }

    /// What is picked here: the card, and its row marked — nil when nothing is, or the card
    /// is no longer drawn.
    var picked: RowHit? {
        guard let id = selectedSchemaId, cardLayers[id] != nil else { return nil }
        let row = selectedFieldId.flatMap { key in rows[id]?.content.all.first { Self.rowKey($0) == key } }
        return RowHit(card: id, row: row)
    }

    /// How a row is marked as picked: a field by its id — a field's path can be the same on
    /// two cards' inlined copies — any other row by its path on the card.
    nonisolated static func rowKey(_ row: CardRow) -> String { row.field?.id ?? row.path }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        layer?.backgroundColor = theme.background.cgColor
        restyleGrid()
        redrawAllCards()
        restyleEdges()
        restyleFrames()
        restyleGroups()
        restyleHighlights()
    }

    // MARK: - Loading a project

    /// Section cards that stand for what this section points at — drawn on the
    /// right; the others, what points into it, on the left.
    var sectionGhostSides: Set<String> = []
    /// The section ghosts drawn now, by id — cards that stand for other cards.
    var sectionGhostNodes: [String: SchemaNode] = [:]
    /// How many grid rows each section ghost takes with no kind of line hidden: what it is stacked by, so a
    /// filter never stacks the ghosts tighter than the core counts them (`tools/surround.rs`).
    var sectionGhostRows: [String: Int] = [:]
    /// How each section ghost's head is drawn: its section's mark, and what it is as an actor.
    var sectionGhostLooks: [String: SectionGhosts.Look] = [:]
    /// The boxes of a working directory's folders that reading the folder no longer finds (`Surroundings`).
    var missingFolders: Set<String> = []
    /// Whether a box was moved or sized here by hand since the diagram was last shown, and where the boxes
    /// dropped were written (`keptCell`).
    var heldByHand = false
    var droppedAt: [String: GridPoint] = [:]
    /// Whether the diagram last shown was drawn as a ui section's parts.
    var shownParts = false
    /// Whether the diagram last shown was drawn as a whiteboard.
    var shownSketches = false
    /// A look and a card to show again (`whole` as `reveal` takes it), held until the panel has its size.
    var pendingLook: Look?
    var pendingReveal: (card: String, whole: Bool)?
    /// How far in from the panel's edge a card brought into view whole sits, in the panel's points.
    let revealMargin: CGFloat = 24
    /// A card to go to, and the row to mark, held until the panel has its size and has
    /// looked where it looked before — the look put back after would move the view away.
    var pendingFocus: (card: String, row: String?)?

    // MARK: - Layers

    func layerFrame(_ id: String) -> CGRect {
        (boxes[id] ?? .zero).offsetBy(dx: -origin.x, dy: -origin.y)
    }

    func syncCardLayers() {
        // Cards that stay keep their place; a card arriving goes on top, which is
        // where a new layer has always been drawn.
        let present = Set(visible.map(\.id))
        let stacked = Set(stack)
        if drawsParts {
            // A ui section's parts lie as the mock lays them: in the section's order, the later above.
            var seen = Set<String>()
            stack = visible.map(\.id).filter { seen.insert($0).inserted }
        } else {
            stack = stack.filter { present.contains($0) }
                + visible.map(\.id).filter { !stacked.contains($0) }
        }

        var stale = Set(cardLayers.keys)
        for schema in visible {
            stale.remove(schema.id)
            let layer = cardLayers[schema.id] ?? {
                let l = CALayer()
                l.anchorPoint = .zero
                l.contentsGravity = .resize
                // A shadow per card would be 163 offscreen passes; the border does
                // the same job of lifting the card off the canvas.
                cardLayers[schema.id] = l
                contentLayer.addSublayer(l)
                return l
            }()
            layer.frame = layerFrame(schema.id)
        }
        for id in stale {
            cardLayers[id]?.removeFromSuperlayer()
            cardLayers.removeValue(forKey: id)
            layerLooks[id] = nil
        }
        drawnIds = Set(cardLayers.keys)
        syncPartLayers()
        // Drawn once the view is where it will look (`drawUndrawn`), at the scale it is seen at: not
        // first at the base scale and again finer as it settles.
        undrawn = drawnIds
        restack()
    }

    /// The cards laid out and not drawn yet (`drawUndrawn`).
    private var undrawn: Set<String> = []
    /// The cards whose pictures were made, not found kept (`CardImages`), in the order made: kept only while a
    /// test counts them (not nil).
    var picturesMade: [String]?
    /// The cards that have a layer now: a reference row names a card that has none, rather than promising a
    /// line.
    var drawnIds: Set<String> = []
    /// What each card's layer holds the picture of (`CardImages.Key`): a card whose face is the same is left as
    /// it is — its layer holds its picture already, whether or not the pictures kept (`CardImages`, a budget of
    /// their own) still have it.
    private(set) var layerLooks: [String: CardImages.Key] = [:]

    /// Of all the cards drawn, what a card's face reads (`CardRenderer.trailingText`): whether each card its
    /// reference rows point at is drawn, in its rows' order. A card shown or hidden draws again only the
    /// cards that point at it — not every card on the diagram.
    private func pointedAtDrawn(_ schema: SchemaNode, _ content: CardContent, into look: inout Hasher) {
        for row in content.rows {
            guard let field = row.field, field.type.isRef else { continue }
            for to in field.shapeIds where to != schema.id {
                look.combine(drawnIds.contains(to))
            }
        }
    }

    /// The cards not drawn yet, drawn at the scale they are seen at — once the view has its size and
    /// looks where it will; until then, as soon as it does (`layout`), or on the next turn at the
    /// latest, for a view that is never laid out.
    func drawUndrawn() {
        guard !undrawn.isEmpty else { return }
        guard bounds.width > 0, bounds.height > 0, pendingLook == nil else {
            // In a window, it is laid out and drawn there; one that is not is drawn as it is.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window == nil else { return }
                self.drawUndrawnNow()
            }
            return
        }
        drawUndrawnNow()
    }

    private func drawUndrawnNow() {
        guard !undrawn.isEmpty else { return }
        let ids = undrawn
        undrawn = []
        DiagramTimes.measure("layers") {
            withoutAnimation {
                for id in ids { drawCard(id, scale: wantedScale(id)) }
            }
        }
    }

    /// The scale a card is drawn at where the view looks now: finer on screen once zoomed in far
    /// enough (`settle`), the base scale elsewhere.
    func wantedScale(_ id: String) -> CGFloat {
        guard bounds.width > 0, bounds.height > 0, zoom >= CardRenderer.sharpFromZoom else { return CardRenderer.baseScale }
        return boxes[id]?.intersects(settleArea) == true ? CardRenderer.sharpScale : CardRenderer.baseScale
    }

    /// What `settle` draws finer: the part on screen, and a card's width around it.
    var settleArea: CGRect {
        CGRect(origin: toContent(.zero), size: CGSize(width: bounds.width / zoom, height: bounds.height / zoom))
            .insetBy(dx: -CardGeometry.cardWidth, dy: -CardGeometry.cardWidth)
    }

    func drawCard(_ id: String, scale: CGFloat) {
        guard let schema = schemasById[id] ?? ghostNodes[id] ?? goneNodes[id] ?? outsiders[id] ?? sectionGhostNodes[id],
              let layer = cardLayers[id],
              let content = rows[id]?.content else { return }
        undrawn.remove(id)
        if isPart(id) {
            layerLooks[id] = nil
            drawPart(id, schema, layer: layer, scale: scale)
            return
        }
        if isSketch(id) {
            layerLooks[id] = nil
            drawSketch(id, schema, layer: layer, scale: scale)
            return
        }
        let size = boxes[id]?.size ?? boxSize(id, content)
        let theme = self.theme
        let selected = selectedSchemaId == id || picks.contains(id)
        let outside = outsideCards.contains(id), temporary = surroundings.temporary.contains(id)
        let gone = goneCards.contains(id)
        let missing = missingFolders.contains(id)
        let mark: ChangeMark? = gone ? .removed : marks.mark(for: id)
        let document = content.document ? documentBody(schema, size: size) : nil
        if document != nil, document?.image == nil { docPending.insert(id) } else { docPending.remove(id) }
        let grip = resizable(id)
        // Everything the face shows: a card drawn before with all of it the same is not drawn again.
        var look = Hasher()
        look.combine(schema)
        look.combine(content)
        look.combine(theme.isDark)
        look.combine(selected)
        pointedAtDrawn(schema, content, into: &look)
        look.combine(outside)
        look.combine(temporary)
        look.combine(ghostLooks[id])
        look.combine(sectionGhostLooks[id])
        look.combine(gone)
        look.combine(missing)
        look.combine(mark)
        look.combine(grip)
        look.combine(Language.current)
        look.combine(CardGeometry.maxRows)
        if let document {
            look.combine(document.picture)
            look.combine(document.image == nil)
            look.combine(document.size.width)
            look.combine(document.size.height)
            look.combine(document.zoom)
            look.combine(document.offset.x)
            look.combine(document.offset.y)
            look.combine(document.cut)
        }
        let key = CardImages.Key(card: id, look: look.finalize(), width: size.width, height: size.height, scale: scale)
        if layerLooks[id] == key, layer.contents != nil { return }
        let image: CGImage
        if let kept = CardImages.shared.image(key) {
            image = kept
        } else {
            guard let made = CardRenderer.image(
                for: schema, content: content, theme: theme,
                scale: scale, selected: selected,
                drawn: drawnIds, outside: outside,
                temporary: temporary, ghost: ghostLooks[id], section: sectionGhostLooks[id],
                gone: gone, missing: missing, mark: mark,
                width: size.width, height: size.height,
                document: document, grip: grip) else { return }
            CardImages.shared.keep(made, for: key)
            picturesMade?.append(id)
            image = made
        }
        layer.contents = image
        layer.contentsScale = scale
        layerLooks[id] = key
    }

    // MARK: - UI parts

    /// Whether `id` is drawn as a ui part: an html, svg or frame card of the ui section drawn — not another
    /// section's, a card ghost's box, nor one a merge looked at takes away.
    func isPart(_ id: String) -> Bool {
        guard drawsParts, let card = schemasById[id], !outsideCards.contains(id), !ghostCards.contains(id),
              !goneCards.contains(id) else { return false }
        return Self.partKinds.contains(card.kind)
    }

    static let partKinds: Set<SchemaKind> = [.html, .svg, .frame]

    // MARK: - Whiteboard

    /// The picture each part was last drawn with: drawn on while a newer face is read or taken, so a part
    /// keeps its look rather than going back to its outline.
    var partShown: [String: DocSnapshots.Picture] = [:]
    /// The face each part was last drawn from: how fine its picture is asked for follows its size.
    var partFaces: [String: PartFace] = [:]
    /// How fine each part's picture was last asked for.
    var partSharp: [String: CGFloat] = [:]
    /// The parts waiting for a newer face (`partFace`): asked to call back once.
    var partAwaiting: Set<String> = []
    /// Each part's tag, note and dot (`PartDecor`), a layer above every card, and where they lie in its box.
    var partDecorLayers: [String: CALayer] = [:]
    var partDecorLayouts: [String: PartDecor.Layout] = [:]
    /// What each part's layer was last drawn from: drawn again only when it changes.
    var partDecorDrawn: [String: Int] = [:]
    /// The outline of the part under the pointer, and of each part picked.
    let partHoverLayer = CALayer()
    var partPickLayers: [String: CALayer] = [:]
    /// The part under the pointer.
    var hoveredPart: String?

    // MARK: - Writing cards

    /// How far each document card is zoomed into, 1 being its page across the card, and
    /// moved, in the card's points once zoomed. How it is looked at: not kept.
    var docZoom: [String: CGFloat] = [:]
    var docScroll: [String: CGPoint] = [:]
    /// The page each document card's picture is of, as last drawn, in its own points.
    var docPages: [String: CGSize] = [:]
    /// How fine each zoomed card's picture is asked for once its zoom has settled.
    var docSharp: [String: CGFloat] = [:]
    var docSettle: [String: DispatchWorkItem] = [:]
    /// The document cards waiting for a newer page (`documentText`): asked to call back once.
    var docAwaiting: Set<String> = []
    /// The picture each document card was last drawn with, at its width and appearance: drawn on
    /// while the picture of a newer page is being taken, rather than saying it is being drawn.
    var docShown: [String: (width: Int, dark: Bool, picture: DocSnapshots.Picture)] = [:]
    /// The document cards last drawn saying their page is being drawn.
    var docPending: Set<String> = []
    /// The document card whose gestures are its own while Option is held, for this gesture.
    private var magnifying: String?
    /// The card being sized by its corner: where it was, the size it had as it was pressed and
    /// whether that had a height of its own, and the size it has now.
    var resizing: (id: String, box: CGRect, start: GridSize, hadHeight: Bool, size: GridSize)?
    /// Whether the pointer shows the corner's arrows.
    var gripCursor = false

    // MARK: - Groups on the diagram

    var frameDrag: FrameDrag?
    /// A group being sized by its corner: its name, its cells as pressed and as they are now.
    var frameResize: (name: String, start: GridRect, now: GridRect)?

    // MARK: - Naming a group where it goes

    /// A group being named, over its strip: where it goes (its cells), the boxes it frames when made round them, the
    /// field it is named in and the frame drawn meanwhile.
    var naming: (group: MapGroup, around: [String]?, field: NSTextField, layers: GroupFrameLayers)?

    // MARK: - Viewport

    func applyViewport() {
        contentLayer.transform = CATransform3DMakeScale(zoom, zoom, 1)
        contentLayer.position = offset
        if drawsParts { outlineWidths() }
        syncGrid()
        updateOffscreenHints()
        layoutInPlace()
        layoutNaming()
    }

    // MARK: - Writing a card where it is

    /// The field a card is written in where it is, over it: the card, and the field.
    var inPlace: (id: String, scroll: NSScrollView, text: InPlaceTextView)?

    // MARK: - Cards off screen

    lazy var hintLayers: [Side: (band: CAGradientLayer, label: CATextLayer)] = {
        var made: [Side: (CAGradientLayer, CATextLayer)] = [:]
        for side in Side.allCases {
            let band = CAGradientLayer()
            band.isHidden = true
            band.zPosition = 1000
            let label = CATextLayer()
            label.font = Typeface.system(12, .semibold)
            label.fontSize = 12
            label.alignmentMode = .center
            label.isHidden = true
            label.zPosition = 1001
            layer?.addSublayer(band)
            layer?.addSublayer(label)
            made[side] = (band, label)
        }
        return made
    }()
    let hintThickness: CGFloat = 22
    /// Whether the bands that count the cards off each side are drawn: not on a picture, which
    /// says in words what part of the diagram it is of.
    var showsOffscreenHints = true

    // MARK: - Input

    override func scrollWheel(with event: NSEvent) {
        let done = probe.begin()
        defer { done() }

        let point = convert(event.locationInWindow, from: nil)

        // Option scrolls the card under the pointer. Command stays zoom: pointing at
        // a card and zooming into it is the usual way to zoom, and taking that away
        // to add this would be a trade rather than an addition.
        //
        // The target is decided once, when the gesture starts, and held for the rest
        // of it. A trackpad keeps sending momentum events after the fingers lift, by
        // which time Option is usually already released — those arrived as ordinary
        // scrolling and threw the whole canvas across the screen.
        if event.phase.contains(.began) || (event.phase.isEmpty && event.momentumPhase.isEmpty) {
            scrolling = event.modifierFlags.contains(.option)
                ? schema(at: toContent(point)).flatMap {
                    // A part is a picture of a page: nothing in it to move.
                    !isPart($0) && ((rows[$0]?.content.hidden ?? 0) > 0 || isDocument($0)) ? $0 : nil
                }
                : nil
        }
        // A document card is moved inside both ways and zoomed with ⌘, as the diagram is.
        if let id = scrolling, isDocument(id) {
            if event.modifierFlags.contains(.command) {
                zoomDocument(id, by: 1 - event.scrollingDeltaY * 0.005, at: point)
            } else {
                moveDocument(id, dx: event.scrollingDeltaX, dy: event.scrollingDeltaY)
            }
            return
        }
        if let id = scrolling {
            // Swallowed even at the card's end: falling through to panning halfway
            // through a flick is the same surprise in a smaller costume.
            scrollCard(id, by: event.scrollingDeltaY)
            return
        }

        if event.modifierFlags.contains(.command) {
            let factor = 1 - event.scrollingDeltaY * 0.005
            setZoom(zoom * factor, anchor: point)
            return
        }

        // Both axes at once, rather than a scroll container: native scrolling
        // axis-locks a trackpad gesture, and a two-finger diagonal swipe has to move
        // diagonally.
        panBy(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY)
    }

    /// Where each line's mark (a cardinality and the like) is drawn, in the diagram's space as the cards' boxes are.
    var lineMarkFrames: [String: CGRect] {
        labelLayers.mapValues { $0.frame.offsetBy(dx: origin.x, dy: origin.y) }
    }

    /// The layers in the order a picture of them draws them. `render(in:)` draws sublayers in the order they
    /// were added, not by their `zPosition` as the screen
    /// does: put in that order first, a line's mark added after the cards would be drawn over them.
    static func paintingOrder(_ layers: [CALayer]) -> [CALayer] {
        layers.enumerated()
            .sorted { ($0.element.zPosition, $0.offset) < ($1.element.zPosition, $1.offset) }
            .map(\.element)
    }

    /// Render the whole diagram as it currently stands, for checking the drawing
    /// without a screen.
    ///
    /// `CALayer.render(in:)` walks the tree itself and does not honour
    /// `isGeometryFlipped`, so what it produces is a vertically mirrored copy of
    /// what the window shows. The counter-flip here is a property of that call, not
    /// of the canvas — on screen the layers are already the right way up.
    func snapshot() -> CGImage? {
        guard let root = layer, bounds.width > 0, bounds.height > 0 else { return nil }
        let scale: CGFloat = 2
        guard let ctx = CGContext(
            data: nil, width: Int(bounds.width * scale), height: Int(bounds.height * scale),
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1, y: -1)
        if let layers = contentLayer.sublayers {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            contentLayer.sublayers = Self.paintingOrder(layers)
            CATransaction.commit()
        }
        root.render(in: ctx)
        return ctx.makeImage()
    }

    override func magnify(with event: NSEvent) {
        let done = probe.begin()
        defer { done() }
        let point = convert(event.locationInWindow, from: nil)
        // With Option held, a pinch over a document card zooms inside it: decided
        // as the gesture starts and held to its end, as scrolling is.
        if event.phase.contains(.began) || event.phase.isEmpty {
            magnifying = event.modifierFlags.contains(.option)
                ? schema(at: toContent(point)).flatMap { isDocument($0) && !isPart($0) ? $0 : nil } : nil
        }
        if let id = magnifying {
            zoomDocument(id, by: 1 + event.magnification, at: point)
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) { magnifying = nil }
            return
        }
        setZoom(zoom * (1 + event.magnification), anchor: point)
    }

    var drag: (id: String, grab: CGPoint, box: CGRect)?
    /// Whether the card held by its header has moved under the pointer since it was pressed.
    var dragMoved = false

    // MARK: - The selection mode

    /// The selection mode: a drag from where no card is draws a region instead of moving the view —
    /// the boxes any of it takes, or with ⌥ the whole of each (MCP's `region`: `intersect`,
    /// `contain`) — and a drag of one of those picked moves them all. Turned on and off from the
    /// menu where no card is; off with Esc. Out of it, nothing is as it was.
    var selecting = false
    var onSelectingChanged: ((Bool) -> Void)?
    /// The boxes a region picked, drawn as picked.
    var picks: Set<String> = []
    /// The region being drawn, in content coordinates.
    var marquee: (from: CGPoint, to: CGPoint)?
    let marqueeLayer = CAShapeLayer()
    /// The picked boxes moved together: where the pointer took hold, and where each was.
    var groupDrag: (grab: CGPoint, boxes: [String: CGRect])?
    private var panning: CGPoint?
    /// Where a press on no card began, until the pointer moves far enough to make
    /// it a pan.
    private var pressedEmpty: CGPoint?
    /// Where the pointer was last seen while dragging a card, in view points.
    ///
    /// The auto-scroll needs it every frame while the hand is holding still at the
    /// edge — the pointer is not moving, so no event arrives, but the world under it
    /// is, and the card has to keep up with the pointer rather than with the world.
    var dragPoint: CGPoint?
    var edgeLink: CADisplayLink?
    /// How close to the edge starts the scroll, and how fast it goes there.
    let edgeMargin: CGFloat = 56
    let edgeSpeed: CGFloat = 16
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let content = toContent(point)
        // A group being named, and the diagram pressed instead: let go, as Esc does.
        endNaming(keep: false)
        if drawsArrow, onConnect != nil, let id = schema(at: content),
           isSketch(id) || (drawsSketches && schemasById[id]?.kind == .svg) {
            connectDrag = (RowHit(card: id, row: nil), content)
            hideHandle()
            return
        }
        // The handle on a row's edge: a line drawn from it by hand (つなぐ), not the card moved.
        if let shown = handleAt, onConnect != nil,
           hypot(content.x - shown.point.x, content.y - shown.point.y) <= handleReach {
            connectDrag = (shown.hit, shown.point)
            return
        }
        // Where no card is: the corner of the group picked sizes it; a group's strip picks it, and a drag from
        // there moves it with what is in it, as a card's header does. The rest of a group is the diagram's.
        if schema(at: content) == nil, onGroupGrip(content), let name = pickedGroup,
           let group = MapGroups.named(name, in: mapGroups) {
            frameResize = (group.name, group.cells, group.cells)
            hideHandle()
            return
        }
        if schema(at: content) == nil, let name = groupStrip(at: content), let group = MapGroups.named(name, in: mapGroups) {
            pickGroup(group.name)
            if onMoveGroup != nil { beginFrameDrag(group, at: content) }
            return
        }
        // The selection mode: a region drawn from where no card is, not the view moved.
        if selecting, schema(at: content) == nil {
            marquee = (content, content)
            return
        }
        // A band at the edge, where no card is under the pointer, is a way to go.
        if schema(at: content) == nil, followHint(at: point) { return }
        // A line, where no card is: picked — and a drag from it still moves the view.
        if schema(at: content) == nil, onPickLine != nil, let line = line(at: content) {
            showLine(line.connection)
            onPickLine?(line)
            panning = point
            return
        }
        if let id = schema(at: content) { raise(id) }

        // What a press changes — a fold mark, a custom card's switch or option — changes
        // once a press: the second press of a double-click is the same press again, not a
        // second change, nor a way to where the row points (overview §13).
        // The disclosure mark first: it sits inside the row, and a click there means
        // "show me what is under this" rather than "select this".
        if let id = schema(at: content), let path = disclosure(at: content, in: id) {
            if event.clickCount < 2 { toggleFold(id, path: path) }
            return
        }

        // A custom card's switch or option, pressed: it changes, and nothing is picked.
        if let id = schema(at: content), let press = formPress(at: content, in: id), let onFormPress {
            if event.clickCount < 2 { onFormPress(id, press) }
            return
        }
        // A menu on a card (a face's dropdown list, a choice whose options do not fit): its
        // options, the one chosen checked; one chosen, as an option pressed.
        if let id = schema(at: content), let menu = formMenu(at: content, in: id), let onFormPress {
            if event.clickCount < 2 { popUpFormMenu(menu, of: id, onFormPress) }
            return
        }

        // A boxed card's corner sizes it.
        if let id = schema(at: content), onGrip(content, of: id), let box = boxes[id] {
            let start = GridSize(w: Int((box.width / unit.width).rounded()), h: Grid.rows(forHeight: Double(box.height)))
            resizing = (id, box, start, schemasById[id]?.size?.h != nil, start)
            // The handle off while its edge moves from under it (as for a drag, below).
            hideHandle()
            return
        }

        // Twice: where the row points, or what the header does — the first press picked it.
        // A card its kind writes where it is (a note): written there.
        if event.clickCount >= 2, let id = schema(at: content) {
            if canEditInPlace?(id) == true {
                beginInPlace(id)
            } else {
                onFollow?(RowHit(card: id, row: aimedRow(at: content, in: id)))
            }
            return
        }

        if let hit = select(at: content), hit.row == nil, let box = boxes[hit.card],
           isWhole(hit.card) || content.y - box.minY <= CardGeometry.headerHeight, !goneCards.contains(hit.card),
           canMoveByHand?(hit.card) ?? true {
            // Dragging the header moves the card — a section ghost's too, a ui part by any point of it;
            // anywhere else moves the view, so the whole canvas stays grabbable. One of those a region picked:
            // all of them, as they are among themselves.
            // The handle stays where it was put while the card goes from under it — and a press there
            // would draw a line from where the card no longer is: off until the pointer next moves.
            if picks.count > 1, picks.contains(hit.card) {
                groupDrag = (content, Dictionary(uniqueKeysWithValues: picks.compactMap { id in boxes[id].map { (id, $0) } }))
                hideHandle()
                return
            }
            drag = (hit.card, content, box)
            dragMoved = false
            hideHandle()
            return
        }
        if schema(at: content) == nil { pressedEmpty = point }
        panning = point
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        // Right-clicking selects too. The items act on the selection, so what was
        // aimed at and what they operate on have to be the same thing.
        let content = toContent(convert(event.locationInWindow, from: nil))
        if let id = schema(at: content) { raise(id) }
        // Where no card is: a group made there, the boxes picked framed, the selection mode — on every diagram
        // that holds groups, the first two.
        guard schema(at: content) == nil else { return onRowMenu?(select(at: content)) }
        let menu = onRowMenu?(nil) ?? NSMenu()
        if onAddGroup != nil {
            let cell = GridPoint(x: Int((content.x / unit.width).rounded(.down)), y: Int((content.y / unit.height).rounded(.down)))
            menu.addItem(ActionMenuItem(L10n[.Diagram.groupAdd]) { [weak self] in self?.beginNamingGroup(at: cell) })
        }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        if selecting, !picks.isEmpty, onFrameGroup != nil {
            let ids = picks.sorted()
            menu.addItem(ActionMenuItem(L10n[.Diagram.groupPicked]) { [weak self] in self?.beginNamingGroup(around: ids) })
            menu.addItem(.separator())
        }
        let on = selecting
        menu.addItem(ActionMenuItem(on ? L10n[.Diagram.canvasExitSelecting] : L10n[.Diagram.canvasEnterSelecting]) { [weak self] in
            self?.setSelecting(!on)
        })
        return menu
    }
    override func mouseDragged(with event: NSEvent) {
        let done = probe.begin()
        defer { done() }

        let point = convert(event.locationInWindow, from: nil)

        if let connecting = connectDrag {
            // The line drawn to the pointer, and the row it would land on marked.
            let content = toContent(point)
            let path = CGMutablePath()
            path.move(to: CGPoint(x: connecting.from.x - origin.x, y: connecting.from.y - origin.y))
            path.addLine(to: CGPoint(x: content.x - origin.x, y: content.y - origin.y))
            withoutAnimation {
                connectLayer.path = path
                connectLayer.isHidden = false
            }
            let id = schema(at: content)
            showHoveredRow(id, id.flatMap { row(at: content, in: $0) })
            return
        }
        if resizing != nil {
            resizeCard(to: toContent(point))
            return
        }
        if frameResize != nil {
            resizeFrame(to: toContent(point))
            return
        }
        if frameDrag != nil {
            dragPoint = point
            moveGroup()
            moveFrames()
            updateEdgeScroll()
            return
        }
        if drag != nil {
            dragPoint = point
            moveDraggedCard()
            updateEdgeScroll()
            return
        }
        if marquee != nil {
            dragPoint = point
            stretchMarquee()
            updateEdgeScroll()
            return
        }
        if groupDrag != nil {
            dragPoint = point
            moveGroup()
            updateEdgeScroll()
            return
        }

        if let pressed = pressedEmpty, hypot(point.x - pressed.x, point.y - pressed.y) > 3 {
            pressedEmpty = nil
        }
        if let start = panning {
            offset.x += point.x - start.x
            offset.y += point.y - start.y
            panning = point
            withoutAnimation { applyViewport() }
        }
    }
    override func mouseUp(with event: NSEvent) {
        stopEdgeScroll()
        if let connecting = connectDrag {
            // Let go on a card's header or a row: つなぐ to it — not to the very place it left.
            connectDrag = nil
            withoutAnimation {
                connectLayer.isHidden = true
                connectLayer.path = nil
            }
            hideHandle()
            let point = convert(event.locationInWindow, from: nil)
            let content = toContent(point)
            if let id = schema(at: content) {
                let target = RowHit(card: id, row: aimedRow(at: content, in: id))
                if target != connecting.source { onConnect?(connecting.source, target, point) }
            }
            return
        }
        if let resizing {
            self.resizing = nil
            // Let go: the lines round the cards again, and a group's frame round the card's new size.
            withoutAnimation {
                cutEdges()
                syncGroupLayers()
            }
            tellOverlaps()
            if let written = Self.sizeWritten(start: resizing.start, hadHeight: resizing.hadHeight, now: resizing.size) {
                heldByHand = true
                onResizeByHand?(resizing.id, written)
                // A width alone: as tall as its rows again, not as the cell it was let go on.
                if written.h == nil { resettle(resizing.id, size: written) }
            }
            // A part's face is the size of its box: asked again at the size written.
            if isPart(resizing.id) { redrawDocument(resizing.id) }
            if isSketch(resizing.id) { drawCard(resizing.id, scale: wantedScale(resizing.id)) }
            return
        }
        if let resize = frameResize {
            frameResize = nil
            // Sized: stacked again by its new size, and written.
            withoutAnimation { syncGroupLayers() }
            if resize.now.w != resize.start.w || resize.now.h != resize.start.h {
                heldByHand = true
                onResizeGroup?(resize.name, resize.now.w, resize.now.h)
            }
            return
        }
        if let frames = frameDrag {
            let held = groupDrag?.boxes ?? [:]
            frameDrag = nil
            groupDrag = nil
            dragPoint = nil
            dropFrames(frames, boxes: held)
            return
        }
        if let region = marquee {
            // A region drawn: what it takes, picked (with ⌥, only what it takes whole). A press
            // with no drag lets go of what was picked.
            marquee = nil
            dragPoint = nil
            withoutAnimation { marqueeLayer.isHidden = true }
            let drawn = hypot(region.to.x - region.from.x, region.to.y - region.from.y) > 3
            pick(drawn ? regionPicks(region.from, region.to, whole: event.modifierFlags.contains(.option)) : [])
            if !drawn {
                showGroup(nil)
                onClickEmpty?()
            }
            return
        }
        if let group = groupDrag {
            groupDrag = nil
            dragPoint = nil
            dropGroup(group)
            return
        }
        showReceiving(nil)
        // Pressed and let go where it was is a click, not a placement: not moved off another card it overlaps.
        if let drag, let box = boxes[drag.id], dragMoved || box != drag.box {
            // On the cell it was dropped nearest, like a spreadsheet's — or, too close
            // to another card, the nearest that keeps the margin clear.
            let wanted = Grid.nearest(x: Double(box.minX / unit.width), y: Double(box.minY / unit.height))
            let others = boxes.filter { $0.key != drag.id }.map { gridRect(of: $0.value) }
            let at = keepsPlaces ? wanted : settings.clearSpot(near: wanted, width: gridRect(of: box).w,
                                                               height: Grid.rows(forHeight: Double(box.height)), avoiding: others)
            let dropped = CGRect(origin: points(at), size: box.size)
            boxes[drag.id] = dropped
            let stayed = dropped == drag.box
            // Dropped elsewhere, or moved on the way and its lines cut as curves: put where it lies and its
            // lines cut again — back where it was, from the ways kept.
            if !stayed || dragMoved {
                withoutAnimation {
                    cardLayers[drag.id]?.frame = layerFrame(drag.id)
                    followPart(drag.id)
                    cutEdges()
                    // A group's frame reaches round what is now in it, or back from what left.
                    syncGroupLayers()
                }
                tellOverlaps()
            }
            // Dragged back to the cell it is kept at: nothing to write. A part dragged back where it was: picked,
            // not moved.
            if !(stayed && (isPart(drag.id) || keptCell(of: drag.id) == at)) {
                heldByHand = true
                droppedAt[drag.id] = at
                onMoveByHand?(drag.id, at)
            }
        }
        if cutOwed { withoutAnimation { cutEdges() } }
        // A click on no card, not a pan: the reader is done with what was open — in a ui section, with
        // the part picked too, whose outline would otherwise stay.
        if let pressed = pressedEmpty, drag == nil, let onPlaceAt {
            // A whiteboard's tool chosen: a sketch placed at the cell pressed.
            let content = toContent(pressed)
            onPlaceAt(GridPoint(x: Int((content.x / unit.width).rounded(.down)),
                                y: Int((content.y / unit.height).rounded(.down))))
        } else if pressedEmpty != nil, drag == nil {
            if drawsParts { letGoOfPick() }
            showGroup(nil)
            onClickEmpty?()
        }
        pressedEmpty = nil
        drag = nil
        dragMoved = false
        dragPoint = nil
        panning = nil
    }
    override func mouseMoved(with event: NSEvent) {
        let content = toContent(convert(event.locationInWindow, from: nil))
        lastPointer = content
        let id = schema(at: content)
        toolTip = reviewTip(at: content, over: id) ?? listTip(at: content, over: id)
        applyHover(id)
        hoverPart(id)
        showHoveredRow(id, id.flatMap { row(at: content, in: $0) })
        showGripCursor(id.map { onGrip(content, of: $0) } ?? onGroupGrip(content))
        updateHandle(at: content, over: id)
    }
    override func mouseExited(with event: NSEvent) {
        toolTip = nil
        showGripCursor(false)
        applyHover(nil)
        hoverPart(nil)
        showHoveredRow(nil, nil)
        hideHandle()
    }

    // MARK: - Lines picked and drawn by hand (overview §13)

    /// Told when the number of overlaps changes (`overlaps`): the map band says it.
    var onOverlapsChanged: ((Int) -> Void)?
    var toldOverlaps: Int?

    // MARK: - Settling

    /// Work that only matters once the hand stops: sharpening what is on screen.
    /// Doing it per frame would be the web build's mistake in a new costume.
    func scheduleSettle() {
        settleWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.settle() }
        settleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16, execute: work)
    }

    func settle() {
        DiagramTimes.measure("settle") { settling() }
        DiagramTimes.endSwitch()
    }

    private func settling() {
        drawUndrawnNow()
        withoutAnimation {
            for (id, layer) in cardLayers {
                let want = wantedScale(id)
                if layer.contentsScale != want {
                    drawCard(id, scale: want)
                } else if let face = partFaces[id], partSharp[id] != partSharpness(id, face) {
                    // A part's picture taken as fine as it is now seen.
                    drawCard(id, scale: want)
                } else if isPart(id) {
                    drawDecor(id)
                }
            }
            // Vector edges rasterise at their own scale; without this they soften
            // as you zoom in.
            let edgeScale = max(1, min(4, zoom * (window?.backingScaleFactor ?? 2)))
            for layer in edgeLayers.values where layer.contentsScale != edgeScale {
                layer.contentsScale = edgeScale
            }
            for layers in frameLayers.values where layers.title.contentsScale != edgeScale {
                layers.box.contentsScale = edgeScale
                layers.title.contentsScale = edgeScale
            }
        }
    }

    override func layout() {
        super.layout()
        // What was held until the panel had its size: where it looked, then the card.
        if bounds.width > 0, bounds.height > 0 {
            if let look = pendingLook {
                pendingLook = nil
                center(on: look.center, zoom: look.zoom)
            }
            if let card = pendingReveal {
                pendingReveal = nil
                reveal(card.card, whole: card.whole)
            }
            if let going = pendingFocus {
                pendingFocus = nil
                focus(going.card, row: going.row)
            }
            drawUndrawnNow()
        }
        withoutAnimation { syncGrid() }
        updateOffscreenHints()
        scheduleSettle()
    }

    func withoutAnimation(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }
}

// MARK: - Measurement

/// Records how long each interaction step takes to apply.
///
/// The web build's numbers were 172ms per pan step and 209ms per zoom step at this
/// size. Keeping the same measurement here is the only way to say whether going
/// native actually bought anything.
final class FrameProbe {
    private(set) var samples: [Double] = []

    func begin() -> () -> Void {
        let start = CFAbsoluteTimeGetCurrent()
        return { [weak self] in
            self?.samples.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
        }
    }

    func reset() { samples.removeAll() }

    var report: String {
        guard !samples.isEmpty else { return "no samples" }
        let sorted = samples.sorted()
        func percentile(_ p: Double) -> Double { sorted[min(sorted.count - 1, Int(Double(sorted.count) * p))] }
        return String(format: "n=%d  median %.2fms  p95 %.2fms  max %.2fms",
                      sorted.count, percentile(0.5), percentile(0.95), sorted.last!)
    }
}

/// The field a card is written in where it is (`CardCanvasView.beginInPlace`): ⌘Return keeps
/// what was written, Esc lets it go, and leaving it — another place pressed — keeps it. On a whiteboard's
/// sketch or sticky, whose text is short, Return alone keeps it and Shift+Return starts a new line.
final class InPlaceTextView: NSTextView {
    /// Done: kept or let go, and whether the diagram takes the keys again.
    var done: ((_ keep: Bool, _ refocus: Bool) -> Void)?
    /// Whether Return alone keeps what was written (`Key.decide`).
    var returnKeeps = false

    /// What a key does in the field.
    enum Key: Equatable {
        /// What was written kept.
        case keep
        /// A new line begun.
        case newline
        /// The key as the text view takes it.
        case pass

        /// What `keyCode` with `modifiers` does: Return (or Enter) with ⌘ keeps; alone, it keeps where
        /// `returnKeeps`, Shift+Return there starts a new line; while text is being composed (Japanese being
        /// converted), Return is the composing's, and keeps nothing.
        static func decide(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, marked: Bool, returnKeeps: Bool) -> Key {
            guard [36, 76].contains(keyCode), !marked else { return .pass }
            if modifiers.contains(.command) { return .keep }
            guard returnKeeps else { return .pass }
            return modifiers.contains(.shift) ? .newline : .keep
        }
    }

    override func keyDown(with event: NSEvent) {
        switch Key.decide(keyCode: event.keyCode, modifiers: event.modifierFlags, marked: hasMarkedText(),
                          returnKeeps: returnKeeps) {
        case .keep:
            done?(true, true)
        case .newline:
            insertNewline(nil)
        case .pass:
            super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        done?(false, true)
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        // Left for another place: kept once the press that took the keys is over.
        if resigned, done != nil {
            DispatchQueue.main.async { [weak self] in self?.done?(true, false) }
        }
        return resigned
    }
}
