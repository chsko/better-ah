//! Market value from forever-ah.com's prices (#538, spec #536).
//!
//! Christian picked (2026-12-16): our own **weighted median** of each day's 10th-percentile
//! price over the last 14 Oslo days, newer days weighing more. A median, not forever-ah's
//! weighted mean, so one bad day (Roasted Boar Meat's lone 39g listing on 10 Dec) can't move it.

use crate::history::oslo_day;
use crate::stats::HourRow;

/// Days the value looks back over, today included.
pub const DAYS: i64 = 14;
/// Days with a p10 needed for a value.
pub const MIN_DAYS: usize = 3;

/// The median of `v` (the lower middle one for an even count); `v` must not be empty.
fn median(v: &mut [u64]) -> u64 {
    v.sort_unstable();
    v[(v.len() - 1) / 2]
}

/// The item's market value at `now` from its hourly rows: per Oslo day of the last [`DAYS`],
/// the median of the hours' p10, then the weighted median of those days with weight
/// `DAYS - age` (today 14, 13 days ago 1). `None` with fewer than [`MIN_DAYS`] days.
pub fn market_value(rows: &[HourRow], now: i64) -> Option<u64> {
    let today = oslo_day(now);
    let mut days: Vec<(i64, Vec<u64>)> = Vec::new();
    for r in rows.iter().filter(|r| r.p10 > 0) {
        let day = oslo_day(i64::from(r.hour) * 3600);
        let age = today - day;
        if !(0..DAYS).contains(&age) {
            continue;
        }
        match days.iter_mut().find(|(d, _)| *d == day) {
            Some((_, v)) => v.push(r.p10),
            None => days.push((day, vec![r.p10])),
        }
    }
    if days.len() < MIN_DAYS {
        return None;
    }
    let mut points: Vec<(u64, i64)> = days
        .into_iter()
        .map(|(day, mut v)| (median(&mut v), DAYS - (today - day)))
        .collect();
    points.sort_unstable();
    let total: i64 = points.iter().map(|p| p.1).sum();
    let mut acc = 0;
    for (value, w) in &points {
        acc += w;
        if acc * 2 >= total {
            return Some(*value);
        }
    }
    points.last().map(|p| p.0)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// 2026-12-16 12:00 UTC.
    const NOW: i64 = 1_797_422_400;

    fn row(days_ago: i64, hour: i64, p10: u64) -> HourRow {
        HourRow {
            hour: ((NOW - days_ago * 86_400) / 3600 - 12 + hour) as u32,
            p10,
            min_price: p10,
            supply: 5,
            ..HourRow::default()
        }
    }

    #[test]
    fn one_bad_day_does_not_move_the_value() {
        // Roasted Boar Meat: about 1s every day, but yesterday only a 39g listing all day. A
        // weighted mean of the days (forever-ah's market value) would be about 4g80s.
        let rows: Vec<HourRow> = (0..14)
            .flat_map(|d| {
                (0..3).map(move |h| row(d, h * 4, if d == 1 { 390_000 } else { 95 + h as u64 * 5 }))
            })
            .collect();
        assert_eq!(market_value(&rows, NOW), Some(100));
    }

    #[test]
    fn newer_days_weigh_more() {
        // Old days at 100, the last 5 days at 200: weights 10..14 sum 60 of 105.
        let rows: Vec<HourRow> = (0..14)
            .map(|d| row(d, 0, if d < 5 { 200 } else { 100 }))
            .collect();
        assert_eq!(market_value(&rows, NOW), Some(200));
    }

    #[test]
    fn needs_three_days_and_ignores_old_and_unknown_p10() {
        // 20 days old, no p10, and a future hour don't count.
        let mut rows = vec![
            row(0, 0, 100),
            row(1, 0, 100),
            row(20, 0, 5),
            row(2, 0, 0),
            row(-2, 0, 7),
        ];
        assert_eq!(market_value(&rows, NOW), None);
        rows.push(row(3, 0, 300));
        assert_eq!(market_value(&rows, NOW), Some(100));
    }
}
