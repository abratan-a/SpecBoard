//! A flow as Markdown: what it is, then each node in the flow's order as one item of a list — its
//! name, kind and label, what it does as its kind has it (what starts it, what it decides on, what
//! it waits for, the flow it runs, what it gives back) and where it goes on, and below it, indented,
//! what it says, its rows and the ways it parts. The flow's own nodes are said by their names and
//! nothing is said twice: no picture (`as: diagram` draws it), so a reader is given every node of the
//! whole flow in one short text. `card_read`'s `as: markdown` and a page of charts are made by the
//! same hands: the one gives the paths `[[…]]` as written, the other as a document writes them out,
//! after the flow's picture.

use super::Project;
use super::charts::{self, begin_partner, code, start_partner};
use super::documents;
use crate::model::{Card, FlowNode, Step};
use crate::notetext::exported_path;
use std::collections::HashMap;

/// A path as the text says it, for `r` to write as the reader is given it.
fn place(path: &str) -> String {
    format!("[[{}]]", exported_path(path))
}

fn places(paths: &[String]) -> String {
    crate::text::list_comma(&paths.iter().map(|p| place(p)).collect::<Vec<_>>())
}

/// One line of a node's list: what it is called and what it says.
fn labelled(label: String, value: impl std::fmt::Display) -> String {
    format!("{label}: {value}")
}

/// Who a row, a start or an end deals with: the flows it names and the program, or — naming
/// none — `none`.
fn other(peers: &[String], program: Option<&str>, none: impl FnOnce() -> String) -> String {
    let names: Vec<String> = peers
        .iter()
        .map(|p| place(p))
        .chain(program.map(code))
        .collect();
    if names.is_empty() {
        none()
    } else {
        crate::text::list(&names)
    }
}

/// A row of a process node as one line: where it is, what it does, with whom or on what, what it
/// carries, what it says.
fn step_line(index: usize, step: &Step) -> String {
    let mut with = match step.op.as_str() {
        "read" | "write" => places(&step.paths),
        "sign" | "verify" => {
            let mut said = places(&step.paths);
            if let Some(key) = &step.key {
                if !said.is_empty() {
                    said.push(' ');
                }
                said += &text!("flowdoc.step.key", key = place(key));
            }
            said
        }
        // A row that passes nothing to anyone says no one it deals with.
        "compute" => String::new(),
        _ => other(&step.peers, step.program.as_deref(), start_partner),
    };
    let mut about = Vec::new();
    if let Some(via) = &step.via {
        about.push(format!("via {}", code(via)));
    }
    if let Some(initiator) = &step.initiator {
        about.push(text!("flowdoc.step.initiator", name = code(initiator)));
    }
    if let Some(key) = &step.sign_with {
        about.push(text!("flowdoc.step.sign", key = place(key)));
    }
    if let Some(key) = &step.verify_with {
        about.push(text!("flowdoc.step.verify", key = place(key)));
    }
    if !about.is_empty() {
        with = text!(
            "flowdoc.step.about",
            subject = with,
            items = crate::text::list(&about)
        );
    }
    let mut carries = places(&step.carries);
    if !step.returns.is_empty() {
        carries += &format!(" → {}", places(&step.returns));
    }
    let mut line = format!("{} {}", code(&format!("steps[{index}]")), step.op);
    if !with.trim().is_empty() {
        line += &format!(" {}", with.trim());
    }
    if !carries.trim().is_empty() {
        line += &format!(
            "; {}",
            labelled(text!("flowdoc.label.carries"), carries.trim())
        );
    }
    if let Some(said) = step.description.as_deref().filter(|d| !d.trim().is_empty()) {
        line += &format!(" — {}", said.trim());
    }
    line
}

