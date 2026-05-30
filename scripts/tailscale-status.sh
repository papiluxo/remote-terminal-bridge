#!/usr/bin/env bash
# Debug Tailscale and SSH connectivity for the Remote Terminal Bridge.
# Usage: ./scripts/tailscale-status.sh [verbose]

set -euo pipefail

VERBOSE="${1:-0}"

# ---------------------------------------------------------------------------
# Locate repo + load config defensively (bridge.conf, else .example).
# ---------------------------------------------------------------------------
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd -P)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/.." >/dev/null 2>&1 && pwd -P)"

AUTH_MODE="system-sshd"
TMUX_SOCKET="bridge"
SESSION_NAME="work"

if [ -f "${REPO_ROOT}/bridge.conf" ]; then
    # shellcheck source=/dev/null
    . "${REPO_ROOT}/bridge.conf"
elif [ -f "${REPO_ROOT}/config/bridge.conf.example" ]; then
    # shellcheck source=/dev/null
    . "${REPO_ROOT}/config/bridge.conf.example"
fi
AUTH_MODE="${AUTH_MODE:-system-sshd}"
TMUX_SOCKET="${TMUX_SOCKET:-bridge}"
SESSION_NAME="${SESSION_NAME:-work}"

resolve_bin() {
    local name="$1" found prefix
    if found="$(command -v "${name}" 2>/dev/null)"; then
        printf '%s\n' "${found}"; return 0
    fi
    for prefix in /opt/homebrew /usr/local; do
        [ -x "${prefix}/bin/${name}" ] && { printf '%s\n' "${prefix}/bin/${name}"; return 0; }
    done
    return 1
}

# tmux invocation honoring TMUX_SOCKET=default (omit -L).
tmux_cmd() {
    if [ "${TMUX_SOCKET}" = "default" ]; then
        "${TMUX_BIN}" "$@"
    else
        "${TMUX_BIN}" -L "${TMUX_SOCKET}" "$@"
    fi
}

echo "=== Remote Terminal Bridge Diagnostic ==="
echo ""

# ============================================================================
# 0. EFFECTIVE CONFIG + TAILSCALE VARIANT DETECTION
# ============================================================================
echo "[ Config ]"
echo "  AUTH_MODE    : ${AUTH_MODE}"
echo "  TMUX_SOCKET  : ${TMUX_SOCKET}"
echo "  SESSION_NAME : ${SESSION_NAME}"

# Detect GUI (App Store / standalone app) vs open-source tailscaled.
TS_GUI_APP="/Applications/Tailscale.app"
TS_GUI_BIN="${TS_GUI_APP}/Contents/MacOS/Tailscale"
TS_CLI=""
if TS_CLI="$(resolve_bin tailscale)"; then :; else TS_CLI=""; fi
HAVE_TAILSCALED=false
if resolve_bin tailscaled >/dev/null 2>&1; then HAVE_TAILSCALED=true; fi

TS_VARIANT="unknown"
if [ "${HAVE_TAILSCALED}" = true ]; then
    TS_VARIANT="open-source"
elif [ -n "${TS_CLI}" ] && [ ! -d "${TS_GUI_APP}" ]; then
    TS_VARIANT="open-source"
elif [ -d "${TS_GUI_APP}" ]; then
    TS_VARIANT="gui"
else
    TS_VARIANT="absent"
fi
echo "  Tailscale    : ${TS_VARIANT} variant"
echo ""

# ============================================================================
# 1. TAILSCALE CHECK
# ============================================================================
echo "[ Tailscale Status ]"

# Pick the right CLI: open-source binary if present, else the GUI app's binary.
TAILSCALE_BIN=""
if [ -n "${TS_CLI}" ]; then
    TAILSCALE_BIN="${TS_CLI}"
elif [ -x "${TS_GUI_BIN}" ]; then
    TAILSCALE_BIN="${TS_GUI_BIN}"
fi

