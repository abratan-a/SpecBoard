import AppKit
import Foundation

/// The window among the app's others (`AppShared`, `specboard://SpecBoard/Docs/Features/Diagram:Windows`): its
/// number and name, the cores it asks through, what it does as an agent comes and goes, and what it gives up to
/// another window.
extension AppModel {
    // MARK: - The window

    /// Whether the window has started and can be used (`phase`).
    var isReady: Bool {
        if case .ready = phase { return true }
        return false
    }

    /// The window's name, as the Window menu and Mission Control say it (there is no title bar): the project and
    /// the tree open, so that windows of one project on main and on a branch are told apart; 「プロジェクト一覧」
    /// over the project list; the app's name while nothing can be shown yet.
    var windowTitle: String {
        guard isReady else { return "SpecBoard" }
        guard let detail, !atHome else { return L10n[.Root.windowTitleProjects] }
        let tree: String
        if isBoardOpen {
            tree = Board.title
        } else if resultView != nil {
            tree = ResultView.word
        } else {
            tree = openTree.name
        }
        return "\(detail.project.name) — \(tree)"
    }

    /// The window closed: the app names it no more and tells it nothing more, and what a merge would leave, if
    /// it showed that, is let go (no other window shows it). The connections are the app's and stay.
    func windowClosed() {
        if let projectId = detail?.project.id, resultView != nil {
            resultView = nil
            _ = answered { try self.core?.closeMergeResult(projectId) }
        }
        shared.remove(self)
    }

    /// The core `core` as this window asks it: its requests on the main thread named with the window's number,
    /// the same one each time (what a reading off the main thread is put in by compares them), the app's own
    /// while the window does the app's work (`asTheApp`) or before it has a number.
    func asked(_ core: CoreClient) -> CoreClient {
        guard number > 0, !actingAsApp else { return core }
        let key = ObjectIdentifier(core)
        if let made = windowCores[key], made.sameConnection(as: core) { return made }
        let made = core.forWindow(number)
        windowCores[key] = made
        return made
    }

    /// The cores as this window asked them, of connections the app holds no more, let go: a connection lost and
    /// made again is a new one, and the one before would stay held here with what it read of the trees.
    func forgetGoneCores() {
        let held = shared.cores
        windowCores = windowCores.filter { _, made in held.contains { made.sameConnection(as: $0) } }
    }

    /// `body` done as the app's work, not this window's: what it writes is named with no window, so every window
    /// — this one too — is told of it and reads it again (`AppShared.settleThisMac`).
    func asTheApp<T>(_ body: () throws -> T) rethrows -> T {
        let outer = actingAsApp
        actingAsApp = true
        defer { actingAsApp = outer }
        return try body()
    }

    // MARK: - The agents

    /// An agent connected (`AppShared.agentConnected`): its projects in the list, or why they could not be read.
    func agentArrived(_ place: UUID, failure: Error?) {
        forgetGoneCores()
        guard let core = core(at: place) else { return }
        do {
            if let failure { throw failure }
            try readProjects(core)
            try readPublic(core)
        } catch {
            lastError = ErrorText.said(error)
        }
    }

    /// The project awaited opened when the agent at `place` keeps it and nothing else is open: underneath the
    /// project list, as a launch opens one, or shown, as it was when its agent went.
    func openAwaited(at place: UUID) {
        guard let awaited, projects.contains(where: { $0.id == awaited.project && $0.place == place }) else { return }
        self.awaited = nil
        guard detail == nil else { return }
        show(awaited.project)
        if let memory = awaited.memory { restore(memory) }
        surround()
        if awaited.shown { atHome = false }
    }

    /// An agent gone (`AppShared.agentGone`): its projects out of the list, and the project open from it closed, to
    /// be opened again when it is back.
    func agentLeft(_ place: UUID, said: String, localAgent: Bool) {
        // What was moved back before it was switched off, by this window or another.
        if localAgent, let localCore { try? readProjects(localCore) }
        let open = detail?.project.id
        let wasOpen = open.map { id in projects.contains { $0.id == id && $0.place == place } } ?? false
        projects.removeAll { $0.place == place }
        forgetGoneCores()
        guard wasOpen, let open else { return }
        // Given back to this Mac as its agent was switched off: opened from here, what was looked at kept.
        if localAgent, projects.contains(where: { $0.id == open && $0.place == nil }) {
            show(open)
            return
        }
        // Where it was looked at, as the memory kept it, to go back to — kept for the next launch
        // too (closing the project lets the memory go).
        let kept = memory?.load().flatMap { $0.project == open ? $0 : nil }
        awaited = (open, kept, !atHome)
        resultView = nil
        detail = nil
        outsideDetail = nil
        events = []
        if let kept { memory?.save(kept) }
        atHome = true
        notice = said.isEmpty ? L10n[.Model.noticeAgentLost] : L10n[.Model.noticeAgentLostWhy(said)]
    }

    /// What this window shows of the projects of the agent at `place`, as the agent is told it
    /// (`AppShared.reportWindows`): nil over the project list, or while it shows another place's project.
    func shownToAgent(at place: UUID, front: Bool) -> [String: Any]? {
        guard let detail, !atHome, core(of: detail.project.id)?.place == place else { return nil }
        return [
            "window": number, "project": detail.project.id, "branch": openTree.name,
            "section": shownSectionPath ?? NSNull(),
            "card": selectedSchema.map { detail.directory.full($0) } ?? NSNull(),
            "front": front,
        ]
    }

    // MARK: - What another window did

    /// The project open is gone from its place's list (another window or another hand deleted it, or moved it
    /// elsewhere): opened again where it went, what was looked at kept; else the project list, said in a notice.
    /// False while it is still there (or the list cannot be read): the reading failed for another reason.
    func projectLeft(_ projectId: String, from core: CoreClient) -> Bool {
        guard detail?.project.id == projectId, let list = try? core.projects(),
              !list.contains(where: { $0.id == projectId }) else { return false }
        let name = detail?.project.name ?? ""
        for each in [localCore].compactMap({ $0 }) + Array(agentCores.values) { try? readProjects(each) }
        if projects.contains(where: { $0.id == projectId }), let there = self.core(of: projectId), !there.sameConnection(as: core) {
            show(projectId)
            return true
        }
        resultView = nil
        detail = nil
        outsideDetail = nil
        events = []
        atHome = true
        tell(notice: { L10n.text(.Model.noticeOpenProjectDeleted(name), in: $0) })
        return true
    }

    /// A locked main put right in one go in the app's branch (`AppShared.groupBranches`): opened in main's place
    /// in this window too, wherever main is what it opens.
    func followGroup(_ projectId: String) {
        guard openTrees[projectId] == nil, let group = groupBranches[projectId] else { return }
        openTrees[projectId] = group
    }

    /// The merge result this window showed, opened in another window (`AppShared.resultOpened`): back to the tree
    /// it had open — the core lets go of it as the other is made.
    func resultTakenAway(_ projectId: String) {
        guard detail?.project.id == projectId, let shown = resultView else { return }
        resultView = nil
        openTrees[projectId] = shown.back
        select(projectId)
    }
}
