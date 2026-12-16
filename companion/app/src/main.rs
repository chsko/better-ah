//! Better AH companion (spec #215).
//!
//! `better-ah-companion collect` runs on GitHub Actions: it reads Blizzard's Forever
//! auction house export, updates the rolling stats and writes the Pages site.
//! `sync`, `install` and `uninstall` run on the player's PC: they copy the addon's data file
//! from the Pages site into the BetterAH folder, by hand or from a scheduled task (#220).

mod console;
mod install;
mod sync;

use std::env;
use std::fs;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::process::ExitCode;
use std::time::{Duration, SystemTime};

use bah_core::export::{lua_data, page_files};
use bah_core::items::{self, ItemInfo};
use bah_core::market::MarketTable;
use bah_core::{Applied, Snapshot, Stats};
use base64::Engine;
use flate2::read::GzDecoder;
use flate2::write::GzEncoder;
use flate2::Compression;
use serde_json::Value;

/// Most item names looked up per run, to stay far below the API's hourly quota.
const NAME_LOOKUPS_PER_RUN: usize = 1500;
/// Longest time a run spends on name lookups.
const NAME_LOOKUP_TIME: Duration = Duration::from_secs(6 * 60);
/// Name lookups also stop this long after the run started (after a backfill, #372), leaving
/// time to save inside the job's 20-minute limit.
const NAME_LOOKUP_UNTIL: Duration = Duration::from_secs(12 * 60);
/// Where item names come from, in order. Forever's own static data lacks many items (#219),
/// so items it lacks are looked up in Classic Era's, which shares item IDs with Classic.
const NAME_NAMESPACES: [&str; 2] = ["static-forever", "static-classic1x"];
/// The backfill (#372) stops this long after the run started, leaving time for name lookups
/// and saving inside the job's 20-minute limit.
const BACKFILL_UNTIL: Duration = Duration::from_secs(9 * 60);
/// Forever AH asks for about one request a second.
const BACKFILL_PACE: Duration = Duration::from_millis(1100);
const FOREVER_AH: &str = "https://forever-ah.com";
/// Longest time a run reads forever-ah's market table (#537, #543); the next run carries on.
const MARKET_TIME: Duration = Duration::from_secs(5 * 60);
/// The cached market table feeds `prices.json` while it is at most this much older than the
/// Blizzard export (seconds); after that the export's own prices are used.
const MARKET_RECENT: i64 = 2 * 3600;
/// Longest time a run spends crawling the item name list (#453).
const CATALOG_TIME: Duration = Duration::from_secs(3 * 60);
/// The crawl also stops this long after the run started, leaving time to save.
const CATALOG_UNTIL: Duration = Duration::from_secs(12 * 60);

type Res<T> = Result<T, String>;

fn main() -> ExitCode {
    let args: Vec<String> = env::args().skip(1).collect();
    let result = match args.first().map(String::as_str) {
        Some("collect") => Collect::from_args(&args[1..]).and_then(|c| c.run()),
        Some("sync") => sync::parse_sync_args(&args[1..]).and_then(|a| {
            // Only a sell times failure fails the run; a price history error is reported.
            let mut result = Ok(());
            for (i, (name, out)) in sync::sync_all(&sync::Http, &a.url, &a.target).into_iter().enumerate() {
                match out {
                    Ok(sync::Outcome::Written(n)) => println!("updated {} ({n} bytes)", a.target.join(name).display()),
                    Ok(sync::Outcome::Unchanged) => println!("{} is up to date", a.target.join(name).display()),
                    Err(e) if i == 0 => result = Err(format!("{name}: {e}")),
                    Err(e) => eprintln!("warning: {name}: {e}"),
                }
            }
            result
        }),
        Some("install") => sync::parse_sync_args(&args[1..]).and_then(|a| {
            install::install(&a.url, &a.target)?;
            println!(
                "Installed the \"{}\" task: it syncs {} hourly and at logon. Log: %LOCALAPPDATA%\\better-ah-companion\\sync.log",
                install::TASK_NAME,
                a.target.display()
            );
            Ok(())
        }),
        Some("uninstall") => install::uninstall().map(|()| println!("Removed the \"{}\" task.", install::TASK_NAME)),
        Some("--version") => {
            println!("better-ah-companion {}", env!("CARGO_PKG_VERSION"));
            Ok(())
        }
        // Double-clicked in Explorer (#382): explain instead of flashing the usage and closing.
        None if console::is_own_window() => {
            console::explain_and_wait();
            Ok(())
        }
        _ => Err(USAGE.to_string()),
    };
    match result {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("error: {e}");
            ExitCode::FAILURE
        }
    }
}

