#!/usr/bin/env bash
# Documentation/gs101/tests/test-thermal-mitigation.sh
# Offline host verification for GS101 Issue #33:
#   1. Verifies decompiled gs101-raven.dtb thermal-zones, trips, sustainable-power,
#      polling delays, and cooling-maps (big/mid/little).
#   2. Verifies gs101-thermal-log.sh 1 Hz logger against mock sysfs/proc/pmsg0
#      including zone0/zone1 probe-order swap and cdev cur_state > 0.
#   3. Compiles and runs a C unit test validating the gs101_acpm_tmu jump/range
#      filtering state machine across normal ramps, transient spikes, 0xff/OOR,
#      and sustained critical trips.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
DTB_PATH="${DTB_PATH:-${REPO_ROOT}/arch/arm64/boot/dts/exynos/google/gs101-raven.dtb}"
LOGGER_SH="${REPO_ROOT}/Documentation/gs101/rootfs/usr/local/bin/gs101-thermal-log.sh"

TMP=$(mktemp -d /tmp/gs101-test-thermal-XXXXXX)
trap 'rm -rf "$TMP"' EXIT

echo "=== 1. DTB Thermal Configuration Check ==="
[ -f "$DTB_PATH" ] || { echo "FATAL: missing DTB $DTB_PATH" >&2; exit 1; }
command -v dtc >/dev/null 2>&1 || { echo "FATAL: dtc not found" >&2; exit 1; }
dtc -I dtb -O dts -o "$TMP/raven.dts" "$DTB_PATH" 2>/dev/null

python3 - "$TMP/raven.dts" <<'PY'
import re, sys

with open(sys.argv[1], "r", encoding="utf-8") as f:
    src = f.read()

m = re.search(r"thermal-zones\s*\{(.*?)\n\t\};", src, re.S)
assert m, "thermal-zones node not found in decompiled DTB"
tz_block = m.group(1)

for zone, expected_sust in [("big-thermal", "0x9c4"), ("mid-thermal", "0x5dc"), ("little-thermal", "0x3e8")]:
    zm = re.search(rf"{zone}\s*\{{(.*?)\n\t\t\}};?", tz_block, re.S)
    assert zm, f"{zone} missing"
    zb = zm.group(1)
    assert "polling-delay-passive = <0xfa>" in zb, f"{zone} polling-delay-passive != 250ms"
    assert "polling-delay = <0x3e8>" in zb, f"{zone} polling-delay != 1000ms"
    assert f"sustainable-power = <{expected_sust}>" in zb, f"{zone} sustainable-power != {expected_sust}"
    assert "temperature = <0xfde8>" in zb, f"{zone} 65000 mC switch-on trip missing"
    assert "temperature = <0x124f8>" in zb, f"{zone} 75000 mC control trip missing"
    assert "temperature = <0x19a28>" in zb, f"{zone} 105000 mC critical trip missing"
    assert "cooling-maps" in zb, f"{zone} cooling-maps missing"

print("[PASS] Decompiled gs101-raven.dtb thermal-zones, trips, sustainable-power, and cooling-maps verified")
PY

echo "=== 2. Persistent Thermal Logger Functional Check ==="
[ -x "$LOGGER_SH" ] || { echo "FATAL: missing executable $LOGGER_SH" >&2; exit 1; }
MOCK="$TMP/mock"
mkdir -p "$MOCK/sys/class/thermal/thermal_zone0" \
         "$MOCK/sys/class/thermal/thermal_zone1" \
         "$MOCK/sys/class/thermal/cooling_device0" \
         "$MOCK/sys/class/thermal/cooling_device1" \
         "$MOCK/sys/devices/system/cpu/cpufreq/policy0" \
         "$MOCK/sys/devices/system/cpu/cpufreq/policy6" \
         "$MOCK/sys/class/power_supply/max170xx_battery"

# Intentionally place max170xx_battery at thermal_zone0 and big-thermal at thermal_zone1
echo "max170xx_battery" > "$MOCK/sys/class/thermal/thermal_zone0/type"
echo "24000" > "$MOCK/sys/class/thermal/thermal_zone0/temp"
echo "big-thermal" > "$MOCK/sys/class/thermal/thermal_zone1/type"
echo "76000" > "$MOCK/sys/class/thermal/thermal_zone1/temp"

echo "cpufreq-cpu0" > "$MOCK/sys/class/thermal/cooling_device0/type"
echo "0" > "$MOCK/sys/class/thermal/cooling_device0/cur_state"
echo "10" > "$MOCK/sys/class/thermal/cooling_device0/max_state"
echo "cpufreq-cpu6" > "$MOCK/sys/class/thermal/cooling_device1/type"
echo "5" > "$MOCK/sys/class/thermal/cooling_device1/cur_state"
echo "16" > "$MOCK/sys/class/thermal/cooling_device1/max_state"

