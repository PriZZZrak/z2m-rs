# Development tooling: diagnostics, memory probes, benchmark and Virtual Node

This guide covers everything behind the `dev` Cargo feature: bridge
diagnostics/telemetry, allocator and QuickJS memory probes, the HTTPS telemetry
collector, the converter benchmark/replay tools and the Virtual Node
differential. Dated measurements and parity evidence stay under
[`evidence/`](evidence/README.md) and [`hil/`](hil/README.md).

> **The final product build never enables `dev`.** `0.1.2` and later final
> packages are compiled without it: no telemetry/diagnostics backend, no
> per-thread allocator headers, no `alloc_threads`/`rust_alloc_live_bytes`
> fields and no `Z2M_DIAGNOSTICS`/`Z2M_TELEMETRY_*` env handling. Release
> candidates (`*-rc*` tags) are built by CI with `--features dev` for their
> validation window.

## 1. The `dev` feature

The single `dev` feature is defined in `crates/z2m-rs/Cargo.toml`:

```toml
dev = ["converter-runtime/dev"]
```

It enables:

- `z2m-rs::util::hil_evidence`: local NDJSON diagnostics, rotation/retention,
  runtime control file and optional bounded HTTPS telemetry shipping
  (`crates/z2m-rs/src/util/hil_evidence/telemetry.rs`);
- `DiagnosticDlmalloc` in `crates/z2m-rs/src/main.rs`: live/peak allocation
  counters and 16-byte per-allocation headers charging blocks to the allocating
  thread (`converter_runtime::alloc_metrics`);
- `converter-runtime`: explicit GC (`Command::Gc`), QuickJS
  `memory_report` (`ConverterRuntime::memory_report`), per-thread slot
  accounting and `runtime_probe` `memoryReport` output;
- the `converter_differential` and `diagnostics_bench` binaries
  (`required-features = ["dev"]`), plus the telemetry tests.

Build and test:

```sh
# debug / release bridge with diagnostics
cargo build --locked -p z2m-rs --features dev
cargo zigbuild --release -p z2m-rs --target aarch64-unknown-linux-musl --features dev

# bridge tests and telemetry tests
cargo test --locked -p z2m-rs --features dev --bin z2m-rs
cargo test --locked -p z2m-rs --features dev --test telemetry_https
cargo test --locked -p z2m-rs --features dev --test telemetry_outage
cargo test --locked -p z2m-rs --features dev --test telemetry_faults

# converter runtime diagnostics
cargo test --locked -p converter-runtime --features dev --lib
cargo check --locked -p converter-runtime --features dev --bins
```

The final product is still built with no feature flags
(`cargo build --locked -p z2m-rs`). To verify the split:

```sh
# product binary: all should print 0
for s in Z2M_TELEMETRY_URL Z2M_DIAGNOSTICS telemetry.spool alloc_threads \
         rust_alloc_live_bytes rust_alloc_peak_bytes; do
  printf '%s ' "$s"; grep -a -c "$s" target/aarch64-unknown-linux-musl/release/z2m-rs || true
done
```

`dev` builds use header-tagged allocations, so their RSS/live numbers include
the probe header and are not byte-for-byte comparable with the product build.
Use `rust_alloc_live_bytes`/`alloc_threads` for live ownership and `/proc` for
the process curve.

## 2. Bridge diagnostics and memory data

The OpenWrt init script sources `/etc/zigbee2mqtt-rs/diagnostics.env` (if
present) and forwards these variables:

| Variable | Meaning |
|---|---|
| `Z2M_DIAGNOSTICS` | Local NDJSON output path, e.g. `/var/log/zigbee2mqtt-rs/diagnostics.ndjson`. `Z2M_HIL_EVIDENCE` is still accepted as an alias. |
| `Z2M_DIAGNOSTICS_LEVEL` | `operational` (default), `extended` or `full`; bounded by event caps. |
| `Z2M_DIAGNOSTICS_MAX_BYTES` / `Z2M_DIAGNOSTICS_ROTATIONS` / `Z2M_DIAGNOSTICS_RETENTION_DAYS` | Local rotation/retention (defaults 4 MiB, 3 rotations, 7 days). |
| `Z2M_DIAGNOSTICS_CONTROL` | Optional JSON control path reloaded every 5 s for live level/IEEE/until changes. |
| `Z2M_DIAGNOSTICS_SESSION` | Optional stable session id (default `z2m-<pid>-<epoch_ms>`). |
| `Z2M_DIAGNOSTICS_IEEE`, `Z2M_DIAGNOSTICS_MAX_EXTENDED` | Optional device filter and extended/full event cap (default 200,000). |
| `Z2M_TELEMETRY_URL` / `Z2M_TELEMETRY_TOKEN` / `Z2M_TELEMETRY_TOKEN_FILE` | HTTPS collector endpoint and bearer token (token file preferred; keep 0600). |
| `Z2M_TELEMETRY_CA` | Extra PEM root for an internal/self-signed collector certificate. |
| `Z2M_TELEMETRY_SPOOL`, `Z2M_TELEMETRY_MAX_BYTES` | Bounded on-disk retry spool (default 512 KiB). |

