import CoreGraphics
import Foundation

extension AppModel {
    // MARK: - The inspection page

    /// A tree's inspection as the page last read it, and what it was read for: shown while a newer one is
    /// read, so that the page does not empty on each write.
    nonisolated struct InspectionRead: Sendable {
        nonisolated struct Key: Equatable, Sendable {
            var generation: Int
            var marks: Int
            /// The screen's language: the core says the groups and the problems in it.
            var language: String
        }
        var key: Key
        var list: Result<Inspection, InspectionRefusal>
    }

    private func inspectionSlot(_ tree: String) -> String? {
        detail.map { "\($0.project.id)|\(tree)" }
    }

    /// The tree open as the inspection names it (`branch`): main for main, and for main put right in
    /// one go under its lock, which a person sees as main.
    var inspectionTree: String {
        isLockedGroupOpen ? Self.groupBranchName : openTreeArgument["branch"] as? String ?? SchemaDirectory.mainWord
    }

    /// The tree the inspection page looks at when it opens: the one open, but main while the board is — the
    /// board keeps what is to be done, and what is to be put right in the design is main's.
    var inspectionStart: String {
        isBoardOpen ? SchemaDirectory.mainWord : inspectionTree
    }

    /// What the page has of `tree`'s inspection: maybe read for an earlier state of the project, while it
    /// is read again. Nil before it was first read.
    func inspection(of tree: String) -> InspectionRead? {
        inspectionSlot(tree).flatMap { inspections[$0] }
    }

    /// `tree`'s inspection read for what the project is now, unless it was (`inspection_list`, every item:
    /// the window pages nothing). Off the main thread when the window reads so (`readsOffMain`) — asking
    /// blocks the thread until the core answers, and the whole tree is checked for it — at once otherwise.
    /// A mark another hand writes is told as a change of the project: read again with it.
    func readInspection(_ tree: String) {
        guard let core, let projectId = detail?.project.id, let slot = inspectionSlot(tree) else { return }
        let key = InspectionRead.Key(generation: dataGeneration, marks: inspectionMarks, language: Language.shared.code)
        guard inspections[slot]?.key != key, inspectionsAsked[slot] != key else { return }
        let request: [String: Any] = ["name": "inspection_list",
                                      "arguments": ["project": projectId, "branch": tree, "value": ["show": "all"]]]
        guard readsOffMain else {
            inspectionsReadOnMain += 1
            inspections[slot] = InspectionRead(key: key, list: Inspection.read(Result { try core.reply("tool", request) }))
            return
        }
        inspectionsAsked[slot] = key
        let sent = Handed(value: request)
        let back = Handed(value: WeakModel(self))
        DispatchQueue.global(qos: .userInitiated).async {
            let list = Inspection.read(Result { try core.reply("tool", sent.value) })
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let model = back.value.model, model.inspectionsAsked[slot] == key else { return }
                    model.inspectionsAsked[slot] = nil
                    model.inspections[slot] = InspectionRead(key: key, list: list)
                }
            }
        }
    }

    /// Items of `tree` marked as by design, saying why — or their marks taken off (`reason` nil) — and the
    /// inspection read again. Why the core would not is the window's error, as for any write.
    func markInspection(_ ids: [String], reason: String?, in tree: String) {
        guard let core, let projectId = detail?.project.id, !ids.isEmpty else { return }
        let accept: Any = reason ?? false
        do {
            _ = try ownWrite {
                try core.ordered("tool", ["name": "inspection_update", "arguments": [
                    "project": projectId, "branch": tree, "target": ids, "value": ["accept": accept]]])
            }
            lastError = nil
        } catch {
            lastError = ErrorText.said(error)
        }
        inspectionMarks += 1
        readInspection(tree)
    }

    /// Where an item of `tree`'s inspection is, shown as a press on a card's name shows it — `tree` opened
    /// first when another is open, as a tree is opened from the nav panel, the place on screen kept for
    /// the item to be shown from. False when it is shown nowhere.
    @discardableResult
    func showInspected(_ item: Inspection.Item, in tree: String) -> Bool {
        if tree != inspectionTree {
            switch tree {
            case SchemaDirectory.mainWord, Self.groupBranchName: openBranch(nil)
            case Board.word: openBranch(Board.id)
            default:
                guard let branch = branches.first(where: { $0.name == tree }) else { return false }
                openBranch(branch.id)
            }
        }
        return show(path: item.place)
    }

    /// What `![[path]]` in a card of `section` draws, as the core draws it in the tree open
    /// (`embed_diagram`): the mermaid, a table's Markdown, or why it cannot be drawn.
    func embedDiagram(_ project: String, _ path: String, _ option: String?, _ section: String)
        -> Result<NoteEmbed.Drawn, NoteEmbed.Problem> {
        guard let core = core(of: project) else {
            return .failure(NoteEmbed.Problem(why: L10n[.Model.embedNotConnected]))
        }
        var request: [String: Any] = ["project": project, "branch": openTrees[project] ?? "", "path": path,
                                      "section": section, "exported": false]
        if let option { request["option"] = option }
        do {
            let answer = try core.request("embed_diagram", request) as? [String: Any]
            if let mermaid = answer?["mermaid"] as? String { return .success(.mermaid(mermaid)) }
            if let table = answer?["markdown"] as? String { return .success(.markdown(table)) }
            return .failure(NoteEmbed.Problem(why: answer?["problem"] as? String ?? L10n[.Model.embedCantDraw]))
        } catch {
            return .failure(NoteEmbed.Problem(why: ErrorText.said(error)))
        }
    }

    /// What the `{{path}}`s of a card of `section` put in, as the core puts them in in the tree
    /// open (`inserted_values`): the text of each path that puts one in.
    func insertedValues(_ project: String, _ paths: [String], _ section: String) -> [String: String] {
        guard let core = core(of: project) else { return [:] }
        let request: [String: Any] = ["project": project, "branch": openTrees[project] ?? "", "paths": paths,
                                      "section": section]
        let answer = (try? core.request("inserted_values", request)) as? [String: Any]
        return answer?["values"] as? [String: String] ?? [:]
    }
}
