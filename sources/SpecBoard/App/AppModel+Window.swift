import CoreGraphics
import Foundation

extension AppModel {
    // MARK: - Where the window is (overview §13)

    /// The views of main's or a branch's root.
    enum RootTab: String, CaseIterable, Hashable {
        /// The board's goals: the board's alone, where it opens.
        case goals
        case history, diff, mr, tags

        /// What the tab says, in the screen's language.
        var title: String {
            switch self {
            case .goals: L10n[.Root.tabGoals]
            case .history: L10n[.Root.tabHistory]
            case .diff: L10n[.Root.tabDiff]
            case .mr: "MR"
            case .tags: L10n[.Root.tabTags]
            }
        }
    }

    /// The tabs the root of the tree open has, in their order, the one it opens on first: main is
    /// looked at for what was done in it, a branch for how it stands against main. PRs are main's:
    /// requests to merge into it (`specboard://SpecBoard/Docs/Design:DesignBranches` §8). The board has no
    /// main to differ from, nor PRs (`specboard://SpecBoard/Docs/Design:DesignBoard` §2).
    var rootTabs: [RootTab] { Self.rootTabs(boardOpen: isBoardOpen, branchOpen: openBranch != nil) }

    /// The tabs of a root's dashboard by the tree open. The diff is a branch's against main: main has none.
    static func rootTabs(boardOpen: Bool, branchOpen: Bool) -> [RootTab] {
        if boardOpen { return [.goals, .history, .tags] }
        if branchOpen { return [.diff, .history, .tags] }
        return [.history, .mr, .tags]
    }

    /// A root opened, on the first of its tabs.
    func rootPlace(_ id: String) -> Place {
        .root(id, rootTabs.first ?? .history)
    }

    /// The views of the project's settings: the project, its rules for each place, its kinds and its
    /// tree, where it is written out, and what MCP may write in it.
    enum SettingsTab: String, CaseIterable, Hashable {
        case project, rules, kinds, exports, mcp

        /// What the tab says, in the screen's language.
        var title: String {
            switch self {
            case .project: L10n[.ProjectSettings.tabProject]
            case .rules: L10n[.ProjectSettings.tabRules]
            case .kinds: L10n[.ProjectSettings.tabKinds]
            case .exports: L10n[.ProjectSettings.tabExports]
            case .mcp: "MCP"
            }
        }
    }

    /// Somewhere the window can be taken to, and taken back to.
    enum Place: Hashable {
        /// A section's cards, on the first map tab.
        case section(String)
        /// A section's cards on a map tab opened more (its key, the section): a tab of its own, one of
        /// several on one section too, each looked at its own way.
        case map(String, String)
        /// One card, to read and write.
        case card(String)
        /// Main's or a branch's root, on one of its views.
        case root(String, RootTab)
        /// The project's settings, on one of its views — the project's, whatever branch is open.
        case settings(SettingsTab)
        /// One card's connections diagram (`ConnectionsMap`), as far as it reaches.
        case connections(String, ConnectionDepth)
        /// The inspection of a tree (`InspectionView`): the project's, whatever tree is open, the tree
        /// looked at picked on the page.
        case inspection

        /// Whether two places are one tab: a root's dashboard, the settings and a card's connections
        /// looked at another way are still the same thing.
        func sameTab(_ other: Place) -> Bool {
            switch (self, other) {
            case (.section, .section), (.settings, .settings), (.inspection, .inspection): true
            case (.card(let one), .card(let two)), (.root(let one, _), .root(let two, _)),
                 (.connections(let one, _), .connections(let two, _)), (.map(let one, _), .map(let two, _)): one == two
            default: false
            }
        }

