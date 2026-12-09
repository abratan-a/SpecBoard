import AppKit
import Foundation
import Observation

/// What the app holds once, whatever windows it has open (`specboard://SpecBoard/Docs/Design:Overview` §13
/// 「アプリが持つ物とウィンドウが持つ物」): the core on this Mac's store, the agents' connections and their names,
/// what comes from the cores — handed on to the windows —, the work done once a run, what a project has one of,
/// and the windows themselves with their numbers. A window (`AppModel`) holds only what it looks at, and asks
/// through the cores held here: what it asks on the main thread carries its number (`CoreClient.forWindow`),
/// which the core tells what it wrote with, so that the notice is handed to every window but the one that wrote.
@Observable
final class AppShared {
    /// The running app's: what every window of it shares (`ContentView`). A test's window makes one of its own
    /// unless it is given another window's (`CoreFixture.window(beside:)`).
    static let app = AppShared()

    // MARK: - The cores

    /// The core opened on this Mac's store: once a run, by the first window to start (`openStore`).
    @ObservationIgnored private(set) var localCore: CoreClient?
    /// The cores of the agents connected, by host (`RemoteHosts`).
    @ObservationIgnored private(set) var agentCores: [UUID: CoreClient] = [:]
    /// The agents connected, by host: their names, or their hosts as they are reached (`user@host`) when they
    /// have none (`RemoteHosts.Host.displayName`).
    var agentNames: [UUID: String] = [:]
    /// The place of this Mac's own agent while it is connected (`RemoteHosts.local`): its projects are this
    /// Mac's, listed and named as such.
    var localAgentPlace: UUID?
    /// The agents whose holds of this Mac's were let go of this run (a connection lost and back is the same
    /// run, a group begun in it still this Mac's).
    @ObservationIgnored private var released: Set<UUID> = []
    /// What each agent was told of the windows last.
    @ObservationIgnored private var reported: [UUID: String] = [:]
    /// Whether the app is in front, as AppKit says it (`begin`): only then is a window of it in front.
    @ObservationIgnored var isFront: () -> Bool = { true }
    /// The hosts whose agents keep projects, and the ways to them: one list for the app, made when it is first
    /// asked for (a test's app reaches none).
    @ObservationIgnored private(set) lazy var hosts = RemoteHosts()
    @ObservationIgnored private var begun = false
    @ObservationIgnored private var languageWatch: NSObjectProtocol?

    // MARK: - What a project has one of

    /// The branch a locked main is put right in one go in, by the project (`AppModel.beginGroup`): the core's,
    /// named only by the windows, which open it in main's place while the group lasts. Not kept: when the app
    /// opens, the core merges one left.
    var groupBranches: [String: String] = [:]
    /// How many commits the stop let go when each project was first opened this run (`AppModel.pruneOnce`).
    var pruned: [String: Int] = [:]
    /// The window showing each project's merge result (`AppModel.ResultView`), by its number: the core keeps one
    /// a project, so another window opening it takes it from this one.
    @ObservationIgnored private var resultShownIn: [String: Int] = [:]

    // MARK: - The windows

    private struct Shown {
        let number: Int
        weak var model: AppModel?
    }
    @ObservationIgnored private var shown: [Shown] = []
    @ObservationIgnored private var nextNumber = 1
    /// The windows' numbers, the one that came to the front last first.
    @ObservationIgnored private var forward: [Int] = []
    /// A link that came before any window was ready (`openLink`), opened by the first that is.
    @ObservationIgnored private var pendingLink: URL?

    // MARK: - Starting

