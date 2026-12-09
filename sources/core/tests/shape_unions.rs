//! A field whose value is one of several shapes (`specboard://SpecBoard/Docs/Design:CardKinds`
//! 「形どうしの和」): two embedding lines or more from one field, the shape read picked by the line's
//! `when` (the card's discriminator), else by a tag inside the shapes, else the first that fits — held
//! so as they are written, its data checked against the shape picked, written out as each format says
//! a union, and walked by paths into the shape a value is of.

use crate::common;

use common::{checked, ok, op, project_id, refused, script_store};
use serde_json::{Value, json};
use specboard_core::Core;

/// The sample project with a section of shapes `Shapes` and one of data `Data` under main's root;
/// in `Shapes` the values `CardPayment` (`method` "card", `number`) and `BankPayment` (`method`
/// "bank", `iban`), and the entity `Invoice` with a field `payment` held to neither yet.
fn shapes() -> Core {
    let core = Core::open(script_store()).unwrap();
    let read = ok(&core, "project_read", json!({}));
    let mut tree = read["projectTree"].clone();
    let sections = tree["main_sections"].as_array_mut().unwrap();
    sections.push(json!({"type": "schema", "name": "Shapes"}));
    sections.push(json!({"type": "definition", "name": "Data"}));
    ok(
        &core,
        "project_update",
        json!({"value": {"project_tree": tree}}),
    );
    for (name, tag, other) in [
        ("CardPayment", "card", "number"),
        ("BankPayment", "bank", "iban"),
    ] {
        ok(
            &core,
            "card_create",
            json!({"target": format!("Shapes:{name}"), "value": {"kind": "value", "fields": [
                {"name": "method", "type": "string", "required": true, "const": tag},
                {"name": other, "type": "string"}]}}),
        );
    }
    ok(
        &core,
        "card_create",
        json!({"target": "Shapes:Invoice", "value": {"kind": "entity", "fields": [
            {"name": "payment", "type": "string"}]}}),
    );
    core
}

/// `lines` added to a card's lines: what the write answered.
fn add_lines(core: &Core, card: &str, lines: Value) -> Value {
    ok(
        core,
        "card_update",
        json!({"target": card, "value": {"connections": {"add": lines}}}),
    )
}

fn add_refused(core: &Core, card: &str, lines: Value) -> String {
    refused(
        core,
        "card_update",
        json!({"target": card, "value": {"connections": {"add": lines}}}),
    )
}

/// `Invoice.payment` one of `CardPayment` and `BankPayment`, told apart by their tag `method`.
fn paid() -> Core {
    let core = shapes();
    add_lines(
        &core,
        "Shapes:Invoice",
        json!([
            {"line": "embed", "from": "payment", "to": "Shapes:CardPayment"},
            {"line": "embed", "from": "payment", "to": "Shapes:BankPayment"}]),
    );
    core
}

/// With `paid`, the entity `Notice` told apart by `kind` (the enum `NoticeKind`: started, finished),
/// its `content` `Started` (`at`) when started and `Finished` (`code`) when finished.
fn noticed() -> Core {
    let core = paid();
    ok(
        &core,
        "card_create",
        json!({"target": "Shapes:NoticeKind", "value": {"kind": "enum", "values": [
            {"name": "started"}, {"name": "finished"}]}}),
    );
    for (name, field, kind) in [("Started", "at", "datetime"), ("Finished", "code", "int")] {
        ok(
            &core,
            "card_create",
            json!({"target": format!("Shapes:{name}"), "value": {"kind": "value", "fields": [
                {"name": field, "type": kind}]}}),
        );
    }
    ok(
        &core,
        "card_create",
        json!({"target": "Shapes:Notice", "value": {"kind": "entity", "discriminator": "kind",
            "fields": [{"name": "kind", "type": "string"}, {"name": "content", "type": "string"}],
            "connections": [{"line": "embed", "from": "kind", "to": "Shapes:NoticeKind"}]}}),
    );
    add_lines(
        &core,
        "Shapes:Notice",
        json!([
            {"line": "embed", "from": "content", "to": "Shapes:Started",
                "fields": {"when": {"field": "kind", "equals": "started"}}},
            {"line": "embed", "from": "content", "to": "Shapes:Finished",
                "fields": {"when": {"field": "kind", "equals": "finished"}}}]),
    );
    core
}

/// With `noticed`, the entity `Link` whose `target` is `Url` (`href`, required) or `Path` (`path`,
/// required): no tag tells them apart.
fn linked() -> Core {
    let core = noticed();
    for (name, field, kind) in [("Url", "href", "url"), ("Path", "path", "string")] {
        ok(
            &core,
            "card_create",
            json!({"target": format!("Shapes:{name}"), "value": {"kind": "value", "fields": [
                {"name": field, "type": kind, "required": true}]}}),
        );
    }
    ok(
        &core,
        "card_create",
        json!({"target": "Shapes:Link", "value": {"kind": "entity", "fields": [
            {"name": "target", "type": "string"}],
            "connections": [
                {"line": "embed", "from": "target", "to": "Shapes:Url"},
                {"line": "embed", "from": "target", "to": "Shapes:Path"}]}}),
    );
    core
}

/// The lines of a card leaving `from`, each as its kind and the card it reaches.
fn leaving(core: &Core, card: &str, from: &str) -> Vec<(String, String)> {
    let read = ok(core, "card_read", json!({"target": card}));
    read["connections"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|l| l["from"] == from)
        .map(|l| {
            (
                l["line"].as_str().unwrap().to_string(),
                l["to"].as_str().unwrap().to_string(),
            )
        })
        .collect()
}

fn embeds(list: &[&str]) -> Vec<(String, String)> {
    list.iter()
        .map(|to| ("embed".to_string(), to.to_string()))
        .collect()
}

/// One field of a card as `card_read` lists it.
fn field(core: &Core, card: &str, name: &str) -> Value {
    let read = ok(core, "card_read", json!({"target": card}));
    read["fields"]
        .as_array()
        .unwrap()
        .iter()
        .find(|f| f["name"] == name)
        .cloned()
        .unwrap_or_else(|| panic!("{name} が無い: {read}"))
}

/// A data card `Data:<name>` of `of` with `data`: what the write answered.
fn data(core: &Core, name: &str, of: &str, data: Value) -> Value {
    ok(
        core,
        "card_create",
        json!({"target": format!("Data:{name}"), "value": {"kind": "instance", "of": of, "data": data}}),
    )
}

