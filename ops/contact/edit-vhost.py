#!/usr/bin/env python3
"""edit-vhost.py FILE: in the HTTPS server block (the one with "listen 443")
1. add the contact include right after server_name;
2. if the block has the server-level read-only check `if ($request_method !~ ^(GET|HEAD)$) { return 405; }` (it runs
   before location matching and would block the form), let POST through for /contact/send and /feedback/<ticket>.
Idempotent; exits non-zero with a message if there was nothing to change."""
import re, sys

INC = "include /etc/nginx/snippets/polarsystems/ps-contact-location.conf;"
OLD = re.compile(r"( *)if \(\$request_method !~ \^\(GET\|HEAD\)\$\) \{\n\s*return 405;\n\s*\}")
NEW = ("{i}# POST only for the contact form backend (ops/contact); every other POST stays 405.\n"
       "{i}set $ps_contact_m $request_method;\n"
       "{i}if ($uri ~ ^(/contact/send$|/feedback/)) {{ set $ps_contact_m GET; }}\n"
       "{i}if ($ps_contact_m !~ ^(GET|HEAD)$) {{ return 405; }}")
path = sys.argv[1]
text = open(path).read()
lines = text.split("\n")
start = next(i for i, l in enumerate(lines) if re.match(r"server\s*\{", l) and any(
    "listen 443" in m for m in lines[i:next(j for j in range(i, len(lines)) if lines[j] == "}")]))
end = next(j for j in range(start, len(lines)) if lines[j] == "}")
if not any(INC in l for l in lines):
    i = next(i for i in range(start, end) if re.match(r"    server_name ", lines[i]))
    lines[i + 1:i + 1] = ["", "    # Contact form backend (POST only, rate limited). See ops/contact.", "    " + INC]
new = OLD.sub(lambda m: NEW.format(i=m.group(1)), "\n".join(lines))
new = new.replace("if ($uri = /contact/send) {", "if ($uri ~ ^(/contact/send$|/feedback/)) {")  # vhosts installed before /feedback
new = new.replace("if ($uri ~ ^/(contact/send|feedback)$) {", "if ($uri ~ ^(/contact/send$|/feedback/)) {")  # feedback path form
if new == text:
    sys.exit("already done: " + path)
open(path, "w").write(new)
