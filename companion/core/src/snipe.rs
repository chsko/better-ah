//! The addon's snipe times data file (#414, spec #412): for each green Disenchant band and
//! target item type, how many of its greens were listed in each price range, per hour of the
//! week. The addon sums the ranges at or under a target's max price to find when the target
//! has the most greens it would buy.
//!
//! * `hours`: 168 entries, one per UTC weekday-hour (0 = Monday 00 UTC, as in
//!   [`crate::rank::week_hour`]): how many hours of that weekday-hour were collected in the
//!   window. The addon divides by it to get an average per week.
//! * `bands[min][type]`: 168 entries in the same order. An entry is a list of `bucket:count`,
//!   joined by `,`, where `count` is the total, over the collected hours of that weekday-hour, of
//!   the band's greens of that type whose lowest listing that hour was in price bucket `bucket`.
//!   An item counts once per hour, however many of it were listed. `min` is the band's lowest
//!   item level (5, 16, 21, ... 61; the last band is open-ended), `type` one of
//!   [`crate::items::TYPES`].
//! * Price bucket `b` holds prices from 2^(b/STEP) copper up to, not including,
//!   2^((b+1)/STEP).
//!
//! Only hours collected from `collecting_since` on count: backfilled hours (#372) are older,
//! so a new install has thin data for its first weeks.
//!
//! Numbers are base 36 and every entry ends with `;`. A band and type without any listing is
//! left out; so is a weekday-hour without one (an empty entry).

use std::collections::{BTreeMap, BTreeSet};
use std::fmt::Write;

use crate::history::{base36, MAX_PRICE};
use crate::items::{target_type, UNCOMMON};
use crate::rank::{week_hour, WEEK_HOURS};
use crate::stats::Stats;
use crate::WINDOW_HOURS;

/// Format version of `SnipeTimes.lua`.
pub const VERSION: u32 = 1;
/// Price buckets per doubling of the price.
pub const STEP: u32 = 3;
/// The lowest item level of each green band, as `Disenchant.greenBands` lists them.
pub const BANDS: [u16; 11] = [5, 16, 21, 26, 31, 36, 41, 46, 51, 56, 61];

fn hour_of(t: i64) -> u32 {
    u32::try_from(t.div_euclid(3600)).unwrap_or(0)
}

/// The highest item level of the last band (61-99 in the addon).
pub const MAX_LEVEL: u16 = 99;

/// The band (its lowest item level) of a green of item level `level`, or `None` outside 5-99.
pub fn band_of(level: u16) -> Option<u16> {
    if level > MAX_LEVEL {
        return None;
    }
    BANDS.iter().rev().find(|&&min| level >= min).copied()
}

/// The lowest price in bucket `b` (copper; not a whole number).
fn bucket_floor(b: u32) -> f64 {
    2f64.powf(f64::from(b) / f64::from(STEP))
}

/// The price bucket of `price` copper (at least 1).
pub fn bucket(price: u64) -> u32 {
    let p = price.clamp(1, MAX_PRICE) as f64;
    let mut b = (p.log2() * f64::from(STEP)).floor() as u32;
    // Float error at exact powers: settle on the largest b whose floor is at most the price.
    while b > 0 && bucket_floor(b) > p {
        b -= 1;
    }
    while bucket_floor(b + 1) <= p {
        b += 1;
    }
    b
}

type Counts = Vec<BTreeMap<u32, u32>>;

