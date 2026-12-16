//! The addon's price history data file (#331, #332): per item, 30 daily points and the
//! last 168 hourly points of lowest price, supply and estimated sales, for the Browse
//! Price history tab.
//!
//! Every item's series is one compact string, so the ~7,600 items of a house stay a few
//! MB and the addon decodes only the item it shows. Numbers are base 36 (`tonumber(s, 36)`
//! in Lua). Every entry ends with `;`.
//!
//! * Daily string: one entry per Oslo day from `day0` (30 entries). An entry is empty when
//!   the item had no row that day, else `low,supply,sold` (`,sold` left out when 0), where
//!   `low` is the median of that day's hourly lowest prices (the lower middle one for an even
//!   count; 0: never listed), `supply` the mean of `supply` over the hours with a price, `sold`
//!   the estimated units sold.
//! * Hourly string: one entry per hour the item has a row, oldest first. An entry is
//!   `[skip~][low][,[supply][,sold]]`. The first entry is for hour `hour0 + skip`, each later
//!   one for the previous entry's hour + 1 + skip: the `skip` hours had no row (not listed,
//!   or no export). An empty or missing `low` or `supply` repeats the previous entry's value
//!   (0 before the first entry); a missing `sold` is 0. So an hour like the one before with
//!   no sales is just `;`. `low` 0 means the item had no price that hour (only sales were
//!   booked to it); `supply` 0 with a price means it was listed earlier in the hour and gone
//!   by the hour's last export.
//!
//! * `values[id]`: the item's market value in copper (#538, [`crate::value`]): weighted median
//!   of forever-ah's daily 10th-percentile price over 14 days, computed at `valuesAt`. Items
//!   with fewer than 3 such days are left out.
//!
//! Prices are capped at 2^31 - 1 copper (the most a character can hold), so every number
//! fits Lua 5.1's `tonumber(s, 36)` even where it is 32-bit.

use std::collections::BTreeMap;
use std::fmt::Write;

use crate::stats::{HourRow, Stats};
use crate::tz::oslo_offset;

/// Format version of `PriceHistory.lua`.
pub const VERSION: u32 = 1;
/// The highest price written (2^31 - 1 copper, the gold cap).
pub const MAX_PRICE: u64 = (1 << 31) - 1;
/// Daily points in the file.
pub const DAYS: u32 = 30;
/// Hourly points in the file.
pub const HOURS: u32 = 168;

fn hour_of(t: i64) -> u32 {
    u32::try_from(t.div_euclid(3600)).unwrap_or(0)
}

/// The Oslo calendar day (days since 1970-01-01 in Oslo local time) of Unix time `t`.
pub fn oslo_day(t: i64) -> i64 {
    (t + i64::from(oslo_offset(t)) * 3600).div_euclid(86_400)
}

/// `n` in base 36 with lower-case digits.
pub fn base36(mut n: u64) -> String {
    const DIGITS: &[u8; 36] = b"0123456789abcdefghijklmnopqrstuvwxyz";
    if n == 0 {
        return "0".into();
    }
    let mut out = Vec::new();
    while n > 0 {
        out.push(DIGITS[(n % 36) as usize]);
        n /= 36;
    }
    out.reverse();
    String::from_utf8(out).unwrap_or_default()
}

/// One item's daily string for the 30 Oslo days starting at `day0`.
pub fn daily(rows: &[HourRow], day0: i64) -> String {
    let mut days: BTreeMap<i64, (Vec<u64>, u64, u64)> = BTreeMap::new();
    for r in rows {
        let day = oslo_day(i64::from(r.hour) * 3600);
        if day < day0 || day >= day0 + i64::from(DAYS) {
            continue;
        }
        let e = days.entry(day).or_default();
        if r.min_price > 0 {
            e.0.push(r.min_price.min(MAX_PRICE));
            e.1 += u64::from(r.supply);
        }
        e.2 += u64::from(r.sold);
    }
    let mut out = String::new();
    for day in day0..day0 + i64::from(DAYS) {
        if let Some((lows, supply, sold)) = days.get_mut(&day) {
            let (low, mean) = if lows.is_empty() {
                (0, 0)
            } else {
                lows.sort_unstable();
                let n = lows.len() as u64;
                (lows[(lows.len() - 1) / 2], (*supply + n / 2) / n)
            };
            out.push_str(&base36(low));
            out.push(',');
            out.push_str(&base36(mean));
            if *sold > 0 {
                out.push(',');
                out.push_str(&base36(*sold));
            }
        }
        out.push(';');
    }
    if out.bytes().all(|b| b == b';') {
        String::new()
    } else {
        out
    }
}

