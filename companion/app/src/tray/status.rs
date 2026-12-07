//! What the tray icon (#383) shows, read from the task's `sync.log`. Pure: the Windows part
//! passes the log text in and formats times itself.
//!
//! Each run of `better-ah-companion-task` appends one line per data file, sell times first:
//! `<HTTP date> updated SellTimes.lua (123 bytes)`, `<date> SellTimes.lua unchanged`,
//! `<date> error: SellTimes.lua: <why>`, or `<date> error: arguments: <why>` when the task's
//! arguments were wrong. Only the sell times line decides whether a run worked, as for the
//! task's own exit code.

use std::time::{Duration, SystemTime};

/// A sync older than this means the hourly task has stopped (task off, PC offline).
pub const STALE_AFTER: Duration = Duration::from_secs(2 * 3600 + 15 * 60);

/// Longest error text shown in the tooltip, which Windows cuts at 127 characters.
const ERROR_CHARS: usize = 60;

#[derive(Debug, PartialEq)]
pub struct Status {
    /// The latest run: when, and its error if it failed.
    pub last: Option<(SystemTime, Option<String>)>,
    /// The latest run that worked.
    pub last_good: Option<SystemTime>,
}

impl Status {
    pub fn failed(&self) -> bool {
        matches!(self.last, Some((_, Some(_))))
    }

    /// The last run worked, but no run has happened for a while.
    pub fn stale(&self, now: SystemTime) -> bool {
        match self.last {
            Some((at, None)) => now.duration_since(at).is_ok_and(|d| d > STALE_AFTER),
            _ => false,
        }
    }

    /// The icon gets the warning dot.
    pub fn warn(&self, now: SystemTime) -> bool {
        self.failed() || self.stale(now)
    }
}

/// The sell times result of one log line, if the line has one: `Ok(())` or `Err(why)`.
fn run_result(line: &str) -> Option<(SystemTime, Result<(), String>)> {
    // "Mon, 07 Dec 2026 11:45:02 GMT" is always 29 characters.
    let (date, rest) = (line.get(..29)?, line.get(30..)?);
    let at = httpdate::parse_http_date(date).ok()?;
    let result = if let Some(why) = rest
        .strip_prefix("error: SellTimes.lua: ")
        .or_else(|| rest.strip_prefix("error: arguments: "))
    {
        Err(why.to_string())
    } else if rest.starts_with("updated SellTimes.lua") || rest == "SellTimes.lua unchanged" {
        Ok(())
    } else {
        return None;
    };
    Some((at, result))
}

pub fn parse(log: &str) -> Status {
    let mut status = Status {
        last: None,
        last_good: None,
    };
    for (at, result) in log.lines().filter_map(run_result) {
        if result.is_ok() {
            status.last_good = Some(at);
        }
        status.last = Some((at, result.err()));
    }
    status
}

fn shorten(s: &str) -> String {
    if s.chars().count() <= ERROR_CHARS {
        s.to_string()
    } else {
        let cut: String = s.chars().take(ERROR_CHARS - 3).collect();
        format!("{cut}...")
    }
}

/// The tooltip. `time` formats a moment as the user reads it ("11:45", "Sun 11:45"); `next` is
/// the next hourly run, already formatted; `syncing` is set after Sync now until the log changes.
pub fn tooltip(
    status: &Status,
    syncing: bool,
    now: SystemTime,
    next: &str,
    time: &dyn Fn(SystemTime) -> String,
) -> String {
    if syncing {
        return "Better AH sync\nSyncing now...".into();
    }
    match &status.last {
        None => format!("Better AH sync\nNo sync yet\nNext sync {next}"),
        Some((at, None)) if status.stale(now) => format!(
            "Better AH sync\nNo sync since {}\nIs the PC offline or the task turned off?",
            time(*at)
        ),
        Some((at, None)) => format!(
            "Better AH sync\nLast sync {}, OK\nNext sync {next}",
            time(*at)
        ),
        Some((at, Some(why))) => format!(
            "Better AH sync failed at {}\n{}\nLast good sync {}",
            time(*at),
            shorten(why),
            status.last_good.map_or("never".to_string(), time)
        ),
    }
}

/// The menu's first, greyed-out line.
pub fn menu_status(
    status: &Status,
    syncing: bool,
    now: SystemTime,
    time: &dyn Fn(SystemTime) -> String,
) -> String {
    if syncing {
        return "Syncing now...".into();
    }
    match &status.last {
        None => "No sync yet".into(),
        Some((at, None)) if status.stale(now) => format!("No sync since {}", time(*at)),
        Some((at, None)) => format!("Last sync {}, OK", time(*at)),
        Some((at, Some(_))) => format!("Last sync {} failed", time(*at)),
    }
}

/// The next hourly run at :45 after `hour:minute` local time, as "HH:45".
pub fn next_sync(hour: u16, minute: u16) -> String {
    let h = if minute < 45 { hour } else { (hour + 1) % 24 };
    format!("{h:02}:45")
}

#[cfg(test)]
mod tests {
    use super::*;

