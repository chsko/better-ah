//! The desktop app's Ledger archive (#392, spec #388): what the addon's `BetterAHDB` holds,
//! as typed records, and an archive on the PC that keeps every Ledger entry and sniped green
//! forever, past the addon's own caps (400 days, 20,000 entries). Pure: text in, data out.

use std::collections::{BTreeMap, BTreeSet};

use serde::{Deserialize, Serialize};

use crate::savedvars::{self, Lua};

/// Format version of the archive file. Raise it when the shape changes.
pub const VERSION: u32 = 1;

type EntryKey<'a> = (&'a str, i64, &'a str, &'a str, &'a str, i64, i64);

/// One Ledger entry, as `BetterAH/Core/Ledger.lua` keeps it. `kind` is "sale", "buy" or
/// "deposit"; `c` is copper (what a sale sold for before the cut, what a buy cost, the deposit).
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Entry {
    /// The WoW account folder the entry was read from, so two accounts never merge entries.
    #[serde(default)]
    pub account: String,
    pub t: i64,
    pub kind: String,
    pub char: String,
    pub name: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub item: Option<u32>,
    pub n: i64,
    pub c: i64,
    #[serde(default)]
    pub cut: i64,
    #[serde(default)]
    pub dep: i64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub src: Option<String>,
}

impl Entry {
    /// What makes an entry the same one in two reads. The item name, not its id: mail
    /// invoices give only the name.
    fn key(&self) -> EntryKey<'_> {
        (
            &self.account,
            self.t,
            &self.kind,
            &self.char,
            &self.name,
            self.n,
            self.c,
        )
    }
}

/// The snipe target a green was bought for, as copied when it was bought.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct SnipeTarget {
    pub name: String,
    /// The target's profit text when the green was bought.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub profit: Option<String>,
    #[serde(default)]
    pub min: i64,
    #[serde(default)]
    pub max: i64,
    #[serde(default)]
    pub worth: i64,
}

/// What a green disenchanted into.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Disenchant {
    pub t: i64,
    pub char: String,
    pub mats: BTreeMap<u32, i64>,
}

/// One green bought (or disenchanted) for its mats, from `BetterAHDB.snipeProfit.greens`.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Green {
    pub t: i64,
    pub item: u32,
    /// The random suffix ("of the Bear"), if any.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub s: Option<i64>,
    pub c: i64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub target: Option<SnipeTarget>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub de: Option<Disenchant>,
}

impl Green {
    fn key(&self) -> (i64, u32, Option<i64>, i64) {
        (self.t, self.item, self.s, self.c)
    }
}

/// An investment from `BetterAHDB.investments.list` (#307). Copper per unit in `cost`, `low`
/// and `high`.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Investment {
    pub id: i64,
    pub name: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub item: Option<u32>,
    pub t: i64,
    pub n: i64,
    pub cost: i64,
    pub low: i64,
    pub high: i64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub sell_by: Option<i64>,
    #[serde(default)]
    pub used: i64,
    /// Units sold so far, as the addon counted them.
    #[serde(default)]
    pub sold: i64,
    /// What those units sold for after the AH cut (`sold.net`), as the addon shares out its
    /// Ledger sales between investments of the same item.
    #[serde(default)]
    pub sold_net: i64,
    #[serde(default)]
    pub closed: bool,
}

/// What one BetterAH SavedVariables file holds that the app uses.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct AddonData {
    pub entries: Vec<Entry>,
    pub greens: Vec<Green>,
    pub investments: Vec<Investment>,
}

/// Reads a `BetterAH.lua` SavedVariables file. A file cut off mid-write, or one without
/// `BetterAHDB`, is an error. Entries the addon itself would drop (missing fields) are skipped.
pub fn read(text: &str) -> Result<AddonData, String> {
    let globals = savedvars::parse(text)?;
    let db = globals
        .get("BetterAHDB")
        .ok_or("the file has no BetterAHDB")?;
    let mut out = AddonData::default();
    if let Some(ledger) = db.get("ledger") {
        if let Some(entries) = ledger.get("entries") {
            out.entries = entries.list().iter().filter_map(entry).collect();
        }
    }
    if let Some(greens) = db.get("snipeProfit").and_then(|s| s.get("greens")) {
        out.greens = greens.list().iter().filter_map(green).collect();
    }
    if let Some(list) = db.get("investments").and_then(|s| s.get("list")) {
        out.investments = list.list().iter().filter_map(investment).collect();
    }
    Ok(out)
}

fn text(v: &Lua, key: &str) -> Option<String> {
    v.get(key)?.str().map(str::to_string)
}

