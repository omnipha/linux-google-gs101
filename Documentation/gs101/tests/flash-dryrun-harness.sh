#!/usr/bin/env bash
# flash-dryrun-harness.sh - Host-Side Offline Dry-Run Test Harness for Google Tensor GS101 Flash Scripts
# Verifies safety guards, SHA integrity gates, and exact hardware flashing sequences
# strictly offline using isolated PATH shims without real device communication or flash access.
# NOTE: Uses sandbox directory exclusively. ZERO writes to /tmp/opencode/gs101/evidence/.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
MB010_ROOT="/home/gregor/phone-second-life-data/mb010"

# Target scripts under test
FLASH_CAND22_SCRIPT="${REPO_ROOT}/Documentation/gs101/evidence/issue8-wireless/flash-cand22.sh"
FLASH_CAND23_SCRIPT="${REPO_ROOT}/Documentation/gs101/evidence/issue8-wireless/flash-cand23.sh"
FLASH_CAND24_SCRIPT="${REPO_ROOT}/Documentation/gs101/tests/flash-cand24.sh"
FLASH_CAND25_SCRIPT="${REPO_ROOT}/Documentation/gs101/tests/flash-cand25.sh"
FLASH_CAND25_BISECT_SCRIPT="${REPO_ROOT}/Documentation/gs101/tests/flash-cand25-bisect.sh"
FLASH_RECOVERY_CAND22_23_SCRIPT="${REPO_ROOT}/Documentation/gs101/tests/flash-recovery-cand22-cand23.sh"
VERIFY_GPU_SCRIPT="${REPO_ROOT}/Documentation/gs101/tests/verify-gpu.sh"
ROLLBACK_SCRIPT="${MB010_ROOT}/flash-scripts/cand14-rollback.sh"
REARM_SCRIPT="${MB010_ROOT}/flash-scripts/rearm-cand14-after-cap.sh"
if [ ! -f "${REARM_SCRIPT}" ] && [ -f "/tmp/opencode/gs101/rearm-cand14-after-cap.sh" ]; then
    REARM_SCRIPT="/tmp/opencode/gs101/rearm-cand14-after-cap.sh"
fi
INSTALL_GPU_SCRIPT="${REPO_ROOT}/Documentation/gs101/tests/install-gpu.sh"
INSTALL_WLAN_SCRIPT="${REPO_ROOT}/Documentation/gs101/tests/install-wlan.sh"
INSTALL_APPS_SCRIPT="${REPO_ROOT}/Documentation/gs101/tests/install-apps.sh"
PURGE_S6SY_SCRIPT="${REPO_ROOT}/Documentation/gs101/tests/purge-s6sy761.sh"
REMOVE_S6SY_SCRIPT="${REPO_ROOT}/Documentation/gs101/tests/remove-s6sy-from-rootfs.sh"
VERIFY_RECOVERY_SCRIPT="${REPO_ROOT}/Documentation/gs101/tests/verify-recovery.sh"
VERIFY_PHOSH_SCRIPT="${REPO_ROOT}/Documentation/gs101/tests/verify-phosh-usability.sh"

TS="$(date +%Y%m%d-%H%M%S)"
SANDBOX_DIR="/tmp/opencode/gs101/dryrun-${TS}"
SHIM_DIR="${SANDBOX_DIR}/shims"
HARNESS_LOG="${SANDBOX_DIR}/harness.log"

mkdir -p "${SHIM_DIR}"
exec > >(tee -a "${HARNESS_LOG}") 2>&1

echo "=== Google Tensor GS101 Flash-Day Offline Dry-Run Harness ==="
echo "Timestamp:    $(date -Iseconds)"
echo "Sandbox:      ${SANDBOX_DIR}"
echo "Scripts:      flash-cand22.sh, flash-cand23.sh, flash-cand24.sh, flash-cand25.sh, flash-cand25-bisect.sh, flash-recovery-cand22-cand23.sh, verify-gpu.sh, cand14-rollback.sh, rearm-cand14-after-cap.sh, install-gpu.sh, install-wlan.sh, install-apps.sh, purge-s6sy761.sh, remove-s6sy-from-rootfs.sh, verify-recovery.sh, verify-phosh-usability.sh"

# ---------------------------------------------------------------------------
# Setup PATH Shims
# ---------------------------------------------------------------------------
FASTBOOT_LOG="${SANDBOX_DIR}/fastboot.log"
SSH_LOG="${SANDBOX_DIR}/ssh.log"
SYSTEMCTL_LOG="${SANDBOX_DIR}/systemctl.log"
SLEEP_LOG="${SANDBOX_DIR}/sleep.log"
PING_LOG="${SANDBOX_DIR}/ping.log"
SYSTEMD_RUN_LOG="${SANDBOX_DIR}/systemd-run.log"
PGREP_LOG="${SANDBOX_DIR}/pgrep.log"
RSYNC_LOG="${SANDBOX_DIR}/rsync.log"
SCP_LOG="${SANDBOX_DIR}/scp.log"
DEPMOD_LOG="${SANDBOX_DIR}/depmod.log"

touch "${FASTBOOT_LOG}" "${SSH_LOG}" "${SYSTEMCTL_LOG}" "${SLEEP_LOG}" "${PING_LOG}" "${SYSTEMD_RUN_LOG}" "${PGREP_LOG}" "${RSYNC_LOG}" "${SCP_LOG}" "${DEPMOD_LOG}"

# 1. fastboot shim
cat << 'EOF' > "${SHIM_DIR}/fastboot"
#!/usr/bin/env bash
echo "fastboot $*" >> "${FASTBOOT_LOG}"
case "${1:-}" in
    devices)
        echo -e "FASTBOOT_SIM_DEVICE_001\tfastboot"
        exit 0
        ;;
    set_active)
        exit 0
        ;;
    flash)
        exit 0
        ;;
    reboot)
        exit 0
        ;;
    *)
        exit 0
        ;;
esac
EOF
chmod +x "${SHIM_DIR}/fastboot"

# 2. systemctl shim
cat << 'EOF' > "${SHIM_DIR}/systemctl"
#!/usr/bin/env bash
echo "systemctl $*" >> "${SYSTEMCTL_LOG}"
if [ "${1:-}" = "--user" ] && [ "${2:-}" = "is-active" ] && [ "${3:-}" = "cand14-rollback.service" ]; then
    if [ "${SHIM_ROLLBACK_STATE:-inactive}" = "active" ] || [ -f "${SANDBOX_DIR}/shim_unit_running" ]; then
        echo "active"
        exit 0
    else
        echo "inactive"
        exit 3
    fi
fi
if [ "${1:-}" = "--user" ] && [ "${2:-}" = "status" ] && [ "${3:-}" = "cand14-rollback.service" ]; then
    echo "● cand14-rollback.service - gs101 rollback boot_a=cand14 wait-for-fastboot (shim)"
    echo "     Loaded: loaded"
    echo "     Active: active (running)"
    exit 0
fi
exit 0
EOF
chmod +x "${SHIM_DIR}/systemctl"

# 3. systemd-run shim
cat << 'EOF' > "${SHIM_DIR}/systemd-run"
#!/usr/bin/env bash
echo "systemd-run $*" >> "${SYSTEMD_RUN_LOG}"
echo "Running as unit: cand14-rollback.service"
touch "${SANDBOX_DIR}/shim_unit_running"
touch "${SANDBOX_DIR}/systemd-run-executed.marker"
exit 0
EOF
chmod +x "${SHIM_DIR}/systemd-run"

# 4. pgrep shim
cat << 'EOF' > "${SHIM_DIR}/pgrep"
#!/usr/bin/env bash
echo "pgrep $*" >> "${PGREP_LOG}"
if [ "${SHIM_PGREP_STATE:-empty}" = "active" ] || [ -f "${SANDBOX_DIR}/shim_unit_running" ]; then
    for arg in "$@"; do
        if [[ "$arg" =~ cand14-rollback ]]; then
            echo "1432080"
            exit 0
        fi
    done
fi
exit 1
EOF
chmod +x "${SHIM_DIR}/pgrep"

# 5. ssh shim
cat << 'EOF' > "${SHIM_DIR}/ssh"
#!/usr/bin/env bash
echo "ssh $*" >> "${SSH_LOG}"

if [ "${SHIM_SSH_STATE:-up}" = "down" ]; then
    exit 255
fi

for arg in "$@"; do
    if [ "$arg" = "echo ONLINE" ] || [ "$arg" = "true" ]; then
        echo "ONLINE"
        exit 0
    fi
    if [ "${SHIM_APK_ONLINE:-ok}" = "fail" ] && [[ "$arg" =~ "apk update" ]]; then
        exit 1
    fi
done

# Check if bash -s was passed with stdin heredoc
IS_BASH_S=0
for arg in "$@"; do
    if [ "$arg" = "bash -s" ]; then
        IS_BASH_S=1
        break
    fi
done

if [ "$IS_BASH_S" -eq 1 ]; then
    STDIN_DATA=$(cat)
    if [[ "$STDIN_DATA" =~ "---TELEMETRY_BEGIN---" ]]; then
        cat << 'TELEMETRY_MOCK'
---TELEMETRY_BEGIN---
KVER=7.3.0-rc6-gs101
FB0_EXISTS=true
RENDER128_EXISTS=true
TOUCH_EV_EXISTS=true
TOUCH_DEV_NAME=sec_touchscreen
IRQ_SEC_TS_FOUND=true
IRQ_DELTA=15
GRIM_SIZE=1500
DEF_ROUTE=default via 172.16.42.2 dev usb0
DNS_FOUND=true
BACKLIGHT_ENTRIES=
CMDLINE=console=tty0 fbcon=font:TER16x32
CONSOLES=tty0 -WU
EGL_INFO=OpenGL ES renderer string: Mali-G78
INSTALLED_APPS=foot lxterminal pcmanfm galculator gnome-calculator
LSMOD_STATUS=panfrost gpu_sched bcmdhd cfg80211 rfkill pci_exynos bluetooth hci_uart
DMESG_GPU=panfrost 1c500000.gpu: mali-g78 id 0x9002 major 0x0 minor 0x0 status 0x0
---TELEMETRY_END---
TELEMETRY_MOCK
        exit 0
    elif [[ "$STDIN_DATA" =~ "---USABILITY_BEGIN---" ]]; then
        cat << 'USABILITY_MOCK'
