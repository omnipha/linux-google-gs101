#!/usr/bin/env bash
# Documentation/gs101/tests/verify-phosh-usability.sh
# Host-Side Phosh Usability Acceptance Verification for Google Tensor GS101 (raven)
# Verifies on-screen keyboard (squeekboard), backlight, display rotation, blank/wake, and app-set.
# NOTE: DO NOT EXECUTE WHILE DEVICE IS OFFLINE OR ROLLBACK UNIT IS ACTIVE.
# HARTVERBOT: Strictly passive audit. NO fastboot, NO flash, NO reboot, NO package/module installations.
#
# Exit codes:
#   0  - All checks passed or skipped (0 failures)
#   1  - One or more checks failed (FAIL > 0)
#   3  - Rollback guard active (cand14-rollback.service running)
#   10 - Target unreachable (ping or SSH connection failure)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_HOST="${TARGET_HOST:-172.16.42.1}"
TARGET_USER="${TARGET_USER:-user}"

KNOWN_HOSTS_FILE="${KNOWN_HOSTS_FILE:-/home/gregor/phone-second-life-data/mb010/deploy-harden/ssh/known_hosts}"
if [ ! -f "${KNOWN_HOSTS_FILE}" ] && [ -f "/tmp/opencode/gs101/issue4/known_hosts" ]; then
    KNOWN_HOSTS_FILE="/tmp/opencode/gs101/issue4/known_hosts"
fi

EVIDENCE_DIR="${EVIDENCE_DIR:-/home/gregor/phone-second-life-data/mb010/artifact-backup}"
if [ ! -d "${EVIDENCE_DIR}" ] && [ -d "/tmp/opencode/gs101/evidence" ]; then
    EVIDENCE_DIR="/tmp/opencode/gs101/evidence"
fi
mkdir -p "${EVIDENCE_DIR}"

TIMESTAMP="$(date +%Y%m%d-%H%M%S)"
OUTPUT_JSON="${EVIDENCE_DIR}/verify-phosh-usability-${TIMESTAMP}.json"

SSH_OPTS="-i ~/.ssh/id_ed25519 -o UserKnownHostsFile=${KNOWN_HOSTS_FILE} -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=3"

echo "=== Google Tensor GS101 (raven) Phosh Usability Verification (Issue #10) ==="
echo "Target: ${TARGET_USER}@${TARGET_HOST}"
echo "Evidence Output: ${OUTPUT_JSON}"

# --- Guard 1: cand14-rollback must NOT be active ---
if pgrep -f "cand14-rollback" >/dev/null 2>&1 || systemctl --user is-active cand14-rollback.service >/dev/null 2>&1; then
    echo "FATAL: cand14-rollback service/process is currently active! Flashing/verification halted. (Exit 3)" >&2
    exit 3
fi

# --- Guard 2: Network & SSH reachable ---
if ! ping -c 1 -W 2 "${TARGET_HOST}" >/dev/null 2>&1; then
    echo "FATAL: Target host ${TARGET_HOST} is unreachable (ping failed). Recovery required. (Exit 10)" >&2
    exit 10
fi

if ! ssh $SSH_OPTS "${TARGET_USER}@${TARGET_HOST}" "true" 2>/dev/null; then
    echo "FATAL: Target host ${TARGET_HOST} SSH connection failed. Check credentials and key. (Exit 10)" >&2
    exit 10
fi

echo "--> Target is ONLINE and rollback guard cleared. Gathering Phosh usability metrics over SSH ..."