fn int(v: &Lua, key: &str) -> Option<i64> {
    v.get(key)?.int()
}

fn item_id(v: &Lua, key: &str) -> Option<u32> {
    int(v, key).and_then(|i| u32::try_from(i).ok())
}

fn entry(v: &Lua) -> Option<Entry> {
    let kind = text(v, "k")?;
    if !matches!(kind.as_str(), "sale" | "buy" | "deposit") {
        return None;
    }
    Some(Entry {
        account: String::new(),
        t: int(v, "t")?,
        kind,
        char: text(v, "char").unwrap_or_default(),
        name: text(v, "name").unwrap_or_default(),
        item: item_id(v, "item"),
        n: int(v, "n").unwrap_or(1),
        c: int(v, "c")?,
        cut: int(v, "cut").unwrap_or(0),
        dep: int(v, "dep").unwrap_or(0),
        src: text(v, "src"),
    })
}

fn green(v: &Lua) -> Option<Green> {
    let target = v.get("target").and_then(|t| {
        Some(SnipeTarget {
            name: text(t, "name")?,
            profit: text(t, "profit"),
            min: int(t, "min").unwrap_or(0),
            max: int(t, "max").unwrap_or(0),
            worth: int(t, "worth").unwrap_or(0),
        })
    });
    let de = v.get("de").and_then(|d| {
        let mats = d
            .get("mats")?
            .map()?
            .iter()
            .filter_map(|(k, n)| Some((k.parse::<u32>().ok()?, n.int()?)))
            .collect();
        Some(Disenchant {
            t: int(d, "t")?,
            char: text(d, "char").unwrap_or_default(),
            mats,
        })
    });
    Some(Green {
        t: int(v, "t")?,
        item: item_id(v, "item")?,
        s: int(v, "s"),
        c: int(v, "c").unwrap_or(0),
        target,
        de,
    })
}

fn investment(v: &Lua) -> Option<Investment> {
    Some(Investment {
        id: int(v, "id")?,
        name: text(v, "name")?,
        item: item_id(v, "item"),
        t: int(v, "t")?,
        n: int(v, "n")?,
        cost: int(v, "cost")?,
        low: int(v, "low")?,
        high: int(v, "high")?,
        sell_by: int(v, "sellBy"),
        used: int(v, "used").unwrap_or(0),
        sold: v.get("sold").and_then(|s| int(s, "n")).unwrap_or(0),
        sold_net: v.get("sold").and_then(|s| int(s, "net")).unwrap_or(0),
        closed: v.get("closed") == Some(&Lua::Bool(true)),
    })
}

/// The app's own copy, kept forever in `%LOCALAPPDATA%\better-ah-companion\ledger.json`.
/// Entries and greens only grow; investments are the latest read of each account.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Archive {
    pub version: u32,
    pub entries: Vec<Entry>,
    pub greens: Vec<Green>,
    /// Latest investments per account folder.
    pub investments: BTreeMap<String, Vec<Investment>>,
    /// When each account's file was last read (Unix seconds).
    pub read_at: BTreeMap<String, i64>,
}

impl Default for Archive {
    fn default() -> Self {
        Archive {
            version: VERSION,
            entries: Vec::new(),
            greens: Vec::new(),
            investments: BTreeMap::new(),
            read_at: BTreeMap::new(),
        }
    }
}

/// What one merge added.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Added {
    pub entries: usize,
    pub greens: usize,
}

