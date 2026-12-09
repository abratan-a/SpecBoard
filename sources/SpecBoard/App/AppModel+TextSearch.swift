import Foundation

/// What `text:` in the nav panel's search box found so far (`textHits`): the cards and nodes each word is in, and
/// whether it is still being read.
struct TextFound: Equatable {
    var hits: NavPanelTree.TextHits?
    var searching = false
}

/// What `text:` showed last: its words, the answers it was made from (`TextAnswer`, by word) and what was made.
/// The answers are held, not only told apart by where they are: one let go of leaves its place to the next made.
struct TextShown {
    var words: [String]
    var answers: [String: TextAnswer]
    var hits: NavPanelTree.TextHits

    /// Whether it was made from these very answers.
    func made(from others: [String: TextAnswer]) -> Bool {
        answers.count == others.count && answers.allSatisfy { others[$0.key] === $0.value }
    }
}

/// `text:` in the nav panel's search box (`specboard://SpecBoard/Docs/Design:Overview` §13「ナビパネルの text:」).
extension AppModel {
    /// The cards and nodes of the tree open each of `words` is in, as the core's `card_list` `query` finds them:
    /// asked once the keys stop for `textDelay`, a word at a time, beside the project (`aside`: off the main
    /// thread when reads are, and not asked again until the project is read again). While it is being read,
    /// what was shown last is shown.
    func textHits(_ words: [String]) -> TextFound {
        _ = asideReads
        textWords = words
        guard !words.isEmpty, let detail else { return TextFound() }
        guard textWaited == words else {
            wait(for: words)
            return TextFound(hits: textShown?.hits, searching: true)
        }
        var answers: [String: TextAnswer] = [:]
        var searching = false
        for word in words {
            let key = textKey(word)
            let answer: TextAnswer = aside(key, "card_list", value: ["query": word]) { TextAnswer($0) }
            if asideAsked[key] != nil {
                searching = true
                // Being read, with nothing read for it before the project was read again: nothing to show of it yet.
                guard asideBefore[key] != nil else { continue }
            }
            answers[word] = answer
        }
        guard answers.count == words.count else { return TextFound(hits: textShown?.hits, searching: true) }
        if let shown = textShown, shown.words == words, shown.made(from: answers) {
            return TextFound(hits: shown.hits, searching: searching)
        }
        let hits = NavPanelTree.TextHits(words: words, answers: answers, in: detail)
        textShown = TextShown(words: words, answers: answers, hits: hits)
        return TextFound(hits: hits, searching: searching)
    }

    /// What one word is asked as beside the project: the tree open's, the project's.
    private func textKey(_ word: String) -> String {
        "text|\(detail?.project.id ?? "")|\(openTrees[detail?.project.id ?? ""] ?? "")|\(word)"
    }

    /// `words` asked once no other words come for `textDelay`: the keys are let stop before the core is asked.
    private func wait(for words: [String]) {
        guard textWaiting != words else { return }
        textWaiting = words
        let delay = textDelay
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, self.textWaiting == words else { return }
            self.textWaited = words
            _ = self.textHits(words)
        }
    }

    /// A card opened from the nav panel while `text:` names words: a document is read (what was being written
    /// saved), its find bar holding the first word, from its first place; a goal shows its body; a stackdoc
    /// opens the version the word is in first, when how it looks can be set.
    func openedFromText(_ id: String) {
        guard let word = textWords.first, let card = schema(id), openCard?.id == id,
              Self.findsIn(card, goalBody: true) else { return }
        if writing == id { writing = nil }
        if card.kind == .goal { goalBodies.insert(id) }
        if card.kind == .stackdoc, canSetLooks, let version = textShown?.hits.versions[id], card.openVersion?.name != version {
            openVersion(id, version)
        }
        var state = finds[id] ?? FindState()
        state.word = word
        state.count = 0
        state.current = 1
        state.asking = true
        state.scroll += 1
        finds[id] = state
    }
}
