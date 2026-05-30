#!/usr/bin/env bash
# setup.sh — apply bridge.conf to this Mac, idempotently.
#
# Running twice is safe: the second run detects already-done steps and changes
# nothing. Every step is guarded and logged with a timestamped line.
#
# Usage:
#   ./scripts/setup.sh                 # run preflight, then apply
#   ./scripts/setup.sh --skip-preflight

set -euo pipefail

# ---------------------------------------------------------------------------
# Args.
# ---------------------------------------------------------------------------
SKIP_PREFLIGHT=false
for arg in "$@"; do
    case "${arg}" in
        --skip-preflight) SKIP_PREFLIGHT=true ;;
        -h|--help)
            printf 'Usage: %s [--skip-preflight]\n' "$0"
            exit 0
            ;;
        *)
            printf 'Unknown argument: %s\n' "${arg}" >&2
            printf 'Usage: %s [--skip-preflight]\n' "$0" >&2
            exit 2
            ;;
    esac
done

# ---------------------------------------------------------------------------
# Locate repo + config.
# ---------------------------------------------------------------------------
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd -P)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/.." >/dev/null 2>&1 && pwd -P)"

log() { printf '%s - %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1"; }
step() { printf '\n==> %s\n' "$1"; }

# ---------------------------------------------------------------------------
# Load config defensively with fallback defaults.
# ---------------------------------------------------------------------------
AUTH_MODE="system-sshd"
ENABLE_MOSH="true"
TMUX_SOCKET="bridge"
TMUX_WINDOW_SIZE="latest"
SECURITY_TIER="standard"
PERSISTENCE="ephemeral"
SESSION_NAME="work"

if [ -f "${REPO_ROOT}/bridge.conf" ]; then
    # shellcheck source=/dev/null
    . "${REPO_ROOT}/bridge.conf"
    log "Loaded config from bridge.conf"
elif [ -f "${REPO_ROOT}/config/bridge.conf.example" ]; then
    # shellcheck source=/dev/null
    . "${REPO_ROOT}/config/bridge.conf.example"
    log "No bridge.conf; loaded defaults from config/bridge.conf.example"
else
    log "No config file found; using built-in defaults"
fi
AUTH_MODE="${AUTH_MODE:-system-sshd}"
ENABLE_MOSH="${ENABLE_MOSH:-true}"
TMUX_SOCKET="${TMUX_SOCKET:-bridge}"
TMUX_WINDOW_SIZE="${TMUX_WINDOW_SIZE:-latest}"
SECURITY_TIER="${SECURITY_TIER:-standard}"
PERSISTENCE="${PERSISTENCE:-ephemeral}"
SESSION_NAME="${SESSION_NAME:-work}"

# Validate the window-size value we are about to template into tmux config.
case "${TMUX_WINDOW_SIZE}" in
    latest|largest) ;;
    *)
        log "WARNING: TMUX_WINDOW_SIZE='${TMUX_WINDOW_SIZE}' invalid; defaulting to 'latest'"
        TMUX_WINDOW_SIZE="latest"
        ;;
esac

# ---------------------------------------------------------------------------
# Binary resolution (Homebrew prefix fallback).
# ---------------------------------------------------------------------------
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

require_brew() {
    if ! command -v brew >/dev/null 2>&1; then
        log "ERROR: Homebrew required but not found. Install from https://brew.sh"
        exit 1
    fi
}

printf '=== Remote Terminal Bridge — setup ===\n'

# ---------------------------------------------------------------------------
# Step 1: preflight (unless skipped).
# ---------------------------------------------------------------------------
step "Preflight"
if [ "${SKIP_PREFLIGHT}" = true ]; then
    log "Skipping preflight (--skip-preflight)"
else
    if "${SCRIPT_DIR}/preflight.sh"; then
        log "Preflight passed"
    else
        log "ERROR: preflight failed. Resolve issues above, or re-run with --skip-preflight."
        exit 1
    fi
fi

# ---------------------------------------------------------------------------
# Step 2: AUTH_MODE — system sshd (Remote Login).
# Use launchctl enable + kickstart (headless-safe). systemsetup needs a TTY.
# ---------------------------------------------------------------------------
step "Authentication (AUTH_MODE=${AUTH_MODE})"
if [ "${AUTH_MODE}" = "system-sshd" ]; then
    if /bin/launchctl print system/com.openssh.sshd >/dev/null 2>&1; then
        log "Remote Login already enabled (com.openssh.sshd loaded) — no change"
    else
        log "Enabling Remote Login via launchctl (sudo required)..."
        if sudo /bin/launchctl enable system/com.openssh.sshd \
            && sudo /bin/launchctl kickstart -k system/com.openssh.sshd; then
            log "Remote Login enabled"
        else
            log "ERROR: failed to enable Remote Login via launchctl"
            log "       (Ensure Full Disk Access / admin rights; do NOT use systemsetup headless.)"
            exit 1
        fi
    fi
