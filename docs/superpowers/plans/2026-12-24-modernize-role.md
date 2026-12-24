# Modernize the MongoDB role: implementation plan

> **Completed on 2026-12-24.** Do not run this plan again.

**Goal:** the role installs and configures a working MongoDB on Ubuntu 24.04 and Debian 13 with
current Ansible, proven by a test that runs it on both.

**Architecture:** `tasks/main.yml` holds the check, restart and service tasks and imports a file
each for packages, configuration and the admin user. `tests/run.sh <image>` starts a systemd
container and runs `tests/cases.sh` inside it, which applies the role case by case. CI calls the
same scripts.

**Tech stack:** ansible 14.7.0 (ansible-core 2.21.7, community.mongodb 1.8.1), ansible-lint 26.11.1,
bash, Docker, GitHub Actions.

**Spec:** `docs/superpowers/specs/2026-12-24-modernize-role-design.md`

## Global constraints

- Only this repository, on `feat/modernize`. Push by name: `git push origin feat/modernize`.
- Dependencies are exactly those in the spec's Mandate, with those versions and commit ids.
- No Ansible `[DEPRECATION WARNING]` in any output. Python's `cryptography` warning is accepted.
- Public variables keep their names, except `mongodb_pymongo_ppa_repo`, which goes.
- Internal variables start with `__mongodb_`. Modules use full names, file modes are quoted strings,
  booleans are `true` and `false`.
- No comments that explain code; no license headers.

## Review focus

Inputs the spec implies that are most likely to bite. Each is pinned by the case named.

1. A numeric password (`password: 12345`), as in the old default: works. Case 7.
2. `port=27018` without spaces in `mongodb_conf`: read like `port = 27018`. Case 5.
3. `mongodb_admin_user:` left empty (null) instead of `{}`: means no admin user. Case 9.
4. `roles` as a list instead of a comma-separated string: works. Case 6.
5. `--tags configuration` alone, where the package tasks never ran: applies the change and restarts.
   Case 3.

## Files

| File | Responsibility |
|---|---|
| `tests/requirements.txt` | the two pinned Python packages |
| `tests/Dockerfile` | systemd image with Ansible, without package lists or `python3-debian` |
| `tests/run.sh` | build, start, run the cases, remove the container |
| `tests/cases.sh` | the spec's 11 cases, inside the container |
| `tests/lint.sh` | syntax check and `ansible-lint`, failing on a deprecation warning |
| `tests/test.yml`, `tests/inventory` | apply the checkout they sit in to localhost |
| `defaults/main.yml`, `vars/main.yml` | public settings; internal package list, log path and port |
| `tasks/{main,package,configuration,admin_user}.yml` | the steps |
| `handlers/main.yml`, `meta/main.yml`, `templates/` | one handler, current metadata, two templates |
| `.github/workflows/ci.yml` | both scripts on every pull request |
| `README.md` | variables, requirements, changes for users |

Deleted: `handlers/handlers.yml`, `templates/mongod.j2`.

---

### Task 1: The test harness

**Depends on:** nothing

**Files:** create `tests/requirements.txt`, `tests/Dockerfile`, `tests/run.sh`, `tests/cases.sh`,
`tests/lint.sh`; rewrite `tests/test.yml`, `tests/inventory`.

**Produces:** `tests/run.sh <image>` and `tests/lint.sh`, both exit 0 only when everything passes;
`tests/test.yml`, which takes role variables through `-e` and `test_caller_handler=true` for case 5.

- [x] **Step 1: `tests/requirements.txt`:** `ansible==14.7.0` and `ansible-lint==26.11.1`.
- [x] **Step 2: `tests/inventory`:** `localhost ansible_connection=local`.
- [x] **Step 3: `tests/test.yml`:** one play on `all`, `become: true`, with three tasks and one
  handler.
  - Task "Queue a handler of the caller", only when `test_caller_handler | default(false) | bool`: a
    changed no-op that notifies the handler.
  - Task "Apply the role": `ansible.builtin.import_role` with `name: "{{ playbook_dir | dirname
    }}"`.
  - Task "Check that the caller's handler still waits", same condition: fails when
    `/run/caller-handler-ran` exists.
  - Handler: creates `/run/caller-handler-ran`.
