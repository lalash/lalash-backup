#!/usr/bin/env bash
#
# Lalash Backup - scheduled backups of VPN panels, bots and any folder to Telegram, Discord or Gmail.
# https://github.com/lalash/lalash-backup            MIT License
#
#   lalash-backup                       open the menu
#   lalash-backup run NAME [light|full] [--test]
#   lalash-backup run-all | status | logs | remove NAME | update | uninstall
#
set -uo pipefail
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/snap/bin

readonly LB_VERSION="1.0.0"
readonly LB_REPO="lalash/lalash-backup"
readonly LB_RAW="https://raw.githubusercontent.com/${LB_REPO}/main/lalash-backup.sh"
readonly LB_BIN="/usr/local/bin/lalash-backup"
readonly LB_ETC="/etc/lalash-backup"
readonly LB_VAR="/var/lib/lalash-backup"
readonly LB_LOG="/var/log/lalash-backup.log"
readonly FS=$'\x1f' # separates the fields of one database entry

# ------------------------------------------------------------------ output ---
C_RED=$'\e[1;31m' C_GRN=$'\e[1;32m' C_YEL=$'\e[1;33m' C_CYN=$'\e[1;36m' C_MAG=$'\e[1;35m' C_OFF=$'\e[0m'
[ -t 1 ] || C_RED='' C_GRN='' C_YEL='' C_CYN='' C_MAG='' C_OFF=''

say()   { printf '%s%s%s\n' "$C_CYN" "$*" "$C_OFF"; }
info()  { printf '%s[INFO]%s %s\n' "$C_CYN" "$C_OFF" "$*"; }
good()  { printf '%s[ OK ]%s %s\n' "$C_GRN" "$C_OFF" "$*"; }
warn()  { printf '%s[WARN]%s %s\n' "$C_YEL" "$C_OFF" "$*" >&2; }
bad()   { printf '%s[FAIL]%s %s\n' "$C_RED" "$C_OFF" "$*" >&2; }
die()   { bad "$*"; exit 1; }
title() { if [ -t 1 ]; then clear; fi; printf '%s[%s]%s\n\n' "$C_MAG" "$1" "$C_OFF"; }
have()  { command -v "$1" >/dev/null 2>&1; }

ask() { # question variable
  local reply
  IFS= read -r -p "$(printf '%s> %s%s ' "$C_YEL" "$1" "$C_OFF")" reply || { echo; die "Input was closed."; }
  printf -v "$2" '%s' "$reply"
}
pause() { local _x; IFS= read -r -p "$(printf '%sPress Enter to continue...%s' "$C_MAG" "$C_OFF")" _x || exit 1; }
yes_no() { local a; ask "$1" a; [[ "$a" =~ ^[Yy]([Ee][Ss])?$ ]]; }

log() {
  printf '%s [%s] %s\n' "$(date '+%F %T')" "${JOB:-main}" "$*" >>"$LB_LOG"
  [ -t 1 ] || [ "${VERBOSE:-0}" = 1 ] || return 0
  info "$*"
}

# ------------------------------------------------------------- environment ---
need_root() { [ "$(id -u)" -eq 0 ] || die "Run this as root (sudo)."; }

prepare_dirs() {
  mkdir -p "$LB_ETC" "$LB_VAR/work" "$LB_VAR/locks" && chmod 700 "$LB_ETC" "$LB_VAR" || die "Cannot create the folders of Lalash Backup."
  touch "$LB_LOG" && chmod 600 "$LB_LOG"
  if [ "$(stat -c %s "$LB_LOG" 2>/dev/null || echo 0)" -gt 5000000 ]; then mv -f "$LB_LOG" "$LB_LOG.1"; : >"$LB_LOG"; chmod 600 "$LB_LOG"; fi
}