        /// As the tab bar is kept on this Mac (`SelectionMemory.Tabs`).
        var saved: SelectionMemory.SavedPlace {
            switch self {
            case .section(let id): .init(kind: "section", id: id)
            case .map(let key, let id): .init(kind: "map", id: id, view: key)
            case .card(let id): .init(kind: "card", id: id)
            case .root(let id, let tab): .init(kind: "root", id: id, view: tab.rawValue)
            case .settings(let tab): .init(kind: "settings", view: tab.rawValue)
            case .connections(let id, let depth): .init(kind: "connections", id: id, depth: depth.rawValue)
            case .inspection: .init(kind: "inspection")
            }
        }

        /// A place as the tab bar was kept; nil for one this version does not know.
        init?(saved: SelectionMemory.SavedPlace) {
            switch (saved.kind, saved.id) {
            case ("section", let id?): self = .section(id)
            case ("map", let id?):
                guard let key = saved.view, !key.isEmpty else { return nil }
                self = .map(key, id)
            case ("card", let id?): self = .card(id)
            case ("root", let id?):
                guard let tab = saved.view.flatMap(RootTab.init(rawValue:)) else { return nil }
                self = .root(id, tab)
            case ("settings", _):
                guard let tab = saved.view.flatMap(SettingsTab.init(rawValue:)) else { return nil }
                self = .settings(tab)
            case ("connections", let id?):
                guard let depth = saved.depth.flatMap(ConnectionDepth.init(rawValue:)) else { return nil }
                self = .connections(id, depth)
            case ("inspection", _): self = .inspection
            default: return nil
            }
        }
    }

    /// The whiteboard's tool chosen on the bar to place with: a sketch's shape, or `note` for a sticky; none while
    /// the bar's 「選ぶ」 is (`placeSketch`), and on any other place than the whiteboard it was chosen on.
    var sketchTool: String? {
        get { toolBoard != nil && toolBoard == shownWhiteboard?.id ? chosenTool : nil }
        set {
            chosenTool = newValue
            toolBoard = newValue == nil ? nil : shownWhiteboard?.id
        }
    }

    /// The map tab in front by its key — "" for the first, a map tab's own for one opened more; nil while
    /// another kind of tab is.
    var frontMapKey: String? {
        guard let at = activeTab else { return "" }
        guard tabs.indices.contains(at), case .map(let key, _) = tabs[at] else { return nil }
        return key
    }
    /// What the map on screen is looked at as when it comes back (`CardCanvasController.look`): the first map
    /// tab's by its section; a map tab opened more by its own key and its section, so that two on one section
    /// keep their own and a section shown there anew is not looked at where another was.
    var mapLookKey: String { Self.lookKey(frontMapKey ?? shownMapKey, section: shownSectionKey) }
    private static func lookKey(_ key: String, section: String) -> String {
        key.isEmpty ? section : "tab:\(key)|\(section)"
    }

    /// The section a map on screen shows — the first map tab's or one opened more — or nil when another kind
    /// of tab is in front.
    var mapShownSection: String? {
        switch here {
        case .section(let id), .map(_, let id): id
        default: nil
        }
    }

    /// The canvas given the way of looking of the map tab come to the front: the lines switched and the
    /// filters of each map tab kept apart, and where the one left looked kept by its `mapLookKey`. Run once the
    /// tabs have settled (`saveTabs`), never in the middle of a change, when the index in front may name
    /// another tab.
    private func syncMapView() {
        guard let now = frontMapKey else { return }
        lastMapKey = now
        guard now != shownMapKey else {
            shownLookKey = mapLookKey
            return
        }
        relationCanvas?.switchMap(from: shownMapKey, to: now, leavingLook: shownLookKey)
        shownMapKey = now
        shownLookKey = mapLookKey
    }

    /// Where a section picked goes (the nav panel, an agent's select): the map tab in front — a map tab
    /// opened more takes it in place — and while another kind of tab is in front, the map tab in front last.
    func mapPlace(_ id: String) -> Place {
        if let key = frontMapKey ?? (hasMapTab(lastMapKey) ? lastMapKey : nil), !key.isEmpty {
            return .map(key, id)
        }
        return .section(id)
    }

