//! Pure logic for the Better AH companion (spec #215).
//!
//! Nothing in this crate does I/O: snapshots go in, sales and stats come out.
//! The `better-ah-companion` binary wraps it with HTTP and files.

pub mod alerts;
pub mod backfill;
pub mod catalog;
pub mod export;
pub mod history;
pub mod infer;
pub mod items;
pub mod ledger;
pub mod market;
pub mod pages;
pub mod prices;
pub mod rank;
pub mod savedvars;
pub mod snapshot;
pub mod snipe;
pub mod stats;
pub mod summary;
pub mod tz;
pub mod value;
pub mod weekdays;

pub use infer::{infer, Inference, Sale};
pub use snapshot::{Listing, Snapshot, TimeLeft};
pub use stats::{Applied, HourRow, Stats};

/// Hours in the rolling stats window.
pub const WINDOW_HOURS: u32 = 30 * 24;
