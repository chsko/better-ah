//! Backfilled lowest prices from forever-ah.com (#372).
//!
//! Our own collection started late, so the price side of the sell-time score has few weeks.
//! Forever AH keeps hourly price history of every house (lowest unit price and quantity, no
//! sales), from `/v1/houses/{key}/items/{id}/history?resolution=hour&from&to`. Its points fill
//! the hours before [`Stats::collecting_since`]: price and supply only, never sales, and never
//! an hour we collected ourselves. Rows older than 30 days are pruned like any other.

use serde_json::Value;

use crate::stats::{HourRow, Stats};
use crate::WINDOW_HOURS;

/// Unix seconds of an ISO 8601 UTC time such as `2026-11-14T12:19:03Z` or
/// `2026-12-04T23:33:07.497733Z`; `None` for anything else.
pub fn parse_utc(s: &str) -> Option<i64> {
    let b = s.as_bytes();
    if b.len() < 20 || b[4] != b'-' || b[7] != b'-' || b[10] != b'T' || b[13] != b':' {
        return None;
    }
    if b[16] != b':' || !s.ends_with('Z') {
        return None;
    }
    let num = |a: usize, z: usize| s.get(a..z)?.parse::<i64>().ok();
    let (y, m, d) = (num(0, 4)?, num(5, 7)?, num(8, 10)?);
    let (hh, mm, ss) = (num(11, 13)?, num(14, 16)?, num(17, 19)?);
    let rest = &s[19..s.len() - 1];
    if !(rest.is_empty()
        || (rest.starts_with('.')
            && rest[1..].bytes().all(|c| c.is_ascii_digit())
            && rest.len() > 1))
    {
        return None;
    }
    if !(1..=12).contains(&m) || !(1..=31).contains(&d) || hh > 23 || mm > 59 || ss > 60 {
        return None;
    }
    // Days from civil (Howard Hinnant's algorithm).
    let y = if m <= 2 { y - 1 } else { y };
    let era = y.div_euclid(400);
    let yoe = y - era * 400;
    let mp = (m + 9) % 12;
    let doy = (153 * mp + 2) / 5 + d - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    let days = era * 146_097 + doe - 719_468;
    Some(days * 86_400 + hh * 3600 + mm * 60 + ss)
}

/// The ISO 8601 UTC form of Unix seconds `t` (whole seconds), for the API's `from` and `to`.
pub fn format_utc(t: i64) -> String {
    let days = t.div_euclid(86_400);
    let secs = t.rem_euclid(86_400);
    // Civil from days (Howard Hinnant's algorithm).
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = yoe + era * 400 + i64::from(m <= 2);
    format!(
        "{y:04}-{m:02}-{d:02}T{:02}:{:02}:{:02}Z",
        secs / 3600,
        secs / 60 % 60,
        secs % 60
    )
}

/// Hourly rows from a history response (`{"points": [{"ts", "min_unit", "quantity"}, ...]}`):
/// one per UTC hour, the lowest `min_unit` of the hour and the last point's `quantity`.
/// Points without a usable time or a positive price are skipped. Sorted by hour.
pub fn rows_from_history(body: &Value) -> Vec<HourRow> {
    let mut rows: Vec<HourRow> = Vec::new();
    let Some(points) = body.get("points").and_then(Value::as_array) else {
        return rows;
    };
    let mut parsed: Vec<(i64, u64, u32)> = points
        .iter()
        .filter_map(|p| {
            let t = parse_utc(p.get("ts")?.as_str()?)?;
            let price = p.get("min_unit")?.as_u64().filter(|&v| v > 0)?;
            let qty = p
                .get("quantity")
                .and_then(Value::as_u64)
                .map_or(0, |q| u32::try_from(q).unwrap_or(u32::MAX));
            Some((t, price, qty))
        })
        .collect();
    parsed.sort_by_key(|p| p.0);
    for (t, price, qty) in parsed {
        let Ok(hour) = u32::try_from(t.div_euclid(3600)) else {
            continue;
        };
        match rows.last_mut() {
            Some(r) if r.hour == hour => {
                r.min_price = r.min_price.min(price);
                r.supply = qty;
            }
            _ => rows.push(HourRow {
                hour,
                sold: 0,
                gold: 0,
                min_price: price,
                supply: qty,
                p10: 0,
            }),
        }
    }
    rows
}