    private func hasMapTab(_ key: String) -> Bool {
        !key.isEmpty && tabs.contains { if case .map(key, _) = $0 { true } else { false } }
    }

    private func mapIndex(_ key: String) -> Int? {
        tabs.firstIndex { if case .map(key, _) = $0 { true } else { false } }
    }

    /// A map tab opened more on `section`, right of the tab at `index` in `tabs` (nil: the first map tab),
    /// brought forward: looked at as a new one is — the whole map, the lines and filters as they start.
    func openNewMapTab(_ section: String, rightOf index: Int?) {
        guard exists(.section(section)) else { return }
        let from = here
        leaveMap()
        let place = Place.map(String(UUID().uuidString.prefix(8)).lowercased(), section)
        let at = index.map { min($0 + 1, tabs.count) } ?? 0
        tabs.insert(place, at: at)
        activeTab = at
        lastFront = place
        showSection(section)
        saveTabs()
        backward.append(from)
        forward.removeAll()
    }

    /// The map tab at `index` in `tabs` (nil: the first) opened again right of it, looked at as it is: the
    /// same view, zoom, lines switched and filters.
    func duplicateMapTab(_ index: Int?) {
        let source: (key: String, section: String)
        if let index {
            guard tabs.indices.contains(index), case .map(let key, let id) = tabs[index] else { return }
            source = (key, id)
        } else {
            source = ("", mapSectionKey)
        }
        let canvas = relationCanvas
        // The canvas has the way of looking of the map tab last in front, in front now or not.
        let inFront = shownMapKey == source.key
        let look = (inFront ? canvas?.lookNow : nil) ?? canvas?.look(for: Self.lookKey(source.key, section: source.section))
        let filters = inFront ? canvas?.filters : canvas?.filters(of: source.key)
        openNewMapTab(source.section, rightOf: index)
        guard let canvas, let key = frontMapKey else { return }
        if let filters { canvas.take(filters) }
        canvas.remember(look, for: Self.lookKey(key, section: source.section))
    }

    /// The first map tab brought forward on what it holds (its tab pressed).
    func showFirstMapTab() {
        go(.section(mapSectionKey))
    }

    /// Where the window is: the tab in front.
    var here: Place { activeTab.map { tabs[$0] } ?? .section(shownSectionKey) }

    /// The section the map tab shows: the section on screen while it is in front, else the one it
    /// holds — that gone, the first section under the root.
    var mapSectionKey: String {
        guard activeTab != nil else { return shownSectionKey }
        if let mapHeld, detail?.sections.contains(where: { $0.id == mapHeld }) == true { return mapHeld }
        return firstSectionKey
    }

    /// The first section under the root of the tree open (the root itself when it has none): where the
    /// map tab goes when the section it showed is not in the tree.
    var firstSectionKey: String {
        guard let directory = detail?.directory else { return "" }
        return directory.children(of: directory.home).first?.id ?? directory.home
    }

    /// The card open to read and write, if one is.
    var openCard: SchemaNode? {
        guard case .card(let id) = here else { return nil }
        return schema(id)
    }

    var canGoBack: Bool { !backward.isEmpty }
    var canGoForward: Bool { !forward.isEmpty }

    /// Open a section, a card or a root, and remember where the window was. A frame opens on the ui
    /// section it holds: where it points is all it has to show. A section opens on the map tab; anything
    /// else in its own tab, the one it already has or a new one right of the tab in front.
    func open(_ target: Place) {
        if case .section(let id) = target {
            go(mapPlace(id))
        } else {
            go(target)
        }
    }

    /// `open`, a section on the very map tab it names (the first's, its tab pressed) rather than the one in front.
    private func go(_ target: Place) {
        if case .card(let id) = target, let section = frameTarget(of: id) {
            open(.section(section))
            return
        }
        let from = here
        guard let arrived = arrive(at: target), arrived != from else { return }
        backward.append(from)
        forward.removeAll()
    }