const USAGE: &str =
    "usage: better-ah-companion collect --out <dir> --cache <dir> [--pages-url <url>] [--publish]
       better-ah-companion sync [--target <BetterAH folder>] [--url <data file url>]
       better-ah-companion install [--target <BetterAH folder>] [--url <data file url>]
       better-ah-companion uninstall

sync copies the sell times and price history data files into the BetterAH folder (default
%USERPROFILE%\\better-ah\\BetterAH). install copies the app to
%LOCALAPPDATA%\\better-ah-companion and adds a scheduled task that syncs hourly and at logon.

collect: --publish writes the site even when there is no new export, so a code
change goes live without waiting for one.

Environment: BLIZZARD_CLIENT_ID, BLIZZARD_CLIENT_SECRET (required),
REGION (eu), RULESET (2), HOUSE (114), MARKET (/Normal/Horde),
FOREVER_AH_HOUSE (22: the same house's key on forever-ah.com, whose price history fills the
hours before collection started; empty to skip).";

struct Collect {
    out: PathBuf,
    cache: PathBuf,
    pages_url: Option<String>,
    /// Write the site even without a new export (after a code change).
    publish: bool,
    region: String,
    ruleset: String,
    house: String,
    market: String,
    /// The house's key on forever-ah.com, or empty to skip the backfill.
    forever_ah_house: String,
}

impl Collect {
    fn from_args(args: &[String]) -> Res<Collect> {
        let mut out = None;
        let mut cache = None;
        let mut pages_url = None;
        let mut publish = false;
        let mut it = args.iter();
        while let Some(a) = it.next() {
            let mut value = || it.next().cloned().ok_or(format!("{a} needs a value"));
            match a.as_str() {
                "--out" => out = Some(PathBuf::from(value()?)),
                "--cache" => cache = Some(PathBuf::from(value()?)),
                "--pages-url" => pages_url = Some(value()?.trim_end_matches('/').to_string()),
                "--publish" => publish = true,
                _ => return Err(format!("unknown argument {a}\n\n{USAGE}")),
            }
        }
        Ok(Collect {
            out: out.ok_or(USAGE)?,
            cache: cache.ok_or(USAGE)?,
            pages_url,
            publish,
            region: env_or("REGION", "eu"),
            ruleset: env_or("RULESET", "2"),
            house: env_or("HOUSE", "114"),
            // Better AH's market key for this house (ADR 0005).
            market: env_or("MARKET", "/Normal/Horde"),
            forever_ah_house: env_or("FOREVER_AH_HOUSE", "22"),
        })
    }

