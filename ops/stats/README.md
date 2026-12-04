# Visitor counter (no cookies, no JavaScript, no third parties)

- nginx writes one line per real page view (GET, 200/304, HTML page, not a bot) to `/var/log/ps-stats/visits.log` (mode 640, root:adm): day, host, path, network (IPv4 /24, IPv6 /48), User-Agent. The raw IP is never written.
- `ps-aggregate` (systemd timer `ps-stats.timer`, daily 00:10) counts distinct visitors per host and day with a random salt that lives in memory for that one day only, appends to `/var/lib/ps-stats/daily.csv` (`day,host,visitors,views`, host `*` = all hosts) and `pages.csv` (`day,host,path,views`), and deletes the raw lines of finished days. Fallback: logrotate keeps the raw log at most 2 days.
- `ps-stats [-n 30]` prints visitors per day and host, sums and top pages. It needs only read access to `/var/lib/ps-stats` (group `adm`).
- Files: `ps-visits.conf` (http context: maps and log_format, installed as `/etc/nginx/conf.d/ps-visits.conf`), `ps-visits-log.conf` (one `access_log ... if=$ps_count;` line, included at server level), `edit-vhost.py`, `install.sh`, units, logrotate, `test.sh`.
- Install: `sudo ./install.sh` in this directory. It replaces the server-level `access_log off;` in the HTTPS block of polarsystems (www, the live file sites-enabled/polarsystems), docs, www-testing and docs-testing with `include /etc/nginx/snippets/polarsystems/ps-visits-log.conf;` (www has none, so the include is added after server_name), backs up everything as `*.bak-psstats-<time>`, runs `nginx -t` (restores on failure), then reloads.
- Undo: restore the `.bak-psstats-*` vhosts, delete `/etc/nginx/conf.d/ps-visits.conf`, `nginx -t && systemctl reload nginx`, `systemctl disable --now ps-stats.timer`.
- Test locally: `./test.sh`.
