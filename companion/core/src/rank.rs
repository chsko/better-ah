//! Weekday-hour scores, the best window and the "post now or wait" hints (spec #215).
//!
//! Everything here is in UTC weekday-hours: index 0 is Monday 00:00-01:00 UTC and 167
//! is Sunday 23:00-24:00 UTC. Displays convert to local time.

use crate::stats::HourRow;
use crate::WINDOW_HOURS;

pub const WEEK_HOURS: usize = 168;
/// Length of the best window, in hours.
pub const WINDOW_LEN: usize = 3;
/// An item gets hints only with at least this many estimated sales...
pub const MIN_SALES: u64 = 10;
/// ...over at least this many days of collected data.
pub const MIN_DAYS: u32 = 7;
/// How much price counts against sales rate in an hour's score (#263): 70% price, 30% sales.
pub const PRICE_WEIGHT: f64 = 0.7;
/// An hour's relative price in the score is pulled toward 1 (an ordinary hour) as if it had this
/// many more samples at 1, so a thin hour can't stand out on its own.
pub const PRICE_PRIOR_HOURS: f64 = 1.0;
/// A weekday-hour stands on its own only with this many weeks of samples (#372); with fewer,
/// it takes the figures of its hour of day over every day.
pub const MIN_WEEKS: usize = 3;
/// An hour's price is compared with the median lowest price of the hours this far either side.
pub const DAY_HALF: usize = 12;
/// In the score, an hour's sales count up to this many times the item's typical selling hour
/// (median of the hours with sales), so one burst can't carry an hour (#372).
pub const SALES_CAP: f64 = 3.0;
/// A buy window counts only when its prices are at most this share of the week's typical price
/// (#469): flat-priced items have no time to buy.
pub const BUY_MARGIN: f64 = 0.97;
/// A best day must beat the runner-up by this share, else no day stands out (#469).
pub const CLEAR_DAY: f64 = 0.01;

/// The weekday-hour (0 = Monday 00 UTC) of an hour counted from the Unix epoch.
/// 1970-01-01 was a Thursday, so day 0 is weekday 3.
pub fn week_hour(hour: u32) -> usize {
    let day = (hour / 24 + 3) % 7;
    (day * 24 + hour % 24) as usize
}

/// One weekday-hour of one item, averaged over the weeks collected.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Cell {
    /// Average estimated units sold in this hour of the week.
    pub sales: f64,
    /// Median of the hourly average sale price (copper per unit) in this hour of the week,
    /// or the item's overall median when it never sold in this hour.
    pub price: u64,
    /// How good this hour is to sell in, leaning toward price (#263, #372):
    /// `(relative lowest price)^0.7 × (sales / item average)^0.3`, see [`rank_local`]. 1.0 is
    /// an average hour; an hour without expected sales scores 0, however high its price.
    pub score: f64,
    /// Average lowest listed unit price (copper) in the hours it was listed, 0 if never listed.
    pub min_price: u64,
    /// Average units listed in the hours it was listed.
    pub supply: f64,
    /// The price side of [`Cell::score`]: relative lowest price, damped toward 1 (#374).
    pub rel_price: f64,
    /// The sales side of [`Cell::score`]: capped sales over the item's average hour (#374).
    pub rel_sales: f64,
}

/// How now compares with the best window.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Rating {
    /// Now is inside the best window.
    Best,
    Good,
    Average,
    Slow,
}

/// Which duration to post with, or wait.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Advice {
    /// Post now for this many hours (2, 8 or 24): the shortest that is still up when the
    /// best window starts.
    Post(u8),
    /// The best window starts more than 24 hours from now.
    Wait,
}

/// The hint for posting at one weekday-hour.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Hint {
    pub rating: Rating,
    /// How much better the best window is than the next 3 hours, in percent; `None` when the
    /// next 3 hours have no expected sales at all.
    pub better_by: Option<u32>,
    /// The best window against the next 3 hours split into its two sides (#374), each as a
    /// percentage of now (100 = the same): the average relative price and the expected
    /// sales. `None` when the next 3 hours have no expected sales.
    pub split: Option<Split>,
    pub advice: Advice,
}

/// See [`Hint::split`].
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Split {
    /// Best window's price as a percentage of now's, 1-9999.
    pub price: u32,
    /// Best window's expected sales as a percentage of now's, 1-9999.
    pub sales: u32,
}

/// An item's 168 cells, best window and hints.
#[derive(Clone, Debug, PartialEq)]
pub struct Ranked {
    pub cells: Vec<Cell>,
    /// Units estimated sold in the whole data window (every hour of up to 30 days).
    pub sold: u64,
    /// The item's median sale price (copper per unit), which [`Cell::score`] compares with.
    pub median_price: u64,
    /// Weekday-hour the best window starts at.
    pub best_start: usize,
    /// The best window of each local day, Monday first: the UTC weekday-hour it starts at,
    /// or `None` when nothing sold that day. Each window lies wholly inside its local day.
    pub day_best: [Option<usize>; 7],
    /// 168 hints, one per weekday-hour, or `None` when there is too little data.
    pub hints: Option<Vec<Hint>>,
    /// The local weekday (0 = Monday) whose hours score best on average to sell in (#469),
    /// `None` without hints.
    pub sell_day: Option<usize>,
    /// Where buying is cheapest (#469), or `None` with too little price data.
    pub buy: Option<Buy>,
}

/// When an item is cheapest to buy (#469): from the hourly lowest listed price only, so items
/// that rarely sell get it too.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Buy {
    /// Weekday-hour (UTC) the cheapest 3 hours of the week start at.
    pub start: usize,
    /// The local weekday (0 = Monday) whose hours are cheapest, or `None` when no day stands out.
    pub day: Option<usize>,
    /// The usual lowest listed unit price in those 3 hours, at the latest week's price level.
    pub low: u64,
}

impl Ranked {
    /// The 3 hours starting at weekday-hour `start`, wrapping from Sunday into Monday.
    fn window_cells(&self, start: usize) -> impl Iterator<Item = &Cell> {
        (0..WINDOW_LEN).map(move |i| &self.cells[(start + i) % WEEK_HOURS])
    }

