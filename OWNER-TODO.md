# Owner TODO (server, nginx, DNS)

Items the site build cannot do. From the SEO and GDPR audits, 2026-12-03.

## Before the production swap
- Remove `X-Robots-Tag: noindex, nofollow` from the www and docs production vhosts (and any shared include). Keep it on all `*-testing` hosts. Check: `curl -sI https://www.polarsystems.net/ | grep -i robots` prints nothing.
- Build with production hosts (no `POLAR_TESTING`), then `grep -rl testing build/ docs-site/build/` must be empty.
- 301 `http://` and `https://polarsystems.net/*` to `https://www.polarsystems.net$request_uri` (needs an apex certificate).
- Copy the testing rule that 301s old `.html` URLs on www to clean URLs.
- Search Console: domain property for polarsystems.net (DNS TXT), submit both sitemaps. Bing: import from Search Console.
- Point the Discord invite text, GitHub README and Discord profile at the production URLs.

## nginx, both hosts
- www: install the contact backend from `ops/contact/` with its nginx location for `POST /contact/send` (it should redirect to `/contact/sent` or `/contact/failed`). Until then the form on www-testing lands on a 404.
- docs CSP: add `connect-src 'self'`, or the instant docs search cannot fetch `/search-index.json` (the form fallback still works).
- www: `rewrite ^/(.+)/$ /$1 permanent;` so stray trailing-slash links do not 404.
- `/favicon.ico` is now in each build root; check it is served (not caught by a location rule).
- MIME: `types { application/manifest+json webmanifest; }` for `/static/manifest.webmanifest`.
- docs: `location = /search-index.json { add_header X-Robots-Tag "noindex" always; }` (repeat the security headers there, `add_header` in a location drops inherited ones). `/search` results: add `<meta name="robots" content="noindex,follow">` to the polarweb search template; robots.txt now has `Disallow: /search`.
- `/static/og.png`: send `Cross-Origin-Resource-Policy: cross-origin` (each host ships its own copy, so this only matters for embeds).
- gzip or brotli for html, css, js, svg, json; `Cache-Control: max-age=31536000, immutable` for `/static/` (CSS and JS carry `?v=` hashes; fonts change rarely, 30 days is fine).
- 404 pages: `error_page 404 /404.html;` on www-testing and www.

## Privacy facts to confirm (the privacy page states these)
- Hosted PolarBot data is on the project's own server in Sweden; confirm no other company processes it (backups, DNS/CDN proxy, monitoring) before the hosted bot opens.
- How long ordinary nginx access and error logs are kept (the page does not give a number yet).
- `ps_theme` cookie lifetime (the GDPR report suggests 180 days); it must be set only after a click.
- Visitor counter: check the privacy page wording against `ops/stats/PRIVACY-FACTS.md` once it exists.
- Auto-reply from no-reply@: only to mail that passed spam checks, never to bulk/list/`Auto-Submitted` mail, at most once per sender per 7 days; no-reply@ must not accept mail.
- RFC 2142 aliases (`abuse@`, `postmaster@`) exist.