# Installs only what is missing. The operating system itself is never upgraded.
install_packages() {
  [ $# -gt 0 ] || return 0
  info "Installing: $*"
  if have apt-get; then
    export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l NEEDRESTART_SUSPEND=1
    apt-get update -qq >/dev/null 2>&1
    apt-get install -y -qq --no-install-recommends "$@" >/dev/null
  elif have dnf; then dnf install -y -q "$@" >/dev/null
  elif have yum; then yum install -y -q "$@" >/dev/null
  elif have pacman; then pacman -S --needed --noconfirm "$@" >/dev/null
  else return 1; fi
}

check_dependencies() {
  local missing=() cron_pkg=cronie sqlite_pkg=sqlite
  have apt-get && cron_pkg=cron sqlite_pkg=sqlite3
  have curl || missing+=(curl)
  have zip || missing+=(zip)
  have unzip || missing+=(unzip)
  have crontab || missing+=("$cron_pkg")
  have sqlite3 || missing+=("$sqlite_pkg")
  install_packages "${missing[@]}" || die "Could not install: ${missing[*]}"
  have pv || install_packages pv 2>/dev/null || true # optional: only used to slow down big dumps
  if have systemctl; then systemctl enable --now cron >/dev/null 2>&1 || systemctl enable --now crond >/dev/null 2>&1 || systemctl enable --now cronie >/dev/null 2>&1 || true; fi
}

install_mysql_client() {
  have mysqldump && return 0
  if have apt-get; then install_packages default-mysql-client || install_packages mariadb-client; else install_packages mariadb; fi
}
install_pg_client() {
  have pg_dump && return 0
  if have apt-get; then install_packages postgresql-client; else install_packages postgresql; fi
}

# Copies the running script to LB_BIN, also when it was started with: bash -c "$(curl ...)"
install_self() {
  local src="${BASH_SOURCE[0]:-}" tmp="$LB_BIN.new"
  if [ -n "$src" ] && [ -f "$src" ]; then
    [ "$(readlink -f "$src")" = "$LB_BIN" ] && return 0
    cp "$src" "$tmp"
  elif [ -n "${BASH_EXECUTION_STRING:-}" ]; then
    printf '%s\n' "$BASH_EXECUTION_STRING" >"$tmp"
  else
    curl -fsSL "$LB_RAW" -o "$tmp"
  fi
  if ! grep -q 'LB_VERSION=' "$tmp" 2>/dev/null || ! bash -n "$tmp" 2>/dev/null; then rm -f "$tmp"; die "Could not install the command $LB_BIN"; fi
  chmod 755 "$tmp" && mv -f "$tmp" "$LB_BIN"
}

# ----------------------------------------------------------------- settings ---
readonly CONF_VARS=(REMARK TEMPLATE LABEL EVERY FULL_EVERY HEAVY PLATFORM BOT_TOKEN CHAT_ID TOPIC_ID TG_API
  DISCORD_WEBHOOK GMAIL_ADDRESS GMAIL_PASSWORD ZIP_PASSWORD CAPTION CAPTION_LANG TIME_ZONE PART_MB PRE_COMMAND FRESH_DIR LOG_COMMAND)
readonly CONF_ARRAYS=(PATHS SKIPS DBS)

reset_conf() {
  local v
  for v in "${CONF_VARS[@]}"; do printf -v "$v" '%s' ''; done
  PATHS=() SKIPS=() DBS=()
  EVERY=60 PART_MB=49 CAPTION_LANG="${LB_LANG:-fa}" TIME_ZONE="${LB_TZ:-Asia/Tehran}" TG_API="${LB_TG_API:-https://api.telegram.org}"
}

save_conf() {
  local v f="$LB_ETC/$REMARK.conf" item
  (
    umask 077
    {
      echo "# Lalash Backup $LB_VERSION. This file holds secrets: keep it readable by root only."
      for v in "${CONF_VARS[@]}"; do printf '%s=%q\n' "$v" "${!v}"; done
      for v in "${CONF_ARRAYS[@]}"; do
        local -n arr="$v"
        printf '%s=(' "$v"
        for item in ${arr[@]+"${arr[@]}"}; do printf ' %q' "$item"; done
        printf ' )\n'
      done
    } >"$f.new"
  ) && mv -f "$f.new" "$f"
}

load_conf() {
  local f="$LB_ETC/$1.conf"
  [[ "$1" =~ ^[A-Za-z0-9_]+$ ]] && [ -f "$f" ] || return 1
  reset_conf
  # shellcheck disable=SC1090
  . "$f"
}

conf_names() { local f; for f in "$LB_ETC"/*.conf; do [ -f "$f" ] && basename "$f" .conf; done; return 0; }

# --------------------------------------------------------------------- cron ---
# A crontab that cannot be read is an error, not an empty one: otherwise other jobs would be lost.
cron_read() {
  local out
  if out=$(crontab -l 2>&1); then [ -z "$out" ] || printf '%s\n' "$out"
  else [[ "$out" == *"no crontab"* ]]; fi
}
cron_without() { local all; all=$(cron_read) || return 1; grep -vE "# lalash-backup:$1\$" <<<"$all" | grep -v '^$' || true; }

# Minutes -> cron fields. Intervals cron cannot express run every minute and are filtered by --every.
cron_fields() {
  local m=$1
  if [ "$m" -lt 60 ] && [ $((60 % m)) -eq 0 ]; then echo "*/$m * * * *"
  elif [ "$m" -eq 1440 ]; then echo "0 0 * * *"
  elif [ $((m % 60)) -eq 0 ] && [ $((24 % (m / 60))) -eq 0 ]; then echo "0 */$((m / 60)) * * *"
  else echo "* * * * *"; fi
}

install_cron() {
  local fields gate='' first=full others
  others=$(cron_without "$REMARK") || return 1
  [ -n "$FULL_EVERY" ] && first=light
  fields=$(cron_fields "$EVERY")
  [ "$fields" = "* * * * *" ] && [ "$EVERY" -ne 1 ] && gate=" --every $EVERY"
  {
    [ -z "$others" ] || printf '%s\n' "$others"
    echo "$fields $LB_BIN run $REMARK $first$gate >/dev/null 2>&1 # lalash-backup:$REMARK"
    if [ "$FULL_EVERY" = 24 ]; then echo "7 1 * * * $LB_BIN run $REMARK full >/dev/null 2>&1 # lalash-backup:$REMARK"
    elif [ -n "$FULL_EVERY" ]; then echo "7 */$FULL_EVERY * * * $LB_BIN run $REMARK full >/dev/null 2>&1 # lalash-backup:$REMARK"; fi
  } | crontab -
}

# Other backup scripts that dump the same database with table locks would undo the benefit of this one.
offer_disable_old() {
  local old
  old=$(crontab -l 2>/dev/null | grep -v '^[[:space:]]*#' | grep -E '_backuper_script\.sh' || true)
  [ -n "$old" ] || return 0
  warn "Another backup script is still scheduled:"
  printf '%s\n' "$old"
  if yes_no "Turn it off (its files are kept)? [y/N]:"; then
    crontab -l | sed -E '/^[[:space:]]*#/!{/_backuper_script\.sh/s/^/# disabled by lalash-backup: /}' | crontab - && good "Turned off."
  fi
}

# ---------------------------------------------------------------- databases ---
env_get() { # file key
  sed -nE "s/^[[:space:]]*(export[[:space:]]+)?$2[[:space:]]*=[[:space:]]*//p" "$1" | tail -n 1 | tr -d '\r' |
    sed -E "s/[[:space:]]+\$//; s/^\"(.*)\"\$/\1/; s/^'(.*)'\$/\1/"
}

url_decode() { local s="${1//\\/\\\\}"; printf '%b' "${s//%/\\x}"; }

# Fills U_KIND U_USER U_PASS U_HOST U_PORT U_NAME
parse_db_url() {
  local url="$1" scheme rest auth tail_part hostport
  U_KIND='' U_USER='' U_PASS='' U_HOST='' U_PORT='' U_NAME=''
  scheme="${url%%://*}"; scheme="${scheme%%+*}"
  case "$scheme" in
    mysql | mariadb) U_KIND=mysql U_PORT=3306 ;;
    postgres | postgresql | timescaledb) U_KIND=postgres U_PORT=5432 ;;
    sqlite | sqlite3 | '') U_KIND=sqlite; return 0 ;;
    *) return 1 ;;
  esac
  rest="${url#*://}"
  [[ "$rest" == *@*/* ]] || return 1
  auth="${rest%@*}" tail_part="${rest##*@}"
  hostport="${tail_part%%/*}"
  U_NAME="${tail_part#*/}"; U_NAME="${U_NAME%%\?*}"
  U_HOST="${hostport%%:*}"
  [[ "$hostport" == *:* ]] && U_PORT="${hostport##*:}"
  U_USER=$(url_decode "${auth%%:*}")
  [[ "$auth" == *:* ]] && U_PASS=$(url_decode "${auth#*:}")
  [ -n "$U_USER" ] && [ -n "$U_NAME" ] && [[ "$U_PORT" =~ ^[0-9]+$ ]]
}

image_regex() { case "$1" in mysql) echo '(^|/)(mysql|mariadb|percona)[^/]*$' ;; *) echo '(^|/)(postgres|timescaledb)[^/]*$' ;; esac; }

find_container() { # kind port compose_folder
  have docker || return 1
  local re filter out
  re=$(image_regex "$1")
  for filter in "${3:+label=com.docker.compose.project.working_dir=$3}" "${2:+publish=$2}" "status=running"; do
    [ -n "$filter" ] || continue
    out=$(docker ps --filter "$filter" --format '{{.Names}}|{{.Image}}' 2>/dev/null | awk -F'|' -v re="$re" '$2 ~ re && $2 !~ /exporter/ && !n++ {print $1}')
    [ -n "$out" ] && { echo "$out"; return 0; }
  done
  return 1
}

split_db() { IFS="$FS" read -r D_KIND D_CONTAINER D_HOST D_PORT D_USER D_PASS D_NAME <<<"$1"; }
join_db() { local IFS="$FS"; printf '%s' "$*"; }

# Runs a client program for the database entry in D_*, on the host or inside its container.
# Passwords never appear in the process list.
db_exec() { # program arguments...
  local prog="$1" cnf rc; shift
  if [ "$D_KIND" = postgres ]; then
    if [ -n "$D_CONTAINER" ]; then PGPASSWORD="$D_PASS" docker exec -e PGPASSWORD "$D_CONTAINER" "$prog" -U "$D_USER" "$@"
    else PGPASSWORD="$D_PASS" "$prog" -h "$D_HOST" -p "$D_PORT" -U "$D_USER" "$@"; fi
    return
  fi
  if [ -n "$D_CONTAINER" ]; then
    MYSQL_PWD="$D_PASS" docker exec -e MYSQL_PWD "$D_CONTAINER" "$prog" -u "$D_USER" "$@"
    return
  fi
  cnf=$(mktemp "$LB_VAR/work/.my.XXXXXX") || return 1
  local pass="${D_PASS//\\/\\\\}"; pass="${pass//\"/\\\"}"
  printf '[client]\nhost=%s\nport=%s\nuser=%s\npassword="%s"\n' "$D_HOST" "$D_PORT" "$D_USER" "$pass" >"$cnf"
  "$prog" --defaults-extra-file="$cnf" "$@"; rc=$?
  rm -f "$cnf"
  return $rc
}

mysql_program() { # dump|shell -> name of the program that exists for D_*
  local a b
  case "$1" in dump) a=mysqldump b=mariadb-dump ;; *) a=mysql b=mariadb ;; esac
  if [ -n "$D_CONTAINER" ]; then
    if docker exec "$D_CONTAINER" sh -c "command -v $a" >/dev/null 2>&1; then echo "$a"; else echo "$b"; fi
  elif have "$a"; then echo "$a"; else echo "$b"; fi
}

db_query() { # sql, for D_*
  if [ "$D_KIND" = postgres ]; then db_exec psql -d "$D_NAME" -XAtc "$1" 2>/dev/null
  else db_exec "$(mysql_program shell)" -N -B "$D_NAME" -e "$1" 2>/dev/null; fi
}

