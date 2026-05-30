# Detailed Setup Guide

Complete, step-by-step instructions for setting up Remote Terminal Bridge.

## Prerequisites

- **Mac** (macOS 10.14+)
- **iPhone or Android phone**
- **Accounts**: Free Tailscale account
- **A mosh-capable terminal client**: Blink Shell (iOS, recommended), Termius (iOS/Android), or Secure ShellFish (iOS). Free tiers are fine. See the README's Recommended Clients table.
- **Basic terminal comfort** (cd, chmod, etc.)

---

## Modes & Options (bridge.conf)

The bridge is configured through a single file, `bridge.conf`, that every script reads. Before running anything:

```bash
cp config/bridge.conf.example bridge.conf
# Edit bridge.conf to match your host and threat model
./scripts/preflight.sh   # validates your config + the host (read-only, mutates nothing)
./scripts/setup.sh       # applies it (idempotent — safe to re-run)
```

`bridge.conf` is gitignored — it is your local machine's settings, not the repo's.

| Key | Default | Options | What it controls |
|-----|---------|---------|-----------------|
| `AUTH_MODE` | `system-sshd` | `system-sshd` / `tailscale-ssh` | How the phone authenticates. `tailscale-ssh` requires the open-source `tailscaled` daemon (not the GUI app). |
| `ENABLE_MOSH` | `true` | `true` / `false` | Install and use mosh for a resilient UDP connection that survives sleep and roaming. |
| `TMUX_SOCKET` | `bridge` | any name / `default` | Dedicated tmux socket (`tmux -L bridge`) that fully isolates bridge sessions from any other tmux on the host. |
| `TMUX_WINDOW_SIZE` | `latest` | `latest` / `largest` | Who controls window size when phone and desktop share a session. `latest` = last client wins; `largest` = biggest client always wins. |
| `SECURITY_TIER` | `standard` | `standard` / `hardened` | `standard` = key-only SSH + tailnet ACLs + macOS app firewall. `hardened` = additionally pins SSH/mosh to the Tailscale tunnel interface via `pf-anchor.sh`. |
| `PERSISTENCE` | `ephemeral` | `ephemeral` / `keepalive` | Whether a LaunchAgent recreates the tmux session after a reboot. |
| `SESSION_NAME` | `work` | any string | The tmux session name the bridge creates and attaches. |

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

That IP (`100.64.x.x`) is your Mac's private mesh IP. **Save this — you'll need it for your phone client.**

### On Phone (iOS or Android)

1. Download **Tailscale** from App Store (iOS) or Google Play (Android)
2. Open app → **Sign in** with same account as Mac
3. Tap the **power button** to connect
4. Status should show **"Connected"**

---

## Part 2: Enable SSH on Mac

macOS has SSH disabled by default. `setup.sh` enables it automatically via the launchctl method (headless-safe). To do it manually:

```bash
# Enable the sshd socket (persists across reboots)
sudo launchctl enable system/com.openssh.sshd

# Kick the running instance
sudo launchctl kickstart -k system/com.openssh.sshd
```

> **Why not `systemsetup -setremotelogin on`?** That command requires an interactive TTY and fails headlessly. See [PLATFORM-NOTES.md](PLATFORM-NOTES.md) §2 for the full explanation.

**Verify SSH is listening:**
```bash
netstat -an | grep 22
# Look for: tcp4       0      0  *.22           *.*        LISTEN
```

---

## Part 2B: Install mosh on Mac

mosh (mobile shell) makes the connection survive a phone that constantly sleeps and roams between Wi-Fi and cellular. Plain SSH drops its connection on every sleep/roam; mosh rides over UDP and resumes automatically, with instant local echo.

`setup.sh` installs mosh automatically when `ENABLE_MOSH=true`. To install manually:

```bash
brew install mosh
```

**How mosh works here:**
1. Your client connects over SSH once (port 22) to authenticate and launch `mosh-server` on the Mac.
2. `mosh-server` picks a UDP port (default range **60000–61000**) and hands control to the client.
3. From then on, the session runs over UDP — surviving IP changes, sleep, and packet loss.

**Over Tailscale, there's nothing extra to open:** the UDP traffic goes to your Mac's `100.64.x.x` tailnet address and rides inside the WireGuard tunnel. It stays exactly as private as your SSH — no public firewall hole.

