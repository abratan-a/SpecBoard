import CoreGraphics
import Foundation

extension AppModel {
    // MARK: - ⌘Z (`specboard://SpecBoard/Docs/Features/Change:History`「⌘Z で戻し」)

    /// The newest commit's number in the tree open of `projectId`.
    func newestCommit(_ projectId: String) -> Int? {
        try? core?.commits(projectId, branch: openTrees[projectId], limit: 1).first?.seq
    }

    /// The newest commit of the tree open made since `before` by the window's side, for ⌘Z: none when only another
    /// hand (MCP) wrote meanwhile — its commit is not the window's to take back.
    func madeHere(_ projectId: String, since before: Int) -> Int? {
        let commits = (try? core?.commits(projectId, branch: openTrees[projectId], limit: 20)) ?? []
        return commits.first { $0.seq > before && $0.authorKind == Self.screenSide }?.seq
    }

    /// What a commit the window made says it was made by (`CommitInfo.authorKind`).
    static let screenSide = "screen"

    /// `body` written through `ownWrite`, and the commit it made put on ⌘Z as `write` does: for the
    /// window's writes that do not go through `write` (a card, a field or a section made, a node's rows).
    func undoable<T>(_ body: () throws -> T) throws -> T {
        let projectId = detail?.project.id
        let before = undoManager == nil ? nil : projectId.flatMap { newestCommit($0) }
        let result = try ownWrite(body)
        if let projectId, let before, let made = madeHere(projectId, since: before) {
            canTakeBack(made, projectId)
        }
        return result
    }

    /// Commit `seq` put on the undo (or, while an undo runs, the redo) to be taken back — in the tree it
    /// was written in alone: another tree open, it is not.
    func canTakeBack(_ seq: Int, _ projectId: String) {
        let tree = openTrees[projectId]
        undoManager?.registerUndo(withTarget: self) { model in
            model.takeBack(seq, projectId, tree)
        }
    }

    /// Commit `seq` taken back where it is, by a commit of its own; where a later commit changed the same
    /// place, nothing is written and the window listing them opens (as the history's undo).
    func takeBack(_ seq: Int, _ projectId: String, _ tree: String?) {
        guard let core, detail?.project.id == projectId, openTrees[projectId] == tree else { return }
        let before = newestCommit(projectId)
        do {
            switch try ownWrite({ try core.undoCommit(projectId, branch: tree, seq: seq, inPlace: true) }) {
            case .done:
                lastError = nil
                if let before, let made = madeHere(projectId, since: before) { canTakeBack(made, projectId) }
                readWritten(projectId, then: nil)
            case .clashed(let conflicts, let later):
                undoRefusal = UndoRefusal(seq: seq, conflicts: conflicts, later: later)
            }
        } catch {
            lastError = ErrorText.said(error)
        }
    }

    /// Project-level edits name their target, because the project screen exists to work on
    /// the ones that are *not* open. `write(_:)` (AppModel.swift) assumes the open project, which is
    /// right for schemas and fields and wrong for this.
    func writeProject(_ projectId: String, _ body: (CoreClient) throws -> Void) {
        guard let core = core(of: projectId) else { return }
        do {
            try ownWrite { try body(core) }
            lastError = nil
            try readProjects(core)
            if detail?.project.id == projectId { select(projectId) }
        } catch {
            lastError = ErrorText.said(error)
        }
    }

    /// The window's own write: what the core tells of it is not heard again (the writer
    /// reads the project itself). Runs on main, where the core tells it; said in the status bar.
    func ownWrite<T>(_ body: () throws -> T) rethrows -> T {
        try working(.writing) {
            settle()
            return try body()
        }
    }

    /// What `body` answers; nil when it is refused, and why said in the window (`lastError`) rather
    /// than shown as though nothing were there.
    @discardableResult
    func answered<T>(_ body: () throws -> T) -> T? {
        do {
            return try body()
        } catch {
            lastError = ErrorText.said(error)
            return nil
        }
    }

    /// A tool run as the window (`tool`), on the project on screen — in the tree open, for
    /// the tools that work in one.
    @discardableResult
    func tool(_ name: String, target: Any? = nil, value: [String: Any]? = nil,
                      _ more: [String: Any] = [:], inTree: Bool = true) throws -> OJSON {
        guard let core, let projectId = detail?.project.id else { throw CoreClient.Refusal(L10n[.Common.problemNoProject]) }
        var arguments = more
        arguments["project"] = projectId
        if inTree { arguments.merge(openTreeArgument) { given, _ in given } }
        if let target { arguments["target"] = target }
        if let value { arguments["value"] = value }
        return try core.ordered("tool", ["name": name, "arguments": arguments])
    }

    /// Boxes put as they are, in the tree open (`places`): not in the history.
    func place(_ boxes: [[String: Any]]) throws {
        guard let core, let projectId = detail?.project.id else { return }
        _ = try core.request("places", ["project": projectId, "branch": openTrees[projectId] ?? "", "boxes": boxes])
    }

    /// A card as the tools name it: in full, from its tree's root.
    func cardPath(_ id: String) throws -> String {
        guard let detail, let card = schema(id) else { throw CoreClient.Refusal(L10n[.Model.errorNoCard]) }
        return detail.directory.full(card)
    }

    /// A field as the tools name it: its card's path and the names down to it.
    func fieldPath(_ id: String) throws -> String {
        guard let detail, let found = fieldLocation(id) else { throw CoreClient.Refusal(L10n[.Model.errorNoField]) }
        return detail.directory.full(found.schema, found.path)
    }

    /// A section as the tools name it.
    func sectionPath(_ id: String) throws -> String {
        guard let detail, detail.sections.contains(where: { $0.id == id }) else { throw CoreClient.Refusal(L10n[.Model.errorNoSection]) }
        return detail.directory.full(section: id)
    }

    /// Opens what it creates: a person who just made a project is about to fill it in.
    /// (The MCP tool deliberately does not — an agent creating one in the background
    /// is a different situation.) Made where `place` says: this Mac (nil), or an agent.
    func createProject(name: String, description: String = "", in place: UUID? = nil) {
        guard let core = core(at: place ?? thisMacPlace) else { return }
        do {
            let before = Set(projects.map(\.id))
            _ = try ownWrite {
                try core.request("tool", ["name": "project_create",
                                          "arguments": ["project": name, "value": ["description": description]]])
            }
            lastError = nil
            try readProjects(core)
            guard let id = projects.first(where: { !before.contains($0.id) })?.id else { return }
            selectedSchemaId = nil
            selectedFieldId = nil
            select(id)
        } catch {
            lastError = ErrorText.said(error)
        }
    }
}