fn data_refused(core: &Core, name: &str, data: Value) -> String {
    refused(
        core,
        "card_update",
        json!({"target": format!("Data:{name}"), "value": {"data": data}}),
    )
}

/// The text of one file an export writes.
fn exported(core: &Core, export: &str, file: &str) -> String {
    let read = ok(
        core,
        "export_read",
        json!({"targetdir": "[default]", "target": export, "value": {"files": [file]}}),
    );
    read["files"][0]["text"]
        .as_str()
        .unwrap_or_else(|| panic!("{read}"))
        .to_string()
}

/// What the section `Shapes` is written as to `file` (`types.ts`, `types.zod.ts`,
/// `types.schema.json`) by an export of its own: the sample's exports write other sections.
fn written(core: &Core, file: &str) -> String {
    let name = format!("shapes-{}", file.replace('.', "-"));
    let mut entry = json!({"from": "Shapes", "to": file});
    if file.ends_with(".zod.ts") {
        entry["format"] = "zod".into();
    }
    let made = op(
        core,
        json!({"op": "tool", "name": "export_create", "arguments": {"project": common::PROJECT,
            "target": name, "value": {"entries": [entry]}}}),
    );
    assert!(made.get("error").is_none(), "{made}");
    exported(core, &name, file)
}

/// The shapes a JSON Schema's list (`oneOf`, `anyOf`) names, by the last part of each `$ref`, and
/// the types written beside them.
fn named(list: &Value) -> Vec<String> {
    list.as_array()
        .unwrap_or_else(|| panic!("{list}"))
        .iter()
        .map(|one| match one.get("$ref").and_then(Value::as_str) {
            Some(r) => r
                .rsplit(['/', '.'])
                .find(|part| !part.is_empty() && *part != "json" && *part != "schema")
                .unwrap()
                .to_string(),
            None => format!("type:{}", one["type"]),
        })
        .collect()
}

// MARK: - Written

#[test]
fn several_embed_lines_make_a_field_one_of_their_shapes() {
    let core = shapes();
    let said = add_lines(
        &core,
        "Shapes:Invoice",
        json!([
            {"line": "embed", "from": "payment", "to": "Shapes:CardPayment"},
            {"line": "embed", "from": "payment", "to": "Shapes:BankPayment"}]),
    );
    assert!(said.get("warnings").is_none(), "{said}");
    assert_eq!(
        leaving(&core, "Shapes:Invoice", "payment"),
        embeds(&["Shapes:CardPayment", "Shapes:BankPayment"])
    );
    assert_eq!(field(&core, "Shapes:Invoice", "payment")["type"], "ref");
    let kinds = ok(
        &core,
        "card_read",
        json!({"target": "Shapes:Invoice.payment", "value": {"as": "lineKinds", "to": "Shapes:Invoice"}}),
    );
    let embed = kinds["lines"]
        .as_array()
        .unwrap()
        .iter()
        .find(|l| l["line"] == "embed")
        .unwrap_or_else(|| panic!("embed を引けない: {kinds}"));
    assert!(embed.get("max").is_none(), "{kinds}");
    assert_eq!(embed["count"], 2, "{kinds}");
    let full = kinds["full"].as_array().cloned().unwrap_or_default();
    assert!(!full.iter().any(|l| l["line"] == "embed"), "{kinds}");
}

#[test]
fn a_union_of_an_enum_or_of_two_kinds_of_line_is_refused() {
    let core = paid();
    ok(
        &core,
        "card_create",
        json!({"target": "Shapes:Level", "value": {"kind": "enum", "values": [
            {"name": "low"}, {"name": "high"}]}}),
    );
    ok(
        &core,
        "kind_create",
        json!({"target": "digest", "value": {"of": "line", "label": "要約", "base": "embed",
            "from": [{"kinds": ["entity", "value"], "at": "row"}],
            "to": {"kinds": ["entity", "value", "enum"], "at": ["card"]}}}),
    );
    let why = add_refused(
        &core,
        "Shapes:Invoice",
        json!([{"line": "embed", "from": "payment", "to": "Shapes:Level"}]),
    );
    assert!(
        why.contains(
            "和の相手は entity と value だけです（Shapes:Level は enum。文字や数も受けるのは also）"
        ),
        "{why}"
    );
    // A field holding an enum takes no second shape either.
    ok(
        &core,
        "card_create",
        json!({"target": "Shapes:Invoice.level", "value": {"type": "string"}}),
    );
    add_lines(
        &core,
        "Shapes:Invoice",
        json!([{"line": "embed", "from": "level", "to": "Shapes:Level"}]),
    );
    let why = add_refused(
        &core,
        "Shapes:Invoice",
        json!([{"line": "embed", "from": "level", "to": "Shapes:CardPayment"}]),
    );
    assert!(
        why.contains(
            "和の相手は entity と value だけです（Shapes:Level は enum。文字や数も受けるのは also）"
        ),
        "{why}"
    );
    let why = add_refused(
        &core,
        "Shapes:Invoice",
        json!([{"line": "digest", "from": "payment", "to": "Shapes:CardPayment"}]),
    );
    assert!(
        why.contains(
            "1 つのフィールドから出る内包の線は同じ種類の線です（payment から embed と digest）"
        ),
        "{why}"
    );
    assert_eq!(
        leaving(&core, "Shapes:Invoice", "payment"),
        embeds(&["Shapes:CardPayment", "Shapes:BankPayment"])
    );
}

#[test]
fn a_union_goes_with_the_project_file_at_version_37() {
    let core = noticed();
    let text = op(
        &core,
        json!({"op": "project_file", "project": project_id(&core)}),
    )["result"]["text"]
        .as_str()
        .unwrap()
        .to_string();
    let file: Value = serde_json::from_str(&text).unwrap();
    assert_eq!(file["version"], 37);
    let again = Core::create(common::place("unions.sqlite")).unwrap();
    let read = op(&again, json!({"op": "project_file_read", "text": text}));
    assert!(read.get("error").is_none(), "{read}");
    for card in ["Shapes:Invoice", "Shapes:Notice"] {
        let there = common::mcp(&again, "card_read", json!({"target": card})).unwrap();
        let here = ok(&core, "card_read", json!({"target": card}));
        assert_eq!(there["connections"], here["connections"], "{card}");
    }
}

