//! The current-prices file (#394): every item's lowest listing in the latest export, for the
//! desktop app's price alerts (spec #388). Only the latest export is ever in it, so it keeps
//! no raw data past Blizzard's 30-day rule.

use std::collections::BTreeMap;

use serde_json::{json, Map, Value};

use crate::{Applied, Snapshot};

/// Format version of `prices.json`. Raise it when the shape changes.
pub const VERSION: u32 = 1;

/// One item's offer in one export: the lowest unit price (copper) and the units listed.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Offer {
    pub lowest: u64,
    pub units: u64,
}

/// The snapshot the prices file shows: the last export the stats applied. A repeated run
/// (an older export from a stale cache, or one half not refreshed yet) never moves the
/// prices back or mixes two exports, so an alert never fires on them; `next` only counts
/// when it was applied, or when there is nothing else.
pub fn current<'a>(
    applied: Applied,
    prev: Option<&'a Snapshot>,
    next: &'a Snapshot,
) -> &'a Snapshot {
    match (applied, prev) {
        (Applied::Repeated, Some(p)) => p,
        _ => next,
    }
}

/// The lowest unit price and the total units listed of each item, auctions and commodities
/// together. Bid-only auctions are not in a snapshot, so they never count. An auction's unit
/// price rounds up, so a stack never looks cheaper than it is ("at or under X" alerts).
pub fn offers(s: &Snapshot) -> BTreeMap<u32, Offer> {
    let mut out: BTreeMap<u32, Offer> = BTreeMap::new();
    for l in &s.listings {
        let unit = l.price.div_ceil(u64::from(l.quantity)).max(1);
        let o = out.entry(l.item).or_insert(Offer {
            lowest: unit,
            units: 0,
        });
        o.lowest = o.lowest.min(unit);
        o.units += u64::from(l.quantity);
    }
    out
}

/// `prices.json`: `{version, market, exportedAt, commoditiesAt, items: {id: [lowest, units]}}`.
/// Items in id order. Names live in `names.json`, which rarely changes.
pub fn prices_json(s: &Snapshot, market: &str) -> Value {
    let mut items = Map::new();
    for (item, o) in offers(s) {
        items.insert(item.to_string(), json!([o.lowest, o.units]));
    }
    json!({
        "version": VERSION,
        "market": market,
        "exportedAt": s.exported_at,
        "commoditiesAt": s.commodities_at,
        "items": items,
    })
}

/// `prices.json` from forever-ah's market table (#537): the same shape as [`prices_json`],
/// with the table's `as_of` as both export times.
pub fn market_json(table: &crate::market::MarketTable, market: &str) -> Value {
    let mut items = Map::new();
    for r in &table.rows {
        items.insert(r.item.to_string(), json!([r.min, r.quantity]));
    }
    json!({
        "version": VERSION,
        "market": market,
        "exportedAt": table.as_of,
        "commoditiesAt": table.as_of,
        "items": items,
    })
}

