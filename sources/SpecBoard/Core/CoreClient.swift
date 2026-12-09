import Foundation
import os

/// The Rust core (`sources/core`, `specboard://SpecBoard/Docs/Design:CoreApi`), opened on the projects' store: a request
/// in JSON, its answer in JSON, and notices of what changed.
///
/// The store is the core's own form (`specboard-core.db`). The store of the versions before the
/// core (`specboard.db`) is neither read nor moved.
nonisolated final class CoreClient: @unchecked Sendable {
    /// A request the core refused, said as the core says it.
    struct Refusal: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }

        /// For an answer that is not the core's JSON: the start of what it wrote is in the message.
        static func unreadable(_ reply: String) -> Refusal {
            Refusal(L10n.text(.Common.problemCoreUnreadableSaid(String(reply.prefix(200))), in: Language.current))
        }
    }

    /// The core this asks: the one this app holds over the store on this Mac, or an agent's on a
    /// host (`AgentCore`), asked the same.
    private enum Way {
        case here(Core)
        case agent(AgentCore)
    }

    /// The way to the core and what is kept of asking it: one for the app, whatever windows ask through it
    /// (`forWindow`).
    private final class Connection: @unchecked Sendable {
        let way: Way
        let kept = OSAllocatedUnfairLock<[(name: String, onMain: Bool)]?>(initialState: nil)
        let keptAnswers = OSAllocatedUnfairLock<[Answered]?>(initialState: nil)
        let held = HeldDetails()
        let workdirs = HeldWorkdirs()
        nonisolated(unsafe) var asksTogether = true

        init(_ way: Way) { self.way = way }
    }

    private let connection: Connection
    private var way: Way { connection.way }
    /// Where its projects are kept: nil for this Mac, else the host's (`RemoteHosts.Host.id`).
    let place: UUID?
    /// This Mac as the core knows the window it writes from (a hold's `client`): empty for the
    /// store this app holds, the Mac's name for an agent's, which the agent says with each request.
    let client: String
    /// Whether its store is on this Mac: the store this app holds itself, and this Mac's own agent's
    /// (`LocalAgent`) — where a folder is chosen in a panel, not typed as a host's is.
    let onThisMac: Bool
    /// The window whose requests these are (`forWindow`): what it asks on the main thread — a person's doing,
    /// read again by that window itself — carries its number, which the core tells what it wrote with
    /// (`specboard://SpecBoard/Docs/Design:CoreApi` `call`). Nil for the app's own work and for whoever holds the
    /// core itself.
    let window: Int?

    /// The store at `url` opened; a new, empty one made there when there is none. Why it cannot be is said
    /// in the screen's language.
    init(at url: URL) throws {
        setLanguage(lang: Language.current)
        connection = Connection(.here(FileManager.default.fileExists(atPath: url.path)
            ? try Core.open(place: url.path) : try Core.create(place: url.path)))
        place = nil
        client = ""
        onThisMac = true
        window = nil
    }

    /// The core of the agent on the host `place`, reached through `agent` (started, as `client`);
    /// `onThisMac` for this Mac's own agent.
    init(agent: AgentCore, place: UUID, client: String, onThisMac: Bool = false) {
        connection = Connection(.agent(agent))
        self.place = place
        self.client = client
        self.onThisMac = onThisMac
        window = nil
    }

    private init(window: Int, over core: CoreClient) {
        connection = core.connection
        place = core.place
        client = core.client
        onThisMac = core.onThisMac
        self.window = window
    }

    /// The same core as window `number` asks it: the same connection and what is held of it, its requests on the
    /// main thread named with the window's number. It neither listens, answers `app_control`, nor closes: those
    /// are the app's, on the core itself.
    func forWindow(_ number: Int) -> CoreClient { CoreClient(window: number, over: self) }

    var isAgent: Bool { place != nil }

    /// Whether this and `other` ask over the same connection (a window's and the app's, or two windows').
    func sameConnection(as other: CoreClient) -> Bool { connection === other.connection }

    /// Each request said in the app's log as it is answered: its name (`asked`), how long the answer took and
    /// how big it was — read with `log show --predicate 'subsystem == "com.m-osone.SpecBoard"'` (or `log stream`).
    static let log = Logger(subsystem: "com.m-osone.SpecBoard", category: "core")

    /// The requests asked since `keepAsked`, by name (`asked`), each with whether it was asked on the main
    /// thread: nil while none are kept. Every window's over the connection.
    private var kept: OSAllocatedUnfairLock<[(name: String, onMain: Bool)]?> { connection.kept }
    /// The answers given since `keepAsked`, by the request's name, with their size in bytes: nil while none
    /// are kept.
    private var keptAnswers: OSAllocatedUnfairLock<[Answered]?> { connection.keptAnswers }

    /// An answer as `takeAnswers` gives it: the request's name and how big the answer was.
    struct Answered: Equatable, Sendable {
        var name: String
        var bytes: Int
    }

    /// The last reading of each tree read (`readDetail`), with its hashes: what the next is asked from. One for
    /// the connection: a second window reading the same tree is answered from it.
    var held: HeldDetails { connection.held }
    /// Whether requests that need no answer of one another go to an agent together (`replies`): off only
    /// where a test reads the same one at a time.
    var asksTogether: Bool {
        get { connection.asksTogether }
        set { connection.asksTogether = newValue }
    }
    /// The last reading of each project's working directories (`workdirDetail`): what the next is asked from.
    var workdirs: HeldWorkdirs { connection.workdirs }

    /// From now on, each request's name is kept, to be taken with `takeAsked`, and each answer's size, to be
    /// taken with `takeAnswers`: what a test counts.
    func keepAsked() {
        kept.withLock { $0 = [] }
        keptAnswers.withLock { $0 = [] }
    }

    /// The names of the requests asked since `keepAsked` or the last take, in the order asked.
    func takeAsked() -> [String] {
        takeAskedWhere().map(\.name)
    }

    /// The requests asked since `keepAsked` or the last take, in the order asked, each with whether it was
    /// asked on the main thread: what a test of work kept off it looks at.
    func takeAskedWhere() -> [(name: String, onMain: Bool)] {
        kept.withLock { list in
            defer { if list != nil { list = [] } }
            return list ?? []
        }
    }

    /// The answers given since `keepAsked` or the last take, in the order given.
    func takeAnswers() -> [Answered] {
        keptAnswers.withLock { list in
            defer { if list != nil { list = [] } }
            return list ?? []
        }
    }

    /// A request as the log and `takeAsked` name it: its op, and for `tool` the tool's name after it
    /// (`tool card_read`). Nothing else of what it asks is said: a project's or a card's name stays out of the log.
    static func asked(_ op: String, tool: String?) -> String {
        guard op == "tool", let tool else { return op }
        return "tool \(tool)"
    }

    /// A request's text, and the core's answer as it wrote it. `name`: what the log says it was (`asked`).
    private func call(_ name: String, _ request: String) throws -> String {
        let onMain = Thread.isMainThread
        kept.withLock { $0?.append((name, onMain)) }
        let started = ContinuousClock.now
        let answer: String
        switch way {
        case .here(let core): answer = core.call(request: request)
        case .agent(let agent): answer = try agent.call(request)
        }
        let took = ContinuousClock.now - started
        let seconds = Double(took.components.seconds) + Double(took.components.attoseconds) / 1e18
        let place = isAgent ? "agent" : "here"
        keptAnswers.withLock { $0?.append(Answered(name: name, bytes: answer.utf8.count)) }
        Self.log.notice("\(name, privacy: .public) \(seconds, format: .fixed(precision: 3), privacy: .public)s \(answer.utf8.count, privacy: .public)B \(place, privacy: .public)")
        return answer
    }

    /// Where the Swift app kept its store: Application Support in the user's own Library
    /// (the app is not sandboxed, so the ordinary folder). The core's sits beside it.
    static func swiftStoreURL() throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        let dir = base.appendingPathComponent("SpecBoard", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("specboard.db")
    }

    /// The core's store beside the Swift app's: the same folder, its own file, named after
    /// it (`specboard.db` → `specboard-core.db`).
    static func storeURL(beside swift: URL) -> URL {
        swift.deletingLastPathComponent()
            .appendingPathComponent(swift.deletingPathExtension().lastPathComponent + "-core.db")
    }

    /// A request: `op` and its fields. Returns what the core answered (`result`), or throws
    /// its refusal (`error`). Every request carries the screen's language (`lang`) unless it names one of
    /// its own: what the core says is said in it.
    func request(_ op: String, _ fields: [String: Any] = [:]) throws -> Any {
        try Self.result(reading: reply(op, fields))
    }

    /// What the core answered (`result`) in an answer as it wrote it, or its refusal (`error`) thrown.
    nonisolated static func result(reading reply: String) throws -> Any {
        // Not the core's JSON: said as the screen says it, not as Foundation words it in the Mac's language.
        guard let answer = (try? JSONSerialization.jsonObject(with: Data(reply.utf8))) as? [String: Any] else {
            throw Refusal.unreadable(reply)
        }
        if let error = answer["error"] as? String { throw Refusal(error) }
        return answer["result"] ?? NSNull()
    }

    /// What the core answered (`result`) read as `T`, or its refusal thrown.
    /// Read in one pass: the answer's envelope and its `result` as `T` together, not read into
    /// Foundation's objects and written again first.
    nonisolated static func decoded<T: Decodable>(_ type: T.Type, reading reply: String) throws -> T {
        let envelope: Envelope<T>
        do {
            envelope = try JSONDecoder().decode(Envelope<T>.self, from: Data(reply.utf8))
        } catch DecodingError.dataCorrupted(let context) where context.codingPath.isEmpty {
            throw Refusal.unreadable(reply)
        }
        if let error = envelope.error { throw Refusal(error) }
        if let result = envelope.result { return result }
        return try JSONDecoder().decode(T.self, from: Data("null".utf8))
    }

    /// An answer of the core's: its refusal, or what it answered.
    private struct Envelope<T: Decodable>: Decodable {
        let error: String?
        let result: T?
    }

    /// A request whose answer is kept in the order the core wrote it: for what is shown as
    /// written (a document's value, a tool's answer).
    @MainActor
    func ordered(_ op: String, _ fields: [String: Any] = [:]) throws -> OJSON {
        try ordered(reading: try reply(op, fields))
    }

    /// A request's answer as the core wrote it, not yet read: asked off the main thread for what
    /// takes a while — a big project of an agent's, read as it is opened — and read
    /// on it (`ordered(reading:)`).
    nonisolated func reply(_ op: String, _ fields: [String: Any] = [:]) throws -> String {
        try call(Self.asked(op, tool: fields["name"] as? String), body(op, fields))
    }

    /// A request's text: its op and fields, with the screen's language unless it names one of its own (an
    /// export's words keep theirs), and the window's number when the window asks it on the main thread
    /// (`window`).
    private nonisolated func body(_ op: String, _ fields: [String: Any]) throws -> String {
        var body = fields
        body["op"] = op
        if body["lang"] == nil { body["lang"] = Language.current }
        if body["window"] == nil, let window, Thread.isMainThread { body["window"] = window }
        // A number JSON cannot hold (infinite, not a number) refused, not left to end the app as it is written.
        guard JSONSerialization.isValidJSONObject(body) else {
            throw Refusal(L10n.text(.Properties.inputJsonProblem, in: Language.current))
        }
        return String(decoding: try JSONSerialization.data(withJSONObject: body), as: UTF8.self)
    }

    /// Requests that need no answer of one another, asked together: their answers as the core wrote them, in
    /// the order asked. An agent is sent them all before any answer is waited for (`AgentCore.callMany`): one
    /// wait on the way, not one each. This Mac's core answers each as it is asked, as there is no way to wait on.
    nonisolated func replies(_ asks: [(op: String, fields: [String: Any])]) throws -> [String] {
        guard case .agent(let agent) = way, asksTogether, asks.count > 1 else {
            return try asks.map { try reply($0.op, $0.fields) }
        }
        let named = try asks.map { (name: Self.asked($0.op, tool: $0.fields["name"] as? String), text: try body($0.op, $0.fields)) }
        let onMain = Thread.isMainThread
        kept.withLock { $0?.append(contentsOf: named.map { ($0.name, onMain) }) }
        let started = ContinuousClock.now
        let answers = try agent.callMany(named.map(\.text))
        let seconds = Self.seconds(since: started)
        for (ask, answer) in zip(named, answers) {
            keptAnswers.withLock { $0?.append(Answered(name: ask.name, bytes: answer.utf8.count)) }
            Self.log.notice("\(ask.name, privacy: .public) \(seconds, format: .fixed(precision: 3), privacy: .public)s \(answer.utf8.count, privacy: .public)B agent, \(named.count, privacy: .public) together")
        }
        return answers
    }

    /// A round of requests that need no answer of one another (`Round`).
    nonisolated func round() -> Round { Round(self) }

    /// What one request reads, asked alone.
    nonisolated func asked<Value>(_ ask: Ask<Value>) throws -> Value {
        guard let op = ask.op else { return try ask.read("") }
        return try ask.read(reply(op, ask.fields))
    }

    /// Whether the requests of a round go together (`replies`): to an agent, unless a test reads them one at a time.
    fileprivate nonisolated var sendsTogether: Bool {
        guard case .agent = way else { return false }
        return asksTogether
    }

    /// An answer as the core wrote it (`reply`), read in the order written: its result, or its refusal
    /// thrown.
    @MainActor
    func ordered(reading reply: String) throws -> OJSON {
        guard case .object(let answer)? = OJSON.parse(reply) else {
            throw Refusal.unreadable(reply)
        }
        if case .string(let error)? = answer["error"] { throw Refusal(error) }
        return answer["result"] ?? .null
    }

    /// A request whose fields go as they were written, in their order, and whose answer
    /// comes back the same: for what is handed on as it came (an MCP message — its
    /// arguments' order is the caller's).
    func ordered(_ op: String, _ fields: OrderedObject) throws -> OJSON {
        var body = OrderedObject([("op", .string(op))])
        for (key, value) in fields.entries { body[key] = value }
        body["lang"] = .string(Language.current)
        if fields["window"] == nil, let window, Thread.isMainThread { body["window"] = .number(Double(window)) }
        var tool: String?
        if case .string(let name)? = fields["name"] { tool = name }
        let reply = try call(Self.asked(op, tool: tool), OJSON.object(body).compact())
        guard case .object(let answer)? = OJSON.parse(reply) else {
            throw Refusal.unreadable(reply)
        }
        if case .string(let error)? = answer["error"] { throw Refusal(error) }
        return answer["result"] ?? .null
    }

    /// What answers `app_control` — the window read and moved, for MCP —, draws a map for
    /// `as: picture`, and asks a person whether MCP may do what it asked to, handed to the core: given
    /// the call's arguments and who made it (both JSON), it answers in JSON (`specboard_core::App`).
    /// Called on the thread the MCP request is answered on. The app's, on the core itself: a window's does nothing.
    func answerAppControl(_ answer: CoreApp) {
        guard window == nil else { return }
        switch way {
        case .here(let core):
            core.setApp(app: answer)
        case .agent(let agent):
            // Handed back by the agent for a window of this app's: answered off its reading
            // thread (the answer waits on main), and said back.
            agent.onApp = { [weak agent] id, arguments, caller, window in
                DispatchQueue.global(qos: .userInitiated).async {
                    let said = (answer as? WindowedApp)?.appControl(arguments: arguments, caller: caller, window: window)
                        ?? answer.appControl(arguments: arguments, caller: caller)
                    agent?.answerApp(id, said)
                }
            }
            // A map drawn for `as: picture`, off the reading thread as well (it is drawn on main).
            agent.onPicture = { [weak agent] id, request in
                DispatchQueue.global(qos: .userInitiated).async {
                    agent?.answerPicture(id, answer.picture(request: request))
                }
            }
            // Asked on every Mac connected to the agent: taken away here when answered on another.
            let host = place?.uuidString ?? ""
            agent.onAsk = { [weak agent] id, request in
                DispatchQueue.global(qos: .userInitiated).async {
                    agent?.answerAsk(id, AskCenter.ask(request, tag: "\(host):\(id)"))
                }
            }
            agent.onAsked = { id in
                Task { @MainActor in AskCenter.shared.withdraw(tag: "\(host):\(id)") }
            }
        }
    }

    /// What this app's windows show of the agent's projects, told to it (`AgentCore.tellWindows`);
    /// nothing for this Mac's core.
    func tellWindows(_ windows: [[String: Any]]) {
        if case .agent(let agent) = way { agent.tellWindows(windows) }
    }

    /// A request whose answer is read as `T`.
    func request<T: Decodable>(_ type: T.Type, _ op: String, _ fields: [String: Any] = [:]) throws -> T {
        try Self.decoded(T.self, reading: reply(op, fields))
    }

    /// Told, as each write commits, which tree of which project changed
    /// (`{"op": "changed", "project", "branch", "rev"}`): this Mac's, on the thread the write ran on;
    /// an agent's, on the thread its lines are read on, all but what this app's own requests
    /// changed (it reads those again itself, as it does what it writes on the main thread here).
    func listen(_ heard: @escaping @Sendable (String) -> Void) {
        let agent = isAgent
        listenAll { notice, own in
            if !(agent && own) { heard(notice) }
        }
    }

    /// Told every change, each with whether this app's own request made it: this Mac's core's every one (only
    /// this app holds it), an agent's as it says (`own`). The app hands them on to its windows (`AppShared`); a
    /// window's core does not listen.
    func listenAll(_ heard: @escaping @Sendable (String, Bool) -> Void) {
        guard window == nil else { return }
        switch way {
        case .here(let core):
            core.listen(listener: Listener { heard($0, true) })
        case .agent(let agent):
            agent.onChanged = { notice, own in heard(notice, own) }
        }
    }

    /// The core closed. The app's, on the core itself: a window's does nothing.
    func close() {
        guard window == nil else { return }
        switch way {
        case .here(let core): core.close()
        case .agent(let agent): agent.stop()
        }
    }

    private final class Listener: CoreListener, @unchecked Sendable {
        let heard: @Sendable (String) -> Void
        init(_ heard: @escaping @Sendable (String) -> Void) { self.heard = heard }
        func changed(notice: String) { heard(notice) }
    }
}