# A dump that neither locks tables nor flushes them: the panel keeps working meanwhile.
mysql_dump_options() {
  local help opts=(--single-transaction --quick --skip-lock-tables --default-character-set=utf8mb4)
  help=$(db_exec "$(mysql_program dump)" --help 2>/dev/null)
  [[ "$help" == *column-statistics* ]] && opts+=(--column-statistics=0)
  [[ "$help" == *set-gtid-purged* ]] && opts+=(--set-gtid-purged=OFF)
  [[ "$help" == *no-tablespaces* ]] && opts+=(--no-tablespaces)
  printf '%s\n' "${opts[@]}"
}

slow_down() { if [ "${THROTTLE:-0}" = 1 ] && have pv; then pv -q -L 12m; else cat; fi; }

dump_db() { # entry light|full output_file error_file
  local out="$3" err="$4" t want=1 got args=() opts=()
  split_db "$1"
  if [ "$D_KIND" = postgres ]; then
    if [ "$2" = light ]; then for t in $HEAVY; do args+=("--exclude-table-data=$t"); done; fi
    db_exec pg_dump -d "$D_NAME" ${args[@]+"${args[@]}"} 2>>"$err" | slow_down >"$out" || return 1
    got=$(grep -c '^-- PostgreSQL database dump complete' "$out")
    [ "$got" -eq 1 ]; return
  fi
  local prog; prog=$(mysql_program dump)
  mapfile -t opts < <(mysql_dump_options)
  if [ "$2" = light ] && [ -n "$HEAVY" ]; then
    for t in $HEAVY; do args+=("--ignore-table=$D_NAME.$t"); done
    db_exec "$prog" "${opts[@]}" "${args[@]}" "$D_NAME" 2>>"$err" >"$out" || return 1
    # shellcheck disable=SC2086
    db_exec "$prog" "${opts[@]}" --no-data "$D_NAME" $HEAVY 2>>"$err" >>"$out" || return 1
    want=2
  else
    db_exec "$prog" "${opts[@]}" "$D_NAME" 2>>"$err" | slow_down >"$out" || return 1
  fi
  got=$(grep -c '^-- Dump completed' "$out")
  [ "$got" -eq "$want" ]
}

db_works() { # tries a dump of the structure only
  if [ "$D_KIND" = postgres ]; then db_exec pg_dump -d "$D_NAME" --schema-only >/dev/null 2>&1; return; fi
  local opts; mapfile -t opts < <(mysql_dump_options)
  db_exec "$(mysql_program dump)" "${opts[@]}" --no-data "$D_NAME" >/dev/null 2>&1
}

add_db() { # kind host port user pass name compose_folder
  local container
  D_KIND="$1" D_CONTAINER='' D_HOST="$2" D_PORT="$3" D_USER="$4" D_PASS="$5" D_NAME="$6"
  [ "$D_HOST" = localhost ] && D_HOST=127.0.0.1
  info "Database: $D_NAME ($D_KIND, user $D_USER)"
  if container=$(find_container "$D_KIND" "$D_PORT" "$7"); then D_CONTAINER="$container"; db_works || D_CONTAINER=''; fi
  if [ -z "$D_CONTAINER" ]; then
    if [ "$D_KIND" = postgres ]; then install_pg_client; else install_mysql_client; fi
    db_works || { bad "Could not read the database $D_NAME. Check that it is running and its password is right."; return 1; }
  fi
  good "Database can be read${D_CONTAINER:+ through the container $D_CONTAINER}."
  DBS+=("$(join_db "$D_KIND" "$D_CONTAINER" "$D_HOST" "$D_PORT" "$D_USER" "$D_PASS" "$D_NAME")")
}

# ---------------------------------------------------------------- templates ---
add_path() { # path: adds it, and skips the raw data folders of database servers below it
  local d
  [ -e "$1" ] || { warn "Not found, skipped: $1"; return 0; }
  PATHS+=("$1")
  good "Added to backup: $1"
  [ -d "$1" ] || return 0
  while IFS= read -r d; do SKIPS+=("$d"); info "Left out (raw database files): $d"; done < <(
    find "$1" -mindepth 1 -maxdepth 2 -type d \( -iname '*mysql*' -o -iname '*mariadb*' -o -iname '*postgres*' -o -iname 'pgdata' -o -iname '*timescale*' \) -prune 2>/dev/null)
}

simple_template() { # label path...
  local p found=0; LABEL="$1"; shift
  for p in "$@"; do [ -e "$p" ] && found=1; done
  if [ $found = 0 ]; then
    bad "$LABEL was not found. Looked for: $*"
    ask "Enter its folder (or press Enter to go back):" p
    [ -n "$p" ] && [ -e "$p" ] || return 1
    set -- "$p"
  fi
  for p in "$@"; do add_path "$p"; done
}

env_template() { # label folder data_folder
  local env="$2/.env" url
  LABEL="$1"
  [ -f "$env" ] || { bad "Environment file not found: $env"; return 1; }
  url=$(env_get "$env" SQLALCHEMY_DATABASE_URL)
  parse_db_url "$url" || { bad "SQLALCHEMY_DATABASE_URL in $env was not understood."; return 1; }
  if [ "$U_KIND" = sqlite ]; then info "Database: SQLite"
  else add_db "$U_KIND" "$U_HOST" "$U_PORT" "$U_USER" "$U_PASS" "$U_NAME" "$2" || return 1; fi
  add_path "$2"
  add_path "$3"
  [ -d "$2/backup" ] && SKIPS+=("$2/backup") # archives made by the panel's own tool
  HEAVY=node_user_usages
  return 0
}

logs_template() { # label command
  LABEL="$1 logs"
  have "$2" || { bad "The command '$2' was not found."; return 1; }
  LOG_COMMAND="$2 logs --no-follow"
}

tpl_hiddify() {
  local dir=/opt/hiddify-manager/hiddify-panel
  LABEL=Hiddify
  [ -f "$dir/backup.sh" ] || { bad "Not found: $dir/backup.sh"; return 1; }
  mkdir -p "$dir/backup"
  PRE_COMMAND="cd $dir && bash backup.sh" FRESH_DIR="$dir/backup"
  good "Hiddify's own backup file will be made and sent."
}

tpl_remnawave() {
  local dir=/opt/remnawave
  LABEL=Remnawave
  [ -f "$dir/.env" ] || { bad "Environment file not found: $dir/.env"; return 1; }
  parse_db_url "$(env_get "$dir/.env" DATABASE_URL)" && [ "$U_KIND" = postgres ] || { bad "DATABASE_URL in $dir/.env was not understood."; return 1; }
  add_db postgres "$U_HOST" "$U_PORT" "$U_USER" "$U_PASS" "$U_NAME" "$dir" || return 1
  add_path "$dir"
}

