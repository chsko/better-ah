//! Best days to sell from the whole market (#534).
//!
//! A study on 2026-12-15 found a weekday pattern across the market (weekends list cheaper) that no
//! single item has enough weeks of data to show on its own. So the weekday profile is pooled:
//! each item's daily lowest listed price, as a ratio to its centred 7-day mean (the trend
//! removed), averaged per local weekday, centred on the item's own average, then averaged over
//! items. Herbs get their own profile when it clearly differs.

use crate::stats::{HourRow, Stats};

/// Classic herb item IDs, for items the item endpoint gave no class for.
pub const HERBS: [u32; 31] = [
    765, 785, 2447, 2449, 2450, 2452, 2453, 3355, 3356, 3357, 3358, 3369, 3818, 3819, 3820, 3821,
    4625, 8153, 8831, 8836, 8838, 8839, 8845, 8846, 13463, 13464, 13465, 13466, 13467, 13468,
    19726,
];

/// Least hours listed in a local day for its median to count.
pub const MIN_HOURS: usize = 12;
/// Least days with a value in the 7 centred on a day for it to be compared with them.
pub const MIN_WINDOW: usize = 6;
/// Least compared days an item needs, every weekday among them.
pub const MIN_DAYS: usize = 14;
/// Least items for the whole market's profile, and for a group's.
pub const MIN_ITEMS: usize = 20;
pub const MIN_GROUP_ITEMS: usize = 10;
/// A group shows its own profile only when some weekday is this many percentage points away
/// from the market's.
pub const GROUP_APART: f64 = 2.0;

/// One weekday profile: percent above (or below) an item's average price, per local weekday,
/// Monday first, and how many items it pools.
#[derive(Clone, Debug, PartialEq)]
pub struct Profile {
    pub pct: [f64; 7],
    pub items: usize,
}

/// The market's profile and the herbs' when it differs, and the local days the data spans.
#[derive(Clone, Debug, PartialEq)]
pub struct Weekdays {
    pub all: Profile,
    pub herbs: Option<Profile>,
    pub days: u32,
}

/// Whether item is a herb: Trade Goods (7), Herb (9), or one of [`HERBS`].
pub fn is_herb(stats: &Stats, item: u32) -> bool {
    match stats.details.get(&item).and_then(Option::as_ref) {
        Some(d) if d.class == 7 && d.subclass == 9 => true,
        _ => HERBS.contains(&item),
    }
}

/// Local weekday (0 = Monday) of a local day count since 1970-01-01 (a Thursday).
fn weekday(day: i64) -> usize {
    usize::try_from((day + 3).rem_euclid(7)).unwrap_or(0)
}

fn median(mut v: Vec<u64>) -> f64 {
    v.sort_unstable();
    let n = v.len();
    if n % 2 == 1 {
        v[n / 2] as f64
    } else {
        (v[n / 2 - 1] + v[n / 2]) as f64 / 2.0
    }
}

/// An item's centred weekday profile (log ratios), or `None` with too little data.
pub fn item_profile(rows: &[HourRow], utc_offset: i32) -> Option<[f64; 7]> {
    let mut days: std::collections::BTreeMap<i64, Vec<u64>> = std::collections::BTreeMap::new();
    for r in rows.iter().filter(|r| r.min_price > 0) {
        let day = (i64::from(r.hour) + i64::from(utc_offset)).div_euclid(24);
        days.entry(day).or_default().push(r.min_price);
    }
    let daily: std::collections::BTreeMap<i64, f64> = days
        .into_iter()
        .filter(|(_, v)| v.len() >= MIN_HOURS)
        .map(|(d, v)| (d, median(v)))
        .collect();
    let mut sums = [0.0; 7];
    let mut counts = [0usize; 7];
    for (&d, &v) in &daily {
        let window: Vec<f64> = (d - 3..=d + 3)
            .filter_map(|j| daily.get(&j).copied())
            .collect();
        if window.len() < MIN_WINDOW {
            continue;
        }
        let mean = window.iter().sum::<f64>() / window.len() as f64;
        let w = weekday(d);
        sums[w] += (v / mean).ln();
        counts[w] += 1;
    }
    if counts.iter().sum::<usize>() < MIN_DAYS || counts.contains(&0) {
        return None;
    }
    let means: [f64; 7] = std::array::from_fn(|w| sums[w] / counts[w] as f64);
    let avg = means.iter().sum::<f64>() / 7.0;
    Some(means.map(|m| m - avg))
}

fn pool(profiles: &[[f64; 7]]) -> Profile {
    let n = profiles.len().max(1) as f64;
    Profile {
        pct: std::array::from_fn(|w| 100.0 * profiles.iter().map(|p| p[w]).sum::<f64>() / n),
        items: profiles.len(),
    }
}

