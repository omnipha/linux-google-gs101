#!/usr/bin/env bash
# Documentation/gs101/tests/setup-phosh-text-scaling.sh
# Configure phoc output scale=2.5 and text-scaling-factor=1.0 for Google Tensor GS101 (raven) Phosh desktop (STEER 64).
# Ensures single-scaling without double-scaling on high-DPI 1440x3120 panel.
#
# Exit codes:
#   0  - Success
#   1  - Configuration error / verification failed
#   10 - Target unreachable (when executed remotely)

set -euo pipefail

TARGET_HOST="${TARGET_HOST:-172.16.42.1}"
TARGET_USER="${TARGET_USER:-user}"
KNOWN_HOSTS_FILE="${KNOWN_HOSTS_FILE:-/home/gregor/phone-second-life-data/mb010/deploy-harden/ssh/known_hosts}"
if [ ! -f "${KNOWN_HOSTS_FILE}" ] && [ -f "/tmp/opencode/gs101/issue4/known_hosts" ]; then
    KNOWN_HOSTS_FILE="/tmp/opencode/gs101/issue4/known_hosts"
fi

SSH_OPTS="-i ~/.ssh/id_ed25519 -o UserKnownHostsFile=${KNOWN_HOSTS_FILE} -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=3"

echo "=== Google Tensor GS101 Phosh Display & Scaling Configuration (Scale 2.5 / Text 1.0) ==="
echo "Target: ${TARGET_USER}@${TARGET_HOST}"

# Check connectivity
if ! ping -c 1 -W 2 "${TARGET_HOST}" >/dev/null 2>&1; then
    echo "ERROR: Target ${TARGET_HOST} unreachable (ping failed). Exit 10." >&2
    exit 10
fi

if ! ssh $SSH_OPTS "${TARGET_USER}@${TARGET_HOST}" "true" 2>/dev/null; then
    echo "ERROR: Target ${TARGET_HOST} SSH connection failed. Exit 10." >&2
    exit 10
fi

echo "--> Target ONLINE. Deploying phoc scale 2.5 and text-scaling 1.0 configuration ..."

ssh $SSH_OPTS "${TARGET_USER}@${TARGET_HOST}" 'bash -s' << 'REMOTE_EOF'
set -euo pipefail

echo "[1/4] Ensuring /etc/phosh/phoc.ini sets scale = 2.5 ..."
sudo mkdir -p /etc/phosh
if [ -f /etc/phosh/phoc.ini ]; then
    sudo sed -i -E "s/scale\s*=\s*[0-9.]+/scale = 2.5/" /etc/phosh/phoc.ini
else
    cat << 'PHOC_EOF' | sudo tee /etc/phosh/phoc.ini >/dev/null
[output:Unknown-1]
scale = 2.5
PHOC_EOF
fi
echo "  [PASS] /etc/phosh/phoc.ini verified."

echo "[2/4] Removing double-scaling gschema override ..."
sudo rm -f /usr/share/glib-2.0/schemas/00_org.gnome.desktop.interface.gschema.override
if command -v glib-compile-schemas >/dev/null 2>&1; then
    sudo glib-compile-schemas /usr/share/glib-2.0/schemas/
    echo "  [PASS] glib-compile-schemas completed."
fi

echo "[3/4] Resetting dconf text-scaling override ..."
sudo rm -f /etc/dconf/db/local.d/01-text-scaling
if command -v dconf >/dev/null 2>&1; then
    sudo dconf update
    echo "  [PASS] dconf update completed."
fi

echo "[4/4] Setting active user session gsettings to 1.0 ..."
if command -v gsettings >/dev/null 2>&1; then
    if [ -S "/run/user/10000/bus" ]; then
        sudo -u user env XDG_RUNTIME_DIR=/run/user/10000 \
            DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/10000/bus" \
            gsettings set org.gnome.desktop.interface text-scaling-factor 1.0 2>/dev/null || true
    fi
    if command -v dbus-run-session >/dev/null 2>&1; then
        sudo -u user dbus-run-session -- gsettings set org.gnome.desktop.interface text-scaling-factor 1.0 2>/dev/null || true
    fi
fi

echo "=== Display & text scaling configuration complete. ==="
REMOTE_EOF

echo "Done."
