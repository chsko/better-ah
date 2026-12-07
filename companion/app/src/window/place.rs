//! Where the Better AH window (#391) opens: its last size and position, kept in
//! `%LOCALAPPDATA%\better-ah-companion\window.json`. Pure, so it is tested off Windows.

use serde::{Deserialize, Serialize};

/// Size the window opens at the first time, in logical pixels (the mockup's size).
pub const DEFAULT_SIZE: (f64, f64) = (1280.0, 800.0);
/// Smallest size the window can be made, in logical pixels.
pub const MIN_SIZE: (f64, f64) = (900.0, 600.0);

/// The window's place in logical pixels. `x`/`y` are None until it has been moved once.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Place {
    pub x: Option<f64>,
    pub y: Option<f64>,
    pub w: f64,
    pub h: f64,
    #[serde(default)]
    pub maximized: bool,
}

impl Default for Place {
    fn default() -> Self {
        Place {
            x: None,
            y: None,
            w: DEFAULT_SIZE.0,
            h: DEFAULT_SIZE.1,
            maximized: false,
        }
    }
}

/// A screen area in logical pixels: (x, y, w, h).
pub type Area = (f64, f64, f64, f64);

/// The saved place read from `text`, made safe for the screens there are now: a broken file
/// gives the default; the size is kept between the minimum and the largest screen; a window
/// whose title bar would be off every screen (a monitor was unplugged) is centred on the first.
pub fn restore(text: Option<&str>, screens: &[Area]) -> Place {
    let mut p: Place = text
        .and_then(|t| serde_json::from_str(t).ok())
        .unwrap_or_default();
    let finite = |v: f64| v.is_finite();
    if !finite(p.w) || !finite(p.h) {
        p = Place::default();
    }
    let (max_w, max_h) = screens
        .iter()
        .fold((0.0_f64, 0.0_f64), |(w, h), s| (w.max(s.2), h.max(s.3)));
    let fit = |v: f64, min: f64, max: f64| {
        if max >= min {
            v.clamp(min, max)
        } else {
            v.max(min)
        }
    };
    p.w = fit(p.w, MIN_SIZE.0, max_w);
    p.h = fit(p.h, MIN_SIZE.1, max_h);
    if let (Some(x), Some(y)) = (p.x, p.y) {
        // Some of the title bar (its top 40 px, 100 px wide) must be on a screen.
        let visible = finite(x)
            && finite(y)
            && screens.iter().any(|s| {
                x + p.w > s.0 + 100.0 && x < s.0 + s.2 - 100.0 && y >= s.1 && y < s.1 + s.3 - 40.0
            });
        if !visible {
            p.x = None;
            p.y = None;
        }
    } else {
        p.x = None;
        p.y = None;
    }
    if p.x.is_none() {
        if let Some(s) = screens.first() {
            p.x = Some(s.0 + ((s.2 - p.w) / 2.0).max(0.0));
            p.y = Some(s.1 + ((s.3 - p.h) / 2.0).max(0.0));
        }
    }
    p
}

/// The text saved for `p`.
pub fn save(p: &Place) -> String {
    serde_json::to_string(p).unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use super::*;

    const SCREEN: Area = (0.0, 0.0, 1920.0, 1080.0);

    #[test]
    fn first_start_centres_the_default_size() {
        let p = restore(None, &[SCREEN]);
        assert_eq!((p.w, p.h), DEFAULT_SIZE);
        assert_eq!((p.x, p.y), (Some(320.0), Some(140.0)));
        assert!(!p.maximized);
    }

    #[test]
    fn saved_place_round_trips() {
        let p = Place {
            x: Some(100.0),
            y: Some(50.0),
            w: 1000.0,
            h: 700.0,
            maximized: true,
        };
        assert_eq!(restore(Some(&save(&p)), &[SCREEN]), p);
    }

    #[test]
    fn broken_file_gives_the_default() {
        let p = restore(Some("{ not json"), &[SCREEN]);
        assert_eq!((p.w, p.h), DEFAULT_SIZE);
    }

    #[test]
    fn size_is_kept_between_minimum_and_screen() {
        let tiny = r#"{"x":10,"y":10,"w":200,"h":100}"#;
        let p = restore(Some(tiny), &[SCREEN]);
        assert_eq!((p.w, p.h), MIN_SIZE);
        let huge = r#"{"x":0,"y":0,"w":9000,"h":9000}"#;
        let p = restore(Some(huge), &[SCREEN]);
        assert_eq!((p.w, p.h), (1920.0, 1080.0));
    }

    #[test]
    fn window_on_an_unplugged_screen_comes_back() {
        // Saved on a second screen to the right that is gone now.
        let saved = r#"{"x":2200,"y":100,"w":1280,"h":800}"#;
        let p = restore(Some(saved), &[SCREEN]);
        assert_eq!((p.x, p.y), (Some(320.0), Some(140.0)));
        // Still there: kept.
        let second = (1920.0, 0.0, 1920.0, 1080.0);
        let p = restore(Some(saved), &[SCREEN, second]);
        assert_eq!((p.x, p.y), (Some(2200.0), Some(100.0)));
    }

    #[test]
    fn title_bar_above_the_screen_comes_back() {
        let p = restore(Some(r#"{"x":100,"y":-300,"w":1280,"h":800}"#), &[SCREEN]);
        assert_eq!(p.y, Some(140.0));
    }

    #[test]
    fn no_screens_keeps_the_size() {
        let p = restore(None, &[]);
        assert_eq!((p.w, p.h), DEFAULT_SIZE);
        assert_eq!(p.x, None);
    }
}