    /// A section picked in the nav panel: opened — a root on its dashboard — with
    /// nothing in it picked. A card left picked, the one its editor showed in the same
    /// section, would keep the nav panel's highlight on its own row.
    func pick(section id: String, root: Bool) {
        open(root ? rootPlace(id) : mapPlace(id))
        deselect()
    }

    /// The tab at `index` in `tabs` closed — the one in front when none is named. One behind the front
    /// one goes alone. The front one gives way to the tab on its left, as a step to go back over (back
    /// opens it again); when that is a map tab after a card or a card's connections, the map shows the
    /// card's section with the card picked — the view where it was, moved only when the card is not on
    /// screen. The first map tab never closes.
    func closeTab(_ index: Int? = nil) {
        guard let at = index ?? activeTab, tabs.indices.contains(at) else { return }
        guard at == activeTab else {
            tabs.remove(at: at)
            if let front = activeTab, front > at { activeTab = front - 1 }
            saveTabs()
            followCompare()
            return
        }
        let from = here
        let map = mapSectionKey
        tabs.remove(at: at)
        // The tab on the left, in front for now: arriving there finds it, and the map tab keeps what it holds.
        activeTab = at > 0 ? at - 1 : nil
        let card: SchemaNode? = switch from {
        case .card(let id), .connections(let id, _): schema(id)
        default: nil
        }
        let arrived: Place?
        if let left = activeTab, let card, let detail, case .map(let key, _) = tabs[left] {
            // A map tab on the left, as the first one is: the card's section with the card picked there.
            tabs[left] = .map(key, detail.directory.sectionId(of: card))
            arrived = arrive(at: tabs[left])
            selectSchema(card.id, follow: false)
            revealRequest = card.id
        } else if let left = activeTab {
            arrived = arrive(at: tabs[left])
        } else if let card, let detail {
            arrived = arrive(at: .section(detail.directory.sectionId(of: card)))
            selectSchema(card.id, follow: false)
            revealRequest = card.id
        } else {
            arrived = arrive(at: .section(map))
        }
        saveTabs()
        guard let arrived, arrived != from else { return }
        backward.append(from)
        forward.removeAll()
    }

    /// Every tab but the map tab and the one in front closed (the tab bar's 「» N」).
    func closeOtherTabs() {
        tabs = activeTab.map { [tabs[$0]] } ?? []
        activeTab = activeTab == nil ? nil : 0
        saveTabs()
    }

    /// The card a connections diagram is of, when one is on screen.
    var connectionsCard: SchemaNode? {
        guard case .connections(let id, _) = here else { return nil }
        return schema(id)
    }

    /// A card's connections diagram, as far as `depth`: a step to go back
    /// over, as a card opened is.
    func openConnections(_ id: String, depth: ConnectionDepth = .one) {
        open(.connections(id, depth))
    }

    /// The same diagram reaching another way: not a step to go back over, as a root's tabs.
    func showConnections(_ depth: ConnectionDepth) {
        guard let at = activeTab, case .connections(let id, _) = tabs[at] else { return }
        tabs[at] = .connections(id, depth)
        saveTabs()
    }

    /// Back to where the window was before. What is no longer there is passed over.
    func goBack() {
        let from = here
        while let last = backward.popLast() {
            if let arrived = arrive(at: last), arrived != from {
                forward.append(from)
                return
            }
        }
    }

    func goForward() {
        let from = here
        while let next = forward.popLast() {
            if let arrived = arrive(at: next), arrived != from {
                backward.append(from)
                return
            }
        }
    }

