# Modernize the MongoDB role

**Status:** Implemented, in the pull request of `feat/modernize`
**Sign-off:** Michael, 2026-12-24: "I follow your recommendations", in answer to "Do you sign off
this spec as it stands?"
**Size:** about 300 lines of non-test code, added plus deleted: `tasks/`, `defaults/`, `vars/`,
`handlers/`, `meta/`, `templates/` and one workflow, all small files that are mostly rewritten.
Tests add about 190 lines.

## Summary

The role does not load on ansible-core 2.21, and even when it loads, a new server gets no admin user
and the error is ignored. This change fixes both for Ubuntu 24.04 and Debian 13. Michael signs:
- MongoDB 9.0 by default on both systems, with a variable to choose another series; the role refuses
  to move an existing server to a different one;
- the `key = value` format of `mongodb_conf` stays, and the default admin password goes: the role
  stops with a message until one is set;
- errors while creating the admin user stop the run, and a version pin pins the server too;
- `mongodb_pymongo_ppa_repo` and the `mongodb_reload` handler go;
- CI that lints, checks syntax and runs the role on both systems, with the dependencies below;
- one exception to "no deprecation warnings": Python's own warning from the `cryptography` library.

## Mandate

- **Goal.** The role installs and configures a working MongoDB on Ubuntu 24.04 and Debian 13 with
  current Ansible (ansible 14 / ansible-core 2.21), and keeps its other public variables.
- **Done when.**
  1. `tests/run.sh ubuntu:24.04` and `tests/run.sh debian:13` pass every case under Tests.
  2. `ansible-playbook --syntax-check -i tests/inventory tests/test.yml` and `ansible-lint --strict`
     exit 0, and neither they nor the runs of item 1 print an Ansible `[DEPRECATION WARNING]`.
  3. A GitHub Actions workflow runs items 1 and 2 on every pull request, and is green on this one.
  4. The README names every change listed under Changes for users.
- **May touch.** Only `michaelrigart/ansible-role-mongodb`, on `feat/modernize`. No sibling role, no
  forge setting.
- **Increments.** One.
- **Dependencies.** Each was looked up at its registry, is the intended project, and is more than
  seven days old.
  - The role: the `community.mongodb` collection, 1.8.1,
    https://galaxy.ansible.com/ui/repo/published/community/mongodb/. The `ansible` package ships it.
  - CI and tests: `ansible` 14.7.0, https://pypi.org/project/ansible/14.7.0/, and `ansible-lint`
    26.11.1, https://pypi.org/project/ansible-lint/26.11.1/.
  - CI: `actions/checkout` v7.0.1, https://github.com/actions/checkout/releases/tag/v7.0.1, pinned
    to `3d3c42e5aac5ba805825da76410c181273ba90b1`, and `actions/setup-python` v7.1.0,
    https://github.com/actions/setup-python/releases/tag/v7.1.0, pinned to
    `6d4fd22b20465ccc0f7354476588e8df7c9ca0e0`.
  - Tests: Docker Hub's official `ubuntu:24.04` and `debian:13`, by tag, so that the tests follow
    each system's updates.
- **Pre-authorised actions.** None. Pushing the branch and opening the PR are not stops.
- **Decisions I expect to make without you.**
  1. systemd does not start in a container on GitHub's runner: I change the container flags or how
     the job starts it. The runs on both systems stay in CI.
  2. A real run shows another difference caused by the current OS or Ansible: I restore the old
     behaviour where possible, and otherwise name the change in the README.
  3. `ansible-lint` wants a public variable or handler topic renamed: I keep the name and silence
     that rule on that line.
  4. GitHub refuses the PR, or Actions is off for the repository: I park that step with its command.

## Current state

Checked on 2026-12-24 with ansible-core 2.21, in clean `ubuntu:24.04` (arm64) and `debian:13`
(amd64) containers unless it says "read".

- `include:` is removed from Ansible. `apt_key` cannot work on Debian 13, `apt_repository` is
  deprecated and goes in ansible-core 2.25. `state: installed` is no longer accepted.
- A `when:` on a bare list is now an error, which hits `mongodb_logrotate_options`.
- MongoDB publishes 8.0, 8.2, 8.3 and 9.0 for Ubuntu 24.04. For Debian 13 only 9.0 has packages, and
  only on amd64. The key URL differs per series: `server-9.asc` and `server-8.0.asc`.
- The package does not start or enable MongoDB (read in its install script). The role creates the
  admin user before it starts the service, so on a new server that fails, and `ignore_errors` hides
  it.
