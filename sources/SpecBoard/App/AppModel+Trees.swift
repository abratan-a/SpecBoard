import CoreGraphics
import Foundation

extension AppModel {
    // MARK: - The history and merge requests read again

    /// The history of the project on screen, read again — after a write made outside the
    /// window, whose commit is made only as its transaction closes.
    func reloadHistory() {
        guard let core, let projectId = detail?.project.id else { return }
        let tree = openTrees[projectId]
        if let read = try? core.commits(projectId, branch: tree) {
            commits = read
            commitsOf = Self.commitsKey(projectId, tree)
            events = Self.events(of: read)
        }
        if let read = try? core.holds(projectId, branch: tree) { holds = read }
        if let read = try? core.mergeRequests(projectId) { mergeRequests = read }
    }

    /// The merge requests read again, for the tab that shows them (`RootView`): what is open, and what a
    /// write in main left stale. The rest of the window reads them with the whole project.
    func readMergeRequests() {
        guard let core, let projectId = detail?.project.id, let read = try? core.mergeRequests(projectId) else { return }
        if read != mergeRequests { mergeRequests = read }
    }

    /// The change history's lines, newest first, as far back as a hundred.
    static func events(of commits: [CommitInfo]) -> [ChangeEvent] {
        Array(commits.prefix(100).flatMap { $0.lines.reversed() }.prefix(100))
    }

    /// The stop for a history no one cuts (`prune`): once a run, when the project is first
    /// opened.
    func pruneOnce(_ projectId: String) {
        guard let core = core(of: projectId), pruned[projectId] == nil else { return }
        pruned[projectId] = ((try? core.request("prune", ["project": projectId])) as? [String: Any])?["pruned"] as? Int ?? 0
    }

    // MARK: - Branches (`specboard://SpecBoard/Docs/Design:DesignBranches` §2・§11)

    /// Whether what a branch did is marked on what is open: a branch, or what a merge would leave —
    /// not main (put right in one go under its lock too), nor the board.
    var showsMarks: Bool {
        guard let projectId = detail?.project.id, let open = openTrees[projectId] else { return false }
        return open != Board.id && open != groupBranches[projectId]
    }

    /// The marks drawn on what is open: none where nothing is marked (`showsMarks`).
    var shownMarks: BranchMarks { showsMarks ? branchMarks : BranchMarks() }

    /// The tree the project on screen is open in: main (nil), a branch, or the project board
    /// (`Board.id`), with the name a person and MCP call it by.
    var openTree: (id: String?, name: String) {
        if isBoardOpen { return (Board.id, Board.word) }
        if let shown = resultView { return (shown.branch, ResultView.word) }
        // A locked main put right in one go: main, to a person, in a branch of the app's own.
        if isLockedGroupOpen, let projectId = detail?.project.id { return (groupBranches[projectId], SchemaDirectory.mainWord) }
        if let branch = openBranch { return (branch.id, branch.name) }
        return (nil, SchemaDirectory.mainWord)
    }

    /// The project board open, at its root: its tree in the nav panel, its dashboard on
    /// screen. Back to main (or a branch) with `openBranch`, at that tree's root.
    func openBoard() {
        openBranch(Board.id)
        openRootOfOpenTree()
    }

    /// What is open went with the tree it was in: that tree's root instead.
    func openRootOfOpenTree() {
        guard let root = detail?.sections.first(where: { $0.parentId == nil })?.id else { return }
        open(rootPlace(root))
    }

    /// Whether the project on screen is open in its board (`specboard://SpecBoard/Docs/Design:DesignBoard`).
    var isBoardOpen: Bool {
        guard let projectId = detail?.project.id else { return false }
        return openTrees[projectId] == Board.id
    }