#[test]
fn when_picks_the_shape_by_the_cards_discriminator() {
    let core = noticed();
    let read = ok(&core, "card_read", json!({"target": "Shapes:Notice"}));
    let content: Vec<&Value> = read["connections"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|l| l["from"] == "content")
        .collect();
    assert_eq!(content.len(), 2, "{read}");
    assert_eq!(
        (&content[0]["to"], &content[0]["fields"]),
        (
            &json!("Shapes:Started"),
            &json!({"when": {"field": "kind", "equals": "started"}})
        ),
        "{read}"
    );
    assert_eq!(
        (&content[1]["to"], &content[1]["fields"]),
        (
            &json!("Shapes:Finished"),
            &json!({"when": {"field": "kind", "equals": "finished"}})
        ),
        "{read}"
    );
}

#[test]
fn a_wrong_when_is_refused() {
    let core = noticed();
    let before = leaving(&core, "Shapes:Notice", "content");
    for (lines, wanted) in [
        (
            json!([{"line": "embed", "from": "content", "to": "Shapes:CardPayment",
                "fields": {"when": {"field": "content", "equals": "paid"}}}]),
            "when の field はカードの判別子（kind）です（content と書いてあります）",
        ),
        (
            json!([{"line": "embed", "from": "content", "to": "Shapes:CardPayment",
                "fields": {"when": {"field": "kind", "equals": "started"}}}]),
            "when の equals started はもうあります（1 つの値に相手は 1 つ）",
        ),
        (
            json!([{"line": "embed", "from": "content", "to": "Shapes:CardPayment"}]),
            "1 つのフィールドの内包の線は、全部に when を書くか、どれにも書かないかです",
        ),
    ] {
        let why = add_refused(&core, "Shapes:Notice", lines);
        assert!(why.contains(wanted), "wanted「{wanted}」: {why}");
    }
    let why = refused(
        &core,
        "card_update",
        json!({"target": "Shapes:Notice.content", "value": {"variants": ["started"]}}),
    );
    assert!(
        why.contains("when を書いた内包の線を持つフィールドは variants を持ちません（フィールドが出る枝は when の値で言います）"),
        "{why}"
    );
    assert_eq!(leaving(&core, "Shapes:Notice", "content"), before);
    let variants = field(&core, "Shapes:Notice", "content")["variants"].clone();
    assert!(variants.as_array().is_none_or(Vec::is_empty), "{variants}");
}

#[test]
fn a_discriminator_and_values_that_do_not_meet_are_card_problems() {
    let core = noticed();
    // Each written, each said.
    ok(
        &core,
        "card_update",
        json!({"target": "Shapes:Notice", "value": {"connections": {"change": [
            {"line": "embed", "from": "content", "to": "Shapes:Finished",
                "set": {"fields": {"when": {"field": "kind", "equals": "cancelled"}}}}]}}}),
    );
    ok(
        &core,
        "card_create",
        json!({"target": "Shapes:Methods", "value": {"kind": "enum", "values": [
            {"name": "card"}, {"name": "bank"}]}}),
    );
    ok(
        &core,
        "card_create",
        json!({"target": "Shapes:PaymentChoice", "value": {"kind": "value", "discriminator": "method",
            "fields": [{"name": "method", "type": "string"},
                {"name": "number", "type": "string", "variants": ["card", "cash"]}],
            "connections": [{"line": "embed", "from": "method", "to": "Shapes:Methods"}]}}),
    );
    ok(
        &core,
        "card_create",
        json!({"target": "Shapes:Event", "value": {"kind": "entity", "discriminator": "type",
            "fields": [{"name": "name", "type": "string"}]}}),
    );
    let problems = checked(&core, "main")["cardProblems"].to_string();
    for wanted in [
        "Shapes:Notice.content",
        "内包の線（→ Shapes:Finished）の when の値 cancelled は、判別子 kind の値（started・finished）にありません",
        "Shapes:PaymentChoice.number",
        "variants の値 cash は、判別子 method の値（card・bank）にありません",
        "Shapes:Event",
        "判別子 type というフィールドはありません",
    ] {
        assert!(problems.contains(wanted), "wanted「{wanted}」: {problems}");
    }
}

// MARK: - Data

#[test]
fn data_is_checked_against_the_member_its_tag_picks() {
    let core = paid();
    let made = data(
        &core,
        "inv",
        "Shapes:Invoice",
        json!({"payment": {"method": "card", "number": "4111"}}),
    );
    assert!(made.get("warnings").is_none(), "{made}");
    let why = data_refused(
        &core,
        "inv",
        json!({"payment": {"method": "bank", "number": "4111"}}),
    );
    assert!(
        why.contains("Data:inv.payment.number: 形にこのフィールドがありません"),
        "{why}"
    );
    for wrong in [json!({"number": "4111"}), json!({"method": "cash"})] {
        let why = data_refused(&core, "inv", json!({"payment": wrong}));
        assert!(
            why.contains("Data:inv.payment: タグ method に card か bank が要ります"),
            "{why}"
        );
    }
    let read = ok(&core, "card_read", json!({"target": "Data:inv"}));
    assert_eq!(
        read["data"],
        json!({"payment": {"method": "card", "number": "4111"}})
    );
}

#[test]
fn data_is_checked_against_the_member_the_discriminator_picks() {
    let core = noticed();
    let made = data(
        &core,
        "n1",
        "Shapes:Notice",
        json!({"kind": "started", "content": {"at": "2026-12-07T09:30:00Z"}}),
    );
    assert!(made.get("warnings").is_none(), "{made}");
    let why = data_refused(
        &core,
        "n1",
        json!({"kind": "started", "content": {"code": 3}}),
    );
    assert!(
        why.contains("Data:n1.content.code: 形にこのフィールドがありません"),
        "{why}"
    );
    let why = data_refused(&core, "n1", json!({"content": {"code": 3}}));
    assert!(
        why.contains("Data:n1.content: kind が （無し） のときには書けません"),
        "{why}"
    );
    ok(
        &core,
        "card_update",
        json!({"target": "Data:n1", "value": {"data": {"kind": "finished", "content": {"code": 3}}}}),
    );
}

