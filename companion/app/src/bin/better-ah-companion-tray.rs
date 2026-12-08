//! The Better AH tray icon (#383): shows whether the hourly sync works and offers the Better AH
//! window (#391), Sync now, the sell times page and the sync log. It never syncs itself: the "Better AH sync" task does,
//! so quitting the icon leaves the hourly sync running. The setup starts it at logon.
//! It also checks GitHub for a newer companion daily and installs it on its own (#389).
#![cfg_attr(windows, windows_subsystem = "windows")]

// Off Windows only the tests use it.
#[cfg_attr(not(windows), allow(dead_code))]
#[path = "../tray/status.rs"]
mod status;

#[cfg_attr(not(windows), allow(dead_code))]
#[path = "../tray/ico.rs"]
mod ico;

#[cfg_attr(not(windows), allow(dead_code))]
#[path = "../tray/update.rs"]
mod update;

// Shared with the window, which uses the parts that edit alerts.
#[allow(dead_code)]
#[path = "../window/alerts_store.rs"]
mod alerts_store;

#[allow(dead_code)]
#[path = "../window/addon_files.rs"]
mod addon_files;

#[cfg(windows)]
#[path = "../tray/alerts.rs"]
mod alerts;

#[cfg(windows)]
fn main() {
    win::run();
}

#[cfg(not(windows))]
fn main() {
    eprintln!("the tray icon only runs on Windows");
    std::process::exit(1);
}

#[cfg(windows)]
mod win {
    use std::cell::{Cell, RefCell};
    use std::path::PathBuf;
    use std::process::Command;
    use std::sync::mpsc::{channel, Receiver, Sender};
    use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

    use std::os::windows::process::CommandExt;
    use windows_sys::Win32::Foundation::{
        GetLastError, ERROR_ALREADY_EXISTS, FILETIME, HWND, LPARAM, LRESULT, POINT, SYSTEMTIME,
        WPARAM,
    };
    use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
    use windows_sys::Win32::System::SystemInformation::GetLocalTime;
    use windows_sys::Win32::System::Threading::CreateMutexW;
    use windows_sys::Win32::System::Time::{FileTimeToSystemTime, SystemTimeToTzSpecificLocalTime};
    use windows_sys::Win32::UI::HiDpi::{
        SetProcessDpiAwarenessContext, DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2,
    };
    use windows_sys::Win32::UI::Shell::{
        ShellExecuteW, Shell_NotifyIconW, NIF_ICON, NIF_INFO, NIF_MESSAGE, NIF_TIP, NIIF_INFO,
        NIIF_WARNING, NIM_ADD, NIM_DELETE, NIM_MODIFY, NOTIFYICONDATAW,
    };
    use windows_sys::Win32::UI::WindowsAndMessaging::*;

    use crate::status::{self, Status};
    use crate::update::{self, Update, Version};

    const TASK_NAME: &str = "Better AH sync";
    const PAGE_URL: &str = "https://chsko.github.io/better-ah/";
    const ICON_OK: &[u8] = include_bytes!("../../../../assets/logo/better-ah.ico");
    const ICON_WARN: &[u8] = include_bytes!("../../../../assets/logo/better-ah-error.ico");
    const ICON_UPDATE: &[u8] = include_bytes!("../../../../assets/logo/better-ah-update.ico");
    const WM_TRAY: u32 = WM_APP + 1;
    /// A background update check or download finished: read `Worker` messages.
    const WM_WORKER: u32 = WM_APP + 2;
    /// First update check after start, then one a day.
    const FIRST_CHECK: Duration = Duration::from_secs(60);
    const CHECK_EVERY: Duration = Duration::from_secs(24 * 3600);
    /// After a failed automatic check.
    const RETRY_AFTER: Duration = Duration::from_secs(3600);
    const ICON_ID: u32 = 1;
    const TIMER_ID: usize = 1;
    /// How often the log is checked for a new run.
    const TICK_MS: u32 = 5_000;
    /// "Syncing now..." gives up after this long without a new log line.
    const SYNC_WAIT: Duration = Duration::from_secs(180);
    const CMD_SYNC: usize = 1;
    const CMD_PAGE: usize = 2;
    const CMD_LOG: usize = 3;
    const CMD_QUIT: usize = 4;
    const CMD_UPDATE: usize = 5;
    const CMD_APP: usize = 7;
    /// The desktop app window (#391), installed next to this exe.
    const APP_EXE: &str = "better-ah-companion-app.exe";

