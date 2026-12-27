#!/usr/bin/env bash
# MySQL and MariaDB panels: in containers and on the host itself
cd "$(dirname "$0")" || exit 1; . ./lib.sh
install -m 755 ../lalash-backup.sh $LB; start_mock
P='p@s"s/w:1%#'; E='p%40s%22s%2Fw%3A1%25%23'
wait_db() { for _ in $(seq 90); do docker exec -e MYSQL_PWD="$2" "$1" "$3" -h127.0.0.1 -uroot -e 'select 1' >/dev/null 2>&1 && return; sleep 1; done; docker logs "$1" | tail; exit 1; }
compose() { # folder image port extra_env
  mkdir -p "$1"; printf 'services:\n  db:\n    image: %s\n    environment:\n      MYSQL_ROOT_PASSWORD: rootpw\n      MARIADB_ROOT_PASSWORD: rootpw\n%s    ports: ["127.0.0.1:%s:3306"]\n' "$2" "${4:-}" "$3" >"$1/docker-compose.yml"; }
fill() { # container client database
  docker exec -i -e MYSQL_PWD=rootpw "$1" "$2" -uroot --default-character-set=utf8mb4 <<Q
CREATE DATABASE $3; CREATE USER 'panel'@'%' IDENTIFIED BY '$P'; GRANT ALL ON $3.* TO 'panel'@'%'; USE $3;
CREATE TABLE users(id int primary key auto_increment, username varchar(50), note text) DEFAULT CHARSET=utf8mb4; INSERT INTO users(username,note) VALUES('ali','سلام 🎁'),('b','x'),('c','y');
CREATE TABLE node_user_usages(id int primary key auto_increment, user_id int, d varchar(200), foreign key(user_id) references users(id));
INSERT INTO node_user_usages(user_id,d) VALUES(1,md5(rand())),(2,md5(rand()));
Q
  for _ in $(seq "${4:-10}"); do docker exec -e MYSQL_PWD=rootpw "$1" "$2" -uroot "$3" -e "INSERT INTO node_user_usages(user_id,d) SELECT user_id,concat(md5(rand()),md5(rand()),md5(rand()),md5(rand())) FROM node_user_usages"; done; }
q() { docker exec -e MYSQL_PWD=rootpw "$1" "$2" -uroot -N -B "$3" --default-character-set=utf8mb4 -e "$4" 2>/dev/null; }
restore() { # container client dump
  q "$1" "$2" '' "DROP DATABASE IF EXISTS back; CREATE DATABASE back" ; docker exec -i -e MYSQL_PWD=rootpw "$1" "$2" -uroot back <"$3"; }

compose /opt/marzban mysql:lts 13306; mkdir -p /var/lib/marzban/mysql; echo raw >/var/lib/marzban/mysql/ibdata1; echo '{}' >/var/lib/marzban/xray_config.json
printf 'X = "1"\n#SQLALCHEMY_DATABASE_URL = "sqlite:///db"\nSQLALCHEMY_DATABASE_URL = "mysql+pymysql://panel:%s@127.0.0.1:13306/marzban"\nMYSQL_ROOT_PASSWORD = rootpw\n' "$E" >/opt/marzban/.env
compose /etc/opt/marzneshin mariadb:11 23306 "      MARIADB_DATABASE: marzneshin
"; mkdir -p /var/lib/marzneshin; echo '{}' >/var/lib/marzneshin/x.json
(cd /opt/marzban && docker compose up -d) & a=$!; (cd /etc/opt/marzneshin && docker compose up -d) & wait $a $!
M=marzban-db-1 N=marzneshin-db-1; wait_db $M rootpw mysql; wait_db $N rootpw mariadb; sleep 3
docker exec -i -e MYSQL_PWD=rootpw $N mariadb -uroot marzneshin <<<"CREATE TABLE users(id int); INSERT INTO users VALUES(1),(2); CREATE TABLE node_user_usages(id int); INSERT INTO node_user_usages VALUES(1);"
fill $M mysql marzban 19; echo "history rows: $(q $M mysql marzban 'select count(*) from node_user_usages')"
q $M mysql '' "CREATE DATABASE marzhelp; CREATE TABLE marzhelp.t(id int); INSERT INTO marzhelp.t VALUES(7)"

echo "== Marzban, MySQL in a container, light + full"
r=$(wizard 1 marz1 5 8 '' y '' done 1 $TOKEN 5 '' '' '' 4); has "light offered and sent" "$r" "first backup was sent"; hasnt "password is not printed" "$r" "$P"
has "raw database folder left out" "$r" "raw database files): /var/lib/marzban/mysql"
unpack; S=/tmp/lb-x/database/marzban.sql; check "raw files not in archive" test ! -e /tmp/lb-x/var/lib/marzban/mysql; check "panel files" test -f /tmp/lb-x/opt/marzban/.env -a -f /tmp/lb-x/var/lib/marzban/xray_config.json
restore $M mysql $S; eq "light restore: users" "$(q $M mysql back 'select count(*) from users')" 3; eq "light restore: Persian and emoji" "$(q $M mysql back "select note from users where username='ali'")" "سلام 🎁"
eq "light restore: empty history table" "$(q $M mysql back 'select count(*) from node_user_usages')" 0; echo "       light: $(stat -c %s $OUT/*.zip) bytes"
c=$(captions); has "light caption" "$c" "🟢 <b>بکاپ سبک Marzban"; has "says what is missing" "$c" "بدون: تاریخچه مصرف ساعتی"

