#!/usr/bin/env bash
# Keep the bridge tmux session alive across reboots and network changes.
#
# Designed to be launchd-safe: launchd does NOT inherit your interactive shell
# PATH, so tmux is resolved by absolute path with a Homebrew-prefix fallback.
#
# Install (LaunchAgent) is handled by setup.sh when PERSISTENCE=keepalive.
# Manual alternatives:
#   (crontab -l 2>/dev/null; echo "@reboot $PWD/scripts/keepalive.sh") | crontab -
#   (crontab -l 2>/dev/null; echo "*/5 * * * * $PWD/scripts/keepalive.sh") | crontab -

set -euo pipefail

# ---------------------------------------------------------------------------
# Resolve repo root so config + this script work regardless of cwd (launchd
# runs with an arbitrary working directory).
# ---------------------------------------------------------------------------
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd -P)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/.." >/dev/null 2>&1 && pwd -P)"

LOG_FILE="${HOME}/.tmux-keepalive.log"

log() {
    printf '%s - %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" >>"${LOG_FILE}"
}

# ---------------------------------------------------------------------------
# Load config defensively: bridge.conf if present, else the .example template.
# Provide fallback defaults so a missing key never breaks the script.
# ---------------------------------------------------------------------------
SESSION_NAME="work"
TMUX_SOCKET="bridge"

if [ -f "${REPO_ROOT}/bridge.conf" ]; then
    # shellcheck source=/dev/null
    . "${REPO_ROOT}/bridge.conf"
elif [ -f "${REPO_ROOT}/config/bridge.conf.example" ]; then
    # shellcheck source=/dev/null
    . "${REPO_ROOT}/config/bridge.conf.example"
fi

SESSION_NAME="${SESSION_NAME:-work}"
TMUX_SOCKET="${TMUX_SOCKET:-bridge}"

# ---------------------------------------------------------------------------
# Resolve tmux. launchd has no useful PATH, so prefer command -v but fall back
# to the Homebrew prefix (Apple Silicon /opt/homebrew, Intel /usr/local).
# ---------------------------------------------------------------------------
resolve_bin() {
    # $1 = binary name
    local name="$1" found prefix
    if found="$(command -v "${name}" 2>/dev/null)"; then
        printf '%s\n' "${found}"
        return 0
    fi
    for prefix in /opt/homebrew /usr/local; do
        if [ -x "${prefix}/bin/${name}" ]; then
            printf '%s\n' "${prefix}/bin/${name}"
            return 0
        fi
    done
    # Last resort: ask brew (may itself not be on PATH under launchd).
    if command -v brew >/dev/null 2>&1; then
        prefix="$(brew --prefix 2>/dev/null || true)"
        if [ -n "${prefix}" ] && [ -x "${prefix}/bin/${name}" ]; then
            printf '%s\n' "${prefix}/bin/${name}"
            return 0
        fi
    fi
    return 1
}

if ! TMUX_BIN="$(resolve_bin tmux)"; then
    log "ERROR: tmux not found (checked PATH + Homebrew prefixes)"
    exit 1
fi

# ---------------------------------------------------------------------------
# Build the tmux -L invocation. TMUX_SOCKET=default means share the standard
# socket (omit -L entirely).
# ---------------------------------------------------------------------------
tmux_cmd() {
    if [ "${TMUX_SOCKET}" = "default" ]; then
        "${TMUX_BIN}" "$@"
    else
        "${TMUX_BIN}" -L "${TMUX_SOCKET}" "$@"
    fi
}

# ---------------------------------------------------------------------------
# Idempotent attach-or-create. `new -A -s` attaches if the session exists,
# creates it (detached, here with -d) if it does not. No exists-check needed.
# ---------------------------------------------------------------------------
if tmux_cmd new -A -s "${SESSION_NAME}" -d -c "${HOME}" 2>>"${LOG_FILE}"; then
    log "Ensured tmux session '${SESSION_NAME}' on socket '${TMUX_SOCKET}' (bin: ${TMUX_BIN})"
else
    log "ERROR: failed to ensure tmux session '${SESSION_NAME}' on socket '${TMUX_SOCKET}'"
    exit 1
fi
