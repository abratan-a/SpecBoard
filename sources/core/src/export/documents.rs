//! Notes and documents as Markdown files (`DocumentExport`, `NoteEmbed`, `FormatRender`
//! in the Swift app): a body as it is; a structdoc its title, each item a heading as
//! deep as it is with its path under it as a comment, and each row what it says — a card's
//! table under the way to the card. A `![[…]]` becomes a mermaid block, a
//! `{{…}}` its value, a `[[…]]` the text it shows or the card's label or name (a section's
//! own name) — a link when it is written in the same directory — and one that does not resolve
//! is struck through.

use super::charts::{self, code, link};
use super::paths::{landing, project_value, resolves};
use super::{Project, mermaid};
use crate::model::{Card, Field, FormatRow};
use crate::notetext::{self, Kind, Ref, plain_parts, plain_path};
use serde_json::Value;
use std::collections::HashMap;

/// Text as Markdown prints it: no `[`, `]`, `*`, `_`, `` ` `` or `\` read as anything else.
pub fn text(raw: &str) -> String {
    let mut out = String::new();
    for c in raw.chars() {
        if "[]*_`\\".contains(c) {
            out.push('\\');
        }
        out.push(c);
    }
    out
}

/// A table as Markdown: the headings, the line under them, each row as wide as the
/// headings.
pub fn table(columns: &[String], cells: &[Vec<String>], cell: &dyn Fn(&str) -> String) -> String {
    let width = columns
        .len()
        .max(cells.iter().map(Vec::len).max().unwrap_or(0));
    if width == 0 {
        return String::new();
    }
    let line = |items: &[String]| -> String {
        let mut padded: Vec<String> = items.to_vec();
        while padded.len() < width {
            padded.push(String::new());
        }
        let shown: Vec<String> = padded[..width]
            .iter()
            .map(|c| cell(c).replace('|', "\\|").replace('\n', " "))
            .collect();
        format!("| {} |", shown.join(" | "))
    };
    let mut lines = vec![line(columns), format!("|{}", "---|".repeat(width))];
    lines.extend(cells.iter().map(|r| line(r)));
    lines.join("\n")
}

/// What an item's heading says of its row besides its title, and what is said above each other
/// row (`rows_markdown`).
#[derive(Clone, Copy, PartialEq, Eq)]
pub(crate) enum RowNames {
    /// Nothing.
    No,
    /// Its path in the document as a comment (`<!-- row intro.goal -->`), under an item's heading
    /// and above what any other row says: a body's `[[Doc.intro.goal]]` is found by it though the
    /// heading says something else or there is none, and a drawn page does not show it.
    Marked,
    /// That, and an anchor of the path above it (`row_anchor`), for a link written out to land on.
    Anchored,
}

/// The anchor of a structdoc's row in a file it is written to: `row-` and the names of the way down
/// to it joined by `.`, each letter or digit of ASCII, `_` and `-` as it is, any other character as
/// `_<hex>_`. Made of the path, not the heading, so rewording a heading leaves the links to it whole.
pub fn row_anchor(names: &[String]) -> String {
    let said: Vec<String> = names
        .iter()
        .map(|name| {
            name.chars()
                .map(|c| {
                    if c.is_ascii_alphanumeric() || c == '_' || c == '-' {
                        c.to_string()
                    } else {
                        format!("_{:x}_", c as u32)
                    }
                })
                .collect()
        })
        .collect();
    format!("row-{}", said.join("."))
}

/// The rows as Markdown: each item a heading as deep as it is (with what `named` says of it), each
/// other row what `render` makes of it.
pub(crate) fn rows_markdown(
    rows: &[FormatRow],
    named: RowNames,
    render: &mut dyn FnMut(&FormatRow) -> Option<String>,
) -> String {
    let mut parts: Vec<String> = Vec::new();
    rows_parts(rows, 0, &[], named, None, &mut parts, render);
    parts.join("\n\n")
}

/// One row's part of the rows' Markdown (an item: its heading and every row inside it), the same
/// characters the whole holds there; none when no row is at `names`.
pub(crate) fn row_markdown(
    rows: &[FormatRow],
    names: &[String],
    named: RowNames,
    render: &mut dyn FnMut(&FormatRow) -> Option<String>,
) -> Option<String> {
    crate::export::paths::format_row(names, rows)?;
    let mut parts: Vec<String> = Vec::new();
    rows_parts(rows, 0, &[], named, Some(names), &mut parts, render);
    Some(parts.join("\n\n"))
}

