import CoreGraphics
import Foundation

extension AppModel {
    // MARK: - Project files and the archive (`specboard://SpecBoard/Docs/Design:Overview` §10)

    /// Whether the project on screen is archived: read, never written.
    var isArchived: Bool {
        guard let id = detail?.project.id else { return false }
        return projects.first { $0.id == id }?.isArchived ?? false
    }

    /// The project as a file, to be put somewhere.
    func projectFile(_ projectId: String) -> String? {
        guard let core = core(of: projectId) else { return nil }
        do {
            let text = try (core.request("project_file", ["project": projectId]) as? [String: Any])?["text"] as? String ?? ""
            lastError = nil
            return text
        } catch {
            lastError = ErrorText.said(error)
            return nil
        }
    }

    /// A project file read in, and opened. `copy`: beside everything as a project of its
    /// own. Otherwise in place of the project with its id — which goes to the archive
    /// first, whole, so nothing that was here is lost; this Mac's settings for it
    /// (the export root, the access keys) stay. Read into this Mac's projects.
    func readProjectFile(_ text: String, copy: Bool) {
        guard let into = core(at: thisMacPlace) else { return }
        do {
            guard let found = peekProjectFile(text) else {
                throw CoreClient.Refusal(L10n[.Model.errorNotProjectFile])
            }
            // In place of the project with its id: where that one is kept, of this Mac's stores.
            let there = projects.first { $0.id == found.id && isThisMac($0.place) }
            let core = copy ? into : there.flatMap { self.core(at: $0.place) } ?? into
            let id: String
            if copy {
                let names = Set(projects.filter { isThisMac($0.place) }.map(\.name))
                var name = found.name, n = 2
                if names.contains(name) { name = L10n[.Model.importName(found.name)] }
                while names.contains(name) { name = L10n[.Model.importNameNumbered(found.name, n)]; n += 1 }
                let read = try ownWrite {
                    try core.request("project_file_read", ["text": text, "landing": "copy", "name": name])
                }
                id = (read as? [String: Any])?["project"] as? String ?? found.id
            } else {
                // What was here goes to the archive first, whole, so nothing is lost.
                let archiveFirst = there.map { !$0.isArchived } ?? false
                let read = try ownWrite {
                    try core.request("project_file_read", ["text": text, "landing": "replace", "archiveFirst": archiveFirst])
                }
                id = (read as? [String: Any])?["project"] as? String ?? found.id
            }
            lastError = nil
            try readProjects(core)
            selectedSchemaId = nil
            selectedFieldId = nil
            if detail?.project.id == id { refresh(id) } else { select(id) }
        } catch {
            lastError = ErrorText.said(error)
        }
    }

    /// The project a file holds, its id and name, as the core reads it (`project_file_peek`); nil
    /// for what is no project file.
    func peekProjectFile(_ text: String) -> (id: String, name: String)? {
        guard let read = (try? core(at: thisMacPlace)?.request("project_file_peek", ["text": text])) as? [String: Any],
              let id = read["id"] as? String, let name = read["name"] as? String else { return nil }
        return (id, name)
    }

    /// Whether a project with the file's id is on this Mac already — reading it in would
    /// then mean choosing between replacing it and keeping both.
    func projectExists(_ projectId: String) -> Bool { projects.contains { $0.id == projectId && isThisMac($0.place) } }

    func archiveProject(_ projectId: String) {
        editProjects(projectId) { _ = try $0.request("project_archive", ["project": projectId]) }
    }

    func restoreProject(_ projectId: String) {
        editProjects(projectId) { _ = try $0.request("project_restore", ["project": projectId]) }
    }

    func setPublic(_ projectId: String, _ isPublic: Bool) {
        guard let core = core(of: projectId) else { return }
        do {
            _ = try ownWrite { try core.request("project_public_set", ["project": projectId, "on": isPublic]) }
            try readPublic(core)
            lastError = nil
        } catch {
            lastError = ErrorText.said(error)
        }
    }

    /// A change to the project `projectId` itself, and the list read again.
    private func editProjects(_ projectId: String, _ body: (CoreClient) throws -> Void) {
        guard let core = core(of: projectId) else { return }
        do {
            try ownWrite { try body(core) }
            lastError = nil
            try readProjects(core)
            if let id = detail?.project.id { refresh(id) }
        } catch {
            lastError = ErrorText.said(error)
        }
    }

