# Detailed Setup Guide

Complete, step-by-step instructions for setting up Remote Terminal Bridge.

## Prerequisites

- **Mac** (macOS 10.14+)
- **iPhone or Android phone**
- **Accounts**: Free Tailscale account + Termius account (free tier fine)
- **Basic terminal comfort** (cd, chmod, etc.)

---

## Part 1: Install Tailscale

### On Mac

```bash
# Install via Homebrew
brew install tailscale

# Start Tailscale daemon
/Applications/Tailscale.app/Contents/MacOS/Tailscale up

# Follow the URL prompt in terminal to authenticate
# This opens your browser to log in with your Tailscale account
```

**Check status:**
```bash
/Applications/Tailscale.app/Contents/MacOS/Tailscale status
```

You should see output like:
```
100.64.123.45   yourcomputer          macOS  --  --
```

That IP (`100.64.x.x`) is your Mac's private mesh IP. **Save this—you'll need it for Termius.**

### On Phone (iOS or Android)

1. Download **Tailscale** from App Store (iOS) or Google Play (Android)
2. Open app → **Sign in** with same account as Mac
3. Tap the **power button** to connect
4. Status should show **"Connected"**

---

## Part 2: Enable SSH on Mac

macOS has SSH disabled by default. Enable it:

```bash
# Check if SSH is running
sudo systemsetup -getremotelogin

# Enable SSH (if disabled)
sudo systemsetup -setremotelogin on

# Verify it's on
sudo systemsetup -getremotelogin
# Should print: "Remote Login: On"
```

**Verify SSH is listening:**
```bash
netstat -an | grep 22
# Look for: tcp4       0      0  127.0.0.1.22           LISTEN
```

---

## Part 3: SSH Key Setup (Recommended)

Using SSH keys is more secure than passwords. Here's how to set up key-based auth.

### Generate SSH Key on Mac (if you don't have one)

```bash
# Check if you already have a key
ls ~/.ssh/id_ed25519  # Ed25519 (modern, recommended)
ls ~/.ssh/id_rsa      # RSA (older, still fine)

# If neither exists, generate Ed25519 key
ssh-keygen -t ed25519 -C "your_email@example.com"
# Press Enter for defaults (no passphrase for convenience on phone)
# Files created: ~/.ssh/id_ed25519 (private) and ~/.ssh/id_ed25519.pub (public)
```

### Add Public Key to Mac's Authorized Keys

```bash
# This lets you log in via SSH key instead of password
cat ~/.ssh/id_ed25519.pub >> ~/.ssh/authorized_keys

# Set permissions (important for SSH security)
chmod 600 ~/.ssh/authorized_keys
chmod 700 ~/.ssh
```

### Copy Private Key to Termius

**On Mac**, display your private key:
```bash
cat ~/.ssh/id_ed25519
# Copy the entire output (including "-----BEGIN PRIVATE KEY-----" lines)
```

**On Phone in Termius:**
1. Open **Termius**
2. Go to **Keys** tab
3. Tap **+** (add new key)
4. **Name**: "Mac SSH Key"
5. **Key Type**: Ed25519 (or RSA)
6. **Paste** the private key from above
7. Save

---

## Part 4: Add SSH Host in Termius

**On your phone in Termius:**

1. Tap **Hosts** tab
2. Tap **+** (add new host)
3. Fill in:
   - **Label**: "Mac" (or your computer name)
   - **Address**: Your Mac's Tailscale IP (from `tailscale status`, e.g., `100.64.123.45`)
   - **Port**: 22
   - **Username**: Your Mac username (e.g., `johnsonpampers`)
   - **Authentication**: Select the SSH key you added above
4. Tap **Save**

**Test connection:**
1. Tap the "Mac" host
2. You should be connected to your Mac terminal
3. Type `whoami` — should print your username

---

## Part 5: Install & Configure TMUX

TMUX lets your terminal sessions survive disconnects. Essential for mobile work.

### Install TMUX on Mac

```bash
brew install tmux
```

### Create TMUX Configuration

Create `~/.tmux.conf`:

```bash
cat > ~/.tmux.conf << 'EOF'
# Remap prefix from 'C-b' to 'C-a' (easier on phone)
unbind C-b
set-option -g prefix C-a
bind-key C-a send-prefix

# Enable mouse support (helpful on terminal apps)
set -g mouse on

# Increase scroll history
set -g history-limit 5000

# Use 256 colors
set -g default-terminal "screen-256color"

# Status bar
set -g status-bg black
set -g status-fg white
set -g status-left '[#S]'
set -g status-right '%H:%M'

# Auto-name windows
set-window-option -g automatic-rename on

# Don't close session when you detach
set-option -g detach-on-destroy off

# Keep-alive: refresh status every 30 seconds
set -g status-interval 30

# Pane borders
set -g pane-border-style fg=colour240
set -g pane-active-border-style fg=colour51
EOF

# Reload config (or restart tmux)
tmux source-file ~/.tmux.conf
```

