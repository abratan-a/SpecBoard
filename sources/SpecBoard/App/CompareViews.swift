import SwiftUI

// What a card editor and the property panel draw while a card is compared with main
// (`specboard://SpecBoard/Docs/Design:UI` §5「カードを比べる形」, `CardCompare`, `AppModel+Compare`).

extension ComparePart.Change {
    /// Added green, changed yellow, removed red: the colours of the branch's marks (`ChangeMark`).
    var tint: ChangeMark.Tint {
        switch self {
        case .add: .green
        case .change: .yellow
        case .remove: .red
        }
    }

    var sign: String {
        switch self {
        case .add: "+"
        case .change: "~"
        case .remove: "−"
        }
    }
}

/// The button in a card editor's bar that shows the card compared (`± 変更 4`), on a card the branch changed.
struct CompareToggle: View {
    var model: AppModel
    var card: SchemaNode

    @Environment(\.cardBarCompact) private var compact

    var body: some View {
        if let count = model.compareCount(card.id) {
            Toggle(isOn: Binding(get: { model.isComparing(card.id) }, set: { _ in model.toggleCompare(card.id) })) {
                Text(Self.title(count, compact: compact))
                    .font(.app(11, design: .monospaced)).lineLimit(1)
            }
            .toggleStyle(.button)
            .fixedSize()
            .help(L10n[.CardEditor.compareHelp])
        }
    }

    /// Its words: `± 変更 4`, the count left out in a narrow bar.
    static func title(_ count: Int, compact: Bool) -> String {
        compact ? L10n[.CardEditor.compareWord] : CardCompare.buttonTitle(count)
    }
}

/// The band under a card editor's bar (and its line) while the card is compared: how many places were added, changed and
/// removed, the lines apart, what it is compared with, and the arrows from place to place; under it, when
/// main changed the card too, a line in orange and the way to take main in.
struct CompareBand: View {
    var model: AppModel
    var card: SchemaNode
    /// With its line under it; without, where the editor draws one.
    var closed = true

    var body: some View {
        if let compared = model.compared(card.id) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    counts(compared.counts)
                    Text(compared.band).font(.app(11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 8)
                    if !compared.stops.isEmpty {
                        Button { model.compareStep(-1) } label: { Image(systemName: "chevron.up") }
                            .help(L10n[.CardEditor.comparePrevious])
                            .disabled((model.comparing?.stop ?? 0) == 0 && model.comparing?.lit == true)
                        Button { model.compareStep(1) } label: { Image(systemName: "chevron.down") }
                            .help(L10n[.CardEditor.compareNext])
                            .disabled((model.comparing?.stop ?? 0) >= compared.stops.count - 1 && model.comparing?.lit == true)
                        Text(compared.position(model.comparing?.stop ?? 0))
                            .font(.app(11, design: .monospaced)).foregroundStyle(.secondary).fixedSize()
                    }
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .padding(.horizontal, 14).padding(.vertical, 5)
                .background(Color.accentColor.opacity(0.08))
                if compared.mainChanged {
                    Divider()
                    HStack(spacing: 8) {
                        Text(CardCompare.mainChangedWords).font(.app(11))
                            .foregroundStyle(Color(nsColor: .systemOrange)).lineLimit(2)
                        Spacer(minLength: 8)
                        if model.openBranch != nil {
                            Button(L10n[.CardEditor.compareMergeMain]) { model.mergeMainIn() }
                                .buttonStyle(.borderless).controlSize(.small).fixedSize()
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 4)
                    .background(Color(nsColor: .systemOrange).opacity(0.08))
                }
                if closed { Divider() }
            }
        }
    }

    /// `+1 ~2 −1` as small tags of their colours, and the lines' after them.
    private func counts(_ counts: CardCompare.Counts) -> some View {
        HStack(spacing: 4) {
            ForEach(Array(Self.tags(counts).enumerated()), id: \.offset) { _, tag in
                Text(tag.text)
                    .font(.app(10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(tag.tint.color)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 3).fill(tag.tint.color.opacity(0.14)))
            }
            if let lines = counts.lines {
                Text(lines).font(.app(10.5, design: .monospaced)).foregroundStyle(.secondary).padding(.leading, 2)
            }
        }
        .fixedSize()
    }

