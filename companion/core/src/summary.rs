//! The Ledger overview's numbers (#393, spec #388), from the desktop app's archive. Pure, and
//! the same rules as the in-game Ledger (`BetterAH/Core/Ledger.lua`): a sale counts when its
//! gold is taken from the mail; revenue is what it sold for less the AH cut; expenses are buys
//! plus deposits kept (paid and not returned with a sale); profit = revenue - expenses.

use std::collections::BTreeMap;

use serde::Serialize;

use crate::ledger::{Archive, Entry};
use crate::tz::oslo_offset;

const DAY: i64 = 86_400;
const HOUR: i64 = 3_600;

/// The period picker.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Period {
    Today,
    Days7,
    Days30,
    Year,
    All,
}

impl Period {
    pub fn parse(s: &str) -> Option<Period> {
        Some(match s {
            "today" => Period::Today,
            "7d" => Period::Days7,
            "30d" => Period::Days30,
            "year" => Period::Year,
            "all" => Period::All,
            _ => return None,
        })
    }
}

/// Totals of some entries.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize)]
pub struct Totals {
    /// Sold for, less the AH cut.
    pub revenue: i64,
    /// Buys plus deposits kept.
    pub expenses: i64,
    pub profit: i64,
    /// Units sold (the in-game `Ledger.totals` counts auctions instead).
    pub sold: i64,
}

pub fn totals<'a>(entries: impl IntoIterator<Item = &'a Entry>) -> Totals {
    let (mut sales, mut cut, mut returned, mut buys, mut deposits, mut sold) = (0, 0, 0, 0, 0, 0);
    for e in entries {
        match e.kind.as_str() {
            "sale" => {
                sales += e.c;
                cut += e.cut;
                returned += e.dep;
                sold += e.n;
            }
            "buy" => buys += e.c,
            "deposit" => deposits += e.c,
            _ => {}
        }
    }
    let revenue = sales - cut;
    let expenses = buys + deposits - returned;
    Totals {
        revenue,
        expenses,
        profit: revenue - expenses,
        sold,
    }
}

/// One bar of the chart: gold in (sold for - cut + deposit back) and out (buys and deposits
/// paid) in a bucket starting at `start`, like the in-game Ledger's days.
#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
pub struct Bar {
    pub start: i64,
    pub label: String,
    #[serde(rename = "in")]
    pub money_in: i64,
    #[serde(rename = "out")]
    pub money_out: i64,
}

/// One item's line in "Top items by profit".
#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
pub struct ItemRow {
    pub name: String,
    pub sold: i64,
    pub profit: i64,
}

