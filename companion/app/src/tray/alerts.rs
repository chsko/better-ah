//! The tray's alert checker (#395, #396): every 15 minutes it downloads `prices.json` and the
//! sell-times index when they changed, and every 5 minutes it checks the alerts set up in the
//! Better AH window and those of each open investment (read from the addon's SavedVariables
//! after each logout), and shows Windows notifications. The tray runs from logon, so alerts
//! work with the window closed. Windows only.

use std::collections::BTreeMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use tauri_winrt_notification::Toast as WinToast;
use windows_sys::Win32::System::Registry::{
    RegCloseKey, RegCreateKeyExW, RegSetValueExW, HKEY, HKEY_CURRENT_USER, KEY_SET_VALUE,
    REG_OPTION_NON_VOLATILE, REG_SZ,
};

use bah_core::alerts::InvWatch;
use bah_core::ledger::{self, Investment};

use crate::addon_files;
use crate::alerts_store::{self, Fetched, CHECK_MINUTES, NAMES_MAX_AGE_SECS, SITE, TICK_MINUTES};

/// The name Windows shows notifications under (registered in HKCU, no installer needed).
const APP_ID: &str = "BetterAH.Companion";
const LOGO_PNG: &[u8] = include_bytes!("../../../../assets/logo/better-ah.png");
const APP_EXE: &str = "better-ah-companion-app.exe";

fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain(std::iter::once(0)).collect()
}

fn data_dir() -> Option<PathBuf> {
    std::env::var_os("LOCALAPPDATA").map(|d| PathBuf::from(d).join("better-ah-companion"))
}

fn now() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.as_secs() as i64)
}

/// Registers the app id with a name and the logo, so notifications say "Better AH".
fn register(dir: &Path) {
    let logo = dir.join("better-ah.png");
    if !logo.is_file() {
        let _ = fs::create_dir_all(dir);
        let _ = fs::write(&logo, LOGO_PNG);
    }
    let key_path = wide(&format!("Software\\Classes\\AppUserModelId\\{APP_ID}"));
    let mut key: HKEY = 0;
    // SAFETY: NUL-terminated strings that outlive the calls; the key is closed below.
    unsafe {
        if RegCreateKeyExW(
            HKEY_CURRENT_USER,
            key_path.as_ptr(),
            0,
            std::ptr::null(),
            REG_OPTION_NON_VOLATILE,
            KEY_SET_VALUE,
            std::ptr::null(),
            &mut key,
            std::ptr::null_mut(),
        ) != 0
        {
            return;
        }
        for (name, value) in [
            ("DisplayName", "Better AH".to_string()),
            ("IconUri", logo.display().to_string()),
        ] {
            let (n, v) = (wide(name), wide(&value));
            RegSetValueExW(
                key,
                n.as_ptr(),
                0,
                REG_SZ,
                v.as_ptr().cast(),
                (v.len() * 2) as u32,
            );
        }
        RegCloseKey(key);
    }
}

fn agent() -> ureq::Agent {
    ureq::AgentBuilder::new()
        .timeout(Duration::from_secs(60))
        .user_agent("better-ah-companion")
        .build()
}

fn fetch(url: &str, etag: Option<&str>) -> Result<Fetched, String> {
    let mut req = agent().get(url);
    if let Some(t) = etag {
        req = req.set("If-None-Match", t);
    }
    match req.call() {
        Ok(resp) => {
            let tag = resp.header("ETag").map(str::to_string);
            let text = resp.into_string().map_err(|e| format!("{url}: {e}"))?;
            Ok(Fetched::New(text, tag))
        }
        Err(ureq::Error::Status(304, _)) => Ok(Fetched::Same),
        Err(ureq::Error::Status(code, _)) => Err(format!("{url} answered HTTP {code}")),
        Err(e) => Err(format!("{url}: {e}")),
    }
}