    fn run(&self) -> Res<()> {
        // One clock reading for the whole run, so pruning and ranking agree on the hour.
        let now = system_to_unix(SystemTime::now());
        let started = std::time::Instant::now();
        let api = Api::connect(&self.region)?;
        let base = format!("/data/wow/ruleset/{}/auctions/{}", self.ruleset, self.house);
        let house = api.dynamic(&base)?;
        let commodities = api.dynamic(&format!("{base}/commodities"))?;
        let exported_at = house.modified.ok_or_else(|| match &house.modified_raw {
            Some(raw) => format!(
                "the house export's Last-Modified header {raw:?} can't be parsed; can't tell exports apart"
            ),
            None => "the house export has no Last-Modified header; can't tell exports apart".into(),
        })?;
        let commodities_at = commodities.modified.unwrap_or(exported_at);
        let next = Snapshot::from_api(exported_at, commodities_at, &house.body, &commodities.body);
        println!(
            "export at={} listings={}",
            httpdate::fmt_http_date(unix_to_system(exported_at)),
            next.listings.len()
        );

        let state_path = self.cache.join("state.json.gz");
        let prev_path = self.cache.join("snapshot.json.gz");
        let mut stats = self.load_stats(&state_path)?;
        let prev: Option<Snapshot> = read_gz_json(&prev_path)?;

        if let Some((auctions, commodities)) = prev
            .as_ref()
            .and_then(|p| bah_core::infer::breakdown(p, &next))
        {
            println!("auctions {auctions:?}");
            println!("commodities {commodities:?}");
        }
        let applied = stats.apply(prev.as_ref(), &next);
        println!("applied {applied:?}");
        // Prices and supply come from forever-ah (#537); the export above only adds sales
        // (and prices for the hours forever-ah has not covered).
        let market_path = self.cache.join("market.json.gz");
        let mut market: Option<MarketTable> = read_gz_json(&market_path).unwrap_or(None);
        let fresh = self.market_table(
            stats.last_market,
            &self.cache.join("market-partial.json.gz"),
        );
        let market_changed = fresh.is_some();
        if let Some(table) = fresh {
            println!(
                "forever-ah market as_of={} rows={}",
                table.as_of,
                stats.apply_market(&table)
            );
            market = Some(table);
        }
        // Even without a new export, nothing older than 30 days may stay published.
        let expired = stats.prune_at(now);
        let backfilled = self.backfill(&mut stats, now, started);
        if applied == Applied::Repeated
            && !market_changed
            && !expired
            && !backfilled
            && !self.publish
        {
            set_output("changed", "false");
            return Ok(());
        }
        if applied != Applied::Repeated {
            self.lookup_names(&api, &mut stats, started);
        }
        let catalog_path = self.cache.join("catalog.json.gz");
        let mut catalog = match read_gz_json::<bah_core::catalog::Catalog>(&catalog_path) {
            Ok(Some(c)) => c.upgraded(),
            Ok(None) => bah_core::catalog::Catalog::new(),
            // A bad cache file only costs a fresh crawl.
            Err(e) => {
                println!("item names: starting over ({e})");
                bah_core::catalog::Catalog::new()
            }
        };
        crawl_catalog(&api, &mut catalog, now, started);

        fs::create_dir_all(&self.cache).map_err(|e| format!("cache dir: {e}"))?;
        fs::create_dir_all(&self.out).map_err(|e| format!("out dir: {e}"))?;
        write_gz_json(&state_path, &stats)?;
        write_gz_json(&catalog_path, &catalog)?;
        if applied != Applied::Repeated {
            write_gz_json(&prev_path, &next)?;
        }
        if market_changed {
            if let Some(table) = &market {
                write_gz_json(&market_path, table)?;
            }
        }
        fs::copy(&state_path, self.out.join("state.json.gz"))
            .map_err(|e| format!("copy state: {e}"))?;
        let files = page_files(&stats, now, &self.market);
        fs::create_dir_all(self.out.join("items")).map_err(|e| format!("items dir: {e}"))?;
        let mut page_bytes = 0;
        for (path, value) in &files {
            let text = value.to_string();
            page_bytes += text.len();
            fs::write(self.out.join(path), text).map_err(|e| format!("{path}: {e}"))?;
        }
        // The desktop app's price alerts (#394): forever-ah's latest lowest listings (#537)
        // while they are recent, else the latest export's, so alerts never freeze on an old table.
        let recent = market.as_ref().filter(|t| {
            !self.forever_ah_house.is_empty() && t.as_of >= next.exported_at - MARKET_RECENT
        });
        let prices = match recent {
            Some(table) => bah_core::prices::market_json(table, &self.market),
            None => {
                let shown = bah_core::prices::current(applied, prev.as_ref(), &next);
                bah_core::prices::prices_json(shown, &self.market)
            }
        }
        .to_string();
        fs::write(self.out.join("prices.json"), &prices)
            .map_err(|e| format!("prices.json: {e}"))?;
        let names = bah_core::prices::names_json(&stats.names).to_string();
        fs::write(self.out.join("names.json"), &names).map_err(|e| format!("names.json: {e}"))?;
        println!(
            "prices.json bytes={} names.json bytes={}",
            prices.len(),
            names.len()
        );
        let lua = lua_data(&stats, now, &self.market);
        fs::write(self.out.join("SellTimes.lua"), &lua)
            .map_err(|e| format!("SellTimes.lua: {e}"))?;
        let history = bah_core::history::lua_data(&stats, now, &self.market);
        fs::write(self.out.join("PriceHistory.lua"), &history)
            .map_err(|e| format!("PriceHistory.lua: {e}"))?;
        let snipe = bah_core::snipe::lua_data(&stats, now, &self.market);
        fs::write(self.out.join("SnipeTimes.lua"), &snipe)
            .map_err(|e| format!("SnipeTimes.lua: {e}"))?;
        println!(
            "page items={} bytes={page_bytes} addon file bytes={} price history bytes={} snipe times bytes={}",
            files.len() - 1,
            lua.len(),
            history.len(),
            snipe.len()
        );
        let all_names = catalog.merged(&NAME_NAMESPACES, &stats.names);
        let item_names = bah_core::catalog::lua_data(&all_names, now);
        fs::write(self.out.join("ItemNames.lua"), &item_names)
            .map_err(|e| format!("ItemNames.lua: {e}"))?;
        println!("item names={} bytes={}", all_names.len(), item_names.len());
        // Vendor sell prices for vendor flipping (#491).
        let sell = catalog.merged_prices(&NAME_NAMESPACES);
        let sell_lua = bah_core::catalog::sell_lua(&sell, now);
        fs::write(self.out.join("VendorSell.lua"), &sell_lua)
            .map_err(|e| format!("VendorSell.lua: {e}"))?;
        println!("vendor prices={} bytes={}", sell.len(), sell_lua.len());
        fs::write(self.out.join("index.html"), INDEX_HTML).map_err(|e| format!("index: {e}"))?;
        fs::write(self.out.join(".nojekyll"), "").map_err(|e| format!(".nojekyll: {e}"))?;
        println!(
            "items={} rows={}",
            stats.items.len(),
            stats.items.values().map(Vec::len).sum::<usize>()
        );
        set_output("changed", "true");
        Ok(())
    }