/// The market's weekday profile from every item's rows, at `utc_offset` hours east of UTC, or
/// `None` with fewer than [`MIN_ITEMS`] items that have enough data.
pub fn weekdays(stats: &Stats, utc_offset: i32) -> Option<Weekdays> {
    let mut all = Vec::new();
    let mut herbs = Vec::new();
    let (mut first, mut last) = (u32::MAX, 0);
    for (&item, rows) in &stats.items {
        let Some(p) = item_profile(rows, utc_offset) else {
            continue;
        };
        if let (Some(a), Some(b)) = (rows.first(), rows.last()) {
            first = first.min(a.hour);
            last = last.max(b.hour);
        }
        all.push(p);
        if is_herb(stats, item) {
            herbs.push(p);
        }
    }
    if all.len() < MIN_ITEMS {
        return None;
    }
    let all = pool(&all);
    let herbs = (herbs.len() >= MIN_GROUP_ITEMS)
        .then(|| pool(&herbs))
        .filter(|h| {
            h.pct
                .iter()
                .zip(all.pct.iter())
                .any(|(a, b)| (a - b).abs() >= GROUP_APART)
        });
    Some(Weekdays {
        all,
        herbs,
        days: (last.saturating_sub(first) + 1).div_ceil(24),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Monday 2026-11-16 00:00 UTC, in hours.
    const MONDAY: u32 = 1_794_787_200 / 3600;

    /// Four weeks of rows, every hour listed at `price(weekday)` times a slow rising trend.
    fn item(price: impl Fn(usize) -> f64) -> Vec<HourRow> {
        (0..28 * 24)
            .map(|h| {
                let trend = 1.0 + f64::from(h) / (28.0 * 24.0);
                HourRow {
                    hour: MONDAY + h,
                    min_price: (10_000.0 * trend * price((h / 24) as usize % 7)) as u64,
                    ..HourRow::default()
                }
            })
            .collect()
    }

    fn weekend_cheap(d: usize) -> f64 {
        if d == 5 {
            0.97
        } else {
            1.0
        }
    }

    #[test]
    fn monday_is_weekday_zero() {
        assert_eq!(weekday(i64::from(MONDAY / 24)), 0);
    }

    #[test]
    fn an_item_profile_finds_its_cheap_day_through_the_trend() {
        let p = item_profile(&item(weekend_cheap), 0).unwrap();
        let low = (0..7).min_by(|&a, &b| p[a].total_cmp(&p[b])).unwrap();
        assert_eq!(low, 5, "Saturday");
        assert!((p.iter().sum::<f64>()).abs() < 1e-9, "centred");
        assert!(p[5] < -0.02);
    }

    #[test]
    fn too_few_days_give_no_profile() {
        let rows: Vec<HourRow> = item(weekend_cheap).into_iter().take(10 * 24).collect();
        assert!(item_profile(&rows, 0).is_none());
    }

    #[test]
    fn days_with_few_listed_hours_do_not_count() {
        let rows: Vec<HourRow> = item(weekend_cheap)
            .into_iter()
            .filter(|r| (r.hour - MONDAY) % 24 < 6)
            .collect();
        assert!(item_profile(&rows, 0).is_none());
    }

    #[test]
    fn the_market_pools_items_and_herbs_get_their_own_when_they_differ() {
        let mut stats = Stats::new();
        for i in 0..MIN_ITEMS as u32 {
            stats.items.insert(100_000 + i, item(weekend_cheap));
        }
        for &h in HERBS.iter().take(MIN_GROUP_ITEMS) {
            stats
                .items
                .insert(h, item(|d| if d == 2 { 1.08 } else { 1.0 }));
        }
        let w = weekdays(&stats, 0).unwrap();
        assert_eq!(w.all.items, MIN_ITEMS + MIN_GROUP_ITEMS);
        assert_eq!(w.days, 28);
        let herbs = w.herbs.unwrap();
        assert_eq!(herbs.items, MIN_GROUP_ITEMS);
        let best = (0..7)
            .max_by(|&a, &b| herbs.pct[a].total_cmp(&herbs.pct[b]))
            .unwrap();
        assert_eq!(best, 2, "Wednesday");
        assert!(w.all.pct[5] < 0.0);
    }

    #[test]
    fn herbs_like_the_market_get_no_profile_of_their_own() {
        let mut stats = Stats::new();
        for i in 0..MIN_ITEMS as u32 {
            stats.items.insert(100_000 + i, item(weekend_cheap));
        }
        for &h in HERBS.iter().take(MIN_GROUP_ITEMS) {
            stats.items.insert(h, item(weekend_cheap));
        }
        assert!(weekdays(&stats, 0).unwrap().herbs.is_none());
    }

    #[test]
    fn the_data_file_carries_the_profiles_in_tenths_of_a_percent() {
        let mut stats = Stats::new();
        for i in 0..MIN_ITEMS as u32 {
            stats.items.insert(100_000 + i, item(weekend_cheap));
        }
        for &h in HERBS.iter().take(MIN_GROUP_ITEMS) {
            stats
                .items
                .insert(h, item(|d| if d == 2 { 1.08 } else { 1.0 }));
        }
        let now = i64::from(MONDAY + 28 * 24) * 3600;
        let lua = crate::export::lua_data(&stats, now, "/Normal/Horde");
        let w = weekdays(&stats, crate::tz::oslo_offset(now)).unwrap();
        let sat = (w.all.pct[5] * 10.0).round() as i64;
        assert!(lua.contains("  weekdays = { days = "), "{lua}");
        assert!(lua.contains("items = 30, all = { "));
        let all = lua
            .lines()
            .find(|l| l.starts_with("  weekdays = "))
            .unwrap();
        assert!(all.contains(&format!(", {sat}, ")), "{all}");
        assert!(lua.contains("herbItems = {\n      765, 785,"), "{lua}");
        assert!(
            !crate::export::lua_data(&Stats::new(), now, "/Normal/Horde").contains("  weekdays = ")
        );
    }

    #[test]
    fn too_few_items_give_nothing() {
        let mut stats = Stats::new();
        stats.items.insert(1, item(weekend_cheap));
        assert!(weekdays(&stats, 0).is_none());
    }
}
