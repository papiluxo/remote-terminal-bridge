# Remote Terminal Bridge

Access your Mac's terminal from your phone over a secure, encrypted mesh network. No relay servers. No passwords. Works with any CLI tool.

## What Is This?

A minimal, transparent setup using **Tailscale** (secure VPN), **Termius** (SSH client), and **TMUX** (session manager) to tunnel terminal access from your phone back to your Mac.

**Why you want this:**
- 🔒 Encrypted end-to-end (Tailscale mesh network)
- 📱 Works on any phone (iOS/Android via Termius)
- 🛠️ CLI access on-the-go—run any command, script, or tool
- 🆓 No extra subscription cost (uses existing SSH)
- 🔄 Sessions persist across disconnects (TMUX keeps them alive)
- 🎯 Perfect for remote work, on-the-go coding, emergency hotfixes

## Quick Start (3 minutes)

### Step 1: Install Tailscale (Mac + Phone)
```bash
# Mac
brew install tailscale
/Applications/Tailscale.app/Contents/MacOS/Tailscale up

# Phone
# Download from App Store (iOS) or Google Play (Android)
# Sign in with same account as Mac
```

### Step 2: Install Termius (Phone)
```bash
# iOS App Store or Android Google Play
# Free tier is sufficient
```

### Step 3: Configure SSH on Mac
Tailscale automatically assigns your Mac an IP address on the mesh network. Find it:
```bash
/Applications/Tailscale.app/Contents/MacOS/Tailscale status
```
Look for your Mac's Tailscale IP (e.g., `100.64.x.x`).

### Step 4: Add SSH Host in Termius
1. Open Termius
2. **Hosts** tab → Add new host
3. **Address**: Your Mac's Tailscale IP
4. **Port**: 22 (SSH default)
5. **Username**: Your Mac username
6. **Auth**: Password or SSH key
7. Connect

### Step 5: Start TMUX Session on Mac
```bash
tmux new-session -s work
# or attach to existing: tmux attach -t work
```

### Step 6: SSH from Phone
1. Open Termius
2. Tap your Mac host
3. You're in! Type `tmux attach -t work` to rejoin your session

---

## Architecture

```
┌──────────────┐
│   Your Mac   │
│  (Claude,    │
│   tools)     │
└──────┬───────┘
       │ SSH (port 22)
       │
    Tailscale Mesh Network (encrypted)
    100.64.0.0/10 private IPs
       │
       │ Secure tunnel
       │
┌──────┴───────┐
│ Your Phone   │
│ (Termius SSH │
│   client)    │
└──────────────┘
```

**Key flows:**
- **Tailscale**: Creates secure point-to-point VPN. No relay servers by default (uses WireGuard + NAT traversal).
- **SSH**: Authenticates your phone to Mac. Uses key-based auth recommended.
- **TMUX**: Keeps your terminal session alive across disconnects. Detach on phone, reattach on Mac or back to phone.

---

## Setup in Detail

See [SETUP.md](SETUP.md) for:
- System requirements
- SSH key-based authentication (recommended)
- TMUX configuration template
- Keeping sessions alive across network changes
- Firewall/security settings

---

## Troubleshooting

See [TROUBLESHOOTING.md](TROUBLESHOOTING.md) for:
- Can't connect? Network debugging steps
- Tailscale keeps dropping? ACL/firewall checks
- TMUX session won't attach? Session management
- SSH key issues? Key generation & permissions

---

## Use Cases

### Remote Dev
```bash
# On phone, SSH to Mac, run:
cd ~/projects/my-app && npm run dev
# Monitor logs live from coffee shop
```

### CLI Tools on-the-Go
```bash
# Any CLI tool works
git status
claude-code resume
python3 script.py
gh repo list
```

### Emergency Hotfixes
SSH into production scripts, check logs, restart services—all from your phone.

### Multi-Device Workflow
Keep TMUX sessions running on Mac. SSH from phone to attach. Close phone, SSH from laptop to same session. Seamless.

---

## Files in This Repo

```
remote-terminal-bridge/
├── README.md                 # This file
├── SETUP.md                  # Detailed setup guide
├── TROUBLESHOOTING.md        # Error solutions
├── ARCHITECTURE.md           # Technical deep-dive
├── config/
│   ├── tmux.conf             # Recommended TMUX config
│   └── tailscale-config.txt  # Tailscale settings reference
├── scripts/
│   ├── keepalive.sh          # Session persistence helper
│   ├── ssh-copy-key.sh       # SSH key setup automation
│   └── tailscale-status.sh   # Debug script
└── LICENSE                   # MIT
```

---

## Security Notes

✅ **What's secure:**
- Tailscale uses WireGuard (modern, audited encryption)
- SSH key-based auth recommended (not passwords)
- Traffic never touches public internet relay (Tailscale direct by default)
- Each device is isolated on private mesh network

⚠️ **Your responsibility:**
- Keep Tailscale running on both devices
- Use strong SSH keys (4096-bit RSA or Ed25519)
- Don't share your SSH key
- Run firewall on Mac (`sudo defaults write /Library/Preferences/com.apple.alf globalstate -int 1`)
- Keep Tailscale + Termius updated

---

## FAQ

**Q: Do I need Tailscale paid tier?**
A: No. Free tier is unlimited. You only pay if you need Team features (advanced ACLs, audit logs).

**Q: Does this work on other platforms?**
A: Yes. Tailscale runs on Linux, Windows, iOS, Android. This guide is Mac-focused, but principle is identical.

**Q: Can I access my Mac from other phones?**
A: Yes. Use same Tailscale account on any device, add SSH host once in Termius.

**Q: Is my data secure?**
A: Yes. Tailscale encrypts all traffic. SSH adds another auth layer. Combined: very secure.

**Q: What if I disconnect and reconnect?**
A: TMUX session stays alive on Mac. Reconnect via Termius, run `tmux attach -t <session>`. Same terminal state.

**Q: Can I use public Wi-Fi?**
A: Yes. Tailscale encrypts everything, so public Wi-Fi is safe.

---

## Contributing

Found a bug? Better config? Submit a PR or open an issue.

---

## License

MIT. See [LICENSE](LICENSE).

---

## Related Projects

- **Tailscale**: https://tailscale.com/
- **Termius**: https://www.termius.com/
- **TMUX**: https://github.com/tmux/tmux
- **OpenSSH**: https://www.openssh.com/

---

**Questions?** Open an issue. **Want to share your workflow?** Start a discussion.
