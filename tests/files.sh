#!/usr/bin/env bash
# Panels without a database server: folders, SQLite, logs, Hiddify; and the settings, cron and remove commands
cd "$(dirname "$0")" || exit 1; . ./lib.sh
start_mock
SRC=$(cat ../lalash-backup.sh)

echo "== install with bash -c, like curl does"
mkdir -p /etc/x-ui; sqlite3 /etc/x-ui/x-ui.db "PRAGMA journal_mode=WAL; CREATE TABLE inbounds(id int, remark text); INSERT INTO inbounds VALUES(1,'one'),(2,'two');" >/dev/null
echo '{"a":1}' >/etc/x-ui/config.json; mkdir -p "/srv/my files"; echo hello >"/srv/my files/سلام.txt"; mkdir /etc/x-ui/cache; echo junk >/etc/x-ui/cache/big
r=$(printf '%s\n' 1 ab 'a b' xui1 0 7x 10 99 1 '' "/srv/my files/" /etc/x-ui/cache /nope done 9 1 wrong $TOKEN -1001 '' '' '' 4 | timeout 100 bash -c "$SRC" 2>&1)
has "short name refused" "$r" "at least 3"; has "bad name refused" "$r" "only letters"; has "bad minutes refused" "$r" "between 1 and 1440"
has "missing path refused" "$r" "does not exist"; has "bad token refused" "$r" "not a bot token"; has "first backup sent" "$r" "first backup was sent"
check "command installed" test -x $LB; eq "settings are private" "$(stat -c %a /etc/lalash-backup/xui1.conf)" 600
eq "cron line" "$(crontab -l | grep xui1)" "*/10 * * * * $LB run xui1 full >/dev/null 2>&1 # lalash-backup:xui1"
unpack; eq "SQLite copy opens" "$(sqlite3 /tmp/lb-x/etc/x-ui/x-ui.db 'select count(*) from inbounds')" 2
check "other file" test -f /tmp/lb-x/etc/x-ui/config.json; check "folder with space" test -f "/tmp/lb-x/srv/my files/سلام.txt"
check "left-out folder" test ! -e /tmp/lb-x/etc/x-ui/cache; check "no WAL file" test ! -e /tmp/lb-x/etc/x-ui/x-ui.db-wal
c=$(captions); has "caption name" "$c" "بکاپ X-ui"; has "caption every" "$c" "هر 10 دقیقه"; echo "$c" | tail -8

echo "== while another process writes to SQLite"
( for i in $(seq 300); do sqlite3 -cmd '.timeout 5000' /etc/x-ui/x-ui.db "INSERT INTO inbounds VALUES($i,'w')"; done ) & w=$!
clean_out; $LB run xui1 >/dev/null; unpack; eq "copy is sound" "$(sqlite3 /tmp/lb-x/etc/x-ui/x-ui.db 'pragma integrity_check')" ok; wait $w

echo "== every simple template"
mkdir -p /usr/local/s-ui/db /opt/walpanel/app/data /opt/erfjab/holderbot /etc/phantom /opt/ov-panel/data /etc/openvpn /opt/ov-node /opt/marzgozir/data
for f in /usr/local/s-ui/db/a /opt/walpanel/app/data/a /opt/erfjab/holderbot/a /etc/phantom/config.db /opt/ov-panel/data/a /opt/ov-panel/.env /etc/openvpn/a /opt/ov-node/a /opt/marzgozir/data/a; do echo "$f" >"$f"; done
tpl() { # number name file...
  local n=$1 name=$2; shift 2; clean_out
  r=$(wizard 1 "$name" 60 "$n" '' done 1 $TOKEN 5 77 '' '' 4); has "$name sent" "$r" "first backup was sent"; unpack
  for f in "$@"; do check "$name has $f" test -f "/tmp/lb-x$f"; done; }
