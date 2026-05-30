# Platform Notes

macOS-specific constraints the bridge accounts for — things that silently break the naive setup and cost hours to debug.

---

## 1. launchd owns the sshd listening socket — `ListenAddress` does not restrict the interface

macOS activates `sshd` via socket activation (`launchd`). The listening socket is created by launchd and handed to sshd at runtime; sshd does not bind the port itself. A consequence of this architecture is that **`ListenAddress` directives in `/etc/ssh/sshd_config` have no effect on which network interface sshd accepts connections from** — launchd always presents sshd with a socket bound to all interfaces (`0.0.0.0:22` and `[::]:22`).

**Implication for this bridge:** If you want to restrict SSH to the Tailscale tunnel interface only (so it cannot be reached on your home LAN IP or any other interface), you cannot do it via `sshd_config`. You have two options:

- **Tailnet ACLs (standard tier):** Restrict which Tailscale devices may reach port 22 using [Tailscale ACL policies](https://tailscale.com/kb/1018/acls/). This is effective and simpler. Without ACLs, any device on your tailnet can reach the port.
- **pf anchor (hardened tier):** Use `scripts/pf-anchor.sh` to install packet-filter rules that block TCP 22 on physical interfaces while passing it on the Tailscale tunnel (`utun*`). See §2 and §3 below.

The macOS app firewall (`/usr/libexec/ApplicationFirewall/socketfilterfw`) does not solve this either — it controls application-level firewall rules, not interface-level binding.

---

## 2. Enabling Remote Login non-interactively

The standard advice (`sudo systemsetup -setremotelogin on`) requires an interactive TTY with full `sudo` privileges. In headless contexts — CI pipelines, provisioning scripts that run as a non-interactive launchd job, or `screen`/`tmux` sessions without a proper TTY — this command may fail silently or produce `operation is not supported` errors.

**Preferred headless method:**

```bash
# Enable the sshd socket (persists across reboots)
sudo launchctl enable system/com.openssh.sshd

# Kick the running instance (restart cleanly without a full boot)
sudo launchctl kickstart -k system/com.openssh.sshd
```

`launchctl enable` sets the disabled flag in the launch database to `false` (survives reboots). `kickstart -k` sends SIGKILL to any running sshd and relaunches it. If sshd was not running at all, kickstart starts it from scratch.

To disable Remote Login headlessly:

```bash
sudo launchctl disable system/com.openssh.sshd
sudo launchctl bootout system/com.openssh.sshd 2>/dev/null || true
```

---

## 3. pf is reference-counted — use `pfctl -E` / `-X`, never `-e` / `-d`

macOS pf is a **shared, reference-counted firewall**. Multiple system and third-party consumers hold pf active simultaneously: `mDNSResponder`, Internet Sharing, VPN clients, Little Snitch, and others each increment the refcount via `pfctl -E`. The firewall stays active as long as any consumer holds a reference.

**The danger:** `pfctl -d` (force-disable) and `pfctl -F all` (flush all rules) ignore the refcount and affect every consumer simultaneously. Using them can drop packets for mDNS, break Internet Sharing, crash VPN adapters, or destabilize third-party security tools.

**The correct pattern:**

```bash
# Enable — increments refcount; kernel prints a token to stderr
TOKEN=$(pfctl -E 2>&1 | grep -oE 'Token: [0-9]+' | awk '{print $2}')

# ... install your rules ...

# Release — decrements ONLY this script's refcount; others unaffected
pfctl -X "$TOKEN"
```

**Anchor discipline:** Add rules as a named anchor, not inline to the main ruleset.

```
# In the reloaded ruleset (NOT via pfctl -F then re-add):
anchor "com.remotebridge"
load anchor "com.remotebridge" from "/etc/pf.anchors/com.remotebridge"
```

**Why both lines?** The `anchor` line tells pf to evaluate the anchor at that point in the ruleset. The `load anchor ... from` line tells pf where the rules come from. Without the first line, the anchor namespace exists but is never consulted. Without the second line, pf does not know where to find the rules.

**Daemon must reload the full ruleset:** Calling `pfctl -a com.remotebridge -f rules.pf` only updates the anchor's rule namespace — pf will not consult the anchor until the *daemon* reloads the full ruleset via `pfctl -f /etc/pf.conf` (or your merged ruleset). This means a two-step process: write anchor rules, then reload the full ruleset.

`scripts/pf-anchor.sh` implements all of this correctly.

---

## 4. launchd does not inherit the shell PATH

Daemons and agents launched by launchd run with a minimal environment. The interactive shell `PATH` (which typically includes `/opt/homebrew/bin`, `/usr/local/bin`, etc.) is **not inherited**. Consequences:

- Shell aliases are completely unavailable.
- `brew`-installed binaries (`tmux`, `mosh-server`, etc.) are not on PATH unless specified explicitly.
- `command -v tmux` inside a launchd-spawned script will fail even when tmux is installed.

**Required practice:** Use **absolute binary paths** in any script that may be called from a launchd plist (`LaunchDaemon` or `LaunchAgent`). When the absolute path varies by architecture (Apple Silicon vs. Intel):

```bash
# Homebrew Apple Silicon: /opt/homebrew/bin/tmux
# Homebrew Intel:         /usr/local/bin/tmux
# Resolve at runtime:
for prefix in /opt/homebrew /usr/local; do
    [ -x "${prefix}/bin/tmux" ] && TMUX_BIN="${prefix}/bin/tmux" && break
done
```

`scripts/keepalive.sh` uses this pattern. If you add new scripts that run under launchd, follow the same `resolve_bin` pattern.

---

## 5. Root-run scripts must live on a root-only-writable path

Any script invoked with `sudo` or installed in a root-owned execution context (launchd `LaunchDaemon`, `/etc/periodic/`, `sudoers` `NOPASSWD`) **must itself reside on a root-only-writable path**. If the script lives in a user-writable directory (like a user's home directory or a checked-out repo), a compromised user account can replace the script with arbitrary code and have it execute as root on the next invocation.

This is a variant of CWE-426 (Untrusted Search Path) / CWE-427 (Uncontrolled Search Path Element), applied to script files rather than library paths.

**`scripts/pf-anchor.sh` currently lives in a user-writable repo directory.** It is designed to be invoked explicitly with `sudo` — not via any automatic root execution path. If you want to run it automatically (e.g., at boot via a `LaunchDaemon`), first copy it to a root-owned location:

```bash
sudo cp scripts/pf-anchor.sh /usr/local/sbin/pf-remotebridge.sh
sudo chown root:wheel /usr/local/sbin/pf-remotebridge.sh
sudo chmod 755 /usr/local/sbin/pf-remotebridge.sh
```

Then reference `/usr/local/sbin/pf-remotebridge.sh` in your plist — never the repo copy.
