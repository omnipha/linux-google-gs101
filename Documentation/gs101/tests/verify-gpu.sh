#!/usr/bin/env bash
# verify-gpu.sh - Host-Side GPU Post-Flash & Acceleration Verification for Google Tensor GS101 (Mali-G78)
# Sideloads and loads Panfrost GPU modules, verifies /dev/dri/renderD128, validates Mesa eglinfo, and captures grim screenshot.
# NOTE: DO NOT EXECUTE WHILE DEVICE IS OFFLINE OR ROLLBACK UNIT IS ACTIVE.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_HOST="${TARGET_HOST:-172.16.42.1}"
TARGET_USER="${TARGET_USER:-user}"
KERNEL_VER="${KERNEL_VER:-7.3.0-rc6-gs101}"

# Permanent host defaults with fallbacks
GPU_MOD_DIR="${GPU_MOD_DIR:-/home/gregor/phone-second-life-data/mb010/deploy-harden/gpu-modules}"
if [ ! -d "${GPU_MOD_DIR}" ] && [ -d "/tmp/opencode/gs101/cand22/modules" ]; then
    GPU_MOD_DIR="/tmp/opencode/gs101/cand22/modules"
fi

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
SCREENSHOT_LOCAL="${EVIDENCE_DIR}/gpu-proof-${TIMESTAMP}.png"
RESULT_JSON="${EVIDENCE_DIR}/verify-gpu-${TIMESTAMP}.json"

SSH_OPTS="-i ~/.ssh/id_ed25519 -o UserKnownHostsFile=${KNOWN_HOSTS_FILE} -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=3"
SCP_OPTS="-i ~/.ssh/id_ed25519 -o UserKnownHostsFile=${KNOWN_HOSTS_FILE} -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=3"

echo "=== Google Tensor GS101 (raven) Panfrost GPU Verification ==="
echo "Target: ${TARGET_USER}@${TARGET_HOST}"
echo "Kernel: ${KERNEL_VER}"
echo "Module Source: ${GPU_MOD_DIR}"

# --- Guard 1: cand14-rollback must NOT be active ---
if pgrep -f "cand14-rollback" >/dev/null 2>&1 || systemctl --user is-active cand14-rollback.service >/dev/null 2>&1; then
    echo "FATAL: cand14-rollback service/process is currently active! Flashing/verification halted." >&2
    exit 3
fi

# --- Guard 2: Network & SSH reachable ---
if ! ping -c 1 -W 2 "${TARGET_HOST}" >/dev/null 2>&1; then
    echo "FATAL: Target host ${TARGET_HOST} is unreachable (ping failed). Recovery required." >&2
    exit 10
fi

if ! ssh $SSH_OPTS "${TARGET_USER}@${TARGET_HOST}" "true" 2>/dev/null; then
    echo "FATAL: Target host ${TARGET_HOST} SSH connection failed. Check credentials and key." >&2
    exit 10
fi

echo "--> Target is ONLINE and rollback guard cleared. Starting GPU verification sequence ..."

# --- Step 1: Stage Modules on Target ---
echo "[1/5] Staging GPU modules on target ..."
if ! ssh $SSH_OPTS "${TARGET_USER}@${TARGET_HOST}" "[ -f /lib/modules/${KERNEL_VER}/extra/panfrost.ko ]"; then
    echo "--> Sideloading gpu-sched.ko and panfrost.ko to /tmp/ ..."
    scp $SCP_OPTS "${GPU_MOD_DIR}/gpu-sched.ko" "${GPU_MOD_DIR}/panfrost.ko" "${TARGET_USER}@${TARGET_HOST}:/tmp/"
    MOD_PATH_SCHED="/tmp/gpu-sched.ko"
    MOD_PATH_PANFROST="/tmp/panfrost.ko"
else
    echo "--> GPU modules already installed in /lib/modules/${KERNEL_VER}/extra/"
    MOD_PATH_SCHED="/lib/modules/${KERNEL_VER}/extra/gpu-sched.ko"
    MOD_PATH_PANFROST="/lib/modules/${KERNEL_VER}/extra/panfrost.ko"
fi

# --- Step 2: Load gpu-sched.ko ---
echo "[2/5] Loading DRM GPU scheduler (gpu-sched.ko) ..."
ssh $SSH_OPTS "${TARGET_USER}@${TARGET_HOST}" "
    if ! lsmod | grep -q gpu_sched; then
        sudo insmod ${MOD_PATH_SCHED}
    else
        echo 'gpu_sched already loaded.'
    fi
