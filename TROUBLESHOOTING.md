# Troubleshooting Guide

Common issues and solutions.

## Connection Issues

### "Cannot connect to host" in Termius

**Check 1: Is Tailscale running on both devices?**
```bash
# On Mac
/Applications/Tailscale.app/Contents/MacOS/Tailscale status
# Should show your Mac with 100.64.x.x IP

# On phone
Open Tailscale app → should show "Connected"
```

If either is off, turn them on.

---

**Check 2: Is the IP address correct in Termius?**

Your Mac's Tailscale IP can change (rarely). Verify:
```bash
/Applications/Tailscale.app/Contents/MacOS/Tailscale status
```

Update Termius host with the correct IP.

---

**Check 3: Is SSH enabled on Mac?**
```bash
sudo systemsetup -getremotelogin
# Should output: Remote Login: On

# If off, enable it
sudo systemsetup -setremotelogin on
```

---

**Check 4: Test SSH directly from phone terminal**

In Termius, open terminal and type:
```bash
ssh -v username@100.64.x.x
# The -v flag shows verbose output
# Look for: "Authenticated using keyboard-interactive"
```

---

### "Timeout connecting to host"

**Likely cause:** Tailscale connection is unstable or has dropped.

**Fix:**
1. On Mac: Check Tailscale status
   ```bash
   /Applications/Tailscale.app/Contents/MacOS/Tailscale status
   ```
2. On phone: Toggle Tailscale off and back on
3. Wait 5 seconds for mesh to re-establish
4. Retry connection in Termius

---

### "Permission denied (publickey,password)"

