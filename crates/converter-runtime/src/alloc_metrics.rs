//! Per-thread live allocation accounting for the `mem-probe` build feature.
//!
//! The bridge's global allocator calls [`add`]/[`sub`] for every allocation
//! while the feature is enabled. Each thread gets a slot on first use, and
//! long-lived threads register a name. This separates a live leak in the
//! converter worker/engine from the bridge event loop and telemetry threads.
//!
//! The counters are signed: a block allocated on one thread and freed on
//! another moves the accounting between threads, so a thread can go negative.
//! For leak hunting the useful signal is a slot that keeps growing while the
//! others stay flat; clamp negative values when reading them.
//!
//! Nothing in this module is compiled without `mem-probe`; the release bridge
//! build pays no TLS access or atomics.

use std::cell::Cell;
use std::sync::atomic::{AtomicI64, AtomicUsize, Ordering};
use std::sync::{Mutex, OnceLock};

const MAX_SLOTS: usize = 32;

static LIVE: [AtomicI64; MAX_SLOTS] = [const { AtomicI64::new(0) }; MAX_SLOTS];
static NEXT_SLOT: AtomicUsize = AtomicUsize::new(0);
static NAMES: OnceLock<Mutex<Vec<(usize, String)>>> = OnceLock::new();

thread_local! {
    static SLOT: Cell<usize> = const { Cell::new(usize::MAX) };
}

/// This thread's accounting slot, assigned on first use.
#[inline]
pub fn current_slot() -> usize {
    SLOT.try_with(|slot| {
        let mut current = slot.get();
        if current == usize::MAX {
            current = NEXT_SLOT.fetch_add(1, Ordering::Relaxed).min(MAX_SLOTS - 1);
            slot.set(current);
        }
        current
    })
    .unwrap_or(0)
}

/// Records `bytes` allocated on the current thread.
#[inline]
pub fn add(bytes: usize) {
    add_to(current_slot(), bytes);
}

/// Records `bytes` allocated on `slot`.
#[inline]
pub fn add_to(slot: usize, bytes: usize) {
    LIVE[slot.min(MAX_SLOTS - 1)].fetch_add(bytes as i64, Ordering::Relaxed);
}

/// Records `bytes` freed on the current thread.
#[inline]
pub fn sub(bytes: usize) {
    sub_from(current_slot(), bytes);
}

/// Records `bytes` freed on behalf of `slot` (the allocating thread).
#[inline]
pub fn sub_from(slot: usize, bytes: usize) {
    LIVE[slot.min(MAX_SLOTS - 1)].fetch_sub(bytes as i64, Ordering::Relaxed);
}

/// Names the current thread's slot (call once at thread start).
pub fn register_current(name: &str) {
    let slot = current_slot();
    let names = NAMES.get_or_init(|| Mutex::new(Vec::new()));
    let mut names = names.lock().unwrap_or_else(|error| error.into_inner());
    if let Some(entry) = names.iter_mut().find(|(known, _)| *known == slot) {
        entry.1 = name.to_owned();
    } else {
        names.push((slot, name.to_owned()));
    }
}

/// Live bytes per named/unnamed slot, largest first.
pub fn snapshot() -> Vec<(String, i64)> {
    let names = NAMES.get_or_init(|| Mutex::new(Vec::new()));
    let names = names.lock().unwrap_or_else(|error| error.into_inner());
    let mut out = Vec::new();
    for (index, counter) in LIVE.iter().enumerate() {
        let live = counter.load(Ordering::Relaxed);
        if live == 0 {
            continue;
        }
        let name = names
            .iter()
            .find(|(known, _)| *known == index)
            .map(|(_, name)| name.clone())
            .unwrap_or_else(|| format!("slot-{index}"));
        out.push((format!("{name}#{index}"), live));
    }
    out.sort_by_key(|(_, live)| -live);
    out
}
