import CoreGraphics
import Foundation

extension AppModel {
    // MARK: - Home, and opening a project

    static let homePlaceKey = "home.place"
    static let homeAllKey = "home.all"

    /// Whether the home starts on every place's projects: as last left, else when no place was ever chosen.
    static func rememberedHomeAll(in defaults: UserDefaults) -> Bool {
        (defaults.object(forKey: homeAllKey) as? Bool) ?? (defaults.string(forKey: homePlaceKey) == nil)
    }

    static func rememberedHomePlace() -> UUID? {
        UserDefaults.standard.string(forKey: homePlaceKey).flatMap(UUID.init(uuidString:))
    }

    /// A place's settings opened from elsewhere (the app settings' 「MCP」 goes to this Mac's access
    /// keys): the home, on that place and that tab.
    func openPlaceSettings(_ place: UUID?, _ tab: PlaceSettingsTab) {
        atHome = true
        homePlace = place
        homeSettings = tab
    }

    func select(_ projectId: String) {
        show(projectId)
    }

    /// A project opened from the projects' home: what its core says of it asked off the main thread,
    /// the window answering meanwhile, and the project shown once it has been read; then `opened`.
    /// One at a time: pressed again — that one or another — while one is being opened, nothing more is
    /// opened.
    func open(fromHome projectId: String, opened: @escaping () -> Void = {}) {
        guard opening == nil else { return }
        guard projectId != detail?.project.id else {
            opened()
            return
        }
        guard let summary = projects.first(where: { $0.id == projectId }), let core = core(of: projectId) else {
            select(projectId)
            opened()
            return
        }
        opening = summary
        heardWhileOpening = false
        restoreTree(projectId)
        let tree = openTrees[projectId]
        let prunes = pruned[projectId] == nil
        let afterRead = afterOpeningRead
        Task { [weak self] in
            // What the stop lets go of, once a run, before the project is read (`pruneOnce`).
            let (cut, reply) = await Task.detached { () -> (Int?, String?) in
                let cut = prunes ? ((try? core.request("prune", ["project": projectId])) as? [String: Any])?["pruned"] as? Int ?? 0 : nil
                let reply = try? core.detailReply(projectId, branch: tree)
                afterRead?()
                return (cut, reply)
            }.value
            guard let self else { return }
            if let cut { self.pruned[projectId] = cut }
            if let reply { self.prefetched = (projectId, tree, reply) }
            self.show(projectId)
            self.prefetched = nil
            self.opening = nil
            if self.heardWhileOpening {
                self.heardWhileOpening = false
                self.showLater(projectId, holds: false)
            }
            opened()
        }
    }

    /// A change a core told of, made by another hand: the project on screen read again, and the
    /// list. Several told at once are read once. `place`: the core's (nil for this Mac's).
    func heard(_ notice: String, from place: UUID?) {
        guard let told = try? JSONSerialization.jsonObject(with: Data(notice.utf8)) as? [String: Any] else { return }
        // An AI's merge let into a locked main without being approved: said above everything.
        if told["op"] as? String == "merged" {
            if let merge = AIMerge(told) { tell(merge) }
            return
        }
        // The hub's members, an agent's shares or what is shared with it changed: what the pages read
        // of them from the core is read again.
        if told["op"] as? String == "hub" {
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.noticesHeard += 1 }
            }
            return
        }
        guard told["op"] as? String == "changed" else { return }
        let first = rereads.isEmpty
        rereads.append((place, told["project"] as? String))
        guard first else { return }
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let heard = self.rereads
                self.rereads = []
                // Where the project open is kept, as the list said before it is read again: one deleted there is
                // read again too, and found gone (`projectLeft`).
                let open = self.detail?.project.id
                let openCore = self.core(of: open)
                for place in Set(heard.map(\.place)) {
                    if let core = self.core(at: place) { self.readProjectsLater(core) }
                }
                self.noticesHeard += 1
                // The project being opened was read before this was written: read again once it is shown.
                if let opening = self.opening, let core = self.core(of: opening.id),
                   heard.contains(where: { $0.place == core.place && ($0.project == nil || $0.project == opening.id) }) {
                    self.heardWhileOpening = true
                }
                if let id = open, let core = openCore,
                   heard.contains(where: { $0.place == core.place && ($0.project == nil || $0.project == id) }) {
                    // main put right in one go in the app's branch, begun in another window: opened here too.
                    self.followGroup(id)
                    self.showLater(id, holds: false)
                }
            }
        }
    }

    /// The screen's language changed: what the cores said in the one before read again in it — the lists,
    /// what pages read from a core themselves (`noticesHeard`), and the project on screen whole (what was
    /// held of each tree the app let go of first, `AppShared`, so that nothing is put on words of the language
    /// before).
    func languageChanged() {
        let cores = [localCore].compactMap { $0 } + Array(agentCores.values)
        for core in cores {
            try? readProjects(core)
        }
        noticesHeard += 1
        if let id = detail?.project.id { showLater(id, holds: true) }
    }

    /// An agent connected (`RemoteHosts`): the app's (`AppShared.agentConnected`) — one connection for every
    /// window, its projects listed in each.
    func agentConnected(_ core: CoreClient, at name: String) {
        shared.agentConnected(core, at: name)
    }

    /// What this app's windows show of each agent's projects, told to that agent when it changes
    /// (`AppShared.reportWindows`).
    func reportWindows() {
        shared.reportWindows()
    }

    /// An agent given another name here (`AppShared.agentRenamed`).
    func agentRenamed(_ place: UUID, to name: String) {
        shared.agentRenamed(place, to: name)
    }

    /// An agent gone — its connection lost, or let go (`AppShared.agentGone`): out of every window.
    func agentGone(_ place: UUID, said: String) {
        shared.agentGone(place, said: said)
    }

    func show(_ projectId: String) {
        guard let core = core(of: projectId) else { return }
        working(.reading) {
            // A spotlight names schemas in one project; carrying it across would hide
            // every card in the next one. A section is one project's too, and so is the
            // way back.
            restoreTree(projectId)
            // Another project, or the board and back: the tab bar of the set left kept, the other's put
            // back once it is read (`tabSet`).
            let set = tabSet(projectId)
            let anotherSet = set != tabsSet
            if anotherSet {
                saveTabs()
                // Another tab bar: its map tabs are looked at as they start.
                relationCanvas?.forgetMaps()
                shownMapKey = ""
                lastMapKey = ""
                tabs = []
                activeTab = nil
                mapHeld = nil
                lastFront = nil
                tabsSet = set
            }
            if detail?.project.id != projectId {
                // What a merge would leave, looked at in the project before: let go with it.
                if let shown = resultView, let before = detail?.project.id {
                    resultView = nil
                    openTrees[before] = shown.back
                    _ = answered { try self.core(of: before)?.closeMergeResult(before) }
                }
                shownSectionId = nil
                backward = []
                forward = []
                rowsDraft = nil
                afterReading = []
            }
            pruneOnce(projectId)
            // What is read here is newer than any reading still on its way: that one is let go.
            pending = nil
            showActivity()
            let asked = wholeAsk(projectId)
            if prefetched?.project == projectId { prefetched = nil }
            do {
                putWhole(try Self.readWhole(core, asked), core)
                if anotherSet { restoreTabs(set) }
            } catch {
                failedReading(error, core, project: projectId)
            }
        }
    }
}
