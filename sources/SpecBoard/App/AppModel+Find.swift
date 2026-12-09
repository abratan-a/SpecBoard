import Foundation

/// The find bar of the tab in front (`FindState`, `specboard://SpecBoard/Docs/Design:Overview` §13).
extension AppModel {
    /// Whether ⌘F finds in the tab in front: a document read — a note, a freedoc, a task, a structdoc, a
    /// stackdoc, a spec, a card of the project's own kind that opens as a note — a goal's body, a file's
    /// text. Not while it is written in (「編集」) or compared (the page compared has no find bar), nor on a card
    /// map or a card's fields.
    var canFind: Bool {
        guard let card = openCard, writing != card.id, !isComparing(card.id) else { return false }
        return Self.findsIn(card, goalBody: goalBodies.contains(card.id))
    }

    /// Whether `card`'s editor reads it as a page the find bar searches.
    static func findsIn(_ card: SchemaNode, goalBody: Bool) -> Bool {
        switch card.kind {
        case .note, .freedoc, .task, .structdoc, .stackdoc, .spec: true
        case .goal: goalBody
        case .custom: card.ownKind == WorkDirIds.fileKind || card.kindDef?.opensAsNote == true
        default: false
        }
    }

    /// Whether ⌘G and ⇧⌘G step: the bar of the tab in front has found something.
    var canFindStep: Bool {
        guard canFind, let id = openCard?.id else { return false }
        return (finds[id]?.count ?? 0) > 0
    }

    /// ⌘F: the bar of the tab in front, opened, its field given the keyboard.
    func find() {
        guard canFind, let id = openCard?.id else { return }
        var state = finds[id] ?? FindState()
        state.focus += 1
        finds[id] = state
    }

    func findNext() { step(by: 1) }

    func findPrevious() { step(by: -1) }

    /// The one in front moved on, round from the last to the first, and scrolled to.
    private func step(by moved: Int) {
        guard let id = openCard?.id, var state = finds[id], state.count > 0 else { return }
        state.current = ((max(state.current, 1) - 1 + moved) % state.count + state.count) % state.count + 1
        state.scroll += 1
        finds[id] = state
    }

    /// The word written in the bar of `id`'s tab: searched from the first place it is.
    func setFindWord(_ id: String, _ word: String) {
        var state = finds[id] ?? FindState()
        guard state.word != word else { return }
        state.word = word
        state.current = word.isEmpty ? 0 : 1
        state.asking = !word.isEmpty
        if word.isEmpty { state.count = 0 }
        state.scroll += 1
        finds[id] = state
    }

    /// Another page in `id`'s tab (a stackdoc's other version): its word looked for from the first place, and
    /// scrolled to.
    func findFromTheStart(_ id: String) {
        guard var state = finds[id], !state.word.isEmpty else { return }
        state.current = 1
        state.asking = true
        state.scroll += 1
        finds[id] = state
    }

    /// What the page said it holds of the word, and the one in front.
    func found(_ id: String, count: Int, current: Int) {
        guard var state = finds[id] else { return }
        state.count = max(count, 0)
        state.current = state.count == 0 ? 0 : min(max(current, 1), state.count)
        state.asking = false
        guard state != finds[id] else { return }
        finds[id] = state
    }

    /// What the page drawn said of `word`: taken while the bar still asks for it.
    func found(_ id: String, word: String, count: Int, current: Int) {
        guard finds[id]?.word == word else { return }
        found(id, count: count, current: current)
    }

    func closeFind(_ id: String) {
        finds[id] = nil
    }

    /// What is kept of each tab's card editor as the tabs change: the find bars of the tabs still open, and
    /// what the tab in front alone has — the card written in (「編集」), the goal showing its body — let go
    /// of when another comes to the front, as its editor starts again to be read there.
    func settleTabsKept() {
        let front: String? = if case .card(let id) = here { id } else { nil }
        if let id = writing, id != front { writing = nil }
        if goalBodies.contains(where: { $0 != front }) { goalBodies = goalBodies.filter { $0 == front } }
        let open = Set(tabs.compactMap { place -> String? in if case .card(let id) = place { id } else { nil } })
        if finds.keys.contains(where: { !open.contains($0) }) { finds = finds.filter { open.contains($0.key) } }
    }
}
