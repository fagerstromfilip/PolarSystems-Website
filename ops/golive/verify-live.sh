#!/usr/bin/env bash
# Smoke test of the production sites over HTTPS. No sudo. Exit status 1 if any check fails.
# Overrides (used by test-nginx.sh against a throwaway nginx): WWW, DOCS, APEX, HTTP_APEX, HTTP_WWW, HTTP_DOCS (base URLs), PS_CURL (extra curl
# arguments), PS_STRIP (text removed from Location headers, e.g. ":18443").
set -u
WWW=${WWW:-https://www.polarsystems.net}
DOCS=${DOCS:-https://docs.polarsystems.net}
APEX=${APEX:-https://polarsystems.net}
HTTP_APEX=${HTTP_APEX:-http://polarsystems.net}
HTTP_WWW=${HTTP_WWW:-http://www.polarsystems.net}
HTTP_DOCS=${HTTP_DOCS:-http://docs.polarsystems.net}
read -r -a CURL <<<"curl -sS --max-time 20 ${PS_CURL:-}"
fail=0 n=0
ok()  { n=$((n+1)); printf 'ok   %s\n' "$1"; }
bad() { n=$((n+1)); fail=$((fail+1)); printf 'FAIL %s\n' "$1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
hdrs() { "${CURL[@]}" -o /dev/null -D - "$@" | tr -d '\r'; }       # response headers
code() { "${CURL[@]}" -o /dev/null -w '%{http_code}' "$@"; }
loc()  { hdrs "$@" | sed -n 's/^[Ll]ocation: //p' | head -1 | sed "s|${PS_STRIP:-@@none@@}||"; }
count() { grep -c -i "^$1:" <<<"$2"; }

echo "== www: $WWW"
h=$(hdrs "$WWW/")
check "www / is 200"                    '[ "$(code "$WWW/")" = 200 ]'
check "www: no X-Robots-Tag"            '! grep -qi "^x-robots-tag" <<<"$h"'
check "www: CSP present, once"          '[ "$(count content-security-policy "$h")" = 1 ] && grep -qi "default-src .none." <<<"$h"'
check "www: HSTS/nosniff/Referrer once" '[ "$(count strict-transport-security "$h")" = 1 ] && [ "$(count x-content-type-options "$h")" = 1 ] && [ "$(count referrer-policy "$h")" = 1 ] && [ "$(count x-frame-options "$h")" = 1 ]'
sm=$("${CURL[@]}" "$WWW/sitemap.xml"); rb=$("${CURL[@]}" "$WWW/robots.txt")
check "www sitemap: production hosts only" 'grep -q "<loc>https://www.polarsystems.net/" <<<"$sm" && ! grep -q testing <<<"$sm"'
check "www robots.txt: production sitemap" 'grep -q "^Sitemap: https://www.polarsystems.net/sitemap.xml" <<<"$rb" && ! grep -q testing <<<"$rb"'
for u in $(grep -o '<loc>[^<]*' <<<"$sm" | sed 's/<loc>//'); do
  p=${u#https://www.polarsystems.net}; check "www page $p is 200" '[ "$(code "$WWW$p")" = 200 ]'
  check "www page $p has no owner name" '! "${CURL[@]}" "$WWW$p" | grep -qi "${PS_OWNER_MARK:-__unset__}"'
done
check "www /contact has the form (POST /contact/send)" '"${CURL[@]}" "$WWW/contact" | grep -q "action=\"/contact/send\""'
check "www GET /contact/send is not served (303 to /contact/failed)" '[ "$(code "$WWW/contact/send")" = 303 ] && [ "$(loc "$WWW/contact/send")" = "https://www.polarsystems.net/contact/failed" ]'
check "www /contact/sent and /contact/failed are 200" '[ "$(code "$WWW/contact/sent")" = 200 ] && [ "$(code "$WWW/contact/failed")" = 200 ]'
check "www /about.html -> /about"       '[ "$(loc "$WWW/about.html")" = "https://www.polarsystems.net/about" ]'
check "www /index.html -> /"            '[ "$(loc "$WWW/index.html")" = "https://www.polarsystems.net/" ]'
check "apex https -> www (path+query)"  '[ "$(loc "$APEX/about?x=1")" = "https://www.polarsystems.net/about?x=1" ]'
check "apex http -> www"                '[ "$(loc "$HTTP_APEX/about")" = "https://www.polarsystems.net/about" ]'
check "www http -> https"               '[ "$(loc "$HTTP_WWW/about")" = "https://www.polarsystems.net/about" ]'
check "theme cookie sets data-theme"    '"${CURL[@]}" -H "Cookie: ps_theme=dark" "$WWW/" | grep -q "<html lang=\"en\" data-theme=\"dark\">" && ! "${CURL[@]}" "$WWW/" | grep -q "data-theme="'
check "no link to the account host anywhere on the home pages" '! "${CURL[@]}" "$WWW/" | grep -qi "account\.polarsystems\.net" && ! "${CURL[@]}" "$DOCS/" | grep -qi "account\.polarsystems\.net"'
check "query string is not an .html redirect" '[ "$(code "$WWW/about?x=b.html")" = 200 ]'
for pair in "/about/:/about" "/privacy/:/privacy" "/community/discord/:/community" "/contact/:/contact" "/docs/:/docs" \
            "/docs/polarbot/:https://docs.polarsystems.net/polarbot/overview.html" "/docs/getting-started/:https://docs.polarsystems.net/quick-start.html" \
            "/docs/polarapi/:/docs" "/game-servers.html:https://docs.polarsystems.net/coming/game-servers.html"; do
  from=${pair%%:*}; to=${pair#*:}; case $to in /*) to=https://www.polarsystems.net$to;; esac
  check "www old URL $from -> $to" '[ "$(loc "$WWW$from")" = "$to" ]'
done
check "www css is text/css"             'hdrs "$WWW/static/site.css" | grep -qi "^content-type: text/css"'
check "www js is javascript"            'hdrs "$WWW/static/site.js" | grep -qi "^content-type: \(application\|text\)/javascript"'
check "www font is font/woff2"          'hdrs "$WWW/static/fonts/newsreader.woff2" | grep -qi "^content-type: font/woff2"'
check "www manifest content type"       'hdrs "$WWW/static/manifest.webmanifest" | grep -qi "^content-type: application/manifest+json"'
check "www /favicon.ico is 200"         '[ "$(code "$WWW/favicon.ico")" = 200 ]'
check "www 404 page, 404 status"        '[ "$(code "$WWW/no-such-page")" = 404 ] && "${CURL[@]}" "$WWW/no-such-page" | grep -q "Page not found"'
check "www hidden files and secrets are 404" '[ "$(code "$WWW/.git/config")" = 404 ] && [ "$(code "$WWW/vpn.ovpn")" = 404 ] && [ "$(code "$WWW/.github/workflows/static.yml")" = 404 ] && [ "$(code "$WWW/.env")" = 404 ]'

echo "== docs: $DOCS"
h=$(hdrs "$DOCS/")
check "docs / is 200"                   '[ "$(code "$DOCS/")" = 200 ]'
check "docs: no X-Robots-Tag"           '! grep -qi "^x-robots-tag" <<<"$h"'
check "docs: CSP once, with connect-src" '[ "$(count content-security-policy "$h")" = 1 ] && grep -qi "connect-src .self." <<<"$h"'
check "docs: HSTS/nosniff once"         '[ "$(count strict-transport-security "$h")" = 1 ] && [ "$(count x-content-type-options "$h")" = 1 ]'
sm=$("${CURL[@]}" "$DOCS/sitemap.xml"); rb=$("${CURL[@]}" "$DOCS/robots.txt")
check "docs sitemap: production hosts only" 'grep -q "<loc>https://docs.polarsystems.net/" <<<"$sm" && ! grep -q testing <<<"$sm"'
check "docs robots.txt: production sitemap" 'grep -q "^Sitemap: https://docs.polarsystems.net/sitemap.xml" <<<"$rb" && ! grep -q testing <<<"$rb"'
for u in $(grep -o '<loc>[^<]*' <<<"$sm" | sed 's/<loc>//'); do
  p=${u#https://docs.polarsystems.net}; check "docs page $p is 200" '[ "$(code "$DOCS$p")" = 200 ]'
  check "docs page $p has no owner name" '! "${CURL[@]}" "$DOCS$p" | grep -qi "${PS_OWNER_MARK:-__unset__}"'
done
check "docs: search needs-JavaScript note, no /search form" 'p=$("${CURL[@]}" "$DOCS/"); grep -q "Search needs JavaScript" <<<"$p" && ! grep -q "action=\"/search\"" <<<"$p"'
check "docs search-index.json: json, noindex, CSP" 'h=$(hdrs "$DOCS/search-index.json"); grep -qi "^content-type: application/json" <<<"$h" && grep -qi "^x-robots-tag: noindex" <<<"$h" && grep -qi "^content-security-policy" <<<"$h"'
check "docs theme cookie sets data-theme" '"${CURL[@]}" -H "Cookie: ps_theme=light" "$DOCS/" | grep -q "data-theme=\"light\""'
for pair in "/coming/polarcraft.html:/coming/polarbridge.html" "/coming/polarinstall.html:/polarinstall/install.html" "/print.html:/" "/toc.html:/"; do
  from=${pair%%:*}; to=${pair#*:}; case $to in /*) to=https://docs.polarsystems.net$to;; esac
  check "docs old URL $from -> $to" '[ "$(loc "$DOCS$from")" = "$to" ]'
done
check "docs POST is 405"                '[ "$(code -X POST "$DOCS/")" = 405 ]'
check "docs css/js/font types"          'hdrs "$DOCS/static/site.css" | grep -qi "^content-type: text/css" && hdrs "$DOCS/static/site.js" | grep -qi "javascript" && hdrs "$DOCS/static/fonts/newsreader.woff2" | grep -qi "font/woff2"'
check "docs hidden files are 404"         '[ "$(code "$DOCS/.git/config")" = 404 ]'
check "docs 404 page, 404 status"       '[ "$(code "$DOCS/no-such-page.html")" = 404 ] && "${CURL[@]}" "$DOCS/no-such-page.html" | grep -q "not in the docs"'
check "docs http -> https"              '[ "$(loc "$HTTP_DOCS/quick-start.html")" = "https://docs.polarsystems.net/quick-start.html" ]'

echo "== $((n-fail))/$n checks passed"
[ "$fail" = 0 ]