    /// The store opened, once a run — the first window to start opens it, the others use it: the notices of
    /// what it writes heard and handed to the windows, and what this Mac's windows held when the app last
    /// closed let go (already one commit).
    func openStore(at databaseURL: URL?) throws -> CoreClient {
        if let localCore { return localCore }
        // The core's store, beside where the Swift app kept its own; a new one when there is none.
        let swift = try databaseURL ?? CoreClient.swiftStoreURL()
        let core = try CoreClient(at: CoreClient.storeURL(beside: swift))
        localCore = core
        core.listenAll { [weak self] notice, _ in self?.told(notice, own: true, from: nil) }
        _ = try core.request("release_screen_holds")
        // How a line is drawn is its kind's definition's now: the colours and dashes this Mac kept for the
        // lines before are let go of.
        UserDefaults.standard.removeObject(forKey: "graph.edgeStyles")
        // What the cores said is said in the screen's language: read again when it changes.
        languageWatch = NotificationCenter.default.addObserver(forName: Language.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.languageChanged() }
        }
        return core
    }

    /// What the app starts once a run, after its first window has: the agents' connections kept up, new
    /// versions looked for, and what the relays kept forgotten.
    func begin(updater: Updater) {
        guard !begun else { return }
        begun = true
        MCPAccess.forgetRelaySettings()
        isFront = { NSApp.isActive }
        hosts.onCoreConnected = { [weak self] in self?.agentConnected($0, at: $1) }
        hosts.onCoreGone = { [weak self] in self?.agentGone($0, said: $1) }
        hosts.onRenamed = { [weak self] in self?.agentRenamed($0, to: $1) }
        hosts.start()
        updater.start()
    }

    /// Every core: this Mac's and the agents'.
    var cores: [CoreClient] { [localCore].compactMap { $0 } + Array(agentCores.values) }

    /// The screen's language changed: what was held of each tree let go (nothing is put on words of the
    /// language before), and each window reads what it shows again.
    private func languageChanged() {
        for core in cores {
            core.held.clear()
            core.workdirs.clear()
        }
        for model in windows { model.languageChanged() }
    }

    // MARK: - What the cores tell

    /// A core's notice, on whatever thread it came on, handed to the windows on the main thread — but not to
    /// the window whose own request made it (`own`: this app's request, and the notice names the window's
    /// number), which reads again itself.
    nonisolated func told(_ notice: String, own: Bool, from place: UUID?) {
        let writer = own ? Self.window(of: notice) : nil
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.hand(notice, from: place, skipping: writer) }
        }
    }

    /// The window a notice names (`changed`'s `window`).
    nonisolated static func window(of notice: String) -> Int? {
        guard notice.contains("\"window\""),
              let told = try? JSONSerialization.jsonObject(with: Data(notice.utf8)) as? [String: Any] else { return nil }
        return told["window"] as? Int
    }

    private func hand(_ notice: String, from place: UUID?, skipping writer: Int?) {
        for model in windows where model.number != writer { model.heard(notice, from: place) }
    }

    // MARK: - The agents

    /// An agent connected (`RemoteHosts`): what it tells heard, `app_control` answered for its windows, what
    /// this Mac held there when the app last closed let go once a run, and in every window its projects listed
    /// and the project awaited opened.
    func agentConnected(_ core: CoreClient, at name: String) {
        guard let place = core.place else { return }
        if let before = agentCores[place], !before.sameConnection(as: core) { before.close() }
        agentCores[place] = core
        // This Mac's own agent is this Mac, wherever a place is named.
        agentNames[place] = core.onThisMac ? L10n[.Common.wordThisMac] : name
        if core.onThisMac { localAgentPlace = place }
        core.listenAll { [weak self] notice, own in self?.told(notice, own: own, from: place) }
        core.answerAppControl(AppControl(shared: self, place: place, core: core))
        reported[place] = nil
        var failure: Error?
        do {
            if released.insert(place).inserted { _ = try core.request("release_screen_holds") }
        } catch {
            failure = error
        }
        for model in windows { model.agentArrived(place, failure: failure) }
        // While this Mac's own agent is on, this Mac's projects are kept there.
        if core.onThisMac { settleThisMac() }
        for model in windows { model.openAwaited(at: place) }
        reportWindows()
    }

    /// An agent gone — its connection lost, or let go: its projects out of every window, and the project open
    /// from it closed there, to be opened again when it is back.
    func agentGone(_ place: UUID, said: String) {
        guard agentCores.removeValue(forKey: place) != nil else { return }
        let wasLocal = localAgentPlace == place
        if wasLocal { localAgentPlace = nil }
        agentNames[place] = nil
        reported[place] = nil
        for model in windows { model.agentLeft(place, said: said, localAgent: wasLocal) }
    }

    /// An agent given another name here: what the lists, the moves and the notices call it from now on, while
    /// it is connected.
    func agentRenamed(_ place: UUID, to name: String) {
        guard agentNames[place] != nil else { return }
        agentNames[place] = name
    }

    /// This Mac's projects still in the store this app holds, moved to this Mac's own agent: the app's work,
    /// done once whatever windows are open, and told to every window. How many were moved.
    @discardableResult
    func settleThisMac() -> Int {
        // With every window closed, the app keeps running and its agents connected: a window of no number, shown
        // nowhere, does it.
        let model = windows.first ?? AppModel(shared: self)
        return model.asTheApp { model.settleThisMac() }
    }

    // MARK: - The windows

    /// A window opened: its number, the next not given yet this run (one closed is not given again, so a
    /// number read before never names another window).
    func add(_ model: AppModel) -> Int {
        let number = nextNumber
        nextNumber += 1
        shown.append(Shown(number: number, model: model))
        return number
    }

    /// A window closed and shown again on the same model (SwiftUI may bring a closed window back): told and named
    /// again, by the number it had.
    func shownAgain(_ model: AppModel) {
        guard model.number > 0, !shown.contains(where: { $0.model === model }) else { return }
        shown.append(Shown(number: model.number, model: model))
        reportWindows()
        // What it was not told while it was closed: read again.
        if let id = model.detail?.project.id { model.showLater(id, holds: false) }
    }

    /// A window closed: told nothing more, and named no more.
    func remove(_ model: AppModel) {
        shown.removeAll { $0.model == nil || $0.model === model }
        forward.removeAll { $0 == model.number }
        reportWindows()
    }

    /// The windows open, in the order they were opened.
    var windows: [AppModel] { shown.compactMap(\.model) }

    func window(numbered number: Int) -> AppModel? { shown.first { $0.number == number }?.model }

    /// A window come to the front (its `NSWindow` made key): first of `frontWindows`.
    func cameForward(_ model: AppModel) {
        // One not started yet has no number: it says so again as it starts (`AppModel.start`).
        guard model.number > 0 else { return }
        forward.removeAll { $0 == model.number }
        forward.insert(model.number, at: 0)
        reportWindows()
    }

    /// The windows, the one that came to the front last first; those that never did after, in the order opened.
    var frontWindows: [AppModel] {
        let all = windows
        let came = forward.compactMap { number in all.first { $0.number == number } }
        return came + all.filter { model in !came.contains { $0 === model } }
    }

    /// What each agent's MCP can aim `app_control` at, told to it when it changes: the windows that show its
    /// projects, the one in front first, each by its number — in front only the first window of all, and only
    /// while the app is. Nothing while this app takes no `app_control` from the agents
    /// (`AppControl.takesFromAgents`).
    func reportWindows() {
        let ordered = frontWindows
        let front = isFront() ? ordered.first : nil
        for (place, core) in agentCores {
            var windows: [[String: Any]] = []
            if AppControl.takesFromAgents {
                windows = ordered.compactMap { $0.shownToAgent(at: place, front: $0 === front) }
            }
            let said = (try? JSONSerialization.data(withJSONObject: windows, options: [.sortedKeys]))
                .map { String(decoding: $0, as: UTF8.self) } ?? ""
            guard reported[place] != said else { continue }
            reported[place] = said
            core.tellWindows(windows)
        }
    }

    // MARK: - app_control

    /// `app_control` handed back by the agent at `place` (nil: this Mac's core) for the window numbered
    /// `window` (nil: the one the call names, or the one in front), answered there.
    func appControl(at place: UUID?, arguments: String, caller: String, window: Int?) -> String {
        AppControl(shared: self, place: place, core: place.flatMap { agentCores[$0] } ?? localCore)
            .appControl(arguments: arguments, caller: caller, window: window)
    }

    // MARK: - Links

    /// A `specboard://` link: opened in the window that shows its project — the one in front of those that do —
    /// brought to the front; else in the window in front. One that comes before any window is ready is opened
    /// by the first that is.
    func openLink(_ url: URL) {
        let ready = frontWindows.filter(\.isReady)
        guard let front = ready.first else {
            pendingLink = url
            return
        }
        let project = AppLink(url).flatMap { front.project(named: $0.project) }
        let target = project.flatMap { project in ready.first { $0.detail?.project.id == project.id } } ?? front
        target.openLink(url)
        cameForward(target)
        target.nsWindow?.makeKeyAndOrderFront(nil)
    }

    /// The link that came before any window was ready, taken.
    func takePendingLink() -> URL? {
        defer { pendingLink = nil }
        return pendingLink
    }

    /// A link a window could not open yet, held for the first that is ready.
    func hold(_ url: URL) { pendingLink = url }

    // MARK: - A locked main put right in one go

    /// A locked main's group begun or ended in `model` (`AppModel.beginGroup`, `letGroupGo`): every other window
    /// that has main open opens the group's branch in its place, and one that had the group's branch `ended` open
    /// opens main again — at once, before the notices read them again, so that what they do next is done in the
    /// tree that is there.
    func groupMoved(_ project: String, from ended: String?, by model: AppModel) {
        for other in windows where other !== model {
            if let ended, other.openTrees[project] == ended { other.openTrees[project] = nil }
            other.followGroup(project)
        }
    }

    // MARK: - Merge results

    /// `model` has opened `project`'s merge result: the window that showed the one before goes back to the tree it
    /// had open (the core let go of that branch as it made this one). Told once the core has made it: one that
    /// could not be leaves the other window as it was.
    func resultOpened(_ project: String, in model: AppModel) {
        if let number = resultShownIn[project], number != model.number, let other = window(numbered: number) {
            other.resultTakenAway(project)
        }
        resultShownIn[project] = model.number
    }
}
