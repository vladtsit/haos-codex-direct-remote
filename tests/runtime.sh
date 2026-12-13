#!/usr/bin/env bash
set -euo pipefail

image="${1:?Usage: bash tests/runtime.sh IMAGE [PREVIOUS_CODEX_VERSION]}"
previous_version="${2:-}"
fixtures="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
expected="$(sed -n 's/^DEFAULT_CODEX_VERSION="\([^"]*\)"/\1/p' "${fixtures}/../codex_remote/run.sh")"
test -n "${expected}"
volume="$(docker volume create)"
container=""

stop_container() {
  if [[ -n "${container}" ]]; then
    docker stop "${container}" >/dev/null
    container=""
  fi
}

cleanup() {
  local result=$?
  if (( result != 0 )) && [[ -n "${container}" ]]; then
    docker logs "${container}" >&2 || true
  fi
  stop_container
  docker volume rm "${volume}" >/dev/null
}
trap cleanup EXIT

start_container() {
  local override="${1:-}"
  local -a ca_mount=()
  if [[ -n "${TEST_CA_BUNDLE:-}" ]]; then
    ca_mount=(--mount "type=bind,src=${TEST_CA_BUNDLE},dst=/etc/ssl/certs/ca-certificates.crt,readonly")
  fi
  container="$(docker run --rm -d \
    --mount "type=bind,src=${fixtures},dst=/tests,readonly" \
    --mount "type=volume,src=${volume},dst=/data" \
    -e SUPERVISOR_API=http://127.0.0.1:39144 -e NO_PROXY=127.0.0.1 -e no_proxy=127.0.0.1 \
    -e TEST_MODE=run -e TEST_OPTIONS=/run/test-options.json -e "TEST_VERSION=${override}" \
    "${ca_mount[@]}" --entrypoint /bin/bash "${image}" /tests/start-runtime.sh)"
}

wait_for_version() {
  local version="$1"
  for ((attempt=0; attempt<120; attempt++)); do
    if docker logs "${container}" 2>&1 | grep -F "Codex version: codex-cli ${version}" >/dev/null &&
      [[ "$(docker exec -u codex "${container}" codex --version 2>/dev/null)" == "codex-cli ${version}" ]]; then
      return 0
    fi
    sleep 1
  done
  echo "Timed out waiting for Codex ${version}" >&2
  return 1
}

start_container
wait_for_version "${expected}"
[[ "$(docker exec "${container}" ssh -i /run/test-key -p 2222 -o BatchMode=yes \
  -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=/run/test-known-hosts \
  codex@127.0.0.1 id -un)" == "codex" ]]

for ((attempt=0; attempt<70; attempt++)); do
  if docker exec "${container}" test -f /data/home/test-scheduler-user; then
    break
  fi
  sleep 1
done
[[ "$(docker exec "${container}" cat /data/home/test-scheduler-user)" == "codex" ]]

if [[ -n "${previous_version}" ]]; then
  docker exec -u codex "${container}" touch /data/home/.codex/test-identity /data/project/test-project
  stop_container
  start_container "${previous_version}"
  wait_for_version "${previous_version}"
  stop_container
  start_container
  wait_for_version "${expected}"
  docker exec -u codex "${container}" test -f /data/home/.codex/test-identity -a -f /data/project/test-project
fi

echo 'Standalone Codex, SSH and scheduler checks passed.'