/// What a node says of itself as its kind has it, line by line, before where it goes on.
fn own_lines(node: &FlowNode) -> Vec<String> {
    let mut lines = Vec::new();
    let event = |node: &FlowNode| {
        node.event.as_ref().map(|e| {
            if e.outcome.is_empty() {
                text!("flowdoc.event.ended", flow = place(&e.flow))
            } else {
                text!(
                    "flowdoc.event.outcome",
                    flow = place(&e.flow),
                    outcome = code(&e.outcome)
                )
            }
        })
    };
    match node.kind.as_str() {
        "begin" => {
            lines.push(labelled(
                text!("flowdoc.label.trigger"),
                code(node.trigger.as_deref().unwrap_or("manual")),
            ));
            if node.trigger.as_deref() == Some("receive") {
                lines.push(labelled(
                    text!("flowdoc.label.partner"),
                    other(&node.peers, node.program.as_deref(), || begin_partner(node)),
                ));
            }
            if let Some(said) = event(node) {
                lines.push(format!("event: {said}"));
            }
            if let Some(every) = &node.every {
                lines.push(labelled(text!("flowdoc.label.interval"), every));
            }
        }
        "run" => {
            if let Some(target) = &node.target {
                lines.push(labelled(text!("flowdoc.label.runFlow"), place(target)));
            }
            if !node.targets.is_empty() {
                lines.push(labelled(
                    text!(
                        "flowdoc.label.runFlows",
                        join = code(node.join.as_deref().unwrap_or("all"))
                    ),
                    places(&node.targets),
                ));
            }
        }
        "eval" => {
            if let Some(value) = &node.value {
                lines.push(labelled(text!("flowdoc.label.decisionValue"), place(value)));
            }
        }
        "wait" => {
            let what = if node.wait_for.as_deref() == Some("event") {
                event(node)
            } else {
                None
            };
            if let Some(what) = what.or_else(|| node.wait_for.as_deref().map(code)) {
                lines.push(labelled(text!("flowdoc.label.waitFor"), what));
            }
            if let Some(timeout) = &node.timeout {
                lines.push(labelled(text!("flowdoc.label.timeout"), timeout));
            }
        }
        "join" => {
            lines.push(labelled(
                text!("flowdoc.label.join"),
                code(node.join.as_deref().unwrap_or("all")),
            ));
            if let Some(partial) = &node.partial {
                lines.push(labelled(text!("flowdoc.label.missing"), code(partial)));
            }
        }
        "end" => {
            if let Some(outcome) = &node.outcome {
                lines.push(labelled(text!("flowdoc.label.outcome"), code(outcome)));
            }
            if let Some(reply) = &node.reply {
                lines.push(labelled(
                    text!("flowdoc.label.replyTo"),
                    other(&reply.peers, reply.program.as_deref(), start_partner),
                ));
                if !reply.carries.is_empty() {
                    lines.push(labelled(
                        text!("flowdoc.label.returns"),
                        places(&reply.carries),
                    ));
                }
                if let Some(key) = &reply.sign_with {
                    lines.push(labelled(text!("flowdoc.label.sign"), place(key)));
                }
            }
        }
        _ => {}
    }
    // What a start receives, a run passes and is given back: on the node itself.
    if node.kind != "process" {
        if !node.carries.is_empty() {
            lines.push(labelled(
                text!("flowdoc.label.carries"),
                places(&node.carries),
            ));
        }
        if !node.returns.is_empty() {
            lines.push(labelled(
                text!("flowdoc.label.receives"),
                places(&node.returns),
            ));
        }
        if let Some(via) = &node.via {
            lines.push(format!("via: {}", code(via)));
        }
        if let Some(initiator) = &node.initiator {
            lines.push(labelled(text!("flowdoc.label.initiator"), code(initiator)));
        }
        if let Some(key) = &node.verify_with {
            lines.push(labelled(text!("flowdoc.label.verifyKey"), place(key)));
        }
        if let Some(key) = &node.sign_with {
            lines.push(labelled(text!("flowdoc.label.signKey"), place(key)));
        }
    }
    lines
}

/// Where a node goes on below it, each way to a node's name: an eval's branches in the order they
/// are tried and its else, a run's failing, a wait's time running out.
fn way_lines(node: &FlowNode) -> Vec<String> {
    let to = |name: &str| format!("→ {}", code(name));
    let mut lines = Vec::new();
    for branch in &node.branches {
        lines.push(format!(
            "{} {}",
            text!("flowdoc.label.condition", when = branch.when),
            to(&branch.next)
        ));
    }
    if let Some(otherwise) = &node.otherwise {
        lines.push(format!(
            "{} {}",
            text!("flowdoc.label.otherwise"),
            to(otherwise)
        ));
    }
    if let Some(error) = &node.on_error {
        lines.push(format!(
            "{} {}",
            text!("flowdoc.label.onFailure"),
            to(error)
        ));
    }
    if let Some(timeout) = &node.on_timeout {
        lines.push(format!(
            "{} {}",
            text!("flowdoc.label.onTimeout"),
            to(timeout)
        ));
    }
    lines
}