if [ -z "${TAILSCALE_BIN}" ]; then
    echo "✗ Tailscale CLI not found (no open-source binary, no GUI app)"
    echo "  Install (open-source): brew install tailscale"
    echo "  Install (GUI):         https://tailscale.com/download/macos"
    exit 1
fi

TAILSCALE_STATUS="$("${TAILSCALE_BIN}" status 2>/dev/null || echo "FAILED")"

if [ "${TAILSCALE_STATUS}" = "FAILED" ]; then
    echo "✗ Tailscale daemon not running"
    echo "  Start: ${TAILSCALE_BIN} up"
    exit 1
fi

TAILSCALE_IP="$(echo "${TAILSCALE_STATUS}" | grep -E "100\." | awk '{print $1}' | head -1)"
if [ -z "${TAILSCALE_IP}" ]; then
    echo "✗ Tailscale not connected or no IP assigned"
    echo "${TAILSCALE_STATUS}"
    exit 1
fi

echo "✓ Tailscale running (${TS_VARIANT} variant)"
echo "  CLI:      ${TAILSCALE_BIN}"
echo "  Local IP: ${TAILSCALE_IP}"

if [ "${VERBOSE}" = "verbose" ] || [ "${VERBOSE}" = "1" ]; then
    echo ""
    "${TAILSCALE_BIN}" status --verbose | head -20
fi

# ============================================================================
# 2. SSH CHECK
# ============================================================================
echo ""
echo "[ SSH Status ]"

if [ "${AUTH_MODE}" = "tailscale-ssh" ]; then
    echo "  AUTH_MODE=tailscale-ssh — system sshd not required (auth via tailnet)."
    if "${TAILSCALE_BIN}" status 2>/dev/null | grep -qi "ssh"; then
        echo "✓ Tailscale SSH appears advertised"
    else
        echo "⚠ Could not confirm Tailscale SSH is enabled (run: tailscale up --ssh)"
    fi
else
    # system-sshd: prefer launchctl print presence over systemsetup (no TTY needed).
    if /bin/launchctl print system/com.openssh.sshd >/dev/null 2>&1; then
        echo "✓ system sshd service loaded (com.openssh.sshd)"
    else
        echo "✗ system sshd service not loaded"
        echo "  Enable: sudo launchctl enable system/com.openssh.sshd && \\"
        echo "          sudo launchctl kickstart -k system/com.openssh.sshd"
    fi

    if pgrep -x sshd >/dev/null 2>&1; then
        echo "✓ sshd process running"
    else
        echo "⚠ no sshd process seen (it is socket-activated; spawns on first connection)"
    fi

    if netstat -an 2>/dev/null | grep -q "LISTEN.*\.22 "; then
        echo "✓ Something listening on port 22"
    else
        echo "⚠ Port 22 not shown as LISTEN (socket activation may defer the listener)"
    fi
fi

# ============================================================================
# 3. SSH KEY CHECK
# ============================================================================
echo ""
echo "[ SSH Key Status ]"

if [ -f "${HOME}/.ssh/id_ed25519" ]; then
    echo "✓ Ed25519 key found"
else
    echo "⚠ Ed25519 key not found"
fi

if [ -f "${HOME}/.ssh/authorized_keys" ]; then
    echo "✓ authorized_keys file found"
    KEY_COUNT="$(grep -cve '^[[:space:]]*$' "${HOME}/.ssh/authorized_keys" || true)"
    echo "  Keys in authorized_keys: ${KEY_COUNT}"

    if [ -f "${HOME}/.ssh/id_ed25519.pub" ]; then
        PUBLIC_KEY_BODY="$(awk '{print $2}' "${HOME}/.ssh/id_ed25519.pub")"
        if grep -qF "${PUBLIC_KEY_BODY}" "${HOME}/.ssh/authorized_keys"; then
            echo "✓ Local Ed25519 public key is authorized"
        else
            echo "⚠ Local Ed25519 public key NOT in authorized_keys"
        fi
    fi

    PERMS="$(stat -f '%Lp' "${HOME}/.ssh/authorized_keys" 2>/dev/null || echo '???')"
    if [ "${PERMS}" = "600" ]; then
        echo "✓ authorized_keys permissions correct (600)"
    else
        echo "⚠ authorized_keys permissions ${PERMS} (should be 600)"
        echo "  Fix: chmod 600 ~/.ssh/authorized_keys"
    fi