- [x] **Step 4: `tests/Dockerfile`:** `ARG IMAGE`, `FROM ${IMAGE}`. Installs, without recommends,
  `systemd systemd-sysv python3 python3-venv iproute2 logrotate ca-certificates`; puts the pinned
  `ansible` (not `ansible-lint`) from `requirements.txt` in `/opt/ansible`; removes
  `/var/lib/apt/lists/*`; `CMD ["/sbin/init"]`.
- [x] **Step 5: `tests/run.sh`:** takes the image name, or prints its usage and exits 2. Adds
  `--platform linux/amd64` for `debian:*`, because MongoDB has no arm64 packages there. Starts the
  container with `--privileged --cgroupns=private --tmpfs /run --tmpfs /tmp` and the checkout
  read-only at `/role`, runs `/role/tests/cases.sh`, and removes the container on exit, also after a
  failure.
- [x] **Step 6: `tests/cases.sh`:** the cases below, in this order, stopping at the first failure
  with the case's name and the role's output. Helpers:
  - `apply [args]`: runs `tests/test.yml` with the arguments and must succeed.
  - `refuse [args]`: runs it and must fail; prints the output, so that a case can look for the
    role's own message.
  - Both fail the case when the output holds `[DEPRECATION WARNING]`, whatever the exit code.
  - `login <password> <port>`: prints the admin user's roles, sorted and joined by commas, through
    `mongosh`; non-zero when the login is refused.
  - `versions`: the distinct versions of the seven server packages.
  - `admin <password> [roles] [state]`: prints the whole `mongodb_admin_user` as JSON, because `-e`
    replaces the dictionary: `username: root`, `database: admin`, the five default roles and
    `present` unless given.
  - Every run in cases 2 to 8 and 11 passes an `admin` value. Unless the table says otherwise it is
    `admin first` up to case 6, and `admin 12345` from case 7's successful run on. Each run starts
    from the role's defaults: no setting carries over from the run before.

  | Case | Settings | Checks |
  |---|---|---|
  | 1 no password | defaults | `refuse`, and the output names `mongodb_admin_user.password`; `mongodb-org-server` is not installed; `/etc/apt/sources.list.d/mongodb-org.sources` does not exist |
  | 2 new server | `mongodb_pkg_version: 9.0.7`, password `first`, default roles | `versions` is `9.0.7`; `mongod` active and enabled; `ss` shows port 27017 on `127.0.0.1` only; `listDatabases` without a login fails; `login first 27017` gives the five default roles |
  | 3 same again | as case 2, still pinned to 9.0.7; then with `--tags configuration` and `port=27018`, twice; then as case 2 again; then once more, unchanged, after `systemctl stop mongod` | `changed=0`; then `login first 27018` works, and the repeat gives `changed=0`; the last run succeeds, only its service task changed, and `login first 27017` works |
  | 4 upgrades | `--tags package`: pinned to 9.0.8 after `systemctl stop mongod`; then, after `systemctl start mongod`, `mongodb_pkg_state: latest` without a pin | `versions` is `9.0.8` and `mongod` is inactive; then the server's own `db.version()` is newer than 9.0.8 and equals `versions`. Then `refuse` with `mongodb_series: '8.0'`: the output names `mongodb_series`; `versions` and the checksum of the `.sources` file are unchanged |
  | 5 another port | `port=27018`, `logpath=/var/log/mongodb/other.log`, `test_caller_handler=true` | `login first 27018` works; `/etc/logrotate.d/mongodb` names `other.log`; the caller's handler ran, but only after the role |
  | 6 changed roles | `--tags configuration`, default configuration, `admin first` with `roles: [root, clusterAdmin]` | `login first 27017` gives `clusterAdmin,root` |
  | 7 another password | password `12345` as a number, with `auth = true` and a `/root/.mongodb.cnf` with the login `root` and `first`, removed after the run | `refuse`; `login first 27017` works and `login 12345 27017` fails. Then without the `auth` line the run succeeds; with it back, `login 12345 27017` works and `login first 27017` fails |
  | 8 log rotation | none | `logrotate -f /etc/logrotate.d/mongodb` leaves a `mongod.log-*.gz`; the log's size right after it grows within 10 seconds of another login |
  | 9 empty settings | `/etc/logrotate.d/mongodb` removed first; `mongodb_admin_user: null`, then `{}`, both with `mongodb_logrotate_options: []` | the run succeeds, the file is still absent, and `login 12345 27017` works |
  | 10 removal | `state: absent`: password `wrong`, with a `/root/.mongodb.cnf` with the login `root` and `12345`, removed after the run; then `12345`; then `12345` again | `refuse` and `login 12345 27017` works; succeeds and the login fails; `refuse` |
  | 11 stopped | `mongodb_service_state: stopped`, admin user set; then also port 27018 | after the first run `mongod` is inactive; after the second it still is, and `ExecMainStartTimestampMonotonic` has not changed |

