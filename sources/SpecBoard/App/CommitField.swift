import SwiftUI

/// A text field that writes back when you finish, not on every keystroke.
///
/// Every commit here is a database write plus a reload of the project, and a rename is
/// validated — typing `User` one letter at a time would reject `U`, `Us`, `Use` on
/// the way. So the draft is local until Enter or focus leaves — or the field leaves the
/// screen still focused (another tab of the settings chosen: a tab's control takes no focus,
/// so focus never left, and what was typed went with the field).
struct CommitField: View {
    var placeholder: String
    var text: String
    var monospaced: Bool = false
    /// Hands on what was written; false when it was refused then and there, and the field shows the value
    /// it has again.
    var onCommit: (String) -> Bool

    @State private var draft: String
    @FocusState private var focused: Bool
    /// What was handed on last, until the value comes back: not handed on twice.
    @State private var said: String?
    /// The value the draft was begun from. Another writer (a session, an agent) may change the value while it is
    /// typed in, and what was typed is not written over that unasked.
    @State private var base: String
    /// Asking which to keep: what was typed, or what was written elsewhere meanwhile.
    @State private var typedOver = false
    /// Where that is asked should the field leave the screen first, and what was open as the keys came to it.
    @Environment(\.typedOverAsker) private var asker
    @State private var typedIn: String?
    /// The value as its holder has it just before writing: another hand's write can be in the store before the
    /// field is given it.
    var current: (() -> String)?
    /// Reads another hand's write on its way into the window now; true when there was one, and what was typed
    /// is decided on once the field is given it (`afterRead`).
    @Environment(\.readOnItsWay) private var readOnItsWay
    @State private var afterRead = false

    init(_ placeholder: String, text: String, monospaced: Bool = false, current: (() -> String)? = nil,
         onCommit: @escaping (String) -> Void) {
        self.placeholder = placeholder
        self.text = text
        self.monospaced = monospaced
        self.current = current
        self.onCommit = { onCommit($0); return true }
        _draft = State(initialValue: text)
        _base = State(initialValue: text)
    }

    /// One whose writing may be refused at once (a name another already has): refused, `accept` gives false
    /// and the field goes back to `text` — which then does not change, so would not bring it back — rather than
    /// keep showing what was not written.
    static func refusable(_ placeholder: String, text: String, monospaced: Bool = false,
                          accept: @escaping (String) -> Bool) -> CommitField {
        var field = CommitField(placeholder, text: text, monospaced: monospaced) { _ in }
        field.onCommit = accept
        return field
    }

    /// One that says under it, in red, why what was written was refused (`refuse` gives that, or nil when it went
    /// in), and goes back to `text` as `refusable` does.
    static func refusing(_ placeholder: String, text: String, monospaced: Bool = false,
                         refuse: @escaping (String) -> String?, leave: ((String) -> Void)? = nil) -> CommitField {
        var field = CommitField(placeholder, text: text, monospaced: monospaced) { _ in }
        field.refuse = refuse
        field.leave = leave
        field.onCommit = { _ in true }
        return field
    }

