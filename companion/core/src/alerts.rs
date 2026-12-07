//! Price alerts (#395, #396, spec #388): rules the player sets in the Better AH window, and
//! automatic ones for each open investment, checked against each new `prices.json` export and
//! against the clock for best-time-to-sell windows. Pure: rules, state and prices in;
//! notifications out.
//!
//! An alert notifies once when the lowest listing crosses its line, then stays quiet until the
//! price goes back across (it re-arms) and crosses again. One export is checked once. A
//! sell-window alert notifies once when its item's best window starts, and re-arms once the
//! window is over.

use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::rank::{week_hour, WINDOW_LEN};
use crate::tz::oslo_offset;

const WEEK_HOURS: usize = 168;

/// What an alert waits for.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Kind {
    /// Lowest listing at or under the price.
    Under,
    /// Lowest listing at or over the price.
    Over,
    /// The item's best time to sell starts (no price).
    Window,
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
    /// The automatic investment alerts, by [`InvWatch::key`] plus "/low", "/high" or "/window".
    #[serde(default)]
    pub investments: BTreeMap<String, RuleState>,
}

/// An open investment to watch (#396): low and high ends of its target range, and its best
/// time to sell. Copper per unit; 0 for no target.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct InvWatch {
    /// Unique and stable: account folder and investment id.
    pub key: String,
    pub item: u32,
    pub name: String,
    pub low: i64,
    pub high: i64,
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

/// Why an alert fired.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum Why {
    /// Lowest listing at or under this price.
    Under(i64),
    /// Lowest listing at or over this price.
    Over(i64),
    /// An investment's low end reached: start selling.
    Start(i64),
    /// An investment's high end reached: sell the rest.
    Rest(i64),
    /// The best time to sell started; it lasts until this Unix time.
    Window(i64),
}

/// An alert that fired. `rule` is the player's alert (None for an investment's own).
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Fired {
    pub rule: Option<u64>,
    pub item: u32,
    pub name: String,
    pub why: Why,
    pub lowest: i64,
    pub units: i64,
}

/// Drops the state of deleted alerts and of investments that are closed or gone. `invs` is
/// None when the investments could not be read: their state is kept as it is.
fn forget(rules: &[Rule], invs: Option<&[InvWatch]>, state: &mut State) {
    state
        .rules
        .retain(|id, _| rules.iter().any(|r| r.id == *id));
    if let Some(invs) = invs {
        state.investments.retain(|k, _| {
            k.rsplit_once('/')
                .is_some_and(|(key, _)| invs.iter().any(|i| i.key == key))
        });
    }
}

/// Checks the price alerts and the investments' target ranges against one export. Returns
/// what fired and updates `state`. An export that is not newer than the last one checked
/// changes nothing.
pub fn check(
    rules: &[Rule],
    invs: Option<&[InvWatch]>,
    state: &mut State,
    prices: &Prices,
    now: i64,
) -> Vec<Fired> {
    if state
        .checked_export
        .is_some_and(|t| prices.exported_at <= t)
    {
        return Vec::new();
    }
    state.checked_export = Some(prices.exported_at);
    forget(rules, invs, state);
    let mut fired = Vec::new();
    for r in rules {
        if r.kind == Kind::Window {
            continue;
        }
        let line = r.price;
        // Not listed says nothing about the line: keep the alert as it is, so a sell-out
        // between two listings under the line doesn't notify twice.
        let Some((lowest, units)) = prices.items.get(&r.item).copied() else {
            continue;
        };
        let across = match r.kind {
            Kind::Under => lowest <= line,
            _ => lowest >= line,
        };
        let st = state.rules.entry(r.id).or_default();
        if !across {
            st.armed = true;
            continue;
        }
        if r.on && st.armed {
            fired.push(Fired {
                rule: Some(r.id),
                item: r.item,
                name: r.name.clone(),
                why: if r.kind == Kind::Under {
                    Why::Under(line)
                } else {
                    Why::Over(line)
                },
                lowest,
                units,
            });
            st.armed = false;
            st.sent_at = Some(now);
        }
    }
    for inv in invs.unwrap_or_default() {
        let Some((lowest, units)) = prices.items.get(&inv.item).copied() else {
            continue;
        };
        let high_hit = inv.high > 0 && lowest >= inv.high;
        let low_hit = inv.low > 0 && lowest >= inv.low;
        let mut fire = |end: &str, hit: bool, why: Why, quiet: bool| {
            let st = state
                .investments
                .entry(format!("{}/{end}", inv.key))
                .or_default();
            if !hit {
                st.armed = true;
            } else if st.armed {
                st.armed = false;
                // A quiet end was passed but never notified: it shows no "sent".
                if !quiet {
                    st.sent_at = Some(now);
                    fired.push(Fired {
                        rule: None,
                        item: inv.item,
                        name: inv.name.clone(),
                        why,
                        lowest,
                        units,
                    });
                }
            }
        };
        // Straight past both ends: one notification, "sell the rest".
        fire("high", high_hit, Why::Rest(inv.high), false);
        fire("low", low_hit, Why::Start(inv.low), high_hit);
    }
    fired
}

