//! Price alerts (#395, spec #388): rules the player sets in the Better AH window, checked
//! against each new `prices.json` export. Pure: rules, state and prices in; notifications out.
//!
//! An alert notifies once when the lowest listing crosses its line, then stays quiet until the
//! price goes back across (it re-arms) and crosses again. One export is checked once.

use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};
use serde_json::Value;

/// What an alert waits for.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Kind {
    /// Lowest listing at or under the price.
    Under,
    /// Lowest listing at or over the price.
    Over,
}

/// One alert. `price` is copper per unit.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Rule {
    pub id: u64,
    pub item: u32,
    pub name: String,
    pub kind: Kind,
    pub price: i64,
    #[serde(default = "yes")]
    pub on: bool,
}

fn yes() -> bool {
    true
}

/// Where one alert stands.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct RuleState {
    /// Ready to notify: the price is not across the line, or hasn't been seen yet.
    pub armed: bool,
    /// When it last notified (Unix seconds).
    #[serde(default)]
    pub sent_at: Option<i64>,
}

impl Default for RuleState {
    fn default() -> Self {
        RuleState {
            armed: true,
            sent_at: None,
        }
    }
}

/// What the checker remembers between exports.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct State {
    /// The last export checked, so it is never checked twice.
    pub checked_export: Option<i64>,
    pub rules: BTreeMap<u64, RuleState>,
}

/// One export's lowest listings: item -> (lowest unit price, units listed).
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Prices {
    pub exported_at: i64,
    pub items: BTreeMap<u32, (i64, i64)>,
}

impl Prices {
    /// Reads `prices.json` (#394). None for a file of another version or shape.
    pub fn from_json(v: &Value) -> Option<Prices> {
        if v.get("version")?.as_u64()? != 1 {
            return None;
        }
        let exported_at = v.get("exportedAt")?.as_i64()?;
        let mut items = BTreeMap::new();
        for (id, row) in v.get("items")?.as_object()? {
            let (Ok(id), Some(low), Some(units)) = (
                id.parse::<u32>(),
                row.get(0).and_then(Value::as_i64),
                row.get(1).and_then(Value::as_i64),
            ) else {
                continue;
            };
            items.insert(id, (low, units));
        }
        Some(Prices { exported_at, items })
    }
}

/// An alert that fired.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Fired {
    pub rule: u64,
    pub item: u32,
    pub name: String,
    pub kind: Kind,
    pub price: i64,
    pub lowest: i64,
    pub units: i64,
}

/// Checks the rules against one export. Returns what fired and updates `state`. An export
/// that is not newer than the last one checked changes nothing.
pub fn check(rules: &[Rule], state: &mut State, prices: &Prices, now: i64) -> Vec<Fired> {
    if state
        .checked_export
        .is_some_and(|t| prices.exported_at <= t)
    {
        return Vec::new();
    }
    state.checked_export = Some(prices.exported_at);
    // Forget rules that were deleted.
    state
        .rules
        .retain(|id, _| rules.iter().any(|r| r.id == *id));
    let mut fired = Vec::new();
    for r in rules {
        let st = state.rules.entry(r.id).or_default();
        // Not listed says nothing about the line: keep the alert as it is, so a sell-out
        // between two listings under the line doesn't notify twice.
        let Some(offer) = prices.items.get(&r.item).copied() else {
            continue;
        };
        let across = match r.kind {
            Kind::Under => offer.0 <= r.price,
            Kind::Over => offer.0 >= r.price,
        };
        if !across {
            st.armed = true;
            continue;
        }
        if r.on && st.armed {
            let (lowest, units) = offer;
            fired.push(Fired {
                rule: r.id,
                item: r.item,
                name: r.name.clone(),
                kind: r.kind,
                price: r.price,
                lowest,
                units,
            });
            st.armed = false;
            st.sent_at = Some(now);
        }
    }
    fired
}

/// One Windows notification: a title, a line of text, and the alert it is about (None for a
/// group of several).
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Toast {
    pub title: String,
    pub body: String,
    pub rule: Option<u64>,
}

/// Most notifications from one export; more are grouped into one.
pub const MAX_TOASTS: usize = 3;

