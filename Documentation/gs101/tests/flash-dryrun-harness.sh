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
VERIFY_GPU_SCRIPT="${REPO_ROOT}/Documentation/gs101/tests/verify-gpu.sh"
ROLLBACK_SCRIPT="${MB010_ROOT}/flash-scripts/cand14-rollback.sh"
REARM_SCRIPT="${MB010_ROOT}/flash-scripts/rearm-cand14-after-cap.sh"
if [ ! -f "${REARM_SCRIPT}" ] && [ -f "/tmp/opencode/gs101/rearm-cand14-after-cap.sh" ]; then
    REARM_SCRIPT="/tmp/opencode/gs101/rearm-cand14-after-cap.sh"
fi

TS="$(date +%Y%m%d-%H%M%S)"
SANDBOX_DIR="/tmp/opencode/gs101/dryrun-${TS}"
SHIM_DIR="${SANDBOX_DIR}/shims"
HARNESS_LOG="${SANDBOX_DIR}/harness.log"

mkdir -p "${SHIM_DIR}"
exec > >(tee -a "${HARNESS_LOG}") 2>&1

echo "=== Google Tensor GS101 Flash-Day Offline Dry-Run Harness ==="
echo "Timestamp:    $(date -Iseconds)"
echo "Sandbox:      ${SANDBOX_DIR}"
echo "Scripts:      flash-cand22.sh, flash-cand23.sh, verify-gpu.sh, cand14-rollback.sh, rearm-cand14-after-cap.sh"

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

touch "${FASTBOOT_LOG}" "${SSH_LOG}" "${SYSTEMCTL_LOG}" "${SLEEP_LOG}" "${PING_LOG}" "${SYSTEMD_RUN_LOG}" "${PGREP_LOG}"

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
done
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

# Prepend shims to PATH
export PATH="${SHIM_DIR}:${PATH}"
export FASTBOOT_LOG SSH_LOG SYSTEMCTL_LOG SLEEP_LOG PING_LOG SYSTEMD_RUN_LOG PGREP_LOG SANDBOX_DIR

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
# Global Negative Prohibitions Assertion Audit
# ---------------------------------------------------------------------------
echo ""
echo "=== Global Negative Prohibitions Audit (Across All Test Executions) ==="

COMBINED_FASTBOOT="${SANDBOX_DIR}/all-fastboot.log"
cat "${DIR_A22}"/stdout.log "${DIR_A23}"/stdout.log \
    "${DIR_B22}"/stdout.log "${DIR_B23}"/stdout.log \
    "${DIR_C}"/*.log "${DIR_D}"/stdout.log "${DIR_E}"/stdout.log \
    "${DIR_F1}"/*.log "${DIR_F2}"/*.log "${DIR_F3}"/*.log \
    "${DIR_F4A}"/*.log "${DIR_F4B}"/*.log "${DIR_F5}"/*.log \
    "${DIR_F6}"/*.log \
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