    /// A path as the project writes it, opened where it lands: its card, and the field
    /// when it names one. False when it lands nowhere. `from`: the section it was
    /// written in — a branch's names are read in the branch's tree.
    @discardableResult
    func open(path: String, from base: String? = nil) -> Bool {
        guard let detail else { return false }
        // A section named alone (`Store/Ordering:`): its map, a root its own view; main's from the
        // board, in main.
        if let name = PathText.sectionOnly(path) {
            let directory = detail.directory
            if let found = base.flatMap({ directory.section(named: name, from: $0) }) ?? directory.section(named: name) {
                open(found.parentId == nil ? rootPlace(found.id) : .section(found.id))
                return true
            }
            // A folder of a working directory not read here: the working directory's page, which says why.
            if let mount = unreadMount(detail, path) {
                open(.section(mount))
                return true
            }
            guard outsideDetail.map({ $0.directory.section(named: name) != nil || unreadMount($0, path) != nil }) == true
            else { return false }
            openBranch(nil)
            return open(path: path)
        }
        switch try? MCPViews.locate(detail, path, base: base) {
        case .schema(let card)?:
            open(.card(card.id))
        case .field(let card, let field, _)?:
            open(.card(card.id))
            selectField(card.id, field.id, follow: false)
        case .formatRow(let note, let names)?:
            open(.card(note.id))
            selectRow(note.id, .formatRow(PathText.joinNames(names)))
        case .node(let flow, let node)?:
            open(.card(flow.id))
            selectNode(flow.id, node.name)
        case .customRow(let card, let names)?:
            open(.card(card.id))
            selectRow(card.id, .customRow(CardWalk.rowPath(names, in: card)))
        case nil:
            // A function or a type in a working directory's file: the file opened at it.
            if let (file, symbol) = fileSymbol(detail, path, base: base) {
                openSymbol(file, symbol)
                return true
            }
            // A file of a working directory not read here: the working directory's page, which says why.
            if let mount = unreadMount(detail, path) {
                open(.section(mount))
                return true
            }
            // A place of the tree beside this one (main's, written on the board): opened there.
            if inMain(path) || outsideDetail.map({ fileSymbol($0, path, base: nil) != nil || unreadMount($0, path) != nil }) == true {
                openBranch(nil)
                return open(path: path)
            }
            // A card ghost that leads nowhere — a broken path of the dashboard's — is picked
            // on its section's diagram.
            let directory = detail.directory
            guard let ghost = directory.ghost(path, from: base) else { return false }
            perform(.show(card: ghost.id, section: directory.sectionId(of: ghost), focus: ghost.id, row: nil))
        }
        return true
    }

    /// The map tab brought forward on the section on screen, the other tabs left as they are, without it
    /// being a step to go back over: for the window moved from outside — an agent's select, which is
    /// about the diagram.
    func showCards() {
        guard activeTab != nil, frontMapKey == nil else { return }
        if let at = mapIndex(lastMapKey) {
            tabs[at] = .map(lastMapKey, shownSectionKey)
            activeTab = at
        } else {
            activeTab = nil
        }
        saveTabs()
    }

    /// Another tab of a root's dashboard: the same place looked at another way, not a step
    /// to go back over — the way back returns to the view it left.
    func showRoot(_ tab: RootTab) {
        guard let at = activeTab, case .root(let id, _) = tabs[at] else { return }
        tabs[at] = .root(id, tab)
        saveTabs()
    }

    /// Another view of the project's settings, in the same way.
    func showSettings(_ tab: SettingsTab) {
        guard let at = activeTab, case .settings = tabs[at] else { return }
        tabs[at] = .settings(tab)
        // A row of an export is picked on the exports tab alone.
        if tab != .exports { pickedExportEntry = nil }
        saveTabs()
    }

    private func exists(_ place: Place) -> Bool {
        guard let detail else { return false }
        switch place {
        case .section(let id), .map(_, let id): return id == detail.directory.home || detail.sections.contains { $0.id == id }
        case .card(let id), .connections(let id, _): return schema(id) != nil
        case .root(let id, _): return detail.sections.contains { $0.id == id && $0.parentId == nil }
        case .settings, .inspection: return true
        }
    }

