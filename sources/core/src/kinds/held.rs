//! What an entity's or a value's field holds its values to besides its type
//! (`specboard://SpecBoard/Docs/Design:CardKinds`): its default, a number's range, a text's length and an
//! array's count, kept as the field's keys under JSON Schema's names; and an entity's indexes over its
//! fields. Here is what the card's document says by itself: each key a value of its form, a lowest not
//! above its highest, a default not beside a fixed value, an index over one field or more that no
//! other names in the same order. Which type takes which key, what a default has to be and whether an
//! index's fields are there are the project's to say (`tools::held`).

use super::check::Problem;
use serde_json::{Map, Value};
use std::cmp::Ordering;

/// The keys that hold a field's values to a range, a length and a count: the lowest and the highest
/// of each, and whether they are counts (whole numbers, 0 or more) rather than numbers.
pub const HELD_PAIRS: [(&str, &str, bool); 3] = [
    ("minimum", "maximum", false),
    ("minLength", "maxLength", true),
    ("minItems", "maxItems", true),
];

/// Everything a field's keys hold its values to, a default among them, in the order a field is read.
pub const HELD_KEYS: [&str; 7] = [
    "default",
    "minimum",
    "maximum",
    "minLength",
    "maxLength",
    "minItems",
    "maxItems",
];

/// What is wrong in how an entity's or a value's document writes its fields' defaults, ranges, lengths
/// and counts, and its indexes.
pub(crate) fn held_problems(doc: &Map<String, Value>, problems: &mut Vec<Problem>) {
    fn rows(list: &Value, at: &str, problems: &mut Vec<Problem>) {
        for item in list.as_array().into_iter().flatten() {
            let fields = item.get("fields").and_then(Value::as_object);
            let name = fields
                .and_then(|f| f.get("name"))
                .and_then(Value::as_str)
                .unwrap_or_default();
            let here = format!("{at}.{name}");
            if let Some(fields) = fields {
                field_problems(fields, &here, problems);
            }
            if let Some(inner) = item.pointer("/rows/fields") {
                rows(inner, &format!("{here}.fields"), problems);
            }
        }
    }
    if let Some(list) = doc.get("rows").and_then(|r| r.get("fields")) {
        rows(list, "fields", problems);
    }
    if let Some(indexes) = doc.get("fields").and_then(|f| f.get("indexes")) {
        index_problems(indexes, problems);
    }
}

/// One field's keys: each of its form, a lowest not above its highest, no default beside a fixed value.
fn field_problems(fields: &Map<String, Value>, at: &str, problems: &mut Vec<Problem>) {
    let given = |key: &str| fields.get(key).filter(|v| !v.is_null());
    if given("const").is_some() && given("default").is_some() {
        problems.push(Problem::new(at, keyed!("kindCheck.held.constAndDefault")));
    }
    for (low, high, count) in HELD_PAIRS {
        let mut read = |key: &'static str| match given(key) {
            None => None,
            Some(v) if (count && v.is_u64()) || (!count && v.is_number()) => Some(v),
            Some(_) => {
                problems.push(Problem::new(
                    at,
                    if count {
                        keyed!("kindCheck.held.notCount", key)
                    } else {
                        keyed!("kindCheck.held.notNumber", key)
                    },
                ));
                None
            }
        };
        let (Some(lowest), Some(highest)) = (read(low), read(high)) else {
            continue;
        };
        if number_order(&lowest.to_string(), &highest.to_string()) == Some(Ordering::Greater) {
            problems.push(Problem::new(
                at,
                keyed!(
                    "kindCheck.held.lowAboveHigh",
                    low,
                    lowValue = lowest,
                    high,
                    highValue = highest
                ),
            ));
        }
    }
}

/// An entity's indexes as written: each over one field or more, one over a single field not unique (the
/// field's `unique` says that), no two over the same fields in the same order.
fn index_problems(indexes: &Value, problems: &mut Vec<Problem>) {
    let mut seen: Vec<Vec<&str>> = Vec::new();
    for (i, index) in indexes.as_array().into_iter().flatten().enumerate() {
        let at = format!("indexes[{i}]");
        let names: Option<Vec<&str>> = index
            .get("fields")
            .and_then(Value::as_array)
            .and_then(|list| list.iter().map(Value::as_str).collect());
        let unique = index.get("unique");
        let (Some(names), true) = (
            names,
            index.is_object() && unique.is_none_or(|u| u.is_boolean() || u.is_null()),
        ) else {
            problems.push(Problem::new(&at, keyed!("kindCheck.index.form")));
            continue;
        };
        if names.is_empty() {
            problems.push(Problem::new(&at, keyed!("kindCheck.index.noFields")));
            continue;
        }
        if names.len() == 1 && unique.and_then(Value::as_bool) == Some(true) {
            problems.push(Problem::new(&at, keyed!("kindCheck.index.oneUnique")));
        }
        if seen.contains(&names) {
            problems.push(Problem::new(&at, keyed!("kindCheck.index.twice")));
        } else {
            seen.push(names);
        }
    }
}

