# Backlog

## RT-001 — reuse the runtime generation when nothing changed (done in 0.1.2)

**Status: implemented in 0.1.2 (WP6).** A warm start with unchanged artifact,
host, engine, cache and module set reuses the active generation without a new
directory or `active.json` write; changed, missing or resized inputs fall back
to materialization. `lazy_loader` 10/10, `lazy_dispatch` 4/4 and
`converter_bridge` 9/9 pass; see `docs/release-plan-0.1.2.md`.

- **Observed (2026-12-11, Routerich `0.1.1-r1`):** every service start builds a
  new immutable runtime generation
  `state/runtime/generations/gen-<pid>-<sequence>` and rewrites
  `state/runtime/active.json` with `fsync`, even when the package artifact, ABI,
  engine, device database, cache and loaded module set are unchanged. One
  previous generation is kept for shutdown safety, so the steady state is two
  directories (`gen-30570-1` 2.8 MB + `gen-7518-1` 2.6 MB in the snapshot).
  Code: `converter-artifact/src/lazy.rs:235-315` (`materialize_runtime_package`),
  called unconditionally from `converter/dispatcher.rs:166-169`; runtime base
  from `Z2M_CONVERTER_RUNTIME_DIR` (`/etc/zigbee2mqtt-rs/state/runtime`).
  Evidence: `backups/20261211-etc-zigbee2mqtt-rs/README.md`.
- **Decision (2026-12-11):** planned for **0.1.2** (WP6 in
  `docs/release-plan-0.1.2.md`). Reuse the existing generation instead of
  writing a new one when its inputs are unchanged. This is an optimization, not
  a correctness fix: the current design is crash-consistent and bounded.
- **Design:**
  - Write a `runtime.json` marker inside the generation before the staging
    rename with: marker format version, package `artifactId`, host ABI, engine
    and engine version, `zclCatalogSha256`, and the sorted list of loaded module
    ids with their manifest SHA-256. The marker is immutable like the
    generation.
  - On `start_lazy`, compute the same key from the artifact manifest, the cache
    active generation and the startup report. If `active.json` points to a
    generation whose marker matches, verify the referenced `index.js`,
    `models-index.json`, `converters/*.js`, `lib/**/*.js` and
    `devices/<id>.js` exist and match the recorded sizes, then reuse it: no
    staging directory, no new generation, no `active.json` write.
  - Any missing marker, missing file, size mismatch, corrupt JSON, cache
    generation change or network fetch of a new module falls back to the
    existing `materialize_runtime_package` path.
  - A reused generation may come from a previous PID; that is safe because
    generations are immutable. Keep the creator PID in the marker for
    diagnostics.
  - Reuse does not prune. Keep the current "active + previous" rule for
    materialization; pruning stale generations after a safe worker stop stays a
    separate change.
  - Do not hash every file on the hot path: read the marker and `stat` sizes;
    hash only on mismatch or when the marker is absent, then rebuild.
- **Invariants:** no write into an existing generation; `active.json` remains an
  atomic tmp+fsync+rename pointer; a crash before the pointer write leaves the
  old active generation and a staging directory that the next run removes; a
  reused generation never contains a module that is not in the current cache
  active generation.
- **Tests:** unchanged restart creates no new directory and leaves
  `active.json` byte-identical; package/ABI/engine/module-set change rebuilds;
  deleted or resized file rebuilds; corrupt marker rebuilds; interrupted
  materialization recovers; cross-device hardlink fallback; reuse of a
  generation from an earlier PID.
- **Measurement on the target:** bytes written and start latency for a warm
  restart before/after, generation count over several restarts, no RSS or
  converter-load regression.
- **Acceptance:** two consecutive restarts with no changes leave one generation,
  an unchanged `active.json` and clean telemetry; a package or module change
  still produces a new generation; `RUST_TEST_THREADS=1 cargo test --workspace`
  and the external-converter suite pass; evidence recorded under `backups/`.
