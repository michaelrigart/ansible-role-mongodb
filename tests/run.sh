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

docker build --quiet "${build[@]}" --tag "$tag" "$role/tests"
container=$(docker run --detach "${options[@]}" --volume "$role:/role:ro" "$tag")
trap 'docker rm --force "$container" >/dev/null' EXIT

until docker exec "$container" test -S /run/systemd/private; do
  [[ $(docker inspect --format '{{.State.Running}}' "$container") == true ]]
  sleep 1
done
docker exec "$container" systemctl is-system-running --wait || true
docker exec "$container" /role/tests/cases.sh
