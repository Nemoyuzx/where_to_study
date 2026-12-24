use std::sync::LazyLock;
use std::time::Duration;

use regex::Regex;
use serde::{Deserialize, Serialize};

const ENDPOINT: &str = "https://where-to-study.cn/api/releases/latest";
const REPOSITORY: &str = "Nemoyuzx/where_to_study";
const RELEASE_URL_PREFIX: &str = "https://github.com/Nemoyuzx/where_to_study/releases/tag/";
const MAX_RESPONSE_BYTES: usize = 256 * 1024;
const MAX_NOTES_CHARS: usize = 1_500;

#[derive(Debug, Serialize, PartialEq, Eq)]
pub(crate) struct UpdateNotice {
    version: String,
    notes: String,
    url: String,
}

#[derive(Deserialize)]
struct LatestRelease {
    status: String,
    repository: String,
    release: Release,
}

#[derive(Deserialize)]
struct Release {
    tag_name: String,
    html_url: String,
    #[serde(default)]
    draft: bool,
    #[serde(default)]
    prerelease: bool,
    #[serde(default)]
    body: String,
    #[serde(default)]
    update_summary: String,
}

pub(crate) fn platform() -> Option<&'static str> {
    match std::env::consts::OS {
        "windows" => Some("Windows"),
        "linux" => Some("Linux"),
        _ => None,
    }
}

pub(crate) fn supports_automatic_checks() -> bool {
    platform().is_some() && cfg!(feature = "custom-protocol") && !cfg!(debug_assertions)
}

fn version_triplet(version: &str) -> Option<[u32; 3]> {
    let mut parts = version.split('.');
    let mut numbers = [0; 3];
    for number in &mut numbers {
        let part = parts.next()?;
        if part.is_empty()
            || part.len() > 9
            || (part.len() > 1 && part.starts_with('0'))
            || !part.bytes().all(|byte| byte.is_ascii_digit())
        {
            return None;
        }
        *number = part.parse().ok()?;
    }
    parts.next().is_none().then_some(numbers)
}

fn heading(line: &str) -> Option<(usize, &str)> {
    let line = line.trim_start();
    let level = line.bytes().take_while(|byte| *byte == b'#').count();
    if !(1..=6).contains(&level) {
        return None;
    }
    Some((level, line[level..].strip_prefix(' ')?.trim()))
}

fn platform_notes(body: &str, platform: &str) -> String {
    let mut lines = body.lines();
    let Some(level) = lines.find_map(|line| {
        let (level, title) = heading(line)?;
        title
            .split(|c: char| !c.is_ascii_alphanumeric())
            .any(|word| word.eq_ignore_ascii_case(platform))
            .then_some(level)
    }) else {
        return String::new();
    };
    lines
        .take_while(|line| heading(line).is_none_or(|(next, _)| next > level))
        .collect::<Vec<_>>()
        .join("\n")
}

fn plain_notes(markdown: &str) -> String {
    static LINK: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"!?\[([^\]\n]*)\]\([^\)\n]*\)").unwrap());
    static URL: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"https?://[^\s<>]+").unwrap());
    static TAG: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"<[^<>\n]*>").unwrap());
    let text = LINK.replace_all(markdown, "$1");
    let text = URL.replace_all(&text, "");
    let text = TAG.replace_all(&text, "");
    text.trim()
        .chars()
        .filter(|c| !c.is_control() || *c == '\n')
        .take(MAX_NOTES_CHARS)
        .collect()
}

fn release_notes(release: &Release, platform: &str) -> String {
    let platform_section = platform_notes(&release.body, platform);
    for source in [platform_section.as_str(), release.update_summary.as_str()] {
        let notes = plain_notes(source);
        if !notes.is_empty() {
            return notes;
        }
    }
    let first_paragraph = release
        .body
        .lines()
        .skip_while(|line| line.trim().is_empty() || heading(line).is_some())
        .take_while(|line| !line.trim().is_empty() && heading(line).is_none())
        .collect::<Vec<_>>()
        .join("\n");
    plain_notes(&first_paragraph)
}

fn parse_release(
    bytes: &[u8],
    installed: &str,
    platform: &str,
) -> Result<Option<UpdateNotice>, ()> {
    let payload: LatestRelease = serde_json::from_slice(bytes).map_err(|_| ())?;
    let release = payload.release;
    if payload.status != "healthy"
        || payload.repository != REPOSITORY
        || release.draft
        || release.prerelease
    {
        return Err(());
    }
    let version = release.tag_name.strip_prefix('v').ok_or(())?;
    let candidate = version_triplet(version).ok_or(())?;
    let url = format!("{RELEASE_URL_PREFIX}{}", release.tag_name);
    if release.html_url != url {
        return Err(());
    }
    if candidate <= version_triplet(installed).ok_or(())? {
        return Ok(None);
    }
    Ok(Some(UpdateNotice {
        version: version.to_owned(),
        notes: release_notes(&release, platform),
        url,
    }))
}

async fn fetch_release() -> Result<Vec<u8>, ()> {
    let mut response = reqwest::Client::builder()
        .https_only(true)
        .redirect(reqwest::redirect::Policy::none())
        .connect_timeout(Duration::from_secs(4))
        .timeout(Duration::from_secs(8))
        .build()
        .map_err(|_| ())?
        .get(ENDPOINT)
        .header(reqwest::header::ACCEPT, "application/json")
        .send()
        .await
        .map_err(|_| ())?;
    if !response.status().is_success()
        || response
            .content_length()
            .is_some_and(|len| len > MAX_RESPONSE_BYTES as u64)
    {
        return Err(());
    }
    let mut bytes = Vec::new();
    while let Some(chunk) = response.chunk().await.map_err(|_| ())? {
        if chunk.len() > MAX_RESPONSE_BYTES - bytes.len() {
            return Err(());
        }
        bytes.extend_from_slice(&chunk);
    }
    Ok(bytes)
}