    /// What a background thread reports back.
    enum Worker {
        Checked {
            result: Result<Option<Update>, String>,
            manual: bool,
        },
        Downloaded {
            result: Result<(PathBuf, Version), String>,
            manual: bool,
        },
    }

    struct State {
        hwnd: HWND,
        icon_ok: HICON,
        icon_warn: HICON,
        icon_update: HICON,
        status: Status,
        /// The log's length and change time when last read.
        seen: Option<(u64, SystemTime)>,
        syncing_since: Option<Instant>,
        tip: String,
        /// The icon shown now (ok, warn or update), to send only changes.
        icon_shown: HICON,
        taskbar_created: u32,
        started: Instant,
        last_check: Option<Instant>,
        update: Option<Update>,
        /// The setup download is running.
        downloading: Option<Version>,
        /// The setup was started; it closes this icon, or exits and is reported.
        updating: Option<(Version, std::process::Child)>,
        /// A version whose setup failed: not installed on its own again, only from the menu.
        failed: Option<Version>,
        /// An update check is running (for the menu label).
        checking: bool,
        /// The last check found nothing newer.
        up_to_date: bool,
        to_ui: Sender<Worker>,
    }

    thread_local! {
        static STATE: RefCell<Option<State>> = const { RefCell::new(None) };
        static FROM_WORKER: RefCell<Option<Receiver<Worker>>> = const { RefCell::new(None) };
        /// A check or download is running. Kept out of STATE so it is always cleared.
        static BUSY: Cell<bool> = const { Cell::new(false) };
    }

    fn current_version() -> Version {
        update::parse_version(env!("CARGO_PKG_VERSION")).unwrap_or((0, 0, 0))
    }

    fn agent() -> ureq::Agent {
        ureq::AgentBuilder::new()
            .timeout_connect(Duration::from_secs(15))
            .timeout(Duration::from_secs(300))
            .user_agent(concat!("better-ah-companion/", env!("CARGO_PKG_VERSION")))
            .https_only(true)
            .build()
    }

    fn fetch_update() -> Result<Option<Update>, String> {
        let releases: serde_json::Value = agent()
            .get(update::RELEASES_URL)
            .set("Accept", "application/vnd.github+json")
            .call()
            .map_err(|e| format!("GitHub: {e}"))?
            .into_json()
            .map_err(|e| format!("GitHub: {e}"))?;
        Ok(update::newest(&releases, current_version()))
    }

