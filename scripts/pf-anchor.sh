#!/usr/bin/env bash
# =============================================================================
# pf-anchor.sh — SECURITY_TIER=hardened packet-filter anchor for Remote Terminal Bridge
#
# PURPOSE:
#   Pins SSH (TCP 22) and mosh (UDP 60000-61000) to the Tailscale tunnel
#   interface, blocking the same ports arriving on physical interfaces.
#   This is anti-spoofing defense-in-depth on top of the Tailscale ACL layer.
#
# USAGE:
#   sudo ./scripts/pf-anchor.sh [apply|status|disable]
#
#   apply    (default) — load the anchor rules and enable pf (refcounted)
#   status   — show whether the anchor is active and display its rules
#   disable  — release this script's refcount token cleanly
#
# INVOCATION FROM setup.sh:
#   if [ "${SECURITY_TIER:-standard}" = "hardened" ]; then
#       sudo ./scripts/pf-anchor.sh apply
#   fi
#
# =============================================================================
#
# *** CRITICAL SAFETY NOTES — READ BEFORE MODIFYING ***
#
# 1. REFERENCE-COUNTED pfctl — NEVER use pfctl -e / -d / -F
#    macOS pf is reference-counted: multiple consumers (Little Snitch, mDNSResponder,
#    VPN software, com.apple.internet-sharing, etc.) each hold a refcount obtained via
#    `pfctl -E`. Calling `pfctl -d` (force-disable) or `pfctl -F all` (flush) releases
#    ALL counts simultaneously, clobbering the OS firewall and crashing other consumers.
#    INSTEAD:
#      - Enable: `pfctl -E`           — increments refcount, prints a token to stderr
#      - Release: `pfctl -X <token>`  — decrements OUR refcount only; others unaffected
#    The token is an integer the kernel hands back per-enable. Store it; use it to
#    release. If we crash between enable and release, the kernel cleans up on exit.
#    `pfctl -s References` shows the current refcount.
#
# 2. NAMED ANCHOR — never rewrite /etc/pf.conf
#    We use a named anchor "com.remotebridge" loaded from a dedicated rules file.
#    The anchor is APPENDED to the ruleset that pf reloads — we never flush or
#    reorder the existing /etc/pf.conf anchors (com.apple.*, littlesnitch, etc.).
#    The anchor line AND the `load anchor ... from` line must both appear in the
#    reloaded ruleset. A pf daemon must reload the full ruleset (pfctl -f) for
#    a new anchor to be consulted at all — just loading rules into the anchor's
#    namespace alone is not enough.
#
# 3. ROOT-SCRIPT HYGIENE
#    This script must be run with `sudo` — it calls /sbin/pfctl (root-owned).
#    WARNING: because this file lives in a user-writable repo directory, it must
#    NOT be trusted or auto-executed by root without deliberate `sudo` invocation.
#    A privilege-escalation scenario (CWE-426 / CWE-427): if a user-writable script
#    is placed on a root-owned execution path (e.g., /etc/periodic/, /usr/local/sbin/
#    a root LaunchDaemon), a compromised user account can escalate to root by replacing
#    the script. Mitigation: only invoke this script explicitly via `sudo`, and do not
#    install it into any root-owned automatic execution path from a user-writable
#    location. If long-term persistence is needed, copy the script to a
#    root-only-writable path first (e.g., sudo cp scripts/pf-anchor.sh /usr/local/sbin/).
#
# 4. FAIL-CLOSED DESIGN
#    If the Tailscale tunnel interface cannot be determined, the script exits
#    without installing any rules. An overbroad rule (allowing on all interfaces)
#    would defeat the purpose of this tier.
#
# =============================================================================

set -euo pipefail

# ---------------------------------------------------------------------------
# Require root
# ---------------------------------------------------------------------------
if [ "$(id -u)" -ne 0 ]; then
    printf '[ERROR] pf-anchor.sh must be run as root.\n' >&2
    printf '  Usage: sudo ./scripts/pf-anchor.sh [apply|status|disable]\n' >&2
    exit 1