#[test]
fn untagged_data_passes_when_it_fits_any_member() {
    let core = linked();
    data(
        &core,
        "l1",
        "Shapes:Link",
        json!({"target": {"href": "https://example.com"}}),
    );
    ok(
        &core,
        "card_update",
        json!({"target": "Data:l1", "value": {"data": {"target": {"path": "a/b"}}}}),
    );
    let said = ok(
        &core,
        "card_update",
        json!({"target": "Data:l1", "value": {"data": {"target": {}}}}),
    );
    assert!(
        said["warnings"]
            .to_string()
            .contains("Data:l1.target.href が要ります（書き途中。形 Url では必須）"),
        "{said}"
    );
    let why = data_refused(&core, "l1", json!({"target": {"size": 1}}));
    for wanted in [
        "Data:l1.target: 和の相手（Url・Path）のどれにも合いません",
        "Url では size: 形にこのフィールドがありません",
        "Path では size: 形にこのフィールドがありません",
    ] {
        assert!(why.contains(wanted), "wanted「{wanted}」: {why}");
    }
}

#[test]
fn array_elements_pick_their_members_one_by_one() {
    let core = paid();
    ok(
        &core,
        "card_create",
        json!({"target": "Shapes:Invoice.payments", "value": {"type": "string", "array": true}}),
    );
    add_lines(
        &core,
        "Shapes:Invoice",
        json!([
            {"line": "embed", "from": "payments", "to": "Shapes:CardPayment"},
            {"line": "embed", "from": "payments", "to": "Shapes:BankPayment"}]),
    );
    data(&core, "inv", "Shapes:Invoice", json!({}));
    let why = data_refused(
        &core,
        "inv",
        json!({"payments": [
            {"method": "card", "number": "1"},
            {"method": "bank", "iban": "X"},
            {"method": "bank", "number": "2"}]}),
    );
    assert!(
        why.contains("Data:inv.payments[2].number: 形にこのフィールドがありません"),
        "{why}"
    );
    assert!(
        !why.contains("payments[0]") && !why.contains("payments[1]"),
        "{why}"
    );
}

// MARK: - Written out

#[test]
fn json_schema_writes_one_of_with_the_tag_and_any_of_without() {
    let core = linked();
    for name in ["note2", "payments"] {
        ok(
            &core,
            "card_create",
            json!({"target": format!("Shapes:Invoice.{name}"), "value": {"type": "string",
                "nullable": name == "note2", "array": name == "payments"}}),
        );
        add_lines(
            &core,
            "Shapes:Invoice",
            json!([
                {"line": "embed", "from": name, "to": "Shapes:CardPayment"},
                {"line": "embed", "from": name, "to": "Shapes:BankPayment"}]),
        );
    }
    ok(
        &core,
        "card_update",
        json!({"target": "Shapes:Link.target", "value": {"also": ["string"]}}),
    );
    let schema: Value = serde_json::from_str(&written(&core, "types.schema.json")).unwrap();
    let invoice = &schema["$defs"]["Invoice"]["properties"];
    let payment = &invoice["payment"];
    assert_eq!(
        named(&payment["oneOf"]),
        ["CardPayment", "BankPayment"],
        "{payment}"
    );
    assert_eq!(payment["x-discriminator"], "method", "{payment}");
    let note = &invoice["note2"];
    assert_eq!(
        named(&note["oneOf"]),
        ["CardPayment", "BankPayment", "type:\"null\""],
        "{note}"
    );
    let payments = &invoice["payments"];
    assert_eq!(payments["type"], "array", "{payments}");
    assert_eq!(
        named(&payments["items"]["oneOf"]),
        ["CardPayment", "BankPayment"],
        "{payments}"
    );
    let target = &schema["$defs"]["Link"]["properties"]["target"];
    assert_eq!(
        named(&target["anyOf"]),
        ["Url", "Path", "type:\"string\""],
        "{target}"
    );
    let notice = &schema["$defs"]["Notice"];
    let branches = notice["oneOf"]
        .as_array()
        .unwrap_or_else(|| panic!("{notice}"));
    for (kind, shape) in [("started", "Started"), ("finished", "Finished")] {
        let branch = branches
            .iter()
            .find(|b| b["properties"]["kind"]["const"] == kind)
            .unwrap_or_else(|| panic!("{kind}: {notice}"));
        let content = &branch["properties"]["content"];
        assert_eq!(named(&json!([content])), [shape], "{notice}");
    }
}

/// The first object under `value` whose `properties` hold `name`.
fn schema_with<'a>(value: &'a Value, name: &str) -> Option<&'a Value> {
    match value {
        Value::Object(map) => {
            if map.get("properties").and_then(|p| p.get(name)).is_some() {
                return Some(value);
            }
            map.values().find_map(|v| schema_with(v, name))
        }
        Value::Array(list) => list.iter().find_map(|v| schema_with(v, name)),
        _ => None,
    }
}