    /// Why what was written was refused, from `refusing`.
    private var refuse: ((String) -> String?)? = nil
    /// What is written as the field leaves the screen still focused, where a refusal has nowhere to be said
    /// under it: written as the window writes, the refusal in its bubble.
    private var leave: ((String) -> Void)? = nil
    @State private var refusal: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            field
            if typedOver {
                TypedOverAsk(writeMine: {
                    typedOver = false
                    base = current?() ?? text
                    commit()
                }, takeTheirs: {
                    let theirs = current?() ?? text
                    typedOver = false
                    draft = theirs
                    base = theirs
                })
            }
            if let refusal {
                Text(refusal)
                    .font(.app(10.5))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var field: some View {
        TextField(placeholder, text: $draft)
            .textFieldStyle(.roundedBorder)
            .font(.app(12, design: monospaced ? .monospaced : .default))
            .focused($focused)
            .onSubmit { commit() }
            .onChange(of: focused) { _, nowFocused in
                if nowFocused { typedIn = asker?.open() } else { commit() }
            }
            // A rejected edit leaves the stored value unchanged; the draft has to
            // follow it back or the field keeps showing something that is not true. What
            // comes back for what was handed on is taken while still focused too: the core
            // may have made it its own way (a slug, lowercased and dashed). So is a value written
            // elsewhere while nothing is typed; once something is, it is kept and asked about as the
            // writing ends.
            .onChange(of: text) { _, updated in
                let answered = said != nil
                said = nil
                // Waiting to be given it to decide on what was typed (`afterRead`): kept as typed.
                if !afterRead && (answered || draft == base || (!focused && !typedOver)) {
                    draft = updated
                    base = updated
                }
            }
            .onChange(of: afterRead) { _, waiting in
                // Read once: decided on now, though another write is on its way again.
                if waiting {
                    afterRead = false
                    commit(read: true)
                }
            }
            .onDisappear { commit(leaving: true) }
            .onChange(of: draft) { _, typed in if typed != text { refusal = nil } }
    }

    private func commit(leaving: Bool = false, read: Bool = false) {
        if !leaving, !read, let readOnItsWay, readOnItsWay() {
            afterRead = true
            return
        }
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let theirs = current?() ?? text
        if theirs != base {
            // Written elsewhere since the draft was begun: nothing typed, or typed the same, takes it; else asked,
            // under the field, or in the window's dialog as the field leaves the screen.
            if draft == base || trimmed == theirs {
                draft = theirs
                base = theirs
                typedOver = false
            } else if !leaving {
                typedOver = true
            } else if let asker, let typedIn {
                asker.ask(TypedOverLeft(typed: trimmed, theirs: theirs, write: writeLeaving), typedIn: typedIn)
            }
            return
        }
        guard trimmed != theirs, trimmed != said else { return }
        said = trimmed
        if leaving, let leave {
            leave(trimmed)
            return
        }
        if let refuse, let why = refuse(trimmed) {
            said = nil
            draft = text
            refusal = why
            return
        }
        if !onCommit(trimmed) {
            said = nil
            draft = text
        }
    }

    /// What was typed written once the field is gone, as it is written as the field leaves the screen.
    private func writeLeaving(_ typed: String) {
        if let leave {
            leave(typed)
        } else if let refuse {
            _ = refuse(typed)
        } else {
            _ = onCommit(typed)
        }
    }
}

/// Multi-line variant for descriptions and notes.
struct CommitTextEditor: View {
    var text: String
    var minHeight: CGFloat = 64
    /// Shown faintly while it is empty: what to write here (`WritingRules`).
    var placeholder: String = ""
    /// What is written so far, as it is typed — for a preview beside it.
    var onDraft: ((String) -> Void)?
    var onCommit: (String) -> Void

    @State private var draft: String
    @FocusState private var focused: Bool
    /// What was handed on last, until the value comes back: not handed on twice.
    @State private var said: String?
    /// The value the draft was begun from, as `CommitField` keeps it.
    @State private var base: String
    /// Asking which to keep, as `CommitField` asks.
    @State private var typedOver = false
    /// Where that is asked should the editor leave the screen first, as `CommitField` has it.
    @Environment(\.typedOverAsker) private var asker
    @State private var typedIn: String?
    /// The value as its holder has it just before writing, as `CommitField` has it.
    var current: (() -> String)?
    /// Another hand's write on its way read first, as `CommitField` reads it.
    @Environment(\.readOnItsWay) private var readOnItsWay
    @State private var afterRead = false

    init(text: String, minHeight: CGFloat = 64, placeholder: String = "", current: (() -> String)? = nil,
         onDraft: ((String) -> Void)? = nil, onCommit: @escaping (String) -> Void) {
        self.text = text
        self.current = current
        self.minHeight = minHeight
        self.placeholder = placeholder
        self.onDraft = onDraft
        self.onCommit = onCommit
        _draft = State(initialValue: text)
        _base = State(initialValue: text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            editor
            if typedOver {
                TypedOverAsk(writeMine: {
                    typedOver = false
                    base = current?() ?? text
                    commit()
                }, takeTheirs: {
                    let theirs = current?() ?? text
                    typedOver = false
                    draft = theirs
                    base = theirs
                })
            }
        }
    }

    private var editor: some View {
        TextEditor(text: $draft)
            .font(.app(12))
            .frame(minHeight: minHeight)
            .scrollContentBackground(.hidden)
            .padding(4)
            .background(alignment: .topLeading) {
                if draft.isEmpty && !placeholder.isEmpty {
                    Text(placeholder)
                        .font(.app(11.5))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .allowsHitTesting(false)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 5)
                .stroke(Color.secondary.opacity(0.35), lineWidth: 1))
            .focused($focused)
            .onChange(of: focused) { _, nowFocused in
                if nowFocused { typedIn = asker?.open() } else { commit() }
            }
            .onChange(of: text) { _, updated in
                let answered = said != nil
                said = nil
                if !afterRead && (answered || draft == base || (!focused && !typedOver)) {
                    draft = updated
                    base = updated
                }
            }
            .onChange(of: afterRead) { _, waiting in
                // Read once: decided on now, though another write is on its way again.
                if waiting {
                    afterRead = false
                    commit(read: true)
                }
            }
            .onChange(of: draft) { _, now in onDraft?(now) }
            // Gone from the screen still focused (another tab chosen): what was typed is kept.
            .onDisappear { commit(leaving: true) }
    }

