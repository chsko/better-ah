//! What `better-ah-companion.exe` does when it is double-clicked (#382): Windows opens a console
//! window just for it, which closes the moment the program ends. Without arguments it used to
//! print the usage and vanish; now it says what the program is and waits for Enter.

use std::io::{BufRead, Write};

/// The text shown when the exe is double-clicked.
pub const EXPLAIN: &str = "Better AH companion

This program keeps Better AH's sell times and price history data up to date. You don't need to
run it yourself: the setup (BetterAH-Companion-Setup.exe) turns on a sync that runs every hour
and at logon, and puts the Better AH icon in the tray.

Sync log: %LOCALAPPDATA%\\better-ah-companion\\sync.log
To sync now, run this in a terminal: schtasks /Run /TN \"Better AH sync\"

Press Enter to close this window.";

/// True when this process is alone in its console, i.e. Windows opened the console for it
/// because it was started from Explorer, not from a terminal.
#[cfg(windows)]
pub fn is_own_window() -> bool {
    #[link(name = "kernel32")]
    extern "system" {
        fn GetConsoleProcessList(list: *mut u32, count: u32) -> u32;
    }
    let mut ids = [0u32; 2];
    // SAFETY: the buffer holds `ids.len()` process ids, as the call is told.
    let n = unsafe { GetConsoleProcessList(ids.as_mut_ptr(), ids.len() as u32) };
    n == 1
}

#[cfg(not(windows))]
pub fn is_own_window() -> bool {
    false
}

pub fn explain_and_wait() {
    println!("{EXPLAIN}");
    let _ = std::io::stdout().flush();
    let _ = std::io::stdin().lock().read_line(&mut String::new());
}
