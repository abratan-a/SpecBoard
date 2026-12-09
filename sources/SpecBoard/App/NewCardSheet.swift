import SwiftUI

/// A new card in the section on screen (`AppModel.newSchemaRequest`): its name, the name people read, its kind — and a
/// data card's or a table's shape, a frame's ui section.
struct NewCardSheet: View {
    var model: AppModel
    var request: AppModel.NewSchemaRequest

    static let width: CGFloat = 420

    /// Why the card asked for was refused, said under its name until the name is changed.
    @State private var draftRefusal: String?
    @State private var draftSchemaName = ""
    @State private var draftSchemaLabel = ""
    @State private var draftSchemaKind = SchemaKind.entity.rawValue
    /// A data card's shape chosen (its id).
    @State private var draftShape = ""
    /// The ui section a new frame is to hold, by id.
    @State private var draftFrameTarget = ""

    /// The kinds a new card can be here: what the section on screen holds — any, in
    /// the free section — the project's own kinds too (`AppModel.offeredKinds`).
    private var offeredKinds: [String] { model.offeredKinds }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n[.Root.newCardTitle]).font(.app(13, weight: .semibold))
            if let section = model.shownSection, let detail = model.detail, detail.sections.count > 1 {
                Text(L10n[.Root.newCardInSection(detail.directory.shownFromTop(section: section.id))])
                    .font(.app(11)).foregroundStyle(.secondary)
            }
            TextField(L10n[.Root.newCardNamePlaceholder], text: $draftSchemaName)
                .textFieldStyle(.roundedBorder)
                .font(.app(12, design: .monospaced))
                .frame(width: 300)
                .onChange(of: draftSchemaName) { draftRefusal = nil }
            if let draftRefusal {
                Text(draftRefusal).font(.app(10.5)).foregroundStyle(.red)
                    .frame(width: 300, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            TextField(L10n[.Root.newCardLabelPlaceholder], text: $draftSchemaLabel)
                .textFieldStyle(.roundedBorder)
                .frame(width: 300)
            // Side by side while they fit the sheet, else a menu: the sheet keeps its width however many kinds the
            // section holds. Side by side and on the button a kind is said by its name, as a badge with its label
            // takes the room of two; the menu says the badge. A data card or a table is made by choosing its
            // shape too.
            FittingChoice(options: offeredKinds.map { FittingChoice.Option($0, model.detail?.cardKinds[$0]?.badge ?? $0, short: $0) },
                          selection: $draftSchemaKind, segmented: true)
            if AppModel.asksForShape(draftSchemaKind) {
                shapePicker()
            }
            if draftSchemaKind == SchemaKind.frame.rawValue {
                HStack(spacing: 6) {
                    Text(L10n[.Root.frameTargetTitle]).font(.app(11)).foregroundStyle(.secondary)
                    FrameTargetPicker(model: model, at: model.shownSectionKey, chosen: draftFrameTarget) { draftFrameTarget = $0 }
                }
            }
            HStack {
                Spacer()
                Button(L10n[.Common.actionCancelDialog]) { model.newSchemaRequest = nil }
                    .keyboardShortcut(.cancelAction)
                Button(L10n[.Common.actionAddItem]) {
                    let refused = model.refusal {
                        if draftSchemaKind == SchemaKind.instance.rawValue {
                            model.createInstance(name: draftSchemaName, label: draftSchemaLabel, shape: draftShape)
                        } else if draftSchemaKind == SchemaKind.table.rawValue {
                            model.createTable(name: draftSchemaName, label: draftSchemaLabel, shape: draftShape)
                        } else if draftSchemaKind == SchemaKind.frame.rawValue {
                            model.createFrame(name: draftSchemaName, label: draftSchemaLabel, target: draftFrameTarget)
                        } else {
                            model.createSchema(name: draftSchemaName, label: draftSchemaLabel, kindName: draftSchemaKind)
                        }
                    }
                    if let refused {
                        draftRefusal = refused
                    } else {
                        model.newSchemaRequest = nil
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(PathText.nameProblem(PathText.trimmed(draftSchemaName)) != nil
                          || (AppModel.asksForShape(draftSchemaKind) && draftShape.isEmpty)
                          || (draftSchemaKind == SchemaKind.frame.rawValue && draftFrameTarget.isEmpty))
            }
        }
        .padding(18)
        // As wide wherever it is opened and as it is typed in: a sheet as wide as what it holds took the width of
        // the kinds side by side, and changed it as they were laid out again.
        .frame(width: Self.width, alignment: .leading)
        .onAppear {
            draftSchemaName = ""
            draftSchemaLabel = ""
            let offered = offeredKinds
            draftShape = model.instanceShapes.first?.id ?? ""
            draftFrameTarget = model.frameTargets(at: model.shownSectionKey).first?.id ?? ""
            draftSchemaKind = request.kind.map(\.rawValue).flatMap { offered.contains($0) ? $0 : nil }
                ?? offered.first ?? SchemaKind.entity.rawValue
        }
    }

    /// The project's entities and values to make a data card of, or a table of their data, by their
    /// sections (none of the enums, stores, flows or documents).
    private func shapePicker() -> some View {
        let shapes = model.instanceShapes
        let sections = shapes.map(\.section).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return HStack(spacing: 6) {
            Text(L10n[.Root.shapeTitle]).font(.app(11)).foregroundStyle(.secondary)
            Picker("", selection: $draftShape) {
                ForEach(sections, id: \.self) { section in
                    Section(section) {
                        ForEach(shapes.filter { $0.section == section }, id: \.id) { shape in
                            Text(shape.path).tag(shape.id)
                        }
                    }
                }
            }
            .labelsHidden().pickerStyle(.menu).fixedSize()
            .help(L10n[.Root.shapeHelp])
            if shapes.isEmpty {
                Text(L10n[.Root.shapeNone]).font(.app(11)).foregroundStyle(.secondary)
            }
        }
    }
}