- With `auth = true`, MongoDB accepts exactly one user without a login, from localhost, while none
  exists. Every later run of the role therefore also failed, unseen.
- `mongodb-org` depends on its parts without a version. Asking for `mongodb-org=9.0.8` selects
  server 9.0.9. For the same reason `state: latest` never upgrades the server.
- `logrotate.j2` reads `mongodb_conf.logpath`, but `mongodb_conf` has been a list since `230e9d4`
  (read).
- `mongod.service` has no reload: `systemctl reload mongod` exits 3.
- `mongod` 8.0 and 9.0 still accept the role's `key = value` configuration. MongoDB documents only
  YAML.
- The pymongo PPA stops at Ubuntu 14.10. Both systems package `python3-pymongo`: 3.11 and 4.10. Both
  versions create the user and log in on 9.0, but `community.mongodb` refuses 3.11 unless
  `strict_compatibility` is off; then it prints a plain warning.
- `community.mongodb` 1.8.0, in ansible 14.2, prints two Ansible deprecation warnings. 1.8.1, in
  14.7, prints none.
- `handlers/handlers.yml` and `templates/mongod.j2` are used by nothing.
- `tests/test.yml` finds the role by the folder name `ansible-role-mongodb`, so from this checkout
  it tests another one.

## Design

Order in `tasks/main.yml`: check input, packages, configuration, restart, service, admin user. All
parts use `import_tasks`, so the tags `package`, `configuration` and `service` keep working; the
admin user keeps the tag `configuration`, and the input check always runs.

- **Input check.** When `mongodb_admin_user` is not empty, its `password` must not be empty, and its
  restrictions must be ones that MongoDB can read and that let the role log in. `mongodb_pkg_state`
  must be `present` or `latest`: it now reaches the server, so another value could remove it.
  `mongodb_pkg_version` must be an exact version of `mongodb_series`, because `apt` would read a
  wildcard as any version. All of this fails before anything is installed. `mongodb_admin_user: {}`
  still means "no admin user".
- **Series check.** When `dpkg` knows `mongodb-org-server`, and its series is not `mongodb_series`,
  the role stops before it changes the package source, and says to upgrade by hand or set the
  variable. That includes an installation that broke off halfway, and a server that was removed but
  not purged, whose data can still be there.
- **Source check.** The role asks `apt` for the addresses it reads from each of its source files
  alone, without the role's own (`apt-get update --print-uris`). When one is on the host
  `repo.mongodb.org`, the role stops before it installs or writes anything, and names the file.
  MongoDB's own instructions create one. Next to the role's source it stops every `apt` command on
  the server, because the two name different keys. A disabled entry and a mirror can stay.
- **Packages.** `deb822_repository` writes `ansible-role-mongodb.sources`, a name that no other tool
  uses, with its own signing key, for the host's distribution and release. `install_python_debian:
  true` lets it fetch the library it needs, which a minimal host lacks. Two new variables:
  `mongodb_series` (`'9.0'`) and `mongodb_apt_key_url` (`https://pgp.mongodb.com/server-9.asc`).
  `mongodb_pkg_version` and `mongodb_pkg_state` apply to every server package: `mongodb-org` and its
  `-database`, `-server`, `-mongos`, `-shell`, `-tools` and `-database-tools-extra` parts. The
  package lists are refreshed on every run, after the source is written, because a cache from before
  the new source would miss MongoDB, and a corrected key must reach the source first. The role asks
  `apt` for `mongodb_pkg_version`, or else for the pattern `<series>.*`, so that another repository
  with a newer MongoDB cannot move the server to another series. If the server's own preferences
  give a version of another series a priority above 1000, a new server is refused, and on an
  installed one that package is not upgraded. With `present` and no version, it asks only for
  packages that are not installed yet. `python3-pymongo` is installed only when there is an admin
  user.
- **Configuration.** `mongod.conf` and the logrotate file are written as before. The log path comes
  from the `logpath = …` line in `mongodb_conf`, without a comment behind it, and otherwise is the
  package's `/var/log/mongodb/mongod.log`. A list with YAML lines is not read; the README says so.
- **Restart.** Unless the service state is `stopped`, the role restarts MongoDB at once, with a task
  of its own, when it wrote `mongod.conf` or when MongoDB runs since before the last change of
  `/etc/mongod.conf` or `/usr/bin/mongod`. Comparing those times, and not what this run changed,
  also repairs a run that was cut off before its restart. The next steps then talk to the new server
  and configuration. The task has the tags `package` and `configuration`, so a run of either alone
  restarts too. A server that was not running is left to the service step after an upgrade, so
  `--tags package` never starts one that is not configured yet. The task does not flush handlers,
  which would also run those other roles have waiting.
