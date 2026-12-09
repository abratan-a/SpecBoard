import SwiftUI

/// A stackdoc opened — its card editor (`specboard://SpecBoard/Docs/Design:CardKinds`「スタックドキュメント」): on
/// top the selector of its versions, the one open chosen there (how it looks: no commit), with a
/// version added on top, the one open let go of and moved up or down; under it the version open read
/// — its heading and its body, its `![[…]]` drawn — or its body written, as a freedoc's is. The
/// version's name, key and heading are written in the property panel.
struct StackDocEditor: View {
    var model: AppModel
    var doc: SchemaNode
    var editable: Bool
    /// Follow a `[[path]]` written in the version, from the card's section.
    var onOpenPath: (String, String?) -> Void

    /// The version open being written (「編集」) rather than read: the model's, which the find bar and the menu read.
    private var writing: Bool { model.writing == doc.id }
    @State private var draft = ""
    /// The card and the version `draft` was taken from: a draft is only ever saved back to it.
    @State private var draftOf: (card: String, version: String)?
    @State private var selection: TextSelection?
    /// What the preview beside it shows of `draft`: the draft once typing stops.
    @State private var preview = DraftPreview()
    @State private var adding = false
    @State private var newKey = ""
    @State private var deleting = false

    /// The version open; while the card is compared, the one shown compared (`AppModel.comparedVersion`).
    private var open: StackVersion? {
        model.comparedVersion(doc.id).flatMap { name in doc.versions.first { $0.name == name } } ?? doc.openVersion
    }
    private var openIndex: Int? { open.flatMap { version in doc.versions.firstIndex { $0.name == version.name } } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            CompareBand(model: model, card: doc)
            versionBar
            Divider()
            if let compared = model.compared(doc.id), let detail = model.detail {
                // The version shown compared with the same version in main, read only.
                ComparedDocument(model: model, compared: compared, refs: refs(detail))
            } else {
                content
                    .overlay(alignment: .topTrailing) { FindBarView(model: model, card: doc.id) }
            }
        }
        .onDisappear { save() }
        .onChange(of: open?.name) { _, _ in
            // Another version shown: the find bar's word is looked for in it from the first place.
            model.findFromTheStart(doc.id)
        }
        .onChange(of: doc.openVersion?.name) { _, _ in
            // Another version open: what was written goes to the one it was taken from. Not one shown compared:
            // writing goes on in the version open once the compare ends.
            if writing { finishWriting() }
        }
        // Read again from elsewhere (a document opened from the nav panel's `text:`): what was written is saved.
        .onChange(of: writing) { _, now in
            if !now { save() }
        }
        .alert(L10n[.Docs.versionAdd], isPresented: $adding) {
            TextField(L10n[.Docs.versionKeyPlaceholder], text: $newKey)
            Button(L10n[.Common.actionAdd]) {
                let key = newKey.trimmingCharacters(in: .whitespaces)
                guard !key.isEmpty else { return }
                save()
                model.writing = nil
                model.addVersion(doc.id, key: key)
            }
            Button(L10n[.Common.actionCancel], role: .cancel) {}
        } message: {
            Text(L10n[.Docs.versionAddMessage])
        }
        .confirmationDialog(L10n[.Docs.versionDeleteTitle(open?.key ?? "")], isPresented: $deleting) {
            Button(L10n[.Common.actionDelete], role: .destructive) {
                guard let open else { return }
                draftOf = nil
                model.writing = nil
                model.deleteVersion(doc.id, open.name)
            }
            // Said, as every window's: one left to the system is said in English.
            Button(L10n[.Common.actionCancel], role: .cancel) {}
        } message: {
            Text(L10n[.Docs.versionDeleteMessage])
        }
    }

    // MARK: - Above

    private var header: some View {
        CardBar(kind: doc.kind, name: doc.name, label: doc.label) {
            EmptyView()
        } tools: {
            if writing, let detail = model.detail { pickers(detail) }
            if !model.isComparing(doc.id) {
                Picker("", selection: Binding.choice({ writing }, { $0 ? startWriting() : finishWriting() })) {
                    BarLabel(title: L10n[.Docs.modeView], systemImage: "eye").tag(false)
                    BarLabel(title: L10n[.Common.actionEdit], systemImage: "pencil").tag(true)
                }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
                .disabled(!editable || open == nil)
                .help(L10n[.Docs.modeStackHelp])
            }
            CardTools(model: model, card: doc, editable: editable, writing: nil) {
                model.open(.card($0))
            }
        }
        .font(.app(11))
        .padding(.horizontal, 14).padding(.vertical, 8)
    }

    /// The selector of its versions, and what is done to them.
    private var versionBar: some View {
        HStack(spacing: 8) {
            Text(L10n[.Docs.versionLabel]).font(.app(11)).foregroundStyle(.secondary)
            if doc.versions.isEmpty {
                Text(L10n[.Docs.versionNone]).font(.app(11.5)).foregroundStyle(.secondary)
            } else {
                ChoiceMenu(options: doc.versions.map { ($0.name, $0.key) },
                           selection: Binding(get: { open?.name ?? "" },
                                              set: { name in
                                                  guard name != open?.name else { return }
                                                  // Compared, another version is shown compared, the one open
                                                  // left as it is.
                                                  if model.isComparing(doc.id) {
                                                      model.compareVersion(name)
                                                  } else {
                                                      model.openVersion(doc.id, name)
                                                  }
                                              }))
                    .fixedSize()
                .disabled(!model.canSetLooks && !model.isComparing(doc.id))
                .help(L10n[.Docs.versionSelectHelp])
            }
            Spacer(minLength: 8)
            if editable {
                Button { newKey = ""; adding = true } label: { BarLabel(title: L10n[.Docs.versionAdd], systemImage: "plus", markWhenWide: true) }
                    .help(L10n[.Docs.versionAddHelp])
                Button { if let open { keep(); model.moveVersion(doc.id, open.name, by: -1) } } label: {
                    BarLabel(title: L10n[.Common.actionMoveUp], systemImage: "arrow.up", markWhenWide: true)
                }
                .disabled((openIndex ?? 0) == 0)
                .help(L10n[.Docs.versionMoveUpHelp])
                Button { if let open { keep(); model.moveVersion(doc.id, open.name, by: 1) } } label: {
                    BarLabel(title: L10n[.Common.actionMoveDown], systemImage: "arrow.down", markWhenWide: true)
                }
                .disabled(openIndex.map { $0 >= doc.versions.count - 1 } ?? true)
                .help(L10n[.Docs.versionMoveDownHelp])
                Button(role: .destructive) { deleting = true } label: { BarLabel(title: L10n[.Common.actionDelete], systemImage: "trash", markWhenWide: true) }
                    .disabled(open == nil)
                    .help(L10n[.Docs.versionDeleteHelp])
            }
        }
        .controlSize(.small)
        .font(.app(11))
        .padding(.horizontal, 14).padding(.vertical, 6)
    }

    // MARK: - The version open

    @ViewBuilder
    private var content: some View {
        if let open {
            if writing {
                HStack(spacing: 0) {
                    TextEditor(text: $draft, selection: $selection)
                        .font(.app(13, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .padding(12)
                        .frame(maxWidth: .infinity)
                        // Written in from elsewhere too (the model's): the version open as it is now is what is written.
                        .onAppear {
                            take()
                            preview.show(draft)
                        }
                        .onChange(of: draft) { _, typed in preview.type(typed) }
                    Divider()
                    ScrollView {
                        if let detail = model.detail {
                            MarkdownView(text: StackVersion(name: open.name, key: open.key, heading: open.heading, body: preview.text).page,
                                         size: 13, refs: refs(detail))
                                .padding(.horizontal, 20).padding(.vertical, 16)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            } else if let detail = model.detail {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        MarkdownView(text: open.page, size: 13, refs: refs(detail),
                                     find: model.finds[doc.id], found: { [model, id = doc.id] in model.found(id, word: $0, count: $1, current: $2) })
                        if open.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            HStack(spacing: 10) {
                                Text(L10n[.Docs.versionNoBody]).foregroundStyle(.secondary)
                                if editable { Button(L10n[.Docs.versionWrite]) { startWriting() } }
                            }
                        }
                    }
                    .padding(.horizontal, 24).padding(.vertical, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        } else {
            VStack(spacing: 10) {
                Text(L10n[.Docs.versionNone]).foregroundStyle(.secondary)
                if editable { Button(L10n[.Docs.versionAdd]) { newKey = ""; adding = true } }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func refs(_ detail: ProjectDetail) -> MarkdownRefs {
        NoteEditor.refs(doc, detail, model: model, outside: model.isBoardOpen ? model.outsideDetail : nil, open: onOpenPath)
    }

    /// A link or a diagram put in where the cursor is, each picked from the project.
    private func pickers(_ detail: ProjectDetail) -> some View {
        HStack(spacing: 6) {
            PathPickButton(title: L10n[.Docs.insertLink], compactImage: "link", detail: detail, owner: doc, wanted: .mention,
                           outside: model.isBoardOpen ? model.outsideDetail : nil) { path in
                insert(inline: "[[\(path)]]")
            }
            .help(L10n[.Docs.insertLinkHelp])
            PathPickButton(title: L10n[.Docs.insertDiagram], compactImage: "photo.on.rectangle", detail: detail, owner: doc, wanted: .embed) { path in
                insert("![[\(path)]]")
            }
            .help(L10n[.Docs.insertDiagramHelp])
        }
        .fixedSize()
    }

    private func startWriting() {
        guard open != nil else { return }
        take()
        model.writing = doc.id
    }

    /// The version open as it is now, to be written.
    private func take() {
        guard draftOf == nil, let open else { return }
        draft = open.body
        draftOf = (doc.id, open.name)
        selection = nil
        model.unsaved[doc.id] = { save() }
    }

    private func finishWriting() {
        save()
        model.writing = nil
    }

    private func save() {
        keep()
        if let taken = draftOf { model.unsaved[taken.card] = nil }
        draftOf = nil
    }

    /// What is written so far put in its version, the writing going on: a version moved keeps its name, and
    /// what is typed after is put in it too.
    private func keep() {
        guard let taken = draftOf,
              let current = model.schema(taken.card)?.versions.first(where: { $0.name == taken.version }),
              current.body != draft else { return }
        model.updateVersion(taken.card, taken.version, ["body": draft])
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
        selection = TextSelection(insertionPoint: draft.index(at, offsetBy: text.count))
    }
}
