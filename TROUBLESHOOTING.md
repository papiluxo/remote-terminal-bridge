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

### "Tailscale drops connection when switching Wi-Fi"

**Known issue with mobile.** Fix:

1. **Option A:** Use Termius's auto-reconnect feature
   - In Termius settings, enable "Auto-reconnect"

2. **Option B:** Add to `~/.tmux.conf` (recreates command every 30 sec):
   ```bash
   set -g status-interval 1
   set -g status-right '#(echo "keeping alive")'
   ```

3. **Option C:** Run keep-alive script
   ```bash
   # Copy from repo
   cp scripts/keepalive.sh ~/bin/
   chmod +x ~/bin/keepalive.sh

   # Add to crontab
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