/// names.json, for the window's item search: fetched when missing or a day old.
fn refresh_names(dir: &Path) {
    let path = dir.join("names.json");
    let fresh = fs::metadata(&path)
        .and_then(|m| m.modified())
        .ok()
        .and_then(|t| t.elapsed().ok())
        .is_some_and(|age| age.as_secs() < NAMES_MAX_AGE_SECS);
    if fresh {
        return;
    }
    if let Ok(Fetched::New(text, _)) = fetch(&format!("{SITE}names.json"), None) {
        let tmp = path.with_extension("tmp");
        if fs::write(&tmp, text).is_ok() {
            let _ = fs::rename(&tmp, &path);
        }
    }
}

fn open_window(page: &str) {
    if let Some(exe) = std::env::current_exe()
        .ok()
        .and_then(|p| p.parent().map(|d| d.join(APP_EXE)))
    {
        let _ = Command::new(exe).arg(format!("--page={page}")).spawn();
    }
}

fn show(dir: &Path, t: &bah_core::alerts::Toast) {
    let mut toast = WinToast::new(APP_ID)
        .title(&t.title)
        .text1(&t.body)
        .add_button("Open", "open");
    if let Some(id) = t.rule {
        toast = toast.add_button("Turn off alert", &format!("off:{id}"));
    }
    let dir = dir.to_path_buf();
    let toast = toast.on_activated(move |action| {
        match action.as_deref() {
            Some(a) if a.starts_with("off:") => {
                if let Ok(id) = a[4..].parse::<u64>() {
                    let _ = alerts_store::set_on(&dir, id, Some(false));
                }
            }
            _ => open_window("alerts"),
        }
        Ok(())
    });
    let _ = toast.show();
}

/// The investments in each account's SavedVariables, read again only when WoW rewrote the file.
#[derive(Default)]
struct Investments {
    read: BTreeMap<PathBuf, (SystemTime, String, Vec<Investment>)>,
}

impl Investments {
    /// The open investments to watch, or None while a file can't be read (WoW may be writing
    /// it) or none is found yet: then the alerts keep what they know. A file that goes missing
    /// (WoW swaps it at logout, a drive not mounted) keeps its last read, so its investments'
    /// alerts are not forgotten and sent again.
    fn watches(&mut self, dir: &Path) -> Option<Vec<InvWatch>> {
        let files = addon_files::saved_files(&addon_files::wtf_here(Some(dir)));
        if files.is_empty() && self.read.is_empty() {
            return None;
        }
        let mut ok = true;
        for (account, file) in &files {
            let Ok(modified) = fs::metadata(file).and_then(|m| m.modified()) else {
                ok = false;
                continue;
            };
            if self.read.get(file).is_some_and(|(t, _, _)| *t == modified) {
                continue;
            }
            match fs::read_to_string(file)
                .map_err(|e| e.to_string())
                .and_then(|t| ledger::read(&t))
            {
                Ok(data) => {
                    self.read
                        .insert(file.clone(), (modified, account.clone(), data.investments));
                }
                Err(_) => ok = false,
            }
        }
        if !ok {
            return None;
        }
        let by_account: BTreeMap<String, Vec<Investment>> = self
            .read
            .values()
            .map(|(_, a, list)| (a.clone(), list.clone()))
            .collect();
        Some(alerts_store::inv_watches(
            &by_account,
            &alerts_store::ids_by_name(dir),
        ))
    }
}

/// Starts the checker thread.
pub fn start() {
    let Some(dir) = data_dir() else {
        return;
    };
    std::thread::spawn(move || {
        register(&dir);
        // Let logon settle first.
        std::thread::sleep(Duration::from_secs(30));
        let mut invs = Investments::default();
        let every = CHECK_MINUTES / TICK_MINUTES;
        let mut tick = 0u64;
        loop {
            let prices_due = tick.is_multiple_of(every);
            tick += 1;
            if prices_due {
                refresh_names(&dir);
            }
            let watches = invs.watches(&dir);
            if let Ok(toasts) =
                alerts_store::check_once(&dir, now(), &fetch, watches.as_deref(), prices_due)
            {
                for t in &toasts {
                    show(&dir, t);
                }
            }
            std::thread::sleep(Duration::from_secs(TICK_MINUTES * 60));
        }
    });
}
