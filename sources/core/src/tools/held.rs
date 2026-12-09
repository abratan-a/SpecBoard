//! What an entity's or a value's fields hold their values to, held to the project once a card is
//! written (`specboard://SpecBoard/Docs/Design:CardKinds`): each key on a type that takes it — a range on a
//! number, a length on a text, a count on an array, the field read with its lines (an embedded field is
//! of the card it embeds); a default a value the field takes, asked again only of the fields the write
//! changed (a value made wrong by another card's change, an enum's value let go of, is the
//! inspection's to say); an index's fields there, asked when the indexes are written (a field let go
//! of after is a broken path). What the document says by itself is `kinds::held`'s.

use super::Seen;
use super::cards::Scope;
use super::walk::{Place, walk};
use crate::export::Project;
use crate::model::{Card, Field};
use crate::write::Tx;
use serde_json::{Map, Value};
use std::collections::HashSet;

/// The types a range is written on.
const NUMBERS: [&str; 3] = ["int", "float", "decimal"];
/// The types a length is written on.
const TEXTS: [&str; 4] = ["string", "text", "url", "email"];

/// The keys of a field row that say nothing of the values it takes: a change of only these does not
/// ask its default again.
const SAID_ONLY: [&str; 3] = ["name", "label", "description"];

fn holds_fields(doc: &Map<String, Value>) -> bool {
    matches!(
        doc.get("kind").and_then(Value::as_str),
        Some("entity" | "value")
    )
}

/// A card's document as it is before a write: what `require_held` compares the one written with. None
/// for a card of a kind with no fields.
pub(crate) fn before(
    tx: &Tx,
    scope: &Scope,
    doc: &Map<String, Value>,
) -> Result<Option<Map<String, Value>>, String> {
    if !holds_fields(doc) {
        return Ok(None);
    }
    let id = doc.get("id").and_then(Value::as_str).unwrap_or_default();
    Ok(tx
        .seen(crate::write::Table::Cards, &scope.project, &scope.tree, id)?
        .and_then(|s| s.doc()))
}

/// The field rows of a document by id, each its keys but those that say nothing of its values.
fn rows_by_id(doc: Option<&Map<String, Value>>) -> std::collections::HashMap<String, Value> {
    fn walk(list: &Value, out: &mut std::collections::HashMap<String, Value>) {
        for row in list.as_array().into_iter().flatten() {
            if let Some(id) = row.get("id").and_then(Value::as_str) {
                let mut kept = row
                    .get("fields")
                    .and_then(Value::as_object)
                    .cloned()
                    .unwrap_or_default();
                kept.retain(|k, v| !SAID_ONLY.contains(&k.as_str()) && !v.is_null());
                out.insert(id.to_string(), Value::Object(kept));
            }
            if let Some(inner) = row.pointer("/rows/fields") {
                walk(inner, out);
            }
        }
    }
    let mut out = std::collections::HashMap::new();
    if let Some(list) = doc
        .and_then(|d| d.get("rows"))
        .and_then(|r| r.get("fields"))
    {
        walk(list, &mut out);
    }
    out
}

fn indexes_of(doc: Option<&Map<String, Value>>) -> Option<&Value> {
    doc?.get("fields")?.get("indexes").filter(|v| !v.is_null())
}

/// A written card's fields held to the project as it is now (`doc` put already): its keys to its
/// types, a default the write brings or changes to its field, its indexes, when written, to its
/// fields. `before`: the card's document before the write (`before`).
pub(crate) fn require_held(
    tx: &Tx,
    scope: &Scope,
    doc: &Map<String, Value>,
    before: Option<&Map<String, Value>>,
) -> Result<(), String> {
    if !holds_fields(doc) {
        return Ok(());
    }
    let now = rows_by_id(Some(doc));
    let was = rows_by_id(before);
    let held = |row: &Value| {
        crate::kinds::HELD_KEYS[1..]
            .iter()
            .any(|k| row.get(*k).is_some())
    };
    let asked: HashSet<&str> = now
        .iter()
        .filter(|(id, row)| row.get("default").is_some() && was.get(*id) != Some(row))
        .map(|(id, _)| id.as_str())
        .collect();
    let indexes = indexes_of(Some(doc)) != indexes_of(before) && indexes_of(Some(doc)).is_some();
    if asked.is_empty() && !indexes && !now.values().any(held) {
        return Ok(());
    }
    let id = doc.get("id").and_then(Value::as_str).unwrap_or_default();
    let seen = Seen::in_tx(tx, scope)?;
    let project = seen.project();
    let Some(card) = project.card(id) else {
        return Ok(());
    };
    let mut refused: Vec<String> = Vec::new();
    super::check::walk_fields(&card.fields, &mut |field, names| {
        refused.extend(type_misfits(&project, field, names));
        if asked.contains(field.id.as_str())
            && let Some(why) = super::instances::default_misfit(&project, card, field)
        {
            refused.push(text!(
                "fields.held.defaultRefused",
                path = format!("{}.{}", project.full(card), dotted(names)),
                value = default_text(field),
                why
            ));
        }
    });
    if indexes {
        refused.extend(missing_index_fields(&project, card));
    }
    if refused.is_empty() {
        Ok(())
    } else {
        Err(refused.join("\n"))
    }
}

