#!/usr/bin/env bash
# Rehearsal on the server WITHOUT root and without touching the live setup: copies the current vhosts and webroots to a
# scratch dir, runs golive.sh (and rollback.sh) against that copy in test mode, with a throwaway nginx on 127.0.0.1:18443/18080
# (self-signed certificate, fake contact backend on :18795), then runs verify-live.sh against it. Deletes everything on exit.
#   bash ~/stage/golive/test-local.sh
set -Eeuo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
STAGE=${PS_STAGE:-$HOME/stage}
T=$(mktemp -d "$HOME/golive-test.XXXXXX")
backend=""
cleanup() { kill "$(cat "$T/nginx.pid" 2>/dev/null)" 2>/dev/null || true; [ -z "$backend" ] || kill "$backend" 2>/dev/null || true; sleep 0.3; rm -rf "$T"; echo "cleaned up $T"; }
trap cleanup EXIT
mkdir -p "$T"/{web,logs,acme,tmp,etc,render,home/backups}
# live copies (read only)
cp -a /etc/nginx/sites-available /etc/nginx/snippets /etc/nginx/conf.d "$T/etc/"
mkdir "$T/etc/sites-enabled"; cp -a /etc/nginx/sites-enabled/polarsystems "$T/etc/sites-enabled/"
ln -s "$T/etc/sites-available/docs.polarsystems.net" "$T/etc/sites-enabled/docs.polarsystems.net"
cp -a /var/www/polarsystems /var/www/docs.polarsystems.net /var/www/errors "$T/web/" 2>/dev/null || true
cp -a "$T/web/polarsystems" "$T/orig-www"; cp -a "$T/web/docs.polarsystems.net" "$T/orig-docs"; cp -a "$T/etc/sites-enabled/polarsystems" "$T/orig-vhost-www"; cp -aL "$T/etc/sites-available/docs.polarsystems.net" "$T/orig-vhost-docs"
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=test -keyout "$T/key.pem" -out "$T/cert.pem" 2>/dev/null
python3 - "$T" <<'PY' &
import sys, http.server
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self): self.send_response(204); self.end_headers()
    def log_message(self, *a): pass
http.server.HTTPServer(("127.0.0.1", 18795), H).serve_forever()
PY
backend=$!

