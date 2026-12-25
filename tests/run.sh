#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "usage: tests/run.sh <ubuntu:24.04|debian:13>" >&2
  exit 2
fi

image=$1
role=$(cd "$(dirname "$0")/.." && pwd)
tag="ansible-role-mongodb-test:${image//:/-}"
options=(--privileged --cgroupns=private --tmpfs /run --tmpfs /tmp)
build=(--build-arg "IMAGE=$image")
if [[ $image == debian:* ]]; then
  options+=(--platform linux/amd64)
  build+=(--platform linux/amd64)
fi

lint=$(cd "$role" && ANSIBLE_DEPRECATION_WARNINGS=true \
  ansible-lint --strict --offline --config-file /dev/null 2>&1) || {
  echo "$lint"
  echo "FAILED: the default lint rules find a problem" >&2
  exit 1
}
echo "$lint"
if grep -Ei 'deprecat(ion ?warning|ed\])' <<<"$lint"; then
  echo "FAILED: a deprecation warning" >&2
  exit 1
fi

docker build --quiet "${build[@]}" --tag "$tag" "$role/tests"
container=$(docker run --detach --name "${tag/:/-}-$$" "${options[@]}" \
  --volume "$role:/role:ro" "$tag")
trap 'docker rm --force "$container" >/dev/null' EXIT

docker exec "$container" timeout 60 bash -c '
  until [[ -S /run/systemd/private ]]; do sleep 1; done
  systemctl is-system-running --wait || true
' || {
  docker logs "$container"
  echo "FAILED: systemd does not start in $image" >&2
  exit 1
}
docker exec "$container" bash -c '
  /opt/ansible/bin/pip freeze | grep -xF "$(grep "^ansible-core==" /role/tests/requirements.txt)"
' || {
  echo "FAILED: the container does not have the pinned ansible-core" >&2
  exit 1
}
docker exec "$container" /role/tests/cases.sh