/// The parts of the rows' Markdown, from `depth` under the item at `trail`: all of them, or only
/// those of the row `only` names and what is inside it.
fn rows_parts(
    list: &[FormatRow],
    depth: usize,
    trail: &[String],
    named: RowNames,
    only: Option<&[String]>,
    parts: &mut Vec<String>,
    render: &mut dyn FnMut(&FormatRow) -> Option<String>,
) {
    for row in list {
        // Below the row asked for, all of it; above it, only the way down to it.
        let (here, below) = match only {
            None => (true, None),
            Some([name]) if *name == row.name => (true, None),
            Some([name, rest @ ..]) if *name == row.name => (false, Some(rest)),
            Some(_) => continue,
        };
        let mut names = trail.to_vec();
        names.push(row.name.clone());
        let path = crate::pathtext::join_names(names.iter().map(String::as_str));
        if here {
            if row.kind == "item" {
                let title = if row.heading.is_empty() {
                    &row.name
                } else {
                    &row.heading
                };
                let heading = format!("{} {title}", "#".repeat((depth + 2).min(6)));
                let marked = || format!("{heading}\n{}", charts::marker(&format!("row {path}")));
                parts.push(match named {
                    RowNames::No => heading,
                    RowNames::Marked => marked(),
                    // An HTML block ends only at a blank line: the heading is a line of its own.
                    RowNames::Anchored => {
                        format!("<a id=\"{}\"></a>\n\n{}", row_anchor(&names), marked())
                    }
                });
            } else if let Some(text) = render(row) {
                let text = text.trim_matches(|c: char| {
                    c == '\n'
                        || c == '\r'
                        || c == '\u{85}'
                        || c == '\u{2028}'
                        || c == '\u{2029}'
                        || c == '\u{0B}'
                        || c == '\u{0C}'
                });
                if !text.is_empty() {
                    // Its path just above it, as an item's below its heading: a body's
                    // `[[Doc.time.format]]` is found by it, and a drawn page does not show it.
                    parts.push(match named {
                        RowNames::No => text.to_string(),
                        RowNames::Marked | RowNames::Anchored => {
                            format!("{}\n{text}", charts::marker(&format!("row {path}")))
                        }
                    });
                }
            }
        }
        if row.kind == "item" && (here || below.is_some()) {
            rows_parts(&row.rows, depth + 1, &names, named, below, parts, render);
        }
    }
}