elif [ "${AUTH_MODE}" = "tailscale-ssh" ]; then
    log "AUTH_MODE=tailscale-ssh: auth handled by 'tailscale up --ssh' (open-source tailscaled)."
    log "       Run that yourself on the open-source daemon; system sshd is not required."
else
    log "WARNING: unknown AUTH_MODE='${AUTH_MODE}'; skipping auth step"
fi

# ---------------------------------------------------------------------------
# Step 3: mosh (if enabled).
# ---------------------------------------------------------------------------
step "Mobile resilience (ENABLE_MOSH=${ENABLE_MOSH})"
if [ "${ENABLE_MOSH}" = "true" ]; then
    if resolve_bin mosh-server >/dev/null 2>&1; then
        log "mosh-server already installed ($(resolve_bin mosh-server)) — no change"
    else
        require_brew
        log "Installing mosh via Homebrew..."
        brew install mosh
        log "mosh installed"
    fi
else
    log "ENABLE_MOSH=false — skipping mosh"
fi

# ---------------------------------------------------------------------------
# Step 4: tmux (ensure installed).
# ---------------------------------------------------------------------------
step "tmux"
if resolve_bin tmux >/dev/null 2>&1; then
    log "tmux already installed ($(resolve_bin tmux)) — no change"
else
    require_brew
    log "Installing tmux via Homebrew..."
    brew install tmux
    log "tmux installed"
fi
TMUX_BIN="$(resolve_bin tmux)"

# ---------------------------------------------------------------------------
# Step 5: render bridge tmux config + ensure session on the dedicated socket.
# Substitute TMUX_WINDOW_SIZE into ~/.tmux-bridge.conf. Idempotent: only
# rewrite when content differs.
# ---------------------------------------------------------------------------
step "tmux config + session"
SRC_CONF="${REPO_ROOT}/config/tmux.conf"
DST_CONF="${HOME}/.tmux-bridge.conf"

if [ ! -f "${SRC_CONF}" ]; then
    log "ERROR: ${SRC_CONF} missing — cannot render bridge tmux config"
    exit 1
fi

# Template: replace the templated window-size line with the configured value.
RENDERED="$(sed -E "s/^set -g window-size .*/set -g window-size ${TMUX_WINDOW_SIZE}/" "${SRC_CONF}")"

if [ -f "${DST_CONF}" ] && [ "$(cat "${DST_CONF}")" = "${RENDERED}" ]; then
    log "${DST_CONF} already up to date (window-size=${TMUX_WINDOW_SIZE}) — no change"
else
    printf '%s\n' "${RENDERED}" >"${DST_CONF}"
    log "Rendered ${DST_CONF} (window-size=${TMUX_WINDOW_SIZE})"
fi

# tmux invocation honoring TMUX_SOCKET=default (omit -L).
tmux_cmd() {
    if [ "${TMUX_SOCKET}" = "default" ]; then
        "${TMUX_BIN}" "$@"
    else
        "${TMUX_BIN}" -L "${TMUX_SOCKET}" "$@"
    fi
}

# Ensure session (attach-or-create, detached). Idempotent by nature.
if tmux_cmd has-session -t "${SESSION_NAME}" 2>/dev/null; then
    log "tmux session '${SESSION_NAME}' already exists on socket '${TMUX_SOCKET}' — no change"
else
    tmux_cmd -f "${DST_CONF}" new -A -s "${SESSION_NAME}" -d -c "${HOME}"
    log "Created tmux session '${SESSION_NAME}' on socket '${TMUX_SOCKET}'"
fi

# ---------------------------------------------------------------------------
# Step 6: persistence.
# ---------------------------------------------------------------------------
step "Persistence (PERSISTENCE=${PERSISTENCE})"
LAUNCH_AGENT_DIR="${HOME}/Library/LaunchAgents"
LAUNCH_AGENT_LABEL="com.remote-terminal-bridge.keepalive"
LAUNCH_AGENT_PLIST="${LAUNCH_AGENT_DIR}/${LAUNCH_AGENT_LABEL}.plist"
KEEPALIVE_SH="${SCRIPT_DIR}/keepalive.sh"

if [ "${PERSISTENCE}" = "keepalive" ]; then
    mkdir -p "${LAUNCH_AGENT_DIR}"
    NEW_PLIST="$(cat <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>${LAUNCH_AGENT_LABEL}</string>
    <key>ProgramArguments</key>
    <array>
        <string>/bin/bash</string>
        <string>${KEEPALIVE_SH}</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>StartInterval</key>
    <integer>300</integer>
    <key>StandardErrorPath</key>
    <string>${HOME}/.tmux-keepalive.log</string>