- **Risks:** the marker can go stale if the cache active generation is pruned or
  replaced independently — the cache `active.json` module hashes are part of
  the key; external tampering with hardlinked files is detected only by the
  size check unless a full-hash mode is added.

## PERF-001 — report delay during manual pairing (closed 2026-12-11)

- **Observed:** one report can wait up to ~0.94 s while `prepareDefinition` of a
  newly paired device occupies the single JS worker. Measured on Routerich
  (2026-11-26): 300 report samples, 40 overlapping a 120 ms/module Tuya
  download; p50/p95 unchanged (2.90/8.35 ms baseline, 2.81/5.60 ms during
  pairing), max 932 ms.
- **Cause:** single-threaded JS realm; the download itself runs on blocking
  threads and does not stall reports.
- **Decision (2026-11-26):** accepted as low-priority technical debt. Do not add
  a second JS worker or complex `prepareDefinition` isolation for this spike.
  The behaviour matches the upstream single-threaded Node event loop.
- **Revisit only if:** repeated/long stalls are measured outside manual pairing,
  or pairing becomes frequent enough to affect SLA. Then evaluate a scheduler
  priority for prepare jobs, not a second realm.
- **Status 2026-12-11 (not closed):** the *full-interview* variant was fixed
  separately by the bridge-owned interview lane (`16cc6e9`); the 2026-12-06 live
  P0 acceptance showed 21 ms p50/p95 for other reports during a
  converter-triggered `device.interview(true)`. Pairing prepare still runs
  through `ConverterDispatcher::pair_device` →
  `prepare_with_locator`/`prepare_with_sources` → `dispatch`, i.e. as a job on
  the single QuickJS worker (`dispatcher.rs:945-991`, `600-652`); the module
  download is now materialized on a blocking thread before that job, and the
  host probe (`lazy_bridge_probe --mode impact --pair-delay-ms 120`) measured a
  0.486 ms max, but the exact manual-pairing scenario has not been re-measured
  on Routerich since the interview-lane change.
- **Closed 2026-12-11 (WP7, `0.1.2`):** measured during a real ZT-B-EU1
  re-pairing on Routerich with `0.1.1-r1`. Unrelated-device report latency:
  baseline p50/p95/max **7/13/20 ms** (n=43), during pairing
  **6/19/29 ms** (n=28). The p95 is below 2× baseline and the max is far below
  200 ms, so no prepare lane is needed. Evidence:
  `backups/20261211-wp7-pairing/RESULTS.md` and `latency.json`.

## ZCL-001 — handled parse failures are recorded as panics (closed in 0.1.3)

- **Observed:** Routerich rc20 (`60702e97`, 2026-12-04): after the Moes
  `ZT-B-EU1` and a Tuya 3-key remote were removed, their `genOnOff` command
  0xFD (`commandTuyaAction`) frames produced 35 `lifecycle: panic` events
  (`Command Id(253) does not exist for cluster 'genOnOff'`,
  `zcl_frame.rs:1234`) between 08:28 and 10:21 UTC. The frames were handled:
  `try_from_buffer` returned the unsupported-command status, the controller
  answered it and kept running. Extracted evidence:
  `backups/20261205-router-logs-extracted/`.
- **Cause:** the codec port signaled upstream `ZclStatusError` with a panic.
  The `try_from_buffer` boundary caught it as intended, but the panic hook had
  already emitted a `lifecycle: panic` line, so an expected parse failure
  looked like a crash in telemetry.