#[test]
fn json_data_writes_unions_and_discriminated_shapes() {
    let core = paid();
    ok(
        &core,
        "card_create",
        json!({"target": "Shapes:Methods", "value": {"kind": "enum", "values": [
            {"name": "card"}, {"name": "bank"}]}}),
    );
    ok(
        &core,
        "card_create",
        json!({"target": "Shapes:PaymentChoice", "value": {"kind": "value", "discriminator": "method",
            "fields": [{"name": "method", "type": "string"},
                {"name": "number", "type": "string", "variants": ["card"]},
                {"name": "iban", "type": "string", "variants": ["bank"]}],
            "connections": [{"line": "embed", "from": "method", "to": "Shapes:Methods"}]}}),
    );
    ok(
        &core,
        "card_create",
        json!({"target": "Shapes:Holder", "value": {"kind": "entity", "fields": [
            {"name": "invoice", "type": "object"}, {"name": "choice", "type": "object"}]}}),
    );
    ok(
        &core,
        "kind_create",
        json!({"target": "schemaOf", "value": {"of": "line", "label": "形の JSON Schema", "base": "link",
            "from": [{"kinds": ["instance"], "at": "row"}],
            "to": {"kinds": ["entity", "value"], "at": ["card"]},
            "visible": false, "export": {"as": "schema"}}}),
    );
    data(&core, "held", "Shapes:Holder", json!({}));
    add_lines(
        &core,
        "Data:held",
        json!([
            {"line": "schemaOf", "from": "invoice", "to": "Shapes:Invoice"},
            {"line": "schemaOf", "from": "choice", "to": "Shapes:PaymentChoice"}]),
    );
    let made = op(
        &core,
        json!({"op": "tool", "name": "export_create", "arguments": {"project": common::PROJECT,
            "target": "held", "value": {"entries": [
                {"from": "Data", "to": "held.json", "format": "json-data"}]}}}),
    );
    assert!(made.get("error").is_none(), "{made}");
    let got: Value = serde_json::from_str(&exported(&core, "held", "held.json")).unwrap();
    let invoice = schema_with(&got, "payment").unwrap_or_else(|| panic!("{got}"));
    let payment = &invoice["properties"]["payment"];
    assert_eq!(payment["x-discriminator"], "method", "{payment}");
    let members = payment["oneOf"]
        .as_array()
        .unwrap_or_else(|| panic!("{payment}"));
    let consts: Vec<&Value> = members
        .iter()
        .map(|m| &m["properties"]["method"]["const"])
        .collect();
    assert_eq!(consts, [&json!("card"), &json!("bank")], "{payment}");
    assert!(
        members[0]["properties"].get("number").is_some(),
        "{payment}"
    );
    assert!(members[1]["properties"].get("iban").is_some(), "{payment}");
    // A shape told apart by its discriminator: a branch for each of its values, each its fields.
    let choice = got
        .pointer("/0/choice")
        .or_else(|| schema_with(&got, "choice").map(|s| &s["properties"]["choice"]))
        .unwrap_or_else(|| panic!("{got}"));
    let branches = choice["oneOf"]
        .as_array()
        .unwrap_or_else(|| panic!("{choice}"));
    assert_eq!(branches.len(), 2, "{choice}");
    let card = &branches[0]["properties"];
    assert_eq!(card["method"]["const"], "card", "{choice}");
    assert!(
        card.get("number").is_some() && card.get("iban").is_none(),
        "{choice}"
    );
    let bank = &branches[1]["properties"];
    assert_eq!(bank["method"]["const"], "bank", "{choice}");
    assert!(
        bank.get("iban").is_some() && bank.get("number").is_none(),
        "{choice}"
    );
}

#[test]
fn typescript_and_zod_write_a_union_of_the_members() {
    let core = linked();
    ok(
        &core,
        "card_update",
        json!({"target": "Shapes:Link.target", "value": {"also": ["string"]}}),
    );
    // A union holding the shape it is in: written after its shape is, so as a getter.
    ok(
        &core,
        "card_create",
        json!({"target": "Shapes:Tree", "value": {"kind": "entity", "fields": [
            {"name": "child", "type": "string"}],
            "connections": [
                {"line": "embed", "from": "child", "to": "Shapes:Tree"},
                {"line": "embed", "from": "child", "to": "Shapes:Path"}]}}),
    );
    let ts = written(&core, "types.ts");
    for wanted in [
        "  payment?: CardPayment | BankPayment;",
        "  target?: Url | Path | string;",
        "  child?: Tree | Path;",
    ] {
        assert!(ts.contains(wanted), "wanted「{wanted}」: {ts}");
    }
    let notice = &ts[ts
        .find("export type Notice =")
        .unwrap_or_else(|| panic!("{ts}"))..];
    let started = &notice[notice.find("kind: \"started\";").unwrap()..];
    let finished = started.find("kind: \"finished\";").unwrap();
    assert!(
        started[..finished].contains("content?: Started;"),
        "{notice}"
    );
    assert!(
        started[finished..].contains("content?: Finished;"),
        "{notice}"
    );
    let zod = written(&core, "types.zod.ts");
    for wanted in [
        "  payment: z.discriminatedUnion(\"method\", [CardPayment, BankPayment]).optional(),",
        "  target: z.union([Url, Path, z.string()]).optional(),",
        "  get child() { return z.union([Tree, Path]).optional(); },",
    ] {
        assert!(zod.contains(wanted), "wanted「{wanted}」: {zod}");
    }
    let notice = &zod[zod
        .find("export const Notice =")
        .unwrap_or_else(|| panic!("{zod}"))..];
    let started = &notice[notice.find("kind: z.literal(\"started\"),").unwrap()..];
    let finished = started.find("kind: z.literal(\"finished\"),").unwrap();
    assert!(
        started[..finished].contains("content: Started.optional(),"),
        "{notice}"
    );
    assert!(
        started[finished..].contains("content: Finished.optional(),"),
        "{notice}"
    );
}

#[test]
fn markdown_and_mermaid_say_every_member() {
    let core = paid();
    data(
        &core,
        "inv",
        "Shapes:Invoice",
        json!({"payment": {"method": "card", "number": "4111"}}),
    );
    for (row, card) in [("invoice", "Shapes:Invoice"), ("inv", "Data:inv")] {
        ok(
            &core,
            "card_create",
            json!({"target": format!("Docs:Spec.cards.{row}"), "value": {"kind": "card", "target": card}}),
        );
    }
    let text = exported(&core, "docs", "notes/Spec.md");
    let table = text
        .lines()
        .find(|l| l.starts_with("| `payment` |"))
        .unwrap_or_else(|| panic!("{text}"));
    assert!(
        table.contains("CardPayment") && table.contains(" \\| ") && table.contains("BankPayment"),
        "{table}"
    );
    assert!(
        table.find("CardPayment").unwrap() < table.find("BankPayment").unwrap(),
        "{table}"
    );
    for wanted in ["| `payment.method` |", "| `payment.number` |"] {
        assert!(text.contains(wanted), "wanted「{wanted}」: {text}");
    }
    assert!(!text.contains("| `payment.iban` |"), "{text}");
    // Values drawn as cards of their own, so the lines to them are drawn.
    for card in ["Shapes:CardPayment", "Shapes:BankPayment"] {
        ok(
            &core,
            "card_update",
            json!({"target": card, "value": {"standalone": true}}),
        );
    }
    let read = ok(
        &core,
        "section_read",
        json!({"target": "Shapes", "value": {"as": "diagram", "fields": true}}),
    );
    let drawn = read["mermaid"].as_str().unwrap();
    assert!(
        drawn.contains("Invoice : CardPayment | BankPayment payment"),
        "{drawn}"
    );
    for wanted in [
        "Shapes__Invoice *-- Shapes__CardPayment",
        "Shapes__Invoice *-- Shapes__BankPayment",
    ] {
        assert_eq!(
            drawn.matches(wanted).count(),
            1,
            "wanted「{wanted}」: {drawn}"
        );
    }
}

