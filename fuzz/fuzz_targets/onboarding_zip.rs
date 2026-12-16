#![no_main]

use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, Ordering};

use libfuzzer_sys::fuzz_target;
use z2m_rs::util::onboarding::extract_zip_data_to_data_path;

static COUNTER: AtomicU64 = AtomicU64::new(0);

struct TempDir(PathBuf);

impl TempDir {
    fn new() -> Self {
        let id = COUNTER.fetch_add(1, Ordering::Relaxed);
        let path = std::env::temp_dir().join(format!(
            "z2m-fuzz-onboarding-{}-{id}",
            std::process::id()
        ));
        let _ = std::fs::remove_dir_all(&path);
        let _ = std::fs::create_dir_all(&path);
        Self(path)
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

fuzz_target!(|data: &[u8]| {
    // The extractor itself has entry/size caps and path-traversal guards; the
    // harness uses an isolated temporary directory and removes it afterwards.
    let dir = TempDir::new();
    let _ = extract_zip_data_to_data_path(data, &dir.0);
});