fi

# ---------------------------------------------------------------------------
# Config loading — bridge.conf → config/bridge.conf.example → hardcoded defaults.
# ---------------------------------------------------------------------------
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd -P)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/.." >/dev/null 2>&1 && pwd -P)"

if [ -f "${REPO_ROOT}/bridge.conf" ]; then
    # shellcheck source=/dev/null
    . "${REPO_ROOT}/bridge.conf"
elif [ -f "${REPO_ROOT}/config/bridge.conf.example" ]; then
    # shellcheck source=/dev/null
    . "${REPO_ROOT}/config/bridge.conf.example"
fi

# ---------------------------------------------------------------------------
# Constants
# ---------------------------------------------------------------------------
PFCTL=/sbin/pfctl
ANCHOR_NAME="com.remotebridge"
ANCHOR_RULES_FILE="/etc/pf.anchors/${ANCHOR_NAME}"
TOKEN_FILE="/var/run/pf-remotebridge.token"

# Port ranges pinned to the tunnel interface
SSH_PORT=22
MOSH_PORT_START=60000
MOSH_PORT_END=61000

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
err()  { printf '[ERROR] %s\n' "$*" >&2; }
info() { printf '  %s\n' "$*"; }
die()  { err "$*"; exit 1; }

# ---------------------------------------------------------------------------
# Detect the active Tailscale tunnel interface.
#
# HOW TAILSCALE NAMES ITS TUNNEL:
#   macOS Tailscale uses a utun* interface (userspace TUN). The exact index
#   (utun0, utun1, ...) is assigned by the kernel at startup and can change
#   across reboots depending on which process claims interfaces first.
#
# DETECTION STRATEGY (in order of reliability):
#   1. `tailscale debug netcheck` / `tailscale ip` — requires the Tailscale
#      CLI, tells us the tailnet IP; we cross-reference ifconfig to get utun*.
#   2. ifconfig: look for utun* interfaces whose inet address is in the
#      Tailscale CGNAT range 100.64.0.0/10 (RFC 6598).
#   3. netstat -rn: check which utun* carries the route to 100.64.0.0/10.
#
# We use approach 2 as the primary (no CLI dependency, works on both GUI and
# open-source Tailscale builds). Approach 3 is the fallback.
#
# FAIL-CLOSED: if we cannot identify the tunnel interface with confidence,
# we exit without installing any rules. Overbroad rules (e.g., blocking on
# all interfaces without specifying the tunnel) could break legitimate traffic.
# ---------------------------------------------------------------------------
detect_tailscale_utun() {
    local iface

    # Strategy A: find a utun* interface carrying a 100.64/10 address.
    # ifconfig output on macOS: "utun3: flags=... \n\tinet 100.64.x.x ..."
    # We pair interface names with their inet addresses by scanning line by line.
    local current_iface=""
    while IFS= read -r line; do
        # Match interface header: word followed by colon at start of line
        if printf '%s\n' "${line}" | grep -qE '^[a-z][a-z0-9]+:'; then
            current_iface="$(printf '%s\n' "${line}" | cut -d: -f1)"
        fi
        # Match a 100.64/10 address (100.64.0.0 – 100.127.255.255)
        if printf '%s\n' "${line}" | grep -qE 'inet 100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.'; then
            # Confirm it's a utun interface
            case "${current_iface}" in
                utun*)
                    iface="${current_iface}"
                    break
                    ;;
            esac
        fi
    done < <(ifconfig 2>/dev/null)

    if [ -n "${iface:-}" ]; then
        printf '%s\n' "${iface}"
        return 0
    fi

    # Strategy B: check routing table for 100.64/10
    local route_iface
    route_iface="$(netstat -rn 2>/dev/null \
        | awk '/^100\.64/ {print $NF}' \
        | grep -E '^utun' \
        | head -1 || true)"

    if [ -n "${route_iface}" ]; then
        printf '%s\n' "${route_iface}"
        return 0
    fi

    return 1
}

