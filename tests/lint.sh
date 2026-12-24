#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

check() {
  local output
  output=$("$@" 2>&1) || { echo "$output"; exit 1; }
  echo "$output"
  if grep -qF '[DEPRECATION WARNING]' <<<"$output"; then
    echo "FAILED: $1 prints a deprecation warning" >&2
    exit 1
  fi
}

check ansible-playbook --syntax-check -i tests/inventory tests/test.yml
check ansible-lint --offline --strict