// MARK: - Paths

#[test]
fn value_paths_go_into_the_member_the_value_fits() {
    let core = paid();
    data(
        &core,
        "inv",
        "Shapes:Invoice",
        json!({"payment": {"method": "card", "number": "4111"}}),
    );
    data(
        &core,
        "inv2",
        "Shapes:Invoice",
        json!({"payment": {"method": "bank", "iban": "DE00"}}),
    );
    let read = ok(
        &core,
        "card_read",
        json!({"target": "Data:inv.payment.number"}),
    );
    assert_eq!(read["value"], "4111", "{read}");
    assert_eq!(read["type"], "string", "{read}");
    let read = ok(
        &core,
        "card_read",
        json!({"target": "Data:inv2.payment.iban"}),
    );
    assert_eq!(read["value"], "DE00", "{read}");
    ok(
        &core,
        "card_update",
        json!({"target": "Data:inv.payment.number", "value": {"value": "4242"}}),
    );
    ok(
        &core,
        "card_update",
        json!({"target": "Shapes:CardPayment.number", "value": {"name": "cardNumber"}}),
    );
    let read = ok(&core, "card_read", json!({"target": "Data:inv"}));
    assert_eq!(
        read["data"],
        json!({"payment": {"method": "card", "cardNumber": "4242"}})
    );
    let read = ok(&core, "card_read", json!({"target": "Data:inv2"}));
    assert_eq!(
        read["data"],
        json!({"payment": {"method": "bank", "iban": "DE00"}})
    );
}

#[test]
fn shape_paths_go_into_the_first_member_that_has_the_name() {
    let core = paid();
    // Each name in one shape of the two: both are there to an index.
    ok(
        &core,
        "card_update",
        json!({"target": "Shapes:Invoice", "value": {"indexes": [
            {"fields": ["payment.number"]}, {"fields": ["payment.iban"]}]}}),
    );
    let read = ok(&core, "card_read", json!({"target": "Shapes:Invoice"}));
    assert_eq!(
        read["indexes"],
        json!([{"fields": ["payment.number"]}, {"fields": ["payment.iban"]}])
    );
    // The name both have is the first's; a name one has, that one's.
    for (note, name) in [("PayMethod", "method"), ("PayIban", "iban")] {
        ok(
            &core,
            "card_create",
            json!({"target": format!("Docs:{note}"), "value": {"kind": "note",
                "body": format!("[[Shapes:Invoice.payment.{name}]]")}}),
        );
    }
    let problems = checked(&core, "main").to_string();
    assert!(!problems.contains("Docs:Pay"), "{problems}");
    // A read through the field is sent on to the member the name is in.
    for (name, member) in [
        ("method", "Shapes:CardPayment.method"),
        ("iban", "Shapes:BankPayment.iban"),
    ] {
        let why = refused(
            &core,
            "card_read",
            json!({"target": format!("Shapes:Invoice.payment.{name}")}),
        );
        assert!(why.contains(member), "{why}");
    }
}

// MARK: - Followed and counted

/// The height a card is drawn, in the cells of its section's grid.
fn height(core: &Core, card: &str) -> i64 {
    let read = ok(
        core,
        "card_read",
        json!({"target": card, "value": {"include": ["at"]}}),
    );
    read["size"]["h"]
        .as_i64()
        .unwrap_or_else(|| panic!("{read}"))
}

#[test]
fn renaming_an_enum_value_rewrites_it_inside_a_union_read_by_fit() {
    let core = linked();
    ok(
        &core,
        "card_create",
        json!({"target": "Shapes:Level", "value": {"kind": "enum", "values": [
            {"name": "low"}, {"name": "high"}]}}),
    );
    ok(
        &core,
        "card_create",
        json!({"target": "Shapes:Url.level", "value": {"type": "string"}}),
    );
    add_lines(
        &core,
        "Shapes:Url",
        json!([{"line": "embed", "from": "level", "to": "Shapes:Level"}]),
    );
    data(
        &core,
        "l1",
        "Shapes:Link",
        json!({"target": {"href": "https://example.com", "level": "low"}}),
    );
    let said = ok(
        &core,
        "card_update",
        json!({"target": "Shapes:Level.low", "value": {"name": "lower"}}),
    );
    assert_eq!(
        said["dataRewritten"],
        json!(["Data:l1.target.level"]),
        "{said}"
    );
    let read = ok(&core, "card_read", json!({"target": "Data:l1"}));
    assert_eq!(read["data"]["target"]["level"], "lower", "{read}");
}

#[test]
fn a_data_card_counts_each_element_of_a_union_by_its_holders_discriminator() {
    let core = noticed();
    for name in ["items", "done"] {
        ok(
            &core,
            "card_create",
            json!({"target": format!("Shapes:Notice.{name}"), "value": {"type": "string", "array": true}}),
        );
    }
    add_lines(
        &core,
        "Shapes:Notice",
        json!([
            {"line": "embed", "from": "items", "to": "Shapes:Started",
                "fields": {"when": {"field": "kind", "equals": "started"}}},
            {"line": "embed", "from": "items", "to": "Shapes:Finished",
                "fields": {"when": {"field": "kind", "equals": "finished"}}},
            {"line": "embed", "from": "done", "to": "Shapes:Finished"}]),
    );
    let three = json!([{"code": 1}, {"code": 2}, {"code": 3}]);
    data(
        &core,
        "byWhen",
        "Shapes:Notice",
        json!({"kind": "finished", "items": three}),
    );
    data(
        &core,
        "byOne",
        "Shapes:Notice",
        json!({"kind": "finished", "done": three}),
    );
    // Each element a row and a row of its `code`, as an array of the one shape.
    assert_eq!(height(&core, "Data:byWhen"), height(&core, "Data:byOne"));
}

