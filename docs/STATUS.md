# Status and limitations

Current as of 2026-12-18. Hardware claims are backed by dated HIL reports under
[hil/](hil/README.md); they describe the recorded build and date, not the
current tree.

## Release and deployment

- Pins: zigbee2mqtt **2.14.4** (`11eb3b11`), herdsman **11.3.0**, converters
  **26.139.0**, Windfront **2.15.5**.
- Current product release: **0.1.3** (telemetry-free; see
  [release notes](releases/v0.1.3.md)). `0.1.2` remains the prior deployed
  baseline; `0.1.2-rc1` was its telemetry-enabled validation build. No
  Routerich deployment is claimed for `0.1.3` yet.
- Production migration was executed on **2026-12-02**: Node.js packages and
  `/opt/zigbee2mqtt` were removed, and Routerich runs `zigbee2mqtt-rs` only.
  The earlier HIL-2 rollback to Node.js was superseded by this migration.
- Routerich runs the final telemetry-free **`0.1.2-r1`** package (tag
  `v0.1.2` → commit `a719141`, code `fd2c7f8`), deployed 2026-12-15 17:35Z as
  PID **27947**, online with 5 devices + coordinator. Initial `/proc` baseline
  was VmSize 76.9 MB / RSS 56.4 MB; `diagnostics.ndjson` stopped advancing and
  no new collector session was created, confirming telemetry is compiled out.
  Rollback packages remain on router `/tmp`: `0.1.2~rc3-r1` (commit `0df9a9f`,
  code `fd2c7f8`) and `0.1.2~rc1-r1` (commit `1be90845`).
- MEM-002's allocator cause was fixed with pure-Rust `dlmalloc`; the residual
  `bridge-main` growth was the unbounded `Znp::received` vector, fixed in
  `45ea21c` (local fake-ZNP benchmark matched the router slope at ~95%). A
  1 h live probe on `45ea21c` held `bridge-main` flat at 3.16–3.38 MB, JS heap
  flat and worker bounded by GC cycles. `0.1.2-rc3` was observed flat at
  ~100.4 MB VmSize / ~72 MB RSS across its first window (interrupted by an
  external co-tenant memory-pressure host reboot, not a bridge fault) and the
  post-reboot window; the operator authorized final release and Routerich
  deployment from the cumulative rc3 observation.
- The telemetry-enabled RC self-rebooted on 2026-12-12 under 90+% system
  memory after 14 guard-triggered worker restarts. `0.1.1` (commit `876eac3`,
  package `0.1.1-r1`) and the RC package are the rollback baselines.
- The public feed carries the final telemetry-free **`0.1.2-r1`** alongside
  `0.1.2~rc3-r1`, `0.1.2~rc2-r1`, `0.1.2~rc1-r1` and `0.1.1-r1`. The rc2
  24 h gate failed at 12 h (128.6/102.6 MB) and rc3 fixed the residual leak;
  final publication and deployment were authorized by the operator from the
  cumulative rc3 observation (see [release notes](releases/v0.1.2.md)).
- `bridge/state=online`; the final `0.1.2-r1` deployment baseline is about
  77 MiB VmSize and 56 MiB RSS.

## Hardware acceptance

- The R1 core passed hardware acceptance on a Routerich AX3000 v1
  (OpenWrt 24.10.8) with a SONOFF Dongle-P (CC2652P, Z-Stack 3.x); see the
  [final R1 acceptance report](hil/2026-11-18-final-r1-acceptance.md).
- The 2026-12-06 live P0 acceptance ran a converter-triggered
  `device.interview(true)` on real hardware: other-device reports stayed at
  21 ms p50/p95, HTTP and health remained responsive, and RSS stayed around
  62 MiB. See [converter coverage](converter-coverage-plan.md).
- Z-Stack 1.2 paths, including CC2531, are covered by code and offline tests;
  hardware acceptance is only for the serial Dongle-P.

## Limitations

- **Adapter family:** TI Z-Stack (ZNP over serial or TCP) only. Other adapter
  families are unsupported.
- **OTA:** implemented offline but not hardware-verified and disabled in
  production. Live acceptance is blocked pending a verified device.
- **External JS:** trusted CommonJS converter modules (`.js`/`.cjs`) under
  `external_converters/` are supported. `.mjs`/ESM and arbitrary external JS
  extension modules are rejected; the embedded host API is not widened.
- **Parity:** the tested devices and API cases do not establish full
  device-catalog, Windfront or live Home Assistant parity.
- **Platform:** packages target `aarch64_cortex-a53` (Routerich AX3000 v1).
  Static musl and native Linux builds are kept working, but no other router is
  hardware-verified.

## Parity estimates (2026-12-06)

These are evidence-based estimates, not a claim of complete parity.

- **Converter host API used by the pinned catalog: effectively 100%** — 41/41
  methods and 25/25 properties implemented, no missing ZCL clusters, commands
  or data types used by the catalog (six numeric manufacturer attributes are
  baselined). Differential replay is `MATCH` on nine cases and golden parity on
  all 36 scenarios, including external Lytko cases.
- **Tracked bridge core surfaces: about 85% PORTED** — 58 of 68 rows in the
  [parity matrix](parity-matrix.md) are `PORTED`; 9 are partial (offline OTA,
  external JS/extension corners, `generateDefinition` and host-API edges),
  1 is differential-pending, and there are no approved behavioural omissions.
- **Whole upstream product: roughly 60–65%** — only the Z-Stack/ZNP adapter
  family is supported. Device converters are not rewritten in Rust: the pinned
  JavaScript runs in the embedded engine, so "porting" there means host-API
  coverage. Full device-catalog, Home Assistant and Windfront parity is not
  exhaustively verified.
- Code volume (indicative only): about 70.8k Rust non-test lines versus about
  96.8k TypeScript lines in the upstream bridge and herdsman core.

The matrix counts are documentation, not a coverage metric; see the
[test coverage audit](evidence/test-coverage-audit.md).

## Observability and replay

[Remote observability](observability.md) is available only in release-candidate
validation builds, where it is opt-in. Those builds record redacted NDJSON
diagnostics and can ship them to a separate HTTPS collector through bounded
queues and a bounded spool. The shipped product build does not compile the
diagnostics or telemetry backend.

The [Virtual Node Oracle](../tools/virtual-node/README.md) replays recorded or
reconstructed cases on a separate server or test machine against the pinned
upstream Node.js stack, with the Zigbee host mocked, and compares the results
with Rust. It requires neither a coordinator nor production MQTT.

## Further reading

- [Installation, packages and service](openwrt-packaging.md)
- [Production migration and rollback](migration-production.md)
- [Z-Stack port inventory](zstack-port-inventory.md)
- [HIL readiness and results](hil-readiness.md#12-hil-2-result--2026-11-29)
- [Documentation index](README.md)