    private func commit(leaving: Bool = false, read: Bool = false) {
        if !leaving, !read, let readOnItsWay, readOnItsWay() {
            afterRead = true
            return
        }
        let theirs = current?() ?? text
        if theirs != base {
            if draft == base || draft == theirs {
                draft = theirs
                base = theirs
                typedOver = false
            } else if !leaving {
                typedOver = true
            } else if let asker, let typedIn {
                asker.ask(TypedOverLeft(typed: draft, theirs: theirs, write: onCommit), typedIn: typedIn)
            }
            return
        }
        guard draft != theirs, draft != said else { return }
        said = draft
        onCommit(draft)
    }
}

/// Said under a field whose value was written elsewhere while it was typed in: which to keep.
private struct TypedOverAsk: View {
    var writeMine: () -> Void
    var takeTheirs: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n[.Common.typedOverSaid])
                .font(.app(10.5))
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button(L10n[.Common.typedOverWriteMine], action: writeMine)
                Button(L10n[.Common.typedOverTakeTheirs], action: takeTheirs)
            }
            .controlSize(.small)
        }
    }
}

/// What was typed in a field that left the screen while what it holds was written elsewhere as it was typed in.
struct TypedOverLeft {
    var typed: String
    var theirs: String
    /// Writes what was typed, as the field writes as it leaves the screen.
    var write: (String) -> Void
}

/// Asks, in a dialog over a window (`asksTypedOverLeft`), about what was typed in a field that left the screen
/// while what it holds was written elsewhere: under the field it no longer can be.
@MainActor @Observable
final class TypedOverAsker {
    /// What is open where the window's fields write (a project and a tree), as the window says it.
    @ObservationIgnored var open: () -> String = { "" }
    var asking: TypedOverLeft?
    /// What was open as it was asked: what was typed is written only while that still is.
    @ObservationIgnored private var askedIn: String?

    /// Asked, unless another project or tree is open than when the keys came to the field: there it has nowhere
    /// to write.
    func ask(_ left: TypedOverLeft, typedIn opened: String) {
        guard open() == opened else { return }
        askedIn = opened
        asking = left
    }

    /// Another project or tree open in the window while it asks: what was typed has nowhere to be written, and
    /// is let go with the question.
    func moved(to now: String) {
        guard asking != nil, now != askedIn else { return }
        asking = nil
    }

    /// 「自分の文で上書き」: written while what was open as it was asked still is.
    func writeMine(_ left: TypedOverLeft) {
        guard open() == askedIn else { return }
        left.write(left.typed)
    }
}

private struct TypedOverAskerKey: EnvironmentKey {
    static let defaultValue: TypedOverAsker? = nil
}

private struct ReadOnItsWayKey: EnvironmentKey {
    static let defaultValue: (@MainActor () -> Bool)? = nil
}

extension EnvironmentValues {
    /// Where a field that leaves the screen asks about what was typed over a value written elsewhere; nil where
    /// nothing asks, and it is not written.
    var typedOverAsker: TypedOverAsker? {
        get { self[TypedOverAskerKey.self] }
        set { self[TypedOverAskerKey.self] = newValue }
    }

    /// Reads another hand's write on its way into the window now (`AppModel.readOnItsWay`), before a field writes
    /// what was typed: true when there was one. Nil where nothing is read so.
    var readOnItsWay: (@MainActor () -> Bool)? {
        get { self[ReadOnItsWayKey.self] }
        set { self[ReadOnItsWayKey.self] = newValue }
    }
}

extension View {
    /// Asks in a dialog over this about what was typed in a field under it that left the screen while what it
    /// holds was written elsewhere. `open` says what is open where the fields write (a project and a tree).
    func asksTypedOverLeft(open: @escaping () -> String) -> some View {
        modifier(AskTypedOverLeft(open: open))
    }
}

private struct AskTypedOverLeft: ViewModifier {
    var open: () -> String
    @State private var asker = TypedOverAsker()

    func body(content: Content) -> some View {
        let now = open()
        content
            .environment(\.typedOverAsker, asker)
            .onAppear { asker.open = open }
            .onChange(of: now) { _, now in asker.moved(to: now) }
            .alert(L10n[.Common.typedOverSaid],
                   isPresented: Binding(get: { asker.asking != nil }, set: { if !$0 { asker.asking = nil } }),
                   presenting: asker.asking) { left in
                Button(L10n[.Common.typedOverWriteMine]) { asker.writeMine(left) }
                Button(L10n[.Common.typedOverTakeTheirs], role: .cancel) {}
            } message: { left in
                Text(L10n[.Common.typedOverLeftMessage(Self.head(left.typed), Self.head(left.theirs))])
            }
    }

    /// As much of a text as the dialog says: its head, when it is long.
    static func head(_ text: String) -> String {
        text.count > 200 ? String(text.prefix(200)) + "…" : text
    }
}