/// Sniping in the period: greens bought for a target, what they cost, what the sniper expected
/// their mats to be worth, and how many were disenchanted.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize)]
pub struct Sniping {
    pub greens: i64,
    pub spent: i64,
    pub worth: i64,
    pub disenchanted: i64,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Overview {
    pub totals: Totals,
    /// Profit in the period of the same length just before (None for All).
    pub previous_profit: Option<i64>,
    pub sniping: Sniping,
    /// "hour", "day", "month" or "week".
    pub unit: &'static str,
    pub bars: Vec<Bar>,
    pub top_items: Vec<ItemRow>,
    /// Every character in the archive, for the picker.
    pub characters: Vec<String>,
    /// The chosen character's oldest entry.
    pub first: Option<i64>,
}

/// Oslo local time minus UTC, in seconds.
fn off(t: i64) -> i64 {
    i64::from(oslo_offset(t)) * HOUR
}

/// Local (Oslo) day start of `t`. The offset is taken at local midnight, not at `t`: on a
/// clock-change day they differ (Oslo changes at 01:00 UTC, after midnight UTC, so the offset at
/// 00:00 UTC of the date is the one at its local midnight).
fn day_start(t: i64) -> i64 {
    let date = (t + off(t)).div_euclid(DAY) * DAY;
    date - off(date)
}

/// Civil date (year, month 1-12, day) of a day count since 1970-01-01 (Hinnant's algorithm).
fn civil(days: i64) -> (i64, u32, u32) {
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = (doy - (153 * mp + 2) / 5 + 1) as u32;
    let m = if mp < 10 { mp + 3 } else { mp - 9 } as u32;
    (yoe + era * 400 + i64::from(m <= 2), m, d)
}

/// Days since 1970-01-01 of a civil date.
fn days_from_civil(y: i64, m: u32, d: u32) -> i64 {
    let y = if m <= 2 { y - 1 } else { y };
    let era = y.div_euclid(400);
    let yoe = y - era * 400;
    let m = i64::from(m);
    let doy = (153 * (if m > 2 { m - 3 } else { m + 9 }) + 2) / 5 + i64::from(d) - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    era * 146_097 + doe - 719_468
}

/// Local midnight (Oslo) of a civil date.
fn local_midnight(y: i64, m: u32, d: u32) -> i64 {
    let utc = days_from_civil(y, m, d) * DAY;
    utc - off(utc)
}

const MONTHS: [&str; 12] = [
    "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
];

fn local_civil(t: i64) -> (i64, u32, u32) {
    civil((t + off(t)).div_euclid(DAY))
}

fn day_label(t: i64) -> String {
    let (_, m, d) = local_civil(t);
    format!("{d} {}", MONTHS[m as usize - 1])
}

/// The bucket starts (oldest first) and the unit for a period; `first` is the oldest entry.
pub(crate) fn buckets(
    period: Period,
    now: i64,
    first: Option<i64>,
) -> (Vec<(i64, String)>, &'static str) {
    let today = day_start(now);
    match period {
        Period::Today => {
            // Hours of the local day: 23 or 25 of them on a clock-change day.
            let tomorrow = day_start(today + DAY + 12 * HOUR);
            let mut out = Vec::new();
            let mut t = today;
            while t < tomorrow {
                let h = (t + off(t)).div_euclid(HOUR).rem_euclid(24);
                out.push((t, format!("{h:02}:00")));
                t += HOUR;
            }
            (out, "hour")
        }
        Period::Days7 | Period::Days30 => {
            let n = if period == Period::Days7 { 7 } else { 30 };
            let start = day_start(today - (n - 1) * DAY + 12 * HOUR);
            let mut out = Vec::new();
            let mut d = start;
            while d <= today {
                out.push((d, day_label(d)));
                // Next local midnight, also across a clock change.
                d = day_start(d + DAY + 12 * HOUR);
            }
            (out, "day")
        }
        Period::Year => {
            let (mut y, mut m, _) = local_civil(now);
            let mut out = Vec::new();
            for _ in 0..12 {
                out.push((local_midnight(y, m, 1), MONTHS[m as usize - 1].to_string()));
                if m == 1 {
                    y -= 1;
                    m = 12;
                } else {
                    m -= 1;
                }
            }
            out.reverse();
            (out, "month")
        }
        Period::All => {
            // Weeks from the Monday of the first entry's week.
            let first = day_start(first.unwrap_or(now).min(now));
            let weekday = ((first + off(first)).div_euclid(DAY) + 3) % 7;
            let mut w = day_start(first - weekday * DAY + 12 * HOUR);
            let mut out = Vec::new();
            while w <= now {
                out.push((w, day_label(w)));
                w = day_start(w + 7 * DAY + 12 * HOUR);
            }
            (out, "week")
        }
    }
}

/// When the period starts (None for All).
pub fn period_start(period: Period, now: i64) -> Option<i64> {
    let today = day_start(now);
    match period {
        Period::Today => Some(today),
        Period::Days7 => Some(day_start(today - 6 * DAY + 12 * HOUR)),
        Period::Days30 => Some(day_start(today - 29 * DAY + 12 * HOUR)),
        Period::Year => buckets(Period::Year, now, None).0.first().map(|b| b.0),
        Period::All => None,
    }
}

/// The overview for a period and character (None: all characters) at time `now`.
pub fn overview(archive: &Archive, period: Period, char: Option<&str>, now: i64) -> Overview {
    let mine = |e: &&Entry| char.is_none_or(|c| e.char == c);
    let from = period_start(period, now);
    let in_period = |t: i64| from.is_none_or(|f| t >= f) && t <= now;
    let entries: Vec<&Entry> = archive
        .entries
        .iter()
        .filter(mine)
        .filter(|e| in_period(e.t))
        .collect();
    let sum = totals(entries.iter().copied());

    let previous_profit = from.map(|f| {
        let len = now - f;
        let prev_from = f - len;
        totals_between(archive, char, prev_from, f).profit
    });

    let first = archive.entries.iter().filter(mine).map(|e| e.t).min();
    let (starts, unit) = buckets(period, now, first);
    let mut bars: Vec<Bar> = starts
        .into_iter()
        .map(|(start, label)| Bar {
            start,
            label,
            money_in: 0,
            money_out: 0,
        })
        .collect();
    for e in &entries {
        // The last bucket that starts at or before the entry.
        let i = bars.partition_point(|b| b.start <= e.t);
        if i == 0 {
            continue;
        }
        let b = &mut bars[i - 1];
        if e.kind == "sale" {
            b.money_in += e.c - e.cut + e.dep;
        } else {
            b.money_out += e.c;
        }
    }

    let mut items: BTreeMap<&str, ItemRow> = BTreeMap::new();
    for e in &entries {
        let r = items.entry(&e.name).or_insert_with(|| ItemRow {
            name: e.name.clone(),
            sold: 0,
            profit: 0,
        });
        let t = totals([*e]);
        r.profit += t.profit;
        r.sold += t.sold;
    }
    let mut top_items: Vec<ItemRow> = items.into_values().filter(|r| r.sold > 0).collect();
    top_items.sort_by(|a, b| b.profit.cmp(&a.profit).then_with(|| a.name.cmp(&b.name)));
    top_items.truncate(5);

    let mut sniping = Sniping::default();
    for g in &archive.greens {
        if g.target.is_some() && in_period(g.t) {
            sniping.greens += 1;
            sniping.spent += g.c;
            sniping.worth += g.target.as_ref().map_or(0, |t| t.worth);
            sniping.disenchanted += i64::from(g.de.is_some());
        }
    }

    let mut characters: Vec<String> = archive
        .entries
        .iter()
        .map(|e| e.char.clone())
        .filter(|c| !c.is_empty())
        .collect();
    characters.sort();
    characters.dedup();

    Overview {
        totals: sum,
        previous_profit,
        sniping,
        unit,
        bars,
        top_items,
        characters,
        first,
    }
}

fn totals_between(archive: &Archive, char: Option<&str>, from: i64, to: i64) -> Totals {
    totals(
        archive
            .entries
            .iter()
            .filter(|e| char.is_none_or(|c| e.char == c) && e.t >= from && e.t < to),
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::ledger::{Green, SnipeTarget};

    // 2026-11-26 12:00 UTC (13:00 in Oslo), as in spec/ledger_spec.lua.
    const NOW: i64 = 1_795_694_400;

    #[allow(clippy::too_many_arguments)]
    fn e(t: i64, kind: &str, char: &str, name: &str, n: i64, c: i64, cut: i64, dep: i64) -> Entry {
        Entry {
            account: "ACC".into(),
            t,
            kind: kind.into(),
            char: char.into(),
            name: name.into(),
            item: None,
            n,
            c,
            cut,
            dep,
            src: None,
        }
    }

    fn archive() -> Archive {
        Archive {
            entries: vec![
                // 40 days ago: outside 30 days.
                e(NOW - 40 * DAY, "sale", "A", "Old", 1, 50_000, 2_500, 0),
                // Yesterday.
                e(NOW - DAY, "buy", "A", "Swiftthistle", 20, 11_000, 0, 0),
                // Today.
                e(NOW - HOUR, "deposit", "A", "Vision Dust", 5, 300, 0, 0),
                e(NOW - 60, "sale", "A", "Vision Dust", 5, 3_000, 150, 300),
                e(
                    NOW - 30,
                    "sale",
                    "B",
                    "Swiftthistle",
                    20,
                    20_000,
                    1_000,
                    100,
                ),
                e(NOW - 20, "deposit", "B", "Black Lotus", 1, 500, 0, 0),
            ],
            greens: vec![Green {
                t: NOW - 2 * HOUR,
                item: 9800,
                s: None,
                c: 5_000,
                target: Some(SnipeTarget {
                    name: "Armor 36-40".into(),
                    profit: None,
                    min: 36,
                    max: 40,
                    worth: 7_000,
                }),
                de: None,
            }],
            ..Archive::default()
        }
    }

    #[test]
    fn totals_follow_the_in_game_ledger() {
        // Same rule as Ledger.totals: net = sales - (purchases + cut + deposits - returned).
        let a = archive();
        let t = totals(a.entries.iter().skip(1));
        assert_eq!(t.revenue, 3_000 - 150 + 20_000 - 1_000);
        assert_eq!(t.expenses, 11_000 + 300 + 500 - 300 - 100);
        assert_eq!(t.profit, t.revenue - t.expenses);
        assert_eq!(t.sold, 25);
    }

    #[test]
    fn today_has_24_hours_and_only_todays_entries() {
        let o = overview(&archive(), Period::Today, None, NOW);
        assert_eq!(o.unit, "hour");
        assert_eq!(o.bars.len(), 24);
        assert_eq!(o.bars[0].label, "00:00");
        assert_eq!(o.totals.revenue, 2_850 + 19_000);
        assert_eq!(o.totals.expenses, 300 + 500 - 300 - 100);
        // Oslo is UTC+1 in November: the sale at 11:59 UTC is in the 12:00 bar.
        assert_eq!(
            o.bars[12].money_in,
            3_000 - 150 + 300 + 20_000 - 1_000 + 100
        );
        assert_eq!(o.bars[12].money_out, 300 + 500);
        // Yesterday had the buy.
        assert_eq!(o.previous_profit, Some(-11_000));
    }

    #[test]
    fn seven_and_thirty_days_are_local_days() {
        let o = overview(&archive(), Period::Days7, None, NOW);
        assert_eq!((o.unit, o.bars.len()), ("day", 7));
        assert_eq!(o.bars[6].label, "26 Nov");
        assert_eq!(o.bars[5].money_out, 11_000);
        let o = overview(&archive(), Period::Days30, None, NOW);
        assert_eq!(o.bars.len(), 30);
        assert_eq!(o.totals.sold, 25);
    }

    #[test]
    fn year_is_twelve_months_and_all_is_weeks() {
        let o = overview(&archive(), Period::Year, None, NOW);
        assert_eq!((o.unit, o.bars.len()), ("month", 12));
        assert_eq!(o.bars[11].label, "Nov");
        assert_eq!(o.bars[10].label, "Oct");
        assert_eq!(o.bars[10].money_in, 50_000 - 2_500);
        let o = overview(&archive(), Period::All, None, NOW);
        assert_eq!(o.unit, "week");
        assert_eq!(o.previous_profit, None);
        // 40 days back is in the 6th or 7th week before.
        assert!((6..=7).contains(&o.bars.len()));
        let sum: i64 = o.bars.iter().map(|b| b.money_in - b.money_out).sum();
        assert_eq!(sum, o.totals.profit);
    }

    #[test]
    fn one_character() {
        let o = overview(&archive(), Period::Today, Some("B"), NOW);
        assert_eq!(o.totals.revenue, 19_000);
        assert_eq!(o.characters, vec!["A".to_string(), "B".to_string()]);
    }

    #[test]
    fn top_items_by_profit_with_sales() {
        let o = overview(&archive(), Period::Days7, None, NOW);
        let names: Vec<&str> = o.top_items.iter().map(|r| r.name.as_str()).collect();
        // Swiftthistle: 19_000 - 11_000 + 100; Vision Dust: 2_850 - 300 + 300. Black Lotus sold none.
        assert_eq!(names, vec!["Swiftthistle", "Vision Dust"]);
        assert_eq!(o.top_items[0].profit, 19_000 - 11_000 + 100);
    }

    #[test]
    fn sniping_counts_greens_bought_for_a_target() {
        let o = overview(&archive(), Period::Today, None, NOW);
        assert_eq!(
            o.sniping,
            Sniping {
                greens: 1,
                spent: 5_000,
                worth: 7_000,
                disenchanted: 0
            }
        );
    }

    #[test]
    fn same_totals_as_the_lua_spec() {
        // spec/ledger_spec.lua "adds up money in and out": net = 22000 - 19136.
        let a = Archive {
            entries: vec![
                e(NOW, "sale", "", "Shard", 2, 22_000, 1_100, 50),
                e(NOW, "buy", "", "Dust", 12, 18_000, 0, 0),
                e(NOW, "deposit", "", "Shard", 1, 50, 0, 0),
                e(NOW, "deposit", "", "Cleaver", 1, 36, 0, 0),
            ],
            ..Archive::default()
        };
        let t = totals(&a.entries);
        assert_eq!(t.profit, 22_000 - 19_136);
        assert_eq!((t.revenue, t.expenses), (22_000 - 1_100, 18_000 + 86 - 50));
    }

    #[test]
    fn clock_change_days_have_23_or_25_hours() {
        // 2026-03-29 and 2026-10-25, noon UTC.
        let spring = days_from_civil(2026, 3, 29) * DAY + 12 * HOUR;
        let o = overview(&Archive::default(), Period::Today, None, spring);
        assert_eq!(o.bars.len(), 23);
        assert_eq!(o.bars[2].label, "03:00");
        let autumn = days_from_civil(2026, 10, 25) * DAY + 12 * HOUR;
        let o = overview(&Archive::default(), Period::Today, None, autumn);
        assert_eq!(o.bars.len(), 25);
        assert_eq!(o.bars[24].label, "23:00");
    }

    #[test]
    fn civil_dates_round_trip() {
        for days in [-1, 0, 59, 60, 365, 20_000, 20_418] {
            let (y, m, d) = civil(days);
            assert_eq!(days_from_civil(y, m, d), days);
        }
        assert_eq!(civil(20_418), (2025, 11, 26));
    }
}
