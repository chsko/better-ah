//! Price alert files (#395), shared by the Better AH window (which edits the alerts) and the
//! tray icon (which checks them against each new export and shows Windows notifications), all in
//! `%LOCALAPPDATA%\better-ah-companion`:
//!
//! - `alerts.json`: the alerts the player set up (`Rules`), written by the window and by the
//!   tray's "Turn off alert" button.
//! - `alert-state.json`: what the checker remembers and the Recent list (`Checked`), written
//!   only by the tray.
//! - `prices.json`, `prices.etag`, `names.json`: the latest downloads from the Pages site.
//! - `sell-best.json`, `sell-best.etag`: each item's best window start from the sell-times
//!   `index.json` (#396), for the sell-window alerts.

use std::collections::{BTreeMap, HashMap};
use std::fs;
use std::path::Path;

use bah_core::alerts::{self, InvWatch, Kind, Prices, Rule, State, Toast};
use bah_core::ledger::Investment;
use serde::{Deserialize, Serialize};
use serde_json::Value;

pub const SITE: &str = "https://chsko.github.io/better-ah/";
/// How often the tray checks for a new export.
pub const CHECK_MINUTES: u64 = 15;
/// How often the tray checks the clock for sell windows.
pub const TICK_MINUTES: u64 = 5;
/// Most lines kept in the Recent list.
pub const RECENT: usize = 50;
/// names.json is fetched again after this long.
pub const NAMES_MAX_AGE_SECS: u64 = 24 * 3600;

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Rules {
    #[serde(default)]
    pub next_id: u64,
    #[serde(default)]
    pub rules: Vec<Rule>,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Recent {
    pub t: i64,
    pub title: String,
    pub body: String,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Checked {
    #[serde(default)]
    pub state: State,
    #[serde(default)]
    pub recent: Vec<Recent>,
}

fn load<T: Default + for<'de> Deserialize<'de>>(path: &Path) -> T {
    fs::read_to_string(path)
        .ok()
        .and_then(|t| serde_json::from_str(&t).ok())
        .unwrap_or_default()
}

/// Writes through a temporary file, so a reader never sees half a file.
fn save<T: Serialize>(path: &Path, v: &T) -> Result<(), String> {
    if let Some(dir) = path.parent() {
        fs::create_dir_all(dir).map_err(|e| format!("{}: {e}", dir.display()))?;
    }
    let text = serde_json::to_string(v).map_err(|e| e.to_string())?;
    save_text(path, &text)
}

/// Writes text through a temporary file named for this process, so the window and the tray
/// never share one and a reader never sees half a file.
fn save_text(path: &Path, text: &str) -> Result<(), String> {
    let tmp = path.with_extension(format!("{}.tmp", std::process::id()));
    fs::write(&tmp, text).map_err(|e| format!("{}: {e}", tmp.display()))?;
    fs::rename(&tmp, path).map_err(|e| {
        let _ = fs::remove_file(&tmp);
        format!("{}: {e}", path.display())
    })
}

/// The alerts for showing: an unreadable file shows as none.
pub fn load_rules(dir: &Path) -> Rules {
    load(&dir.join("alerts.json"))
}

/// The alerts for changing or checking: an unreadable file is an error, so it is never
/// overwritten and its ids are never reused.
pub fn try_load_rules(dir: &Path) -> Result<Rules, String> {
    let path = dir.join("alerts.json");
    match fs::read_to_string(&path) {
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(Rules::default()),
        Err(e) => Err(format!("{}: {e}", path.display())),
        Ok(t) => serde_json::from_str(&t)
            .map_err(|e| format!("{} can't be read ({e}). Fix or delete it.", path.display())),
    }
}

pub fn save_rules(dir: &Path, r: &Rules) -> Result<(), String> {
    save(&dir.join("alerts.json"), r)
}

pub fn load_checked(dir: &Path) -> Checked {
    load(&dir.join("alert-state.json"))
}

pub fn save_checked(dir: &Path, c: &Checked) -> Result<(), String> {
    save(&dir.join("alert-state.json"), c)
}

/// Adds an alert. The price is typed like the game ("38g", "1g 60s").
pub fn add(dir: &Path, item: u32, name: &str, kind: Kind, price: &str) -> Result<Rule, String> {
    let price = if kind == Kind::Window {
        0
    } else {
        alerts::parse_money(price).ok_or("Type a price like 38g, 1g 60s or 95s")?
    };
    let mut r = try_load_rules(dir)?;
    r.next_id = r
        .next_id
        .max(r.rules.iter().map(|x| x.id).max().unwrap_or(0))
        + 1;
    let rule = Rule {
        id: r.next_id,
        item,
        name: name.to_string(),
        kind,
        price,
        on: true,
    };
    r.rules.push(rule.clone());
    save_rules(dir, &r)?;
    Ok(rule)
}

/// Switches an alert on or off (None flips it). False when there is no such alert.
pub fn set_on(dir: &Path, id: u64, on: Option<bool>) -> Result<bool, String> {
    let mut r = try_load_rules(dir)?;
    let Some(rule) = r.rules.iter_mut().find(|x| x.id == id) else {
        return Ok(false);
    };
    rule.on = on.unwrap_or(!rule.on);
    save_rules(dir, &r)?;
    Ok(true)
}

pub fn delete(dir: &Path, id: u64) -> Result<(), String> {
    let mut r = try_load_rules(dir)?;
    r.rules.retain(|x| x.id != id);
    save_rules(dir, &r)
}

/// What one download gave.
pub enum Fetched {
    /// New content, with its ETag if the server sent one.
    New(String, Option<String>),
    /// Not changed since the ETag we sent.
    Same,
}

/// Downloads a URL, sending an ETag when there is one.
pub type Fetch<'a> = &'a dyn Fn(&str, Option<&str>) -> Result<Fetched, String>;

/// Downloads `url` into `file` when it changed (ETag in `<file>.etag`). `keep` turns the text
/// into what is saved; the ETag is saved last, so a failed step is retried next time. Some
/// new content, or None when unchanged.
fn refresh<T>(
    dir: &Path,
    url: &str,
    file: &str,
    fetch: Fetch,
    keep: impl FnOnce(&str) -> Result<(T, String), String>,
) -> Result<Option<(T, Option<String>)>, String> {
    let etag_path = dir.join(format!("{file}.etag"));
    let etag = fs::read_to_string(&etag_path).ok();
    let (text, tag) = match fetch(url, etag.as_deref())? {
        Fetched::Same => return Ok(None),
        Fetched::New(text, tag) => (text, tag),
    };
    let (value, saved) = keep(&text)?;
    fs::create_dir_all(dir).map_err(|e| e.to_string())?;
    save_text(&dir.join(file), &saved)?;
    Ok(Some((value, tag)))
}

fn save_etag(dir: &Path, file: &str, tag: Option<String>) -> Result<(), String> {
    let path = dir.join(format!("{file}.etag"));
    match tag {
        Some(t) => save_text(&path, &t),
        None => {
            let _ = fs::remove_file(&path);
            Ok(())
        }
    }
}

/// Each item's best window start from the sell-times `index.json` (`items: {id: [name, sold,
/// best or null]}`).
fn best_from_index(text: &str) -> Result<BTreeMap<u32, usize>, String> {
    let v: Value = serde_json::from_str(text).map_err(|e| format!("index.json: {e}"))?;
    let items = v
        .get("items")
        .and_then(Value::as_object)
        .ok_or("index.json has an unknown format")?;
    Ok(items
        .iter()
        .filter_map(|(id, row)| {
            Some((
                id.parse().ok()?,
                usize::try_from(row.get(2)?.as_u64()?).ok()?,
            ))
        })
        .filter(|&(_, b)| b < 168)
        .collect())
}

/// The cached best window starts (sell-best.json).
pub fn cached_best(dir: &Path) -> BTreeMap<u32, usize> {
    load(&dir.join("sell-best.json"))
}

/// One check, as the tray runs it every few minutes. With `prices_due` (every 15 minutes) it
/// downloads prices.json and the sell-times index when they changed and checks the price
/// alerts and investment targets against a new export. Every time it checks the sell windows
/// against the clock. Saves the state and the Recent list, and returns the notifications to
/// show. `invs` is None when the investments could not be read. `fetch(url, etag)` does the
/// HTTP. A download that fails doesn't stop the rest; its error comes back when nothing fired.
pub fn check_once(
    dir: &Path,
    now: i64,
    fetch: Fetch,
    invs: Option<&[InvWatch]>,
    prices_due: bool,
) -> Result<Vec<Toast>, String> {
    let rules = try_load_rules(dir)?.rules;
    let mut checked = load_checked(dir);
    let mut fired = Vec::new();
    let mut errors = Vec::new();
    let mut tags = Vec::new();
    if prices_due {
        let got = refresh(
            dir,
            &format!("{SITE}prices.json"),
            "prices.json",
            fetch,
            |t| {
                let v: Value = serde_json::from_str(t).map_err(|e| format!("prices.json: {e}"))?;
                let p = Prices::from_json(&v).ok_or("prices.json has an unknown format")?;
                Ok((p, t.to_string()))
            },
        );
        match got {
            Ok(Some((prices, tag))) => {
                fired.extend(alerts::check(
                    &rules,
                    invs,
                    &mut checked.state,
                    &prices,
                    now,
                ));
                tags.push(("prices.json", tag));
            }
            Ok(None) => {}
            Err(e) => errors.push(e),
        }
        let got = refresh(
            dir,
            &format!("{SITE}index.json"),
            "sell-best.json",
            fetch,
            |t| {
                let best = best_from_index(t)?;
                let saved = serde_json::to_string(&best).map_err(|e| e.to_string())?;
                Ok(((), saved))
            },
        );
        match got {
            // Saved before the windows are checked below: its ETag can go at once.
            Ok(Some(((), tag))) => {
                if let Err(e) = save_etag(dir, "sell-best.json", tag) {
                    errors.push(e);
                }
            }
            Ok(None) => {}
            Err(e) => errors.push(e),
        }
    }
    let prices = cached_prices(dir);
    fired.extend(alerts::check_windows(
        &rules,
        invs,
        &mut checked.state,
        &cached_best(dir),
        prices.as_ref(),
        now,
    ));
    let toasts = alerts::toasts(&fired);
    for f in fired.iter().rev() {
        let one = alerts::toasts(std::slice::from_ref(f));
        checked.recent.insert(
            0,
            Recent {
                t: now,
                title: one[0].title.clone(),
                body: one[0].body.clone(),
            },
        );
    }
    checked.recent.truncate(RECENT);
    save_checked(dir, &checked)?;
    // Only now: a failed check above is retried with the same export next time.
    for (file, tag) in tags {
        save_etag(dir, file, tag)?;
    }
    if toasts.is_empty() && !errors.is_empty() {
        return Err(errors.join("; "));
    }
    Ok(toasts)
}

/// names.json turned around: item name to id, for investments the addon saved without an id.
/// A name two items share is left out rather than guessed.
pub fn ids_by_name(dir: &Path) -> HashMap<String, u32> {
    let names: BTreeMap<u32, String> = load(&dir.join("names.json"));
    let mut ids: HashMap<String, Option<u32>> = HashMap::new();
    for (id, n) in names {
        ids.entry(n).and_modify(|v| *v = None).or_insert(Some(id));
    }
    ids.into_iter()
        .filter_map(|(n, id)| Some((n, id?)))
        .collect()
}

/// The open investments to watch (#396): not closed, units left, and an item id (its own, or
/// found by name). Keyed by account folder and investment id.
pub fn inv_watches(
    investments: &BTreeMap<String, Vec<Investment>>,
    ids: &HashMap<String, u32>,
) -> Vec<InvWatch> {
    investments
        .iter()
        .flat_map(|(account, list)| list.iter().map(move |i| (account, i)))
        .filter(|(_, i)| !i.closed && i.n - i.used - i.sold > 0)
        .filter_map(|(account, i)| {
            Some(InvWatch {
                key: format!("{account}/{}", i.id),
                item: i.item.or_else(|| ids.get(&i.name).copied())?,
                name: i.name.clone(),
                low: i.low,
                high: i.high,
            })
        })
        .collect()
}

/// The cached prices.json, for the window ("Lowest now").
pub fn cached_prices(dir: &Path) -> Option<Prices> {
    let text = fs::read_to_string(dir.join("prices.json")).ok()?;
    Prices::from_json(&serde_json::from_str(&text).ok()?)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::RefCell;

    fn tmp(name: &str) -> std::path::PathBuf {
        let d = std::env::temp_dir().join(format!("bah-alerts-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&d);
        d
    }

    fn prices(at: i64, low: i64) -> String {
        format!(r#"{{"version":1,"exportedAt":{at},"items":{{"13468":[{low},4]}}}}"#)
    }

    #[test]
    fn a_broken_alerts_file_is_never_overwritten() {
        let d = tmp("broken");
        fs::create_dir_all(&d).unwrap();
        fs::write(d.join("alerts.json"), "{oops").unwrap();
        assert!(add(&d, 1, "X", Kind::Under, "1g").is_err());
        assert!(delete(&d, 1).is_err());
        assert_eq!(fs::read_to_string(d.join("alerts.json")).unwrap(), "{oops");
    }

    #[test]
    fn add_toggle_delete() {
        let d = tmp("edit");
        assert!(add(&d, 1, "X", Kind::Under, "nope").is_err());
        let a = add(&d, 13468, "Black Lotus", Kind::Under, "38g").unwrap();
        let b = add(&d, 7, "Y", Kind::Over, "1g").unwrap();
        assert_eq!((a.id, b.id, a.price), (1, 2, 380_000));
        assert!(set_on(&d, 1, None).unwrap());
        assert!(!load_rules(&d).rules[0].on);
        assert!(set_on(&d, 1, Some(true)).unwrap());
        assert!(!set_on(&d, 9, None).unwrap());
        delete(&d, 1).unwrap();
        assert_eq!(load_rules(&d).rules.len(), 1);
        // Ids are never reused.
        assert_eq!(add(&d, 1, "Z", Kind::Under, "1s").unwrap().id, 3);
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn checks_new_exports_and_keeps_recent() {
        let d = tmp("check");
        add(&d, 13468, "Black Lotus", Kind::Under, "38g").unwrap();
        let body = RefCell::new(prices(100, 412_000));
        let sent_tag = RefCell::new(None::<String>);
        let fetch = |url: &str, tag: Option<&str>| {
            if url.ends_with("index.json") {
                return Err("offline".to_string());
            }
            *sent_tag.borrow_mut() = tag.map(str::to_string);
            if tag == Some("v2") {
                return Ok(Fetched::Same);
            }
            Ok(Fetched::New(body.borrow().clone(), Some("v1".to_string())))
        };
        assert!(check_once(&d, 1, &fetch, None, true).is_err());
        assert_eq!(sent_tag.borrow().as_deref(), None);
        *body.borrow_mut() = prices(200, 375_000);
        let t = check_once(&d, 2, &fetch, None, true).unwrap();
        assert_eq!(sent_tag.borrow().as_deref(), Some("v1"));
        assert_eq!(t.len(), 1);
        assert_eq!(t[0].title, "Black Lotus 37g 50s");
        let c = load_checked(&d);
        assert_eq!(c.recent.len(), 1);
        assert_eq!(c.state.checked_export, Some(200));
        assert_eq!(cached_prices(&d).unwrap().items[&13468], (375_000, 4));
        // Unchanged on the server: nothing happens.
        fs::write(d.join("prices.json.etag"), "v2").unwrap();
        assert!(check_once(&d, 3, &fetch, None, true).is_err());
        // Not due: no download at all.
        *sent_tag.borrow_mut() = Some("untouched".into());
        assert!(check_once(&d, 4, &fetch, None, false).unwrap().is_empty());
        assert_eq!(sent_tag.borrow().as_deref(), Some("untouched"));
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn sell_windows_from_the_index() {
        let d = tmp("windows");
        add(&d, 7, "Vision Dust", Kind::Window, "").unwrap();
        // Monday 7 Dec 2026 00:00 UTC; best window Monday 19 UTC.
        let mon = 1_796_601_600;
        let fetch = |url: &str, _: Option<&str>| {
            Ok(Fetched::New(
                if url.ends_with("index.json") {
                    r#"{"version":1,"items":{"7":["Vision Dust",40,19],"8":["X",1,null]}}"#
                        .to_string()
                } else {
                    format!(r#"{{"version":1,"exportedAt":{mon},"items":{{"7":[5800,9]}}}}"#)
                },
                None,
            ))
        };
        assert!(check_once(&d, mon + 18 * 3600, &fetch, None, true)
            .unwrap()
            .is_empty());
        assert_eq!(cached_best(&d), BTreeMap::from([(7, 19)]));
        let t = check_once(&d, mon + 19 * 3600 + 300, &fetch, None, false).unwrap();
        assert_eq!(t.len(), 1);
        assert_eq!(t[0].title, "Best time to sell: Vision Dust");
        assert!(check_once(&d, mon + 19 * 3600 + 600, &fetch, None, false)
            .unwrap()
            .is_empty());
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn open_investments_are_watched() {
        let inv =
            |id: i64, name: &str, item: Option<u32>, n: i64, sold: i64, closed: bool| Investment {
                id,
                name: name.into(),
                item,
                t: 0,
                n,
                cost: 500,
                low: 1_000,
                high: 1_400,
                sell_by: None,
                used: 0,
                sold,
                sold_net: 0,
                closed,
            };
        let invs = BTreeMap::from([(
            "ACC".to_string(),
            vec![
                inv(1, "Swiftthistle", Some(2452), 200, 0, false),
                inv(2, "Black Lotus", None, 2, 0, false),
                inv(3, "Unknown", None, 2, 0, false),
                inv(4, "Swiftthistle", Some(2452), 10, 10, false),
                inv(5, "Swiftthistle", Some(2452), 10, 0, true),
            ],
        )]);
        let ids = HashMap::from([("Black Lotus".to_string(), 13468)]);
        let w = inv_watches(&invs, &ids);
        let keys: Vec<(&str, u32)> = w.iter().map(|x| (x.key.as_str(), x.item)).collect();
        assert_eq!(keys, [("ACC/1", 2452), ("ACC/2", 13468)]);
    }
}