#[derive(Deserialize)]
pub(crate) struct CheckRequest {
    automatic: bool,
}

#[tauri::command]
pub(crate) async fn check_desktop_update(
    payload: CheckRequest,
) -> Result<Option<UpdateNotice>, ()> {
    let platform = platform().ok_or(())?;
    if payload.automatic && !supports_automatic_checks() {
        return Err(());
    }
    let bytes = fetch_release().await?;
    parse_release(&bytes, env!("CARGO_PKG_VERSION"), platform)
}

#[derive(Deserialize)]
pub(crate) struct OpenReleaseRequest {
    version: String,
}

#[tauri::command]
pub(crate) async fn open_desktop_update_release(payload: OpenReleaseRequest) -> Result<(), ()> {
    if platform().is_none() || version_triplet(&payload.version).is_none() {
        return Err(());
    }
    let url = format!("{RELEASE_URL_PREFIX}v{}", payload.version);
    tauri::async_runtime::spawn_blocking(move || open_release_url(&url))
        .await
        .map_err(|_| ())?
}

#[cfg(target_os = "linux")]
fn open_release_url(url: &str) -> Result<(), ()> {
    use gtk::gio::{AppInfo, AppLaunchContext};

    AppInfo::launch_default_for_uri(url, None::<&AppLaunchContext>).map_err(|_| ())
}

#[cfg(target_os = "windows")]
fn open_release_url(url: &str) -> Result<(), ()> {
    use std::ptr::{null, null_mut};
    use windows_sys::Win32::UI::{Shell::ShellExecuteW, WindowsAndMessaging::SW_SHOWNORMAL};

    let url: Vec<u16> = url.encode_utf16().chain(std::iter::once(0)).collect();
    // The URL is a fixed HTTPS release address with a validated numeric version.
    let opened = unsafe {
        ShellExecuteW(
            null_mut(),
            windows_sys::w!("open"),
            url.as_ptr(),
            null(),
            null(),
            SW_SHOWNORMAL,
        )
    };
    ((opened as isize) > 32).then_some(()).ok_or(())
}

#[cfg(not(any(target_os = "linux", target_os = "windows")))]
fn open_release_url(_: &str) -> Result<(), ()> {
    Err(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::{json, Value};

    fn payload(tag: &str) -> Value {
        json!({
            "status": "healthy", "repository": REPOSITORY,
            "release": { "tag_name": tag, "html_url": format!("{RELEASE_URL_PREFIX}{tag}") }
        })
    }

    fn parse(value: &Value, installed: &str, platform: &str) -> Result<Option<UpdateNotice>, ()> {
        parse_release(&serde_json::to_vec(value).unwrap(), installed, platform)
    }

    #[test]
    fn compares_release_versions_numerically_and_requires_strict_tags() {
        let latest = payload("v0.4.10");
        assert_eq!(
            parse(&latest, "0.4.9", "Linux").unwrap().unwrap().version,
            "0.4.10"
        );
        assert_eq!(parse(&latest, "0.4.10", "Linux"), Ok(None));
        assert_eq!(parse(&latest, "0.5.0", "Linux"), Ok(None));
        for tag in [
            "0.4.10",
            "V0.4.10",
            "v0.04.10",
            "v0.4.10-beta",
            "v0.4.10?x=1",
            "v0.4.1000000000",
            "v0.4",
            "v0.4.1.2",
        ] {
            assert!(parse(&payload(tag), "0.4.9", "Linux").is_err(), "{tag}");
        }
    }

    #[test]
    fn requires_healthy_canonical_public_stable_release_metadata() {
        for (path, invalid) in [
            ("/status", json!("degraded")),
            ("/repository", json!("example/where_to_study")),
            (
                "/release/html_url",
                json!("https://github.com.evil.test/Nemoyuzx/where_to_study/releases/tag/v0.4.10"),
            ),
            (
                "/release/html_url",
                json!("https://github.com/Nemoyuzx/where_to_study/releases/tag/v0.4.10#anchor"),
            ),
        ] {
            let mut latest = payload("v0.4.10");
            *latest.pointer_mut(path).unwrap() = invalid;
            assert!(parse(&latest, "0.4.9", "Windows").is_err());
        }
        for key in ["draft", "prerelease"] {
            let mut latest = payload("v0.4.10");
            latest["release"][key] = json!(true);
            assert!(parse(&latest, "0.4.9", "Windows").is_err());
        }
    }

    #[test]
    fn chooses_platform_notes_then_summary_then_first_paragraph_and_strips_links() {
        let mut latest = payload("v0.4.10");
        latest["release"]["body"] = json!("Opening paragraph\n\n## Android\nAndroid only\n\n## Windows\nWindows changes\n\n## Linux / CLI\nLinux changes\n[Download](https://example.com/x)\n\n## macOS\nMac only");
        latest["release"]["update_summary"] = json!("Summary");
        let notes =
            |value: &Value, platform: &str| parse(value, "0.4.9", platform).unwrap().unwrap().notes;
        assert_eq!(notes(&latest, "Windows"), "Windows changes");
        assert_eq!(notes(&latest, "Linux"), "Linux changes\nDownload");
        assert_eq!(notes(&latest, "FreeBSD"), "Summary");
        latest["release"]["update_summary"] = json!("");
        assert_eq!(notes(&latest, "FreeBSD"), "Opening paragraph");
    }
}
