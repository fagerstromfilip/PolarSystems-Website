#!/bin/bash
# One-shot installer for the visit counter. Run from this directory: sudo ./install.sh
# Idempotent. Backs up every file it replaces or edits (*.bak-psstats-<time>); nginx -t before reload,
# and on failure it restores the backups. Adds to each HTTPS server block of www, docs, www-testing and
# docs-testing: "include /etc/nginx/snippets/polarsystems/ps-visits-log.conf;" (replacing the server-level
# "access_log off;" there; www has none, so it is added after server_name).
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
cd "$(dirname "$0")"
T=$(date +%Y%m%d-%H%M%S); N=/etc/nginx
VHOSTS="$N/sites-enabled/polarsystems $N/sites-available/docs.polarsystems.net $N/sites-available/www-testing.polarsystems.net $N/sites-available/docs-testing.polarsystems.net"
BAKS=(); NEWS=()

put() { # put SRC DEST MODE: copy only when different, backing up an existing different file
  if [ -e "$2" ] && cmp -s "$1" "$2"; then return; fi
  if [ -e "$2" ]; then cp -p "$2" "$2.bak-psstats-$T"; BAKS+=("$2"); else NEWS+=("$2"); fi
  install -D -m "$3" "$1" "$2"
}

install -d -m 750 -o root -g adm /var/log/ps-stats /var/lib/ps-stats
[ -e /var/log/ps-stats/visits.log ] || install -m 640 -o root -g adm /dev/null /var/log/ps-stats/visits.log
install -d "$N/conf.d"
put ps-visits.conf $N/conf.d/ps-visits.conf 644
put ps-visits-log.conf $N/snippets/polarsystems/ps-visits-log.conf 644
put ps-aggregate /usr/local/sbin/ps-aggregate 755
put ps-stats /usr/local/bin/ps-stats 755
put ps-stats.service /etc/systemd/system/ps-stats.service 644
put ps-stats.timer /etc/systemd/system/ps-stats.timer 644
put ps-visits.logrotate /etc/logrotate.d/ps-visits 644

for f in $VHOSTS; do
  [ -e "$f" ] || { echo "missing $f"; exit 1; }
  cp -p "$f" "$f.bak-psstats-$T.tmp"
  if python3 edit-vhost.py "$f"; then mv "$f.bak-psstats-$T.tmp" "$f.bak-psstats-$T"; BAKS+=("$f")
  else rm "$f.bak-psstats-$T.tmp"; fi
done

if ! nginx -t; then
  echo "nginx -t failed: restoring backups"
  for f in "${BAKS[@]}"; do cp -p "$f.bak-psstats-$T" "$f"; done
  for f in "${NEWS[@]}"; do rm -f "$f"; done
  nginx -t || true
  exit 1
fi
systemctl reload nginx
systemctl daemon-reload
systemctl enable --now ps-stats.timer
echo "done. Counts appear in /var/lib/ps-stats after 00:10; check: ps-stats; backups: *.bak-psstats-$T"
