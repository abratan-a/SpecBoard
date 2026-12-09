import SwiftUI

/// The keys of a rule's kind as its box offers them (the core's `KNOWN_RULES`, `knownRules` here): what it must say,
/// what else it may, and `field` and `note`, which any may say.
enum RuleKeys {
    static let always = ["field", "note"]
    /// Written as names joined by `,`: a list of fields' names.
    static let lists: Set<String> = ["by", "keys"]
    /// A path, picked with 「…」 too.
    static let paths: Set<String> = ["target", "from"]

    /// The kinds the menus offer, by name.
    static var kinds: [String] { knownRules.keys.sorted() }

    static func needs(_ kind: String) -> [String] { knownRules[kind]?.params ?? [] }

    /// What a rule of `kind` may say, in the order its box shows them; nil for a kind the core does not know.
    static func may(_ kind: String) -> [String]? {
        guard let known = knownRules[kind] else { return nil }
        var out = known.params + known.optional
        for key in always where !out.contains(key) { out.append(key) }
        return out
    }

    /// The keys `rule`'s box shows: what its kind must say, and what else it says.
    static func shown(_ rule: Rule) -> [String] {
        let may = may(rule.kind) ?? []
        let needs = needs(rule.kind)
        return may.filter { needs.contains($0) || rule.params[$0] != nil }
            + rule.params.keys.filter { !may.contains($0) }.sorted()
    }

    /// Whether `rule` can be written: what its kind must say is there. A key added to it and left empty is not
    /// written (`written`).
    static func complete(_ rule: Rule) -> Bool {
        needs(rule.kind).allSatisfy { rule.params[$0].map { !empty($0) } ?? false }
    }

    static func empty(_ value: JSONValue) -> Bool {
        switch value {
        case .null: return true
        case .string(let text): return text.isEmpty
        case .array(let items): return items.isEmpty
        default: return false
        }
    }

    /// What a key's field says of its value.
    static func text(_ value: JSONValue?, key: String) -> String {
        guard let value else { return "" }
        if case .array(let items) = value, lists.contains(key) { return items.map(\.display).joined(separator: ", ") }
        return value.display
    }

    /// What is typed in a key's field, as the rule holds it: a list's names apart, anything else as text.
    static func value(_ typed: String, key: String) -> JSONValue {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if lists.contains(key) {
            return .array(trimmed.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }.map(JSONValue.string))
        }
        return .string(trimmed)
    }

    /// `rule` as its kind becomes `kind`: what both kinds may say is kept.
    static func changed(_ rule: Rule, to kind: String) -> Rule {
        let may = may(kind) ?? []
        return Rule(kind: kind, params: rule.params.filter { may.contains($0.key) && !empty($0.value) })
    }

    /// `rule` as it is written: a key added and left empty taken out — one its kind must say is kept, for the core
    /// to say it lacks it — and the keys in the order its kind says them, then the others by name, as its box shows
    /// them.
    static func written(_ rule: Rule) -> Rule {
        let needs = needs(rule.kind)
        let params = rule.params.filter { needs.contains($0.key) || !empty($0.value) }
        let kept = Rule(kind: rule.kind, params: params)
        return Rule(kind: rule.kind, params: params, paramOrder: shown(kept).filter { params[$0] != nil })
    }
}

/// A card's or a field's rules written in the property panel: a box a rule — its kind's menu, its keys' fields, its
/// kind's note, a menu of the keys it may also say, ⊖ — and under them a menu to add one by its kind. A rule added,
/// one whose kind is changed and one given a key wait in their box until the keys are written, as the core refuses
/// a rule without what its kind must say; each change is written to the rules as the core has them then
/// (`ListEdit`), and the core's refusal is said under the box it came from.
struct RulesEditor: View {
    var model: AppModel
    var rules: [Rule]
    /// The card a path is picked from.
    var owner: SchemaNode?
    /// A change written.
    var write: (ListEdit<Rule>) -> Void

    /// A box not yet written: over the rule `over` — at `at`, where it was last seen — or added (`over` nil).
    private struct Draft {
        var over: Rule?
        var at: Int
        var rule: Rule
        /// Written, and kept in its place until the rules read again come in: taken away at once, the panel would
        /// be shorter for a moment and its scroll would jump.
        var written = false
    }

    @State private var draft: Draft?
    /// The core's refusal, and the box it is said under (`rules.count` for the one added).
    @State private var refused: Refused?