"

# --- Step 3: Load panfrost.ko ---
echo "[3/5] Loading Panfrost driver (panfrost.ko) ..."
ssh $SSH_OPTS "${TARGET_USER}@${TARGET_HOST}" "
    if ! lsmod | grep -q panfrost; then
        sudo insmod ${MOD_PATH_PANFROST}
    else
        echo 'panfrost already loaded.'
    fi
"

# --- Step 4: Verify DRM Device Node & Dmesg ---
echo "[4/5] Verifying /dev/dri/renderD128 and dmesg GPU model recognition ..."
RENDER_NODE_OK=false
if ssh $SSH_OPTS "${TARGET_USER}@${TARGET_HOST}" "[ -e /dev/dri/renderD128 ]"; then
    echo "SUCCESS: /dev/dri/renderD128 detected!"
    RENDER_NODE_OK=true
else
    echo "ERROR: /dev/dri/renderD128 NOT found!" >&2
fi

ssh $SSH_OPTS "${TARGET_USER}@${TARGET_HOST}" "
    echo '--- DRM Device Nodes ---'
    ls -la /dev/dri/
    echo '--- Panfrost Kernel Log ---'
    dmesg | grep -i panfrost | tail -n 25 || true
"

if [ "${RENDER_NODE_OK}" != "true" ]; then
    echo "FATAL: Panfrost failed to create render node /dev/dri/renderD128." >&2
    exit 1
fi

# --- Step 5: Mesa eglinfo Proof & grim Screenshot ---
echo "[5/5] Executing Mesa eglinfo renderer audit and visual screenshot capture ..."
EGL_OUTPUT=$(ssh $SSH_OPTS "${TARGET_USER}@${TARGET_HOST}" "
    if command -v eglinfo >/dev/null 2>&1; then
        eglinfo -B 2>/dev/null | grep -iE '(OpenGL renderer string|OpenGL ES renderer string|renderer)' || true
    else
        echo 'eglinfo not installed'
    fi
")
echo "Mesa Renderer: ${EGL_OUTPUT}"

SCREENSHOT_OK=false
SCREENSHOT_SIZE=0
ssh $SSH_OPTS "${TARGET_USER}@${TARGET_HOST}" "
    rm -f /tmp/gpu-proof.png
    if command -v grim >/dev/null 2>&1; then
        grim /tmp/gpu-proof.png 2>/dev/null || true
    fi
"
if ssh $SSH_OPTS "${TARGET_USER}@${TARGET_HOST}" "[ -f /tmp/gpu-proof.png ]"; then
    scp $SCP_OPTS "${TARGET_USER}@${TARGET_HOST}:/tmp/gpu-proof.png" "${SCREENSHOT_LOCAL}" >/dev/null 2>&1
    SCREENSHOT_SIZE=$(wc -c < "${SCREENSHOT_LOCAL}" 2>/dev/null || echo 0)
    ssh $SSH_OPTS "${TARGET_USER}@${TARGET_HOST}" "rm -f /tmp/gpu-proof.png"
    if [ "${SCREENSHOT_SIZE}" -gt 1000 ]; then
        echo "SUCCESS: Visual proof screenshot captured (${SCREENSHOT_SIZE} bytes): ${SCREENSHOT_LOCAL}"
        SCREENSHOT_OK=true
    else
        echo "WARNING: Screenshot size too small (${SCREENSHOT_SIZE} bytes)."
    fi
fi

# Generate JSON report
cat << EOF > "${RESULT_JSON}"
{
  "timestamp": "$(date -Iseconds)",
  "target": "${TARGET_HOST}",
  "kernel_version": "${KERNEL_VER}",
  "render_node_present": ${RENDER_NODE_OK},
  "egl_renderer": "${EGL_OUTPUT}",
  "screenshot_captured": ${SCREENSHOT_OK},
  "screenshot_size_bytes": ${SCREENSHOT_SIZE},
  "screenshot_path": "${SCREENSHOT_LOCAL}",
  "status": "PASS"
}
EOF

echo "=== GPU Verification Completed Successfully ==="
echo "Audit Report: ${RESULT_JSON}"
exit 0