/// A shape's contents as a table: an entity's or a value's fields, or an enum's values; a data
/// card's values; a table's rows, the paths its cells name as `links` says them.
fn card_table(
    card: &Card,
    project: &Project,
    render: &dyn Fn(&str) -> String,
    links: &dyn Fn(&str) -> String,
) -> Option<String> {
    match card.kind.as_str() {
        "entity" | "value" => {
            // A default and what values are held to, each a column only when a field has one.
            let mut said = (false, false);
            crate::tools::check::walk_fields(&card.fields, &mut |field, _| {
                said.0 |= field.default_value.is_some();
                said.1 |= super::held_said(field).is_some();
            });
            let mut cells: Vec<Vec<String>> = Vec::new();
            fn walk(
                list: &[Field],
                trail: &[String],
                project: &Project,
                render: &dyn Fn(&str) -> String,
                said: (bool, bool),
                cells: &mut Vec<Vec<String>>,
            ) {
                for field in list {
                    let mut path = trail.to_vec();
                    path.push(crate::pathtext::quote(&field.name).into_owned());
                    let mut kind = crate::tools::instances::type_label(project, field);
                    if field.is_nullable {
                        kind += " | null";
                    }
                    let about = if field.label.is_empty() {
                        field.description.clone()
                    } else if field.description.is_empty() {
                        field.label.clone()
                    } else {
                        format!("{} — {}", field.label, field.description)
                    };
                    let mut row = vec![
                        charts::code(&path.join(".")),
                        kind,
                        if field.is_required {
                            text!("exportDocs.cell.required")
                        } else {
                            String::new()
                        },
                    ];
                    if said.0 {
                        row.push(field.default_value.as_ref().map_or_else(String::new, |v| {
                            charts::code(&crate::ojson::compact(&super::sorted(v)))
                        }));
                    }
                    if said.1 {
                        row.push(super::held_said(field).unwrap_or_default());
                    }
                    row.push(render(&about));
                    cells.push(row);
                    walk(&field.children, &path, project, render, said, cells);
                }
            }
            walk(&card.fields, &[], project, render, said, &mut cells);
            let mut columns: Vec<String> = vec![
                text!("exportDocs.column.name"),
                text!("exportDocs.column.type"),
                text!("exportDocs.column.required"),
            ];
            if said.0 {
                columns.push(text!("exportDocs.column.default"));
            }
            if said.1 {
                columns.push(text!("exportDocs.column.held"));
            }
            columns.push(text!("exportDocs.column.description"));
            let fields = table(&columns, &cells, &|c| c.to_string());
            if card.indexes.is_empty() {
                return Some(fields);
            }
            // Its indexes under its fields: the fields each is over, and whether it is unique.
            let indexes: Vec<Vec<String>> = card
                .indexes
                .iter()
                .map(|index| {
                    vec![
                        text(&index.fields.join(", ")),
                        if index.unique {
                            text!("exportDocs.cell.unique")
                        } else {
                            String::new()
                        },
                    ]
                })
                .collect();
            let columns = [
                text!("exportDocs.column.index"),
                text!("exportDocs.column.unique"),
            ];
            Some(format!(
                "{fields}\n\n{}",
                table(&columns, &indexes, &|c| c.to_string())
            ))
        }
        // A table: the table its rules build.
        crate::kinds::TABLE => Some(links(&crate::tools::tables::markdown(
            &crate::tools::tables::build(project, card),
        ))),
        // A data card: its shape's fields, each with its type and its value; what the shape has
        // lost after them.
        crate::kinds::INSTANCE => {
            let shape = crate::tools::instances::shape(project, card)?;
            let mut cells: Vec<Vec<String>> = Vec::new();
            // Its objects' keys sorted, as the screen writes it.
            fn shown(value: &Value) -> String {
                format!(
                    "`{}`",
                    serde_json::to_string(&super::sorted(value)).unwrap_or_default()
                )
            }
            fn walk(
                list: &[Field],
                trail: &[String],
                values: Option<&Value>,
                project: &Project,
                cells: &mut Vec<Vec<String>>,
                depth: usize,
            ) {
                for field in list {
                    let value = values.and_then(|o| o.get(&field.name));
                    // A branch of a discriminator, when it is written; a field its lines' `when`
                    // limits, in their branches.
                    if value.is_none()
                        && (!field.variants.is_empty()
                            || !crate::tools::instances::in_branch(
                                field,
                                values.and_then(Value::as_object),
                            ))
                    {
                        continue;
                    }
                    let mut path = trail.to_vec();
                    path.push(crate::pathtext::quote(&field.name).into_owned());
                    // A union's value is said as the shape it is read by.
                    let read_by = |given: Option<&Value>| {
                        crate::tools::instances::member_for(
                            project,
                            field,
                            given.unwrap_or(&Value::Null),
                            values.and_then(Value::as_object),
                        )
                        .filter(|target| target.kind != "enum")
                    };
                    let several = field.is_ref() && field.is_union();
                    let element: &[Field] = if field.is_object() {
                        &field.children
                    } else if field.is_ref() {
                        read_by(value).map_or(&[], |target| &target.fields)
                    } else {
                        &[]
                    };
                    let kind = match read_by(value) {
                        Some(target) if several && !field.is_array => target.name.clone(),
                        _ => crate::tools::instances::type_label(project, field),
                    };
                    // An array, element by element: its fields under each, a plain value on its
                    // row.
                    if field.is_array
                        && let Some(items) =
                            value.and_then(Value::as_array).filter(|i| !i.is_empty())
                        && depth < 24
                    {
                        cells.push(vec![
                            charts::code(&path.join(".")),
                            kind.clone(),
                            String::new(),
                        ]);
                        let one = kind.trim_end_matches("[]").to_string();
                        for (i, item) in items.iter().enumerate() {
                            let mut at = path.clone();
                            if let Some(last) = at.last_mut() {
                                last.push_str(&format!("[{i}]"));
                            }
                            // Each element of a union's array is read by its own shape.
                            let (element, one) = match read_by(Some(item)) {
                                Some(target) if several => {
                                    (target.fields.as_slice(), target.name.clone())
                                }
                                _ if several => (&[][..], one.clone()),
                                _ => (element, one.clone()),
                            };
                            if !element.is_empty() && item.is_object() {
                                cells.push(vec![
                                    charts::code(&at.join(".")),
                                    one.clone(),
                                    String::new(),
                                ]);
                                walk(element, &at, Some(item), project, cells, depth + 1);
                            } else {
                                cells.push(vec![
                                    charts::code(&at.join(".")),
                                    one.clone(),
                                    shown(item),
                                ]);
                            }
                        }
                        continue;
                    }
                    let inner: &[Field] = if field.is_array { &[] } else { element };
                    if !inner.is_empty() && value.is_none_or(Value::is_object) && depth < 24 {
                        cells.push(vec![charts::code(&path.join(".")), kind, String::new()]);
                        walk(inner, &path, value, project, cells, depth + 1);
                    } else {
                        cells.push(vec![
                            charts::code(&path.join(".")),
                            kind,
                            value.map(shown).unwrap_or_default(),
                        ]);
                    }
                }
            }
            walk(
                &shape.fields,
                &[],
                card.instance_data(),
                project,
                &mut cells,
                0,
            );
            for (at, value) in crate::tools::instances::strays(project, card) {
                cells.push(vec![
                    format!("`{at}`"),
                    text!("exportDocs.cell.notInShape"),
                    shown(&value),
                ]);
            }
            let columns: Vec<String> = vec![
                text!("exportDocs.column.name"),
                text!("exportDocs.column.type"),
                text!("exportDocs.column.value"),
            ];
            Some(table(&columns, &cells, &|c| c.to_string()))
        }
        "enum" => {
            // A third column only when a value says what it stands for.
            let described = card.values.iter().any(|v| !v.description.is_empty());
            let mut columns: Vec<String> = vec![
                text!("exportDocs.column.value"),
                text!("exportDocs.column.displayName"),
            ];
            if described {
                columns.push(text!("exportDocs.column.description"));
            }
            let cells: Vec<Vec<String>> = card
                .values
                .iter()
                .map(|v| {
                    let mut row = vec![format!("`{}`", v.value), v.label.clone()];
                    if described {
                        row.push(v.description.clone());
                    }
                    row
                })
                .collect();
            Some(table(&columns, &cells, &|c| c.to_string()))
        }
        _ => None,
    }
}

