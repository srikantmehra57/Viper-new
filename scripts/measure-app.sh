#!/bin/bash
# Repeatable whole-app baselines: launch time, idle CPU, and memory footprint of the packaged app.
# Read-only: it launches Viper with your saved settings, waits, and terminates it. Nothing is installed or removed.
set -euo pipefail

cd "$(dirname "$0")/.."
runs=5
settle=15
idle=60
skip_build=""
usage="Usage: bash scripts/measure-app.sh [--runs N] [--settle SECONDS] [--idle SECONDS] [--skip-build]"
while [[ $# -gt 0 ]]; do
    case "$1" in
        --runs) runs="$2"; shift 2 ;;
        --settle) settle="$2"; shift 2 ;;
        --idle) idle="$2"; shift 2 ;;
        --skip-build) skip_build=1; shift ;;
        *) echo "$usage" >&2; exit 2 ;;
    esac
done
[[ "$runs" =~ ^[1-9][0-9]*$ && "$settle" =~ ^[0-9]+$ && "$idle" =~ ^[1-9][0-9]*$ ]] || { echo "$usage" >&2; exit 2; }

binary="dist/Viper.app/Contents/MacOS/Viper"
if [[ -z "$skip_build" ]]; then bash scripts/build-app.sh release >/dev/null; fi
[[ -x "$binary" ]] || { echo "Build the app first: bash scripts/build-app.sh release" >&2; exit 1; }
if pgrep -x Viper >/dev/null; then
    echo "Quit the running Viper first so measurements don't mix two copies." >&2
    exit 1
fi

log="$(mktemp -t viper-measure)"
pid=""
cleanup() {
    if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then kill -TERM "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; fi
    rm -f "$log"
}
trap cleanup EXIT

# Starts Viper and waits for its launch line, setting launch_ms. Must not run in a subshell, or pid is lost.
launch_ms=""
launch() {
    : > "$log"
    VIPER_LAUNCH_METRICS=1 "$binary" > "$log" 2>/dev/null &
    pid=$!
    for _ in $(seq 1 300); do
        if line="$(grep -m1 '^VIPER_LAUNCH_MS=' "$log")"; then launch_ms="${line#VIPER_LAUNCH_MS=}"; return 0; fi
        kill -0 "$pid" 2>/dev/null || { echo "Viper exited during launch." >&2; return 1; }
        sleep 0.1
    done
    echo "Viper didn't report a launch time within 30 seconds." >&2
    return 1
}

stop() {
    kill -TERM "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
    pid=""
    sleep 1
    if pgrep -x Viper >/dev/null; then echo "A Viper process is still running; measurements would overlap." >&2; exit 1; fi
}

# ps reports cumulative CPU time as [[D-]HH:]MM:SS.ss; convert to seconds.
cpu_seconds() {
    ps -o time= -p "$1" | awk '{
        t = $1; days = 0
        if (index(t, "-")) { split(t, d, "-"); days = d[1]; t = d[2] }
        n = split(t, p, ":"); s = 0
        for (i = 1; i <= n; i++) s = s * 60 + p[i]
        printf "%.3f", s + days * 86400
    }'
}

footprint_value() { footprint -f bytes "$1" 2>/dev/null | awk -v key="$2:" '$1 == key { print $2; exit }'; }
mb() { awk -v b="$1" 'BEGIN { printf "%.1f", b / 1048576 }'; }

echo "Machine: $(sysctl -n machdep.cpu.brand_string), $(( $(sysctl -n hw.memsize) / 1073741824 )) GB, macOS $(sw_vers -productVersion)"
echo "Commit: $(git rev-parse --short HEAD 2>/dev/null || echo unknown)$(git diff --quiet 2>/dev/null || echo ' (uncommitted changes)')"

times=()
for run in $(seq 1 "$runs"); do
    launch
    times+=("$launch_ms")
    echo "Launch $run: ${launch_ms} ms$([[ $run -eq 1 ]] && echo ' (first run; may include a cold cache)')"
    stop
done
sorted="$(printf '%s\n' "${times[@]}" | sort -n)"
median="$(printf '%s\n' "$sorted" | awk '{ v[NR] = $1 } END { if (NR % 2) print v[(NR + 1) / 2]; else printf "%.1f", (v[NR / 2] + v[NR / 2 + 1]) / 2 }')"
echo "Launch median: ${median} ms (min $(printf '%s\n' "$sorted" | head -1), max $(printf '%s\n' "$sorted" | tail -1), runs $runs)"

launch
echo "Idle: settling ${settle}s, then measuring ${idle}s…"
sleep "$settle"
start_cpu="$(cpu_seconds "$pid")"
start_wall="$(date +%s)"
max_footprint=0
end=$((start_wall + idle))
while [[ "$(date +%s)" -lt "$end" ]]; do
    current="$(footprint_value "$pid" phys_footprint)"
    [[ -n "$current" && "$current" -gt "$max_footprint" ]] && max_footprint="$current"
    sleep 5
done
end_cpu="$(cpu_seconds "$pid")"
wall=$(( $(date +%s) - start_wall ))
final_footprint="$(footprint_value "$pid" phys_footprint)"
peak_footprint="$(footprint_value "$pid" phys_footprint_peak)"
awk -v a="$start_cpu" -v b="$end_cpu" -v w="$wall" 'BEGIN { printf "Idle CPU: %.2f%% of one core (%.2fs CPU over %ds)\n", (b - a) / w * 100, b - a, w }'
echo "Idle footprint: $(mb "$final_footprint") MB at end, $(mb "$max_footprint") MB highest sample"
echo "Peak footprint since launch: $(mb "$peak_footprint") MB"
stop
