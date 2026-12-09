import SwiftUI

/// A tab's find bar (`specboard://SpecBoard/Docs/Design:UI` §5「検索バー」): the word written in it, how many
/// times the page drawn holds it and which of them is the one in front.
struct FindState: Equatable {
    var word = ""
    /// How many the page holds, as it last said.
    var count = 0
    /// The one in front, from 1; 0 while there is none.
    var current = 0
    /// The word changed and the page has not yet said what it holds of it: nothing is said meanwhile, so the
    /// count of the word before is not shown beside the new one.
    var asking = false
    /// Bumped to ask the page to scroll to the one in front.
    var scroll = 0
    /// Bumped to ask the bar's field for the keyboard, its words all selected; `focused` is the ask last
    /// done, so a bar drawn again as its tab comes back does not take the keyboard by itself.
    var focus = 0
    var focused = 0

    /// What the bar says of what is found: 「3 / 12」, 「見つかりません」, or nothing while no word is written.
    var said: String? {
        guard !word.isEmpty, !asking else { return nil }
        return count == 0 ? L10n[.Docs.findNotFound] : "\(current) / \(count)"
    }
}

/// The find bar over a document read or a file's text: over the top right of what scrolls, under the card's
/// bar, taking no room from it.
struct FindBarView: View {
    var model: AppModel
    var card: String

    /// How far down from the top of the document the bar covers it, with a margin: a hit scrolled to is put
    /// below it.
    static let cover: CGFloat = 46

    @FocusState private var focused: Bool

    var body: some View {
        if let state = model.finds[card], model.canFind, model.openCard?.id == card {
            bar(state)
        }
    }

    private func bar(_ state: FindState) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.app(11)).foregroundStyle(.secondary)
            TextField(L10n[.Docs.findPlaceholder], text: Binding(get: { model.finds[card]?.word ?? "" },
                                                                  set: { model.setFindWord(card, $0) }))
                .textFieldStyle(.plain).font(.app(12))
                .frame(width: 200)
                .focused($focused)
                .onSubmit {
                    model.findNext()
                    focused = true
                }
                .onKeyPress(.return, phases: .down) { press in
                    guard press.modifiers.contains(.shift) else { return .ignored }
                    model.findPrevious()
                    return .handled
                }
                .onKeyPress(.escape) {
                    model.closeFind(card)
                    return .handled
                }
            if let said = state.said {
                Text(said).font(.app(11)).monospacedDigit()
                    .foregroundStyle(state.count == 0 ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                    .lineLimit(1).fixedSize()
            }
            Divider().frame(height: 14)
            Button { model.findPrevious() } label: { Image(systemName: "chevron.up") }
                .disabled(state.count == 0)
                .help(L10n[.Docs.findPreviousHelp])
            Button { model.findNext() } label: { Image(systemName: "chevron.down") }
                .disabled(state.count == 0)
                .help(L10n[.Docs.findNextHelp])
            Button { model.closeFind(card) } label: { Image(systemName: "xmark") }
                .help(L10n[.Docs.findCloseHelp])
        }
        .buttonStyle(.borderless)
        .font(.app(11, weight: .medium))
        .padding(.horizontal, 9).padding(.vertical, 6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.secondary.opacity(0.25), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.15), radius: 4, y: 1)
        .padding(.top, 8).padding(.trailing, 12)
        .onAppear { take() }
        .onChange(of: state.focus) { _, _ in take() }
    }

    /// The field given the keyboard, what is written in it all selected (⌘F with the bar open).
    private func take() {
        guard let state = model.finds[card], state.focus > state.focused else { return }
        model.finds[card]?.focused = state.focus
        focused = true
        DispatchQueue.main.async {
            NSApp.keyWindow?.firstResponder.flatMap { $0 as? NSText }?.selectAll(nil)
        }
    }
}