    /// The lowest listed unit price (copper) in the window starting at `start` (#380): the
    /// average of its hours' [`Cell::min_price`], over the hours it was listed in; 0 when it
    /// was never listed then. This is what a post there undercuts, unlike [`Cell::price`],
    /// which is estimated from listings that vanished, cancelled ones included.
    pub fn window_low(&self, start: usize) -> u64 {
        let listed: Vec<u64> = self
            .window_cells(start)
            .map(|c| c.min_price)
            .filter(|&p| p > 0)
            .collect();
        if listed.is_empty() {
            return 0;
        }
        listed.iter().sum::<u64>() / listed.len() as u64
    }
}

fn median(mut v: Vec<u64>) -> Option<u64> {
    if v.is_empty() {
        return None;
    }
    v.sort_unstable();
    let n = v.len();
    Some(if n % 2 == 1 {
        v[n / 2]
    } else {
        (v[n / 2 - 1] + v[n / 2]) / 2
    })
}

/// How often each weekday-hour occurs in the collected hours `[first, now]`, capped to
/// the 30-day window.
fn occurrences(first_hour: u32, now_hour: u32) -> [u32; WEEK_HOURS] {
    let mut n = [0u32; WEEK_HOURS];
    let start = first_hour.max(now_hour.saturating_sub(WINDOW_HOURS - 1));
    for h in start..=now_hour {
        n[week_hour(h)] += 1;
    }
    n
}

fn median_f(mut v: Vec<f64>) -> Option<f64> {
    if v.is_empty() {
        return None;
    }
    v.sort_by(f64::total_cmp);
    let n = v.len();
    Some(if n % 2 == 1 {
        v[n / 2]
    } else {
        (v[n / 2 - 1] + v[n / 2]) / 2.0
    })
}

fn mean(v: &[f64]) -> f64 {
    if v.is_empty() {
        0.0
    } else {
        v.iter().sum::<f64>() / v.len() as f64
    }
}

/// Ranks one item's rows with local days equal to UTC days. See [`rank_local`].
pub fn rank(rows: &[HourRow], first_hour: u32, now_hour: u32) -> Ranked {
    rank_local(rows, first_hour, now_hour, 0)
}

