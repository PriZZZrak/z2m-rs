# Coverage-guided fuzzing

The `fuzz/` crate is a development-only `cargo-fuzz` project for the parsers
that consume bytes or files supplied by the Zigbee network, an operator or a
corrupt local cache. It is a separate Cargo workspace (`exclude = ["fuzz"]` in
the root manifest), is never built by the OpenWrt/opkg package or the product
`aarch64-unknown-linux-musl` target, and always runs on
`x86_64-unknown-linux-gnu`.

## Targets

Priority order matches the threat model:

| Target | Entry points | Invariant |
| --- | --- | --- |
| `znp` | `znp::{skip_to_sof, next_unpi_frame}`, `Frame::from_buffer`, `ZpiObject::try_from_unpi_frame`, `BuffaloZdo::try_read_response` | Arbitrary serial/TCP bytes never panic, never loop, and memory stays bounded. Unknown command IDs, short payloads and malformed ZDO responses return `Err`. |
| `zcl_frame` | `zcl_frame::try_from_buffer`, `Header::from_buffer`, `Frame::to_buffer` on successfully decoded frames (`BuffaloZcl::try_read`, fallible `Utils` helpers) | Arbitrary ZCL payloads return a typed `FrameParseError` (`Status` for upstream `ZclStatusError`, `Other` otherwise) or a frame that round-trips without panicking. Expected unsupported commands are not crashes. |
| `ota` | `ota::{parse_ota_header, parse_ota_sub_element, parse_ota_image, parse_ota_index}` | User-supplied OTA headers/images/sub-elements and index JSON reject truncation/overflow with `Err`, never panic or loop. |
| `onboarding_zip` | `onboarding::extract_zip_data_to_data_path` in an isolated temporary directory | Path traversal, malformed ZIPs and zip bombs are rejected or bounded by the production entry/size caps (256 entries, 16 MiB per entry, 32 MiB total uncompressed), without panics or leftover files. |
| `mqtt` | `publish::parse_topic_match`, `Publish::parse_message` (`ParsedTopic::parse_topic` matcher + message boundary) | Arbitrary topics/messages return `None`/`Some` without panicking or unbounded work. |
| `artifact` | `converter_artifact::{from_binary, from_json, parse_database, Manifest::parse}` | Corrupt cache/index/database bytes fail cleanly with `Err`; the signed artifact trust path is not bypassed. |

Non-goals: fuzzing `quickjs-oxide` or arbitrary external converter JS (upstream
engine scope and intentional code-execution surface), the async dispatcher,
hardware/serial I/O, and the signed-artifact verification/trust path.

The fuzz crate depends on the workspace crates by path. `fuzz/Cargo.lock` pins
`libfuzzer-sys` and its transitive build inputs for reproducible CI builds.

## Commands

Run from the repository root on a host with a C/C++ toolchain and nightly Rust:

```sh
cargo install cargo-fuzz --locked
cargo +nightly fuzz list

# Build every target (x86_64-unknown-linux-gnu, AddressSanitizer + coverage).
cargo +nightly fuzz build

# Run one target from its committed seed corpus with a bounded time and RSS.
cargo +nightly fuzz run znp fuzz/corpus/znp -- \
  -max_total_time=60 -timeout=10 -rss_limit_mb=2048 -print_final_stats=1

# Minimize the committed seeds after adding cases.
cargo +nightly fuzz cmin znp fuzz/corpus/znp
```

For a longer parallel campaign (default 4 h per target, all six targets), use
the wrapper script. It copies the committed corpus under
`backups/<YYYYMMDD>-fuzz-long/run-<UTC>/`, writes per-target logs and crash
artifacts there, prints a summary, and exits non-zero if any target crashes:

```sh
tools/fuzz-long.sh                 # 14400 s per target, all targets
tools/fuzz-long.sh 600 znp ota     # 10 min each for selected targets
```

`cargo fuzz run <target>` without an explicit corpus path uses
`fuzz/corpus/<target>`. Reproduce a crash artifact with:

```sh
cargo +nightly fuzz run znp fuzz/artifacts/znp/crash-... -- \
  -timeout=10 -rss_limit_mb=2048
```

