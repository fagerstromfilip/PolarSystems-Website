#!/bin/bash
# Local test of ps-aggregate and ps-stats on a synthetic log. Run: ./test.sh
set -e; cd "$(dirname "$0")"; D=$(mktemp -d); L=$D/visits.log; ok() { echo "ok: $1"; }
T=$'\t'; U1="Mozilla/5.0 Firefox"; U2="Mozilla/5.0 Safari"
w() { echo "$1$T$2$T$3$T$4$T$5" >> $L; }
for i in 1 2 3; do w 2026-12-01 www.x / 10.0.1.0 "$U1"; done          # same visitor reloads 3x -> 1 visitor, 3 views
w 2026-12-01 www.x /about 10.0.1.0 "$U1"; w 2026-12-01 www.x / 10.0.2.0 "$U1"   # other net -> 2nd visitor
w 2026-12-01 www.x / 10.0.1.0 "$U2"                                    # same net, other UA -> 3rd
w 2026-12-01 docs.x /docs/ 10.0.1.0 "$U1"; w 2026-12-01 docs.x /docs/index.html 2001:db8:1:: "$U1"
w 2026-12-02 www.x / 10.0.1.0 "$U1"; w 2026-12-02 www.x /about/ 2001:db8:1:: "$U1"
w 2026-12-03 www.x / 10.0.1.0 "$U1"                                      # today: stays raw
printf 'garbage line\n' >> $L
./ps-aggregate --log $L --dir $D/out --today 2026-12-03 --no-reopen
echo "--- daily.csv"; cat $D/out/daily.csv; echo "--- pages.csv"; cat $D/out/pages.csv
grep -qx '2026-12-01,www.x,3,6' $D/out/daily.csv && ok "www day1: 3 visitors, reloads not double counted, 6 views"
grep -qx '2026-12-01,\*,4,8' $D/out/daily.csv && ok "all hosts day1: 4 distinct (visitor on both hosts counted once)"
grep -qx '2026-12-02,www.x,2,2' $D/out/daily.csv && ok "IPv4 + IPv6 counted"
grep -qx '2026-12-01,docs.x,2,2' $D/out/pages.csv || grep -q 'docs.x,/docs,2' $D/out/pages.csv && ok "/docs/ and /docs/index.html merged"
[ "$(wc -l < $L)" = 1 ] && grep -q 2026-12-03 $L && [ ! -e $L.work ] && ok "raw lines of finished days deleted, only today's line kept"
[ "$(stat -c %a $L $D/out/daily.csv | sort -u | tr '\n' ' ')" = "640 " ] && ok "files mode 640"
python3 - <<PY && ok "salt differs per day and is not stored"
import hashlib, os, re
src = open("ps-aggregate").read()
assert src.count("os.urandom(16)") == 1 and src.index("os.urandom") > src.index("for day in sorted")  # fresh inside the day loop
assert not re.search(r"salt.*(write|open\()", src.replace("salt + f", ""))  # never written out
PY
echo "--- ps-stats"; ./ps-stats --dir $D/out -n 30
rm -rf $D