/// The flows of a chart or an actor section, its inner sections' after its own.
fn charts_in<'a>(target: &str, base: &str, project: &Project<'a>) -> Option<Vec<&'a Card>> {
    let name = target.strip_suffix(':').unwrap_or(target);
    let section = project.directory.section_from(name, base)?;
    if !crate::kinds::holds_flows(
        project
            .detail
            .sections
            .iter()
            .find(|s| s.id == section)?
            .kind
            .as_deref(),
    ) {
        return None;
    }
    let mut out = Vec::new();
    fn walk<'a>(id: &str, project: &Project<'a>, out: &mut Vec<&'a Card>) {
        for &i in project.directory.members(id) {
            let card = project.nth(i);
            if card.kind == "flow" || card.kind == "action" {
                out.push(card);
            }
        }
        for inner in project.directory.sections_in(id) {
            walk(&inner, project, out);
        }
    }
    walk(&section, project, &mut out);
    Some(out)
}

/// A table's `![[…]]` in `text`: the table, not a diagram, set apart from the text around it by a blank
/// line on each side (a table runs on until a blank line: the words after it would be read as one of
/// its rows); none for any other.
fn table_embed(r: &Ref, text: &str, note: &Card, project: &Project) -> Option<String> {
    if r.kind != Kind::Embed {
        return None;
    }
    let base = project.section_of(note);
    let table = match mermaid::find_embed(&r.path, r.option.as_deref(), &base, project) {
        Ok(mermaid::Embed::Card(card)) if card.kind == crate::kinds::TABLE => {
            crate::tools::tables::markdown(&crate::tools::tables::build(project, card))
        }
        _ => return None,
    };
    let before = &text[..r.start];
    let after = &text[r.end..];
    let lead = if before.is_empty() || before.ends_with("\n\n") {
        ""
    } else if before.ends_with('\n') {
        "\n"
    } else {
        "\n\n"
    };
    let tail = if after.is_empty() || after.starts_with("\n\n") {
        ""
    } else if after.starts_with('\n') {
        "\n"
    } else {
        "\n\n"
    };
    Some(format!("{lead}{}{tail}", table.trim_end_matches('\n')))
}

/// One `![[…]]`, drawn: a mermaid block, or a line saying why not; a table, the paths its cells
/// name as `links` says them.
fn embed(
    r: &Ref,
    text: &str,
    note: &Card,
    project: &Project,
    links: &dyn Fn(&str) -> String,
) -> String {
    let base = project.section_of(note);
    if let Some(table) = table_embed(r, text, note, project) {
        return links(&table);
    }
    match mermaid::embedded(&r.path, r.option.as_deref(), &base, project) {
        Ok(diagram) => format!("\n```mermaid\n{diagram}```\n"),
        // Written as it was, section and all, so a reader can find it in the text; and why, as
        // a reader acts on it — not the tools an AI would search with.
        Err(why) => format!(
            "> ⚠︎ {} — {}",
            code(&r.written(&r.path)),
            for_reader(&r.path, &base, project).unwrap_or(why)
        ),
    }
}

/// Why an embed finds no card, said to a person reading the document: the card is not there (the
/// tools' own words go on to say how to search for it).
fn for_reader(path: &str, base: &str, project: &Project) -> Option<String> {
    let (section, rest) = crate::pathtext::split_section(path);
    if rest.is_empty() || project.find_seeing(path, base).is_some() {
        return None;
    }
    if section.is_some_and(|s| project.directory.section_from(s.trim(), base).is_none()) {
        return None;
    }
    Some(text!("export.embed.noCard", path))
}