    func renameProject(_ projectId: String, to name: String) {
        writeProject(projectId) { _ = try $0.request("project_rename", ["project": projectId, "name": name]) }
    }

    func updateProjectDescription(_ projectId: String, _ text: String) {
        writeProject(projectId) {
            _ = try $0.request("tool", ["name": "project_update",
                                        "arguments": ["project": projectId, "value": ["description": text]]])
        }
    }

    /// The language the project's exports say their own words in: one for everyone who writes it out.
    func updateExportLanguage(_ projectId: String, _ code: String) {
        writeProject(projectId) {
            _ = try $0.request("tool", ["name": "project_update",
                                        "arguments": ["project": projectId, "value": ["exportLanguage": code]]])
        }
    }

    /// The project's slug changed: what each export kept in its default folder goes with it.
    func updateProjectSlug(_ projectId: String, _ slug: String) {
        writeProject(projectId) {
            _ = try $0.request("tool", ["name": "project_update",
                                        "arguments": ["project": projectId, "value": ["slug": slug]]])
        }
    }

    /// The project moved whole to `place` — this Mac (nil), or a connected agent: everything it has,
    /// its history and ids too, put in there (`project_bundle`), opened there to see it whole, its
    /// file kept on this Mac, and then let go of where it was. What is the store's own stays (the
    /// folders bound, the keys, public). Not while a tree of it is being put right in one go. The file
    /// kept, or nil.
    /// `telling`: said in a notice, as a move a person asked for is. `source`: the store it is
    /// moved from, when the list cannot say — a move cut short leaves it in both of this Mac's.
    @discardableResult
    func moveProject(_ projectId: String, to place: UUID?, telling: Bool = true, from source: CoreClient? = nil) -> URL? {
        guard let from = source ?? core(of: projectId), let to = core(at: place), from !== to,
              let summary = projects.first(where: { $0.id == projectId }) else { return nil }
        do {
            let trees = [nil] + (try from.branches(projectId)).map { Optional($0.id) } + [Board.id]
            if try trees.contains(where: { !(try from.holds(projectId, branch: $0)).isEmpty }) {
                throw CoreClient.Refusal(L10n[.Model.errorMoveWhileGrouping])
            }
            // Between this Mac's two stores, what the store keeps of this machine goes too (the
            // folders bound): they are this Mac's either way.
            let machine = from.onThisMac && to.onThisMac
            // Between this Mac's two stores, a move cut short before left it in both: finished now.
            if machine, let there = try to.projects().first(where: { $0.id == projectId }) {
                let here = try from.projects().first { $0.id == projectId }
                if let here, here.updatedAt > there.updatedAt {
                    // Written where it was since: that one is the project. What the move left
                    // behind goes (its file kept), and the move is made again.
                    let text = (try to.request("project_file", ["project": projectId]) as? [String: Any])?["text"] as? String ?? ""
                    _ = try keepMoved(text, slug: summary.slug)
                    _ = try ownWrite { try to.request("project_delete", ["project": projectId]) }
                } else {
                    // What the move put there is as new: only letting go of the one left behind
                    // remained to be done.
                    let text = (try from.request("project_file", ["project": projectId]) as? [String: Any])?["text"] as? String ?? ""
                    let kept = try keepMoved(text, slug: summary.slug)
                    _ = try ownWrite { try from.request("project_delete", ["project": projectId]) }
                    try readProjects(from)
                    try readProjects(to)
                    try? readPublic(to)
                    if detail?.project.id == projectId { show(projectId) }
                    lastError = nil
                    return kept
                }
            }
            let bundle = try from.request("project_bundle", ["project": projectId, "machine": machine])
            _ = try ownWrite { try to.request("project_bundle_read", ["bundle": bundle, "machine": machine]) }
            let kept: URL
            do {
                afterMoveBundle?()
                do {
                    _ = try to.detail(projectId, branch: nil)
                } catch {
                    throw CoreClient.Refusal(L10n[.Model.errorMoveCantOpen(ErrorText.said(error))])
                }
                let text = (try from.request("project_file", ["project": projectId]) as? [String: Any])?["text"] as? String ?? ""
                kept = try keepMoved(text, slug: summary.slug)
                // Let go of only as it was bundled: what another hand wrote meanwhile stays where it was.
                var letGo: [String: Any] = ["project": projectId]
                if let digest = (bundle as? [String: Any])?["digest"] as? String { letGo["digest"] = digest }
                _ = try ownWrite { try from.request("project_delete", letGo) }
            } catch {
                // Still where it was: what was put there is taken away again, so it is in one place.
                _ = try? ownWrite { () throws -> Any in try to.request("project_delete", ["project": projectId]) }
                throw error
            }
            try readProjects(from)
            try readProjects(to)
            try? readPublic(to)
            if detail?.project.id == projectId { show(projectId) }
            lastError = nil
            let host = place.flatMap { agentNames[$0] }
            if telling {
                tell(notice: { code in
                    L10n.text(.Model.noticeMoved(summary.name, host ?? L10n.text(.Common.wordThisMac, in: code), kept.path), in: code)
                })
            }
            return kept
        } catch {
            lastError = ErrorText.said(error)
            return nil
        }
    }

