import CoreGraphics
import Foundation
import os

extension AppModel {
    // MARK: - Reading the project again

    /// What is asked to read the whole of a project: the tree open, the trees kept open though they
    /// are no branch (`branches` does not list them), and what was read of it off the main thread
    /// already, when it was opened from the projects' home.
    nonisolated struct WholeAsk: Sendable {
        var project: String
        var tree: String?
        var kept: Set<String>
        var prefetched: (tree: String?, reply: String)?
    }

    /// The whole of a project as it is read (`show`): everything the window holds of it.
    nonisolated struct WholeRead: @unchecked Sendable {
        var project: String
        var tree: String?
        /// The tree open is no longer there: main is read instead.
        var treeGone: Bool
        var branches: [BranchInfo]
        var detail: ProjectDetail
        var outside: ProjectDetail?
        var marks: BranchMarks
        var commits: [CommitInfo]
        var holds: [Hold]
        var mergeRequests: [MergeRequest]
        var workDirs: [WorkDir]
        var writingRules: [String: String]?
        var layout: LayoutSettings
        var positions: MapPlaces
        /// What was held of the tree, or of what it reaches beside it, was found not to be what the core has,
        /// and read again whole (`CoreClient.readDetail`).
        var drifted = false
    }

    /// What a write in a tree changes, as it is read after the write (`readWritten`): the tree's cards and
    /// sections, what of them a branch changed, the boxes' places, its history, and the working directories
    /// as the tree's reading put them in (a write may read one again or change how it is read). A write
    /// changes no branch, request, export, rule, layout or hold: those are read with the whole.
    nonisolated struct WrittenRead: @unchecked Sendable {
        var project: String
        var tree: String?
        var detail: ProjectDetail
        var marks: BranchMarks
        var commits: [CommitInfo]
        var positions: MapPlaces
        var workDirs: [WorkDir]
        /// What was held of the tree was found not to be what the core has, and read again whole.
        var drifted = false
        /// `commits` are only those after this seq, to put before the ones held; nil, they are all of them.
        var commitsAfter: Int? = nil
    }

    /// Said in the status bar when what the window held of a project was found not to be what the core has,
    /// and the whole was read again.
    static var driftSaid: String { L10n[.Model.statusDrifted] }

    func wholeAsk(_ projectId: String) -> WholeAsk {
        let tree = openTrees[projectId]
        var kept: Set<String> = [Board.id]
        if let branch = resultView?.branch { kept.insert(branch) }
        if let branch = groupBranches[projectId] { kept.insert(branch) }
        let read = prefetched.flatMap { $0.project == projectId ? (tree: $0.tree, reply: $0.reply) : nil }
        return WholeAsk(project: projectId, tree: tree, kept: kept, prefetched: read)
    }

    /// The whole of a project, read from its core: on any thread. In three rounds (`Round`): the branches,
    /// which say whether the tree open is still there; the tree; and the rest, which is read with the tree's
    /// kinds.
    nonisolated static func readWhole(_ core: CoreClient, _ asked: WholeAsk) throws -> WholeRead {
        let project = asked.project
        let branches = try core.branches(project)
        var tree = asked.tree
        var treeGone = false
        if let open = tree, !asked.kept.contains(open), !branches.contains(where: { $0.id == open }) {
            tree = nil
            treeGone = true
        }
        // Asked from what is held of the tree: what changed since, unless it was asked off the main thread as
        // the project was opened.
        let prefetched = try asked.prefetched.flatMap { $0.tree == tree ? $0.reply : nil }
            .map { try core.detailRead(reading: $0, project, branch: tree) }
        let reading = core.round()
        let detail = reading.add(prefetched.map { .known($0) } ?? core.detailAsk(project, branch: tree))
        // What the board's lines reach, read beside it: main's cards.
        let main = tree == Board.id ? reading.add(core.detailAsk(project, branch: nil)) : nil
        try reading.send()
        let read = try detail.value()
        let outside = try? main?.value()
        let rest = core.round()
        let marks = rest.add(CoreClient.branchMarksAsk(project, branch: tree, kinds: read.detail.cardKinds))
        let commits = rest.add(CoreClient.commitsAsk(project, branch: tree))
        let holds = rest.add(CoreClient.holdsAsk(project, branch: tree))
        let requests = rest.add(CoreClient.mergeRequestsAsk(project))
        let rules = rest.add(CoreClient.writingRulesAsk(project))
        let layout = rest.add(CoreClient.layoutAsk(project))
        let positions = rest.add(CoreClient.sectionPositionsAsk(project, branch: tree))
        try rest.send()
        return WholeRead(project: project, tree: tree, treeGone: treeGone, branches: branches, detail: read.detail,
                         outside: outside?.detail,
                         marks: try marks.value(),
                         commits: try commits.value(),
                         holds: try holds.value(),
                         mergeRequests: try requests.value(),
                         workDirs: Self.workDirs(core, project),
                         writingRules: try? rules.value(),
                         layout: try layout.value(),
                         positions: try positions.value(),
                         drifted: read.drifted || outside?.drifted == true)
    }

