//! The Better AH desktop window (#391, spec #388): the Ledger dashboard and price alerts. The
//! tray icon starts it from "Open Better AH". One window at a time: a second start brings the
//! open one to the front. Closing it leaves the tray running.
#![cfg_attr(windows, windows_subsystem = "windows")]

#[cfg_attr(not(windows), allow(dead_code))]
#[path = "../window/place.rs"]
mod place;

#[cfg_attr(not(windows), allow(dead_code))]
#[path = "../tray/ico.rs"]
mod ico;

#[cfg_attr(not(windows), allow(dead_code))]
#[path = "../window/addon_files.rs"]
mod addon_files;

#[allow(dead_code)]
#[path = "../window/alerts_store.rs"]
mod alerts_store;

#[cfg(windows)]
fn main() {
    win::run();
}

#[cfg(not(windows))]
fn main() {
    eprintln!("the Better AH window only runs on Windows");
    std::process::exit(1);
}

#[cfg(windows)]
mod win {
    use std::fs;
    use std::path::{Path, PathBuf};
    use std::sync::{Arc, Mutex};
    use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

    use serde_json::{json, Value};

    use tao::dpi::{LogicalPosition, LogicalSize};
    use tao::event::{Event, WindowEvent};
    use tao::event_loop::{ControlFlow, EventLoopBuilder, EventLoopProxy};
    use tao::platform::windows::{WindowBuilderExtWindows, WindowExtWindows};
    use tao::window::{Window, WindowBuilder};
    use windows_sys::Win32::Foundation::{GetLastError, ERROR_ALREADY_EXISTS};
    use windows_sys::Win32::System::Threading::CreateMutexW;
    use windows_sys::Win32::UI::WindowsAndMessaging::{
        CreateIconFromResourceEx, FindWindowW, GetSystemMetrics, IsIconic, IsZoomed, MessageBoxW,
        SendMessageW, SetForegroundWindow, ShowWindow, ICON_BIG, ICON_SMALL, LR_DEFAULTCOLOR,
        MB_ICONWARNING, MB_OK, SM_CXICON, SM_CXSMICON, SW_RESTORE, SW_SHOW, WM_SETICON,
    };
    use wry::{WebContext, WebViewBuilder};

    use std::collections::{BTreeMap, HashMap};

    use bah_core::alerts::{self, Kind, Prices};
    use bah_core::ledger::Archive;
    use bah_core::ledger::Investment;
    use bah_core::pages;
    use bah_core::rank::WINDOW_LEN;
    use bah_core::summary::{self, Period};

    use crate::addon_files::{self, Watch};
    use crate::alerts_store;
    use crate::place::{self, Place, MIN_SIZE};

    /// How often the SavedVariables files are checked for a logout or /reload.
    const CHECK_EVERY: Duration = Duration::from_secs(5);

    /// What the background reader tells the window.
    enum Note {
        /// The page asked for the current state.
        Ready,
        /// The Ledger state as the page shows it.
        Ledger(Value),
        /// The page wants the overview for a period and character.
        Overview {
            period: Period,
            name: String,
            char: Option<String>,
        },
        /// Any other request from the page (Alerts, #395).
        Ipc(Value),
        /// A request for one of the other pages (#397).
        Page(Value),
        /// A script to run in the page, from a background download.
        Script(String),
    }

