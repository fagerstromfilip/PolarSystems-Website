#!/usr/bin/env python3
"""edit-vhost.py FILE: in the HTTPS server block (the one with "listen 443") put the visit-log include at
server level. An existing server-level "access_log off;" is replaced by it (nginx ignores any access_log
that follows an "off" in the same block); without one, it goes right after server_name. Idempotent."""
import re, sys

INC = "include /etc/nginx/snippets/polarsystems/ps-visits-log.conf;"
path = sys.argv[1]
lines = open(path).read().split("\n")
if any(INC in l for l in lines):
    sys.exit("already done: " + path)
start = next(i for i, l in enumerate(lines) if re.match(r"server\s*\{", l) and any(
    "listen 443" in m for m in lines[i:next(j for j in range(i, len(lines)) if lines[j] == "}")]))
end = next(j for j in range(start, len(lines)) if lines[j] == "}")
note = "    # Visit counter: one anonymous line per page view (no cookie, no IP). See ops/stats."
for i in range(start, end):
    if re.fullmatch(r"    access_log off;", lines[i]):
        if "no access log" in lines[i - 1]:
            lines[i - 1:i + 1] = [note, "    " + INC]
        else:
            lines[i:i + 1] = [note, "    " + INC]
        break
else:
    i = next(i for i in range(start, end) if re.match(r"    server_name ", lines[i]))
    lines[i + 1:i + 1] = ["", note, "    " + INC]
open(path, "w").write("\n".join(lines))