- **Service.** Unchanged, but now before the admin user.
- **Admin user.** Skipped when `mongodb_service_state` is `stopped`. The port comes from the `port`
  line in `mongodb_conf`, read the same way, otherwise 27017. The module waits up to 30 seconds for
  MongoDB to answer. It connects to `localhost` without TLS, as today; a server that does not allow
  that needs `mongodb_admin_user: {}`. The module also sets the user's authentication restrictions,
  and clears them when it gets none. So an optional key `authentication_restrictions` in
  `mongodb_admin_user` passes them on. When that key is missing and step 1 finds that a present user
  would change, the role stops there and asks for the key, `[]` for none.
  1. Log in as the admin user, in its own `database`, and compare its roles, restrictions and state
     in check mode, which changes nothing. A refused login is not yet an error; anything else is.
  2. Only after a refused login: apply the same user and state without a login, with
     `update_password: always`. MongoDB lets that create the first user on a server without users;
     with `on_create` the module would first look the user up, which MongoDB refuses there. On any
     other server with `auth = true` this step fails and the run stops, also for `state: absent`: a
     refused login does not prove that the user is gone. Without `auth = true` it works and sets the
     password, roles and restrictions, as today, and clears restrictions that it is not given. The
     module would by itself read a login from `~/.mongodb.cnf`; this step gets another home
     directory, so that it cannot.
  3. Only when MongoDB refused step 2 and there are restrictions: step 2 without them. MongoDB does
     not let the first user of a server have any.
  4. Apply the settings with the login, with `update_password: on_create`: when step 1 found a
     difference, or after step 3.
- **Handlers.** One, `Restart mongod`, that listens to `mongodb_restart`, for playbooks that notify
  it. The role itself no longer does.
- **Metadata.** Ubuntu `noble`, Debian `trixie`, `min_ansible_version: '2.21'`, `galaxy_tags`.

## Changes for users

Each goes in the README.

| Change | Why |
|---|---|
| MongoDB 9.0 from MongoDB's current repository; `mongodb_series` and `mongodb_apt_key_url` | the old source serves nothing for these systems |
| The role stops on a server whose installed series is not `mongodb_series`, also when it was removed but not purged; an older server sets both variables | MongoDB upgrades one major version at a time, which the role does not do |
| Debian 13 needs amd64 | MongoDB publishes no arm64 packages for it |
| The role stops when `apt` has another active source on MongoDB's host | two sources for one series stop every `apt` command on the server |
| No default admin password | the role now does create that user, and `1234` is public |
| A failure to create or log in as the admin user stops the run | it was hidden |
| The admin user is managed over `localhost` without TLS; a server that does not allow that, or a new replica set member, needs `mongodb_admin_user: {}` | the connection is as before, but its failure was hidden |
| Changing an existing admin user needs the new key `authentication_restrictions` in `mongodb_admin_user`, `[]` for none; the user then has exactly the configured roles and restrictions | the role now does log in, and the module clears restrictions that it is not given |
| Setting another admin password on a server without `auth = true` does not ask for that key: without it, the run also clears the user's restrictions, and they are still gone when `auth = true` comes back | the login with the new password is refused, so the role cannot tell whether the user exists; it sets everything, as before |
| With `auth = true`, a new admin password is set in MongoDB first, then in the variable | the role logs in with it |
| After `state: absent` has worked, set `mongodb_admin_user: {}`; a second run with it stops | the role cannot log in to confirm that the user is gone |
| With `mongodb_service_state: stopped` the admin user is not created, changed or removed until a run with `started` | the service now comes before the user |
| The role does not use a login from `~/.mongodb.cnf` | the login in `mongodb_admin_user` decides |
| `mongodb_service_state: stopped` keeps MongoDB stopped after a configuration change | the restart at the end of the play started it again |
| `mongodb_pkg_version` and `mongodb_pkg_state` cover all server packages; the version must be an exact one of `mongodb_series` | they had no effect on the server |
| `apt` is asked only for versions of `mongodb_series`; when its preferences give a version of another series a priority above 1000, `latest` does not upgrade that package, and a new server is refused | another repository could move the server to another series |
| The role restarts MongoDB itself, not at the end of the play, whenever it runs with an older version or configuration than the one on disk | the admin user step needs the new configuration, and an upgrade would otherwise not be live |
| The play must gather facts | the package source depends on the system |
| `mongodb_pkg_state` defaults to `present`; only that and `latest` are allowed | Ansible removed `installed`, and `absent` would now remove the server |
| `mongodb_pymongo_ppa_repo` is gone | the PPA has nothing for these systems |
| `mongodb_reload` is gone | the service cannot reload |
| Needs `ca-certificates`, and `logrotate` for log rotation; a normal installation has both | as before, but it was not said |
| Needs `community.mongodb`, 1.8.1 or later for a run without deprecation warnings | the user module left ansible-core |

