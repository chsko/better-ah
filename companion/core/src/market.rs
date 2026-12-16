//! Hourly prices from forever-ah.com's market table (#537, spec #536).
//!
//! Christian (2026-12-16): every price and supply number comes from forever-ah; our own
//! Blizzard export collector is kept only for sales. `/v1/houses/{key}/market?limit=200&offset=N`
//! lists every item listed right now, about once an hour (`as_of`): its lowest unit price,
//! 10th-percentile unit price and units listed. Each run reads the table when `as_of` moved
//! on and stores those numbers in the hour of the row's `current.ts`
//! ([`Stats::apply_market`]).

use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::backfill::parse_utc;
use crate::stats::Stats;

/// Rows asked for per page (the API's maximum).
pub const PAGE_SIZE: u32 = 200;

/// One item in the market table.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct MarketRow {
    pub item: u32,
    /// Unix seconds of the snapshot the numbers come from.
    pub at: i64,
    /// Lowest unit price (copper).
    pub min: u64,
    /// 10th-percentile unit price (copper).
    pub p10: u64,
    /// Units listed.
    pub quantity: u32,
}

/// One page of the market table.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct MarketPage {
    /// Unix seconds of the house's latest snapshot.
    pub as_of: i64,
    /// Rows in the whole table.
    pub total: u32,
    pub rows: Vec<MarketRow>,
}

/// The table of one snapshot, as kept in the cache between runs. forever-ah answers a page in
/// 12-14 s, so reading all ~37 takes about 8 minutes: a run reads what fits and the next one
/// carries on at `next` (#543).
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct MarketTable {
    pub as_of: i64,
    pub rows: Vec<MarketRow>,
    /// Rows in the whole table, from its first page.
    #[serde(default)]
    pub total: u32,
    /// The offset of the next page to read; 0 for an empty table.
    #[serde(default)]
    pub next: u32,
}

/// The table a run starts from: the partial one the last run kept, unless its snapshot was
/// already applied (`after`, [`Stats::last_market`]); else an empty one.
pub fn resume(partial: Option<MarketTable>, after: Option<i64>) -> MarketTable {
    partial
        .filter(|t| after.is_none_or(|a| t.as_of > a))
        .unwrap_or_default()
}

impl MarketTable {
    /// Every page is read.
    pub fn complete(&self) -> bool {
        self.next > 0 && self.next >= self.total
    }

    /// Adds `page`, read at `offset`. The first page starts the table over; a page of another
    /// snapshot (or at an offset the table isn't at) empties it, and false says to start over
    /// at offset 0.
    pub fn add(&mut self, offset: u32, page: MarketPage) -> bool {
        if offset == 0 {
            *self = MarketTable {
                as_of: page.as_of,
                rows: page.rows,
                total: page.total,
                next: PAGE_SIZE,
            };
            return true;
        }
        if page.as_of != self.as_of || offset != self.next {
            *self = MarketTable::default();
            return false;
        }
        self.rows.extend(page.rows);
        self.next = offset + PAGE_SIZE;
        true
    }
}

/// Parses one page. `None` when the body has no usable `as_of`, `total` or `rows` (an error
/// body such as `{"error": "server busy, try again"}`). Rows without an item id, a time or a positive
/// lowest price are skipped; a missing p10 falls back to the lowest price.
pub fn parse_page(body: &Value) -> Option<MarketPage> {
    let as_of = parse_utc(body.get("as_of")?.as_str()?)?;
    let total = u32::try_from(body.get("total")?.as_u64()?).ok()?;
    let rows = body
        .get("rows")?
        .as_array()?
        .iter()
        .filter_map(|r| {
            let item = u32::try_from(r.get("item")?.get("item_id")?.as_u64()?).ok()?;
            let cur = r.get("current")?;
            let at = parse_utc(cur.get("ts")?.as_str()?)?;
            let min = cur.get("min_unit")?.as_u64().filter(|&v| v > 0)?;
            let p10 = cur
                .get("p10_unit")
                .and_then(Value::as_u64)
                .filter(|&v| v >= min)
                .unwrap_or(min);
            let quantity = cur
                .get("quantity")
                .and_then(Value::as_u64)
                .map_or(0, |q| u32::try_from(q).unwrap_or(u32::MAX));
            Some(MarketRow {
                item,
                at,
                min,
                p10,
                quantity,
            })
        })
        .collect();
    Some(MarketPage { as_of, total, rows })
}

