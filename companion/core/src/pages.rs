//! The dashboard's other pages (#397, spec #388): Transactions, Items, Sniping and
//! Investments, from the desktop app's archive. Pure: archive, period and prices in; rows out.
//! Same money rules as the overview ([`crate::summary`]).

use std::collections::BTreeMap;

use serde::Serialize;

use crate::alerts::Prices;
use crate::ledger::{Archive, Entry};
use crate::summary::{buckets, period_start, totals, Period};

/// The auction house's cut of a sale, in percent.
pub const AH_CUT_PERCENT: i64 = 5;

/// What a sale for `c` brings after the AH cut.
pub fn after_cut(c: i64) -> i64 {
    c * (100 - AH_CUT_PERCENT) / 100
}

fn in_period(period: Period, now: i64) -> impl Fn(i64) -> bool {
    let from = period_start(period, now);
    move |t| from.is_none_or(|f| t >= f) && t <= now
}

/// What the Transactions filters pick.
#[derive(Clone, Debug, Default)]
pub struct TxFilter {
    pub char: Option<String>,
    /// "sale", "buy" or "deposit"; None for all.
    pub kind: Option<String>,
    /// Part of the item name, any case.
    pub item: Option<String>,
}

/// One line of Transactions. `amount` is signed: what came in (+) or went out (-).
#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
pub struct TxRow {
    pub t: i64,
    pub char: String,
    pub kind: String,
    pub name: String,
    pub n: i64,
    /// Copper per unit (what it sold or was bought for); 0 for deposits.
    pub each: i64,
    pub amount: i64,
    pub cut: i64,
    pub dep: i64,
    pub src: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
pub struct TxPage {
    pub rows: Vec<TxRow>,
    /// Matching transactions in all, for "1-50 of N".
    pub total: usize,
    pub offset: usize,
}

fn tx_row(e: &Entry) -> TxRow {
    let (each, amount) = match e.kind.as_str() {
        "sale" => (e.c / e.n.max(1), e.c - e.cut),
        "buy" => (e.c / e.n.max(1), -e.c),
        _ => (0, -e.c),
    };
    TxRow {
        t: e.t,
        char: e.char.clone(),
        kind: e.kind.clone(),
        name: e.name.clone(),
        n: e.n,
        each,
        amount,
        cut: e.cut,
        dep: e.dep,
        src: e.src.clone(),
    }
}

/// Transactions in the period that match the filter, newest first, `limit` from `offset`.
pub fn transactions(
    archive: &Archive,
    period: Period,
    filter: &TxFilter,
    now: i64,
    offset: usize,
    limit: usize,
) -> TxPage {
    let inside = in_period(period, now);
    let item = filter.item.as_ref().map(|s| s.trim().to_lowercase());
    let mut hits: Vec<&Entry> = archive
        .entries
        .iter()
        .filter(|e| inside(e.t))
        .filter(|e| filter.char.as_ref().is_none_or(|c| &e.char == c))
        .filter(|e| filter.kind.as_ref().is_none_or(|k| &e.kind == k))
        .filter(|e| {
            item.as_ref()
                .is_none_or(|q| q.is_empty() || e.name.to_lowercase().contains(q.as_str()))
        })
        .collect();
    hits.sort_by_key(|e| std::cmp::Reverse(e.t));
    // Past the end (a filter shrank the list, or a quick double click): the last page.
    let offset = if offset >= hits.len() && limit > 0 {
        hits.len().saturating_sub(1) / limit * limit
    } else {
        offset
    };
    TxPage {
        total: hits.len(),
        offset,
        rows: hits
            .iter()
            .skip(offset)
            .take(limit)
            .map(|e| tx_row(e))
            .collect(),
    }
}

/// One item on the Items page.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize)]
pub struct ItemLine {
    pub name: String,
    pub sold: i64,
    pub bought: i64,
    pub revenue: i64,
    pub expenses: i64,
    pub profit: i64,
    /// Revenue per unit sold; None when none sold.
    pub avg_sale: Option<i64>,
}

/// Every item with an entry in the period, by profit (highest first). Greens the sniper bought
/// for their mats (`src` "Snipe") are left out: they show on the Sniping page.
pub fn items(archive: &Archive, period: Period, char: Option<&str>, now: i64) -> Vec<ItemLine> {
    let inside = in_period(period, now);
    let mut by: BTreeMap<&str, Vec<&Entry>> = BTreeMap::new();
    for e in &archive.entries {
        let sniped = e.kind == "buy" && e.src.as_deref() == Some("Snipe");
        if inside(e.t) && char.is_none_or(|c| e.char == c) && !sniped {
            by.entry(&e.name).or_default().push(e);
        }
    }
    let mut out: Vec<ItemLine> = by
        .into_iter()
        .map(|(name, list)| {
            let t = totals(list.iter().copied());
            let bought = list.iter().filter(|e| e.kind == "buy").map(|e| e.n).sum();
            ItemLine {
                name: name.to_string(),
                sold: t.sold,
                bought,
                revenue: t.revenue,
                expenses: t.expenses,
                profit: t.profit,
                avg_sale: (t.sold > 0).then(|| t.revenue / t.sold),
            }
        })
        .collect();
    out.sort_by(|a, b| b.profit.cmp(&a.profit).then_with(|| a.name.cmp(&b.name)));
    out
}

/// Sniping numbers for a set of greens.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize)]
pub struct SnipeSum {
    pub greens: i64,
    pub spent: i64,
    pub disenchanted: i64,
    /// The disenchanted greens' mats at the lowest listing now, after the AH cut (as the
    /// sniper's own worth is).
    pub mats_worth: i64,
    /// Greens not disenchanted yet: how many, what they cost, what the sniper expected.
    pub waiting: i64,
    pub waiting_cost: i64,
    pub waiting_worth: i64,
    /// Mats worth plus the waiting greens' expected worth, less what was spent.
    pub profit: i64,
    /// Mats with no listing now (counted as 0).
    pub unpriced: i64,
}

impl SnipeSum {
    fn finish(&mut self) {
        self.profit = self.mats_worth + self.waiting_worth - self.spent;
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
pub struct TargetLine {
    pub target: String,
    #[serde(flatten)]
    pub sum: SnipeSum,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
pub struct DayProfit {
    pub start: i64,
    pub label: String,
    pub profit: i64,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
pub struct SnipingPage {
    pub total: SnipeSum,
    /// "hour", "day", "month" or "week".
    pub unit: &'static str,
    pub bars: Vec<DayProfit>,
    pub targets: Vec<TargetLine>,
    /// The export the mat prices come from.
    pub prices_at: Option<i64>,
}

/// Greens bought for a snipe target in the period. Mats are valued at the lowest listing now;
/// greens not disenchanted yet at what the sniper expected when it bought them.
pub fn sniping(
    archive: &Archive,
    period: Period,
    now: i64,
    prices: Option<&Prices>,
) -> SnipingPage {
    let inside = in_period(period, now);
    let first = archive.greens.iter().map(|g| g.t).min();
    let (starts, unit) = buckets(period, now, first);
    let mut bars: Vec<DayProfit> = starts
        .into_iter()
        .map(|(start, label)| DayProfit {
            start,
            label,
            profit: 0,
        })
        .collect();
    let mut total = SnipeSum::default();
    let mut targets: BTreeMap<String, SnipeSum> = BTreeMap::new();
    for g in &archive.greens {
        let Some(target) = &g.target else { continue };
        if !inside(g.t) {
            continue;
        }
        let mut one = SnipeSum {
            greens: 1,
            spent: g.c,
            ..SnipeSum::default()
        };
        match &g.de {
            Some(de) => {
                one.disenchanted = 1;
                let mut gross = 0;
                for (item, n) in &de.mats {
                    match prices.and_then(|p| p.items.get(item)) {
                        Some(&(low, _)) => gross += low * n,
                        None => one.unpriced += 1,
                    }
                }
                one.mats_worth = after_cut(gross);
            }
            None => {
                one.waiting = 1;
                one.waiting_cost = g.c;
                one.waiting_worth = target.worth;
            }
        }
        one.finish();
        add(&mut total, &one);
        add(targets.entry(target.name.clone()).or_default(), &one);
        let i = bars.partition_point(|b| b.start <= g.t);
        if i > 0 {
            bars[i - 1].profit += one.profit;
        }
    }
    total.finish();
    let mut targets: Vec<TargetLine> = targets
        .into_iter()
        .map(|(target, mut sum)| {
            sum.finish();
            TargetLine { target, sum }
        })
        .collect();
    targets.sort_by_key(|a| std::cmp::Reverse(a.sum.profit));
    SnipingPage {
        total,
        unit,
        bars,
        targets,
        prices_at: prices.map(|p| p.exported_at),
    }
}

fn add(to: &mut SnipeSum, s: &SnipeSum) {
    to.greens += s.greens;
    to.spent += s.spent;
    to.disenchanted += s.disenchanted;
    to.mats_worth += s.mats_worth;
    to.waiting += s.waiting;
    to.waiting_cost += s.waiting_cost;
    to.waiting_worth += s.waiting_worth;
    to.unpriced += s.unpriced;
}

/// One investment on the Investments page. Copper per unit in `cost`, `low`, `high`, `lowest`.
#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
pub struct InvLine {
    pub name: String,
    pub item: Option<u32>,
    pub t: i64,
    pub n: i64,
    pub left: i64,
    pub sold: i64,
    pub used: i64,
    pub cost: i64,
    pub low: i64,
    pub high: i64,
    pub sell_by: Option<i64>,
    pub lowest: Option<i64>,
    /// Units left at the lowest listing now.
    pub value: Option<i64>,
    /// What the units sold brought after the cut (the addon's own count), less their cost.
    pub realized: i64,
    pub open: bool,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize)]
pub struct InvTotals {
    pub open: i64,
    pub at_cost: i64,
    /// Open units at the lowest listing now (unlisted ones at cost).
    pub value: i64,
    /// What selling the listed open units at the lowest listing would bring after the AH cut.
    pub after_cut: i64,
    /// Open investments whose item has no listing now (left out of `after_cut`).
    pub unlisted: i64,
    pub realized: i64,
    pub sold: i64,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
pub struct InvestmentsPage {
    pub rows: Vec<InvLine>,
    pub totals: InvTotals,
    pub prices_at: Option<i64>,
}

/// Every investment of every account: open ones first (newest first), then done ones.
/// `ids` finds the item of an investment saved without one.
pub fn investments(
    archive: &Archive,
    prices: Option<&Prices>,
    ids: &dyn Fn(&str) -> Option<u32>,
) -> InvestmentsPage {
    let mut rows: Vec<InvLine> = archive
        .investments
        .values()
        .flatten()
        .map(|i| {
            let item = i.item.or_else(|| ids(&i.name));
            let left = (i.n - i.used - i.sold).max(0);
            let open = !i.closed && (i.n == 0 || left > 0);
            let lowest = item.and_then(|id| prices?.items.get(&id).map(|o| o.0));
            InvLine {
                name: i.name.clone(),
                item,
                t: i.t,
                n: i.n,
                left,
                sold: i.sold,
                used: i.used,
                cost: i.cost,
                low: i.low,
                high: i.high,
                sell_by: i.sell_by,
                lowest,
                value: lowest.map(|l| l * left),
                realized: i.sold_net - i.sold * i.cost,
                open,
            }
        })
        .collect();
    rows.sort_by(|a, b| b.open.cmp(&a.open).then(b.t.cmp(&a.t)));
    let mut totals = InvTotals::default();
    for r in &rows {
        totals.realized += r.realized;
        totals.sold += r.sold;
        if r.open {
            totals.open += 1;
            totals.at_cost += r.cost * r.left;
            totals.value += r.value.unwrap_or(r.cost * r.left);
            match r.value {
                Some(v) => totals.after_cut += after_cut(v),
                None => totals.unlisted += 1,
            }
        }
    }
    InvestmentsPage {
        rows,
        totals,
        prices_at: prices.map(|p| p.exported_at),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::ledger::{Disenchant, Green, Investment, SnipeTarget};

    // 2026-11-26 12:00 UTC, as in the summary tests.
    const NOW: i64 = 1_795_694_400;
    const DAY: i64 = 86_400;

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

    fn green(t: i64, c: i64, target: &str, worth: i64, mats: Option<&[(u32, i64)]>) -> Green {
        Green {
            t,
            item: 9800,
            s: None,
            c,
            target: Some(SnipeTarget {
                name: target.into(),
                profit: None,
                min: 36,
                max: 40,
                worth,
            }),
            de: mats.map(|m| Disenchant {
                t,
                char: "A".into(),
                mats: m.iter().copied().collect(),
            }),
        }
    }

    fn inv(name: &str, item: Option<u32>, t: i64, n: i64, sold: i64, cost: i64) -> Investment {
        Investment {
            id: 1,
            name: name.into(),
            item,
            t,
            n,
            cost,
            low: 1_000,
            high: 1_400,
            sell_by: None,
            used: 0,
            sold,
            sold_net: 0,
            closed: false,
        }
    }

    fn archive() -> Archive {
        Archive {
            entries: vec![
                e(NOW - 40 * DAY, "sale", "A", "Old", 1, 50_000, 2_500, 0),
                e(NOW - DAY, "buy", "A", "Swiftthistle", 20, 11_000, 0, 0),
                e(NOW - 3_600, "deposit", "A", "Vision Dust", 5, 300, 0, 0),
                e(NOW - 60, "sale", "A", "Vision Dust", 5, 3_000, 150, 300),
                e(NOW - 30, "sale", "B", "Swiftthistle", 10, 12_000, 600, 100),
                e(NOW - 20, "sale", "B", "Swiftthistle", 10, 14_000, 700, 100),
            ],
            greens: vec![
                green(
                    NOW - 2 * DAY,
                    5_000,
                    "Armor 36-40",
                    7_000,
                    Some(&[(10940, 3)]),
                ),
                green(NOW - DAY, 4_000, "Armor 36-40", 6_000, None),
                green(
                    NOW - DAY,
                    9_000,
                    "Weapons",
                    8_000,
                    Some(&[(11083, 1), (999, 2)]),
                ),
            ],
            ..Archive::default()
        }
    }

    fn prices() -> Prices {
        Prices {
            exported_at: NOW - 600,
            items: BTreeMap::from([
                (10940, (2_000, 50)),
                (11083, (5_000, 9)),
                (2452, (1_100, 300)),
            ]),
        }
    }

    #[test]
    fn transactions_newest_first_with_filters_and_pages() {
        let a = archive();
        let all = transactions(&a, Period::Days30, &TxFilter::default(), NOW, 0, 50);
        assert_eq!(all.total, 5);
        assert_eq!(all.rows[0].t, NOW - 20);
        assert_eq!(all.rows[0].amount, 14_000 - 700);
        assert_eq!(all.rows[0].each, 1_400);
        let buy = all.rows.iter().find(|r| r.kind == "buy").unwrap();
        assert_eq!((buy.amount, buy.each), (-11_000, 550));
        let f = TxFilter {
            char: Some("B".into()),
            kind: Some("sale".into()),
            item: Some(" swift".into()),
        };
        let p = transactions(&a, Period::All, &f, NOW, 1, 1);
        assert_eq!((p.total, p.offset, p.rows.len()), (2, 1, 1));
        assert_eq!(p.rows[0].t, NOW - 30);
        // Past the end: the last page.
        let p = transactions(&a, Period::All, &f, NOW, 7, 1);
        assert_eq!((p.offset, p.rows.len()), (1, 1));
        let none = TxFilter {
            item: Some("nothing".into()),
            ..TxFilter::default()
        };
        assert_eq!(transactions(&a, Period::All, &none, NOW, 50, 50).offset, 0);
    }

    #[test]
    fn items_by_profit_for_the_period() {
        let mut a = archive();
        let mut snipe = e(NOW - 10, "buy", "A", "Green Leggings", 1, 4_000, 0, 0);
        snipe.src = Some("Snipe".into());
        a.entries.push(snipe);
        let l = items(&a, Period::Days30, None, NOW);
        assert_eq!(l.len(), 2);
        // Swiftthistle: 26000 - 1300 sold; 11000 bought less 200 deposit back.
        assert_eq!(l[0].name, "Swiftthistle");
        assert_eq!((l[0].sold, l[0].bought), (20, 20));
        assert_eq!(
            (l[0].revenue, l[0].expenses, l[0].profit),
            (24_700, 10_800, 13_900)
        );
        assert_eq!(l[0].avg_sale, Some(1_235));
        // Vision Dust: deposit paid 300 and returned 300 with the sale.
        assert_eq!((l[1].expenses, l[1].profit), (0, 2_850));
        let b = items(&archive(), Period::All, Some("A"), NOW);
        assert_eq!(
            b.iter().map(|x| x.name.as_str()).collect::<Vec<_>>(),
            ["Old", "Vision Dust", "Swiftthistle"]
        );
        assert_eq!(b[2].avg_sale, None);
    }

    #[test]
    fn sniping_values_mats_now_and_waiting_greens_as_expected() {
        let p = prices();
        let s = sniping(&archive(), Period::Days7, NOW, Some(&p));
        let t = s.total;
        assert_eq!((t.greens, t.spent, t.disenchanted), (3, 18_000, 2));
        // 3 x 2000 and 1 x 5000 less the cut; item 999 has no listing.
        assert_eq!((t.mats_worth, t.unpriced), (5_700 + 4_750, 1));
        assert_eq!(
            (t.waiting, t.waiting_cost, t.waiting_worth),
            (1, 4_000, 6_000)
        );
        assert_eq!(t.profit, 10_450 + 6_000 - 18_000);
        assert_eq!(s.targets[0].target, "Armor 36-40");
        assert_eq!(s.targets[0].sum.profit, 5_700 + 6_000 - 9_000);
        assert_eq!(s.targets[1].sum.profit, 4_750 - 9_000);
        assert_eq!(s.bars.iter().map(|b| b.profit).sum::<i64>(), t.profit);
        assert_eq!(s.prices_at, Some(NOW - 600));
        // Without prices every mat is unpriced.
        assert_eq!(
            sniping(&archive(), Period::Days7, NOW, None).total.unpriced,
            3
        );
    }

    #[test]
    fn investments_value_and_realized() {
        let mut a = archive();
        let mut done = inv("Black Lotus", None, NOW - 9 * DAY, 2, 0, 400_000);
        done.closed = true;
        let mut swift = inv("Swiftthistle", Some(2452), NOW - 2 * DAY, 200, 15, 550);
        // The addon's own share of the sales; the archive's entries are not walked again,
        // so two investments of one item never count the same sale.
        swift.sold_net = 18_050;
        a.investments.insert("ACC".into(), vec![swift, done]);
        let p = prices();
        let page = investments(&a, Some(&p), &|n| (n == "Black Lotus").then_some(13468));
        assert_eq!(page.rows.len(), 2);
        let s = &page.rows[0];
        assert!(s.open);
        assert_eq!(
            (s.left, s.lowest, s.value),
            (185, Some(1_100), Some(185 * 1_100))
        );
        assert_eq!(s.realized, 18_050 - 15 * 550);
        assert!(!page.rows[1].open);
        assert_eq!(page.rows[1].item, Some(13468));
        let t = page.totals;
        assert_eq!((t.open, t.at_cost, t.value), (1, 185 * 550, 185 * 1_100));
        assert_eq!((t.after_cut, t.unlisted), (185 * 1_100 * 95 / 100, 0));
        assert_eq!(t.sold, 15);
    }
}
