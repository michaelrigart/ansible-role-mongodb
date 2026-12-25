# Standard CI for the MongoDB role

> **For agentic workers:** the line's own session does these tasks in order (superpowers:executing-plans);
> they are small and build on each other. Steps use checkboxes for tracking.

**Goal:** the MongoDB role runs the same CI as the other 25 roles, loses no check, and is ready to
publish on Galaxy from a version tag.

**Spec:** [One standard CI and Galaxy release for the 26 roles](https://github.com/michaelrigart/ansible-role-aliases/blob/609a894b6ab9e0be755699931f11b58093425dab/docs/superpowers/specs/2026-12-25-standard-ci-design.md),
step 3, signed in `michaelrigart/ansible-role-aliases` at `609a894b6ab9e0be755699931f11b58093425dab`.
Michael asked on 2026-12-25 to run the role lines in parallel, so this one does not wait for steps 1
and 2; its merge does.

**Status:** In progress

## What is special here

- `tests/run.sh <image>` and `tests/cases.sh` already have the shape of the contract. The cases do not
  change.
- The role needs `community.mongodb`, for the syntax check and in the container. So
  `tests/requirements.txt` also holds `ansible==14.7.0`, as the spec allows.
- The container installs `ansible` from that file, but takes any `ansible-core` 2.21.x from 2.21.7 on.
  With the file as pip's constraints it gets the pinned one.
- The container gets a name with `mongodb` in it, because other roles are tested on the same machine.
- `tests/test.yml` is the only YAML file in `tests/`, and it is a playbook. Nothing moves.

## Global constraints

- `.github/workflows/ci.yml`, `tests/lint.sh` and `.ansible-lint` are byte for byte those of
  `feat/standard-ci` in aliases, or of its `main` once merged. mongodb has no allowed difference.
- Pins, exactly: `ansible==14.7.0`, `ansible-core==2.21.7`, `ansible-lint==26.11.1`,
  `cryptography==50.0.2`. No other dependency.
- `tasks`, `handlers`, `templates`, `defaults`, `files` and `vars` do not change.
- Nothing here pushes a tag, and only this repository is touched.
- One test container at a time.

## Task 1: The shared files and pins

**Depends on:** nothing

**Files:** replace `.github/workflows/ci.yml` and `tests/lint.sh`; create `.ansible-lint`; modify
`tests/requirements.txt`

- [ ] **Step 1:** Copy the three files from aliases and set the four pins. `git hash-object` prints the
  same ids as in aliases, and `tests/lint.sh` is executable.
- [ ] **Step 2:** In an environment with exactly these pins, `tests/lint.sh` exits 0 with
  `Profile 'production' was required, and it passed`. With a task without a name in `tests/test.yml` it
  exits non-zero. Restore that.
- [ ] **Step 3:** Put a stand-in `ansible-lint` that exits 0 first on the `PATH`, so that only the syntax
  check can fail. As it is, `tests/lint.sh` exits 0. With an unknown play key in a second playbook
  `tests/broken.yml` it exits non-zero and names that file. Remove both.
- [ ] **Step 4:** Commit: `Run the standard CI and publish from a version tag`

## Task 2: The container

**Depends on:** Task 1 (`tests/requirements.txt`)

**Files:** modify `tests/run.sh`, `tests/Dockerfile`

- [ ] **Step 1:** In the Dockerfile, install with `pip install -c /requirements.txt ansible`. In
  `run.sh`, start the container with `--name "${tag/:/-}-$$"`.
- [ ] **Step 2:** `tests/run.sh ubuntu:24.04` ends with `passed 13/13 cases`, and `tests/run.sh debian:13`
  with `passed 12/12 cases`. Both exit 0 and leave no container behind. In both images
  `/opt/ansible/bin/pip list` shows `ansible` 14.7.0 and `ansible-core` 2.21.7.
- [ ] **Step 3:** Expect a wrong name in the first check of case 1 in `cases.sh`: `run.sh` exits non-zero
  with `FAILED case 1: refused settings`. Restore it.
- [ ] **Step 4:** Commit: `Test with the pinned ansible-core in a named container`

## Task 3: Metadata and README

**Depends on:** nothing

**Files:** modify `meta/main.yml`, `README.md`

- [ ] **Step 1:** Add `namespace: michaelrigart` as the first key of `galaxy_info`, and use
  `michaelrigart.mongodb` in the README's example.
- [ ] **Step 2:** Galaxy's importer 0.4.45, in scratch, loads the role without an error: name `mongodb`,
  namespace `michaelrigart`. `MichaelRigart.` appears nowhere in `README.md`, `meta` or `tests`.
- [ ] **Step 3:** `tests/lint.sh` passes.
- [ ] **Step 4:** Commit: `Publish under the michaelrigart namespace`

## Task 4: Ready for review

**Depends on:** Tasks 1 to 3

- [ ] **Step 1:** Compare the shared files with aliases again. If they changed there, copy them again,
  repeat the checks of Task 1 and commit.
- [ ] **Step 2:** The final review and the pre-merge review follow right after, on that commit.

## Task 5: The pull request

**Depends on:** Task 4 and the approval of the pre-merge review

- [ ] **Step 1:** Push the branch and open the PR with the table below and a link to the spec. `lint`,
  both `role` jobs and `ci` are green, and `publish` is skipped.
- [ ] **Step 2:** The PR stays on hold until the `publish` job of `v1.0.0` in aliases is green and the
  shared files equal those on its `main`.

## Old and new

| Today | Where it runs now |
|---|---|
| Syntax check of `tests/test.yml` | `tests/lint.sh`, for every playbook in `tests/` |
| `ansible-lint --offline --strict` | the same, set in `.ansible-lint`, and the profile `production` is now required |
| No deprecation warning in either | the same, also for the other forms of that warning |
| `tests/run.sh` in `ubuntu:24.04`, 13 cases | the same script and cases, in the job `role` |
| `tests/run.sh` in `debian:13`, 12 cases | the same script and cases, in the job `role` |
| No deprecation warning in any run of the role | the same, in `tests/cases.sh` |
| On pull requests and pushes to `main` | the same, and on version tags |
| One failing image does not stop the other | the same |