- **Resolution (2026-12-16, 0.1.3):** the ZCL decoder now returns typed
  `FrameParseError` values directly instead of panicking through
  `catch_unwind`. `frame.rs` `try_from_buffer`/`parse_frame`,
  `decode_parameters` (including buffalo reads, structured selectors and
  parameter post-processing), `decode_payload`/`read_data_type` (with bounded
  nesting and safety for truncated data), `BuffaloZcl::try_read`, and
  fallible `Utils::try_get_global_command`/`try_process_parameter_read` all
  return `FrameParseError::Status(code)` for upstream status errors
  (`0x81` UNSUP_COMMAND, `0x85` INVALID_FIELD, `0xfe` etc. as applicable) or
  `Other` with a message. The infallible `Frame::from_buffer`/`BuffaloZcl::read`
  wrappers still panic for model/test compatibility.
  `Controller::on_zcl_payload` records handled failures through the new
  `diagnostics::error` hook as a telemetry `error` event with
  `stage: "zclFrame"` and a message containing `status=0x.. (NAME)` plus
  cluster/command, while still sending the upstream `defaultResponse` for
  status errors. The ZCL-001 regression fixtures (`genOnOff` command `0xfd`,
  truncated payload, unknown global command) assert typed status errors and
  the controller error hook. `docs/observability.md` and
  `docs/parity-matrix.md` are updated.

## MEM-002 — native VmSize/RSS growth (closed in 0.1.2)

**Status: closed 2026-12-16.** Fixed by opt-in `Znp::received` recording
(`45ea21c`), with the final telemetry-free `0.1.2-r1` deployed from tag
`v0.1.2` (commit `a719141`, PID 27947). The 24 h checkpoint on 2026-12-16
17:37Z showed VmSize **100.22 MB** and RSS **76.30 MB** flat after warm-up,
PID unchanged, guard/panic/OOM/respawn 0, and diagnostics file untouched
(2,512,197 bytes), confirming no residual leak and telemetry compiled out.
Evidence: `backups/20261215-0.1.2-deploy/RESULTS.md`.

- **Observed on 0.1.1** (session `z2m-7518-1796929767109`, retained samples
  08:26–12:44Z): JS heap flat at ~9.1 MB while VmSize rose from 142.2 MB to a
  154.2 MB peak; `memory_guard` restarted the worker at 156.1/158.0 MB VmSize
  (122.9/123.1 MB RSS). Evidence: `backups/20261210-deploy-guard/` and the
  retained diagnostics.
- **Observed on 0.1.2-rc1** (session `z2m-14547-1796993135516`): start
  63.2 MB VmSize / 40.9 MB RSS, 2 h 84.7/61.1, 6 h 109.6/80.9, 12 h
  **138.3/99.3 MB**; heap flat at 8.8 MB. Collector telemetry:
  `backups/20261212-rc1-telemetry/`.
- **RC failure (2026-12-12):** from 09:36 to 12:58 local the guard restarted
  the worker **14 times** at VmSize 152–162 MB / RSS 123–128 MB. The last
  runtime was 157.8/125.2 MB, 31 failed jobs, with `definition index 3 not
  found in nous.js` and `converter runtime closed` errors. At ~13:01 the
  **router self-rebooted**; `htop` showed **90+% used system memory**. The
  pre-reboot kernel log was lost (tmpfs, empty `pstore`). The collector copy
  is preserved; the 24 h RC gate is aborted.
- **Assessment:** the native growth matches the pre-existing 0.1.1 pattern
  (flat JS heap, rising native VmSize/RSS), but it now has confirmed
  system-level impact. It is not a new 0.1.2 regression, yet the RC cannot
  pass a 24 h gate and must not be published as the final package.
- **Decision (2026-12-12):** the earlier "no rollback for the leak alone"
  decision is superseded by the self-reboot. Stop the RC gate; build and verify
  `0.1.2-r1` locally without telemetry, install it in an authorized window,
  and run the 24 h external `/proc`/`bridge/health` test. Keep the RC and
  0.1.1 packages for rollback; do not publish the final package before the
  telemetry-free test.
- **Telemetry-free test result (2026-12-12):** the locally built `0.1.2-r1`
  was installed at 14:36 (PID 13695, baseline 79.1/59.9 MB). It reached
  114.1/93.3 MB at 2 h, 136.6/115.6 at 4 h, and 139.0/117.4 MB with peak
  152.5 MB at 6 h, where the first guard worker restart fired (RSS 123,036 kB).
  Telemetry is ruled out: the leak persists without the diagnostics backend
  and is worse than the RC at 6 h (109.6/80.9). The final package is not
  publishable; the router was rolled back to `0.1.2~rc1-r1` at 20:46. Evidence:
  `backups/20261212-final-local-test/`.