    /// Stats from the Actions cache, else from the published site, else empty. Anything
    /// but a clean 404 from the site is an error, so a hiccup never wipes 30 days.
    fn load_stats(&self, cached: &Path) -> Res<Stats> {
        if let Some(s) = read_gz_json::<Stats>(cached)? {
            println!("stats from cache");
            return check_version(s);
        }
        let Some(url) = &self.pages_url else {
            println!("no cache and no --pages-url: starting fresh");
            return Ok(Stats::new());
        };
        match agent().get(&format!("{url}/state.json.gz")).call() {
            Ok(resp) => {
                let mut bytes = Vec::new();
                resp.into_reader()
                    .read_to_end(&mut bytes)
                    .map_err(|e| format!("read published stats: {e}"))?;
                // The HTTP client may already have undone the gzip.
                let s: Stats = if bytes.starts_with(&[0x1f, 0x8b]) {
                    serde_json::from_reader(GzDecoder::new(&bytes[..]))
                } else {
                    serde_json::from_slice(&bytes)
                }
                .map_err(|e| format!("parse published stats: {e}"))?;
                println!("stats from {url}");
                check_version(s)
            }
            Err(ureq::Error::Status(404, _)) => {
                println!("nothing published yet: starting fresh");
                Ok(Stats::new())
            }
            Err(e) => Err(format!("download published stats: {e}")),
        }
    }