pub fn toasts(fired: &[Fired]) -> Vec<Toast> {
    if fired.len() > MAX_TOASTS {
        let names: Vec<&str> = fired.iter().map(|f| f.name.as_str()).collect();
        return vec![Toast {
            title: format!("{} price alerts", fired.len()),
            body: names.join(", "),
            rule: None,
        }];
    }
    fired
        .iter()
        .map(|f| Toast {
            title: format!("{} {}", f.name, money(f.lowest)),
            body: format!(
                "At or {} your {}. {} listed.",
                match f.kind {
                    Kind::Under => "under",
                    Kind::Over => "over",
                },
                money(f.price),
                f.units
            ),
            rule: Some(f.rule),
        })
        .collect()
}

/// Copper as the game shows it: "2418g", "84g 20s", "45s 10c", "7c".
pub fn money(c: i64) -> String {
    let sign = if c < 0 { "-" } else { "" };
    let c = c.unsigned_abs();
    let (g, s, cu) = (c / 10_000, c / 100 % 100, c % 100);
    let t = if g >= 100 {
        format!("{g}g")
    } else if g > 0 {
        if s > 0 {
            format!("{g}g {s:02}s")
        } else {
            format!("{g}g")
        }
    } else if s > 0 {
        if cu > 0 {
            format!("{s}s {cu:02}c")
        } else {
            format!("{s}s")
        }
    } else {
        format!("{cu}c")
    };
    format!("{sign}{t}")
}

