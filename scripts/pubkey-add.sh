#!/usr/bin/env bash
# =============================================================================
# pubkey-add.sh — add a phone's SSH PUBLIC key to ~/.ssh/authorized_keys
#
# SECURITY MODEL (§9 — correct key-exchange direction):
#   The keypair is generated ON THE PHONE (ideally Secure-Enclave-backed,
#   non-exportable). Only the PUBLIC key travels to the Mac — this is the
#   correct direction. The private key never leaves the phone.
#
#   ANTI-PATTERN this script explicitly guards against:
#   Some older documentation (including the previous SETUP.md §3 / ssh-copy-key.sh)
#   instructed users to `cat ~/.ssh/id_ed25519` (the PRIVATE key) on the Mac and
#   paste it into Termius. That is private-key exfiltration — CWE-522 /
#   CWE-321. This script REFUSES input that looks like a private key and prints
#   a loud, actionable error explaining why.
#
# USAGE:
#   # Option A — pass as argument
#   ./scripts/pubkey-add.sh "ssh-ed25519 AAAA... user@phone"
#
#   # Option B — paste on stdin (press Ctrl-D when done)
#   ./scripts/pubkey-add.sh
#
#   # Option C — pipe from clipboard (macOS)
#   pbpaste | ./scripts/pubkey-add.sh
#
# =============================================================================

set -euo pipefail

# ---------------------------------------------------------------------------
# Config loading — bridge.conf → config/bridge.conf.example → hardcoded defaults.
# We do not need bridge.conf values for this script, but sourcing it here keeps
# the pattern consistent with all other scripts in this repo.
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
# Helpers
# ---------------------------------------------------------------------------
err() { printf '\n[ERROR] %s\n\n' "$*" >&2; }
die() { err "$*"; exit 1; }

print_banner() {
    printf '\n=== pubkey-add.sh: authorize a phone SSH public key ===\n\n'
}

# ---------------------------------------------------------------------------
# Read the candidate key from arg or stdin
# ---------------------------------------------------------------------------
read_candidate_key() {
    if [ "${#}" -ge 1 ] && [ -n "${1}" ]; then
        # Argument provided — use it directly.
        printf '%s\n' "${1}"
    else
        printf 'Paste the SSH PUBLIC key from your phone, then press Enter (Ctrl-D if no trailing newline):\n' >&2
        # Read all of stdin; trim leading/trailing whitespace.
        local raw
        raw="$(cat)"
        printf '%s\n' "${raw}"
    fi
}

# ---------------------------------------------------------------------------
# GUARD: reject private keys (CWE-522 / CWE-321)
#
# Private keys contain a PEM header with "PRIVATE KEY". Detect this before
# any other validation and exit with a clear, educational error message.
# ---------------------------------------------------------------------------
check_not_private_key() {
    local candidate="${1}"
    if printf '%s\n' "${candidate}" | grep -qi 'PRIVATE KEY'; then
        err "PRIVATE KEY DETECTED — refusing to proceed.

  You pasted what looks like a PRIVATE key (it contains 'PRIVATE KEY').
  This is the wrong direction and a serious security mistake.

  CORRECT model for this bridge (§9):
    1. Generate the keypair ON YOUR PHONE (Blink Shell, iSH, etc.):
         ssh-keygen -t ed25519 -f ~/.ssh/id_bridge
       Or use a Secure-Enclave-backed key in Blink (non-exportable).
    2. Display only the PUBLIC key on your phone:
         cat ~/.ssh/id_bridge.pub
       It starts with 'ssh-ed25519 AAAA...' — one line, no header/footer.
    3. Copy THAT line and run this script on the Mac with it.

  The private key must never leave your phone.
  If you already pasted it somewhere, treat it as compromised and regenerate."
        exit 1
    fi
}