#[test]
fn a_field_of_no_branch_is_left_out_of_a_data_cards_rows_and_its_markdown() {
    let core = noticed();
    ok(
        &core,
        "card_create",
        json!({"target": "Shapes:NoticeKind.cancelled", "value": {}}),
    );
    ok(
        &core,
        "card_create",
        json!({"target": "Shapes:Plain", "value": {"kind": "entity", "fields": [
            {"name": "kind", "type": "string"}],
            "connections": [{"line": "embed", "from": "kind", "to": "Shapes:NoticeKind"}]}}),
    );
    data(&core, "none", "Shapes:Notice", json!({"kind": "cancelled"}));
    data(&core, "plain", "Shapes:Plain", json!({"kind": "cancelled"}));
    // No line's `when` is `cancelled`: `content` is not a row, as on a shape without it.
    assert_eq!(height(&core, "Data:none"), height(&core, "Data:plain"));
    ok(
        &core,
        "card_create",
        json!({"target": "Docs:Spec.cards.none", "value": {"kind": "card", "target": "Data:none"}}),
    );
    let text = exported(&core, "docs", "notes/Spec.md");
    assert!(text.contains("| `kind` |"), "{text}");
    assert!(!text.contains("| `content` |"), "{text}");
}

#[test]
fn the_discriminator_a_when_names_is_not_let_go() {
    let core = noticed();
    let why = refused(
        &core,
        "card_update",
        json!({"target": "Shapes:Notice", "value": {"discriminator": null}}),
    );
    assert!(why.contains("when の field はカードの判別子です"), "{why}");
    let read = ok(&core, "card_read", json!({"target": "Shapes:Notice"}));
    assert_eq!(read["discriminator"], "kind", "{read}");
}

#[test]
fn renaming_the_discriminator_carries_the_cards_discriminator_and_the_lines_when() {
    let core = noticed();
    data(
        &core,
        "n1",
        "Shapes:Notice",
        json!({"kind": "started", "content": {"at": "2026-12-07T00:00:00Z"}}),
    );
    ok(
        &core,
        "card_update",
        json!({"target": "Shapes:Notice.kind", "value": {"name": "type"}}),
    );
    let read = ok(&core, "card_read", json!({"target": "Shapes:Notice"}));
    assert_eq!(read["discriminator"], "type", "{read}");
    let whens: Vec<&Value> = read["connections"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|l| l["from"] == "content")
        .map(|l| &l["fields"]["when"]["field"])
        .collect();
    assert_eq!(whens, [&json!("type"), &json!("type")], "{read}");
    let data = ok(&core, "card_read", json!({"target": "Data:n1"}));
    assert_eq!(data["data"]["type"], "started", "{data}");
    ok(
        &core,
        "card_update",
        json!({"target": "Data:n1", "value": {"data": {"type": "finished", "content": {"code": 3}}}}),
    );
    assert!(checked(&core, "main").get("cardProblems").is_none());
}

#[test]
fn an_element_of_a_union_array_is_made_by_its_place_even_when_a_member_has_a_key() {
    let core = shapes();
    for (name, other) in [("Cat", "purr"), ("Dog", "bark")] {
        ok(
            &core,
            "card_create",
            json!({"target": format!("Shapes:{name}"), "value": {"kind": "entity", "fields": [
                {"name": "id", "type": "string", "primaryKey": true, "required": true},
                {"name": other, "type": "string"}]}}),
        );
    }
    ok(
        &core,
        "card_create",
        json!({"target": "Shapes:Home", "value": {"kind": "entity", "fields": [
            {"name": "pets", "type": "string", "array": true}],
            "connections": [
                {"line": "embed", "from": "pets", "to": "Shapes:Cat"},
                {"line": "embed", "from": "pets", "to": "Shapes:Dog"}]}}),
    );
    data(&core, "home", "Shapes:Home", json!({"pets": []}));
    ok(
        &core,
        "card_create",
        json!({"target": "Data:home.pets[0]", "value": {"value": {"id": "c1", "purr": "soft"}}}),
    );
    ok(
        &core,
        "card_create",
        json!({"target": "Data:home.pets[1]", "value": {"value": {"id": "d1", "bark": "loud"}}}),
    );
    let read = ok(&core, "card_read", json!({"target": "Data:home"}));
    assert_eq!(
        read["data"],
        json!({"pets": [{"id": "c1", "purr": "soft"}, {"id": "d1", "bark": "loud"}]}),
        "{read}"
    );
}

#[test]
fn a_fixed_value_that_may_be_null_takes_null_in_every_format() {
    let core = shapes();
    ok(
        &core,
        "card_create",
        json!({"target": "Shapes:Marked", "value": {"kind": "value", "fields": [
            {"name": "mark", "type": "string", "const": "x", "nullable": true}]}}),
    );
    let made = data(&core, "marked", "Shapes:Marked", json!({"mark": null}));
    assert!(made.get("warnings").is_none(), "{made}");
    let schema: Value = serde_json::from_str(&written(&core, "types.schema.json")).unwrap();
    let mark = &schema["$defs"]["Marked"]["properties"]["mark"];
    assert_eq!(mark["enum"], json!(["x", null]), "{mark}");
    assert!(mark.get("const").is_none(), "{mark}");
    let ts = written(&core, "types.ts");
    assert!(ts.contains("mark?: \"x\" | null;"), "{ts}");
    let zod = written(&core, "types.zod.ts");
    assert!(zod.contains("z.literal(\"x\").nullable()"), "{zod}");
    // The data's JSON Schema, by a line that says which shape a data card's field holds.
    ok(
        &core,
        "card_create",
        json!({"target": "Shapes:Holder", "value": {"kind": "entity", "fields": [
            {"name": "marked", "type": "object"}]}}),
    );
    ok(
        &core,
        "kind_create",
        json!({"target": "schemaOf", "value": {"of": "line", "label": "形の JSON Schema", "base": "link",
            "from": [{"kinds": ["instance"], "at": "row"}],
            "to": {"kinds": ["entity", "value"], "at": ["card"]},
            "visible": false, "export": {"as": "schema"}}}),
    );
    data(&core, "held", "Shapes:Holder", json!({}));
    add_lines(
        &core,
        "Data:held",
        json!([{"line": "schemaOf", "from": "marked", "to": "Shapes:Marked"}]),
    );
    let made = op(
        &core,
        json!({"op": "tool", "name": "export_create", "arguments": {"project": common::PROJECT,
            "target": "held", "value": {"entries": [
                {"from": "Data", "to": "held.json", "format": "json-data"}]}}}),
    );
    assert!(made.get("error").is_none(), "{made}");
    let got: Value = serde_json::from_str(&exported(&core, "held", "held.json")).unwrap();
    let marked = schema_with(&got, "mark").unwrap_or_else(|| panic!("{got}"));
    let mark = &marked["properties"]["mark"];
    assert_eq!(mark["enum"], json!(["x", null]), "{mark}");
    assert!(mark.get("const").is_none(), "{mark}");
}