- **Investigation (after 0.1.2):** separate native allocator/QuickJS/MQTT
  retention from diagnostics buffering; compare the telemetry-free build and
  add a bounded native-growth watchdog only if the final build reproduces it.
- **Root cause (2026-12-13):** the musl default allocator, not the bridge or
  the JS engine. Under musl, RSS grows per converter job while
  `quickjs-oxide`'s heap report and `gc_stats.live_bytes` are flat; the same
  job loop under glibc is flat, and an engine-only probe reproduces the growth
  with a single host call and even with plain Rust transient strings. musl
  retains and fragments freed chunks under this allocation pattern. Evidence
  and the engine/glibc comparison: `backups/20261212-leak-hunt/RESULTS.md`
  ("Root cause: the musl allocator").
- **Fix (2026-12-13):** the `z2m-rs` binary uses the pure-Rust `dlmalloc`
  0.2.14 global allocator (MIT). Full 18 732-case replay with the production
  dispatcher and artifact plateaued at 79.8 MB VmSize / 61.9 MB RSS from the
  1 000-case warm-up to 18 732 cases (Rust live ~42 MB, JS heap 8.4 MB);
  before the fix the callable build reached 105.2/83.5 MB at 18 000 and was
  still rising. Two runs produced identical differential results; the
  pre-existing failing-fixture count is unchanged. No C/C++/assembly library
  was added.
- **rc2 router gate failed (2026-12-14):** the dlmalloc build plateaued for
  3 h at 93.6/71.6 MB, then stepped to 98.6 and 102.9 MB and kept growing
  slowly: 111.5/89.2 MB at 6 h and **128.6/102.6 MB at 12 h** (~+2.8 MB/h),
  with no guard restart. Rolled back to rc1 at 08:39 +04. The early curve and
  VmSize are better than rc1, but a residual ratchet remains under the real
  telemetry-enabled workload; the 18 732-case replay (15-min fixture repeated)
  was flat and did not cover 20 h of distinct traffic. Next: replay the full
  20 h trace, compare a telemetry-free build, and check allocator high-water;
  then fix and publish `rc3` with a full new gate. Publication stays blocked.
  Evidence: `backups/20261213-rc2-gate/`.
- **Root cause of residual rc2 growth (2026-12-15):** `Znp::received` in
  `crates/zigbee-apiarist/src/adapter/z_stack/znp/znp.rs`. `on_frame` pushed
  every parsed inbound ZPI object into a `Vec` that production never drained
  (the real adapter consumes the broadcast `subscribe()` stream). The local
  fake-ZNP benchmark of the real `Znp` → `Controller` → all 13 extensions
  reproduced the router's `bridge-main` slope: **2,416.5 B per inbound frame**;
  draining released all 4.6 MiB retained after 2,000 frames. Router inbound
  traffic (~1,700 frames/h) gives **4.11 MB/h** versus observed `bridge-main`
  growth of **18.0 − 3.3 MB over 3.75 h = 3.92 MB/h** — **~95% match**.
  Frontend, HA/state/publish/MQTT, telemetry/diagnostics and direct
  controller/event-bus probes were flat; the serial host loop hang was a
  separate bug fixed in `946ebc9` with deadline/timeout changes in `770a526`.