/// How a note's text reads written out to `here`.
pub(super) fn render(
    text_in: &str,
    note: &Card,
    project: &Project,
    here: &str,
    paths: &HashMap<String, String>,
) -> String {
    let base = project.section_of(note);
    let links = |t: &str| places(t, note, project, here, paths);
    notetext::transform(text_in, |r| {
        Some(match r.kind {
            Kind::Embed => embed(r, text_in, note, project, &links),
            Kind::Value => match project_value(project, &r.path, &base) {
                Some(found) => code(&found),
                None => format!("~~{}~~", code(&r.written(&r.path))),
            },
            Kind::Place => place(r, note, project, here, paths),
        })
    })
}

/// A text's `[[…]]` written out to `here` as the body's are, the rest as it is: a table's cells,
/// which hold the data's values and are not read as a body is.
fn places(
    text_in: &str,
    note: &Card,
    project: &Project,
    here: &str,
    paths: &HashMap<String, String>,
) -> String {
    notetext::transform(text_in, |r| {
        (r.kind == Kind::Place).then(|| place(r, note, project, here, paths))
    })
}

/// One `[[…]]` written out to `here`: the text it shows when one is said, else the card's label
/// or name — a link when it is written out too — or struck through when it does not resolve. A
/// section is said by its own name, a link to its page when the export writes one (`paths` holds
/// a ui section's page by the section's id).
fn place(
    r: &Ref,
    note: &Card,
    project: &Project,
    here: &str,
    paths: &HashMap<String, String>,
) -> String {
    let base = project.section_of(note);
    let plain = plain_path(&r.path);
    let said = r.shown.as_deref().map(text);
    // Whether the file or the function is there is the check's to say: written out, the path is
    // the same whatever this machine's folder holds.
    if let Some(inside) = notetext::work_dir_path(&r.path, &project.work_dir_names()) {
        return match said {
            Some(s) => format!("{s} ({})", code(&inside)),
            None => code(&inside),
        };
    }
    if let Some(name) = crate::pathtext::section_only(&notetext::exported_path(&r.path)) {
        let Some(section) = project.directory.section_from(name, &base) else {
            return format!("~~{}~~", said.unwrap_or_else(|| code(&plain)));
        };
        let shown = said.unwrap_or_else(|| text(&plain));
        return match paths.get(&section) {
            Some(page) => format!("[{shown}]({})", super::relative(here, page)),
            None => shown,
        };
    }
    if !resolves(project, &r.path, note) {
        return format!("~~{}~~", said.unwrap_or_else(|| code(&plain)));
    }
    let target = landing(&r.path, &base, project).map(|l| l.0);
    let (_, _, field) = plain_parts(&r.path);
    let shown = match said {
        Some(s) => s,
        None if field.is_none() => text(
            &target
                .map(|t| {
                    if t.label.is_empty() {
                        t.name.clone()
                    } else {
                        t.label.clone()
                    }
                })
                .unwrap_or(plain),
        ),
        None => code(&plain),
    };
    match target.and_then(|t| paths.get(&t.id).map(|there| (t, there))) {
        Some((t, there)) => {
            // A structdoc's row: to its item's anchor in that file (`row_anchor`), the nearest item
            // holding a row that is not one; a spec's scenario: to its own.
            let item = field
                .and_then(|f| {
                    let names = crate::pathtext::names(&f);
                    match t.kind.as_str() {
                        "structdoc" => Some(crate::export::paths::format_item(&names, &t.rows)),
                        "spec" => names
                            .first()
                            .filter(|n| t.scenarios().iter().any(|s| &s.name == *n))
                            .map(|n| vec![n.clone()]),
                        _ => None,
                    }
                })
                .filter(|names| !names.is_empty());
            let to = link(here, there, t, project, paths);
            match item {
                Some(names) => format!("[{shown}]({to}#{})", row_anchor(&names)),
                None => format!("[{shown}]({to})"),
            }
        }
        None => shown,
    }
}

/// A note's or a document's Markdown as written to `here`.
pub fn markdown(
    note: &Card,
    project: &Project,
    here: &str,
    paths: &HashMap<String, String>,
) -> String {
    composed(
        note,
        project,
        &|t: &str| render(t, note, project, here, paths),
        &|t: &str| places(t, note, project, here, paths),
        RowNames::Anchored,
    )
}

/// A text of `note` as `card_read`'s `as: markdown` gives it: its paths `[[…]]` and pictures
/// `![[…]]` as written, a table's `![[…]]` the table, and a value put in (`{{…}}`) the value with its path
/// after it, for the reader to follow as a path.
pub(super) fn as_written(text_in: &str, note: &Card, project: &Project) -> String {
    let base = project.section_of(note);
    notetext::transform(text_in, |r| match r.kind {
        Kind::Value => project_value(project, &r.path, &base)
            .map(|found| format!("{} ({})", code(&found), r.written(&r.path))),
        _ => table_embed(r, text_in, note, project),
    })
}

