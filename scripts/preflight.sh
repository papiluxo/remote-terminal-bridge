#!/usr/bin/env bash
# preflight.sh — read-only host + config checker for the Remote Terminal Bridge.
#
# Mutates NOTHING. Exits 0 if all checks pass, non-zero if any hard check fails.
# Warnings (⚠) do not fail the run; failures (✗) do.
#
# Usage:  ./scripts/preflight.sh

set -euo pipefail

# ---------------------------------------------------------------------------
# Locate repo + config.
# ---------------------------------------------------------------------------
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd -P)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/.." >/dev/null 2>&1 && pwd -P)"

# ---------------------------------------------------------------------------
# Reporting helpers. FAIL_COUNT accumulates hard failures.
# ---------------------------------------------------------------------------
FAIL_COUNT=0
WARN_COUNT=0

ok()   { printf '  \xe2\x9c\x93 %s\n' "$1"; }                       # ✓
warn() { printf '  \xe2\x9a\xa0 %s\n' "$1"; WARN_COUNT=$((WARN_COUNT + 1)); }   # ⚠
fail() { printf '  \xe2\x9c\x97 %s\n' "$1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }   # ✗
hint() { printf '      -> %s\n' "$1"; }
section() { printf '\n[ %s ]\n' "$1"; }

# ---------------------------------------------------------------------------
# Load config defensively (bridge.conf, else .example) with fallback defaults.
# ---------------------------------------------------------------------------
AUTH_MODE="system-sshd"
ENABLE_MOSH="true"
TMUX_SOCKET="bridge"
TMUX_WINDOW_SIZE="latest"
SECURITY_TIER="standard"
PERSISTENCE="ephemeral"
SESSION_NAME="work"

CONFIG_SOURCE=""
if [ -f "${REPO_ROOT}/bridge.conf" ]; then
    CONFIG_SOURCE="${REPO_ROOT}/bridge.conf"
elif [ -f "${REPO_ROOT}/config/bridge.conf.example" ]; then
    CONFIG_SOURCE="${REPO_ROOT}/config/bridge.conf.example"
fi
if [ -n "${CONFIG_SOURCE}" ]; then
    # shellcheck source=/dev/null
    . "${CONFIG_SOURCE}"
fi
AUTH_MODE="${AUTH_MODE:-system-sshd}"
ENABLE_MOSH="${ENABLE_MOSH:-true}"
TMUX_SOCKET="${TMUX_SOCKET:-bridge}"
TMUX_WINDOW_SIZE="${TMUX_WINDOW_SIZE:-latest}"
SECURITY_TIER="${SECURITY_TIER:-standard}"
PERSISTENCE="${PERSISTENCE:-ephemeral}"
SESSION_NAME="${SESSION_NAME:-work}"

# Homebrew prefix helper (Apple Silicon / Intel).
brew_prefix() {
    if command -v brew >/dev/null 2>&1; then
        brew --prefix 2>/dev/null && return 0
    fi
    for p in /opt/homebrew /usr/local; do
        [ -d "${p}/bin" ] && { printf '%s\n' "${p}"; return 0; }
    done
    return 1
}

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

in_set() {
    # $1 = value, rest = allowed values
    local needle="$1"; shift
    local v
    for v in "$@"; do
        [ "${needle}" = "${v}" ] && return 0
    done
    return 1
}

printf '=== Remote Terminal Bridge — preflight ===\n'

# ---------------------------------------------------------------------------
# 0. OS + Homebrew
# ---------------------------------------------------------------------------
section "Platform"
if [ "$(uname -s)" = "Darwin" ]; then
    ok "macOS detected ($(sw_vers -productVersion 2>/dev/null || echo 'version unknown'))"
else
    fail "Not macOS (uname=$(uname -s)). This bridge targets macOS hosts."
fi

if command -v brew >/dev/null 2>&1; then
    ok "Homebrew present ($(brew_prefix 2>/dev/null || echo '?'))"
else
    fail "Homebrew not found"
    hint "Install: /bin/bash -c \"\$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\""
fi

# ---------------------------------------------------------------------------
# 1. Tailscale variant detection (§1)
#    GUI/App Store ("macsys"/standalone app) vs open-source tailscaled.
#    tailscale-ssh requires the open-source daemon.
# ---------------------------------------------------------------------------
section "Tailscale variant (§1)"
TS_GUI_APP="/Applications/Tailscale.app"
TS_VARIANT="unknown"
TS_CLI=""

# Open-source CLI is a real binary on PATH / Homebrew prefix.
if TS_CLI="$(resolve_bin tailscale)"; then
    : # found a tailscale CLI binary
else
    TS_CLI=""
fi
HAVE_TAILSCALED=false
if resolve_bin tailscaled >/dev/null 2>&1; then
    HAVE_TAILSCALED=true
fi

if [ -d "${TS_GUI_APP}" ] && [ -z "${TS_CLI}" ] && [ "${HAVE_TAILSCALED}" = false ]; then
    TS_VARIANT="gui"
    ok "Tailscale GUI app detected (${TS_GUI_APP})"
elif { [ -n "${TS_CLI}" ] || [ "${HAVE_TAILSCALED}" = true ]; } && [ ! -d "${TS_GUI_APP}" ]; then
    TS_VARIANT="open-source"
    ok "Open-source tailscaled detected (${TS_CLI:-tailscaled on PATH})"
elif [ -d "${TS_GUI_APP}" ] && { [ -n "${TS_CLI}" ] || [ "${HAVE_TAILSCALED}" = true ]; }; then
    # Both present — the GUI ships a CLI too; treat as GUI unless tailscaled is
    # an independent Homebrew/open-source daemon.
    if [ "${HAVE_TAILSCALED}" = true ]; then
        TS_VARIANT="open-source"
        ok "Open-source tailscaled present alongside GUI app — treating as open-source"
    else
        TS_VARIANT="gui"
        warn "Tailscale GUI app present (CLI is the app's bundled binary, not open-source daemon)"
    fi
else
    TS_VARIANT="absent"
    warn "Tailscale not detected (no GUI app, no tailscale/tailscaled binary)"
    hint "Open-source daemon (needed for tailscale-ssh): brew install tailscale"
    hint "Or GUI app: https://tailscale.com/download/macos"
fi

# Does this build support `tailscale up --ssh`? Only meaningful for open-source.
TS_SSH_SUPPORTED=false
if [ -n "${TS_CLI}" ]; then
    if "${TS_CLI}" up --help 2>&1 | grep -q -- '--ssh'; then
        TS_SSH_SUPPORTED=true
    fi
fi

# ---------------------------------------------------------------------------
# 2. Validate bridge.conf values + AUTH_MODE/variant interaction.
# ---------------------------------------------------------------------------
section "Config validation"
if [ -n "${CONFIG_SOURCE}" ]; then
    ok "Config loaded from ${CONFIG_SOURCE#"${REPO_ROOT}"/}"
else
    warn "No bridge.conf or config/bridge.conf.example found — using built-in defaults"
fi

if in_set "${AUTH_MODE}" system-sshd tailscale-ssh; then
    ok "AUTH_MODE=${AUTH_MODE}"
else
    fail "AUTH_MODE='${AUTH_MODE}' invalid (allowed: system-sshd, tailscale-ssh)"
fi

if in_set "${ENABLE_MOSH}" true false; then
    ok "ENABLE_MOSH=${ENABLE_MOSH}"
else
    fail "ENABLE_MOSH='${ENABLE_MOSH}' invalid (allowed: true, false)"
fi

if in_set "${TMUX_WINDOW_SIZE}" latest largest; then
    ok "TMUX_WINDOW_SIZE=${TMUX_WINDOW_SIZE}"
else
    fail "TMUX_WINDOW_SIZE='${TMUX_WINDOW_SIZE}' invalid (allowed: latest, largest)"
fi

if in_set "${SECURITY_TIER}" standard hardened; then
    ok "SECURITY_TIER=${SECURITY_TIER}"
else
    fail "SECURITY_TIER='${SECURITY_TIER}' invalid (allowed: standard, hardened)"
fi

if in_set "${PERSISTENCE}" ephemeral keepalive; then
    ok "PERSISTENCE=${PERSISTENCE}"
else
    fail "PERSISTENCE='${PERSISTENCE}' invalid (allowed: ephemeral, keepalive)"
fi

if [ -n "${TMUX_SOCKET}" ]; then
    ok "TMUX_SOCKET=${TMUX_SOCKET}"
else
    fail "TMUX_SOCKET is empty (set a name, or the literal word 'default')"
fi

if [ -n "${SESSION_NAME}" ]; then
    ok "SESSION_NAME=${SESSION_NAME}"
else
    fail "SESSION_NAME is empty"
fi

# AUTH_MODE=tailscale-ssh on a GUI variant must fail loudly.
if [ "${AUTH_MODE}" = "tailscale-ssh" ]; then
    if [ "${TS_VARIANT}" = "gui" ]; then
        fail "AUTH_MODE=tailscale-ssh requires the OPEN-SOURCE tailscaled, but this host runs the GUI / App Store Tailscale app."
        hint "tailscale-ssh ('tailscale up --ssh') is NOT available on the GUI build."
        hint "Either: (a) set AUTH_MODE=system-sshd, or"
        hint "        (b) install the open-source daemon: brew install tailscale"
    elif [ "${TS_VARIANT}" = "absent" ]; then
        fail "AUTH_MODE=tailscale-ssh but no Tailscale installation detected."
        hint "Install the open-source daemon: brew install tailscale"
    elif [ "${TS_SSH_SUPPORTED}" = false ]; then
        warn "AUTH_MODE=tailscale-ssh: could not confirm 'tailscale up --ssh' is supported by this CLI."
        hint "Verify with: tailscale up --help | grep -- --ssh"
    else
        ok "AUTH_MODE=tailscale-ssh supported (open-source tailscaled with --ssh)"
    fi
fi

# ---------------------------------------------------------------------------
# 3. Presence checks: mosh (if enabled), tmux, pfctl (if hardened).
# ---------------------------------------------------------------------------
section "Required binaries"
if resolve_bin tmux >/dev/null 2>&1; then
    ok "tmux present ($(resolve_bin tmux))"
else
    fail "tmux not found"
    hint "Install: brew install tmux"
fi

if [ "${ENABLE_MOSH}" = "true" ]; then
    if resolve_bin mosh-server >/dev/null 2>&1; then
        ok "mosh-server present ($(resolve_bin mosh-server))"
    else
        fail "ENABLE_MOSH=true but mosh-server not found"
        hint "Install: brew install mosh"
    fi
else
    ok "mosh disabled (ENABLE_MOSH=false) — skipping mosh check"
fi

if [ "${SECURITY_TIER}" = "hardened" ]; then
    if command -v pfctl >/dev/null 2>&1 || [ -x /sbin/pfctl ]; then
        ok "pfctl present (required for hardened tier)"
    else
        fail "SECURITY_TIER=hardened but pfctl not found"
        hint "pfctl ships with macOS at /sbin/pfctl — unexpected if missing."
    fi
else
    ok "SECURITY_TIER=standard — pf packet filter not required"
fi

# ---------------------------------------------------------------------------
# 4. SSH posture note (informational; not a hard check here).
#    macOS sshd is socket-activated by launchd. ListenAddress in sshd_config
#    does NOT restrict the interface under socket activation — interface
#    restriction must come from pf or tailnet ACLs.
# ---------------------------------------------------------------------------
section "SSH posture (informational)"
if [ "${AUTH_MODE}" = "system-sshd" ]; then
    if /bin/launchctl print system/com.openssh.sshd >/dev/null 2>&1; then
        ok "system sshd service is loaded (com.openssh.sshd)"
    else
        warn "system sshd service not loaded — Remote Login may be off (setup.sh will enable it)"
    fi
fi
warn "macOS note: ListenAddress in sshd_config does NOT restrict the interface under launchd socket activation."
hint "Interface restriction must come from pf (hardened tier) or tailnet ACLs (standard tier)."

# ---------------------------------------------------------------------------
# Effective config summary.
# ---------------------------------------------------------------------------
section "Effective config"
printf '  AUTH_MODE        = %s\n'  "${AUTH_MODE}"
printf '  ENABLE_MOSH      = %s\n'  "${ENABLE_MOSH}"
printf '  TMUX_SOCKET      = %s\n'  "${TMUX_SOCKET}"
printf '  TMUX_WINDOW_SIZE = %s\n'  "${TMUX_WINDOW_SIZE}"
printf '  SECURITY_TIER    = %s\n'  "${SECURITY_TIER}"
printf '  PERSISTENCE      = %s\n'  "${PERSISTENCE}"
printf '  SESSION_NAME     = %s\n'  "${SESSION_NAME}"
printf '  Tailscale variant= %s\n'  "${TS_VARIANT}"

# ---------------------------------------------------------------------------
# Verdict.
# ---------------------------------------------------------------------------
section "Result"
if [ "${FAIL_COUNT}" -eq 0 ]; then
    printf '  All hard checks passed (%d warning(s)).\n' "${WARN_COUNT}"
    exit 0
else
    printf '  %d failure(s), %d warning(s). Resolve failures before running setup.sh.\n' \
        "${FAIL_COUNT}" "${WARN_COUNT}"
    exit 1
fi