echo "schedutil" > "$MOCK/sys/devices/system/cpu/cpufreq/policy0/scaling_governor"
echo "1803000" > "$MOCK/sys/devices/system/cpu/cpufreq/policy0/scaling_cur_freq"
echo "1803000" > "$MOCK/sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq"
echo "schedutil" > "$MOCK/sys/devices/system/cpu/cpufreq/policy6/scaling_governor"
echo "1826000" > "$MOCK/sys/devices/system/cpu/cpufreq/policy6/scaling_cur_freq"
echo "2802000" > "$MOCK/sys/devices/system/cpu/cpufreq/policy6/scaling_max_freq"

echo "240" > "$MOCK/sys/class/power_supply/max170xx_battery/temp"
echo "31" > "$MOCK/sys/class/power_supply/max170xx_battery/capacity"
echo "Charging" > "$MOCK/sys/class/power_supply/max170xx_battery/status"

echo "0.55 0.30 0.15 2/210 1234" > "$MOCK/loadavg"
echo "142.33 800.12" > "$MOCK/uptime"
: > "$MOCK/pmsg0"

THERMAL_LOG_FILE="$MOCK/thermal.log" \
THERMAL_PMSG_DEV="$MOCK/pmsg0" \
THERMAL_SYS_DIR="$MOCK/sys/class/thermal" \
CPUFREQ_SYS_DIR="$MOCK/sys/devices/system/cpu/cpufreq" \
PSY_SYS_DIR="$MOCK/sys/class/power_supply" \
THERMAL_PROC_LOADAVG="$MOCK/loadavg" \
THERMAL_PROC_UPTIME="$MOCK/uptime" \
THERMAL_LOG_ONESHOT=1 \
    "$LOGGER_SH"

grep -q "up=142.33 load=0.55" "$MOCK/thermal.log"
grep -q "max170xx_battery=24000" "$MOCK/thermal.log"
grep -q "big-thermal=76000" "$MOCK/thermal.log"
grep -q "cpufreq-cpu6=5/16" "$MOCK/thermal.log"
grep -q "policy6=schedutil:1826000/2802000" "$MOCK/thermal.log"
grep -q "max170xx_battery:240/31%/Charging" "$MOCK/thermal.log"
grep -q "^THERMAL .*big-thermal=76000" "$MOCK/pmsg0"
echo "[PASS] gs101-thermal-log.sh verified (log + pmsg0, zone-by-type, cdev cur_state, cpufreq, battery)"

echo "=== 3. gs101_acpm_tmu Filter State-Machine Unit Test ==="
cat <<'EOF' > "$TMP/test_filter.c"
#include <assert.h>
#include <errno.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

#define MILLIDEGREE_PER_DEGREE 1000
#define MSEC_PER_SEC 1000
#define GS101_TMU_MIN_TEMP_C 0
#define GS101_TMU_MAX_TEMP_C 125
#define GS101_TMU_MAX_JUMP_RATE_MC_PER_S 30000
#define GS101_TMU_MIN_JUMP_WINDOW_MS 1000
#define GS101_TMU_MAX_JUMP_WINDOW_MS 1500
#define GS101_TMU_RECHECK_TOLERANCE_MC 10000
#define GS101_TMU_CONFIRM_POLLS 2
#define GS101_TMU_FIRST_HIGH_MC 95000

struct sensor_state {
	int64_t last_ts_ms;
	int last_temp_mc;
	int spike_count;
	bool has_last_temp;
};

static int clamp_ms(int64_t v, int64_t lo, int64_t hi)
{
	if (v < lo) return (int)lo;
	if (v > hi) return (int)hi;
	return (int)v;
}

static int validate_read(int raw_u8_temp, int *temp_mc)
{
	if (raw_u8_temp < GS101_TMU_MIN_TEMP_C || raw_u8_temp > GS101_TMU_MAX_TEMP_C)
		return -EAGAIN;
	*temp_mc = raw_u8_temp * MILLIDEGREE_PER_DEGREE;
	return 0;
}