Nothing is written or shipped unless `Z2M_DIAGNOSTICS` (or the legacy
`Z2M_HIL_EVIDENCE`) is set. `http://` telemetry URLs are rejected; use HTTPS
with a trusted CA. A collector outage never blocks Zigbee, MQTT or the
converter worker: channels are bounded and drops increment
`telemetry_dropped`/`diagnostics_dropped`.

Runtime level change without restart (bounded by `until`):

```json
{"level": "extended", "ieee": ["0xa4c13887bf43cc0f"], "until": 1796020000000}
```

`operational` covers definitions, decoded/published state, health, lifecycle,
MQTT state and the 60 s `runtime` snapshot; `extended` adds raw ZCL/host and
converter calls; `full` also includes ZNP bytes. Full event schema and level
details: [Remote diagnostics](observability.md).

Read the latest memory snapshot on the bridge:

```sh
grep '"type":"runtime"' /var/log/zigbee2mqtt-rs/diagnostics.ndjson | tail -1 \
  | python3 -m json.tool
```

Important fields: `vm_kb`, `rss_kb`, `heap_live_bytes`/`heap_live_peak_bytes`
(QuickJS), `rust_alloc_live_bytes`/`rust_alloc_peak_bytes` (global allocator
requested bytes), `alloc_threads` (per-thread owner buckets such as
`bridge-main#0`, `converter-js-worker#5`, `telemetry-shipper#2`),
`pending_jobs`/`running_jobs`/`waiting_jobs`, `active_timers`,
`host_timeouts`, backpressure counters, `gc_collections`/`gc_max_pause_ms`, and
`diagnostics_written`/`diagnostics_dropped`/`telemetry_shipped`/
`telemetry_dropped`/`telemetry_failures`. Cross-thread frees are charged to
the allocating owner, so an individual slot can be negative in short windows
(including cross-thread `bridge-main`/`converter-js-worker` transfers).

Offline diagnostics overhead benchmark:

```sh
cargo run --locked -p z2m-rs --features dev --bin diagnostics_bench -- \
  --iterations 20000 --devices 3
```

Set `Z2M_DIAGNOSTICS=/tmp/diag.ndjson` to include written-file bytes in the
JSON report. It generates mock frame/decoded/publish/MQTT/host/converter
events and never opens serial, MQTT or a remote collector unless you set
`Z2M_TELEMETRY_URL`.

## 3. Telemetry collector server

`tools/telemetry-server/` is a dependency-free HTTPS NDJSON server, separate
from the bridge. Contract:

| Method | Path | Auth | Purpose |
|---|---|---|---|
| `POST` | `/v1/events` | Bearer | bounded NDJSON batch |
| `GET` | `/healthz` | none | liveness |
| `GET` | `/v1/sessions` | Bearer | session/files/bytes/mtime |
| `GET` | `/v1/events?session=&from=&to=&type=&ieee=` | Bearer | interval/filter export |

Server arguments (`python3 tools/telemetry-server/server.py --help`):
`--cert`, `--key`, `--token` (or `Z2M_TELEMETRY_TOKEN`), `--dir`, `--host`
(default `0.0.0.0`), `--port` (default `8443`), `--retention-days` (default
30), `--retention-sessions` (default 50), `--max-session-bytes` (default
256 MiB).

Install on the collector host (from `tools/telemetry-server/README.md`):

```sh
install -d /var/lib/z2m-telemetry /etc/z2m-telemetry
install -m 0600 server.crt server.key /etc/z2m-telemetry/
printf 'Z2M_TELEMETRY_TOKEN=%s\n' "$(openssl rand -hex 32)" > /etc/z2m-telemetry/token.env
chmod 0600 /etc/z2m-telemetry/token.env
install -m 0644 tools/telemetry-server/z2m-telemetry.service /etc/systemd/system/
systemctl daemon-reload && systemctl enable --now z2m-telemetry
```

The unit runs `server.py` with `--cert/--key`, `--dir /var/lib/z2m-telemetry`,
port `8443`, 7-day/50-session retention and a 256 MiB per-session cap. The
collector stores `<dir>/<session>/events-YYYYMMDD.ndjson`.

Bridge side: set the collector URL and token/CA in
`/etc/zigbee2mqtt-rs/diagnostics.env` on a `dev` build, for example:

