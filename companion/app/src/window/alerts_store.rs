//! Price alert files (#395), shared by the Better AH window (which edits the alerts) and the
//! tray icon (which checks them against each new export and shows Windows notifications), all in
//! `%LOCALAPPDATA%\better-ah-companion`:
//!
//! - `alerts.json`: the alerts the player set up (`Rules`), written by the window and by the
//!   tray's "Turn off alert" button.
//! - `alert-state.json`: what the checker remembers and the Recent list (`Checked`), written
//!   only by the tray.
//! - `prices.json`, `prices.etag`, `names.json`: the latest downloads from the Pages site.

use std::fs;
use std::path::Path;

use bah_core::alerts::{self, Kind, Prices, Rule, State, Toast};
use serde::{Deserialize, Serialize};
use serde_json::Value;

pub const SITE: &str = "https://chsko.github.io/better-ah/";
/// How often the tray checks for a new export.
pub const CHECK_MINUTES: u64 = 15;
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
    let price = alerts::parse_money(price).ok_or("Type a price like 38g, 1g 60s or 95s")?;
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

/// One check, as the tray runs it every 15 minutes: downloads prices.json when it changed,
/// checks the alerts against it, saves the state and the Recent list, and returns the
/// notifications to show. `fetch(url, etag)` does the HTTP.
pub fn check_once(dir: &Path, now: i64, fetch: Fetch) -> Result<Vec<Toast>, String> {
    let etag_path = dir.join("prices.etag");
    let etag = fs::read_to_string(&etag_path).ok();
    let (text, tag) = match fetch(&format!("{SITE}prices.json"), etag.as_deref())? {
        Fetched::Same => return Ok(Vec::new()),
        Fetched::New(text, tag) => (text, tag),
    };
    let v: Value = serde_json::from_str(&text).map_err(|e| format!("prices.json: {e}"))?;
    let prices = Prices::from_json(&v).ok_or("prices.json has an unknown format")?;
    fs::create_dir_all(dir).map_err(|e| e.to_string())?;
    save_text(&dir.join("prices.json"), &text)?;
    let rules = try_load_rules(dir)?.rules;
    let mut checked = load_checked(dir);
    let fired = alerts::check(&rules, &mut checked.state, &prices, now);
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
    match tag {
        Some(t) => save_text(&etag_path, &t)?,
        None => {
            let _ = fs::remove_file(&etag_path);
        }
    }
    Ok(toasts)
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
        let fetch = |_: &str, tag: Option<&str>| {
            *sent_tag.borrow_mut() = tag.map(str::to_string);
            if tag == Some("v2") {
                return Ok(Fetched::Same);
            }
            Ok(Fetched::New(body.borrow().clone(), Some("v1".to_string())))
        };
        assert!(check_once(&d, 1, &fetch).unwrap().is_empty());
        assert_eq!(sent_tag.borrow().as_deref(), None);
        *body.borrow_mut() = prices(200, 375_000);
        let t = check_once(&d, 2, &fetch).unwrap();
        assert_eq!(sent_tag.borrow().as_deref(), Some("v1"));
        assert_eq!(t.len(), 1);
        assert_eq!(t[0].title, "Black Lotus 37g 50s");
        let c = load_checked(&d);
        assert_eq!(c.recent.len(), 1);
        assert_eq!(c.state.checked_export, Some(200));
        assert_eq!(cached_prices(&d).unwrap().items[&13468], (375_000, 4));
        // Unchanged on the server: nothing happens.
        fs::write(d.join("prices.etag"), "v2").unwrap();
        assert!(check_once(&d, 3, &fetch).unwrap().is_empty());
        let _ = fs::remove_dir_all(&d);
    }
}
