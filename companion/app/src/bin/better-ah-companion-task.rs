//! Windowless `sync` for the scheduled task (#220): same as `better-ah-companion sync`, but
//! built for the Windows GUI subsystem so no console window flashes up every hour. It writes
//! one line per run to `%LOCALAPPDATA%\better-ah-companion\sync.log` instead of the console.
#![cfg_attr(windows, windows_subsystem = "windows")]

#[path = "../sync.rs"]
mod sync;

use std::fs;
use std::path::PathBuf;
use std::process::ExitCode;
use std::time::SystemTime;

/// Lines of history kept in the log.
const LOG_LINES: usize = 200;

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let rest = match args.first().map(String::as_str) {
        Some("sync") => &args[1..],
        _ => &args[..],
    };
    let results = match sync::parse_sync_args(rest) {
        Ok(a) => sync::sync_all(&sync::Http, &a.url, &a.target),
        Err(e) => vec![("arguments", Err(e))],
    };
    for (name, result) in &results {
        let line = match result {
            Ok(sync::Outcome::Written(n)) => format!("updated {name} ({n} bytes)"),
            Ok(sync::Outcome::Unchanged) => format!("{name} unchanged"),
            Err(e) => format!("error: {name}: {e}"),
        };
        log(&line);
    }
    // The run counts as failed only when the sell times file failed: price history is extra,
    // and an error there (say before Pages has the file) is in the log.
    if results.first().is_some_and(|(_, r)| r.is_ok()) {
        ExitCode::SUCCESS
    } else {
        ExitCode::FAILURE
    }
}

fn log(line: &str) {
    let Some(dir) =
        std::env::var_os("LOCALAPPDATA").map(|d| PathBuf::from(d).join("better-ah-companion"))
    else {
        return;
    };
    let _ = fs::create_dir_all(&dir);
    let path = dir.join("sync.log");
    let old = fs::read_to_string(&path).unwrap_or_default();
    let mut lines: Vec<&str> = old.lines().collect();
    let entry = format!("{} {line}", httpdate::fmt_http_date(SystemTime::now()));
    lines.push(&entry);
    let start = lines.len().saturating_sub(LOG_LINES);
    let _ = fs::write(&path, lines[start..].join("\n") + "\n");
}