If the local host has no system C/C++ sanitizer runtime (for example a
minimal container where only Zig's linker is available), pass `-s none` to
`cargo fuzz build`/`run` (for example `cargo +nightly fuzz run -s none znp ...`);
libFuzzer coverage, debug assertions and panic
detection still run, but CI's AddressSanitizer build remains the reference run.
The default sanitizer (`address`) is used in CI and is expected for release
gates. On the minimal container the C++ wrapper/compiler can be supplied via
`CC`/`CXX`/`CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER`; scalar CI runners
with `build-essential`/clang do not need this.

## Corpus policy

- Committed seeds live in `fuzz/corpus/<target>/`: a small selection derived
  from the committed golden/fixture corpora (`fuzz_unpi.json`,
  `zcl-pinned.json`, `ota.json`) plus hand-written seeds for each target.
- Do not derive any committed corpus from the unlicensed Lytko `L101Ze_z2m.js`
  fixture or other local-only/user-owned files; `backups/` and `ref/` stay
  outside Git.
- Fuzz-generated corpora are temporary local/CI artifacts, not committed as a
  whole. Keep only minimized regression seeds (named
  `regression-*` or coverage-minimal seeds) that protect fixed findings or
  important paths.
- Every fixed finding gets a minimized seed in `fuzz/corpus/<target>/` and a
  deterministic regression test in the owning crate's test suite when it is a
  parser bug. Current regression seeds:
  - `zcl_frame/regression-write-rsp-empty` — empty global `writeRsp` decoded as
    `[]` and encoded back as one `SUCCESS` byte instead of panicking on
    `items[0]`.
  - `zcl_frame/regression-semi-prec-shift` — malformed semi-precision float
    values saturate the f16 exponent shift instead of panicking in debug builds.
  - `zcl_frame/regression-gpd-struct-loop-{timeout,slow}` — a small greenPower
    GPD_FRAME with nested `STRUCT` headers declaring 19,532 elements used to
    spend >10 s and hundreds of MB in the tolerant decoder; nested
    struct/array counts are now bounded by the remaining payload before
    allocating or iterating.
  - `zcl_frame/regression-mi-struct-string-overrun` — a report for Xiaomi
    attribute `0xff01` with a CHAR_STR length overrunning the buffer caused
    `buffer.len() - position` to underflow in `read_mi_struct`; now uses a
    saturating remaining check.

## Triage rule

A panic, abort, ASAN/UB report, OOM or timeout on untrusted input is a bug, not
a flaky test. Triage each finding as:

1. **Reachable from untrusted input** — fix the parser/decoder, add the
   minimized seed and a regression test; if an RC validation window is open,
   publish the next candidate and restart the full validation window per the
   release-candidate rule.
2. **Expected handled error** — the boundary must return `Err`/`Status` (for
   example `ZCL` `UNSUP_COMMAND` 0x81 or an unsupported ZDO response); record
   it as an operational `error`, not `lifecycle: panic`.
3. **Unreachable from untrusted input** — document the exact trust boundary and
   why the input path cannot reach the code; keep the target filtering or seed
   rationale next to the target.

CI keeps crash artifacts and corpora as workflow artifacts for follow-up.

## CI

`.github/workflows/fuzz.yml`:

- builds all six targets on pull requests and pushes to `main`;
- runs short bounded jobs (`-max_total_time`) with priority time for `znp` and
  `ota`;
- runs a longer scheduled bounded job daily;
- uploads `fuzz/artifacts` and `fuzz/corpus` as CI artifacts even on failure;
- is a failing job when any target crashes; it is not allowed to be flaky or
  skipped.

## Local verification (2026-12-16)

The targets were built on nightly (`x86_64-unknown-linux-gnu`) with debug
assertions and libFuzzer coverage (`-s none` locally because the container has
only Zig's linker, which rejects the Rust ASAN runtime archive; CI uses the
default AddressSanitizer build). Seeded bounded runs were performed for all
targets after fixing the two ZCL findings:

| Target | 300 s run executions | Exec/s |
| --- | ---: | ---: |
| `znp` | 1,362,780 | 4,527 |
| `zcl_frame` | 318,539 | 1,058 |
| `ota` | 9,450,247 | 31,396 |
| `onboarding_zip` | 1,681,477 | 5,586 |
| `mqtt` | 200,380 | 665 |
| `artifact` | 7,181,182 | 23,857 |

All six exited 0 with `-timeout=10 -rss_limit_mb=2048`; artifacts directory
empty. An earlier 120 s/target pass was also clean. Logs are in
`backups/20261216-fuzz/logs/` (local evidence, ignored by Git). This bounded
local run is a smoke/regression gate, not the longer-running campaign tracked
by the scheduled CI job; no production readiness claim is derived from it. The
ZNP/ZDO fallible decoders, OTA checked offsets, MQTT pure matcher and
onboarding ZIP caps were exercised by the same runs.

A subsequent 4 h/target parallel campaign (`tools/fuzz-long.sh`, 2026-12-17)
completed cleanly for five targets (0 artifacts: `znp` 7,355,127;
`ota` 299,735,526; `onboarding_zip` 82,046,277; `mqtt` 10,119,309;
`artifact` 299,031,076 executions) and found the `zcl_frame` GPD
nested-struct timeout above (~25 min in, 109-byte input). The two minimized
timeout/slow-unit artifacts are committed as regression seeds and the fixed
decoder completes both in under 130 ms. A rerun of the fixed `zcl_frame`
target then found one more panic after 2,874,750 executions: the Xiaomi
MI_STRUCT CHAR_STR overrun above; it was fixed by the same
`regression-mi-struct-string-overrun` seed/test. A clean 1 h rerun of the
fixed `zcl_frame` then completed with exit 0: 8,359,311 executions, 0
artifacts, peak RSS 40 MB. Run logs are under
`backups/20261217-fuzz-long/`; see `backups/20261217-fuzz-long/RESULTS.md`.
