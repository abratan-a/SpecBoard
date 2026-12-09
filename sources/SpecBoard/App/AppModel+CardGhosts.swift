import CoreGraphics
import Foundation

extension AppModel {
    // MARK: - Card ghosts (`specboard://SpecBoard/Docs/Design:DesignSections` §2)

    /// Whether how a card looks may be changed here — a value object or an enum shown on its
    /// own (`standalone`): not kept in commits, so a locked main takes it too; not an
    /// archived project, nor a branch an MCP batch holds.
    var canSetLooks: Bool { !isArchived && heldByMCP.isEmpty }

    /// A card ghost of `target` — a card, or another ghost — put in `section` under the name
    /// of what it points at, or, where the section has that name already, under a name
    /// asked for (`nameAsk`). Not where the project is read only: a locked main makes no
    /// ghosts (`specboard://SpecBoard/Docs/Design:DesignBranches` §8).
    func placeGhost(of target: String, in section: String) {
        guard !isReadOnly, let detail else { return }
        let directory = detail.directory
        guard let name = schema(target)?.name ?? ghost(target)?.name else { return }
        guard directory.entry(in: section, name: name) != nil else {
            makeGhost(of: target, in: section, name: name)
            return
        }
        let place = directory.full(section: section)
        nameAsk = NameAsk(
            title: L10n[.Model.ghostNameTitle],
            message: L10n[.Model.ghostNameMessage(place, name)],
            placeholder: L10n[.Common.wordName], start: name, confirm: L10n[.Model.ghostNameConfirm],
            cancel: L10n[.Common.actionCancel], pathName: true) { [weak self] typed in
                self?.makeGhost(of: target, in: section, name: typed)
            }
    }

    /// A card ghost made (`card_create` of the kind `ghost`), and picked where it is drawn.
    func makeGhost(of target: String, in section: String, name: String) {
        guard let detail else { return }
        let directory = detail.directory
        guard let pointed = schema(target).map(directory.full) ?? ghost(target).map(directory.full) else { return }
        let name = PathText.trimmed(name)
        let path = PathText.cardPath(directory.full(section: section), name)
        write { try tool("card_create", target: path, value: ["kind": "ghost", "target": pointed]) } then: { [weak self] in
            guard let self, let made = self.detail?.directory.entry(in: section, name: name),
                  case .ghost(let ghost) = made else { return }
            self.perform(.show(card: ghost.id, section: section, focus: ghost.id, row: nil))
        }
    }

    /// A card ghost given another name (`card_update`'s `name`). What points at it by its
    /// path follows (the core rewrites them).
    func renameGhost(_ id: String, to name: String) {
        write { try tool("card_update", target: ghostPath(id), value: ["name": name]) }
    }

    /// A card ghost pointed at something else (`card_update`'s `target`): a path, in full,
    /// to a card or another ghost — of the kind the ghost leads to now (the core refuses
    /// another kind, a ring, and its own section).
    func retargetGhost(_ id: String, to path: String) {
        write { try tool("card_update", target: ghostPath(id), value: ["target": path]) }
    }

    /// A card ghost let go (`card_delete`): the card it points at stays.
    func deleteGhost(_ id: String) {
        if selectedSchemaId == id { deselect() }
        write { try tool("card_delete", target: ghostPath(id)) }
    }

    /// A value object or an enum shown on its own section's diagram as a card of its own,
    /// or no longer (`card_update`'s `standalone`): how it looks — no commit, and a locked
    /// main takes it too (`specboard://SpecBoard/Docs/Design:DesignBranches` §8).
    func setStandalone(_ id: String, _ on: Bool) {
        guard canSetLooks else { return }
        write { try tool("card_update", target: cardPath(id), value: ["standalone": on]) }
    }

    /// A card ghost picked: on the diagram, in the property panel.
    /// A card ghost picked — on its section's diagram, opened there when `follow` and another is shown
    /// (as a card is: `app_control`'s select).
    func selectGhost(_ id: String, follow: Bool = true) {
        if follow, let detail, let ghost = ghost(id) {
            let section = detail.directory.sectionId(of: ghost)
            if section != shownSectionKey { selectSection(section) }
        }
        selectedSchemaId = id
        selectedFieldId = nil
        selectedRow = nil
        selectedLine = nil
    }

    /// The card ghost picked, if what is picked is one.
    var selectedGhost: CardGhost? { selectedSchemaId.flatMap(ghost) }

    /// A card ghost as the tools name it: in full.
    func ghostPath(_ id: String) throws -> String {
        guard let detail, let ghost = ghost(id) else { throw CoreClient.Refusal(L10n[.Model.errorNoGhost]) }
        return detail.directory.full(ghost)
    }

    func deleteSection(_ id: String) {
        write { try tool("section_delete", target: sectionPath(id)) }
    }

    /// Move a schema to another section, from the property panel or dropped on a section in the nav
    /// panel — into the section on screen, brought into view there once drawn.
    func moveSchema(_ id: String, toSection section: String) {
        let onScreen = mapShownSection == section
        write { try tool("card_update", target: cardPath(id), value: ["section": sectionPath(section)]) } then: { [weak self] in
            guard let self, let schema = self.schema(id), let detail = self.detail else { return }
            self.selectSection(detail.directory.sectionId(of: schema))
            self.selectSchema(id)
            if onScreen { self.bringIntoView(id, in: section) }
        }
    }

    /// A card a person put in `section`: picked on the relation panel, and the view moved to take it
    /// whole once it is drawn — while that panel is what is on screen; elsewhere (a card's editor, a
    /// dashboard) it would move a diagram no one is looking at.
    func bringIntoView(_ id: String, in section: String) {
        guard mapShownSection == section else { return }
        relationCanvas?.revealAfterNextShow(id)
    }
}