echo "== full backup while the panel writes"
clean_out; $LB run marz1 full >/tmp/full.log 2>&1 & w=$!; max=0 n=0
while kill -0 $w 2>/dev/null; do t=$(date +%s%N); q $M mysql marzban "UPDATE users SET note='x' WHERE id=3; INSERT INTO node_user_usages(user_id,d) VALUES(1,'live')"; t=$((($(date +%s%N) - t) / 1000000)); [ $t -gt $max ] && max=$t; n=$((n + 1)); sleep .2; done; wait $w; eq "full backup finished" $? 0
echo "       $n writes during the backup, slowest $max ms"; check "writes never waited" test $max -lt 2500 -a $n -gt 10
echo "       $(grep marz1 /var/log/lalash-backup.log | grep full | tail -2 | head -1)"
check "sent in parts" test -f "$(ls $OUT/*.zip.002)"; unpack; restore $M mysql /tmp/lb-x/database/marzban.sql; check "full restore: history" test "$(q $M mysql back 'select count(*) from node_user_usages')" -gt 1000000
has "full caption" "$(captions)" "🔵 <b>بکاپ کامل Marzban</b> — تکه 1 از"

echo "== MarzHelp, Marzneshin (MariaDB)"
echo hi >/root/marzhelp.txt; clean_out; r=$(wizard 1 help1 5 13 '' y 6 done 1 $TOKEN 5 '' '' '' 4); has "MarzHelp sent" "$r" "first backup was sent"; unpack
has "second database" "$(cat /tmp/lb-x/database/marzhelp.sql)" "(7)"; hasnt "first database is light" "$(cat /tmp/lb-x/database/marzban.sql)" 'INSERT INTO `node_user_usages`'; check "marzhelp.txt" test -f /tmp/lb-x/root/marzhelp.txt
clean_out; r=$(wizard 1 nesh1 30 6 '' n done 1 $TOKEN 5 '' '' '' 4); has "Marzneshin sent" "$r" "first backup was sent"; unpack
restore $N mariadb /tmp/lb-x/database/marzneshin.sql; eq "Marzneshin restore" "$(q $N mariadb back 'select count(*) from users')$(q $N mariadb back 'select count(*) from node_user_usages')" 21; check "Marzneshin files" test -f /tmp/lb-x/var/lib/marzneshin/x.json

echo "== MirzaBot, MySQL on the host"
systemctl start mysql; sleep 2; mysql -uroot -proot 2>/dev/null <<<"CREATE DATABASE mirza; CREATE USER 'mb'@'localhost' IDENTIFIED BY 'a\$b1'; CREATE USER 'mb'@'127.0.0.1' IDENTIFIED BY 'a\$b1'; GRANT ALL ON mirza.* TO 'mb'@'localhost'; GRANT ALL ON mirza.* TO 'mb'@'127.0.0.1'; CREATE TABLE mirza.invoice(id int); INSERT INTO mirza.invoice VALUES(5);"
mkdir -p /www/wwwroot/bot; printf '<?php\n$dbname = '"'mirza'"';\n$usernamedb = "mb"; // user\n$passworddb = '"'a\$b1'"';\n$APIKEY="x";\n' >/www/wwwroot/bot/config.php
clean_out; r=$(wizard 1 mirza1 60 10 /nope /www/wwwroot/bot '' done 1 $TOKEN 5 '' '' '' 4); has "MirzaBot sent" "$r" "first backup was sent"; unpack
has "MirzaBot rows" "$(cat /tmp/lb-x/database/mirza.sql)" "(5)"; check "config.php" test -f /tmp/lb-x/www/wwwroot/bot/config.php
( for _ in $(seq 60); do ps -eo args | grep -E 'a\$b1|rootpw|AAAAAAAA' | grep -v grep; sleep .05; done ) >/tmp/ps.txt & w=$!; $LB run mirza1 >/dev/null; wait $w; eq "no secrets in the process list" "$(wc -l </tmp/ps.txt)" 0

echo "== database down"
docker stop $M >/dev/null; clean_out; $LB run marz1 >/dev/null; has "alert" "$(captions)" "بکاپ انجام نشد"; eq "no file sent" "$(ls $OUT/*.zip* 2>/dev/null | wc -l)" 0
r=$(wizard 1 dead1 5 8 '' 4 2>&1 | head -60); has "wizard says so" "$r" "Could not read the database"
finish
