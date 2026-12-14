//! The item name list (#453, spec #452): every Forever item's name, so Better AH can find an
//! item by name even when it has never been listed. `collect` crawls Blizzard's item search a
//! few pages per run, ordered by item ID; this module keeps the crawl's progress, reads its
//! pages and writes the addon's `ItemNames.lua`. The same pages carry each item's vendor sell
//! price, written as `VendorSell.lua` for vendor flipping (#491, spec #489).

use std::collections::BTreeMap;
use std::fmt::Write;

use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::export::lua_string;

/// Format version of `ItemNames.lua`.
pub const VERSION: u32 = 1;
/// Version of the crawl state in the cache. Raised to 2 when crawls ended after their first
/// full page, and to 3 when the crawl began keeping sell prices (#491): a different version
/// starts the crawl over.
pub const STATE_VERSION: u32 = 3;
/// Format version of `VendorSell.lua`.
pub const SELL_VERSION: u32 = 1;
/// Items per search page: the most Blizzard's search serves.
pub const PAGE_SIZE: usize = 1000;
/// A finished crawl starts again after this long, to pick up items added since.
pub const RECRAWL_SECS: i64 = 7 * 24 * 3600;
/// Names per function in `ItemNames.lua`: Lua 5.1 allows 262,143 constants per function, and
/// each name takes two (its ID and its text).
pub const CHUNK: usize = 40_000;

/// One search page: the names it held, and whether pages follow (read from the raw answer, so
/// a nameless entry can't end the crawl early).
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Page {
    pub names: Vec<(u32, String)>,
    /// Vendor sell prices in copper; 0 for an item a vendor won't buy (kept so it beats an
    /// older namespace's price, and dropped only when the file is written).
    pub prices: Vec<(u32, u32)>,
    /// The highest item ID among all results, named or not.
    pub max_id: Option<u32>,
    /// Whether results go on past this page.
    pub more: bool,
}

/// One static namespace's crawl: the names found and where the next page starts.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Crawl {
    pub names: BTreeMap<u32, String>,
    /// Vendor sell prices in copper (#491).
    #[serde(default)]
    pub prices: BTreeMap<u32, u32>,
    /// The lowest item ID the next page asks for.
    pub next: u32,
    /// When the last page came back short: the crawl is done until `RECRAWL_SECS` later.
    pub done_at: Option<i64>,
}

/// Every namespace's crawl, by namespace prefix (`static-forever`, `static-classic1x`).
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Catalog {
    pub version: u32,
    pub crawls: BTreeMap<String, Crawl>,
}

impl Catalog {
    pub fn new() -> Catalog {
        Catalog {
            version: STATE_VERSION,
            crawls: BTreeMap::new(),
        }
    }

    /// A cache from an older crawl, brought up to `STATE_VERSION`: one from version 2 keeps
    /// its names but crawls again from the start to pick up sell prices (#491); any other
    /// version starts empty.
    pub fn upgraded(mut self) -> Catalog {
        if self.version == STATE_VERSION {
            return self;
        }
        if self.version != 2 {
            return Catalog::new();
        }
        for c in self.crawls.values_mut() {
            c.next = 0;
            c.done_at = None;
        }
        self.version = STATE_VERSION;
        self
    }

    /// The lowest item ID the namespace's next page should ask for, or `None` while its last
    /// crawl is done and recent. A crawl done `RECRAWL_SECS` ago starts again from 0 (its names
    /// stay until replaced).
    pub fn next_page(&mut self, ns: &str, now: i64) -> Option<u32> {
        let c = self.crawls.entry(ns.to_string()).or_default();
        if let Some(t) = c.done_at {
            if now - t < RECRAWL_SECS {
                return None;
            }
            c.done_at = None;
            c.next = 0;
        }
        Some(c.next)
    }

    /// Takes in one page of results for the namespace. The last page (or one that doesn't move
    /// the crawl on) ends the crawl. Returns the names it held.
    pub fn apply(&mut self, ns: &str, page: &Page, now: i64) -> usize {
        let c = self.crawls.entry(ns.to_string()).or_default();
        for (id, name) in &page.names {
            c.names.insert(*id, name.clone());
        }
        for (id, price) in &page.prices {
            c.prices.insert(*id, *price);
        }
        match page.max_id {
            Some(h) if page.more && h >= c.next && h < u32::MAX => c.next = h + 1,
            _ => c.done_at = Some(now),
        }
        page.names.len()
    }

