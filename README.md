Ansible mongodb Role
====================

An ansible role for installing and configuring mongodb

Requirements
------------

- Ubuntu 24.04 (noble), or Debian 13 (trixie) on amd64. MongoDB publishes no arm64 packages for
  Debian 13.
- ansible-core 2.21 or later.
- The `community.mongodb` collection, 1.8.1 or later for a run without deprecation warnings. The
  `ansible` package has it from 14.7.0.

Role Variables
--------------

| Variable | Default | Meaning |
|---|---|---|
| `mongodb_series` | `'9.0'` | MongoDB release series to install |
| `mongodb_apt_key_url` | `https://pgp.mongodb.com/server-9.asc` | signing key of that series |
| `mongodb_pkg_version` | `''` | exact version of all server packages, such as `9.0.9`; when empty, a new server gets the newest of the series |
| `mongodb_pkg_state` | `present` | `present`, or `latest` to upgrade within the series |
| `mongodb_admin_user` | see below | the admin user, or `{}` for none |
| `mongodb_conf` | see `defaults/main.yml` | the lines of `/etc/mongod.conf` |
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

Example Playbook
----------------

Keep the password in a vault:

```yaml
- hosts: servers
  become: true
  roles:
    - role: MichaelRigart.mongodb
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
  installed series, or upgrade by hand first.
- `mongodb_pkg_version` and `mongodb_pkg_state` now cover all server packages. Before, they had no
  effect on the server itself. An upgrade restarts MongoDB when it was running.
- `mongodb_pkg_state` defaults to `present`. Ansible no longer accepts `installed`.
- `mongodb_pymongo_ppa_repo` is gone. The role installs the system's own `python3-pymongo`.
- The role does not remove package sources that were added in another way. Remove the old 10gen
  source by hand. A second MongoDB source on the same server can also offer another series, which
  the role does not prevent.

Admin user:

- There is no default password any more. Set `mongodb_admin_user.password`, or set
  `mongodb_admin_user` to `{}` for no admin user.
- The run stops when the admin user cannot be created or cannot log in. That failure was hidden.
- To change the password, change it in MongoDB first and then in the variable, because the role logs
  in with it.
- After a run with `state: absent` has removed the user, set `mongodb_admin_user: {}`. A second run
  with `absent` stops, because the role cannot log in to confirm that the user is gone.
- With `mongodb_service_state: stopped` the admin user is not created, changed or removed until a
  run with `started`.
- The role does not use a login from `~/.mongodb.cnf`.

Service:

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
