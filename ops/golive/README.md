# Go-live: www.polarsystems.net and docs.polarsystems.net

Owner commands, in order (the staged files are already on the server; steps 1-2 only after a new commit):
1. `ops/golive/build-prod.sh` (laptop): production build in a scratch copy, link checks, no-testing/no-noindex checks, stages ~/stage/{www,docs,golive}.
2. `ssh server bash ~/stage/golive/test-local.sh` (no sudo): rehearsal against a copy of the live config with a throwaway nginx; must end "ALL REHEARSAL STEPS PASSED".
3. `ssh server`, inside tmux, then `sudo bash ~/stage/golive/golive.sh`: backup -> nginx config -> `nginx -t` -> reload -> files -> origin checks. Failure restores the old vhosts (and files).
4. Purge the Cloudflare cache for polarsystems.net, then `ops/golive/verify-live.sh` (no sudo) and `sudo certbot renew --dry-run --cert-name polarsystems.net`.
5. Undo: `sudo bash ~/stage/golive/rollback.sh` (reads ~/backups/LATEST-GOLIVE-BACKUP, or give a backup directory).

What golive.sh changes (everything else stays):
- `/etc/nginx/sites-enabled/polarsystems` (www) and `/etc/nginx/sites-available/docs.polarsystems.net` are rewritten from `nginx/www.conf` and `nginx/docs.conf`
  (certificates, stats and contact includes kept). New snippets `security-headers-site.conf` and `security-headers-docs.conf`; no X-Robots-Tag.
- www: theme cookie -> `data-theme`, clean URLs with a 301 from `*.html`, apex http+https -> https://www, old URLs -> new ones (map `$ps_old_www`),
  own 404 page, caching, webmanifest type, `.ovpn` and dotfiles return 404, Cloudflare real-IP include. docs: same theme/caching, map `$ps_old_docs`, no `/search` backend.
- Redirects from old URLs and `*.html` are 302 for now (a cached 301 would outlive a rollback): switch them to 301 in `nginx/www.conf`/`docs.conf` after two weeks. Apex->www and http->https stay 301.
- Webroots: www keeps `data/` and `preset/`; old pages and `assets/` are replaced. docs: old mdBook files replaced. Owners and modes are kept.
- The script stops before any change if: not root, a staging dir is missing, `nginx -t` fails, the certificate lacks the apex or www, or a vhost differs from the one it was written for (then `FORCE=1`).
- Backups: `~/backups/golive-<time>/` (both webroots, both vhosts, snippets, conf.d); the older `live-before-newsite-*` backup is untouched.

Secrets: `.git` (holds a token), `.github` and `vpn.ovpn` (private key) are MOVED (if still present; it reports 0 items otherwise) to `/root/old-www-extras-<time>/` (mode 700), not deleted; rotate them.
Cloudflare: purge the cache for polarsystems.net after go-live (step 4), or visitors keep getting old pages.

Not covered: Search Console/Bing, Discord/GitHub links (see OWNER-TODO.md).
