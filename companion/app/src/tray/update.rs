//! Self-update (#389): which companion release is newer than the running one, read from
//! GitHub's release list. Pure: the tray fetches the JSON and downloads the setup itself.

use serde_json::Value;

/// The release list the tray reads (public repo, no token needed).
pub const RELEASES_URL: &str = "https://api.github.com/repos/chsko/better-ah/releases?per_page=30";
/// Only setups from this repo's own release downloads are run.
const DOWNLOAD_PREFIX: &str = "https://github.com/chsko/better-ah/releases/download/";
const TAG_PREFIX: &str = "companion-v";
pub const SETUP_NAME: &str = "BetterAH-Companion-Setup.exe";
/// A setup outside this size range is not ours (today's is about 3 MB).
const MIN_SETUP: u64 = 100_000;
pub const MAX_SETUP: u64 = 100_000_000;

pub type Version = (u32, u32, u32);

#[derive(Debug, PartialEq, Clone)]
pub struct Update {
    pub version: Version,
    pub url: String,
    pub size: u64,
    /// The SHA-256 GitHub lists for the setup, lower-case hex.
    pub sha256: String,
}

/// Hosts a setup download may come from after GitHub's redirects.
const DOWNLOAD_HOSTS: [&str; 3] = [
    "github.com",
    "objects.githubusercontent.com",
    "release-assets.githubusercontent.com",
];

/// True for an https URL on one of GitHub's download hosts.
pub fn download_url_ok(url: &str) -> bool {
    let Some(rest) = url.strip_prefix("https://") else {
        return false;
    };
    let host = rest.split(['/', '?', '#']).next().unwrap_or("");
    DOWNLOAD_HOSTS.contains(&host)
}

/// "0.3.0" (or "companion-v0.3.0") as numbers.
pub fn parse_version(s: &str) -> Option<Version> {
    let s = s.strip_prefix(TAG_PREFIX).unwrap_or(s);
    let mut parts = s.split('.').map(|p| p.parse::<u32>().ok());
    let v = (parts.next()??, parts.next()??, parts.next()??);
    parts.next().is_none().then_some(v)
}

pub fn show(v: Version) -> String {
    format!("{}.{}.{}", v.0, v.1, v.2)
}

