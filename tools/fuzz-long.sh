#!/bin/sh
# Run seeded libFuzzer targets in parallel for a bounded long campaign.
#
# Usage: tools/fuzz-long.sh [seconds] [target ...]
# Defaults: 14400 seconds (4 h) per target, all six fuzz targets.
#
# Requires target binaries built beforehand, for example:
#   cargo +nightly fuzz build
# The committed corpus is copied under backups/<YYYYMMDD>-fuzz-long/run-<UTC>/
# so long runs never modify Git-tracked seeds; logs and crash artifacts stay
# beside the copy (all under the ignored backups/ tree).

set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"

DURATION=${1:-14400}
if [ "$#" -gt 0 ]; then
    shift
fi
if [ "$#" -gt 0 ]; then
    TARGETS=$*
else
    TARGETS="znp zcl_frame ota onboarding_zip mqtt artifact"
fi

case "$DURATION" in
    ''|*[!0-9]*)
        echo "usage: $0 [seconds] [target ...]" >&2
        exit 2
        ;;
esac
if [ "$DURATION" -le 0 ]; then
    echo "duration must be positive: $DURATION" >&2
    exit 2
fi

BIN_DIR=${FUZZ_BIN_DIR:-"$ROOT/fuzz/target/x86_64-unknown-linux-gnu/release"}
DAY=$(date -u +%Y%m%d)
STAMP=$(date -u +%Y%m%dT%H%M%SZ)
RUN_DIR="$ROOT/backups/${DAY}-fuzz-long/run-${STAMP}"

for target in $TARGETS; do
    if [ ! -x "$BIN_DIR/$target" ]; then
        echo "missing fuzz binary '$BIN_DIR/$target'" >&2
        echo "build targets first: cargo +nightly fuzz build (or with '-s none')" >&2
        exit 1
    fi
done

mkdir -p "$RUN_DIR/logs" "$RUN_DIR/artifacts" "$RUN_DIR/corpus"
cp -a "$ROOT/fuzz/corpus/." "$RUN_DIR/corpus/"

children=""
cleanup() {
    if [ -n "$children" ]; then
        # Stop any still-running fuzzers on Ctrl-C/TERM; completed children
        # ignore the signal error safely.
        kill $children 2>/dev/null || true
    fi
}
trap cleanup INT TERM

: > "$RUN_DIR/pids"
for target in $TARGETS; do
    mkdir -p "$RUN_DIR/artifacts/$target"
    (
        "$BIN_DIR/$target" "$RUN_DIR/corpus/$target" \
            -max_total_time="$DURATION" \
            -timeout=10 \
            -rss_limit_mb=2048 \
            -print_final_stats=1 \
            -artifact_prefix="$RUN_DIR/artifacts/$target/" \
            > "$RUN_DIR/logs/$target.log" 2>&1
    ) &
    pid=$!
    children="$children $pid"
    printf '%s %s\n' "$pid" "$target" >> "$RUN_DIR/pids"
    echo "started $target (pid $pid) for ${DURATION}s"
done

echo "corpus, logs and artifacts: $RUN_DIR"
status=0
while read -r pid target; do
    if wait "$pid"; then
        rc=0
    else
        rc=$?
    fi
    printf '%s\n' "$rc" > "$RUN_DIR/logs/$target.exit"
    if [ "$rc" -ne 0 ]; then
        status=1
    fi
done < "$RUN_DIR/pids"

echo
echo "summary:"
for target in $TARGETS; do
    rc=$(cat "$RUN_DIR/logs/$target.exit" 2>/dev/null || echo "?")
    done_line=$(grep -E '^Done [0-9]+ runs' "$RUN_DIR/logs/$target.log" 2>/dev/null | tail -n 1 || true)
    artifacts=$(find "$RUN_DIR/artifacts/$target" -type f 2>/dev/null | wc -l | tr -d ' ')
    printf '  %-16s exit=%s artifacts=%s %s\n' "$target" "$rc" "$artifacts" "$done_line"
done

if [ "$status" -ne 0 ]; then
    echo "one or more fuzz targets failed; inspect $RUN_DIR/logs and $RUN_DIR/artifacts" >&2
fi
exit "$status"