/// What answers `app_control` for the window an agent names: given the window's number with the call
/// (`AgentCore.onApp`).
protocol WindowedApp: CoreApp {
    nonisolated func appControl(arguments: String, caller: String, window: Int?) -> String
}

/// What one request reads: its op and fields, and how its answer is read (`CoreClient.asked`, `Round`). With
/// no op, there is nothing to ask: the value is known (`known`).
nonisolated struct Ask<Value>: @unchecked Sendable {
    var op: String?
    var fields: [String: Any] = [:]
    var read: (String) throws -> Value

    init(_ op: String, _ fields: [String: Any], read: @escaping (String) throws -> Value) {
        self.op = op
        self.fields = fields
        self.read = read
    }

    private init(known value: Value) {
        op = nil
        read = { _ in value }
    }

    static func known(_ value: Value) -> Ask { Ask(known: value) }

    /// A request whose answer is read as `Row`, and made into the value.
    static func decoded<Row: Decodable>(_ op: String, _ fields: [String: Any], as row: Row.Type,
                                        _ make: @escaping (Row) throws -> Value) -> Ask {
        Ask(op, fields) { try make(CoreClient.decoded(Row.self, reading: $0)) }
    }
}

/// Requests that need no answer of one another, asked as one round: an agent is sent them all before any
/// answer is waited for (`send`), one wait on the way for them all. This Mac's core is asked each as its
/// value is read, in that order — there is no way to wait on, and what it is asked stays as it was asked one
/// at a time.
nonisolated final class Round: @unchecked Sendable {
    private let core: CoreClient
    private var asks: [(op: String, fields: [String: Any])] = []
    private var replies: [String]?

    fileprivate init(_ core: CoreClient) { self.core = core }

    /// `ask` put in the round: its value, read once the round is sent.
    func add<Value>(_ ask: Ask<Value>) -> Asked<Value> {
        guard let op = ask.op else { return Asked(round: self, index: nil, read: ask.read) }
        asks.append((op, ask.fields))
        return Asked(round: self, index: asks.count - 1, read: ask.read)
    }

    /// The round sent to an agent, its answers waited for together; nothing yet for this Mac's core.
    func send() throws {
        guard core.sendsTogether, asks.count > 1 else { return }
        replies = try core.replies(asks)
    }

    fileprivate func reply(_ index: Int) throws -> String {
        if let replies { return replies[index] }
        return try core.reply(asks[index].op, asks[index].fields)
    }
}

/// One request's value in a round (`Round.add`).
nonisolated struct Asked<Value> {
    fileprivate let round: Round
    fileprivate let index: Int?
    fileprivate let read: (String) throws -> Value

    func value() throws -> Value {
        try read(index.map { try round.reply($0) } ?? "")
    }
}
