#!/bin/bash
# Automate SSH key setup for local machine
# Usage: ./ssh-copy-key.sh

set -e

echo "=== SSH Key Setup Helper ==="
echo ""

# Check if SSH key exists
if [ -f ~/.ssh/id_ed25519 ]; then
    echo "✓ Ed25519 key found: ~/.ssh/id_ed25519"
else
    echo "⚠ No Ed25519 key found. Generate one?"
    read -p "Generate new Ed25519 key? (y/n) " -n 1 -r
    echo
    if [[ $REPLY =~ ^[Yy]$ ]]; then
        read -p "Email for key comment: " email
        ssh-keygen -t ed25519 -C "$email" -f ~/.ssh/id_ed25519 -N ""
        echo "✓ Generated: ~/.ssh/id_ed25519"
    else
        echo "✗ Exiting."
        exit 1
    fi
fi

# Add public key to authorized_keys
echo ""
echo "Adding public key to ~/.ssh/authorized_keys..."

mkdir -p ~/.ssh
chmod 700 ~/.ssh

public_key=$(cat ~/.ssh/id_ed25519.pub)

if grep -q "$public_key" ~/.ssh/authorized_keys 2>/dev/null; then
    echo "✓ Public key already in authorized_keys"
else
    cat ~/.ssh/id_ed25519.pub >> ~/.ssh/authorized_keys
    chmod 600 ~/.ssh/authorized_keys
    echo "✓ Added public key to authorized_keys"
fi

# Set proper permissions
chmod 600 ~/.ssh/authorized_keys
chmod 700 ~/.ssh
chmod 600 ~/.ssh/id_ed25519
chmod 644 ~/.ssh/id_ed25519.pub

echo ""
echo "=== SSH Key Ready ==="
echo ""
echo "Private key (keep safe on phone):"
echo "  ~/.ssh/id_ed25519"
echo ""
echo "Public key (for copying to other machines):"
echo "  ~/.ssh/id_ed25519.pub"
echo ""
echo "To copy private key to Termius:"
echo "  cat ~/.ssh/id_ed25519"
echo "  (Copy entire output, including BEGIN/END lines)"
echo ""
echo "Permissions check:"
ls -la ~/.ssh/ | grep -E "^d|id_ed25519|authorized_keys"