/// A price typed like the game: "38g", "1g 60s", "95s", "1g60s50c", "250" (copper). None for
/// anything else or zero.
pub fn parse_money(text: &str) -> Option<i64> {
    let t = text.trim().to_ascii_lowercase().replace(' ', "");
    if t.is_empty() {
        return None;
    }
    // A bare number is refused: "38" could mean gold or copper.
    let mut total: i64 = 0;
    let mut num = String::new();
    let mut last_unit = 0; // 3 = g, 2 = s, 1 = c: units must go down.
    for ch in t.chars() {
        if ch.is_ascii_digit() {
            num.push(ch);
            continue;
        }
        let (unit, mult) = match ch {
            'g' => (3, 10_000),
            's' => (2, 100),
            'c' => (1, 1),
            _ => return None,
        };
        if num.is_empty() || (last_unit != 0 && unit >= last_unit) {
            return None;
        }
        let n: i64 = num.parse().ok()?;
        if unit < 3 && n >= 100 {
            return None;
        }
        total = total.checked_add(n.checked_mul(mult)?)?;
        num.clear();
        last_unit = unit;
    }
    if !num.is_empty() {
        return None;
    }
    (total > 0).then_some(total)
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn rule(id: u64, item: u32, kind: Kind, price: i64) -> Rule {
        Rule {
            id,
            item,
            name: format!("Item {item}"),
            kind,
            price,
            on: true,
        }
    }

    fn prices(at: i64, items: &[(u32, i64)]) -> Prices {
        Prices {
            exported_at: at,
            items: items.iter().map(|&(i, p)| (i, (p, 5))).collect(),
        }
    }

    #[test]
    fn fires_once_then_re_arms_after_going_back() {
        let rules = [rule(1, 13468, Kind::Under, 380_000)];
        let mut st = State::default();
        assert!(check(&rules, &mut st, &prices(100, &[(13468, 412_000)]), 1).is_empty());
        let f = check(&rules, &mut st, &prices(200, &[(13468, 375_000)]), 2);
        assert_eq!(f.len(), 1);
        assert_eq!((f[0].lowest, f[0].units), (375_000, 5));
        assert_eq!(st.rules[&1].sent_at, Some(2));
        // Still under: quiet.
        assert!(check(&rules, &mut st, &prices(300, &[(13468, 360_000)]), 3).is_empty());
        // Back over, then under again: fires again.
        assert!(check(&rules, &mut st, &prices(400, &[(13468, 390_000)]), 4).is_empty());
        assert_eq!(
            check(&rules, &mut st, &prices(500, &[(13468, 370_000)]), 5).len(),
            1
        );
    }

    #[test]
    fn over_rules_and_the_line_itself() {
        let rules = [rule(1, 7, Kind::Over, 28_000), rule(2, 8, Kind::Under, 100)];
        let mut st = State::default();
        let f = check(&rules, &mut st, &prices(1, &[(7, 28_000), (8, 100)]), 1);
        assert_eq!(f.len(), 2);
    }

    #[test]
    fn the_same_export_is_checked_once() {
        let rules = [rule(1, 7, Kind::Under, 100)];
        let mut st = State::default();
        assert_eq!(check(&rules, &mut st, &prices(100, &[(7, 50)]), 1).len(), 1);
        // Re-arm by hand to prove the export itself is skipped.
        st.rules.get_mut(&1).unwrap().armed = true;
        assert!(check(&rules, &mut st, &prices(100, &[(7, 50)]), 2).is_empty());
        assert!(check(&rules, &mut st, &prices(90, &[(7, 50)]), 3).is_empty());
    }

    #[test]
    fn off_alerts_never_fire_but_still_re_arm() {
        let mut rules = [rule(1, 7, Kind::Under, 100)];
        rules[0].on = false;
        let mut st = State::default();
        assert!(check(&rules, &mut st, &prices(1, &[(7, 50)]), 1).is_empty());
        assert!(st.rules[&1].armed);
    }

    #[test]
    fn nothing_listed_never_fires() {
        let rules = [rule(1, 7, Kind::Over, 100), rule(2, 8, Kind::Under, 100)];
        let mut st = State::default();
        assert!(check(&rules, &mut st, &prices(1, &[]), 1).is_empty());
    }

    #[test]
    fn a_sell_out_does_not_re_arm() {
        let rules = [rule(1, 7, Kind::Under, 100)];
        let mut st = State::default();
        assert_eq!(check(&rules, &mut st, &prices(1, &[(7, 90)]), 1).len(), 1);
        assert!(check(&rules, &mut st, &prices(2, &[]), 2).is_empty());
        assert!(check(&rules, &mut st, &prices(3, &[(7, 90)]), 3).is_empty());
        check(&rules, &mut st, &prices(4, &[(7, 120)]), 4);
        assert_eq!(check(&rules, &mut st, &prices(5, &[(7, 90)]), 5).len(), 1);
    }

    #[test]
    fn deleted_rules_are_forgotten() {
        let rules = [rule(1, 7, Kind::Under, 100)];
        let mut st = State::default();
        check(&rules, &mut st, &prices(1, &[(7, 50)]), 1);
        check(&[], &mut st, &prices(2, &[(7, 50)]), 2);
        assert!(st.rules.is_empty());
    }

    #[test]
    fn more_than_three_are_grouped() {
        let rules: Vec<Rule> = (1..=4)
            .map(|i| rule(i, i as u32, Kind::Under, 100))
            .collect();
        let mut st = State::default();
        let f = check(
            &rules,
            &mut st,
            &prices(1, &[(1, 1), (2, 1), (3, 1), (4, 1)]),
            1,
        );
        let t = toasts(&f);
        assert_eq!(t.len(), 1);
        assert_eq!(t[0].title, "4 price alerts");
        assert_eq!(t[0].rule, None);
        let t = toasts(&f[..1]);
        assert_eq!(t[0].title, "Item 1 1c");
        assert_eq!(t[0].body, "At or under your 1s. 5 listed.");
        assert_eq!(t[0].rule, Some(1));
    }

    #[test]
    fn reads_prices_json() {
        let v = json!({ "version": 1, "exportedAt": 99, "items": { "7": [50, 3], "x": [1, 1] } });
        let p = Prices::from_json(&v).unwrap();
        assert_eq!((p.exported_at, p.items[&7]), (99, (50, 3)));
        assert_eq!(p.items.len(), 1);
        assert!(Prices::from_json(&json!({ "version": 2 })).is_none());
    }

    #[test]
    fn money_both_ways() {
        assert_eq!(money(24_180_000), "2418g");
        assert_eq!(money(842_000), "84g 20s");
        assert_eq!(money(380_000), "38g");
        assert_eq!(money(4_510), "45s 10c");
        assert_eq!(money(7), "7c");
        assert_eq!(parse_money("38g"), Some(380_000));
        assert_eq!(parse_money("1g 60s"), Some(16_000));
        assert_eq!(parse_money(" 95s "), Some(9_500));
        assert_eq!(parse_money("1G60S50C"), Some(16_050));
        assert_eq!(parse_money("250"), None);
        for bad in ["", "0", "g", "60s 1g", "1g 1g", "150s", "1x", "1.5g", "38"] {
            assert_eq!(parse_money(bad), None, "{bad}");
        }
    }
}
