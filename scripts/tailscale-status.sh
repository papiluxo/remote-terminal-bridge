#!/bin/bash
# Debug Tailscale and SSH connectivity
# Usage: ./tailscale-status.sh [verbose]

VERBOSE=${1:-0}
TAILSCALE_BIN="/Applications/Tailscale.app/Contents/MacOS/Tailscale"

echo "=== Remote Terminal Bridge Diagnostic ==="
echo ""

# ============================================================================
# 1. TAILSCALE CHECK
# ============================================================================
echo "[ Tailscale Status ]"
if [ ! -x "$TAILSCALE_BIN" ]; then
    echo "✗ Tailscale not found at $TAILSCALE_BIN"
    echo "  Install: brew install tailscale"
    exit 1
fi

TAILSCALE_STATUS=$($TAILSCALE_BIN status 2>/dev/null || echo "FAILED")

if [ "$TAILSCALE_STATUS" = "FAILED" ]; then
    echo "✗ Tailscale daemon not running"
    echo "  Start: /Applications/Tailscale.app/Contents/MacOS/Tailscale up"
    exit 1
fi

TAILSCALE_IP=$(echo "$TAILSCALE_STATUS" | grep -E "100\." | awk '{print $1}' | head -1)
if [ -z "$TAILSCALE_IP" ]; then
    echo "✗ Tailscale not connected or no IP assigned"
    echo "$TAILSCALE_STATUS"
    exit 1
fi

echo "✓ Tailscale running"
echo "  Local IP: $TAILSCALE_IP"

if [ "$VERBOSE" = "verbose" ] || [ "$VERBOSE" = "1" ]; then
    echo ""
    $TAILSCALE_BIN status --verbose | head -20
fi

# ============================================================================
# 2. SSH CHECK
# ============================================================================
echo ""
echo "[ SSH Status ]"

# Check if SSH is enabled
SSH_STATUS=$(sudo systemsetup -getremotelogin 2>/dev/null | grep -oE "On|Off")
if [ "$SSH_STATUS" = "Off" ]; then
    echo "✗ SSH is disabled"
    echo "  Enable: sudo systemsetup -setremotelogin on"
    exit 1
fi

echo "✓ SSH enabled"

# Check if SSH daemon is running
if pgrep -x sshd > /dev/null; then
    echo "✓ SSH daemon running"
else
    echo "✗ SSH daemon not running"
    echo "  Start: sudo launchctl start com.openssh.sshd"
    exit 1
fi

# Check SSH is listening
if netstat -an 2>/dev/null | grep -q "LISTEN.*22"; then
    echo "✓ SSH listening on port 22"
else
    echo "✗ SSH not listening on port 22"
    exit 1
fi

# ============================================================================
# 3. SSH KEY CHECK
# ============================================================================
echo ""
echo "[ SSH Key Status ]"

if [ -f ~/.ssh/id_ed25519 ]; then
    echo "✓ Ed25519 key found"
    KEY_FILE="~/.ssh/id_ed25519"
else
    echo "⚠ Ed25519 key not found"
    KEY_FILE=""
fi

# Check authorized_keys
if [ -f ~/.ssh/authorized_keys ]; then
    echo "✓ authorized_keys file found"
    KEY_COUNT=$(wc -l < ~/.ssh/authorized_keys)
    echo "  Keys in authorized_keys: $KEY_COUNT"

    # Check if public key is authorized
    if [ -f ~/.ssh/id_ed25519.pub ]; then
        PUBLIC_KEY=$(cat ~/.ssh/id_ed25519.pub)
        if grep -q "$(echo $PUBLIC_KEY | awk '{print $2}')" ~/.ssh/authorized_keys; then
            echo "✓ Local Ed25519 public key is authorized"
        else
            echo "⚠ Local Ed25519 public key NOT in authorized_keys"
        fi
    fi
else
    echo "✗ authorized_keys file not found"
    echo "  Create: cat ~/.ssh/id_ed25519.pub >> ~/.ssh/authorized_keys"
fi

# Check file permissions
if [ -f ~/.ssh/authorized_keys ]; then
    PERMS=$(ls -l ~/.ssh/authorized_keys | awk '{print $1}')
    if [ "$PERMS" = "-rw-------" ]; then
        echo "✓ authorized_keys permissions correct (600)"
    else
        echo "⚠ authorized_keys permissions incorrect: $PERMS (should be -rw-------)"
        echo "  Fix: chmod 600 ~/.ssh/authorized_keys"
    fi
fi

# ============================================================================
# 4. TMUX CHECK
# ============================================================================
echo ""
echo "[ TMUX Status ]"

if ! command -v tmux &> /dev/null; then
    echo "✗ TMUX not installed"
    echo "  Install: brew install tmux"
    exit 1
fi

echo "✓ TMUX installed: $(tmux -V)"

SESSIONS=$(tmux list-sessions 2>/dev/null | wc -l)
if [ "$SESSIONS" -gt 0 ]; then
    echo "✓ TMUX sessions found: $SESSIONS"
    tmux list-sessions
else
    echo "⚠ No TMUX sessions (create one: tmux new-session -s work)"
fi

# ============================================================================
# 5. CONNECTIVITY TEST
# ============================================================================
echo ""
echo "[ Connectivity Test ]"
echo "Testing SSH connection to $TAILSCALE_IP..."

USERNAME=$(whoami)
TIMEOUT=5

if timeout $TIMEOUT ssh -q -o StrictHostKeyChecking=accept-new -o ConnectTimeout=3 \
    "$USERNAME@$TAILSCALE_IP" "echo 'SSH connection OK'" 2>/dev/null; then
    echo "✓ SSH connection to $TAILSCALE_IP succeeded"
else
    echo "✗ SSH connection to $TAILSCALE_IP failed"
    echo "  Try: ssh -vv $USERNAME@$TAILSCALE_IP"
fi

# ============================================================================
# 6. SUMMARY
# ============================================================================
echo ""
echo "=== Summary ==="
echo "Tailscale IP: $TAILSCALE_IP"
echo "SSH: Enabled"
echo "TMUX: Ready"
echo ""
echo "Next steps:"
echo "1. Add $TAILSCALE_IP to Termius as host"
echo "2. Copy private key (cat ~/.ssh/id_ed25519) to Termius"
echo "3. SSH from phone and run: tmux attach -t work"
