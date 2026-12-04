#!/usr/bin/env bash
# Production go-live of the new www.polarsystems.net and docs.polarsystems.net.
# Run on the server:  sudo bash ~/stage/golive/golive.sh
# Reads ~/stage/www and ~/stage/docs (put there by build-prod.sh). Order: backup -> nginx config -> nginx -t ->
# reload -> files. Any failure restores the backed-up vhosts (and the webroots if files were already touched).
# Re-running is safe: vhosts are rewritten from the same templates, files are synced again.
set -Eeuo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
NGX=${PS_NGX:-/etc/nginx}                 # PS_* variables exist only so test-golive.sh can run this against a scratch tree
WEB=${PS_WEB:-/var/www}
LE=${PS_LE:-/etc/letsencrypt}
TEST=${PS_TEST:-0}
OWNER=${SUDO_USER:-owner}
OWNER_HOME=${PS_HOME:-$(getent passwd "$OWNER" | cut -d: -f6)}
STAGE=${PS_STAGE:-$OWNER_HOME/stage}
BKROOT=${PS_BACKUPS:-$OWNER_HOME/backups}
NGINX_TEST=${PS_NGINX_TEST:-nginx -t}
NGINX_RELOAD=${PS_NGINX_RELOAD:-systemctl reload nginx}

WWW_ROOT=$WEB/polarsystems
DOCS_ROOT=$WEB/docs.polarsystems.net
WWW_VHOST=$NGX/sites-enabled/polarsystems                       # a regular file, not a symlink
DOCS_VHOST=$NGX/sites-available/docs.polarsystems.net           # sites-enabled/ has the symlink
SNIP=$NGX/snippets/polarsystems
# Vhosts as found on 2026-12-03 (sha256). Anything else means someone changed them since: stop instead of overwriting.
PRE_WWW=dfcfd2cdf45fd1e05e39fe4235d6f94c4f678f8015dba70d9172199396fa8995
PRE_DOCS=45c1f132fa1b2ddda9be6c3bada956693cd376c33bf2ded304da42d5bdc5d677
# Top-level names in the old www root that belong to the old site (replaced or removed). Everything else is kept.
OLD_WWW="404.html about assets community contact docs download index.html legal privacy report support terms"

say()  { printf '\n== %s\n' "$*"; }
die()  { printf 'STOP: %s\n' "$*" >&2; exit 1; }

# ---------------------------------------------------------------- preflight
say "Preflight (run this inside tmux: a dropped ssh session must not stop it half way)"
[ "$TEST" = 1 ] || [ "$(id -u)" = 0 ] || die "run with sudo: sudo bash $0"
for d in www docs; do
  [ -d "$STAGE/$d" ] || die "$STAGE/$d is missing: run ops/golive/build-prod.sh first"
  for f in index.html 404.html sitemap.xml robots.txt static/site.css; do [ -s "$STAGE/$d/$f" ] || die "$STAGE/$d/$f is missing or empty"; done