- **Fix (2026-12-15):** `45ea21c` makes `Znp::received` recording opt-in
  (`enable_received_recording()`, tests only); production sends the object
  directly on the broadcast channel without retaining or cloning it. A local
  regression test asserts the default mode leaves the recording empty. The
  release allocator adds periodic `dlmalloc::trim` (product path), telemetry
  and per-thread `dev` counters are feature-gated (telemetry-free
  release marker scan: zero occurrences), and telemetry reuses one rustls
  `ClientConfig` instead of rebuilding it per post.
  Extended local verification: 42,000 fake-ZNP frames (24 h-equivalent volume)
  kept main live flat at 1.667 → 1.676 MiB (±0.01); the QuickJS fixture worker
  oscillated without upward trend and released on shutdown; State::save,
  Database::write, Health and frontend broadcasts were flat. On the router,
  the telemetry-free build (`rc9test`) held VmSize flat at 96 MB after
  startup; the `dev` build (`rc10test`, `45ea21c`) showed
  `bridge-main` **3.16–3.19 MB flat** across the worker lazy-load step.
  `0.1.2-rc3` was published from `0df9a9f` (CI run 49420806351); after the
  host reboot (external co-tenant memory pressure) rc3 was observed flat
  across both windows and the operator authorized final promotion/deployment.
  Final telemetry-free `0.1.2` was published from tag `v0.1.2` (commit
  `a719141`, code `fd2c7f8`) and deployed on Routerich as PID 27947; evidence
  in `backups/20261215-rc3-gate/` and `backups/20261215-0.1.2-deploy/`.
- **Related:** [MEM-001 replay characterization](evidence/mem-001.md) covers a
  different replay workload; it is not the production leak measurement.

## ALLOC-001 — remove the periodic dlmalloc trim wrapper (0.1.3 cleanup)

**Status: done in 0.1.3 development (`70750e6`); not part of 0.1.2.** Product
builds now use `dlmalloc::GlobalDlmalloc` directly with no trim thread;
the `dev` diagnostics keep their feature-gated wrapper.

- `crates/z2m-rs/src/main.rs` wraps the pure-Rust allocator in `TrimDlmalloc`
  and runs `dlmalloc::trim(0)` every 60 s. This is allocator hygiene, not the
  leak fix: the real leak was `Znp::received` (fixed in `45ea21c`), and trim
  cannot free live allocations.
- Server fake-ZNP replay (500 warmup + 6×1000 frames, same dlmalloc):
  no trim — live 1.716 → 1.666 MiB, RSS 35,504 kB, VmSize 185,136 kB flat;
  trim every 5 s (12× production rate) — live 1.716 → 1.666 MiB, RSS
  35,392 kB, VmSize 185,136 kB flat. A 12,000-frame run without trim was also
  flat.
- dlmalloc already trims top free space above its 2 MiB
  `DEFAULT_TRIM_THRESHOLD` and releases unused segments periodically; the
  60 s wrapper adds a global allocator mutex and a sleeping thread for no
  measured benefit on this workload. The `rc3` router gate even had a
  one-time VmSize step while trim was active (`91.8 → 102.3 MB`, RSS fell),
  confirming it cannot reclaim partially used segments.
- Action for 0.1.3: return to `dlmalloc::GlobalDlmalloc` and keep the
  `dev` diagnostics gating and the ZNP fix. Before the 0.1.3 gate, run a
  short telemetry-free router comparison (trim vs plain `GlobalDlmalloc`);
  do not claim the removal from the x86_64 server result alone.
- Evidence: `backups/20261215-rc3-gate/trim-server-check.md`,
  `trim-ctrl-3600000.log`, `trim-ctrl-5000.log`, `trim-off.log`.

## QJS-001 — profile and reduce the QuickJS worker memory (closed, no reduction)

**Status: closed 2026-12-16 after profiling; no worker memory reduction in
0.1.3.** Diagnostic `ConverterRuntime::memory_report()` (`dev` only),
`converter_differential --memory-report`, `runtime_probe` output and
`tools/virtual-node/fixtures/lytko-100.json` remain available. Baseline and
raw reports: `backups/20261216-qjs-profile/RESULTS.md`.