impl Archive {
    /// Adds what is new in one account's file, read at `now`. Nothing is ever taken out, so
    /// entries the addon has trimmed stay. An entry is the same one when its time, kind,
    /// character, item name, units and copper match; two identical entries in one read are
    /// both kept (two equal sales in the same second), as many times as the read has them.
    /// A green that was disenchanted since the last read gets its mats.
    pub fn merge(&mut self, account: &str, data: &AddonData, now: i64) -> Added {
        let mut added = Added::default();

        let incoming: Vec<Entry> = data
            .entries
            .iter()
            .map(|e| Entry {
                account: account.to_string(),
                ..e.clone()
            })
            .collect();
        let mut have: BTreeMap<EntryKey, usize> = BTreeMap::new();
        for e in &self.entries {
            *have.entry(e.key()).or_default() += 1;
        }
        let mut seen: BTreeMap<EntryKey, usize> = BTreeMap::new();
        let mut new_entries = Vec::new();
        for e in &incoming {
            let k = e.key();
            let n = seen.entry(k).or_default();
            *n += 1;
            if *n > have.get(&k).copied().unwrap_or(0) {
                new_entries.push(e.clone());
            }
        }
        added.entries = new_entries.len();
        self.entries.extend(new_entries);
        self.entries.sort_by_key(|e| e.t);

        // Greens are account-wide in the addon; equal ones (same second, item, suffix and
        // price) are matched one to one.
        let mut index: BTreeMap<(i64, u32, Option<i64>, i64), Vec<usize>> = BTreeMap::new();
        for (i, g) in self.greens.iter().enumerate() {
            index.entry(g.key()).or_default().push(i);
        }
        let mut taken: BTreeSet<usize> = BTreeSet::new();
        for g in &data.greens {
            let free = index
                .get(&g.key())
                .and_then(|is| is.iter().copied().find(|i| !taken.contains(i)));
            match free {
                Some(i) => {
                    taken.insert(i);
                    if self.greens[i].de.is_none() && g.de.is_some() {
                        self.greens[i].de = g.de.clone();
                    }
                }
                None => {
                    self.greens.push(g.clone());
                    taken.insert(self.greens.len() - 1);
                    added.greens += 1;
                }
            }
        }
        self.greens.sort_by_key(|g| g.t);

        self.investments
            .insert(account.to_string(), data.investments.clone());
        self.read_at.insert(account.to_string(), now);
        added
    }

    /// The archive file's text.
    pub fn to_json(&self) -> String {
        serde_json::to_string(self).unwrap_or_default()
    }

    /// Reads the archive file. A broken or newer file is an error, so it is never overwritten
    /// by an empty archive.
    pub fn from_json(text: &str) -> Result<Archive, String> {
        let a: Archive = serde_json::from_str(text).map_err(|e| format!("ledger.json: {e}"))?;
        if a.version > VERSION {
            return Err(format!(
                "ledger.json is version {}, newer than this app ({VERSION})",
                a.version
            ));
        }
        Ok(a)
    }