    /// The project's working directories as set and as read on the machine its project is kept on, as the
    /// tree's reading put them in it (`CoreClient.joined`): nothing is asked again for them.
    nonisolated static func workDirs(_ core: CoreClient, _ project: String) -> [WorkDir] {
        core.workdirs.get(project)?.dirs ?? []
    }

    /// What a write in `tree` changes, read from the core: on any thread. In two rounds (`Round`): the tree,
    /// and the rest, which is read with its kinds.
    /// `after`: the newest commit the window holds of the tree — only those since are read. A revert among
    /// them marks older ones undone, so the history is then read whole.
    nonisolated static func readWritten(_ core: CoreClient, project: String, tree: String?,
                                        after: Int? = nil) throws -> WrittenRead {
        let read = try core.readDetail(project, branch: tree)
        let rest = core.round()
        let marks = rest.add(CoreClient.branchMarksAsk(project, branch: tree, kinds: read.detail.cardKinds))
        let commits = rest.add(CoreClient.commitsAsk(project, branch: tree, after: after))
        let positions = rest.add(CoreClient.sectionPositionsAsk(project, branch: tree))
        try rest.send()
        // Read in the order asked: this Mac's core is asked each as its value is read.
        let marked = try marks.value()
        var history = try commits.value()
        var since = after
        if let after {
            history = history.filter { $0.seq > after }
            if history.contains(where: { $0.kind == "revert" }) || history.count >= 200 {
                history = try core.commits(project, branch: tree)
                since = nil
            }
        }
        return WrittenRead(project: project, tree: tree, detail: read.detail,
                           marks: marked,
                           commits: history,
                           positions: try positions.value(),
                           workDirs: workDirs(core, project),
                           drifted: read.drifted, commitsAfter: since)
    }

    /// The whole of a project put in the model, as it was read.
    func putWhole(_ read: WholeRead, _ core: CoreClient) {
        let started = ContinuousClock.now
        let projectId = read.project
        let another = detail?.project.id != projectId
        if read.treeGone { openTrees[projectId] = nil }
        branches = read.branches
        detail = read.detail
        outsideDetail = read.outside
        branchMarks = read.marks
        // The section gone from the tree now open: the first one under its root, as the map tab's would.
        if let shownSectionId, !(detail?.sections.contains { $0.id == shownSectionId } ?? false) {
            self.shownSectionId = firstSectionKey
        }
        commits = read.commits
        commitsOf = Self.commitsKey(projectId, openTrees[projectId])
        events = Self.events(of: commits)
        holds = read.holds
        mergeRequests = read.mergeRequests
        // What the board reaches and what the files carry out are read again, as they are asked for.
        letGoOfAsides()
        staleOutlines()
        workDirs = read.workDirs
        writingRules = read.writingRules ?? [:]
        // Reading the exports works out what each would write against the disk: off the main thread when the
        // window reads so, put in once read — none shown meanwhile of another project's.
        if readsOffMain {
            if another { putExports(ExportsRead()) }
            readExportsLater()
        } else {
            readExportSettings()
        }
        defaultSettings = read.layout
        settle(projectId, read.tree, positions: read.positions)
        if read.drifted { say(Self.driftSaid) }
        Self.said("put whole", since: started)
    }

