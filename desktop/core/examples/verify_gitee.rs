//! Live Gitee fallback check (diagnostics): read the Gitee mirror release list and download its
//! split assets, joining the parts and checking the whole IPA against SHA256SUMS.
use poki_setup_core::{release::{self, ReleaseSource}, Reporter};

#[tokio::main]
async fn main() {
    let rel = release::latest_gitee().await.expect("latest release from Gitee mirror");
    println!("GITEE_RELEASE tag={} version={} build={} source={:?} ipa_name={} parts={} ipa_url={} sums_url={:?}",
             rel.tag, rel.version, rel.build, rel.source, rel.ipa_name, rel.ipa_parts.len(), rel.ipa_url, rel.sums_url);
    assert_eq!(rel.tag, "app-2.0-beta.8");
    assert_eq!(rel.version, "2.0");
    assert_eq!(rel.build, "8");
    assert_eq!(rel.ipa_name, "Poki-external-2.0-8.ipa");
    assert_eq!(rel.source, ReleaseSource::Gitee);
    assert_eq!(rel.ipa_parts.len(), 2, "Gitee assets are split under the 100 MB attachment cap");
    assert!(rel.ipa_url.starts_with("https://gitee.com/stitchxin/poki-freefall/releases/download/"), "Gitee asset URL: {}", rel.ipa_url);
    let (ipa, signing) = release::fetch(&rel, &Reporter::silent()).await.expect("fetch and join the Gitee split IPA");
    let bytes = std::fs::metadata(&ipa).expect("ipa metadata").len();
    let hash = release::sha256_file(&ipa).expect("ipa sha256");
    println!("GITEE_DOWNLOADED ipa={} bytes={} sha256={} signing={:?}", ipa.display(), bytes, hash, signing);
    println!("GITEE_FALLBACK_FETCH_OK");
}