tpl 2 sui1 /usr/local/s-ui/db/a; tpl 11 wal1 /opt/walpanel/app/data/a; tpl 12 holder1 /opt/erfjab/holderbot/a; tpl 14 phantom1 /etc/phantom/config.db
tpl 15 ovp1 /opt/ov-panel/data/a /opt/ov-panel/.env; tpl 16 ovn1 /etc/openvpn/a /opt/ov-node/a; tpl 17 gozir1 /opt/marzgozir/data/a
has "topic is used" "$(captions)" " 77 "

echo "== Hiddify, logs, custom, Marzban with SQLite"
mkdir -p /opt/hiddify-manager/hiddify-panel/backup; echo old >/opt/hiddify-manager/hiddify-panel/backup/old.json
printf 'sleep 1.1; echo new > backup/new_$(date +%%s).json\n' >/opt/hiddify-manager/hiddify-panel/backup.sh
tpl 3 hid1; eq "only the new Hiddify file" "$(ls /tmp/lb-x/opt/hiddify-manager/hiddify-panel/backup | cut -c1-4)" "new_"
printf '#!/bin/sh\n[ "$1 $2" = "logs --no-follow" ] && echo "log $(date +%%s%%N)"\n' >/usr/local/bin/marzban; chmod +x /usr/local/bin/marzban; cp /usr/local/bin/marzban /usr/local/bin/marzneshin
tpl 9 mlog1 /mlog1.log; a=$(cat /tmp/lb-x/mlog1.log); clean_out; $LB run mlog1 >/dev/null; unpack; b=$(cat /tmp/lb-x/mlog1.log); check "logs are fresh every time" test "$a" != "$b"; tpl 7 nlog1 /nlog1.log
clean_out; r=$(wizard 1 cust1 90 0 '' done '' /srv done 1 $TOKEN 5 '' '' 4); has "empty custom refused" "$r" "nothing to back up"; has "custom sent" "$r" "first backup was sent"
eq "90 minutes really is 90" "$(crontab -l | grep cust1)" "* * * * * $LB run cust1 full --every 90 >/dev/null 2>&1 # lalash-backup:cust1"
clean_out; $LB run cust1 full --every 100000000; eq "gate holds a run back" "$(ls $OUT | wc -l)" 0
mkdir -p /opt/marzban /var/lib/marzban; echo '# none' >/opt/marzban/.env
sqlite3 /var/lib/marzban/db.sqlite3 "CREATE TABLE users(id int); INSERT INTO users VALUES(1),(2),(3); CREATE TABLE node_user_usages(x text); WITH RECURSIVE c(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM c WHERE i<20000) INSERT INTO node_user_usages SELECT hex(randomblob(100)) FROM c;"
clean_out; r=$(wizard 1 mzl1 5 8 '' y 5 4 done 1 $TOKEN 5 '' '' 4); has "bad hours refused" "$r" "Choose one of"; has "light sent" "$r" "first backup was sent"; unpack
eq "light: users" "$(sqlite3 /tmp/lb-x/var/lib/marzban/db.sqlite3 'select count(*) from users')" 3; eq "light: history is empty" "$(sqlite3 /tmp/lb-x/var/lib/marzban/db.sqlite3 'select count(*) from node_user_usages')" 0
eq "live database untouched" "$(sqlite3 /var/lib/marzban/db.sqlite3 'select count(*) from node_user_usages')" 20000
eq "two cron lines" "$(crontab -l | grep -c 'lalash-backup:mzl1$')" 2; has "full schedule" "$(crontab -l)" "7 */4 * * * $LB run mzl1 full"
clean_out; $LB run mzl1 full >/dev/null; unpack; eq "full: history" "$(sqlite3 /tmp/lb-x/var/lib/marzban/db.sqlite3 'select count(*) from node_user_usages')" 20000; has "full caption" "$(captions)" "بکاپ کامل Marzban"