# ---------------------------------------------------------------------------
# VALIDATE: ensure the candidate is a well-formed SSH public key.
#
# Accepted key types:
#   ssh-ed25519   (preferred)
#   ecdsa-sha2-*  (ECDSA, still acceptable)
#   sk-ssh-ed25519-*  (FIDO/Secure Enclave hardware keys — preferred for phones)
#   sk-ecdsa-*    (FIDO ECDSA hardware keys)
#   ssh-rsa       (legacy, still functional)
#
# We validate the format with ssh-keygen -l -f - so OpenSSH itself parses it.
# A hand-crafted plausibility check on the prefix runs first so we can give
# a better error message before handing off to ssh-keygen.
# ---------------------------------------------------------------------------
validate_public_key() {
    local candidate="${1}"

    # Plausibility: must start with a recognised public-key type token.
    case "${candidate}" in
        ssh-ed25519\ *|ssh-rsa\ *|ecdsa-sha2-*|sk-ssh-ed25519*|sk-ecdsa-*)
            : # looks plausible, continue
            ;;
        *)
            die "Not a recognised SSH public key format.

  Expected a single line starting with one of:
    ssh-ed25519, ssh-rsa, ecdsa-sha2-nistp256, ecdsa-sha2-nistp384,
    ecdsa-sha2-nistp521, sk-ssh-ed25519@openssh.com, sk-ecdsa-sha2-...

  Got: ${candidate:0:60}..."
            ;;
    esac

    # Authoritative validation: let ssh-keygen parse the key material itself.
    # -l = fingerprint, -f - = read from stdin. Exits non-zero on bad key.
    local fingerprint
    if ! fingerprint="$(printf '%s\n' "${candidate}" | ssh-keygen -l -f - 2>&1)"; then
        die "ssh-keygen rejected this key as invalid.
  Details: ${fingerprint}
  Make sure you copied the full public key line without truncation."
    fi

    printf '%s\n' "${fingerprint}"
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
print_banner

# Consume the candidate (arg or stdin).
CANDIDATE="$(read_candidate_key "${@:-}")"

# Strip surrounding whitespace (handles clipboard trailing newlines, etc.).
CANDIDATE="$(printf '%s\n' "${CANDIDATE}" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"

if [ -z "${CANDIDATE}" ]; then
    die "No key provided. Pass the public key as an argument or paste it on stdin."
fi

# --- Security gate: refuse private keys first ---
check_not_private_key "${CANDIDATE}"

# --- Validate the key is a proper public key ---
printf 'Validating key with ssh-keygen...\n'
FINGERPRINT="$(validate_public_key "${CANDIDATE}")"
printf '  Key fingerprint: %s\n\n' "${FINGERPRINT}"

# ---------------------------------------------------------------------------
# Prepare ~/.ssh with correct permissions (700 on dir, 600 on file).
# These are OpenSSH's required permissions — sshd refuses the file if they
# are too permissive.
# ---------------------------------------------------------------------------
SSH_DIR="${HOME}/.ssh"
AUTH_KEYS="${SSH_DIR}/authorized_keys"

if [ ! -d "${SSH_DIR}" ]; then
    mkdir -p "${SSH_DIR}"
    chmod 700 "${SSH_DIR}"
    printf 'Created %s with mode 700.\n' "${SSH_DIR}"
fi

# Ensure the directory itself has the right mode even if it pre-existed.
chmod 700 "${SSH_DIR}"

# Touch the file into existence with correct permissions before writing.
if [ ! -f "${AUTH_KEYS}" ]; then
    touch "${AUTH_KEYS}"
    chmod 600 "${AUTH_KEYS}"
    printf 'Created %s with mode 600.\n' "${AUTH_KEYS}"
fi

chmod 600 "${AUTH_KEYS}"

# ---------------------------------------------------------------------------
# Idempotent append — add the key only if an identical line is not present.
# We match on the full key material (type + base64 blob), ignoring any
# trailing comment differences.
#
# Extract just the type+blob (first two space-delimited fields) for the
# duplicate check, so a comment change does not cause a double-add.
# ---------------------------------------------------------------------------
KEY_BLOB="$(printf '%s\n' "${CANDIDATE}" | awk '{print $1, $2}')"

if grep -qF "${KEY_BLOB}" "${AUTH_KEYS}" 2>/dev/null; then
    printf 'Key already present in %s — nothing changed (idempotent).\n' "${AUTH_KEYS}"
else
    printf '%s\n' "${CANDIDATE}" >> "${AUTH_KEYS}"
    printf 'Added key to %s.\n' "${AUTH_KEYS}"
fi

# ---------------------------------------------------------------------------
# Report: fingerprint added + total key count.
# ---------------------------------------------------------------------------
KEY_COUNT="$(grep -c '^ssh-\|^ecdsa-\|^sk-' "${AUTH_KEYS}" 2>/dev/null || printf '0')"

printf '\n=== Done ===\n'
printf '  Fingerprint   : %s\n' "${FINGERPRINT}"
printf '  Authorized keys in %s: %d\n' "${AUTH_KEYS}" "${KEY_COUNT}"
printf '\n  The phone can now authenticate using the corresponding private key.\n'
printf '  Verify from the phone with: ssh -T <mac-tailscale-ip> (or mosh)\n\n'
