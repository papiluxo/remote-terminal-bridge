# Remote Terminal Bridge

Access your Mac's terminal from your phone over a secure, encrypted mesh network. No relay servers. No passwords. Works with any CLI tool.

## What Is This?

A minimal, transparent setup using **Tailscale** (secure VPN), **mosh** (resilient mobile connection), and **tmux** (session manager) to tunnel terminal access from your phone back to your Mac. Any SSH/mosh client works (Blink, Termius, Secure ShellFish).

**Why you want this:**
- Encrypted end-to-end (Tailscale mesh network)
- Works on any phone (iOS/Android)
- CLI access on-the-go — run any command, script, or tool
- No extra subscription cost (mosh + SSH are free)
- Connection survives sleep, Wi-Fi↔cell roaming, and lossy links (mosh) — no manual reconnect
- Sessions persist even across full disconnects (tmux keeps them alive)
- Perfect for remote work, on-the-go coding, emergency hotfixes

> **mosh + tmux, not either/or.** They solve different layers: **mosh** keeps the *connection* alive (it's UDP, so a sleeping/roaming phone doesn't drop it), while **tmux** keeps the *session* alive on the Mac (survives full disconnects, gives you scrollback + multiple windows). Plain SSH drops every time your phone sleeps; mosh doesn't. Use both. SSH is still used once, for the initial handshake.

---

## Quick Start (3 minutes)

### Step 1: Install Tailscale (Mac + Phone)
```bash
# Mac
brew install tailscale
/Applications/Tailscale.app/Contents/MacOS/Tailscale up

# Phone: Download Tailscale from App Store (iOS) or Google Play (Android)
# Sign in with same account as Mac
```

### Step 2: Configure the bridge

```bash
cp config/bridge.conf.example bridge.conf   # edit if needed
./scripts/preflight.sh                        # validate config + host
./scripts/setup.sh                            # apply (idempotent)
```

