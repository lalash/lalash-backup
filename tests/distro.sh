#!/usr/bin/env bash
# On a bare system: installs what is missing, then makes and opens a backup
LB=/usr/local/bin/lalash-backup
command -v pacman >/dev/null && pacman -Sy --noconfirm >/dev/null 2>&1
install -m 755 /src/lalash-backup.sh $LB; echo 4 | $LB >/tmp/menu.txt 2>&1 || { cat /tmp/menu.txt; exit 1; }
for t in curl zip unzip crontab sqlite3; do command -v $t >/dev/null || { echo "missing: $t"; cat /tmp/menu.txt; exit 1; }; done
mkdir -p /srv/d; echo hello >/srv/d/a; sqlite3 /srv/d/x.db "CREATE TABLE t(i int); INSERT INTO t VALUES(9);"
printf 'REMARK=dist LABEL=dist EVERY=60 PLATFORM=telegram PART_MB=49 BOT_TOKEN=x CHAT_ID=1\nPATHS=(/srv/d)\n' >/etc/lalash-backup/dist.conf
VERBOSE=1 $LB run dist --test || exit 1
mkdir /tmp/x && unzip -q /var/lib/lalash-backup/test/*.zip -d /tmp/x && [ "$(cat /tmp/x/srv/d/a)" = hello ] && [ "$(sqlite3 /tmp/x/srv/d/x.db 'select i from t')" = 9 ] && echo "works on this system"