tpl_marzneshin() {
  local dir=/etc/opt/marzneshin container='' envs pass name m
  LABEL=Marzneshin
  [ -f "$dir/docker-compose.yml" ] || { bad "Not found: $dir/docker-compose.yml"; return 1; }
  have docker && container=$(docker ps --filter "label=com.docker.compose.project.working_dir=$dir" --format '{{.Names}}|{{.Image}}' | awk -F'|' -v re="$(image_regex mysql)" '$2 ~ re && !n++ {print $1}')
  if [ -n "$container" ]; then
    envs=$(docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$container")
    pass=$(sed -nE 's/^(MARIADB|MYSQL)_ROOT_PASSWORD=//p' <<<"$envs" | head -n 1)
    name=$(sed -nE 's/^(MARIADB|MYSQL)_DATABASE=//p' <<<"$envs" | head -n 1)
    [ -n "$pass" ] || { bad "The database password was not found."; return 1; }
    add_db mysql 127.0.0.1 3306 root "$pass" "${name:-marzneshin}" "$dir" || return 1
  else info "Database: SQLite"; fi
  add_path "$dir"
  if have docker; then
    while IFS= read -r m; do
      [ -d "$m" ] && [[ ! "$m" =~ (mysql|mariadb|postgres) ]] && [[ " ${PATHS[*]} " != *" $m "* ]] && add_path "$m"
    done < <(docker ps -q --filter "label=com.docker.compose.project.working_dir=$dir" | xargs -r docker inspect -f '{{range .Mounts}}{{if eq .Type "bind"}}{{println .Source}}{{end}}{{end}}' | sort -u | grep -v '^$')
  fi
  [[ " ${PATHS[*]} " == *" /var/lib/marzneshin "* ]] || { [ -d /var/lib/marzneshin ] && add_path /var/lib/marzneshin; }
  HEAVY=node_user_usages
}

tpl_marzhelp() {
  local root_pass
  env_template "Marzban + MarzHelp" /opt/marzban /var/lib/marzban || return 1
  [ "${#DBS[@]}" -gt 0 ] || { bad "MarzHelp needs MySQL or MariaDB, but this Marzban uses SQLite."; return 1; }
  root_pass=$(env_get /opt/marzban/.env MYSQL_ROOT_PASSWORD)
  [ -n "$root_pass" ] || { bad "MYSQL_ROOT_PASSWORD was not found in /opt/marzban/.env"; return 1; }
  add_db mysql "$U_HOST" "$U_PORT" root "$root_pass" marzhelp /opt/marzban || return 1
  [ -f /root/marzhelp.txt ] && add_path /root/marzhelp.txt
  return 0
}

php_value() { sed -nE "s/^[[:space:]]*\\\$$2[[:space:]]*=[[:space:]]*(['\"])(.*)\1[[:space:]]*;.*/\2/p" "$1" | head -n 1; }

tpl_mirzabot() {
  local f=/var/www/html/mirzabotconfig/config.php host
  LABEL=MirzaBot
  while [ ! -f "$f" ]; do
    [ "$f" = /var/www/html/mirzabotconfig/config.php ] || bad "Not found: $f"
    ask "Enter the full path of MirzaBot's config.php (or press Enter to go back):" f
    [ -n "$f" ] || return 1
    [ -d "$f" ] && f="${f%/}/config.php"
  done
  U_NAME=$(php_value "$f" dbname) U_USER=$(php_value "$f" usernamedb) U_PASS=$(php_value "$f" passworddb)
  host=$(php_value "$f" dbhost)
  [ -n "$U_NAME" ] && [ -n "$U_USER" ] && [ -n "$U_PASS" ] || { bad "The database settings were not found in $f"; return 1; }
  add_db mysql "${host:-127.0.0.1}" 3306 "$U_USER" "$U_PASS" "$U_NAME" '' || return 1
  add_path "$f"
}

choose_template() {
  local n ok
  while :; do
    title TEMPLATE
    say "Choose a backup template. You can add or remove folders in the next step."
    echo
    say " 1) X-ui                  10) MirzaBot"
    say " 2) S-ui                  11) Walpanel"
    say " 3) Hiddify               12) HolderBot"
    say " 4) Remnawave             13) MarzHelp + Marzban"
    say " 5) Rebecca               14) Phantom"
    say " 6) Marzneshin            15) OvPanel"
    say " 7) Marzneshin Logs       16) OvNode"
    say " 8) Marzban               17) MarzGozir"
    say " 9) Marzban Logs          18) PasarGuard"
    say " 0) Custom"
    echo
    ask "Enter your template number:" n
    PATHS=() SKIPS=() DBS=() HEAVY='' LABEL='' PRE_COMMAND='' FRESH_DIR='' LOG_COMMAND='' ok=1
    case "$n" in
      1) TEMPLATE=xui; simple_template X-ui /etc/x-ui ;;
      2) TEMPLATE=sui; simple_template S-ui /usr/local/s-ui/db ;;
      3) TEMPLATE=hiddify; tpl_hiddify ;;
      4) TEMPLATE=remnawave; tpl_remnawave ;;
      5) TEMPLATE=rebecca; env_template Rebecca /opt/rebecca /var/lib/rebecca ;;
      6) TEMPLATE=marzneshin; tpl_marzneshin ;;
      7) TEMPLATE=marzneshin_logs; logs_template Marzneshin marzneshin ;;
      8) TEMPLATE=marzban; env_template Marzban /opt/marzban /var/lib/marzban ;;
      9) TEMPLATE=marzban_logs; logs_template Marzban marzban ;;
      10) TEMPLATE=mirzabot; tpl_mirzabot ;;
      11) TEMPLATE=walpanel; simple_template Walpanel /opt/walpanel/app/data ;;
      12) TEMPLATE=holderbot; simple_template HolderBot /opt/erfjab/holderbot ;;
      13) TEMPLATE=marzhelp; tpl_marzhelp ;;
      14) TEMPLATE=phantom; simple_template Phantom /etc/phantom/config.db ;;
      15) TEMPLATE=ovpanel; simple_template OvPanel /opt/ov-panel/data /opt/ov-panel/.env ;;
      16) TEMPLATE=ovnode; simple_template OvNode /etc/openvpn /opt/ov-node ;;
      17) TEMPLATE=marzgozir; simple_template MarzGozir /opt/marzgozir/data ;;
      18) TEMPLATE=pasarguard; env_template PasarGuard /opt/pasarguard /var/lib/pasarguard ;;
      0) TEMPLATE=custom; LABEL="$REMARK" ;;
      *) bad "Please choose a number from the list."; sleep 1; continue ;;
    esac || ok=0
    if [ $ok = 1 ]; then pause; return 0; fi
    pause
  done
}