---USABILITY_BEGIN---
SQUEEK_BIN=/usr/bin/squeekboard
SQUEEK_PID=2345
BACKLIGHT_NODES=
BACKLIGHT_BRIGHTNESS=
BACKLIGHT_MAX=
ROTATION_INFO=Transform: normal
FB0_BLANK_READABLE=true
POWER_KEY_FOUND=true
INSTALLED_APPS=foot lxterminal pcmanfm galculator gnome-calculator
TEXT_SCALING=1.3
GSCHEMA_OVERRIDE_FOUND=true
---USABILITY_END---
USABILITY_MOCK
        exit 0
    fi
    exit 0
fi

exit 0
EOF
chmod +x "${SHIM_DIR}/ssh"

# 6. sleep shim (instant return to avoid wait cycles)
cat << 'EOF' > "${SHIM_DIR}/sleep"
#!/usr/bin/env bash
echo "sleep $*" >> "${SLEEP_LOG}"
exit 0
EOF
chmod +x "${SHIM_DIR}/sleep"

# 7. timeout shim (executes subcommand directly)
cat << 'EOF' > "${SHIM_DIR}/timeout"
#!/usr/bin/env bash
shift
exec "$@"
EOF
chmod +x "${SHIM_DIR}/timeout"

# 8. ping shim
cat << 'EOF' > "${SHIM_DIR}/ping"
#!/usr/bin/env bash
echo "ping $*" >> "${PING_LOG}"
if [ "${SHIM_PING_STATE:-up}" = "down" ]; then
    exit 1
fi
exit 0
EOF
chmod +x "${SHIM_DIR}/ping"

# 9. rsync shim
cat << 'EOF' > "${SHIM_DIR}/rsync"
#!/usr/bin/env bash
echo "rsync $*" >> "${RSYNC_LOG}"
exit 0
EOF
chmod +x "${SHIM_DIR}/rsync"

# 10. scp shim
cat << 'EOF' > "${SHIM_DIR}/scp"
#!/usr/bin/env bash
echo "scp $*" >> "${SCP_LOG}"
exit 0
EOF
chmod +x "${SHIM_DIR}/scp"

# 11. sudo shim
cat << 'EOF' > "${SHIM_DIR}/sudo"
#!/usr/bin/env bash
exec "$@"
EOF
chmod +x "${SHIM_DIR}/sudo"