/// Where an item's best window stands at `now`: (start of the current or next window, inside
/// it now). `best` is the weekday-hour it starts at (Monday 00 UTC = 0), as the sell-times
/// files give it.
pub fn window_at(best: usize, now: i64) -> (i64, bool) {
    let hour = now.div_euclid(3600);
    let wh = week_hour(hour as u32);
    let into = (wh + WEEK_HOURS - best % WEEK_HOURS) % WEEK_HOURS;
    if into < WINDOW_LEN {
        ((hour - into as i64) * 3600, true)
    } else {
        ((hour + (WEEK_HOURS - into) as i64) * 3600, false)
    }
}

/// Checks the sell-window alerts (the player's and each investment's) against the clock.
/// `best` maps item to its best window start (see [`window_at`]); an item without one never
/// fires.
pub fn check_windows(
    rules: &[Rule],
    invs: Option<&[InvWatch]>,
    state: &mut State,
    best: &BTreeMap<u32, usize>,
    prices: Option<&Prices>,
    now: i64,
) -> Vec<Fired> {
    forget(rules, invs, state);
    let mut fired = Vec::new();
    let mut one = |st: &mut RuleState, on: bool, rule: Option<u64>, item: u32, name: &str| {
        let Some(&b) = best.get(&item) else {
            st.armed = true;
            return;
        };
        let (start, inside) = window_at(b, now);
        if !inside {
            st.armed = true;
            return;
        }
        // Once per window, even when no check ran between two windows (PC asleep).
        if on && st.sent_at.is_none_or(|s| s < start) {
            st.armed = false;
            st.sent_at = Some(now);
            let (lowest, units) = prices
                .and_then(|p| p.items.get(&item).copied())
                .unwrap_or_default();
            fired.push(Fired {
                rule,
                item,
                name: name.to_string(),
                why: Why::Window(start + WINDOW_LEN as i64 * 3600),
                lowest,
                units,
            });
        }
    };
    for r in rules.iter().filter(|r| r.kind == Kind::Window) {
        let st = state.rules.entry(r.id).or_default();
        one(st, r.on, Some(r.id), r.item, &r.name);
    }
    for inv in invs.unwrap_or_default() {
        let st = state
            .investments
            .entry(format!("{}/window", inv.key))
            .or_default();
        one(st, true, None, inv.item, &inv.name);
    }
    fired
}

