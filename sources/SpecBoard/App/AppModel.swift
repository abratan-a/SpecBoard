import AppKit
import CoreGraphics
import Foundation
import os
import Observation

/// What the window is looking at.
///
/// The local database is the source of truth.
@Observable
final class AppModel {

    enum Phase {
        case loading
        case ready
        case failed(String)
    }

    var phase: Phase = .loading
    var projects: [ProjectSummary] = []
    var detail: ProjectDetail? {
        didSet {
            compareMade = nil
            comparedPageMade = nil
            // What a card is compared with may have moved with it (main taken into the branch), with
            // nothing the branch changed in the card telling it.
            compareKept = [:]
            if detail?.project.id != oldValue?.project.id {
                remember()
                forgetOutlines()
                // What was read beside another project is not shown while this one's is read.
                asideKept = [:]
                asideBefore = [:]
                asideAsked = [:]
                textShown = nil
            }
        }
    }
    /// What the property panel reads of the core beside the project — the board's cards still to do
    /// reaching what it shows (`boardReach`) — kept by what was asked, until the project is read
    /// again after any write (`letGoOfAsides`); what was kept before shows while it is read again.
    @ObservationIgnored var asideKept: [String: Any] = [:]
    @ObservationIgnored var asideBefore: [String: Any] = [:]
    /// What of it is being read off the main thread now, each by the number it was sent as.
    @ObservationIgnored var asideAsked: [String: Int] = [:]
    /// How many requests `aside` has sent to the core.
    @ObservationIgnored var asideSent = 0
    /// Bumped as what was read off the main thread comes in: what shows it is drawn again.
    var asideReads = 0
    /// The card whose card editor is written in now — a document's 「編集」, a structdoc's rows, a spec's form: the
    /// tab in front's, one at a time. Its find bar closes as it is written in: what it marked is not there.
    var writing: String? {
        didSet { if let writing, writing != oldValue { finds[writing] = nil } }
    }
    /// What a document's editor has typed and not written yet, by its card: written where it was typed before the
    /// window goes on to another tree (`openBranch`), the editor staying on the card, which is in both.
    @ObservationIgnored var unsaved: [String: () -> Void] = [:]
    /// The card compared with main in its card editor now (`AppModel+Compare`), and where its arrows are.
    var comparing: Comparing?
    /// The card that was written in when comparing began: written in again when it ends there.
    @ObservationIgnored var compareWasWriting: String?
    /// What `compared` read of the core, by the tree, the card and what changed in it: let go of as the
    /// project is read again (`detail`).
    @ObservationIgnored var compareKept: [String: CardComparison] = [:]
    /// The card compared as `compared` last made it, by what it was made from: the editor, the band and the panel
    /// all ask for it on each redraw. Let go of as the project is read again (`detail`).
    @ObservationIgnored var compareMade: (key: String, card: SchemaNode, compared: CardCompare.Compared?)?
    /// The compared page a document's editor last drew (`comparedPage`), by what it was made from: the arrows
    /// light another place on it rather than make it again. Let go of as the project is read again (`detail`).
    @ObservationIgnored var comparedPageMade: (compared: CardCompare.Compared, version: String?, size: CGFloat,
                                               page: String?)?
    /// The goals whose card editor shows its body rather than its card map: the find bar of one back on its
    /// card map closes.
    var goalBodies: Set<String> = [] {
        didSet { for goal in oldValue.subtracting(goalBodies) { finds[goal] = nil } }
    }
    /// Each open tab's find bar, by its card (`FindState`).
    var finds: [String: FindState] = [:]
    /// How long `text:` waits after the last key before it asks the core (`textHits`).
    @ObservationIgnored var textDelay: Duration = .milliseconds(300)
    /// The words `text:` names in the nav panel now, as it last asked (`textHits`): a document opened from
    /// it has the first in its find bar.
    @ObservationIgnored var textWords: [String] = []
    /// The words being waited on, the last key not long ago, and those whose wait is over: asked of the core.
    @ObservationIgnored var textWaiting: [String] = []
    var textWaited: [String] = []
    /// What `text:` showed last, and the answers it was made from: shown while the next is read.
    @ObservationIgnored var textShown: TextShown?
    /// The working directories' files' functions and types read so far, by the file's id
    /// (`AppModel+Code`): read as a file row opens, a file's card is drawn or a file is opened, and kept
    /// with the stamp of the text they were read from — asked again after the project is read again
    /// (`outlineStale`), answered `unchanged` while the file is as it was.
    @ObservationIgnored var outlineStore: [String: FileOutline] = [:]
    @ObservationIgnored var outlineStale: Set<String> = []
    @ObservationIgnored var outlineAsked: Set<String> = []
    /// Bumped each time `outlineStore` changes: what is worked out from it is worked out again.
    @ObservationIgnored var outlineVersion = 0
    /// Bumped as outlines read off the main thread come in: what shows them is drawn again.
    var outlineReads = 0
    /// The tree beside the one open that its lines reach, read beside it: main's while the board is
    /// open — the cards they reach drawn on its diagram as that tree's section ghosts, offered to つなぐ,
    /// and named in full. Nil while main or a branch is open.
    var outsideDetail: ProjectDetail?
    var selectedSchemaId: String? {
        didSet {
            if selectedSchemaId != nil {
                pickedGone = nil
                selectedGroup = nil
            }
            remember()
        }
    }
    var selectedFieldId: String? { didSet { remember() } }
    /// A line picked — on a diagram, or in the property panel's つながり — by the card that
    /// holds it and its id (overview §13): the property panel shows it, the diagram marks it.
    /// Picking anything else lets it go.
    var selectedLine: LineRef? {
        didSet {
            if selectedLine != nil {
                pickedGone = nil
                selectedGroup = nil
            }
        }
    }
    /// A group picked on a diagram, by the diagram and its name: the property panel shows it, the diagram marks
    /// it. Picking anything else lets it go.
    var selectedGroup: GroupRef? {
        didSet {
            guard selectedGroup != nil else { return }
            pickedGone = nil
            selectedSchemaId = nil
            selectedFieldId = nil
            selectedRow = nil
            selectedLine = nil
        }
    }
    /// What the open branch removed, picked in the nav panel by its id (a card, a card ghost, a
    /// node or a section): the property panel shows it, read only. Picking anything else lets it go.
    private(set) var pickedGone: String?
    /// A line being drawn by hand (つなぐ, overview §13): from where, to what once picked, and
    /// where on the diagram it was asked — the place つなぐ is shown (`ConnectView`).
    var connecting: Connecting?

    /// The section the diagram draws. Nil means the project's first — which, for a project
    /// that has only one, is the whole project.
    var shownSectionId: String? { didSet { remember() } }

    /// The section on screen, when the project has more than one. Nil otherwise, so
    /// that everything asking "which section" says nothing in a project that is not
    /// divided.
    var shownSection: ProjectSection? {
        guard let detail, detail.sections.count > 1 else { return nil }
        return detail.sections.first { $0.id == shownSectionId } ?? detail.sections.first
    }

    /// The section on screen as it is written in a path — `Store/Ordering`.
    var shownSectionPath: String? {
        guard let detail, let shown = shownSection else { return nil }
        return detail.directory.full(section: shown.id)
    }

