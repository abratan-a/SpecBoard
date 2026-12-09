import SwiftUI

/// A card opened: the card editor its kind has (`specboard://SpecBoard/Docs/Design:Overview` §13).
struct OpenCardEditor: View {
    var model: AppModel
    var card: SchemaNode
    /// What a card editor draws from: the whole project (`ContentView.editorDetail`).
    var detail: ProjectDetail

    var body: some View {
        switch card.kind {
        case .flow, .action:
            FlowEditor(model: model, flow: card, detail: detail, editable: model.editable(card.id))
        case .note, .freedoc, .task:
            NoteEditor(model: model, note: card, editable: model.editable(card.id)) { model.open(path: $0, from: $1) }
        case .structdoc:
            FormatDocEditor(model: model, doc: card, editable: model.editable(card.id))
        case .stackdoc:
            StackDocEditor(model: model, doc: card, editable: model.editable(card.id)) { model.open(path: $0, from: $1) }
        case .spec:
            SpecEditor(model: model, doc: card, editable: model.editable(card.id)) { model.open(path: $0, from: $1) }
        case .instance:
            InstanceEditor(model: model, card: card, editable: model.editable(card.id))
        case .table:
            TableEditor(model: model, card: card, editable: model.editable(card.id))
        case .svg, .html:
            PageCardEditor(model: model, card: card, editable: model.editable(card.id))
        case .goal:
            // A section card, as a flow is: its card map (the cards it holds are read from the
            // whole project, wherever their section is).
            GoalEditor(model: model, goal: card, detail: detail, editable: model.editable(card.id))
        case .custom where card.ownKind == WorkDirIds.fileKind:
            // A working directory's file: what it holds, read only.
            FileView(model: model, card: card)
        case .custom:
            // A kind the project defines: by its definition (`opens`) — a container on its card map, its
            // body as a note's is written (`markdown`; its other fields in the property panel, as a
            // task's), its fields and rows otherwise.
            if card.kindDef?.opensAsNote == true {
                NoteEditor(model: model, note: card, editable: model.editable(card.id)) { model.open(path: $0, from: $1) }
            } else {
                OwnCardEditor(model: model, card: card, detail: detail, editable: model.editable(card.id))
            }
        default:
            CardEditor(model: model, schema: card, editable: model.editable(card.id)) { id in
                model.open(.card(id))
            }
        }
    }
}