- **Outcome:** the worker is flat, not leaking. Fixed QuickJS
  bootstrap/engine reserved heap after GC is **8.74 MB**; two real paired
  devices add to **14.09 MB**; 100 Lytko thermostats (shared definition) stay
  at **11.76 MB** (14.46 MB over 4,000 repeated cases with the 256-outcome
  window); the all-38-scenario fixture is **27.25 MB**. `--heap-mb 16/24/32`
  changed reserved/live by 0 bytes on the paired fixture (the cap is only a
  ceiling). The largest remaining item is source text retained for
  `Function.prototype.toString` (~1.3–2.4 MB) inside `quickjs-oxide`; no
  `RuntimeOptions` switch exists. Cache limits (`max_retained_outcomes` 256,
  `max_metric_samples` 4096) are negligible; lazy loading already materializes
  only paired-device modules.
- **Decision:** keep QuickJS and accept the bounded worker cost for 0.1.3.
  No low-risk code change gives a meaningful reduction; a full native
  converter rewrite / hybrid fast path remains a separate 0.2+ decision.

- Current breakdown (router `rc3` + per-thread `rc10test` probe): process RSS
  ~72 MB, live Rust allocations ~38 MB (peak ~40 MB), of which
  `converter-js-worker` is **~28–33 MB (~80%)**; `bridge-main` ~3.3 MB,
  one service thread ~3.5 MB, telemetry/diagnostics <0.1 MB. JS heap is
  flat at **8.4 MB**; the other ~20–24 MB in the worker is Rust-side
  QuickJS runtime/module/bytecode/cache state. This is flat, not a leak.
- Removing QuickJS entirely is **not** planned here: the pinned upstream
  converter catalog (421 modules) and the trusted external JS converter
  (`L101Ze_z2m.js`, used by the two thermostats) require JS, and replacing
  it would break upstream parity/external converter support. A full native
  rewrite is a separate product/architecture decision (0.2+), not a 0.1.x
  cleanup. Boa was already archived and was heavier.
- Tasks before considering a larger change:
  1. Use `Runtime::memory_report` / module accounting on a diagnostic build
     to split JS heap from engine/bytecode/source/module/cache memory; check
     whether module sources or large job results are retained needlessly.
  2. Review bounded caches/limits: `max_retained_outcomes` (256),
     `max_metric_samples` (4096), heap limit (32 MiB), GC policy/timing;
     tune against the server fake-ZNP benchmark and a telemetry-free router
     comparison.
  3. Verify lazy loading still materializes only definitions needed by
     paired devices (and the external module) — 20 MB outside JS heap for
     3 devices is worth explaining.
  4. Only after profiling decide whether a hybrid native fast path for common
     clusters/device families is worthwhile while retaining QuickJS for
     general/external converters.
- Progress 2026-12-16: `converter_differential --memory-report` now reports
  the lazy paired-device path. QuickJS reserved heap after GC: empty
  bootstrap/engine **8.74 MB**, 2 paired real devices (`sz-t04-lytko`)
  **14.09 MB**, all 38 scenarios **27.25 MB**. Most of the worker's ~28–33 MB
  live on Routerich is QuickJS reserved heap (values/strings/dynamic code +
  source retention), not Rust bridge state; lazy loading is materializing only
  device-specific modules. A heap-cap sweep (`--heap-mb 16/24/32`) on the
  paired fixture kept reserved/live identical and 3/3 cases passing, so the cap
  is a ceiling rather than a live-memory saver. Source retention (1.3–2.4 MB)
  is inside quickjs-oxide. Next: inspect definition/module cache size and
  per-device marginal cost, then decide on any runtime/GC tuning or a separate
  native fast-path effort. A 100-Lytko-thermostat local fixture
  (`tools/virtual-node/fixtures/lytko-100.json`, 200 report/set cases with
  unique IEEEs) completed with 0 errors; QuickJS reserved heap after GC was
  **11.76 MB** (values 3.47 MB, strings 3.52 MB, dynamic code 2.61 MB, source
  1.10 MB), confirming no per-device heap growth for the shared Lytko
  definition.
