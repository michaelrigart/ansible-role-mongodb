#!/usr/bin/env bash
set -euo pipefail

export PATH=/opt/ansible/bin:$PATH
role=$(cd "$(dirname "$0")/.." && pwd)
output=/root/output
login_error=/root/login-error
source_file=/etc/apt/sources.list.d/ansible-role-mongodb.sources
logrotate_file=/etc/logrotate.d/mongodb
log=/var/log/mongodb/mongod.log
packages=(mongodb-org mongodb-org-{database,server,mongos,shell,tools,database-tools-extra})
default_roles='"root,readWriteAnyDatabase,clusterAdmin,userAdminAnyDatabase,dbAdminAnyDatabase"'
sorted_roles=clusterAdmin,dbAdminAnyDatabase,readWriteAnyDatabase,root,userAdminAnyDatabase
name=
count=0

begin() {
  name=$1
  count=$((count + 1))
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
  printf '"roles": %s, "state": "%s"' "${2:-$default_roles}" "${3:-present}"
  [[ -z ${4:-} ]] || printf ', "authentication_restrictions": %s' "$4"
  printf '}}'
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

restrictions() {
  mongosh --quiet --username root --password "$1" --eval \
    'JSON.stringify(db.getSiblingDB("admin").getUser("root",
      {showAuthenticationRestrictions: true}).authenticationRestrictions)'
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
  dpkg-query -W -f '${db:Status-Status} ${Version}\n' "${packages[@]}" 2>&1 |
    sed 's/^installed //' | sort -u
}

state() {
  systemctl is-active mongod || true
}

prefer_other() {
  printf '%s\n' "Package: $1" 'Pin: version 99.*' "Pin-Priority: $2" \
    >/etc/apt/preferences.d/other
}

stored_login() {
  printf '[client]\nuser=root\npass=%s\n' "$1" >/root/.mongodb.cnf
}

begin '1: refused settings'
refuse
grep -qF 'mongodb_admin_user.password' "$output" || fail 'the message does not name the password'
while IFS='|' read -r -u 3 wrong named; do
  refuse -e "$(admin '"first"' '' '' "$wrong")"
  grep -qF "$named" "$output" || fail "the message for $wrong does not name $named"
done 3<<'VALUES'
{}|authentication_restrictions
[{"clientSource": "127.0.0.1"}]|clientSource
[{"clientSource": ["db.example"]}]|db.example
[{"clientSource": ["127.0.0.1"]}, {"clientSource": ["10.0.0.0/33"]}]|10.0.0.0/33
[{"clientSource": ["::1", "10.0.0.5"]}]|127.0.0.1
[{"clientSource": ["127.0.0.1"], "serverAddress": ["::1"]}]|127.0.0.1
VALUES
for setting in mongodb_pkg_state=absent mongodb_pkg_version=8.0.16 'mongodb_pkg_version=9.0.*'; do
  refuse -e "$(admin '"first"')" -e "$setting"
  grep -qF "${setting%=*}" "$output" || fail "the message for $setting does not name it"
done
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
cp /etc/mongod.conf /root/moved.conf
apply "${pinned[@]}"
works first 27017
cp /root/moved.conf /etc/mongod.conf
apply "${moved[@]}"
works first 27018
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
mkdir /srv/repo.mongodb.org
for package in "${packages[@]}"; do
  printf '%s\n' "Package: $package" 'Version: 99.0.0' 'Architecture: all' 'Filename: none.deb' \
    'Size: 1' "SHA256: $(sha256sum </dev/null | cut -d' ' -f1)" ''
done >/srv/repo.mongodb.org/Packages
echo 'deb [trusted=yes] file:/srv/repo.mongodb.org ./' >/etc/apt/sources.list.d/other.list
prefer_other mongodb-org-server 1001
apply --tags package -e "$(admin '"first"')" -e mongodb_pkg_state=latest
expect 'the server' "$(dpkg-query -W -f '${Version}' mongodb-org-server)" 9.0.8
prefer_other 'mongodb-org*' 1000
apply --tags package -e "$(admin '"first"')"
changed 0
expect 'the server' "$(dpkg-query -W -f '${Version}' mongodb-org-server)" 9.0.8
apply --tags package -e "$(admin '"first"')" -e mongodb_pkg_state=latest
latest=$(versions)
expect 'the version' "$latest" \
  "$(apt-cache madison mongodb-org-server | awk '{ print $3 }' | grep '^9\.0\.' | sort -V | tail -1)"
works first 27017
expect 'the running version' \
  "$(mongosh --quiet --username root --password first --eval 'db.version()')" "$latest"
checksum=$(sha256sum "$source_file")
for status in config-files half-configured installed; do
  sed -i "/^Package: mongodb-org-server$/,/^$/s/^Status: .*/Status: install ok $status/" \
    /var/lib/dpkg/status
  refuse -e "$(admin '"first"')" -e '{"mongodb_series": "8.0"}'
  grep -qF 'mongodb_series' "$output" || fail "the message for $status does not name mongodb_series"
