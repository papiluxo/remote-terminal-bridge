# Remote Terminal Bridge

Access your Mac's terminal from your phone over a secure, encrypted mesh network. No relay servers. No passwords. Works with any CLI tool.

## What Is This?

A minimal, transparent setup using **Tailscale** (secure VPN), **mosh** (resilient mobile connection), and **TMUX** (session manager) to tunnel terminal access from your phone back to your Mac. Any SSH/mosh client works (Blink, Termius, Secure ShellFish).

**Why you want this:**
- 🔒 Encrypted end-to-end (Tailscale mesh network)
- 📱 Works on any phone (iOS/Android)
- 🛠️ CLI access on-the-go—run any command, script, or tool
- 🆓 No extra subscription cost (mosh + SSH are free)
- 📶 Connection survives sleep, Wi-Fi↔cell roaming, and lossy links (mosh) — no manual reconnect
- 🔄 Sessions persist even if the Mac reboots you out (TMUX keeps them alive)
- 🎯 Perfect for remote work, on-the-go coding, emergency hotfixes

> **mosh + TMUX, not either/or.** They solve different layers: **mosh** keeps the *connection* alive (it's UDP, so a sleeping/roaming phone doesn't drop it), while **TMUX** keeps the *session* alive on the Mac (survives full disconnects and reboots, gives you scrollback + multiple windows). Plain SSH drops every time your phone sleeps; mosh doesn't. Use both. SSH is still used once, for the initial handshake.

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

### Step 2: Install a Terminal Client (Phone)
Any mosh-capable SSH client works. Recommended:
- **Blink Shell** (iOS) — best-in-class mosh + fastest renderer. Has a free tier; ~$20/yr to unlock everything (free via GitHub Student / edu accounts).
- **Termius** (iOS/Android) — free tier covers this setup; the only option here for **Android**.
- **Secure ShellFish** (iOS) — $29.99 lifetime, built-in TMUX session picker.

See [Recommended Clients](#recommended-clients) for the full comparison.

### Step 3: Install mosh on Mac
```bash
brew install mosh
```
mosh keeps your connection alive across phone sleep and network changes. It uses SSH for the initial handshake, then runs over UDP.

### Step 4: Configure SSH on Mac
Tailscale automatically assigns your Mac an IP address on the mesh network. Find it:
```bash
/Applications/Tailscale.app/Contents/MacOS/Tailscale status
```
Look for your Mac's Tailscale IP (e.g., `100.64.x.x`).

### Step 5: Add Host in Your Client
1. Open your client (Blink/Termius/etc.)
2. Add a new host
3. **Address**: Your Mac's Tailscale IP
4. **Port**: 22 (for the SSH handshake)
5. **Username**: Your Mac username
6. **Auth**: SSH key (recommended) or password
7. **Enable mosh** for this host (Blink: `mosh <host>`; Termius: toggle "Mosh" in host settings)

### Step 6: Start TMUX Session on Mac
```bash
tmux new-session -s work
# or attach to existing: tmux attach -t work
```

### Step 7: Connect from Phone
1. Open your client and connect to your Mac host (over mosh)
2. You're in! Type `tmux attach -t work` to rejoin your session

In Blink, that's simply: `mosh user@100.64.x.x -- tmux attach -t work`

---

## Architecture

```
┌──────────────┐
│   Your Mac   │
│  (Claude,    │
│   tools)     │
└──────┬───────┘
       │ mosh (UDP) — SSH (port 22) for handshake
       │
    Tailscale Mesh Network (encrypted)
    100.64.0.0/10 private IPs
       │
       │ Secure tunnel (carries mosh UDP)
       │
┌──────┴───────┐
│ Your Phone   │
│ (mosh client │
│  + TMUX)     │
└──────────────┘
```

**Key flows:**
- **Tailscale**: Creates secure point-to-point VPN. No relay servers by default (uses WireGuard + NAT traversal). Carries mosh's UDP inside the tunnel, so there's no public firewall hole.
- **SSH**: Authenticates your phone to Mac (key-based auth recommended). Used for the initial mosh handshake.
- **mosh**: Keeps the *connection* alive over UDP — survives phone sleep, Wi-Fi↔cell roaming, and lossy links, with instant local echo. Replaces plain SSH for the live session.
- **TMUX**: Keeps your *session* alive on the Mac across full disconnects/reboots. Detach on phone, reattach on Mac or back to phone. Also gives scrollback + multiple windows (which mosh alone lacks).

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

## Recommended Clients

The connection layer is **mosh** — pick a client with mature mosh support.

| Client | Platform | mosh | Cost | Notes |
|--------|----------|------|------|-------|
| **Blink Shell** | iOS only | ✅ Mature, native | Free tier; ~$20/yr full (free via GitHub Student/edu) | Power-user pick: fastest renderer, real keyboard shortcuts |
| **Termius** | iOS + Android | ✅ Supported | Free tier covers this; ~$119/yr Pro | Only option for **Android**. Free tier is enough here |
| **Secure ShellFish** | iOS only | ✅ Supported | $29.99 lifetime | Built-in TMUX session picker, Files.app integration |

**Short version:** on iOS, use **Blink** (best mosh + renderer). On Android, use **Termius**. The free tier of either is enough for this setup.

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
A: With mosh, brief drops (phone sleep, network roam) aren't real disconnects — the connection just resumes, no action needed. For a full disconnect (mosh closed, or Mac rebooted you out), the TMUX session stays alive on Mac: reconnect and run `tmux attach -t <session>` to land in the same terminal state.

**Q: Do I need mosh if I already have TMUX?**
A: Yes — they cover different layers. TMUX keeps the *session* alive on the Mac, but plain SSH still drops its *connection* every time your phone sleeps or switches networks, forcing a manual reconnect + reattach. mosh keeps the connection itself alive over UDP. Use both together.

**Q: Does mosh open a firewall hole?**
A: No. mosh's UDP (ports 60000–61000) rides inside the Tailscale tunnel to your Mac's `100.64.x.x` address — it stays as private as your SSH. Nothing is exposed to the public internet.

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
- **mosh** (mobile shell): https://mosh.org/
- **TMUX**: https://github.com/tmux/tmux
- **OpenSSH**: https://www.openssh.com/
- **Blink Shell**: https://blink.sh/
- **Termius**: https://www.termius.com/
- **Secure ShellFish**: https://secureshellfish.app/

---

**Questions?** Open an issue. **Want to share your workflow?** Start a discussion.