/// `names.json`: `{id: name}` for every item with a known name, for the app's item search.
pub fn names_json(names: &BTreeMap<u32, Option<String>>) -> Value {
    let mut out = Map::new();
    for (item, name) in names {
        if let Some(n) = name {
            out.insert(item.to_string(), json!(n));
        }
    }
    Value::Object(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn snap() -> Snapshot {
        let house = json!({ "auctions": [
            { "id": 1, "item": { "id": 720 }, "buyout": 5000, "quantity": 2, "time_left": "LONG" },
            { "id": 2, "item": { "id": 720 }, "buyout": 4000, "quantity": 1, "time_left": "SHORT" },
            { "id": 3, "item": { "id": 720 }, "bid": 10, "quantity": 5, "time_left": "SHORT" },
            { "id": 4, "item": { "id": 721 }, "buyout": 900, "quantity": 1, "time_left": "MEDIUM" }
        ]});
        let commodities = json!({ "auctions": [
            { "id": 9, "item": { "id": 10940 }, "quantity": 20, "unit_price": 1234, "time_left": "VERY_LONG" },
            { "id": 10, "item": { "id": 10940 }, "quantity": 5, "unit_price": 1200, "time_left": "LONG" }
        ]});
        Snapshot::from_api(100, 90, &house, &commodities)
    }

    #[test]
    fn lowest_unit_price_and_units_per_item() {
        let o = offers(&snap());
        assert_eq!(
            o[&720],
            Offer {
                lowest: 2500,
                units: 3
            }
        );
        assert_eq!(
            o[&721],
            Offer {
                lowest: 900,
                units: 1
            }
        );
        assert_eq!(
            o[&10940],
            Offer {
                lowest: 1200,
                units: 25
            }
        );
        assert_eq!(o.len(), 3);
    }

    #[test]
    fn bid_only_auctions_do_not_count() {
        // Auction 3 (bid 10, 5 units) would lower the price and raise the units.
        assert_eq!(
            offers(&snap())[&720],
            Offer {
                lowest: 2500,
                units: 3
            }
        );
        let house = json!({ "auctions": [
            { "id": 1, "item": { "id": 800 }, "bid": 10, "quantity": 1, "time_left": "LONG" }
        ]});
        let s = Snapshot::from_api(1, 1, &house, &json!({}));
        assert!(offers(&s).is_empty());
    }

    #[test]
    fn stack_unit_price_rounds_up() {
        let house = json!({ "auctions": [
            { "id": 1, "item": { "id": 720 }, "buyout": 1001, "quantity": 10, "time_left": "LONG" }
        ]});
        let s = Snapshot::from_api(1, 1, &house, &json!({}));
        assert_eq!(offers(&s)[&720].lowest, 101);
    }

    #[test]
    fn file_shape() {
        let v = prices_json(&snap(), "/Normal/Horde");
        assert_eq!(v["version"], 1);
        assert_eq!(v["market"], "/Normal/Horde");
        assert_eq!(v["exportedAt"], 100);
        assert_eq!(v["commoditiesAt"], 90);
        assert_eq!(v["items"]["720"], json!([2500, 3]));
        assert_eq!(v["items"]["721"], json!([900, 1]));
        assert_eq!(v["items"]["10940"], json!([1200, 25]));
    }

    #[test]
    fn names_skip_unknown() {
        let mut names = BTreeMap::new();
        names.insert(720, Some("Long Silken Cloak".to_string()));
        names.insert(721, None);
        assert_eq!(names_json(&names), json!({ "720": "Long Silken Cloak" }));
    }

    #[test]
    fn repeated_run_keeps_the_last_applied_export() {
        let old = Snapshot::from_api(50, 50, &json!({}), &json!({}));
        let new = snap();
        assert_eq!(current(Applied::Repeated, Some(&old), &new).exported_at, 50);
        assert_eq!(current(Applied::Repeated, None, &new).exported_at, 100);
        assert_eq!(
            current(Applied::Baseline, Some(&old), &new).exported_at,
            100
        );
        let updated = Applied::Updated {
            units_sold: 1,
            units_unknown: 0,
        };
        assert_eq!(current(updated, Some(&old), &new).exported_at, 100);
    }

    #[test]
    fn empty_house() {
        let s = Snapshot::from_api(5, 5, &json!({}), &json!({}));
        let v = prices_json(&s, "m");
        assert_eq!(v["items"], json!({}));
    }

    #[test]
    fn market_table_gives_the_same_prices_json_shape() {
        let table = crate::market::MarketTable {
            as_of: 1000,
            rows: vec![crate::market::MarketRow {
                item: 2681,
                at: 990,
                min: 95,
                p10: 99,
                quantity: 40,
            }],
            ..crate::market::MarketTable::default()
        };
        assert_eq!(
            market_json(&table, "eu-114"),
            json!({"version": VERSION, "market": "eu-114", "exportedAt": 1000,
                   "commoditiesAt": 1000, "items": {"2681": [95, 40]}})
        );
    }
}
