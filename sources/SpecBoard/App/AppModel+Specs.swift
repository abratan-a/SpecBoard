import Foundation

/// A spec written from the window (`specboard://SpecBoard/Docs/Design:CardKinds`「仕様（spec）」): its story's fields, and
/// its scenarios — one added last, its title and steps written, renamed, moved up or down, let go of — each by its path, through
/// the tools as MCP writes it.
extension AppModel {
    /// One of its story's fields (`as`, `iWant`, `soThat`, `about`).
    func setSpecField(_ id: String, _ key: String, _ text: String) {
        write { _ = try tool("card_update", target: cardPath(id), value: [key: text]) }
    }

    /// A scenario added last, named from the names there are: its name, none where the core refused it.
    @discardableResult
    func addScenario(_ id: String) -> String? {
        guard let card = schema(id) else { return nil }
        let name = SpecScenario.name(taken: Set(card.scenarios.map(\.name)))
        write {
            let path = try cardPath(id)
            _ = try tool("card_create", target: PathText.member(path, name), value: ["steps": [] as [Any]])
        }
        return lastError == nil ? name : nil
    }

    /// A scenario's title, its steps (written whole), or both.
    func updateScenario(_ id: String, _ name: String, heading: String?, steps: [SpecStep]?) {
        var value: [String: Any] = [:]
        if let heading { value["heading"] = heading }
        if let steps { value["steps"] = steps.map(\.wire) }
        guard !value.isEmpty else { return }
        write {
            let path = try cardPath(id)
            _ = try tool("card_update", target: PathText.member(path, name), value: value)
        }
    }

    /// A scenario moved up or down: put before the one above it or after the one below, by that one's name, so a
    /// scenario added meanwhile stays.
    func moveScenario(_ id: String, _ name: String, by offset: Int) {
        guard let card = schema(id), let at = card.scenarios.firstIndex(where: { $0.name == name }),
              card.scenarios.indices.contains(at + offset) else { return }
        let beside = card.scenarios[at + offset].name
        write {
            let path = try cardPath(id)
            _ = try tool("card_update", target: PathText.member(path, name),
                         value: [offset < 0 ? "before" : "after": beside])
        }
    }

    /// A scenario given another name (`card_update`'s `name`): the lines from it and the paths that name it follow (the
    /// core rewrites them).
    func renameScenario(_ id: String, _ name: String, to new: String) {
        write {
            let path = try cardPath(id)
            _ = try tool("card_update", target: PathText.member(path, name), value: ["name": new])
        }
    }

    /// 「名前を変える…」 on a scenario: its name asked for in the name sheet (`nameAsk`) with the name it has in it; a
    /// name the core refuses (another scenario's) said in the sheet, which stays open.
    func askScenarioRename(_ id: String, _ name: String) {
        guard !isReadOnly else { return }
        nameAsk = NameAsk(title: L10n[.Diagram.specRenameTitle], message: L10n[.Diagram.specRenameMessage],
                          placeholder: L10n[.Common.wordName], start: name, confirm: L10n[.Common.actionRename],
                          cancel: L10n[.Common.actionCancelDialog], pathName: true) { _ in }
        nameAsk?.refusing = { [weak self] typed in
            guard let self else { return nil }
            return self.refusal { self.renameScenario(id, name, to: typed) }
        }
    }

    /// A scenario let go of.
    func deleteScenario(_ id: String, _ name: String) {
        write {
            let path = try cardPath(id)
            _ = try tool("card_delete", target: PathText.member(path, name))
        }
    }
}