    /// Fills the hours before collection started with Forever AH's price history (#372), a
    /// few hundred items per run, most sold first. Returns whether the stats changed.
    fn backfill(&self, stats: &mut Stats, now: i64, started: std::time::Instant) -> bool {
        if self.forever_ah_house.is_empty() {
            return false;
        }
        stats.start_backfill_round();
        if stats.finish_backfill_if_done(now) {
            return false;
        }
        let Some((from, to)) = bah_core::backfill::span(stats, now) else {
            return false;
        };
        let (from, to) = (
            bah_core::backfill::format_utc(from),
            bah_core::backfill::format_utc(to),
        );
        let agent = ureq::AgentBuilder::new()
            .timeout_connect(Duration::from_secs(10))
            .timeout(Duration::from_secs(20))
            .build();
        let mut done = 0usize;
        let mut rows = 0usize;
        let mut last: Option<std::time::Instant> = None;
        for item in stats.backfill_todo() {
            if started.elapsed() > BACKFILL_UNTIL {
                break;
            }
            if let Some(t) = last {
                if let Some(wait) = BACKFILL_PACE.checked_sub(t.elapsed()) {
                    std::thread::sleep(wait);
                }
            }
            last = Some(std::time::Instant::now());
            let url = format!(
                "{FOREVER_AH}/v1/houses/{}/items/{item}/history?resolution=hour&from={from}&to={to}",
                self.forever_ah_house
            );
            match agent.get(&url).call() {
                Ok(resp) => match resp.into_json::<Value>() {
                    Ok(body) => {
                        let got = bah_core::backfill::rows_from_history(&body);
                        rows += stats.backfill(item, &got, now);
                    }
                    // A body that won't parse won't parse next time either: skip the item.
                    Err(e) => println!("backfill skipped item {item}: {e}"),
                },
                // Too many requests: try again next run.
                Err(ureq::Error::Status(429, _)) => {
                    println!("backfill stopped: item {item}: HTTP 429");
                    break;
                }
                // Forever AH doesn't know the item or refuses it: nothing to fill.
                Err(ureq::Error::Status(code, _)) if (400..500).contains(&code) => {
                    println!("backfill skipped item {item}: HTTP {code}");
                }
                Err(e) => {
                    println!("backfill stopped: item {item}: {}", status_only(&e));
                    break;
                }
            }
            stats.mark_backfilled(item);
            done += 1;
        }
        let finished = stats.finish_backfill_if_done(now);
        println!(
            "backfill items={done} rows={rows} left={} finished={finished}",
            stats.backfill_todo().len()
        );
        done > 0 || finished
    }

    /// forever-ah's whole market table when its snapshot is newer than `after` (#537) and this
    /// run read its last page. Pages come slowly (12-14 s each), so a run reads for at most
    /// [`MARKET_TIME`] and keeps the partial table in `partial_path` for the next run to carry
    /// on (#543). `None` when there is nothing new, no house is set, or the table isn't complete.
    fn market_table(&self, after: Option<i64>, partial_path: &Path) -> Option<MarketTable> {
        if self.forever_ah_house.is_empty() {
            return None;
        }
        let agent = ureq::AgentBuilder::new()
            .timeout_connect(Duration::from_secs(10))
            .timeout(Duration::from_secs(45))
            .build();
        let mut table = bah_core::market::resume(read_gz_json(partial_path).unwrap_or(None), after);
        // Keeps what this run read for the next one; even a run that publishes nothing must then
        // save the cache.
        let keep = |table: &MarketTable| {
            println!(
                "forever-ah market: {} of {} rows read, next run carries on",
                table.next, table.total
            );
            match fs::create_dir_all(&self.cache)
                .map_err(|e| e.to_string())
                .and_then(|()| write_gz_json(partial_path, table))
            {
                Ok(()) => set_output("save_cache", "true"),
                Err(e) => println!("forever-ah market: can't keep the partial table: {e}"),
            }
        };
        let mut restarted = false;
        let begun = std::time::Instant::now();
        let mut tries = 0;
        let mut last: Option<std::time::Instant> = None;
        while !table.complete() {
            if begun.elapsed() > MARKET_TIME {
                keep(&table);
                return None;
            }
            if let Some(t) = last {
                if let Some(wait) = BACKFILL_PACE.checked_sub(t.elapsed()) {
                    std::thread::sleep(wait);
                }
            }
            last = Some(std::time::Instant::now());
            let offset = table.next;
            let url = format!(
                "{FOREVER_AH}/v1/houses/{}/market?limit={}&offset={offset}",
                self.forever_ah_house,
                bah_core::market::PAGE_SIZE,
            );
            let got = match agent.get(&url).call() {
                Ok(resp) => resp
                    .into_json::<Value>()
                    .ok()
                    .and_then(|b| bah_core::market::parse_page(&b)),
                Err(e) => {
                    println!("forever-ah market offset {offset}: {}", status_only(&e));
                    None
                }
            };
            let Some(got) = got else {
                // "server busy" comes back as a body without rows: wait and retry a few times.
                tries += 1;
                if tries > 5 {
                    println!("forever-ah market: giving up at offset {offset}");
                    keep(&table);
                    return None;
                }
                std::thread::sleep(Duration::from_secs(3));
                continue;
            };
            tries = 0;
            if after.is_some_and(|t| got.as_of <= t) {
                println!("forever-ah market: no new snapshot");
                return None;
            }
            if !table.add(offset, got) {
                // Once per run: a cached older first page could otherwise make it loop.
                if restarted {
                    println!("forever-ah market: snapshot changed again, next run");
                    return None;
                }
                restarted = true;
                println!("forever-ah market: new snapshot while reading, starting over");
            }
        }
        let _ = fs::remove_file(partial_path);
        let distinct: std::collections::BTreeSet<u32> = table.rows.iter().map(|r| r.item).collect();
        if distinct.len() != table.total as usize {
            println!(
                "forever-ah market: {} distinct items of {} (paging by name shifted)",
                distinct.len(),
                table.total
            );
        }
        Some(table)
    }