    /// The id the diagram is drawing, whether or not the project is divided.
    var shownSectionKey: String {
        guard let detail else { return "" }
        let directory = detail.directory
        return detail.sections.contains { $0.id == shownSectionId } ? shownSectionId! : directory.home
    }

    /// What the diagram draws: the section on screen, and nothing from the others.
    /// Kept for the project as read and the section on screen: asked for many times a
    /// screen update, worked out once. A write re-reads the project, whose new stamp
    /// makes this be worked out again.
    var sectionDetail: ProjectDetail? {
        guard let detail else { return nil }
        let key = shownSectionKey
        _ = outlineReads
        if let kept = sectionSlice, kept.stamp == detail.stamp, kept.section == key {
            // Read again where the project was read again since: what comes in is drawn when it does.
            if kept.files.contains(where: outlineStale.contains) { askOutlines(kept.files) }
            if kept.outlines == outlineVersion { return kept.slice }
        }
        var slice = detail.only(section: key)
        // Its files' functions and types, drawn as their cards' rows: read for the files on it alone.
        let files = slice.schemas.filter(\.isCodeFile).map(\.id)
        askOutlines(files)
        slice = slice.withSymbols(outlineStore)
        sectionSlice = (detail.stamp, key, outlineVersion, files, slice)
        return slice
    }
    @ObservationIgnored private var sectionSlice: (stamp: Int, section: String, outlines: Int, files: [String], slice: ProjectDetail)?
    /// The sequence charts the core gave, by what was asked and the project as it was then
    /// (`sequenceChart`): a view drawn again asks once.
    @ObservationIgnored var sequenceCharts: [String: SequenceDiagram] = [:]

    /// Open a section on the map tab in front (`mapPlace`), which comes forward. The selection goes if it was in another one:
    /// it is not on this section's diagram.
    func selectSection(_ id: String) {
        guard let detail, detail.sections.contains(where: { $0.id == id }) else { return }
        arrive(at: mapPlace(id))
    }

    /// The section on screen made `id`, whichever tab is in front: what the nav panel, the property panel
    /// and the map draw from. The selection goes if it was in another one.
    func showSection(_ id: String) {
        guard let detail, detail.sections.contains(where: { $0.id == id }) else { return }
        guard id != shownSectionKey else { return }
        DiagramTimes.beginSwitch()
        // What is remembered is written once for the switch, not again for each thing it lets go.
        rememberHeld += 1
        defer {
            rememberHeld -= 1
            remember()
        }
        shownSectionId = id
        surround()
        let directory = detail.directory
        if let selected = selectedSchema, directory.sectionId(of: selected) != id {
            selectedSchemaId = nil
            selectedFieldId = nil
        }
        // A card ghost picked in another section goes too (the property panel the section's).
        if let ghost = selectedGhost, directory.sectionId(of: ghost) != id {
            selectedSchemaId = nil
        }
        layoutGeneration += 1
    }

    /// What the section on screen draws from the others: see `Surroundings`.
    /// Worked out when the project is read or the section changes, not on every
    /// redraw — it walks every relation the project has.
    var surroundings = Surroundings()

    /// Section → schema → where that section put another's card.
    @ObservationIgnored var sectionPositions: [String: [String: CGPoint]] = [:]
    /// Section → its section ghosts put by a hand or by tidying: the diagram stacks the others again where they
    /// grow into one another, never these.
    @ObservationIgnored var pinnedGhosts: [String: Set<String>] = [:]

    /// The groups on each diagram, by its id — a section's, or a container card's for its card map — as the
    /// tree open has them (`section_positions`).
    var mapGroups: [String: [MapGroup]] = [:]

    func surround() {
        let key = shownSectionKey
        // What a merge looked at would take away from the section, as main has it; what the open
        // branch removed from it, the same way.
        surroundings = Self.surroundings(of: key, in: detail, positions: sectionPositions[key] ?? [:],
                                         outside: outsideDetail,
                                         gone: resultView?.gone ?? shownMarks.gone.cards,
                                         forNow: temporaryCardGhosts[key] ?? [])
        if Self.holdsGroups(section: key, in: detail) { surroundings.groups = mapGroups[key] ?? [] }
        surroundings.pinned = pinnedGhosts[key] ?? []
    }

    /// What the diagram of section `key` draws from the others (`Surroundings`): its section ghosts where
    /// they were put (`positions`), the cards of `gone` that the section loses, and the cards put there for
    /// a look (`forNow`). Worked out the same for the window and for a picture of the section
    /// (`MapPicture`).
    static func surroundings(of key: String, in detail: ProjectDetail?, positions: [String: CGPoint],
                             outside: ProjectDetail?, gone: [SchemaNode], forNow: [String]) -> Surroundings {
        var out = detail?.surroundings(of: key, positions: positions, outside: outside) ?? Surroundings()
        // Its section ghosts where they were put, by the section each sums up.
        for (id, at) in positions where SectionGhosts.isGhost(id) {
            out.positions[id] = at
        }
        // A working directory's section, or a folder in one: each folder inside as a box, by name — where it
        // was put, or on the grid the files are laid on (`WorkDirGrid`), the folders first.
        if let detail, let section = detail.directory.section(id: key),
           section.kindName == WorkDirIds.workdirKind || section.kindName == WorkDirIds.directoryKind {
            let inside = detail.directory.children(of: key)
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            out.folders = inside.map { Surroundings.FolderBox(id: SectionGhosts.prefix + $0.id, name: $0.name) }
            out.missingFolders = Set(inside.filter(\.missing).map { SectionGhosts.prefix + $0.id })
            let grid = WorkDirGrid.places(sections: inside.filter { !$0.missing }, files: [])
            for (id, at) in grid where out.positions[id] == nil {
                out.positions[id] = CGPoint(x: at.x, y: at.y)
            }
        }
        // Another section's value objects and enums are inside the cards holding
        // them, on the diagram as everywhere: not cards it points at.
        let types = Set(out.schemas.filter { $0.kind == .value || $0.kind == .enum }.map(\.id))
        out.references.removeAll { types.contains($0) }
        out.consumers.removeAll { types.contains($0) }
        // Only its cards that have a box of their own (a value object or an enum is inside the card
        // holding it).
        out.gone = gone.filter { $0.sectionId == key && $0.container == nil && $0.kind != .value && $0.kind != .enum }
        // What was put there for a look: another section's card whole, one of this
        // section's value objects or enums as its card.
        if let detail {
            let directory = detail.directory
            let seen = Set(out.schemas.map(\.id))
            for id in forNow {
                guard let schema = detail.schemas.first(where: { $0.id == id }) else { continue }
                if directory.sectionId(of: schema) == key {
                    guard schema.kind == .value || schema.kind == .enum, !out.here.contains(id) else { continue }
                    out.here.append(id)
                } else {
                    guard seen.contains(id), !out.forNow.contains(id) else { continue }
                    out.forNow.append(id)
                }
                out.temporary.insert(id)
            }
        }
        return out
    }

    // MARK: - Card ghosts for a look

    /// Cards put on a section's diagram for a look: drawn like card ghosts, kept by
    /// nobody — not in the project, not in what it exports, not in its history. By
    /// section, until the app quits.
    private(set) var temporaryCardGhosts: [String: [String]] = [:]