    /// The Alerts page's data: each alert with the lowest listing now and its status, and the
    /// automatic alerts of each open investment (#396).
    fn alerts_json(dir: &Path, investments: &BTreeMap<String, Vec<Investment>>) -> Value {
        let rules = alerts_store::load_rules(dir).rules;
        let checked = alerts_store::load_checked(dir);
        let prices = alerts_store::cached_prices(dir);
        let best = alerts_store::cached_best(dir);
        let now = unix(SystemTime::now());
        let lowest = |item: u32| prices.as_ref().and_then(|p| p.items.get(&item).copied());
        // Start of the current or next best window, and whether it is on now.
        let window = |item: u32| {
            best.get(&item).map(|&b| {
                let (start, inside) = alerts::window_at(b, now);
                let until = start + WINDOW_LEN as i64 * 3600;
                json!({ "start": start, "until": until, "inside": inside })
            })
        };
        let sent = |st: Option<&alerts::RuleState>| st.filter(|s| !s.armed).and_then(|s| s.sent_at);
        let list: Vec<Value> = rules
            .iter()
            .map(|r| {
                let offer = lowest(r.item);
                let st = checked.state.rules.get(&r.id);
                json!({
                    "id": r.id, "item": r.item, "name": r.name, "kind": r.kind, "price": r.price,
                    "on": r.on, "lowest": offer.map(|o| o.0), "units": offer.map(|o| o.1),
                    "sent": if r.kind == Kind::Window { st.and_then(|s| s.sent_at) } else { sent(st) },
                    "window": if r.kind == Kind::Window { window(r.item) } else { None },
                })
            })
            .collect();
        let ids = alerts_store::ids_by_name(dir);
        let invs: Vec<Value> = alerts_store::inv_watches(investments, &ids)
            .iter()
            .map(|w| {
                let st = |end: &str| checked.state.investments.get(&format!("{}/{end}", w.key));
                json!({
                    "item": w.item, "name": w.name, "low": w.low, "high": w.high,
                    "lowest": lowest(w.item).map(|o| o.0),
                    "sentLow": sent(st("low")), "sentHigh": sent(st("high")),
                    "window": window(w.item),
                })
            })
            .collect();
        json!({
            "rules": list,
            "investments": invs,
            "recent": checked.recent,
            "pricesAt": prices.map(|p| p.exported_at),
            "now": now,
        })
    }

    /// One item's lowest listing now (cached prices) and median from its sell times file.
    fn item_json(dir: &Path, item: u32) -> Value {
        let offer = alerts_store::cached_prices(dir).and_then(|p| p.items.get(&item).copied());
        let median = ureq::AgentBuilder::new()
            .timeout(Duration::from_secs(20))
            .user_agent("better-ah-companion")
            .build()
            .get(&format!("{}items/{item}.json", alerts_store::SITE))
            .call()
            .ok()
            .and_then(|r| r.into_json::<Value>().ok())
            .and_then(|v| v.get("median")?.as_i64());
        json!({ "item": item, "lowest": offer.map(|o| o.0), "units": offer.map(|o| o.1), "median": median })
    }

    /// Handles a request from the Alerts page; returns the script that answers it.
    fn alerts_ipc(
        msg: &Value,
        proxy: &EventLoopProxy<Note>,
        investments: &BTreeMap<String, Vec<Investment>>,
    ) -> Option<String> {
        let dir = data_dir()?;
        let id = msg["id"].as_u64();
        let error = match msg["cmd"].as_str()? {
            "alerts" => None,
            "names" => {
                let names = fs::read_to_string(dir.join("names.json"))
                    .ok()
                    .and_then(|t| serde_json::from_str::<Value>(&t).ok())
                    .filter(Value::is_object)
                    .unwrap_or_else(|| json!({}));
                return Some(format!("window.bah && bah.names({names})"));
            }
            "item" => {
                let item = u32::try_from(msg["item"].as_u64()?).ok()?;
                let proxy = proxy.clone();
                std::thread::spawn(move || {
                    let v = item_json(&dir, item);
                    let _ = proxy.send_event(Note::Script(format!("window.bah && bah.item({v})")));
                });
                return None;
            }
            "add" => {
                let kind = match msg["kind"].as_str()? {
                    "over" => Kind::Over,
                    "window" => Kind::Window,
                    _ => Kind::Under,
                };
                let item = u32::try_from(msg["item"].as_u64()?).ok()?;
                alerts_store::add(
                    &dir,
                    item,
                    msg["name"].as_str().unwrap_or(""),
                    kind,
                    msg["price"].as_str().unwrap_or(""),
                )
                .err()
            }
            "toggle" => alerts_store::set_on(&dir, id?, None).err(),
            "delete" => alerts_store::delete(&dir, id?).err(),
            _ => return None,
        };
        let mut v = alerts_json(&dir, investments);
        v["error"] = json!(error);
        // Echoed, so the page knows which reply answers its Add.
        v["req"] = msg["req"].clone();
        Some(format!("window.bah && bah.alerts({v})"))
    }