    fn lookup_names(&self, api: &Api, stats: &mut Stats, run_started: std::time::Instant) {
        stats.forget_missing_names(NAME_NAMESPACES.len() as u32);
        // New items first, then items named before details were kept (#413).
        let mut todo = stats.unnamed();
        todo.extend(stats.undetailed());
        let mut done = 0;
        let started = std::time::Instant::now();
        for item in todo.into_iter().take(NAME_LOOKUPS_PER_RUN) {
            // Leave time to save the run well inside the job's 20-minute limit.
            if started.elapsed() > NAME_LOOKUP_TIME || run_started.elapsed() > NAME_LOOKUP_UNTIL {
                println!("name lookups stopped: time is up");
                break;
            }
            match api.item(item) {
                Ok(found) => {
                    match found {
                        Some((name, info)) => {
                            stats.names.insert(item, Some(name));
                            stats.details.insert(item, info);
                        }
                        None => {
                            stats.names.insert(item, None);
                        }
                    }
                    done += 1;
                }
                Err(e) => {
                    println!("name lookups stopped: {e}");
                    break;
                }
            }
        }
        println!(
            "names looked up={done} still unnamed={} undetailed={}",
            stats.unnamed().len(),
            stats.undetailed().len()
        );
    }
}

/// Crawls Blizzard's item search for every item name (#453), a few pages per run in each
/// static namespace, Forever's first. A failed page stops the crawl until the next run.
fn crawl_catalog(
    api: &Api,
    catalog: &mut bah_core::catalog::Catalog,
    now: i64,
    run_started: std::time::Instant,
) {
    let started = std::time::Instant::now();
    for ns in NAME_NAMESPACES {
        let mut pages = 0;
        let mut items = 0;
        while let Some(from) = catalog.next_page(ns, now) {
            if started.elapsed() > CATALOG_TIME || run_started.elapsed() > CATALOG_UNTIL {
                println!("item names {ns}: time is up at id {from}");
                break;
            }
            let path = bah_core::catalog::search_path(from);
            // A failed page ends this namespace's crawl for the run; the next namespace still
            // runs (Classic Era's list covers shared IDs if Forever's search is missing, #452).
            let page = match api.get(&path, &format!("{ns}-{}", api.region)) {
                Ok(resp) => match resp.into_json::<Value>() {
                    Ok(v) => bah_core::catalog::parse_page(&v),
                    Err(e) => {
                        println!("item names {ns}: page at id {from} unreadable: {e}");
                        break;
                    }
                },
                Err(e) if matches!(*e, ureq::Error::Status(429, _)) => {
                    println!("item names {ns}: page at id {from}: HTTP 429, stopping");
                    return;
                }
                Err(e) => {
                    println!("item names {ns}: page at id {from}: {}", status_only(&e));
                    break;
                }
            };
            if from == 0 && page.names.is_empty() {
                println!("item names {ns}: the search answered no items");
            }
            items += catalog.apply(ns, &page, now);
            pages += 1;
        }
        let c = &catalog.crawls[ns];
        println!(
            "item names {ns}: pages={pages} items={items} known={} next={} done={}",
            c.names.len(),
            c.next,
            c.done_at.is_some()
        );
    }
}

fn check_version(s: Stats) -> Res<Stats> {
    if s.version != bah_core::stats::VERSION {
        return Err(format!(
            "stats version {} but this build reads {}",
            s.version,
            bah_core::stats::VERSION
        ));
    }
    Ok(s)
}

struct Api {
    agent: ureq::Agent,
    host: String,
    region: String,
    token: String,
}

struct Fetched {
    body: Value,
    modified: Option<i64>,
    /// The raw `Last-Modified` header, for the error when it can't be parsed.
    modified_raw: Option<String>,
}