/// One item's hourly string for the 168 hours starting at `hour0` (see the module docs).
pub fn hourly(rows: &[HourRow], hour0: u32) -> String {
    let mut out = String::new();
    let (mut prev_hour, mut prev_low, mut prev_supply) = (hour0, 0u64, 0u32);
    let mut first = true;
    let mut window: Vec<&HourRow> = rows
        .iter()
        .filter(|r| r.hour >= hour0 && r.hour < hour0 + HOURS)
        .collect();
    // Stats keep rows sorted, but nothing here may rely on it.
    window.sort_by_key(|r| r.hour);
    window.dedup_by_key(|r| r.hour);
    for r in window {
        let skip = r.hour - prev_hour - u32::from(!first);
        first = false;
        prev_hour = r.hour;
        if skip > 0 {
            out.push_str(&base36(u64::from(skip)));
            out.push('~');
        }
        let mut fields = vec![String::new(); 3];
        let low = r.min_price.min(MAX_PRICE);
        if low != prev_low {
            fields[0] = base36(low);
        }
        if r.supply != prev_supply {
            fields[1] = base36(u64::from(r.supply));
        }
        if r.sold > 0 {
            fields[2] = base36(u64::from(r.sold));
        }
        while fields.last().is_some_and(String::is_empty) {
            fields.pop();
        }
        out.push_str(&fields.join(","));
        out.push(';');
        prev_low = low;
        prev_supply = r.supply;
    }
    out
}