/// Ranks one item's rows. `first_hour` is the hour our own collection started (Unix hours):
/// sales count from then. Rows before it (backfilled lowest prices, #372) only count toward
/// the price side. `now_hour` is the current hour and `utc_offset` local time minus UTC in
/// hours, which sets where each local day of [`Ranked::day_best`] begins.
///
/// An hour's score (#263, #372) is `(relative price)^0.7 × (sales / item average)^0.3`:
///
/// * relative price: each hour's lowest listed price over the median lowest price of the
///   24 hours centred on it, so trends and one-off spikes don't count. Per weekday-hour the
///   median across weeks, or with fewer than [`MIN_WEEKS`] samples the median over that hour
///   of day on every day; pulled toward 1 by [`PRICE_PRIOR_HOURS`].
/// * sales: each hour's sales capped at [`SALES_CAP`] times the item's typical selling hour,
///   then per weekday-hour the mean across weeks or, until collection has covered every
///   weekday-hour [`MIN_WEEKS`] times, the mean over that hour of day on every day.
pub fn rank_local(rows: &[HourRow], first_hour: u32, now_hour: u32, utc_offset: i32) -> Ranked {
    let occ = occurrences(first_hour, now_hour);
    let window_start = now_hour.saturating_sub(WINDOW_HOURS - 1);
    // Sales count only from our own collection; prices from every row in the window.
    let oldest = first_hour.max(window_start);
    let all: Vec<HourRow> = rows
        .iter()
        .filter(|r| r.hour >= window_start && r.hour <= now_hour)
        .copied()
        .collect();
    let rows: Vec<HourRow> = all.iter().filter(|r| r.hour >= oldest).copied().collect();
    let mut sold = [0u64; WEEK_HOURS];
    let mut prices: Vec<Vec<u64>> = vec![Vec::new(); WEEK_HOURS];
    let mut all_prices = Vec::new();
    let mut min_sum = [0u64; WEEK_HOURS];
    let mut supply_sum = [0u64; WEEK_HOURS];
    let mut listed = [0u32; WEEK_HOURS];
    let mut total = 0u64;
    for r in &rows {
        let w = week_hour(r.hour);
        if r.sold > 0 {
            let p = r.gold / u64::from(r.sold);
            sold[w] += u64::from(r.sold);
            prices[w].push(p);
            all_prices.push(p);
            total += u64::from(r.sold);
        }
        if r.min_price > 0 {
            min_sum[w] = min_sum[w].saturating_add(r.min_price);
            supply_sum[w] += u64::from(r.supply);
            listed[w] += 1;
        }
    }
    let overall = median(all_prices).unwrap_or(0);
    let mut cells: Vec<Cell> = (0..WEEK_HOURS)
        .map(|w| {
            let sales = if occ[w] > 0 {
                sold[w] as f64 / f64::from(occ[w])
            } else {
                0.0
            };
            let price = median(prices[w].clone()).unwrap_or(overall);
            Cell {
                sales,
                price,
                score: 0.0,
                min_price: if listed[w] > 0 {
                    min_sum[w] / u64::from(listed[w])
                } else {
                    0
                },
                supply: if listed[w] > 0 {
                    supply_sum[w] as f64 / f64::from(listed[w])
                } else {
                    0.0
                },
                rel_price: 1.0,
                rel_sales: 0.0,
            }
        })
        .collect();

    // Relative lowest price of every listed hour in the window.
    let span = (now_hour - window_start + 1) as usize;
    let mut low: Vec<u64> = vec![0; span];
    for r in &all {
        low[(r.hour - window_start) as usize] = r.min_price;
    }
    let mut rel: Vec<Vec<f64>> = vec![Vec::new(); WEEK_HOURS];
    let mut rel_by_hour: Vec<Vec<f64>> = vec![Vec::new(); 24];
    for (i, &p) in low.iter().enumerate() {
        if p == 0 {
            continue;
        }
        let around: Vec<u64> = low[i.saturating_sub(DAY_HALF)..(i + DAY_HALF + 1).min(span)]
            .iter()
            .copied()
            .filter(|&q| q > 0)
            .collect();
        let Some(reference) = median(around).filter(|&m| m > 0) else {
            continue;
        };
        let x = p as f64 / reference as f64;
        let h = window_start + i as u32;
        rel[week_hour(h)].push(x);
        rel_by_hour[(h % 24) as usize].push(x);
    }

    // Sales of every collected hour, pooled per weekday-hour and per hour of day.
    let mut sold_at: Vec<Vec<f64>> = vec![Vec::new(); WEEK_HOURS];
    let mut sold_by_hour: Vec<Vec<f64>> = vec![Vec::new(); 24];
    {
        let mut per_hour = vec![0u64; (now_hour.saturating_sub(oldest) + 1) as usize];
        for r in &rows {
            per_hour[(r.hour - oldest) as usize] += u64::from(r.sold);
        }
        let typical = median(per_hour.iter().copied().filter(|&n| n > 0).collect()).unwrap_or(0);
        let cap = SALES_CAP * typical as f64;
        for (i, &n) in per_hour.iter().enumerate() {
            let h = oldest + i as u32;
            let n = (n as f64).min(cap);
            sold_at[week_hour(h)].push(n);
            sold_by_hour[(h % 24) as usize].push(n);
        }
    }
    let weekly_sales = occ.iter().all(|&n| n as usize >= MIN_WEEKS);
    let score_sales: Vec<f64> = (0..WEEK_HOURS)
        .map(|w| {
            if weekly_sales {
                mean(&sold_at[w])
            } else {
                mean(&sold_by_hour[w % 24])
            }
        })
        .collect();
    // The item's average hour, over all 168 weekday-hours.
    let mean_sales = score_sales.iter().sum::<f64>() / WEEK_HOURS as f64;
    for (w, c) in cells.iter_mut().enumerate() {
        let (samples, price) = if rel[w].len() >= MIN_WEEKS {
            (rel[w].len(), median_f(rel[w].clone()))
        } else {
            let pooled = &rel_by_hour[w % 24];
            (pooled.len(), median_f(pooled.clone()))
        };
        let n = samples as f64;
        let damped = (n * price.unwrap_or(1.0) + PRICE_PRIOR_HOURS) / (n + PRICE_PRIOR_HOURS);
        c.score = score(score_sales[w], damped, mean_sales);
        c.rel_price = damped;
        c.rel_sales = if mean_sales > 0.0 {
            score_sales[w] / mean_sales
        } else {
            0.0
        };
    }
    let window = |start: usize| -> f64 {
        (0..WINDOW_LEN)
            .map(|i| cells[(start + i) % WEEK_HOURS].score)
            .sum()
    };
    // Highest window wins. Among equal windows, the one whose first hour scores most wins,
    // so a lone peak starts its window instead of ending it; then the earliest in the week.
    let key = |s: usize| (window(s), cells[s].score);
    let best_start = (0..WEEK_HOURS).fold(0, |best, s| if key(s) > key(best) { s } else { best });
    let best = window(best_start);
    let day_best: [Option<usize>; 7] = std::array::from_fn(|d| {
        // Window starts 00:00-21:00 local, so the window ends by midnight.
        let to_utc = |local: usize| {
            (local as i64 - i64::from(utc_offset)).rem_euclid(WEEK_HOURS as i64) as usize
        };
        let first = to_utc(d * 24);
        let pick = (1..=24 - WINDOW_LEN)
            .map(|i| to_utc(d * 24 + i))
            .fold(first, |b, s| if key(s) > key(b) { s } else { b });
        (window(pick) > 0.0).then_some(pick)
    });

    // Days this item has been seen since our collection started, so an item new to the
    // auction house waits too.
    let seen_from = rows.first().map_or(now_hour, |r| r.hour);
    let days = now_hour.saturating_sub(seen_from) / 24;
    let enough = total >= MIN_SALES && days >= MIN_DAYS && best > 0.0;
    // The two sides of a window (#374): average relative price and summed relative sales.
    let sides = |start: usize| -> (f64, f64) {
        let c = |i: usize| &cells[(start + i) % WEEK_HOURS];
        let price = (0..WINDOW_LEN).map(|i| c(i).rel_price).sum::<f64>() / WINDOW_LEN as f64;
        (price, (0..WINDOW_LEN).map(|i| c(i).rel_sales).sum())
    };
    let best_sides = sides(best_start);
    let hints: Option<Vec<Hint>> = enough.then(|| {
        (0..WEEK_HOURS)
            .map(|n| hint(n, best_start, best, window(n), best_sides, sides(n)))
            .collect()
    });
    // Best day to sell (#469): the local day with the highest average score, once sales are
    // counted per weekday (pooled by hour of day every day would score alike) and only when
    // it clearly beats the runner-up.
    let sell_day = (hints.is_some() && weekly_sales)
        .then(|| {
            clear_best(
                |d| {
                    Some(
                        local_day(utc_offset, d)
                            .map(|w| cells[w].score)
                            .sum::<f64>()
                            / 24.0,
                    )
                },
                true,
            )
        })
        .flatten();
    let buy = buy_side(&low, window_start, utc_offset);
    Ranked {
        cells,
        sold: total,
        median_price: overall,
        best_start,
        day_best,
        hints,
        sell_day,
        buy,
    }
}

/// The 24 UTC weekday-hours of local day `d` (0 = Monday) at `utc_offset` hours east of UTC.
fn local_day(utc_offset: i32, d: usize) -> impl Iterator<Item = usize> {
    (0..24).map(move |i| {
        (d as i64 * 24 + i - i64::from(utc_offset)).rem_euclid(WEEK_HOURS as i64) as usize
    })
}

/// The day 0-6 whose value is highest (`highest`) or lowest, or `None` when no day has a value
/// or the runner-up is within [`CLEAR_DAY`] of it (no day stands out).
fn clear_best(value: impl Fn(usize) -> Option<f64>, highest: bool) -> Option<usize> {
    let mut days: Vec<(usize, f64)> = (0..7).filter_map(|d| value(d).map(|v| (d, v))).collect();
    days.sort_by(|a, b| {
        let o = a.1.total_cmp(&b.1);
        if highest { o.reverse() } else { o }.then(a.0.cmp(&b.0))
    });
    let (&(day, best), second) = (days.first()?, days.get(1));
    let clear = second.is_none_or(|&(_, v)| {
        if highest {
            v < best * (1.0 - CLEAR_DAY)
        } else {
            v > best * (1.0 + CLEAR_DAY)
        }
    });
    clear.then_some(day)
}

