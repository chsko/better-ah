//! Finds and reads Better AH's SavedVariables files for the window (#392). WoW writes
//! `WTF\Account\<account>\SavedVariables\BetterAH.lua` at logout and `/reload`; the window
//! reads each one when it changes and merges it into the Ledger archive. It never writes to
//! WoW's files.

use std::fs;
use std::path::{Path, PathBuf};
use std::time::SystemTime;

use bah_core::ledger::{self, Added, Archive};

/// The addon folder the sync task was installed for: the `--target "..."` in task.xml.
pub fn target_from_task_xml(xml: &str) -> Option<PathBuf> {
    let args = xml
        .split("<Arguments>")
        .nth(1)?
        .split("</Arguments>")
        .next()?;
    let args = args.replace("&quot;", "\"").replace("&amp;", "&");
    let rest = args.split("--target").nth(1)?.trim_start();
    let path = if let Some(q) = rest.strip_prefix('"') {
        q.split('"').next()?
    } else {
        rest.split_whitespace().next()?
    };
    (!path.is_empty()).then(|| PathBuf::from(path))
}

/// task.xml is UTF-16 with a byte order mark (that's what schtasks reads).
pub fn decode_task_xml(bytes: &[u8]) -> String {
    if let Some(rest) = bytes.strip_prefix(&[0xFF, 0xFE]) {
        let units: Vec<u16> = rest
            .as_chunks::<2>()
            .0
            .iter()
            .map(|c| u16::from_le_bytes(*c))
            .collect();
        String::from_utf16_lossy(&units)
    } else {
        String::from_utf8_lossy(bytes).into_owned()
    }
}

/// Where WoW's WTF folder may be, best first: a folder set by hand, next to the addon folder
/// (`...\_forever_\Interface\AddOns\BetterAH` gives `...\_forever_\WTF`), then the usual
/// install folder. The addon folder can be a junction from somewhere else (Christian's repo),
/// so the usual folder is always tried too.
pub fn wtf_candidates(
    set_by_hand: Option<&Path>,
    addon: Option<&Path>,
    program_files_x86: Option<&Path>,
) -> Vec<PathBuf> {
    let mut out = Vec::new();
    if let Some(p) = set_by_hand {
        out.push(p.to_path_buf());
    }
    if let Some(game) = addon.and_then(|a| a.parent()?.parent()?.parent()) {
        out.push(game.join("WTF"));
    }
    if let Some(pf) = program_files_x86 {
        out.push(pf.join("World of Warcraft").join("_forever_").join("WTF"));
    }
    out.dedup();
    out
}

/// The WTF folders to look in on this PC: one set by hand in settings.json (`"wtf"`), next to
/// the addon folder the sync task uses (task.xml), then the usual install folder. `dir` is the
/// companion's data folder.
pub fn wtf_here(dir: Option<&Path>) -> Vec<PathBuf> {
    let by_hand = dir
        .and_then(|d| fs::read_to_string(d.join("settings.json")).ok())
        .and_then(|t| serde_json::from_str::<serde_json::Value>(&t).ok())
        .and_then(|v| v.get("wtf")?.as_str().map(PathBuf::from));
    let addon = dir
        .and_then(|d| fs::read(d.join("task.xml")).ok())
        .and_then(|b| target_from_task_xml(&decode_task_xml(&b)));
    let pf = std::env::var_os("ProgramFiles(x86)").map(PathBuf::from);
    wtf_candidates(by_hand.as_deref(), addon.as_deref(), pf.as_deref())
}

/// Each account's BetterAH.lua under the first WTF folder that has any: (account name, file).
pub fn saved_files(candidates: &[PathBuf]) -> Vec<(String, PathBuf)> {
    for wtf in candidates {
        let Ok(dirs) = fs::read_dir(wtf.join("Account")) else {
            continue;
        };
        let mut out: Vec<(String, PathBuf)> = dirs
            .flatten()
            .filter_map(|d| {
                let file = d.path().join("SavedVariables").join("BetterAH.lua");
                file.is_file()
                    .then(|| (d.file_name().to_string_lossy().into_owned(), file))
            })
            .collect();
        if !out.is_empty() {
            out.sort();
            return out;
        }
    }
    Vec::new()
}

/// Remembers each file's last change time, so a file is read only after WoW rewrote it.
#[derive(Default)]
pub struct Watch {
    seen: Vec<(PathBuf, SystemTime)>,
}

impl Watch {
    /// The files that changed since they were last read successfully.
    pub fn changed(&self, files: &[(String, PathBuf)]) -> Vec<(String, PathBuf, SystemTime)> {
        files
            .iter()
            .filter_map(|(acc, path)| {
                let m = fs::metadata(path).and_then(|m| m.modified()).ok()?;
                let old = self.seen.iter().find(|(p, _)| p == path).map(|(_, t)| *t);
                (old != Some(m)).then(|| (acc.clone(), path.clone(), m))
            })
            .collect()
    }

