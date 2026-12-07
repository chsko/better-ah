//! The Better AH tray icon (#383): shows whether the hourly sync works and offers Sync now,
//! the sell times page and the sync log. It never syncs itself: the "Better AH sync" task does,
//! so quitting the icon leaves the hourly sync running. The setup starts it at logon.
#![cfg_attr(windows, windows_subsystem = "windows")]

// Off Windows only the tests use it.
#[cfg_attr(not(windows), allow(dead_code))]
#[path = "../tray/status.rs"]
mod status;

#[cfg_attr(not(windows), allow(dead_code))]
#[path = "../tray/ico.rs"]
mod ico;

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
    use std::cell::RefCell;
    use std::path::PathBuf;
    use std::process::Command;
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
        ShellExecuteW, Shell_NotifyIconW, NIF_ICON, NIF_MESSAGE, NIF_TIP, NIM_ADD, NIM_DELETE,
        NIM_MODIFY, NOTIFYICONDATAW,
    };
    use windows_sys::Win32::UI::WindowsAndMessaging::*;

    use crate::status::{self, Status};

    const TASK_NAME: &str = "Better AH sync";
    const PAGE_URL: &str = "https://chsko.github.io/better-ah/";
    const ICON_OK: &[u8] = include_bytes!("../../../../assets/logo/better-ah.ico");
    const ICON_WARN: &[u8] = include_bytes!("../../../../assets/logo/better-ah-error.ico");
    const WM_TRAY: u32 = WM_APP + 1;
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

    struct State {
        hwnd: HWND,
        icon_ok: HICON,
        icon_warn: HICON,
        status: Status,
        /// The log's length and change time when last read.
        seen: Option<(u64, SystemTime)>,
        syncing_since: Option<Instant>,
        tip: String,
        warn_shown: bool,
        taskbar_created: u32,
    }

    thread_local! {
        static STATE: RefCell<Option<State>> = const { RefCell::new(None) };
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
        nid.hIcon = if s.warn_shown { s.icon_warn } else { s.icon_ok };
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
        if add || tip != s.tip || warn != s.warn_shown {
            s.tip = tip;
            s.warn_shown = warn;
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
        let line = with_state(|s| {
            status::menu_status(
                &s.status,
                s.syncing_since.is_some(),
                SystemTime::now(),
                &local_time,
            )
        })
        .unwrap_or_default();
        let items: [(u32, usize, String); 7] = [
            (MF_STRING | MF_GRAYED, 0, line),
            (MF_SEPARATOR, 0, String::new()),
            (MF_STRING, CMD_SYNC, "Sync now".into()),
            (MF_STRING, CMD_PAGE, "Open sell times page".into()),
            (MF_STRING, CMD_LOG, "Open sync log".into()),
            (MF_SEPARATOR, 0, String::new()),
            (
                MF_STRING,
                CMD_QUIT,
                "Quit (hourly sync keeps running)".into(),
            ),
        ];
        let texts: Vec<Vec<u16>> = items.iter().map(|(_, _, t)| wide(t)).collect();
        // SAFETY: the menu and strings live until TrackPopupMenu returns; the menu is destroyed.
        let cmd = unsafe {
            let menu = CreatePopupMenu();
            for ((flags, id, _), text) in items.iter().zip(&texts) {
                AppendMenuW(menu, *flags, *id, text.as_ptr());
            }
            SetMenuDefaultItem(menu, CMD_SYNC as u32, 0);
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
            CMD_SYNC => sync_now(hwnd),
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
            let state = State {
                hwnd,
                icon_ok: load_icon(ICON_OK, size),
                icon_warn: load_icon(ICON_WARN, size),
                status: status::parse(""),
                seen: None,
                syncing_since: None,
                tip: String::new(),
                warn_shown: false,
                taskbar_created: RegisterWindowMessageW(taskbar.as_ptr()),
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