/// A data card as the screen reads it (`project_detail`).
fn on_screen(core: &Core, name: &str) -> Value {
    let detail = op(
        core,
        json!({"op": "project_detail", "project": project_id(core)}),
    )["result"]
        .clone();
    detail["schemas"]
        .as_array()
        .unwrap()
        .iter()
        .find(|c| c["name"] == name)
        .cloned()
        .unwrap_or_else(|| panic!("{name}"))
}

/// A card's id, as the screen has it (`card_read` does not say ids).
fn id_of(core: &Core, name: &str) -> Value {
    on_screen(core, name)["id"].clone()
}

#[test]
fn the_screen_is_told_the_member_each_union_value_is_read_by() {
    let core = noticed();
    // Two members a value's keys both meet, told apart by the type of `n` alone.
    for (name, kind) in [("Num", "int"), ("Text", "string")] {
        ok(
            &core,
            "card_create",
            json!({"target": format!("Shapes:{name}"), "value": {"kind": "value", "fields": [
                {"name": "n", "type": kind}]}}),
        );
    }
    ok(
        &core,
        "card_create",
        json!({"target": "Shapes:Holder", "value": {"kind": "entity", "fields": [
            {"name": "one", "type": "string"}, {"name": "many", "type": "string", "array": true}],
            "connections": [
                {"line": "embed", "from": "one", "to": "Shapes:Num"},
                {"line": "embed", "from": "one", "to": "Shapes:Text"},
                {"line": "embed", "from": "many", "to": "Shapes:Num"},
                {"line": "embed", "from": "many", "to": "Shapes:Text"}]}}),
    );
    data(
        &core,
        "held",
        "Shapes:Holder",
        json!({"one": {"n": "x"}, "many": [{"n": 1}, {"n": "y"}]}),
    );
    let (num, text) = (id_of(&core, "Num"), id_of(&core, "Text"));
    let held = on_screen(&core, "held");
    assert_eq!(
        held["unionReads"],
        json!({"one": text, "many[0]": num, "many[1]": text}),
        "{held}"
    );
    // A field its lines' `when` limits, read by its branch's member though nothing is written in it.
    data(&core, "note", "Shapes:Notice", json!({"kind": "finished"}));
    let note = on_screen(&core, "note");
    assert_eq!(
        note["unionReads"],
        json!({"content": id_of(&core, "Finished")}),
        "{note}"
    );
    // A card with no union has none to tell.
    data(
        &core,
        "plain",
        "Shapes:CardPayment",
        json!({"method": "card"}),
    );
    assert!(on_screen(&core, "plain").get("unionReads").is_none());
}

#[test]
fn a_shape_two_lines_reach_is_said_once() {
    let core = noticed();
    ok(
        &core,
        "card_create",
        json!({"target": "Shapes:NoticeKind.resumed", "value": {}}),
    );
    add_lines(
        &core,
        "Shapes:Notice",
        json!([{"line": "embed", "from": "content", "to": "Shapes:Started",
            "fields": {"when": {"field": "kind", "equals": "resumed"}}}]),
    );
    ok(
        &core,
        "card_create",
        json!({"target": "Docs:Spec.cards.notice", "value": {"kind": "card", "target": "Shapes:Notice"}}),
    );
    let text = exported(&core, "docs", "notes/Spec.md");
    let row = text
        .lines()
        .find(|l| l.starts_with("| `content` |"))
        .unwrap_or_else(|| panic!("{text}"));
    assert_eq!(row.matches("Started").count(), 1, "{row}");
    let read = ok(
        &core,
        "section_read",
        json!({"target": "Shapes", "value": {"as": "diagram", "fields": true}}),
    );
    let drawn = read["mermaid"].as_str().unwrap();
    assert!(
        drawn.contains("Notice : Started | Finished content"),
        "{drawn}"
    );
    // Both values still pick their member.
    data(
        &core,
        "again",
        "Shapes:Notice",
        json!({"kind": "resumed", "content": {"at": "2026-12-07T00:00:00Z"}}),
    );
    data_refused(
        &core,
        "again",
        json!({"kind": "resumed", "content": {"code": 3}}),
    );
}

#[test]
fn nested_untagged_unions_are_checked_once_per_value_and_member() {
    const LEVELS: usize = 20;
    let core = shapes();
    // Built from the bottom up, so that each level's `next` can name the level below.
    for level in (0..LEVELS).rev() {
        for own in ["a", "b", "c"] {
            let name = format!("Shapes:L{level}_{own}");
            let mut fields = vec![json!({"name": own, "type": "int"})];
            let mut lines = Vec::new();
            if level + 1 < LEVELS {
                fields.insert(0, json!({"name": "next", "type": "string"}));
                for below in ["a", "b", "c"] {
                    lines.push(json!({"line": "embed", "from": "next",
                        "to": format!("Shapes:L{}_{below}", level + 1)}));
                }
            }
            ok(
                &core,
                "card_create",
                json!({"target": name, "value": {"kind": "value", "fields": fields, "connections": lines}}),
            );
        }
    }
    ok(
        &core,
        "card_create",
        json!({"target": "Shapes:Root", "value": {"kind": "entity",
            "fields": [{"name": "next", "type": "string"}],
            "connections": [
                {"line": "embed", "from": "next", "to": "Shapes:L0_a"},
                {"line": "embed", "from": "next", "to": "Shapes:L0_b"},
                {"line": "embed", "from": "next", "to": "Shapes:L0_c"}]}}),
    );
    // Every level is `c`'s, found only after `a` and `b` were tried all the way down.
    let mut value = json!({"c": 1});
    for _ in 1..LEVELS {
        value = json!({"next": value, "c": 1});
    }
    let (done, finished) = std::sync::mpsc::channel();
    std::thread::spawn(move || {
        data(&core, "r", "Shapes:Root", json!({"next": value}));
        ok(&core, "card_read", json!({"target": "Data:r"}));
        let _ = done.send(());
    });
    match finished.recv_timeout(std::time::Duration::from_secs(5)) {
        Ok(()) => {}
        Err(std::sync::mpsc::RecvTimeoutError::Timeout) => {
            panic!("入れ子の和の確かめが 5 秒で終わらない")
        }
        Err(_) => panic!("書き込みか読みが断られた（上の出力）"),
    }
}