/// The newest published companion release above `current` that has a setup, if any.
pub fn newest(releases: &Value, current: Version) -> Option<Update> {
    releases
        .as_array()?
        .iter()
        .filter(|r| {
            !r["draft"].as_bool().unwrap_or(true) && !r["prerelease"].as_bool().unwrap_or(true)
        })
        .filter_map(|r| {
            let tag = r["tag_name"].as_str()?;
            if !tag.starts_with(TAG_PREFIX) {
                return None;
            }
            let version = parse_version(tag)?;
            let asset = r["assets"]
                .as_array()?
                .iter()
                .find(|a| a["name"].as_str() == Some(SETUP_NAME))?;
            let url = asset["browser_download_url"].as_str()?;
            let size = asset["size"].as_u64()?;
            let sha256 = asset["digest"].as_str()?.strip_prefix("sha256:")?;
            if sha256.len() != 64 || !sha256.bytes().all(|b| b.is_ascii_hexdigit()) {
                return None;
            }
            let ok = url.starts_with(DOWNLOAD_PREFIX)
                && url.ends_with(&format!("/{tag}/{SETUP_NAME}"))
                && (MIN_SETUP..=MAX_SETUP).contains(&size);
            ok.then(|| Update {
                version,
                url: url.to_string(),
                size,
                sha256: sha256.to_ascii_lowercase(),
            })
        })
        .filter(|u| u.version > current)
        .max_by_key(|u| u.version)
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

/// Checks a downloaded setup: the size and SHA-256 GitHub listed, and a Windows program.
pub fn check_download(bytes: &[u8], update: &Update) -> Result<(), String> {
    if bytes.len() as u64 != update.size {
        return Err(format!(
            "the download has {} bytes, not the {} GitHub lists",
            bytes.len(),
            update.size
        ));
    }
    if !bytes.starts_with(b"MZ") {
        return Err("the download is not a Windows program".into());
    }
    let got = hex(ring::digest::digest(&ring::digest::SHA256, bytes).as_ref());
    if got != update.sha256 {
        return Err("the download's SHA-256 doesn't match the one GitHub lists".into());
    }
    Ok(())
}

/// Where the update item in the tray menu stands (#408): one item does it all.
#[derive(Debug, Default, Clone, Copy)]
pub struct UpdateUi {
    pub updating: Option<Version>,
    pub downloading: Option<Version>,
    pub checking: bool,
    /// A newer version that is known but not installed (its install failed).
    pub known: Option<Version>,
    /// The last check found nothing newer.
    pub up_to_date: bool,
}

/// What a click on the update item does.
#[derive(Debug, PartialEq)]
pub enum UpdateClick {
    Install,
    Check,
    /// Greyed out: something is already running.
    Nothing,
}

/// The update item's label and what a click does.
pub fn menu_item(ui: UpdateUi, current: Version) -> (String, UpdateClick) {
    if let Some(v) = ui.updating {
        (format!("Updating to {}...", show(v)), UpdateClick::Nothing)
    } else if let Some(v) = ui.downloading {
        (format!("Downloading {}...", show(v)), UpdateClick::Nothing)
    } else if ui.checking {
        ("Checking for updates...".into(), UpdateClick::Nothing)
    } else if let Some(v) = ui.known {
        (format!("Install {}", show(v)), UpdateClick::Install)
    } else if ui.up_to_date {
        (
            format!("Up to date ({})", show(current)),
            UpdateClick::Check,
        )
    } else {
        (
            format!("Check for updates ({})", show(current)),
            UpdateClick::Check,
        )
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn release(tag: &str, size: u64) -> Value {
        json!({
            "tag_name": tag,
            "draft": false,
            "prerelease": false,
            "assets": [
                {"name": "better-ah-companion.exe", "browser_download_url": format!("{DOWNLOAD_PREFIX}{tag}/better-ah-companion.exe"), "size": 2_000_000},
                {"name": SETUP_NAME, "browser_download_url": format!("{DOWNLOAD_PREFIX}{tag}/{SETUP_NAME}"), "size": size, "digest": format!("sha256:{}", "AB".repeat(32))}
            ]
        })
    }

    #[test]
    fn one_update_item_follows_the_state() {
        let cur = (0, 4, 1);
        let ui = UpdateUi::default();
        assert_eq!(
            menu_item(ui, cur),
            ("Check for updates (0.4.1)".into(), UpdateClick::Check)
        );
        let ui = UpdateUi {
            up_to_date: true,
            ..UpdateUi::default()
        };
        assert_eq!(
            menu_item(ui, cur),
            ("Up to date (0.4.1)".into(), UpdateClick::Check)
        );
        let ui = UpdateUi {
            known: Some((0, 5, 0)),
            up_to_date: true,
            ..UpdateUi::default()
        };
        assert_eq!(
            menu_item(ui, cur),
            ("Install 0.5.0".into(), UpdateClick::Install)
        );
        let ui = UpdateUi {
            checking: true,
            known: Some((0, 5, 0)),
            ..UpdateUi::default()
        };
        assert_eq!(
            menu_item(ui, cur),
            ("Checking for updates...".into(), UpdateClick::Nothing)
        );
        let ui = UpdateUi {
            downloading: Some((0, 5, 0)),
            checking: true,
            ..UpdateUi::default()
        };
        assert_eq!(
            menu_item(ui, cur),
            ("Downloading 0.5.0...".into(), UpdateClick::Nothing)
        );
        let ui = UpdateUi {
            updating: Some((0, 5, 0)),
            downloading: Some((0, 5, 0)),
            ..UpdateUi::default()
        };
        assert_eq!(
            menu_item(ui, cur),
            ("Updating to 0.5.0...".into(), UpdateClick::Nothing)
        );
    }

    #[test]
    fn parses_versions() {
        assert_eq!(parse_version("0.3.0"), Some((0, 3, 0)));
        assert_eq!(parse_version("companion-v1.12.3"), Some((1, 12, 3)));
        assert_eq!(parse_version("0.3"), None);
        assert_eq!(parse_version("0.3.0.1"), None);
        assert_eq!(parse_version("v0.3.x"), None);
        assert!(parse_version("0.10.0") > parse_version("0.9.9"));
    }

    #[test]
    fn picks_the_newest_newer_release() {
        let list = json!([
            release("companion-v0.3.0", 3_000_000),
            release("companion-v0.5.0", 3_000_000),
            release("companion-v0.4.0", 3_000_000)
        ]);
        let u = newest(&list, (0, 3, 0)).unwrap();
        assert_eq!(u.version, (0, 5, 0));
        assert_eq!(
            u.url,
            format!("{DOWNLOAD_PREFIX}companion-v0.5.0/{SETUP_NAME}")
        );
        assert_eq!(newest(&list, (0, 5, 0)), None);
        assert_eq!(newest(&list, (0, 3, 0)).unwrap().sha256, "ab".repeat(32));
        assert_eq!(newest(&list, (0, 6, 0)), None);
    }

    #[test]
    fn skips_drafts_prereleases_other_tags_and_releases_without_a_setup() {
        let mut draft = release("companion-v0.9.0", 3_000_000);
        draft["draft"] = json!(true);
        let mut pre = release("companion-v0.8.0", 3_000_000);
        pre["prerelease"] = json!(true);
        let mut no_setup = release("companion-v0.7.0", 3_000_000);
        no_setup["assets"] = json!([]);
        let other = release("addon-v2.0.0", 3_000_000);
        let list = json!([draft, pre, no_setup, other]);
        assert_eq!(newest(&list, (0, 3, 0)), None);
        assert_eq!(newest(&json!({"message": "rate limited"}), (0, 3, 0)), None);
    }

    #[test]
    fn refuses_setups_from_elsewhere_or_of_odd_size() {
        let mut elsewhere = release("companion-v0.4.0", 3_000_000);
        elsewhere["assets"][1]["browser_download_url"] =
            json!("https://evil.example/BetterAH-Companion-Setup.exe");
        let mut other_tag = release("companion-v0.4.0", 3_000_000);
        other_tag["assets"][1]["browser_download_url"] =
            json!(format!("{DOWNLOAD_PREFIX}companion-v0.1.0/{SETUP_NAME}"));
        let tiny = release("companion-v0.4.0", 10);
        let mut no_digest = release("companion-v0.4.0", 3_000_000);
        no_digest["assets"][1]["digest"] = json!(null);
        let mut bad_digest = release("companion-v0.4.0", 3_000_000);
        bad_digest["assets"][1]["digest"] = json!("sha256:xyz");
        let list = json!([elsewhere, other_tag, tiny, no_digest, bad_digest]);
        assert_eq!(newest(&list, (0, 3, 0)), None);
    }

    #[test]
    fn checks_downloads() {
        // sha256("MZab")
        let sha = hex(ring::digest::digest(&ring::digest::SHA256, b"MZab").as_ref());
        let u = Update {
            version: (0, 4, 0),
            url: String::new(),
            size: 4,
            sha256: sha,
        };
        assert!(check_download(b"MZab", &u).is_ok());
        assert!(check_download(b"MZac", &u).unwrap_err().contains("SHA-256"));
        assert!(check_download(b"MZa", &u).is_err());
        assert!(check_download(b"<htm", &u).is_err());
    }

    #[test]
    fn downloads_only_from_github_over_https() {
        assert!(download_url_ok(
            "https://github.com/chsko/better-ah/releases/download/x"
        ));
        assert!(download_url_ok(
            "https://release-assets.githubusercontent.com/github-production-release-asset/1?sp=r"
        ));
        assert!(download_url_ok("https://objects.githubusercontent.com/x"));
        assert!(!download_url_ok("http://github.com/x"));
        assert!(!download_url_ok("https://github.com.evil.example/x"));
        assert!(!download_url_ok("https://evil.example/github.com"));
    }
}