    /// A moved project's file, kept on this Mac beside its store (`moved/<slug>-<when>.project.json`).
    private func keepMoved(_ text: String, slug: String) throws -> URL {
        let folder = try (databaseURL ?? CoreClient.swiftStoreURL()).deletingLastPathComponent()
            .appendingPathComponent("moved", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyyMMdd-HHmmss"
        let file = folder.appendingPathComponent(Self.movedFileName(slug: slug, stamp: stamp.string(from: Date())))
        try text.write(to: file, atomically: true, encoding: .utf8)
        return file
    }

    /// The name a moved project's file is kept under in `moved/`: its slug with anything but a letter,
    /// a digit, `-` and `_` put as `_` — a slug that came in from elsewhere could hold `/` or `..` and
    /// put the file outside the folder.
    nonisolated static func movedFileName(slug: String, stamp: String) -> String {
        let kept = String(slug.unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_"
                ? Character(scalar) : "_"
        })
        return "\(kept.isEmpty ? "project" : kept)-\(stamp).project.json"
    }

    /// Everything in it goes too, which is why the caller asks first.
    func deleteProject(_ projectId: String) {
        guard let core = core(of: projectId) else { return }
        let wasOpen = detail?.project.id == projectId
        do {
            _ = try ownWrite { try core.request("project_delete", ["project": projectId]) }
            lastError = nil
            try readProjects(core)
            // Only move if what was open is what went. Deleting some other project from
            // the project screen must not take the window away from the one in use.
            guard wasOpen else { return }
            selectedSchemaId = nil
            selectedFieldId = nil
            if let next = projects.first(where: { !$0.isArchived }) ?? projects.first {
                select(next.id)
            } else {
                detail = nil; events = []
            }
        } catch {
            lastError = ErrorText.said(error)
        }
    }

    /// In the section on screen.
    func createSchema(name: String, label: String = "", kind: SchemaKind = .entity) {
        createSchema(name: name, label: label, kindName: kind.rawValue)
    }

    /// In the section on screen, of a kind by its name: a built-in one or one the project defines.
    /// `more`: what else its value says (a data card's shape, `of`). Returns the card made — picked,
    /// and brought into view on the diagram once drawn unless `inView` says not (a card whose editor
    /// opens next: the diagram is not what is seen).
    @discardableResult
    func createSchema(name: String, label: String = "", kindName: String, more: [String: Any] = [:],
                      inView: Bool = true) -> SchemaNode? {
        guard core != nil, let projectId = detail?.project.id, let detail else { return nil }
        do {
            let section = detail.directory.full(section: shownSectionKey)
            var value: [String: Any] = more
            value["kind"] = kindName
            if !label.isEmpty { value["label"] = label }
            let name = PathText.trimmed(name)
            try undoable { _ = try tool("card_create", target: PathText.cardPath(section, name), value: value) }
            lastError = nil
            // What was made is handed back, so it is read before this returns.
            readWritten(projectId, now: true)
            if let made = self.detail?.schemas.first(where: {
                $0.name == name && self.detail?.directory.sectionId(of: $0) == shownSectionKey
            }) {
                selectSchema(made.id)
                if inView { bringIntoView(made.id, in: shownSectionKey) }
                return made
            }
        } catch {
            lastError = ErrorText.said(error)
        }
        return nil
    }

    func updateSchema(_ id: String, _ change: CardEdit) {
        write { try tool("card_update", target: cardPath(id), value: change.wire) }
    }
}