    private static func tags(_ counts: CardCompare.Counts) -> [(text: String, tint: ChangeMark.Tint)] {
        [("+\(counts.added)", ChangeMark.Tint.green, counts.added), ("~\(counts.changed)", .yellow, counts.changed),
         ("−\(counts.removed)", .red, counts.removed)]
            .filter { $0.2 > 0 }.map { ($0.0, $0.1) }
    }
}

/// A document's card editor while it is compared: its page compared (`CardCompare.page`), read only.
struct ComparedDocument: View {
    var model: AppModel
    var compared: CardCompare.Compared
    var refs: MarkdownRefs?
    /// The page's side paddings: a structdoc's keeps room for its items' brackets (`FormatDocEditor.margins`).
    var margins: (leading: CGFloat, trailing: CGFloat) = (24, 24)

    var body: some View {
        if let page = model.comparedPage(compared, refs: refs, size: 13, version: model.comparedVersion(compared.card.id)) {
            ScrollView {
                ComparedPageView(page: page, lit: model.compareLitPlace, open: refs?.open)
                    .padding(.leading, margins.leading).padding(.trailing, margins.trailing).padding(.vertical, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// An html or svg card's editor while it is compared: the page before on the left, the page now on the right.
struct ComparedSides: View {
    var model: AppModel
    var compared: CardCompare.Compared
    var form: DocumentPage.Form

    var body: some View {
        let sides = CardCompare.sides(compared)
        HStack(spacing: 0) {
            ForEach(Array(sides.enumerated()), id: \.offset) { index, side in
                if index > 0 { Divider() }
                VStack(alignment: .leading, spacing: 0) {
                    Text(side.title)
                        .font(.app(11, weight: .semibold))
                        .foregroundStyle((index == 0 ? ChangeMark.Tint.red : .green).color)
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background((index == 0 ? ChangeMark.Tint.red : .green).color.opacity(0.08))
                    Divider()
                    PagePreview(page: DocumentPage(side.text, form: form)) { path in
                        _ = model.open(path: path, from: model.detail?.directory.sectionId(of: compared.card))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

/// The property panel's group of what changed, first, for a card whose editor marks nothing (a table, a card of
/// a kind the project defines): each place's + ~ − and name, what it was (red) and is (green). Pressed, the
/// place is picked as the band's arrows pick it.
struct CompareChanges: View {
    var model: AppModel
    var compared: CardCompare.Compared

    var body: some View {
        let changes = CardCompare.changes(compared)
        PropertyCategory(title: L10n[.CardEditor.compareChanges], count: changes.count) {
            ForEach(changes) { item in
                Button { model.compareGo(item.stop) } label: { row(item) }
                    .buttonStyle(.plain)
            }
        }
    }

    private func row(_ item: CardCompare.ChangeItem) -> some View {
        let tint: ChangeMark.Tint = item.sign == "+" ? .green : item.sign == "−" ? .red : .yellow
        let lit = model.comparing.map { $0.lit && $0.stop == item.stop } ?? false
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(item.sign).font(.app(11, weight: .semibold, design: .monospaced)).foregroundStyle(tint.color)
                .frame(width: 12)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).font(.app(11, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                if let was = item.was, !was.isEmpty {
                    Text(was).font(.app(11)).strikethrough().foregroundStyle(ChangeMark.Tint.red.color).lineLimit(2)
                }
                if let now = item.now, !now.isEmpty {
                    Text(now).font(.app(11)).foregroundStyle(ChangeMark.Tint.green.color).lineLimit(2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(lit ? Color.accentColor.opacity(0.12) : .clear)
        .contentShape(Rectangle())
    }
}

/// The property panel's group of the card's lines the branch added (green) and took out (red, struck through),
/// while it is compared. Pressed, a line is picked as the band's arrows pick it, and the editor lights the row it
/// leaves (`CardCompare.place`).
struct CompareLinesGroup: View {
    var model: AppModel
    var compared: CardCompare.Compared

    var body: some View {
        let lines = CardCompare.lines(compared)
        let added = lines.added.compactMap { id in compared.card.connections.first { $0.id == id } }
        if !added.isEmpty || !lines.removed.isEmpty {
            PropertyCategory(title: L10n[.CardEditor.compareLines], count: added.count + lines.removed.count) {
                ForEach(added, id: \.id) { line in row(line, .add) }
                ForEach(lines.removed, id: \.id) { line in row(line, .remove) }
            }
        }
    }

    private func row(_ line: Connection, _ change: ComparePart.Change) -> some View {
        let target = line.to.flatMap { model.detail?.directory.schema(id: $0)?.name } ?? line.to ?? ""
        let said = [line.from.isEmpty ? nil : line.from, line.line, "→", target + (line.at.map { ".\($0)" } ?? "")]
            .compactMap { $0 }.joined(separator: " ")
        return Button { model.compareGo(line: line.id) } label: {
            HStack(spacing: 6) {
                Text(change.sign).font(.app(11, weight: .semibold, design: .monospaced)).frame(width: 12)
                Text(said).font(.app(11, design: .monospaced)).strikethrough(change == .remove).lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .foregroundStyle(change.tint.color)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .compareMark(nil, lit: model.compareLit == "line:\(line.id)")
        .help(change == .add ? L10n[.CardEditor.compareAddedLine] : L10n[.CardEditor.compareRemovedLine])
    }
}

/// main's value under a changed one in the property panel, struck through in red.
struct CompareWas: View {
    var shown: CardCompare.Shown

    var body: some View {
        if shown.change != .add {
            Text(L10n[.CardEditor.compareWas(shown.was.isEmpty ? "—" : shown.was)])
                .font(.app(10.5))
                .strikethrough(shown.change == .change)
                .foregroundStyle(ChangeMark.Tint.red.color)
                .lineLimit(3)
                .textSelection(.enabled)
        }
    }
}

extension EnvironmentValues {
    /// The values of what the property panel shows that changed while its card is compared, by the row's
    /// name (`CardCompare.properties`, `fieldProperties`): each row says main's value under its own.
    @Entry var compareShown: [String: CardCompare.Shown] = [:]
    /// The row of the property panel the band's arrows went to, while its card is compared (`CardCompare.panelRow`).
    @Entry var compareLitRow: String? = nil
    /// The card the property panel shows, or the card of the field it shows, while it is compared: its groups of
    /// values mark what changed (`CardCompare.entries`).
    @Entry var comparedCard: CardCompare.Compared? = nil
    /// The path of the field the property panel shows, while its card is compared (`CardCompare.fieldEntries`).
    @Entry var comparedField: String? = nil
}

/// A group's values in the property panel while its card is compared: each as it stands, those added green with
/// a +, those changed yellow with a ~ and main's value under them, main's that were taken out last in red, struck
/// through.
struct CompareEntries: View {
    var entries: [CardCompare.Entry]

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(entry.change?.sign ?? " ").font(.app(11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(entry.change?.tint.color ?? .secondary).frame(width: 10)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(entry.text).font(.app(11.5, design: .monospaced))
                            if !entry.detail.isEmpty {
                                Text(entry.detail).font(.app(11, design: .monospaced)).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .strikethrough(entry.change == .remove)
                        .foregroundStyle(entry.change == .remove ? ChangeMark.Tint.red.color : .primary)
                        if let was = entry.was {
                            CompareWas(shown: CardCompare.Shown(change: .change, was: was))
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 2).padding(.trailing, 4)
                .textSelection(.enabled)
                .compareMark(entry.change)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    /// A row marked as what became of it while its card is compared: a 3pt bar of its colour on the left and its
    /// ground tinted, `signed` with its + ~ − by the bar (a row of an editor, whose left has room for it);
    /// outlined when the band's arrows went to it.
    func compareMark(_ change: ComparePart.Change?, lit: Bool = false, signed: Bool = false) -> some View {
        self
            .background(change.map { $0.tint.color.opacity(0.10) } ?? .clear)
            .overlay(alignment: .leading) {
                if let change { Rectangle().fill(change.tint.color).frame(width: 3) }
            }
            .overlay(alignment: .topLeading) {
                if signed, let change {
                    Text(change.sign).font(.app(11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(change.tint.color)
                        .padding(.leading, 6).padding(.top, 4)
                }
            }
            .overlay {
                if lit { RoundedRectangle(cornerRadius: 3).stroke(Color(nsColor: .systemOrange), lineWidth: 1.5) }
            }
    }
}