## Tests

`tests/run.sh <image>` builds a small systemd image from `tests/Dockerfile` with the pinned Ansible,
starts it, runs the cases inside it and removes the container. The image has no package lists and no
`python3-debian`, like a minimal host. CI and a local run use the same script. Any case that prints
`[DEPRECATION WARNING]` fails.

1. **Refused settings:** without a password, and with restrictions that are no list, hold a name or
   a wrong range, or keep out `127.0.0.1`, or with `mongodb_pkg_state: absent` or a
   `mongodb_pkg_version` of another series or with a wildcard, the role stops with a message that
   says so, and no MongoDB package is installed.
2. **New server, pinned to 9.0.7:** one run gives all server packages at 9.0.7, a service that is
   running and enabled, a port open on 127.0.0.1 only, a refused command without a login, and an
   admin login with exactly the configured roles.
3. **Same run again:** `changed=0`. With MongoDB stopped by hand, the next run starts it and
   succeeds. A configuration that was written without a restart, as after an interrupted run, is
   live after the next run.
4. **Upgrades with only the tag `package`:** a stopped server goes to 9.0.8 and stays stopped. A
   running one stays at 9.0.8 without a version, and with `mongodb_pkg_state: latest` then runs the
   newest 9.0 version of MongoDB's repository, although another repository offers 99.0.0 with
   priority 1000. With priority 1001 for its server package, `latest` leaves the server at 9.0.8.
   That repository has `repo.mongodb.org` in its path and stays for the cases after this one. With
   `mongodb_series: '8.0'` the role stops, also when `dpkg` calls the server half-configured or
   removed but not purged, and the server and its package source are unchanged.
5. **Another port:** MongoDB restarts on it and the same admin login works there. The `port` and
   `logpath` lines end in a comment. In the same play, a handler of the caller that was notified
   before the role is still waiting when the role ends, and the caller can notify `mongodb_restart`.
6. **Changed admin user:** new roles without `authentication_restrictions` stop the run and change
   nothing; with that key the user has exactly the new roles and restrictions. Restrictions alone
   can change, the same run again gives `changed=0`, and a run without the key, with nothing else
   changed, then stops and keeps them.
7. **Another password:** with `auth = true` the run fails and the old password still works, also
   when `~/.mongodb.cnf` holds a working login; without `auth = true` the run succeeds and sets the
   given authentication restrictions, and once it is back only the new password works and they are
   still there.
8. **Log rotation:** a forced rotation leaves a compressed copy, and MongoDB keeps writing to its
   log.
9. **Empty `mongodb_admin_user`, as `{}` and without a value, and empty
   `mongodb_logrotate_options`:** the run succeeds.
10. **`state: absent`:** with a wrong password the run fails and the user still works, also when
    `~/.mongodb.cnf` holds a working login; with the right one a dry run (`check_mode: true` on the
    role) keeps the user, and a real run removes it; a repeat stops instead of reporting success.
11. **`mongodb_service_state: stopped`:** the first run stops MongoDB. A second one with a changed
    configuration succeeds, and systemd's start time of the service shows it was never started. An
    attempt to reach the admin user would fail this case, because nothing listens.
12. **Another MongoDB source,** in a linked file: the role stops, names the file and does not write
    its own source. With that line commented out, a copy in a folder that `apt` does not read and a
    disabled source, the run succeeds. MongoDB has no users then, so this run also creates the first
    one, with authentication restrictions and a password that is part of both error texts, although
    `~/.mongodb.cnf` holds a login that does not work.
13. **MongoDB 8.0, only on Ubuntu:** after MongoDB and its data are removed, a run with only the
    series set fails, and a run with both variables then gives a server of series 8.0 with a working
    admin login.

`.github/workflows/ci.yml` runs on every pull request and on pushes to `master`, with read-only
permissions: one job for the syntax check and `ansible-lint`, and one that runs the script per
system. `tests/test.yml` applies the checkout it sits in, whatever that folder is called.

## Rejected

- **MongoDB 8.0 on Ubuntu:** two defaults to maintain, while Debian 13 has only 9.0.
- **YAML configuration:** breaks every playbook that sets `mongodb_conf`, while the old format
  works.