/// One node as one item: a line of its name, kind and label, what it does as its kind has it and
/// the nodes it goes on to; below it, indented, its description, then its rows and its other ways
/// each an item of their own.
fn node_item(node: &FlowNode, r: &dyn Fn(&str) -> String) -> String {
    let mut head = format!("{} {}", code(&node.name), node.kind);
    if let Some(label) = node.label.as_deref().filter(|l| !l.trim().is_empty()) {
        head += &text!("flowdoc.node.label", label = documents::text(label));
    }
    let own = own_lines(node);
    if !own.is_empty() {
        head += &format!(" — {}", own.join("; "));
    }
    if !node.nexts.is_empty() {
        let names =
            crate::text::list_comma(&node.nexts.iter().map(|n| code(n)).collect::<Vec<_>>());
        head += &format!(
            " → {}",
            if node.nexts.len() > 1 {
                text!("flowdoc.next.parallel", names)
            } else {
                names
            }
        );
    }
    let mut out = format!("- {}", one_line(&r(&head)));
    let described = node
        .description
        .as_deref()
        .filter(|d| !d.trim().is_empty())
        .map(|d| r(d).trim().to_string());
    if let Some(said) = &described {
        out += "\n\n";
        out += &said
            .lines()
            .map(|l| {
                if l.trim().is_empty() {
                    String::new()
                } else {
                    format!("  {l}")
                }
            })
            .collect::<Vec<_>>()
            .join("\n");
    }
    let mut below: Vec<String> = Vec::new();
    if node.kind == "process" {
        below.extend(node.steps.iter().enumerate().map(|(i, s)| step_line(i, s)));
    }
    below.extend(way_lines(node));
    if !below.is_empty() {
        out += if described.is_some() { "\n\n" } else { "\n" };
        out += &below
            .iter()
            .map(|l| format!("  - {}", one_line(&r(l))))
            .collect::<Vec<_>>()
            .join("\n");
    }
    out
}

/// A text on one line of a list: its line breaks as spaces.
fn one_line(text: &str) -> String {
    text.replace('\n', " ")
}

/// A flow below its own heading: its description, its picture when there is one (`diagram`, the
/// mermaid text), then its nodes in the flow's order, one item each. `r` writes a text with its
/// paths `[[…]]` as the reader is given them.
pub fn body(flow: &Card, diagram: Option<&str>, r: &dyn Fn(&str) -> String) -> String {
    let mut parts = Vec::new();
    if !flow.description.trim().is_empty() {
        parts.push(r(&flow.description).trim().to_string());
    }
    if let Some(diagram) = diagram {
        parts.push(format!(
            "```mermaid\n{}\n```",
            diagram.trim_end_matches('\n')
        ));
    }
    let nodes: Vec<String> = flow.nodes.iter().map(|n| node_item(n, r)).collect();
    if !nodes.is_empty() {
        parts.push(nodes.join("\n"));
    }
    parts.join("\n\n")
}

/// A flow as `card_read`'s `as: markdown` gives it: its label or name as the title, then `body`
/// with no picture — its nodes, the paths `[[…]]` as written.
pub fn as_written(flow: &Card, project: &Project) -> String {
    let title = if flow.label.is_empty() {
        &flow.name
    } else {
        &flow.label
    };
    format!(
        "# {title}\n\n{}",
        body(flow, None, &|t: &str| documents::as_written(
            t, flow, project
        ))
    )
}

/// A flow on a page of charts at `here`: its picture as the page draws it, then `body`'s nodes,
/// its paths written out as a document's are.
pub fn on_page(
    flow: &Card,
    project: &Project,
    here: &str,
    paths: &HashMap<String, String>,
) -> String {
    let diagram = charts::render(flow, project, None);
    body(flow, Some(&diagram), &|t: &str| {
        documents::render(t, flow, project, here, paths)
    })
}
