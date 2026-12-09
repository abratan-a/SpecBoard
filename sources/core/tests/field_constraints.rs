//! A field's default, range, length and count (`specboard://SpecBoard/Docs/Design:CardKinds`): kept as
//! the field's keys under JSON Schema's names, held to the field's type as they are written, a
//! default to what the field takes, data to all of them; an entity's indexes, following the renames
//! of the fields they name; and each written out under the names its format reads.

use crate::common;

use common::{checked, mcp, ok, op, project_id, refused, script_store};
use serde_json::{Value, json};
use specboard_core::Core;

/// The sample project with `Schemas:Config` (`port` int, `host` string, `tags` a list of strings)
/// and a data section `Definitions` under main's root.
fn with_config() -> Core {
    let core = Core::open(script_store()).unwrap();
    let read = ok(&core, "project_read", json!({}));
    let mut tree = read["projectTree"].clone();
    tree["main_sections"]
        .as_array_mut()
        .unwrap()
        .push(json!({"type": "definition", "name": "Definitions"}));
    ok(
        &core,
        "project_update",
        json!({"value": {"project_tree": tree}}),
    );
    ok(
        &core,
        "card_create",
        json!({"target": "Schemas:Config", "value": {"kind": "entity", "fields": [
            {"name": "port", "type": "int"},
            {"name": "host", "type": "string"},
            {"name": "tags", "type": "string", "array": true}]}}),
    );
    core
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

fn update(core: &Core, target: &str, value: Value) -> Value {
    ok(
        core,
        "card_update",
        json!({"target": target, "value": value}),
    )
}

fn update_refused(core: &Core, target: &str, value: Value) -> String {
    refused(
        core,
        "card_update",
        json!({"target": target, "value": value}),
    )
}

/// `Schemas:Account` (`tenant`, `email`, `createdAt`).
fn account(core: &Core) {
    ok(
        core,
        "card_create",
        json!({"target": "Schemas:Account", "value": {"kind": "entity", "fields": [
            {"name": "tenant", "type": "uuid"},
            {"name": "email", "type": "email"},
            {"name": "createdAt", "type": "datetime"}]}}),
    );
}

/// The text of one file an export of the sample writes.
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

/// `Schemas:Config` as the exports' tests have it: `port` (default 8080, 1〜65535), `host` (required,
/// 1〜253, a pattern), `tags` (1〜10, each at most 40, default ["a"]), `code` (two patterns), `name`
/// (required, default "x"), `ratio` (decimal, required, 0〜1); and `Schemas:Account` with two indexes.
fn written_out() -> Core {
    let core = with_config();
    update(
        &core,
        "Schemas:Config.port",
        json!({"label": "ポート", "default": 8080, "minimum": 1, "maximum": 65535}),
    );
    update(
        &core,
        "Schemas:Config.host",
        json!({"required": true, "minLength": 1, "maxLength": 253,
            "rules": [{"kind": "pattern", "regex": "^[a-z0-9.-]+$"}]}),
    );
    update(
        &core,
        "Schemas:Config.tags",
        json!({"minItems": 1, "maxItems": 10, "maxLength": 40, "default": ["a"]}),
    );
    for (name, value) in [
        (
            "code",
            json!({"type": "string", "rules": [
                {"kind": "pattern", "regex": "^[A-Z]+$"}, {"kind": "pattern", "regex": "^.{3}$"}]}),
        ),
        (
            "name",
            json!({"type": "string", "required": true, "default": "x"}),
        ),
        (
            "ratio",
            json!({"type": "decimal", "required": true, "minimum": 0, "maximum": 1}),
        ),
    ] {
        ok(
            &core,
            "card_create",
            json!({"target": format!("Schemas:Config.{name}"), "value": value}),
        );
    }
    account(&core);
    update(
        &core,
        "Schemas:Account",
        json!({"indexes": [{"fields": ["tenant", "email"], "unique": true}, {"fields": ["createdAt"]}]}),
    );
    core
}

#[test]
fn constraints_are_written_read_back_and_taken_away_with_null() {
    let core = with_config();
    update(
        &core,
        "Schemas:Config.port",
        json!({"default": 8080, "minimum": 1, "maximum": 65535}),
    );
    update(
        &core,
        "Schemas:Config.host",
        json!({"minLength": 1, "maxLength": 253}),
    );
    update(
        &core,
        "Schemas:Config.tags",
        json!({"minItems": 1, "maxItems": 10, "maxLength": 40}),
    );
    ok(
        &core,
        "card_create",
        json!({"target": "Schemas:Config.timeout", "value": {"type": "float", "minimum": 0.5, "default": 30}}),
    );
    assert_eq!(
        field(&core, "Schemas:Config", "port"),
        json!({"name": "port", "type": "int", "default": 8080, "minimum": 1, "maximum": 65535})
    );
    assert_eq!(
        field(&core, "Schemas:Config", "host"),
        json!({"name": "host", "type": "string", "minLength": 1, "maxLength": 253})
    );
    assert_eq!(
        field(&core, "Schemas:Config", "tags"),
        json!({"name": "tags", "type": "string", "array": true,
            "minItems": 1, "maxItems": 10, "maxLength": 40})
    );
    assert_eq!(
        field(&core, "Schemas:Config", "timeout"),
        json!({"name": "timeout", "type": "float", "minimum": 0.5, "default": 30})
    );
    // Null takes one away, the others stay.
    update(&core, "Schemas:Config.port", json!({"maximum": null}));
    assert_eq!(
        field(&core, "Schemas:Config", "port"),
        json!({"name": "port", "type": "int", "default": 8080, "minimum": 1})
    );
}

#[test]
fn a_key_the_type_does_not_take_is_refused() {
    let core = with_config();
    let before = (
        field(&core, "Schemas:Config", "port"),
        field(&core, "Schemas:Config", "host"),
    );
    for (target, value, wanted) in [
        (
            "host",
            json!({"minimum": 1}),
            "minimum は int・float・decimal に書けます",
        ),
        (
            "port",
            json!({"minLength": 1}),
            "minLength は string・text・url・email に書けます",
        ),
        (
            "port",
            json!({"minItems": 1}),
            "minItems は配列のフィールドに書けます",
        ),
        (
            "port",
            json!({"minimum": 10, "maximum": 5}),
            "minimum 10 が maximum 5 より大きいです",
        ),
        (
            "host",
            json!({"minLength": -1}),
            "minLength は 0 以上の整数です",
        ),
        // Not a whole number: the tool's arguments say so before the field does.
        (
            "host",
            json!({"maxLength": 1.5}),
            "maxLength は integer で指定してください",
        ),
        (
            "port",
            json!({"const": 80, "default": 80}),
            "const と default は一緒に書けません",
        ),
    ] {
        let why = update_refused(&core, &format!("Schemas:Config.{target}"), value.clone());
        assert!(why.contains(wanted), "{target} {value}: {why}");
    }
    assert_eq!(
        (
            field(&core, "Schemas:Config", "port"),
            field(&core, "Schemas:Config", "host"),
        ),
        before
    );
}

#[test]
fn changing_the_type_asks_the_keys_it_no_longer_takes_to_go() {
    let core = with_config();
    update(
        &core,
        "Schemas:Config.port",
        json!({"minimum": 1, "maximum": 65535}),
    );
    let why = update_refused(&core, "Schemas:Config.port", json!({"type": "string"}));
    for wanted in [
        "minimum は int・float・decimal に書けます",
        "maximum は int・float・decimal に書けます",
        "null",
    ] {
        assert!(why.contains(wanted), "wanted「{wanted}」: {why}");
    }
    assert_eq!(field(&core, "Schemas:Config", "port")["type"], "int");
    update(
        &core,
        "Schemas:Config.port",
        json!({"type": "string", "minimum": null, "maximum": null}),
    );
    assert_eq!(
        field(&core, "Schemas:Config", "port"),
        json!({"name": "port", "type": "string"})
    );
}

/// `Schemas:Config` whose `port` has 1〜65535, `level` embeds `Schemas:Level` (debug・info), `host` has a
/// pattern and at most 253, and `tags` at least one.
fn with_level() -> Core {
    let core = with_config();
    ok(
        &core,
        "card_create",
        json!({"target": "Schemas:Level", "value": {"kind": "enum",
            "values": [{"name": "debug"}, {"name": "info"}]}}),
    );
    ok(
        &core,
        "card_create",
        json!({"target": "Schemas:Config.level", "value": {"type": "string"}}),
    );
    update(
        &core,
        "Schemas:Config",
        json!({"connections": {"add": [{"line": "embed", "from": "level", "to": "Schemas:Level"}]}}),
    );
    update(
        &core,
        "Schemas:Config.port",
        json!({"minimum": 1, "maximum": 65535}),
    );
    update(
        &core,
        "Schemas:Config.host",
        json!({"maxLength": 253, "rules": [{"kind": "pattern", "regex": "^[a-z0-9.-]+$"}]}),
    );
    update(&core, "Schemas:Config.tags", json!({"minItems": 1}));
    core
}

#[test]
fn a_default_the_field_does_not_take_is_refused() {
    let core = with_level();
    for (target, default, wanted) in [
        ("port", json!(70000), "65535 より大きい"),
        ("port", json!("8080"), "整数ではありません"),
        ("level", json!("trace"), "Level の値ではありません"),
        (
            "host",
            json!("Web_01"),
            "pattern ^[a-z0-9.-]+$ に合いません",
        ),
        ("tags", json!([]), "1 個より少ない"),
    ] {
        let why = update_refused(
            &core,
            &format!("Schemas:Config.{target}"),
            json!({"default": default}),
        );
        assert!(
            why.contains(wanted) && why.contains("default"),
            "{target} {default}: {why}"
        );
        assert!(
            field(&core, "Schemas:Config", target)
                .get("default")
                .is_none(),
            "{target}"
        );
    }
    for (target, default) in [
        ("port", json!(8080)),
        ("level", json!("info")),
        ("host", json!("example.org")),
        ("tags", json!(["a"])),
    ] {
        update(
            &core,
            &format!("Schemas:Config.{target}"),
            json!({"default": default}),
        );
        assert_eq!(
            field(&core, "Schemas:Config", target)["default"],
            default,
            "{target}"
        );
    }
}

#[test]
fn a_default_made_wrong_by_another_card_is_said_by_the_inspection_only() {
    let core = with_level();
    update(&core, "Schemas:Config.level", json!({"default": "info"}));
    ok(
        &core,
        "card_delete",
        json!({"target": "Schemas:Level.info"}),
    );
    update(
        &core,
        "Schemas:Config.port",
        json!({"description": "待ち受けるポート"}),
    );
    let problems = checked(&core, "main")["cardProblems"].to_string();
    for wanted in [
        "Schemas:Config.level",
        "\\\"info\\\"",
        "Level の値ではありません",
    ] {
        assert!(problems.contains(wanted), "wanted「{wanted}」: {problems}");
    }
}

/// `port` 1〜65535, `host` 1〜253 characters, `tags` 1〜10 of at most 40, `ratio` a decimal 0〜1;
/// a data card `Definitions:dev` of it.
fn with_dev() -> Core {
    let core = with_config();
    update(
        &core,
        "Schemas:Config.port",
        json!({"minimum": 1, "maximum": 65535}),
    );
    update(
        &core,
        "Schemas:Config.host",
        json!({"minLength": 1, "maxLength": 253}),
    );
    update(
        &core,
        "Schemas:Config.tags",
        json!({"minItems": 1, "maxItems": 10, "maxLength": 40}),
    );
    ok(
        &core,
        "card_create",
        json!({"target": "Schemas:Config.ratio", "value": {"type": "decimal", "minimum": 0, "maximum": 1}}),
    );
    ok(
        &core,
        "card_create",
        json!({"target": "Definitions:dev", "value": {"kind": "instance", "of": "Schemas:Config",
            "data": {"port": 80, "host": "a", "tags": ["a"], "ratio": "0.5"}}}),
    );
    core
}

#[test]
fn data_is_held_to_ranges_lengths_and_counts() {
    let core = with_dev();
    let why = update_refused(
        &core,
        "Definitions:dev",
        json!({"data": {"port": 0, "host": "", "tags": [], "ratio": "1.5"}}),
    );
    for wanted in [
        "Definitions:dev.port: 1 より小さい値です（1 以上）",
        "Definitions:dev.host: 1 字より短い文字です（1 字以上）",
        "Definitions:dev.tags: 1 個より少ない配列です（1 個以上）",
        "Definitions:dev.ratio: 1 より大きい値です（1 以下）",
    ] {
        assert!(why.contains(wanted), "wanted「{wanted}」: {why}");
    }
    let read = ok(&core, "card_read", json!({"target": "Definitions:dev"}));
    assert_eq!(
        read["data"],
        json!({"port": 80, "host": "a", "tags": ["a"], "ratio": "0.5"})
    );
    // Four characters, however many bytes.
    update(
        &core,
        "Definitions:dev",
        json!({"data": {"port": 8080, "host": "例.jp", "tags": ["a"], "ratio": "0.25"}}),
    );
    let why = update_refused(
        &core,
        "Definitions:dev.tags[0]",
        json!({"value": "x".repeat(41)}),
    );
    assert!(
        why.contains("Definitions:dev.tags[0]: 40 字より長い文字です（40 字以下）"),
        "{why}"
    );
}

#[test]
fn a_value_out_of_a_range_written_before_is_said_and_left_out_of_examples() {
    let core = with_config();
    for (name, port) in [("dev", 0), ("prod", 443)] {
        ok(
            &core,
            "card_create",
            json!({"target": format!("Definitions:{name}"), "value": {"kind": "instance",
                "of": "Schemas:Config", "data": {"port": port}}}),
        );
    }
    update(&core, "Schemas:Config.port", json!({"minimum": 1}));
    let problems = checked(&core, "main")["cardProblems"].to_string();
    assert!(problems.contains("Definitions:dev.port"), "{problems}");
    assert!(!problems.contains("Definitions:prod"), "{problems}");
    let schema: Value =
        serde_json::from_str(&exported(&core, "schema", "types.schema.json")).unwrap();
    assert_eq!(
        schema["$defs"]["Config"]["examples"],
        json!([{"port": 443}])
    );
}

/// `Schemas:Account` with a field `profile` (an object holding `locale`).
fn with_profile(core: &Core) {
    account(core);
    ok(
        core,
        "card_create",
        json!({"target": "Schemas:Account.profile", "value": {"type": "object"}}),
    );
    ok(
        core,
        "card_create",
        json!({"target": "Schemas:Account.profile.locale", "value": {"type": "string"}}),
    );
}

#[test]
fn indexes_are_written_read_and_follow_a_rename() {
    let core = with_config();
    with_profile(&core);
    update(
        &core,
        "Schemas:Account",
        json!({"indexes": [{"fields": ["tenant", "email"], "unique": true},
            {"fields": ["createdAt"]}, {"fields": ["profile.locale"]}]}),
    );
    let read = ok(&core, "card_read", json!({"target": "Schemas:Account"}));
    assert_eq!(
        read["indexes"],
        json!([{"fields": ["tenant", "email"], "unique": true},
            {"fields": ["createdAt"]}, {"fields": ["profile.locale"]}])
    );
    update(&core, "Schemas:Account.email", json!({"name": "mail"}));
    update(
        &core,
        "Schemas:Account.profile.locale",
        json!({"name": "lang"}),
    );
    let read = ok(&core, "card_read", json!({"target": "Schemas:Account"}));
    assert_eq!(
        read["indexes"],
        json!([{"fields": ["tenant", "mail"], "unique": true},
            {"fields": ["createdAt"]}, {"fields": ["profile.lang"]}])
    );
}

#[test]
fn a_wrong_index_is_refused() {
    let core = with_config();
    account(&core);
    ok(
        &core,
        "card_create",
        json!({"target": "Schemas:Money", "value": {"kind": "value",
            "fields": [{"name": "amount", "type": "decimal"}]}}),
    );
    for (target, indexes, wanted) in [
        (
            "Schemas:Account",
            json!([{"fields": ["nope"]}]),
            "nope は Account にありません",
        ),
        (
            "Schemas:Account",
            json!([{"fields": []}]),
            "フィールドが 1 つもありません",
        ),
        (
            "Schemas:Account",
            json!([{"fields": ["email"], "unique": true}]),
            "フィールド 1 つの一意は、フィールドの unique で書きます",
        ),
        (
            "Schemas:Account",
            json!([{"fields": ["tenant", "email"]}, {"fields": ["tenant", "email"], "unique": true}]),
            "同じフィールドを同じ順で挙げたインデックスがもうあります",
        ),
        (
            "Schemas:Money",
            json!([{"fields": ["amount"]}]),
            "indexes は entity にだけ書けます",
        ),
    ] {
        let why = update_refused(&core, target, json!({"indexes": indexes}));
        assert!(why.contains(wanted), "{indexes}: {why}");
    }
    // Another order is another index.
    update(
        &core,
        "Schemas:Account",
        json!({"indexes": [{"fields": ["tenant", "email"]}, {"fields": ["email", "tenant"]}]}),
    );
    let read = ok(&core, "card_read", json!({"target": "Schemas:Account"}));
    assert_eq!(
        read["indexes"],
        json!([{"fields": ["tenant", "email"]}, {"fields": ["email", "tenant"]}])
    );
}

#[test]
fn a_field_an_index_names_can_be_removed_and_is_said_broken() {
    let core = with_config();
    account(&core);
    let indexes = json!([{"fields": ["tenant", "email"], "unique": true}]);
    update(&core, "Schemas:Account", json!({"indexes": indexes}));
    let gone = ok(
        &core,
        "card_delete",
        json!({"target": "Schemas:Account.email"}),
    );
    let warned = gone["warnings"].to_string();
    assert!(
        warned.contains("indexes") && warned.contains("email"),
        "{gone}"
    );
    let read = ok(&core, "card_read", json!({"target": "Schemas:Account"}));
    assert_eq!(read["indexes"], indexes);
    let broken = checked(&core, "main")["brokenPaths"].to_string();
    for wanted in ["Schemas:Account", "indexes[0]", "email"] {
        assert!(broken.contains(wanted), "wanted「{wanted}」: {broken}");
    }
}

#[test]
fn json_schema_writes_the_constraints_as_its_keywords() {
    let core = written_out();
    let schema: Value =
        serde_json::from_str(&exported(&core, "schema", "types.schema.json")).unwrap();
    let config = &schema["$defs"]["Config"]["properties"];
    assert_eq!(
        config["port"],
        json!({"type": "integer", "minimum": 1, "maximum": 65535, "default": 8080}),
        "{config}"
    );
    let host = &config["host"];
    assert_eq!(
        (&host["minLength"], &host["maxLength"], &host["pattern"]),
        (&json!(1), &json!(253), &json!("^[a-z0-9.-]+$")),
        "{host}"
    );
    assert_eq!(
        config["tags"],
        json!({"type": "array", "items": {"type": "string", "maxLength": 40},
            "minItems": 1, "maxItems": 10, "default": ["a"]})
    );
    let code = &config["code"];
    assert_eq!(
        code["allOf"],
        json!([{"pattern": "^[A-Z]+$"}, {"pattern": "^.{3}$"}]),
        "{code}"
    );
    assert_eq!(code["x-rules"].as_array().map(Vec::len), Some(2), "{code}");
    assert!(code.get("pattern").is_none(), "{code}");
    assert_eq!(
        config["ratio"],
        json!({"type": "string", "format": "decimal", "minimum": 0, "maximum": 1})
    );
    assert_eq!(
        schema["$defs"]["Account"]["x-indexes"],
        json!([{"fields": ["tenant", "email"], "unique": true}, {"fields": ["createdAt"]}])
    );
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
fn json_data_schemas_write_the_constraints() {
    let core = written_out();
    ok(
        &core,
        "kind_create",
        json!({"target": "schemaOf", "value": {"of": "line", "label": "形の JSON Schema", "base": "link",
            "from": [{"kinds": ["instance"], "at": "row"}],
            "to": {"kinds": ["entity", "value"], "at": ["card"]},
            "visible": false, "export": {"as": "schema"}}}),
    );
    ok(
        &core,
        "card_create",
        json!({"target": "Schemas:Holder", "value": {"kind": "entity", "fields": [
            {"name": "config", "type": "object"}, {"name": "account", "type": "object"}]}}),
    );
    ok(
        &core,
        "card_create",
        json!({"target": "Definitions:held", "value": {"kind": "instance", "of": "Schemas:Holder",
            "data": {},
            "connections": [
                {"line": "schemaOf", "from": "config", "to": "Schemas:Config"},
                {"line": "schemaOf", "from": "account", "to": "Schemas:Account"}]}}),
    );
    let made = op(
        &core,
        json!({"op": "tool", "name": "export_create", "arguments": {"project": common::PROJECT,
            "target": "held", "value": {"entries": [
                {"from": "Definitions", "to": "held.json", "format": "json-data"}]}}}),
    );
    assert!(made.get("error").is_none(), "{made}");
    let got: Value = serde_json::from_str(&exported(&core, "held", "held.json")).unwrap();
    let config = schema_with(&got, "port").unwrap_or_else(|| panic!("{got}"));
    let port = &config["properties"]["port"];
    assert_eq!(
        (&port["minimum"], &port["maximum"], &port["default"]),
        (&json!(1), &json!(65535), &json!(8080)),
        "{port}"
    );
    let tags = &config["properties"]["tags"];
    assert_eq!(
        (
            &tags["minItems"],
            &tags["maxItems"],
            &tags["items"]["maxLength"]
        ),
        (&json!(1), &json!(10), &json!(40)),
        "{tags}"
    );
    assert_eq!(
        config["properties"]["host"]["pattern"], "^[a-z0-9.-]+$",
        "{config}"
    );
    let account = schema_with(&got, "tenant").unwrap_or_else(|| panic!("{got}"));
    assert!(account.get("x-indexes").is_none(), "{account}");
}

#[test]
fn zod_writes_min_max_and_default() {
    let core = written_out();
    let text = exported(&core, "zod", "types.zod.ts");
    for wanted in [
        "  port: z.int().min(1).max(65535).default(8080),",
        "  host: z.string().min(1).max(253).regex(/^[a-z0-9.-]+$/),",
        "  tags: z.array(z.string().max(40)).min(1).max(10).default([\"a\"]),",
        "  // 既定値: \"x\"\n  name: z.string(),",
        "  // 範囲: 0〜1\n  ratio: z.string(),",
        " * インデックス: tenant, email（一意）\n",
        " * インデックス: createdAt\n",
    ] {
        assert!(text.contains(wanted), "wanted「{wanted}」: {text}");
    }
}

#[test]
fn an_arrays_pattern_is_its_elements_in_zod() {
    let core = with_config();
    ok(
        &core,
        "card_create",
        json!({"target": "Schemas:Config.hosts", "value": {"type": "string", "array": true,
            "rules": [{"kind": "pattern", "regex": "^[a-z]+$"}]}}),
    );
    let text = exported(&core, "zod", "types.zod.ts");
    assert!(
        text.contains("  hosts: z.array(z.string().regex(/^[a-z]+$/)).optional(),"),
        "{text}"
    );
    assert!(!text.contains(")).regex("), "{text}");
}

#[test]
fn typescript_writes_jsdoc_tags_at_the_end() {
    let core = written_out();
    let text = exported(&core, "ts", "types.ts");
    for wanted in [
        "  /**\n   * ポート\n   * @default 8080\n   * @minimum 1\n   * @maximum 65535\n   */\n  port?: number;",
        "   * @default [\"a\"]\n   * @maxLength 40\n   * @minItems 1\n   * @maxItems 10\n   */\n  tags?: string[];",
        " * インデックス: tenant, email（一意）\n",
    ] {
        assert!(text.contains(wanted), "wanted「{wanted}」: {text}");
    }
}

#[test]
fn markdown_tables_add_default_and_range_columns_only_when_used() {
    let core = written_out();
    // Only what the table tells apart: the ones without a default or a range.
    for name in ["code", "name", "ratio"] {
        ok(
            &core,
            "card_delete",
            json!({"target": format!("Schemas:Config.{name}")}),
        );
    }
    update(&core, "Schemas:Config.tags", json!({"default": null}));
    for (row, card) in [("config", "Schemas:Config"), ("account", "Schemas:Account")] {
        ok(
            &core,
            "card_create",
            json!({"target": format!("Docs:Spec.cards.{row}"), "value": {"kind": "card", "target": card}}),
        );
    }
    let text = exported(&core, "docs", "notes/Spec.md");
    for wanted in [
        "| 名前 | 型 | 必須 | 既定値 | 範囲 | 説明 |",
        "| `port` | int |  | `8080` | 1〜65535 | ポート |",
        "| `host` | string | 必須 |  | 長さ 1〜253 |  |",
        "| `tags` | string[] |  |  | 1〜10 個・長さ 40 以下 |  |",
        "| 名前 | 型 | 必須 | 説明 |\n|---|---|---|---|\n| `tenant` |",
        "| インデックス | 一意 |\n|---|---|\n| tenant, email | 一意 |\n| createdAt |  |",
    ] {
        assert!(text.contains(wanted), "wanted「{wanted}」: {text}");
    }
}

#[test]
fn constraints_and_indexes_go_with_the_project_file() {
    let core = with_config();
    update(
        &core,
        "Schemas:Config.port",
        json!({"default": 8080, "minimum": 1, "maximum": 65535}),
    );
    account(&core);
    update(
        &core,
        "Schemas:Account",
        json!({"indexes": [{"fields": ["tenant", "email"], "unique": true}]}),
    );
    let text = op(
        &core,
        json!({"op": "project_file", "project": project_id(&core)}),
    )["result"]["text"]
        .as_str()
        .unwrap()
        .to_string();
    let file: Value = serde_json::from_str(&text).unwrap();
    assert_eq!(file["version"], 37);
    let again = Core::create(common::place("constraints.sqlite")).unwrap();
    let read = op(&again, json!({"op": "project_file_read", "text": text}));
    assert!(read.get("error").is_none(), "{read}");
    for card in ["Schemas:Config", "Schemas:Account"] {
        let there = mcp(&again, "card_read", json!({"target": card})).unwrap();
        let here = ok(&core, "card_read", json!({"target": card}));
        assert_eq!(
            (&there["fields"], &there["indexes"]),
            (&here["fields"], &here["indexes"]),
            "{card}"
        );
    }
}

#[test]
fn a_branch_diff_says_a_fields_default_and_range() {
    let core = with_config();
    ok(&core, "branch_create", json!({"target": "work"}));
    ok(
        &core,
        "card_update",
        json!({"branch": "work", "target": "Schemas:Config.port",
            "value": {"default": 8080, "minimum": 1, "maximum": 65535}}),
    );
    let read = ok(
        &core,
        "branch_read",
        json!({"target": "work", "value": {"as": "diff", "path": "Schemas:Config"}}),
    );
    let units = read["changes"][0]["units"].as_array().unwrap();
    let port = units
        .iter()
        .find(|u| u["after"]["name"] == "port")
        .unwrap_or_else(|| panic!("{read}"));
    assert_eq!(
        port["before"],
        json!({"name": "port", "type": "int"}),
        "{read}"
    );
    assert_eq!(
        port["after"],
        json!({"name": "port", "type": "int", "default": 8080, "minimum": 1, "maximum": 65535}),
        "{read}"
    );
}

/// The app's table of the rules' kinds (`knownRules` in `SpecBoard/Model/Types.swift`): each kind with what it must
/// say and what else it may, in its order. Its rule boxes offer these keys, and a key the core refuses or one it
/// does not offer would be a box that cannot be written.
fn app_rule_kinds() -> Vec<(String, Vec<String>, Vec<String>)> {
    let repo = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
        .parent()
        .unwrap()
        .to_path_buf();
    let swift = std::fs::read_to_string(repo.join("SpecBoard/Model/Types.swift")).unwrap();
    let start = swift
        .find("var knownRules: [String: KnownRule]")
        .expect("knownRules in Types.swift");
    let table = &swift[start..start + swift[start..].find("\n}\n").unwrap()];
    let entry =
        regex::Regex::new(r#""(\w+)": \.init\(params: \[([^\]]*)\](?:, optional: \[([^\]]*)\])?"#)
            .unwrap();
    let names = |list: Option<regex::Match>| -> Vec<String> {
        list.map(|m| {
            m.as_str()
                .split(',')
                .map(|n| n.trim().trim_matches('"').to_string())
                .filter(|n| !n.is_empty())
                .collect()
        })
        .unwrap_or_default()
    };
    entry
        .captures_iter(table)
        .map(|c| (c[1].to_string(), names(c.get(2)), names(c.get(3))))
        .collect()
}

#[test]
fn the_apps_rule_kinds_are_the_cores() {
    let core: Vec<(String, Vec<String>, Vec<String>)> = specboard_core::kinds::KNOWN_RULES
        .iter()
        .map(|(kind, needed, optional)| {
            (
                kind.to_string(),
                needed.iter().map(|n| n.to_string()).collect(),
                optional.iter().map(|n| n.to_string()).collect(),
            )
        })
        .collect();
    assert_eq!(app_rule_kinds(), core);
}

#[test]
fn a_decimal_with_a_million_leading_zeros_is_held_to_its_range_at_once() {
    let core = with_config();
    ok(
        &core,
        "card_create",
        json!({"target": "Schemas:Ledger", "value": {"kind": "entity", "fields": [
            {"name": "amount", "type": "decimal", "minimum": 0}]}}),
    );
    let zeros = "0".repeat(1_000_000);
    let started = std::time::Instant::now();
    ok(
        &core,
        "card_create",
        json!({"target": "Definitions:l1", "value": {"kind": "instance", "of": "Schemas:Ledger",
            "data": {"amount": format!("{zeros}1.5")}}}),
    );
    let why = update_refused(
        &core,
        "Definitions:l1",
        json!({"data": {"amount": format!("-{zeros}1.5")}}),
    );
    assert!(why.contains("Definitions:l1.amount"), "{why}");
    let took = started.elapsed();
    assert!(
        took < std::time::Duration::from_secs(5),
        "100 万個の 0 の確かめに {took:?}"
    );
}

#[test]
fn a_value_of_the_fields_own_type_is_held_to_its_range_even_with_also() {
    let core = with_config();
    ok(
        &core,
        "card_create",
        json!({"target": "Schemas:R", "value": {"kind": "entity", "fields": [
            {"name": "ratio", "type": "float", "minimum": 0.5, "also": ["integer"]},
            {"name": "n", "type": "int", "minimum": 1, "maximum": 5, "also": ["number"]}]}}),
    );
    let why = update_refused(&core, "Schemas:R.n", json!({"default": 99}));
    assert!(why.contains("5 より大きい値です"), "{why}");
    let why = refused(
        &core,
        "card_create",
        json!({"target": "Definitions:r1", "value": {"kind": "instance", "of": "Schemas:R",
            "data": {"ratio": 0, "n": 100}}}),
    );
    for wanted in [
        "Definitions:r1.ratio: 0.5 より小さい値です",
        "Definitions:r1.n: 5 より大きい値です",
    ] {
        assert!(why.contains(wanted), "wanted「{wanted}」: {why}");
    }
    ok(
        &core,
        "card_create",
        json!({"target": "Definitions:r2", "value": {"kind": "instance", "of": "Schemas:R",
            "data": {"ratio": 0.75, "n": 2.5}}}),
    );
}

#[test]
fn a_default_missing_a_required_field_or_on_a_when_union_is_refused() {
    let core = with_config();
    for (name, field) in [("Address", "zip"), ("Started", "at"), ("Finished", "code")] {
        ok(
            &core,
            "card_create",
            json!({"target": format!("Schemas:{name}"), "value": {"kind": "value", "fields": [
                {"name": field, "type": "string", "required": true}]}}),
        );
    }
    ok(
        &core,
        "card_create",
        json!({"target": "Schemas:NoticeKind", "value": {"kind": "enum",
            "values": [{"name": "started"}, {"name": "finished"}]}}),
    );
    ok(
        &core,
        "card_create",
        json!({"target": "Schemas:Notice", "value": {"kind": "entity", "discriminator": "kind",
            "fields": [{"name": "kind", "type": "string"}, {"name": "content", "type": "string"},
                {"name": "addr", "type": "string"}],
            "connections": [
                {"line": "embed", "from": "kind", "to": "Schemas:NoticeKind"},
                {"line": "embed", "from": "addr", "to": "Schemas:Address"},
                {"line": "embed", "from": "content", "to": "Schemas:Started",
                    "fields": {"when": {"field": "kind", "equals": "started"}}},
                {"line": "embed", "from": "content", "to": "Schemas:Finished",
                    "fields": {"when": {"field": "kind", "equals": "finished"}}}]}}),
    );
    let why = update_refused(&core, "Schemas:Notice.addr", json!({"default": {}}));
    assert!(why.contains("zip"), "{why}");
    let why = update_refused(&core, "Schemas:Notice.content", json!({"default": 42}));
    assert!(why.contains("when"), "{why}");
    let read = field(&core, "Schemas:Notice", "content");
    assert!(read.get("default").is_none(), "{read}");
    update(
        &core,
        "Schemas:Notice.addr",
        json!({"default": {"zip": "100"}}),
    );
}

#[test]
fn json_schema_writes_the_element_keywords_into_the_items_of_also_array() {
    let core = with_config();
    ok(
        &core,
        "card_create",
        json!({"target": "Schemas:Config.n", "value": {"type": "int", "minimum": 3, "also": ["array"]}}),
    );
    let schema: Value =
        serde_json::from_str(&exported(&core, "schema", "types.schema.json")).unwrap();
    let n = &schema["$defs"]["Config"]["properties"]["n"];
    let array = n["type"]
        .as_array()
        .map(|_| n)
        .or_else(|| {
            n["anyOf"]
                .as_array()
                .and_then(|list| list.iter().find(|s| s["type"] == "array"))
        })
        .unwrap_or_else(|| panic!("配列の枝が無い: {n}"));
    assert_eq!(
        array["items"],
        json!({"type": "integer", "minimum": 3}),
        "{n}"
    );
}

#[test]
fn integers_beyond_two_to_the_53_are_written_whole_in_every_format() {
    let core = with_config();
    ok(
        &core,
        "card_create",
        json!({"target": "Schemas:Config.big", "value": {"type": "int",
            "minimum": -9007199254740993i64, "maximum": 9007199254740993i64}}),
    );
    for (export, file) in [
        ("schema", "types.schema.json"),
        ("ts", "types.ts"),
        ("zod", "types.zod.ts"),
    ] {
        let text = exported(&core, export, file);
        for wanted in ["-9007199254740993", "9007199254740993"] {
            assert!(text.contains(wanted), "{file} に {wanted} が無い: {text}");
        }
        assert!(!text.contains("9007199254740992"), "{file}: {text}");
    }
    ok(
        &core,
        "kind_create",
        json!({"target": "schemaOf", "value": {"of": "line", "label": "形の JSON Schema", "base": "link",
            "from": [{"kinds": ["instance"], "at": "row"}],
            "to": {"kinds": ["entity", "value"], "at": ["card"]},
            "visible": false, "export": {"as": "schema"}}}),
    );
    ok(
        &core,
        "card_create",
        json!({"target": "Schemas:Holder", "value": {"kind": "entity", "fields": [
            {"name": "config", "type": "object"}]}}),
    );
    ok(
        &core,
        "card_create",
        json!({"target": "Definitions:held", "value": {"kind": "instance", "of": "Schemas:Holder",
            "data": {},
            "connections": [{"line": "schemaOf", "from": "config", "to": "Schemas:Config"}]}}),
    );
    let made = op(
        &core,
        json!({"op": "tool", "name": "export_create", "arguments": {"project": common::PROJECT,
            "target": "held", "value": {"entries": [
                {"from": "Definitions", "to": "held.json", "format": "json-data"}]}}}),
    );
    assert!(made.get("error").is_none(), "{made}");
    let text = exported(&core, "held", "held.json");
    assert!(
        text.contains("-9007199254740993") && !text.contains("9007199254740992"),
        "{text}"
    );
}

#[test]
fn a_default_of_an_object_missing_a_required_field_names_its_card() {
    let core = with_config();
    ok(
        &core,
        "card_create",
        json!({"target": "Schemas:Config.proxy", "value": {"type": "object"}}),
    );
    ok(
        &core,
        "card_create",
        json!({"target": "Schemas:Config.proxy.host", "value": {"type": "string", "required": true}}),
    );
    let why = update_refused(&core, "Schemas:Config.proxy", json!({"default": {}}));
    // The shape it is required in is said by its name, not left empty.
    assert!(why.contains("host") && !why.contains("形  "), "{why}");
    assert!(
        why.contains("形 proxy ") || why.contains("形 Config "),
        "{why}"
    );
}