    fn t(s: &str) -> SystemTime {
        httpdate::parse_http_date(s).unwrap()
    }

    fn hhmm(at: SystemTime) -> String {
        let secs = at.duration_since(SystemTime::UNIX_EPOCH).unwrap().as_secs();
        format!("{:02}:{:02}", secs / 3600 % 24, secs / 60 % 60)
    }

    fn now() -> SystemTime {
        t("Mon, 07 Dec 2026 12:00:00 GMT")
    }

    const OK_RUN: &str = "Mon, 07 Dec 2026 10:45:02 GMT updated SellTimes.lua (22900000 bytes)\n\
        Mon, 07 Dec 2026 10:45:03 GMT PriceHistory.lua unchanged\n";

    #[test]
    fn empty_log_has_no_sync() {
        let s = parse("");
        assert_eq!(
            s,
            Status {
                last: None,
                last_good: None
            }
        );
        assert_eq!(
            tooltip(&s, false, now(), "11:45", &hhmm),
            "Better AH sync\nNo sync yet\nNext sync 11:45"
        );
    }

    #[test]
    fn a_good_run_is_ok_even_when_price_history_failed() {
        let log = format!("{OK_RUN}Mon, 07 Dec 2026 11:45:01 GMT SellTimes.lua unchanged\nMon, 07 Dec 2026 11:45:02 GMT error: PriceHistory.lua: HTTP 404\n");
        let s = parse(&log);
        assert_eq!(s.last, Some((t("Mon, 07 Dec 2026 11:45:01 GMT"), None)));
        assert!(!s.failed());
        assert_eq!(
            tooltip(&s, false, now(), "12:45", &hhmm),
            "Better AH sync\nLast sync 11:45, OK\nNext sync 12:45"
        );
        assert_eq!(menu_status(&s, false, now(), &hhmm), "Last sync 11:45, OK");
    }

    #[test]
    fn a_failed_run_shows_why_and_the_last_good_one() {
        let log = format!(
            "{OK_RUN}Mon, 07 Dec 2026 11:45:01 GMT error: SellTimes.lua: no internet connection\n"
        );
        let s = parse(&log);
        assert!(s.failed());
        assert_eq!(s.last_good, Some(t("Mon, 07 Dec 2026 10:45:02 GMT")));
        assert_eq!(
            tooltip(&s, false, now(), "12:45", &hhmm),
            "Better AH sync failed at 11:45\nno internet connection\nLast good sync 10:45"
        );
        assert_eq!(
            menu_status(&s, false, now(), &hhmm),
            "Last sync 11:45 failed"
        );
    }

    #[test]
    fn wrong_arguments_count_as_a_failed_run() {
        let s = parse("Mon, 07 Dec 2026 11:45:01 GMT error: arguments: unknown argument --x\n");
        assert!(s.failed());
        assert!(tooltip(&s, false, now(), "12:45", &hhmm).contains("Last good sync never"));
    }

    #[test]
    fn long_errors_are_cut_so_the_tooltip_fits() {
        let why = "x".repeat(300);
        let s = parse(&format!(
            "Mon, 07 Dec 2026 11:45:01 GMT error: SellTimes.lua: {why}\n"
        ));
        let tip = tooltip(&s, false, now(), "12:45", &hhmm);
        assert!(tip.chars().count() < 128, "{}", tip.len());
        assert!(tip.contains("xxx..."));
    }

    #[test]
    fn garbage_lines_are_skipped() {
        let s = parse("garbage\n\nMon, 07 Dec 2026 11:45:01 GMT something else\n");
        assert_eq!(s.last, None);
    }

    #[test]
    fn syncing_wins() {
        let s = parse(OK_RUN);
        assert_eq!(
            tooltip(&s, true, now(), "12:45", &hhmm),
            "Better AH sync\nSyncing now..."
        );
        assert_eq!(menu_status(&s, true, now(), &hhmm), "Syncing now...");
    }

    #[test]
    fn no_run_for_over_two_hours_is_stale() {
        let s = parse(OK_RUN); // 10:45
        assert!(!s.stale(t("Mon, 07 Dec 2026 12:59:00 GMT")));
        let late = t("Mon, 07 Dec 2026 13:01:00 GMT");
        assert!(s.stale(late) && s.warn(late));
        assert_eq!(
            tooltip(&s, false, late, "13:45", &hhmm),
            "Better AH sync\nNo sync since 10:45\nIs the PC offline or the task turned off?"
        );
        assert_eq!(menu_status(&s, false, late, &hhmm), "No sync since 10:45");
        // A failed run is a failure, not stale.
        let f = parse("Mon, 07 Dec 2026 01:45:01 GMT error: SellTimes.lua: x\n");
        assert!(!f.stale(late) && f.warn(late));
    }

    #[test]
    fn next_sync_is_the_next_quarter_to() {
        assert_eq!(next_sync(11, 0), "11:45");
        assert_eq!(next_sync(11, 44), "11:45");
        assert_eq!(next_sync(11, 45), "12:45");
        assert_eq!(next_sync(23, 50), "00:45");
    }
}