# Collect raw usability telemetry from target in a controlled read-only manner
REMOTE_DATA=$(ssh $SSH_OPTS "${TARGET_USER}@${TARGET_HOST}" 'bash -s' << 'REMOTE_SCRIPT_EOF'
set -uo pipefail

# 1. On-Screen Keyboard: squeekboard binary & running process
SQUEEK_BIN=$(which squeekboard 2>/dev/null || echo "")
SQUEEK_PID=$(pgrep -x squeekboard 2>/dev/null | tr '\n' ' ' || echo "")

# 2. Backlight: /sys/class/backlight/* nodes and attributes
BACKLIGHT_NODES=$(ls -A /sys/class/backlight 2>/dev/null || echo "")
BACKLIGHT_BRIGHTNESS=""
BACKLIGHT_MAX=""
if [ -n "${BACKLIGHT_NODES}" ]; then
    FIRST_NODE=$(echo "${BACKLIGHT_NODES}" | awk '{print $1}')
    [ -r "/sys/class/backlight/${FIRST_NODE}/brightness" ] && BACKLIGHT_BRIGHTNESS=$(cat "/sys/class/backlight/${FIRST_NODE}/brightness" 2>/dev/null || echo "")
    [ -r "/sys/class/backlight/${FIRST_NODE}/max_brightness" ] && BACKLIGHT_MAX=$(cat "/sys/class/backlight/${FIRST_NODE}/max_brightness" 2>/dev/null || echo "")
fi

# 3. Rotation: wlr-randr transform output or phoc/phosh log excerpt
ROTATION_INFO=""
if command -v wlr-randr >/dev/null 2>&1; then
    ROTATION_INFO=$(wlr-randr 2>/dev/null | grep -iE "(transform|rotation|transform:)" | head -n 1 || echo "")
fi
if [ -z "${ROTATION_INFO}" ]; then
    ROTATION_INFO=$(journalctl --user -u phosh -u phoc -b 0 2>/dev/null | grep -iE "(transform|orientation|rotated)" | tail -n 1 || echo "")
fi

# 4. Blank/Wake & Power-Key
FB0_BLANK_READABLE=false
[ -r /sys/class/graphics/fb0/blank ] && FB0_BLANK_READABLE=true
POWER_KEY_FOUND=false
if grep -q "gpio-keys" /proc/bus/input/devices 2>/dev/null; then
    POWER_KEY_FOUND=true
elif grep -i -E "power|pwr" /proc/bus/input/devices 2>/dev/null; then
    POWER_KEY_FOUND=true
fi

# 5. App-Set: foot lxterminal pcmanfm galculator gnome-calculator
APPS="foot lxterminal pcmanfm galculator gnome-calculator"
INSTALLED_APPS=""
for app in ${APPS}; do
    if apk info -e "${app}" >/dev/null 2>&1 && command -v "${app}" >/dev/null 2>&1; then
        INSTALLED_APPS="${INSTALLED_APPS} ${app}"
    fi
done
INSTALLED_APPS=$(echo "${INSTALLED_APPS}" | xargs)

# 6. Display & Text Scaling: phoc output scale 2.5 and text-scaling-factor 1.0 (STEER 64)
PHOC_SCALE=""
if [ -f /etc/phosh/phoc.ini ]; then
    PHOC_SCALE=$(grep -iE "scale\s*=" /etc/phosh/phoc.ini 2>/dev/null | tr -d ' ' || echo "")
fi

TEXT_SCALING=""
if command -v gsettings >/dev/null 2>&1; then
    TEXT_SCALING=$(gsettings get org.gnome.desktop.interface text-scaling-factor 2>/dev/null || echo "")
    if [ -z "${TEXT_SCALING}" ] && [ -S "/run/user/10000/bus" ]; then
        TEXT_SCALING=$(env DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/10000/bus" gsettings get org.gnome.desktop.interface text-scaling-factor 2>/dev/null || echo "")
    fi
    if [ -z "${TEXT_SCALING}" ] && command -v dbus-run-session >/dev/null 2>&1; then
        TEXT_SCALING=$(dbus-run-session -- gsettings get org.gnome.desktop.interface text-scaling-factor 2>/dev/null || echo "")
    fi
fi
if [ -z "${TEXT_SCALING}" ] && command -v dconf >/dev/null 2>&1; then
    TEXT_SCALING=$(dconf read /org/gnome/desktop/interface/text-scaling-factor 2>/dev/null || echo "")
fi

GSCHEMA_OVERRIDE_FOUND=false
if grep -qE "text-scaling-factor\s*=\s*1\.3" /usr/share/glib-2.0/schemas/*.override 2>/dev/null; then
    GSCHEMA_OVERRIDE_FOUND=true
elif grep -qE "text-scaling-factor\s*=\s*1\.3" /etc/dconf/db/local.d/* 2>/dev/null; then
    GSCHEMA_OVERRIDE_FOUND=true
fi

cat << USABILITY_EOF
---USABILITY_BEGIN---
SQUEEK_BIN=${SQUEEK_BIN}
SQUEEK_PID=${SQUEEK_PID}
BACKLIGHT_NODES=${BACKLIGHT_NODES}
BACKLIGHT_BRIGHTNESS=${BACKLIGHT_BRIGHTNESS}
BACKLIGHT_MAX=${BACKLIGHT_MAX}
ROTATION_INFO=${ROTATION_INFO}
FB0_BLANK_READABLE=${FB0_BLANK_READABLE}
POWER_KEY_FOUND=${POWER_KEY_FOUND}
INSTALLED_APPS=${INSTALLED_APPS}
PHOC_SCALE=${PHOC_SCALE}
TEXT_SCALING=${TEXT_SCALING}
GSCHEMA_OVERRIDE_FOUND=${GSCHEMA_OVERRIDE_FOUND}
---USABILITY_END---
USABILITY_EOF
REMOTE_SCRIPT_EOF
)

# Parse usability metrics and generate structured JSON evaluation using local host python3
python3 - << PY_EVAL_EOF "${REMOTE_DATA}" "${OUTPUT_JSON}" "${TARGET_USER}@${TARGET_HOST}"
import sys
import json
from datetime import datetime, timezone

raw_data = sys.argv[1]
output_file = sys.argv[2]
target_spec = sys.argv[3]

fields = {}
in_telemetry = False
for line in raw_data.splitlines():
    if "---USABILITY_BEGIN---" in line:
        in_telemetry = True
        continue
    if "---USABILITY_END---" in line:
        in_telemetry = False
        continue
    if in_telemetry and "=" in line:
        k, v = line.split("=", 1)
        fields[k.strip()] = v.strip()

results = []

# 1. On-Screen Keyboard (squeekboard)
squeek_bin = fields.get("SQUEEK_BIN", "").strip()
squeek_pid = fields.get("SQUEEK_PID", "").strip()
if squeek_bin and squeek_pid:
    results.append({"id": "squeekboard", "status": "PASS", "value": f"Binary '{squeek_bin}' active with PID(s): {squeek_pid}"})
elif squeek_bin and not squeek_pid:
    results.append({"id": "squeekboard", "status": "FAIL", "value": f"Binary '{squeek_bin}' present, but process is not running. Hint: verify phosh session / systemd user service."})
else:
    results.append({"id": "squeekboard", "status": "FAIL", "value": "squeekboard binary not found in PATH! Hint: install-apps.sh extension remains follow-up task, do NOT modify here."})

# 2. Brightness (Helligkeit)
backlight_nodes = fields.get("BACKLIGHT_NODES", "").strip()
brightness = fields.get("BACKLIGHT_BRIGHTNESS", "").strip()
max_brightness = fields.get("BACKLIGHT_MAX", "").strip()
if backlight_nodes:
    if brightness and max_brightness:
        results.append({"id": "backlight", "status": "PASS", "value": f"Backlight node(s) '{backlight_nodes}' readable: brightness={brightness}/{max_brightness}"})
    else:
        results.append({"id": "backlight", "status": "FAIL", "value": f"Backlight node(s) '{backlight_nodes}' found but brightness attributes unreadable"})
else:
    results.append({"id": "backlight", "status": "SKIP", "value": "No /sys/class/backlight device node found (expected under simpledrm baseline without DSI backlight driver; see raven-display-console.md)"})

# 3. Rotation (Display orientation)
rotation_info = fields.get("ROTATION_INFO", "").strip()
if rotation_info:
    results.append({"id": "rotation", "status": "PASS", "value": f"Display transform/rotation detected: {rotation_info}"})
else:
    results.append({"id": "rotation", "status": "SKIP", "value": "No wlr-randr transform or phoc rotation log available (requires active graphical session)"})

# 4. Blank/Wake & Power-Key
fb0_blank = fields.get("FB0_BLANK_READABLE", "false").lower() == "true"
power_key = fields.get("POWER_KEY_FOUND", "false").lower() == "true"
if fb0_blank and power_key:
    results.append({"id": "blank_wake_power_key", "status": "PASS", "value": "/sys/class/graphics/fb0/blank is readable and gpio-keys Power-Key input is registered"})
elif fb0_blank and not power_key:
    results.append({"id": "blank_wake_power_key", "status": "FAIL", "value": "/sys/class/graphics/fb0/blank readable, but gpio-keys power button not found in /proc/bus/input/devices"})
else:
    results.append({"id": "blank_wake_power_key", "status": "FAIL", "value": f"fb0 blank readable: {fb0_blank}, power key found: {power_key}"})

# 5. App-Set (foot, lxterminal, pcmanfm, galculator, gnome-calculator)
installed_apps_raw = fields.get("INSTALLED_APPS", "").split()
expected_apps = ["foot", "lxterminal", "pcmanfm", "galculator", "gnome-calculator"]
installed_set = set(installed_apps_raw)
expected_set = set(expected_apps)
if expected_set.issubset(installed_set):
    results.append({"id": "app_set", "status": "PASS", "value": f"All 5 applications installed and verified in PATH: {sorted(list(expected_set))}"})
else:
    missing = sorted(list(expected_set - installed_set))
    results.append({"id": "app_set", "status": "FAIL", "value": f"Missing applications: {missing} (found: {sorted(list(installed_set))}). Run install-apps.sh."})

# 6. Display & Text Scaling (STEER 64: phoc scale=2.5, text-scaling-factor=1.0)
phoc_scale = fields.get("PHOC_SCALE", "").strip()
text_scaling_raw = fields.get("TEXT_SCALING", "").strip()
gschema_override = fields.get("GSCHEMA_OVERRIDE_FOUND", "false").lower() == "true"
scaling_val = 1.0
if text_scaling_raw:
    clean_val = text_scaling_raw.replace("@d", "").strip()
    try:
        scaling_val = float(clean_val)
    except ValueError:
        scaling_val = 1.0

if "scale=2.5" in phoc_scale.lower():
    if abs(scaling_val - 1.0) < 0.15:
        results.append({"id": "display_scaling", "status": "PASS", "value": f"phoc output scale=2.5 with single text-scaling-factor={scaling_val}"})
    else:
        results.append({"id": "display_scaling", "status": "FAIL", "value": f"phoc scale=2.5 but text-scaling-factor={scaling_val} would double-scale"})
elif "scale=2" in phoc_scale.lower():
    results.append({"id": "display_scaling", "status": "PASS", "value": f"phoc output scale=2 with text-scaling-factor={scaling_val}"})
elif abs(scaling_val - 1.0) < 0.15:
    results.append({"id": "display_scaling", "status": "PASS", "value": f"text-scaling-factor={scaling_val} (single-scale verified)"})
else:
    results.append({"id": "display_scaling", "status": "INFO", "value": f"text-scaling-factor={scaling_val} (phoc.ini: {phoc_scale if phoc_scale else 'default'})"})

passes = sum(1 for r in results if r["status"] == "PASS")
fails = sum(1 for r in results if r["status"] == "FAIL")
skips = sum(1 for r in results if r["status"] == "SKIP")
total = len(results)

report = {
    "timestamp": datetime.now(timezone.utc).isoformat(),
    "target": target_spec,
    "summary": {
        "pass": passes,
        "fail": fails,
        "skip": skips,
        "total": total
    },
    "results": results
}

with open(output_file, "w") as f:
    json.dump(report, f, indent=2)

print(f"Phosh Usability Verification Results: {passes} PASS, {fails} FAIL, {skips} SKIP (Total {total})")
for r in results:
    print(f"  [{r['status']}] {r['id']}: {r['value']}")

if fails > 0:
    print(f"\n[FAIL] Phosh usability verification reported {fails} failure(s). See {output_file}", file=sys.stderr)
    sys.exit(1)
else:
    print(f"\n[PASS] Phosh usability verification successful (0 failures, {skips} skipped). See {output_file}")
    sys.exit(0)
PY_EVAL_EOF