    type Shared = Arc<Mutex<Archive>>;

    /// The overview page's data (#393): the core summary plus open investments at cost.
    fn overview_json(
        archive: &Archive,
        period: Period,
        period_name: &str,
        char: Option<&str>,
        prices: Option<&Prices>,
        ids: &HashMap<String, u32>,
    ) -> Value {
        let now = unix(SystemTime::now());
        let mut v = serde_json::to_value(summary::overview(archive, period, char, now))
            .unwrap_or(Value::Null);
        let invs: Vec<Value> = pages::investments(archive, prices, &|n| ids.get(n).copied())
            .rows
            .into_iter()
            .filter(|i| i.open && i.left > 0)
            .map(|i| {
                json!({
                    "name": i.name,
                    "left": i.left,
                    "cost": i.cost,
                    "low": i.low,
                    "high": i.high,
                    "value": i.value,
                })
            })
            .collect();
        v["investments"] = Value::Array(invs);
        v["pricesAt"] = json!(prices.map(|p| p.exported_at));
        // Echoed, so the page can drop a reply for a choice it has moved on from.
        v["period"] = json!(period_name);
        v["char"] = json!(char);
        v
    }

    /// Transactions, Items, Sniping or Investments (#397), for a request from the page. The
    /// request is echoed, so the page can drop a reply it has moved on from.
    fn page_json(
        msg: &Value,
        archive: &Archive,
        prices: Option<&Prices>,
        ids: &HashMap<String, u32>,
    ) -> Value {
        let now = unix(SystemTime::now());
        let period = msg["period"]
            .as_str()
            .and_then(Period::parse)
            .unwrap_or(Period::Days30);
        let text = |k: &str| {
            msg[k]
                .as_str()
                .filter(|s| !s.is_empty())
                .map(str::to_string)
        };
        let mut v = match msg["cmd"].as_str().unwrap_or("") {
            "transactions" => {
                let filter = pages::TxFilter {
                    char: text("char"),
                    kind: text("kind"),
                    item: text("item"),
                };
                let offset = msg["offset"].as_u64().unwrap_or(0) as usize;
                json!(pages::transactions(
                    archive, period, &filter, now, offset, 50
                ))
            }
            "items" => json!({
                "rows": pages::items(archive, period, text("char").as_deref(), now),
            }),
            "sniping" => json!(pages::sniping(archive, period, now, prices)),
            "investments" => json!(pages::investments(archive, prices, &|n| ids
                .get(n)
                .copied())),
            _ => return Value::Null,
        };
        let mut chars: Vec<&str> = archive.entries.iter().map(|e| e.char.as_str()).collect();
        chars.sort_unstable();
        chars.dedup();
        chars.retain(|c| !c.is_empty());
        v["characters"] = json!(chars);
        v["request"] = msg.clone();
        v
    }

    const CLASS: &str = "BetterAHApp";
    const TITLE: &str = "Better AH";
    const ICON: &[u8] = include_bytes!("../../../../assets/logo/better-ah.ico");
    const HTML: &str = include_str!("../window/ui/index.html");

    fn wide(s: &str) -> Vec<u16> {
        s.encode_utf16().chain(std::iter::once(0)).collect()
    }

    fn data_dir() -> Option<PathBuf> {
        std::env::var_os("LOCALAPPDATA").map(|d| PathBuf::from(d).join("better-ah-companion"))
    }

    fn place_path() -> Option<PathBuf> {
        data_dir().map(|d| d.join("window.json"))
    }

    fn message(text: &str) {
        let (text, title) = (wide(text), wide(TITLE));
        // SAFETY: both strings are NUL-terminated and outlive the call.
        unsafe { MessageBoxW(0, text.as_ptr(), title.as_ptr(), MB_OK | MB_ICONWARNING) };
    }