- Evidence: `backups/20261215-znpfix-probe/RESULTS.md`,
  `backups/20261215-znpfix-probe/samples.csv`,
  `backups/20261215-rc3-gate/RESULTS.md`,
  `backups/20261216-qjs-profile/RESULTS.md`.

## FUZZ-001 — coverage-guided fuzzing for untrusted parsers (closed in 0.1.3)

**Status: implemented in 0.1.3 development (2026-12-16).** Not part of 0.1.2.

- **Why:** the bridge parses byte streams and files it does not author: ZNP
  frames from serial/TCP, ZCL payloads from devices, OTA images, onboarding
  ZIPs and MQTT request payloads. A panic or an unbounded allocation on a
  malformed input is a remote/worker denial of service. Unit tests cover known
  cases; coverage-guided fuzzing searches the unknown ones.
- **Tooling:** `cargo-fuzz` (libFuzzer) on the existing nightly toolchain, in a
  new `fuzz/` crate that is dev-only and never packaged. Build targets for
  `x86_64-unknown-linux-gnu` (sanitizers and coverage), never the
  aarch64-musl product target. Keep `panic = "unwind"`; a panic is a finding.
- **Targets, in priority order:**
  1. ZNP/UNPI buffer parser in `crates/zigbee-apiarist/src/adapter/z_stack/znp/znp.rs`
     (SOF resync, length, checksum, trailing bytes) and
     `ZpiObject::from_unpi_frame`. Invariant: arbitrary bytes never panic,
     never loop, and memory stays bounded.
  2. `ZclFrame::from_buffer` / the `try_from_buffer` boundary in
     `crates/zigbee-apiarist/src/zspec/zcl/zcl_frame.rs`. This will hit the
     documented panic-based decode paths behind [ZCL-001](#zcl-001--handled-parse-failures-are-recorded-as-panics-low-priority);
     classify expected unsupported-command panics separately from real
     out-of-bounds/overflow crashes.
  3. OTA: `parse_ota_image`, `parse_ota_header`, `parse_ota_sub_element`,
     `parse_ota_index` in `crates/zigbee-apiarist/src/controller/helpers/ota.rs`
     (public, pure, user-supplied file).
  4. Onboarding ZIP: `extract_zip_data_to_data_path` in
     `crates/z2m-rs/src/util/onboarding.rs`, with a temporary directory and
     size/entry caps; check path traversal, zip bombs and panics.
  5. MQTT request boundary: `ParsedTopic::parse_topic` and
     `parse_message` in `crates/z2m-rs/src/extension/publish.rs`.
  6. Lower priority: `read_database` / the `index.z2idx1` and lazy-runtime
     parsers in `converter-artifact`. The source is signed and trusted, but a
     corrupt cache must fail cleanly.
- **Seeds and corpus:** start from the committed golden/fixture corpora
  (ZNP frames, ZCL payloads, OTA images) plus small hand-written seeds; run
  `cargo fuzz cmin`; commit only minimal regression seeds. Do not derive a
  committed corpus from the unlicensed Lytko fixture.
- **CI:** build all targets on PRs, run short bounded jobs
  (`-max_total_time`) on a schedule, keep crash artifacts and corpora as CI
  artifacts. A failing target is a bug, not a flaky test.
- **Acceptance:**
  - targets for 1–5 build and run from a documented command;
  - no new crashes after a seeded bounded run (at least several CPU-hours per
    parser; OTA and ZNP the longest);
  - every crash triaged: fixed with a regression seed, or documented as
    unreachable from untrusted input with the reason;
  - CI job and a short `docs/fuzzing.md` with the commands, corpus policy and
    triage rule.
- **Release rule:** a finding reachable from untrusted input is a serious
  defect. Fix it, add the regression seed, and if an RC window is open publish
  the next candidate and restart the full window per the release-candidate
  rule.
- **Non-goals:** fuzzing `quickjs-oxide` or arbitrary external converter JS
  (upstream engine scope and an intentional code-execution surface), the async
  dispatcher, hardware/serial and the signed-artifact trust path.

### FUZZ-001 resolution (2026-12-16)

- Added the dev-only `fuzz/` cargo-fuzz project (`exclude = ["fuzz"]` in the
  root workspace), `fuzz/Cargo.lock`, six targets (`znp`, `zcl_frame`, `ota`,
  `onboarding_zip`, `mqtt`, `artifact`), committed minimal seeds under
  `fuzz/corpus/<target>/`, CI workflow `.github/workflows/fuzz.yml`, and
  `docs/fuzzing.md`.
- Hardened the untrusted parser paths exercised by the targets: fallible
  `ZpiObject::try_from_unpi_frame`, `BuffaloZnp::try_read`,
  `Buffalo::try_read_*`, `BuffaloZdo::try_read_response` (fallible reader modes
  preserve the existing panic contract for the infallible APIs), checked OTA
  offsets/header slice, bounded onboarding ZIP entries/uncompressed bytes,
  pure `publish::parse_topic_match`, and fallible database parser
  `converter_artifact::parse_database`.
- Findings fixed during seeded fuzzing:
  - empty global `writeRsp`/`writeStructuredRsp`/`configReportRsp` payloads
    decoded as `[]` and panicked in `Frame::to_buffer` (`items[0]`); now emit
    the upstream `SUCCESS` byte (`zcl_frame/regression-write-rsp-empty`);
  - malformed semi-precision floats panicked in debug builds from an
    overflowing f16 exponent shift (`f32_to_half` in both ZCL encoders);
    clamped (`zcl_frame/regression-semi-prec-shift`);
  - ZNP/ZDO malformed bytes used to panic through `catch_unwind`; they now
    return `Err` and are logged as handled errors without `lifecycle: panic`;
  - long-campaign finding (2026-12-17): a small greenPower GPD_FRAME with
    nested STRUCT headers declaring 19,532 elements spent >10 s / hundreds of
    MB; nested struct/array counts are now bounded by remaining payload
    (`regression-gpd-struct-loop-{timeout,slow}`). The other five targets
    completed the same 4 h/target run with 0 artifacts (~698M executions
    total; evidence in `backups/20261217-fuzz-long/RESULTS.md`);
  - fixed-target rerun finding (2026-12-17, 2,874,750 executions): Xiaomi
    attribute 0xff01 CHAR_STR report overran the buffer and underflowed
    `buffer.len() - position` in `read_mi_struct`; fixed with a saturating
    remaining check (`regression-mi-struct-string-overrun`). A clean 1 h rerun
    of fixed `zcl_frame` then passed: 8,359,311 executions, exit 0, 0
    artifacts, peak RSS 40 MB (`backups/20261217-fuzz-long/RESULTS.md`).
- Seeded bounded runs executed on x86_64-unknown-linux-gnu nightly with
  libFuzzer coverage, debug assertions, timeout 10 s, RSS limit 2048 MB. Local
  container used `-s none` because Zig's linker rejects the Rust ASAN runtime
  archive; CI uses default AddressSanitizer. Results (see
  `backups/20261216-fuzz/logs/`): 120 s/target smoke run then 300 s/target
  parallel run, no crashes after the two ZCL fixes (`znp` 1,362,780;
  `zcl_frame` 318,539; `ota` 9,450,247; `onboarding_zip` 1,681,477;
  `mqtt` 200,380; `artifact` 7,181,182 executions in 300 s each). Logs are in
  `backups/20261216-fuzz/logs/`; this local bounded evidence is not a
  substitute for the longer-running scheduled CI campaigns.
- Triage/release rule recorded in `docs/fuzzing.md`: a finding reachable from
  untrusted input is a bug, fixed with a regression seed and (for parser bugs)
  a deterministic test; expected handled parse failures are `error` records
  with status code, not panics; an RC window finding requires the next
  candidate and a full restart of the validation window.