    /// What a write changed put in the model, as it was read.
    private func putWritten(_ read: WrittenRead) {
        let started = ContinuousClock.now
        // What the board's cards reach is kept: they are written only while the board is open, and
        // opening a tree reads the whole again.
        letGoOfAsides { $0.hasPrefix(Self.reachKey) }
        detail = read.detail
        staleOutlines()
        workDirs = read.workDirs
        branchMarks = read.marks
        if let shownSectionId, !(detail?.sections.contains { $0.id == shownSectionId } ?? false) {
            self.shownSectionId = nil
        }
        let key = Self.commitsKey(read.project, read.tree)
        if let after = read.commitsAfter {
            if commitsOf == key, commits.first?.seq == after {
                commits = Array((read.commits + commits).prefix(200))
            } else if let core = core(of: read.project), let whole = try? core.commits(read.project, branch: read.tree) {
                commits = whole
            }
        } else {
            commits = read.commits
        }
        commitsOf = key
        events = Self.events(of: commits)
        settle(read.project, read.tree, positions: read.positions)
        if read.drifted { say(Self.driftSaid) }
        Self.said("put written", since: started)
    }

    /// What the window works out from a project read, and what was picked in it let go where it is gone.
    func settle(_ projectId: String, _ tree: String?, positions: MapPlaces) {
        let measuring = ContinuousClock.now
        measureCards()
        Self.said("measure cards", since: measuring)
        // The groups first: a card given a place where it had none keeps out of their frames.
        mapGroups = positions.groups
        placeUnplaced()
        placeUnplacedOnGoalMaps(projectId, branch: tree)
        sectionPositions = positions.positions
        pinnedGhosts = positions.pinned
        let surrounding = ContinuousClock.now
        surround()
        Self.said("surround", since: surrounding)
        dataGeneration += 1
        if let selectedSchemaId, schema(selectedSchemaId) == nil, ghost(selectedSchemaId) == nil {
            self.selectedSchemaId = nil
            selectedFieldId = nil
            selectedRow = nil
        }
        // A line taken off, or its card gone: nothing picked.
        if let selectedLine, line(selectedLine) == nil { self.selectedLine = nil }
        // A group let go of, or the diagram it was on gone: nothing picked.
        if let selectedGroup, MapGroups.named(selectedGroup.name, in: mapGroups[selectedGroup.view] ?? []) == nil {
            self.selectedGroup = nil
        }
        // A card or root that went: its tab with it.
        pruneTabs()
        reportWindows()
        let then = afterReading
        afterReading = []
        then.forEach { $0() }
    }

    /// How long putting what was read in the model took, said in the log beside the requests.
    private static func said(_ what: String, since started: ContinuousClock.Instant) {
        let took = ContinuousClock.now - started
        let seconds = Double(took.components.seconds) + Double(took.components.attoseconds) / 1e18
        CoreClient.log.notice("\(what, privacy: .public) \(seconds, format: .fixed(precision: 3), privacy: .public)s")
    }

    /// A reading that failed: the project gone from its place — deleted or moved by another window or another
    /// hand — is opened where it went or left for the project list (`projectLeft`); else an agent's way lost on
    /// the way is said, and the project closes when the way is let go (`agentGone`); this Mac's store failing is
    /// the window's end.
    func failedReading(_ error: Error, _ core: CoreClient, project: String? = nil) {
        if let project, projectLeft(project, from: core) { return }
        if core.isAgent { lastError = ErrorText.said(error) } else { phase = .failed(ErrorText.said(error)) }
    }