    /// The latest read of any account, for "Ledger read HH:MM".
    pub fn last_read(&self) -> Option<i64> {
        self.read_at.values().copied().max()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const FILE: &str = r#"
BetterAHDB = {
	["ledger"] = {
		["v"] = 2,
		["entries"] = {
			{ ["t"] = 100, ["k"] = "buy", ["char"] = "A", ["name"] = "Swiftthistle", ["n"] = 20, ["c"] = 11000, ["src"] = "snipe" }, -- [1]
			{ ["t"] = 200, ["k"] = "sale", ["char"] = "A", ["name"] = "Vision Dust", ["n"] = 5, ["c"] = 3000, ["cut"] = 150, ["dep"] = 20 }, -- [2]
			{ ["t"] = 200, ["k"] = "sale", ["char"] = "A", ["name"] = "Vision Dust", ["n"] = 5, ["c"] = 3000, ["cut"] = 150 }, -- [3]
			{ ["t"] = 300, ["k"] = "deposit", ["char"] = "B", ["name"] = "Black Lotus", ["n"] = 1, ["c"] = 400 }, -- [4]
			{ ["t"] = 300, ["k"] = "odd" }, -- [5]
		},
		["own"] = {},
	},
	["snipeProfit"] = {
		["greens"] = {
			{ ["t"] = 150, ["item"] = 9800, ["c"] = 5000, ["target"] = { ["name"] = "Armor 36-40", ["min"] = 36, ["max"] = 40, ["worth"] = 7000 } },
			{ ["t"] = 160, ["item"] = 9801, ["c"] = 4000, ["de"] = { ["t"] = 170, ["char"] = "B", ["mats"] = { [11083] = 2, [11082] = 1 } } },
		},
	},
	["investments"] = {
		["list"] = {
			{ ["id"] = 1, ["name"] = "Swiftthistle", ["item"] = 2452, ["t"] = 100, ["n"] = 120, ["cost"] = 550, ["low"] = 1000, ["high"] = 1400, ["sellBy"] = 1800000000, ["sold"] = { ["n"] = 40, ["net"] = 38000 } },
			{ ["id"] = 2, ["name"] = "Broken" },
		},
	},
}
"#;

    #[test]
    fn reads_ledger_greens_and_investments() {
        let d = read(FILE).unwrap();
        assert_eq!(d.entries.len(), 4);
        assert_eq!(d.entries[0].src.as_deref(), Some("snipe"));
        assert_eq!((d.entries[1].cut, d.entries[1].dep), (150, 20));
        assert_eq!(d.greens.len(), 2);
        assert_eq!(d.greens[0].target.as_ref().unwrap().worth, 7000);
        assert_eq!(d.greens[1].de.as_ref().unwrap().mats[&11083], 2);
        assert_eq!(d.investments.len(), 1);
        let inv = &d.investments[0];
        assert_eq!(
            (inv.item, inv.sold, inv.sold_net, inv.sell_by),
            (Some(2452), 40, 38000, Some(1800000000))
        );
    }

    #[test]
    fn a_file_without_better_ah_is_an_error() {
        assert!(read("OtherDB = {}").is_err());
        assert!(read(&FILE[..FILE.len() / 2]).is_err());
    }

    #[test]
    fn merging_the_same_read_twice_adds_nothing() {
        let d = read(FILE).unwrap();
        let mut a = Archive::default();
        assert_eq!(
            a.merge("ACC", &d, 1000),
            Added {
                entries: 4,
                greens: 2
            }
        );
        assert_eq!(a.merge("ACC", &d, 2000), Added::default());
        assert_eq!(a.entries.len(), 4);
        assert_eq!(a.read_at["ACC"], 2000);
    }

    #[test]
    fn identical_entries_in_one_read_both_count() {
        let d = read(FILE).unwrap();
        let mut a = Archive::default();
        a.merge("ACC", &d, 1);
        let dust: Vec<_> = a
            .entries
            .iter()
            .filter(|e| e.name == "Vision Dust")
            .collect();
        assert_eq!(dust.len(), 2);
    }

    #[test]
    fn trimmed_entries_stay() {
        let mut d = read(FILE).unwrap();
        let mut a = Archive::default();
        a.merge("ACC", &d, 1);
        // The addon dropped its oldest entry and added a new one.
        d.entries.remove(0);
        d.entries.push(Entry {
            account: String::new(),
            t: 400,
            kind: "sale".into(),
            char: "A".into(),
            name: "Arcane Crystal".into(),
            item: None,
            n: 1,
            c: 16000,
            cut: 800,
            dep: 0,
            src: None,
        });
        assert_eq!(a.merge("ACC", &d, 2).entries, 1);
        assert_eq!(a.entries.len(), 5);
        assert_eq!(a.entries[0].name, "Swiftthistle");
        assert_eq!(a.entries[4].name, "Arcane Crystal");
    }

    #[test]
    fn a_later_disenchant_fills_in_the_green() {
        let mut d = read(FILE).unwrap();
        let mut a = Archive::default();
        a.merge("ACC", &d, 1);
        assert!(a.greens[0].de.is_none());
        d.greens[0].de = Some(Disenchant {
            t: 500,
            char: "B".into(),
            mats: BTreeMap::from([(11176, 3)]),
        });
        assert_eq!(a.merge("ACC", &d, 2).greens, 0);
        assert_eq!(a.greens[0].de.as_ref().unwrap().mats[&11176], 3);
    }

    #[test]
    fn equal_greens_are_kept_and_not_added_again() {
        let mut d = read(FILE).unwrap();
        d.greens.push(d.greens[0].clone());
        let mut a = Archive::default();
        assert_eq!(a.merge("ACC", &d, 1).greens, 3);
        assert_eq!(a.merge("ACC", &d, 2).greens, 0);
        assert_eq!(a.greens.len(), 3);
    }

    #[test]
    fn the_same_entry_in_two_accounts_counts_twice() {
        let d = read(FILE).unwrap();
        let mut a = Archive::default();
        a.merge("ONE", &d, 1);
        assert_eq!(a.merge("TWO", &d, 2).entries, 4);
        assert_eq!(a.merge("TWO", &d, 3).entries, 0);
    }

    #[test]
    fn two_accounts_merge_into_one_archive() {
        let d = read(FILE).unwrap();
        let mut other = d.clone();
        for e in &mut other.entries {
            e.char = "C".into();
        }
        other.investments.clear();
        let mut a = Archive::default();
        a.merge("ONE", &d, 1);
        a.merge("TWO", &other, 2);
        assert_eq!(a.entries.len(), 8);
        assert_eq!(a.investments["ONE"].len(), 1);
        assert!(a.investments["TWO"].is_empty());
        assert_eq!(a.last_read(), Some(2));
    }

    #[test]
    fn archive_round_trips_and_refuses_newer_or_broken_files() {
        let mut a = Archive::default();
        a.merge("ACC", &read(FILE).unwrap(), 1);
        assert_eq!(Archive::from_json(&a.to_json()).unwrap(), a);
        assert!(Archive::from_json("{").is_err());
        let mut newer = a.clone();
        newer.version = VERSION + 1;
        assert!(Archive::from_json(&newer.to_json()).is_err());
    }
}