    /// Brings the open window to the front. True when there was one.
    fn focus_open() -> bool {
        let class = wide(CLASS);
        // SAFETY: NUL-terminated class name; the handle is only used for these calls.
        unsafe {
            let hwnd = FindWindowW(class.as_ptr(), std::ptr::null());
            if hwnd == 0 {
                return false;
            }
            // Restore only a minimized window, so a maximized one stays maximized.
            ShowWindow(
                hwnd,
                if IsIconic(hwnd) != 0 {
                    SW_RESTORE
                } else {
                    SW_SHOW
                },
            );
            SetForegroundWindow(hwnd);
        }
        true
    }

    /// The logo on the title bar and the taskbar.
    fn set_icon(window: &Window) {
        let hwnd = window.hwnd();
        for (which, metric) in [(ICON_SMALL, SM_CXSMICON), (ICON_BIG, SM_CXICON)] {
            // SAFETY: plain metric query.
            let size = unsafe { GetSystemMetrics(metric) }.max(16);
            let Some(bits) = crate::ico::pick(ICON, size as u32) else {
                continue;
            };
            // SAFETY: `bits` is one icon image of the length given; `hwnd` is our window.
            unsafe {
                let icon = CreateIconFromResourceEx(
                    bits.as_ptr(),
                    bits.len() as u32,
                    1,
                    0x0003_0000,
                    size,
                    size,
                    LR_DEFAULTCOLOR,
                );
                if icon != 0 {
                    SendMessageW(hwnd, WM_SETICON, which as usize, icon);
                }
            }
        }
    }

    /// Where the window is now, in logical pixels, for next time.
    fn current_place(window: &Window) -> Option<Place> {
        let scale = window.scale_factor();
        let pos = window.outer_position().ok()?.to_logical::<f64>(scale);
        let size = window.inner_size().to_logical::<f64>(scale);
        Some(Place {
            x: Some(pos.x),
            y: Some(pos.y),
            w: size.width,
            h: size.height,
            maximized: window.is_maximized(),
        })
    }

    fn unix(t: SystemTime) -> i64 {
        t.duration_since(UNIX_EPOCH)
            .map_or(0, |d| d.as_secs() as i64)
    }

    fn wtf_candidates() -> Vec<PathBuf> {
        addon_files::wtf_here(data_dir().as_deref())
    }

    /// The background reader: merges each BetterAH.lua into the archive after WoW rewrites it,
    /// and tells the window.
    fn read_ledger(proxy: EventLoopProxy<Note>, shared: Shared) {
        let Some(path) = data_dir().map(|d| d.join("ledger.json")) else {
            return;
        };
        let status = |archive: &bah_core::ledger::Archive, error: Option<String>| {
            json!({
                "readAt": archive.last_read(),
                "entries": archive.entries.len(),
                "error": error,
            })
        };
        let mut archive = match addon_files::load_archive(&path) {
            Ok(a) => a,
            Err(e) => {
                // Never overwrite a file we can't read: show why and stop.
                let _ = proxy.send_event(Note::Ledger(json!({ "error": e })));
                return;
            }
        };
        if let Ok(mut s) = shared.lock() {
            *s = archive.clone();
        }
        let _ = proxy.send_event(Note::Ledger(status(&archive, None)));
        let mut watch = Watch::default();
        let mut shown_error: Option<String> = None;
        // Set until the archive is saved: a failed save is tried again on every check.
        let mut unsaved = false;
        loop {
            let files = addon_files::saved_files(&wtf_candidates());
            let mut errors = Vec::new();
            if files.is_empty() {
                errors.push("No BetterAH saved data found yet".to_string());
            }
            let mut changed = false;
            for (account, file, modified) in watch.changed(&files) {
                match addon_files::merge_file(&mut archive, &account, &file, unix(modified)) {
                    Ok(_) => {
                        watch.done(&file, modified);
                        changed = true;
                        unsaved = true;
                    }
                    // WoW may still be writing it: try again next time.
                    Err(e) => errors.push(short_error(&file, &e)),
                }
            }
            if changed {
                if let Ok(mut s) = shared.lock() {
                    *s = archive.clone();
                }
            }
            if unsaved {
                match addon_files::save_archive(&path, &archive) {
                    Ok(()) => unsaved = false,
                    Err(e) => errors.push(format!("Couldn't save the Ledger archive ({e})")),
                }
            }
            let error = (!errors.is_empty()).then(|| errors.join("\n"));
            if changed || error != shown_error {
                let _ = proxy.send_event(Note::Ledger(status(&archive, error.clone())));
                shown_error = error;
            }
            std::thread::sleep(CHECK_EVERY);
        }
    }

