#!/usr/bin/env bash
set -euo pipefail

export PATH=/opt/ansible/bin:$PATH
role=$(cd "$(dirname "$0")/.." && pwd)
output=/root/output
login_error=/root/login-error
source_file=/etc/apt/sources.list.d/mongodb-org.sources
logrotate_file=/etc/logrotate.d/mongodb
log=/var/log/mongodb/mongod.log
packages=(mongodb-org mongodb-org-{database,server,mongos,shell,tools,database-tools-extra})
default_roles='"root,readWriteAnyDatabase,clusterAdmin,userAdminAnyDatabase,dbAdminAnyDatabase"'
sorted_roles=clusterAdmin,dbAdminAnyDatabase,readWriteAnyDatabase,root,userAdminAnyDatabase
name=

begin() {
  name=$1
  echo "case $name"
}

fail() {
  cat "$output"
  echo "FAILED case $name: $1" >&2
  exit 1
}

play() {
  local status=0
  ansible-playbook -i "$role/tests/inventory" "$role/tests/test.yml" "$@" >"$output" 2>&1 ||
    status=$?
  if grep -qF '[DEPRECATION WARNING]' "$output"; then
    fail 'the run prints a deprecation warning'
  fi
  return "$status"
}

apply() {
  play "$@" || fail 'the run failed'
}

refuse() {
  if play "$@"; then
    fail 'the run succeeded'
  fi
}

expect() {
  [[ $2 == "$3" ]] || fail "$1 is '$2', not '$3'"
}

changed() {
  grep -q " changed=$1 " "$output" || fail "the run did not report changed=$1"
}

admin() {
  printf '{"mongodb_admin_user": {"username": "root", "database": "admin", "password": %s, ' "$1"
  printf '"roles": %s, "state": "%s"}}' "${2:-$default_roles}" "${3:-present}"
}

conf() {
  printf '{"mongodb_conf": ["dbpath=/var/lib/mongodb", "logappend=true", "bind_ip = 127.0.0.1"'
  printf ', "%s"' "$@"
  printf ']}'
}

login() {
  mongosh --quiet --host 127.0.0.1 --port "$2" --username root --password "$1" \
    --authenticationDatabase admin \
    --eval 'db.getSiblingDB("admin").getUser("root").roles.map(r => r.role).sort().join()' \
    2>"$login_error"
}

works() {
  for _ in {1..30}; do
    if login "$1" "$2" >/dev/null; then return; fi
    if grep -qF 'Authentication failed' "$login_error"; then break; fi
    sleep 1
  done
  fail "the login with '$1' on port $2 does not work: $(<"$login_error")"
}

refused() {
  if login "$1" "$2" >/dev/null; then
    fail "the login with '$1' on port $2 works"
  fi
  grep -qF 'Authentication failed' "$login_error" ||
    fail "the login on port $2 fails for another reason: $(<"$login_error")"
}

versions() {
  dpkg-query -W -f '${Version}\n' "${packages[@]}" | sort -u
}

state() {
  systemctl is-active mongod || true
}

stored_login() {
  printf '[client]\nuser=root\npass=%s\n' "$1" >/root/.mongodb.cnf
}

begin '1: no password'
refuse
grep -qF 'mongodb_admin_user.password' "$output" || fail 'the message does not name the password'
if dpkg-query -W mongodb-org-server 2>/dev/null; then fail 'MongoDB is installed'; fi
[[ ! -e $source_file ]] || fail 'the package source exists'

begin '2: new server, pinned'
pinned=(-e mongodb_pkg_version=9.0.7 -e "$(admin '"first"')")
apply "${pinned[@]}"
expect 'the version' "$(versions)" 9.0.7
expect 'the service' "$(state)" active
expect 'the service at boot' "$(systemctl is-enabled mongod)" enabled
expect 'the address' "$(ss -Hltn 'sport = :27017' | awk '{print $4}')" 127.0.0.1:27017
if mongosh --quiet --eval 'db.adminCommand({listDatabases: 1})' >/dev/null 2>&1; then
  fail 'MongoDB answers without a login'
