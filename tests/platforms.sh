#!/usr/bin/env bash
# Discord and Gmail, English captions
cd "$(dirname "$0")" || exit 1; . ./lib.sh
start_mock
mkdir -p /srv/data /tmp/lb-first; install -m 755 ../lalash-backup.sh $LB; head -c 21000000 /dev/urandom >/srv/data/r; sum=$(sha256sum </srv/data/r)
r=$(wizard 1 disc1 60 0 '' /srv/data done 2 http://127.0.0.1:8081/hook/x '' '' 4); has "Discord sent" "$r" "first backup was sent"
eq "Discord parts of 9 MB" "$(ls $OUT/*.zip.0* | wc -l)" 3; unpack; eq "Discord file is the same" "$(sha256sum </tmp/lb-x/srv/data/r)" "$sum"; c=$(captions); has "Discord text" "$c" "بکاپ disc1"; hasnt "no HTML in Discord" "$c" "<b>"
clean_out; r=$(LB_LANG=en wizard 1 mail1 60 0 '' /srv/data done 3 not-mail me@gmail.com wrongpass me@gmail.com 'appp ass1 23' '' '' 4); has "bad address refused" "$r" "not an email"; has "wrong password noticed" "$r" "did not accept"; has "Gmail sent" "$r" "first backup was sent"
unpack; eq "Gmail file is the same" "$(sha256sum </tmp/lb-x/srv/data/r)" "$sum"; c=$(captions); has "English caption" "$c" "Backup - mail1"; has "part in subject" "$c" "(2/2)"; has "size in caption" "$c" "MB"; echo "$c" | tail -4
finish