done
[ -s "$STAGE/docs/search-index.json" ] || die "$STAGE/docs/search-index.json is missing"
grep -q 'https://www.polarsystems.net/' "$STAGE/www/sitemap.xml" || die "staged www is not a production build"
grep -rIqE '[a-z]+-testing\.polarsystems\.net' "$STAGE/www" && die "staged www mentions a testing host"
grep -rIq 'X-Robots\|noindex' "$STAGE/www/index.html" "$STAGE/docs/index.html" && die "staged home page carries noindex"
for f in www.conf docs.conf security-headers-site.conf security-headers-docs.conf; do [ -s "$HERE/nginx/$f" ] || die "$HERE/nginx/$f is missing"; done
for f in ps-visits-log.conf ps-contact-location.conf cloudflare-realip.conf; do [ -s "$SNIP/$f" ] || die "$SNIP/$f is missing"; done
stale=$(ls "$NGX"/sites-enabled/ 2>/dev/null | grep '^polarsystems\.' || true)
[ -z "$stale" ] || die "stale copies in $NGX/sites-enabled load as duplicate server blocks (and can break certbot's nginx authenticator at renewal): $(echo $stale). Move them first:"$'\n'"  sudo mkdir -p $BKROOT/old-sites-enabled && sudo mv $(for s in $stale; do printf '%s ' "$NGX/sites-enabled/$s"; done) $BKROOT/old-sites-enabled/"
[ -f "$WWW_VHOST" ] && [ ! -L "$WWW_VHOST" ] || die "$WWW_VHOST is not a regular file"
[ -d "$WWW_ROOT" ] && [ -d "$DOCS_ROOT" ] || die "webroot missing"
for pair in "$WWW_VHOST:$PRE_WWW" "$DOCS_VHOST:$PRE_DOCS"; do
  f=${pair%%:*}; h=${pair#*:}
  if [ "$(sha256sum "$f" | cut -d' ' -f1)" != "$h" ] && ! grep -q 'ps-golive-v1' "$f" && [ "${FORCE:-0}" != 1 ]; then
    die "$f changed since this script was written and is not ours. Review it (diff against $HERE/nginx/), then run with FORCE=1 to overwrite."
  fi
done
$NGINX_TEST >/dev/null 2>&1 || { $NGINX_TEST; die "nginx -t fails BEFORE any change: fix that first"; }
echo "stage: $(cat "$STAGE/BUILD-INFO" 2>/dev/null | tr '\n' ' ')"

# The apex must be covered by the certificate that www uses (checked on what nginx really serves).
if [ "${PS_SKIP_CERT:-0}" != 1 ]; then
  for h in polarsystems.net www.polarsystems.net; do
    san=$(echo | openssl s_client -connect 127.0.0.1:443 -servername "$h" 2>/dev/null | openssl x509 -noout -ext subjectAltName 2>/dev/null || true)
    grep -q "DNS:$h\b" <<<"$san" || die "the certificate served for $h does not cover $h (SAN: $(echo $san)). Get a certificate with both names first; nothing was changed."
  done
  echo "certificate covers polarsystems.net and www.polarsystems.net"
fi

# Where certbot renews the www certificate (webroot): the port-80 ACME location must point there.
ACME_ROOT=/var/www/letsencrypt
ren=$LE/renewal/polarsystems.net.conf
if [ -r "$ren" ]; then
  echo "certbot renewal: $(grep -E '^authenticator' "$ren" | head -1)"
  w=$(grep -E '^(www\.)?polarsystems\.net *=' "$ren" | head -1 | sed 's/^[^=]*= *//' || true)
  [ -z "$w" ] || { ACME_ROOT=$w; echo "certbot webroot for polarsystems.net: $ACME_ROOT"; }
else
  echo "NOTE: $ren not readable here; ACME challenges on port 80 are served from $ACME_ROOT (as the other sites do)"
fi

# ---------------------------------------------------------------- backup
say "Backup"
TS=$(date +%Y%m%d-%H%M%S)
BK=$BKROOT/golive-$TS
RERUN=0; if grep -q 'ps-golive-v1' "$WWW_VHOST"; then RERUN=1; BK=$BK-rerun; fi   # a second run backs up the already-new state
mkdir -p "$BK/nginx/sites-available" "$BK/nginx/sites-enabled" "$BK/nginx/snippets" "$BK/nginx/conf.d"
tar -C "$WEB" -czpf "$BK/www-polarsystems.tgz" polarsystems
tar -C "$WEB" -czpf "$BK/docs-polarsystems.tgz" docs.polarsystems.net
for t in www-polarsystems docs-polarsystems; do tar -tzf "$BK/$t.tgz" >/dev/null || die "backup $t.tgz is not readable"; done
cp -a "$WWW_VHOST" "$BK/nginx/sites-enabled/polarsystems"
cp -aL "$DOCS_VHOST" "$BK/nginx/sites-available/docs.polarsystems.net"
cp -a "$SNIP" "$BK/nginx/snippets/"
cp -a "$NGX"/conf.d/. "$BK/nginx/conf.d/"
ls -l "$NGX/sites-enabled" > "$BK/nginx/sites-enabled.ls"
stat -c '%a %U:%G %n' "$WWW_ROOT" "$DOCS_ROOT" > "$BK/webroot-owners.txt"
if [ "$RERUN" = 0 ]; then printf '%s\n' "$BK" > "$BKROOT/LATEST-GOLIVE-BACKUP"
else echo "re-run: this backup holds the NEW state; the rollback target stays $(cat "$BKROOT/LATEST-GOLIVE-BACKUP")"; fi
echo "backup: $BK ($(du -sh "$BK" | cut -f1))"

# ---------------------------------------------------------------- failure handling
PHASE=nginx
restore() {
  trap - ERR
  set +e
  printf '\n!! FAILED (phase: %s). Restoring from %s\n' "$PHASE" "$BK" >&2
  cp -a "$BK/nginx/sites-enabled/polarsystems" "$WWW_VHOST"
  cp -a "$BK/nginx/sites-available/docs.polarsystems.net" "$DOCS_VHOST"
  [ "$PHASE" != files ] || "$HERE/rollback.sh" --files-only "$BK"
  if $NGINX_TEST; then $NGINX_RELOAD && echo "old vhosts restored and nginx reloaded" >&2
  else echo "!! nginx -t fails even with the old vhosts: look at it by hand. Backup: $BK" >&2; fi
  exit 1
}
trap restore ERR
trap restore INT TERM HUP

# ---------------------------------------------------------------- nginx
say "nginx config (snippets, vhosts)"
install -d -m 755 "$SNIP"
install -m 644 "$HERE/nginx/security-headers-site.conf" "$SNIP/security-headers-site.conf"
install -m 644 "$HERE/nginx/security-headers-docs.conf" "$SNIP/security-headers-docs.conf"
w=$(readlink -f "$WWW_VHOST"); d=$(readlink -f "$DOCS_VHOST")
sed "s|@ACME_ROOT@|$ACME_ROOT|g" "$HERE/nginx/www.conf" > "$(dirname "$w")/.polarsystems.golive-new"
install -m 644 "$(dirname "$w")/.polarsystems.golive-new" "$w"; rm -f "$(dirname "$w")/.polarsystems.golive-new"
install -m 644 "$HERE/nginx/docs.conf" "$d"
[ -e "$NGX/sites-enabled/docs.polarsystems.net" ] || ln -s "$DOCS_VHOST" "$NGX/sites-enabled/docs.polarsystems.net"
$NGINX_TEST
$NGINX_RELOAD
sleep 1
smoke() { # origin check through nginx on this machine: $1 host, $2 path, $3 expected status
  local c; c=$(curl -sk --max-time 10 -o /dev/null -w '%{http_code}' --resolve "$1:${PS_HTTPS_PORT:-443}:127.0.0.1" "https://$1:${PS_HTTPS_PORT:-443}$2") || c=000
  [ "$c" = "$3" ] || { echo "smoke: https://$1$2 gave $c, expected $3" >&2; return 1; }
}
smoke www.polarsystems.net / 200
smoke docs.polarsystems.net / 200
echo "nginx reloaded with the new config; the old files still serve"

# ---------------------------------------------------------------- files
PHASE=files
sync_site() { # $1 stage dir, $2 root, $3 owner:group, $4 extra rsync args
  local src=$1 root=$2 own=$3; shift 3
  local mode own_args=() m u
  m=$(stat -c %a "$root"); u=$(stat -c %U:%G "$root")
  [ "$TEST" = 1 ] || own_args=(--chown="$own")
  rsync -rlt --chmod=D755,F644 "${own_args[@]}" "$src/static/" "$root/static/"          # assets first, pages after
  rsync -rlt --chmod=D755,F644 "${own_args[@]}" "$@" "$src/" "$root/"
  chmod "$m" "$root"; [ "$TEST" = 1 ] || chown "${u}" "$root"                            # rsync must not touch the root's own mode/owner
}
say "Files: www (kept in the root: everything not part of the old site)"
KEEP=""
for e in $(cd "$WWW_ROOT" && ls -A); do case " $OLD_WWW " in *" $e "*) ;; *) [ -e "$STAGE/www/$e" ] || KEEP="$KEEP $e";; esac; done
echo "preserved:$KEEP"
WWW_OWN=$(stat -c %U:%G "$WWW_ROOT/index.html")
sync_site "$STAGE/www" "$WWW_ROOT" "$WWW_OWN"
for e in $OLD_WWW; do   # now remove what the new site does not have (old directory pages, assets/, ...)
  if [ -d "$STAGE/www/$e" ]; then rsync -rlt --delete --chmod=D755,F644 $([ "$TEST" = 1 ] || echo --chown="$WWW_OWN") "$STAGE/www/$e/" "$WWW_ROOT/$e/"
  elif [ ! -e "$STAGE/www/$e" ]; then rm -rf "${WWW_ROOT:?}/$e"; fi
