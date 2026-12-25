# Standard CI for the MongoDB role

> **For agentic workers:** the line's own session does these tasks in order (superpowers:executing-plans);
> they are small and build on each other. Steps use checkboxes for tracking.

**Goal:** the MongoDB role runs the same CI as the other 25 roles, loses no check, and is ready to
publish on Galaxy from a version tag.

**Spec:** [One standard CI and Galaxy release for the 26 roles](https://github.com/michaelrigart/ansible-role-aliases/blob/609a894b6ab9e0be755699931f11b58093425dab/docs/superpowers/specs/2026-12-25-standard-ci-design.md),
step 3, signed in `michaelrigart/ansible-role-aliases` at `609a894b6ab9e0be755699931f11b58093425dab`.
Michael asked on 2026-12-25 to run the role lines in parallel, so this one does not wait for steps 1
and 2; its merge does.

**Status:** Implemented by the pull request from `feat/standard-ci`; Task 5 runs on that pull request

## What is special here

- `tests/run.sh <image>` and `tests/cases.sh` already have the shape of the contract. The cases do not
  change.
- The role needs `community.mongodb`, for the syntax check and in the container. So
  `tests/requirements.txt` also holds `ansible==14.7.0`, as the spec allows.
- The container installs `ansible` from that file, but takes any `ansible-core` 2.21.x from 2.21.7 on.
  With the file as pip's constraints it gets the pinned one, and `run.sh` checks that it did.
- The old CI ran `ansible-lint` without a profile. `production` switches off five rules that ran until
  then, so `tests/run.sh` still runs the old command
  ([decision 2 of the spec](https://github.com/michaelrigart/ansible-role-aliases/blob/d231b8c/docs/superpowers/specs/2026-12-25-standard-ci-design.md)).
- The container gets a name with `mongodb` in it, so that a local run can be told apart from those of
  other roles.
- `tests/test.yml` is the only YAML file in `tests/`, and it is a playbook. Nothing moves.

## Global constraints

- `.github/workflows/ci.yml`, `tests/lint.sh` and `.ansible-lint` are byte for byte those of
  `feat/standard-ci` in aliases, or of its `main` once merged. mongodb has no allowed difference.
- Pins, exactly: `ansible==14.7.0`, `ansible-core==2.21.7`, `ansible-lint==26.11.1`,
  `cryptography==50.0.2`. No other dependency.
- `tasks`, `handlers`, `templates`, `defaults`, `files` and `vars` do not change.
- Nothing here pushes a tag, and only this repository is touched.
- No test container runs on this machine: Michael asked on 2026-12-25 to leave the role tests to GitHub.
  Locally only checks without a container run.

## Task 1: The shared files and pins

**Depends on:** nothing

**Files:** replace `.github/workflows/ci.yml` and `tests/lint.sh`; create `.ansible-lint`; modify
`tests/requirements.txt`

- [x] **Step 1:** Copy the three files from aliases and set the four pins. `git hash-object` prints the
  same ids as in aliases, and `tests/lint.sh` is executable.
- [x] **Step 2:** In an environment with exactly these pins, `tests/lint.sh` exits 0 with
  `Profile 'production' was required, and it passed`. With a task without a name in `tests/test.yml` it
  exits non-zero. Restore that.
- [x] **Step 3:** Put a stand-in `ansible-lint` that exits 0 first on the `PATH`, so that only the syntax
  check can fail. As it is, `tests/lint.sh` exits 0. With an unknown play key in a second playbook
  `tests/broken.yml` it exits non-zero and names that file. Remove both.
- [x] **Step 4:** Commit: `Run the standard CI and publish from a version tag`

## Task 2: The container

**Depends on:** Task 1 (`tests/requirements.txt`)

**Files:** modify `tests/run.sh`, `tests/Dockerfile`

- [x] **Step 1:** In the Dockerfile, install with `pip install -c /requirements.txt ansible`. In
  `run.sh`, start the container with `--name "${tag/:/-}-$$"`. Before it starts `cases.sh`, `run.sh`
  compares `pip freeze` in the container with the `ansible-core` line of `tests/requirements.txt`. It
  prints that line when they match, and else fails with
  `FAILED: the container does not have the pinned ansible-core`.
- [x] **Step 2:** `bash -n` accepts both scripts in `tests/`, and the name that `run.sh` builds for
  `ubuntu:24.04` and `debian:13` is a valid container name. The comparison, run against a local
  environment with these pins, succeeds, and fails against one with another `ansible-core`. The
  containers themselves are checked in Task 5.
- [x] **Step 3:** Commit: `Test with the pinned ansible-core in a named container`

## Task 3: Metadata and README

**Depends on:** nothing

**Files:** modify `meta/main.yml`, `README.md`

- [x] **Step 1:** Add `namespace: michaelrigart` as the first key of `galaxy_info`, and use
  `michaelrigart.mongodb` in the README's example.
- [x] **Step 2:** Galaxy's importer 0.4.45, in scratch, loads the role without an error: name `mongodb`,
  namespace `michaelrigart`. `MichaelRigart.` appears nowhere in `README.md`, `meta` or `tests`.
- [x] **Step 3:** `tests/lint.sh` passes.
- [x] **Step 4:** Commit: `Publish under the michaelrigart namespace`

## Task 4: Ready for review

**Depends on:** Tasks 1 to 3

- [x] **Step 1:** Compare the shared files with aliases again. If they changed there, copy them again,
  repeat the checks of Task 1 and commit.
- [x] **Step 2:** The final review and the pre-merge review follow right after, on that commit.

## Task 5: The pull request

**Depends on:** Task 4 and the approval of the pre-merge review

- [ ] **Step 1:** Push the branch and open the PR with the table below and a link to the spec. `lint`,
  both `role` jobs and `ci` are green, and `publish` is skipped. The log of the Ubuntu job ends with
  `passed 13/13 cases`, that of Debian with `passed 12/12 cases`, and both show `ansible-core==2.21.7`
  from the container. The PR says that the role tests ran on
  GitHub only.
- [ ] **Step 2:** Push one commit that expects a wrong name in the first check of case 1 in `cases.sh`.
  Both `role` jobs fail with `FAILED case 1: refused settings`, and `ci` is red, not skipped. Then put the
  branch back on the reviewed head with `--force-with-lease`, and wait for green.
- [ ] **Step 3:** The PR stays on hold until the `publish` job of `v1.0.0` in aliases is green and the
  shared files equal those on its `main`.

## Task 6: The rules that `production` leaves out

Added after Task 5 had started, because decision 2 of the spec came later. Its commit needs a new review
before the merge.

**Depends on:** Task 2 (`tests/run.sh`)

**Files:** modify `tests/run.sh`

- [x] **Step 1:** Before it builds the image, `run.sh` runs
  `ansible-lint --strict --offline --config-file /dev/null` in the role's root, with
  `ANSIBLE_DEPRECATION_WARNINGS=true`. A finding fails it, and so does a match of the pattern that
  `tests/lint.sh` uses for deprecation warnings.
- [x] **Step 2:** With an unknown option for `ansible.builtin.apt` in `tasks/package.yml`, `tests/lint.sh`
  passes and `tests/run.sh debian:13` fails with `FAILED: the default lint rules find a problem`. With a
  stand-in `ansible-lint` that prints `[DEPRECATION WARNING]: x` and exits 0, `run.sh` fails with
  `FAILED: a deprecation warning`. Neither run starts a container. Restore both.
- [x] **Step 3:** Commit: `Keep the lint rules that the production profile leaves out`

## Old and new

| Today | Where it runs now |
|---|---|
| Syntax check of `tests/test.yml` | `tests/lint.sh`, for every playbook in `tests/` |
| `ansible-lint --offline --strict` | the same, set in `.ansible-lint`, and the profile `production` is now required |
| The rules `args`, `complexity`, `event-query`, `loop-var-prefix` and `run-once`, which `production` leaves out | the old command, in `tests/run.sh` for each image |
| No deprecation warning in any of these | the same, also for the other forms of that warning |
| `tests/run.sh` in `ubuntu:24.04`, 13 cases | the same script and cases, in the job `role` |
| `tests/run.sh` in `debian:13`, 12 cases | the same script and cases, in the job `role` |
| No deprecation warning in any run of the role | the same, in `tests/cases.sh` |
| On pull requests and pushes to `main` | the same, and on version tags |
| One failing image does not stop the other | the same |