    /// Every known name: Classic Era's first, then the export lookups' (`stats.names`), then
    /// Forever's own, each replacing the one before.
    pub fn merged(
        &self,
        order: &[&str],
        looked_up: &BTreeMap<u32, Option<String>>,
    ) -> BTreeMap<u32, String> {
        let mut out = BTreeMap::new();
        // `order` is best first; apply worst first so the best wins.
        let (best, rest) = match order.split_first() {
            Some((b, r)) => (Some(*b), r),
            None => (None, &[][..]),
        };
        for ns in rest.iter().rev() {
            if let Some(c) = self.crawls.get(*ns) {
                out.extend(c.names.iter().map(|(k, v)| (*k, v.clone())));
            }
        }
        for (id, name) in looked_up {
            if let Some(n) = name {
                out.insert(*id, n.clone());
            }
        }
        if let Some(c) = best.and_then(|b| self.crawls.get(b)) {
            out.extend(c.names.iter().map(|(k, v)| (*k, v.clone())));
        }
        out
    }

    /// Every known vendor sell price, the namespaces of `order` best first (Forever's price
    /// wins over Classic Era's for the same item).
    pub fn merged_prices(&self, order: &[&str]) -> BTreeMap<u32, u32> {
        let mut out = BTreeMap::new();
        for ns in order.iter().rev() {
            if let Some(c) = self.crawls.get(*ns) {
                out.extend(c.prices.iter().map(|(k, v)| (*k, *v)));
            }
        }
        out
    }
}

/// The search query path for the page starting at item ID `from`.
pub fn search_path(from: u32) -> String {
    format!("/data/wow/search/item?orderby=id&id=%5B{from},%5D&_pageSize={PAGE_SIZE}&_page=1")
}

/// One search page (asked for as page 1 of the IDs from the cursor on). Names are a string or
/// a map of locales (en_GB, then en_US, then any); entries without an ID or a name are skipped.
/// Pages follow when the answer holds a full `PAGE_SIZE` of results (named or not) or counts
/// more than one page (`pageCount`).
pub fn parse_page(v: &Value) -> Page {
    let Some(results) = v.get("results").and_then(Value::as_array) else {
        return Page::default();
    };
    let max_id = results
        .iter()
        .filter_map(|r| r.get("data")?.get("id")?.as_u64())
        .filter_map(|id| u32::try_from(id).ok())
        .max();
    // A full page means more may follow (the first Actions run showed a full page with a
    // `pageCount` that didn't say so); a short one is the last.
    let more = results.len() >= PAGE_SIZE
        || v.get("pageCount")
            .and_then(Value::as_u64)
            .is_some_and(|n| n > 1);
    let names = results
        .iter()
        .filter_map(|r| {
            let data = r.get("data")?;
            let id = u32::try_from(data.get("id")?.as_u64()?).ok()?;
            let name = match data.get("name")? {
                Value::String(s) => s.clone(),
                Value::Object(m) => ["en_GB", "en_US"]
                    .iter()
                    .find_map(|l| m.get(*l).and_then(Value::as_str))
                    .or_else(|| m.values().find_map(Value::as_str))?
                    .to_string(),
                _ => return None,
            };
            let name = name.trim().to_string();
            (!name.is_empty()).then_some((id, name))
        })
        .collect();
    let prices = results
        .iter()
        .filter_map(|r| {
            let data = r.get("data")?;
            let id = u32::try_from(data.get("id")?.as_u64()?).ok()?;
            let price = u32::try_from(data.get("sell_price")?.as_u64()?).ok()?;
            Some((id, price))
        })
        .collect();
    Page {
        names,
        prices,
        max_id,
        more,
    }
}

/// The addon's `ItemNames.lua`: `ns.ItemNamesData = { version, generated, chunks = { function(t)
/// t[id] = name ... end, ... } }`. Each chunk fills the names table it is given; split so no
/// function passes Lua 5.1's constant limit. Its tail is the one `sync` checks for.
pub fn lua_data(names: &BTreeMap<u32, String>, now: i64) -> String {
    let mut out = String::new();
    let _ = writeln!(
        out,
        "-- Generated by better-ah-companion (spec #452). Do not edit."
    );
    let _ = writeln!(
        out,
        "-- Every Forever item's name by item ID, for finding an item by name."
    );
    let _ = writeln!(out, "local _, ns = ...");
    let _ = writeln!(out, "ns.ItemNamesData = {{");
    let _ = writeln!(out, "  version = {VERSION},");
    let _ = writeln!(out, "  generated = {now},");
    let _ = writeln!(out, "  count = {},", names.len());
    let _ = writeln!(out, "  chunks = {{");
    let all: Vec<_> = names.iter().collect();
    for chunk in all.chunks(CHUNK) {
        let _ = writeln!(out, "    function(t)");
        for (id, name) in chunk {
            let _ = writeln!(out, "      t[{id}] = {}", lua_string(name));
        }
        let _ = writeln!(out, "    end,");
    }
    let _ = writeln!(out, "  }},");
    let _ = writeln!(out, "}}");
    out
}