    /// The open tree of the project on screen as a tool is told it: a branch by its name,
    /// the board by its word, main not at all.
    var openTreeArgument: [String: Any] {
        guard let projectId = detail?.project.id, let open = openTrees[projectId] else { return [:] }
        if open == Board.id { return ["branch": Board.word] }
        if open == groupBranches[projectId] { return ["branch": Self.groupBranchName] }
        // What a merge would leave: no branch the list has, named by the window's word for it.
        if open == resultView?.branch { return ["branch": Self.resultBranchName] }
        return branches.first { $0.id == open }.map { ["branch": $0.name] } ?? [:]
    }

    /// The branch the project on screen is open in; nil for main — and for the board,
    /// which is no branch (`openTree`).
    var openBranch: BranchInfo? {
        guard let projectId = detail?.project.id, let open = openTrees[projectId] else { return nil }
        return branches.first { $0.id == open }
    }

    private static func branchKey(_ projectId: String) -> String { "branch.open.\(projectId)" }

    /// Open a branch of the project on screen — nil for main. What is open stays with the
    /// project, the next time too; the card and section on screen stay where they are,
    /// which they are in both.
    func openBranch(_ branchId: String?) {
        guard let projectId = detail?.project.id else { return }
        // What the document editors have typed goes into the tree it was typed in, and their writing ends.
        if openTrees[projectId] != (branchId ?? groupBranches[projectId]) {
            saveTyped()
            writing = nil
        }
        // Another tree opened: what a merge would leave, looked at, let go.
        if resultView != nil {
            resultView = nil
            _ = answered { try core?.closeMergeResult(projectId) }
        }
        // main, while it is put right in one go under its lock: the branch it is put right in.
        if branchId == nil, let group = groupBranches[projectId] {
            openTrees[projectId] = group
            UserDefaults.standard.removeObject(forKey: Self.branchKey(projectId))
            select(projectId)
            return
        }
        openTrees[projectId] = branchId
        UserDefaults.standard.set(branchId, forKey: Self.branchKey(projectId))
        select(projectId)
    }

    /// What the document editors have typed and not written yet (`unsaved`), written in the tree open now.
    func saveTyped() {
        let all = unsaved
        unsaved = [:]
        for save in all.values { save() }
    }

    // MARK: - main's lock (`specboard://SpecBoard/Docs/Design:DesignBranches` §8)

    /// Whether the project on screen has main locked.
    var isMainLocked: Bool {
        guard let id = detail?.project.id else { return false }
        return projects.first { $0.id == id }?.isLocked ?? false
    }

    /// main is open and locked: its contents are read here, not written.
    var isLockedMainOpen: Bool {
        isMainLocked && openBranch == nil && !isBoardOpen && resultView == nil && !isLockedGroupOpen
    }

    /// Locked or let go, from the window only.
    func setMainLock(_ on: Bool) {
        guard let core, let projectId = detail?.project.id else { return }
        do {
            _ = try ownWrite { try core.request("main_lock", ["project": projectId, "on": on]) }
            lastError = nil
            try readProjects(core)
        } catch {
            lastError = ErrorText.said(error)
        }
        select(projectId)
    }

    /// An AI's merges into the locked main let in without being approved, or held for a person
    /// again (`AppModel+AIMerge`), from the project's settings only.
    func setAIMerge(_ on: Bool) {
        guard let core, let projectId = detail?.project.id else { return }
        do {
            _ = try ownWrite { try core.request("main_ai_merge", ["project": projectId, "on": on]) }
            lastError = nil
            try readProjects(core)
        } catch {
            lastError = ErrorText.said(error)
        }
        select(projectId)
    }

    // MARK: - Requests to merge into main (`specboard://SpecBoard/Docs/Design:DesignBranches` §8)

    /// How many are open and can be approved as they are.
    var openMergeRequests: Int { mergeRequests.filter { $0.state == .open || $0.state == .stale }.count }