    private struct Refused: Equatable {
        var at: Int
        var said: String
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(rules.enumerated()), id: \.offset) { index, rule in
                box(draft.flatMap { $0.over != nil && $0.at == index ? $0.rule : nil } ?? rule, at: index)
            }
            if let draft, draft.over == nil { box(draft.rule, at: rules.count) }
            Menu {
                ForEach(RuleKeys.kinds, id: \.self) { kind in Button(kind) { add(kind) } }
            } label: {
                Label(L10n[.CardEditor.ruleAdd], systemImage: "plus")
            }
            .menuStyle(.borderlessButton).controlSize(.small).font(.app(11.5)).fixedSize()
            .accessibilityLabel(L10n[.CardEditor.ruleAdd])
        }
        // Read again, after a write of the panel's or another hand's: a draft written goes; one over a rule follows
        // it to where it is now, and goes when it has been changed or taken away elsewhere.
        .onChange(of: rules) {
            refused = nil
            guard let held = draft else { return }
            if held.written {
                draft = nil
            } else if let over = held.over {
                if let at = ListEdit<Rule>.find(over, in: rules, near: held.at, same: Rule.same) {
                    draft?.at = at
                } else {
                    draft = nil
                }
            }
        }
    }

    @ViewBuilder
    private func box(_ rule: Rule, at index: Int) -> some View {
        let known = knownRules[rule.kind] != nil
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if known {
                    ChoiceMenu(options: RuleKeys.kinds.map { ($0, $0) },
                               selection: Binding(get: { rule.kind }, set: { change(rule, at: index, to: $0) }))
                        .fixedSize()
                } else {
                    Text(rule.kind).font(.app(11.5, design: .monospaced))
                    // Unknown kinds are stored untouched and degrade to a comment on export rather than being
                    // refused: shown as they are, taken away whole.
                    Text(L10n[.CardEditor.ruleUnknown]).font(.app(10)).foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
                let more = (RuleKeys.may(rule.kind) ?? []).filter { rule.params[$0] == nil && !RuleKeys.needs(rule.kind).contains($0) }
                if known, !more.isEmpty {
                    Menu {
                        ForEach(more, id: \.self) { key in Button(key) { give(rule, at: index, key) } }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help(L10n[.CardEditor.ruleAddKey])
                    .accessibilityLabel(L10n[.CardEditor.ruleAddKey])
                }
                Button { remove(at: index) } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless)
                    .help(L10n[.CardEditor.actionRemoveNamed(rule.kind)])
                    .accessibilityLabel(L10n[.CardEditor.actionRemoveNamed(rule.kind)])
            }
            if known {
                ForEach(RuleKeys.shown(rule), id: \.self) { key in keyRow(rule, at: index, key) }
            } else if !rule.params.isEmpty {
                Text(rule.orderedParams.map { "\($0.key): \($0.value.display)" }.joined(separator: "  "))
                    .font(.app(11, design: .monospaced)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let note = knownRules[rule.kind]?.note {
                Text(note).font(.app(10.5)).foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let refused, refused.at == index {
                Text(refused.said).font(.app(10.5)).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 5).stroke(Color.secondary.opacity(0.3), lineWidth: 1))
    }

    private func keyRow(_ rule: Rule, at index: Int, _ key: String) -> some View {
        HStack(spacing: 4) {
            Text(key).font(.app(10.5, design: .monospaced)).foregroundStyle(.secondary)
                .frame(width: 46, alignment: .leading)
            if key == "order" {
                FittingChoice(options: .words(["asc", "desc"], none: false),
                              selection: Binding(get: { rule.string("order") ?? "" }, set: { set(rule, at: index, key, $0) }),
                              segmented: true)
            } else {
                CommitField(key, text: RuleKeys.text(rule.params[key], key: key), monospaced: true) { typed in
                    set(rule, at: index, key, typed)
                }
                if RuleKeys.paths.contains(key) {
                    PathPickButton(title: "…", detail: model.detail, owner: owner, wanted: .data) { picked in
                        set(rule, at: index, key, picked)
                    }
                    .fixedSize()
                }
            }
        }
    }

    // MARK: - Writing

    private func isDraft(_ index: Int) -> Bool {
        guard let draft else { return false }
        return draft.over == nil ? index == rules.count : draft.at == index
    }

    /// The rule the box at `index` is over, as the core has it; nil for the one added.
    private func written(at index: Int) -> Rule? {
        rules.indices.contains(index) ? rules[index] : nil
    }

    private func add(_ kind: String) {
        refused = nil
        place(Rule(kind: kind), at: rules.count, waits: true)
    }

    private func change(_ rule: Rule, at index: Int, to kind: String) {
        guard kind != rule.kind else { return }
        place(RuleKeys.changed(rule, to: kind), at: index, waits: true)
    }

    /// A key the box is to say too, empty until it is written.
    private func give(_ rule: Rule, at index: Int, _ key: String) {
        var next = rule
        next.params[key] = RuleKeys.lists.contains(key) ? .array([]) : .string("")
        draft = Draft(over: written(at: index), at: index, rule: next)
    }

    private func set(_ rule: Rule, at index: Int, _ key: String, _ typed: String) {
        var next = rule
        let value = RuleKeys.value(typed, key: key)
        if RuleKeys.empty(value), !RuleKeys.needs(rule.kind).contains(key) {
            next.params[key] = nil
        } else {
            next.params[key] = value
        }
        guard next != rule else { return }
        // A rule written already is written as it is changed, the core saying what it lacks; one waiting in its box
        // is written once it can be.
        place(next, at: index, waits: isDraft(index))
    }

    private func place(_ rule: Rule, at index: Int, waits: Bool) {
        let over = written(at: index)
        if waits, !RuleKeys.complete(rule) {
            draft = Draft(over: over, at: index, rule: rule)
            return
        }
        let next = RuleKeys.written(rule)
        // Come back to the rule as it is: nothing to write.
        if let over, Rule.same(next, over) {
            if isDraft(index) { draft = nil }
            refused = nil
            return
        }
        let edit: ListEdit<Rule> = over.map { .replace($0, at: index, with: next) } ?? .add(next)
        if let said = model.refusal({ write(edit) }) {
            if waits { draft = Draft(over: over, at: index, rule: rule) }
            refused = Refused(at: index, said: said)
        } else {
            if isDraft(index) { draft = Draft(over: over, at: index, rule: rule, written: true) }
            refused = nil
        }
    }

    private func remove(at index: Int) {
        refused = nil
        let over = written(at: index)
        if isDraft(index) { draft = nil }
        guard let over else { return }
        if let said = model.refusal({ write(.remove(over, at: index)) }) { refused = Refused(at: index, said: said) }
    }
}

/// An entity's indexes written in the property panel: a row an index — its fields' names (one pressed is taken out),
/// a menu of the card's fields to add one, whether no two records may share them, ⊖ — and under them a menu to add
/// one by its first field. Each change is written to the indexes as the core has them then (`ListEdit`); the core's
/// refusal is said under the list.
struct IndexesEditor: View {
    var model: AppModel
    var indexes: [EntityIndex]
    /// The card's fields' names, offered in its order.
    var fields: [String]
    /// A change written.
    var write: (ListEdit<EntityIndex>) -> Void

    @State private var refused: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(indexes.enumerated()), id: \.offset) { at, index in row(index, at: at) }
            if let refused {
                Text(refused).font(.app(10.5)).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Menu {
                ForEach(fields, id: \.self) { name in
                    Button(name) { send(.add(EntityIndex(fields: [name]))) }
                }
            } label: {
                Label(L10n[.CardEditor.indexAdd], systemImage: "plus")
            }
            .menuStyle(.borderlessButton).controlSize(.small).font(.app(11.5)).fixedSize()
            .disabled(fields.isEmpty)
            .accessibilityLabel(L10n[.CardEditor.indexAdd])
        }
    }

    private func row(_ index: EntityIndex, at: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            FlowRow(spacing: 4) {
                ForEach(index.fields, id: \.self) { name in
                    Button { take(name, from: at) } label: {
                        Text(name).font(.app(11, design: .monospaced))
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.15)))
                    }
                    .buttonStyle(.plain)
                    .help(L10n[.CardEditor.indexFieldHelp])
                    .accessibilityLabel(name)
                }
                let more = fields.filter { !index.fields.contains($0) }
                if !more.isEmpty {
                    Menu {
                        ForEach(more, id: \.self) { name in
                            Button(name) { change(at) { $0.fields.append(name) } }
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help(L10n[.CardEditor.indexAddField])
                    .accessibilityLabel(L10n[.CardEditor.indexAddField])
                }
            }
            Spacer(minLength: 0)
            Toggle(BuiltinWords.recordField("unique"), isOn: Binding(get: { index.unique },
                                                                    set: { flag in change(at) { $0.unique = flag } }))
                .toggleStyle(.checkbox).font(.app(11)).fixedSize()
            Button { send(.remove(index, at: at)) } label: {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .help(L10n[.CardEditor.actionRemoveNamed(index.fields.joined(separator: ", "))])
            .accessibilityLabel(L10n[.CardEditor.actionRemoveNamed(index.fields.joined(separator: ", "))])
        }
    }

    /// `name` taken out of the index at `at`; an index left with none is taken away.
    private func take(_ name: String, from at: Int) {
        var next = indexes[at]
        next.fields.removeAll { $0 == name }
        send(next.fields.isEmpty ? .remove(indexes[at], at: at) : .replace(indexes[at], at: at, with: next))
    }

    private func change(_ at: Int, _ edit: (inout EntityIndex) -> Void) {
        var next = indexes[at]
        edit(&next)
        send(.replace(indexes[at], at: at, with: next))
    }

    private func send(_ edit: ListEdit<EntityIndex>) {
        refused = model.refusal { write(edit) }
    }
}