- **pymongo from pip:** both systems refuse pip outside a virtual environment, and the packaged
  version works.
- **Creating the user with `mongosh`:** the module already compares roles and hides the password.
- **Choosing the key URL from the series:** the names follow no fixed rule, and a wrong key already
  stops the run.
- **Removing the old 10gen source from servers upgraded in place:** no such server is known; the
  README says to remove it by hand.
- **Calling a user removed after a refused login:** a wrong password would then report success while
  the account still exists.
- **Moving a server to another series from the role:** it needs a check and a setting per step
  inside MongoDB, which is a feature of its own.

## Risks

| Risk | Caught by |
|---|---|
| MongoDB drops the `key = value` format in a later series | the default series is fixed; cases 2 and 5 when it changes |
| A refused login and a server without users are recognised by MongoDB's error text or code; Ansible hides the password in that message, also inside a word | cases 2 and 12, with a password that is part of both texts; without a match the run stops and hides nothing |
| `python3-pymongo` 3.11 is older than MongoDB 9.0 supports officially | cases 2, 5 and 6 on Ubuntu |
| A second MongoDB source, added by hand, stops `apt` | the source check, case 12 |
| Another repository offers a newer series than `mongodb_series` | the version pattern, cases 4 and 13 |
| MongoDB's repository is down or changes | CI fails; the role's own code is not at fault, and a rerun shows it |
| Setting only `mongodb_series` leaves the wrong key | apt refuses the source and the run stops, case 13 |

## Decisions made without you

1. **MongoDB restarts when it runs with an older version or configuration than the one on disk.**
   The pin and `latest` now reach the server, but the new package does not restart it: after an
   upgrade from 9.0.8 to 9.0.9, 9.0.8 kept running. Options: leave it to the user and say so in the
   README, restart after a change in the same run, or restart by comparing times. Taken: comparing
   times. A run would otherwise report an upgrade that is not live, and with the second option a run
   that breaks off before its restart loses it for good: `auth = true` would be on disk while
   MongoDB still answers everyone. The cost is a restart on the next run after somebody upgraded or
   edited the configuration by hand without restarting. To reverse: drop the task that compares the
   times, and its condition, from `tasks/main.yml`.
2. **The role ignores `~/.mongodb.cnf`.** The module reads a login from that file when it gets none,
   so the step that should work without a login could change or remove a user with someone else's.
   Options: allow it and say so in the README, or shut it off. Taken: shut it off, so that the
   variables alone decide what the role may do, and a leftover file cannot stop a new server from
   getting its first user. To reverse: drop `environment` from the two tasks without a login in
   `tasks/admin_user.yml`.

3. **The role stops when `apt` has another source for MongoDB's repository.** MongoDB's own
   instructions add one. With the role's source beside it, `apt` refuses every command on the
   server, security updates included (tested on Ubuntu 24.04). Options: only warn in the README,
   remove the other source, or stop. Taken: stop before anything changes and name the file, because
   the damage reaches beyond MongoDB, and deleting a file that somebody else wrote is not the role's
   call. To reverse: drop the two tasks about package sources, before the one that adds it, from
   `tasks/package.yml`.
4. **Changing an existing admin user needs its authentication restrictions.** The module clears
   restrictions that it is not given, so a run would silently let a restricted `root` log in from
   anywhere. No module shows them. Options: only warn in the README, read them with `mongosh`, which
   puts the password on a command line, or stop when a change is due and the key
   `authentication_restrictions` is missing. Taken: stop. The cost is one more key for whoever
   changes the roles of an existing user; a new server and an unchanged user do not need it. Not
   covered is another password on a server without `auth = true`: the login is refused there too,
   and step 2 clears the restrictions when the key is missing, as today. A new server needs no key;
   with one, the role creates the user first and adds the restrictions with its login. A mistake in
   them would then lock the only user out, because MongoDB does not check the addresses when a user
   is updated. So the role checks them itself before it changes anything. To reverse: drop that
   check from `tasks/main.yml` and the one on the missing key from `tasks/admin_user.yml`.
5. **The package variables can neither remove a server nor move it to another series.** They now
   reach the server, so `mongodb_pkg_state: absent` would remove it, and a pinned version, or a
   newer series in another repository, would get past the series check. Options: only warn in the
   README, or refuse. Taken: refuse. `mongodb_pkg_state` is `present` or `latest`,
   `mongodb_pkg_version` belongs to `mongodb_series`, and the role asks `apt` only for versions of
   that series. The cost: whoever pins a version of another series also sets `mongodb_series`. To
   reverse: drop the first task and the version pattern from `tasks/package.yml`.