/// The addon's `PriceHistory.lua` at Unix time `now`. Loaded by Better AH like any addon
/// file, so it uses the addon's namespace and creates no globals.
pub fn lua_data(stats: &Stats, now: i64, market: &str) -> String {
    let hour0 = hour_of(now).saturating_sub(HOURS - 1);
    let day0 = oslo_day(now) - i64::from(DAYS) + 1;
    let mut out = String::new();
    let _ = writeln!(
        out,
        "-- Generated by better-ah-companion (spec #331). Do not edit."
    );
    let _ = writeln!(
        out,
        "-- items[id] = {{ daily, hourly }}: compact strings of base-36 numbers, format in"
    );
    let _ = writeln!(
        out,
        "-- companion/core/src/history.rs. Daily from Oslo day day0 (days since 1970-01-01),"
    );
    let _ = writeln!(out, "-- hourly from hour0 (hours since 1970-01-01 UTC).");
    let _ = writeln!(out, "local _, ns = ...");
    let _ = writeln!(out, "ns.PriceHistoryData = {{");
    let _ = writeln!(out, "  version = {VERSION},");
    let _ = writeln!(out, "  generated = {now},");
    let _ = writeln!(out, "  market = {},", lua_string(market));
    let _ = writeln!(out, "  day0 = {day0},");
    let _ = writeln!(out, "  days = {DAYS},");
    let _ = writeln!(out, "  hour0 = {hour0},");
    let _ = writeln!(out, "  hours = {HOURS},");
    let _ = writeln!(out, "  items = {{");
    // Only hours we collected ourselves: backfilled rows (#372) have prices but no sales, and
    // the addon would read their days as days without sales.
    let since = stats.collecting_since.map_or(0, hour_of);
    for (item, rows) in &stats.items {
        let skip = rows.partition_point(|r| r.hour < since);
        let rows = &rows[skip..];
        let d = daily(rows, day0);
        let h = hourly(rows, hour0);
        if d.is_empty() && h.is_empty() {
            continue;
        }
        let _ = writeln!(out, "    [{item}] = {{ \"{d}\", \"{h}\" }},");
    }
    let _ = writeln!(out, "  }},");
    // Market value per item (#538, [`crate::value`]), from forever-ah's daily p10.
    let _ = writeln!(out, "  valuesAt = {now},");
    let _ = writeln!(out, "  values = {{");
    for (item, rows) in &stats.items {
        if let Some(v) = crate::value::market_value(rows, now) {
            let _ = writeln!(out, "    [{item}] = {},", v.min(MAX_PRICE));
        }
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

    fn row(hour: u32, min_price: u64, supply: u32, sold: u32) -> HourRow {
        HourRow {
            hour,
            sold,
            gold: u64::from(sold) * min_price,
            min_price,
            supply,
            p10: 0,
        }
    }

    /// 2026-11-16 00:00 UTC, a Monday (01:00 in Oslo, winter time).
    const MONDAY: i64 = 1_794_787_200;

    #[test]
    fn base36_matches_luas_tonumber() {
        assert_eq!(base36(0), "0");
        assert_eq!(base36(35), "z");
        assert_eq!(base36(36), "10");
        assert_eq!(base36(15_200), "bq8");
    }

    #[test]
    fn oslo_day_turns_at_oslo_midnight() {
        let utc_day = MONDAY / 86_400;
        assert_eq!(oslo_day(MONDAY - 3601), utc_day - 1); // 23:59:59 Sunday in Oslo
        assert_eq!(oslo_day(MONDAY - 3600), utc_day); // 00:00 Monday in Oslo
    }

    #[test]
    fn daily_takes_the_median_low_mean_supply_and_summed_sales() {
        let h = (MONDAY / 3600) as u32; // 01:00 Oslo on day d
        let d = oslo_day(MONDAY);
        let rows = [
            row(h, 100, 10, 0),
            row(h + 1, 300, 20, 2),
            row(h + 2, 200, 31, 1),
            row(h + 3, 0, 0, 4), // only sales booked: count for sales, not for price or supply
        ];
        let s = daily(&rows, d);
        assert_eq!(
            s,
            format!(
                "{},{},{};{}",
                base36(200),
                base36(20),
                base36(7),
                ";".repeat(29)
            )
        );
    }

    #[test]
    fn daily_leaves_days_without_rows_empty_and_an_item_without_any_blank() {
        let h = (MONDAY / 3600) as u32;
        let d = oslo_day(MONDAY);
        let s = daily(&[row(h + 48, 36, 1, 0)], d);
        assert_eq!(s, format!(";;10,1;{}", ";".repeat(27)));
        assert_eq!(daily(&[row(h, 36, 1, 0)], d + 1), "");
        assert_eq!(daily(&[], d), "");
    }

    #[test]
    fn daily_with_an_even_count_takes_the_lower_middle() {
        let h = (MONDAY / 3600) as u32;
        let s = daily(&[row(h, 10, 1, 0), row(h + 1, 20, 1, 0)], oslo_day(MONDAY));
        assert!(s.starts_with("a,1;"), "{s}");
    }

    #[test]
    fn hourly_repeats_unchanged_values_and_skips_missing_hours() {
        let h0 = 1000;
        let rows = [
            row(h0 - 1, 999, 9, 9), // before the window
            row(h0, 100, 5, 0),
            row(h0 + 1, 100, 5, 0),
            row(h0 + 2, 100, 4, 1),
            row(h0 + 5, 90, 4, 0),
            row(h0 + 6, 0, 0, 2),
            row(h0 + HOURS, 1, 1, 1), // after the window
        ];
        assert_eq!(hourly(&rows, h0), "2s,5;;,4,1;2~2i;0,0,2;");
    }

    #[test]
    fn prices_are_capped_so_lua_can_read_them() {
        let h = (MONDAY / 3600) as u32;
        let s = hourly(&[row(h, u64::MAX / 2, 1, 0)], h);
        assert_eq!(s, format!("{},1;", base36(MAX_PRICE)));
        assert!(
            daily(&[row(h, u64::MAX / 2, 1, 0)], oslo_day(MONDAY)).starts_with(&base36(MAX_PRICE))
        );
    }

    #[test]
    fn hourly_skips_before_the_first_row() {
        assert_eq!(hourly(&[row(1003, 36, 1, 0)], 1000), "3~10,1;");
        assert_eq!(hourly(&[], 1000), "");
    }

    #[test]
    fn lua_data_lists_items_with_rows_in_either_window() {
        let now = MONDAY + 40 * 86_400;
        let mut s = Stats::new();
        let h = hour_of(now);
        s.items.insert(2589, vec![row(h, 50, 3, 0)]);
        s.items.insert(2590, vec![row(h - 24 * 10, 50, 3, 0)]); // daily only
        s.items.insert(2591, vec![row(h - 24 * 40, 50, 3, 0)]); // too old for both
        let lua = lua_data(&s, now, "/Normal/Horde");
        assert!(lua.starts_with("-- Generated by better-ah-companion"));
        assert!(lua.contains("\nlocal _, ns = ...\nns.PriceHistoryData = {\n"));
        assert!(lua.ends_with("\n  },\n}\n"));
        assert!(lua.contains(&format!("  hour0 = {},\n", h - 167)));
        assert!(lua.contains("    [2589] = { \""));
        assert!(lua.contains("\", \"\" },\n"), "2590 has no hourly points");
        assert!(lua.contains("    [2590] = "));
        assert!(!lua.contains("[2591]"));
    }

    #[test]
    fn lua_data_leaves_out_backfilled_hours() {
        // #372: rows before collection started are backfilled prices without sales.
        let now = MONDAY + 40 * 86_400;
        let h = hour_of(now);
        let mut s = Stats::new();
        s.collecting_since = Some(i64::from(h - 24 * 3) * 3600 + 600);
        s.items.insert(
            2589,
            vec![row(h - 24 * 10, 50, 3, 0), row(h - 24 * 3, 60, 4, 2)],
        );
        s.items.insert(2590, vec![row(h - 24 * 10, 50, 3, 0)]); // backfilled only
        let lua = lua_data(&s, now, "/Normal/Horde");
        let line = lua.lines().find(|l| l.contains("[2589]")).unwrap();
        // One day with data: the collected one.
        assert_eq!(
            line.matches(&format!("{},", base36(60))).count(),
            2,
            "{line}"
        );
        assert!(!line.contains(&format!("{},", base36(50))), "{line}");
        assert!(!lua.contains("[2590]"));
    }
}