/// The addon's `VendorSell.lua` (#491): `ns.VendorSellData = { version, generated, count,
/// chunks = { function(t) t[id] = copper ... end, ... } }`, every item's vendor sell price in
/// copper, chunked like `ItemNames.lua` (each entry takes two constants or fewer). Items a
/// vendor won't buy (0) are left out.
pub fn sell_lua(prices: &BTreeMap<u32, u32>, now: i64) -> String {
    let prices: BTreeMap<u32, u32> = prices
        .iter()
        .filter(|(_, p)| **p > 0)
        .map(|(k, v)| (*k, *v))
        .collect();
    let mut out = String::new();
    let _ = writeln!(
        out,
        "-- Generated by better-ah-companion (spec #489). Do not edit."
    );
    let _ = writeln!(
        out,
        "-- Every Forever item's vendor sell price in copper by item ID, for vendor flipping."
    );
    let _ = writeln!(out, "local _, ns = ...");
    let _ = writeln!(out, "ns.VendorSellData = {{");
    let _ = writeln!(out, "  version = {SELL_VERSION},");
    let _ = writeln!(out, "  generated = {now},");
    let _ = writeln!(out, "  count = {},", prices.len());
    let _ = writeln!(out, "  chunks = {{");
    let all: Vec<_> = prices.iter().collect();
    for chunk in all.chunks(CHUNK) {
        let _ = writeln!(out, "    function(t)");
        for (id, price) in chunk {
            let _ = writeln!(out, "      t[{id}] = {price}");
        }
        let _ = writeln!(out, "    end,");
    }
    let _ = writeln!(out, "  }},");
    let _ = writeln!(out, "}}");
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn page(ids: std::ops::RangeInclusive<u32>, more: bool) -> Page {
        Page {
            names: ids.clone().map(|i| (i, format!("Item {i}"))).collect(),
            prices: Vec::new(),
            max_id: Some(*ids.end()),
            more,
        }
    }

    #[test]
    fn reads_string_and_locale_names() {
        let v = json!({ "pageCount": 1, "results": [
            { "data": { "id": 279271, "name": { "en_US": "Felblood US", "en_GB": "Felblood Soul Bag" } } },
            { "data": { "id": 7, "name": "Plain" } },
            { "data": { "id": 8, "name": { "de_DE": "Nur Deutsch" } } },
            { "data": { "id": 9, "name": "  " } },
            { "data": { "name": "No id" } },
        ]});
        let p = parse_page(&v);
        assert_eq!(
            p.names,
            vec![
                (279271, "Felblood Soul Bag".to_string()),
                (7, "Plain".to_string()),
                (8, "Nur Deutsch".to_string()),
            ]
        );
        assert_eq!((p.max_id, p.more), (Some(279271), false));
        assert_eq!(parse_page(&json!({})), Page::default());
    }

    #[test]
    fn a_nameless_entry_does_not_end_the_crawl() {
        let v = json!({ "pageCount": 4, "results": [
            { "data": { "id": 5, "name": "A" } },
            { "data": { "id": 6, "name": "" } },
        ]});
        let mut c = Catalog::new();
        c.apply("a", &parse_page(&v), 0);
        assert_eq!(c.next_page("a", 1), Some(7));
    }

    #[test]
    fn a_full_page_goes_on_whatever_page_count_says() {
        let results: Vec<_> = (1..=PAGE_SIZE as u32)
            .map(|i| json!({ "data": { "id": i, "name": "x" } }))
            .collect();
        let p = parse_page(&json!({ "pageCount": 1, "results": results }));
        assert!(p.more);
        assert_eq!(p.max_id, Some(PAGE_SIZE as u32));
    }

    #[test]
    fn crawls_by_id_until_the_last_page_then_waits_a_week() {
        let mut c = Catalog::new();
        assert_eq!(c.next_page("static-forever", 100), Some(0));
        c.apply("static-forever", &page(1..=3, true), 100);
        assert_eq!(c.next_page("static-forever", 100), Some(4));
        c.apply("static-forever", &page(4..=5, false), 200);
        assert_eq!(c.next_page("static-forever", 300), None);
        assert_eq!(c.next_page("static-forever", 200 + RECRAWL_SECS), Some(0));
        assert_eq!(
            c.crawls["static-forever"].names.len(),
            5,
            "names stay for the recrawl"
        );
    }

    #[test]
    fn an_empty_or_stuck_page_ends_the_crawl() {
        let mut c = Catalog::new();
        c.apply("a", &Page::default(), 10);
        assert_eq!(c.next_page("a", 11), None);
        let mut c = Catalog::new();
        c.next_page("b", 0);
        c.crawls.get_mut("b").unwrap().next = 50;
        c.apply("b", &page(1..=3, true), 10);
        assert_eq!(c.next_page("b", 11), None);
    }

    #[test]
    fn forever_names_beat_lookups_which_beat_classic() {
        let mut c = Catalog::new();
        let one = |id: u32, n: &str| Page {
            names: vec![(id, n.to_string())],
            prices: Vec::new(),
            max_id: Some(id),
            more: false,
        };
        c.apply("forever", &one(1, "F1"), 0);
        c.apply(
            "classic",
            &Page {
                names: vec![(1, "C1".into()), (2, "C2".into()), (3, "C3".into())],
                prices: Vec::new(),
                max_id: Some(3),
                more: false,
            },
            0,
        );
        let mut looked = BTreeMap::new();
        looked.insert(2, Some("L2".to_string()));
        looked.insert(4, None);
        let m = c.merged(&["forever", "classic"], &looked);
        assert_eq!(
            m.into_iter().collect::<Vec<_>>(),
            vec![(1, "F1".into()), (2, "L2".into()), (3, "C3".into())]
        );
    }

    #[test]
    fn writes_the_lua_file_sync_accepts_in_chunks() {
        let mut names = BTreeMap::new();
        names.insert(279271, "Felblood \"Soul\" Bag".to_string());
        for i in 1..=(CHUNK as u32) {
            names.insert(i, "x".to_string());
        }
        let lua = lua_data(&names, 5);
        assert!(lua.starts_with("-- Generated by better-ah-companion"));
        assert!(lua.contains("\nlocal _, ns = ...\nns.ItemNamesData = {\n"));
        assert!(lua.contains("      t[279271] = \"Felblood \\\"Soul\\\" Bag\"\n"));
        assert_eq!(lua.matches("    function(t)\n").count(), 2);
        assert!(lua.ends_with("\n  },\n}\n"));
        assert!(lua_data(&BTreeMap::new(), 5).ends_with("\n  },\n}\n"));
    }

    #[test]
    fn search_path_starts_at_the_cursor() {
        assert_eq!(
            search_path(42),
            "/data/wow/search/item?orderby=id&id=%5B42,%5D&_pageSize=1000&_page=1"
        );
    }

    #[test]
    fn reads_sell_prices_and_skips_missing_ones() {
        let v = json!({ "results": [
            { "data": { "id": 14047, "name": "Runecloth", "sell_price": 400 } },
            { "data": { "id": 2, "name": "Free", "sell_price": 0 } },
            { "data": { "id": 3, "name": "No price" } },
            { "data": { "id": 4, "name": "Odd", "sell_price": "12" } },
        ]});
        assert_eq!(parse_page(&v).prices, vec![(14047, 400), (2, 0)]);
    }

    #[test]
    fn forever_prices_beat_classic_and_survive_the_cache() {
        let mut c = Catalog::new();
        let priced = |list: Vec<(u32, u32)>| Page {
            names: Vec::new(),
            prices: list,
            max_id: Some(9),
            more: false,
        };
        c.apply("forever", &priced(vec![(1, 25000), (3, 0)]), 0);
        c.apply("classic", &priced(vec![(1, 100), (2, 7), (3, 50)]), 0);
        let m = c.merged_prices(&["forever", "classic"]);
        assert_eq!(
            m.clone().into_iter().collect::<Vec<_>>(),
            vec![(1, 25000), (2, 7), (3, 0)]
        );
        // Forever's 0 (no vendor buys it) beats Classic's price and leaves it out of the file.
        let lua = sell_lua(&m, 1);
        assert!(lua.contains("t[2] = 7\n") && !lua.contains("t[3]"));
        assert!(lua.contains("  count = 2,\n"));
        // A cache written before prices were kept still reads.
        let old: Crawl =
            serde_json::from_value(json!({ "names": {}, "next": 0, "done_at": null })).unwrap();
        assert!(old.prices.is_empty());
    }

    #[test]
    fn writes_the_vendor_sell_file_in_chunks() {
        let mut prices = BTreeMap::new();
        for i in 1..=(CHUNK as u32 + 1) {
            prices.insert(i, i * 10);
        }
        let lua = sell_lua(&prices, 5);
        assert!(lua.contains("\nlocal _, ns = ...\nns.VendorSellData = {\n"));
        assert!(lua.contains("      t[3] = 30\n"));
        assert_eq!(lua.matches("    function(t)\n").count(), 2);
        assert!(lua.ends_with("\n  },\n}\n"));
    }

    #[test]
    fn a_version_2_cache_keeps_its_names_and_crawls_again() {
        let mut c = Catalog::new();
        c.version = 2;
        c.apply("forever", &page(1..=3, false), 10);
        let c = c.upgraded();
        assert_eq!(c.version, STATE_VERSION);
        assert_eq!(c.crawls["forever"].names.len(), 3);
        let mut c = c;
        assert_eq!(c.next_page("forever", 11), Some(0));
        let mut old = Catalog::new();
        old.version = 1;
        old.apply("forever", &page(1..=3, false), 10);
        assert!(old.upgraded().crawls.is_empty());
    }
}