    /// What a write in the project open changed, read again: off the main thread when the window reads so
    /// (`readsOffMain`), and put in once it is in — `then` after it; at once otherwise, or when the caller
    /// needs it before it goes on (`now`).
    func readWritten(_ projectId: String, now: Bool = false, then: (() -> Void)? = nil) {
        guard let core = core(of: projectId) else { return }
        let tree = openTrees[projectId]
        if let then { afterReading.append(then) }
        let after = commitsOf == Self.commitsKey(projectId, tree) ? commits.first?.seq : nil
        guard readsOffMain, !now else {
            pending = nil
            working(.reading) {
                do {
                    putWritten(try Self.readWritten(core, project: projectId, tree: tree, after: after))
                } catch {
                    failedReading(error, core, project: projectId)
                }
            }
            return
        }
        begin(PendingReading(core: core, project: projectId, tree: tree, holds: true) {
            try .written(Self.readWritten(core, project: projectId, tree: tree, after: after))
        })
    }

    /// The whole of the project open read again off the main thread, put in once it is in; at once when
    /// the window does not read so. `holds`: what a person does meanwhile is held (`begin`) — not for
    /// another hand's change, which has no order to keep with a press: one before the notice would have
    /// acted on what is held just the same, and a write meanwhile reads at once first (`settle`).
    func showLater(_ projectId: String, holds: Bool) {
        guard readsOffMain, let core = core(of: projectId), detail?.project.id == projectId else {
            show(projectId)
            return
        }
        let asked = wholeAsk(projectId)
        begin(PendingReading(core: core, project: projectId, tree: asked.tree, holds: holds) {
            try .whole(Self.readWhole(core, asked))
        })
    }

    /// A reading begun in the background, waited for: the status bar says so, and where it `holds`, what a
    /// person does meanwhile is held (`InputHold`) — done once it is in, on what was read, as it would have
    /// been had the window waited on the main thread. One that takes the place of a reading that held
    /// holds too: what the person did is still to be done on what is read. Read on a queue of its own
    /// rather than Swift's own threads: asking the core blocks the thread that asks until it answers (an
    /// agent's way, the store's lock).
    private func begin(_ reading: PendingReading) {
        if pending?.holds == true { reading.holds = true }
        pending = reading
        showActivity()
        let back = Handed(value: WeakModel(self))
        DispatchQueue.global(qos: .userInitiated).async {
            reading.read = Result { try reading.make() }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { back.value.model?.take(reading) }
            }
        }
    }

    /// Another hand's write on its way into the window, read now as a field is about to write what was typed
    /// (`CommitField`): whether there was one.
    func readOnItsWay() -> Bool {
        if pending != nil {
            settle()
            return true
        }
        guard let id = detail?.project.id, let core = core(of: id),
              rereads.contains(where: { $0.place == core.place && ($0.project == nil || $0.project == id) })
        else { return false }
        show(id)
        return true
    }

    /// A reading still on its way when a write comes: let go — what it brings is dropped — and read again
    /// at once, on the main thread, so that the write works from what the window holds. The main thread
    /// never waits for what is done off it: what is done there may itself wait for the main thread.
    func settle() {
        guard let reading = pending else { return }
        pending = nil
        showActivity()
        guard detail?.project.id == reading.project, openTrees[reading.project] == reading.tree else {
            afterReading = []
            return
        }
        working(.reading) { put(Result { try reading.make() }, reading) }
    }

    /// A reading in the background is in: put in the model when it is still the one waited for, of the
    /// project and tree still open — else let go, as one begun later (or read at once) has it.
    private func take(_ reading: PendingReading) {
        guard pending === reading, let read = reading.read else { return }
        pending = nil
        showActivity()
        guard detail?.project.id == reading.project, openTrees[reading.project] == reading.tree else {
            afterReading = []
            return
        }
        put(read, reading)
    }

    private func put(_ read: Result<PendingReading.Read, Error>, _ reading: PendingReading) {
        switch read {
        case .success(.whole(let whole)): putWhole(whole, reading.core)
        case .success(.written(let written)): putWritten(written)
        case .failure(let error): failedReading(error, reading.core, project: reading.project)
        }
    }
}
