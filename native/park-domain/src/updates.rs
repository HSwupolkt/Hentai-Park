use semver::Version;
use serde_json::Value;

const GITHUB: &str = "https://github.com/HSwupolkt/Hentai-Park/releases";
#[derive(Debug)]
pub struct InvalidRelease;
#[derive(Clone)]
pub struct Apk {
    pub name: String,
    pub url: String,
    pub size: u64,
    pub sha256: String,
    version: Version,
    build: u64,
}
pub struct Release {
    pub version: String,
    pub url: String,
    pub notes: String,
    pub downgrade: bool,
    assets: Vec<Apk>,
}
impl Release {
    pub fn parse(payload: &Value, current: &str) -> Result<Option<Self>, InvalidRelease> {
        let (current_version, current_build) = parse_current(current).ok_or(InvalidRelease)?;
        if payload.is_null() || payload.as_object().is_some_and(|o| o.is_empty()) {
            return Ok(None);
        }
        let draft = payload["draft"].as_bool().ok_or(InvalidRelease)?;
        let prerelease = payload["prerelease"].as_bool().ok_or(InvalidRelease)?;
        if draft || prerelease {
            return Ok(None);
        }
        let tag = payload["tag_name"].as_str().ok_or(InvalidRelease)?;
        let (tag_version, tag_build) = parse_tag(tag).ok_or(InvalidRelease)?;
        let url = format!("{GITHUB}/tag/{tag}");
        if payload["html_url"] != url {
            return Err(InvalidRelease);
        }
        let notes = match &payload["body"] {
            Value::Null => "",
            Value::String(s) => s,
            _ => return Err(InvalidRelease),
        };
        let mut assets: Vec<Apk> = payload["assets"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|row| Apk::parse(row, tag))
            .collect();
        // Fork 约定：固定覆盖同一个 Release（标签 v0.17.0-91），实际版本与构建号写在 APK 文件名中。
        let (version, build) = assets
            .iter()
            .map(|apk| (apk.version.clone(), apk.build))
            .max_by(|a, b| a.cmp(b))
            .unwrap_or((tag_version, tag_build));
        if version == current_version && build == current_build {
            return Ok(None);
        }
        assets.retain(|apk| apk.version == version && apk.build == build);
        let text = if build == 0 {
            version.to_string()
        } else {
            format!("{version}-{build}")
        };
        Ok(Some(Self {
            version: text,
            url,
            notes: notes.into(),
            downgrade: (version, build) < (current_version, current_build),
            assets,
        }))
    }
    pub fn apk(&self, abis: &[String]) -> Option<&Apk> {
        abis.iter()
            .map(String::as_str)
            .chain(std::iter::once("universal"))
            .filter(|abi| matches!(*abi, "arm64-v8a" | "armeabi-v7a" | "x86_64" | "universal"))
            .find_map(|abi| {
                self.assets
                    .iter()
                    .find(|a| a.name.ends_with(&format!("-{abi}.apk")))
            })
    }
    pub fn localized_notes(&self, chinese: bool) -> String {
        let text = self.notes.replace("\r\n", "\n");
        let section = |name: &str| -> Option<Vec<&str>> {
            let mut lines = text.lines();
            lines.find(|l| {
                l.strip_prefix("##")
                    .is_some_and(|s| s.starts_with(char::is_whitespace) && s.trim() == name)
            })?;
            Some(lines.take_while(|l| !l.starts_with("## ")).collect())
        };
        let first = if chinese { "中文" } else { "English" };
        section(first)
            .or_else(|| section(if chinese { "English" } else { "中文" }))
            .unwrap_or_else(|| text.lines().collect())
            .join("\n")
            .trim()
            .to_owned()
    }
}
fn parse_tag(tag: &str) -> Option<(Version, u64)> {
    let text = tag.strip_prefix('v').unwrap_or(tag);
    let (core, build) = match text.rsplit_once('-') {
        Some((core, tail)) if !tail.is_empty() && tail.bytes().all(|b| b.is_ascii_digit()) => {
            (core, tail.parse::<u64>().ok()?)
        }
        _ => (text, 0),
    };
    let version = Version::parse(core).ok()?;
    if !version.pre.is_empty() || !version.build.is_empty() {
        return None;
    }
    Some((version, build))
}

fn parse_current(current: &str) -> Option<(Version, u64)> {
    let version = Version::parse(current).ok()?;
    let build = if version.build.is_empty() {
        0
    } else {
        version.build.as_str().parse::<u64>().ok()?
    };
    let core = Version {
        major: version.major,
        minor: version.minor,
        patch: version.patch,
        pre: semver::Prerelease::EMPTY,
        build: semver::BuildMetadata::EMPTY,
    };
    Some((core, build))
}