impl Api {
    fn connect(region: &str) -> Res<Api> {
        let id = env::var("BLIZZARD_CLIENT_ID").unwrap_or_default();
        let secret = env::var("BLIZZARD_CLIENT_SECRET").unwrap_or_default();
        if id.is_empty() || secret.is_empty() {
            return Err("BLIZZARD_CLIENT_ID and BLIZZARD_CLIENT_SECRET must both be set".into());
        }
        let basic = base64::engine::general_purpose::STANDARD.encode(format!("{id}:{secret}"));
        let agent = agent();
        let resp = agent
            .post(&env_or(
                "BLIZZARD_OAUTH_URL",
                "https://oauth.battle.net/token",
            ))
            .set("Authorization", &format!("Basic {basic}"))
            .send_form(&[("grant_type", "client_credentials")])
            .map_err(|e| format!("token request failed: {}", status_only(&e)))?;
        let v: Value = resp
            .into_json()
            .map_err(|e| format!("token response: {e}"))?;
        let token = v
            .get("access_token")
            .and_then(Value::as_str)
            .ok_or("token response has no access_token")?
            .to_string();
        Ok(Api {
            agent,
            // The two overrides exist for local tests against a fake server.
            host: env_or(
                "BLIZZARD_API_HOST",
                &format!("https://{region}.api.blizzard.com"),
            ),
            region: region.to_string(),
            token,
        })
    }

    fn get(&self, path: &str, namespace: &str) -> Result<ureq::Response, Box<ureq::Error>> {
        self.agent
            .get(&format!("{}{path}", self.host))
            .set("Authorization", &format!("Bearer {}", self.token))
            .set("Battlenet-Namespace", namespace)
            .call()
            .map_err(Box::new)
    }

    fn dynamic(&self, path: &str) -> Res<Fetched> {
        let resp = self
            .get(path, &format!("dynamic-forever-{}", self.region))
            .map_err(|e| format!("GET {path}: {}", status_only(&e)))?;
        let modified_raw = resp.header("Last-Modified").map(str::to_string);
        let modified = modified_raw.as_deref().and_then(parse_last_modified);
        println!(
            "fetched path={path} last_modified=\"{}\"",
            modified_raw.as_deref().unwrap_or("none")
        );
        let body: Value = serde_json::from_reader(resp.into_reader())
            .map_err(|e| format!("parse {path}: {e}"))?;
        Ok(Fetched {
            body,
            modified,
            modified_raw,
        })
    }

    /// The item's name and details (#413), `None` if no static namespace in
    /// `NAME_NAMESPACES` has it (404). Details are `None` when the entry lacks a field.
    fn item(&self, item: u32) -> Res<Option<(String, Option<ItemInfo>)>> {
        let path = format!("/data/wow/item/{item}?locale=en_GB");
        // A name without usable details is kept as a fallback while later namespaces are
        // tried, so an incomplete Forever entry doesn't leave the item without details.
        // Details from static-classic1x describe the Classic Era item.
        let mut name_only = None;
        for ns in NAME_NAMESPACES {
            match self.get(&path, &format!("{ns}-{}", self.region)) {
                Ok(resp) => {
                    // An unreadable entry is treated like a missing one, so one bad item
                    // can't stop every later lookup.
                    let v: Option<Value> = resp.into_json().ok();
                    if let Some(v) = v {
                        if let Some(name) = v.get("name").and_then(Value::as_str) {
                            match items::from_api(&v) {
                                Some(info) => return Ok(Some((name.to_string(), Some(info)))),
                                None => {
                                    name_only.get_or_insert_with(|| name.to_string());
                                }
                            }
                        }
                    }
                }
                Err(e) if matches!(*e, ureq::Error::Status(404, _)) => {}
                Err(e) => return Err(format!("item {item}: {}", status_only(&e))),
            }
        }
        Ok(name_only.map(|name| (name, None)))
    }
}

/// An error without the request URL or headers, so nothing secret reaches the log.
fn status_only(e: &ureq::Error) -> String {
    match e {
        ureq::Error::Status(code, _) => format!("HTTP {code}"),
        ureq::Error::Transport(t) => format!("transport error ({:?})", t.kind()),
    }
}

