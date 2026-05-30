#!/usr/bin/env bash
# ssh-copy-key.sh — supersedes the old private-key-copy flow (CWE-522 remediation).
#
# OLD (insecure) model: keypair generated on Mac, user told to `cat ~/.ssh/id_ed25519`
# (the PRIVATE key) and paste it into Termius — that is private-key exfiltration.
#
# NEW (correct) model: the keypair is generated ON THE PHONE. This script's only
# job on the Mac is to:
#   (a) ensure ~/.ssh exists with mode 700 and authorized_keys with mode 600, and
#   (b) hand off to scripts/pubkey-add.sh to register the phone's PUBLIC key.
#
# USAGE:
#   # With a public key argument — delegates directly to pubkey-add.sh:
#   ./scripts/ssh-copy-key.sh "ssh-ed25519 AAAA... user@phone"
#
#   # Without arguments — prints setup guidance, then calls pubkey-add.sh:
#   ./scripts/ssh-copy-key.sh

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd -P)"
PUBKEY_ADD="${SCRIPT_DIR}/pubkey-add.sh"

SSH_DIR="${HOME}/.ssh"
AUTH_KEYS="${SSH_DIR}/authorized_keys"

# ---------------------------------------------------------------------------
# Ensure correct ~/.ssh permissions regardless of path taken.
# ---------------------------------------------------------------------------
prepare_ssh_dir() {
    if [ ! -d "${SSH_DIR}" ]; then
        mkdir -p "${SSH_DIR}"
        printf 'Created %s\n' "${SSH_DIR}"
    fi
    chmod 700 "${SSH_DIR}"

    if [ ! -f "${AUTH_KEYS}" ]; then
        touch "${AUTH_KEYS}"
        printf 'Created %s\n' "${AUTH_KEYS}"
    fi
    chmod 600 "${AUTH_KEYS}"
}

# ---------------------------------------------------------------------------
# Print guidance for generating the keypair on the phone.
# ---------------------------------------------------------------------------
print_phone_keygen_guide() {
    printf '\n=== SSH Key Setup — remote-terminal-bridge ===\n\n'
    printf 'IMPORTANT: The keypair must be generated ON YOUR PHONE, not on this Mac.\n'
    printf 'Generating keys here and copying the private key to the phone (CWE-522)\n'
    printf 'is the exact vulnerability this script was rewritten to prevent.\n\n'
    printf 'Step 1 — On your phone (Blink Shell, iSH, a-Shell, etc.):\n'
    printf '    ssh-keygen -t ed25519 -f ~/.ssh/id_bridge\n'
    printf '    (Use a Secure-Enclave / non-exportable key in Blink if available)\n\n'
    printf 'Step 2 — Display ONLY the public key on your phone:\n'
    printf '    cat ~/.ssh/id_bridge.pub\n'
    printf '    (It starts with "ssh-ed25519 AAAA..." — one line, no headers)\n\n'
    printf 'Step 3 — Copy that line and run on this Mac:\n'
    printf '    ./scripts/pubkey-add.sh "<paste-public-key-here>"\n'
    printf '    or: ./scripts/ssh-copy-key.sh "<paste-public-key-here>"\n\n'
    printf 'The private key never leaves your phone.\n\n'
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
prepare_ssh_dir
printf 'SSH directory permissions OK: %s (700), %s (600)\n' "${SSH_DIR}" "${AUTH_KEYS}"

if [ "${#}" -ge 1 ] && [ -n "${1}" ]; then
    # Public key provided — delegate to pubkey-add.sh immediately.
    printf '\nPublic key argument detected — delegating to pubkey-add.sh...\n\n'
    exec "${PUBKEY_ADD}" "${1}"
else
    # No argument — guide the user through the correct flow.
    print_phone_keygen_guide
    printf 'When you have the public key, run:\n'
    printf '    ./scripts/pubkey-add.sh "<public-key>"\n\n'
fi