static int step_filter(struct sensor_state *s, int64_t now_ms, int read1_c,
		       int read2_c, int *out_mc)
{
	int temp_mc = 0, recheck_mc = 0, ret;
	int64_t dt_ms, window_ms, allowed_jump_mc;

	ret = validate_read(read1_c, &temp_mc);
	if (ret)
		return ret;

	if (!s->has_last_temp) {
		if (temp_mc >= GS101_TMU_FIRST_HIGH_MC) {
			ret = validate_read(read2_c, &recheck_mc);
			if (ret || abs(recheck_mc - temp_mc) > GS101_TMU_RECHECK_TOLERANCE_MC)
				return -EAGAIN;
			s->spike_count++;
			if (s->spike_count < GS101_TMU_CONFIRM_POLLS)
				return -EAGAIN;
			temp_mc = recheck_mc;
		}
		s->last_temp_mc = temp_mc;
		s->last_ts_ms = now_ms;
		s->has_last_temp = true;
		s->spike_count = 0;
		*out_mc = temp_mc;
		return 0;
	}

	dt_ms = now_ms - s->last_ts_ms;
	window_ms = clamp_ms(dt_ms, GS101_TMU_MIN_JUMP_WINDOW_MS, GS101_TMU_MAX_JUMP_WINDOW_MS);
	allowed_jump_mc = (window_ms * GS101_TMU_MAX_JUMP_RATE_MC_PER_S) / MSEC_PER_SEC;

	if (abs(temp_mc - s->last_temp_mc) <= allowed_jump_mc) {
		s->last_temp_mc = temp_mc;
		s->last_ts_ms = now_ms;
		s->spike_count = 0;
		*out_mc = temp_mc;
		return 0;
	}

	ret = validate_read(read2_c, &recheck_mc);
	if (!ret && abs(recheck_mc - s->last_temp_mc) <= allowed_jump_mc) {
		s->last_temp_mc = recheck_mc;
		s->last_ts_ms = now_ms + 5;
		s->spike_count = 0;
		*out_mc = recheck_mc;
		return 0;
	}

	if (!ret && abs(recheck_mc - temp_mc) <= GS101_TMU_RECHECK_TOLERANCE_MC) {
		s->spike_count++;
		if (s->spike_count >= GS101_TMU_CONFIRM_POLLS) {
			s->last_temp_mc = recheck_mc;
			s->last_ts_ms = now_ms + 5;
			s->spike_count = 0;
			*out_mc = recheck_mc;
			return 0;
		}
		return -EAGAIN;
	}

	return -EAGAIN;
}

int main(void)
{
	struct sensor_state s = {0};
	int out = 0;

	/* 1. Out-of-range sentinel (0xff = 255 C) rejected */
	assert(step_filter(&s, 1000, 255, 255, &out) == -EAGAIN);
	assert(!s.has_last_temp);

	/* 2. Normal boot reading 58 C accepted */
	assert(step_filter(&s, 1250, 58, 58, &out) == 0 && out == 58000);

	/* 3. Single-sample critical spike 106 C with normal 59 C recheck rejected */
	assert(step_filter(&s, 2250, 106, 59, &out) == 0 && out == 59000);

	/* 4. Two-read transient spike 106/106 at t=3250 held (-EAGAIN), recovers at t=3500 */
	assert(step_filter(&s, 3250, 106, 106, &out) == -EAGAIN);
	assert(step_filter(&s, 3500, 60, 60, &out) == 0 && out == 60000);
	assert(s.spike_count == 0);

	/* 5. Real gradual thermal rise 60 -> 80 -> 95 -> 105 C passes immediately */
	assert(step_filter(&s, 4500, 80, 80, &out) == 0 && out == 80000);
	assert(step_filter(&s, 5500, 95, 95, &out) == 0 && out == 95000);
	assert(step_filter(&s, 6500, 105, 105, &out) == 0 && out == 105000);

	/* 6. Real sustained step jump 55 -> 106 C across CONFIRM_POLLS still triggers critical */
	s = (struct sensor_state){0};
	assert(step_filter(&s, 1000, 55, 55, &out) == 0 && out == 55000);
	assert(step_filter(&s, 2000, 106, 106, &out) == -EAGAIN);
	assert(step_filter(&s, 2250, 106, 106, &out) == 0 && out == 106000);

	/* 7. Initial boot high spike requires confirmation */
	s = (struct sensor_state){0};
	assert(step_filter(&s, 1000, 106, 55, &out) == -EAGAIN);
	assert(step_filter(&s, 1250, 106, 106, &out) == -EAGAIN);
	assert(step_filter(&s, 1500, 106, 106, &out) == 0 && out == 106000);

	printf("[PASS] gs101_acpm_tmu filter unit test passed (7/7 scenarios)\n");
	return 0;
}
EOF
cc -Wall -Wextra -Werror -O2 "$TMP/test_filter.c" -o "$TMP/test_filter"
"$TMP/test_filter"