fn agent() -> ureq::Agent {
    ureq::AgentBuilder::new()
        .timeout_connect(Duration::from_secs(10))
        .timeout(Duration::from_secs(120))
        .build()
}

fn env_or(key: &str, default: &str) -> String {
    env::var(key)
        .ok()
        .filter(|v| !v.is_empty())
        .unwrap_or_else(|| default.to_string())
}

fn set_output(key: &str, value: &str) {
    if let Ok(path) = env::var("GITHUB_OUTPUT") {
        if let Ok(mut f) = fs::OpenOptions::new().append(true).create(true).open(path) {
            let _ = writeln!(f, "{key}={value}");
        }
    }
}

fn read_gz_json<T: serde::de::DeserializeOwned>(path: &Path) -> Res<Option<T>> {
    match fs::File::open(path) {
        Ok(f) => serde_json::from_reader(GzDecoder::new(f))
            .map(Some)
            .map_err(|e| format!("parse {}: {e}", path.display())),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(e) => Err(format!("open {}: {e}", path.display())),
    }
}

fn write_gz_json<T: serde::Serialize>(path: &Path, value: &T) -> Res<()> {
    let tmp = path.with_extension("tmp");
    let f = fs::File::create(&tmp).map_err(|e| format!("create {}: {e}", tmp.display()))?;
    let mut gz = GzEncoder::new(f, Compression::default());
    serde_json::to_writer(&mut gz, value).map_err(|e| format!("write {}: {e}", tmp.display()))?;
    gz.finish()
        .map_err(|e| format!("finish {}: {e}", tmp.display()))?;
    fs::rename(&tmp, path).map_err(|e| format!("rename {}: {e}", path.display()))
}

fn unix_to_system(t: i64) -> SystemTime {
    SystemTime::UNIX_EPOCH + Duration::from_secs(u64::try_from(t).unwrap_or(0))
}

/// A `Last-Modified` header as Unix seconds. Blizzard writes the day of month without a
/// leading zero ("Tue, 1 Dec 2026 07:21:50 GMT"), which strict IMF-fixdate parsing rejects,
/// so a one-digit day is padded first (#299).
fn parse_last_modified(header: &str) -> Option<i64> {
    let header = header.trim();
    let padded;
    let text = match header.split_once(", ") {
        Some((weekday, rest))
            if rest.as_bytes().first().is_some_and(u8::is_ascii_digit)
                && rest.as_bytes().get(1) == Some(&b' ') =>
        {
            padded = format!("{weekday}, 0{rest}");
            padded.as_str()
        }
        _ => header,
    };
    httpdate::parse_http_date(text).ok().map(system_to_unix)
}

fn system_to_unix(t: SystemTime) -> i64 {
    t.duration_since(SystemTime::UNIX_EPOCH)
        .map(|d| i64::try_from(d.as_secs()).unwrap_or(i64::MAX))
        .unwrap_or(0)
}

/// The sell times page (#219). It only shows the published JSON; all numbers come from `core`.
const INDEX_HTML: &str = include_str!("../site/index.html");

#[cfg(test)]
mod tests {
    use super::parse_last_modified;

    #[test]
    fn last_modified_with_two_digit_day() {
        assert_eq!(
            parse_last_modified("Mon, 30 Nov 2026 23:21:50 GMT"),
            Some(1_796_080_910)
        );
    }

    #[test]
    fn last_modified_with_one_digit_day() {
        // Blizzard's own format on the 1st-9th of the month (#299).
        assert_eq!(
            parse_last_modified("Tue, 1 Dec 2026 07:21:50 GMT"),
            Some(1_796_109_710)
        );
    }

    #[test]
    fn last_modified_other_http_date_forms_pass_through() {
        // The padding must leave asctime and RFC 850 dates alone.
        assert_eq!(
            parse_last_modified("Tue Dec  1 07:21:50 2026"),
            Some(1_796_109_710)
        );
        assert_eq!(
            parse_last_modified("Tuesday, 01-Dec-26 07:21:50 GMT"),
            Some(1_796_109_710)
        );
    }

    #[test]
    fn last_modified_garbage_is_none() {
        assert_eq!(parse_last_modified("yesterday"), None);
        assert_eq!(parse_last_modified("Tue, 1 Foo 2026 07:21:50 GMT"), None);
        assert_eq!(parse_last_modified(""), None);
    }
}
