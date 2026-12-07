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
    use std::path::PathBuf;
    use std::time::{Duration, Instant};

    use tao::dpi::{LogicalPosition, LogicalSize};
    use tao::event::{Event, WindowEvent};
    use tao::event_loop::{ControlFlow, EventLoop};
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

    use crate::place::{self, Place, MIN_SIZE};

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

        let event_loop = EventLoop::new();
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
        let mut context = WebContext::new(data_dir().map(|d| d.join("webview")));
        let webview = WebViewBuilder::new_with_web_context(&mut context)
            .with_html(HTML)
            .with_background_color((15, 27, 45, 255))
            .build(&window);
        let Ok(webview) = webview else {
            message(
                "Better AH needs Microsoft Edge WebView2, which comes with Windows 10 and 11. \
                 Install the WebView2 Runtime from microsoft.com and try again.",
            );
            return;
        };

        event_loop.run(move |event, _, flow| {
            *flow = ControlFlow::Wait;
            let _keep = (&webview, &context);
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