done
say "Files: docs (mdBook replaced)"
DOCS_OWN=$(stat -c %U:%G "$DOCS_ROOT/index.html")
sync_site "$STAGE/docs" "$DOCS_ROOT" "$DOCS_OWN" --delete

# Secrets and repository leftovers in the old root (.git with a token, .github, vpn.ovpn with a private key, ...):
# MOVED out of the web root into a root-only directory (nothing is deleted; the backup tgz has them too).
say "Moving secrets and dotfiles out of the www root"
EXTRAS=${PS_EXTRAS:-$([ "$TEST" = 1 ] && echo "$OWNER_HOME" || echo /root)}/old-www-extras-$TS
mkdir -p "$EXTRAS"; chmod 700 "$EXTRAS"
moved=0
while IFS= read -r -d '' p; do
  rel=${p#"$WWW_ROOT"/}
  [ -e "$p" ] || continue
  mkdir -p "$EXTRAS/$(dirname "$rel")"; mv "$p" "$EXTRAS/$rel"; echo "moved: $rel"; moved=$((moved+1))
done < <(find "$WWW_ROOT" -mindepth 1 -maxdepth 3 \( -name '.*' -o -name '*.ovpn' -o -name '*.key' -o -name '*.pem' -o -name '*.crt' -o -name '*.env' -o -name '*.bak' -o -name '*.sql' -o -name '*.old' -o -name '*~' -o -name '*.tgz' -o -name '*.zip' -o -iname 'backup*' \) -prune -print0)
echo "$moved item(s) moved to $EXTRAS (mode 700)"

# ---------------------------------------------------------------- verify
PHASE=verify
trap - ERR INT TERM HUP
say "Check (origin, this machine)"
R="--resolve www.polarsystems.net:443:127.0.0.1 --resolve polarsystems.net:443:127.0.0.1 --resolve docs.polarsystems.net:443:127.0.0.1"
R="$R --resolve www.polarsystems.net:80:127.0.0.1 --resolve polarsystems.net:80:127.0.0.1 --resolve docs.polarsystems.net:80:127.0.0.1"
if [ "$TEST" = 1 ]; then echo "(test mode: no origin check)"; elif PS_CURL="-k $R" "$HERE/verify-live.sh"; then V=ok; else V=FAILED; fi

chown -R "$OWNER": "$BK" 2>/dev/null || true
say "Done"
cat <<EOM
Backup:   $BK
Moved:    secrets/dotfiles from the old www root -> $EXTRAS (review, rotate keys/tokens, then delete)
Changed:  $WWW_VHOST, $DOCS_VHOST, $SNIP/security-headers-{site,docs}.conf, the two webroots
Checks:   ${V:-skipped}
Rollback: sudo bash $HERE/rollback.sh $([ "$RERUN" = 1 ] && cat "$BKROOT/LATEST-GOLIVE-BACKUP" || echo "$BK")     (no argument = the original pre-go-live backup)
Next:     purge the Cloudflare cache for polarsystems.net; sudo certbot renew --dry-run --cert-name polarsystems.net; then: $HERE/verify-live.sh   (no sudo)
EOM
