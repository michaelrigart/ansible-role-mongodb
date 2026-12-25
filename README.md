Ansible mongodb Role
====================

An ansible role for installing and configuring mongodb

Requirements
------------

- Ubuntu 24.04 (noble), or Debian 13 (trixie) on amd64. MongoDB publishes no arm64 packages for
  Debian 13.
- ansible-core 2.21 or later.
- The `community.mongodb` collection, 1.8.1 or later for a run without deprecation warnings.
  Version 14.7.0 of the `ansible` package includes it.
- The packages `ca-certificates`, and `logrotate` for log rotation. A normal installation of both
  systems has them.
- Gathered facts.

Role Variables
--------------

| Variable | Default | Meaning |
|---|---|---|
| `mongodb_series` | `'9.0'` | MongoDB release series to install |
| `mongodb_apt_key_url` | `https://pgp.mongodb.com/server-9.asc` | signing key of that series |
| `mongodb_pkg_version` | `''` | exact version of all server packages, within the series, such as `9.0.9`; when empty, a new server gets the newest of the series |
| `mongodb_pkg_state` | `present` | `present`, or `latest` to upgrade within the series |
| `mongodb_admin_user` | see below | the admin user, or `{}` for none |
| `mongodb_conf` | see `defaults/main.yml` | the lines of `/etc/mongod.conf`, as `key = value`; the role reads `port` and `logpath` from them |
| `mongodb_logrotate_options` | see `defaults/main.yml` | the logrotate options; `[]` leaves log rotation alone |
| `mongodb_service_state` | `started` | `started` or `stopped` |
| `mongodb_service_enabled` | `true` | whether MongoDB starts at boot |

`mongodb_admin_user` has these keys. Setting it replaces the whole dictionary, so give all of them:

| Key | Default | Meaning |
|---|---|---|
| `username` | `root` | name |
| `database` | `admin` | database that holds the user |
| `password` | `''` | required |
| `roles` | `root,readWriteAnyDatabase,clusterAdmin,userAdminAnyDatabase,dbAdminAnyDatabase` | roles, as a list or separated by commas |
| `state` | `present` | `present` or `absent` |
| `authentication_restrictions` | none | list such as `[{clientSource: ['127.0.0.1']}]`, or `[]`; needed to change an existing user. The role stops when they keep out `127.0.0.1`, because it logs in from there |

The role manages this user over `localhost` without TLS. Set `mongodb_admin_user` to `{}` for a
server that does not allow that, and for a new member of a replica set.

On Ubuntu 24.04 the run prints the warning "You must use pymongo 4+". It is harmless: the tests run
with Ubuntu's own version.

Example Playbook
----------------

Keep the password in a vault:

```yaml
- hosts: servers
  become: true
  roles:
    - role: michaelrigart.mongodb
      vars:
        mongodb_admin_user:
          username: root
          database: admin
          password: '{{ vault_mongodb_admin_password }}'
          roles: root
          state: present
```

A server with MongoDB 8.0, on Ubuntu 24.04, sets both series variables:

```yaml
mongodb_series: '8.0'
mongodb_apt_key_url: https://pgp.mongodb.com/server-8.0.asc
```

Changes from earlier versions
-----------------------------

Packages:

- The role installs MongoDB 9.0 from MongoDB's current repository. `mongodb_series` and
  `mongodb_apt_key_url` select another series.
- The role stops on a server whose installed series is not `mongodb_series`, because MongoDB
  upgrades one major version at a time and the role does not do that. Set both variables to the
  installed series, or upgrade by hand first. A server that was removed but not purged counts too.
- `mongodb_pkg_version` and `mongodb_pkg_state` now cover all server packages. Before, they had no
  effect on the server itself. The role stops when the version is not an exact one of
  `mongodb_series`; a wildcard is refused.
- `mongodb_pkg_state` defaults to `present`, and only that and `latest` are allowed. The role does
  not remove MongoDB.
- The role asks `apt` only for versions of `mongodb_series`. When the server's `apt` preferences
  give a version of another series a priority above 1000, `latest` does not upgrade that package,
  and a new server is refused. To hold a version, set `mongodb_pkg_version`.
- `mongodb_pymongo_ppa_repo` is gone. The role installs the system's own `python3-pymongo`.
- The role stops when `apt` has another active source on the host `repo.mongodb.org`, such as the
  one from MongoDB's own instructions, because `apt` stops working when two sources name it with
  different keys. Remove or disable that entry, and keep the file's other entries. The role adds the
  source itself.
- The role does not remove the old 10gen source. Remove it by hand.
- The play must gather facts.

Admin user:

- There is no default password any more. Set `mongodb_admin_user.password`, or set
  `mongodb_admin_user` to `{}` for no admin user.
- The run stops when the admin user cannot be created or cannot log in. That failure was hidden.
- The role gives an existing admin user exactly the configured roles and authentication
  restrictions. To change such a user, add `authentication_restrictions`, with `[]` for none.
  Without it the role stops, because the change would clear them.
- With `auth = true`, change the password in MongoDB first and then in the variable, because the
  role logs in with it.
- Without `auth = true`, the role sets a new password itself, as before. If
  `authentication_restrictions` is missing, that also clears the user's restrictions, and they are
  still gone when `auth = true` comes back.
- After a run with `state: absent` has removed the user, set `mongodb_admin_user: {}`. A second run
  with `absent` stops, because the role cannot log in to confirm that the user is gone.
- With `mongodb_service_state: stopped` the admin user is not created, changed or removed until a
  run with `started`.
- The role does not use a login from `~/.mongodb.cnf`.

Service:

- The role restarts MongoDB itself, and no longer at the end of the play, whenever MongoDB runs with
  an older version or configuration than the one on disk. That includes an upgrade or a change to
  `/etc/mongod.conf` that was made by hand without a restart.
- `mongodb_service_state: stopped` keeps MongoDB stopped after a configuration change. Before, the
  restart at the end of the play started it again.
- The `mongodb_reload` handler is gone, because the service cannot reload. `mongodb_restart` still
  works.

License
-------

GPLv3

Author Information
------------------

Michaël Rigart <michael@netronix.be>