else
    echo "✗ authorized_keys file not found"
    echo "  Create: cat ~/.ssh/id_ed25519.pub >> ~/.ssh/authorized_keys"
fi

# ============================================================================
# 4. TMUX CHECK (on the dedicated bridge socket)
# ============================================================================
echo ""
echo "[ TMUX Status ]"

if ! TMUX_BIN="$(resolve_bin tmux)"; then
    echo "✗ tmux not installed"
    echo "  Install: brew install tmux"
    exit 1
fi

echo "✓ tmux installed: $("${TMUX_BIN}" -V)"
echo "  Socket: ${TMUX_SOCKET}"

if SESSION_LIST="$(tmux_cmd list-sessions 2>/dev/null)" && [ -n "${SESSION_LIST}" ]; then
    SESSION_COUNT="$(printf '%s\n' "${SESSION_LIST}" | grep -c .)"
    echo "✓ tmux sessions on socket '${TMUX_SOCKET}': ${SESSION_COUNT}"
    printf '%s\n' "${SESSION_LIST}"
else
    echo "⚠ No tmux sessions on socket '${TMUX_SOCKET}'"
    if [ "${TMUX_SOCKET}" = "default" ]; then
        echo "  Create: tmux new -A -s ${SESSION_NAME}"
    else
        echo "  Create: tmux -L ${TMUX_SOCKET} new -A -s ${SESSION_NAME}"
    fi
fi

# ============================================================================
# 5. CONNECTIVITY TEST
# ============================================================================
echo ""
echo "[ Connectivity Test ]"
echo "Testing SSH connection to ${TAILSCALE_IP}..."

USERNAME="$(whoami)"
TIMEOUT=5

if [ "${AUTH_MODE}" = "tailscale-ssh" ]; then
    echo "  (AUTH_MODE=tailscale-ssh — key check skipped; auth is via tailnet)"
fi

if timeout "${TIMEOUT}" ssh -q -o StrictHostKeyChecking=accept-new -o ConnectTimeout=3 \
    "${USERNAME}@${TAILSCALE_IP}" "echo 'SSH connection OK'" 2>/dev/null; then
    echo "✓ SSH connection to ${TAILSCALE_IP} succeeded"
else
    echo "✗ SSH connection to ${TAILSCALE_IP} failed"
    echo "  Try: ssh -vv ${USERNAME}@${TAILSCALE_IP}"
fi

# ============================================================================
# 6. SUMMARY
# ============================================================================
echo ""
echo "=== Summary ==="
echo "Tailscale variant: ${TS_VARIANT}"
echo "Tailscale IP:      ${TAILSCALE_IP}"
echo "AUTH_MODE:         ${AUTH_MODE}"
echo "tmux socket:       ${TMUX_SOCKET}"
echo "tmux session:      ${SESSION_NAME}"
echo ""
echo "Next steps:"
echo "1. Add ${TAILSCALE_IP} to your phone SSH client as a host"
if [ "${AUTH_MODE}" != "tailscale-ssh" ]; then
    echo "2. Copy private key (cat ~/.ssh/id_ed25519) to the client"
fi
if [ "${TMUX_SOCKET}" = "default" ]; then
    echo "3. Connect, then: tmux attach -t ${SESSION_NAME}"
else
    echo "3. Connect, then: tmux -L ${TMUX_SOCKET} attach -t ${SESSION_NAME}"
fi