**Copy the config from this repo** (see `config/tmux.conf`).

---

## Part 6: Create Your First TMUX Session

**On your Mac terminal:**

```bash
# Create a new session called "work"
tmux new-session -s work

# You're now inside TMUX. You should see a green bar at bottom.
# Type normally. To exit:
# Press Ctrl-a (the new prefix) then d (detach)
# This leaves the session running on Mac

# Confirm session is running
tmux list-sessions
# Output: work: 1 windows (created Thu Mar 04 10:30:00 2026) [detached]
```

---

## Part 7: Connect from Phone

**On your phone in Termius:**

1. Tap the **"Mac"** host (that you configured in Part 4)
2. You're connected to your Mac terminal
3. Type:
   ```bash
   tmux attach -t work
   ```
4. You're now in your TMUX session!

**Test it:**
```bash
# Inside TMUX on phone
echo "Hello from phone"
whoami
pwd
```

**Detach without killing session** (Ctrl-a then d):
```
Press Ctrl-a (on phone keyboard)
Then press d
```

You're back at the plain Mac shell. TMUX session is still running.

**Reattach from any device:**
```bash
tmux attach -t work
```

---

## Part 8: Firewall Setup (Recommended)

Secure your Mac by enabling the built-in firewall:

```bash
# Check firewall status
sudo defaults read /Library/Preferences/com.apple.alf globalstate

# Enable firewall (if it returns 0)
sudo defaults write /Library/Preferences/com.apple.alf globalstate -int 1

# Verify it's on
sudo defaults read /Library/Preferences/com.apple.alf globalstate
# Should return: 1 (on)
```

Firewall allows SSH on the Tailscale network automatically (since Tailscale is trusted).

---

## Part 9: Session Persistence

To keep TMUX sessions alive across Mac reboots:

### Option A: Use Keep-Alive Script

Copy `scripts/keepalive.sh` to your Mac:

```bash
cp scripts/keepalive.sh ~/bin/keepalive.sh
chmod +x ~/bin/keepalive.sh

# Add to crontab to run every 5 minutes
(crontab -l 2>/dev/null; echo "*/5 * * * * ~/bin/keepalive.sh") | crontab -
```

### Option B: Manual

Just start TMUX after each reboot:
```bash
tmux new-session -s work -d  # -d runs in background
```

---

## Part 10: Verify Everything Works

**Checklist:**

- [ ] Tailscale running on Mac and phone
- [ ] `tailscale status` shows Mac with `100.64.x.x` IP
- [ ] SSH enabled on Mac (`sudo systemsetup -getremotelogin` returns "On")
- [ ] SSH key in Termius
- [ ] Termius can connect to Mac host
- [ ] TMUX session created: `tmux list-sessions` shows "work"
- [ ] Can attach from phone: `tmux attach -t work`
- [ ] Can detach and reattach: `Ctrl-a d`, then `tmux attach -t work`

---

## Troubleshooting This Setup

**Can't find Mac's Tailscale IP?**
```bash
/Applications/Tailscale.app/Contents/MacOS/Tailscale status
# Look for a line like: 100.64.123.45   yourcomputer
```

**Termius won't connect?**
1. Check Tailscale is running on both devices
2. Check SSH is enabled: `sudo systemsetup -getremotelogin`
3. Check SSH key is in Termius (Part 3)
4. Try connecting via password first to debug

**TMUX won't attach?**
```bash
# List all sessions
tmux list-sessions

# If empty, create one
tmux new-session -s work -d

# Then attach
tmux attach -t work
```

See [TROUBLESHOOTING.md](TROUBLESHOOTING.md) for more issues.

---

## Next Steps

- Read [ARCHITECTURE.md](ARCHITECTURE.md) to understand how this all works
- Customize [config/tmux.conf](config/tmux.conf) for your workflow
- Set up aliases/functions in your shell for quick commands
- Keep Tailscale updated: `brew upgrade tailscale`
- Keep Termius updated from App Store

---

## Quick Reference

```bash
# Tailscale
/Applications/Tailscale.app/Contents/MacOS/Tailscale status

# TMUX
tmux new-session -s <name>        # Create session
tmux attach -t <name>              # Join session
tmux list-sessions                 # List all
tmux kill-session -t <name>        # Kill session
Ctrl-a d                            # Detach (inside TMUX)

# SSH (for debugging)
ssh -i ~/.ssh/id_ed25519 username@100.64.x.x
```
