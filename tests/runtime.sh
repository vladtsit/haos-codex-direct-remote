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
    docker rm "${container}" >/dev/null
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
  container="$(docker run -d \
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

wait_for_daemon_version() {
  local version="$1"
  for ((attempt=0; attempt<60; attempt++)); do
    local output
    if output="$(docker exec -u codex -e HOME=/data/home "${container}" \
      codex app-server daemon version 2>/dev/null)" &&
      jq -e --arg version "${version}" '.appServerVersion == $version' <<<"${output}" >/dev/null; then
      echo "Managed app-server version: ${version}"
      return 0
    fi
    sleep 1
  done
  echo "Timed out waiting for managed app-server ${version}" >&2
  return 1
}

start_container
wait_for_version "${expected}"
wait_for_daemon_version "${expected}"
docker exec -i -u codex "${container}" bash -es <<'SH'
socket=/tmp/haos-test-control.sock
codex app-server --listen "unix://${socket}" </dev/null >/tmp/test-app-server.log 2>&1 &
server_pid=$!
trap 'kill "$server_pid" 2>/dev/null || true' EXIT
for ((attempt=0; attempt<20; attempt++)); do
  if [[ -S "${socket}" ]]; then
    status="$(node /remote-status.cjs "${socket}")"
    printf 'Real app-server status: %s\n' "${status}"
    exit 0
  fi
  sleep 0.5
done
cat /tmp/test-app-server.log >&2
exit 1
SH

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
  wait_for_daemon_version "${previous_version}"
  stop_container
  start_container
  wait_for_version "${expected}"
  wait_for_daemon_version "${expected}"
  docker exec -u codex "${container}" test -f /data/home/.codex/test-identity -a -f /data/project/test-project
fi

echo 'Standalone Codex, SSH and scheduler checks passed.'