# -------------------------------------------------------------- light / full ---
sqlite_files() { # the SQLite databases below PATHS, one per line
  local f
  [ "${#PATHS[@]}" -gt 0 ] || return 0
  find "${PATHS[@]}" -type f \( -name '*.db' -o -name '*.sqlite' -o -name '*.sqlite3' \) 2>/dev/null | while IFS= read -r f; do
    [ "$(head -c 15 "$f" 2>/dev/null | tr -d '\0')" = "SQLite format 3" ] && ! is_skipped "$f" && printf '%s\n' "$f"
  done
}
is_skipped() { local s; for s in ${SKIPS[@]+"${SKIPS[@]}"}; do [[ "$1" == "$s" || "$1" == "$s"/* ]] && return 0; done; return 1; }

# Keeps in HEAVY only the tables that exist here, and reports their size in HEAVY_MB.
detect_heavy() {
  local entry t mb f found=''
  HEAVY_MB=0
  for t in $HEAVY; do
    mb=''
    for entry in ${DBS[@]+"${DBS[@]}"}; do
      split_db "$entry"
      if [ "$D_KIND" = postgres ]; then
        # TimescaleDB keeps the rows in separate chunk tables, so the history cannot be left out safely
        [ "$(db_query "SELECT count(*) FROM pg_extension WHERE extname='timescaledb'")" = 0 ] || continue
        mb=$(db_query "SELECT pg_total_relation_size(oid)/1048576 FROM pg_class WHERE relname='$t' AND relkind IN ('r','p') LIMIT 1")
      else
        mb=$(db_query "SELECT ROUND((data_length+index_length)/1048576) FROM information_schema.tables WHERE table_schema='$D_NAME' AND table_name='$t'")
      fi
      [ -n "$mb" ] && break
    done
    if [ -z "$mb" ] && [ "${#DBS[@]}" -eq 0 ]; then
      while IFS= read -r f; do
        [ "$(sqlite3 "$f" "SELECT count(*) FROM sqlite_master WHERE type='table' AND name='$t'" 2>/dev/null)" = 1 ] && mb=$(($(stat -c %s "$f") / 1048576))
      done < <(sqlite_files)
    fi
    if [ -n "$mb" ]; then found+="${found:+ }$t"; HEAVY_MB=$((HEAVY_MB + mb)); fi
  done
  HEAVY="$found"
}

choose_modes() {
  local h
  FULL_EVERY=''
  [ -n "$HEAVY" ] || return 0
  detect_heavy
  [ -n "$HEAVY" ] || return 0
  title "LIGHT AND FULL BACKUPS"
  say "Most of this database is hourly usage history (table: $HEAVY, about $HEAVY_MB MB)."
  say "Users, traffic, expiry dates, admins, nodes and settings are NOT in that table."
  echo
  say "  Light backup: everything except that history. Small and quick, sent every $EVERY minutes."
  say "  Full backup : everything. Bigger, sent every few hours."
  echo
  if ! yes_no "Use light + full backups (recommended)? [y/N]:"; then HEAVY=''; return 0; fi
  while :; do
    ask "Send the full backup every how many hours (1, 2, 3, 4, 6, 8, 12 or 24) [6]:" h
    h="${h:-6}"
    [[ "$h" =~ ^(1|2|3|4|6|8|12|24)$ ]] && break
    bad "Choose one of: 1, 2, 3, 4, 6, 8, 12, 24"
  done
  FULL_EVERY="$h"
  good "Light every $EVERY minutes, full every $h hours."
  sleep 1
}

# -------------------------------------------------------------------- wizard ---
ask_remark() {
  title REMARK
  say "The backup needs a name (for example: Master, panel, server1)."
  echo
  while :; do
    ask "Enter a remark:" REMARK
    if ! [[ "$REMARK" =~ ^[A-Za-z0-9_]+$ ]]; then bad "Use only letters, numbers and underscores."
    elif [ "${#REMARK}" -lt 3 ]; then bad "Use at least 3 characters."
    elif [ -e "$LB_ETC/$REMARK.conf" ]; then bad "A backup named $REMARK already exists."
    else good "Remark: $REMARK"; return 0; fi
  done
}

ask_timer() {
  local m
  title TIMER
  say "How often should a backup be sent? For example, 10 means every 10 minutes."
  echo
  while :; do
    ask "Enter the number of minutes (1-1440):" m
    if [[ "$m" =~ ^[0-9]{1,4}$ ]] && [ "$((10#$m))" -ge 1 ] && [ "$((10#$m))" -le 1440 ]; then EVERY=$((10#$m)); good "Every $EVERY minutes."; return 0; fi
    bad "Enter a number between 1 and 1440."
  done
}

toggle_paths() {
  local p i kept
  title "TOGGLE DIRECTORIES"
  say "Enter a path to add it. Enter a listed path to remove it."
  say "A path inside a listed folder is left out of the backup. Type 'done' when finished."
  while :; do
    echo
    say "Current directories:"
    for p in ${PATHS[@]+"${PATHS[@]}"}; do printf '   + %s\n' "$p"; done
    for p in ${SKIPS[@]+"${SKIPS[@]}"}; do printf '   - %s (left out)\n' "$p"; done
    echo
    ask "Enter a path (or 'done' to finish):" p
    if [ "$p" = 'done' ] || [ -z "$p" ]; then break; fi
    [ "$p" = / ] || p="${p%/}"
    kept=()
    local removed=0 list
    for list in PATHS SKIPS; do
      local -n arr="$list"; kept=()
      for i in ${arr[@]+"${arr[@]}"}; do if [ "$i" = "$p" ]; then removed=1; else kept+=("$i"); fi; done
      arr=(${kept[@]+"${kept[@]}"})
      unset -n arr
    done
    if [ $removed = 1 ]; then good "Removed from the list: $p"; continue; fi
    if [[ "$p" != /* ]] || [ ! -e "$p" ]; then bad "Path does not exist (use the full path): $p"; continue; fi
    if [ "$p" = / ]; then bad "The whole disk cannot be a backup folder."; continue; fi
    for i in ${PATHS[@]+"${PATHS[@]}"}; do
      if [[ "$p" == "$i"/* ]]; then SKIPS+=("$p"); good "Will be left out: $p"; continue 2; fi
    done
    PATHS+=("$p"); good "Added to the list: $p"
  done
  if [ "${#PATHS[@]}" -eq 0 ] && [ "${#DBS[@]}" -eq 0 ] && [ -z "$PRE_COMMAND$LOG_COMMAND" ]; then bad "There is nothing to back up yet."; pause; toggle_paths; fi
}

ask_platform() {
  local n
  title PLATFORM
  say "Select one platform to send your backup."
  echo
  say "1) Telegram"
  say "2) Discord"
  say "3) Gmail"
  echo
  while :; do
    ask "Enter your choice:" n
    case "$n" in
      1) PLATFORM=telegram PART_MB=49; ask_telegram; return ;;
      2) PLATFORM=discord PART_MB=9; ask_discord; return ;;
      3) PLATFORM=gmail PART_MB=17; ask_gmail; return ;;
      *) bad "Select 1, 2 or 3." ;;
    esac
  done
}

ask_telegram() {
  title TELEGRAM
  say "You need the token of a bot and the ID of the chat. Start the bot first, or make it an admin of your channel or group."
  echo
  while :; do
    while :; do ask "Enter the bot token:" BOT_TOKEN; [[ "$BOT_TOKEN" =~ ^[0-9]+:[A-Za-z0-9_-]{30,}$ ]] && break; bad "This is not a bot token."; done
    while :; do ask "Enter the chat ID:" CHAT_ID; [[ "$CHAT_ID" =~ ^-?[0-9]+$ ]] && break; bad "The chat ID is a number (channels and groups start with -100)."; done
    while :; do ask "Enter the topic ID (press Enter to skip):" TOPIC_ID; [[ "$TOPIC_ID" =~ ^[0-9]*$ ]] && break; bad "The topic ID is a number."; done
    info "Checking the bot..."
    if send_text "✅ Lalash Backup: test message ($REMARK)"; then good "The bot can write to this chat."; sleep 1; return 0; fi
    bad "Telegram did not accept it: ${SEND_ERROR:-no answer}"
  done
}

ask_discord() {
  title DISCORD
  say "You need the webhook address of a Discord channel."
  echo
  while :; do
    ask "Enter the Discord webhook URL:" DISCORD_WEBHOOK
    if ! [[ "$DISCORD_WEBHOOK" =~ ^https://([a-z]+\.)?discord(app)?\.com/api/webhooks/ ]] && [ -z "${LB_TEST_HOOK:-}" ]; then bad "This is not a Discord webhook URL."; continue; fi
    info "Checking the webhook..."
    if send_text "✅ Lalash Backup: test message ($REMARK)"; then good "The webhook works."; sleep 1; return 0; fi
    bad "Discord did not accept it: ${SEND_ERROR:-no answer}"
  done
}

ask_gmail() {
  title GMAIL
  say "Do NOT use your real password. Create an 'App Password' in your Google account settings."
  echo
  while :; do
    while :; do ask "Enter your Gmail address:" GMAIL_ADDRESS; [[ "$GMAIL_ADDRESS" =~ ^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]] && break; bad "This is not an email address."; done
    while :; do ask "Enter your Gmail app password:" GMAIL_PASSWORD; GMAIL_PASSWORD="${GMAIL_PASSWORD// /}"; [ -n "$GMAIL_PASSWORD" ] && break; bad "The password cannot be empty."; done
    info "Sending a test email..."
    if send_text "Lalash Backup: test message ($REMARK)"; then good "The email was sent."; sleep 1; return 0; fi
    bad "Gmail did not accept it: ${SEND_ERROR:-no answer}"
  done
}

ask_password() {
  local again
  title "PASSWORD PROTECTION"
  say "You can lock the archive with a password: letters and numbers, at least 8 characters."
  say "Press Enter if you do not want one."
  echo
  while :; do
    ask "Enter the password (or press Enter to skip):" ZIP_PASSWORD
    [ -n "$ZIP_PASSWORD" ] || { good "The archive will have no password."; return 0; }
    if ! [[ "$ZIP_PASSWORD" =~ ^[A-Za-z0-9]{8,}$ ]]; then bad "Use only letters and numbers, at least 8 characters."; continue; fi
    ask "Confirm the password:" again
    [ "$again" = "$ZIP_PASSWORD" ] && { good "Password set."; return 0; }
    bad "The two passwords are different."
  done
}

install_backup() {
  reset_conf
  ask_remark
  ask_timer
  choose_template
  choose_modes
  toggle_paths
  ask_platform
  ask_password
  title INSTALL
  install_self
  save_conf || die "Could not save the settings."
  info "Making the first backup..."
  local first=full; [ -n "$FULL_EVERY" ] && first=light
  if VERBOSE=1 run_job "$REMARK" "$first" 0; then
    install_cron || die "Could not add the cron job."
    good "The first backup was sent. Next ones: every $EVERY minutes${FULL_EVERY:+, full every $FULL_EVERY hours}."
    offer_disable_old
    say "Open this menu again with: lalash-backup"
  else
    bad "The first backup failed, so nothing was scheduled. Details: $LB_LOG"
    rm -f "$LB_ETC/$REMARK.conf"
  fi
  pause
}

# ------------------------------------------------------------------- sending ---
html()  { printf '%s' "$1" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'; }
plain() { printf '%s' "$1" | sed -E 's/<[^>]*>//g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g'; }
json()  { local s="${1//\\/\\\\}"; s="${s//\"/\\\"}"; s="${s//$'\n'/\\n}"; s="${s//$'\t'/ }"; printf '"%s"' "$s"; }

# curl reads the secret part (address, password) from stdin, so it is not visible in the process list
telegram_call() { # method curl_arguments...
  local method="$1"; shift
  printf 'url = "%s/bot%s/%s"\n' "$TG_API" "$BOT_TOKEN" "$method" |
    curl -sS -K - --connect-timeout 15 --max-time 600 --form-string "chat_id=$CHAT_ID" ${TOPIC_ID:+--form-string "message_thread_id=$TOPIC_ID"} "$@" 2>&1
}
discord_call() { printf 'url = "%s"\n' "$DISCORD_WEBHOOK" | curl -sS -K - --connect-timeout 15 --max-time 600 -w '\n%{http_code}' "$@" 2>&1; }
gmail_call() { # subject html [file]
  local file=()
  [ -n "${3:-}" ] && file=(-F "file=@$3;encoder=base64")
  printf 'user = "%s:%s"\n' "$GMAIL_ADDRESS" "$GMAIL_PASSWORD" |
    curl -sS -K - --url "${LB_SMTP_URL:-smtps://smtp.gmail.com:465}" --connect-timeout 15 --max-time 600 \
      --mail-from "$GMAIL_ADDRESS" --mail-rcpt "$GMAIL_ADDRESS" -H "From: Lalash Backup <$GMAIL_ADDRESS>" -H "To: $GMAIL_ADDRESS" -H "Subject: $1" \
      -F '=(;type=multipart/mixed' -F "=$2;type=text/html;charset=utf-8;encoder=base64" ${file[@]+"${file[@]}"} -F '=)' 2>&1
}

sent_ok() { # answer of the platform -> success, or the reason in SEND_ERROR
  SEND_ERROR=''
  case "$PLATFORM" in
    telegram) [[ "$1" == *'"ok":true'* ]] && return 0; SEND_ERROR=$(grep -oE '"description":"[^"]*"' <<<"$1" | head -n 1 | cut -d'"' -f4) ;;
    discord) [[ "$1" =~ (^|$'\n')20[04]$ ]] && return 0; SEND_ERROR=$(grep -oE '"message": *"[^"]*"' <<<"$1" | head -n 1) ;;
  esac
  [ -n "$SEND_ERROR" ] || SEND_ERROR=$(tr '\n' ' ' <<<"$1" | cut -c1-200)
  SEND_ERROR="${SEND_ERROR//${BOT_TOKEN:-@@}/<token>}"
  return 1
}

send_text() { # html_text
  local r
  case "$PLATFORM" in
    telegram) r=$(telegram_call sendMessage --form-string "text=$1" --form-string parse_mode=HTML) ;;
    discord) r=$(discord_call -F "payload_json={\"content\":$(json "$(plain "$1")")};type=application/json") ;;
    gmail) if r=$(gmail_call "Lalash Backup" "$(mail_body "$1")"); then return 0; fi; SEND_ERROR=$(tr '\n' ' ' <<<"$r" | cut -c1-200); return 1 ;;
  esac
  sent_ok "$r"
}
# commas and semicolons end a value of curl -F, so they are written as HTML entities
mail_body() { printf '%s' "$1" | sed 's/&lt;/\&#60/g; s/&gt;/\&#62/g; s/&amp;/\&#38/g; s/;/\&#59/g; s/,/\&#44/g; s/"/\&#34/g' | sed ':a;N;$!ba;s/\n/<br>/g'; }

send_file() { # file html_caption silent(true|false) subject
  local try r wait
  for try in 1 2 3; do
    case "$PLATFORM" in
      telegram) r=$(telegram_call sendDocument -F "document=@$1" --form-string "caption=$2" --form-string parse_mode=HTML --form-string "disable_notification=$3") ;;
      discord) r=$(discord_call -F "file1=@$1" -F "payload_json={\"content\":$(json "$(plain "$2")"),\"flags\":$([ "$3" = true ] && echo 4096 || echo 0)};type=application/json") ;;
      gmail) if r=$(gmail_call "$4" "$(mail_body "$2")" "$1"); then return 0; fi; SEND_ERROR=$(tr '\n' ' ' <<<"$r" | cut -c1-200) ;;
    esac
    [ "$PLATFORM" != gmail ] && sent_ok "$r" && return 0
    wait=$(grep -oE '"retry_after": *[0-9]+' <<<"$r" | grep -oE '[0-9]+$' || true)
    log "sending $(basename "$1") failed (try $try of 3): $SEND_ERROR"
    [ "$try" = 3 ] || sleep $((${wait:-$((try * 5))} + 1))
  done
  return 1
}

# ------------------------------------------------------------------- captions ---
local_time() { if [ -e "/usr/share/zoneinfo/$TIME_ZONE" ]; then TZ="$TIME_ZONE" date "$@"; elif [ "$TIME_ZONE" = Asia/Tehran ]; then TZ='IRST-3:30' date "$@"; else date "$@"; fi; }
server_ip() { local ip; ip=$(hostname -I 2>/dev/null | awk '{print $1}'); [ -n "$ip" ] || ip=$(ip -4 route get 1.1.1.1 2>/dev/null | sed -nE 's/.* src ([0-9.]+).*/\1/p'); echo "${ip:-unknown}"; }

every_text() { # minutes
  if [ "$CAPTION_LANG" = en ]; then
    if [ $(($1 % 60)) -eq 0 ]; then echo "every $(($1 / 60)) h"; else echo "every $1 min"; fi
  elif [ $(($1 % 60)) -eq 0 ]; then echo "هر $(($1 / 60)) ساعت"; else echo "هر $1 دقیقه"; fi
}

make_caption() { # mode part parts size_mb time archive_name
  local head what='' skip='' foot open='' names='' e every=$EVERY
  for e in ${DBS[@]+"${DBS[@]}"}; do split_db "$e"; names+="${names:+, }$D_NAME"; done
  [ "$1" = full ] && [ -n "$FULL_EVERY" ] && every=$((FULL_EVERY * 60))
  if [ "$CAPTION_LANG" = en ]; then
    case "$1:${FULL_EVERY:+x}" in light:*) head="🟢 <b>Light backup" ;; full:x) head="🔵 <b>Full backup" ;; *) head="📦 <b>Backup" ;; esac
    head+=" - $(html "$LABEL")</b>"; [ "$3" -gt 1 ] && head+=" (part $2 of $3)"
    [ -n "$names" ] && what="database ($(html "$names"))"
    { [ "${#PATHS[@]}" -gt 0 ] || [ -n "$FRESH_DIR" ]; } && what+="${what:+ and }files"
    [ -n "$LOG_COMMAND" ] && what=logs
    what="✅ Contains: $what"
    [ "$1" = light ] && skip="➖ Without: hourly usage history"
    [ "$3" -gt 1 ] && open="📎 Put all $3 files in one folder and open <code>.zip.001</code> with 7-Zip"
  else
    case "$1:${FULL_EVERY:+x}" in light:*) head="🟢 <b>بکاپ سبک" ;; full:x) head="🔵 <b>بکاپ کامل" ;; *) head="📦 <b>بکاپ" ;; esac
    head+=" $(html "$LABEL")</b>"; [ "$3" -gt 1 ] && head+=" — تکه $2 از $3"
    [ -n "$names" ] && what="دیتابیس ($(html "$names"))"
    { [ "${#PATHS[@]}" -gt 0 ] || [ -n "$FRESH_DIR" ]; } && what+="${what:+ و }فایل‌ها"
    [ -n "$LOG_COMMAND" ] && what="لاگ‌ها"
    what="✅ شامل: $what"
    [ "$1" = light ] && skip="➖ بدون: تاریخچه مصرف ساعتی"
    [ "$3" -gt 1 ] && open="📎 هر $3 فایل را در یک پوشه بگذار و فایل <code>.zip.001</code> را با 7-Zip باز کن"
  fi
  foot="🕒 $5 | 📦 $4 MB | 🔁 $(every_text "$every")"
  printf '%s\n' "$head" "🖥 <code>$(server_ip)</code> | $(html "$REMARK")" "$what"
  [ -n "$skip" ] && printf '%s\n' "$skip"
  [ -n "$open" ] && printf '%s\n' "$open"
  [ -n "$ZIP_PASSWORD" ] && { [ "$CAPTION_LANG" = en ] && echo "🔒 Password protected" || echo "🔒 رمزدار"; }
  printf '%s\n' "$foot"
  [ -n "$CAPTION" ] && printf '%s\n' "$(html "$CAPTION")"
  return 0
}