fn dotted(names: &[String]) -> String {
    crate::pathtext::join_names(names.iter().map(String::as_str))
}

/// A default as it is said: its JSON.
fn default_text(field: &Field) -> String {
    field
        .default_value
        .as_ref()
        .map(|v| crate::export::sorted(v).to_string())
        .unwrap_or_default()
}

/// The keys a field holds that its type does not take, each said with how to take it away.
fn type_misfits(project: &Project, field: &Field, names: &[String]) -> Vec<String> {
    let mut out = Vec::new();
    let name = dotted(names);
    let kind = super::instances::type_label(project, field);
    let typed = |types: &[&str]| !field.is_ref() && types.contains(&field.kind.as_str());
    for (key, there, takes, types) in [
        (
            "minimum",
            field.minimum.is_some(),
            typed(&NUMBERS),
            &NUMBERS[..],
        ),
        (
            "maximum",
            field.maximum.is_some(),
            typed(&NUMBERS),
            &NUMBERS[..],
        ),
        (
            "minLength",
            field.min_length.is_some(),
            typed(&TEXTS),
            &TEXTS[..],
        ),
        (
            "maxLength",
            field.max_length.is_some(),
            typed(&TEXTS),
            &TEXTS[..],
        ),
    ] {
        if there && !takes {
            out.push(text!(
                "fields.held.typeOnly",
                key,
                types = crate::text::List::of(types),
                field = name,
                fieldType = kind
            ));
        }
    }
    for (key, there) in [
        ("minItems", field.min_items.is_some()),
        ("maxItems", field.max_items.is_some()),
    ] {
        if there && !field.is_array {
            out.push(text!(
                "fields.held.arrayOnly",
                key,
                field = name,
                fieldType = kind
            ));
        }
    }
    out
}

/// The names an entity's indexes give that lead to no field of it, each walked as a rule's names are
/// (a name with dots a field a step, into the card a field embeds on the way).
fn missing_index_fields(project: &Project, card: &Card) -> Vec<String> {
    let mut out = Vec::new();
    for index in &card.indexes {
        for name in &index.fields {
            if !leads_to_field(project, card, name) {
                out.push(text!("fields.held.indexField", name, card = card.name));
            }
        }
    }
    out
}

/// Whether a name an index gives (`profile.locale`) leads to a field of the card, each of its steps
/// one.
pub(crate) fn leads_to_field(project: &Project, card: &Card, name: &str) -> bool {
    let steps: Vec<String> = name
        .split('.')
        .map(|n| crate::pathtext::quote(n).into_owned())
        .collect();
    walk(card, &steps, project, true).is_ok_and(|walked| {
        matches!(walked.place, Place::Field(_)) && walked.fields.len() == steps.len()
    })
}

/// The fields of a shape whose defaults it does not take now (`inspection_list`'s `cardProblems`):
/// where each is (`Schemas:Config.port`) and why.
pub(crate) fn default_problems(
    project: &Project,
    card: &Card,
) -> Vec<(String, crate::text::Keyed)> {
    let mut out = Vec::new();
    super::check::walk_fields(&card.fields, &mut |field, names| {
        if let Some(why) = super::instances::default_misfit(project, card, field) {
            out.push((
                format!("{}.{}", project.full(card), dotted(names)),
                keyed!(
                    "fields.held.defaultProblem",
                    value = default_text(field),
                    why
                ),
            ));
        }
    });
    out
}
