import Foundation

/// A change to a list a card or a field holds — its rules, its indexes — made to the list as the core has it when it
/// is written, so that what another hand wrote since the window read it stays: one put at the end, one put in place of
/// another, one taken away. The one changed is found by what it is, the nearest to where the window had it.
enum ListEdit<Item> {
    case add(Item)
    /// The one at `at` in the window becomes `new`; `new` is put at the end when the one it was is no longer there,
    /// so that what was written is not lost.
    case replace(Item, at: Int, with: Item)
    /// The one at `at` in the window taken away; nothing when it is no longer there.
    case remove(Item, at: Int)

    /// The list this makes of `list`, `same` saying whether two are one.
    func applied(to list: [Item], same: (Item, Item) -> Bool) -> [Item] {
        var next = list
        switch self {
        case .add(let item):
            next.append(item)
        case .replace(let old, let at, let new):
            if let found = Self.find(old, in: list, near: at, same: same) { next[found] = new } else { next.append(new) }
        case .remove(let old, let at):
            if let found = Self.find(old, in: list, near: at, same: same) { next.remove(at: found) }
        }
        return next
    }

    /// Where `item` is in `list`: of those the same, the one nearest `at`.
    static func find(_ item: Item, in list: [Item], near at: Int, same: (Item, Item) -> Bool) -> Int? {
        list.indices.filter { same(list[$0], item) }.min { abs($0 - at) < abs($1 - at) }
    }
}

extension Rule {
    /// Whether two are one rule: the same kind saying the same — the order of its keys aside, which the core keeps
    /// as written and a reading does not.
    static func same(_ one: Rule, _ other: Rule) -> Bool {
        one.kind == other.kind && one.params == other.params
    }
}

extension AppModel {
    /// A card's rules changed by `edit`.
    func editRules(_ edit: ListEdit<Rule>, card id: String) {
        editList("rules", at: { try cardPath(id) }, edit, same: Rule.same) { Self.wire($0) }
    }

    /// A field's rules changed by `edit`, as `editRules(_:card:)` changes a card's.
    func editRules(_ edit: ListEdit<Rule>, field id: String) {
        editList("rules", at: { try fieldPath(id) }, edit, same: Rule.same) { Self.wire($0) }
    }

    /// An entity's indexes changed by `edit`.
    func editIndexes(_ edit: ListEdit<EntityIndex>, card id: String) {
        editList("indexes", at: { try cardPath(id) }, edit, same: ==) { Self.wire($0) }
    }

    /// `edit` made to the list `key` at the path `at` gives, as the core has it now, and the list written whole, as
    /// `card_update` takes it, with the rev it was read at: written by another hand between the read and the write,
    /// it is read and made again. Nothing is written when it comes to the list as it is.
    private func editList<Item: Decodable>(_ key: String, at path: () throws -> String, _ edit: ListEdit<Item>,
                                           same: (Item, Item) -> Bool, wire: ([Item]) -> Any) {
        write {
            let target = try path()
            var tries = 0
            while true {
                let (now, rev) = try listNow(key, at: target, as: Item.self)
                let next = edit.applied(to: now, same: same)
                if next.count == now.count, zip(next, now).allSatisfy(same) { return }
                var value: [String: Any] = [key: wire(next)]
                if let rev { value["rev"] = rev }
                do {
                    _ = try tool("card_update", target: target, value: value)
                    return
                } catch {
                    tries += 1
                    guard tries < 3, let rev, try listNow(key, at: target, as: Item.self).rev != rev else { throw error }
                }
            }
        }
    }

    /// The list `key` at `target` as the core has it now (`card_read`), and the rev of the card it is in.
    private func listNow<Item: Decodable>(_ key: String, at target: String, as _: Item.Type) throws
        -> (list: [Item], rev: String?) {
        guard case .object(let answer) = try tool("card_read", target: target, value: ["include": ["rules"]]) else {
            return ([], nil)
        }
        let read: OrderedObject
        if case .object(let inner)? = answer["json"] { read = inner } else { read = answer }
        var rev: String?
        if case .string(let said)? = read["rev"] { rev = said }
        guard let list = read[key] else { return ([], rev) }
        return (try JSONDecoder().decode([Item].self, from: Data(list.compact().utf8)), rev)
    }

    /// Rules as the tools take them: each its kind and its keys.
    nonisolated static func wire(_ rules: [Rule]) -> [[String: Any]] {
        rules.map { rule -> [String: Any] in
            var out: [String: Any] = ["kind": rule.kind]
            for (key, value) in rule.orderedParams { out[key] = value.wire }
            return out
        }
    }

    /// Indexes as the tools take them: each its fields, and `unique` when it is.
    nonisolated static func wire(_ indexes: [EntityIndex]) -> [[String: Any]] {
        indexes.map { index -> [String: Any] in
            index.unique ? ["fields": index.fields, "unique": true] : ["fields": index.fields]
        }
    }
}
