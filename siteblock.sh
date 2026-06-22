#!/bin/bash
# siteblock: enforces a hosts-file + pf firewall block on distracting sites
# Mon-Fri 08:00-17:59. Run as root by com.siteblock LaunchDaemon every 60s.
set -u
PATH=/usr/sbin:/usr/bin:/sbin:/bin

# No Google domains here: their shared front-end IPs broke Meet via the pf
# backstop, and Chrome's built-in DoH bypasses the hosts block for them anyway.
DOMAINS=(
  twitter.com www.twitter.com mobile.twitter.com x.com www.x.com api.x.com t.co
  reddit.com www.reddit.com old.reddit.com new.reddit.com np.reddit.com oauth.reddit.com
  redd.it i.redd.it v.redd.it
  instagram.com www.instagram.com i.instagram.com
)

# Only IP-block domains that resolve to dedicated infrastructure. Reddit sits
# on Fastly's shared CDN and Instagram shares Meta edge IPs with WhatsApp Web,
# so those stay hosts-file-only; the pf backstop covers X/Twitter.
PF_DOMAINS=(
  twitter.com www.twitter.com mobile.twitter.com x.com www.x.com api.x.com t.co
)

# We run as root via launchd, so $HOME is /var/root. The flag files live in the
# GUI user's home (written by the menu bar app), so resolve that home properly.
CONSOLE_USER=$(stat -f%Su /dev/console 2>/dev/null)
USER_HOME=$(dscl . -read "/Users/$CONSOLE_USER" NFSHomeDirectory 2>/dev/null | awk '{print $2}')
USER_HOME=${USER_HOME:-/Users/$CONSOLE_USER}

# User-added domains from the menu bar app, one per line. Strictly validated:
# this file is user-writable but we run as root and write into /etc/hosts.
# Extras are hosts-file-only (no pf) since their infrastructure is unknown.
EXTRA=$USER_HOME/.siteblock-extra-domains
if [ -f "$EXTRA" ]; then
  while IFS= read -r d; do
    if [[ "$d" =~ ^[a-zA-Z0-9]([a-zA-Z0-9.-]{0,251}[a-zA-Z0-9])?$ ]]; then
      DOMAINS+=("$d")
    fi
  done < "$EXTRA"
fi

HOSTS=/etc/hosts
BEGIN="# SITEBLOCK-BEGIN"
END="# SITEBLOCK-END"
ANCHOR=siteblock

dow=$(date +%u)                 # 1=Mon .. 7=Sun
hour=$((10#$(date +%H)))

# Manual override flags, droppable by the menu bar app without sudo. Both
# auto-expire after 12h so a forgotten override doesn't stick forever.
#   OVERRIDE (pause): force blocking OFF, even inside the schedule.
#   FORCE (block now): force blocking ON, even outside the schedule.
# Precedence: FORCE > OVERRIDE > schedule.
OVERRIDE=$USER_HOME/.siteblock-disabled
FORCE=$USER_HOME/.siteblock-force
find "$OVERRIDE" -mmin +720 -delete 2>/dev/null
find "$FORCE" -mmin +720 -delete 2>/dev/null

in_window=false
if [ -e "$FORCE" ]; then
  in_window=true
elif [ ! -e "$OVERRIDE" ] && [ "$dow" -le 5 ] && [ "$hour" -ge 8 ] && [ "$hour" -lt 18 ]; then
  in_window=true
fi

strip_hosts() {
  sed -i '' "/^${BEGIN}\$/,/^${END}\$/d" "$HOSTS"
}

flush_dns() {
  dscacheutil -flushcache
  killall -HUP mDNSResponder 2>/dev/null
}

if $in_window; then
  # Re-write the hosts block only if it differs from what we'd write (covers
  # missing, tampered, and newly added domains) to avoid needless DNS flushes.
  desired="$BEGIN
$(for d in "${DOMAINS[@]}"; do echo "0.0.0.0 $d"; echo ":: $d"; done)
$END"
  current=$(sed -n "/^${BEGIN}\$/,/^${END}\$/p" "$HOSTS")
  if [ "$desired" != "$current" ]; then
    strip_hosts
    printf '%s\n' "$desired" >> "$HOSTS"
    flush_dns
  fi

  # pf backstop: drop packets to the IPs these domains currently resolve to,
  # so editing /etc/hosts or DNS-over-HTTPS in the browser doesn't bypass the block.
  ips=""
  for d in "${PF_DOMAINS[@]}"; do
    ips="$ips $(dig +short +time=2 +tries=1 A "$d" 2>/dev/null | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$')"
    ips="$ips $(dig +short +time=2 +tries=1 AAAA "$d" 2>/dev/null | grep -E '^[0-9a-fA-F:]+$')"
  done
  pfctl -f /etc/pf.conf.siteblock >/dev/null 2>&1
  pfctl -E >/dev/null 2>&1
  if [ -n "${ips// /}" ]; then
    # shellcheck disable=SC2086
    pfctl -a "$ANCHOR" -t siteblock -T replace $ips >/dev/null 2>&1
  fi
else
  if grep -qx "$BEGIN" "$HOSTS"; then
    strip_hosts
    flush_dns
  fi
  pfctl -a "$ANCHOR" -t siteblock -T flush >/dev/null 2>&1
fi

exit 0