// MARK: - Numbers compared as they are written

/// How two numbers written in decimal compare, exactly: a JSON number as it is written (`1`, `0.5`,
/// `1e-7`) or a decimal's text (`"12.50"`). None when either is not a number.
pub fn number_order(a: &str, b: &str) -> Option<Ordering> {
    let (a, b) = (Decimal::read(a)?, Decimal::read(b)?);
    Some(a.cmp(&b))
}

/// A number as its sign, its digits with no zero at either end, and where its point is: the value
/// is the digits times ten to `exp`. Zero has no digits.
#[derive(PartialEq, Eq)]
struct Decimal {
    negative: bool,
    digits: Vec<u8>,
    exp: i64,
}

impl Decimal {
    fn read(text: &str) -> Option<Decimal> {
        let text = text.trim();
        let (negative, body) = match text.strip_prefix('-') {
            Some(rest) => (true, rest),
            None => (false, text.strip_prefix('+').unwrap_or(text)),
        };
        let (mantissa, power) = match body.find(['e', 'E']) {
            Some(at) => (&body[..at], body[at + 1..].parse::<i64>().ok()?),
            None => (body, 0),
        };
        let (whole, part) = mantissa.split_once('.').unwrap_or((mantissa, ""));
        if (whole.is_empty() && part.is_empty())
            || !whole
                .bytes()
                .chain(part.bytes())
                .all(|b| b.is_ascii_digit())
        {
            return None;
        }
        let mut digits: Vec<u8> = whole
            .bytes()
            .chain(part.bytes())
            .map(|b| b - b'0')
            .collect();
        let mut exp = power.checked_sub(part.len() as i64)?;
        let lead = digits.iter().take_while(|&&d| d == 0).count();
        digits.drain(..lead);
        while digits.last() == Some(&0) {
            digits.pop();
            exp += 1;
        }
        Some(Decimal {
            negative: negative && !digits.is_empty(),
            digits,
            exp,
        })
    }

    /// How far its first digit is from the point: larger for a larger size.
    fn size(&self) -> i64 {
        self.digits.len() as i64 + self.exp
    }

    fn magnitude(&self, other: &Decimal) -> Ordering {
        match (self.digits.is_empty(), other.digits.is_empty()) {
            (true, true) => return Ordering::Equal,
            (true, false) => return Ordering::Less,
            (false, true) => return Ordering::Greater,
            _ => {}
        }
        self.size().cmp(&other.size()).then_with(|| {
            let n = self.digits.len().max(other.digits.len());
            let at = |d: &Decimal, i: usize| d.digits.get(i).copied().unwrap_or(0);
            (0..n)
                .map(|i| at(self, i).cmp(&at(other, i)))
                .find(|o| o.is_ne())
                .unwrap_or(Ordering::Equal)
        })
    }
}

impl Ord for Decimal {
    fn cmp(&self, other: &Decimal) -> Ordering {
        match (self.negative, other.negative) {
            (false, true) => Ordering::Greater,
            (true, false) => Ordering::Less,
            (false, false) => self.magnitude(other),
            (true, true) => other.magnitude(self),
        }
    }
}

impl PartialOrd for Decimal {
    fn partial_cmp(&self, other: &Decimal) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

#[cfg(test)]
mod tests {
    use super::number_order;
    use std::cmp::Ordering::{Equal, Greater, Less};

    #[test]
    fn numbers_compare_exactly_as_written() {
        for (a, b, wanted) in [
            ("1", "2", Less),
            ("10", "9", Greater),
            ("0.5", "0.50", Equal),
            ("-1", "0", Less),
            ("-0", "0", Equal),
            ("-2.5", "-2.25", Less),
            ("1e3", "999.999", Greater),
            ("1e-7", "0.0000001", Equal),
            ("12.50", "12.5000000000000000001", Less),
            ("65535", "65535.0", Equal),
            ("0.1", "0.09", Greater),
        ] {
            assert_eq!(number_order(a, b), Some(wanted), "{a} {b}");
        }
        assert_eq!(number_order("x", "1"), None);
        assert_eq!(number_order("", "1"), None);
    }
}
