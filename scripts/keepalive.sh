#!/bin/bash
# Keep TMUX sessions alive across Mac reboots and network changes
# Add to crontab: (crontab -l 2>/dev/null; echo "@reboot $HOME/bin/keepalive.sh") | crontab -
# Or: (crontab -l 2>/dev/null; echo "*/5 * * * * $HOME/bin/keepalive.sh") | crontab -

# Configuration
TMUX_BIN="/usr/local/bin/tmux"
SESSION_NAME="work"
SHELL_CMD="${SHELL}"

# Ensure TMUX is in PATH
if ! command -v tmux &> /dev/null; then
    TMUX_BIN="$(brew --prefix tmux)/bin/tmux"
fi

# Check if session exists, if not create it
$TMUX_BIN list-sessions 2>/dev/null | grep -q "^${SESSION_NAME}:"

if [ $? -ne 0 ]; then
    # Session doesn't exist, create it
    $TMUX_BIN new-session -d -s "$SESSION_NAME" -c "$HOME"
    echo "$(date '+%Y-%m-%d %H:%M:%S') - Created TMUX session: $SESSION_NAME" >> "$HOME/.tmux-keepalive.log"
else
    # Session exists, just verify it's still running
    $TMUX_BIN send-keys -t "$SESSION_NAME" "echo 'keepalive ping' > /dev/null" Enter 2>/dev/null
    echo "$(date '+%Y-%m-%d %H:%M:%S') - Verified TMUX session: $SESSION_NAME" >> "$HOME/.tmux-keepalive.log"
fi
