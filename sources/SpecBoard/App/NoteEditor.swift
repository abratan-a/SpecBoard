import SwiftUI

/// A note or a freedoc opened — its card editor (overview §13): the body read — its
/// `![[…]]` drawn — or written, with the links and diagrams a menu away. A note is a
/// memo pinned beside the cards; a freedoc is a document written freely. A task's body is
/// written here too (its fields in the property panel), and a goal's under its card
/// editor's bar (`GoalEditor`, `compact`); so is a card of the project's own kind that opens so
/// (`opens: markdown`, its field `body`).
struct NoteEditor: View {
    var model: AppModel
    var note: SchemaNode
    var editable: Bool
    /// Under another card editor's bar, which says what the card is: only the ways to
    /// read and write the body.
    var compact = false
    /// Follow a `[[path]]` written in this note, from its section.
    var onOpenPath: (String, String?) -> Void

    init(model: AppModel, note: SchemaNode, editable: Bool, compact: Bool = false,
         onOpenPath: @escaping (String, String?) -> Void) {
        self.model = model
        self.note = note
        self.editable = editable
        self.compact = compact
        self.onOpenPath = onOpenPath
    }

    /// What the badge calls the card.
    private var badge: String {
        note.kind == .custom ? note.kindDef?.badge ?? note.kindName : BuiltinWords.badge(note.kind.rawValue)
    }