/// Oslo clock time of a Unix time, "HH:MM".
pub fn clock(t: i64) -> String {
    let local = t + i64::from(oslo_offset(t)) * 3600;
    let m = local.rem_euclid(86_400) / 60;
    format!("{:02}:{:02}", m / 60, m % 60)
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
            title: format!("{} alerts", fired.len()),
            body: names.join(", "),
            rule: None,
        }];
    }
    fired
        .iter()
        .map(|f| {
            let at = format!("{} {}", f.name, money(f.lowest));
            let (title, body) = match f.why {
                Why::Under(p) => (
                    at,
                    format!("At or under your {}. {} listed.", money(p), f.units),
                ),
                Why::Over(p) => (
                    at,
                    format!("At or over your {}. {} listed.", money(p), f.units),
                ),
                Why::Start(_) => (
                    format!("{} at {}", f.name, money(f.lowest)),
                    "Investment target reached. Start selling.".to_string(),
                ),
                Why::Rest(_) => (
                    format!("{} at {}", f.name, money(f.lowest)),
                    "Top of the target range. Sell the rest.".to_string(),
                ),
                Why::Window(until) => (
                    format!("Best time to sell: {}", f.name),
                    format!("Best window now until {}.", clock(until)),
                ),
            };
            Toast {
                title,
                body,
                rule: f.rule,
            }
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
        assert!(check(&rules, None, &mut st, &prices(100, &[(13468, 412_000)]), 1).is_empty());
        let f = check(&rules, None, &mut st, &prices(200, &[(13468, 375_000)]), 2);
        assert_eq!(f.len(), 1);
        assert_eq!((f[0].lowest, f[0].units), (375_000, 5));
        assert_eq!(st.rules[&1].sent_at, Some(2));
        // Still under: quiet.
        assert!(check(&rules, None, &mut st, &prices(300, &[(13468, 360_000)]), 3).is_empty());
        // Back over, then under again: fires again.
        assert!(check(&rules, None, &mut st, &prices(400, &[(13468, 390_000)]), 4).is_empty());
        assert_eq!(
            check(&rules, None, &mut st, &prices(500, &[(13468, 370_000)]), 5).len(),
            1
        );
    }

    #[test]
    fn over_rules_and_the_line_itself() {
        let rules = [rule(1, 7, Kind::Over, 28_000), rule(2, 8, Kind::Under, 100)];
        let mut st = State::default();
        let f = check(
            &rules,
            None,
            &mut st,
            &prices(1, &[(7, 28_000), (8, 100)]),
            1,
        );
        assert_eq!(f.len(), 2);
    }

    #[test]
    fn the_same_export_is_checked_once() {
        let rules = [rule(1, 7, Kind::Under, 100)];
        let mut st = State::default();
        assert_eq!(
            check(&rules, None, &mut st, &prices(100, &[(7, 50)]), 1).len(),
            1
        );
        // Re-arm by hand to prove the export itself is skipped.
        st.rules.get_mut(&1).unwrap().armed = true;
        assert!(check(&rules, None, &mut st, &prices(100, &[(7, 50)]), 2).is_empty());
        assert!(check(&rules, None, &mut st, &prices(90, &[(7, 50)]), 3).is_empty());
    }

    #[test]
    fn off_alerts_never_fire_but_still_re_arm() {
        let mut rules = [rule(1, 7, Kind::Under, 100)];
        rules[0].on = false;
        let mut st = State::default();
        assert!(check(&rules, None, &mut st, &prices(1, &[(7, 50)]), 1).is_empty());
        assert!(st.rules[&1].armed);
    }

    #[test]
    fn nothing_listed_never_fires() {
        let rules = [rule(1, 7, Kind::Over, 100), rule(2, 8, Kind::Under, 100)];
        let mut st = State::default();
        assert!(check(&rules, None, &mut st, &prices(1, &[]), 1).is_empty());
    }

    #[test]
    fn a_sell_out_does_not_re_arm() {
        let rules = [rule(1, 7, Kind::Under, 100)];
        let mut st = State::default();
        assert_eq!(
            check(&rules, None, &mut st, &prices(1, &[(7, 90)]), 1).len(),
            1
        );
        assert!(check(&rules, None, &mut st, &prices(2, &[]), 2).is_empty());
        assert!(check(&rules, None, &mut st, &prices(3, &[(7, 90)]), 3).is_empty());
        check(&rules, None, &mut st, &prices(4, &[(7, 120)]), 4);
        assert_eq!(
            check(&rules, None, &mut st, &prices(5, &[(7, 90)]), 5).len(),
            1
        );
    }

    #[test]
    fn deleted_rules_are_forgotten() {
        let rules = [rule(1, 7, Kind::Under, 100)];
        let mut st = State::default();
        check(&rules, None, &mut st, &prices(1, &[(7, 50)]), 1);
        check(&[], None, &mut st, &prices(2, &[(7, 50)]), 2);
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
            None,
            &mut st,
            &prices(1, &[(1, 1), (2, 1), (3, 1), (4, 1)]),
            1,
        );
        let t = toasts(&f);
        assert_eq!(t.len(), 1);
        assert_eq!(t[0].title, "4 alerts");
        assert_eq!(t[0].rule, None);
        let t = toasts(&f[..1]);
        assert_eq!(t[0].title, "Item 1 1c");
        assert_eq!(t[0].body, "At or under your 1s. 5 listed.");
        assert_eq!(t[0].rule, Some(1));
    }

    fn inv(key: &str, item: u32, low: i64, high: i64) -> InvWatch {
        InvWatch {
            key: key.to_string(),
            item,
            name: "Swiftthistle".to_string(),
            low,
            high,
        }
    }

    #[test]
    fn investment_ends_fire_once_each() {
        let invs = [inv("acc/1", 2452, 1_000, 1_400)];
        let mut st = State::default();
        let mut at = |t: i64, low: i64| {
            check(&[], Some(&invs), &mut st, &prices(t, &[(2452, low)]), t)
                .iter()
                .map(|f| f.why)
                .collect::<Vec<_>>()
        };
        assert!(at(1, 900).is_empty());
        assert_eq!(at(2, 1_100), [Why::Start(1_000)]);
        assert!(at(3, 1_200).is_empty());
        assert_eq!(at(4, 1_450), [Why::Rest(1_400)]);
        assert!(at(5, 1_500).is_empty());
        // Down under the low end re-arms both.
        assert!(at(6, 900).is_empty());
        assert_eq!(at(7, 1_050), [Why::Start(1_000)]);
    }

    #[test]
    fn straight_past_both_ends_is_one_notification() {
        let invs = [inv("acc/1", 2452, 1_000, 1_400)];
        let mut st = State::default();
        let f = check(&[], Some(&invs), &mut st, &prices(1, &[(2452, 1_500)]), 1);
        assert_eq!(f.len(), 1);
        assert_eq!(f[0].why, Why::Rest(1_400));
        assert_eq!(f[0].rule, None);
        assert_eq!(st.investments["acc/1/low"].sent_at, None);
        // Back between the ends: no "start selling" for the same climb.
        assert!(check(&[], Some(&invs), &mut st, &prices(2, &[(2452, 1_200)]), 2).is_empty());
        let t = toasts(&f);
        assert_eq!(t[0].title, "Swiftthistle at 15s");
        assert_eq!(t[0].body, "Top of the target range. Sell the rest.");
    }

    #[test]
    fn a_closed_investment_is_forgotten_but_unknown_ones_are_kept() {
        let invs = [inv("acc/1", 2452, 1_000, 0)];
        let mut st = State::default();
        check(&[], Some(&invs), &mut st, &prices(1, &[(2452, 1_100)]), 1);
        assert!(st.investments.contains_key("acc/1/low"));
        // The investments could not be read: keep what we know.
        check(&[], None, &mut st, &prices(2, &[(2452, 1_100)]), 2);
        assert!(st.investments.contains_key("acc/1/low"));
        // Closed (no longer in the list): forgotten.
        check(&[], Some(&[]), &mut st, &prices(3, &[(2452, 1_100)]), 3);
        assert!(st.investments.is_empty());
        // A new investment with the same item starts armed.
        let invs = [inv("acc/2", 2452, 1_000, 0)];
        assert_eq!(
            check(&[], Some(&invs), &mut st, &prices(4, &[(2452, 1_100)]), 4).len(),
            1
        );
    }

    /// Monday 7 Dec 2026 00:00 UTC.
    const MON: i64 = 1_796_601_600;

    #[test]
    fn window_start_and_next() {
        // Best window Monday 19-22 UTC.
        assert_eq!(window_at(19, MON + 18 * 3600), (MON + 19 * 3600, false));
        assert_eq!(window_at(19, MON + 20 * 3600 + 59), (MON + 19 * 3600, true));
        assert_eq!(
            window_at(19, MON + 22 * 3600),
            (MON + 7 * 86_400 + 19 * 3600, false)
        );
        // A window across the week's end: Sunday 23 UTC.
        assert_eq!(window_at(167, MON + 3600), (MON - 3600, true));
    }

    #[test]
    fn window_alerts_fire_once_per_window() {
        let mut r = rule(1, 7, Kind::Window, 0);
        let invs = [inv("acc/1", 8, 0, 0)];
        let best = BTreeMap::from([(7, 19), (8, 19)]);
        let mut st = State::default();
        let mut at =
            |rules: &[Rule], t: i64| check_windows(rules, Some(&invs), &mut st, &best, None, t);
        assert!(at(&[r.clone()], MON + 18 * 3600).is_empty());
        let f = at(&[r.clone()], MON + 19 * 3600 + 600);
        assert_eq!(f.len(), 2);
        assert_eq!(f[0].why, Why::Window(MON + 22 * 3600));
        assert_eq!((f[0].rule, f[1].rule), (Some(1), None));
        assert!(at(&[r.clone()], MON + 21 * 3600).is_empty());
        // Next week, again; an Off alert stays quiet.
        r.on = false;
        let f = at(&[r.clone()], MON + 7 * 86_400 + 19 * 3600);
        assert_eq!(f.len(), 1);
        assert_eq!(f[0].rule, None);
        let t = toasts(&f);
        assert_eq!(t[0].title, "Best time to sell: Swiftthistle");
        // 22:00 UTC is 23:00 in Oslo in December.
        assert_eq!(t[0].body, "Best window now until 23:00.");
    }

    #[test]
    fn price_checks_skip_window_alerts() {
        let rules = [rule(1, 7, Kind::Window, 0)];
        let mut st = State::default();
        assert!(check(&rules, None, &mut st, &prices(1, &[(7, 1)]), 1).is_empty());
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
