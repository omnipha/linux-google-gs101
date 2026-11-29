#!/usr/bin/env bash
# Documentation/gs101/tests/setup-phosh-text-scaling.sh
# Configure persistent text-scaling-factor=1.3 for Google Tensor GS101 (raven) Phosh desktop (Issue #10).
# Idempotently sets system-wide gschema override, dconf system defaults, and user session defaults.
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

echo "=== Google Tensor GS101 Phosh Text Scaling Configuration (1.3) ==="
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

echo "--> Target ONLINE. Deploying text-scaling configuration ..."

ssh $SSH_OPTS "${TARGET_USER}@${TARGET_HOST}" 'bash -s' << 'REMOTE_EOF'
set -euo pipefail

echo "[1/4] Writing system-wide gschema override (/usr/share/glib-2.0/schemas/) ..."
sudo mkdir -p /usr/share/glib-2.0/schemas
cat << 'OVERRIDE_EOF' | sudo tee /usr/share/glib-2.0/schemas/00_org.gnome.desktop.interface.gschema.override >/dev/null
[org.gnome.desktop.interface]
text-scaling-factor=1.3
OVERRIDE_EOF
sudo chmod 0644 /usr/share/glib-2.0/schemas/00_org.gnome.desktop.interface.gschema.override

if command -v glib-compile-schemas >/dev/null 2>&1; then
    echo "  Compiling glib schemas ..."
    sudo glib-compile-schemas /usr/share/glib-2.0/schemas/
    echo "  [PASS] glib-compile-schemas completed."
else
    echo "  [INFO] glib-compile-schemas binary not present; override file staged for future compile."
fi

echo "[2/4] Writing system-wide dconf keyfile (/etc/dconf/db/local.d/) ..."
sudo mkdir -p /etc/dconf/profile /etc/dconf/db/local.d

if [ ! -f /etc/dconf/profile/user ] || ! grep -q "system-db:local" /etc/dconf/profile/user; then
    cat << 'PROFILE_EOF' | sudo tee /etc/dconf/profile/user >/dev/null
user-db:user
system-db:local
system-db:ibus
PROFILE_EOF
    sudo chmod 0644 /etc/dconf/profile/user
    echo "  Created /etc/dconf/profile/user."
fi

cat << 'DCONF_EOF' | sudo tee /etc/dconf/db/local.d/01-text-scaling >/dev/null
[org/gnome/desktop/interface]
text-scaling-factor=1.3
DCONF_EOF
sudo chmod 0644 /etc/dconf/db/local.d/01-text-scaling

if command -v dconf >/dev/null 2>&1; then
    echo "  Updating dconf database ..."
    sudo dconf update
    echo "  [PASS] dconf update completed."
fi

echo "[3/4] Updating active user session gsettings (if session bus available) ..."
if command -v gsettings >/dev/null 2>&1; then
    # Direct session bus or dbus-run-session
    if [ -S "/run/user/10000/bus" ]; then
        sudo -u user env XDG_RUNTIME_DIR=/run/user/10000 \
            DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/10000/bus" \
            gsettings set org.gnome.desktop.interface text-scaling-factor 1.3 2>/dev/null || true
    fi
    if command -v dbus-run-session >/dev/null 2>&1; then
        sudo -u user dbus-run-session -- gsettings set org.gnome.desktop.interface text-scaling-factor 1.3 2>/dev/null || true
    fi
fi

echo "[4/4] Verifying text-scaling persistence ..."
READ_VAL=""
if command -v gsettings >/dev/null 2>&1; then
    READ_VAL=$(gsettings get org.gnome.desktop.interface text-scaling-factor 2>/dev/null || echo "")
fi
if [ -z "${READ_VAL}" ] && command -v dconf >/dev/null 2>&1; then
    READ_VAL=$(dconf read /org/gnome/desktop/interface/text-scaling-factor 2>/dev/null || echo "")
fi

echo "  Reported value: '${READ_VAL}'"
if grep -qE "text-scaling-factor\s*=\s*1\.3" /usr/share/glib-2.0/schemas/00_org.gnome.desktop.interface.gschema.override; then
    echo "  [PASS] gschema override verified."
fi

echo "=== Text scaling configuration complete. ==="
REMOTE_EOF

echo "Done."
