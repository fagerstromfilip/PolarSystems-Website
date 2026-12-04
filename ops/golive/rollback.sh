#!/usr/bin/env bash
# Undo golive.sh: restore the webroots and the two vhosts from a golive backup (snippets are shared: only the two files golive added are removed), nginx -t, reload.
#   sudo bash rollback.sh [--files-only] [BACKUP_DIR]     (default: the newest golive backup)
# --files-only: only the webroots (used by golive.sh itself, which restores the vhosts first).
set -Eeuo pipefail
NGX=${PS_NGX:-/etc/nginx}; WEB=${PS_WEB:-/var/www}; TEST=${PS_TEST:-0}
OWNER=${SUDO_USER:-owner}
OWNER_HOME=${PS_HOME:-$(getent passwd "$OWNER" | cut -d: -f6)}
NGINX_TEST=${PS_NGINX_TEST:-nginx -t}; NGINX_RELOAD=${PS_NGINX_RELOAD:-systemctl reload nginx}
FILES_ONLY=0; [ "${1:-}" = --files-only ] && { FILES_ONLY=1; shift; }
BK=${1:-$(cat "${PS_BACKUPS:-$OWNER_HOME/backups}/LATEST-GOLIVE-BACKUP")}
die() { echo "STOP: $*" >&2; exit 1; }
[ "$TEST" = 1 ] || [ "$(id -u)" = 0 ] || die "run with sudo"
for f in www-polarsystems.tgz docs-polarsystems.tgz nginx/sites-enabled/polarsystems nginx/sites-available/docs.polarsystems.net; do [ -e "$BK/$f" ] || die "$BK/$f missing: not a golive backup"; done
echo "restoring from $BK"
TMPD=$(mktemp -d); trap 'rm -rf "$TMPD"' EXIT
for pair in www-polarsystems:polarsystems docs-polarsystems:docs.polarsystems.net; do
  tar -C "$TMPD" -xzpf "$BK/${pair%%:*}.tgz"
  rsync -aH --delete "$TMPD/${pair#*:}/" "$WEB/${pair#*:}/"
  echo "webroot restored: $WEB/${pair#*:}"
done
[ "$FILES_ONLY" = 1 ] && exit 0
cp -a "$BK/nginx/sites-enabled/polarsystems" "$NGX/sites-enabled/polarsystems"
cp -aL "$BK/nginx/sites-available/docs.polarsystems.net" "$(readlink -f "$NGX/sites-available/docs.polarsystems.net")"
[ -e "$NGX/sites-enabled/docs.polarsystems.net" ] || ln -s "$NGX/sites-available/docs.polarsystems.net" "$NGX/sites-enabled/docs.polarsystems.net"
for f in security-headers-site.conf security-headers-docs.conf; do   # added by golive, not part of the old setup
  [ -e "$BK/nginx/snippets/polarsystems/$f" ] || rm -f "$NGX/snippets/polarsystems/$f"
done
$NGINX_TEST || die "nginx -t fails after the restore: fix by hand (backup: $BK)"
$NGINX_RELOAD
echo "Rolled back: old vhosts and files are live again. Purge the Cloudflare cache for polarsystems.net."
