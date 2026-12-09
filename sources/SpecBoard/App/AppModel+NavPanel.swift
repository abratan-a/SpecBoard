import CoreGraphics
import Foundation

extension AppModel {
    // MARK: - The nav panel's presses and drags (overview §8)

    /// A row of the nav panel pressed (`NavPanelTree.press`); opening and shutting it in
    /// the tree is the tree's own.
    func perform(_ press: NavPanelTree.Press) {
        switch press {
        case .openSection(let id, let root):
            pick(section: id, root: root)
        case .show(let card, let section, let focus, let row):
            // In an actor's Sequence, a flow it frames is picked there, its frame opened and brought into view.
            if row == nil, focus == card, pickFrame(of: card) { return }
            // The relation panel of the section it is drawn on, the card picked there, and
            // the view brought to it once the panel has drawn it (`ContentView`).
            open(mapPlace(section))
            selectSchema(card, follow: false)
            // A card inside a goal is the goal's row: picked as that row, as a press on it on the
            // diagram picks it — the property panel shows the card inside.
            if let row, let schema = detail?.directory.schema(id: card), schema.kind.isCustom,
               CustomRows.row(at: row, in: schema.customRows) != nil {
                selectRow(card, .customRow(row))
            }
            // A function or type of a file: picked as its card's row (not a row of a section ghost it is
            // folded into, which is brought into view instead).
            if let row, WorkDirIds.isFile(card), focus == card { selectRow(card, .symbol(row)) }
            focusRow = row
            focusRequest = focus
        case .openCard(let id):
            open(.card(id))
            // Found by `text:`: read with its find bar holding the word.
            openedFromText(id)
        case .openNode(let flow, let node):
            open(.card(flow))
            selectNode(flow, node)
        case .openSymbol(let file, let path):
            openSymbol(file, path)
        case .pickGone(let id):
            pickGone(id)
        case .toggle, .nothing:
            break
        }
    }

    /// A row of the nav panel dropped where it is taken (`NavPanelTree.drop`).
    func perform(_ drop: NavPanelTree.Drop) {
        switch drop {
        case .section(let id, let parent, let position):
            moveSection(id, into: parent, position: position)
        case .cardInto(let id, let section):
            moveSchema(id, toSection: section)
        case .cardAt(let id, let position):
            putCard(id, at: position)
        case .ghostOf(let id, let section):
            placeGhost(of: id, in: section)
        case .ghostInto(let id, let section):
            write { try tool("card_update", target: ghostPath(id), value: ["section": sectionPath(section)]) }
        case .ghostAt(let id, let position):
            write { try tool("card_update", target: ghostPath(id), value: ["position": position]) }
        case .cardIn(let id, let container, let section, let position):
            guard let card = schema(id) else { return }
            write {
                var value: [String: Any] = ["in": try container.map { try cardPath($0) } ?? NSNull()]
                if let section, section != detail?.directory.sectionId(of: card) { value["section"] = try sectionPath(section) }
                if let position { value["position"] = position }
                try tool("card_update", target: cardPath(id), value: value)
            } then: {
                self.selectSchema(id, follow: false)
            }
        }
    }

    /// A section moved into `parent` — its own to put it elsewhere among its siblings — at
    /// `position` among them (nil: the end), in one write (`section_update`'s `parent` and
    /// `position`): what it holds takes the new parent's kind, the paths into it follow.
    func moveSection(_ id: String, into parent: String, position: Int?) {
        guard let section = detail?.sections.first(where: { $0.id == id }) else { return }
        write {
            var value: [String: Any] = [:]
            if section.parentId != parent { value["parent"] = try sectionPath(parent) }
            if let position { value["position"] = position }
            guard !value.isEmpty else { return }
            try tool("section_update", target: sectionPath(id), value: value)
        }
    }

    /// A card put at `position` among its section's cards, counting from zero
    /// (`card_update`'s `position`): a locked main takes it too (`specboard://SpecBoard/Docs/Design:DesignBranches` §8).
    func putCard(_ id: String, at position: Int) {
        write { try tool("card_update", target: cardPath(id), value: ["position": position]) }
    }
}