fi
expect 'the roles' "$(login first 27017)" "$sorted_roles"

begin '3: same again'
apply "${pinned[@]}"
changed 0
moved=(--tags configuration -e "$(admin '"first"')"
  -e "$(conf "logpath=$log" 'port=27018' 'auth = true')")
apply "${moved[@]}"
works first 27018
apply "${moved[@]}"
changed 0
apply "${pinned[@]}"
systemctl stop mongod
apply "${pinned[@]}"
changed 1
works first 27017

begin '4: upgrades'
systemctl stop mongod
apply --tags package -e "$(admin '"first"')" -e mongodb_pkg_version=9.0.8
expect 'the version' "$(versions)" 9.0.8
expect 'the service' "$(state)" inactive
systemctl start mongod
apply --tags package -e "$(admin '"first"')" -e mongodb_pkg_state=latest
latest=$(versions)
dpkg --compare-versions "$latest" gt 9.0.8 || fail "the version is $latest"
works first 27017
expect 'the running version' \
  "$(mongosh --quiet --username root --password first --eval 'db.version()')" "$latest"
checksum=$(sha256sum "$source_file")
refuse -e "$(admin '"first"')" -e '{"mongodb_series": "8.0"}'
grep -qF 'mongodb_series' "$output" || fail 'the message does not name mongodb_series'
expect 'the version' "$(versions)" "$latest"
expect 'the package source' "$(sha256sum "$source_file")" "$checksum"

begin '5: another port'
apply -e "$(admin '"first"')" -e test_caller_handler=true \
  -e "$(conf 'logpath=/var/log/mongodb/other.log' 'port=27018' 'auth = true')"
works first 27018
grep -q '^/var/log/mongodb/other.log ' "$logrotate_file" || fail 'the log path is not rotated'
[[ -e /run/caller-handler-ran ]] || fail "the caller's handler did not run"

begin '6: changed roles'
apply --tags configuration -e "$(admin '"first"' '["root", "clusterAdmin"]')"
expect 'the roles' "$(login first 27017)" clusterAdmin,root

begin '7: another password'
stored_login first
refuse -e "$(admin 12345)"
rm /root/.mongodb.cnf
works first 27017
refused 12345 27017
apply -e "$(admin 12345)" -e "$(conf "logpath=$log" 'port = 27017')"
apply -e "$(admin 12345)"
works 12345 27017
refused first 27017

begin '8: log rotation'
logrotate -f "$logrotate_file"
compgen -G "$log-*.gz" >/dev/null || fail 'there is no compressed copy'
size=$(stat -c %s "$log")
works 12345 27017
for _ in {1..10}; do
  [[ $(stat -c %s "$log") -le $size ]] || break
  sleep 1
done
[[ $(stat -c %s "$log") -gt $size ]] || fail 'MongoDB no longer writes to its log'

begin '9: empty settings'
rm "$logrotate_file"
apply -e '{"mongodb_admin_user": null, "mongodb_logrotate_options": []}'
[[ ! -e $logrotate_file ]] || fail 'the logrotate file is back'
works 12345 27017

begin '10: removal'
stored_login 12345
refuse -e "$(admin '"wrong"' '' absent)"
rm /root/.mongodb.cnf
works 12345 27017
apply -e "$(admin 12345 '' absent)"
expect 'the service' "$(state)" active
refused 12345 27017
refuse -e "$(admin 12345 '' absent)"

begin '11: stopped'
apply -e "$(admin 12345)" -e mongodb_service_state=stopped
expect 'the service' "$(state)" inactive
started=$(systemctl show mongod -p ExecMainStartTimestampMonotonic)
apply -e "$(admin 12345)" -e mongodb_service_state=stopped \
  -e "$(conf "logpath=$log" 'port=27018' 'auth = true')"
expect 'the service' "$(state)" inactive
expect 'the last start' "$(systemctl show mongod -p ExecMainStartTimestampMonotonic)" "$started"

echo 'passed 11/11 cases'
