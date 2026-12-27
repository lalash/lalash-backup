# shellcheck shell=bash
OUT=/tmp/lb-out LB=/usr/local/bin/lalash-backup PASS=0 FAIL=0
export LB_TG_API=http://127.0.0.1:8081 LB_SMTP_URL=smtp://127.0.0.1:8025 LB_TEST_HOOK=1
TOKEN=123456789:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
ok() { PASS=$((PASS + 1)); echo "  ok   $1"; }
no() { FAIL=$((FAIL + 1)); echo "  FAIL $1"; [ -z "${2:-}" ] || echo "       $2"; }
check() { local n="$1"; shift; if "$@"; then ok "$n"; else no "$n" "$*"; fi; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1" "got '$2', expected '$3'"; fi; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) no "$1" "missing: $3 in: $(head -c 600 <<<"$2")" ;; esac; }
hasnt() { case "$2" in *"$3"*) no "$1" "found: $3" ;; *) ok "$1" ;; esac; }
start_mock() { rm -rf $OUT; python3 "$(dirname "${BASH_SOURCE[0]}")/mock.py" $OUT >/tmp/mock.log 2>&1 & for _ in $(seq 40); do curl -s -o /dev/null 127.0.0.1:8081 && return; sleep .25; done; cat /tmp/mock.log; exit 1; }
clean_out() { rm -f $OUT/*; }
captions() { python3 - <<'P'
import json,glob
for f in sorted(glob.glob('/tmp/lb-out/*.json')):
    d=json.load(open(f,encoding='utf8'));x=d['fields'];print(d['kind'],[n for n,_ in d['files']],x.get('disable_notification',''),x.get('message_thread_id',''),x.get('subject',''));print(x.get('caption') or x.get('text') or x.get('payload_json') or '')
P
}
# joins parts if there are any, tests the archive and unpacks it to /tmp/lb-x
unpack() { # [password]
  rm -rf /tmp/lb-x; mkdir /tmp/lb-x; local z
  if ls $OUT/*.zip.001 >/dev/null 2>&1; then cat $OUT/*.zip.0* >/tmp/lb-x.zip; else z=$(ls -t $OUT/*.zip | head -1); cp "$z" /tmp/lb-x.zip; fi
  unzip -q ${1:+-P "$1"} /tmp/lb-x.zip -d /tmp/lb-x </dev/null
}
wizard() { printf '%s\n' "$@" | timeout 280 $LB 2>&1; }
finish() { echo; echo "passed $PASS, failed $FAIL"; [ $FAIL = 0 ]; }