    /// Approved on screen: merged into main as it was tried, the boxes the branch moved
    /// along when `places` says so (the window's toggle, which starts as the request asks).
    func approveMergeRequest(_ number: Int, places: Bool) {
        historyStep { core, projectId, _ in try core.approveMergeRequest(projectId, number: number, places: places) }
    }

    /// Rejected on screen, saying why.
    func rejectMergeRequest(_ number: Int, reason: String) {
        historyStep { core, projectId, _ in
            _ = try core.request("merge_request_reject", ["project": projectId, "number": number, "reason": reason])
        }
    }

    // MARK: - The history (`specboard://SpecBoard/Docs/Design:DesignBranches` §7)

    /// The open branch as it was right after commit `seq`: everything after it undone,
    /// as a commit of its own. main is not written: a branch is made of it as it was, and the merge
    /// window opened to take it in — through a merge request while main is locked.
    func revert(to seq: Int) {
        var made: String?
        historyStep { core, projectId, branch in
            let said = try core.request("revert", ["project": projectId, "branch": branch ?? "", "to": seq]) as? [String: Any]
            if branch == nil { made = said?["branch"] as? String }
        }
        if let made { askToMerge(from: made, into: nil) }
    }

    /// One commit of the open tree taken back alone. On a branch or the board it is a commit of its own;
    /// main is not written: a branch is made of it and the merge window opened to take it in. Where a
    /// later commit changed the same places nothing is written, and the window listing them opens.
    func undo(commit seq: Int) {
        var made: String?
        var clash: UndoRefusal?
        historyStep { core, projectId, branch in
            switch try core.undoCommit(projectId, branch: branch, seq: seq) {
            case .done(let branch): made = branch
            case .clashed(let conflicts, let later): clash = UndoRefusal(seq: seq, conflicts: conflicts, later: later)
            }
        }
        if let clash { undoRefusal = clash }
        if let made { askToMerge(from: made, into: nil) }
    }

    /// Whether main is the tree open: an undo there makes a branch.
    var isMainTreeOpen: Bool {
        guard let projectId = detail?.project.id else { return false }
        return openTrees[projectId] == nil
    }

    /// Whether one commit of the open tree may be undone: where going back may be, and on the newest
    /// commit too (going back to just after it is nothing; undoing it is not).
    var mayUndoCommit: Bool { mayGoBack }

    /// Whether the open tree's history may be gone back in: main's while it is locked too (a branch
    /// is made, merged in later).
    var mayGoBack: Bool {
        !isReadOnly || (isLockedMainOpen && !isArchived && heldByMCP.isEmpty && heldElsewhere.isEmpty)
    }

    /// A name on a commit of the open branch; empty takes it off.
    func nameCommit(_ seq: Int, _ name: String) {
        historyStep { core, projectId, branch in
            _ = try core.request("name_commit", ["project": projectId, "branch": branch ?? "", "seq": seq, "name": name])
        }
    }

    /// Every commit of the open branch before `seq` let go.
    func cut(before seq: Int) {
        historyStep { core, projectId, branch in
            _ = try core.request("cut", ["project": projectId, "branch": branch ?? "", "before": seq])
        }
    }

    /// What a commit of the open branch changed.
    func commitChanges(_ seq: Int) -> [CommitChange] {
        guard let core, let projectId = detail?.project.id else { return [] }
        return (try? core.commitChanges(projectId, branch: openTrees[projectId], seq: seq)) ?? []
    }

    /// How much of the store the project on screen takes.
    func projectSize() -> ProjectSize? {
        guard let core, let projectId = detail?.project.id else { return nil }
        return try? core.projectSize(projectId)
    }

    /// How much of the history a cut before `seq` would let go: commits, and bytes.
    func cutCost(before seq: Int) -> (commits: Int, bytes: Int) {
        guard let core, let projectId = detail?.project.id else { return (0, 0) }
        return (try? core.cutCost(projectId, branch: openTrees[projectId], before: seq)) ?? (0, 0)
    }