`setup.sh` enables Remote Login, installs mosh and tmux if needed, renders `~/.tmux-bridge.conf`, and creates the dedicated tmux session. See [Modes & Options](#modes--options-bridgeconf) for what you can tune.

### Step 3: Install a Terminal Client (Phone)
Any mosh-capable SSH client works. Recommended:
- **Blink Shell** (iOS) — best-in-class mosh + fastest renderer. Has a free tier; ~$20/yr to unlock everything (free via GitHub Student / edu accounts).
- **Termius** (iOS/Android) — free tier covers this setup; the only option here for **Android**.
- **Secure ShellFish** (iOS) — $29.99 lifetime, built-in tmux session picker.

See [Recommended Clients](#recommended-clients) for the full comparison.

### Step 4: Add your phone's public key

Generate the keypair **on your phone** (Blink, Secure ShellFish, or any shell on the phone — prefer a Secure-Enclave-backed key where your client supports it). Copy only the public key (`id_bridge.pub`) to the Mac and run:

```bash
./scripts/pubkey-add.sh "ssh-ed25519 AAAA... user@phone"
```

`pubkey-add.sh` validates the key, refuses private-key input, and appends it to `~/.ssh/authorized_keys` with correct permissions. **Never display or transfer a private key** — the private key must stay on the phone.

### Step 5: Connect from Phone

Add your Mac's Tailscale IP (`100.64.x.x`) as a host in your client with the key from Step 4 and mosh enabled.

In Blink:
```bash
mosh user@100.64.x.x -- tmux -L bridge attach -t work
```

Or to attach-or-create (safe after a reboot with `PERSISTENCE=ephemeral`):
```bash
mosh user@100.64.x.x -- tmux -L bridge new -A -s work
```

The bridge runs on a **dedicated tmux socket** (`-L bridge`) to isolate sessions from any other tmux on the host. All tmux commands use `tmux -L bridge ...`.

---

## Modes & Options (bridge.conf)

All options live in `bridge.conf` (copy from `config/bridge.conf.example`). Every script reads it. Edit, then re-run `./scripts/preflight.sh && ./scripts/setup.sh`.

| Key | Default | What it controls |
|-----|---------|-----------------|
| `AUTH_MODE` | `system-sshd` | `system-sshd` (built-in OpenSSH) or `tailscale-ssh` (keyless, open-source tailscaled only — not the GUI app). `preflight.sh` detects the variant and refuses `tailscale-ssh` on the GUI install. |
| `ENABLE_MOSH` | `true` | Whether to install mosh and use it for the resilient UDP connection layer. Set `false` for plain SSH only (not recommended — drops on every sleep/roam). |
| `TMUX_SOCKET` | `bridge` | Dedicated socket name (`tmux -L bridge`), fully isolating bridge sessions. Set to `default` to share the standard socket. |
| `TMUX_WINDOW_SIZE` | `latest` | `latest` = last client to attach sets size. `largest` = biggest client always wins. (Replaces legacy `aggressive-resize`.) |
| `SECURITY_TIER` | `standard` | `standard` = key-only SSH + tailnet ACLs + app firewall. `hardened` = additionally pins SSH/mosh to the tunnel interface via `pf-anchor.sh`. |
| `PERSISTENCE` | `ephemeral` | `ephemeral` = no daemon, use `tmux -L bridge new -A -s work` (attach-or-create) on connect. `keepalive` = LaunchAgent recreates session after reboot (security caveat: typically requires auto-login). |

See `config/bridge.conf.example` for the authoritative comments, and [SETUP.md](SETUP.md) for the full walkthrough.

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
│  + tmux)     │
└──────────────┘
```

**Key flows:**
- **Tailscale**: Creates secure point-to-point VPN. No relay servers by default (uses WireGuard + NAT traversal). Carries mosh's UDP inside the tunnel, so there's no public firewall hole.
- **SSH**: Authenticates your phone to Mac (key-based auth). Used for the initial mosh handshake.
- **mosh**: Keeps the *connection* alive over UDP — survives phone sleep, Wi-Fi↔cell roaming, and lossy links, with instant local echo.
- **tmux**: Keeps your *session* alive on the Mac across full disconnects/reboots. Detach on phone, reattach on Mac or back on phone. Also gives scrollback + multiple windows (which mosh alone lacks).

---

## Using tmux (live sessions)

tmux is what makes a session *survive* independently of who's connected. The tmux **server** runs on your Mac and owns the sessions; any client — your keyboard at the desk, your phone over the bridge — just **attaches** to a session that's already alive. Detaching never stops anything; shells and running processes keep going server-side.

The bridge runs on a dedicated socket, so every command is `tmux -L bridge ...`:

```bash
tmux -L bridge new -A -s work     # start (or re-attach to) a session named "work"
#   ...do work, then detach without stopping anything:  Ctrl-a d
tmux -L bridge ls                 # list bridge sessions
tmux -L bridge attach -t work     # re-attach from any device (Mac or phone)
tmux -L bridge new -s build       # a second, parallel session
```

Inside a session: `Ctrl-a c` new window · `Ctrl-a n`/`p` next/prev window · `Ctrl-a "` / `Ctrl-a %` split panes · `Ctrl-a d` detach. (Prefix is `Ctrl-a`, set in the bridge config.)

**The point:** start several sessions at your desk, walk away, then from your phone (`mosh user@100.64.x.x -- tmux -L bridge attach -t work`) you land in the **exact same live session** — same scrollback, same commands still running, in real time. Run 4–8 sessions and monitor them all from your phone.

> **tmux vs. Claude Code's `/resume` — they're not the same.**
> `/resume` reloads a Claude **conversation** from its saved transcript into a *brand-new* process — great for picking a chat back up later. **tmux** reattaches to the **actual live process and whole terminal** — the only one that gives you real-time, in-flight continuity (a build streaming, a long agent run, a dev server, `htop`, *non-Claude* commands) and multiple live sessions at once. For pure turn-based chat, `/resume` is enough; for watching live work or many parallel sessions, use tmux.

---

## Setup in Detail

See [SETUP.md](SETUP.md) for:
- System requirements and the bridge.conf walkthrough
- Generating your phone's SSH keypair and adding the public key (correct direction, no private-key transfer)
- Dedicated tmux socket usage (`tmux -L bridge ...`)
- Persistence: ephemeral vs keepalive, and the auto-login security caveat
- Security tiers: standard (tailnet ACLs) vs hardened (pf-anchor.sh)

See [PLATFORM-NOTES.md](PLATFORM-NOTES.md) for macOS-specific constraints:
- Why `ListenAddress` in sshd_config has no effect under launchd socket activation
- The correct headless method for enabling Remote Login (launchctl vs systemsetup)
- pf reference-counting (`pfctl -E`/`-X`, never `-e`/`-d`)
- Absolute binary paths in launchd agents

---

## Troubleshooting

See [TROUBLESHOOTING.md](TROUBLESHOOTING.md) for:
- Can't connect? Network debugging steps
- Tailscale keeps dropping? ACL/firewall checks
- tmux session won't attach? Socket-aware session management
- SSH key issues? Key generation and permissions

---

## Use Cases

### Remote Dev
```bash
# On phone, attach tmux session, run:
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
SSH into production scripts, check logs, restart services — all from your phone.

### Multi-Device Workflow
Keep tmux sessions running on Mac. Connect from phone to attach. Close phone, connect from laptop to same session. Seamless.

---

## Recommended Clients

The connection layer is **mosh** — pick a client with mature mosh support.

| Client | Platform | mosh | Cost | Notes |
|--------|----------|------|------|-------|
| **Blink Shell** | iOS only | Mature, native | Free tier; ~$20/yr full (free via GitHub Student/edu) | Power-user pick: fastest renderer, real keyboard shortcuts, Secure Enclave key support |
| **Termius** | iOS + Android | Supported | Free tier covers this; ~$119/yr Pro | Only option for **Android**. Free tier is enough here |
| **Secure ShellFish** | iOS only | Supported | $29.99 lifetime | Built-in tmux session picker, Files.app integration, Secure Enclave key support |

**Short version:** on iOS, use **Blink** (best mosh + renderer, Secure Enclave keys). On Android, use **Termius**. The free tier of either is enough for this setup.

---

## Security

**Standard tier (default):**
- Key-only SSH auth — no passwords
- Tailnet ACLs — the highest-leverage control: restrict which Tailscale devices may reach SSH/mosh (without ACLs, the macOS app firewall trusts the entire `100.64.0.0/10` CGNAT range)
- macOS app firewall — application-level baseline

**Hardened tier (`SECURITY_TIER=hardened`):**
- All of the above, plus a pf packet-filter anchor that pins SSH/mosh to the Tailscale tunnel interface (`scripts/pf-anchor.sh`). Blocks the same ports on physical interfaces. See [PLATFORM-NOTES.md](PLATFORM-NOTES.md) for the pf reference-counting model.

**Key generation:**
- Generate keypairs **on the phone** — prefer Secure-Enclave-backed (non-exportable) where the client supports it (Blink, Secure ShellFish)
- Never display or transfer a private key; `scripts/pubkey-add.sh` enforces this on the Mac side

---

## Files in This Repo

```
remote-terminal-bridge/
├── README.md                  # This file
├── SETUP.md                   # Detailed setup guide
├── TROUBLESHOOTING.md         # Error solutions
├── ARCHITECTURE.md            # Technical deep-dive
├── PLATFORM-NOTES.md          # macOS-specific constraints (launchd, pf, PATH)
├── config/
│   ├── bridge.conf.example    # Single config surface — copy to bridge.conf
│   └── tmux.conf              # Bridge tmux config template (rendered to ~/.tmux-bridge.conf)
├── scripts/
│   ├── preflight.sh           # Validate config + host (read-only)
│   ├── setup.sh               # Apply config idempotently
│   ├── pubkey-add.sh          # Add phone public key to authorized_keys
│   ├── pf-anchor.sh           # Hardened-tier pf anchor (apply|status|disable)
│   ├── keepalive.sh           # Session persistence helper (used by LaunchAgent)
│   ├── tailscale-status.sh    # Debug script
│   └── ssh-copy-key.sh        # (legacy)
└── LICENSE                    # MIT
```

---

## FAQ

**Q: Do I need Tailscale paid tier?**
A: No. Free tier is unlimited. You only pay if you need Team features (advanced ACLs, audit logs).

**Q: Does this work on other platforms?**
A: Yes. Tailscale runs on Linux, Windows, iOS, Android. This guide is Mac-focused, but the principle is identical.

**Q: Can I access my Mac from other phones?**
A: Yes. Add each phone's public key via `./scripts/pubkey-add.sh`. Each phone generates its own keypair.

**Q: Is my data secure?**
A: Yes. Tailscale encrypts all traffic via WireGuard. SSH key auth adds an auth layer. Tighten tailnet ACLs for the highest-leverage control.

**Q: What if I disconnect and reconnect?**
A: With mosh, brief drops (phone sleep, network roam) aren't real disconnects — the connection resumes automatically, no action needed. For a full disconnect (mosh closed, or Mac rebooted), the tmux session stays alive on the Mac. Reconnect and run `tmux -L bridge new -A -s work` to land back in the same terminal state.

**Q: Do I need mosh if I already have tmux?**
A: Yes — they cover different layers. tmux keeps the *session* alive on the Mac, but plain SSH still drops its *connection* every time your phone sleeps or switches networks, forcing a manual reconnect + reattach. mosh keeps the connection itself alive over UDP. Use both.

**Q: Does mosh open a firewall hole?**
A: No. mosh's UDP (ports 60000–61000) rides inside the Tailscale tunnel to your Mac's `100.64.x.x` address — it stays as private as your SSH. Nothing is exposed to the public internet.

**Q: Can I use public Wi-Fi?**
A: Yes. Tailscale encrypts everything, so public Wi-Fi is safe.

**Q: Why `tmux -L bridge` instead of just `tmux`?**
A: `TMUX_SOCKET=bridge` (the default) runs bridge sessions on a dedicated socket, fully isolated from any other tmux on the host. `tmux ls` (without `-L bridge`) won't show bridge sessions, and a stray `tmux kill-server` can't clobber them. Set `TMUX_SOCKET=default` in `bridge.conf` to share the standard socket if you prefer simplicity.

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
- **tmux**: https://github.com/tmux/tmux
- **OpenSSH**: https://www.openssh.com/
- **Blink Shell**: https://blink.sh/
- **Termius**: https://www.termius.com/
- **Secure ShellFish**: https://secureshellfish.app/

---

**Questions?** Open an issue. **Want to share your workflow?** Start a discussion.