impl Apk {
    fn parse(row: &Value, tag: &str) -> Option<Self> {
        let name = row["name"].as_str()?;
        let (version, build) = parse_apk_name(name)?;
        let url = format!("{GITHUB}/download/{tag}/{name}");
        let size = row["size"]
            .as_u64()
            .filter(|v| (1..=2_147_483_648).contains(v))?;
        let sha256 = row["digest"].as_str()?.strip_prefix("sha256:")?;
        if row["browser_download_url"] != url
            || sha256.len() != 64
            || !sha256.bytes().all(|b| b.is_ascii_hexdigit())
        {
            return None;
        }
        Some(Self {
            name: name.into(),
            url,
            size,
            sha256: sha256.to_ascii_lowercase(),
            version,
            build,
        })
    }
}

fn parse_apk_name(name: &str) -> Option<(Version, u64)> {
    let stem = name.strip_suffix(".apk")?;
    let prefix = ["arm64-v8a", "armeabi-v7a", "x86_64", "universal"]
        .iter()
        .find_map(|abi| stem.strip_suffix(&format!("-{abi}")))?;
    let (base, build) = prefix.rsplit_once('-')?;
    if build.is_empty() || !build.bytes().all(|b| b.is_ascii_digit()) || !base.starts_with("Hentai-Park-D-") {
        return None;
    }
    let build = build.parse::<u64>().ok()?;
    let version_text = base.rsplit_once('-')?.1;
    let version = Version::parse(version_text).ok()?;
    if !version.pre.is_empty() || !version.build.is_empty() {
        return None;
    }
    Some((version, build))
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn asset(name: &str, tag: &str) -> Value {
        let digest = "a".repeat(64);
        json!({
            "name": name,
            "size": 12345,
            "digest": format!("sha256:{digest}"),
            "browser_download_url": format!("{GITHUB}/download/{tag}/{name}")
        })
    }

    fn payload(tag: &str, assets: Vec<Value>) -> Value {
        json!({
            "tag_name": tag,
            "draft": false,
            "prerelease": false,
            "html_url": format!("{GITHUB}/tag/{tag}"),
            "body": "## 中文\n\n- 测试更新",
            "assets": assets
        })
    }

    #[test]
    fn overwritten_release_newer_asset_build_is_an_update() {
        let tag = "v0.17.0-91";
        let doc = payload(tag, vec![
            asset("Hentai-Park-D-0.17.0-99-arm64-v8a.apk", tag),
            asset("Hentai-Park-D-0.17.0-99-armeabi-v7a.apk", tag),
            asset("Hentai-Park-D-0.17.0-source.zip", tag),
        ]);
        let release = Release::parse(&doc, "0.17.0+98").unwrap().unwrap();
        assert_eq!(release.version, "0.17.0-99");
        assert!(!release.downgrade);
        assert_eq!(release.url, "https://github.com/HSwupolkt/Hentai-Park/releases/tag/v0.17.0-91");
        assert_eq!(release.apk(&["arm64-v8a".into()]).unwrap().name, "Hentai-Park-D-0.17.0-99-arm64-v8a.apk");
        assert_eq!(release.apk(&["armeabi-v7a".into()]).unwrap().name, "Hentai-Park-D-0.17.0-99-armeabi-v7a.apk");
    }

    #[test]
    fn same_fork_build_is_not_an_update() {
        let tag = "v0.17.0-91";
        let doc = payload(tag, vec![asset("Hentai-Park-D-0.17.0-99-arm64-v8a.apk", tag)]);
        assert!(Release::parse(&doc, "0.17.0+99").unwrap().is_none());
    }

    #[test]
    fn older_asset_build_is_marked_downgrade() {
        let tag = "v0.17.0-91";
        let doc = payload(tag, vec![asset("Hentai-Park-D-0.17.0-97-arm64-v8a.apk", tag)]);
        let release = Release::parse(&doc, "0.17.0+99").unwrap().unwrap();
        assert!(release.downgrade);
    }

    #[test]
    fn stale_assets_without_build_are_ignored() {
        let tag = "v0.17.0-91";
        let doc = payload(tag, vec![
            asset("Hentai-Park-D-0.17.0-site-scope-arm64-v8a.apk", tag),
            asset("Hentai-Park-D-0.17.0-99-arm64-v8a.apk", tag),
        ]);
        let release = Release::parse(&doc, "0.17.0+98").unwrap().unwrap();
        assert_eq!(release.apk(&["arm64-v8a".into()]).unwrap().name, "Hentai-Park-D-0.17.0-99-arm64-v8a.apk");
    }

    #[test]
    fn upstream_release_url_is_rejected() {
        let tag = "v0.17.0-91";
        let mut doc = payload(tag, vec![]);
        doc["html_url"] = json!(format!("https://github.com/twobirdsfly/Hentai-Park/releases/tag/{tag}"));
        assert!(Release::parse(&doc, "0.17.0+98").is_err());
    }
}