**If using SSH key:**
1. Check SSH key is in Termius (and matches Mac's `~/.ssh/authorized_keys`)
2. Check file permissions on Mac:
   ```bash
   ls -la ~/.ssh/authorized_keys
   # Should be: -rw------- (600 permissions)

   ls -la ~/.ssh
   # Should be: drwx------ (700 permissions)

   # Fix permissions if needed
   chmod 600 ~/.ssh/authorized_keys
   chmod 700 ~/.ssh
   ```
3. Restart SSH:
   ```bash
   sudo launchctl stop com.openssh.sshd
   sudo launchctl start com.openssh.sshd
   ```

**If using password:**
1. Verify username is correct (case-sensitive)
2. Verify password is correct
3. Try using SSH key instead (more reliable)

---

### "Can't SSH, but I can ping the IP"

This means Tailscale is working, but SSH is having issues.

**Debug:**
```bash
# On Mac, check SSH is listening
netstat -an | grep LISTEN | grep 22
# Should show tcp4 or tcp6 on port 22

# Check SSH daemon is running
ps aux | grep sshd
# Should show multiple sshd processes

# Restart SSH daemon
sudo launchctl restart com.openssh.sshd
```

---

## TMUX Issues

### "No such file or directory" when running `tmux`

**Cause:** TMUX not installed.

**Fix:**
```bash
brew install tmux
```

---

### "Can't attach to session" or "no server running"

**Cause:** TMUX session doesn't exist or was killed.

**Fix:**
```bash
# List all sessions
tmux list-sessions

# If empty, create one
tmux new-session -s work -d

# Then attach
tmux attach -t work
```

---

### "Session is already attached" error

**Cause:** Session is already attached from another terminal.

**Fix (Option A): Detach the other connection**
```bash
# From the phone, detach
Ctrl-a d  # (Ctrl-a is the TMUX prefix)

# Then reattach
tmux attach -t work
```

**Fix (Option B): Force attach**
```bash
# This will kick out other connections
tmux attach -t work -d
```

---

### "Can't see previous commands after reconnecting"

**Cause:** History limit too low or session not preserving state.

**Fix:**
1. Increase history in `~/.tmux.conf`:
   ```bash
   set -g history-limit 10000  # Instead of default 2000
   ```
2. Reload:
   ```bash
   tmux source-file ~/.tmux.conf
   ```

---

### "Pane disappeared" or "Can't send-keys to pane"

**Cause:** Pane was accidentally closed or session corrupted.

**Fix:**
```bash
# Kill and recreate the session
tmux kill-session -t work
tmux new-session -s work -d

# Or kill just the window
tmux kill-window -t work:0  # Kill window 0 in session "work"
```

---

## Tailscale Issues

### "Can't connect from phone—Tailscale says 'not connected'"

**Fix:**
1. Make sure phone has internet (Wi-Fi or cellular)
2. Turn Tailscale off, wait 3 seconds, turn on
3. Check you're logged in (should show your username at top)
4. On Mac, verify Tailscale is running

---

### "Mac shows as 'offline' in Tailscale"

**Cause:** Mac went to sleep or network changed.

**Fix:**
```bash
# Restart Tailscale on Mac
/Applications/Tailscale.app/Contents/MacOS/Tailscale down
/Applications/Tailscale.app/Contents/MacOS/Tailscale up
```

Or: System Settings → Network → Keep awake settings

---

### "Connection drops when switching Wi-Fi / phone sleeps"

**This is the #1 mobile pain point with plain SSH — and the real fix is mosh.**

Plain SSH runs over TCP, so any IP change (Wi-Fi↔cell), phone sleep, or lossy link kills the connection and forces a manual reconnect + `tmux attach`. TMUX keeps the *session* alive on the Mac, but it can't keep the *connection* alive — that's a different layer.

**The fix: use mosh (see SETUP.md Part 2B).** mosh runs over UDP and resumes automatically across IP changes, sleep, and packet loss, with instant local echo. If you're hitting this issue, you're almost certainly still connecting over plain SSH.

```bash
# On Mac
brew install mosh

# From phone, connect with mosh instead of ssh
mosh username@100.64.x.x -- tmux attach -t work
```

**If you can't use mosh** (e.g., a client without mosh support), these are weaker mitigations:

1. **Option A:** Use your client's auto-reconnect feature (Termius: enable "Auto-reconnect"). This still drops the live session — it just reconnects faster.

2. **Option B:** Always run inside TMUX so a dropped connection doesn't lose your work — reattach with `tmux attach -t work` after reconnecting.

3. **Option C:** Run the keep-alive script so the TMUX session is recreated after Mac reboots:
   ```bash
   cp scripts/keepalive.sh ~/bin/
   chmod +x ~/bin/keepalive.sh
   (crontab -l 2>/dev/null; echo "*/2 * * * * ~/bin/keepalive.sh") | crontab -
   ```

---

### "Tailscale is running but 'not available'"

**Cause:** Account/auth issue.

**Fix:**
```bash
# Restart daemon
/Applications/Tailscale.app/Contents/MacOS/Tailscale down

# Log in again
/Applications/Tailscale.app/Contents/MacOS/Tailscale up
# Follow the URL in terminal
```

---

## mosh Issues

### "mosh: command not found" or "Nothing received from remote"

**Cause:** `mosh-server` isn't installed on the Mac, or the UDP path isn't open.

**Fix:**
```bash
# 1. Confirm mosh-server is installed on the Mac
which mosh-server
# If missing:
brew install mosh

# 2. Confirm the SSH handshake itself works (mosh uses SSH to start)
ssh username@100.64.x.x   # must succeed first

# 3. Confirm Tailscale is up on both ends (mosh's UDP rides the tailnet)
/Applications/Tailscale.app/Contents/MacOS/Tailscale status
```

If SSH works but mosh hangs on "Nothing received from remote," the UDP port range (60000–61000) isn't reaching the Mac. Over Tailscale this should "just work" — verify both devices show as connected in `tailscale status` and that you're connecting to the `100.64.x.x` address, not a LAN/public IP.

---

### "mosh connects but PATH is wrong / mosh-server not found on Mac"

**Cause:** Non-login shells don't always include Homebrew's bin dir, so SSH can't find `mosh-server`.

**Fix:** Point your client at the absolute server path, or add Homebrew to your PATH.
```bash
# Tell the client which server binary to use (Blink: --server flag; Termius: "Mosh server command" field)
mosh --server=/opt/homebrew/bin/mosh-server username@100.64.x.x   # Apple Silicon
mosh --server=/usr/local/bin/mosh-server  username@100.64.x.x     # Intel

# Or ensure your shell rc exports it:
echo 'export PATH="/opt/homebrew/bin:$PATH"' >> ~/.zshrc
```

---

### "Garbled characters / weird symbols in mosh"

**Cause:** Locale not set to UTF-8 (mosh is strict about this).

**Fix:**
```bash
# On Mac, set a UTF-8 locale in your shell rc
echo 'export LC_ALL=en_US.UTF-8' >> ~/.zshrc
echo 'export LANG=en_US.UTF-8'   >> ~/.zshrc
```
Also make sure your client isn't forwarding a non-UTF-8 `LANG`.

---

### "Can't scroll back in mosh"

**Not a bug — mosh has no native scrollback.** This is exactly why you run TMUX inside mosh: use TMUX copy-mode (`Ctrl-a [`, then arrow/PageUp) for scrollback. Always `tmux attach` after connecting.

---

## Authentication Issues

### "SSH key works on Mac, but not in Termius"

**Cause:** Key format or permissions mismatch.

**Fix:**
1. Verify key exists on Mac:
   ```bash
   ls -la ~/.ssh/id_ed25519
   cat ~/.ssh/id_ed25519 | head -1
   # Should start with: -----BEGIN PRIVATE KEY-----
   ```

2. Make sure you copied the **entire** private key into Termius (including BEGIN/END lines)

3. Verify key was added to authorized_keys:
   ```bash
   cat ~/.ssh/authorized_keys | grep "$(cat ~/.ssh/id_ed25519.pub)"
   # Should find your public key
   ```

4. Restart SSH:
   ```bash
   sudo launchctl restart com.openssh.sshd
   ```

---

### "Password auth works, but SSH key doesn't"

**Cause:** Key file permissions or ownership.

**Fix:**
```bash
# Check ownership (should be your user)
ls -la ~/.ssh/
# Should show your username, not root

# Fix if needed
sudo chown $USER ~/.ssh/authorized_keys
sudo chown $USER ~/.ssh

# Fix permissions
chmod 700 ~/.ssh
chmod 600 ~/.ssh/authorized_keys
chmod 600 ~/.ssh/id_ed25519

# Restart SSH
sudo launchctl restart com.openssh.sshd
```

---

## Performance Issues

### "Terminal is slow over Tailscale"

**Likely cause:** Latency or bandwidth.

**Debug:**
```bash
# Check latency to your Mac
ping 100.64.x.x
# Should be <50ms. If >200ms, Tailscale is relaying through server.

# Check if Tailscale is using direct connection
/Applications/Tailscale.app/Contents/MacOS/Tailscale status --verbose
# Look for "direct" vs "relay"
```

**Fix:**
1. Restart Tailscale on both devices
2. Move closer to Mac (improves direct connection chance)
3. Use faster Wi-Fi (5GHz instead of 2.4GHz)
4. Disable other VPNs (they can interfere with Tailscale)

---

### "TMUX is slow when I have many windows"

**Cause:** TMUX rendering on limited terminal.

**Fix:**
```bash
# In ~/.tmux.conf, disable status bar updates
set -g status-interval 30  # Update every 30 sec instead of 1 sec

# Reduce history limit
set -g history-limit 3000  # Instead of 10000

# Reload
tmux source-file ~/.tmux.conf
```

---

## Mac Reboots & Persistence

### "After Mac reboots, TMUX session is gone"

**Cause:** TMUX daemon doesn't auto-start on boot.

**Fix:**
```bash
# Option A: Use the keep-alive script
cp scripts/keepalive.sh ~/bin/
chmod +x ~/bin/keepalive.sh

# Add to crontab
(crontab -l 2>/dev/null; echo "@reboot ~/bin/keepalive.sh") | crontab -

# Option B: Manually start after reboot
tmux new-session -s work -d
# Then SSH and attach from phone
```

---

## Network/Firewall Issues

### "Works on home Wi-Fi, not on public Wi-Fi"

**Likely cause:** Public Wi-Fi blocks outbound connections.

**Check:**
```bash
# From phone on public Wi-Fi, test connectivity
ping 8.8.8.8  # Google DNS
# If this fails, public Wi-Fi blocks all outbound

# If ping works, try SSH
ssh -vv username@100.64.x.x
# Look for where it hangs
```

**Solutions:**
1. Use VPN on phone? Turn it off (conflicts with Tailscale)
2. Switch to cellular if available
3. Try a different public Wi-Fi

---

### "Firewall is blocking SSH"

**Check Mac firewall:**
```bash
sudo defaults read /Library/Preferences/com.apple.alf globalstate
# If returns 0, firewall is off (should be fine)
# If returns 1, firewall is on (but should allow Tailscale)

# Enable firewall if off
sudo defaults write /Library/Preferences/com.apple.alf globalstate -int 1
```

---

## General Debugging

### "I'm stuck. Let me gather info."

**Collect diagnostic data:**
```bash
# 1. Tailscale status
/Applications/Tailscale.app/Contents/MacOS/Tailscale status --verbose

# 2. SSH debugging
ssh -vvv username@100.64.x.x 2>&1 | tee /tmp/ssh-debug.log

# 3. TMUX status
tmux list-sessions
tmux show-environment

# 4. Network info
netstat -an | grep 22
ps aux | grep sshd
ps aux | grep tmux
which mosh-server          # mosh installed?
ps aux | grep mosh-server  # any live mosh sessions?

# 5. System info
uname -a
sw_vers
```

**Share the output** in an issue if you need help.

---

## Still Stuck?

1. **Check README.md** — Re-read the quick start
2. **Re-run SETUP.md** — Some step may have been skipped
3. **Restart everything** — Tailscale, SSH, Termius
4. **Try password auth** — Debug SSH key issues separately
5. **Open an issue** — Include diagnostic data from above

---

## Report a Bug

If you find a new issue:

1. Collect diagnostic data (see above)
2. Describe steps to reproduce
3. Include macOS + Termius version
4. Open issue with title: `[BUG] Descriptive title`
