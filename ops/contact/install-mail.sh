#!/bin/bash
# Mail side of the contact form. Run from this directory: sudo ./install-mail.sh  (re-run after filling in the Brevo key).
# Idempotent. Backs up every file it edits (*.bak-pscontact-<time>); "postfix check" before reload; on any failure it
# restores the backups (and rebuilds the maps). Never reads, asks for or prints the Brevo key.
#  1. support@polarsystems.net gets its own virtual mailbox, like the existing users: line in /etc/postfix/vmailbox
#     (+postmap) and a user in the Dovecot passwd-file /etc/dovecot/users (password prompted by doveadm, hash only).
#  2. Only mail with envelope sender no-reply@ or support@ goes out through Brevo (587, STARTTLS, policy "verify"):
#     sender_relay (sender_dependent_relayhost_maps), tls_policy, and /etc/postfix/sasl_passwd_brevo (600, filled in by
#     the owner). Those sender_relay lines are only added once the placeholder is gone, so nothing is deferred before.
#  3. Submission (587/465, TLS+SASL via Dovecot) already exists; this adds reject_known_sender_login_mismatch there and
#     a sender_login map: only the support@ login may send as support@ or no-reply@.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
cd "$(dirname "$0")"
T=$(date +%Y%m%d-%H%M%S); P=${PS_POSTFIX_DIR:-/etc/postfix}; D=${PS_DOVECOT_USERS:-/etc/dovecot/users}
RELAY='[smtp-relay.brevo.com]:587'; BAKS=(); NEWS=(); MAPS=(); SU=support@polarsystems.net; NR=no-reply@polarsystems.net

bak() { # back up once per run; a file that did not exist is remembered as new
  case " ${BAKS[*]:-} ${NEWS[*]:-} " in *" $1 "*) return 0;; esac
  if [ -e "$1" ]; then cp -p "$1" "$1.bak-pscontact-$T"; BAKS+=("$1"); else NEWS+=("$1"); fi
}
addline() { # addline FILE LINE: append when the exact line is missing (keeps owner and mode)
  grep -qxF -- "$2" "$1" 2>/dev/null && return 0
  bak "$1"; echo "$2" >> "$1"; [[ "$1" == $P/* && "$1" != *.cf ]] && MAPS+=("$1"); return 0
}
rollback() {
  echo "FAILED: restoring backups"
  for f in "${BAKS[@]}"; do cp -p "$f.bak-pscontact-$T" "$f"; done
  for f in "${NEWS[@]}"; do rm -f "$f" "$f.db"; done
  for f in "${MAPS[@]}"; do [ -e "$f" ] && postmap "hash:$f" || true; done
  postfix reload >/dev/null 2>&1 || true
}
trap 'rc=$?; [ $rc = 0 ] || rollback' EXIT

# Password first, so a typo or Ctrl-C changes nothing. doveadm prompts on the terminal (no echo, not in history).
HASH=""
if ! grep -q "^$SU:" $D; then
  HASH=$(doveadm pw -s ARGON2ID); case "$HASH" in "{ARGON2ID}"*) ;; *) echo "no hash produced"; exit 1;; esac
fi

# 1. mailbox
# Existing lines have 8 fields (user:hash then 6 empty ones: "user:hash::::::"); userdb needs the full form.
if [ -n "$HASH" ]; then bak $D; echo "$SU:$HASH::::::" >> $D
elif [ "$(grep "^$SU:" $D | awk -F: '{print NF; exit}')" = 2 ]; then   # repair a short line from an older run
  bak $D; sed -i "s/^\(${SU//./\\.}:[^:]*\)\$/\1::::::/" $D
fi
addline $P/vmailbox "$SU OK"

# 2. Brevo relay
if [ ! -e $P/sasl_passwd_brevo ]; then
  bak $P/sasl_passwd_brevo
  install -m 600 /dev/null $P/sasl_passwd_brevo
  echo "$RELAY REPLACE_WITH_BREVO_LOGIN:REPLACE_WITH_BREVO_SMTP_KEY" > $P/sasl_passwd_brevo
fi
MAPS+=($P/sasl_passwd_brevo)
addline $P/tls_policy "$RELAY verify"
FILLED=0; grep -q REPLACE_WITH $P/sasl_passwd_brevo || FILLED=1
if [ $FILLED = 1 ]; then
  addline $P/sender_relay "$NR    $RELAY"; addline $P/sender_relay "$SU    $RELAY"
fi
case "$(postconf -h smtp_sasl_password_maps)" in *sasl_passwd_brevo*) ;; *)
  bak $P/main.cf; postconf -e "smtp_sasl_password_maps = $(postconf -h smtp_sasl_password_maps), hash:$P/sasl_passwd_brevo";; esac

# 3. sender restrictions on submission (587) and submissions (465)
addline $P/sender_login "$SU    $SU"; addline $P/sender_login "$NR    $SU"
chmod 644 $P/sender_login
case "$(postconf -h smtpd_sender_login_maps)" in *sender_login*) ;; *)
  bak $P/main.cf; postconf -e "smtpd_sender_login_maps = hash:$P/sender_login";; esac
if ! postconf -P submission/inet/smtpd_sender_restrictions 2>/dev/null | grep -q login_mismatch; then
  bak $P/master.cf
  for s in submission submissions; do postconf -P "$s/inet/smtpd_sender_restrictions=reject_known_sender_login_mismatch"; done
fi

# rebuild changed maps (sort -u: a map may appear twice), check, reload
for f in $(printf '%s\n' "${MAPS[@]:-}" | sort -u); do if [ -n "$f" ]; then postmap "hash:$f"; fi; done
chmod 600 $P/sasl_passwd_brevo $P/sasl_passwd_brevo.db 2>/dev/null || true
postfix check
postfix reload >/dev/null
doveadm reload || true
trap - EXIT

echo "done. Backups: *.bak-pscontact-$T"
if [ $FILLED = 0 ]; then cat <<TXT
NEXT (Brevo is NOT used yet; all mail still goes through the old relay):
  1. sudoedit $P/sasl_passwd_brevo : replace the two REPLACE_WITH_ words with the Brevo SMTP login and SMTP key
     (Brevo > SMTP & API > SMTP). Keep the line format: $RELAY login:key
  2. sudo postmap hash:$P/sasl_passwd_brevo ; sudo ./install-mail.sh   (second run adds the sender map and activates it)
TXT
else echo "Brevo relay active for $NR and $SU. Test: see README."; fi
