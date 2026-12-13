#!/usr/bin/env bash
set -euo pipefail

node /tests/supervisor.cjs &
for ((attempt=0; attempt<30; attempt++)); do
  if curl -fsS "${SUPERVISOR_API}/addons/self/options/config" >/dev/null 2>&1; then
    # Redirect only the standalone installer request. All other curl calls still
    # use the real binary, including Bashio's mock Supervisor requests.
    cat > /usr/local/bin/curl <<'SH'
#!/bin/sh
for arg in "$@"; do
  if [ "$arg" = https://chatgpt.com/codex/install.sh ]; then
    exec /usr/bin/curl -fsS http://127.0.0.1:39145/install.sh
  fi
done
exec /usr/bin/curl "$@"
SH
    chmod 0755 /usr/local/bin/curl
    exec /init /run.sh
  fi
  sleep 0.1
done
echo 'Mock Supervisor failed to start.' >&2
exit 1
