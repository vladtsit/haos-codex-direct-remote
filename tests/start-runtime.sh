#!/usr/bin/env bash
set -euo pipefail

ssh-keygen -q -t ed25519 -N '' -f /run/test-key
jq -n --arg key "$(cat /run/test-key.pub)" --arg version "${TEST_VERSION}" \
  '{ssh_authorized_keys: $key} + (if $version == "" then {} else {codex_version: $version} end)' \
  > "${TEST_OPTIONS}"
mkdir -p /data/home/.config/codex-scheduler
cat > /data/home/.config/codex-scheduler/minute-tick <<'SH'
#!/bin/sh
id -un > /data/home/test-scheduler-user
SH
chmod 0755 /data/home/.config/codex-scheduler/minute-tick

node /tests/supervisor.cjs &
for ((attempt=0; attempt<30; attempt++)); do
  if curl -fsS "${SUPERVISOR_API}/addons/self/options/config" >/dev/null 2>&1; then
    exec /init /run.sh
  fi
  sleep 0.1
done
echo 'Mock Supervisor failed to start.' >&2
exit 1
