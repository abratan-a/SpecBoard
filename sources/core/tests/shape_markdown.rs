//! A shape and a data card read as Markdown (`card_read`'s `as: markdown`): the tables the export's
//! documents write of them, with the card's rules and lines after, and none of what places it or
//! points back at it. A kind it cannot read is told every kind it can.

use crate::common;

use common::{headers, ok, op, script_store};
use serde_json::{Value, json};
use specboard_core::Core;

fn markdown(core: &Core, target: &str) -> String {
    let read = ok(
        core,
        "card_read",
        json!({"target": target, "value": {"as": "markdown"}}),
    );
    read["markdown"]
        .as_str()
        .unwrap_or_else(|| panic!("{read}"))
        .to_string()
}

#[test]
fn an_entity_reads_as_markdown_with_its_fields_indexes_rules_and_lines() {
    let core = Core::open(script_store()).unwrap();
    ok(
        &core,
        "card_update",
        json!({"target": "Schemas/Ordering:Order", "value": {"indexes": [{"fields": ["customer_id"]}]}}),
    );
    ok(
        &core,
        "card_update",
        json!({"target": "Schemas/Ordering:Order.total", "value": {"rules": [
            {"kind": "derivedFrom", "from": "lines[].qty"}]}}),
    );
    let text = markdown(&core, "Schemas/Ordering:Order");
    assert!(text.starts_with("# 注文\n"), "{text}");
    assert!(text.contains("注文の記録"), "{text}");
    for field in ["`status`", "`lines`", "`customer_id`", "`total`"] {
        assert!(text.contains(&format!("| {field} |")), "{field}: {text}");
    }
    assert!(text.contains("| インデックス |"), "{text}");
    assert!(text.contains("| customer\\_id |"), "{text}");
    let rules = text
        .split_once("## 検証ルール\n")
        .unwrap_or_else(|| panic!("{text}"))
        .1;
    assert!(rules.contains("- sumOf("), "{text}");
    assert!(
        rules.contains("- `total`: derivedFrom(from=Order.lines[].qty)"),
        "{text}"
    );
    let lines = text
        .split_once("## 線\n")
        .unwrap_or_else(|| panic!("{text}"))
        .1;
    assert!(lines.contains("signedBy"), "{text}");
    assert!(lines.contains("[[Schemas:Customer]]"), "{text}");
    for absent in ["topLeft", "0e248de1", "referencedBy"] {
        assert!(!text.contains(absent), "{absent}: {text}");
    }
}

#[test]
fn an_enum_and_a_data_card_read_as_markdown() {
    let core = Core::open(script_store()).unwrap();
    let mut tree = ok(&core, "project_read", json!({}))["projectTree"].clone();
    tree["main_sections"]
        .as_array_mut()
        .unwrap()
        .push(json!({"type": "definition", "name": "Data"}));
    ok(
        &core,
        "project_update",
        json!({"value": {"project_tree": tree}}),
    );
    ok(
        &core,
        "card_create",
        json!({"value": {
            "Data:Port": {"kind": "value", "fields": [
                {"name": "number", "type": "int"},
                {"name": "protocol", "type": "string"}]}
        }}),
    );
    ok(
        &core,
        "card_create",
        json!({"target": "Data:ssh", "value": {"kind": "instance", "of": "Data:Port",
            "data": {"number": 22, "protocol": "tcp"}}}),
    );
    let status = markdown(&core, "Schemas:Status");
    assert!(status.starts_with("# Status\n"), "{status}");
    assert!(status.contains("| 値 | 表示名 |"), "{status}");
    assert!(status.contains("| `open` | 受付 |"), "{status}");
    let ssh = markdown(&core, "Data:ssh");
    assert!(ssh.starts_with("# ssh\n"), "{ssh}");
    assert!(ssh.contains("[[Data:Port]]"), "{ssh}");
    assert!(ssh.contains("| `number` | int | `22` |"), "{ssh}");
    assert!(ssh.contains("`\"tcp\"`"), "{ssh}");
}

#[test]
fn a_kind_markdown_cannot_read_is_told_every_kind_that_can() {
    let core = Core::open(script_store()).unwrap();
    for lang in ["ja", "en"] {
        let message = json!({
            "jsonrpc": "2.0", "id": 1, "method": "tools/call",
            "params": {"name": "card_read", "arguments": {"project": common::PROJECT,
                "target": "Schemas:Orders", "value": {"as": "markdown"}}}
        });
        let reply = op(
            &core,
            json!({"op": "mcp", "message": message, "headers": headers(&core), "lang": lang}),
        );
        let result: &Value = &reply["result"]["body"]["result"];
        assert_eq!(result["isError"], true, "{lang}: {reply}");
        let said = result["content"][0]["text"].as_str().unwrap();
        for kind in [
            "spec",
            "entity",
            "value",
            "enum",
            "instance",
            "flow",
            "table",
            "note",
            "structdoc",
        ] {
            assert!(said.contains(kind), "{lang}: {kind}: {said}");
        }
    }
}
