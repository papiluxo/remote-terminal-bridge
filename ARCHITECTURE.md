# Architecture & Technical Deep-Dive

How Remote Terminal Bridge works, and why it's secure.

## Overview

```
┌─────────────┐
│  Your Mac   │
│  (Tailscale │
│   daemon +  │
│   sshd +    │
│ mosh-server │
│   on        │
│   100.64.x) │
└──────┬──────┘
       │
   WireGuard Encryption
   (Tailscale VPN)
   carries mosh UDP
       │
  Private Mesh Network
  100.64.0.0/10
       │
       │
┌──────┴──────┐
│ Your Phone  │
│ (Tailscale  │
│  app + mosh │
│  client +   │
│  TMUX)      │
└─────────────┘
```

---

## Layer 1: Network (Tailscale)

**What it does:** Creates a secure, private mesh network between your devices.

**How it works:**
1. You create a Tailscale account (free)
2. Install Tailscale on Mac and phone
3. Both devices authenticate to Tailscale's control plane
4. Tailscale assigns each device a private IP on `100.64.0.0/10` (Carrier-Grade NAT range reserved for private use)
5. Devices discover each other's IP addresses
6. Tailscale attempts **direct connection** between devices using WireGuard (peer-to-peer)
7. If direct connection fails (firewall, carrier blocks), Tailscale uses **relay servers** (still encrypted end-to-end)

