//! Live update check for the public repository. Run from `desktop/`:
//!   cargo run -p poki-setup-core --no-default-features --example verify_update
use poki_setup_core::{release::{self, ReleaseSource}, Reporter};

#[tokio::main]
async fn main() {
    let rel = release::latest().await.expect("latest release from GitHub (Gitee as fallback)");
    println!("RELEASE tag={} version={} build={} prerelease={} source={:?} ipa_name={} ipa_url={} sums_url={:?} notice={:?}",
             rel.tag, rel.version, rel.build, rel.prerelease, rel.source, rel.ipa_name, rel.ipa_url, rel.sums_url, rel.source_notice);
    assert_eq!(rel.tag, "app-2.0-beta.8");
    assert_eq!(rel.version, "2.0");
    assert_eq!(rel.build, "8");
    assert_eq!(rel.ipa_name, "Poki-external-2.0-8.ipa");
    assert!(rel.sums_url.is_some(), "SHA256SUMS asset must be present");
    assert!(rel.ipa_url.starts_with("https://github.com/stitchcc626/poki-freefall/releases/download/"), "primary update source is GitHub: {}", rel.ipa_url);
    assert_eq!(rel.source, ReleaseSource::Github);
    println!("NEWER_THAN_2_0_7=true (2.0 build 8 > 2.0 build 7)");
    let (ipa, signing) = release::fetch(&rel, &Reporter::silent()).await.expect("fetch and checksum release IPA");
    let bytes = std::fs::metadata(&ipa).expect("ipa metadata").len();
    let hash = release::sha256_file(&ipa).expect("ipa sha256");
    println!("DOWNLOADED ipa={} bytes={} sha256={} signing={:?}", ipa.display(), bytes, hash, signing);
    println!("UPDATE_CHECK_AND_FETCH_OK");
}