# --------------------------------------------------------------------- backup ---
job_fail() { # reason
  local flag="$LB_VAR/locks/$JOB.$MODE.alert"
  log "FAILED ($MODE): $1"
  [ "$TEST" = 1 ] && exit 1
  if [ ! -f "$flag" ] || [ $(($(date +%s) - $(stat -c %Y "$flag"))) -gt 3600 ]; then # at most one alert per hour
    touch "$flag"
    if [ "$CAPTION_LANG" = en ]; then send_text "❌ <b>Backup failed</b>: $(html "$LABEL") ($JOB, $MODE)"$'\n'"$(html "$1")"
    else send_text "❌ <b>بکاپ انجام نشد</b>: $(html "$LABEL") ($JOB, $MODE)"$'\n'"$(html "$1")"; fi
  fi
  exit 1
}

copy_sqlite() { # safe copies of live SQLite files into the staging folder
  local f dst t
  while IFS= read -r f; do
    dst="$WORK/stage$f"
    mkdir -p "$(dirname "$dst")"
    sqlite3 -cmd '.timeout 20000' "$f" ".backup '${dst//\'/\'\'}'" 2>>"$WORK/err" || job_fail "SQLite copy failed: $f $(tail -c 150 "$WORK/err")"
    [ "$(sqlite3 "$dst" 'PRAGMA quick_check' 2>/dev/null | head -n 1)" = ok ] || job_fail "SQLite copy is damaged: $f"
    if [ "$MODE" = light ]; then
      for t in $HEAVY; do
        [ "$(sqlite3 "$dst" "SELECT count(*) FROM sqlite_master WHERE type='table' AND name='$t'")" = 1 ] || continue
        sqlite3 "$dst" "DELETE FROM $t; VACUUM;" >/dev/null 2>>"$WORK/err" || job_fail "Could not shrink the copy of $f"
      done
    fi
    ZIP_SKIP+=("${f#/}" "${f#/}-wal" "${f#/}-shm" "${f#/}-journal")
  done < <(sqlite_files)
}