/// The hours `[from, to)` (Unix seconds, whole hours) still worth backfilling at `now`: from the
/// start of the 30-day window to the hour our collection started. `None` when there are none.
pub fn span(stats: &Stats, now: i64) -> Option<(i64, i64)> {
    let since = stats.collecting_since?;
    let to = since.div_euclid(3600) * 3600;
    let from = (now.div_euclid(3600) - i64::from(WINDOW_HOURS) + 1) * 3600;
    (from < to).then_some((from, to))
}

impl Stats {
    /// Adds backfilled `rows` (from [`rows_from_history`]) to `item`: only hours before our
    /// collection started, inside the 30-day window ending at `now`, and without a row of
    /// their own. Sales stay 0. Returns how many rows were added.
    pub fn backfill(&mut self, item: u32, rows: &[HourRow], now: i64) -> usize {
        let Some((from, to)) = span(self, now) else {
            return 0;
        };
        let (from, to) = ((from / 3600) as u32, (to / 3600) as u32);
        let mut added = 0;
        let list = self.items.entry(item).or_default();
        for r in rows.iter().filter(|r| r.hour >= from && r.hour < to) {
            if let Err(i) = list.binary_search_by_key(&r.hour, |x| x.hour) {
                list.insert(
                    i,
                    HourRow {
                        sold: 0,
                        gold: 0,
                        ..*r
                    },
                );
                added += 1;
            }
        }
        if list.is_empty() {
            self.items.remove(&item);
        }
        added
    }

    /// Items still to backfill, most sold first (ties by item ID), or nothing once the
    /// backfill is finished.
    pub fn backfill_todo(&self) -> Vec<u32> {
        if self.backfill_finished {
            return Vec::new();
        }
        let mut todo: Vec<(u64, u32)> = self
            .items
            .iter()
            .filter(|(i, _)| !self.backfilled.contains(i))
            .map(|(&i, rows)| (rows.iter().map(|r| u64::from(r.sold)).sum(), i))
            .collect();
        todo.sort_by(|a, b| b.0.cmp(&a.0).then(a.1.cmp(&b.1)));
        todo.into_iter().map(|(_, i)| i).collect()
    }

    /// Records that `item` is backfilled.
    pub fn mark_backfilled(&mut self, item: u32) {
        self.backfilled.insert(item);
    }