    private func historyStep(_ body: (CoreClient, String, String?) throws -> Void) {
        guard let core, let projectId = detail?.project.id else { return }
        do {
            try ownWrite { try body(core, projectId, openTrees[projectId]) }
            lastError = nil
            try readProjects(core)
        } catch {
            lastError = ErrorText.said(error)
        }
        select(projectId)
    }

    // MARK: - Putting a branch right in one go (`specboard://SpecBoard/Docs/Design:DesignBranches` §5)

    /// The window's "まとめて直す" on the open branch, while it lasts: this Mac's.
    var group: Hold? { holds.first { !$0.byMCP && $0.client == (core?.client ?? "") } }

    /// The MCP batches holding the open branch: while there are any, it is read only here.
    var heldByMCP: [Hold] { holds.filter(\.byMCP) }

    /// Another Mac's window putting the open branch right in one go (an agent's project): read
    /// only here until it is done.
    var heldElsewhere: [Hold] { holds.filter { !$0.byMCP && $0.client != (core?.client ?? "") } }

    /// What the project holds may not be changed here: an archived project, a branch an MCP batch or
    /// another Mac holds, or a locked main (where things sit, tags and card ghosts still move).
    var isReadOnly: Bool {
        isArchived || !heldByMCP.isEmpty || !heldElsewhere.isEmpty || isLockedMainOpen || resultView != nil
    }

    /// Whether "まとめて直す" may begin on what is open: where it may be written, and on a locked
    /// main too (in a branch of the app's own, `groupBranches`) — not while one goes on.
    var canBeginGroup: Bool {
        group == nil && heldElsewhere.isEmpty
            && (!isReadOnly || (isLockedMainOpen && !isArchived && heldByMCP.isEmpty))
    }

    /// Start: what is written in the open branch until it ends is one commit, and MCP
    /// may not write there. On a locked main, it is written in a branch of the app's own the
    /// core makes, opened as main is, and merged into main when it ends.
    func beginGroup() {
        groupStep { core, projectId, branch in
            let begun = try core.request("group_begin", ["project": projectId, "branch": branch ?? ""]) as? [String: Any]
            if let group = begun?["branch"] as? String {
                groupBranches[projectId] = group
                openTrees[projectId] = group
                shared.groupMoved(projectId, from: nil, by: self)
            }
        }
    }

    /// Done: what was written stays — on a locked main, merged into it.
    func endGroup() {
        groupStep { core, projectId, branch in
            _ = try core.request("group_end", ["project": projectId, "branch": branch ?? ""])
            letGroupGo(projectId)
        }
    }

    /// Given up: the branch goes back to where it began — on a locked main, the branch of the
    /// app's own just goes.
    func abandonGroup() {
        groupStep { core, projectId, branch in
            _ = try core.request("group_abandon", ["project": projectId, "branch": branch ?? ""])
            letGroupGo(projectId)
        }
    }

    /// A locked main's group over: main open again, if its branch was — in the other windows too (`AppShared.groupMoved`).
    private func letGroupGo(_ projectId: String) {
        guard let group = groupBranches.removeValue(forKey: projectId) else { return }
        if openTrees[projectId] == group { openTrees[projectId] = nil }
        shared.groupMoved(projectId, from: group, by: self)
    }

    /// What the window calls that branch in the tools (`GROUP_BRANCH` of the core).
    static let groupBranchName = "~group"
    /// What the tools are told the merge's result shown is (`ResultView`): one a project, its own name
    /// made anew each time.
    static let resultBranchName = "~result"

    /// Whether the project on screen is open in its locked main's group branch.
    var isLockedGroupOpen: Bool {
        guard let projectId = detail?.project.id, let group = groupBranches[projectId] else { return false }
        return openTrees[projectId] == group
    }

    /// The MCP batches holding the open branch, discarded: a person's hand comes first.
    func cancelBatches() {
        groupStep { core, projectId, branch in _ = try core.request("batches_cancel", ["project": projectId, "branch": branch ?? ""]) }
    }