# ---------------------------------------------------------------------------
# Write the anchor's rules file.
#
# RULE LOGIC:
#   pass in  quick on <utun> proto tcp to port 22      — allow SSH from tunnel
#   pass in  quick on <utun> proto udp to port 60000:61000 — allow mosh from tunnel
#   block in quick on <physical>  proto tcp to port 22     — block SSH on physical
#   block in quick on <physical>  proto udp to port 60000:61000 -- block mosh on physical
#
# "quick" means the first matching rule wins (stop processing).
# We enumerate physical interfaces (en*, bridge*, etc.) explicitly rather
# than using a catch-all, to avoid accidentally blocking loopback or other
# needed interfaces.
#
# NOTE: These rules live in the named anchor's namespace and only affect
# traffic that reaches this anchor. They do not touch com.apple.* anchors.
# ---------------------------------------------------------------------------
write_anchor_rules() {
    local tunnel_iface="${1}"

    # Enumerate physical interfaces to block on.
    # We list en* (Ethernet/Wi-Fi), bridge* (Ethernet bridging), and
    # awdl* (Apple Wireless Direct Link — AirDrop). We do NOT block on lo*
    # (loopback) or utun* (other tunnel interfaces beyond ours).
    local phys_ifaces
    phys_ifaces="$(ifconfig -l 2>/dev/null \
        | tr ' ' '\n' \
        | grep -E '^(en|bridge|awdl)[0-9]+' \
        | tr '\n' ' ' \
        | sed 's/ *$//')"

    # Build the rules file.
    {
        printf '# Remote Terminal Bridge — pf anchor "%s"\n' "${ANCHOR_NAME}"
        printf '# Generated by pf-anchor.sh — do not edit by hand.\n'
        printf '# Pins SSH+mosh to the Tailscale tunnel (%s), blocks on physical interfaces.\n\n' \
            "${tunnel_iface}"

        # PASS on the tunnel interface
        printf '# Allow SSH and mosh only from the Tailscale tunnel interface\n'
        printf 'pass in quick on %s proto tcp to port %d\n' "${tunnel_iface}" "${SSH_PORT}"
        printf 'pass in quick on %s proto udp to port %d:%d\n' \
            "${tunnel_iface}" "${MOSH_PORT_START}" "${MOSH_PORT_END}"

        # BLOCK on physical interfaces
        if [ -n "${phys_ifaces}" ]; then
            printf '\n# Block SSH and mosh arriving on physical interfaces (anti-spoofing)\n'
            for iface in ${phys_ifaces}; do
                printf 'block in quick on %s proto tcp to port %d\n' "${iface}" "${SSH_PORT}"
                printf 'block in quick on %s proto udp to port %d:%d\n' \
                    "${iface}" "${MOSH_PORT_START}" "${MOSH_PORT_END}"
            done
        fi
    } > "${ANCHOR_RULES_FILE}"
}

# ---------------------------------------------------------------------------
# Build the ruleset to feed into pfctl -f.
#
# We read the current /etc/pf.conf (which may already contain com.apple.*
# anchor references), and APPEND our anchor reference AFTER the existing
# content. We never flush, never reorder existing anchors.
#
# Both an `anchor "name"` line AND a `load anchor "name" from "file"` line
# must be present in the reloaded ruleset for the anchor to be consulted.
# The `anchor` line tells pf to evaluate the anchor at that point in the
# ruleset; the `load anchor` line tells pf where the rules come from.
# ---------------------------------------------------------------------------
build_merged_ruleset() {
    local tmp_rules="${1}"

    # Start with the existing pf.conf (never flush its content).
    if [ -f /etc/pf.conf ]; then
        cat /etc/pf.conf > "${tmp_rules}"
    else
        printf '# pf.conf (base — /etc/pf.conf not found)\n' > "${tmp_rules}"
    fi

    # Append our anchor only if it is not already referenced.
    if ! grep -qF "anchor \"${ANCHOR_NAME}\"" "${tmp_rules}"; then
        {
            printf '\n# Remote Terminal Bridge anchor (appended by pf-anchor.sh)\n'
            printf 'anchor "%s"\n' "${ANCHOR_NAME}"
            printf 'load anchor "%s" from "%s"\n' "${ANCHOR_NAME}" "${ANCHOR_RULES_FILE}"
        } >> "${tmp_rules}"
    fi
}

