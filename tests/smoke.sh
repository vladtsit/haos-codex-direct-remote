#!/usr/bin/env bash
set -euo pipefail

image="${1:?Usage: bash tests/smoke.sh IMAGE}"
fixtures="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
container="$(docker run --rm -d --network none \
  --mount "type=bind,src=${fixtures},dst=/tests,readonly" \
  -e SUPERVISOR_API=http://127.0.0.1:39144 -e NO_PROXY=127.0.0.1 -e no_proxy=127.0.0.1 \
  --entrypoint /bin/bash "${image}" /tests/start-fixture.sh)"
cleanup() {
  local result=$?
  if (( result != 0 )); then
    docker logs "${container}" >&2 || true
  fi
  docker stop "${container}" >/dev/null
}
trap cleanup EXIT

wait_for_log() {
  for ((attempt=0; attempt<45; attempt++)); do
    if docker logs "${container}" 2>&1 | grep -F "${1}" >/dev/null; then
      return 0
    fi
    sleep 1
  done
  echo "Timed out waiting for: ${1}" >&2
  return 1
}

wait_for_log 'Standalone Codex install failed.'
if docker logs "${container}" 2>&1 | grep -F 'Codex Direct Remote is online.' >/dev/null; then
  echo 'Reported online before installing the CLI.' >&2
  exit 1
fi

# Expose the installer on container loopback after the failed download.
docker exec -d "${container}" node /tests/supervisor.cjs installer
wait_for_log 'Codex version: codex-cli 9.8.7'
wait_for_log 'Codex Direct Remote is online.'
wait_for_log '"manualPairingCode":"test-code"'

# The fixture binary rejects every invocation outside the codex user.
[[ "$(docker exec -u codex "${container}" /usr/local/bin/codex --version)" == "codex-cli 9.8.7" ]]
echo 'Startup recovery and pairing passed.'