**Verify mosh is installed:**
```bash
which mosh-server
# /opt/homebrew/bin/mosh-server  (Apple Silicon) or /usr/local/bin/mosh-server (Intel)
```

> **mosh and tmux are complementary.** mosh keeps the *connection* alive; tmux keeps the *session* alive on the Mac (and gives scrollback + windows, which mosh lacks on its own). You want both — set up tmux in Part 5 and always attach to it after connecting via mosh.

---

## Part 3: SSH Key Setup

> **Security model (important):** The keypair must be generated **on your phone**, not on the Mac. Only the public key travels to the Mac. The private key must never leave the phone. If you display or transfer a private key, treat it as compromised and regenerate.

### Generate the keypair on your phone

Use your phone's terminal client to generate the key:

- **Blink Shell** — run `ssh-keygen -t ed25519 -f ~/.ssh/id_bridge` in the Blink shell, or use Blink's built-in key generator (Settings → Keys → +) which can create a Secure-Enclave-backed key that is non-exportable and hardware-bound.
- **Secure ShellFish** — Settings → SSH Keys → + → Generate Key. Optionally choose "Secure Enclave" key type for hardware binding.
- **Termius** — Keychain → + → Generate. Select Ed25519.
- **iSH (iOS)** or **any Linux environment on the phone** — `ssh-keygen -t ed25519 -f ~/.ssh/id_bridge`

**Prefer a Secure-Enclave-backed key where your client supports it** — the private key never leaves the device's secure hardware, cannot be exported even if the phone is compromised.

### Copy the public key to the Mac

Display the **public** key on your phone (the `.pub` file — one line, starts with `ssh-ed25519` or similar):

```
# In Blink / iSH / your phone shell:
cat ~/.ssh/id_bridge.pub
# Example output:
# ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI... user@phone
```

Copy that single line. Then on the Mac, run:

```bash
./scripts/pubkey-add.sh "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI... user@phone"
```

`pubkey-add.sh` validates the key with `ssh-keygen`, refuses any input that looks like a private key, sets correct permissions on `~/.ssh/authorized_keys`, and appends the key idempotently.

> **Warning:** Never run `cat ~/.ssh/id_ed25519` (no `.pub`) and paste the output anywhere. That is your **private** key — displaying or transferring it is a serious security mistake. `pubkey-add.sh` will detect and refuse private-key input, but the safest approach is to never display the private key at all.

---

## Part 4: Add SSH Host in Your Phone Client

**In your phone client (Termius, Blink, etc.):**

1. Add a new host
2. Fill in:
   - **Label**: "Mac" (or your computer name)
   - **Address**: Your Mac's Tailscale IP (from `tailscale status`, e.g., `100.64.123.45`)
   - **Port**: 22
   - **Username**: Your Mac username (e.g., `johnsonpampers`)
   - **Authentication**: Select the SSH key you generated on your phone (Part 3)
3. Save

**Test connection:**
1. Connect to the "Mac" host
2. Type `whoami` — should print your username

**Enable mosh for this host:**
- **Blink Shell**: connect with `mosh user@100.64.x.x` instead of `ssh` (or save a host with mosh toggled on).
- **Termius**: open the host's settings and toggle **Mosh** on. Termius then uses the SSH credentials above for the handshake and switches to mosh automatically.
- **Secure ShellFish**: enable **Mosh** in the connection's settings.

The first connection still authenticates over SSH (port 22). After that, the live session runs over mosh's UDP.

---

## Part 5: Install & Configure tmux

tmux lets your terminal sessions survive disconnects. `setup.sh` installs tmux and renders `~/.tmux-bridge.conf` from `config/tmux.conf` with your configured `TMUX_WINDOW_SIZE`.

To install tmux manually:
```bash
brew install tmux
```

The bridge uses a **dedicated tmux socket** (`TMUX_SOCKET=bridge` by default) to isolate bridge sessions from any other tmux on the host. This means `tmux ls` (without `-L bridge`) does not show bridge sessions, and a stray `tmux kill-server` cannot clobber them.