    fn download(u: &Update) -> Result<PathBuf, String> {
        use std::io::Read;
        if !update::download_url_ok(&u.url) {
            return Err(format!("download: refused {}", u.url));
        }
        let resp = agent()
            .get(&u.url)
            .call()
            .map_err(|e| format!("download: {e}"))?;
        // GitHub redirects to its download hosts; anything else is refused.
        if !update::download_url_ok(resp.get_url()) {
            return Err(format!("download: redirected to {}", resp.get_url()));
        }
        let mut bytes = Vec::new();
        resp.into_reader()
            .take(update::MAX_SETUP + 1)
            .read_to_end(&mut bytes)
            .map_err(|e| format!("download: {e}"))?;
        update::check_download(&bytes, u)?;
        // A fresh folder of our own, so no leftover or planted file is run.
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map_or(0, |d| d.as_nanos());
        let dir =
            std::env::temp_dir().join(format!("better-ah-update-{}-{nanos}", std::process::id()));
        std::fs::create_dir(&dir).map_err(|e| format!("create {}: {e}", dir.display()))?;
        let path = dir.join(update::SETUP_NAME);
        let saved = std::fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&path)
            .and_then(|mut f| std::io::Write::write_all(&mut f, &bytes));
        if let Err(e) = saved {
            let _ = std::fs::remove_dir_all(&dir);
            return Err(format!("save {}: {e}", path.display()));
        }
        Ok(path)
    }

    /// Runs `job` on a background thread and wakes the window when it is done.
    /// `failed` is what to report if `job` panics.
    fn spawn(
        hwnd: HWND,
        to_ui: Sender<Worker>,
        job: impl FnOnce() -> Worker + Send + 'static,
        failed: Worker,
    ) {
        BUSY.with(|b| b.set(true));
        std::thread::spawn(move || {
            let msg = std::panic::catch_unwind(std::panic::AssertUnwindSafe(job)).unwrap_or(failed);
            let _ = to_ui.send(msg);
            // SAFETY: posting to a window handle is safe even if the window is gone.
            unsafe { PostMessageW(hwnd, WM_WORKER, 0, 0) };
        });
    }

    fn start_check(manual: bool) {
        if BUSY.with(Cell::get) {
            return;
        }
        let job = with_state(|s| {
            if s.updating.is_some() {
                return None;
            }
            s.last_check = Some(Instant::now());
            s.checking = true;
            Some((s.hwnd, s.to_ui.clone()))
        })
        .flatten();
        if let Some((hwnd, to_ui)) = job {
            spawn(
                hwnd,
                to_ui,
                move || Worker::Checked {
                    result: fetch_update(),
                    manual,
                },
                Worker::Checked {
                    result: Err("the check failed".into()),
                    manual,
                },
            );
        }
    }

    /// Downloads and installs the waiting update. Runs on its own after every check that finds
    /// one (Christian chose fully automatic updates, #389); `manual` is a click in the menu.
    fn start_update(manual: bool) {
        if BUSY.with(Cell::get) {
            return;
        }
        let job = with_state(|s| {
            if s.updating.is_some() {
                return None;
            }
            let u = s.update.clone()?;
            s.downloading = Some(u.version);
            Some((s.hwnd, s.to_ui.clone(), u))
        })
        .flatten();
        if let Some((hwnd, to_ui, u)) = job {
            spawn(
                hwnd,
                to_ui,
                move || Worker::Downloaded {
                    result: download(&u).map(|p| (p, u.version)),
                    manual,
                },
                Worker::Downloaded {
                    result: Err("the download failed".into()),
                    manual,
                },
            );
            refresh(false);
        }
    }

    /// Starts the downloaded setup silently. It keeps the addon folder and tray choice, closes
    /// this icon and starts the new one.
    fn run_setup(hwnd: HWND, path: &std::path::Path, version: Version) {
        let log = std::env::var_os("LOCALAPPDATA").map(|d| {
            PathBuf::from(d)
                .join("better-ah-companion")
                .join("update.log")
        });
        let mut cmd = Command::new(path);
        cmd.args(["/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART"]);
        if let Some(log) = log {
            cmd.arg(format!("/LOG={}", log.display()));
        }
        match cmd.spawn() {
            Ok(child) => {
                with_state(|s| s.updating = Some((version, child)));
                refresh(false);
            }
            Err(e) => {
                if let Some(dir) = path.parent() {
                    let _ = std::fs::remove_dir_all(dir);
                }
                notify(hwnd, "Couldn't start the update", &e.to_string(), true);
            }
        }
    }

    /// The setup normally closes this icon. If it exits while we still run, it failed early
    /// (say the addon folder is gone): say so and offer the update again.
    fn check_setup(hwnd: HWND) {
        let exited = with_state(|s| {
            let (version, child) = s.updating.as_mut()?;
            let version = *version;
            let code = match child.try_wait() {
                Ok(Some(status)) => status.code().unwrap_or(-1),
                Ok(None) => return None,
                Err(_) => -1,
            };
            s.updating = None;
            s.failed = Some(version);
            Some((version, code))
        })
        .flatten();
        if let Some((version, code)) = exited {
            refresh(false);
            // Shown once per version: a failed version is not retried on its own.
            notify(
                hwnd,
                &format!("Better AH {} didn't install", update::show(version)),
                &format!(
                    "Setup exit code {code}, see update.log. Pick \"Install {}\" in the menu to try again.",
                    update::show(version)
                ),
                true,
            );
        }
    }

    /// The next automatic check (and install) in an hour, not a day.
    fn retry_soon() {
        with_state(|s| {
            s.last_check = Instant::now()
                .checked_sub(CHECK_EVERY - RETRY_AFTER)
                .or(s.last_check)
        });
    }

    fn worker_done(hwnd: HWND) {
        let msgs: Vec<Worker> = FROM_WORKER.with(|r| {
            r.borrow()
                .as_ref()
                .map(|r| r.try_iter().collect())
                .unwrap_or_default()
        });
        for msg in msgs {
            BUSY.with(|b| b.set(false));
            match msg {
                Worker::Checked { result, manual } => {
                    let found = result.as_ref().ok().cloned().flatten();
                    with_state(|s| {
                        s.checking = false;
                        if result.is_ok() {
                            s.update = found.clone();
                        }
                        s.up_to_date = result.is_ok() && found.is_none();
                    });
                    if result.is_err() && !manual {
                        retry_soon();
                    }
                    refresh(false);
                    match (result, found) {
                        // Install it right away; the tooltip shows the progress.
                        (Ok(_), Some(u)) => {
                            let failed = with_state(|s| s.failed).flatten();
                            if manual || failed != Some(u.version) {
                                start_update(manual)
                            }
                        }
                        (Err(e), _) if manual => {
                            notify(hwnd, "Couldn't check for updates", &e, true)
                        }
                        (Ok(_), None) if manual => notify(
                            hwnd,
                            "Better AH is up to date",
                            &format!(
                                "You have the latest companion, {}.",
                                update::show(current_version())
                            ),
                            false,
                        ),
                        _ => {}
                    }
                }
                Worker::Downloaded {
                    result: Ok((path, version)),
                    ..
                } => {
                    with_state(|s| s.downloading = None);
                    run_setup(hwnd, &path, version)
                }
                Worker::Downloaded {
                    result: Err(e),
                    manual,
                } => {
                    with_state(|s| s.downloading = None);
                    refresh(false);
                    if manual {
                        notify(hwnd, "Couldn't download the update", &e, true)
                    } else {
                        // Quietly try again in an hour.
                        retry_soon();
                    }
                }
            }
        }
    }

    /// Runs `f` on the state, or does nothing when the state is busy. Never call anything that
    /// can run a message loop (message boxes, menus, the tray) inside `f`: the window procedure
    /// would be re-entered while the state is borrowed.
    fn with_state<R>(f: impl FnOnce(&mut State) -> R) -> Option<R> {
        STATE.with(|st| st.try_borrow_mut().ok()?.as_mut().map(f))
    }

    fn wide(s: &str) -> Vec<u16> {
        s.encode_utf16().chain(std::iter::once(0)).collect()
    }

    fn log_path() -> Option<PathBuf> {
        std::env::var_os("LOCALAPPDATA").map(|d| {
            PathBuf::from(d)
                .join("better-ah-companion")
                .join("sync.log")
        })
    }

    fn load_icon(ico: &[u8], size: i32) -> HICON {
        let Some(bits) = crate::ico::pick(ico, size as u32) else {
            return 0;
        };
        // SAFETY: `bits` is one icon image (PNG or DIB) of the length given.
        unsafe {
            CreateIconFromResourceEx(
                bits.as_ptr(),
                bits.len() as u32,
                1,
                0x0003_0000,
                size,
                size,
                LR_DEFAULTCOLOR,
            )
        }
    }

    fn local_now() -> SYSTEMTIME {
        // SAFETY: plain out-parameter on the stack.
        unsafe {
            let mut t: SYSTEMTIME = std::mem::zeroed();
            GetLocalTime(&mut t);
            t
        }
    }

    /// A moment as the user reads it: "11:45" today, "Sun 11:45" this week, "30 Nov 11:45"
    /// before that.
    fn local_time(at: SystemTime) -> String {
        let secs = at.duration_since(UNIX_EPOCH).map_or(0, |d| d.as_secs());
        let ticks = (secs + 11_644_473_600) * 10_000_000;
        let ft = FILETIME {
            dwLowDateTime: ticks as u32,
            dwHighDateTime: (ticks >> 32) as u32,
        };
        // SAFETY: plain out-parameters on the stack.
        let local = unsafe {
            let mut utc: SYSTEMTIME = std::mem::zeroed();
            let mut local: SYSTEMTIME = std::mem::zeroed();
            if FileTimeToSystemTime(&ft, &mut utc) == 0
                || SystemTimeToTzSpecificLocalTime(std::ptr::null(), &utc, &mut local) == 0
            {
                return "?".into();
            }
            local
        };
        let now = local_now();
        let hm = format!("{:02}:{:02}", local.wHour, local.wMinute);
        let age = SystemTime::now().duration_since(at).unwrap_or_default();
        if (local.wYear, local.wMonth, local.wDay) == (now.wYear, now.wMonth, now.wDay) {
            hm
        } else if age < Duration::from_secs(6 * 86_400) {
            let day = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
            format!("{} {hm}", day[local.wDayOfWeek as usize % 7])
        } else {
            let month = [
                "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
            ];
            format!(
                "{} {} {hm}",
                local.wDay,
                month[(local.wMonth as usize + 11) % 12]
            )
        }
    }

    fn next_sync() -> String {
        let now = local_now();
        status::next_sync(now.wHour, now.wMinute)
    }

    /// The tray data with just the window and id: enough to delete the icon.
    fn notify_base(hwnd: HWND) -> NOTIFYICONDATAW {
        // SAFETY: NOTIFYICONDATAW is plain data; all-zero is its documented empty value.
        let mut nid: NOTIFYICONDATAW = unsafe { std::mem::zeroed() };
        nid.cbSize = std::mem::size_of::<NOTIFYICONDATAW>() as u32;
        nid.hWnd = hwnd;
        nid.uID = ICON_ID;
        nid
    }

    fn notify_data(s: &State) -> NOTIFYICONDATAW {
        let mut nid = notify_base(s.hwnd);
        nid.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
        nid.uCallbackMessage = WM_TRAY;
        nid.hIcon = s.icon_shown;
        for (dst, src) in nid.szTip.iter_mut().zip(s.tip.encode_utf16().take(127)) {
            *dst = src;
        }
        nid
    }

    /// Re-reads the log when it changed. Returns the tray data when the icon or tooltip
    /// changed (always when `add`), for the caller to send outside the state borrow.
    fn update(s: &mut State, add: bool) -> Option<NOTIFYICONDATAW> {
        let meta = log_path().and_then(|p| std::fs::metadata(p).ok());
        let seen = meta.map(|m| (m.len(), m.modified().unwrap_or(UNIX_EPOCH)));
        if seen != s.seen {
            let text = log_path()
                .and_then(|p| std::fs::read_to_string(p).ok())
                .unwrap_or_default();
            let new = status::parse(&text);
            // The task rewrites the whole log: a read in the middle of that sees it empty or
            // cut. Keep what we had and read again on the next tick.
            let torn = new.last.is_none() && s.status.last.is_some();
            if !torn {
                s.status = new;
                s.seen = seen;
                if !add {
                    s.syncing_since = None;
                }
            }
        }
        if s.syncing_since.is_some_and(|t| t.elapsed() > SYNC_WAIT) {
            s.syncing_since = None;
        }
        let now = SystemTime::now();
        let tip = status::tooltip(
            &s.status,
            s.syncing_since.is_some(),
            now,
            &next_sync(),
            &local_time,
        );
        let warn = s.status.warn(now);
        let tip = match (&s.updating, s.downloading, &s.update) {
            (Some((v, _)), _, _) => format!("Better AH sync\nUpdating to {}...", update::show(*v)),
            (None, Some(v), _) => format!("Better AH sync\nDownloading {}...", update::show(v)),
            (None, None, Some(u)) if !warn => {
                let line = format!("\nUpdate {} available", update::show(u.version));
                if tip.encode_utf16().count() + line.encode_utf16().count() <= 127 {
                    tip + &line
                } else {
                    tip
                }
            }
            _ => tip,
        };
        let icon = if warn {
            s.icon_warn
        } else if s.update.is_some() {
            s.icon_update
        } else {
            s.icon_ok
        };
        if add || tip != s.tip || icon != s.icon_shown {
            s.tip = tip;
            s.icon_shown = icon;
            Some(notify_data(s))
        } else {
            None
        }
    }

    fn refresh(add: bool) {
        if let Some(nid) = with_state(|s| update(s, add)).flatten() {
            // SAFETY: `nid` is filled in for this window's icon; no state borrow is held.
            unsafe { Shell_NotifyIconW(if add { NIM_ADD } else { NIM_MODIFY }, &nid) };
        }
    }

    /// A tray notification (balloon or toast) instead of a window to click away (#408).
    fn notify(hwnd: HWND, title: &str, text: &str, warn: bool) {
        let mut nid = notify_base(hwnd);
        nid.uFlags = NIF_INFO;
        nid.dwInfoFlags = if warn { NIIF_WARNING } else { NIIF_INFO };
        for (dst, src) in nid
            .szInfoTitle
            .iter_mut()
            .zip(title.encode_utf16().take(63))
        {
            *dst = src;
        }
        for (dst, src) in nid.szInfo.iter_mut().zip(text.encode_utf16().take(255)) {
            *dst = src;
        }
        // SAFETY: `nid` is filled in for this window's icon; no state borrow is held.
        // No icon in the tray yet (Explorer not ready): show it as a window so it isn't lost.
        if unsafe { Shell_NotifyIconW(NIM_MODIFY, &nid) } == 0 {
            message(hwnd, &format!("{title}\n{text}"));
        }
    }

    fn message(hwnd: HWND, text: &str) {
        let (text, title) = (wide(text), wide("Better AH"));
        // SAFETY: both strings are NUL-terminated and outlive the call.
        unsafe { MessageBoxW(hwnd, text.as_ptr(), title.as_ptr(), MB_OK | MB_ICONWARNING) };
    }

    fn open(hwnd: HWND, target: &str) {
        let (verb, file) = (wide("open"), wide(target));
        // SAFETY: both strings are NUL-terminated and outlive the call.
        let r = unsafe {
            ShellExecuteW(
                hwnd,
                verb.as_ptr(),
                file.as_ptr(),
                std::ptr::null(),
                std::ptr::null(),
                SW_SHOWNORMAL,
            )
        };
        if r <= 32 {
            message(hwnd, &format!("Couldn't open {target}."));
        }
    }

    /// Opens the Better AH window. The app itself keeps one window: a second start brings the
    /// open one to the front.
    fn open_app(hwnd: HWND) {
        let exe = std::env::current_exe()
            .ok()
            .and_then(|p| p.parent().map(|d| d.join(APP_EXE)));
        let started = exe
            .filter(|p| p.is_file())
            .is_some_and(|p| Command::new(p).spawn().is_ok());
        if !started {
            message(
                hwnd,
                "Couldn't open Better AH. Run BetterAH-Companion-Setup.exe again to repair it.",
            );
        }
    }

    /// Starts the scheduled task, so a manual sync never overlaps an hourly one.
    fn sync_now(hwnd: HWND) {
        const CREATE_NO_WINDOW: u32 = 0x0800_0000;
        let ok = Command::new("schtasks")
            .args(["/Run", "/TN", TASK_NAME])
            .creation_flags(CREATE_NO_WINDOW)
            .output()
            .is_ok_and(|o| o.status.success());
        if ok {
            with_state(|s| s.syncing_since = Some(Instant::now()));
            refresh(false);
        } else {
            message(
                hwnd,
                "Couldn't start the \"Better AH sync\" task. Run BetterAH-Companion-Setup.exe again to turn the sync back on.",
            );
        }
    }

    fn show_menu(hwnd: HWND) {
        let (line, (update_label, update_click)) = with_state(|s| {
            let line = status::menu_status(
                &s.status,
                s.syncing_since.is_some(),
                SystemTime::now(),
                &local_time,
            );
            let ui = update::UpdateUi {
                updating: s.updating.as_ref().map(|(v, _)| *v),
                downloading: s.downloading,
                checking: s.checking,
                known: s.update.as_ref().map(|u| u.version),
                up_to_date: s.up_to_date,
            };
            (line, update::menu_item(ui, current_version()))
        })
        .unwrap_or_else(|| {
            (
                String::new(),
                ("Better AH is busy".into(), update::UpdateClick::Nothing),
            )
        });
        let update_flag = if update_click == update::UpdateClick::Nothing || BUSY.with(Cell::get) {
            MF_GRAYED
        } else {
            0
        };
        let install = update_click == update::UpdateClick::Install;
        let mut items: Vec<(u32, usize, String)> = vec![
            (MF_STRING | MF_GRAYED, 0, line),
            (MF_SEPARATOR, 0, String::new()),
        ];
        items.extend([
            (MF_STRING, CMD_APP, "Open Better AH".into()),
            (MF_STRING, CMD_SYNC, "Sync now".into()),
            (MF_STRING, CMD_PAGE, "Open sell times page".into()),
            (MF_STRING, CMD_LOG, "Open sync log".into()),
            (MF_STRING | update_flag, CMD_UPDATE, update_label),
            (MF_SEPARATOR, 0, String::new()),
            (
                MF_STRING,
                CMD_QUIT,
                "Quit (hourly sync keeps running)".into(),
            ),
        ]);
        let texts: Vec<Vec<u16>> = items.iter().map(|(_, _, t)| wide(t)).collect();
        // SAFETY: the menu and strings live until TrackPopupMenu returns; the menu is destroyed.
        let cmd = unsafe {
            let menu = CreatePopupMenu();
            for ((flags, id, _), text) in items.iter().zip(&texts) {
                AppendMenuW(menu, *flags, *id, text.as_ptr());
            }
            let default = if install { CMD_UPDATE } else { CMD_APP };
            SetMenuDefaultItem(menu, default as u32, 0);
            let mut pt = POINT { x: 0, y: 0 };
            GetCursorPos(&mut pt);
            // Without this the menu stays open when the user clicks elsewhere.
            SetForegroundWindow(hwnd);
            let cmd = TrackPopupMenu(
                menu,
                TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON,
                pt.x,
                pt.y,
                0,
                hwnd,
                std::ptr::null(),
            );
            PostMessageW(hwnd, WM_NULL, 0, 0);
            DestroyMenu(menu);
            cmd as usize
        };
        match cmd {
            CMD_APP => open_app(hwnd),
            CMD_SYNC => sync_now(hwnd),
            CMD_UPDATE if install => start_update(true),
            CMD_UPDATE => start_check(true),
            CMD_PAGE => open(hwnd, PAGE_URL),
            CMD_LOG => match log_path().filter(|p| p.is_file()) {
                Some(p) => open(hwnd, &p.display().to_string()),
                None => message(
                    hwnd,
                    "There is no sync log yet. It appears after the first sync.",
                ),
            },
            // SAFETY: our own window.
            CMD_QUIT => unsafe {
                DestroyWindow(hwnd);
            },
            _ => {}
        }
    }

    unsafe extern "system" fn wndproc(hwnd: HWND, msg: u32, wp: WPARAM, lp: LPARAM) -> LRESULT {
        match msg {
            WM_TRAY => {
                let mouse = (lp & 0xFFFF) as u32;
                if mouse == WM_RBUTTONUP || mouse == WM_LBUTTONUP {
                    show_menu(hwnd);
                }
                0
            }
            WM_TIMER => {
                refresh(false);
                check_setup(hwnd);
                let due = with_state(|s| match s.last_check {
                    None => s.started.elapsed() >= FIRST_CHECK,
                    Some(t) => t.elapsed() >= CHECK_EVERY,
                })
                .unwrap_or(false);
                if due {
                    start_check(false);
                }
                0
            }
            WM_WORKER => {
                worker_done(hwnd);
                0
            }
            // taskkill (without /F) asks this way: close, removing the icon.
            WM_CLOSE => {
                DestroyWindow(hwnd);
                0
            }
            WM_DESTROY => {
                let nid = notify_base(hwnd);
                Shell_NotifyIconW(NIM_DELETE, &nid);
                PostQuitMessage(0);
                0
            }
            _ => {
                // Explorer restarted: the tray is new and empty, so add the icon again.
                let taskbar = with_state(|s| s.taskbar_created).unwrap_or(0);
                if taskbar != 0 && msg == taskbar {
                    refresh(true);
                    return 0;
                }
                DefWindowProcW(hwnd, msg, wp, lp)
            }
        }
    }

    pub fn run() {
        // One icon per user session.
        let mutex_name = wide("Local\\BetterAHCompanionTray");
        // SAFETY: NUL-terminated name; the handle stays open until the process ends.
        let _mutex = unsafe { CreateMutexW(std::ptr::null(), 0, mutex_name.as_ptr()) };
        // SAFETY: reads this thread's last error, just set by CreateMutexW.
        if unsafe { GetLastError() } == ERROR_ALREADY_EXISTS {
            return;
        }
        // Price alerts (#395) run in the tray, so they work with the window closed.
        crate::alerts::start();
        let class = wide("BetterAHCompanionTray");
        let title = wide("Better AH companion");
        let taskbar = wide("TaskbarCreated");
        // SAFETY: Win32 window setup with NUL-terminated strings that outlive the calls; the
        // message loop runs on this thread until WM_QUIT.
        unsafe {
            // Sharp icons on scaled displays.
            SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
            let instance = GetModuleHandleW(std::ptr::null());
            let wc = WNDCLASSW {
                style: 0,
                lpfnWndProc: Some(wndproc),
                cbClsExtra: 0,
                cbWndExtra: 0,
                hInstance: instance,
                hIcon: 0,
                hCursor: 0,
                hbrBackground: 0,
                lpszMenuName: std::ptr::null(),
                lpszClassName: class.as_ptr(),
            };
            RegisterClassW(&wc);
            // A hidden top-level window (not message-only), so taskkill can ask it to close.
            let hwnd = CreateWindowExW(
                0,
                class.as_ptr(),
                title.as_ptr(),
                WS_OVERLAPPED,
                0,
                0,
                0,
                0,
                0,
                0,
                instance,
                std::ptr::null(),
            );
            if hwnd == 0 {
                return;
            }
            let size = GetSystemMetrics(SM_CXSMICON).max(16);
            let (to_ui, from_worker) = channel();
            FROM_WORKER.with(|r| *r.borrow_mut() = Some(from_worker));
            let icon_ok = load_icon(ICON_OK, size);
            let state = State {
                hwnd,
                icon_ok,
                icon_update: load_icon(ICON_UPDATE, size),
                icon_warn: load_icon(ICON_WARN, size),
                status: status::parse(""),
                seen: None,
                syncing_since: None,
                tip: String::new(),
                icon_shown: icon_ok,
                taskbar_created: RegisterWindowMessageW(taskbar.as_ptr()),
                started: Instant::now(),
                last_check: None,
                update: None,
                downloading: None,
                failed: None,
                checking: false,
                up_to_date: false,
                updating: None,
                to_ui,
            };
            STATE.with(|st| *st.borrow_mut() = Some(state));
            refresh(true);
            SetTimer(hwnd, TIMER_ID, TICK_MS, None);
            let mut msg: MSG = std::mem::zeroed();
            while GetMessageW(&mut msg, 0, 0, 0) > 0 {
                TranslateMessage(&msg);
                DispatchMessageW(&msg);
            }
        }
    }
}
