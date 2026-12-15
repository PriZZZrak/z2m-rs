# Release plan — 0.1.2 (upstream 2.14.4 parity)

Status: **`0.1.2` final published and deployed on Routerich (tag `v0.1.2`, commit `a719141`, code `fd2c7f8`)**; rc2 failed at 12 h, rc3 fixed the residual leak and was observed flat before the operator-authorized final release/deployment. Target release: **0.1.2**.
No production change is part of this plan until the deployment gate is
explicitly authorized.

## Release shape (operator decision 2026-12-11)

- The product build (`0.1.2`) is **telemetry-free**: the `telemetry` Cargo
  feature is off, so no diagnostics/telemetry backend, env handling, NDJSON
  writer, spool or HTTPS shipper is compiled in. Normal logs only; raise the
  log level for troubleshooting, or roll back to the RC build when evidence is
  needed.
- The release candidate `0.1.2-rc1` is built **with** `--features telemetry`
  and published to the signed feed and as a GitHub prerelease. It ran on
  Routerich for a 24 h gate, but the gate was **aborted on 2026-12-12** when
  the router self-rebooted under 90+% system memory after 14 guard-triggered
  worker restarts. The shared native growth is tracked as
  [MEM-002](backlog.md#mem-002--native-vmsizerss-growth-partially-fixed-rc2-gate-failed-rc3-planned) and
  is not a 0.1.2 regression, but the RC cannot pass the 24 h gate.
- The collected telemetry is archived under `backups/`. A telemetry-free
  `0.1.2-r1` was built and installed locally without publishing to isolate
  MEM-002. It reached 139 MB VmSize / 117 MB RSS and a guard restart at 6 h,
  so telemetry is ruled out and the final package is not publishable. The
  router was rolled back to the RC. The final product remains telemetry-free,
  but publication requires the native leak to be understood first.
- `-r1` is the OpenWrt package release (`PKG_RELEASE=1`). The RC **tag** is
  `v0.1.2-rc1`, but the package version uses the Debian `~` separator
  (`0.1.2~rc1-r1`): opkg sorts `0.1.2-rc1` *above* `0.1.2`, so the final
  `0.1.2-r1` could not upgrade it otherwise. Only `aarch64_cortex-a53` is
  built.

## Decisions (operator, 2026-12-11)

1. Release version: **0.1.2**.
2. Include **RT-001** (runtime generation reuse) and a live **PERF-001**
   measurement in this release.
3. Publishing a new immutable converter artifact Release is approved.
4. A spare thermostat or button can be connected for pairing, availability and
   reconnect verification.
5. Release-candidate rule (operator, 2026-12-13): every RC is a full validation
   build. A defect found during its window that needs a code change is fixed,
   released as the next candidate (`rc{n+1}`) and the full window restarts from
   the beginning. Published RC tags are immutable; a candidate is promoted to
   the final release only after its complete window passes without serious
   defects. This supersedes promoting `rc1` after the MEM-002 fix: `rc1` stays
   published and immutable, and `0.1.2-rc2` starts a new full gate.

## Target pins

| Component | Current | Target |
|---|---|---|
| zigbee2mqtt | 2.14.3 `3c841fdf` | **2.14.4 `11eb3b11ecf942e1668ffefa250dc039734e30c6`** |
| zigbee-herdsman | 11.2.0 | **11.3.0 `f690c77ca8f91ef8b42bbcee2624170a1ca23417`** |
| zigbee-herdsman-converters | 26.125.0 | **26.139.0 `1bd479101c885596a92fd93f813dc59cbccf8585`** |
| zigbee2mqtt-windfront | 2.15.1 | **2.15.5** |
| converter artifact | `converter-vz2hc-26.125.0-zh-11.2.0-abi1` | **`converter-vz2hc-26.139.0-zh-11.3.0-abi1`** (ABI 1 unless the probe proves otherwise) |

## Definition of done

- Bridge behavior matches the 2.14.4 fixes listed in WP2–WP5, with ported
  upstream tests or differential cases as evidence.
- Runtime runs with the new converter artifact and the new herdsman pins.
- RT-001 implemented and verified (warm restart writes nothing).
- PERF-001 measured on Routerich during a real pairing; either closed with
  evidence or a prepare lane implemented and re-measured.
- Full workspace tests (serialized), CI-style external suites, clippy,
  aarch64 build, ipk payload and source archive pass.
- 0.1.2 published in the signed feed and as a GitHub Release; production
  aligned only in a separate authorized window.
- README/README.ru, AGENTS status and parity docs updated for one version.

## Progress (2026-12-11)

- **WP1 complete:** converter artifact `converter-vz2hc-26.139.0-zh-11.3.0-abi1`
  published (426 assets, 421 modules, ABI 1). `manifest.json`
  `9fec6205…`, `index.z2idx1` `1c67ab93…`, `index.json` `7646cbd5…`,
  `graph.json` `a7c8bb4a…`; upstream metadata is z2m 2.14.4 /
  `11eb3b11`, herdsman 11.3.0, converters 26.139.0.
- Local upstream trees were updated to the target pins and the artifact was
  regenerated from the canonical `.upstream/` paths (z2m 2.14.4, herdsman
  11.3.0, converters 26.139.0, windfront 2.15.5; `pnpm install
  --frozen-lockfile`); the regeneration matches the published hashes exactly.
  The `/tmp` scratch copies used during the first CI investigation were
  removed.
- CI gate fixes required by the new pin: link the locked herdsman tree for
  integration tests, case-insensitive artifact resolver, heartbeat-safe split
  behaviour probe (a slow original `tuya.js` was cancelled by the 5 s worker
  heartbeat), updated resolver case count, refreshed golden corpus for
  26.139.0 (Danfoss weekly schedule and bind/save bookkeeping) and updated
  virtual-node fixture indices/metadata.
- **WP2 done for the bridge payload/availability/icon fixes** with ported
  tests; the external-converter device refresh was already present.
- **WP4 done for HA lookups/light/local-temperature** with a new on/off-light
  test and the version-normalized golden comparison.
- **WP3 done:** `frontend.websocket_ping_interval` (default 30 s, 0 disables)
  with per-client keepalive, non-pong termination and stop cleanup; four new
  tests plus the existing twelve frontend tests pass.
- **WP5 core done:** 8 s default-response window, waitress frame-type
  deconfliction, Develco `^ZHOT[12]01` quirk, Z-Stack NV backup fixes
  (physical slots, keyless non-child, 1.2 tables/key info, null AddrMgr
  addresses); adapter/device/controller suites 131/219/19 pass. Port the
  remaining backup-specific upstream cases with the release evidence.
- **WP6 done:** runtime generations carry a `runtime.json` marker and a warm
  start reuses the active generation without a new directory or pointer write;
  changed/absent/resized inputs fall back to materialization. `lazy_loader`
  10/10, `lazy_dispatch` 4/4, `converter_bridge` 9/9.
- **WP7 done (PASS, PERF-001 closed):** ZT-B-EU1 re-pairing on Routerich
  with `0.1.1-r1`; unrelated-device latency baseline 7/13/20 ms
  (p50/p95/max, n=43) versus 6/19/29 ms during pairing (n=28). The p95 is
  below 2× baseline and the max is far below 200 ms; no prepare lane needed.
  The test button and the two previously connected buttons were removed; the
  bridge is back to four devices, `online`, `permit_join=false`. Evidence:
  `backups/20261211-wp7-pairing/`.
- **WP8 in progress:** version 0.1.2 and the telemetry feature split are done.
  RC `0.1.2~rc1-r1` was built from tag `v0.1.2-rc1` (commit `1be9084`) with
  `--features telemetry`, published in the signed feed and installed on
  Routerich on 2026-12-11 16:45 (UTC+4) for the 24 h gate. Baseline after
  restart: VmSize 64.6 MiB / RSS 41.6 MiB, `bridge/state=online`, four
  devices, `permit_join=false`, telemetry failures 0. Evidence and rollback
  packages: `backups/20261211-rc1-deploy/`. The prerelease
  <https://github.com/PriZZZrak/zigbee2mqtt-rs/releases/tag/v0.1.2-rc1> carries
  the ipk, `.meta`, source archive, Windfront package and `SHA256SUMS`. Tag
  builds now create the GitHub Release directly; `docs/releases/<tag>.md`
  supplies the body. Memory at 2 h was 84.7 MiB VmSize / 61.1 MiB RSS and at
  6 h 109.6/80.9 MiB with a flat 8.8 MiB JS heap; the retained 0.1.1 session
  shows the same native pattern (heap ~9.1 MiB, VmSize 142–154 MiB, guard at
  ~156 MiB), so it is recorded as inherited MEM-002, not a 0.1.2 regression.
  The final telemetry-free tag follows only after the gate passes.
- **Operator decision (2026-12-12):** the RC gate is aborted by the router
  self-reboot. Save all telemetry to a backup folder, build `0.1.2-r1` locally
  (not in GitHub), and install it for an identical 24 h telemetry-free test.
  Do not tag/publish the final release until that test is reviewed.
- **Local telemetry-free test failed (2026-12-12):** `0.1.2-r1` (ipk
  `ce137a59…`, binary `0523696b…`, commit `757171db`) was installed at 14:36
  with baseline 79.1/59.9 MB. It reached 114.1/93.3 MB at 2 h, 136.6/115.6 at
  4 h and 139.0/117.4 MB with peak 152.5 MB at 6 h, where the first guard
  worker restart fired. Telemetry is ruled out as the cause; the telemetry-free
  build is worse than the RC at 6 h. Rolled back to `0.1.2~rc1-r1` at 20:46;
  the final package is not publishable. Evidence:
  `backups/20261212-final-local-test/`.
- **MEM-002 root cause and fix (2026-12-13):** the musl default allocator,
  not telemetry, the bridge or the JS engine. Under musl RSS grows per
  converter job while the `quickjs-oxide` heap report and Rust live bytes stay
  flat; the same loop under glibc is flat, and an engine-only probe with one
  host call reproduces it. The `z2m-rs` binary now uses the pure-Rust
  `dlmalloc` 0.2.14 global allocator (MIT). The full 18 732-case replay with
  the production dispatcher and artifact plateaued at 79.8 MB VmSize /
  61.9 MB RSS from the 1 000-case warm-up to the end; the pre-fix callable
  build reached 105.2/83.5 MB at 18 000 and was still rising. Differential
  results are identical across runs and the known failing-fixture count is
  unchanged. Details: [MEM-002](backlog.md#mem-002--native-vmsizerss-growth-partially-fixed-rc2-gate-failed-rc3-planned)
  and `backups/20261212-leak-hunt/RESULTS.md`.
- **`0.1.2-rc2` published (2026-12-13):** tag `v0.1.2-rc2` → commit
  `e83cbaf`; CI run 49121138516 succeeded, the signed feed now carries
  `0.1.2~rc2-r1` and the GitHub prerelease has the ipk, meta, source archive
  and `SHA256SUMS`. IPK SHA-256 `b9deeecf…ab2536`; payload binary
  `080f0f59…5499d5`; source archive `7ecdd939…59728`. The package is the
  telemetry-enabled validation build.
- **`0.1.2-rc2` gate failed (2026-12-14):** installed 2026-12-13 20:35 +04.
  Memory was flat at 93.6/71.6 MB for 3 h after warm-up, then stepped up
  (98.6 at 20:02Z, 102.9 at 22:17Z) and continued to grow slowly:
  111.5/89.2 MB at 6 h, 128.6/102.6 MB at 12 h, roughly +2.8 MB/h, with no
  guard restart or PID change and the bridge online throughout. RSS crossed
  the 100 MB interim threshold, so the gate was stopped instead of running
  into the guard band. Rolled back to `0.1.2~rc1-r1` with
  `--force-downgrade` (plain opkg refuses the downgrade); PID 26126,
  `1be90845`, online, baseline 64.9/41.7 MB. The dlmalloc fix reduced early
  VmSize and produced a real 3 h plateau, but the residual growth under the
  real telemetry-enabled workload is not eliminated. Evidence:
  `backups/20261213-rc2-gate/`.
- **Residual leak root cause and fix (2026-12-15):** `Znp::received` retained
  every parsed inbound ZNP object (2,416.5 B/frame; production never drained
  it). Local fake-ZNP benchmark matched the router's `bridge-main` growth at
  ~95% (4.11 MB/h projected vs 3.92 MB/h observed). `45ea21c` makes the
  recording opt-in and removes the per-frame retention in production.
  Telemetry-free `rc9test` on the router held VmSize flat at 96 MB after a
  one-time converter-worker warm-up; the `mem-probe` build `rc10test` measured
  `bridge-main` flat at 3.16–3.19 MB while the worker lazy-loaded. Local
  42,000-frame (24 h-equivalent) replay was flat. Follow-up `0.1.2-rc10test`
  confirmed `bridge-main` 3.16–3.38 MB flat over 1 h with JS heap flat and
  worker bounded by GC cycles (peak ~32.7 MB, GC down to 25.4 MB).
- **`0.1.2-rc3` published and observed (2026-12-14/15):** tag
  `v0.1.2-rc3` → commit `0df9a9f` (code `fd2c7f8`); CI run **49420806351**
  succeeded; signed feed carries `0.1.2~rc3-r1` (gh-pages `01adeea`). Installed
  2026-12-14 23:45Z (PID **30643**, baseline 77.7/54.5 MB, telemetry-enabled,
  `mem-probe` absent); memory plateaued at VmSize 100.4 MB / RSS ~72 MB with
  zero bridge guard/drops/failures. A host reboot at 2026-12-15 07:46Z was
  external co-tenant memory pressure (OS memory 96–97%, bridge RSS 65.5 MB;
  pstore empty, no bridge guard/panic); the post-reboot process stayed flat.
  The operator directed counting cumulative observation and authorized final
  release + Routerich deployment at ~17:22Z. Evidence:
  `backups/20261215-rc3-gate/`.
- **Final `0.1.2` published and deployed (2026-12-15):** tag `v0.1.2` → commit
  `a719141` (code `fd2c7f8`); CI run **49602089451** succeeded; signed feed
  carries `0.1.2-r1` (gh-pages `6f9cef1`) and the GitHub Release has the ipk,
  meta, source archive and `SHA256SUMS`. IPK SHA-256 `34a32a6b…12050`;
  payload binary `8ff75e91…11dc1` with zero telemetry/mem-probe markers;
  source archive `558b66af…2d03f`. Installed on Routerich 2026-12-15 17:35Z,
  PID **27947**, version `0.1.2`, commit `a719141e`, online with frontend/HA
  and 5 devices + coordinator; config/state preserved, `diagnostics.ndjson`
  stopped advancing (telemetry-free) and rollback rc3/rc1 packages retained.
  Evidence: `backups/20261215-0.1.2-release/`,
  `backups/20261215-0.1.2-deploy/`.

## Work packages

### WP1 — converter artifact 26.139.0 / herdsman 11.3.0

1. Update the local upstream checkouts to the target pins (gitignored
   `.upstream/`).
2. Update `packaging/converter-release.json`: tag, artifactId, z2m commit,
   herdsman 11.3.0, converters 26.139.0, babel pin if required.
3. Regenerate the artifact with `tools/artifact-generator/generate.js`; run it
   twice and require identical `manifest.json`/`index.z2idx1`/`graph.json`
   hashes.
4. Compatibility probe on the new artifact: `converter_bridge`, `host_api`,
   `lazy_dispatch`, `external_converters`, `external_mqtt`,
   `external_precedence`, plus a scan for unsupported host operations.
5. Diff the distinct expose types/properties between 26.125.0 and 26.139.0;
   unknown types are either supported generically or recorded as limits.
6. Publish the new converter Release through `converter-artifacts.yml` with the
   new tag; verify assets, manifest identity, ABI and hashes. Keep the 26.125.0
   Release available for rollback.
7. Revalidate the external Lytko module against the new converters library
   offline (`external_converters`, `lazy_dispatch`) before any router test.

Acceptance: artifact identity matches the descriptor; probe suites pass;
old and new artifacts both installable for rollback.

### WP2 — bridge behavior parity (2.14.4)

Each item: port the upstream test first where available, then the fix.

1. `publish`: allow device names beginning with `bridge`; exclude only the
   `bridge/` namespace. Test from `publish.test.ts`.
2. `bind` and group members: non-JSON payload → error response, no throw.
3. `configure`: `null` and object ids → `Invalid payload`; response for a null
   payload.
4. `bridge`: reject non-numeric `group/add` id before persisting; reject
   non-numeric `permit_join` time (object, string and boolean forms).
5. `utils::get_response`: null-safe transaction echo (verify with the ported
   test; Rust `Value::get` is already null-safe).
6. Device icons: allowlist `gif|jpe?g|png|svg+xml|webp` case-insensitively,
   lowercase the extension, reject traversal.
7. Availability: do not track the coordinator; clear debouncers on
   remove/leave/stop; reconnect read must use the current device after a
   same-IEEE replacement; groups containing the coordinator still publish.
8. External converters: publish `bridge/devices` after save/remove/reload.

Files: `extension/publish.rs`, `extension/bind.rs`, `extension/groups.rs`,
`extension/configure.rs`, `extension/bridge.rs`, `extension/availability.rs`,
`converter/external.rs`, `util/utils.rs`; tests in the matching
`crates/z2m-rs/tests/*.rs`.

### WP3 — frontend WebSocket ping

- Add `frontend.websocket_ping_interval` (default 30 s, minimum 0,
  `requiresRestart`) to settings defaults and
  `crates/z2m-rs/src/util/settings.schema.json`.
- Start the interval when the first client connects; stop when no clients
  remain, on extension stop and on server close.
- Terminate clients that miss a pong; keep successful clients alive.
- Ping must not grow the bounded 512-message queue and no lock may be held
  across `.await`.
- Port the eight upstream `frontend.test.ts` scenarios.

### WP4 — Home Assistant discovery parity

- Numeric lookup entries: `power_apparent`, `power_apparent_phase_b/c`,
  `power_reactive`, `power_reactive_phase_b/c`, `power_factor_phase_b/c`.
- `volume` enum lookup with `mdi:volume-high`.
- Lights: `brightness_scale` only when brightness exists; on/off-only lights
  get `supported_color_modes: ["onoff"]`.
- Local temperature sensor: only when the temperature expose has no endpoint or
  matches the climate endpoint.
- Regenerate the golden discovery payloads from 2.14.4 tests; add differential
  cases for on/off light, climate with a separate temperature endpoint and
  power-factor phases.

Files: `extension/homeassistant_lookups.json`,
`extension/homeassistant.rs`, HA test fixtures.

### WP5 — herdsman parity (`zigbee-apiarist`)

1. Waitress matcher: include `frameType` and only accept `commandId` when the
   frame type matches; align matcher fields with 11.3.0.
2. Default-response de-duplication: 8 s window plus reset on
   `resetTransient`; port `controller.test.ts` cases.
3. Interview quirks: `^ZHOT[12]01` (Develco) skip entry.
4. Z-Stack NV/backup: physical NV slot indices for link keys, swallowed NV
   errors, keyless non-child restore, Z-Stack 1.2 key-info and NV-table skips,
   `0xFFFF/0xFFFE` AddrMgr entries as `null`; port
   `test/adapter/z-stack/adapter.test.ts` additions. Offline only; never run
   backup/restore on a live network.
5. Verify the embedded ZCL catalog hash against 11.3.0 (data unchanged in the
   diff; only generated type names and max annotations).
6. Update revision headers from 11.2.0 to 11.3.0 in touched files.
7. Record unsupported adapter families (ember, ezsp, deconz, zboss, zigate) as
   out of scope despite upstream fixes.

### WP6 — RT-001 runtime generation reuse

Implement the plan in `docs/backlog.md` (RT-001):

- `runtime.json` marker inside each generation: marker version, artifactId,
  host ABI, engine/version, `zclCatalogSha256`, sorted module ids and SHA-256.
- On start, compare the marker with the artifact manifest and cache active
  generation; verify referenced files by size; reuse the generation without a
  new directory or `active.json` write when everything matches.
- Any mismatch falls back to the existing materialization path.
- Tests: warm restart no-op, package/ABI/module changes, missing/resized file,
  corrupt marker, interrupted materialization, previous-PID reuse.
- Measure bytes written and start latency before/after on the target; accept
  only if a warm restart leaves one generation and an unchanged `active.json`.

### WP7 — PERF-001 live pairing measurement

Hardware: spare thermostat or button (operator supplied).

Procedure (dedicated authorized window, no Zigbee NV/PAN/channel/key changes):

1. Baseline 10 minutes with operational diagnostics; compute per-message
   latency from `frame` (first frame of a message) to the corresponding
   `mqtt_out` for the existing devices.
2. Enable `permit_join` for 60–120 s via MQTT; pair the spare device whose
   converter is not yet cached; record the same latency during the
   `prepareDefinition` window.
3. Capture p50/p95/max for unrelated devices; save evidence under
   `backups/20261211-perf001-pairing/`.
4. Remove the test device and disable permit join; verify the existing devices
   and telemetry are unchanged.
5. Decision: close PERF-001 if p95 stays within 2× baseline and max < 200 ms;
   otherwise implement a bridge-owned prepare lane (same pattern as the
   interview lane) and re-measure.

The pairing window requires explicit operator authorization at execution time.

### WP8 — version, docs and packaging

- Bump `crates/z2m-rs` to 0.1.2 (package default too) so `bridge/info.version`
  matches.
- Update `packaging/converter-release.json`, `packaging/windfront.version`
  (2.15.5), CI pins and all revision headers (2.14.3 → 2.14.4; 11.2.0 → 11.3.0;
  26.125.0 → 26.139.0) for files whose behavior was re-verified.
- Update parity/coverage/backlog docs, README/README.ru, AGENTS status and the
  release notes.
- Keep the previous 0.1.1 ipk and converter artifact as rollback artifacts.

## Evidence and test matrix

| Area | Evidence |
|---|---|
| Bridge fixes | ported upstream tests (`publish`, `bind`, `groups`, `configure`, `bridge`, `availability`, `externalConverters`) |
| Frontend ping | eight `frontend.test.ts` scenarios + slow-client test |
| HA discovery | regenerated golden payloads + differential cases |
| Herdsman | `controller.test.ts`, `adapter/z-stack/adapter.test.ts` additions |
| Artifact | byte-identical regeneration hashes, host probe, expose diff |
| RT-001 | warm-restart bytes/generation count, fallback tests |
| PERF-001 | router latency capture before/during pairing |
| Release | full workspace (serialized), CI external suites, clippy, aarch64 ipk payload, source archive |

## Release gates

1. WP1 artifact published and verified; old artifact still installable.
2. WP2–WP5 done with tests green.
3. WP6 accepted (or explicitly deferred with the operator).
4. WP7 measured and decided.
5. `RUST_TEST_THREADS=1 CONVERTER_ARTIFACT_DIR=... cargo test --workspace`,
   CI-style external suite and clippy pass.
6. aarch64 build, ipk payload, source archive, wire bytes/JS heap unchanged.
7. README/README.ru sync, AGENTS/status and release notes updated.
8. Tag workflow publishes `0.1.2-r1` and the signed feed; GitHub Release
   created with ipk, `.meta`, source and checksums.
9. After the RC 24 h gate: archive diagnostics/telemetry, build `0.1.2-r1`
   locally without publishing, install it in the authorized window, and keep
   the RC/0.1.1 packages for rollback. Verify `bridge/state=online`,
   version/commit, devices, live reports and no errors; roll back if not online
   within 5 minutes.
10. Run a second 24 h test on the telemetry-free package with external
    `/proc` VmSize/RSS, `bridge/health` and `logread` guard checks; compare the
    slope with the RC. Publish the final package/Release only after this test
    is reviewed.

## Release notes draft (0.1.2)

- Upstream 2.14.4 bridge parity: device names starting with `bridge`, payload
  validation for bind/groups/configure/group-add/permit-join, icon extension
  allowlist, coordinator availability, reconnect debouncing, external
  converter device refresh, HA power state classes, on/off-only lights,
  local-temperature endpoint selection and volume icon.
- Converter pin 26.139.0 / herdsman 11.3.0 / windfront 2.15.5.
- Frontend WebSocket keepalive (`frontend.websocket_ping_interval`, default
  30 s; 0 disables) with dead-client termination.
- Z-Stack herdman fixes: 8 s default-response window, frame-type request
  matching, Develco interview quirk, NV backup/1.2 table handling.
- Runtime generation reuse on warm restarts when artifact, host and modules are
  unchanged.
- The **product build is telemetry-free**: diagnostics/telemetry code is not
  compiled in. The `0.1.2-rc1` prerelease carries telemetry for the 24 h
  validation window; the final `0.1.2` does not.
- PERF-001 closed: pairing measured on Routerich at 19 ms p95 / 29 ms max
  versus 13 ms baseline p95.

## Non-goals and limits

- No new HIL claim; WP7 is a targeted latency measurement, not hardware
  acceptance.
- No OTA enabled or validated.
- No Zigbee NV/PAN/channel/key changes.
- No support for adapters outside Z-Stack/ZNP; CC2530/CC2531 offline parity
  only.
- No external-extension/ESM expansion.