/// The weekday-hour counts: collected hours per weekday-hour, and per band and type the
/// bucket counts. Only hours from `collecting_since` on, within the last 30 days before `now`.
pub fn counts(stats: &Stats, now: i64) -> (Vec<u32>, BTreeMap<(u16, &'static str), Counts>) {
    let end = hour_of(now) + 1;
    let start = end
        .saturating_sub(WINDOW_HOURS)
        .max(stats.collecting_since.map_or(0, hour_of));
    let collected: BTreeSet<u32> = stats
        .items
        .values()
        .flatten()
        // Sales can be booked to an hour between two exports a missed export apart, so only
        // hours with a price had an export.
        .filter(|r| r.min_price > 0)
        .map(|r| r.hour)
        .filter(|h| (start..end).contains(h))
        .collect();
    let mut hours = vec![0u32; WEEK_HOURS];
    for h in &collected {
        hours[week_hour(*h)] += 1;
    }
    let mut groups: BTreeMap<(u16, &'static str), Counts> = BTreeMap::new();
    for (item, rows) in &stats.items {
        let Some(Some(info)) = stats.details.get(item) else {
            continue;
        };
        if info.quality != UNCOMMON {
            continue;
        }
        let (Some(band), Some(kind)) = (band_of(info.level), target_type(info)) else {
            continue;
        };
        let group = groups
            .entry((band, kind))
            .or_insert_with(|| vec![BTreeMap::new(); WEEK_HOURS]);
        let mut seen = BTreeSet::new();
        for r in rows {
            if r.min_price == 0 || !(start..end).contains(&r.hour) || !seen.insert(r.hour) {
                continue;
            }
            *group[week_hour(r.hour)]
                .entry(bucket(r.min_price))
                .or_default() += 1;
        }
    }
    groups.retain(|_, g| g.iter().any(|m| !m.is_empty()));
    (hours, groups)
}

/// The addon's `SnipeTimes.lua` at Unix time `now`. Loaded by Better AH like any addon file,
/// so it uses the addon's namespace and creates no globals.
pub fn lua_data(stats: &Stats, now: i64, market: &str) -> String {
    let (hours, groups) = counts(stats, now);
    let mut out = String::new();
    let _ = writeln!(
        out,
        "-- Generated by better-ah-companion (spec #412). Do not edit."
    );
    let _ = writeln!(
        out,
        "-- bands[min level][type]: per UTC weekday-hour (Monday 00 UTC first), bucket:count of"
    );
    let _ = writeln!(
        out,
        "-- greens listed in each price bucket; format in companion/core/src/snipe.rs."
    );
    let _ = writeln!(out, "local _, ns = ...");
    let _ = writeln!(out, "ns.SnipeTimesData = {{");
    let _ = writeln!(out, "  version = {VERSION},");
    let _ = writeln!(out, "  generated = {now},");
    let _ = writeln!(out, "  market = {},", lua_string(market));
    let _ = writeln!(out, "  step = {STEP},");
    let mut h = String::new();
    for n in &hours {
        h.push_str(&base36(u64::from(*n)));
        h.push(';');
    }
    let _ = writeln!(out, "  hours = \"{h}\",");
    let _ = writeln!(out, "  bands = {{");
    let mut band = None;
    for ((min, kind), group) in &groups {
        if band != Some(*min) {
            if band.is_some() {
                let _ = writeln!(out, "    }},");
            }
            let _ = writeln!(out, "    [{min}] = {{");
            band = Some(*min);
        }
        let mut s = String::new();
        for buckets in group {
            let entry: Vec<String> = buckets
                .iter()
                .map(|(b, c)| format!("{}:{}", base36(u64::from(*b)), base36(u64::from(*c))))
                .collect();
            s.push_str(&entry.join(","));
            s.push(';');
        }
        let _ = writeln!(out, "      {kind} = \"{s}\",");
    }
    if band.is_some() {
        let _ = writeln!(out, "    }},");
    }
    let _ = writeln!(out, "  }},");
    let _ = writeln!(out, "}}");
    out
}

fn lua_string(s: &str) -> String {
    let mut o = String::from("\"");
    for ch in s.chars() {
        match ch {
            '"' => o.push_str("\\\""),
            '\\' => o.push_str("\\\\"),
            '\n' => o.push_str("\\n"),
            c => o.push(c),
        }
    }
    o.push('"');
    o
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::items::ItemInfo;
    use crate::stats::HourRow;

    /// 2026-11-16 00:00 UTC, a Monday.
    const MONDAY: i64 = 1_794_787_200;

    fn info(level: u16, quality: u8, class: u8, subclass: u8) -> Option<ItemInfo> {
        Some(ItemInfo {
            level,
            quality,
            class,
            subclass,
            slot: "WRIST".into(),
        })
    }

    fn row(hour: u32, min_price: u64) -> HourRow {
        HourRow {
            hour,
            min_price,
            supply: 1,
            ..HourRow::default()
        }
    }

    #[test]
    fn buckets_are_a_third_of_a_doubling() {
        assert_eq!(bucket(1), 0);
        assert_eq!(bucket(2), 3);
        assert_eq!(bucket(3), 4);
        assert_eq!(bucket(1024), 30);
        assert_eq!(bucket(1023), 29);
        assert_eq!(bucket(0), 0);
        assert_eq!(bucket(u64::MAX), bucket(MAX_PRICE));
    }

    #[test]
    fn bands_follow_the_addon() {
        assert_eq!(band_of(4), None);
        assert_eq!(band_of(5), Some(5));
        assert_eq!(band_of(15), Some(5));
        assert_eq!(band_of(16), Some(16));
        assert_eq!(band_of(40), Some(36));
        assert_eq!(band_of(99), Some(61));
        assert_eq!(band_of(100), None);
    }

    #[test]
    fn counts_greens_per_band_type_and_weekday_hour() {
        let mut s = Stats::new();
        s.collecting_since = Some(MONDAY);
        let h0 = (MONDAY / 3600) as u32;
        // A level 38 green cloth item listed Monday 00 and 01 UTC in two weeks.
        s.items.insert(
            1,
            vec![
                row(h0, 1024),
                row(h0 + 1, 0),
                row(h0 + 168, 1024),
                row(h0 + 169, 2000),
            ],
        );
        s.details.insert(1, info(38, 2, 4, 1));
        // A blue, an unknown item and a bag (class 1) are left out.
        s.items.insert(2, vec![row(h0, 500)]);
        s.details.insert(2, info(38, 3, 4, 1));
        s.items.insert(3, vec![row(h0, 500)]);
        s.items.insert(4, vec![row(h0 + 2, 500)]);
        s.details.insert(4, info(38, 2, 1, 0));
        let now = MONDAY + 2 * 7 * 86_400 - 3600;
        let (hours, groups) = counts(&s, now);
        assert_eq!(hours[0], 2);
        // Monday 01 UTC in week one had the item, but unlisted: no price, no export proof.
        assert_eq!(hours[1], 1);
        assert_eq!(hours[2], 1);
        assert_eq!(hours[3], 0);
        assert_eq!(groups.len(), 1);
        let g = &groups[&(36, "cloth")];
        assert_eq!(g[0], BTreeMap::from([(30, 2)]));
        assert_eq!(g[1], BTreeMap::from([(bucket(2000), 1)]));
        assert!(g[2].is_empty());
    }

    #[test]
    fn hours_before_collecting_or_older_than_30_days_are_left_out() {
        let mut s = Stats::new();
        let h0 = (MONDAY / 3600) as u32;
        s.collecting_since = Some(MONDAY + 3600);
        s.items.insert(1, vec![row(h0, 100), row(h0 + 1, 100)]);
        s.details.insert(1, info(20, 2, 2, 7));
        let (hours, groups) = counts(&s, MONDAY + 7200);
        assert_eq!(hours.iter().sum::<u32>(), 1);
        assert_eq!(
            groups[&(16, "onehand")][1],
            BTreeMap::from([(bucket(100), 1)])
        );
        let (hours, groups) = counts(&s, MONDAY + 40 * 86_400);
        assert_eq!(hours.iter().sum::<u32>(), 0);
        assert!(groups.is_empty());
    }

    #[test]
    fn an_hour_with_only_booked_sales_was_not_collected() {
        let mut s = Stats::new();
        let h0 = (MONDAY / 3600) as u32;
        s.collecting_since = Some(MONDAY);
        let sale = HourRow {
            hour: h0 + 1,
            sold: 1,
            gold: 100,
            ..HourRow::default()
        };
        s.items
            .insert(1, vec![row(h0, 100), sale, row(h0 + 2, 100)]);
        let (hours, _) = counts(&s, MONDAY + 3 * 3600);
        assert_eq!(&hours[..3], &[1, 0, 1]);
    }

    #[test]
    fn writes_the_addon_file() {
        let mut s = Stats::new();
        let h0 = (MONDAY / 3600) as u32;
        s.collecting_since = Some(MONDAY);
        s.items.insert(1, vec![row(h0 + 1, 1024)]);
        s.details.insert(1, info(38, 2, 4, 1));
        let lua = lua_data(&s, MONDAY + 7200, "/Normal/Horde");
        assert!(lua.contains("\nlocal _, ns = ...\nns.SnipeTimesData = {\n"));
        assert!(lua.contains("  hours = \"0;1;0;"));
        assert!(lua.contains("    [36] = {\n      cloth = \";u:1;"));
    }
}
