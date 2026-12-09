//! A field one of several shapes (`specboard://SpecBoard/Docs/Design:CardKinds`「形どうしの和」): two
//! embedding lines or more from it, or lines that say for which value of the card's discriminator each
//! is the shape (`when`). The shapes are the lines' cards in the lines' order; which one a value is
//! read by is the line whose `when` the discriminator meets, else the one a tag inside the shapes
//! names, else the first the value fits (`instances::member_for`). What the lines say against each
//! other is refused when they are written; what the discriminator's values say against them is the
//! inspection's.

use crate::export::Project;
use crate::kinds::Base;
use crate::model::{Card, Connection, Field};
use crate::text::{Keyed, List};
use serde_json::Value;
use std::collections::{HashMap, HashSet};

/// The shapes a field is one of, those the project has, in its lines' order: the one it embeds,
/// for one line; none for a field that embeds nothing.
pub(crate) fn members<'a>(project: &Project<'a>, field: &Field) -> Vec<&'a Card> {
    if !field.is_ref() {
        return Vec::new();
    }
    field.shapes().filter_map(|id| project.card(id)).collect()
}

/// A union's tag: a field every member has, required, its value a text fixed to one of the member's
/// own (`method`: card, bank) — its name and each member's value, in the members' order. None for
/// fewer than two members, a member not an entity nor a value, or no such field.
pub(crate) fn tag<'a>(members: &[&'a Card]) -> Option<(&'a str, Vec<&'a str>)> {
    if members.len() < 2
        || members
            .iter()
            .any(|m| m.kind != "entity" && m.kind != "value")
    {
        return None;
    }
    let fixed = |card: &'a Card, name: &str| -> Option<&'a str> {
        card.fields
            .iter()
            .find(|f| f.name == name && f.is_required && !f.is_array)
            .and_then(Field::fixed)
            .and_then(Value::as_str)
    };
    members[0].fields.iter().find_map(|first| {
        let values = members
            .iter()
            .map(|m| fixed(m, &first.name))
            .collect::<Option<Vec<&str>>>()?;
        let apart = values.iter().collect::<HashSet<_>>().len() == values.len();
        apart.then_some((first.name.as_str(), values))
    })
}

/// Values said as one of them: `card か bank`, `card・bank か cash`.
pub(crate) fn either(values: &[&str]) -> Keyed {
    match values.split_last() {
        Some((last, rest)) if !rest.is_empty() => {
            keyed!("unions.either", list = List::of(rest.iter()), last = *last)
        }
        _ => keyed!(
            "unions.one",
            value = values.first().copied().unwrap_or_default()
        ),
    }
}

/// The value of the discriminator a line's `when` is met by (`equals`), and the field it names.
fn when_of(line: &Connection) -> Option<(&str, &str)> {
    let when = line.fields.get("when")?;
    Some((
        when.get("field")
            .and_then(Value::as_str)
            .unwrap_or_default(),
        when.get("equals")
            .and_then(Value::as_str)
            .unwrap_or_default(),
    ))
}

/// What a card's embedding lines say against each other and against the card, field by field: two
/// kinds of embedding line from one field; a union's member that is not an entity nor a value; `when`
/// on some of a field's lines and not on the others, on a field inside another, naming a field that is
/// not the card's discriminator, or a value twice; a field with `when` on its lines that has
/// `variants` (where it is is said by the `when` values).
pub(crate) fn line_misfits(project: &Project, card: &Card) -> Vec<Keyed> {
    let mut out = Vec::new();
    let mut froms: Vec<&str> = Vec::new();
    for line in &card.connections {
        if !line.from.is_empty()
            && project
                .defs
                .line(&line.line)
                .is_some_and(|d| d.base == Base::Embed)
            && !froms.contains(&line.from.as_str())
        {
            froms.push(&line.from);
        }
    }
    for from in froms {
        let lines: Vec<&Connection> = card
            .connections
            .iter()
            .filter(|l| {
                l.from == from
                    && project
                        .defs
                        .line(&l.line)
                        .is_some_and(|d| d.base == Base::Embed)
            })
            .collect();
        let mut kinds: Vec<&str> = Vec::new();
        for line in &lines {
            if !kinds.contains(&line.line.as_str()) {
                kinds.push(&line.line);
            }
        }
        if kinds.len() > 1 {
            out.push(keyed!(
                "unions.line.kinds",
                from,
                first = kinds[0],
                second = kinds[1]
            ));
        }
        if lines.len() > 1 {
            let mut said: HashSet<&str> = HashSet::new();
            for to in lines.iter().filter_map(|l| l.to.as_deref()) {
                if let Some(member) = project.card(to)
                    && member.kind != "entity"
                    && member.kind != "value"
                    && said.insert(&member.id)
                {
                    out.push(keyed!(
                        "unions.line.member",
                        card = project.full(member),
                        kind = member.kind
                    ));
                }
            }
        }
        let whens: Vec<Option<(&str, &str)>> = lines.iter().map(|l| when_of(l)).collect();
        if !whens.iter().any(Option::is_some) {
            continue;
        }
        if whens.iter().any(Option::is_none) {
            out.push(keyed!("unions.when.all", from));
        }
        if crate::pathtext::names(from).len() > 1 {
            out.push(keyed!("unions.when.nested", from));
        }
        match card.discriminator.as_deref() {
            None => out.push(keyed!(
                "unions.when.noDiscriminator",
                card = project.full(card)
            )),
            Some(d) => {
                let mut wrong: Vec<&str> = Vec::new();
                for (field, _) in whens.iter().flatten() {
                    if *field != d && !wrong.contains(field) {
                        wrong.push(field);
                        out.push(keyed!("unions.when.field", d, written = *field));
                    }
                }
            }
        }
        let mut seen: HashSet<&str> = HashSet::new();
        for (_, equals) in whens.iter().flatten() {
            if !seen.insert(equals) {
                out.push(keyed!("unions.when.twice", equals = *equals));
            }
        }
        if card
            .fields
            .iter()
            .any(|f| crate::pathtext::quote(&f.name) == from && !f.variants.is_empty())
        {
            out.push(keyed!("unions.when.variants"));
        }
    }
    out
}