    /// Ends the backfill once every item is done (or nothing is left to fill), so later runs
    /// skip it and the list of done items is dropped.
    pub fn finish_backfill_if_done(&mut self, now: i64) -> bool {
        if !self.backfill_finished
            && (span(self, now).is_none() || self.items.keys().all(|i| self.backfilled.contains(i)))
        {
            self.backfill_finished = true;
            self.backfilled.clear();
        }
        self.backfill_finished
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn parses_and_formats_utc() {
        let t = parse_utc("2026-11-14T12:19:03Z").unwrap();
        assert_eq!(format_utc(t), "2026-11-14T12:19:03Z");
        assert_eq!(parse_utc("1970-01-01T00:00:00Z"), Some(0));
        assert_eq!(
            parse_utc("2026-12-04T23:33:07.497733Z"),
            Some(parse_utc("2026-12-04T23:33:07Z").unwrap())
        );
        assert_eq!(
            parse_utc("2024-02-29T00:00:00Z").map(format_utc).as_deref(),
            Some("2024-02-29T00:00:00Z")
        );
        assert_eq!(parse_utc("2026-11-14 12:19:03Z"), None);
        assert_eq!(parse_utc("2026-11-14T12:19:03+01:00"), None);
        assert_eq!(parse_utc("2026-13-14T12:19:03Z"), None);
        assert_eq!(parse_utc("2026-11-14T12:19:03.Z"), None);
        assert_eq!(parse_utc(""), None);
    }

    #[test]
    fn history_points_become_hourly_rows() {
        let body = json!({ "points": [
            { "ts": "2026-11-14T13:19:03Z", "min_unit": 7597, "quantity": 371 },
            { "ts": "2026-11-14T12:19:03Z", "min_unit": 8588, "quantity": 259 },
            { "ts": "2026-11-14T12:49:00Z", "min_unit": 8000, "quantity": 300 },
            { "ts": "2026-11-14T14:19:03Z", "min_unit": 0, "quantity": 1 },
            { "ts": "bad", "min_unit": 5, "quantity": 1 },
        ]});
        let rows = rows_from_history(&body);
        let h = (parse_utc("2026-11-14T12:00:00Z").unwrap() / 3600) as u32;
        assert_eq!(rows.len(), 2);
        assert_eq!(
            (rows[0].hour, rows[0].min_price, rows[0].supply),
            (h, 8000, 300)
        );
        assert_eq!(
            (rows[1].hour, rows[1].min_price, rows[1].supply),
            (h + 1, 7597, 371)
        );
        assert!(rows.iter().all(|r| r.sold == 0 && r.gold == 0));
        assert!(rows_from_history(&json!({})).is_empty());
    }

    fn row(hour: u32, sold: u32, min_price: u64) -> HourRow {
        HourRow {
            hour,
            sold,
            gold: u64::from(sold) * min_price,
            min_price,
            supply: 1,
            p10: 0,
        }
    }

    #[test]
    fn backfill_fills_only_hours_before_collection_inside_the_window() {
        let now_h: u32 = 500_000;
        let now = i64::from(now_h) * 3600 + 120;
        let since_h = now_h - 100;
        let mut s = Stats::new();
        s.collecting_since = Some(i64::from(since_h) * 3600 + 1200);
        s.items.insert(7, vec![row(since_h, 2, 50)]);
        let oldest = now_h - WINDOW_HOURS + 1;
        let fill = vec![
            row(oldest - 1, 9, 10), // older than 30 days
            row(oldest, 9, 11),
            row(since_h - 1, 9, 12),
            row(since_h, 9, 13), // ours
            row(since_h + 1, 9, 14),
        ];
        assert_eq!(s.backfill(7, &fill, now), 2);
        let rows = &s.items[&7];
        assert_eq!(
            rows.iter().map(|r| r.hour).collect::<Vec<_>>(),
            vec![oldest, since_h - 1, since_h]
        );
        assert_eq!((rows[0].sold, rows[0].gold, rows[0].min_price), (0, 0, 11));
        assert_eq!(rows[2].min_price, 50);
        // Applying it again adds nothing.
        assert_eq!(s.backfill(7, &fill, now), 0);
        // An item with nothing in the span gets no empty entry.
        assert_eq!(s.backfill(8, &[row(since_h + 5, 0, 1)], now), 0);
        assert!(!s.items.contains_key(&8));
    }

    #[test]
    fn backfill_todo_goes_most_sold_first_and_finishes() {
        let now_h: u32 = 500_000;
        let now = i64::from(now_h) * 3600;
        let mut s = Stats::new();
        s.collecting_since = Some(i64::from(now_h - 10) * 3600);
        s.items.insert(1, vec![row(now_h - 5, 1, 10)]);
        s.items.insert(2, vec![row(now_h - 5, 5, 10)]);
        s.items.insert(3, vec![row(now_h - 5, 1, 10)]);
        assert_eq!(s.backfill_todo(), vec![2, 1, 3]);
        s.mark_backfilled(2);
        s.mark_backfilled(1);
        assert!(!s.finish_backfill_if_done(now));
        assert_eq!(s.backfill_todo(), vec![3]);
        s.mark_backfilled(3);
        assert!(s.finish_backfill_if_done(now));
        assert!(s.backfilled.is_empty());
        assert!(s.backfill_todo().is_empty());
    }

    #[test]
    fn nothing_to_backfill_once_collection_covers_the_window() {
        let now_h: u32 = 500_000;
        let mut s = Stats::new();
        s.collecting_since = Some(i64::from(now_h - WINDOW_HOURS - 5) * 3600);
        assert_eq!(span(&s, i64::from(now_h) * 3600), None);
        s.items.insert(1, vec![row(now_h - 5, 1, 10)]);
        assert!(s.finish_backfill_if_done(i64::from(now_h) * 3600));
        let mut fresh = Stats::new();
        assert_eq!(span(&fresh, 0), None);
        assert!(fresh.finish_backfill_if_done(0));
    }
}
