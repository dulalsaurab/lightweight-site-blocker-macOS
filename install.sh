#!/bin/bash
# Installs the siteblock daemon. Run with sudo.
set -euo pipefail
cd "$(dirname "$0")"

if [ "$(id -u)" -ne 0 ]; then
  echo "Run me with sudo: sudo $0" >&2
  exit 1
fi

mkdir -p /usr/local/sbin /etc/pf.anchors
install -m 755 -o root -g wheel siteblock.sh /usr/local/sbin/siteblock.sh
install -m 644 -o root -g wheel pf.anchors.siteblock /etc/pf.anchors/siteblock
install -m 644 -o root -g wheel pf.conf.siteblock /etc/pf.conf.siteblock
install -m 644 -o root -g wheel com.siteblock.plist /Library/LaunchDaemons/com.siteblock.plist

# sanity-check the pf config before anything loads it
pfctl -n -f /etc/pf.conf.siteblock

launchctl bootout system/com.siteblock 2>/dev/null || true
launchctl bootstrap system /Library/LaunchDaemons/com.siteblock.plist

echo "Installed. Running first enforcement pass..."
/bin/bash /usr/local/sbin/siteblock.sh
echo "Done. Current hosts block section:"
grep -A 2 "SITEBLOCK-BEGIN" /etc/hosts | head -3 || echo "(not in block window right now)"
