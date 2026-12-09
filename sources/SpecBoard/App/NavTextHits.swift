import Foundation

extension NavPanelTree {
    /// What the core found of the words `text:` names (`AppModel.textHits`): the cards and nodes each is in, the
    /// excerpt of where the first word is in each, and the version of a stackdoc it is in first.
    struct TextHits: Equatable {
        /// The words it answers: while other words are read, the tree keeps what these found.
        var words: [String] = []
        /// By word: the ids of the cards and flows' nodes found.
        var found: [String: Set<String>] = [:]
        /// By card or node: where the first word is in it.
        var excerpts: [String: Excerpt] = [:]
        /// By stackdoc: the name of the version the first word is in first.
        var versions: [String: String] = [:]

        init() {}

        /// The cards and nodes named by their paths, as the core answers them, for each word.
        init(paths: [String: [String]], in detail: ProjectDetail) {
            let ids = Self.ids(detail)
            words = paths.keys.sorted()
            for (word, named) in paths {
                found[word] = Set(named.compactMap { ids[$0] })
            }
        }

        /// What the core answered for each of `words` (`card_list`'s `query`): the cards and nodes it found by
        /// their paths — a section ghost found by its name left out, as the tree finds a ghost by its name
        /// alone — and, of the first word, where each is in it and the version of a stackdoc.
        init(words: [String], answers: [String: TextAnswer], in detail: ProjectDetail) {
            let ids = Self.ids(detail)
            self.words = words
            for word in words {
                found[word] = Set((answers[word]?.cards ?? []).compactMap { ids[$0.path] })
            }
            guard let first = words.first, let answer = answers[first] else { return }
            let directory = detail.directory
            for card in answer.cards {
                guard let id = ids[card.path] else { continue }
                if let excerpt = Excerpt.of(card.matches, word: first) { excerpts[id] = excerpt }
                guard let doc = directory.schema(id: id), doc.kind == .stackdoc else { continue }
                let head = card.path + "."
                for match in card.matches {
                    guard let at = match["at"] as? String, at.hasPrefix(head) else { continue }
                    let name = PathText.names(String(at.dropFirst(head.count))).first ?? ""
                    if doc.versions.contains(where: { $0.name == name }) {
                        versions[id] = name
                        break
                    }
                }
            }
        }

        /// The tree's cards and flows' nodes by their paths in full, as the core writes them.
        private static func ids(_ detail: ProjectDetail) -> [String: String] {
            let directory = detail.directory
            var out: [String: String] = [:]
            var paths: [String: String] = [:]
            for card in detail.schemas {
                let path = directory.full(card)
                out[path] = card.id
                paths[card.id] = path
            }
            for node in detail.inner {
                guard let flow = paths[node.container] else { continue }
                out[PathText.member(flow, node.name)] = node.id
            }
            return out
        }
    }

    /// One line of where a word is in a card, under its row: the excerpt the core gave, and the word in it.
    struct Excerpt: Equatable {
        var text: String
        var hit: Range<String.Index>

        /// How many letters before the word are kept: the word is seen in a narrow panel.
        static let lead = 12

        /// From a card's `matches`: the first not in its name, on one line, what comes before the word cut to
        /// `lead` letters after a 「…」. Nil when the word is in its name alone.
        static func of(_ matches: [[String: Any]], word: String) -> Excerpt? {
            guard let raw = matches.first(where: { ($0["where"] as? String) != "name" && $0["excerpt"] is String })?["excerpt"]
                    as? String else { return nil }
            let line = raw.components(separatedBy: .newlines).joined(separator: " ")
            guard let at = line.range(of: word, options: .caseInsensitive) else {
                return Excerpt(text: line, hit: line.startIndex..<line.startIndex)
            }
            let before = line[..<at.lowerBound]
            let kept = before.count > lead ? "…" + before.suffix(lead) : String(before)
            let text = kept + line[at.lowerBound...]
            let start = text.index(text.startIndex, offsetBy: kept.count)
            let end = text.index(start, offsetBy: line[at].count)
            return Excerpt(text: text, hit: start..<end)
        }
    }
}

/// What the core answered for one word of `text:` (`card_list`'s `query`): each card and node found, by its
/// path, with where the word is in it. A reference, so what was shown can tell an answer it was made from.
final class TextAnswer {
    let cards: [(path: String, matches: [[String: Any]])]

    /// Nil — the core did not answer — finds nothing.
    init(_ json: [String: Any]?) {
        cards = (json?["cards"] as? [[String: Any]] ?? []).compactMap { card in
            guard let path = card["path"] as? String else { return nil }
            return (path, card["matches"] as? [[String: Any]] ?? [])
        }
    }
}