    pub fn done(&mut self, path: &Path, modified: SystemTime) {
        self.seen.retain(|(p, _)| p != path);
        self.seen.push((path.to_path_buf(), modified));
    }
}

/// Reads one account's file and merges it. A file WoW is still writing fails to parse and is
/// tried again on the next check.
pub fn merge_file(
    archive: &mut Archive,
    account: &str,
    path: &Path,
    now: i64,
) -> Result<Added, String> {
    let bytes = fs::read(path).map_err(|e| format!("{}: {e}", path.display()))?;
    let data = ledger::read(&String::from_utf8_lossy(&bytes))?;
    Ok(archive.merge(account, &data, now))
}

/// Loads the archive. No file is an empty archive; a broken one is an error, so it is never
/// replaced by an empty one.
pub fn load_archive(path: &Path) -> Result<Archive, String> {
    match fs::read_to_string(path) {
        Ok(text) => Archive::from_json(&text),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(Archive::default()),
        Err(e) => Err(format!("{}: {e}", path.display())),
    }
}

/// Saves the archive through a temporary file, so a crash never leaves half a file.
pub fn save_archive(path: &Path, archive: &Archive) -> Result<(), String> {
    if let Some(dir) = path.parent() {
        fs::create_dir_all(dir).map_err(|e| format!("{}: {e}", dir.display()))?;
    }
    let tmp = path.with_extension("json.tmp");
    fs::write(&tmp, archive.to_json()).map_err(|e| format!("{}: {e}", tmp.display()))?;
    fs::rename(&tmp, path).map_err(|e| format!("{}: {e}", path.display()))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn target_from_the_task_xml() {
        let xml = "<Exec><Command>x</Command><Arguments>sync --target &quot;C:\\Users\\chris\\better-ah\\BetterAH&quot; --url &quot;https://x/SellTimes.lua&quot;</Arguments></Exec>";
        assert_eq!(
            target_from_task_xml(xml),
            Some(PathBuf::from("C:\\Users\\chris\\better-ah\\BetterAH"))
        );
        assert_eq!(
            target_from_task_xml("<Arguments>sync --target D:\\a --url u</Arguments>"),
            Some(PathBuf::from("D:\\a"))
        );
        assert_eq!(target_from_task_xml("<Arguments>sync</Arguments>"), None);
    }

    #[test]
    fn utf16_task_xml_decodes() {
        let mut bytes = vec![0xFF, 0xFE];
        for u in "<Arguments>a</Arguments>".encode_utf16() {
            bytes.extend(u.to_le_bytes());
        }
        assert_eq!(decode_task_xml(&bytes), "<Arguments>a</Arguments>");
    }

    #[test]
    fn wtf_next_to_the_addon_and_the_usual_folder() {
        let addon = Path::new("/g/_forever_/Interface/AddOns/BetterAH");
        let c = wtf_candidates(None, Some(addon), Some(Path::new("/pf")));
        assert_eq!(
            c,
            vec![
                PathBuf::from("/g/_forever_/WTF"),
                PathBuf::from("/pf/World of Warcraft/_forever_/WTF"),
            ]
        );
        let c = wtf_candidates(Some(Path::new("/mine")), None, None);
        assert_eq!(c, vec![PathBuf::from("/mine")]);
    }

    #[test]
    fn finds_each_account_file_and_reads_changes_once() {
        let root = std::env::temp_dir().join(format!("bah-test-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let sv = root.join("WTF/Account/ACC1/SavedVariables");
        fs::create_dir_all(&sv).unwrap();
        fs::create_dir_all(root.join("WTF/Account/ACC2/SavedVariables")).unwrap();
        fs::write(
            sv.join("BetterAH.lua"),
            "BetterAHDB = { [\"ledger\"] = { [\"entries\"] = { { [\"t\"] = 1, [\"k\"] = \"buy\", [\"c\"] = 5 } } } }",
        )
        .unwrap();
        let files = saved_files(&[root.join("missing"), root.join("WTF")]);
        assert_eq!(files.len(), 1);
        assert_eq!(files[0].0, "ACC1");

        let mut watch = Watch::default();
        let changed = watch.changed(&files);
        assert_eq!(changed.len(), 1);
        let mut archive = Archive::default();
        let added = merge_file(&mut archive, "ACC1", &changed[0].1, 10).unwrap();
        assert_eq!(added.entries, 1);
        watch.done(&changed[0].1, changed[0].2);
        assert!(watch.changed(&files).is_empty());

        let path = root.join("ledger.json");
        save_archive(&path, &archive).unwrap();
        assert_eq!(load_archive(&path).unwrap(), archive);
        assert_eq!(
            load_archive(&root.join("none.json")).unwrap(),
            Archive::default()
        );
        let _ = fs::remove_dir_all(&root);
    }
}
