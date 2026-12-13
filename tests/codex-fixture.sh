#!/bin/sh
set -eu

test "$(id -un)" = codex

case "$*" in
  --version)
    version="$(cat "${CODEX_HOME:-/data/home/.codex}/version")"
    printf 'codex-cli %s\n' "$version"
    ;;
  'remote-control start --json')
    socket="$CODEX_HOME/app-server-control/app-server-control.sock"
    mkdir -p "$(dirname "$socket")"
    websocat -t "ws-u:unix-l:$socket" sh-c:'sh /tests/status-fixture.sh' </dev/null >/dev/null 2>&1 &
    for delay in 1 2 3 4 5; do
      if test -S "$socket"; then
        printf '{"status":"connecting"}\n'
        exit 0
      fi
      sleep 1
    done
    exit 1
    ;;
  'remote-control pair --json')
    printf '{"manualPairingCode":"test-code"}\n'
    ;;
  *)
    exit 1
    ;;
esac