    private func groupStep(_ body: (CoreClient, String, String?) throws -> Void) {
        guard let core, let projectId = detail?.project.id else { return }
        // What the document editors of the project have typed goes in first, in the tree it was typed in: it ends
        // with the group (merged into main, or given up with the rest), and their writing ends with it.
        for window in shared.windows where window.detail?.project.id == projectId {
            window.saveTyped()
            window.writing = nil
        }
        do {
            try ownWrite { try body(core, projectId, openTrees[projectId]) }
            lastError = nil
        } catch {
            lastError = ErrorText.said(error)
        }
        select(projectId)
    }

    /// A branch made from main as it is now, and opened.
    func createBranch(name: String) {
        guard let core, let projectId = detail?.project.id else { return }
        do {
            try ownWrite { _ = try tool("branch_create", target: name, inTree: false) }
            lastError = nil
            guard let id = try core.branches(projectId).first(where: { $0.name == name })?.id else { return }
            openBranch(id)
        } catch {
            lastError = ErrorText.said(error)
        }
    }

    /// The branches read again, nothing else: after a write that made or deleted one beside what it
    /// wrote in the tree open (`card_action`).
    func readBranchesAgain() {
        guard let core, let projectId = detail?.project.id, let read = try? core.branches(projectId) else { return }
        branches = read
    }

    func renameBranch(_ id: String, to name: String) {
        guard let projectId = detail?.project.id, let old = branches.first(where: { $0.id == id })?.name else { return }
        do {
            try ownWrite { _ = try tool("branch_update", target: old, value: ["name": name], inTree: false) }
            lastError = nil
            select(projectId)
        } catch {
            lastError = ErrorText.said(error)
        }
    }

    /// The branch let go, with all it changed. Where it was open, main opens.
    func deleteBranch(_ id: String) {
        guard let projectId = detail?.project.id, let name = branches.first(where: { $0.id == id })?.name else { return }
        do {
            try ownWrite { _ = try tool("branch_delete", target: name, value: ["discard": true], inTree: false) }
            if openTrees[projectId] == id {
                openTrees[projectId] = nil
                UserDefaults.standard.removeObject(forKey: Self.branchKey(projectId))
            }
            lastError = nil
            select(projectId)
        } catch {
            lastError = ErrorText.said(error)
        }
    }

    /// How many cards and sections the branch changed, made or removed.
    func branchChangeCount(_ id: String) -> Int {
        guard let diff = diff(of: id) else { return 0 }
        return diff.changed.count + diff.made.count + diff.removed.count
            + diff.sectionsChanged.count + diff.sectionsMade.count + diff.sectionsRemoved.count
    }

    /// What a branch changed, and what main did since it was made (`branch_read`, its answer
    /// under `json` as every tool's to the window is).
    private func diff(of branchId: String) -> BranchDiff? {
        guard let name = branches.first(where: { $0.id == branchId })?.name,
              case .object(let answer)? = try? tool("branch_read", target: name, inTree: false),
              case .object(let read)? = answer["json"] else { return nil }
        func strings(_ key: String) -> [String] {
            guard case .array(let items)? = read[key] else { return [] }
            return items.compactMap { if case .string(let text) = $0 { text } else { nil } }
        }
        func cards(_ key: String) -> [BranchDiff.Card] {
            guard case .array(let items)? = read[key] else { return [] }
            return items.compactMap { item in
                guard case .object(let row) = item, case .string(let path)? = row["card"] else { return nil }
                var said: [String] = []
                if case .array(let lines)? = row["changes"] {
                    said = lines.compactMap { if case .string(let text) = $0 { text } else { nil } }
                }
                return BranchDiff.Card(path: path, changes: said)
            }
        }
        var diff = BranchDiff()
        diff.changed = cards("changed")
        diff.made = strings("made")
        diff.removed = strings("removed")
        diff.sectionsChanged = strings("sectionsChanged")
        diff.sectionsMade = strings("sectionsMade")
        diff.sectionsRemoved = strings("sectionsRemoved")
        diff.mainChanged = cards("mainChanged")
        diff.mainMade = strings("mainMade")
        diff.mainRemoved = strings("mainRemoved")
        diff.overlaps = strings("overlaps")
        if case .array(let rows)? = read["elsewhere"] {
            diff.elsewhere = rows.compactMap { item in
                guard case .object(let row) = item, case .string(let path)? = row["path"] else { return nil }
                guard case .array(let names)? = row["branches"] else { return (path, []) }
                return (path, names.compactMap { if case .string(let text) = $0 { text } else { nil } })
            }
        }
        return diff
    }