    /// Put a card on the diagram on screen for now: another section's, whole; one of
    /// this section's value objects or enums, as a card — with a line from each card
    /// on screen that holds it. A card already on it is left as it is.
    func showForNow(_ schemaId: String) {
        let key = shownSectionKey
        guard !(temporaryCardGhosts[key] ?? []).contains(schemaId) else { return }
        temporaryCardGhosts[key, default: []].append(schemaId)
        surround()
        dataGeneration += 1
    }

    func stopShowingForNow(_ schemaId: String) {
        let key = shownSectionKey
        temporaryCardGhosts[key]?.removeAll { $0 == schemaId }
        surround()
        dataGeneration += 1
    }

    func clearForNow() {
        temporaryCardGhosts[shownSectionKey] = nil
        surround()
        dataGeneration += 1
    }

    /// Put there for a look, on the section on screen.
    func isForNow(_ schemaId: String) -> Bool { surroundings.temporary.contains(schemaId) }

    /// Keep one: another section's card as a card ghost of the section on screen (its name
    /// asked when the section has it already, `placeGhost`); one of its own value objects
    /// or enums shown on its own (`standalone` — how it looks, so a locked main takes it).
    func keepForNow(_ schemaId: String) {
        guard let detail, let schema = schema(schemaId) else { return }
        let key = shownSectionKey
        let own = detail.directory.sectionId(of: schema) == key
        guard own ? canSetLooks : !isReadOnly else { return }
        temporaryCardGhosts[key]?.removeAll { $0 == schemaId }
        surround()
        dataGeneration += 1
        if own {
            setStandalone(schemaId, true)
        } else {
            placeGhost(of: schemaId, in: key)
        }
    }

    /// A schema of another section than the one on screen — drawn, if at all, as
    /// somebody else's card.
    func isOutside(_ schemaId: String) -> Bool {
        guard let detail, detail.sections.count > 1, let schema = schema(schemaId) else { return false }
        return detail.directory.sectionId(of: schema) != shownSectionKey
    }

    /// How the open project's diagram lays its cards out (§12). Re-read with the project.
    var defaultSettings = LayoutSettings.standard
    /// How wide every card of the open project is drawn: the width set, or for `auto`
    /// the widest card of the project as it first shows (§12). A grid unit is a tenth.
    var cardWidth = CardGeometry.cardWidth
    /// The change history, newest first. Loaded with the project.
    var events: [ChangeEvent] = []
    /// Who is putting the open branch right in one go (`Hold`). Loaded with the project, and
    /// again after each MCP write.
    var holds: [Hold] = []
    /// The open branch's commits, newest first (`specboard://SpecBoard/Docs/Design:DesignBranches` §7). Loaded
    /// with the project, and again after each MCP write.
    var commits: [CommitInfo] = []
    /// Which project and tree `commits` are of (`commitsKey`): a write reads only the commits since the newest
    /// of them, when they are of the tree written.
    @ObservationIgnored var commitsOf: String?
    nonisolated static func commitsKey(_ project: String, _ tree: String?) -> String { "\(project)\u{1}\(tree ?? "")" }
    /// How many commits the stop let go when each project was first opened this run: the app's, once a run
    /// whatever window opens it (`AppShared.pruned`).
    var pruned: [String: Int] {
        get { shared.pruned }
        set { shared.pruned = newValue }
    }

    /// Bumped only when the *arrangement* is rebuilt.
    ///
    /// The canvas deliberately ignores position changes — it moves a dragged card
    /// itself, and reloading there would fight the drag. But auto-layout changes
    /// nothing *except* positions, so it is indistinguishable from a drag by looking
    /// at the data. This says "that was me, reload" out loud instead.
    var layoutGeneration = 0

    /// Bumped whenever the project is re-read from the database.
    ///
    /// Every write reads again what it changed (`readWritten`), or the whole project (`show`), so
    /// this changes exactly when the model may have changed and never when it cannot have.
    /// Dragging a card — on a section's diagram, or on a card's own map — writes positions
    /// straight into `detail` and deliberately does not come this way — the canvas
    /// moved that card itself, and reloading there would fight the drag.
    ///
    /// Counting what the project contains — schema count, top level field count,
    /// relation count — would miss every edit that changes nothing countable: a line's
    /// landing moved, a line of the project's own kind added beside one, an embedding pointed
    /// somewhere else. Those are exactly the edits that change a line.
    var dataGeneration = 0

    /// Where the database lives. Overridable so tests do not touch the real one.
    let databaseURL: URL?

    /// For tests that read the file behind the model's back.
    var databaseURLForTests: URL? { databaseURL }

    /// Where the selection is kept between launches, or nil to keep nothing.
    @ObservationIgnored let memory: SelectionMemory?

    /// Whether what a write changed, and another hand's change, is read again off the main thread, the
    /// window drawing meanwhile and the model replaced once it is in (the window); or at once, before the
    /// write returns (the tests, which look at the model right after).
    @ObservationIgnored let readsOffMain: Bool

    /// What the cards drawn as documents show, kept for every diagram of the window (`documentFace`).
    @ObservationIgnored let documentTexts = DocumentTexts()
    /// The ui parts' faces, kept for the window as the documents' pages are (`PartFaces`).
    @ObservationIgnored let partFaces = PartFaces()
    /// The pictures of the whiteboards' image cards, kept for the window (`WhiteboardPictures`).
    @ObservationIgnored let whiteboardPictures = WhiteboardPictures()

    /// What the window is waiting for, said in the status bar (`StatusBar`): a write, or a reading.
    enum Activity: Equatable {
        case writing, reading

        /// One word for both: a person waits the same for either.
        var said: String { L10n[.Model.activityWorking] }
    }
    /// What the window waits for now: what it does on the main thread (`working`), else a reading in the
    /// background.
    private(set) var activity: Activity?
    /// Whether the map on screen is being tidied or arranged (`arrangeActions`): asked off the main thread, and
    /// said in the status bar meanwhile.
    var arranging = false {
        didSet { showActivity() }
    }
    /// Something said in the status bar for a few seconds (`say`).
    private(set) var said: String?
    /// The status bar's line, drawn at once when the main thread is about to be busy (`working`).
    @ObservationIgnored weak var statusLine: StatusLineView?
    /// What is being done on the main thread now, if anything.
    @ObservationIgnored private var busy: Activity?
    /// The reading in the background the window waits for (nil: none). A reading begun later — or the
    /// whole project read at once — lets an earlier one go, so what is put in is never older than what
    /// was asked last.
    @ObservationIgnored var pending: PendingReading?
    /// What is to be done once the reading the window waits for is in (a card just made picked).
    @ObservationIgnored var afterReading: [() -> Void] = []
    /// The one saying in the status bar that is taken away when its time is up.
    @ObservationIgnored private var sayingNumber = 0
    /// What a person does while a reading of their own write is on its way, held until it is in (`InputHold`).
    @ObservationIgnored private let inputHold = InputHold()
    /// Whether what a person does is held now, and how many times it has begun to be — for the tests.
    var holdsInput: Bool { inputHold.holding }
    var inputHolds: Int { inputHold.begun }