**All tmux commands for the bridge use `tmux -L bridge`:**
```bash
tmux -L bridge new-session -s work    # Create session
tmux -L bridge attach -t work          # Attach
tmux -L bridge list-sessions           # List bridge sessions
tmux -L bridge kill-session -t work    # Kill session
```

If you set `TMUX_SOCKET=default` in `bridge.conf`, the `-L bridge` flag is omitted and the bridge shares the standard socket.

---

## Part 6: Create Your First tmux Session

`setup.sh` creates the session automatically. To do it manually on the dedicated socket:

```bash
# Create a new session called "work" on the bridge socket (detached)
tmux -L bridge new-session -s work -d

# Confirm session is running
tmux -L bridge list-sessions
# Output: work: 1 windows (created ...) [detached]
```

---

## Part 7: Connect from Phone

**On your phone in your client:**

1. Connect to the **"Mac"** host over mosh (configured in Part 4)
2. You're connected to your Mac terminal — the connection will survive sleep/roaming
3. Attach to your tmux session on the dedicated socket:
   ```bash
   tmux -L bridge attach -t work
   ```
4. You're in your session.

**One-command shortcut in Blink:**
```bash
mosh user@100.64.x.x -- tmux -L bridge attach -t work
```

**Test it:**
```bash
# Inside tmux on phone
echo "Hello from phone"
whoami
pwd
```

**Detach without killing session** (Ctrl-a then d if you used the bridge tmux config, or Ctrl-b d with the default prefix):
```
Press prefix key (Ctrl-a)
Then press d
```

You're back at the plain Mac shell. The tmux session is still running on the bridge socket.

**Reattach from any device:**
```bash
tmux -L bridge attach -t work
```

**Attach-or-create (ephemeral mode):**
```bash
tmux -L bridge new -A -s work
```
This creates the session if it does not exist, or attaches if it does — useful after a reboot when `PERSISTENCE=ephemeral`.

---

## Part 8: Security

### Standard tier (default)

The default `SECURITY_TIER=standard` relies on three controls:

1. **Key-only SSH auth** — password authentication off (configured in `sshd_config`).
2. **Tailnet ACLs** — the highest-leverage control. Restrict which Tailscale devices may reach the SSH/mosh ports using [Tailscale ACL policies](https://tailscale.com/kb/1018/acls/). Without ACLs, any device on your tailnet can reach port 22 — the macOS app firewall trusts the entire Tailscale CGNAT range (`100.64.0.0/10`).
3. **macOS app firewall** — enables application-level filtering as a baseline.

To enable the macOS app firewall:
```bash
sudo defaults write /Library/Preferences/com.apple.alf globalstate -int 1
```

> **ACL note (macOS launchd constraint):** `ListenAddress` in `/etc/ssh/sshd_config` does NOT restrict the interface under macOS's socket-activated sshd. Interface restriction must come from pf (hardened tier) or tailnet ACLs (standard tier). See [PLATFORM-NOTES.md](PLATFORM-NOTES.md) §1.

### Hardened tier

`SECURITY_TIER=hardened` adds a pf packet-filter anchor that pins SSH (TCP 22) and mosh (UDP 60000–61000) to the Tailscale tunnel interface, blocking those ports on physical interfaces. Applied via `scripts/pf-anchor.sh`.

```bash
# Apply manually (setup.sh does this automatically when SECURITY_TIER=hardened)
sudo ./scripts/pf-anchor.sh apply

# Check status
sudo ./scripts/pf-anchor.sh status

# Remove
sudo ./scripts/pf-anchor.sh disable
```

Higher complexity, macOS-specific. Worth it for higher-risk hosts. See [PLATFORM-NOTES.md](PLATFORM-NOTES.md) §2–§3 for the pf reference-counting model and why you must use `pfctl -E`/`-X` (never `-e`/`-d`).

---

## Part 9: Session Persistence

`PERSISTENCE` in `bridge.conf` controls what happens to sessions across reboots.

### Ephemeral (default)

No daemon is installed. On connect, use attach-or-create to land in the session:

```bash
# In Blink (one shot):
mosh user@100.64.x.x -- tmux -L bridge new -A -s work

# Or after connecting:
tmux -L bridge new -A -s work
```

`new -A -s <name>` attaches to the session if it exists, or creates it if it does not. After a Mac reboot the session is gone, but this command recreates it transparently.

### Keepalive

`PERSISTENCE=keepalive` installs a LaunchAgent that recreates the tmux session after a reboot. `setup.sh` handles this automatically.

> **Security caveat:** A keepalive session that is useful across a reboot typically implies enabling **auto-login**, which is a real security downgrade: physical access to the Mac boots straight into a session and interacts with disk encryption. Enable auto-login deliberately, if at all.

To uninstall the LaunchAgent manually:
```bash
launchctl bootout "gui/$(id -u)/com.remote-terminal-bridge.keepalive"
rm ~/Library/LaunchAgents/com.remote-terminal-bridge.keepalive.plist
```

---

## Part 10: Verify Everything Works

**Checklist:**

- [ ] Tailscale running on Mac and phone
- [ ] `tailscale status` shows Mac with `100.64.x.x` IP
- [ ] SSH enabled on Mac (`launchctl print system/com.openssh.sshd` shows the service is loaded)
- [ ] mosh installed on Mac (`which mosh-server` returns a path)
- [ ] Phone-generated SSH public key added via `./scripts/pubkey-add.sh`
- [ ] Client can connect to Mac host over mosh
- [ ] Connection survives a test: connect via mosh, lock the phone for 30s, unlock — session resumes with no reconnect
- [ ] tmux session created: `tmux -L bridge list-sessions` shows "work"
- [ ] Can attach from phone: `tmux -L bridge attach -t work`
- [ ] Can detach and reattach: prefix + d, then `tmux -L bridge attach -t work`

---

## Troubleshooting This Setup

**Can't find Mac's Tailscale IP?**
```bash
/Applications/Tailscale.app/Contents/MacOS/Tailscale status
# Look for a line like: 100.64.123.45   yourcomputer
```

**Client won't connect?**
1. Check Tailscale is running on both devices
2. Check SSH is enabled: `launchctl print system/com.openssh.sshd`
3. Check public key was added: `cat ~/.ssh/authorized_keys`
4. Try `ssh -v user@100.64.x.x` to see verbose handshake output

**tmux won't attach?**
```bash
# List sessions on the dedicated socket
tmux -L bridge list-sessions

# If empty, create one
tmux -L bridge new-session -s work -d

# Then attach
tmux -L bridge attach -t work
```

See [TROUBLESHOOTING.md](TROUBLESHOOTING.md) for more issues.

---

## Next Steps

- Read [ARCHITECTURE.md](ARCHITECTURE.md) to understand how this all works
- Read [PLATFORM-NOTES.md](PLATFORM-NOTES.md) for macOS-specific constraints (launchd sshd behavior, pf refcounting, PATH in daemons)
- Customize `config/tmux.conf` for your workflow (the rendered file lives at `~/.tmux-bridge.conf`)
- Keep Tailscale updated: `brew upgrade tailscale`
- Keep your phone client updated from the App Store

---

## Quick Reference

```bash
# Config + setup
cp config/bridge.conf.example bridge.conf
./scripts/preflight.sh           # validate config + host (read-only)
./scripts/setup.sh               # apply config (idempotent)

# Add a phone's public key
./scripts/pubkey-add.sh "ssh-ed25519 AAAA... user@phone"

# Tailscale
/Applications/Tailscale.app/Contents/MacOS/Tailscale status
./scripts/tailscale-status.sh

# mosh (connect — survives sleep/roaming, dedicated socket)
mosh user@100.64.x.x -- tmux -L bridge attach -t work    # attach existing
mosh user@100.64.x.x -- tmux -L bridge new -A -s work    # attach-or-create

# tmux — dedicated bridge socket
tmux -L bridge new-session -s work -d    # Create session (detached)
tmux -L bridge attach -t work             # Attach
tmux -L bridge new -A -s work             # Attach-or-create
tmux -L bridge list-sessions              # List all bridge sessions
tmux -L bridge kill-session -t work       # Kill session
prefix + d                                 # Detach (inside tmux)

# SSH (for debugging the handshake)
ssh -v user@100.64.x.x

# pf hardening (hardened tier only)
sudo ./scripts/pf-anchor.sh apply
sudo ./scripts/pf-anchor.sh status
sudo ./scripts/pf-anchor.sh disable
```