/// What a card's discriminator says against what it is told by, as the inspection's `cardProblems`:
/// a discriminator naming no field of the card; a field's `variants` value and an embedding line's
/// `when` value that the discriminator does not take (the values of the enum it embeds, an open one
/// taking any). Where each is (the card, the field), and why.
pub(crate) fn discriminator_problems(project: &Project, card: &Card) -> Vec<(String, Keyed)> {
    let mut out = Vec::new();
    let Some(d) = card.discriminator.as_deref() else {
        return out;
    };
    let full = project.full(card);
    let Some(field) = card.fields.iter().find(|f| f.name == d) else {
        out.push((full, keyed!("unions.problem.noField", d)));
        return out;
    };
    let Some(choices) = field
        .ref_schema_id
        .as_deref()
        .filter(|_| field.is_ref())
        .and_then(|id| project.card(id))
        .filter(|c| c.kind == "enum" && !c.enum_open)
    else {
        return out;
    };
    let values: Vec<&str> = choices.values.iter().map(|v| v.value.as_str()).collect();
    let takes = |v: &str| values.contains(&v);
    let at = |name: &str| format!("{full}.{}", crate::pathtext::quote(name));
    for f in card.fields.iter().filter(|f| f.name != d) {
        for v in f.variants.iter().filter(|v| !takes(v)) {
            out.push((
                at(&f.name),
                keyed!(
                    "unions.problem.variant",
                    value = v,
                    d,
                    values = List::of(values.iter())
                ),
            ));
        }
    }
    for line in &card.connections {
        let Some((_, equals)) = when_of(line) else {
            continue;
        };
        if takes(equals)
            || !project
                .defs
                .line(&line.line)
                .is_some_and(|def| def.base == Base::Embed)
        {
            continue;
        }
        let to = line
            .to
            .as_deref()
            .and_then(|id| project.card(id))
            .map(|c| project.full(c))
            .unwrap_or_default();
        out.push((
            format!("{full}.{}", line.from),
            keyed!(
                "unions.problem.when",
                to,
                value = equals,
                d,
                values = List::of(values.iter())
            ),
        ));
    }
    out
}

/// A card written whose field with `when` on its embedding lines has `variants`: refused, as a line
/// written so is (`line_misfits`). Asked only of a card that has a line with `when`.
pub(crate) fn require_no_variants(
    tx: &crate::write::Tx,
    scope: &super::cards::Scope,
    doc: &serde_json::Map<String, Value>,
) -> Result<(), String> {
    let says_when = doc
        .get("connections")
        .and_then(Value::as_array)
        .is_some_and(|lines| lines.iter().any(|l| l.pointer("/fields/when").is_some()));
    if !says_when {
        return Ok(());
    }
    let id = doc.get("id").and_then(Value::as_str).unwrap_or_default();
    let seen = super::Seen::in_tx(tx, scope)?;
    let project = seen.project();
    let Some(card) = project.card(id).filter(|c| c.id == id) else {
        return Ok(());
    };
    if card
        .fields
        .iter()
        .any(|f| f.when_field().is_some() && !f.variants.is_empty())
    {
        return Err(text!("unions.when.variants"));
    }
    Ok(())
}

/// A shape's document with its discriminator, and its lines' `when` that name it, named as the field
/// is now: the card as it was (`before`) gives the field, `now` each field's name by its id. How many
/// names changed.
pub(crate) fn discriminator_followed(
    before: &Card,
    doc: &mut Value,
    now: &HashMap<String, String>,
) -> usize {
    let Some(old) = before.discriminator.as_deref() else {
        return 0;
    };
    let Some(next) = before
        .fields
        .iter()
        .find(|f| f.name == old)
        .and_then(|f| now.get(&f.id))
        .filter(|n| n.as_str() != old)
    else {
        return 0;
    };
    let mut count = 0;
    if let Some(said) = doc.pointer_mut("/fields/discriminator")
        && said.as_str() == Some(old)
    {
        *said = next.clone().into();
        count += 1;
    }
    for line in doc
        .get_mut("connections")
        .and_then(Value::as_array_mut)
        .into_iter()
        .flatten()
    {
        if let Some(field) = line.pointer_mut("/fields/when/field")
            && field.as_str() == Some(old)
        {
            *field = next.clone().into();
            count += 1;
        }
    }
    count
}