    init(databaseURL: URL? = nil, memory: SelectionMemory? = nil, readsOffMain: Bool = false, shared: AppShared? = nil) {
        self.databaseURL = databaseURL
        self.memory = memory
        self.readsOffMain = readsOffMain
        self.shared = shared ?? AppShared()
    }

    /// What the app holds once, whatever windows it has open (`AppShared`): this model is one of its windows.
    @ObservationIgnored let shared: AppShared
    /// The window's number among the app's (`AppShared.add`): given as it starts, in the order the windows were
    /// opened; 0 until then.
    private(set) var number = 0
    /// The window's diagram on screen (the relation panel's, or a card map's), as `app_control`'s view and
    /// capture move and picture it: set by the canvas as it is made (`CardCanvas`).
    @ObservationIgnored weak var canvasView: CardCanvasView?
    /// The window itself, as AppKit has it (`WindowKeeper`): brought to the front by a link, pictured by
    /// `app_control`'s capture.
    @ObservationIgnored weak var nsWindow: NSWindow?
    /// The cores as this window asks them (`asked`), by the core's identity.
    @ObservationIgnored var windowCores: [ObjectIdentifier: CoreClient] = [:]
    /// Whether the window does the app's work now (`asTheApp`): its requests then name no window.
    @ObservationIgnored var actingAsApp = false

    /// Written on every change rather than at quit: a relaunch from a rebuild does
    /// not always get to say goodbye. What another window keeps written last wins (one memory for the app).
    private func remember() {
        guard rememberHeld == 0 else { return }
        reportWindows()
        guard let memory else { return }
        let now = detail.map { shown in
            SelectionMemory.Remembered(project: shown.project.id, schema: selectedSchemaId,
                                       field: selectedFieldId,
                                       section: shownSectionId,
                                       place: projects.first { $0.id == shown.project.id }?.place)
        }
        // The same as written last: nothing to write.
        guard now == nil || now != remembered else { return }
        remembered = now
        memory.save(now)
    }
    /// While above zero, what is remembered waits to be written once (`selectSection`).
    @ObservationIgnored private var rememberHeld = 0
    /// What was written last (`remember`).
    @ObservationIgnored private var remembered: SelectionMemory.Remembered?

    /// Put back what was selected when the app last ran, as far as it still exists.
    ///
    /// A schema deleted since leaves the project open with nothing selected; a field
    /// deleted, or moved to another schema, leaves the schema selected.
    func restore(_ remembered: SelectionMemory.Remembered) {
        guard let detail, detail.project.id == remembered.project else { return }
        if let section = remembered.section, detail.sections.contains(where: { $0.id == section }) {
            shownSectionId = section
        }
        guard let schemaId = remembered.schema,
              let schema = detail.schemas.first(where: { $0.id == schemaId }) else { return }
        // The selection wins over the section: it is what was being looked at.
        let section = detail.directory.sectionId(of: schema)
        if section != shownSectionKey, detail.sections.contains(where: { $0.id == section }) {
            shownSectionId = section
        }
        selectedSchemaId = schemaId
        if let fieldId = remembered.field,
           locateField(detail.schemas, id: fieldId)?.schema.id == schemaId {
            selectedFieldId = fieldId
        }
    }

    /// Projects whose exports are being written now: one write at a time for a project.
    @ObservationIgnored var exportsUnderWay: Set<String> = []
    /// The canvas of the card map shown (a flow's, a goal's, a container's of the project's own
    /// kind), for the menu bar's zoom and fit; nil with none shown (`DiagramFrame`).
    @ObservationIgnored weak var mapCanvas: CardCanvasController?
    /// An actor's sequence shown on the map tab (`ActorSequence`): nil while its map, or no actor, is shown.
    @ObservationIgnored weak var shownSequence: SequenceController?

    /// What the menu bar's zoom and fit act on: the card map shown, else an actor's sequence shown, else
    /// `fallback` (the section's map).
    func diagramZoom(fallback: CardCanvasController) -> DiagramZoom {
        if let mapCanvas { return mapCanvas }
        if let shownSequence { return shownSequence }
        return fallback
    }
    /// The relation panel's canvas (`ContentView`'s): where a card a person puts in the section on
    /// screen is brought into view once it is drawn (`bringIntoView`).
    @ObservationIgnored weak var relationCanvas: CardCanvasController?
    /// The Rust core, opened on the projects' store on this Mac (`CoreClient`): what keeps this Mac's
    /// projects — the app's (`AppShared`), as this window asks it.
    var localCore: CoreClient? { shared.localCore.map(asked) }
    /// The cores of the agents this app is connected to (`RemoteHosts`), by host: what keeps their
    /// projects — the app's, as this window asks them.
    var agentCores: [UUID: CoreClient] { shared.agentCores.mapValues(asked) }
    /// This Mac's projects: what MCP does not reach (an agent's own answers for its projects).
    var localProjects: [ProjectSummary] { projects.filter { $0.place == nil } }

    /// The agents connected, by host: their names, or their hosts as they are reached (`user@host`)
    /// when they have none (`AppShared.agentNames`).
    var agentNames: [UUID: String] { shared.agentNames }
    /// The place of this Mac's own agent while it is connected (`AppShared.localAgentPlace`): its projects
    /// are this Mac's, listed and named as such.
    var localAgentPlace: UUID? { shared.localAgentPlace }

    /// Whether a place is this Mac: the store this app holds, or this Mac's own agent.
    func isThisMac(_ place: UUID?) -> Bool {
        place == nil || place == localAgentPlace
    }

    /// This Mac's projects still in the store this app holds, moved to this Mac's own agent: while
    /// it is connected they are kept there. How many were moved.
    @discardableResult
    func settleThisMac() -> Int {
        guard let place = localAgentPlace else { return 0 }
        // As the store holds them now: another window may have moved them already.
        if let localCore { try? readProjects(localCore) }
        var moved = 0
        for project in projects where project.place == nil {
            if moveProject(project.id, to: place, telling: false, from: localCore) != nil { moved += 1 }
        }
        return moved
    }

    /// The projects this Mac's own agent keeps, moved back to the store this app holds, before the
    /// agent is switched off: the app's work, told to every window. False when one could not be: the agent
    /// stays on.
    func leaveLocalAgent() -> Bool {
        guard let place = localAgentPlace else { return true }
        return asTheApp {
            for project in projects where project.place == place {
                guard moveProject(project.id, to: nil, telling: false, from: agentCores[place]) != nil else { return false }
            }
            return true
        }
    }

    /// Where what is made on, read into or moved to this Mac goes: its own agent while that is
    /// connected, else the store this app holds.
    var thisMacPlace: UUID? { localAgentPlace }

    /// Where the project open is kept, as it is said: 「この Mac」, or the agent's host.
    var openPlaceName: String {
        guard let place = core?.place else { return L10n[.Common.wordThisMac] }
        return agentNames[place] ?? L10n[.Common.wordAgent]
    }

    /// The core that keeps the project open, which the window reads and writes it through.
    var core: CoreClient? { core(of: detail?.project.id) }

    /// The core that keeps the project `projectId`: this Mac's, or the agent's that keeps it (none while
    /// that agent is not connected). This Mac's for a project in no list.
    func core(of projectId: String?) -> CoreClient? {
        guard let projectId, let place = projects.first(where: { $0.id == projectId })?.place else { return localCore }
        return agentCores[place]
    }

