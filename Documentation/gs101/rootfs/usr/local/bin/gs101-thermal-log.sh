#!/bin/sh
# Persistent 1 Hz thermal, cooling-device, cpufreq, load, and battery logger
# for GS101 (Pixel 6 Pro / raven). Writes to /var/log/gs101-thermal.log and
# /dev/pmsg0 (ramoops pmsg) so history survives critical thermal shutdowns.
set -u

PATH=/usr/sbin:/usr/bin:/sbin:/bin
export PATH

LOG_FILE="${THERMAL_LOG_FILE:-/var/log/gs101-thermal.log}"
PMSG_DEV="${THERMAL_PMSG_DEV:-/dev/pmsg0}"
SYS_THERMAL="${THERMAL_SYS_DIR:-/sys/class/thermal}"
SYS_CPUFREQ="${CPUFREQ_SYS_DIR:-/sys/devices/system/cpu/cpufreq}"
SYS_PSY="${PSY_SYS_DIR:-/sys/class/power_supply}"
PROC_LOADAVG="${THERMAL_PROC_LOADAVG:-/proc/loadavg}"
PROC_UPTIME="${THERMAL_PROC_UPTIME:-/proc/uptime}"
MAX_BYTES="${THERMAL_LOG_MAX_BYTES:-8388608}"
INTERVAL="${THERMAL_LOG_INTERVAL:-1}"
ONE_SHOT="${THERMAL_LOG_ONESHOT:-0}"

mkdir -p "$(dirname "$LOG_FILE")"

running=1
on_term() {
	running=0
	sync 2>/dev/null || true
}
trap on_term TERM INT

read_val() {
	if [ -r "$1" ]; then
		IFS= read -r _val < "$1" 2>/dev/null || _val="err"
	else
		_val="na"
	fi
}

sample_num=0
while [ "$running" -eq 1 ]; do
	ts=$(date -Iseconds 2>/dev/null || date '+%Y-%m-%dT%H:%M:%S')
	read_val "$PROC_UPTIME"
	up=${_val%% *}
	read_val "$PROC_LOADAVG"
	load=${_val%% *}

	zones=""
	for z in "$SYS_THERMAL"/thermal_zone*; do
		[ -d "$z" ] || continue
		read_val "$z/type"
		zty=$_val
		read_val "$z/temp"
		zt=$_val
		zones="${zones} ${zty}=${zt}"
	done

	cdevs=""
	for c in "$SYS_THERMAL"/cooling_device*; do
		[ -d "$c" ] || continue
		read_val "$c/type"
		cty=$_val
		read_val "$c/cur_state"
		ccur=$_val
		read_val "$c/max_state"
		cmax=$_val
		cdevs="${cdevs} ${cty}=${ccur}/${cmax}"
	done

	freqs=""
	for p in "$SYS_CPUFREQ"/policy*; do
		[ -d "$p" ] || continue
		pname=${p##*/}
		read_val "$p/scaling_governor"
		pgov=$_val
		read_val "$p/scaling_cur_freq"
		pcur=$_val
		read_val "$p/scaling_max_freq"
		pmax=$_val
		freqs="${freqs} ${pname}=${pgov}:${pcur}/${pmax}"
	done

	bat=""
	for ps in "$SYS_PSY"/*; do
		[ -d "$ps" ] || continue
		[ -r "$ps/capacity" ] || [ -r "$ps/temp" ] || continue
		psname=${ps##*/}
		read_val "$ps/temp"
		btemp=$_val
		read_val "$ps/capacity"
		bcap=$_val
		read_val "$ps/status"
		bstat=$_val
		bat="${bat} ${psname}:${btemp}/${bcap}%/${bstat}"
	done

	line="${ts} up=${up} load=${load}${zones}${cdevs}${freqs}${bat}"

	if [ -f "$LOG_FILE" ]; then
		fsize=$(wc -c < "$LOG_FILE" 2>/dev/null || echo 0)
		if [ "$fsize" -ge "$MAX_BYTES" ]; then
			mv -f "$LOG_FILE" "${LOG_FILE}.1" 2>/dev/null || true
		fi
	fi

	printf '%s\n' "$line" >> "$LOG_FILE" 2>/dev/null || true
	if [ -w "$PMSG_DEV" ]; then
		printf 'THERMAL %s\n' "$line" > "$PMSG_DEV" 2>/dev/null || true
	fi

	sample_num=$((sample_num + 1))
	if [ $((sample_num % 10)) -eq 0 ]; then
		sync 2>/dev/null || true
	fi

	[ "$ONE_SHOT" = "1" ] && break
	sleep "$INTERVAL" &
	wait $! || true
done

sync 2>/dev/null || true