- [x] **Step 7: `tests/lint.sh`:** runs `ansible-playbook --syntax-check -i tests/inventory
  tests/test.yml` and `ansible-lint --offline --strict`, and fails when either fails or prints
  `[DEPRECATION WARNING]`.
- [x] **Step 8: See it fail.** `tests/run.sh ubuntu:24.04` stops at case 1 with the error about the
  removed `include`; `tests/lint.sh` fails for the same reason.
- [x] **Step 9: Commit:** `Test the role on Ubuntu 24.04 and Debian 13`.

### Task 2: The role

**Depends on:** Task 1

**Files:** rewrite `defaults/main.yml`, `tasks/main.yml`, `tasks/package.yml`,
`tasks/configuration.yml`, `handlers/main.yml`, `templates/logrotate.j2`, `meta/main.yml`; create
`vars/main.yml`, `tasks/admin_user.yml`; delete `handlers/handlers.yml`, `templates/mongod.j2`.

- [x] **Step 1: `defaults/main.yml`:** as today, except: add `mongodb_series: '9.0'` and
  `mongodb_apt_key_url: https://pgp.mongodb.com/server-9.asc`; `mongodb_pkg_state: present`;
  `mongodb_pkg_version: ''`; `mongodb_admin_user.password: ''`; no `mongodb_pymongo_ppa_repo`.
- [x] **Step 2: `vars/main.yml`:**

```yaml
__mongodb_packages:
  - mongodb-org
  - mongodb-org-database
  - mongodb-org-server
  - mongodb-org-mongos
  - mongodb-org-shell
  - mongodb-org-tools
  - mongodb-org-database-tools-extra
__mongodb_log_path: >-
  {{ mongodb_conf | select('match', '\s*logpath\s*=') | map('regex_replace', '^\s*logpath\s*=\s*', '')
  | map('trim') | first | default('/var/log/mongodb/mongod.log') }}
__mongodb_port: >-
  {{ mongodb_conf | select('match', '\s*port\s*=') | map('regex_replace', '^\s*port\s*=\s*', '')
  | map('trim') | first | default(27017) }}
```

- [x] **Step 3: `tasks/main.yml`,** in this order. "There is an admin user" is `mongodb_admin_user |
  default({}, true) | length > 0`.
  1. An `assert`, tag `always`: there is no admin user, or `mongodb_admin_user.password |
     default('', true) | string | length > 0`. Its message names `mongodb_admin_user.password` and
     says that `{}` means no admin user.
  2. `import_tasks` of `package.yml`, tag `package`, and of `configuration.yml`, tag
     `configuration`.
  3. "Restart MongoDB on its new version or configuration", tags `package` and `configuration`,
     `state: restarted`, with `# noqa: no-handler`. When `mongodb_service_state != 'stopped'` and
     either `__mongodb_config | default({})` changed, or `__mongodb_installed | default({})` changed
     while `mongod.service` was `running` in the service facts from before the installation.
  4. The service task, tag `service`.
  5. `import_tasks` of `admin_user.yml`, tag `configuration`, when there is an admin user and
     `mongodb_service_state != 'stopped'`.
- [x] **Step 4: `tasks/package.yml`,** in this order:
  1. Gather the service facts (`service_facts`), then read the installed server: `dpkg-query -W -f
     '${db:Status-Status} ${Version}' mongodb-org-server`, never changed, never failed, also in
     check mode, registered as `__mongodb_server`.
  2. `assert`: the output does not start with `installed `, or it matches `'installed ' ~
     (mongodb_series | string | regex_escape) ~ '\.'`. The message names the installed version and
     `mongodb_series`, and says to upgrade by hand or set the variable.
  3. `deb822_repository`, `name: mongodb-org`, `install_python_debian: true`, `signed_by: "{{
     mongodb_apt_key_url }}"`, suite `<release>/mongodb-org/<series>`, component `multiverse` on
     Ubuntu and `main` on Debian, URI `https://repo.mongodb.org/apt/<distribution in lower case>`.
  4. `apt` for `__mongodb_packages`, each with `=<mongodb_pkg_version>` when that is set, state
     `present` when pinned and `mongodb_pkg_state` otherwise, `update_cache: true`, registered as
     `__mongodb_installed`.
  5. `apt` for `python3-pymongo`, only when there is an admin user.
