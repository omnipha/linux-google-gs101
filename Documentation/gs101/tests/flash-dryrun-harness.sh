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

TS="$(date +%Y%m%d-%H%M%S)"
SANDBOX_DIR="/tmp/opencode/gs101/dryrun-${TS}"
SHIM_DIR="${SANDBOX_DIR}/shims"
HARNESS_LOG="${SANDBOX_DIR}/harness.log"

mkdir -p "${SHIM_DIR}"
exec > >(tee -a "${HARNESS_LOG}") 2>&1

echo "=== Google Tensor GS101 Flash-Day Offline Dry-Run Harness ==="
echo "Timestamp:    $(date -Iseconds)"
echo "Sandbox:      ${SANDBOX_DIR}"
echo "Scripts:      flash-cand22.sh, flash-cand23.sh, verify-gpu.sh, cand14-rollback.sh"

# ---------------------------------------------------------------------------
# Setup PATH Shims
# ---------------------------------------------------------------------------
FASTBOOT_LOG="${SANDBOX_DIR}/fastboot.log"
SSH_LOG="${SANDBOX_DIR}/ssh.log"
SYSTEMCTL_LOG="${SANDBOX_DIR}/systemctl.log"
SLEEP_LOG="${SANDBOX_DIR}/sleep.log"
PING_LOG="${SANDBOX_DIR}/ping.log"

touch "${FASTBOOT_LOG}" "${SSH_LOG}" "${SYSTEMCTL_LOG}" "${SLEEP_LOG}" "${PING_LOG}"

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
    if [ "${SHIM_ROLLBACK_STATE:-inactive}" = "active" ]; then
        echo "active"
        exit 0
    else
        echo "inactive"
        exit 3
    fi
fi
exit 0
EOF
chmod +x "${SHIM_DIR}/systemctl"

# 3. ssh shim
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

# 4. sleep shim (instant return to avoid wait cycles)
cat << 'EOF' > "${SHIM_DIR}/sleep"
#!/usr/bin/env bash
echo "sleep $*" >> "${SLEEP_LOG}"
exit 0
EOF
chmod +x "${SHIM_DIR}/sleep"

# 5. timeout shim (executes subcommand directly)
cat << 'EOF' > "${SHIM_DIR}/timeout"
#!/usr/bin/env bash
shift
exec "$@"
EOF
chmod +x "${SHIM_DIR}/timeout"

# 6. ping shim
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
export FASTBOOT_LOG SSH_LOG SYSTEMCTL_LOG SLEEP_LOG PING_LOG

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
# Global Negative Prohibitions Assertion Audit
# ---------------------------------------------------------------------------
echo ""
echo "=== Global Negative Prohibitions Audit (Across All Test Executions) ==="

COMBINED_FASTBOOT="${SANDBOX_DIR}/all-fastboot.log"
cat "${DIR_A22}"/stdout.log "${DIR_A23}"/stdout.log \
    "${DIR_B22}"/stdout.log "${DIR_B23}"/stdout.log \
    "${DIR_C}"/*.log "${DIR_D}"/stdout.log "${DIR_E}"/stdout.log \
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