echo "== password, parts, alerts, locks"
mkdir -p /srv/big; head -c 7000000 /dev/urandom >/srv/big/r; sum=$(sha256sum </srv/big/r)
clean_out; r=$(wizard 1 pass2 1440 0 '' /srv/big done 1 $TOKEN 5 '' short Abcd1234 Abcd9999 Abcd1234 Abcd1234 4)
has "short password refused" "$r" "at least 8"; has "different passwords refused" "$r" "are different"; has "locked backup sent" "$r" "first backup was sent"
check "wrong password fails" bash -c "! unzip -tqq -P nope1234 $OUT/*.zip >/dev/null 2>&1"; unpack Abcd1234; eq "right password works" "$(sha256sum </tmp/lb-x/srv/big/r)" "$sum"
sed -i 's/^PART_MB=.*/PART_MB=2/; s/^ZIP_PASSWORD=.*/ZIP_PASSWORD=/' /etc/lalash-backup/pass2.conf; clean_out; $LB run pass2 >/dev/null
eq "split into parts" "$(ls $OUT/*.zip.0* | wc -l)" 4; unpack; eq "parts join to the same file" "$(sha256sum </tmp/lb-x/srv/big/r)" "$sum"; c=$(captions); has "part caption" "$c" "تکه 2 از 4"; has "how to open" "$c" ".zip.001"
eq "one sound, on the last part" "$(grep -c . <<<"$(captions | grep -E "zip.004'\] false")")" 1; eq "others silent" "$(captions | grep -cE "'\] true")" 3
clean_out; touch $OUT/fail; $LB run xui1 >/dev/null; eq "sent again after an error" "$(ls $OUT/*.zip | wc -l)" 1
mv /opt/hiddify-manager/hiddify-panel/backup.sh /tmp/b.sh; clean_out; $LB run hid1 >/dev/null; $LB run hid1 >/dev/null; eq "one alert, not two" "$(captions | grep -c 'بکاپ انجام نشد')" 1; mv /tmp/b.sh /opt/hiddify-manager/hiddify-panel/backup.sh
clean_out; ( exec 8>/var/lib/lalash-backup/locks/xui1.full.lock; flock 8; $LB run xui1 >/dev/null ); eq "no overlap with itself" "$(ls $OUT | wc -l)" 0
eq "nothing left behind" "$(ls -A /var/lib/lalash-backup/work | wc -l)" 0
clean_out; $LB run xui1 --test >/dev/null; eq "test sends nothing" "$(ls $OUT | wc -l)" 0; eq "test keeps the file" "$(ls /var/lib/lalash-backup/test/*.zip | wc -l)" 1

echo "== manage"
has "status" "$($LB status)" "xui1  X-ui -> telegram"
(crontab -l; echo '5 5 * * * /root/mine.sh'; echo '*/5 * * * * /root/_x_backuper_script.sh') | crontab -
r=$(wizard 1 old1 60 1 '' done 1 $TOKEN 5 '' '' y '' 4); has "old script found" "$r" "still scheduled"; has "old script off" "$(crontab -l)" "# disabled by lalash-backup: */5 * * * * /root/_x_backuper_script.sh"
printf '#!/bin/sh\n[ "$1" = -l ] && { echo "cannot open"; exit 1; }\nexec /usr/bin/crontab "$@"\n' >/usr/local/sbin/crontab; chmod +x /usr/local/sbin/crontab
$LB remove xui1 >/dev/null 2>&1; rm /usr/local/sbin/crontab; hash -r; has "unreadable crontab is not emptied" "$(crontab -l)" "/root/mine.sh"
$LB remove xui1 >/dev/null; hasnt "removed from cron" "$(crontab -l)" "lalash-backup:xui1"; r=$(wizard 2 y '' 4); hasnt "all removed" "$(crontab -l)" "/dev/null 2>&1 # lalash-backup:"
has "other cron jobs stay" "$(crontab -l)" "/root/mine.sh"; eq "no settings left" "$(ls /etc/lalash-backup | wc -l)" 0; $LB uninstall >/dev/null 2>&1; check "uninstalled" test ! -e $LB
finish
