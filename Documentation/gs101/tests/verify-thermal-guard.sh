#!/usr/bin/env bash
# Documentation/gs101/tests/verify-thermal-guard.sh
# Live thermal guard for Pixel 6 Pro (raven / GS101 / mb010):
#   - Verifies CPUFreq governors are NOT locked to performance (expects schedutil).
#   - Waits until device uptime reaches MIN_UPTIME_SEC (default 300s idle window)
#     unless --no-wait is given.
#   - Reads all /sys/class/thermal/thermal_zone*/{type,temp}, logs every zone,
#     and FAILS (exit 1) if no zones exist, a zone is unreadable, or any zone > MAX_TEMP_C (65C).

set -euo pipefail

HOST="${THERMAL_GUARD_HOST:-172.16.42.1}"
SSH_USER="${THERMAL_GUARD_USER:-user}"
MAX_TEMP_C="${THERMAL_MAX_C:-65}"
MIN_UPTIME_SEC="${THERMAL_MIN_UPTIME:-300}"
NO_WAIT=0
LOG_FILE=""

while [ $# -gt 0 ]; do
    case "$1" in
        --host) HOST="$2"; shift 2 ;;
        --user) SSH_USER="$2"; shift 2 ;;
        --max-temp-c) MAX_TEMP_C="$2"; shift 2 ;;
        --min-uptime) MIN_UPTIME_SEC="$2"; shift 2 ;;
        --no-wait) NO_WAIT=1; shift ;;
        --log) LOG_FILE="$2"; shift 2 ;;
        -h|--help)
            echo "Usage: $0 [--host IP] [--user USER] [--max-temp-c C] [--min-uptime SEC] [--no-wait] [--log PATH]"
            exit 0
            ;;
        *) shift ;;
    esac
done

MAX_TEMP_MC=$((MAX_TEMP_C * 1000))

read_remote_uptime() {
    ssh -o ConnectTimeout=5 -o BatchMode=yes "${SSH_USER}@${HOST}" \
        "awk '{printf \"%d\", \$1}' /proc/uptime"
}

if [ "$NO_WAIT" -ne 1 ]; then
    while true; do
        UP_SEC=$(read_remote_uptime)
        if [ "$UP_SEC" -ge "$MIN_UPTIME_SEC" ]; then
            break
        fi
        REM=$((MIN_UPTIME_SEC - UP_SEC))
        STEP=$((REM > 30 ? 30 : REM))
        echo "Thermal guard: device uptime=${UP_SEC}s < ${MIN_UPTIME_SEC}s; waiting ${STEP}s at idle..."
        sleep "$STEP"
    done
fi

TELEM=$(ssh -o ConnectTimeout=8 -o BatchMode=yes "${SSH_USER}@${HOST}" '
echo "UPTIME=$(awk "{print \$1}" /proc/uptime)"
echo "LOADAVG=$(cat /proc/loadavg)"
for p in /sys/devices/system/cpu/cpufreq/policy*; do
    echo "CPUFREQ $(basename "$p") gov=$(cat "$p/scaling_governor") cur_khz=$(cat "$p/scaling_cur_freq")"
done
for z in /sys/class/thermal/thermal_zone*; do
    [ -e "$z/temp" ] || continue
    t=$(cat "$z/temp" 2>/dev/null || echo ERR)
    ty=$(cat "$z/type" 2>/dev/null || echo unknown)
    echo "THERMAL_ZONE name=$(basename "$z") type=$ty temp_mc=$t"
done
')

if [ -n "$LOG_FILE" ]; then
    mkdir -p "$(dirname "$LOG_FILE")"
    printf '%s\n' "=== Thermal Guard $(date -Iseconds) host=${HOST} max_mc=${MAX_TEMP_MC} ===" >> "$LOG_FILE"
    printf '%s\n' "$TELEM" >> "$LOG_FILE"
fi

printf '%s\n' "$TELEM"

FAIL=0
ZONE_COUNT=0
while IFS= read -r line; do
    case "$line" in
        CPUFREQ*)
            gov=$(echo "$line" | sed -n 's/.*gov=\([^ ]*\).*/\1/p')
            if [ "$gov" = "performance" ]; then
                echo "[FAIL] CPUFreq governor locked to performance: $line" >&2
                FAIL=1
            fi
            ;;
        THERMAL_ZONE*)
            ZONE_COUNT=$((ZONE_COUNT + 1))
            temp_mc=$(echo "$line" | sed -n 's/.*temp_mc=\([^ ]*\).*/\1/p')
            if ! [[ "$temp_mc" =~ ^-?[0-9]+$ ]]; then
                echo "[FAIL] Unreadable thermal zone temperature: $line" >&2
                FAIL=1
            elif [ "$temp_mc" -gt "$MAX_TEMP_MC" ]; then
                echo "[FAIL] Thermal guard exceeded ${MAX_TEMP_C}C (${MAX_TEMP_MC} mC): $line" >&2
                FAIL=1
            fi
            ;;
    esac
done <<< "$TELEM"

if [ "$ZONE_COUNT" -eq 0 ]; then
    echo "[FAIL] No thermal zones found under /sys/class/thermal" >&2
    exit 1
fi

if [ "$FAIL" -ne 0 ]; then
    exit 1
fi

echo "[PASS] Thermal guard OK: ${ZONE_COUNT} zone(s) <= ${MAX_TEMP_C}C (${MAX_TEMP_MC} mC) with non-performance governor"
