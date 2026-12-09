import Foundation

/// A card the branch changed, compared in its card editor with what it was when the branch copied it
/// (`specboard://SpecBoard/Docs/Design:UI` §5「カードを比べる形」, `Behavior/App/Screen:CompareCard`).
extension AppModel {

    /// The card compared and where the arrows are: the place picked (from 0), and whether it is lit — not
    /// until an arrow is pressed; a stackdoc's version shown, when another than the one open.
    struct Comparing: Equatable {
        var card: String
        var stop = 0
        var lit = false
        var version: String? = nil
    }

    /// How many places the branch changed in the card, for the button; nil where there is nothing to compare —
    /// a card made or left as it was, main, the board.
    func compareCount(_ id: String) -> Int? {
        let marks = shownMarks
        guard marks.changed.contains(id), !marks.made.contains(id), let parts = marks.parts[id], !parts.isEmpty
        else { return nil }
        return CardCompare.count(parts)
    }

    /// Whether the card is shown compared.
    func isComparing(_ id: String) -> Bool {
        comparing?.card == id && compareCount(id) != nil
    }

    /// The button pressed: the card compared, or back as it was.
    func toggleCompare(_ id: String) {
        if isComparing(id) {
            endCompare()
        } else if compareCount(id) != nil {
            startCompare(id)
        }
    }

    /// The card shown compared from its first place, read only: what was being written in it is left as it is
    /// and written in again when comparing ends there.
    func startCompare(_ id: String) {
        if writing == id {
            compareWasWriting = id
            writing = nil
        } else {
            compareWasWriting = nil
        }
        comparing = Comparing(card: id)
    }

    /// Back as it was.
    func endCompare() {
        guard let ended = comparing else { return }
        comparing = nil
        if let was = compareWasWriting, was == ended.card, openCard?.id == was { writing = was }
        compareWasWriting = nil
    }

    /// Another tab in front: comparing goes on to another card the branch changed, and ends on one it made or
    /// left as it was. A map or a root in front keeps it for the card's tab; the card's tab closed, it ends.
    func followCompare() {
        guard let comparing else { return }
        if let at = activeTab, !tabs.indices.contains(at) { return }
        if case .card(let id) = here, id != comparing.card {
            if compareCount(id) != nil {
                compareWasWriting = nil
                if writing == id { writing = nil }
                self.comparing = Comparing(card: id)
            } else {
                self.comparing = nil
                compareWasWriting = nil
            }
        } else if !tabs.contains(.card(comparing.card)) {
            self.comparing = nil
            compareWasWriting = nil
        }
    }

    /// The arrows: the place after or before the one picked, lit.
    func compareStep(_ by: Int) {
        guard let now = comparing, let compared = compared(now.card), !compared.stops.isEmpty else { return }
        light(min(max(now.stop + by, 0), compared.stops.count - 1), of: compared)
    }

    /// A place picked from the panel's list, lit.
    func compareGo(_ stop: Int) {
        guard let now = comparing, let compared = compared(now.card), compared.stops.indices.contains(stop) else { return }
        light(stop, of: compared)
    }

    /// The place picked lit where it is drawn: a stackdoc's version shown when it is in another, the card itself
    /// in the property panel when it is a value of the card's own (`CardCompare.panelRow`) or a line (listed in
    /// the card's panel; the editor lights the row it leaves, `CardCompare.place`).
    private func light(_ stop: Int, of compared: CardCompare.Compared) {
        guard var now = comparing else { return }
        now.stop = stop
        now.lit = true
        let place = compared.stops[stop]
        if place.part.rows == CardCompare.versionRows, let name = place.part.path { now.version = name }
        comparing = now
        let inPanel = CardCompare.panelRow(place.anchor) != nil || place.part.line != nil
        if inPanel, selectedSchemaId != now.card || selectedFieldId != nil || selectedRow != nil {
            selectSchema(now.card, follow: false)
        }
    }

    /// A stackdoc's version picked while it is compared: shown compared, the version open left as it is.
    func compareVersion(_ name: String) {
        comparing?.version = name
    }

    /// The stackdoc's version shown while it is compared; nil for the one open.
    func comparedVersion(_ id: String) -> String? {
        isComparing(id) ? comparing?.version : nil
    }

    /// A line pressed in the panel's group of lines: picked as the band's arrows pick it.
    func compareGo(line id: String) {
        guard let now = comparing, let compared = compared(now.card),
              let stop = compared.stops.firstIndex(where: { $0.anchor == "line:\(id)" }) else { return }
        light(stop, of: compared)
    }

    /// Where the editor lights the place lit (`CardCompare.place`): a line at the row it leaves; nil when the
    /// editor has nothing to light.
    var compareLitPlace: String? {
        guard let lit = compareLit, let now = comparing, let compared = compared(now.card) else { return nil }
        return CardCompare.place(lit, in: compared)
    }

    /// Where the place lit is drawn (`CardCompare.Stop.anchor`); nil while none is.
    var compareLit: String? {
        guard let now = comparing, now.lit, let compared = compared(now.card),
              compared.stops.indices.contains(now.stop) else { return nil }
        return compared.stops[now.stop].anchor
    }

    /// The card compared, as its editor and the panel show it; nil when it is not.
    func compared(_ id: String) -> CardCompare.Compared? {
        guard isComparing(id), let core, let detail, let tree = openTree.id, let card = schema(id) else { return nil }
        let marks = shownMarks
        let key = "\(tree)|\(id)|\(marks.parts[id] ?? [])|\(marks.mainChanged.contains(id))"
        let made = "\(key)|\(resultView == nil)"
        if let kept = compareMade, kept.key == made, kept.card == card { return kept.compared }
        let read: CardComparison
        if let kept = compareKept[key] {
            read = kept
        } else {
            guard let asked = try? core.cardCompare(detail.project.id, branch: tree, card: id, sections: detail.sections,
                                                    kinds: detail.cardKinds) else { return nil }
            if compareKept.count > 32 { compareKept.removeAll() }
            compareKept[key] = asked
            read = asked
        }
        let compared = CardCompare.make(card, read, against: resultView == nil ? .copied : .main, in: detail)
        compareMade = (made, card, compared)
        return compared
    }

    /// The page a document's card editor draws compared (`CardCompare.page`), made again only when what it is made
    /// from changed.
    func comparedPage(_ compared: CardCompare.Compared, refs: MarkdownRefs?, size: CGFloat, version: String?) -> String? {
        if let made = comparedPageMade, made.version == version, made.size == size, made.compared == compared {
            return made.page
        }
        guard let detail else { return nil }
        let page = CardCompare.page(compared, in: detail, refs: refs, size: size, version: version)
        comparedPageMade = (compared, version, size, page)
        return page
    }

    /// A changed card's path pressed in the diff: the card opened compared.
    func openCompared(path: String) {
        guard open(path: path), let id = openCard?.id, compareCount(id) != nil else { return }
        if !isComparing(id) { startCompare(id) }
    }

    /// main taken into the branch open: the merge window, from main into it.
    func mergeMainIn() {
        guard let branch = openBranch?.id else { return }
        askToMerge(from: nil, into: branch)
    }

    /// Whether the card may be written here: not where the project is read only, nor while it is compared.
    func editable(_ id: String) -> Bool { !isReadOnly && !isComparing(id) }
}