    /// A merge the window is to show (`MergeSheet`): from where into where, branch ids,
    /// nil for main, and whether the boxes the branch moved go too (off unless said).
    struct MergeAsk: Identifiable {
        let id = UUID()
        var source: String?
        var target: String?
        var places = false
    }

    /// Open the merge window: from the open branch into main by default.
    func askToMerge(from source: String?, into target: String?) {
        mergeAsk = MergeAsk(source: source, target: target)
    }

    /// What merging `source` into `target` would do, in the project on screen.
    func mergePreview(source: String?, target: String?, take: CoreClient.MergeTake = [:]) -> MergePreview? {
        guard let core, let projectId = detail?.project.id else { return nil }
        do {
            return try core.mergePreview(projectId, source: source, target: target, take: take)
        } catch {
            lastError = ErrorText.said(error)
            return nil
        }
    }

    /// The merge, written. Nil, with why in `lastError`, when it was refused. With `places`
    /// (the merge window's "branch で動かした位置も main に入れる"), every box the source
    /// branch moved goes in over the target's.
    /// Into main, the branch is set aside unless `keep` (the window's "branch を残す"):
    /// out of the list, and the window back on main when it was open.
    @discardableResult
    func merge(source: String?, target: String?, take: CoreClient.MergeTake, places: Bool = false,
               keep: Bool = false) -> MergeResult? {
        guard let core, let projectId = detail?.project.id else { return nil }
        do {
            let result = try ownWrite {
                try core.merge(projectId, source: source, target: target, take: take, places: places, keep: keep)
            }
            lastError = nil
            select(projectId)
            tellStillNamed(result, in: projectId)
            return result
        } catch {
            lastError = ErrorText.said(error)
            return nil
        }
    }

    /// What the open branch changed, and what main did since it was made — worked out
    /// once for what is on screen, for the dashboard and the card's details alike.
    func branchDiff() -> BranchDiff? {
        guard let open = openBranch else { return nil }
        if let kept = diffKept, kept.branch == open.id, kept.generation == dataGeneration { return kept.diff }
        guard let diff = diff(of: open.id) else {
            return nil
        }
        diffKept = (open.id, dataGeneration, diff)
        return diff
    }

    /// The tree the project opens in: the one it was last open in (`restoreBranch`) — and, where that is main while
    /// a locked main is put right in one go, the app's branch it is put right in (`followGroup`).
    func restoreTree(_ projectId: String) {
        restoreBranch(projectId)
        followGroup(projectId)
    }

    /// The branch the project opens in: the one it was last open in, if it is still there.
    func restoreBranch(_ projectId: String) {
        guard openTrees[projectId] == nil, !restored.contains(projectId) else { return }
        restored.insert(projectId)
        guard let kept = UserDefaults.standard.string(forKey: Self.branchKey(projectId)) else { return }
        if kept == Board.id
            || ((try? core(of: projectId)?.branches(projectId)) ?? []).contains(where: { $0.id == kept }) {
            openTrees[projectId] = kept
        } else {
            UserDefaults.standard.removeObject(forKey: Self.branchKey(projectId))
        }
    }
}
