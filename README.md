
# siteblock 

A lightweight, self-hosted website blocker for macOS that keeps distracting sites
unreachable during your work hours. It combines an `/etc/hosts` block with a `pf`
firewall backstop, runs as a root LaunchDaemon, and ships with a menu-bar app for
quick control — no sudo needed for day-to-day use.

By default it blocks **Twitter/X, Reddit, and Instagram**, **Mon–Fri 08:00–17:59**.

## How it works

- A root LaunchDaemon (`com.siteblock`) runs `siteblock.sh` every 60 seconds.
- During the block window the script:
  - rewrites a managed section of `/etc/hosts` to point blocked domains at `0.0.0.0`/`::`, and
  - adds a `pf` firewall rule that drops packets to the IPs those dom

ains resolve to.
    This backstop means editing `/etc/hosts` or using DNS-over-HTTPS in the browser
    won't bypass the block.
- Outside the window (or when paused) it removes the hosts block and flushes the pf table.
- The menu-bar app writes small flag files in your home directory that the daemon
  picks up on its next pass, so you can pause, force-block, or add sites without sudo.

### Why hosts + pf?

The hosts file is simple and covers most cases, but browsers with built-in
DNS-over-HTTPS can route around it. The `pf` layer blocks the resolved IPs directly
as a backstop. Only domains on **dedicated** infrastructure get the pf treatment
(currently X/Twitter); sites on shared CDNs (Reddit on Fastly, Instagram on Meta's
edge) are hosts-file-only to avoid collateral damage to other services.

## Files

| File | Installed to | Purpose |
|------|--------------|---------|
| `siteblock.sh` | `/usr/local/sbin/siteblock.sh` | Enforcement script, run every 60s |
| `com.siteblock.plist` | `/Library/LaunchDaemons/` | LaunchDaemon that schedules the script |
| `pf.conf.siteblock` | `/etc/pf.conf.siteblock` | pf ruleset (default macOS rules + siteblock anchor) |
| `pf.anchors.siteblock` | `/etc/pf.anchors/siteblock` | pf anchor with the block rule |
| `SiteblockToggle/` | (your Applications folder) | Menu-bar control app (Swift) |
| `install.sh` | — | Installer for the daemon and configs |

## Installation

### 1. Install the daemon

Clone the repo and run the installer with sudo:

```bash
git clone <your-repo-url> siteblock-setup
cd siteblock-setup
sudo ./install.sh
```

This copies the script and configs into place, sanity-checks the pf ruleset,
loads the LaunchDaemon, and runs a first enforcement pass.

### 2. Build the menu-bar app (optional)

The menu-bar app gives you pause / block-now / add-site controls. Build it with
the Swift compiler (requires Xcode command-line tools):

```bash
cd SiteblockToggle
swiftc main.swift -o SiteblockToggle -framework AppKit

# Package as an .app bundle
mkdir -p SiteblockToggle.app/Contents/MacOS
cp Info.plist SiteblockToggle.app/Contents/Info.plist
cp SiteblockToggle SiteblockToggle.app/Contents/MacOS/SiteblockToggle
```

Move `SiteblockToggle.app` to `/Applications`, then launch it. It lives in the
menu bar (no Dock icon). To start it automatically, add it to
**System Settings → General → Login Items**.

## Usage

The menu-bar icon reflects the current state:

| Icon | Meaning |
|------|---------|
| ⛔️ | Blocking now |
| 🟢 | Paused (you turned blocking off) |
| 😴 | Off-hours — not blocking |

Menu options:

- **Block now** — force blocking on, even outside the schedule.
- **Pause blocking** — force blocking off, even during the schedule.
- **Follow schedule** — clear overrides and return to Mon–Fri 8am–6pm.
- **Block another site…** — add a custom domain (the `www.` variant is added
  automatically). Takes effect within 60 seconds.
- **Custom sites** — unblock domains you previously added.

Manual overrides (pause / block-now) **auto-expire after 12 hours**, so a forgotten
override won't stick forever. Precedence is **force > pause > schedule**.

### Controlling it without the app

The daemon just watches for flag files in your home directory:

```bash
touch ~/.siteblock-disabled    # pause: force blocking OFF
touch ~/.siteblock-force       # force blocking ON
rm ~/.siteblock-disabled ~/.siteblock-force   # follow schedule

# Add custom domains, one per line:
echo "tiktok.com" >> ~/.siteblock-extra-domains
```

## Customizing the defaults

- **Blocked domains:** edit the `DOMAINS` array in `siteblock.sh`. Add domains to
  `PF_DOMAINS` only if they resolve to dedicated infrastructure.
- **Schedule:** edit the day/hour check in `siteblock.sh` (the `in_window` logic)
  and the matching `inScheduleWindow` in `SiteblockToggle/main.swift` — keep them
  in sync, or the menu-bar icon will disagree with the daemon.

After editing `siteblock.sh`, re-run `sudo ./install.sh` to redeploy.

## Logs

The daemon writes errors to `/var/log/siteblock.log`:

```bash
tail -f /var/log/siteblock.log
```

## Uninstall

```bash
sudo launchctl bootout system/com.siteblock
sudo rm /Library/LaunchDaemons/com.siteblock.plist
sudo rm /usr/local/sbin/siteblock.sh
sudo rm /etc/pf.conf.siteblock /etc/pf.anchors/siteblock
sudo pfctl -a siteblock -F all      # flush the pf anchor

# Remove the managed block from /etc/hosts (the section between
# "# SITEBLOCK-BEGIN" and "# SITEBLOCK-END"), then:
sudo dscacheutil -flushcache
```

Quit the menu-bar app and delete `SiteblockToggle.app` and the
`~/.siteblock-*` flag files.


Demo

https://github.com/user-attachments/assets/a0a19ef3-2777-44b4-9596-d2be5c22c999
