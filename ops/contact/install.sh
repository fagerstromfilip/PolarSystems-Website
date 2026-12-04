#!/bin/bash
# One-shot installer for the contact form backend. Run from this directory: sudo ./install.sh
# Idempotent. Backs up every file it replaces or edits (*.bak-pscontact-<time>); nginx -t before reload, and on
# failure it restores the backups and removes new files. Adds one include after server_name in the HTTPS block of
# www (live file sites-enabled/polarsystems) and www-testing. Postfix is only inspected: missing lines are printed.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
cd "$(dirname "$0")"
T=$(date +%Y%m%d-%H%M%S); N=/etc/nginx
VHOSTS="$N/sites-enabled/polarsystems $N/sites-available/www-testing.polarsystems.net"
BAKS=(); NEWS=(); CHANGED=0

put() { # put SRC DEST MODE: copy only when different, backing up an existing different file
  if [ -e "$2" ] && cmp -s "$1" "$2"; then return; fi
  if [ -e "$2" ]; then cp -p "$2" "$2.bak-pscontact-$T"; BAKS+=("$2"); else NEWS+=("$2"); fi
  install -D -m "$3" "$1" "$2"; CHANGED=1
}

if ! systemctl is-active --quiet ps-contact && ss -ltn 2>/dev/null | grep -Eq ':8795[[:space:]]'; then
  echo "ERROR: port 8795 is already in use by another service; free it or change the port in ps-contact, ps-contact.service and ps-contact-location.conf"; exit 1
fi
id ps-contact >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin ps-contact

put ps-contact /usr/local/lib/polarsystems/ps-contact 755
put ps-contact.service /etc/systemd/system/ps-contact.service 644
put ps-contact.conf $N/conf.d/ps-contact.conf 644
put ps-contact-location.conf $N/snippets/polarsystems/ps-contact-location.conf 644

for f in $VHOSTS; do
  [ -e "$f" ] || { echo "missing $f"; exit 1; }
  cp -p "$f" "$f.bak-pscontact-$T.tmp"
  if python3 edit-vhost.py "$f"; then mv "$f.bak-pscontact-$T.tmp" "$f.bak-pscontact-$T"; BAKS+=("$f")
  else rm "$f.bak-pscontact-$T.tmp"; fi
done

if ! nginx -t; then
  echo "nginx -t failed: restoring backups"
  for f in "${BAKS[@]}"; do cp -p "$f.bak-pscontact-$T" "$f"; done
  for f in "${NEWS[@]}"; do rm -f "$f"; done
  nginx -t || true
  exit 1
fi
systemctl daemon-reload
systemctl enable ps-contact >/dev/null
if [ "$CHANGED" = 1 ]; then systemctl restart ps-contact; else systemctl start ps-contact; fi
sleep 1
if ! systemctl is-active --quiet ps-contact; then
  echo "ps-contact did not start (journalctl -u ps-contact); restoring nginx backups"
  for f in "${BAKS[@]}"; do cp -p "$f.bak-pscontact-$T" "$f"; done
  for f in "${NEWS[@]}"; do rm -f "$f"; done
  nginx -t && systemctl reload nginx
  exit 1
fi
systemctl reload nginx

echo "--- Postfix check (nothing changed) ---"
for a in support no-reply; do
  m=$(postmap -q "$a@polarsystems.net" hash:/etc/postfix/vmailbox 2>/dev/null || true)
  v=$(postmap -q "$a@polarsystems.net" hash:/etc/postfix/virtual 2>/dev/null || true)
  t=$(postmap -q "$a@polarsystems.net" hash:/etc/postfix/transport 2>/dev/null || true)
  echo "$a@: mailbox='${m}' alias='${v}' transport='${t}'"
done
if ! postmap -q support@polarsystems.net hash:/etc/postfix/vmailbox >/dev/null 2>&1; then
  echo "support@ has no mailbox yet: run sudo ./install-mail.sh (own mailbox + Brevo relay), see README."
fi
if postmap -q no-reply@polarsystems.net hash:/etc/postfix/vmailbox >/dev/null 2>&1 || \
   postmap -q no-reply@polarsystems.net hash:/etc/postfix/virtual >/dev/null 2>&1 || \
   postmap -q no-reply@polarsystems.net hash:/etc/postfix/transport >/dev/null 2>&1; then
  echo "WARNING: no-reply@ is mapped in Postfix and would accept mail; remove it."
else
  echo "no-reply@ is not mapped: Postfix rejects mail to it as unknown user (good; noreply@ without hyphen is another address)."
fi
echo "done. Backups: *.bak-pscontact-$T. Check: curl -si -X POST https://www-testing.polarsystems.net/contact/send -d email=x"