**Why it's secure:**
- **WireGuard protocol** is modern, audited, minimal (~4000 lines of code)
- **End-to-end encryption** even if relay servers are used
- **No cleartext DNS** (uses Tailscale's private DNS)
- **User device is never on public internet** (100.64.x.x is private)

**Diagram of Tailscale flow:**

```
Mac wants to reach Phone:
1. Mac sends to 100.64.x.x (phone's private IP)
2. Tailscale daemon intercepts
3. Tries WireGuard tunnel directly (if firewall allows)
4. If fails, routes through Tailscale relay (still encrypted)
5. Phone receives decrypted packet on 100.64.x.x
```

---

## Layer 2: Authentication (SSH)

**What it does:** Authenticates your phone as a trusted device to your Mac.

**How it works:**
1. Mac runs SSH daemon (sshd) listening on `0.0.0.0:22` (all interfaces, including Tailscale's 100.64.x.x)
2. Phone's Termius app initiates SSH connection to `100.64.x.x:22`
3. SSH handshake:
   - Server (Mac) sends public key
   - Client (phone) verifies key signature
   - Client proves identity via key or password
4. If auth succeeds, shell is opened

**Key-based auth (recommended):**
```
Mac: ~/.ssh/id_ed25519.pub ───public key───> Stored in ~/.ssh/authorized_keys
Phone: ~/.ssh/id_ed25519  ────private key──> Termius app
       ^
       kept on phone, never sent over network

SSH handshake:
1. Phone sends: "Here's my public key"
2. Mac checks: "Is this in authorized_keys?"
3. If yes: Mac sends challenge
4. Phone signs challenge with private key
5. Mac verifies signature
6. Connection established
```

**Why it's secure:**
- Private key stays on phone (never sent)
- Challenge-response prevents key exposure
- Ed25519 keys are modern (better than RSA)
- Password auth is supported but less secure (can be sniffed if typed slowly)

---

## Layer 2.5: Connection Resilience (mosh)

**What it does:** Keeps the *connection* alive on a mobile device that constantly sleeps and roams between networks.

**The problem it solves:** Plain SSH runs over a TCP connection bound to a specific client IP and socket. When your phone sleeps, switches from Wi-Fi to cellular, or hits a lossy link, that TCP connection breaks — and SSH has no way to recover it. You're dropped and must reconnect (and re-`tmux attach`) by hand. TMUX keeps the *session* alive on the Mac, but it cannot keep the *connection* alive; that's a separate layer.

**How mosh works:**
1. mosh uses SSH **once**, just to authenticate and launch `mosh-server` on the Mac.
2. `mosh-server` opens a UDP port (default range **60000–61000**) and tells the client.
3. The session then runs over UDP using the **State Synchronization Protocol (SSP)** — an object-synchronization protocol that syncs *screen state*, not a byte stream.
4. Because SSP is connectionless (UDP) and identifies the session by a cryptographic key rather than an IP/port tuple, the client can change IPs, sleep, and resume seamlessly. The server just keeps sending screen diffs to wherever the client now is.

```
SSH (TCP):                         mosh (UDP + SSP):
─────────────                      ──────────────────
Phone IP changes  → connection     Phone IP changes  → session continues
                     dies            (SSP re-syncs to new IP)
Phone sleeps      → connection     Phone sleeps      → session continues
                     times out        (resumes on wake)
Lossy link        → stalls/hangs   Lossy link        → predictive local echo,
                                      heals on recovery
```

**Predictive local echo:** mosh echoes your keystrokes immediately based on a prediction of what the server will do, then reconciles when the server's authoritative state arrives. On high-latency mobile links this makes typing feel instant instead of laggy.

**Encryption:** mosh's SSP is independently encrypted (AES-128-OCB) using a key exchanged over the initial SSH session. So even before Tailscale, the mosh stream is encrypted end-to-end.

**Why it's secure here:**
- The mosh UDP travels **inside the Tailscale tunnel** to the Mac's `100.64.x.x` address. No port is exposed to the public internet.
- It's double-encrypted, like SSH: mosh's own AES-128-OCB **plus** Tailscale's WireGuard.
- Authentication still happens via SSH keys (the mosh handshake rides SSH).

**What mosh does *not* do:** It has no scrollback buffer and no window/pane multiplexing. That's TMUX's job — which is why you run TMUX *inside* mosh. mosh = resilient pipe; TMUX = persistent, multiplexed session.

---

## Layer 3: Session Management (TMUX)

**What it does:** Keeps your terminal session alive across disconnections.

**How it works:**
1. TMUX is a terminal multiplexer—like "containers" for terminal sessions
2. You create a session: `tmux new-session -s work`
3. TMUX spawns a shell (bash/zsh) in that session
4. Even if you SSH out, the session keeps running on Mac
5. SSH back in and reattach: `tmux attach -t work`
6. Your shell state (working directory, environment, history) is preserved

**Visual:**

```
Mac side:
┌────────────────────┐
│  TMUX Server       │ (always running)
├────────────────────┤
│ Session: work      │
│ ├─Window 0 (bash)  │ (keeps running even if detached)
│ └─Window 1 (vim)   │
└────────────────────┘

Phone side:
┌────────────────────┐
│  SSH Connection    │ (temporary)
│  ↓                 │
│  tmux attach       │ (connects to existing session on Mac)
│  ├─ sees same 2    │
│     windows as     │
│     other clients  │
└────────────────────┘
```

**Multi-user scenario:**
```
You on phone:  SSH in → tmux attach -t work → see current state
You on laptop: SSH in → tmux attach -t work → see same state
You on iPad:   SSH in → tmux attach -t work → see same state

Type in laptop: `ls`
Phone sees it too (shared pane)
```

**Why it's useful:**
- Session persists across network drops
- Detach/reattach across any device
- Run long tasks (`npm run build`) and close phone
- Reconnect later—process still running
- Share sessions with coworkers

---

## Full Data Flow Example

**Scenario:** You SSH from phone and run `npm run dev`

```
┌─ PHONE ─────────────────────────────────────┐
│ 1. Termius: Connect to "Mac"                │
│    Hostname: 100.64.123.45                  │
│    Auth: Ed25519 key                        │
│    Tailscale status: Connected              │
└───────────────┬────────────────────────────┘
                │
         Packet #1: SSH handshake
         To: 100.64.123.45:22
         Encrypted by: WireGuard (Tailscale)
                │
┌───────────────▼────────────────────────────┐
│ Tailscale Relay (if direct fails)          │
│ - Decrypts & re-encrypts                   │
│ - Cannot see plaintext (end-to-end enc.)   │
│ - Routes to Mac                            │
└───────────────┬────────────────────────────┘
                │
         Packet #2: Received at Mac:22
         SSH daemon verifies key signature
         Opens shell
                │
┌───────────────▼────────────────────────────┐
│ MAC                                         │
│ SSH daemon spawns bash on Mac               │
│ $> whoami                                   │
│ johnsonpampers                              │
└───────────────┬────────────────────────────┘
                │
         Packet #3: Output sent back to phone
         "johnsonpampers\n"
         (encrypted through Tailscale)
                │
┌───────────────▼────────────────────────────┐
│ PHONE                                       │
│ Termius displays:                           │
│ $> whoami                                   │
│ johnsonpampers                              │
│                                             │
│ 2. User types: npm run dev                  │
└───────────────┬────────────────────────────┘
                │
         Encrypted SSH packet
         Contains: "npm run dev\n"
                │
┌───────────────▼────────────────────────────┐
│ MAC                                         │
│ Shell executes: npm run dev                 │
│ Output streams back to phone                │
│                                             │
│ [webpack] Compiling...                      │
│ [webpack] Built in 2.3s                     │
└───────────────┬────────────────────────────┘
                │
         Multiple packets, real-time display
         to phone (encrypted)
                │
┌───────────────▼────────────────────────────┐
│ PHONE                                       │
│ Termius shows live output:                  │
│ $ npm run dev                               │
│ [webpack] Compiling...                      │
│ [webpack] Built in 2.3s                     │
│                                             │
│ (User detaches with Ctrl-a d)               │
└─────────────────────────────────────────────┘
                │
         SSH connection closes
         TMUX session on Mac keeps running
                │
┌───────────────▼────────────────────────────┐
│ MAC                                         │
│ npm run dev still running                   │
│ TMUX session "work" still active            │
└─────────────────────────────────────────────┘
                │
         Later... Phone reconnects
                │
┌───────────────V────────────────────────────┐
│ PHONE                                       │
│ SSH to Mac again                            │
│ $ tmux attach -t work                       │
│ (same session, npm still running)           │
│ [webpack] Compiling...                      │
│ [webpack] Built in 5.2s                     │
└─────────────────────────────────────────────┘
```

---

## Security Model

### Threat Model: What We Protect Against

| Threat | Tailscale | SSH | TMUX |
|--------|-----------|-----|------|
| Network eavesdropping | ✅ WireGuard encryption | ✅ Built-in encryption | ✅ Protected by SSH |
| Man-in-the-middle | ✅ Key pinning | ✅ Known hosts | ✅ Protected by SSH |
| Phone theft | ❌ Device access | ✅ SSH key + password | ✅ Shell access control |
| Mac compromise | ❌ All access | ✅ SSH auth | ✅ Terminal access |
| Relay server snooping | ✅ End-to-end encrypted | ✅ Encrypted tunnel | ✅ Encrypted tunnel |

### What You're Responsible For

1. **Keep SSH key safe on phone**
   - Don't share it
   - Use phone passcode
   - Consider passphrase on SSH key (slower but more secure)

2. **Keep Mac updated**
   - Security patches for SSH daemon
   - Keep Tailscale updated

3. **Use strong authentication**
   - Don't use weak passwords
   - Use SSH keys (more secure than password)
   - Don't disable firewall

4. **Secure physical access**
   - Lock your Mac when stepping away
   - Lock your phone
   - Both have the ability to access your system

---

## Performance Characteristics

### Latency

- **Direct connection (P2P)**: <10ms typically (WireGuard overhead minimal)
- **Relayed connection**: <100ms (still fast, data goes through Tailscale server)
- **SSH handshake**: ~200-500ms per connection
- **TMUX attach**: <100ms to session

### Bandwidth

- **Tailscale WireGuard**: ~95% efficient (overhead minimal)
- **SSH overhead**: ~5% per packet
- **Typical mobile usage**: 1-2 KB/sec (terminal text)

### Scalability

- Tailscale: Designed for millions of devices
- SSH: Standard, proven protocol
- TMUX: Single-machine session manager (no scaling issues)

---

## Alternatives & Why This Approach

### Alternative 1: VS Code Server
- ✅ Rich UI
- ❌ More complex setup
- ❌ Overkill for CLI work
- ❌ Resource intensive on Mac

### Alternative 2: Plain SSH (no mosh)
- ✅ Zero extra install
- ❌ Connection dies on every phone sleep / network roam (the core mobile problem)
- ❌ No predictive local echo — laggy typing on high-latency links
- (This setup uses mosh specifically to fix these)

### Alternative 3: iSSH or Termius Pro
- ✅ User-friendly
- ❌ Still need SSH/mosh infrastructure underneath
- ❌ Pro tier costs money
- (This setup works on free client tiers)

### Alternative 4: Custom Mobile App
- ✅ Polished UX
- ❌ Requires development effort
- ❌ Requires app store approval
- ❌ Maintenance burden

### Alternative 5: OpenVPN + SSH
- ✅ Works
- ❌ More complex than Tailscale
- ❌ Slower performance
- ❌ More manual configuration

**Why Tailscale + mosh + TMUX wins:**
- Minimal moving parts
- Free (mosh, SSH, TMUX are free; client free tiers suffice)
- Works immediately without setup
- Transparent & auditable
- Uses proven protocols (WireGuard, SSH, mosh/SSP)
- Resilient to the realities of mobile (sleep, roaming, lossy links)
- No vendor lock-in

---

## Under the Hood: Tailscale's Mesh Network

### IP Assignment

Tailscale uses magic IP space: `100.64.0.0/10` (Carrier-Grade NAT range, RFC 6598)

```
Your network:     192.168.1.0/24  (home Wi-Fi)
Tailscale layer:  100.64.0.0/10   (private, routed only between Tailscale devices)

Mac's Tailscale IP:   100.64.123.45
Phone's Tailscale IP: 100.64.456.78

These IPs only exist in the Tailscale mesh.
Outside devices can't reach them.
```

### Connection Establishment

1. **Control plane**: Tailscale's servers know all device IPs
2. **Device discovery**: Devices query control plane for peer IPs
3. **STUN (NAT traversal)**: Devices try to find each other's public IP:port
4. **Direct P2P**: If successful, use WireGuard directly (fastest)
5. **Fallback relay**: If P2P fails, Tailscale server relays (still encrypted)

### Why Direct is Better

```
Direct P2P:
Mac ←→ Phone (fast, ~10ms)

Relayed:
Mac → Tailscale Server ← Phone (slower, ~100ms, but encrypted end-to-end)
```

Even relay is **encrypted end-to-end**, so Tailscale's server can't see your data.

---

## SSH Key Cryptography

### Ed25519 (Recommended)

```
Ed25519 = Edwards-curve Digital Signature Algorithm
Benefits:
- Modern (designed 2011)
- Fast
- Small keys (32 bytes)
- Simpler than RSA
- Less vulnerable to side-channel attacks

Private key: ~500 bytes
Public key: ~100 bytes
```

### RSA (Legacy, Still Fine)

```
RSA = Rivest-Shamir-Adleman
Benefits:
- Well-understood (used since 1977)
- Widely supported
- Still secure with 4096-bit keys

Downsides:
- Slower
- Larger keys
- More complex implementation

Private key: ~3000 bytes (4096-bit)
Public key: ~400 bytes
```

### ECDSA (Middle Ground)

```
ECDSA = Elliptic Curve DSA
Benefits:
- Faster than RSA
- Medium key size

Downsides:
- More complex than Ed25519
- Potential randomness issues (if not implemented right)
```

**Recommendation: Use Ed25519**

---

## Encryption Protocols

### WireGuard (Tailscale Layer)

```
Encryption: ChaCha20-Poly1305 or AES-GCM (hardware-accelerated)
Authentication: Curve25519-based session establishment
Key exchange: Diffie-Hellman with elliptic curves
Overhead: ~60 bytes per packet

Properties:
- Very efficient
- Modern cryptography
- ~4000 lines of code (auditable)
```

### SSH (Authentication + Encryption)

```
Key exchange: Elliptic-curve Diffie-Hellman
Encryption: AES-256-CTR (or AES-128-CTR)
Authentication: HMAC-SHA2-256 or -512
Overhead: ~40-50 bytes per packet

Properties:
- 30+ years of auditing
- Battle-tested
- Extremely standard (every server has it)
```

### Combined Effect

Your data is encrypted **twice**:
1. SSH layer (application layer)
2. Tailscale layer (network layer)

Even if SSH is compromised (unlikely), Tailscale is still encrypted.

---

## Session Persistence in TMUX

### How TMUX Survives Disconnects

```
Before disconnect:
┌──────────────────────┐
│ SSH Client (Phone)   │
│        ↓             │
│ SSH Connection       │
│        ↓             │
│ TMUX Client          │ (attaches to session)
│        ↓             │
│ TMUX Server (Mac)    │ (session: work)
│        ↓             │
│ Bash Shell           │ (running `npm run dev`)
└──────────────────────┘

During disconnect (close Termius):
┌──────────────────────┐
│ SSH Connection       │ (CLOSED)
│ TMUX Client          │ (DISCONNECTED)
│        ✗             │
│ TMUX Server (Mac)    │ (STILL RUNNING)
│        ↓             │
│ Bash Shell           │ (STILL RUNNING)
└──────────────────────┘

After reconnect (open Termius):
┌──────────────────────┐
│ SSH Client (Phone)   │
│        ↓             │
│ SSH Connection       │ (NEW)
│        ↓             │
│ TMUX Client          │ (NEW)
│        ↓             │
│ TMUX Server (Mac)    │ (SAME)
│        ↓             │
│ Bash Shell           │ (SAME)
└──────────────────────┘

Bash doesn't even notice you left!
```

### State Preservation

```
TMUX saves:
✅ Current working directory
✅ Environment variables
✅ Shell history (up to history-limit)
✅ Running processes (output still visible)
✅ Window/pane layout
✅ Scroll-back buffer (last 5000 lines)

TMUX doesn't save:
❌ Open files (those are on Mac, still open in editors)
❌ Unsaved work (in vim, etc. — user responsibility)
```

---

## Diagram: Full Architecture

```
┌──────────────────────────────────────────────────────────┐
│  PHYSICAL LAYER                                          │
│  ─────────────────                                       │
│  Mac (Wi-Fi)  ←→  Internet  ←→  Phone (Wi-Fi/4G)        │
│                                                          │
└──────────────────────────────────────────────────────────┘
                           ↓
┌──────────────────────────────────────────────────────────┐
│  TAILSCALE LAYER (Network)                               │
│  ─────────────────────────────────────────               │
│  Mac: 100.64.123.45 ←→ Tailscale Mesh ←→ Phone: 100.64...│
│                   (WireGuard encryption)                 │
└──────────────────────────────────────────────────────────┘
                           ↓
┌──────────────────────────────────────────────────────────┐
│  SSH LAYER (Authentication — handshake only)             │
│  ──────────────────────────────────────────              │
│  Phone         mosh client                               │
│     ↓                                                    │
│  Client ←→ SSH handshake ←→ Mac SSH Daemon              │
│     ↑         (ed25519)         ↑  launches mosh-server  │
│     └─ User verified ───────────┘ SSH Authorized Keys   │
└──────────────────────────────────────────────────────────┘
                           ↓
┌──────────────────────────────────────────────────────────┐
│  MOSH LAYER (Connection Resilience)                      │
│  ─────────────────────────────────────                   │
│  Phone        mosh client         mosh-server (Mac)      │
│     ↓              ↓ UDP 60000-61000   ↓                 │
│  SSP screen-state sync (AES-128-OCB), survives IP change,│
│  sleep, and packet loss · predictive local echo          │
└──────────────────────────────────────────────────────────┘
                           ↓
┌──────────────────────────────────────────────────────────┐
│  TMUX LAYER (Session Management)                         │
│  ───────────────────────────────────────                 │
│  Phone         TMUX Client        TMUX Server (Mac)      │
│     ↓              ↓                   ↓                 │
│  Termius → tmux attach -t work → Session: work           │
│                                    ├─ Pane 0: bash      │
│                                    ├─ Pane 1: vim       │
│                                    └─ History: 5000 ln  │
└──────────────────────────────────────────────────────────┘
                           ↓
┌──────────────────────────────────────────────────────────┐
│  SHELL LAYER (Command Execution)                         │
│  ─────────────────────────────────                       │
│  /bin/bash (Mac) → Interactive                           │
│  ├─ Environment vars                                     │
│  ├─ Working directory                                    │
│  ├─ Processes (e.g., npm run dev)                        │
│  └─ History                                              │
└──────────────────────────────────────────────────────────┘
```

---

## Questions?

- **How secure is this?** As secure as SSH + WireGuard (military-grade)
- **Can Tailscale see my data?** No, end-to-end encrypted
- **What if I lose my phone?** SSH key is on phone—disable it in authorized_keys on Mac ASAP
- **Can I share a session with others?** Yes, TMUX supports multi-user attach
- **What's the latency?** Usually <10ms (direct) or <100ms (relayed)

For more, open an issue or read Tailscale's docs: https://tailscale.com/