write_readme() {
  {
    echo "Lalash Backup $LB_VERSION - $LABEL - $REMARK - $MODE - $STAMP"
    echo
    echo "Folders keep their original full path (for example opt/marzban is /opt/marzban)."
    [ -d "$WORK/stage/database" ] && echo "database/*.sql are the database dumps:"
    [ -d "$WORK/stage/database" ] && echo "  MySQL/MariaDB:  mysql -u USER -p DATABASE < database/NAME.sql"
    [ -d "$WORK/stage/database" ] && echo "  PostgreSQL:     psql -U USER -d EMPTY_DATABASE -f database/NAME.sql"
    [ "$MODE" = light ] && echo && echo "LIGHT backup: the table(s) '$HEAVY' (hourly usage history) are included EMPTY."
  } >"$WORK/stage/README.txt"
  return 0
}

make_archive() { # everything that happens between the locks
  local entry i=0 rc s p rel=() pw=()
  WORK=$(mktemp -d "$LB_VAR/work/job.XXXXXX") || job_fail "No temporary folder"
  trap 'rm -rf "$WORK"' EXIT
  mkdir -p "$WORK/stage"
  touch "$WORK/begin"
  [ "$(df -Pm "$LB_VAR" | awk 'NR==2 {print $4}')" -gt 500 ] || job_fail "Less than 500 MB of free disk space"

  if [ -n "$PRE_COMMAND" ]; then bash -c "$PRE_COMMAND" >"$WORK/err" 2>&1 || job_fail "Backup command of the panel failed: $(tail -c 150 "$WORK/err")"; fi
  if [ -n "$FRESH_DIR" ]; then
    mkdir -p "$WORK/stage$FRESH_DIR"
    find "$FRESH_DIR" -type f -newer "$WORK/begin" -exec cp -p {} "$WORK/stage$FRESH_DIR/" \;
    [ -n "$(ls -A "$WORK/stage$FRESH_DIR")" ] || job_fail "The panel did not make a new backup file"
  fi
  if [ -n "$LOG_COMMAND" ]; then bash -c "$LOG_COMMAND" >"$WORK/stage/$REMARK.log" 2>"$WORK/err" </dev/null || job_fail "Logs could not be read: $(tail -c 150 "$WORK/err")"; fi

  [ "$MODE" = full ] && THROTTLE=1 || THROTTLE=0
  for entry in ${DBS[@]+"${DBS[@]}"}; do
    mkdir -p "$WORK/stage/database"; split_db "$entry"; i=$((i + 1))
    s="$WORK/stage/database/$(tr -c 'A-Za-z0-9_\n-' _ <<<"$D_NAME").sql"; [ -e "$s" ] && s="${s%.sql}_$i.sql"
    # the heavy table belongs to the panel's own database, which is always the first entry
    if [ "$MODE" = light ] && [ $i -eq 1 ]; then dump_db "$entry" light "$s" "$WORK/err"; else dump_db "$entry" full "$s" "$WORK/err"; fi ||
      job_fail "Database dump failed ($D_NAME): $(tail -c 200 "$WORK/err")"
  done

  ZIP_SKIP=()
  copy_sqlite
  for s in ${SKIPS[@]+"${SKIPS[@]}"}; do ZIP_SKIP+=("${s#/}" "${s#/}/*"); done
  write_readme

  ARCHIVE="$WORK/lalash_${REMARK}_${MODE}_$STAMP.zip"
  [ -n "$ZIP_PASSWORD" ] && pw=(-P "$ZIP_PASSWORD")
  for p in ${PATHS[@]+"${PATHS[@]}"}; do if [ -e "$p" ]; then rel+=("${p#/}"); else log "missing, skipped: $p"; fi; done
  if [ "${#rel[@]}" -gt 0 ]; then
    (cd / && zip -q -6 -r -y "$ARCHIVE" "${rel[@]}" ${pw[@]+"${pw[@]}"} ${ZIP_SKIP[@]+-x "${ZIP_SKIP[@]}"}) >"$WORK/err" 2>&1; rc=$?
    # 12: every file was replaced by a safe copy; 18: a file vanished while it was read
    case $rc in 0 | 12) ;; 18) log "zip: some files could not be read" ;; *) job_fail "zip failed ($rc): $(tail -c 150 "$WORK/err")" ;; esac
  fi
  (cd "$WORK/stage" && zip -q -6 -r -y "$ARCHIVE" . ${pw[@]+"${pw[@]}"}) >"$WORK/err" 2>&1 || job_fail "zip failed: $(tail -c 150 "$WORK/err")"
  rm -rf "$WORK/stage"

  # the archive is really opened before it is sent
  unzip -tqq ${pw[@]+"${pw[@]}"} "$ARCHIVE" >"$WORK/err" 2>&1 </dev/null || job_fail "The archive is damaged: $(tail -c 150 "$WORK/err")"
  SIZE_MB=$(awk -v b="$(stat -c %s "$ARCHIVE")" 'BEGIN {printf "%.1f", b / 1048576}')
  if [ "$(stat -c %s "$ARCHIVE")" -gt $((PART_MB * 1048576)) ]; then
    split -b "${PART_MB}m" -d -a 3 --numeric-suffixes=1 "$ARCHIVE" "$ARCHIVE." && cat "$ARCHIVE".[0-9]* | cmp -s - "$ARCHIVE" || job_fail "The archive could not be split"
    rm -f "$ARCHIVE"
  fi
}