```sh
Z2M_DIAGNOSTICS=/var/log/zigbee2mqtt-rs/diagnostics.ndjson
Z2M_TELEMETRY_URL=https://logs.example/v1/events
Z2M_TELEMETRY_TOKEN_FILE=/etc/zigbee2mqtt-rs/telemetry.token
Z2M_TELEMETRY_CA=/etc/zigbee2mqtt-rs/logs-ca.pem
Z2M_TELEMETRY_SPOOL=/tmp/z2m-telemetry.spool
Z2M_TELEMETRY_MAX_BYTES=524288
```

If the collector listens only on loopback of another host, use a reverse SSH
tunnel from the collector side to the bridge host, e.g. on the server:

```sh
ssh -N -o BatchMode=yes -o ExitOnForwardFailure=yes \
  -o ServerAliveInterval=15 -o ServerAliveCountMax=3 \
  -i /path/to/key -R 127.0.0.1:18443:127.0.0.1:18443 root@router
```

and point `Z2M_TELEMETRY_URL` at `https://127.0.0.1:18443/v1/events` with the
collector certificate in `Z2M_TELEMETRY_CA`. Keep tokens/certificates out of
Git and restrict file permissions.

Query the collector:

```sh
curl -H "Authorization: Bearer $TOKEN" https://logs.example/healthz
curl -H "Authorization: Bearer $TOKEN" https://logs.example/v1/sessions
curl -H "Authorization: Bearer $TOKEN" \
  "https://logs.example/v1/events?session=$SESSION&from=$FROM&to=$TO"
```

Export a replayable incident package (local collector dir or HTTPS API):

```sh
# local directory mode
python3 tools/telemetry-server/export.py \
  --dir /var/lib/z2m-telemetry --session "$SESSION" \
  --from "$FROM" --to "$TO" --out /tmp/incident.tar.gz

# HTTPS collector mode
Z2M_TELEMETRY_TOKEN=$TOKEN python3 tools/telemetry-server/export.py \
  --url https://logs.example/v1 --ca logs-ca.pem \
  --session "$SESSION" --from "$FROM" --to "$TO" --out /tmp/incident.tar.gz
tar -xzf /tmp/incident.tar.gz -C /tmp/incident
```

Optional export filters: `--type`, `--ieee`. The archive contains
`manifest.json`, `events.ndjson`, `frames.ndjson`, `fixture.json` and a replay
README; secrets are redacted and `configuration.yaml` is never included.
Keep live captures in `backups/<YYYYMMDD>-<purpose>/`, never in Git.

## 4. Benchmark and replay tools

### Node upstream benchmark (`tools/bench`)

This measures the original upstream converter path (mocked Zigbee/host
boundary) and is not a bridge event-loop benchmark. See
[`tools/bench/README.md`](../tools/bench/README.md) for corpus layout and
measurement semantics.

```sh
node tools/bench/runner.mjs --out /tmp/bench-measure          # measurement
node tools/bench/runner.mjs --verify-golden --out tools/bench/corpus
node tools/bench/runner.mjs --generate-golden --out /tmp/bench-golden
node tools/bench/runner.mjs --filter configure-danfoss --iterations 200 \
  --profile --out /tmp/bench-config
node tools/bench/cold-load.mjs 5 --label linux-x64
node tools/bench/heavy-scan.mjs
node tools/bench/stress.mjs --out /tmp/bench-stress --label linux-x64
```

Pinned upstream packages are under `.upstream/zigbee2mqtt/node_modules/` (or
pass `--package`); `--external tools/bench/fixtures/external/L101Ze_z2m.js`
selects the trusted external Lytko module.

### Rust converter replay and memory benchmark (`converter_differential`)

Build/run with the `dev` feature (it also provides `--trace` recorder events,
explicit GC and memory samples):

```sh
cargo run --locked -p z2m-rs --features dev --bin converter_differential -- \
  --fixture /tmp/incident/fixture.json \
  --artifact target/converter-artifact \
  --herdsman .upstream/zigbee2mqtt/node_modules/zigbee-herdsman \
  --external tools/bench/fixtures/external/L101Ze_z2m.js \
  --out /tmp/incident/rust.json
```

Useful options:

- `--fixture <file> --out <file>` — the same fixture/cases format as the
  Virtual Node; accepts exported telemetry `fixture.json` without `cases`.
- `--trace` — emit `definition_identity`, `frame`, `decoded`, `publish`,
  `converter_call` and host events through the diagnostics recorder (set
  `Z2M_DIAGNOSTICS` and `Z2M_DIAGNOSTICS_LEVEL=full` to write/ship them).
- `--silent` — use silent mock transport (no recorded host-call log);
  `--reuse-devices` — reuse prepared devices between cases.
- `--repeat N`, `--mem-only`, `--mem-out <jsonl>`, `--mem-every N` — repeat
  cases and write RSS/VmSize/anonymous/live/JS-heap/GC/job samples.
- `--heap-mb 32`, `--gc-every N` — worker heap cap and optional explicit GC
  every N cases.