- [x] **Step 5: `tasks/configuration.yml`:** both templates as today with mode `'0644'`, the first
  registered as `__mongodb_config`, the logrotate one only when `mongodb_logrotate_options |
  default([], true) | length > 0`. `logrotate.j2` starts with `{{ __mongodb_log_path }}`.
- [x] **Step 6: `tasks/admin_user.yml`:** two `community.mongodb.mongodb_user` tasks with the same
  `database`, `name`, `password`, `roles` (today's default) and `state`, and `login_port`.
  1. With `login_user`, `login_password`, `login_database` (the user's own database),
     `strict_compatibility: false` and `update_password: on_create`. It fails only when the module
     failed with another message than one containing `Authentication failed`.
  2. Without a login, `update_password: always`, only after that message, with `environment: {HOME:
     /nonexistent}`, which keeps the module from reading `~/.mongodb.cnf`.
- [x] **Step 7: `handlers/main.yml`:** `Restart mongod`, `listen: mongodb_restart`.
- [x] **Step 8: `meta/main.yml`:** `role_name: mongodb`, `min_ansible_version: '2.21'`, Ubuntu
  `noble`, Debian `trixie`, `galaxy_tags: [database, mongodb, nosql]`, no `categories`.
- [x] **Step 9: See it pass.** `tests/run.sh ubuntu:24.04` and `tests/run.sh debian:13`, side by
  side, pass all 11 cases; `tests/lint.sh` exits 0.
- [x] **Step 10: Revert check.** Make each of these changes alone, see the named case fail, and undo
  it, on Ubuntu unless it says otherwise: the package list down to `mongodb-org` (2);
  `update_password: on_create` in the second user task (2); the service task after the admin user
  (3); no `strict_compatibility: false` (3); no package condition on the restart, no `package` tag
  on it, or no check that the server was running (4); no series assert (4); no `configuration` tag
  on the restart (3) or on the admin user import (6); no `environment` on the second user task (7,
  on Debian: on Ubuntu the old pymongo would hide it); no condition on the logrotate task (9); no
  `stopped` condition on the restart (11).
- [x] **Step 11: Commit:** `Install and configure MongoDB on Ubuntu 24.04 and Debian 13`.

### Task 3: CI and README

**Depends on:** Task 1, Task 2

**Files:** create `.github/workflows/ci.yml`; rewrite the variables part of `README.md`.

- [x] **Step 1: `.github/workflows/ci.yml`:** on `pull_request` and on pushes to `master`, with
  `permissions: contents: read`, on `ubuntu-24.04`. Actions are pinned to the spec's commit ids with
  the version as a comment, and `checkout` gets `persist-credentials: false`.
  - Job `lint`: Python 3.13, `pip install -r tests/requirements.txt`, `tests/lint.sh`.
  - Job `role`: `tests/run.sh` for `ubuntu:24.04` and `debian:13` in a matrix without `fail-fast`.
- [x] **Step 2: `README.md`:** requirements (systems, amd64 on Debian 13, `community.mongodb`),
  every variable with its default, an example for series 8.0 with
  `https://pgp.mongodb.com/server-8.0.asc`, an example playbook that takes the password from a
  vaulted variable, and one section "Changes from earlier versions" with every row of the spec's
  Changes for users, the second-source limit from its Risks, and removing the old 10gen source by
  hand.
- [x] **Step 3: Check.** `tests/lint.sh` exits 0, and each row of the spec's table is in the README.
- [x] **Step 4: Commit:** `Run the tests on every pull request and document the changes`.

### Task 4: Findings of the whole-branch review

**Depends on:** Task 1, Task 2, Task 3

**Files:** `files/check_restrictions.py`, `tasks/package.yml`, `tasks/main.yml`,
`tasks/admin_user.yml`, `vars/main.yml`, `tests/cases.sh`, `tests/test.yml`, `tests/run.sh`,
`.github/workflows/ci.yml`, `README.md`.

- [x] **Step 1: Tests first.** In `tests/cases.sh`, count the cases for the last line, and:
  - case 3: after the run on port 27018, keep a copy of `/etc/mongod.conf`; back on 27017, put the
    copy in place without a restart and run for 27018 again: `login first 27018` works; the run for
    27017 comes again before the check with a stopped server;
  - case 5: `port=27018 # moved` and `logpath=/var/log/mongodb/other.log # moved`; the logrotate
    file has the exact line `/var/log/mongodb/other.log {`; in `tests/test.yml` the caller also
    notifies `mongodb_restart`;
  - case 6, always with `--tags configuration`: the new roles without `authentication_restrictions`,
    `refuse`: the output names the key and the roles are the old ones. With `[{clientSource:
    [127.0.0.1]}]`, `apply`: `mongosh` shows the new roles and that restriction. With
    `[{clientSource: [127.0.0.1, 10.0.0.0/8]}]` and nothing else changed, `apply`: it shows the new
    restriction; again: `changed=0`. Without the key and with the same roles, `refuse`, and the
    restriction is still there;
  - case 7: the run without `auth = true` and the one after it pass the last restrictions, and
    `mongosh` shows them after each of the two; the first gives `changed=3`, so the user changed in
    one step; a last run with `[]` clears them;
  - case 10: with the right password first a run with `check_mode: true` on the role, after which
    the login still works;
  - case 12, another source: without the role's own source file, and with a link
    `mongodb-org-9.0.list` to a file elsewhere that names `repo.mongodb.org`, `refuse`; the output
    names the link and the role's file is still absent. With `# ` in front of that line, the line
    itself in `/etc/apt/sources.list.d/archive/`, and a `disabled.sources` for the same host with
    `Enabled: no`, `apply` with the password `e`, which is part of both error texts and of `'code'`,
    and `[{clientSource: [127.0.0.1]}]`, which `mongosh` then shows, and with a `/root/.mongodb.cnf`
    whose login does not work;
  - case 13, only when `/etc/os-release` says `ubuntu`: purge the MongoDB packages and remove
    `/var/lib/mongodb` and the source file. `refuse` with `mongodb_series: '8.0'` alone; `apply`
    with also `mongodb_apt_key_url: https://pgp.mongodb.com/server-8.0.asc`; `versions` is one
    version, `8.0.` and a number, and the login works;
  - case 1, before anything is installed: `refuse` for `{}`, for `[{clientSource: 127.0.0.1}]`, for
    a name, for a second restriction with `10.0.0.0/33`, for `[{clientSource: ['::1', 10.0.0.5]}]`
    and for `127.0.0.1` with `serverAddress: ['::1']`; each time the output names the key or the
    address. Then `refuse` for `mongodb_pkg_state: absent` and for `mongodb_pkg_version` as `8.0.16`
    and as `9.0.*`, and the output names that variable;
  - case 4: before the run with `latest`, a run without a version gives `changed=0` and keeps 9.0.8;
    during both, a repository in `/srv/repo.mongodb.org` offers all packages as 99.0.0, with
    priority 1000 in `/etc/apt/preferences.d/other`, and stays; before both, with priority 1001 for
    `mongodb-org-server` alone, `latest` leaves that package at 9.0.8; after `latest` the version is
    the newest 9.0 one that `apt-cache madison` lists; the run with `mongodb_series: '8.0'` comes
    three times, first with the server's status in `/var/lib/dpkg/status` set to `config-files`,
    then to `half-configured`;
  - `versions` prints the status of a package that is not `installed`, and dpkg's error for a
    missing one.
- [x] **Step 2: See case 5 fail** on the present role; the reverts in step 8 show it for the others.
- [x] **Step 3: `tasks/package.yml`:** no service facts and no `__mongodb_was_running`. First an
  `assert` that `mongodb_pkg_state` is `present` or `latest` and that `mongodb_pkg_version` is empty
  or an exact version of the series, without a wildcard. The series check passes only without a
  server (`not-installed` or no output) or with one of the series, whatever its status; `dpkg-query`
  may exit 0 or 1. After the series check, a shell loop over `/etc/apt/sources.list` and the
  `*.list` and `*.sources` files of `/etc/apt/sources.list.d`, without the role's own, runs `apt-get
  update --print-uris` with that file as `Dir::Etc::sourcelist` and `/dev/null` as
  `Dir::Etc::sourceparts`, and prints the file when an address has `://repo.mongodb.org` and a `/`
  or `:` behind it, also in check mode. Then an `assert` that it printed nothing, whose message
  names the files. Not `apt-get indextargets`: it leaves out sources that were never downloaded. The
  source is `ansible-role-mongodb`. After it one task refreshes the package lists, never changed;
  then `python3-pymongo`; then the MongoDB packages. Neither refreshes again. The last one asks for
  `=<mongodb_pkg_version>` or else `=<series>.*` of each package, and with `present` and no version
  only of those that `dpkg-query` does not show as `installed`: with a pattern, the module would
  upgrade the others.
- [x] **Step 4: `tasks/main.yml`:** before the restart, with its tags, a task that prints the files
  of `/etc/mongod.conf` and `/usr/bin/mongod` with `find -newerct <start>`, where the start is
  `systemctl show mongod --property=ActiveEnterTimestamp --value --timestamp=us+utc`, and nothing
  when `mongod` is not active. The restart runs when `mongod.conf` was written or that task printed
  a file. Behind the check on the password, `files/check_restrictions.py` gets the restrictions,
  when the key is there, and fails unless they are a list in which every restriction has
  `clientSource`, `serverAddress` or both, each a list of addresses or ranges that MongoDB can read,
  and at least one restriction allows `127.0.0.1` for all its keys; pymongo reaches `localhost` only
  over IPv4.
- [x] **Step 5: `vars/main.yml`:** `__mongodb_port` and `__mongodb_log_path` drop a comment behind
  the value; `__mongodb_manage_admin_user` holds "there is an admin user" and
  `__mongodb_admin_roles` the roles with their fallback, each used wherever the rule was repeated.
  `tasks/admin_user.yml` has five tasks: compare with the login and `check_mode: true`, passing
  `authentication_restrictions`, omitted when the key is missing; an `assert` that stops when a
  present user would change and the key is missing, whose message names the key and `[]`; the task
  without a login, only after a refused one (`Authentication failed` or `:\W*18\b`), which does not
  fail on `not authorized` or `:\W*13\b` when there are restrictions; two marks each, without a
  character in common, because Ansible hides the password in messages, also inside a word; after
  that answer the same task without them; and the arguments of the first task for real, when it
  found a change or after the fourth.
- [x] **Step 6: `tests/run.sh`** gives systemd 60 seconds in all to start and finish booting, then
  prints the container's log and fails; both CI jobs get `timeout-minutes: 30`.
- [x] **Step 7: `README.md`:** the new rows of the spec's Changes for users; `mongodb_conf` takes
  `key = value` lines, from which the role reads `port` and `logpath`; the warning about pymongo on
  Ubuntu is harmless; the first `ansible` version with the collection is not named.
- [x] **Step 8: See it pass** on both systems. Then revert each of these alone, and the ones of Task
  2 that changed: `/etc/mongod.conf` in the comparison (3), `/usr/bin/mongod` in it (4), the check
  that MongoDB is active (4), the comment behind the port and behind the log path (5), `listen` on
  the handler (5), the restrictions in the first user task (6), the task for the first user (12),
  the last task after it (12), the restrictions in the task without a login (7), check mode in the
  first (6), a caller's dry run ignored in the last (10), the assert on the missing key (6), the
  check on the restrictions (1), any status but `installed` in the series check (4), the checks on
  `mongodb_pkg_state`, on `mongodb_pkg_version` and on its wildcards (1), the host in the source
  search (4), the pattern for `latest` (4) and for a new server (13), the installed packages left
  out (4), the other home directory in both tasks without a login (12, on Debian), the source check
  (12), the role's own source left out of it (3), the second mark of each error (12), the series in
  the suite (13), the key variable (13), the refresh before the source (13).
- [x] **Step 9: Commit:** `Stop on another MongoDB source and restart by comparing times`.

## Finish

1. `tests/lint.sh` and both `tests/run.sh` runs on the final commit; totals go in the report.
2. `change-facts origin/master...feat/modernize`, against the spec's estimate of 300 lines.
3. Whole-branch review, a second pre-merge review, then the spec's status to `Implemented`, the PR
   and its CI.