</dict>
</plist>
PLIST
)"
    if [ -f "${LAUNCH_AGENT_PLIST}" ] && [ "$(cat "${LAUNCH_AGENT_PLIST}")" = "${NEW_PLIST}" ]; then
        log "LaunchAgent already installed + current (${LAUNCH_AGENT_PLIST}) — no change"
    else
        printf '%s\n' "${NEW_PLIST}" >"${LAUNCH_AGENT_PLIST}"
        # Reload: bootout (ignore failure if not loaded) then bootstrap.
        /bin/launchctl bootout "gui/$(id -u)/${LAUNCH_AGENT_LABEL}" >/dev/null 2>&1 || true
        if /bin/launchctl bootstrap "gui/$(id -u)" "${LAUNCH_AGENT_PLIST}" >/dev/null 2>&1; then
            log "Installed + loaded LaunchAgent ${LAUNCH_AGENT_LABEL}"
        else
            log "Wrote ${LAUNCH_AGENT_PLIST} but launchctl bootstrap failed."
            log "       Load manually: launchctl bootstrap gui/\$(id -u) ${LAUNCH_AGENT_PLIST}"
            log "       Or via cron:   (crontab -l 2>/dev/null; echo \"*/5 * * * * ${KEEPALIVE_SH}\") | crontab -"
        fi
    fi
    log "SECURITY CAVEAT: keepalive across a REBOOT typically implies enabling auto-login,"
    log "       which is a real downgrade (physical access boots straight into a session and"
    log "       interacts with disk encryption). Enable auto-login deliberately, if at all."
else
    log "PERSISTENCE=ephemeral — no daemon installed."
    log "       On connect, (re)create+attach the session with:"
    if [ "${TMUX_SOCKET}" = "default" ]; then
        log "         tmux new -A -s ${SESSION_NAME}"
    else
        log "         tmux -L ${TMUX_SOCKET} new -A -s ${SESSION_NAME}"
    fi
fi

# ---------------------------------------------------------------------------
# Step 7: security tier — pf hardening is owned by scripts/pf-anchor.sh.
# ---------------------------------------------------------------------------
step "Security tier (SECURITY_TIER=${SECURITY_TIER})"
if [ "${SECURITY_TIER}" = "hardened" ]; then
    if [ -x "${SCRIPT_DIR}/pf-anchor.sh" ]; then
        log "Applying pf hardening via scripts/pf-anchor.sh (sudo required)..."
        if sudo "${SCRIPT_DIR}/pf-anchor.sh"; then
            log "pf hardening applied"
        else
            log "WARNING: scripts/pf-anchor.sh returned non-zero — review pf state manually"
        fi
    else
        log "SECURITY_TIER=hardened but scripts/pf-anchor.sh not present/executable."
        log "       That script is owned by the security hardening pass; install it, then re-run setup."
    fi
else
    log "SECURITY_TIER=standard — relying on key-only SSH + tailnet ACLs + macOS app firewall."
    log "       Tighten tailnet ACLs to restrict WHICH devices may reach SSH/mosh (highest-leverage control)."
fi

# ---------------------------------------------------------------------------
# Summary.
# ---------------------------------------------------------------------------
step "Done — summary"
printf 'Applied configuration:\n'
printf '  AUTH_MODE=%s  ENABLE_MOSH=%s  SECURITY_TIER=%s  PERSISTENCE=%s\n' \
    "${AUTH_MODE}" "${ENABLE_MOSH}" "${SECURITY_TIER}" "${PERSISTENCE}"
printf '  tmux socket=%s  session=%s  window-size=%s\n' \
    "${TMUX_SOCKET}" "${SESSION_NAME}" "${TMUX_WINDOW_SIZE}"
printf '\nAttach from your phone:\n'

if [ "${TMUX_SOCKET}" = "default" ]; then
    ATTACH="tmux attach -t ${SESSION_NAME}"
else
    ATTACH="tmux -L ${TMUX_SOCKET} attach -t ${SESSION_NAME}"
fi

if [ "${ENABLE_MOSH}" = "true" ]; then
    printf '  mosh %s@<tailscale-ip> -- %s\n' "$(whoami)" "${ATTACH}"
    printf '  (or plain SSH:)  ssh %s@<tailscale-ip> -t "%s"\n' "$(whoami)" "${ATTACH}"
else
    printf '  ssh %s@<tailscale-ip> -t "%s"\n' "$(whoami)" "${ATTACH}"
fi
printf '\nGet <tailscale-ip> with: ./scripts/tailscale-status.sh\n'