run_inner() { # name mode test
  local t0 when parts n k silent
  JOB="$1" MODE="$2" TEST="$3"
  load_conf "$1" || die "There is no backup named '$1'."
  [ "$MODE" = light ] && [ -z "$FULL_EVERY" ] && MODE=full
  renice -n 10 -p $BASHPID >/dev/null 2>&1; have ionice && ionice -c3 -p $BASHPID 2>/dev/null

  # one run per job, and only one job at a time on this server; a run that cannot start is skipped
  exec 8>"$LB_VAR/locks/$JOB.$MODE.lock"
  flock -n 8 || { log "skipped: the previous $MODE run is not finished"; exit 0; }
  exec 9>"$LB_VAR/locks/global.lock"
  if [ "$MODE" = light ]; then flock -w 200 9 || { log "skipped: another backup is running"; exit 0; }
  else flock -w 1800 9 || job_fail "Another backup did not finish in 30 minutes"; fi
  rm -rf "$LB_VAR"/work/job.* # left over from a run that was killed

  t0=$(date +%s) STAMP=$(local_time +%Y%m%d-%H%M) when=$(local_time '+%Y-%m-%d %H:%M')
  make_archive
  mapfile -t parts < <(find "$WORK" -maxdepth 1 -name 'lalash_*.zip*' | sort)
  n=${#parts[@]}
  log "$MODE: $n file(s), $SIZE_MB MB, made in $(($(date +%s) - t0)) s"
  if [ "$TEST" = 1 ]; then
    rm -rf "$LB_VAR/test"; mkdir -p "$LB_VAR/test"; mv "${parts[@]}" "$LB_VAR/test/"
    good "Test only, nothing was sent. The files are in $LB_VAR/test"
    exit 0
  fi
  for k in "${!parts[@]}"; do
    # frequent backups arrive without a sound; a rare one rings once, on its last file
    silent=true; [ "$MODE" = full ] && [ $((k + 1)) -eq "$n" ] && { [ -n "$FULL_EVERY" ] || [ "$EVERY" -ge 180 ]; } && silent=false
    send_file "${parts[$k]}" "$(make_caption "$MODE" $((k + 1)) "$n" "$SIZE_MB" "$when" "$(basename "$ARCHIVE")")" "$silent" "Lalash Backup $REMARK $MODE $STAMP ($((k + 1))/$n)" ||
      job_fail "Part $((k + 1)) of $n was not sent: $SEND_ERROR"
  done
  rm -f "$LB_VAR/locks/$JOB.$MODE.alert"
  log "$MODE: sent"
}
run_job() { (run_inner "$@"); }

# ----------------------------------------------------------------- management ---
run_all() {
  local n rc=0 any=0
  for n in $(conf_names); do any=1; info "Running $n"; VERBOSE=1 run_job "$n" light 0 </dev/null || rc=1; done
  [ $any = 1 ] || warn "No backups are installed."
  return $rc
}

remove_backup() {
  [ -f "$LB_ETC/$1.conf" ] || die "There is no backup named '$1'."
  local others
  others=$(cron_without "$1") || die "The crontab could not be read, nothing was removed."
  printf '%s\n' "$others" | crontab -
  rm -f "$LB_ETC/$1.conf" "$LB_VAR/locks/$1".*
  good "Removed: $1"
}

remove_all() {
  local n
  [ -n "$(conf_names)" ] || { warn "No backups are installed."; return 0; }
  say "These backups will be removed: $(conf_names | tr '\n' ' ')"
  yes_no "Remove all of them and their cron jobs? [y/N]:" || return 0
  for n in $(conf_names); do remove_backup "$n"; done
}

show_status() {
  local n p
  [ -n "$(conf_names)" ] || { warn "No backups are installed."; return 0; }
  for n in $(conf_names); do
    load_conf "$n" || continue
    printf '%s%s%s  %s -> %s, every %s min%s\n' "$C_GRN" "$n" "$C_OFF" "$LABEL" "$PLATFORM" "$EVERY" "${FULL_EVERY:+ (light), full every $FULL_EVERY h}"
    for p in ${PATHS[@]+"${PATHS[@]}"}; do echo "    + $p"; done
    for p in ${DBS[@]+"${DBS[@]}"}; do split_db "$p"; echo "    + database $D_NAME ($D_KIND)"; done
    echo "    last: $(grep -F " [$n] " "$LB_LOG" | tail -n 1)"
  done
}

update_self() {
  curl -fsSL "$LB_RAW" -o "$LB_BIN.new" && grep -q 'LB_VERSION=' "$LB_BIN.new" && bash -n "$LB_BIN.new" || { rm -f "$LB_BIN.new"; die "The update could not be downloaded."; }
  chmod 755 "$LB_BIN.new" && mv -f "$LB_BIN.new" "$LB_BIN" && good "Updated to $(sed -nE 's/^readonly LB_VERSION="(.*)"/\1/p' "$LB_BIN")"
}

uninstall_self() {
  remove_all
  [ -z "$(conf_names)" ] || return 0
  rm -rf "$LB_ETC" "$LB_VAR" "$LB_BIN" "$LB_LOG" "$LB_LOG.1"
  good "Lalash Backup was removed from this server."
}

menu() {
  local c
  check_dependencies
  while :; do
    if [ -t 1 ]; then clear; fi
    say "======== Lalash Backup Menu [v$LB_VERSION] ========"
    echo
    say "1) Install Backup"
    say "2) Remove All Backups"
    say "3) Run All Backups"
    say "4) Exit"
    say "5) Status"
    echo
    ask "Choose an option:" c
    case "$c" in
      1) install_backup ;;
      2) remove_all; pause ;;
      3) run_all; pause ;;
      4) say "Thank you for using Lalash Backup. Goodbye!"; exit 0 ;;
      5) show_status; pause ;;
      *) bad "Please choose a number from the list."; sleep 1 ;;
    esac
  done
}

usage() { sed -nE '2,9s/^# ?//p' "$LB_BIN" 2>/dev/null || echo "lalash-backup [run NAME [light|full] [--test] | run-all | status | logs | remove NAME | update | uninstall]"; }

run_command() { # NAME [light|full] [--test] [--every N]
  local name="${1:-}" mode=light test=0
  [ -n "$name" ] || die "Which backup? $(conf_names | tr '\n' ' ')"
  shift
  while [ $# -gt 0 ]; do
    case "$1" in
      light | full) mode="$1" ;;
      --test) test=1 ;;
      --every) shift; [ $(($(date +%s) / 60 % ${1:-1})) -eq 0 ] || exit 0 ;;
      *) die "Unknown option: $1" ;;
    esac
    shift
  done
  run_job "$name" "$mode" "$test"
}

main() {
  case "${1:-}" in -h | --help | help) usage; exit 0 ;; -v | --version | version) echo "$LB_VERSION"; exit 0 ;; esac
  need_root
  prepare_dirs
  case "${1:-}" in
    '') menu ;;
    run) shift; run_command "$@" ;;
    run-all) run_all ;;
    status | list) show_status ;;
    logs) tail -n "${2:-50}" "$LB_LOG" ;;
    remove) remove_backup "${2:-}" ;;
    update) update_self ;;
    uninstall) uninstall_self ;;
    *) usage; exit 2 ;;
  esac
}

main "$@"