    fn short_error(file: &Path, e: &str) -> String {
        let account = file
            .parent()
            .and_then(Path::parent)
            .and_then(Path::file_name)
            .map(|n| n.to_string_lossy().into_owned())
            .unwrap_or_default();
        format!("Couldn't read {account}'s saved data ({e})")
    }

    pub fn run() {
        let name = wide("Local\\BetterAHCompanionApp");
        // SAFETY: NUL-terminated name; the mutex lives as long as the process.
        unsafe { CreateMutexW(std::ptr::null(), 0, name.as_ptr()) };
        // SAFETY: reads this thread's last error, set by the call above.
        if unsafe { GetLastError() } == ERROR_ALREADY_EXISTS {
            // The other start may not have made its window yet: wait for it a little, and
            // never open a second one.
            let until = Instant::now() + Duration::from_secs(3);
            while !focus_open() && Instant::now() < until {
                std::thread::sleep(Duration::from_millis(100));
            }
            return;
        }

        let event_loop = EventLoopBuilder::<Note>::with_user_event().build();
        let proxy = event_loop.create_proxy();
        let shared: Shared = Arc::default();
        std::thread::spawn({
            let proxy = proxy.clone();
            let shared = shared.clone();
            move || read_ledger(proxy, shared)
        });
        let screens: Vec<place::Area> = event_loop
            .available_monitors()
            .map(|m| {
                let s = m.scale_factor();
                let p = m.position().to_logical::<f64>(s);
                let z = m.size().to_logical::<f64>(s);
                (p.x, p.y, z.width, z.height)
            })
            .collect();
        let saved = place_path().and_then(|p| fs::read_to_string(p).ok());
        let start = place::restore(saved.as_deref(), &screens);
        // Normal (not maximized) place, kept while the window is maximized.
        let mut normal = start;

        let mut builder = WindowBuilder::new()
            .with_title(TITLE)
            .with_window_classname(CLASS)
            .with_inner_size(LogicalSize::new(start.w, start.h))
            .with_min_inner_size(LogicalSize::new(MIN_SIZE.0, MIN_SIZE.1))
            .with_maximized(start.maximized);
        if let (Some(x), Some(y)) = (start.x, start.y) {
            builder = builder.with_position(LogicalPosition::new(x, y));
        }
        let window = match builder.build(&event_loop) {
            Ok(w) => w,
            Err(_) => return,
        };
        set_icon(&window);
        // WebView2's own files go beside window.json, not into the install folder.
        // "--page=alerts" from a notification's Open button.
        let start_page = std::env::args()
            .find_map(|a| a.strip_prefix("--page=").map(str::to_string))
            .unwrap_or_else(|| "overview".into());
        let loop_proxy = proxy.clone();
        let mut context = WebContext::new(data_dir().map(|d| d.join("webview")));
        let webview = WebViewBuilder::new_with_web_context(&mut context)
            .with_html(HTML)
            .with_initialization_script(format!("window.__startPage = {};", json!(start_page)))
            .with_ipc_handler(move |req| {
                let body = req.body();
                if body == "ready" {
                    let _ = proxy.send_event(Note::Ready);
                    return;
                }
                let Ok(msg) = serde_json::from_str::<Value>(body) else {
                    return;
                };
                if matches!(
                    msg["cmd"].as_str(),
                    Some("transactions" | "items" | "sniping" | "investments")
                ) {
                    let _ = proxy.send_event(Note::Page(msg));
                } else if msg["cmd"] == "overview" {
                    let name = msg["period"].as_str().unwrap_or("30d").to_string();
                    let period = Period::parse(&name).unwrap_or(Period::Days30);
                    let char = msg["char"].as_str().map(str::to_string);
                    let _ = proxy.send_event(Note::Overview { period, name, char });
                } else {
                    let _ = proxy.send_event(Note::Ipc(msg));
                }
            })
            .with_background_color((15, 27, 45, 255))
            .build(&window);
        let Ok(webview) = webview else {
            message(
                "Better AH needs Microsoft Edge WebView2, which comes with Windows 10 and 11. \
                 Install the WebView2 Runtime from microsoft.com and try again.",
            );
            return;
        };

        let mut ledger = json!({ "readAt": null, "entries": 0 });
        event_loop.run(move |event, _, flow| {
            *flow = ControlFlow::Wait;
            let _keep = &context;
            let push = |v: &Value| {
                let _ = webview.evaluate_script(&format!("window.bah && bah.ledger({v})"));
            };
            let event = match event {
                Event::UserEvent(Note::Ready) => {
                    push(&ledger);
                    return;
                }
                Event::UserEvent(Note::Ledger(v)) => {
                    ledger = v;
                    push(&ledger);
                    return;
                }
                Event::UserEvent(Note::Page(msg)) => {
                    // Files first, so the archive is locked only for the sums.
                    let dir = data_dir();
                    let prices = dir.as_deref().and_then(alerts_store::cached_prices);
                    let ids = dir
                        .as_deref()
                        .map(alerts_store::ids_by_name)
                        .unwrap_or_default();
                    if let Ok(a) = shared.lock() {
                        let v = page_json(&msg, &a, prices.as_ref(), &ids);
                        let _ = webview.evaluate_script(&format!("window.bah && bah.page({v})"));
                    }
                    return;
                }
                Event::UserEvent(Note::Overview { period, name, char }) => {
                    let dir = data_dir();
                    let prices = dir.as_deref().and_then(alerts_store::cached_prices);
                    let ids = dir
                        .as_deref()
                        .map(alerts_store::ids_by_name)
                        .unwrap_or_default();
                    if let Ok(a) = shared.lock() {
                        let v = overview_json(
                            &a,
                            period,
                            &name,
                            char.as_deref(),
                            prices.as_ref(),
                            &ids,
                        );
                        let _ =
                            webview.evaluate_script(&format!("window.bah && bah.overview({v})"));
                    }
                    return;
                }
                Event::UserEvent(Note::Ipc(msg)) => {
                    // Only the investments, and the lock let go before any file is read.
                    let investments = shared
                        .lock()
                        .map(|a| a.investments.clone())
                        .unwrap_or_default();
                    if let Some(script) = alerts_ipc(&msg, &loop_proxy, &investments) {
                        let _ = webview.evaluate_script(&script);
                    }
                    return;
                }
                Event::UserEvent(Note::Script(script)) => {
                    let _ = webview.evaluate_script(&script);
                    return;
                }
                other => other,
            };
            if let Event::WindowEvent { event, .. } = event {
                match event {
                    WindowEvent::Moved(_) | WindowEvent::Resized(_) => {
                        // Asked of Windows itself: tao sends Moved before it marks the window
                        // maximized, so the full-screen rectangle would replace the normal place.
                        let hwnd = window.hwnd();
                        // SAFETY: our own window.
                        let (zoomed, iconic) = unsafe { (IsZoomed(hwnd), IsIconic(hwnd)) };
                        if zoomed == 0 && iconic == 0 {
                            if let Some(p) = current_place(&window) {
                                normal = p;
                            }
                        }
                    }
                    WindowEvent::CloseRequested => {
                        let mut p = normal;
                        // SAFETY: our own window.
                        p.maximized = unsafe { IsZoomed(window.hwnd()) } != 0;
                        if let Some(path) = place_path() {
                            if let Some(dir) = path.parent() {
                                let _ = fs::create_dir_all(dir);
                            }
                            let _ = fs::write(path, place::save(&p));
                        }
                        *flow = ControlFlow::Exit;
                    }
                    _ => {}
                }
            }
        });
    }
}