- `--memory-report` — include `memoryReport` and `memoryReportAfterGc`
  (QuickJS arenas/value heap/code/caches/GC) in the output JSON; useful with
  an empty `{"cases":[]}` fixture to measure the fixed bootstrap/engine
  baseline versus paired-device definitions.

For long replay/leak checks keep the fixture in `backups/` (not tracked) and
inspect `--mem-out` with the same `rust_alloc_live_bytes`, `alloc_threads`,
`js_heap_live_bytes` and `gc_collections` fields.

### QuickJS memory report (`runtime_probe`)

`runtime_probe` (`crates/converter-runtime/src/bin/runtime_probe.rs`) exercises
the real converter package through the QuickJS runtime and, with `dev`,
prints `memoryReport` and `memoryReportAfterGc` (arenas, value heap, code
store/source/bytecode, registers, inline caches, GC stats, reserved bytes):

```sh
cargo run --locked -p converter-runtime --features dev --bin runtime_probe -- \
  --mode all --heap-mb 32 \
  --package .upstream/zigbee2mqtt/node_modules/zigbee-herdsman-converters \
  --herdsman .upstream/zigbee2mqtt/node_modules/zigbee-herdsman \
  --external tools/bench/fixtures/external/L101Ze_z2m.js \
  > /tmp/runtime-report.json
```

Other useful flags: `--scenarios <json>`, `--jobs <n>`, `--max-concurrent <n>`,
`--host-delay-ms <ms>`, `--filter` is not supported here (use `--mode mix`,
`all`, `same-device`, `soak`, timer/cancel/timeout modes as listed in the
source). `converter_runtime::ConverterRuntime::memory_report()` and `run_gc()`
are available only in `dev` builds; `dispatcher.force_gc()` is the same
diagnostic hook for the bridge dispatcher.

## 5. Virtual Node differential

[`tools/virtual-node/README.md`](../tools/virtual-node/README.md) documents the
full flow and fixture shape. The Virtual Node is the pinned upstream Node
oracle (`zigbee2mqtt` + herdsman + converters) with only the Zigbee host
boundary mocked; it never opens serial, MQTT, Home Assistant or discovery.
Runtime and fixtures live under `tools/virtual-node/` (plus
`tools/bench/fixtures/external/L101Ze_z2m.js` for Lytko).

End-to-end incident workflow:

1. Get the session and time window from the collector (`/v1/sessions`, then
   `/v1/events` or `export.py` as in section 3).
2. Export `fixture.json` and run the one-command differential (Node replay +
   Rust replay + report):

   ```sh
   tools/virtual-node/differential.sh /tmp/incident/fixture.json /tmp/incident
   ```

   Environment overrides: `PACKAGE_ROOT`, `HERDSMAN_DIR`,
   `EXTERNAL_CONVERTER`; third argument is the artifact dir (default
   `target/converter-artifact`). The script runs the Rust side with
   `--features dev`.
3. Or run each stage manually:

   ```sh
   node tools/virtual-node/run.mjs --fixture /tmp/incident/fixture.json \
     --out /tmp/incident/node.json
   cargo run --locked -p z2m-rs --features dev --bin converter_differential -- \
     --fixture /tmp/incident/fixture.json --artifact target/converter-artifact \
     --herdsman .upstream/zigbee2mqtt/node_modules/zigbee-herdsman \
     --external tools/bench/fixtures/external/L101Ze_z2m.js \
     --out /tmp/incident/rust.json
   node tools/virtual-node/diff.mjs /tmp/incident/rust.json \
     /tmp/incident/node.json --out /tmp/incident/report.json
   ```
4. `diff.mjs` exits non-zero on functional differences; add a failing case to
   `crates/z2m-rs/tests/` after the fix. Self-test (positive MATCH + negative
   DIFF):

   ```sh
   tools/virtual-node/selftest.sh /tmp/z2m-selftest target/converter-artifact
   ```

Home Assistant oracle helpers (`homeassistant-gate.sh`,
`ha-action-oracle.mjs`) are described in the same README.

## 6. Machine runtime/artifact prerequisites

- Rust stable with the pinned workspace (`cargo ... --locked`); on the
  collector host only Python 3 is needed for the telemetry server/export.
- Node.js (and `tsx` where the README specifies it) is used only for offline
  oracle, benchmark and Virtual Node work, never as a bridge sidecar.
- Matching upstream packages are in `.upstream/zigbee2mqtt/node_modules/`
  (from `.github/ci/package.json`/`package-lock.json`, pinned by
  `packaging/converter-release.json`), and the converter artifact is in
  `target/converter-artifact` (or inside a package under
  `/usr/share/zigbee2mqtt-rs/artifact`).
- `dev` builds are for diagnostics/validation only. Do not install a `dev`
  binary as the final telemetry-free product.