    /// Take the window there — a section on the map tab, anything else in its tab — and the tab bar
    /// remembered; where it landed, or nil when that is no longer there.
    @discardableResult
    func arrive(at target: Place) -> Place? {
        guard exists(target), let detail else { return nil }
        switch target {
        case .section(let id):
            showSection(id)
            activeTab = nil
        case .map(_, let id):
            leaveMap()
            showSection(id)
            front(target)
        case .card(let id), .connections(let id, _):
            guard let card = schema(id) else { return nil }
            leaveMap()
            // Its section comes with it: what the nav panel and the property panel are about.
            showSection(detail.directory.sectionId(of: card))
            selectSchema(id, follow: false)
            front(target)
        case .root(let id, _):
            leaveMap()
            showSection(id)
            front(target)
        case .settings:
            readExports(detail.project.id)
            leaveMap()
            front(target)
        case .inspection:
            leaveMap()
            front(target)
        }
        saveTabs()
        return here
    }

    /// The map tab going behind another: what it shows, held for when it comes forward.
    private func leaveMap() {
        if activeTab == nil { mapHeld = shownSectionKey }
    }

    /// `place` in front in its tab: the tab it has (now showing it as `place` says), else a new one
    /// right of the tab in front — with the map tab in front, right of the tab that was in front before it
    /// (`lastFront`), right of the map tab when there is none.
    private func front(_ place: Place) {
        if let at = tabs.firstIndex(where: { $0.sameTab(place) }) {
            tabs[at] = place
            activeTab = at
        } else {
            let left = activeTab ?? lastFront.flatMap { last in tabs.firstIndex { $0.sameTab(last) } }
            let at = left.map { $0 + 1 } ?? 0
            tabs.insert(place, at: at)
            activeTab = at
        }
        lastFront = place
    }

    /// The tabs whose thing is no longer in the tree open (a card removed, a branch opened that does not
    /// have it) closed; the one in front gone, the map tab comes forward.
    func pruneTabs() {
        let kept = tabs.filter(keepsTab)
        guard kept != tabs else { return }
        let front = activeTab.map { tabs[$0] }
        let map = mapSectionKey
        tabs = kept
        activeTab = front.flatMap { kept.firstIndex(of: $0) }
        if front != nil, activeTab == nil { showSection(map) }
        saveTabs()
    }

    /// Whether a tab's thing is in the tree open. Stricter than `exists`: a card the open branch removed is
    /// still found (`schema`, to show it struck through), and its tab closes all the same.
    private func keepsTab(_ place: Place) -> Bool {
        switch place {
        case .card(let id), .connections(let id, _): detail?.schemas.contains { $0.id == id } == true
        default: exists(place)
        }
    }

    /// The tab bar as it was left in the project, put back as it opens: what is gone from the tree open
    /// left out.
    func restoreTabs(_ set: String) {
        guard let saved = savedTabs[set] ?? memory?.loadTabs(of: set) else { return }
        let places = saved.tabs.compactMap { Place(saved: $0) }
        let front = saved.active.flatMap { places.indices.contains($0) ? places[$0] : nil }
        tabs = places.filter(keepsTab)
        activeTab = nil
        lastFront = nil
        if let map = saved.map, detail?.sections.contains(where: { $0.id == map }) == true { showSection(map) }
        if let front, tabs.contains(front) { arrive(at: front) }
        saveTabs()
    }

    /// The tab bar as it is, kept for the project open: for this run, and on this Mac when the window
    /// has a memory (`SelectionMemory`).
    func saveTabs() {
        syncMapView()
        settleTabsKept()
        guard detail != nil, let set = tabsSet else { return }
        let saved = SelectionMemory.Tabs(tabs: tabs.map(\.saved), active: activeTab, map: mapSectionKey)
        guard savedTabs[set] != saved else { return }
        savedTabs[set] = saved
        memory?.saveTabs(saved, of: set)
    }

    /// Which tab bar a project's tree uses: main and its branches share the project's — a branch opened
    /// keeps what it has too — and the board has one of its own, as nothing of main is in its tree.
    func tabSet(_ projectId: String) -> String {
        openTrees[projectId] == Board.id ? projectId + "/" + Board.word : projectId
    }
}
