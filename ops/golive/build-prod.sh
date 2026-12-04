#!/usr/bin/env bash
# Build both sites for PRODUCTION (no POLAR_TESTING) in a scratch copy, check them, and stage them on the server
# (~/stage/www, ~/stage/docs, ~/stage/golive). Changes nothing under /etc or /var/www. Run from anywhere.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
SERVER=${SERVER:-server}
unset POLAR_TESTING
# No polarweb serves production docs: build the docs without the /search form (set PS_DOCS_FORM=1 once it does).
[ "${PS_DOCS_FORM:-0}" = 1 ] || export POLAR_DOCS_NO_FORM=1

S=$(mktemp -d); trap 'rm -rf "$S"' EXIT
git -C "$REPO" status --porcelain | grep -v ' ops/golive/' | sed 's/^/uncommitted (built as is): /' || true
rsync -a --exclude build --exclude shots --exclude __pycache__ --exclude ops "$REPO/" "$S/"   # .git stays: sitemap dates
cd "$S"
python3 build.py
python3 docs-site/build.py
python3 tools/check.py
python3 tools/check.py docs

echo "== production checks"
err=0
no() { echo "FAIL: $1"; err=1; }
[ -z "$(grep -rIlE '[a-z]+-testing\.polarsystems\.net|X-Robots' build)" ] || no "www build mentions a testing host: $(grep -rIlE '[a-z]+-testing\.polarsystems\.net' build)"
# docs: testing hosts may only appear as words in the operations text, never in a link, a sitemap or robots.txt
grep -rIE '(href|src|content|action)="[^"]*-testing\.polarsystems|<loc>[^<]*-testing|^Sitemap:.*testing' docs-site/build | grep -v search-index.json && no "docs build links a testing host" || true
prose=$(grep -rIlE -- '-testing\.polarsystems\.net' docs-site/build || true)
[ -z "$prose" ] || echo "WARN: docs text names testing hosts (words, not links): $prose"
unexpected=$( { grep -rIl noindex build docs-site/build || true; } | sed 's|^docs-site/||' | grep -vE '^build/(404|contact/sent|contact/failed|feedback|feedback/sent|feedback/failed)\.html$' || true)
[ -z "$unexpected" ] || no "noindex outside the 404/sent/failed pages: $unexpected"
grep -q '^Sitemap: https://www.polarsystems.net/sitemap.xml' build/robots.txt || no "www robots.txt sitemap host"
grep -q '^Sitemap: https://docs.polarsystems.net/sitemap.xml' docs-site/build/robots.txt || no "docs robots.txt sitemap host"
grep -q 'action="/search"' docs-site/build/index.html && [ "${PS_DOCS_FORM:-0}" != 1 ] && no "docs still has the /search form"
grep -q '<link rel="canonical" href="https://www.polarsystems.net/' build/index.html || no "www canonical host"
for f in build/index.html build/404.html build/static/site.css docs-site/build/index.html docs-site/build/404.html docs-site/build/search-index.json; do [ -s "$f" ] || no "missing $f"; done
[ "$err" = 0 ] || { echo "Not staged: checks failed."; exit 1; }

echo "== staging on $SERVER:~/stage"
ssh "$SERVER" "bash -c 'mkdir -p ~/stage/www ~/stage/docs ~/stage/golive'"
rsync -a --delete build/ "$SERVER:stage/www/"
rsync -a --delete docs-site/build/ "$SERVER:stage/docs/"
rsync -a --delete --exclude test-nginx.log "$HERE/" "$SERVER:stage/golive/"
{ echo "commit $(git -C "$REPO" rev-parse --short HEAD) built $(date -u +%FT%TZ)"; (cd build && find . -type f | wc -l | sed 's/$/ www files/'); (cd docs-site/build && find . -type f | wc -l | sed 's/$/ docs files/'); } | ssh "$SERVER" "bash -c 'cat > ~/stage/BUILD-INFO'"
echo "Staged. Next: ssh $SERVER, then: sudo bash ~/stage/golive/golive.sh"