# ---------------------------------------------------------------------------
# CMD: apply
# ---------------------------------------------------------------------------
cmd_apply() {
    printf '\n=== pf-anchor.sh: applying hardened pf rules ===\n\n'

    # 1. Detect tunnel interface (fail-closed)
    local tunnel_iface
    printf 'Detecting Tailscale tunnel interface...\n'
    if ! tunnel_iface="$(detect_tailscale_utun)"; then
        die "Cannot determine the Tailscale tunnel interface (utun*).

  This script requires Tailscale to be running and connected before applying
  pf rules. Without a confirmed tunnel interface, installing rules would be
  unsafe (we would not know which interface to permit or block).

  Troubleshooting:
    1. Start Tailscale: tailscale up  (or open the Tailscale app)
    2. Confirm you have a 100.64.x.x address: tailscale ip
    3. Confirm a utun* interface exists: ifconfig | grep -A2 utun
  Then re-run: sudo ./scripts/pf-anchor.sh apply"
    fi
    info "Tailscale tunnel interface: ${tunnel_iface}"

    # 2. Ensure anchor rules directory exists.
    if [ ! -d /etc/pf.anchors ]; then
        mkdir -p /etc/pf.anchors
        chmod 755 /etc/pf.anchors
    fi

    # 3. Write anchor rules file.
    write_anchor_rules "${tunnel_iface}"
    info "Anchor rules written to: ${ANCHOR_RULES_FILE}"

    # 4. Build merged ruleset (existing pf.conf + our anchor appended).
    local tmp_rules
    tmp_rules="$(mktemp /tmp/pf-remotebridge-rules.XXXXXX)"
    # shellcheck disable=SC2064
    trap "rm -f '${tmp_rules}'" EXIT

    build_merged_ruleset "${tmp_rules}"

    # 5. Enable pf with a reference-counted enable.
    #    `pfctl -E` increments the refcount and prints the token to stderr.
    #    Capture it — we need it to release our hold cleanly in `disable`.
    #    We do NOT use `pfctl -e` (force-enable without refcount) or
    #    `pfctl -d` / `pfctl -F` (which would clobber other consumers).
    local token_output
    token_output="$( ${PFCTL} -E 2>&1 )" || true

    local token
    token="$(printf '%s\n' "${token_output}" | grep -oE 'Token: [0-9]+' | awk '{print $2}' || true)"

    if [ -z "${token}" ]; then
        # pf may already be enabled (token output differs when already enabled).
        # Try to extract any integer from the output.
        token="$(printf '%s\n' "${token_output}" | grep -oE '[0-9]+' | head -1 || true)"
    fi

    if [ -n "${token}" ]; then
        printf '%s\n' "${token}" > "${TOKEN_FILE}"
        chmod 600 "${TOKEN_FILE}"
        info "pf enabled (refcount incremented). Token: ${token}"
    else
        info "pf enabled (no token extracted — may already have been active)."
        info "  pfctl -E output: ${token_output}"
    fi

    # 6. Reload the full ruleset so pf consults our anchor.
    #    The daemon must reload the ruleset for a new anchor reference to take
    #    effect — just writing rules into the anchor namespace is not enough.
    ${PFCTL} -f "${tmp_rules}" 2>&1 | sed 's/^/  [pfctl] /' || \
        die "pfctl -f failed. pf rules NOT applied. Check the output above."

    info "Ruleset reloaded. Anchor ${ANCHOR_NAME} is now active."

    printf '\n=== Done ===\n'
    printf '  SSH (TCP 22) and mosh (UDP 60000-61000) are now pinned to %s.\n' "${tunnel_iface}"
    printf '  To remove: sudo ./scripts/pf-anchor.sh disable\n\n'
}