/// A note's or a document's Markdown with its texts as written — its paths `[[…]]` and
/// pictures `![[…]]` left for the reader to follow (`card_read`'s `as: markdown`) — a table's
/// `![[…]]` the table, as it is written out.
pub fn markdown_as_written(note: &Card, project: &Project) -> String {
    composed(
        note,
        project,
        &|t: &str| as_written(t, note, project),
        &|t: &str| t.to_string(),
        RowNames::Marked,
    )
}

/// A shape or a data card as `card_read`'s `as: markdown` gives it: its label as the heading, what
/// it is, then the tables the export's documents write of it (`card_table`), then its rules (the
/// card's, and each field's after the field's path) and its lines other than its shape — its paths
/// as written, and nothing of where it sits or what points back at it, which an implementer does
/// not need. None for another kind.
pub fn shape_as_written(card: &Card, project: &Project) -> Option<String> {
    if !SHAPE_KINDS.contains(&card.kind.as_str()) {
        return None;
    }
    let r = |t: &str| as_written(t, card, project);
    let links = |t: &str| t.to_string();
    let title = if card.label.is_empty() {
        &card.name
    } else {
        &card.label
    };
    let mut parts = vec![format!("# {}", text(title))];
    let about = r(&card.description);
    if !about.trim().is_empty() {
        parts.push(about.trim().to_string());
    }
    if let Some(d) = card.discriminator.as_deref().filter(|d| !d.is_empty()) {
        parts.push(text!("exportDocs.shape.discriminator", field = code(d)));
    }
    if card.kind == crate::kinds::INSTANCE
        && let Some(shape) = card.instance_of().and_then(|id| project.named(id))
    {
        parts.push(text!("exportDocs.shape.of", shape = format!("[[{shape}]]")));
    }
    if let Some(table) = card_table(card, project, &r, &links) {
        parts.push(table);
    }
    let mut rules: Vec<String> = card
        .rules
        .iter()
        .map(|rule| format!("- {}", super::rule_comment(rule)))
        .collect();
    crate::tools::check::walk_fields(&card.fields, &mut |field, trail| {
        let path = crate::pathtext::join_names(trail.iter().map(String::as_str));
        rules.extend(
            field
                .rules
                .iter()
                .map(|rule| format!("- {}: {}", code(&path), super::rule_comment(rule))),
        );
    });
    if !rules.is_empty() {
        parts.push(format!(
            "## {}\n\n{}",
            text!("exportDocs.shape.rules"),
            rules.join("\n")
        ));
    }
    let lines: Vec<String> = card
        .connections
        .iter()
        .filter(|l| l.line != crate::kinds::OF_LINE)
        .filter_map(|l| {
            let to = line_target(l, project)?;
            let from = if l.from.is_empty() {
                crate::tools::HEAD
            } else {
                l.from.as_str()
            };
            let mut said = format!("- {}: {} → [[{to}]]", l.line, code(from));
            if let Some(d) = l
                .description
                .as_deref()
                .map(str::trim)
                .filter(|d| !d.is_empty())
            {
                said += &format!(" — {}", r(d).trim());
            }
            Some(said)
        })
        .collect();
    if !lines.is_empty() {
        parts.push(format!(
            "## {}\n\n{}",
            text!("exportDocs.shape.lines"),
            lines.join("\n")
        ));
    }
    Some(parts.join("\n\n"))
}

/// The kinds `shape_as_written` writes.
pub const SHAPE_KINDS: [&str; 4] = ["entity", "value", "enum", crate::kinds::INSTANCE];

/// One version of a stackdoc as Markdown, written out to `here`: its heading and its body.
pub fn version_markdown(
    note: &Card,
    name: &str,
    project: &Project,
    here: &str,
    paths: &HashMap<String, String>,
) -> Option<String> {
    let version = note.versions().into_iter().find(|v| v.name == name)?;
    Some(version_text(&version, &|t: &str| {
        render(t, note, project, here, paths)
    }))
}

/// One version of a stackdoc as Markdown with its texts as written (`card_read`'s
/// `as: markdown` of a version's path), a table's `![[…]]` the table.
pub fn version_as_written(note: &Card, name: &str, project: &Project) -> Option<String> {
    let version = note.versions().into_iter().find(|v| v.name == name)?;
    Some(version_text(&version, &|t: &str| {
        notetext::transform(t, |r| table_embed(r, t, note, project))
    }))
}

/// A version: `## <heading>` (its key when none), then its body.
fn version_text(version: &crate::model::Version, r: &dyn Fn(&str) -> String) -> String {
    let heading = format!("## {}", version.shown_heading());
    let body = r(&version.body);
    if body.trim().is_empty() {
        heading
    } else {
        format!("{heading}\n\n{}", body.trim_end())
    }
}

/// The file of one version of a stackdoc, its mark first.
pub fn version_file(
    note: &Card,
    name: &str,
    project: &Project,
    here: &str,
    paths: &HashMap<String, String>,
    mark: &str,
) -> Option<String> {
    let body = version_markdown(note, name, project, here, paths)?;
    Some(format!("{}\n\n{body}\n", charts::marker(mark)))
}