/// When it is cheapest to buy (#469), from `low`: the lowest listed price of every hour from
/// `window_start` (0 = not listed), backfilled hours included. Each listed hour's price is
/// taken relative to the median of the 7 days centred on its day, which removes the trend but
/// keeps weekday differences; per weekday-hour the median of those, once it has [`MIN_WEEKS`]
/// samples. The cheapest 3 hours with samples must be at least [`BUY_MARGIN`] under the week's
/// typical price, else the item has no buy time. `low` is their price at the latest week's level.
fn buy_side(low: &[u64], window_start: u32, utc_offset: i32) -> Option<Buy> {
    let days = low.len().div_ceil(24);
    let day_ref: Vec<Option<u64>> = (0..days)
        .map(|d| {
            let from = d.saturating_sub(3) * 24;
            let to = ((d + 4) * 24).min(low.len());
            median(low[from..to].iter().copied().filter(|&p| p > 0).collect())
        })
        .collect();
    let mut ratios: Vec<Vec<f64>> = vec![Vec::new(); WEEK_HOURS];
    for (i, &p) in low.iter().enumerate() {
        if let (true, Some(r)) = (p > 0, day_ref[i / 24].filter(|&r| r > 0)) {
            ratios[week_hour(window_start + i as u32)].push(p as f64 / r as f64);
        }
    }
    let rel: Vec<Option<f64>> = ratios
        .into_iter()
        .map(|v| (v.len() >= MIN_WEEKS).then(|| median_f(v)).flatten())
        .collect();
    let sum = |s: usize| -> Option<f64> {
        (0..WINDOW_LEN)
            .map(|i| rel[(s + i) % WEEK_HOURS])
            .sum::<Option<f64>>()
    };
    // Lowest sum; on a tie the window whose first hour is cheapest, so a lone dip starts it.
    let mut best: Option<(usize, f64)> = None;
    for s in 0..WEEK_HOURS {
        let Some(v) = sum(s) else { continue };
        let first = rel[s].unwrap_or(f64::MAX);
        let better = best.is_none_or(|(b, bv)| {
            v < bv - 1e-9 || (v <= bv + 1e-9 && first < rel[b].unwrap_or(f64::MAX) - 1e-9)
        });
        if better {
            best = Some((s, v));
        }
    }
    let (start, total) = best?;
    let ratio = total / WINDOW_LEN as f64;
    if ratio > BUY_MARGIN {
        return None;
    }
    let day = clear_best(
        |d| {
            let v: Vec<f64> = local_day(utc_offset, d).filter_map(|w| rel[w]).collect();
            (v.len() >= 12).then(|| mean(&v))
        },
        false,
    );
    let recent = median(
        low[low.len().saturating_sub(WEEK_HOURS)..]
            .iter()
            .copied()
            .filter(|&p| p > 0)
            .collect(),
    )?;
    Some(Buy {
        start,
        day,
        low: (ratio * recent as f64).round() as u64,
    })
}

/// One hour's score (see [`Cell::score`]): `price` relative to the same day, `mean_sales`
/// the item's average hour.
fn score(sales: f64, price: f64, mean_sales: f64) -> f64 {
    if sales <= 0.0 || price <= 0.0 || mean_sales <= 0.0 {
        return 0.0;
    }
    let s = sales / mean_sales;
    price.powf(PRICE_WEIGHT) * s.powf(1.0 - PRICE_WEIGHT)
}

