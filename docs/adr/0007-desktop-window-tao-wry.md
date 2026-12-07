# The desktop window is a WebView2 window from tao + wry

Spec #388 grows the companion into a desktop app: a Ledger dashboard and price alerts. Christian chose its own app window over a browser tab (2026-12-07). The window is a third exe, `better-ah-companion-app.exe`, installed beside the tray icon, which opens it from "Open Better AH" (#391).

We build it with **tao** (windowing) and **wry** (the WebView2 web view), the two crates Tauri is made of, not with Tauri itself. The pages are plain HTML, CSS and JavaScript compiled into the exe, so charts and forms are easy to build and to mock up, and the numbers still come from the pure `core` crate. Tauri would add its CLI, a config file, a bundler and an IPC framework we don't need: the Inno Setup installer (#382) already ships and upgrades the exes, and the tray stays its own small Win32 exe.

## Consequences

- The window needs the WebView2 runtime. It ships with Windows 10 (since 2021) and 11; without it the app exits without a window.
- tao and wry are Windows-only dependencies of the `app` crate, so Linux CI never builds webkit. Their code is checked by the Windows CI job and, locally, with `cargo clippy --target x86_64-pc-windows-gnu` (needs mingw-w64).
- One window at a time: a named mutex, and a second start brings the open window (class `BetterAHApp`) to the front.
- The window remembers its size and position in `%LOCALAPPDATA%\better-ah-companion\window.json`; a place off every screen is centred again.