# 12. depmod shim
cat << 'EOF' > "${SHIM_DIR}/depmod"
#!/usr/bin/env bash
echo "depmod $*" >> "${DEPMOD_LOG}"
for ((i=1; i<=$#; i++)); do
    if [ "${!i}" = "-b" ]; then
        next=$((i+1))
        TARGET_ROOT="${!next}"
        for f in "${TARGET_ROOT}"/lib/modules/*/modules.alias "${TARGET_ROOT}"/usr/lib/modules/*/modules.alias; do
            if [ -f "$f" ]; then
                sed -i '/s6sy761/d' "$f" 2>/dev/null || true
            fi
        done
        for f in "${TARGET_ROOT}"/lib/modules/*/modules.dep "${TARGET_ROOT}"/usr/lib/modules/*/modules.dep; do
            if [ -f "$f" ]; then
                sed -i '/s6sy761/d' "$f" 2>/dev/null || true
            fi
        done
    fi
done
exit 0
EOF
chmod +x "${SHIM_DIR}/depmod"

# Prepend shims to PATH
export PATH="${SHIM_DIR}:${PATH}"
export FASTBOOT_LOG SSH_LOG SYSTEMCTL_LOG SLEEP_LOG PING_LOG SYSTEMD_RUN_LOG PGREP_LOG RSYNC_LOG SCP_LOG DEPMOD_LOG SANDBOX_DIR

TESTS_PASSED=0
TESTS_FAILED=0

record_result() {
    local test_name="$1"
    local status="$2"
    local detail="$3"
    if [ "$status" = "PASS" ]; then
        echo "[PASS] ${test_name}: ${detail}"
        TESTS_PASSED=$((TESTS_PASSED + 1))
    else
        echo "[FAIL] ${test_name}: ${detail}" >&2
        TESTS_FAILED=$((TESTS_FAILED + 1))
    fi
}

# ---------------------------------------------------------------------------
# Test Suite A: Active Rollback Unit Guard (SHIM_ROLLBACK_STATE=active)
# ---------------------------------------------------------------------------
echo ""
echo "=== Test Suite A: Rollback Active Guard Enforcement ==="

export SHIM_ROLLBACK_STATE="active"
export SHIM_SSH_STATE="up"
export SHIM_PING_STATE="up"

# Run flash-cand22.sh with active guard
DIR_A22="${SANDBOX_DIR}/test_a22"
mkdir -p "${DIR_A22}"
> "${FASTBOOT_LOG}"

RC_A22=0
EVIDENCE_DIR="${DIR_A22}" RESULT_DIR="${DIR_A22}" "${FLASH_CAND22_SCRIPT}" > "${DIR_A22}/stdout.log" 2>&1 || RC_A22=$?

if [ "$RC_A22" -eq 3 ] && grep -q '"flash_rc": 3' "${DIR_A22}"/flash-cand22-*.json && [ ! -s "${FASTBOOT_LOG}" ]; then
    record_result "Test A1 (cand22 active guard)" "PASS" "Exited 3, error JSON recorded, 0 fastboot calls"
else
    record_result "Test A1 (cand22 active guard)" "FAIL" "RC=${RC_A22}, fastboot calls=$(wc -l < "${FASTBOOT_LOG}")"
fi

# Run flash-cand23.sh with active guard
DIR_A23="${SANDBOX_DIR}/test_a23"
mkdir -p "${DIR_A23}"
> "${FASTBOOT_LOG}"

RC_A23=0
EVIDENCE_DIR="${DIR_A23}" RESULT_DIR="${DIR_A23}" "${FLASH_CAND23_SCRIPT}" > "${DIR_A23}/stdout.log" 2>&1 || RC_A23=$?

if [ "$RC_A23" -eq 3 ] && grep -q '"flash_rc": 3' "${DIR_A23}"/flash-cand23-*.json && [ ! -s "${FASTBOOT_LOG}" ]; then
    record_result "Test A2 (cand23 active guard)" "PASS" "Exited 3, error JSON recorded, 0 fastboot calls"
else
    record_result "Test A2 (cand23 active guard)" "FAIL" "RC=${RC_A23}, fastboot calls=$(wc -l < "${FASTBOOT_LOG}")"
fi

# Run flash-cand24.sh with active guard
DIR_A24="${SANDBOX_DIR}/test_a24"
mkdir -p "${DIR_A24}"
> "${FASTBOOT_LOG}"

RC_A24=0
EVIDENCE_DIR="${DIR_A24}" RESULT_DIR="${DIR_A24}" "${FLASH_CAND24_SCRIPT}" > "${DIR_A24}/stdout.log" 2>&1 || RC_A24=$?

if [ "$RC_A24" -eq 3 ] && grep -q '"flash_rc": 3' "${DIR_A24}"/flash-cand24-*.json && [ ! -s "${FASTBOOT_LOG}" ]; then
    record_result "Test A3 (cand24 active guard)" "PASS" "Exited 3, error JSON recorded, 0 fastboot calls"
else
    record_result "Test A3 (cand24 active guard)" "FAIL" "RC=${RC_A24}, fastboot calls=$(wc -l < "${FASTBOOT_LOG}")"
fi

# Run flash-cand25.sh with active guard
DIR_A25="${SANDBOX_DIR}/test_a25"
mkdir -p "${DIR_A25}"
> "${FASTBOOT_LOG}"

RC_A25=0
EVIDENCE_DIR="${DIR_A25}" RESULT_DIR="${DIR_A25}" "${FLASH_CAND25_SCRIPT}" > "${DIR_A25}/stdout.log" 2>&1 || RC_A25=$?

if [ "$RC_A25" -eq 3 ] && grep -q '"flash_rc": 3' "${DIR_A25}"/flash-cand25-*.json && [ ! -s "${FASTBOOT_LOG}" ]; then
    record_result "Test A4 (cand25 active guard)" "PASS" "Exited 3, error JSON recorded, 0 fastboot calls"
else
    record_result "Test A4 (cand25 active guard)" "FAIL" "RC=${RC_A25}, fastboot calls=$(wc -l < "${FASTBOOT_LOG}")"
fi

# Run flash-cand25-bisect.sh with active guard
DIR_A25B="${SANDBOX_DIR}/test_a25b"
mkdir -p "${DIR_A25B}"
> "${FASTBOOT_LOG}"

RC_A25B=0
EVIDENCE_DIR="${DIR_A25B}" RESULT_DIR="${DIR_A25B}" "${FLASH_CAND25_BISECT_SCRIPT}" > "${DIR_A25B}/stdout.log" 2>&1 || RC_A25B=$?

if [ "$RC_A25B" -eq 3 ] && grep -q '"flash_rc": 3' "${DIR_A25B}"/flash-cand25-bisect-*.json && [ ! -s "${FASTBOOT_LOG}" ]; then
    record_result "Test A5 (cand25-bisect active guard)" "PASS" "Exited 3, error JSON recorded, 0 fastboot calls"
else
    record_result "Test A5 (cand25-bisect active guard)" "FAIL" "RC=${RC_A25B}, fastboot calls=$(wc -l < "${FASTBOOT_LOG}")"
fi

# Run flash-recovery-cand22-cand23.sh with active guard
DIR_A22_23="${SANDBOX_DIR}/test_a22_23"
mkdir -p "${DIR_A22_23}"
> "${FASTBOOT_LOG}"

RC_A22_23=0
EVIDENCE_DIR="${DIR_A22_23}" RESULT_DIR="${DIR_A22_23}" "${FLASH_RECOVERY_CAND22_23_SCRIPT}" > "${DIR_A22_23}/stdout.log" 2>&1 || RC_A22_23=$?

if [ "$RC_A22_23" -eq 3 ] && grep -q '"flash_rc": 3' "${DIR_A22_23}"/flash-recovery-cand22-cand23-*.json && [ ! -s "${FASTBOOT_LOG}" ]; then
    record_result "Test A6 (cand22-23 recovery active guard)" "PASS" "Exited 3, error JSON recorded, 0 fastboot calls"
else
    record_result "Test A6 (cand22-23 recovery active guard)" "FAIL" "RC=${RC_A22_23}, fastboot calls=$(wc -l < "${FASTBOOT_LOG}")"
fi

# ---------------------------------------------------------------------------
# Test Suite B: Inactive Rollback Happy-Path Hardware Flashing Sequence
# ---------------------------------------------------------------------------
echo ""
echo "=== Test Suite B: Inactive Rollback Happy-Path Command Sequence ==="

export SHIM_ROLLBACK_STATE="inactive"

# Run flash-cand22.sh happy-path
DIR_B22="${SANDBOX_DIR}/test_b22"
mkdir -p "${DIR_B22}"
> "${FASTBOOT_LOG}"

RC_B22=0
EVIDENCE_DIR="${DIR_B22}" RESULT_DIR="${DIR_B22}" "${FLASH_CAND22_SCRIPT}" > "${DIR_B22}/stdout.log" 2>&1 || RC_B22=$?

EXPECT_B22=$(cat << 'EOF'
fastboot devices
fastboot set_active a
fastboot flash boot_a /home/gregor/phone-second-life-data/mb010/cand-images/cand22-boot.img
fastboot reboot
EOF
)
ACTUAL_B22=$(cat "${FASTBOOT_LOG}")

if [ "$RC_B22" -eq 0 ] && [ "$ACTUAL_B22" = "$EXPECT_B22" ] && grep -q '"flash_rc": 0' "${DIR_B22}"/flash-cand22-*.json; then
    record_result "Test B1 (cand22 happy-path)" "PASS" "Exited 0, exact sequence: set_active a -> flash boot_a -> reboot"
else
    record_result "Test B1 (cand22 happy-path)" "FAIL" "RC=${RC_B22}, sequence mismatch"
fi

# Run flash-cand23.sh happy-path
DIR_B23="${SANDBOX_DIR}/test_b23"
mkdir -p "${DIR_B23}"
> "${FASTBOOT_LOG}"

RC_B23=0
EVIDENCE_DIR="${DIR_B23}" RESULT_DIR="${DIR_B23}" "${FLASH_CAND23_SCRIPT}" > "${DIR_B23}/stdout.log" 2>&1 || RC_B23=$?

EXPECT_B23=$(cat << 'EOF'
fastboot devices
fastboot set_active a
fastboot flash boot_a /home/gregor/phone-second-life-data/mb010/cand-images/cand22-boot.img
fastboot flash vendor_boot_a /home/gregor/phone-second-life-data/mb010/cand-images/cand23-vendor_boot.img
fastboot reboot
EOF
)
ACTUAL_B23=$(cat "${FASTBOOT_LOG}")

if [ "$RC_B23" -eq 0 ] && [ "$ACTUAL_B23" = "$EXPECT_B23" ] && grep -q '"flash_rc": 0' "${DIR_B23}"/flash-cand23-*.json; then
    record_result "Test B2 (cand23 happy-path)" "PASS" "Exited 0, exact sequence: set_active a -> flash boot_a -> flash vendor_boot_a -> reboot"
else
    record_result "Test B2 (cand23 happy-path)" "FAIL" "RC=${RC_B23}, sequence mismatch"
fi

# Run flash-cand24.sh happy-path
DIR_B24="${SANDBOX_DIR}/test_b24"
mkdir -p "${DIR_B24}"
> "${FASTBOOT_LOG}"
export SHIM_SSH_STATE="up"

RC_B24=0
EVIDENCE_DIR="${DIR_B24}" RESULT_DIR="${DIR_B24}" "${FLASH_CAND24_SCRIPT}" > "${DIR_B24}/stdout.log" 2>&1 || RC_B24=$?

EXPECT_B24=$(cat << 'EOF'
fastboot devices
fastboot set_active a
fastboot flash boot_a /home/gregor/phone-second-life-data/mb010/cand-images/cand24-boot.img
fastboot flash vendor_boot_a /home/gregor/phone-second-life-data/mb010/cand-images/cand24-vendor_boot.img
fastboot reboot
EOF
)
ACTUAL_B24=$(cat "${FASTBOOT_LOG}")

if [ "$RC_B24" -eq 0 ] && [ "$ACTUAL_B24" = "$EXPECT_B24" ] && grep -q '"status": "flashed_rebooted_ssh_verified"' "${DIR_B24}"/flash-cand24-*.json; then
    record_result "Test B3 (cand24 happy-path)" "PASS" "Exited 0, exact sequence: set_active a -> flash boot_a -> flash vendor_boot_a -> reboot -> ssh verified"
else
    record_result "Test B3 (cand24 happy-path)" "FAIL" "RC=${RC_B24}, sequence mismatch"
fi

# Run flash-cand24.sh check-only mode
DIR_B24_CHK="${SANDBOX_DIR}/test_b24_check"
mkdir -p "${DIR_B24_CHK}"
> "${FASTBOOT_LOG}"

RC_B24_CHK=0
EVIDENCE_DIR="${DIR_B24_CHK}" RESULT_DIR="${DIR_B24_CHK}" "${FLASH_CAND24_SCRIPT}" --check > "${DIR_B24_CHK}/stdout.log" 2>&1 || RC_B24_CHK=$?

if [ "$RC_B24_CHK" -eq 0 ] && [ ! -s "${FASTBOOT_LOG}" ] && grep -q '"mode": "check_only"' "${DIR_B24_CHK}"/flash-cand24-*.json; then
    record_result "Test B4 (cand24 check-only mode)" "PASS" "Exited 0, check_only JSON recorded, zero fastboot calls"
else
    record_result "Test B4 (cand24 check-only mode)" "FAIL" "RC=${RC_B24_CHK}, fastboot calls=$(wc -l < "${FASTBOOT_LOG}")"
fi

# Run flash-cand25-bisect.sh check-only mode
DIR_B25B_CHK="${SANDBOX_DIR}/test_b25b_check"
mkdir -p "${DIR_B25B_CHK}"
> "${FASTBOOT_LOG}"

RC_B25B_CHK=0
EVIDENCE_DIR="${DIR_B25B_CHK}" RESULT_DIR="${DIR_B25B_CHK}" "${FLASH_CAND25_BISECT_SCRIPT}" --check > "${DIR_B25B_CHK}/stdout.log" 2>&1 || RC_B25B_CHK=$?

if [ "$RC_B25B_CHK" -eq 0 ] && [ ! -s "${FASTBOOT_LOG}" ] && grep -q '"mode": "check_only"' "${DIR_B25B_CHK}"/flash-cand25-bisect-*.json; then
    record_result "Test B5 (cand25-bisect check-only mode)" "PASS" "Exited 0, check_only JSON recorded, zero fastboot calls"
else
    record_result "Test B5 (cand25-bisect check-only mode)" "FAIL" "RC=${RC_B25B_CHK}, fastboot calls=$(wc -l < "${FASTBOOT_LOG}")"
fi

# Run flash-recovery-cand22-cand23.sh check-only mode
DIR_B22_23_CHK="${SANDBOX_DIR}/test_b22_23_check"
mkdir -p "${DIR_B22_23_CHK}"
> "${FASTBOOT_LOG}"

RC_B22_23_CHK=0
EVIDENCE_DIR="${DIR_B22_23_CHK}" RESULT_DIR="${DIR_B22_23_CHK}" "${FLASH_RECOVERY_CAND22_23_SCRIPT}" --check > "${DIR_B22_23_CHK}/stdout.log" 2>&1 || RC_B22_23_CHK=$?

if [ "$RC_B22_23_CHK" -eq 0 ] && [ ! -s "${FASTBOOT_LOG}" ] && grep -q '"mode": "check_only"' "${DIR_B22_23_CHK}"/flash-recovery-cand22-cand23-*.json; then
    record_result "Test B6 (cand22-23 recovery check-only mode)" "PASS" "Exited 0, check_only JSON recorded, zero fastboot calls"
else
    record_result "Test B6 (cand22-23 recovery check-only mode)" "FAIL" "RC=${RC_B22_23_CHK}, fastboot calls=$(wc -l < "${FASTBOOT_LOG}")"
fi

# ---------------------------------------------------------------------------
# Test Suite C: Cryptographic SHA Mismatch Abort Guard
# ---------------------------------------------------------------------------
echo ""
echo "=== Test Suite C: Negative SHA Mismatch Abort Guard ==="

DIR_C="${SANDBOX_DIR}/test_c"
mkdir -p "${DIR_C}"
CORRUPT_BOOT="${DIR_C}/corrupted-cand22-boot.img"
echo "CORRUPTED DATA PAYLOAD" > "${CORRUPT_BOOT}"

> "${FASTBOOT_LOG}"
RC_C22=0
BOOT_IMG="${CORRUPT_BOOT}" EVIDENCE_DIR="${DIR_C}" RESULT_DIR="${DIR_C}" "${FLASH_CAND22_SCRIPT}" > "${DIR_C}/cand22_stdout.log" 2>&1 || RC_C22=$?

if [ "$RC_C22" -eq 1 ] && grep -q '"flash_rc": 1' "${DIR_C}"/flash-cand22-*.json && ! grep -q "flash" "${FASTBOOT_LOG}"; then
    record_result "Test C1 (cand22 corrupt boot SHA mismatch)" "PASS" "Exited 1, error recorded, zero flash executions"
else
    record_result "Test C1 (cand22 corrupt boot SHA mismatch)" "FAIL" "RC=${RC_C22}"
fi

> "${FASTBOOT_LOG}"
RC_C23=0
BOOT_IMG="${CORRUPT_BOOT}" EVIDENCE_DIR="${DIR_C}" RESULT_DIR="${DIR_C}" "${FLASH_CAND23_SCRIPT}" > "${DIR_C}/cand23_stdout.log" 2>&1 || RC_C23=$?

if [ "$RC_C23" -eq 1 ] && grep -q '"flash_rc": 1' "${DIR_C}"/flash-cand23-*.json && ! grep -q "flash" "${FASTBOOT_LOG}"; then
    record_result "Test C2 (cand23 corrupt boot SHA mismatch)" "PASS" "Exited 1, error recorded, zero flash executions"
else
    record_result "Test C2 (cand23 corrupt boot SHA mismatch)" "FAIL" "RC=${RC_C23}"
fi

> "${FASTBOOT_LOG}"
RC_C24=0
BOOT_IMG="${CORRUPT_BOOT}" EVIDENCE_DIR="${DIR_C}" RESULT_DIR="${DIR_C}" "${FLASH_CAND24_SCRIPT}" > "${DIR_C}/cand24_stdout.log" 2>&1 || RC_C24=$?

if [ "$RC_C24" -eq 1 ] && grep -q '"flash_rc": 1' "${DIR_C}"/flash-cand24-*.json && ! grep -q "flash" "${FASTBOOT_LOG}"; then
    record_result "Test C3 (cand24 corrupt boot SHA mismatch)" "PASS" "Exited 1, error recorded, zero flash executions"
else
    record_result "Test C3 (cand24 corrupt boot SHA mismatch)" "FAIL" "RC=${RC_C24}"
fi

# Test C4: cand24 SSH timeout test (SHIM_SSH_STATE=down)
DIR_C4="${SANDBOX_DIR}/test_c4"
mkdir -p "${DIR_C4}"
> "${FASTBOOT_LOG}"
export SHIM_SSH_STATE="down"

RC_C4=0
EVIDENCE_DIR="${DIR_C4}" RESULT_DIR="${DIR_C4}" "${FLASH_CAND24_SCRIPT}" > "${DIR_C4}/cand24_timeout_stdout.log" 2>&1 || RC_C4=$?
export SHIM_SSH_STATE="up"

if [ "$RC_C4" -eq 4 ] && grep -q '"flash_rc": 4' "${DIR_C4}"/flash-cand24-*.json && grep -q "MANUAL ROLLBACK REFERENCE" "${DIR_C4}/cand24_timeout_stdout.log"; then
    record_result "Test C4 (cand24 SSH timeout warning)" "PASS" "Exited 4, recorded timeout json, printed rollback reference"
else
    record_result "Test C4 (cand24 SSH timeout warning)" "FAIL" "RC=${RC_C4}"
fi

# ---------------------------------------------------------------------------
# Test Suite D: verify-gpu.sh Rollback Guard Interception
# ---------------------------------------------------------------------------
echo ""
echo "=== Test Suite D: verify-gpu.sh Rollback Guard Interception ==="

export SHIM_ROLLBACK_STATE="active"
DIR_D="${SANDBOX_DIR}/test_d"
mkdir -p "${DIR_D}"
> "${SSH_LOG}"

RC_D=0
EVIDENCE_DIR="${DIR_D}" "${VERIFY_GPU_SCRIPT}" > "${DIR_D}/stdout.log" 2>&1 || RC_D=$?

if [ "$RC_D" -eq 3 ] && grep -q "FATAL: cand14-rollback service/process is currently active" "${DIR_D}/stdout.log" && [ ! -s "${SSH_LOG}" ]; then
    record_result "Test D (verify-gpu active guard)" "PASS" "Exited 3, FATAL guard triggered before any SSH operations"
else
    record_result "Test D (verify-gpu active guard)" "FAIL" "RC=${RC_D}, ssh calls=$(wc -l < "${SSH_LOG}")"
fi

# ---------------------------------------------------------------------------
# Test Suite E: cand14-rollback.sh Single-Shot Sequence Verification
# ---------------------------------------------------------------------------
echo ""
echo "=== Test Suite E: cand14-rollback.sh Sandboxed Fastboot Sequence ==="

DIR_E="${SANDBOX_DIR}/test_e"
mkdir -p "${DIR_E}"
> "${FASTBOOT_LOG}"

# Create sandboxed copy of cand14-rollback.sh avoiding writes to /tmp/opencode/gs101/evidence/
SANDBOX_ROLLBACK="${DIR_E}/cand14-rollback-dryrun.sh"
sed -e "s|/tmp/opencode/gs101/evidence/|${DIR_E}/|g" \
    -e "s|/tmp/opencode/gs101/cand14/boot.img|${MB010_ROOT}/cand-images/cand14-boot-rollback.img|g" \
    "${ROLLBACK_SCRIPT}" > "${SANDBOX_ROLLBACK}"
chmod +x "${SANDBOX_ROLLBACK}"

RC_E=0
"${SANDBOX_ROLLBACK}" > "${DIR_E}/stdout.log" 2>&1 || RC_E=$?

EXPECT_E=$(cat << 'EOF'
fastboot devices
fastboot set_active a
fastboot flash boot_a /home/gregor/phone-second-life-data/mb010/cand-images/cand14-boot-rollback.img
fastboot reboot
EOF
)
ACTUAL_E=$(cat "${FASTBOOT_LOG}")

if [ "$RC_E" -eq 0 ] && [ "$ACTUAL_E" = "$EXPECT_E" ] && grep -q "=== rollback done flash_rc=0" "${DIR_E}"/rollback-cand14-*.log; then
    record_result "Test E (cand14-rollback sequence)" "PASS" "Exited 0, exact sequence: set_active a -> flash boot_a -> reboot"
else
    record_result "Test E (cand14-rollback sequence)" "FAIL" "RC=${RC_E}, sequence mismatch"
fi

# Clean up sandbox rollback log so zero side effects persist
rm -f "${DIR_E}"/rollback-cand14-*.log

# ---------------------------------------------------------------------------
# Test Suite F: rearm-cand14-after-cap.sh 5-Guard Enforcement & Re-Arm Verification
# ---------------------------------------------------------------------------
echo ""
echo "=== Test Suite F: rearm-cand14-after-cap.sh Guard Enforcement ==="

# F1: Guard 1 - Running rollback process detected via pgrep
DIR_F1="${SANDBOX_DIR}/test_f1"
mkdir -p "${DIR_F1}/evidence"
rm -f "${SANDBOX_DIR}/shim_unit_running" "${SANDBOX_DIR}/systemd-run-executed.marker"
> "${SYSTEMD_RUN_LOG}"

export SHIM_PGREP_STATE="active"
export SHIM_ROLLBACK_STATE="inactive"

RC_F1=0
EVIDENCE_DIR="${DIR_F1}/evidence" "${REARM_SCRIPT}" > "${DIR_F1}/stdout.log" 2>&1 || RC_F1=$?

if [ "$RC_F1" -eq 0 ] && grep -q "GUARD 1 TRIGGERED: cand14-rollback.sh is currently running" "${DIR_F1}/stdout.log" && [ ! -s "${SYSTEMD_RUN_LOG}" ]; then
    record_result "Test F1 (rearm guard 1: pgrep running)" "PASS" "Exited 0, GUARD 1 triggered, 0 systemd-run calls"
else
    record_result "Test F1 (rearm guard 1: pgrep running)" "FAIL" "RC=${RC_F1}, systemd-run calls=$(wc -l < "${SYSTEMD_RUN_LOG}")"
fi

# F2: Guard 2 - Active systemd unit detected via systemctl
DIR_F2="${SANDBOX_DIR}/test_f2"
mkdir -p "${DIR_F2}/evidence"
rm -f "${SANDBOX_DIR}/shim_unit_running" "${SANDBOX_DIR}/systemd-run-executed.marker"
> "${SYSTEMD_RUN_LOG}"

export SHIM_PGREP_STATE="empty"
export SHIM_ROLLBACK_STATE="active"

RC_F2=0
EVIDENCE_DIR="${DIR_F2}/evidence" "${REARM_SCRIPT}" > "${DIR_F2}/stdout.log" 2>&1 || RC_F2=$?

if [ "$RC_F2" -eq 0 ] && grep -q "GUARD 2 TRIGGERED: cand14-rollback.service is active" "${DIR_F2}/stdout.log" && [ ! -s "${SYSTEMD_RUN_LOG}" ]; then
    record_result "Test F2 (rearm guard 2: systemctl active)" "PASS" "Exited 0, GUARD 2 triggered, 0 systemd-run calls"
else
    record_result "Test F2 (rearm guard 2: systemctl active)" "FAIL" "RC=${RC_F2}, systemd-run calls=$(wc -l < "${SYSTEMD_RUN_LOG}")"
fi

# F3: Guard 3 - Latest rollback log unclosed (no TIMEOUT or rollback done)
DIR_F3="${SANDBOX_DIR}/test_f3"
mkdir -p "${DIR_F3}/evidence"
rm -f "${SANDBOX_DIR}/shim_unit_running" "${SANDBOX_DIR}/systemd-run-executed.marker"
> "${SYSTEMD_RUN_LOG}"

echo "2026-11-28 23:50:00 wait-for-fastboot iteration 12" > "${DIR_F3}/evidence/rollback-cand14-20261128-235000.log"
export SHIM_PGREP_STATE="empty"
export SHIM_ROLLBACK_STATE="inactive"

RC_F3=0
EVIDENCE_DIR="${DIR_F3}/evidence" "${REARM_SCRIPT}" > "${DIR_F3}/stdout.log" 2>&1 || RC_F3=$?

if [ "$RC_F3" -eq 0 ] && grep -q "GUARD 3 TRIGGERED: Latest rollback log" "${DIR_F3}/stdout.log" && [ ! -s "${SYSTEMD_RUN_LOG}" ]; then
    record_result "Test F3 (rearm guard 3: unclosed log)" "PASS" "Exited 0, GUARD 3 triggered, 0 systemd-run calls"
else
    record_result "Test F3 (rearm guard 3: unclosed log)" "FAIL" "RC=${RC_F3}, systemd-run calls=$(wc -l < "${SYSTEMD_RUN_LOG}")"
fi

# F4a: Guard 4a - Flash result JSON already exists in evidence
DIR_F4A="${SANDBOX_DIR}/test_f4a"
mkdir -p "${DIR_F4A}/evidence"
rm -f "${SANDBOX_DIR}/shim_unit_running" "${SANDBOX_DIR}/systemd-run-executed.marker"
> "${SYSTEMD_RUN_LOG}"

echo "2026-11-28 00:11:03 TIMEOUT (24h cap reached)" > "${DIR_F4A}/evidence/rollback-cand14-20261128-001103.log"
echo '{"flash_rc": 0, "candidate": "cand23"}' > "${DIR_F4A}/evidence/flash-cand23-20261128.json"
export SHIM_PGREP_STATE="empty"
export SHIM_ROLLBACK_STATE="inactive"

RC_F4A=0
EVIDENCE_DIR="${DIR_F4A}/evidence" "${REARM_SCRIPT}" > "${DIR_F4A}/stdout.log" 2>&1 || RC_F4A=$?

if [ "$RC_F4A" -eq 0 ] && grep -q "GUARD 4 TRIGGERED: Flash result JSON already exists" "${DIR_F4A}/stdout.log" && [ ! -s "${SYSTEMD_RUN_LOG}" ]; then
    record_result "Test F4a (rearm guard 4: flash result JSON)" "PASS" "Exited 0, GUARD 4 (json) triggered, 0 systemd-run calls"
else
    record_result "Test F4a (rearm guard 4: flash result JSON)" "FAIL" "RC=${RC_F4A}, systemd-run calls=$(wc -l < "${SYSTEMD_RUN_LOG}")"
fi

# F4b: Guard 4b - Rollback already executed in history ("rollback done flash_rc=0")
DIR_F4B="${SANDBOX_DIR}/test_f4b"
mkdir -p "${DIR_F4B}/evidence"
rm -f "${SANDBOX_DIR}/shim_unit_running" "${SANDBOX_DIR}/systemd-run-executed.marker"
> "${SYSTEMD_RUN_LOG}"

echo "2026-11-28 12:00:00 rollback done flash_rc=0" > "${DIR_F4B}/evidence/rollback-cand14-20261128-120000.log"
export SHIM_PGREP_STATE="empty"
export SHIM_ROLLBACK_STATE="inactive"

RC_F4B=0
EVIDENCE_DIR="${DIR_F4B}/evidence" "${REARM_SCRIPT}" > "${DIR_F4B}/stdout.log" 2>&1 || RC_F4B=$?

if [ "$RC_F4B" -eq 0 ] && grep -q "GUARD 4 TRIGGERED: Rollback execution already succeeded" "${DIR_F4B}/stdout.log" && [ ! -s "${SYSTEMD_RUN_LOG}" ]; then
    record_result "Test F4b (rearm guard 4: rollback done log)" "PASS" "Exited 0, GUARD 4 (log) triggered, 0 systemd-run calls"
else
    record_result "Test F4b (rearm guard 4: rollback done log)" "FAIL" "RC=${RC_F4B}, systemd-run calls=$(wc -l < "${SYSTEMD_RUN_LOG}")"
fi

# F5: Guard 5 - Script integrity hash mismatch abort
DIR_F5="${SANDBOX_DIR}/test_f5"
mkdir -p "${DIR_F5}/evidence"
rm -f "${SANDBOX_DIR}/shim_unit_running" "${SANDBOX_DIR}/systemd-run-executed.marker"
> "${SYSTEMD_RUN_LOG}"

echo "2026-11-28 00:11:03 TIMEOUT (24h cap reached)" > "${DIR_F5}/evidence/rollback-cand14-20261128-001103.log"
CORRUPT_ROLLBACK="${DIR_F5}/cand14-rollback-corrupt.sh"
echo "#!/usr/bin/env bash" > "${CORRUPT_ROLLBACK}"
echo "echo CORRUPTED PAYLOAD" >> "${CORRUPT_ROLLBACK}"
chmod +x "${CORRUPT_ROLLBACK}"

export SHIM_PGREP_STATE="empty"
export SHIM_ROLLBACK_STATE="inactive"

RC_F5=0
ROLLBACK_SCRIPT="${CORRUPT_ROLLBACK}" EVIDENCE_DIR="${DIR_F5}/evidence" "${REARM_SCRIPT}" > "${DIR_F5}/stdout.log" 2>&1 || RC_F5=$?

if [ "$RC_F5" -eq 1 ] && grep -q "FATAL: Rollback script hash mismatch" "${DIR_F5}/stdout.log" && [ ! -s "${SYSTEMD_RUN_LOG}" ]; then
    record_result "Test F5 (rearm guard 5: rollback sha mismatch)" "PASS" "Exited 1, FATAL hash mismatch triggered, 0 systemd-run calls"
else
    record_result "Test F5 (rearm guard 5: rollback sha mismatch)" "FAIL" "RC=${RC_F5}, systemd-run calls=$(wc -l < "${SYSTEMD_RUN_LOG}")"
fi

# F6: Happy-Path & Idempotent Second Invocations
DIR_F6="${SANDBOX_DIR}/test_f6"
mkdir -p "${DIR_F6}/evidence"
rm -f "${SANDBOX_DIR}/shim_unit_running" "${SANDBOX_DIR}/systemd-run-executed.marker"
> "${SYSTEMD_RUN_LOG}"

echo "2026-11-28 00:11:03 TIMEOUT (24h cap reached)" > "${DIR_F6}/evidence/rollback-cand14-20261128-001103.log"
export SHIM_PGREP_STATE="empty"
export SHIM_ROLLBACK_STATE="inactive"

RC_F6_1=0
EVIDENCE_DIR="${DIR_F6}/evidence" ROLLBACK_SCRIPT="${ROLLBACK_SCRIPT}" "${REARM_SCRIPT}" > "${DIR_F6}/stdout_run1.log" 2>&1 || RC_F6_1=$?

EXPECTED_CMD="systemd-run --user --unit=cand14-rollback.service --collect ${ROLLBACK_SCRIPT}"
ACTUAL_CMD=$(cat "${SYSTEMD_RUN_LOG}")
COUNT_1=$(grep -c "systemd-run" "${SYSTEMD_RUN_LOG}" || true)

if [ "$RC_F6_1" -eq 0 ] && [ "$ACTUAL_CMD" = "$EXPECTED_CMD" ] && [ "$COUNT_1" -eq 1 ] && [ -f "${SANDBOX_DIR}/systemd-run-executed.marker" ]; then
    # Run 2: Immediately test second execution (idempotency check: unit is now running)
    RC_F6_2=0
    EVIDENCE_DIR="${DIR_F6}/evidence" ROLLBACK_SCRIPT="${ROLLBACK_SCRIPT}" "${REARM_SCRIPT}" > "${DIR_F6}/stdout_run2.log" 2>&1 || RC_F6_2=$?
    COUNT_2=$(grep -c "systemd-run" "${SYSTEMD_RUN_LOG}" || true)

    if [ "$RC_F6_2" -eq 0 ] && grep -q -E "GUARD [12] TRIGGERED" "${DIR_F6}/stdout_run2.log" && [ "$COUNT_2" -eq 1 ]; then
        record_result "Test F6 (rearm happy-path and idempotency)" "PASS" "Run 1: exactly 1 systemd-run call; Run 2: Guard 1/2 blocked re-arm (0 duplicate calls)"
    else
        record_result "Test F6 (rearm happy-path and idempotency)" "FAIL" "Run 2 failed: RC=${RC_F6_2}, total systemd-run calls=${COUNT_2}"
    fi
else
    record_result "Test F6 (rearm happy-path and idempotency)" "FAIL" "Run 1 failed: RC=${RC_F6_1}, actual='${ACTUAL_CMD}'"
fi

# ---------------------------------------------------------------------------
# Test Suite G: Deployment Scripts Guard & Sequence Tests
# ---------------------------------------------------------------------------
echo ""
echo "=== Test Suite G: Deployment Scripts Guard & Sequence Tests ==="

# Test G1: install-gpu.sh Active Guard (Ping/SSH down)
DIR_G1="${SANDBOX_DIR}/test_g1"
mkdir -p "${DIR_G1}"
> "${SSH_LOG}"
> "${RSYNC_LOG}"

export SHIM_PING_STATE="down"
export SHIM_SSH_STATE="up"

RC_G1=0
"${INSTALL_GPU_SCRIPT}" > "${DIR_G1}/stdout.log" 2>&1 || RC_G1=$?

if [ "$RC_G1" -eq 1 ] && grep -q "ERROR: Target 172.16.42.1 is unreachable" "${DIR_G1}/stdout.log" && [ ! -s "${RSYNC_LOG}" ] && [ ! -s "${SSH_LOG}" ]; then
    record_result "Test G1 (install-gpu active guard)" "PASS" "Exited 1, ping failure detected, 0 rsync/ssh commands"
else
    record_result "Test G1 (install-gpu active guard)" "FAIL" "RC=${RC_G1}, rsync=$(wc -l < "${RSYNC_LOG}"), ssh=$(wc -l < "${SSH_LOG}")"
fi

# Test G2: install-gpu.sh Happy-Path Sequence
DIR_G2="${SANDBOX_DIR}/test_g2"
mkdir -p "${DIR_G2}"
> "${SSH_LOG}"
> "${RSYNC_LOG}"

export SHIM_PING_STATE="up"
export SHIM_SSH_STATE="up"

RC_G2=0
"${INSTALL_GPU_SCRIPT}" > "${DIR_G2}/stdout.log" 2>&1 || RC_G2=$?

RSYNC_CALLED=$(grep -c "panfrost.ko" "${RSYNC_LOG}" || true)
DEPMOD_LINE=$(grep -n "depmod" "${SSH_LOG}" | head -n 1 | cut -d: -f1 || echo 0)
MODPROBE_LINE=$(grep -n "modprobe panfrost" "${SSH_LOG}" | head -n 1 | cut -d: -f1 || echo 0)

if [ "$RC_G2" -eq 0 ] && [ "$RSYNC_CALLED" -ge 1 ] && [ "$DEPMOD_LINE" -gt 0 ] && [ "$MODPROBE_LINE" -gt "$DEPMOD_LINE" ]; then
    record_result "Test G2 (install-gpu happy-path sequence)" "PASS" "Exited 0, rsync verified, depmod executed before modprobe panfrost"
else
    record_result "Test G2 (install-gpu happy-path sequence)" "FAIL" "RC=${RC_G2}, rsync=${RSYNC_CALLED}, depmod_line=${DEPMOD_LINE}, modprobe_line=${MODPROBE_LINE}"
fi

# Test G3: install-wlan.sh Active Guard (Ping/SSH down)
DIR_G3="${SANDBOX_DIR}/test_g3"
mkdir -p "${DIR_G3}"
> "${SSH_LOG}"
> "${RSYNC_LOG}"

export SHIM_PING_STATE="down"
export SHIM_SSH_STATE="up"

RC_G3=0
"${INSTALL_WLAN_SCRIPT}" > "${DIR_G3}/stdout.log" 2>&1 || RC_G3=$?

if [ "$RC_G3" -eq 1 ] && grep -q "ERROR: Target 172.16.42.1 is unreachable" "${DIR_G3}/stdout.log" && [ ! -s "${RSYNC_LOG}" ] && [ ! -s "${SSH_LOG}" ]; then
    record_result "Test G3 (install-wlan active guard)" "PASS" "Exited 1, ping failure detected, 0 rsync/ssh commands"
else
    record_result "Test G3 (install-wlan active guard)" "FAIL" "RC=${RC_G3}, rsync=$(wc -l < "${RSYNC_LOG}"), ssh=$(wc -l < "${SSH_LOG}")"
fi

# Test G4: install-wlan.sh Happy-Path Modprobe Sequence
DIR_G4="${SANDBOX_DIR}/test_g4"
mkdir -p "${DIR_G4}"
> "${SSH_LOG}"
> "${RSYNC_LOG}"

export SHIM_PING_STATE="up"
export SHIM_SSH_STATE="up"

RC_G4=0
"${INSTALL_WLAN_SCRIPT}" > "${DIR_G4}/stdout.log" 2>&1 || RC_G4=$?

L_PCI=$(grep -n "modprobe pci-exynos" "${SSH_LOG}" | head -n 1 | cut -d: -f1 || echo 0)
L_CFG=$(grep -n "modprobe cfg80211" "${SSH_LOG}" | head -n 1 | cut -d: -f1 || echo 0)
L_WIFI=$(grep -n "modprobe bcmdhd" "${SSH_LOG}" | head -n 1 | cut -d: -f1 || echo 0)
L_BT=$(grep -n "modprobe bluetooth" "${SSH_LOG}" | head -n 1 | cut -d: -f1 || echo 0)

if [ "$RC_G4" -eq 0 ] && [ "$L_PCI" -gt 0 ] && [ "$L_CFG" -gt "$L_PCI" ] && [ "$L_WIFI" -gt "$L_CFG" ] && [ "$L_BT" -gt "$L_WIFI" ]; then
    record_result "Test G4 (install-wlan modprobe sequence)" "PASS" "Exited 0, exact order: pci-exynos -> cfg80211 -> bcmdhd -> bluetooth"
else
    record_result "Test G4 (install-wlan modprobe sequence)" "FAIL" "RC=${RC_G4}, pci=${L_PCI}, cfg=${L_CFG}, wifi=${L_WIFI}, bt=${L_BT}"
fi

# Test G5: install-apps.sh Active Guard (Ping/SSH down)
DIR_G5="${SANDBOX_DIR}/test_g5"
mkdir -p "${DIR_G5}"
> "${SSH_LOG}"
> "${SCP_LOG}"

export SHIM_PING_STATE="down"
export SHIM_SSH_STATE="up"

RC_G5=0
"${INSTALL_APPS_SCRIPT}" > "${DIR_G5}/stdout.log" 2>&1 || RC_G5=$?

if [ "$RC_G5" -eq 10 ] && grep -q "ERROR: Target 172.16.42.1 is unreachable" "${DIR_G5}/stdout.log" && [ ! -s "${SCP_LOG}" ] && [ ! -s "${SSH_LOG}" ]; then
    record_result "Test G5 (install-apps active guard)" "PASS" "Exited 10, ping failure detected, 0 scp/ssh commands"
else
    record_result "Test G5 (install-apps active guard)" "FAIL" "RC=${RC_G5}, scp=$(wc -l < "${SCP_LOG}"), ssh=$(wc -l < "${SSH_LOG}")"
fi

# Test G6a: install-apps.sh Happy-Path Online
DIR_G6A="${SANDBOX_DIR}/test_g6a"
mkdir -p "${DIR_G6A}"
> "${SSH_LOG}"
> "${SCP_LOG}"

export SHIM_PING_STATE="up"
export SHIM_SSH_STATE="up"
export SHIM_APK_ONLINE="ok"

RC_G6A=0
"${INSTALL_APPS_SCRIPT}" > "${DIR_G6A}/stdout.log" 2>&1 || RC_G6A=$?

HAS_ROUTE=$(grep -c "unudhcpd@usb0.service.d" "${SSH_LOG}" || true)
HAS_DNS=$(grep -c "resolved.conf.d" "${SSH_LOG}" || true)

if [ "$RC_G6A" -eq 0 ] && [ "$HAS_ROUTE" -ge 1 ] && [ "$HAS_DNS" -ge 1 ] && [ ! -s "${SCP_LOG}" ]; then
    record_result "Test G6a (install-apps online happy-path)" "PASS" "Exited 0, persistent route/DNS deployed, online apk add verified"
else
    record_result "Test G6a (install-apps online happy-path)" "FAIL" "RC=${RC_G6A}, route=${HAS_ROUTE}, dns=${HAS_DNS}, scp=$(wc -l < "${SCP_LOG}")"
fi

# Test G6b: install-apps.sh Happy-Path Offline Fallback & SCP Target Path
DIR_G6B="${SANDBOX_DIR}/test_g6b"
mkdir -p "${DIR_G6B}"
> "${SSH_LOG}"
> "${SCP_LOG}"

export SHIM_PING_STATE="up"
export SHIM_SSH_STATE="up"
export SHIM_APK_ONLINE="fail"

RC_G6B=0
"${INSTALL_APPS_SCRIPT}" > "${DIR_G6B}/stdout.log" 2>&1 || RC_G6B=$?

SCP_TARGET_OK=0
if grep -q "user@172.16.42.1:/tmp/apk-depot/" "${SCP_LOG}"; then
    SCP_TARGET_OK=1
fi

if [ "$RC_G6B" -eq 0 ] && [ "$SCP_TARGET_OK" -eq 1 ] && grep -q "Attempting offline fallback from host apk-depot" "${DIR_G6B}/stdout.log"; then
    record_result "Test G6b (install-apps offline scp sequence)" "PASS" "Exited 0, online failure caught, exact scp target /tmp/apk-depot/ verified"
else
    record_result "Test G6b (install-apps offline scp sequence)" "FAIL" "RC=${RC_G6B}, scp_target_ok=${SCP_TARGET_OK}"
fi

# ---------------------------------------------------------------------------
# Test Suite H: Touchscreen Hardening & Purge Script Tests
# ---------------------------------------------------------------------------
echo ""
echo "=== Test Suite H: Touchscreen Hardening & Purge Script Tests ==="

# Test H1: purge-s6sy761.sh Active Guard (Ping/SSH down)
DIR_H1="${SANDBOX_DIR}/test_h1"
mkdir -p "${DIR_H1}"
> "${SSH_LOG}"

export SHIM_PING_STATE="down"
export SHIM_SSH_STATE="up"

RC_H1=0
"${PURGE_S6SY_SCRIPT}" > "${DIR_H1}/stdout.log" 2>&1 || RC_H1=$?

if [ "$RC_H1" -eq 1 ] && grep -q "ERROR: Target 172.16.42.1 unreachable via ping" "${DIR_H1}/stdout.log" && [ ! -s "${SSH_LOG}" ]; then
    record_result "Test H1 (purge-s6sy761 active guard)" "PASS" "Exited 1, ping failure detected, 0 ssh operations"
else
    record_result "Test H1 (purge-s6sy761 active guard)" "FAIL" "RC=${RC_H1}, ssh calls=$(wc -l < "${SSH_LOG}")"
fi

# Test H2: purge-s6sy761.sh Happy-Path Remote Sequence
DIR_H2="${SANDBOX_DIR}/test_h2"
mkdir -p "${DIR_H2}"
> "${SSH_LOG}"

export SHIM_PING_STATE="up"
export SHIM_SSH_STATE="up"

RC_H2=0
"${PURGE_S6SY_SCRIPT}" > "${DIR_H2}/stdout.log" 2>&1 || RC_H2=$?

if [ "$RC_H2" -eq 0 ] && grep -q "Connecting to target to execute idempotent s6sy761 purge" "${DIR_H2}/stdout.log" && grep -q "bash -s" "${SSH_LOG}"; then
    record_result "Test H2 (purge-s6sy761 happy-path sequence)" "PASS" "Exited 0, remote purge bash script executed over SSH"
else
    record_result "Test H2 (purge-s6sy761 happy-path sequence)" "FAIL" "RC=${RC_H2}, ssh calls=$(wc -l < "${SSH_LOG}")"
fi

# Test H3: remove-s6sy-from-rootfs.sh Missing Depmod Guard
DIR_H3="${SANDBOX_DIR}/test_h3/rootfs"
mkdir -p "${DIR_H3}/usr/lib/modules/7.3.0-rc6-gs101/kernel/drivers/input/touchscreen"
mkdir -p "${DIR_H3}/etc/modprobe.d"
ln -s usr/lib "${DIR_H3}/lib"
touch "${DIR_H3}/usr/lib/modules/7.3.0-rc6-gs101/kernel/drivers/input/touchscreen/s6sy761_core.ko.zst"
touch "${DIR_H3}/usr/lib/modules/7.3.0-rc6-gs101/kernel/drivers/input/touchscreen/s6sy761_i2c.ko.zst"
touch "${DIR_H3}/usr/lib/modules/7.3.0-rc6-gs101/kernel/drivers/input/touchscreen/s6sy761_spi.ko.zst"
echo "alias s6sy761 s6sy761_i2c" > "${DIR_H3}/usr/lib/modules/7.3.0-rc6-gs101/modules.alias"
echo "s6sy761_core.ko.zst:" > "${DIR_H3}/usr/lib/modules/7.3.0-rc6-gs101/modules.dep"

# Disable depmod shim temporarily
mv "${SHIM_DIR}/depmod" "${SHIM_DIR}/depmod.disabled"

RC_H3=0
"${REMOVE_S6SY_SCRIPT}" "${DIR_H3}" > "${SANDBOX_DIR}/test_h3/stdout.log" 2>&1 || RC_H3=$?

# Restore depmod shim
mv "${SHIM_DIR}/depmod.disabled" "${SHIM_DIR}/depmod"

if [ "$RC_H3" -eq 2 ] && grep -q "Refusing partial unindexed state. Exit code 2." "${SANDBOX_DIR}/test_h3/stdout.log"; then
    record_result "Test H3 (remove-s6sy missing depmod guard)" "PASS" "Exited 2, depmod requirement enforced, refused unindexed state"
else
    record_result "Test H3 (remove-s6sy missing depmod guard)" "FAIL" "RC=${RC_H3}"
fi

# Test H4: remove-s6sy-from-rootfs.sh Happy-Path Rootfs Purge & Depmod Rebuild
DIR_H4="${SANDBOX_DIR}/test_h4/rootfs"
mkdir -p "${DIR_H4}/usr/lib/modules/7.3.0-rc6-gs101/kernel/drivers/input/touchscreen"
mkdir -p "${DIR_H4}/etc/modprobe.d"
ln -s usr/lib "${DIR_H4}/lib"
touch "${DIR_H4}/usr/lib/modules/7.3.0-rc6-gs101/kernel/drivers/input/touchscreen/s6sy761_core.ko.zst"
touch "${DIR_H4}/usr/lib/modules/7.3.0-rc6-gs101/kernel/drivers/input/touchscreen/s6sy761_i2c.ko.zst"
touch "${DIR_H4}/usr/lib/modules/7.3.0-rc6-gs101/kernel/drivers/input/touchscreen/s6sy761_spi.ko.zst"
echo "alias s6sy761 s6sy761_i2c" > "${DIR_H4}/usr/lib/modules/7.3.0-rc6-gs101/modules.alias"
echo "s6sy761_core.ko.zst:" > "${DIR_H4}/usr/lib/modules/7.3.0-rc6-gs101/modules.dep"
> "${DEPMOD_LOG}"

RC_H4=0
"${REMOVE_S6SY_SCRIPT}" "${DIR_H4}" > "${SANDBOX_DIR}/test_h4/stdout.log" 2>&1 || RC_H4=$?

S6SY_REMAINING=$(find "${DIR_H4}/usr/lib/modules/7.3.0-rc6-gs101/kernel/drivers/input/touchscreen" -name "s6sy761*" | wc -l)
CONF_EXISTS=0
[ -f "${DIR_H4}/etc/modprobe.d/gs101-no-s6sy761.conf" ] && CONF_EXISTS=1
DEPMOD_INVOKED=$(grep -c "depmod -b ${DIR_H4}" "${DEPMOD_LOG}" || true)

if [ "$RC_H4" -eq 0 ] && [ "$S6SY_REMAINING" -eq 0 ] && [ "$CONF_EXISTS" -eq 1 ] && [ "$DEPMOD_INVOKED" -ge 1 ]; then
    record_result "Test H4 (remove-s6sy happy-path purge)" "PASS" "Exited 0, module files purged, blacklist configured, depmod executed"
else
    record_result "Test H4 (remove-s6sy happy-path purge)" "FAIL" "RC=${RC_H4}, remaining=${S6SY_REMAINING}, conf=${CONF_EXISTS}, depmod=${DEPMOD_INVOKED}"
fi

# Test H5: Strict Removal Whitelist Negative Safety (Preserve non-whitelisted files)
DIR_H5="${SANDBOX_DIR}/test_h5/rootfs"
mkdir -p "${DIR_H5}/usr/lib/modules/7.3.0-rc6-gs101/kernel/drivers/input/touchscreen"
mkdir -p "${DIR_H5}/usr/lib/modules/7.3.0-rc6-gs101/kernel/drivers/gpu/drm"
mkdir -p "${DIR_H5}/etc/modprobe.d"
ln -s usr/lib "${DIR_H5}/lib"

touch "${DIR_H5}/usr/lib/modules/7.3.0-rc6-gs101/kernel/drivers/input/touchscreen/s6sy761_core.ko.zst"
touch "${DIR_H5}/usr/lib/modules/7.3.0-rc6-gs101/kernel/drivers/input/touchscreen/s6sy761_i2c.ko.zst"
touch "${DIR_H5}/usr/lib/modules/7.3.0-rc6-gs101/kernel/drivers/input/touchscreen/s6sy761_spi.ko.zst"
touch "${DIR_H5}/usr/lib/modules/7.3.0-rc6-gs101/kernel/drivers/input/touchscreen/sec_touch.ko"
touch "${DIR_H5}/usr/lib/modules/7.3.0-rc6-gs101/kernel/drivers/input/touchscreen/goodix.ko"
touch "${DIR_H5}/usr/lib/modules/7.3.0-rc6-gs101/kernel/drivers/gpu/drm/panfrost.ko"
echo "root:x:0:0::/root:/bin/sh" > "${DIR_H5}/etc/passwd"

RC_H5=0
"${REMOVE_S6SY_SCRIPT}" "${DIR_H5}" > "${SANDBOX_DIR}/test_h5/stdout.log" 2>&1 || RC_H5=$?

S6SY_LEFT=$(find "${DIR_H5}" -name "s6sy761*" | wc -l)
SEC_TOUCH_OK=0
[ -f "${DIR_H5}/usr/lib/modules/7.3.0-rc6-gs101/kernel/drivers/input/touchscreen/sec_touch.ko" ] && SEC_TOUCH_OK=1
GOODIX_OK=0
[ -f "${DIR_H5}/usr/lib/modules/7.3.0-rc6-gs101/kernel/drivers/input/touchscreen/goodix.ko" ] && GOODIX_OK=1
PANFROST_OK=0
[ -f "${DIR_H5}/usr/lib/modules/7.3.0-rc6-gs101/kernel/drivers/gpu/drm/panfrost.ko" ] && PANFROST_OK=1
PASSWD_OK=0
[ -f "${DIR_H5}/etc/passwd" ] && PASSWD_OK=1

if [ "$RC_H5" -eq 0 ] && [ "$S6SY_LEFT" -eq 0 ] && [ "$SEC_TOUCH_OK" -eq 1 ] && [ "$GOODIX_OK" -eq 1 ] && [ "$PANFROST_OK" -eq 1 ] && [ "$PASSWD_OK" -eq 1 ]; then
    record_result "Test H5 (whitelist negative safety)" "PASS" "Strict whitelist enforced: s6sy761 purged, sec_touch/panfrost/system files untouched"
else
    record_result "Test H5 (whitelist negative safety)" "FAIL" "RC=${RC_H5}, s6sy_left=${S6SY_LEFT}, sec_touch=${SEC_TOUCH_OK}, panfrost=${PANFROST_OK}"
fi

# ---------------------------------------------------------------------------
# Test Suite I: verify-recovery.sh Acceptance Audit Tests
# ---------------------------------------------------------------------------
echo ""
echo "=== Test Suite I: verify-recovery.sh Acceptance Audit Tests ==="

# Test I1: verify-recovery.sh Active Guard (Ping/SSH down)
DIR_I1="${SANDBOX_DIR}/test_i1"
mkdir -p "${DIR_I1}"
> "${SSH_LOG}"

export SHIM_PING_STATE="down"
export SHIM_SSH_STATE="up"

RC_I1=0
EVIDENCE_DIR="${DIR_I1}" "${VERIFY_RECOVERY_SCRIPT}" > "${DIR_I1}/stdout.log" 2>&1 || RC_I1=$?

JSON_I1_COUNT=$(find "${DIR_I1}" -name "verify-recovery-*.json" | wc -l)

if [ "$RC_I1" -eq 10 ] && grep -q "ERROR: Target 172.16.42.1 unreachable via ping" "${DIR_I1}/stdout.log" && [ "$JSON_I1_COUNT" -eq 0 ]; then
    record_result "Test I1 (verify-recovery active guard)" "PASS" "Exited 10, ping failure intercepted, 0 JSON files emitted"
else
    record_result "Test I1 (verify-recovery active guard)" "FAIL" "RC=${RC_I1}, json_files=${JSON_I1_COUNT}"
fi

# Test I2: verify-recovery.sh Happy-Path Passive Telemetry Collection
DIR_I2="${SANDBOX_DIR}/test_i2"
mkdir -p "${DIR_I2}"
> "${SSH_LOG}"
> "${FASTBOOT_LOG}"

export SHIM_PING_STATE="up"
export SHIM_SSH_STATE="up"

RC_I2=0
EVIDENCE_DIR="${DIR_I2}" "${VERIFY_RECOVERY_SCRIPT}" > "${DIR_I2}/stdout.log" 2>&1 || RC_I2=$?

JSON_I2_COUNT=$(find "${DIR_I2}" -name "verify-recovery-*.json" | wc -l)
JSON_PASS=0
if [ "$JSON_I2_COUNT" -ge 1 ]; then
    if grep -q '"fail": 0' "${DIR_I2}"/verify-recovery-*.json; then
        JSON_PASS=1
    fi
fi

if [ "$RC_I2" -eq 0 ] && [ "$JSON_PASS" -eq 1 ] && [ ! -s "${FASTBOOT_LOG}" ]; then
    record_result "Test I2 (verify-recovery telemetry acceptance)" "PASS" "Exited 0, valid JSON evidence generated, all 16 checks PASS, 0 fastboot calls"
else
    record_result "Test I2 (verify-recovery telemetry acceptance)" "FAIL" "RC=${RC_I2}, json_pass=${JSON_PASS}, fastboot calls=$(wc -l < "${FASTBOOT_LOG}")"
fi

# ---------------------------------------------------------------------------
# Test Suite J: verify-phosh-usability.sh Usability Audit Tests
# ---------------------------------------------------------------------------
echo ""
echo "=== Test Suite J: verify-phosh-usability.sh Usability Audit Tests ==="

# Test J1: verify-phosh-usability.sh Active Rollback Guard
DIR_J1="${SANDBOX_DIR}/test_j1"
mkdir -p "${DIR_J1}"
> "${SSH_LOG}"

export SHIM_ROLLBACK_STATE="active"
export SHIM_PING_STATE="up"
export SHIM_SSH_STATE="up"

RC_J1=0
EVIDENCE_DIR="${DIR_J1}" "${VERIFY_PHOSH_SCRIPT}" > "${DIR_J1}/stdout.log" 2>&1 || RC_J1=$?

if [ "$RC_J1" -eq 3 ] && grep -q "FATAL: cand14-rollback service/process is currently active" "${DIR_J1}/stdout.log" && [ ! -s "${SSH_LOG}" ]; then
    record_result "Test J1 (verify-phosh active rollback guard)" "PASS" "Exited 3, rollback watcher intercepted before SSH operations"
else
    record_result "Test J1 (verify-phosh active rollback guard)" "FAIL" "RC=${RC_J1}, ssh calls=$(wc -l < "${SSH_LOG}")"
fi

# Test J2: verify-phosh-usability.sh Active Network Guard (Ping down)
DIR_J2="${SANDBOX_DIR}/test_j2"
mkdir -p "${DIR_J2}"
rm -f "${SANDBOX_DIR}/shim_unit_running"
> "${SSH_LOG}"

export SHIM_ROLLBACK_STATE="inactive"
export SHIM_PING_STATE="down"
export SHIM_SSH_STATE="up"

RC_J2=0
EVIDENCE_DIR="${DIR_J2}" "${VERIFY_PHOSH_SCRIPT}" > "${DIR_J2}/stdout.log" 2>&1 || RC_J2=$?

JSON_J2_COUNT=$(find "${DIR_J2}" -name "verify-phosh-usability-*.json" | wc -l)

if [ "$RC_J2" -eq 10 ] && grep -q "FATAL: Target host 172.16.42.1 is unreachable" "${DIR_J2}/stdout.log" && [ "$JSON_J2_COUNT" -eq 0 ]; then
    record_result "Test J2 (verify-phosh active network guard)" "PASS" "Exited 10, ping failure intercepted, 0 JSON files emitted"
else
    record_result "Test J2 (verify-phosh active network guard)" "FAIL" "RC=${RC_J2}, json_files=${JSON_J2_COUNT}"
fi

# Test J3: verify-phosh-usability.sh Happy-Path Usability Acceptance
DIR_J3="${SANDBOX_DIR}/test_j3"
mkdir -p "${DIR_J3}"
rm -f "${SANDBOX_DIR}/shim_unit_running"
> "${SSH_LOG}"
> "${FASTBOOT_LOG}"

export SHIM_ROLLBACK_STATE="inactive"
export SHIM_PING_STATE="up"
export SHIM_SSH_STATE="up"

RC_J3=0
EVIDENCE_DIR="${DIR_J3}" "${VERIFY_PHOSH_SCRIPT}" > "${DIR_J3}/stdout.log" 2>&1 || RC_J3=$?

JSON_J3_COUNT=$(find "${DIR_J3}" -name "verify-phosh-usability-*.json" | wc -l)
JSON_J3_PASS=0
if [ "$JSON_J3_COUNT" -ge 1 ]; then
    if grep -q '"fail": 0' "${DIR_J3}"/verify-phosh-usability-*.json; then
        JSON_J3_PASS=1
    fi
fi

if [ "$RC_J3" -eq 0 ] && [ "$JSON_J3_PASS" -eq 1 ] && [ ! -s "${FASTBOOT_LOG}" ]; then
    record_result "Test J3 (verify-phosh usability acceptance)" "PASS" "Exited 0, valid JSON generated (0 fails), strictly passive audit"
else
    record_result "Test J3 (verify-phosh usability acceptance)" "FAIL" "RC=${RC_J3}, json_pass=${JSON_J3_PASS}, fastboot calls=$(wc -l < "${FASTBOOT_LOG}")"
fi

# ---------------------------------------------------------------------------
# Global Negative Prohibitions Assertion Audit
# ---------------------------------------------------------------------------
echo ""
echo "=== Global Negative Prohibitions Audit (Across All Test Executions) ==="

COMBINED_FASTBOOT="${SANDBOX_DIR}/all-fastboot.log"
cat "${DIR_A22}"/stdout.log "${DIR_A23}"/stdout.log "${DIR_A24}"/stdout.log \
    "${DIR_B22}"/stdout.log "${DIR_B23}"/stdout.log "${DIR_B24}"/stdout.log "${DIR_B24_CHK}"/stdout.log \
    "${DIR_C}"/*.log "${DIR_C4}"/*.log "${DIR_D}"/stdout.log "${DIR_E}"/stdout.log \
    "${DIR_F1}"/*.log "${DIR_F2}"/*.log "${DIR_F3}"/*.log \
    "${DIR_F4A}"/*.log "${DIR_F4B}"/*.log "${DIR_F5}"/*.log \
    "${DIR_F6}"/*.log \
    "${SANDBOX_DIR}"/test_g*/*.log \
    "${SANDBOX_DIR}"/test_h*/*.log \
    "${SANDBOX_DIR}"/test_i*/*.log \
    "${SANDBOX_DIR}"/test_j*/*.log \
    "${SANDBOX_DIR}"/*.log > "${COMBINED_FASTBOOT}"

PROHIBITED_STRINGS=("bootloader" "vbmeta" "efs" "persist" "oem unlock" "flashing unlock" "flashing lock" "oem lock")
PROHIBITION_VIOLATIONS=0

for term in "${PROHIBITED_STRINGS[@]}"; do
    if grep -i -E "fastboot.*${term}" "${COMBINED_FASTBOOT}" >/dev/null 2>&1; then
        echo "PROHIBITION VIOLATION: Found fastboot command matching '${term}'!" >&2
        PROHIBITION_VIOLATIONS=$((PROHIBITION_VIOLATIONS + 1))
    else
        echo "[VERIFIED NEGATIVE] Zero fastboot invocations of: '${term}'"
    fi
done

if [ "$PROHIBITION_VIOLATIONS" -eq 0 ]; then
    record_result "Negative Safety Invariant" "PASS" "Zero prohibited partition writes or bootloader lock/unlock calls"
else
    record_result "Negative Safety Invariant" "FAIL" "${PROHIBITION_VIOLATIONS} safety invariant violations detected"
fi

# ---------------------------------------------------------------------------
# Final Summary
# ---------------------------------------------------------------------------
echo ""
echo "=== Dry-Run Harness Execution Summary ==="
echo "Total Passed: ${TESTS_PASSED} / $((TESTS_PASSED + TESTS_FAILED))"
echo "Total Failed: ${TESTS_FAILED}"

if [ "${TESTS_FAILED}" -eq 0 ]; then
    echo "STATUS: ALL DRY-RUN TESTS PASSED SUCCESSFULLY."
    exit 0
else
    echo "STATUS: DRY-RUN HARNESS REPORTED FAILURES." >&2
    exit 1
fi