done
expect 'the version' "$(versions)" "$latest"
expect 'the package source' "$(sha256sum "$source_file")" "$checksum"

begin '5: another port'
apply -e "$(admin '"first"')" -e test_caller_handler=true \
  -e "$(conf 'logpath=/var/log/mongodb/other.log # moved' 'port=27018 # moved' 'auth = true')"
works first 27018
grep -qxF '/var/log/mongodb/other.log {' "$logrotate_file" || fail 'the log path is not rotated'
[[ -e /run/caller-handler-ran ]] || fail "the caller's handler did not run"

begin '6: changed admin user'
roles='["root", "clusterAdmin"]'
local='[{"clientSource":["127.0.0.1"]}]'
wider='[{"clientSource":["127.0.0.1","10.0.0.0/8"]}]'
refuse --tags configuration -e "$(admin '"first"' "$roles")"
grep -qF 'authentication_restrictions' "$output" || fail 'the message does not name the key'
expect 'the roles' "$(login first 27017)" "$sorted_roles"
apply --tags configuration -e "$(admin '"first"' "$roles" '' "$local")"
expect 'the roles' "$(login first 27017)" clusterAdmin,root
expect 'the restrictions' "$(restrictions first)" "$local"
apply --tags configuration -e "$(admin '"first"' "$roles" '' "$wider")"
expect 'the restrictions' "$(restrictions first)" "$wider"
apply --tags configuration -e "$(admin '"first"' "$roles" '' "$wider")"
changed 0
refuse --tags configuration -e "$(admin '"first"' "$roles")"
expect 'the restrictions' "$(restrictions first)" "$wider"

begin '7: another password'
stored_login first
refuse -e "$(admin 12345 '' '' "$local")"
rm /root/.mongodb.cnf
works first 27017
expect 'the restrictions' "$(restrictions first)" "$wider"
refused 12345 27017
apply -e "$(admin 12345 '' '' "$wider")" -e "$(conf "logpath=$log" 'port = 27017')"
changed 3
expect 'the restrictions' "$(restrictions 12345)" "$wider"
apply -e "$(admin 12345 '' '' "$wider")"
works 12345 27017
refused first 27017
expect 'the restrictions' "$(restrictions 12345)" "$wider"
apply -e "$(admin 12345 '' '' '[]')"
expect 'the restrictions' "$(restrictions 12345)" '[]'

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
for nobody in null '{}'; do
  apply -e "{\"mongodb_admin_user\": $nobody, \"mongodb_logrotate_options\": []}"
done
[[ ! -e $logrotate_file ]] || fail 'the logrotate file is back'
works 12345 27017

begin '10: removal'
stored_login 12345
refuse -e "$(admin '"wrong"' '' absent)"
rm /root/.mongodb.cnf
works 12345 27017
apply -e "$(admin 12345 '' absent)" -e '{"test_check_mode": true}'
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

begin '12: another MongoDB source'
other_source=/etc/apt/sources.list.d/mongodb-org-9.0.list
echo 'deb https://repo.mongodb.org/apt/other stable/mongodb-org/9.0 main' >/root/managed.list
ln -s /root/managed.list "$other_source"
rm "$source_file"
refuse -e "$(admin 12345)"
grep -qF "$other_source" "$output" || fail 'the message does not name the other source'
[[ ! -e $source_file ]] || fail 'the package source is back'
mkdir /etc/apt/sources.list.d/archive
cp /root/managed.list /etc/apt/sources.list.d/archive/
sed -i 's/^/# /' /root/managed.list
printf '%s\n' 'Types: deb' 'URIs: https://repo.mongodb.org/apt/other' 'Suites: stable' \
  'Components: main' 'Enabled: no' >/etc/apt/sources.list.d/disabled.sources
stored_login first
apply -e "$(admin '"uth"' '' '' "$local")"
rm /root/.mongodb.cnf
expect 'the restrictions' "$(restrictions uth)" "$local"

if grep -q '^ID=ubuntu$' /etc/os-release; then
  begin '13: MongoDB 8.0'
  DEBIAN_FRONTEND=noninteractive apt-get purge -y 'mongodb-*' >"$output" 2>&1 ||
    fail 'MongoDB cannot be removed'
  rm -rf /var/lib/mongodb "$source_file"
  refuse -e "$(admin '"first"')" -e '{"mongodb_series": "8.0"}'
  apply -e "$(admin '"first"')" -e '{"mongodb_series": "8.0"}' \
    -e mongodb_apt_key_url=https://pgp.mongodb.com/server-8.0.asc
  [[ $(versions) =~ ^8\.0\.[0-9]+$ ]] || fail "the version is $(versions)"
  works first 27017
fi

echo "passed $count/$count cases"