    /// Its body being written (「編集」) rather than read: the model's, which the find bar and the menu read.
    private var writing: Bool { model.writing == note.id }
    @State private var draft = ""
    /// The card `draft` was taken from: a draft is only ever saved back to it.
    @State private var draftOf: String?
    @State private var selection: TextSelection?
    /// What the preview beside it shows of `draft`: the draft once typing stops.
    @State private var preview = DraftPreview()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            if !compact, let compared = model.compared(note.id), let detail = model.detail {
                // Compared with main, read only: what was added, changed and taken out marked in place.
                CompareBand(model: model, card: note)
                ComparedDocument(model: model, compared: compared,
                                 refs: NoteEditor.refs(note, detail, model: model, outside: model.isBoardOpen ? model.outsideDetail : nil,
                                                       open: onOpenPath))
            } else {
                freeText
                    .overlay(alignment: .topTrailing) { FindBarView(model: model, card: note.id) }
            }
        }
        .onDisappear { save() }
        // Read again from elsewhere (a document opened from the nav panel's `text:`): what was written is saved.
        .onChange(of: writing) { _, now in
            if !now { save() }
        }
    }

    // MARK: - Above

    private var header: some View {
        CardBar(kind: note.kind, badge: badge, name: note.name, label: note.label, titled: !compact) {
            EmptyView()
        } tools: {
            if writing, let detail = model.detail { pickers(detail) }
            if compact || !model.isComparing(note.id) {
                Picker("", selection: Binding.choice({ writing }, { $0 ? startWriting() : finishWriting() })) {
                    BarLabel(title: L10n[.CardEditor.modeView], systemImage: "eye").tag(false)
                    BarLabel(title: L10n[.Common.actionEdit], systemImage: "pencil").tag(true)
                }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
                .disabled(!editable)
                .help(L10n[.CardEditor.helpMode])
            }
            if !compact {
                // While the body is written, its connections are the body as written so far:
                // it is saved only when it is read again.
                CardTools(model: model, card: note, editable: editable, writing: writing ? draft : nil) {
                    model.open(.card($0))
                }
            }
        }
        .font(.app(11))
        .padding(.horizontal, 14).padding(.vertical, 8)
    }

    // MARK: - Free text

    @ViewBuilder
    private var freeText: some View {
        if writing {
            // What is written, and beside it what it reads as, as it is typed.
            HStack(spacing: 0) {
                TextEditor(text: $draft, selection: $selection)
                    .font(.app(13, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(12)
                    .frame(maxWidth: .infinity)
                    // Written in from elsewhere too (the model's): the body as it is now is what is written.
                    .onAppear {
                        take()
                        preview.show(draft)
                    }
                    .onChange(of: draft) { _, typed in preview.type(typed) }
                Divider()
                ScrollView {
                    if let detail = model.detail, !preview.text.isEmpty {
                        MarkdownView(text: preview.text, size: 13, refs: NoteEditor.refs(note, detail, model: model, outside: model.isBoardOpen ? model.outsideDetail : nil, open: onOpenPath))
                            .padding(.horizontal, 20).padding(.vertical, 16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text(L10n[.CardEditor.previewTitle]).foregroundStyle(.tertiary)
                            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        } else if note.body.isEmpty {
            VStack(spacing: 10) {
                Text(L10n[.CardEditor.emptyNothingWritten]).foregroundStyle(.secondary)
                if editable { Button(L10n[.CardEditor.buttonWrite]) { startWriting() } }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let detail = model.detail {
            ScrollView {
                MarkdownView(text: note.body, size: 13, refs: NoteEditor.refs(note, detail, model: model, outside: model.isBoardOpen ? model.outsideDetail : nil, open: onOpenPath),
                             find: model.finds[note.id], found: { [model, id = note.id] in model.found(id, word: $0, count: $1, current: $2) })
                    .padding(.horizontal, 24).padding(.vertical, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// A link or a diagram put in where the cursor is, each picked from the project
    /// (`specboard://SpecBoard/Docs/Design:DesignSections` §8) and written in full.
    private func pickers(_ detail: ProjectDetail) -> some View {
        HStack(spacing: 6) {
            // A path in a body crosses from the board to main alone; a working directory's file is a card
            // of the tree open, picked as any.
            PathPickButton(title: L10n[.CardEditor.buttonInsertLink], compactImage: "link", detail: detail, owner: note, wanted: .mention,
                           outside: model.isBoardOpen ? model.outsideDetail : nil) { path in
                insert(inline: "[[\(path)]]")
            }
            .help(L10n[.CardEditor.helpInsertLink])
            PathPickButton(title: L10n[.CardEditor.buttonInsertDiagram], compactImage: "photo.on.rectangle", detail: detail, owner: note, wanted: .embed) { path in
                insert("![[\(path)]]")
            }
            .help(L10n[.CardEditor.helpInsertDiagram])
        }
        .fixedSize()
    }

    private func startWriting() {
        take()
        model.writing = note.id
    }

    /// The body as it is now, to be written.
    private func take() {
        guard draftOf == nil else { return }
        draft = note.body
        draftOf = note.id
        selection = nil
        model.unsaved[note.id] = { save() }
    }

    private func finishWriting() {
        save()
        model.writing = nil
    }

    private func save() {
        guard let id = draftOf else { return }
        draftOf = nil
        model.unsaved[id] = nil
        guard let current = model.schema(id), current.body != draft else { return }
        model.updateSchema(id, .init(body: draft))
    }

    /// Where the cursor is — or at the end — in the line as it is.
    private func insert(inline text: String) {
        var at = draft.endIndex
        if let selection, case .selection(let range) = selection.indices {
            at = range.upperBound
        }
        draft.insert(contentsOf: text, at: at)
        selection = TextSelection(insertionPoint: draft.index(at, offsetBy: text.count))
    }

    /// On a line of its own, where the cursor is — or at the end.
    private func insert(_ line: String) {
        var at = draft.endIndex
        if let selection, case .selection(let range) = selection.indices {
            at = range.upperBound
        }
        let before = at == draft.startIndex || draft[draft.index(before: at)] == "\n" ? "" : "\n"
        let after = at < draft.endIndex && draft[at] == "\n" ? "" : "\n"
        let text = before + line + after
        draft.insert(contentsOf: text, at: at)
        let end = draft.index(at, offsetBy: text.count)
        selection = TextSelection(insertionPoint: end)
    }

    /// `[[…]]`, `{{…}}` and `![[…]]` as the note reads them in `model`'s window: what it puts in and draws is
    /// read in the tree that window has open, whatever other windows have. `outside`: main's detail, for a card
    /// of the board's (`AppModel.outsideDetail`) — a path in full naming one of
    /// main's places is found there, and opened in main.
    static func refs(_ note: SchemaNode, _ detail: ProjectDetail, model: AppModel, outside: ProjectDetail? = nil,
                     open: @escaping (String, String?) -> Void) -> MarkdownRefs {
        let embeds: NoteEmbed.Source = { [weak model] project, path, option, section in
            model?.embedDiagram(project, path, option, section) ?? .failure(NoteEmbed.Problem(why: L10n[.Docs.embedNoProject]))
        }
        let values: NoteValues.Source = { [weak model] project, paths, section in
            model?.insertedValues(project, paths, section) ?? [:]
        }
        let directory = detail.directory
        let base = directory.sectionId(of: note)
        let seen = NoteEmbed.view(detail, for: note)
        func resolved(_ raw: String) -> PathHit {
            let here = resolvePlace(detail, raw, from: note, directory: directory)
            guard !here.ok, let outside, PathText.hasSection(raw) else { return here }
            let there = resolvePlace(outside, raw)
            return there.ok ? there : here
        }
        return MarkdownRefs(
            exists: { resolved($0).ok },
            values: { values(detail.project.id, $0, base) },
            open: { open($0, base) },
            embed: { NoteEmbed.block($0, of: note, in: seen, from: embeds) },
            // Why one is struck through, on the pointer: the sections that have the name,
            // and that a card ghost would let it be written by its name alone.
            problem: { resolved($0).hint },
            // All of it is read from the project as read, and from the note's place in it, in the screen's words.
            stamp: "\(detail.stamp) \(outside?.stamp ?? 0) \(note.id) \(Language.current)")
    }
}