# ---------------------------------------------------------------------------
# CMD: status
# ---------------------------------------------------------------------------
cmd_status() {
    printf '\n=== pf-anchor.sh: status ===\n\n'

    # pf enabled?
    local pf_enabled
    pf_enabled="$(${PFCTL} -s info 2>/dev/null | grep -c 'Status: Enabled' || true)"
    if [ "${pf_enabled}" -gt 0 ]; then
        info "pf is ENABLED"
    else
        info "pf is DISABLED (no rules active)"
    fi

    # Refcount
    local refcount
    refcount="$(${PFCTL} -s References 2>/dev/null || true)"
    if [ -n "${refcount}" ]; then
        info "pf reference count: ${refcount}"
    fi

    # Token
    if [ -f "${TOKEN_FILE}" ]; then
        info "Our refcount token: $(cat "${TOKEN_FILE}") (stored at ${TOKEN_FILE})"
    else
        info "No token file found — pf-anchor.sh has not applied rules on this boot."
    fi

    # Anchor rules
    printf '\n  Anchor rules (%s):\n' "${ANCHOR_NAME}"
    if ${PFCTL} -a "${ANCHOR_NAME}" -s rules 2>/dev/null; then
        : # printed by pfctl
    else
        info "(anchor not loaded or no rules)"
    fi

    printf '\n'
}

# ---------------------------------------------------------------------------
# CMD: disable
# ---------------------------------------------------------------------------
cmd_disable() {
    printf '\n=== pf-anchor.sh: disabling (releasing refcount) ===\n\n'

    # Flush our anchor's rules so they take no further effect.
    if ${PFCTL} -a "${ANCHOR_NAME}" -F all 2>/dev/null; then
        info "Flushed rules from anchor ${ANCHOR_NAME}."
    else
        info "Anchor ${ANCHOR_NAME} had no rules to flush (may not have been loaded)."
    fi

    # Release our refcount token.
    # `pfctl -X <token>` decrements OUR refcount only — other consumers
    # (OS anchors, VPN software, Little Snitch, etc.) are unaffected.
    # DO NOT use `pfctl -d` here.
    if [ -f "${TOKEN_FILE}" ]; then
        local token
        token="$(cat "${TOKEN_FILE}")"
        if [ -n "${token}" ]; then
            ${PFCTL} -X "${token}" 2>&1 | sed 's/^/  [pfctl] /' || \
                info "Token release returned non-zero (may already be released)."
            info "Released pf refcount token ${token}."
        fi
        rm -f "${TOKEN_FILE}"
        info "Removed token file ${TOKEN_FILE}."
    else
        info "No token file found — nothing to release."
        info "If you need to force-remove the anchor, run:"
        info "  sudo /sbin/pfctl -a ${ANCHOR_NAME} -F all"
    fi

    printf '\n=== Done ===\n\n'
}

# ---------------------------------------------------------------------------
# Dispatch
# ---------------------------------------------------------------------------
CMD="${1:-apply}"

case "${CMD}" in
    apply)   cmd_apply   ;;
    status)  cmd_status  ;;
    disable) cmd_disable ;;
    *)
        err "Unknown command: ${CMD}"
        printf '  Usage: sudo ./scripts/pf-anchor.sh [apply|status|disable]\n' >&2
        exit 1
        ;;
esac