fn hint(
    now: usize,
    best_start: usize,
    best: f64,
    now_window: f64,
    best_sides: (f64, f64),
    now_sides: (f64, f64),
) -> Hint {
    let into = (now + WEEK_HOURS - best_start) % WEEK_HOURS;
    let inside = into < WINDOW_LEN;
    let until = if inside {
        0
    } else {
        (best_start + WEEK_HOURS - now) % WEEK_HOURS
    };
    // Scores compare as price-equivalents: a ratio r means "like selling at r times the price",
    // so the thresholds and percentages keep their meaning with the 0.7 power on price.
    let ratio = (now_window / best).powf(1.0 / PRICE_WEIGHT);
    let rating = if inside {
        Rating::Best
    } else if ratio >= 0.75 {
        Rating::Good
    } else if ratio >= 0.4 {
        Rating::Average
    } else {
        Rating::Slow
    };
    let better_by = if inside {
        Some(0)
    } else {
        (now_window > 0.0).then(|| {
            let pct = ((1.0 / ratio - 1.0) * 100.0).round();
            pct.clamp(0.0, 999.0) as u32
        })
    };
    // A listing posted now for d hours is up during hours now..now+d, so it catches the
    // start of the best window when that is fewer than d hours away. When now is nearly as
    // good as the best window, waiting a day for it isn't worth it: post 2h now.
    let fallback = if rating == Rating::Good {
        Advice::Post(2)
    } else {
        Advice::Wait
    };
    let advice = [2u8, 8, 24]
        .into_iter()
        .find(|&d| until < usize::from(d))
        .map_or(fallback, Advice::Post);
    let pct = |a: f64, b: f64| ((a / b) * 100.0).round().clamp(1.0, 9999.0) as u32;
    let split = if inside {
        Some(Split {
            price: 100,
            sales: 100,
        })
    } else {
        // The score sums hours, so a window's average price and total sales don't always
        // multiply back to it: sales packed into one hour score lower than the same sales
        // spread out. A split that would say "now is as good" against a better best window
        // is left out, and the addon shows the blended figure instead.
        let (p, s) = (best_sides.0 / now_sides.0, best_sides.1 / now_sides.1);
        let agrees = p.powf(PRICE_WEIGHT) * s.powf(1.0 - PRICE_WEIGHT) > 1.0;
        (now_window > 0.0 && now_sides.0 > 0.0 && now_sides.1 > 0.0 && agrees).then(|| Split {
            price: pct(best_sides.0, now_sides.0),
            sales: pct(best_sides.1, now_sides.1),
        })
    };
    Hint {
        rating,
        better_by,
        split,
        advice,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// 2026-11-16 00:00 UTC, a Monday, in Unix hours.
    const MONDAY: u32 = 1_794_787_200 / 3600;

    fn sale(hour: u32, sold: u32, unit: u64) -> HourRow {
        HourRow {
            hour,
            sold,
            gold: unit * u64::from(sold),
            min_price: unit,
            supply: 5,
            p10: 0,
        }
    }

    /// Four weeks with `sold` units every week at weekday-hour `w`.
    fn weekly(w: u32, sold: u32, unit: u64) -> Vec<HourRow> {
        (0..4)
            .map(|k| sale(MONDAY + k * 168 + w, sold, unit))
            .collect()
    }

    fn now() -> u32 {
        MONDAY + 4 * 168 - 1
    }

    /// `rows` with every other hour from `from` to `to` listed at `base` and nothing sold,
    /// as an item that is always on the auction house looks.
    fn listed_between(rows: Vec<HourRow>, base: u64, from: u32, to: u32) -> Vec<HourRow> {
        let mut out: Vec<HourRow> = (from..=to)
            .filter(|h| !rows.iter().any(|r| r.hour == *h))
            .map(|hour| HourRow {
                hour,
                sold: 0,
                gold: 0,
                min_price: base,
                supply: 5,
                p10: 0,
            })
            .collect();
        out.extend(rows);
        out.sort_by_key(|r| r.hour);
        out
    }

    /// `rows` on an auction house listed at `base` every hour of the four weeks.
    fn listed(rows: Vec<HourRow>, base: u64) -> Vec<HourRow> {
        listed_between(rows, base, MONDAY, now())
    }

    /// Every hour of the four weeks listed at 1000, but `cheap(week_hour)` gives another price.
    fn priced(cheap: impl Fn(usize) -> Option<u64>) -> Vec<HourRow> {
        let mut rows = listed(Vec::new(), 1000);
        for r in rows.iter_mut() {
            if let Some(p) = cheap(week_hour(r.hour)) {
                r.min_price = p;
            }
        }
        rows
    }

    #[test]
    fn buy_window_is_the_cheapest_listed_three_hours_and_day() {
        // Tuesday 03-06 UTC (24+3 = 27) at 700 every week.
        let rows = priced(|w| (27..30).contains(&w).then_some(700));
        let r = rank_local(&rows, MONDAY, now(), 0);
        let buy = r.buy.expect("a buy window");
        assert_eq!(buy.start, 27);
        assert_eq!(buy.day, Some(1), "Tuesday");
        assert_eq!(buy.low, 700);
        assert!(
            r.hints.is_none(),
            "nothing sold: no sell hints, buy still known"
        );
        assert_eq!(r.sell_day, None);
    }

    #[test]
    fn buy_uses_backfilled_prices_from_before_collection() {
        let rows = priced(|w| (27..30).contains(&w).then_some(700));
        let r = rank_local(&rows, now() - 48, now(), 0);
        assert_eq!(r.buy.map(|b| b.start), Some(27));
    }

    #[test]
    fn buy_day_follows_the_local_day() {
        // Cheap Tuesday 22:00-23:59 UTC: Wednesday in UTC+2.
        let rows = priced(|w| (46..48).contains(&w).then_some(100));
        let r = rank_local(&rows, MONDAY, now(), 0);
        assert_eq!(r.buy.map(|b| b.start), Some(46), "a dip starts its window");
        assert_eq!(r.buy.and_then(|b| b.day), Some(1));
        assert_eq!(
            rank_local(&rows, MONDAY, now(), 2).buy.and_then(|b| b.day),
            Some(2)
        );
    }

    #[test]
    fn a_day_cheap_all_day_wins_over_a_small_dip() {
        // Tuesday all day at 800; Saturday 03-06 at 950.
        let rows = priced(|w| {
            if (24..48).contains(&w) {
                Some(800)
            } else if (123..126).contains(&w) {
                Some(950)
            } else {
                None
            }
        });
        let buy = rank_local(&rows, MONDAY, now(), 0)
            .buy
            .expect("a buy window");
        assert!((24..48).contains(&buy.start), "start {}", buy.start);
        assert_eq!(buy.day, Some(1));
    }

    #[test]
    fn flat_prices_have_no_buy_time() {
        assert_eq!(rank_local(&priced(|_| None), MONDAY, now(), 0).buy, None);
    }

    #[test]
    fn no_buy_window_before_three_weeks_of_prices() {
        let rows: Vec<HourRow> = priced(|w| (27..30).contains(&w).then_some(700))
            .into_iter()
            .filter(|r| r.hour > now() - 10 * 24)
            .collect();
        assert_eq!(rank_local(&rows, MONDAY, now(), 0).buy, None);
    }

    #[test]
    fn sell_day_is_the_best_scoring_local_day() {
        // Sunday 19:00 UTC sells best, the rest of the week a little.
        let mut rows = weekly(163, 6, 1000);
        rows.extend(weekly(40, 1, 1000));
        let r = rank_local(&listed(rows, 1000), MONDAY, now(), 0);
        assert!(r.hints.is_some());
        assert_eq!(r.sell_day, Some(6), "Sunday");
    }

    #[test]
    fn no_sell_day_before_weekly_sales() {
        // Nine days, a sale at 19:00 UTC every day: every day scores alike.
        let rows: Vec<HourRow> = (0..9)
            .map(|d| sale(now() - 9 * 24 + d * 24 + 19, 3, 1000))
            .collect();
        let r = rank_local(&rows, now() - 9 * 24, now(), 0);
        assert!(r.hints.is_some());
        assert_eq!(r.sell_day, None);
    }

    #[test]
    fn week_hour_starts_on_monday_utc() {
        assert_eq!(week_hour(MONDAY), 0);
        assert_eq!(week_hour(MONDAY + 23), 23);
        assert_eq!(week_hour(MONDAY + 6 * 24 + 23), 167);
        assert_eq!(week_hour(MONDAY + 168), 0);
    }

    #[test]
    fn window_low_covers_only_the_three_hours() {
        // Sunday 19-22 UTC: 6, 5, 4 a week at 9500 listed, Wednesday noon 2 a week at 1.
        let mut rows = Vec::new();
        for (w, n) in [(163, 6), (164, 5), (165, 4)] {
            rows.extend(weekly(w, n, 9500));
        }
        rows.extend(weekly(60, 2, 1));
        let r = rank_local(&rows, MONDAY, now(), 0);
        assert_eq!(r.best_start, 163);
        assert_eq!(r.window_low(163), 9500);
        assert_eq!(r.sold, 68, "the item total counts every hour");
        // Only hours it was listed in count toward the lowest price; never listed is 0.
        assert_eq!(r.window_low(59), 1);
        assert_eq!(r.window_low(0), 0);
    }

    #[test]
    fn window_low_wraps_from_sunday_into_monday() {
        let mut rows = weekly(167, 3, 900);
        rows.extend(weekly(0, 3, 300));
        let r = rank_local(&rows, MONDAY, now(), 0);
        assert_eq!(r.window_low(166), 600);
    }

    #[test]
    fn best_window_is_the_highest_scoring_three_hours() {
        // Sunday 19:00 UTC (6*24+19 = 163) sells best.
        let mut rows = weekly(163, 3, 1000);
        rows.extend(weekly(20, 1, 1000));
        rows.sort_by_key(|r| r.hour);
        let r = rank(&rows, MONDAY, now());
        assert_eq!(r.sold, 16);
        assert!((r.cells[163].sales - 3.0).abs() < 1e-9);
        assert_eq!(r.cells[163].price, 1000);
        // A lone peak starts its window.
        assert_eq!(r.best_start, 163);
    }

    #[test]
    fn price_counts_not_just_sales() {
        // Two sales at 100g beat three at 10g, the usual price.
        let mut rows = weekly(10, 3, 100_000);
        rows.extend(weekly(100, 2, 1_000_000));
        let rows = listed(rows, 100_000);
        let r = rank(&rows, MONDAY, now());
        assert!((r.best_start..r.best_start + WINDOW_LEN).contains(&100));
    }

    #[test]
    fn best_window_wraps_from_sunday_into_monday() {
        let mut rows = weekly(167, 3, 1000);
        rows.extend(weekly(0, 3, 1000));
        rows.extend(weekly(1, 3, 1000));
        rows.sort_by_key(|r| r.hour);
        let r = rank(&rows, MONDAY, now());
        assert_eq!(r.best_start, 167);
        let hints = r.hints.unwrap();
        assert_eq!(hints[167].rating, Rating::Best);
        assert_eq!(hints[1].rating, Rating::Best);
        assert_eq!(hints[1].advice, Advice::Post(2));
    }

    #[test]
    fn advice_picks_the_shortest_duration_that_reaches_the_best_window() {
        let rows = weekly(100, 4, 1000);
        let r = rank(&rows, MONDAY, now());
        let best = r.best_start;
        assert_eq!(best, 100);
        let h = r.hints.unwrap();
        assert_eq!(h[best].advice, Advice::Post(2));
        assert_eq!(h[best - 1].advice, Advice::Post(2)); // 1 h away
        assert_eq!(h[best - 2].advice, Advice::Post(8)); // 2 h away
        assert_eq!(h[best - 7].advice, Advice::Post(8));
        assert_eq!(h[best - 8].advice, Advice::Post(24));
        assert_eq!(h[best - 23].advice, Advice::Post(24));
        assert_eq!(h[best - 24].advice, Advice::Wait);
        // Just after the window, it's six days and some away.
        assert_eq!(h[best + 3].advice, Advice::Wait);
        assert_eq!(h[best + 3].rating, Rating::Slow);
    }

    #[test]
    fn rating_and_percent_compare_now_with_the_best_window() {
        // Same sales, but hour 50 sells at 40% of hour 100's price, the rest of the day at 700.
        let mut rows = weekly(100, 4, 1000);
        rows.extend(weekly(50, 4, 400));
        let rows = listed(rows, 700);
        let r = rank(&rows, MONDAY, now());
        let h = r.hints.unwrap();
        // 1.43 and 0.57 of the day's price, pulled toward 1 by one sample of four: 1.34
        // against 0.66, like selling at 49% of the price. Average, and the best is 104% better.
        assert_eq!(h[50].rating, Rating::Average);
        assert_eq!(h[50].better_by, Some(104));
        // Nothing expected around weekday-hour 10.
        assert_eq!(h[10].rating, Rating::Slow);
        assert_eq!(h[10].better_by, None);
    }

    #[test]
    fn half_the_sales_at_the_same_price_is_average_not_good() {
        // 0.5^(0.3/0.7) = 0.74 as a price-equivalent.
        let mut rows = weekly(100, 4, 1000);
        rows.extend(weekly(50, 2, 1000));
        rows.sort_by_key(|r| r.hour);
        let h = rank(&rows, MONDAY, now()).hints.unwrap();
        assert_eq!(h[50].rating, Rating::Average);
        assert_eq!(h[50].better_by, Some(35));
        // Same price, twice the sales: the split says so (#374).
        assert_eq!(
            h[50].split,
            Some(Split {
                price: 100,
                sales: 200
            })
        );
        // In the best window both sides are 100; with no sales now there is no split.
        assert_eq!(
            h[100].split,
            Some(Split {
                price: 100,
                sales: 100
            })
        );
        assert_eq!(h[10].split, None);
    }

    #[test]
    fn split_never_contradicts_a_better_best_window() {
        // Now (hour 10): 4 sales in one hour. Best (hours 100-102): 2 a hour, the same price.
        let mut rows = weekly(10, 4, 1000);
        for w in 100..103 {
            rows.extend(weekly(w, 2, 1000));
        }
        rows.sort_by_key(|r| r.hour);
        let r = rank(&rows, MONDAY, now());
        let h = r.hints.unwrap();
        assert_eq!(r.best_start, 100);
        // 6 sales spread over three hours beat 4 in one: better, and the split agrees.
        assert!(h[10].better_by.unwrap() > 0);
        assert_eq!(
            h[10].split,
            Some(Split {
                price: 100,
                sales: 150
            })
        );
        // Spread hours (2,2,2) against 9 packed into hour 10 (now = 8-10): the score says the
        // spread window is better, but the totals say fewer sales at the same price: no split.
        let mut rows = weekly(10, 9, 1000);
        for w in 100..103 {
            rows.extend(weekly(w, 2, 1000));
        }
        rows.sort_by_key(|r| r.hour);
        let r = rank(&rows, MONDAY, now());
        let h = r.hints.unwrap();
        assert_eq!(r.best_start, 100);
        assert!(h[8].better_by.unwrap() > 0);
        assert_eq!(h[8].split, None);
    }

    #[test]
    fn one_lucky_sale_does_not_make_the_best_hour() {
        // Busy hours 2/h at 1000c across 40 hours of the week; one sale at 3000c in four weeks
        // in hour 63, right after busy hours 60-62.
        let mut rows = Vec::new();
        for w in (20..60).chain(100..101) {
            rows.extend(weekly(w, 2, 1000));
        }
        rows.push(sale(MONDAY + 63, 1, 3000));
        rows.sort_by_key(|r| r.hour);
        let r = rank(&rows, MONDAY, now());
        assert!(r.cells[63].score < r.cells[59].score);
        assert!(!(r.best_start..r.best_start + WINDOW_LEN).contains(&63));
    }

    #[test]
    fn price_outweighs_sales_rate() {
        // Revenue would pick hour 10 (4 × 10s = 40s against 2 × 16s = 32s); leaning 70/30
        // toward price picks hour 100.
        let mut rows = weekly(10, 4, 1000);
        rows.extend(weekly(100, 2, 1600));
        let rows = listed(rows, 1000);
        let r = rank(&rows, MONDAY, now());
        assert_eq!(r.best_start, 100);
        assert!(r.cells[100].score > r.cells[10].score);
    }

    #[test]
    fn an_hour_without_sales_scores_nothing_however_high_its_price() {
        let mut rows = weekly(10, 4, 1000);
        rows.push(HourRow {
            hour: MONDAY + 50,
            sold: 0,
            gold: 0,
            min_price: 1_000_000,
            supply: 1,
            p10: 0,
        });
        rows.sort_by_key(|r| r.hour);
        let r = rank(&rows, MONDAY, now());
        assert_eq!(r.cells[50].score, 0.0);
        // An average hour scores 1: one selling hour holds all sales, 168 times the mean.
        assert!((r.cells[10].score - 168f64.powf(0.3)).abs() < 1e-9);
    }

    #[test]
    fn each_local_day_gets_its_own_best_window() {
        // UTC+1. Local Sunday 20:00 is UTC 19:00 (163); local Tuesday 12:00 is UTC 11:00 (35).
        let mut rows = weekly(163, 4, 1000);
        rows.extend(weekly(35, 2, 1000));
        rows.sort_by_key(|r| r.hour);
        let r = rank_local(&rows, MONDAY, now(), 1);
        assert_eq!(r.best_start, 163);
        assert_eq!(r.day_best[6], Some(163));
        assert_eq!(r.day_best[1], Some(35));
        assert_eq!(r.day_best[0], None);
    }

    #[test]
    fn a_day_window_stays_inside_its_local_day() {
        // UTC+1. UTC Sunday 23:00 (167) is local Monday 00:00; UTC 22:00 Monday (22) is local
        // Monday 23:00, so its window starts at local 21:00 (UTC 20) and ends at midnight.
        let mut rows = weekly(167, 3, 1000);
        rows.extend(weekly(22, 3, 1000));
        rows.sort_by_key(|r| r.hour);
        let r = rank_local(&rows, MONDAY, now(), 1);
        assert_eq!(r.day_best[6], None);
        assert!(r.day_best[0] == Some(167) || r.day_best[0] == Some(20));
        let r = rank_local(&weekly(22, 3, 1000), MONDAY, now(), 1);
        assert_eq!(r.day_best[0], Some(20));
    }

    #[test]
    fn too_little_data_means_no_hints() {
        // Enough sales, but only 5 days collected.
        let rows: Vec<HourRow> = (0..5)
            .map(|d| sale(MONDAY + d * 24 + 12, 3, 1000))
            .collect();
        let r = rank(&rows, MONDAY, MONDAY + 5 * 24);
        assert!(r.hints.is_none());
        // Enough days, too few sales.
        let rows = vec![sale(MONDAY + 12, 9, 1000)];
        assert!(rank(&rows, MONDAY, now()).hints.is_none());
    }

    #[test]
    fn hours_never_collected_do_not_dilute_averages() {
        // Collection started 8 days ago: each weekday-hour occurred once or twice, not 4 times.
        let first = now() - 8 * 24;
        let rows = vec![sale(first + 10, 6, 1000), sale(first + 10 + 168, 6, 1000)];
        let r = rank(&rows, first, now());
        assert!((r.cells[week_hour(first + 10)].sales - 6.0).abs() < 1e-9);
    }

    #[test]
    fn listed_hours_give_min_price_and_supply() {
        let rows = vec![HourRow {
            hour: MONDAY + 5,
            sold: 0,
            gold: 0,
            min_price: 700,
            supply: 12,
            p10: 0,
        }];
        let r = rank(&rows, MONDAY, now());
        assert_eq!(r.cells[5].min_price, 700);
        assert!((r.cells[5].supply - 12.0).abs() < 1e-9);
        assert_eq!(r.cells[6].min_price, 0);
    }

    #[test]
    fn a_lone_peak_is_caught_by_a_2h_post_at_the_window_start() {
        let rows = weekly(30, 3, 1000);
        let r = rank(&rows, MONDAY, now());
        assert_eq!(r.best_start, 30);
        assert_eq!(r.cells[r.best_start].price, 1000);
        let h = r.hints.unwrap();
        assert_eq!(h[30].advice, Advice::Post(2));
        // Two hours before, the next three hours already include the peak.
        assert_eq!(h[28].rating, Rating::Good);
        assert_eq!(h[28].advice, Advice::Post(8));
    }

    #[test]
    fn inside_the_window_is_best_with_no_percent_and_a_2h_post() {
        let mut rows = weekly(100, 4, 1000);
        rows.extend(weekly(101, 4, 1000));
        rows.extend(weekly(102, 4, 1000));
        rows.sort_by_key(|r| r.hour);
        let h = rank(&rows, MONDAY, now()).hints.unwrap();
        for n in [100, 101, 102] {
            assert_eq!(h[n].rating, Rating::Best);
            assert_eq!(h[n].better_by, Some(0));
            assert_eq!(h[n].advice, Advice::Post(2));
        }
        assert_ne!(h[103].rating, Rating::Best);
    }

    #[test]
    fn a_nearly_as_good_hour_posts_now_instead_of_waiting() {
        // Two equal peaks three days apart.
        let mut rows = weekly(20, 4, 1000);
        rows.extend(weekly(92, 4, 1000));
        rows.sort_by_key(|r| r.hour);
        let r = rank(&rows, MONDAY, now());
        let h = r.hints.unwrap();
        let other = if r.best_start == 20 { 92 } else { 20 };
        assert_eq!(h[other].rating, Rating::Good);
        assert_eq!(h[other].better_by, Some(0));
        assert_eq!(h[other].advice, Advice::Post(2));
    }

    #[test]
    fn rating_thresholds() {
        // Same sales everywhere, so a window compares as its damped price share against the
        // day's 625 (1.6, 1.28, 0.72 and 0.4, each pulled toward 1 by one sample of four):
        // 0.83, 0.52 and 0.35 of the best.
        let mut rows = weekly(100, 4, 1000);
        rows.extend(weekly(10, 4, 800));
        rows.extend(weekly(40, 4, 450));
        rows.extend(weekly(70, 4, 250));
        let rows = listed(rows, 625);
        let h = rank(&rows, MONDAY, now()).hints.unwrap();
        assert_eq!(h[10].rating, Rating::Good);
        assert_eq!(h[40].rating, Rating::Average);
        assert_eq!(h[70].rating, Rating::Slow);
    }

    #[test]
    fn the_30_day_cap_ignores_older_rows_and_hours() {
        // Collecting for 8 weeks; only the last 30 days count.
        let first = MONDAY - 4 * 168;
        let mut rows: Vec<HourRow> = (0..4)
            .map(|k| sale(first + k * 168 + 50, 100, 1000))
            .collect();
        rows.extend(weekly(50, 2, 1000));
        let r = rank(&rows, first, now());
        assert_eq!(r.sold, 8);
        // 720 hours hold weekday-hour 50 four or five times, each with at most 2 sold.
        assert!(r.cells[50].sales <= 2.0 && r.cells[50].sales >= 1.6);
    }

    #[test]
    fn threshold_boundaries() {
        let rows = vec![sale(MONDAY, 10, 1000)];
        assert!(rank(&rows, MONDAY, MONDAY + 7 * 24).hints.is_some());
        assert!(rank(&rows, MONDAY, MONDAY + 7 * 24 - 1).hints.is_none());
        let rows = vec![sale(MONDAY, 9, 1000)];
        assert!(rank(&rows, MONDAY, MONDAY + 7 * 24).hints.is_none());
    }

    #[test]
    fn an_item_new_to_the_auction_house_waits_for_its_own_seven_days() {
        let rows = vec![sale(now() - 24, 20, 1000)];
        assert!(rank(&rows, MONDAY, now()).hints.is_none());
    }

    #[test]
    fn one_spike_week_does_not_make_the_best_hour() {
        // #372: the item sells 2/h at 700 every hour. One Sunday morning (weekday-hours 150-155,
        // week 3 only) it was listed at 1500 after a spike.
        let mut rows = Vec::new();
        for k in 0..4 {
            for w in 0..168 {
                let spike = k == 2 && (150..156).contains(&w);
                rows.push(sale(
                    MONDAY + k * 168 + w,
                    2,
                    if spike { 1500 } else { 700 },
                ));
            }
        }
        let r = rank(&rows, MONDAY, now());
        // Every hour is as good as any other: nothing is better than now.
        let h = r.hints.unwrap();
        assert!(h.iter().all(|x| x.better_by == Some(0)));
        assert!((r.cells[152].score - r.cells[10].score).abs() < 1e-9);
    }

    #[test]
    fn a_trend_does_not_make_the_last_days_look_best() {
        // The price climbs 1% a day for four weeks; sales are flat. Only Sunday is near the top
        // of the climb in the last week, but it is no better than its own day.
        let rows: Vec<HourRow> = (0..4 * 168)
            .map(|i| sale(MONDAY + i, 2, 1000 + 10 * u64::from(i / 24)))
            .collect();
        let h = rank(&rows, MONDAY, now()).hints.unwrap();
        assert!(h.iter().all(|x| x.better_by.unwrap() <= 5));
    }

    #[test]
    fn with_under_three_weeks_each_hour_of_day_pools_every_day() {
        // Ten days of collection. Hour 20 UTC sells 4 every day; one Tuesday 08 UTC burst of 10
        // in an hour that sells 1 on every other day.
        let first = now() - 10 * 24 + 1;
        let mut rows: Vec<HourRow> = (first..=now())
            .map(|h| {
                let n = match h % 24 {
                    20 => 4,
                    8 if week_hour(h) == 32 => 10,
                    _ => 1,
                };
                sale(h, n, 1000)
            })
            .collect();
        rows.sort_by_key(|r| r.hour);
        let r = rank(&rows, first, now());
        // Every day's 20:00 scores alike, and Tuesday 08:00 like any other 08:00.
        assert!((r.cells[20].score - r.cells[44].score).abs() < 1e-9);
        assert!((r.cells[32].score - r.cells[8].score).abs() < 1e-9);
        assert!(r.cells[20].score > r.cells[8].score);
    }

    #[test]
    fn one_sales_burst_is_capped() {
        // Four weeks of 2/h at the same price; one week sells 200 in weekday-hour 60.
        let mut rows: Vec<HourRow> = (0..4 * 168).map(|i| sale(MONDAY + i, 2, 1000)).collect();
        rows[168 + 60] = sale(MONDAY + 168 + 60, 200, 1000);
        let r = rank(&rows, MONDAY, now());
        // Capped at 3 × 2: (2 + 6 + 2 + 2) / 4 = 3 against 2.
        let ratio = r.cells[60].score / r.cells[59].score;
        assert!((ratio - 1.5f64.powf(0.3)).abs() < 1e-9, "{ratio}");
    }

    #[test]
    fn backfilled_prices_count_but_not_as_missing_sales() {
        // Our collection started two weeks in; the first two weeks are backfilled prices only,
        // with hour 100 cheap in each of them and the weeks since.
        let first = MONDAY + 2 * 168;
        let mut rows: Vec<HourRow> = (first..=now()).map(|h| sale(h, 2, 1000)).collect();
        for k in 0..4 {
            let h = MONDAY + k * 168 + 100;
            if let Some(r) = rows.iter_mut().find(|r| r.hour == h) {
                r.min_price = 500;
                r.gold = 1000;
            }
        }
        let rows = listed_between(rows, 1000, MONDAY, first - 1);
        let mut rows = rows;
        for k in 0..2 {
            let h = MONDAY + k * 168 + 100;
            rows.iter_mut().find(|r| r.hour == h).unwrap().min_price = 500;
        }
        let r = rank(&rows, first, now());
        // Four weeks of price samples: hour 100 stands on its own and scores low.
        assert!(r.cells[100].score < r.cells[99].score * 0.8);
        // Sales count from our own collection only: still 2 an hour, not diluted to 1.
        assert!((r.cells[99].sales - 2.0).abs() < 1e-9);
        assert_eq!(r.sold, 2 * u64::from(now() - first + 1));
        assert!(r.hints.is_some());
    }
}
