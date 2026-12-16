//! Live check of the version-detail download controls (manual source, overall progress across
//! Gitee's split parts, cancel, resume and whole-package SHA-256). Run from `desktop/`:
//!   cargo run -p poki-setup-core --no-default-features --example verify_download_control
use poki_setup_core::{paths, release::{self, ReleaseSource}, Progress, Reporter};
use std::sync::{atomic::{AtomicBool, Ordering}, Arc, Mutex};

#[tokio::main]
async fn main() {
    // 1. Manual source pick: Gitee only (no GitHub fallback involved).
    let rel = release::by_tag_from("app-3.0-beta.1", Some(ReleaseSource::Gitee)).await.expect("Gitee release via manual source");
    println!("PICKED tag={} version={} build={} source={:?} ipa_name={} parts={}", rel.tag, rel.version, rel.build, rel.source, rel.ipa_name, rel.ipa_parts.len());
    assert_eq!(rel.source, ReleaseSource::Gitee);
    assert_eq!(rel.ipa_parts.len(), 2, "Gitee IPA is split into two parts");

    let dir = paths::cache_dir().unwrap().join(&rel.tag);
    let _ = std::fs::remove_dir_all(&dir); // start clean so the resume path is really exercised
    let ipa = dir.join(&rel.ipa_name);

    // 2. Cancel once 8% of the whole package has arrived.
    let cancel_flag = Arc::new(AtomicBool::new(false));
    let seen = Arc::new(Mutex::new(Vec::<f64>::new()));
    let reporter = Reporter::new({
        let flag = cancel_flag.clone();
        let seen = seen.clone();
        move |p: Progress| {
            if let Progress::Part { fraction, .. } = &p {
                seen.lock().unwrap().push(*fraction);
                if *fraction >= 0.08 { flag.store(true, Ordering::SeqCst); }
            }
        }
    });
    let cancel = {
        let flag = cancel_flag.clone();
        move || flag.load(Ordering::SeqCst)
    };
    let error = release::fetch_with(&rel, &reporter, &cancel).await.expect_err("download must stop when cancelled");
    assert!(release::is_cancelled(&error), "expected the cancelled error, got: {error}");
    let first: Vec<f64> = seen.lock().unwrap().clone();
    let cancelled_at = first.last().copied().unwrap_or(0.0);
    println!("CANCELLED at overall_fraction={:.3} events={} final_ipa_exists={}", cancelled_at, first.len(), ipa.exists());
    assert!(!ipa.exists(), "a cancelled download must not leave the final IPA");
    let mut partials: Vec<String> = Vec::new();
    for entry in std::fs::read_dir(&dir).expect("cache directory") {
        let entry = entry.unwrap();
        partials.push(format!("{}={}", entry.file_name().to_string_lossy(), entry.metadata().unwrap().len()));
    }
    partials.sort();
    println!("PARTIALS {}", partials.join(" "));
    assert!(partials.iter().any(|p| p.contains(".part1.download=")), "the partial part file must stay for resume");

    // 3. Resume the same version: no cancel this time. Progress starts from the partial bytes,
    //    covers the whole package across both parts, and the finished IPA is checked against SHA256SUMS.
    let resumed_seen = Arc::new(Mutex::new(Vec::<f64>::new()));
    let reporter2 = Reporter::new({
        let seen = resumed_seen.clone();
        move |p: Progress| {
            if let Progress::Part { fraction, .. } = &p { seen.lock().unwrap().push(*fraction); }
        }
    });
    let (path, _) = release::fetch(&rel, &reporter2).await.expect("resume and verify the whole IPA");
    let second: Vec<f64> = resumed_seen.lock().unwrap().clone();
    let resumed_from = second.first().copied().unwrap_or(0.0);
    let highest = second.iter().cloned().fold(0.0f64, f64::max);
    println!("RESUMED from_overall_fraction={:.3} highest={:.3} events={}", resumed_from, highest, second.len());
    assert!(resumed_from >= cancelled_at * 0.9, "resume must continue from the downloaded bytes, not restart at 0 ({resumed_from} vs {cancelled_at})");
    assert!(highest >= 0.99, "progress must reach the whole package's end: {highest}");
    assert_eq!(path, ipa);
    println!("VERIFIED sha256={} bytes={}", release::sha256_file(&path).unwrap(), std::fs::metadata(&path).unwrap().len());
    println!("DOWNLOAD_CONTROL_VERIFY_OK");
}