# Render the scratch config into something an unprivileged nginx can load (ports, paths, certificate).
render() {
  rm -rf "$T/render"; mkdir -p "$T/render/sites" "$T/render/snip" "$T/render/conf.d"
  local sedex=(-e "s|/etc/nginx/snippets/polarsystems/|$T/render/snip/|g" -e "s|^\( *listen \)443 ssl;|\1127.0.0.1:18443 ssl;|" -e "s|^\( *listen \)80;|\1127.0.0.1:18080;|"
    -e '/listen \[::\]/d' -e "s|/etc/letsencrypt/live/[^/]*/fullchain.pem|$T/cert.pem|" -e "s|/etc/letsencrypt/live/[^/]*/privkey.pem|$T/key.pem|"
    -e '/options-ssl-nginx.conf/d;/ssl_dhparam/d' -e "s|/var/www/errors/|$T/web/errors/|g" -e "s|/var/www/polarsystems;|$T/web/polarsystems;|" -e "s|/var/www/docs.polarsystems.net;|$T/web/docs.polarsystems.net;|"
    -e "s|/var/www/letsencrypt|$T/acme|g" -e "s|root /home[^;]*;|&|" -e "s|/var/log/nginx/|$T/logs/|g" -e "s|/var/log/ps-stats/|$T/logs/|g" -e 's|127.0.0.1:8795|127.0.0.1:18795|')
  for f in "$T"/etc/snippets/polarsystems/*; do sed "${sedex[@]}" "$f" > "$T/render/snip/$(basename "$f")"; done
  for f in "$T"/etc/conf.d/*; do cp "$f" "$T/render/conf.d/"; done
  for f in "$T"/etc/sites-enabled/*; do sed "${sedex[@]}" "$f" > "$T/render/sites/$(basename "$f")"; done
  cat > "$T/render/nginx.conf" <<CONF
worker_processes 1; pid $T/nginx.pid; error_log $T/logs/error.log info; daemon on;
events { worker_connections 64; }
http { include /etc/nginx/mime.types; default_type application/octet-stream; gzip on; access_log $T/logs/access.log;
  client_body_temp_path $T/tmp/cb; proxy_temp_path $T/tmp/px; fastcgi_temp_path $T/tmp/fc; uwsgi_temp_path $T/tmp/uw; scgi_temp_path $T/tmp/sc;
  include $T/render/conf.d/*.conf; include $T/render/sites/*; }
CONF
}
NG_STR="nginx -e $T/logs/startup.log -p $T/"
ngx_test()   { render; if [ -e "$T/failflag" ] && grep -q ps-golive-v1 "$T/etc/sites-enabled/polarsystems"; then echo "(injected failure)"; return 1; fi; $NG_STR -t -c "$T/render/nginx.conf" 2>&1 | grep -v 'warn' >&2; [ "${PIPESTATUS[0]}" = 0 ]; }
ngx_reload() { render; if [ -s "$T/nginx.pid" ] && kill -0 "$(cat "$T/nginx.pid")" 2>/dev/null; then kill -HUP "$(cat "$T/nginx.pid")"; else $NG_STR -c "$T/render/nginx.conf"; fi; sleep 0.5; }
export PS_TEST=1 PS_SKIP_CERT=1 PS_NGX="$T/etc" PS_WEB="$T/web" PS_HOME="$T/home" PS_STAGE="$STAGE" PS_BACKUPS="$T/home/backups" PS_LE="$T/none" PS_HTTPS_PORT=18443
export PS_NGINX_TEST=ngx_test PS_NGINX_RELOAD=ngx_reload T NG_STR
export -f ngx_test ngx_reload render
pass=0; nok() { echo "TEST FAIL: $*"; pass=1; }
same() { diff -r "$1" "$2" >/dev/null 2>&1 || nok "$3 differs from the original"; }

echo "### 1. golive.sh with a failing nginx -t after the edit: must restore the vhosts"
ngx_reload
touch "$T/failflag"
if bash "$HERE/golive.sh" >"$T/run1.log" 2>&1; then nok "golive should have failed"; fi
tail -4 "$T/run1.log"
rm "$T/failflag"
same "$T/orig-vhost-www" "$T/etc/sites-enabled/polarsystems" "www vhost after failed run"
same "$T/orig-vhost-docs" "$T/etc/sites-available/docs.polarsystems.net" "docs vhost after failed run"
same "$T/orig-www" "$T/web/polarsystems" "www webroot after failed run"

echo "### 2. golive.sh for real (twice: idempotent)"
bash "$HERE/golive.sh" >"$T/run2.log" 2>&1 || { tail -30 "$T/run2.log"; nok "golive failed"; }
grep -E 'preserved|backup:|certbot|reloaded' "$T/run2.log"
bash "$HERE/golive.sh" >"$T/run3.log" 2>&1 || { tail -30 "$T/run3.log"; nok "second golive failed"; }
ls "$T/web/polarsystems" -A | tr '\n' ' '; echo
[ ! -e "$T/web/polarsystems/.git" ] && [ ! -e "$T/web/polarsystems/vpn.ovpn" ] && ls "$T"/home/old-www-extras-*/ >/dev/null && echo "ok   .git, .github, vpn.ovpn moved out of the root" || nok "extras not moved"
echo "### 3. verify-live.sh against the throwaway nginx"
R=""; for h in www.polarsystems.net polarsystems.net docs.polarsystems.net; do R="$R --resolve $h:18443:127.0.0.1 --resolve $h:18080:127.0.0.1"; done
WWW=https://www.polarsystems.net:18443 DOCS=https://docs.polarsystems.net:18443 APEX=https://polarsystems.net:18443 \
HTTP_APEX=http://polarsystems.net:18080 HTTP_WWW=http://www.polarsystems.net:18080 HTTP_DOCS=http://docs.polarsystems.net:18080 \
PS_CURL="-k $R" PS_STRIP=":18443" bash "$HERE/verify-live.sh" > "$T/verify.log" 2>&1 || nok "verify-live reported failures"
grep -E '^FAIL|checks passed' "$T/verify.log"
echo "### 4. extra: contact POST reaches the backend, POST elsewhere"
c=$(curl -sk -o /dev/null -w '%{http_code}' -X POST --data 'a=b' --resolve www.polarsystems.net:18443:127.0.0.1 https://www.polarsystems.net:18443/contact/send); [ "$c" = 204 ] && echo "ok   POST /contact/send -> backend (204)" || nok "POST /contact/send gave $c"
curl -sk -I --resolve www.polarsystems.net:18443:127.0.0.1 https://www.polarsystems.net:18443/ | grep -i -E '^(strict|content-sec|x-frame|cross-origin|referrer|x-content)' | cut -c1-90
echo "### 5. rollback.sh restores everything"
bash "$HERE/rollback.sh" >"$T/run4.log" 2>&1 || { tail -20 "$T/run4.log"; nok "rollback failed"; }
tail -2 "$T/run4.log"
same "$T/orig-vhost-www" "$T/etc/sites-enabled/polarsystems" "www vhost after rollback"
same "$T/orig-vhost-docs" "$T/etc/sites-available/docs.polarsystems.net" "docs vhost after rollback"
same "$T/orig-www" "$T/web/polarsystems" "www webroot after rollback"
same "$T/orig-docs" "$T/web/docs.polarsystems.net" "docs webroot after rollback"
[ "$pass" = 0 ] && echo "ALL REHEARSAL STEPS PASSED" || { echo "SOME STEPS FAILED"; exit 1; }
