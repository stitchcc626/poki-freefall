//! Direct GitHub Release download + SHA256SUMS verification (no API list call). The same path
//! serves a ReleaseSource::Gitee record because both publish assets with SHA256SUMS.
use poki_setup_core::{release::{self, Release, ReleaseSource, Channel}, Reporter};

#[tokio::main]
async fn main() {
    let tag = "app-2.0-beta.7";
    let name = "Poki-external-2.0-7.ipa";
    let base = format!("https://github.com/stitchcc626/poki-freefall/releases/download/{tag}");
    let rel = Release {
        tag: tag.into(), version: "2.0".into(), build: "7".into(), published_at: String::new(),
        prerelease: true, channel: Channel::Beta, ipa_url: format!("{base}/{name}"), ipa_name: name.into(), ipa_parts: Vec::new(),
        signing_url: None, sums_url: Some(format!("{base}/SHA256SUMS")), notes: String::new(),
        source: ReleaseSource::Github, source_notice: None, ipa_pin: None, signing_pin: None,
    };
    let (ipa, signing) = release::fetch(&rel, &Reporter::silent()).await.expect("fetch release IPA against SHA256SUMS");
    let bytes = std::fs::metadata(&ipa).expect("metadata").len();
    let hash = release::sha256_file(&ipa).expect("sha256");
    println!("FETCHED ipa={} bytes={} sha256={} signing={:?}", ipa.display(), bytes, hash, signing);
    println!("DIRECT_FETCH_OK");
}