    /// The core of a place: this Mac's for nil, else the agent's on that host.
    func core(at place: UUID?) -> CoreClient? {
        place.map { agentCores[$0] } ?? localCore
    }

    /// The projects `core` keeps, read again into the list beside the other places'.
    func readProjects(_ core: CoreClient) throws {
        listsRead[core.place, default: 0] += 1
        putProjects(try core.projects(), of: core)
    }

    private func putProjects(_ read: [ProjectSummary], of core: CoreClient) {
        projects = projects.filter { $0.place != core.place } + read
    }

    /// The projects `core` keeps read again off the main thread when the window reads so (`readsOffMain`), put
    /// in the list once read — unless the place's list was read again since (`listsRead`): the one begun last
    /// is put in. At once when the window does not read so.
    func readProjectsLater(_ core: CoreClient) {
        guard readsOffMain else {
            try? readProjects(core)
            return
        }
        let place = core.place
        listsRead[place, default: 0] += 1
        let begun = listsRead[place]
        let back = Handed(value: WeakModel(self))
        DispatchQueue.global(qos: .userInitiated).async {
            let read = Handed(value: try? core.projects())
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let model = back.value.model, let projects = read.value, model.listsRead[place] == begun,
                          model.core(at: place) === core else { return }
                    model.putProjects(projects, of: core)
                }
            }
        }
    }

    /// The projects every access key of `core` may read, read again beside the other places'.
    func readPublic(_ core: CoreClient) throws {
        let kept = Set(projects.filter { $0.place == core.place }.map(\.id))
        publicProjects = publicProjects.subtracting(kept).union(try core.publicProjects())
    }

    /// A project to open when the agent that keeps it is connected: the one open when the app last
    /// closed, or when its agent went. Opened if nothing else is open by then — underneath the project
    /// list, as a launch opens one, or shown, as it was when its agent went (`shown`).
    @ObservationIgnored var awaited: (project: String, memory: SelectionMemory.Remembered?, shown: Bool)?

    /// The window started: given its number, the app's store opened unless another window has (`AppShared.openStore`
    /// — once a run), and the window's own: every place's projects read, what was looked at last open underneath
    /// the project list, a link the app was opened by opened.
    func start() async {
        if number == 0 {
            number = shared.add(self)
            // Made key before it had a number (`WindowKeeper`): in front from now.
            if nsWindow?.isKeyWindow == true { shared.cameForward(self) }
        }
        do {
            _ = try shared.openStore(at: databaseURL)
            guard let core = localCore else { return }
            var summaries = try core.projects()
            var open = (try? core.publicProjects()) ?? []
            // The agents connected before this window opened: theirs too, without connecting again.
            for (_, agent) in agentCores {
                summaries += (try? agent.projects()) ?? []
                open.formUnion((try? agent.publicProjects()) ?? [])
            }
            projects = summaries
            publicProjects = open
            // Read before anything is opened: opening a project writes the memory.
            let remembered = memory?.load()
            // A project an agent keeps is opened once that agent is connected (`agentConnected`); the
            // project list until then. One of this Mac's that is gone is not waited for.
            if let remembered, remembered.place != nil, !summaries.contains(where: { $0.id == remembered.project }) {
                awaited = (remembered.project, remembered, false)
            }
            let opening = summaries.first { $0.id == remembered?.project }
                ?? (awaited == nil ? summaries.max(by: { $0.schemaCount < $1.schemaCount }) : nil)
            if let opening {
                show(opening.id)
                if let remembered { restore(remembered) }
                surround()
            }
            // On the project list, the project remembered open underneath — but after 今すぐアップデート, on
            // what was being looked at (`SelectionMemory.takeReopen`). A model
            // with no memory (a test's) opens on the project, as it always has.
            if let memory, !memory.takeReopen() { atHome = true }
            awaited?.shown = !atHome
            phase = .ready
            shared.reportWindows()
            // A link the app was opened by (`openLink`): opened now that the projects are read.
            if let link = shared.takePendingLink() { shared.openLink(link) }
        } catch {
            phase = .failed(ErrorText.said(error))
        }
    }

    // MARK: - The inspection page

    /// The inspection of each tree the page has looked at, by project and tree (`inspectionSlot`).
    var inspections: [String: InspectionRead] = [:]
    /// The readings off the main thread waited for, by project and tree: what each is read for. One asked
    /// later lets an earlier one go, so what is put in is never older than what was asked last.
    @ObservationIgnored var inspectionsAsked: [String: InspectionRead.Key] = [:]
    /// Bumped by each mark the window writes: a mark is not the tree's, so nothing else moves with it.
    @ObservationIgnored var inspectionMarks = 0
    /// How many times the inspection was asked of the core on the main thread: none while the window
    /// reads off it (`readsOffMain`).
    @ObservationIgnored var inspectionsReadOnMain = 0

    // MARK: - Home, and opening a project

    /// The project list over the whole window: where projects are chosen and kept. Left
    /// when one is opened from it; the open project stays open underneath.
    var atHome = false {
        didSet {
            if atHome != oldValue { reportWindows() }
            // Opened again, the home starts from where the open project is kept, and on its projects —
            // read again, as the writes in a project read only what they change in it.
            if atHome && !oldValue {
                for core in [localCore].compactMap({ $0 }) + Array(agentCores.values) { try? readProjects(core) }
                homeSettings = nil
                if let open = detail?.project.id, let at = projects.first(where: { $0.id == open }) {
                    homePlace = at.place
                }
            }
        }
    }
    /// The place the projects' home shows (nil: this Mac) and, when it shows that place's settings,
    /// which tab of them (nil: its projects) — what of a place the right of the home shows. The place
    /// is kept for the next launch.
    var homePlace: UUID? = AppModel.rememberedHomePlace() {
        didSet {
            UserDefaults.standard.set(homePlace?.uuidString ?? "", forKey: Self.homePlaceKey)
            // A place chosen is that place's projects, not all of them.
            homeAll = false
        }
    }
    /// Whether the home shows every place's projects (「すべてのプロジェクト」) rather than `homePlace`'s; kept
    /// for the next launch, as the place is.
    var homeAll: Bool = AppModel.rememberedHomeAll(in: .standard) {
        didSet { UserDefaults.standard.set(homeAll, forKey: Self.homeAllKey) }
    }
    var homeSettings: PlaceSettingsTab?
    /// The project being opened from the projects' home, until it is: an agent's big project takes a
    /// while to read — 15 seconds for 3,000 cards — and the home says which is being opened while it
    /// is, rather than looking as though nothing was pressed.
    var opening: ProjectSummary?
    /// Another hand wrote the project being opened after it was read for the window: read again once shown.
    @ObservationIgnored var heardWhileOpening = false
    /// What the core said of the project being opened, asked off the main thread: read by `show`.
    @ObservationIgnored var prefetched: (project: String, tree: String?, reply: String)?
    /// Done off the main thread once the project being opened has been read and before it is shown: a test's
    /// way to have another hand write in between.
    @ObservationIgnored var afterOpeningRead: (@Sendable () -> Void)?
    /// Done once a project being moved is in where it goes and before it is let go of where it was: a test's way
    /// to have another hand write in between.
    @ObservationIgnored var afterMoveBundle: (() -> Void)?
    /// What was told and not yet read again: the place told of, and the project (nil: any).
    @ObservationIgnored var rereads: [(place: UUID?, project: String?)] = []
    /// How many times each place's list of projects has been read again: what a reading off the main thread
    /// is put in by (`readProjectsLater`).
    @ObservationIgnored private var listsRead: [UUID?: Int] = [:]
    /// Bumped each time what the cores told of has been read again: what a page reads from a core
    /// itself — the access keys, which project each may touch — it reads again with it. A project
    /// made through MCP is told of, and given to the key that made it, as one write.
    var noticesHeard = 0

    // MARK: - The status bar

    /// Something the window does on the main thread and waits for — a write, a reading — said in the
    /// status bar while it lasts. The window does not draw while the main thread is busy, so the bar's
    /// line is drawn at once before it starts (`StatusLineView.drawNow`).
    func working<T>(_ what: Activity, _ body: () throws -> T) rethrows -> T {
        let outer = busy
        busy = what
        showActivity()
        statusLine?.drawNow()
        defer {
            busy = outer
            showActivity()
        }
        return try body()
    }

    /// What the window waits for, put in the status bar: what it does now, else a reading in the background.
    /// While a reading that holds is on its way, what a person does is held.
    func showActivity() {
        let now = busy ?? (pending == nil ? (arranging ? .writing : nil) : .reading)
        if activity != now { activity = now }
        statusLine?.show(activity: now, said: said)
        inputHold.holding = pending?.holds == true
    }

    /// Something said in the status bar for a few seconds, then taken away — what the window did by
    /// itself and a person may want to know of.
    func say(_ text: String, for seconds: Double = 4) {
        sayingNumber += 1
        let number = sayingNumber
        said = text
        statusLine?.show(activity: activity, said: text)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, self.sayingNumber == number else { return }
            self.said = nil
            self.statusLine?.show(activity: self.activity, said: nil)
        }
    }

    /// Selecting one in another section goes there: the diagram only draws one.
    /// Not when it was picked on the diagram (`follow: false`) — that is another
    /// section's card drawn here, and the point of drawing it is to stay.
    func selectSchema(_ id: String, follow: Bool = true) {
        if follow { self.follow(id) }
        selectedGroup = nil
        selectedSchemaId = id
        selectedFieldId = nil
        selectedRow = nil
        selectedLine = nil
    }

    /// Nothing picked on the diagram (an empty spot pressed): the property panel shows
    /// the section open.
    func deselect() {
        selectedGroup = nil
        selectedSchemaId = nil
        selectedFieldId = nil
        selectedRow = nil
        selectedLine = nil
        pickedGone = nil
    }

    /// What the open branch removed, picked (a card, a card ghost, a node or a section, by its id): shown
    /// read only in the property panel, nothing else picked.
    func pickGone(_ id: String) {
        selectedGroup = nil
        selectedSchemaId = nil
        selectedFieldId = nil
        selectedRow = nil
        selectedLine = nil
        pickedGone = id
    }

    /// What is picked of what the open branch removed, as main held it.
    enum GonePicked: Equatable {
        case card(SchemaNode)
        case ghost(CardGhost)
        /// A flow's node, with the flow it was in.
        case node(InnerCard, flow: SchemaNode?)
        case section(ProjectSection)
    }

    var goneShown: GonePicked? {
        guard let id = pickedGone else { return nil }
        let gone = branchMarks.gone
        if let card = gone.cards.first(where: { $0.id == id }) { return .card(card) }
        if let ghost = gone.ghosts.first(where: { $0.id == id }) { return .ghost(ghost) }
        if let node = gone.nodes.first(where: { $0.id == id }) { return .node(node, flow: schema(node.container)) }
        if let section = gone.sections.first(where: { $0.id == id }) { return .section(section) }
        return nil
    }

    /// A line picked (overview §13): on a diagram, or in the property panel's つながり. What
    /// else was picked goes — the panel shows the line, and from there its two ends.
    func selectLine(_ ref: LineRef) {
        selectedGroup = nil
        selectedSchemaId = nil
        selectedFieldId = nil
        selectedRow = nil
        selectedLine = ref
    }

    private func follow(_ schemaId: String) {
        guard let detail, let schema = schema(schemaId) else { return }
        let section = detail.directory.sectionId(of: schema)
        if section != shownSectionKey { selectSection(section) }
    }

    // MARK: - Nesting

    /// Every card holds its value objects and enums in place: see `Nesting.always`.
    var nesting: Nesting { .always }

    func selectField(_ schemaId: String, _ fieldId: String, follow: Bool = true) {
        if follow { self.follow(schemaId) }
        selectedGroup = nil
        selectedSchemaId = schemaId
        selectedFieldId = fieldId
        selectedRow = nil
        selectedLine = nil
    }

    /// A row of a card that is not a field — an enum's value, a store's hold.
    enum CardRow: Hashable {
        case value(String)
        case hold(Int)
        /// A note's clause, by its dotted path in the note (`auth.login`).
        case formatRow(String)
        /// A flow's node, by its name.
        case node(String)
        /// A row of a flow's process node: the node's name, and the row as
        /// `StepEditing` writes its path (`#p.0`).
        case nodeStep(String, String)
        /// A custom card's row, by its path of names (`t1.t3`, `specboard://SpecBoard/Docs/Design:DesignBoard` §3).
        case customRow(String)
        /// A function or type of a working directory's file, by its path in the file (`Order.total`).
        case symbol(String)
    }

    /// The row picked in a card editor, edited under it.
    var selectedRow: CardRow?

    func selectRow(_ schemaId: String, _ row: CardRow) {
        selectedSchemaId = schemaId
        selectedFieldId = nil
        selectedRow = row
        selectedLine = nil
    }

    /// Nothing inside the card picked: no row's editor is open.
    func clearRow() {
        selectedFieldId = nil
        selectedRow = nil
    }

    // MARK: - Where the window is (overview §13)

    /// Whether a ui section's map lays each part's tag over it in this window (the bar's 「見出し」): on until
    /// it is turned off.
    var partTags = true
    /// Whether a ui section's map lays the parts' notes over them in this window (the bar's 「ノート」): on until
    /// it is turned off. The review dots stay either way — they are not notes.
    var partNotes = true
    var chosenTool: String?
    var toolBoard: String?
    /// The tabs after the first map tab, in the tab bar's order (`specboard://SpecBoard/Docs/Design:UI` §4): one
    /// for each thing opened (`Place.sameTab`), the map tabs opened more among them — the first is always
    /// first and is not one of these.
    var tabs: [Place] = []
    /// The tab in front, by its index in `tabs`; nil: the first map tab. Set after `tabs` wherever both change, so
    /// comparing follows the tab that ends in front, not one passed on the way.
    var activeTab: Int? { didSet { followCompare() } }
    /// The map tab whose way of looking the canvas has now (`CardCanvasController.switchMap`), by its key.
    @ObservationIgnored var shownMapKey = ""
    /// The map tab in front last: where a section picked goes while another kind of tab is in front.
    @ObservationIgnored var lastMapKey = ""
    /// Where the map tab whose way of looking the canvas has looks is kept (`mapLookKey` as it was).
    @ObservationIgnored var shownLookKey = ""
    /// The section the map tab holds while another tab is in front, shown again when it comes forward.
    /// In front, the map tab shows the section on screen.
    var mapHeld: String?
    /// The tab other than the map tab that was in front last: where a new tab goes while the map tab is in
    /// front. Pressing a card in the nav panel brings the map tab forward first, so cards opened one after
    /// another from it would otherwise each go first after the map tab, the last opened leftmost.
    @ObservationIgnored var lastFront: Place?
    /// The way back, and the way forward again after going back: one for all the tabs, so back is
    /// always what was seen just before. The open project's only: another project starts them empty.
    var backward: [Place] = []
    var forward: [Place] = []
    /// The tab bar `tabs` is (`tabSet`).
    @ObservationIgnored var tabsSet: String?
    /// The tab bars of the projects opened in this run, by `tabSet` (`saveTabs`).
    @ObservationIgnored var savedTabs: [String: SelectionMemory.Tabs] = [:]

    // MARK: - What is selected, and finding cards

    /// The field picked, as found last: the property panel asks for it several times a drawing, and finding it goes
    /// over every card's fields.
    @ObservationIgnored var fieldKept: (stamp: Int, id: String, location: FieldLocation?)?

    // MARK: - Placing, sizing and arranging cards

    /// The cards measured last (`measureCards`): what they could show of other cards, and each
    /// card's natural width as it was then.
    @ObservationIgnored var measured: (shown: Int, widths: [String: (node: SchemaNode, width: CGFloat)]) = (0, [:])

    // MARK: - Editing

    /// The last rejection, for the bubble. Validation messages are written to be
    /// read, so they are shown rather than swallowed — and kept in the bell's list, as the bubble goes.
    /// Said again while it is still up, it is the same one, not another.
    var lastError: String? {
        didSet { if let lastError, lastError != oldValue { noticeLog.add(.error, lastError, sayIn: saying) } }
    }
    /// The AIs' merges let into a locked main without being approved, as the core told them
    /// (`AppModel+AIMerge`): said in the bubble at the bell.
    var aiMerges: [AIMerge] = []
    /// Something done that is worth saying, and nothing went wrong: kept in the bell's list too.
    var notice: String? {
        didSet { if let notice, notice != oldValue { noticeLog.add(.notice, notice, sayIn: saying) } }
    }
    /// A new version found or made ready, for the bubble (`AppModel+Update`): kept in the bell's list too.
    var updateNotice: UpdateNotice?
    /// A goal still naming the branch the merge window put into main, for the bubble
    /// (`AppModel+GoalNotice`): kept in the bell's list too.
    var goalNotice: GoalNotice?
    /// The goals finished from a merge notice, by `finishedKey`: the bell's list stops offering them.
    var finishedGoals: Set<String> = []
    /// How the error or notice being told is said in another language (`tell(error:)`, `tell(notice:)`).
    @ObservationIgnored private var saying: (@MainActor (String) -> String)?

    /// An error the screen words itself: the bell's list says it again when the screen's language changes.
    func tell(error say: @escaping @MainActor (String) -> String) {
        saying = say
        defer { saying = nil }
        lastError = say(Language.shared.code)
    }

    /// A notice the screen words itself, said again as `tell(error:)`.
    func tell(notice say: @escaping @MainActor (String) -> String) {
        saying = say
        defer { saying = nil }
        notice = say(Language.shared.code)
    }
    /// What the notice bubble said in this window, for the bell in the top bar (`NoticeBell`).
    var noticeLog = NoticeLog()
    /// Whether the bell's list is open: the bubble opens it too, from where it stands.
    var noticeListOpen = false

    /// One operation of the window, through the core: one transaction, so one commit
    /// (`specboard://SpecBoard/Docs/Design:DesignBranches` §7). When it went through, what it changes is
    /// read again (`readWritten`) — the open tree's cards, places and history — and `then` is done once
    /// that is in. Not private: the model's other parts write through it too (`AppModel+Lines`).
    func write(_ body: () throws -> Void, then: (() -> Void)? = nil) {
        guard let projectId = detail?.project.id else { return }
        let before = undoManager == nil ? nil : newestCommit(projectId)
        do {
            try ownWrite(body)
            lastError = nil
            // The commit it made, for ⌘Z to take back (a write that changed nothing made none).
            if let before, let made = madeHere(projectId, since: before) { canTakeBack(made, projectId) }
            readWritten(projectId, then: then)
        } catch {
            lastError = ErrorText.said(error)
        }
    }

    /// What `body` wrote was refused for, taken from the bubble to be said where it was typed (the bell's list
    /// keeps it): nil when it went through.
    func refusal(_ body: () -> Void) -> String? {
        lastError = nil
        body()
        guard let said = lastError else { return nil }
        lastError = nil
        return said
    }

    /// The cards the window asks whether to delete (the Delete key), as the menus' 「カードを削除…」 asks.
    var deleteAsk: [String]?

    /// Asks whether to delete those of `ids` that are cards that can be — not what stands for a section on a map,
    /// nor a working directory's file — and nothing where nothing can be changed.
    func askToDelete(_ ids: [String]) {
        guard !isReadOnly, let detail else { return }
        let cards = ids.filter { id in
            guard let card = schema(id) else { return false }
            let section = detail.directory.sectionId(of: card)
            return !isInWorkDir(section: section)
        }
        guard !cards.isEmpty else { return }
        deleteAsk = cards
    }

    /// Asks whether to delete the card picked.
    func askToDeleteSelected() {
        guard let id = selectedSchemaId, schema(id) != nil else { return }
        askToDelete([id])
    }

    /// The cards asked about, deleted in one write: one commit, taken back at once by ⌘Z.
    func deleteAsked() {
        let paths = (deleteAsk ?? []).compactMap { try? cardPath($0) }
        deleteAsk = nil
        guard !paths.isEmpty else { return }
        write { _ = try tool("card_delete", target: paths) }
    }

    // MARK: - ⌘Z (`specboard://SpecBoard/Docs/Features/Change:History`「⌘Z で戻し」)

    /// The window's undo: each commit the window writes is put on it, to be taken back by a commit of
    /// its own where it is (main too), and that one again for ⌘⇧Z. Only what this window wrote: MCP's
    /// and another window's writes are taken back from the history.
    weak var undoManager: UndoManager?

    // MARK: - Project files and the archive (`specboard://SpecBoard/Docs/Design:Overview` §10)

    /// The projects every access key may read through MCP (`specboard://SpecBoard/Docs/Design:DesignAccess` §2).
    private(set) var publicProjects: Set<String> = []

    // MARK: - A card of a kind the project defines

    var rowsDraft: RowsDraft? {
        didSet { if rowsDraft != oldValue { draftGeneration += 1 } }
    }
    /// Changes whenever the draft does, for what draws it — the flow's diagram draws
    /// a process node with its draft rows, and is only redrawn when told.
    private(set) var draftGeneration = 0

    // MARK: - What the MCP server needs

    /// Set when an agent asks the window to look at something. The view clears it
    /// once the canvas has moved.
    var focusRequest: String?
    /// The row of `focusRequest`'s card to mark there (`CardCanvasView.rowKey`): a card's
    /// row in a section ghost, from the nav panel.
    var focusRow: String?
    /// A card to pick on the diagram without moving the view unless it is off screen —
    /// coming back from its editor.
    var revealRequest: String?
    /// A provided flow whose frame an actor's sequence is to bring under its heads, once it has drawn it.
    var sequenceFocus: String?
    /// Counts an actor's map or sequence chosen from outside the window (`app_control`'s select), so that the
    /// map tab reads the choice again.
    var actorViewChosen = 0

    /// Asked for from a right-click menu (the diagram's, a section's in the nav panel,
    /// a chart or document section's list): the window asks for the name. `kind` is
    /// the one to start on, or nil for the first the section holds.
    /// The kinds a new card can be in the section on screen, by name: the built-in ones it
    /// holds, then the project's own ones it holds — by its kind's definition (`holds`; `*` any),
    /// so the free section takes every one of the project's own.
    var offeredKinds: [String] {
        let section = shownSection
        let kind = section?.kind ?? (isBoardOpen ? .board : nil)
        let defined = (section?.kindName ?? (isBoardOpen ? SectionKind.board.rawValue : nil))
            .flatMap { detail?.sectionHolds[$0] }
        let builtin: [SchemaKind]
        switch (kind, defined) {
        // The core's definition of the kind of section says what it holds; the app's own list only while none is read.
        case (_, let holds?): builtin = SchemaKind.made.filter { holds.contains("*") || holds.contains($0.rawValue) }
        case (let kind?, nil): builtin = SchemaKind.made.filter(kind.holds.contains)
        case (nil, nil): builtin = SchemaKind.made
        }
        let own = (detail?.cardKinds.own(heldBy: defined ?? (kind == nil ? ["*"] : [])) ?? []).map(\.kind)
        return builtin.map(\.rawValue) + own
    }

    struct NewSchemaRequest: Identifiable {
        let id = UUID()
        var kind: SchemaKind?
    }
    var newSchemaRequest: NewSchemaRequest?

    /// Pick the change up in the window. An edit made through MCP has to show, or
    /// the two views of the same data disagree until something else reloads.
    func refresh(_ projectId: String) {
        if let core = core(of: projectId) { try? readProjects(core) }
        if detail?.project.id == projectId { select(projectId) }
    }

    // How the diagram lays its cards out (§12).

    /// How big the project's cards are, for the project on screen or one named.
    func setDefaultSettings(_ settings: LayoutSettings, projectId given: String? = nil) throws {
        guard let projectId = given ?? detail?.project.id, let core = core(of: projectId) else { return }
        let layout: [String: Any] = ["cardRows": settings.size.rows, "cardWidth": settings.size.widthWord,
                                     "margin": settings.margin, "docView": settings.docView]
        _ = try ownWrite {
            try core.request("tool", ["name": "project_update", "arguments": ["project": projectId, "value": ["layout": layout]]])
        }
        refresh(projectId)
        if detail?.project.id == projectId { layoutGeneration += 1 }
    }

    // MARK: - Branches (`specboard://SpecBoard/Docs/Design:DesignBranches` §2・§11)

    /// The branches of the project on screen, in order.
    var branches: [BranchInfo] = []
    /// Which cards of what is open the branch changed, made, or saw main change.
    var branchMarks = BranchMarks()
    /// The tree each project is open in: a branch's id or `Board.id`; main is not kept. Watched:
    /// what reads the tree open — the nav panel's branches, the tree, the bar — is drawn again
    /// when it changes, even when the tree read is the same as the one before (a branch that
    /// changed nothing yet reads as main does, and its project is not told as changed).
    var openTrees: [String: String] = [:] {
        // Comparing is of the tree it began in.
        didSet { if oldValue != openTrees { comparing = nil; compareWasWriting = nil } }
    }

    // MARK: - Requests to merge into main (`specboard://SpecBoard/Docs/Design:DesignBranches` §8)

    /// The open project's requests, newest first. Loaded with the project, and again after
    /// each MCP write.
    var mergeRequests: [MergeRequest] = []
    /// The project's working directories, as set and as read on the machine its project is kept on
    /// (`specboard://SpecBoard/Docs/Design:Overview` §10): read with the project.
    var workDirs: [WorkDir] = []
    /// Main's rules for what to write at each place (`WritingRules`): its Rules section's.
    var writingRules: [String: String] = [:]
    /// The exports (`export_read`), each in full, read with the project and again
    /// after each change to them; and each file of a working directory they write, by the file card's id
    /// (`file:<directory>/<path>`): which export, and how it stands.
    var exports = ExportsRead()
    var exportMarks: [String: ExportMark] = [:]
    /// The exports' reading off the main thread (`readExportsLater`): whether one is on its way, whether it is
    /// to be read again once in, and how many times they were read at once — what the one on its way is put in by.
    @ObservationIgnored var exportsReading = false
    @ObservationIgnored var exportsAgain = false
    @ObservationIgnored var exportsReadAtOnce = 0
    /// The row of an export picked on the exports tab, for the property panel.
    var pickedExportEntry: ExportEntryRef?
    /// What the last change to the exports went through with but warned of: a row that leaves cards
    /// out, and why (`changeExports`). Said where the change was made.
    var exportWarnings: [String] = []

    // MARK: - The history (`specboard://SpecBoard/Docs/Design:DesignBranches` §7)

    /// The window that lists where an undo clashed with later commits (`UndoConflictsSheet`).
    var undoRefusal: UndoRefusal?

    // MARK: - Putting a branch right in one go (`specboard://SpecBoard/Docs/Design:DesignBranches` §5)

    /// The branch a locked main is put right in one go in, by the project (`beginGroup`): the
    /// core's, named only by the windows — the app's, so that every window opens it in main's place
    /// (`AppShared.groupBranches`). Not kept: when the app opens, the core merges one left.
    var groupBranches: [String: String] {
        get { shared.groupBranches }
        set { shared.groupBranches = newValue }
    }
    var mergeAsk: MergeAsk?
    /// What a merge into main would leave, open on screen (`AppModel+MergeResult`); nil when none is.
    var resultView: ResultView?
    @ObservationIgnored var diffKept: (branch: String, generation: Int, diff: BranchDiff)?
    /// Projects whose open tree was looked up from the last run: once, when first shown.
    @ObservationIgnored var restored: Set<String> = []

    // MARK: - Card ghosts (`specboard://SpecBoard/Docs/Design:DesignSections` §2)

    /// A name asked for by what the window does, not by one of its views — a card ghost
    /// whose name its section has already (`placeGhost`): the window shows it in a sheet
    /// (`ContentView`).
    var nameAsk: NameAsk?
    /// A goal's cancel that would throw away what its branch has and main does not, asked first
    /// (`pressCardAction`): the window shows it in an alert (`ContentView`).
    var discardAsk: CardDiscardAsk?
}

extension NavPanelTree.Allowed {
    /// What the nav panel may change in what is open now: moves where the project may be
    /// written; a card's place among its section's also in a locked main.
    init(_ model: AppModel) {
        self.init(move: !model.isReadOnly, order: !model.isArchived && model.heldByMCP.isEmpty)
    }
}