/// A note's or a document's Markdown, each text of it as `r` gives it. A stackdoc: its title,
/// what it is, then every version in its order (`specboard://SpecBoard/Docs/Design:CardKinds`「スタックドキュメント」).
fn composed(
    note: &Card,
    project: &Project,
    r: &dyn Fn(&str) -> String,
    links: &dyn Fn(&str) -> String,
    named: RowNames,
) -> String {
    let title = if note.label.is_empty() {
        &note.name
    } else {
        &note.label
    };
    if note.kind == "stackdoc" {
        let mut parts = vec![format!("# {title}")];
        if !note.description.trim().is_empty() {
            parts.push(r(&note.description).trim_end().to_string());
        }
        parts.extend(note.versions().iter().map(|v| version_text(v, r)));
        return parts.join("\n\n");
    }
    if note.kind == "spec" {
        return spec_markdown(note, title, project, r, named);
    }
    if note.kind != "structdoc" {
        return r(&note.body);
    }
    let body = rows_markdown(&note.rows, named, &mut |row| {
        row_text(row, note, project, r, links)
    });
    format!("# {title}\n\n{body}")
}

/// A spec as Markdown, as the spec documents read (`specboard://SpecBoard/Docs/Design:CardKinds`「仕様（spec）」):
/// `# Feature:` and its title, its story under a heading in the language written out, what it says
/// after it, then each scenario as a heading of its own marked by its name (as a structdoc's item)
/// with its steps as a list, the keywords as Gherkin has them. The tests a line of `testedBy` goes
/// to are said where they hold: those of the card's head under what it says, a scenario's at its
/// end — read with the scenario, not looked for elsewhere.
fn spec_markdown(
    note: &Card,
    title: &str,
    project: &Project,
    r: &dyn Fn(&str) -> String,
    named: RowNames,
) -> String {
    let tested = |from: &str| -> Option<String> {
        let paths: Vec<String> = note
            .connections
            .iter()
            .filter(|l| l.line == crate::kinds::TESTED_BY && crate::pathtext::is_row(&l.from, from))
            .filter_map(|l| line_target(l, project))
            .map(|p| code(&p))
            .collect();
        (!paths.is_empty()).then(|| crate::text::list_comma(&paths))
    };
    let mut parts = vec![format!("# Feature: {title}")];
    let story: Vec<String> = [("as", "As"), ("iWant", "I want"), ("soThat", "So that")]
        .iter()
        .filter_map(|(key, word)| {
            let said = note.spec_field(key);
            (!said.trim().is_empty()).then(|| format!("- **{word}** {}", r(&said).trim()))
        })
        .collect();
    if !story.is_empty() {
        parts.push(format!(
            "## {}

{}",
            text!("exportDocs.spec.story"),
            story.join("\n")
        ));
    }
    let about = note.spec_field("about");
    if !about.trim().is_empty() {
        parts.push(r(&about).trim_end().to_string());
    }
    if let Some(tests) = tested("") {
        parts.push(text!("exportDocs.spec.testedByAll", tests));
    }
    for scenario in note.scenarios() {
        let title = if scenario.heading.is_empty() {
            &scenario.name
        } else {
            &scenario.heading
        };
        let heading = format!("## Scenario: {title}");
        let names = vec![scenario.name.clone()];
        let marked = || {
            format!(
                "{heading}\n{}",
                charts::marker(&format!("row {}", scenario.name))
            )
        };
        parts.push(match named {
            RowNames::No => heading.clone(),
            RowNames::Marked => marked(),
            RowNames::Anchored => format!("<a id=\"{}\"></a>\n\n{}", row_anchor(&names), marked()),
        });
        let steps: Vec<String> = scenario
            .steps
            .iter()
            .map(|(keyword, said)| {
                let word = match keyword.as_str() {
                    "given" => "Given",
                    "when" => "When",
                    "then" => "Then",
                    "and" => "And",
                    _ => "But",
                };
                format!("- **{word}** {}", r(said).trim())
            })
            .collect();
        if !steps.is_empty() {
            parts.push(steps.join("\n"));
        }
        if !scenario.note.trim().is_empty() {
            parts.push(r(&scenario.note).trim_end().to_string());
        }
        if let Some(tests) = tested(&scenario.name) {
            parts.push(text!("exportDocs.spec.testedBy", tests));
        }
    }
    parts.join("\n\n")
}