impl Stats {
    /// Stores a market table: each row's hour gets its lowest price, p10 and supply, replacing
    /// what the Blizzard export gave that hour. Sales are left alone. Rows outside the 30-day
    /// window are pruned with the rest. Returns how many rows were stored.
    pub fn apply_market(&mut self, table: &MarketTable) -> usize {
        if self.last_market.is_some_and(|t| table.as_of <= t) {
            return 0;
        }
        for r in &table.rows {
            let Ok(hour) = u32::try_from(r.at.div_euclid(3600)) else {
                continue;
            };
            // p10 > 0 marks the hour as forever-ah's, so the Blizzard export leaves it alone
            // (`Stats::apply`); `parse_page` always gives p10 >= min > 0.
            debug_assert!(r.p10 > 0);
            let row = self.row(r.item, hour);
            row.min_price = r.min;
            row.p10 = r.p10;
            row.supply = r.quantity;
        }
        self.last_market = Some(table.as_of);
        table.rows.len()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::stats::HourRow;
    use serde_json::json;

    fn page() -> Value {
        json!({
            "house": {"house_key": 22},
            "as_of": "2026-12-16T07:02:30Z",
            "total": 401,
            "rows": [
                {"item": {"item_id": 2681, "name": "Roasted Boar Meat"},
                 "current": {"ts": "2026-12-16T07:02:30Z", "min_unit": 95, "p10_unit": 99,
                             "median_unit": 120, "quantity": 40, "listings": 5},
                 "stats": {"market_value": 218_700}},
                {"item": {"item_id": 7},
                 "current": {"ts": "2026-12-16T07:02:30Z", "min_unit": 0, "p10_unit": 0, "quantity": 1}},
                {"item": {"item_id": 8},
                 "current": {"ts": "2026-12-16T06:02:30Z", "min_unit": 500, "quantity": 2}}
            ]
        })
    }

    const AS_OF: i64 = 1_797_404_550;

    #[test]
    fn parses_rows_and_skips_unpriced_ones() {
        let p = parse_page(&page()).unwrap();
        assert_eq!(p.as_of, AS_OF);
        assert_eq!(p.total, 401);
        assert_eq!(
            p.rows,
            vec![
                MarketRow {
                    item: 2681,
                    at: AS_OF,
                    min: 95,
                    p10: 99,
                    quantity: 40
                },
                MarketRow {
                    item: 8,
                    at: AS_OF - 3600,
                    min: 500,
                    p10: 500,
                    quantity: 2
                },
            ]
        );
    }

    #[test]
    fn error_body_is_not_a_page() {
        assert_eq!(
            parse_page(&json!({"error": "server busy, try again"})),
            None
        );
    }

    fn table(as_of: i64, rows: Vec<MarketRow>) -> MarketTable {
        MarketTable {
            as_of,
            rows,
            ..MarketTable::default()
        }
    }

    fn page_of(as_of: i64, total: u32, item: u32) -> MarketPage {
        MarketPage {
            as_of,
            total,
            rows: vec![MarketRow {
                item,
                at: as_of,
                min: 1,
                p10: 1,
                quantity: 1,
            }],
        }
    }

    #[test]
    fn a_table_is_read_across_runs_and_restarts_on_a_new_snapshot() {
        let mut t = MarketTable::default();
        assert!(!t.complete());
        assert!(t.add(0, page_of(AS_OF, 450, 1)));
        assert!(t.add(200, page_of(AS_OF, 450, 2)));
        // The run stops here; the cache keeps it.
        let mut t: MarketTable = serde_json::from_str(&serde_json::to_string(&t).unwrap()).unwrap();
        assert_eq!((t.next, t.complete()), (400, false));
        assert!(t.add(400, page_of(AS_OF, 450, 3)));
        assert!(t.complete());
        assert_eq!(t.rows.iter().map(|r| r.item).collect::<Vec<_>>(), [1, 2, 3]);
        // A newer snapshot mid-way: start over.
        let mut u = MarketTable::default();
        u.add(0, page_of(AS_OF, 450, 1));
        assert!(!u.add(200, page_of(AS_OF + 3600, 450, 2)));
        assert_eq!(u, MarketTable::default());
        // A page at an offset the table isn't at: start over too.
        let mut w = MarketTable::default();
        w.add(0, page_of(AS_OF, 450, 1));
        assert!(!w.add(400, page_of(AS_OF, 450, 3)));
        // Resuming: a partial of a snapshot already applied is dropped.
        assert_eq!(resume(Some(t.clone()), Some(AS_OF - 1)), t);
        assert_eq!(resume(Some(t.clone()), None), t);
        assert_eq!(resume(Some(t), Some(AS_OF)), MarketTable::default());
        assert_eq!(resume(None, None), MarketTable::default());
        // An empty table is complete after its one page.
        let mut e = MarketTable::default();
        e.add(0, page_of(AS_OF, 0, 1));
        assert!(e.complete());
        // Old cache files (no total/next) load as not complete.
        let old: MarketTable = serde_json::from_str(r#"{"as_of":1,"rows":[]}"#).unwrap();
        assert!(!old.complete());
    }

    #[test]
    fn market_numbers_replace_the_hours_price_and_supply_but_keep_sales() {
        let hour = (AS_OF / 3600) as u32;
        let mut s = Stats::new();
        s.items.insert(
            2681,
            vec![HourRow {
                hour,
                sold: 3,
                gold: 900,
                min_price: 3_900_000,
                supply: 1,
                p10: 0,
            }],
        );
        let rows = parse_page(&page()).unwrap().rows;
        assert_eq!(s.apply_market(&table(AS_OF, rows)), 2);
        assert_eq!(
            s.items[&2681],
            vec![HourRow {
                hour,
                sold: 3,
                gold: 900,
                min_price: 95,
                supply: 40,
                p10: 99,
            }]
        );
        // An item the Blizzard export never listed gets a row of its own.
        assert_eq!(
            s.items[&8],
            vec![HourRow {
                hour: hour - 1,
                min_price: 500,
                p10: 500,
                supply: 2,
                ..HourRow::default()
            }]
        );
        assert_eq!(s.last_market, Some(AS_OF));
    }

    #[test]
    fn the_same_snapshot_is_applied_once() {
        let mut s = Stats::new();
        let rows = parse_page(&page()).unwrap().rows;
        assert_eq!(s.apply_market(&table(AS_OF, rows.clone())), 2);
        assert_eq!(s.apply_market(&table(AS_OF, rows)), 0);
    }

    #[test]
    fn exported_files_read_forever_ah_prices_and_supply() {
        // The same hours with and without p10: SellTimes.lua and PriceHistory.lua come out the
        // same, so they read the stored lowest price and supply whatever their source.
        let h0 = (AS_OF / 3600) as u32 - 24 * 20;
        let rows = |p10: u64| -> Vec<HourRow> {
            (0..24 * 20)
                .map(|i| HourRow {
                    hour: h0 + i,
                    sold: u32::from(i % 24 == 20) * 3,
                    gold: u64::from(i % 24 == 20) * 300,
                    min_price: 95 + u64::from(i % 7),
                    supply: 40,
                    p10,
                })
                .collect()
        };
        let mut plain = Stats::new();
        plain.collecting_since = Some(i64::from(h0) * 3600);
        plain.items.insert(2681, rows(0));
        let mut fah = plain.clone();
        fah.items.insert(2681, rows(99));
        let now = AS_OF + 60;
        let before_values = |t: String| t[..t.find("  valuesAt").unwrap()].to_string();
        assert_eq!(
            before_values(crate::history::lua_data(&plain, now, "eu-114")),
            before_values(crate::history::lua_data(&fah, now, "eu-114"))
        );
        // Market value (#538) needs p10.
        assert!(crate::history::lua_data(&fah, now, "eu-114").contains("    [2681] = 99,"));
        assert!(!crate::history::lua_data(&plain, now, "eu-114").contains("    [2681] = 99,"));
        let lua = crate::export::lua_data(&fah, now, "eu-114");
        assert_eq!(crate::export::lua_data(&plain, now, "eu-114"), lua);
        assert!(crate::history::lua_data(&fah, now, "eu-114").contains("[2681]"));
    }
}
