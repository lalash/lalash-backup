#!/usr/bin/env bash
# PostgreSQL panels: PasarGuard, Remnawave, and TimescaleDB
cd "$(dirname "$0")" || exit 1; . ./lib.sh
install -m 755 ../lalash-backup.sh $LB; start_mock
compose() { mkdir -p "$1"; printf 'services:\n  %s:\n    image: %s\n    environment: {POSTGRES_USER: %s, POSTGRES_PASSWORD: pgpw, POSTGRES_DB: %s}\n%s' "$2" "$3" "$4" "$5" "${6:-}" >"$1/docker-compose.yml"; (cd "$1" && docker compose up -d); }
compose /opt/pasarguard timescaledb postgres:17 pg pasarguard '    ports: ["127.0.0.1:15432:5432"]
' & compose /opt/remnawave remnawave-db postgres:17 rw remna & compose /opt/ts db timescale/timescaledb:latest-pg17 pg pasarguard '    ports: ["127.0.0.1:25432:5432"]
' & wait %2 %3 %4
G=pasarguard-timescaledb-1 R=remnawave-remnawave-db-1 T=ts-db-1
q() { docker exec -i -e PGPASSWORD=pgpw "$1" psql -U "$2" -d "$3" -XAt "${@:4}"; }
up() { for _ in $(seq 60); do [ "$(q "$1" "$2" "$3" -h 127.0.0.1 -c 'select 1' 2>/dev/null)" = 1 ] && return; sleep 1; done; exit 1; }
up $G pg pasarguard; up $R rw remna; up $T pg pasarguard
SQL="CREATE TABLE users(id int primary key, n text); INSERT INTO users VALUES(1,'سلام'),(2,'b'); CREATE TABLE node_user_usages(created_at timestamptz not null, user_id int, d text);"
q $G pg pasarguard -c "$SQL INSERT INTO node_user_usages SELECT now(),1,md5(random()::text) FROM generate_series(1,300000)" >/dev/null
q $T pg pasarguard >/dev/null 2>&1 <<<"CREATE EXTENSION IF NOT EXISTS timescaledb; $SQL SELECT create_hypertable('node_user_usages','created_at'); INSERT INTO node_user_usages SELECT now()-(i||' min')::interval,1,'x' FROM generate_series(1,50000) i;"
q $R rw remna -c "CREATE TABLE u(id int); INSERT INTO u VALUES(4)" >/dev/null

mkdir -p /var/lib/pasarguard /opt/pasarguard/backup; echo c >/var/lib/pasarguard/cert.pem; echo old >/opt/pasarguard/backup/old.zip
echo 'SQLALCHEMY_DATABASE_URL="postgresql+asyncpg://pg:pgpw@127.0.0.1:15432/pasarguard?ssl=disable"' >/opt/pasarguard/.env
r=$(wizard 1 pasar1 5 18 '' y 12 done 1 $TOKEN 5 '' '' '' 4); has "PasarGuard sent" "$r" "first backup was sent"; unpack; q $G pg pasarguard -c 'create database back' >/dev/null
q $G pg back </tmp/lb-x/database/pasarguard.sql >/dev/null 2>&1; eq "light restore: users" "$(q $G pg back -c 'select count(*) from users')" 2; eq "light restore: empty history" "$(q $G pg back -c 'select count(*) from node_user_usages')" 0
check "certificate" test -f /tmp/lb-x/var/lib/pasarguard/cert.pem; check "panel's own archives left out" test ! -e /tmp/lb-x/opt/pasarguard/backup
clean_out; $LB run pasar1 full >/dev/null; unpack; q $G pg pasarguard -c 'drop database back' -c 'create database back' >/dev/null; q $G pg back </tmp/lb-x/database/pasarguard.sql >/dev/null 2>&1; eq "full restore: history" "$(q $G pg back -c 'select count(*) from node_user_usages')" 300000

echo 'DATABASE_URL="postgresql://rw:pgpw@remnawave-db:5432/remna"' >/opt/remnawave/.env
clean_out; r=$(wizard 1 remna1 60 4 '' done 1 $TOKEN 5 '' '' '' 4); has "Remnawave sent" "$r" "first backup was sent"; unpack; has "Remnawave rows" "$(cat /tmp/lb-x/database/remna.sql)" $'\n4\n'

mv /opt/pasarguard/docker-compose.yml /tmp; sed -i 's/15432/25432/' /opt/pasarguard/.env; docker stop $G >/dev/null
clean_out; r=$(wizard 1 times1 60 18 '' done 1 $TOKEN 5 '' '' '' 4); has "TimescaleDB sent" "$r" "first backup was sent"; hasnt "light is not offered" "$r" "LIGHT AND FULL"; unpack; check "TimescaleDB rows" test "$(grep -c $'\t1\tx$' /tmp/lb-x/database/pasarguard.sql)" -eq 50000
finish