/// Where a line goes, as a path `card_read` takes: the card's, and the place in it after a `.`;
/// none when the card is gone.
fn line_target(line: &crate::model::Connection, project: &Project) -> Option<String> {
    let to = line.to.as_deref()?;
    let full = match project.card(to) {
        Some(card) => project.full(card),
        None => project.beyond.get(to)?.1.clone(),
    };
    Some(match line.at.as_deref().filter(|a| !a.is_empty()) {
        Some(at) if crate::pathtext::has_section(at) => at.to_string(),
        Some(at) => format!("{full}.{at}"),
        None => full,
    })
}

/// One item of a structdoc (or one row) as Markdown with its texts as written (`card_read`'s
/// `as: markdown` of an item's path): its part of the document's Markdown, character for
/// character — its heading and every row inside it. None when no row is at `names`.
pub fn row_as_written(note: &Card, names: &[String], project: &Project) -> Option<String> {
    let r = |t: &str| as_written(t, note, project);
    let links = |t: &str| t.to_string();
    row_markdown(&note.rows, names, RowNames::Marked, &mut |row| {
        row_text(row, note, project, &r, &links)
    })
}

/// What a structdoc's row other than an item says as Markdown, each text of it as `r` gives it.
fn row_text(
    row: &FormatRow,
    note: &Card,
    project: &Project,
    r: &dyn Fn(&str) -> String,
    links: &dyn Fn(&str) -> String,
) -> Option<String> {
    let base = project.section_of(note);
    match row.kind.as_str() {
        "item" => None,
        "text" => Some(r(&row.body)),
        "table" => Some(table(&row.columns, &row.cells, r)),
        "diagram" => Some(r(&format!("![[{}]]", row.target))),
        "diagrams" => Some(match charts_in(&row.target, &base, project) {
            None => format!("~~{}~~", code(&row.target)),
            Some(found) => found
                .iter()
                .map(|c| {
                    format!("**{}**\n\n", text(&c.name)) + &r(&format!("![[{}]]", project.full(c)))
                })
                .collect::<Vec<_>>()
                .join("\n\n"),
        }),
        // The way to the card above what it holds as a table, so the table says which card it
        // is; a card of no table, the way to it alone.
        "card" => Some(match project.find(&row.target, &base) {
            None => format!("~~{}~~", code(&row.target)),
            Some(card) => {
                let at = links(&format!("[[{}]]", project.full(card)));
                match card_table(card, project, r, links) {
                    Some(t) => format!("{at}\n\n{t}"),
                    None => at,
                }
            }
        }),
        _ => None,
    }
}

/// Where a text's front matter ends — it opens with a `---` line and the next `---` line closes
/// it — just after that line; none when it opens otherwise.
fn front_matter_end(text: &str) -> Option<usize> {
    let line = |l: &str| l.trim_end_matches(['\r', ' ', '\t']) == "---";
    let first = text.split('\n').next()?;
    if !line(first) {
        return None;
    }
    let mut at = first.len() + 1;
    while at <= text.len() {
        let rest = &text[at..];
        let this = rest.split('\n').next().unwrap_or_default();
        if line(this) {
            return Some((at + this.len() + 1).min(text.len()));
        }
        if this.len() == rest.len() {
            return None;
        }
        at += this.len() + 1;
    }
    None
}

/// The file of one note or document, its mark first — or, when it opens with front matter (a
/// `SKILL.md`'s), right after it, so the front matter stays the head of the file and is read as
/// such.
pub fn file(
    note: &Card,
    project: &Project,
    here: &str,
    paths: &HashMap<String, String>,
    mark: &str,
) -> String {
    let body = markdown(note, project, here, paths);
    let end = if body.ends_with('\n') { "" } else { "\n" };
    let Some(at) = front_matter_end(&body) else {
        return format!("{}\n\n{body}{end}", charts::marker(mark));
    };
    let (head, rest) = body.split_at(at);
    let head = if head.ends_with('\n') {
        head.to_string()
    } else {
        format!("{head}\n")
    };
    let rest = rest.trim_start_matches(['\n', '\r']);
    if rest.is_empty() {
        return format!("{head}\n{}\n", charts::marker(mark));
    }
    format!("{head}\n{}\n\n{rest}{end}", charts::marker(mark))
}

#[cfg(test)]
mod tests {
    use super::front_matter_end;

    #[test]
    fn front_matter_is_a_text_s_first_lines_between_two_dashed_lines() {
        let text = "---\nname: x\n---\n\n# 本文\n";
        assert_eq!(front_matter_end(text), Some("---\nname: x\n---\n".len()));
        assert_eq!(front_matter_end("---\nname: x\n---"), Some(15));
        assert_eq!(front_matter_end("---  \r\na: 1\n---\r\nb"), Some(17));
        // Not opened by one, or never closed.
        assert_eq!(front_matter_end("# 見出し\n---\na\n---\n"), None);
        assert_eq!(front_matter_end("---\nname: x\n"), None);
        assert_eq!(front_matter_end("----\na\n---\n"), None);
        assert_eq!(front_matter_end(""), None);
    }
}
