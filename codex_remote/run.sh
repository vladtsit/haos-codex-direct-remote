#!/usr/bin/with-contenv bashio
set -euo pipefail

USER_NAME="codex"
HOME_DIR="/data/home"
PROJECT_DIR="/data/project"
# under HOME_DIR (not /data directly) so it shows up in the home-scoped file explorer
# SSH/VS Code sessions land in; excluded from backups (config.yaml backup_exclude) since
# it's a disposable cache regenerated every boot, not source data worth persisting
HA_CONFIG_MIRROR="${HOME_DIR}/ha_config_ro"

mkdir -p "${HOME_DIR}/.codex" "${PROJECT_DIR}"
chown -R "${USER_NAME}:${USER_NAME}" "${HOME_DIR}" "${PROJECT_DIR}"

# su-exec runs argv directly with no intermediate shell, so config values are never re-parsed
run_as_codex() {
  (
    cd "${PROJECT_DIR}" || exit 1
    exec env HOME="${HOME_DIR}" CODEX_HOME="${HOME_DIR}/.codex" USER="${USER_NAME}" \
      su-exec "${USER_NAME}" "$@"
  )
}

# HA's homeassistant_config mount is 0700 root:root and read-only, so it can't be chmod'd
# open. sudo can't help either: a Codex session's own tool calls run inside Codex's exec
# sandbox, which sets no_new_privileges, and that silently blocks the setuid sudo binary
# from escalating (it works fine over plain SSH, which isn't inside that sandbox). Instead,
# mirror it as a plain codex-owned copy while still root at startup - a later read from
# that copy needs no privilege escalation at all, so it works inside the sandbox too.
# rsync (not cp -a) so a 60s-interval refresh only touches changed files instead of
# rewriting the whole tree every cycle; .storage/*.db* excluded since they're HA's large
# internal state (recorder DB, auth tokens) that isn't needed to read yaml config and
# would otherwise dominate both the copy time and the size of the exposed mirror. Custom
# integrations (HACS-installed or not) commonly vendor a compiled JS UI under a directory
# named frontend/ or *_frontend/ (e.g. hacs_frontend, ugreen/frontend) that can outweigh
# the integration's actual Python source 10-50x; excluded for the same reason, without
# dropping custom_components/ entirely since its Python code can still be worth reading.
sync_ha_config_mirror() {
  local src=""
  [[ -d /homeassistant ]] && src="/homeassistant"
  [[ -z "${src}" && -d /homeassistant_config ]] && src="/homeassistant_config"
  [[ -n "${src}" ]] || return 0
  mkdir -p "${HA_CONFIG_MIRROR}"
  # --delete-excluded (not just --delete): without it, rsync protects already-excluded
  # paths from deletion, so directories newly added to this exclude list would otherwise
  # linger forever in a mirror populated by an older version of this script.
  rsync -a --delete --delete-excluded \
    --exclude '.storage/' --exclude '*.db' --exclude '*.db-wal' --exclude '*.db-shm' \
    --exclude 'www/' --exclude 'tts/' --exclude 'media/' --exclude 'backups/' \
    --exclude '.git/' --exclude '.cache/' --exclude '.cloud/' --exclude 'deps/' \
    --exclude 'esphome/' --exclude 'zigbee2mqtt/' --exclude 'image/' \
    --exclude 'tmp_backups/' --exclude '*.log' --exclude '*.log.fault' \
    --exclude 'go2rtc-*' \
    --exclude 'frontend/' --exclude '*_frontend/' --exclude '__pycache__/' \
    "${src}/" "${HA_CONFIG_MIRROR}/" 2>/dev/null || true
  chown -R "${USER_NAME}:${USER_NAME}" "${HA_CONFIG_MIRROR}"
  chmod -R u+rX,go-rwx "${HA_CONFIG_MIRROR}"
}

idle_forever() {
  while true; do sleep 3600; done
}

DEFAULT_CODEX_VERSION="0.177.4"
STANDALONE_CODEX="${HOME_DIR}/.codex/packages/standalone/current/codex"
SSH_HOST_KEY_DIR="${HOME_DIR}/.ssh_host_keys"
SSH_AUTHORIZED_KEYS_FILE="${HOME_DIR}/.ssh/authorized_keys"
APP_SERVER_CONTROL_DIR="${HOME_DIR}/.codex/app-server-control"

# remote-control requires this installer-managed copy at a fixed CODEX_HOME path; using it
# exclusively (no npm install) keeps one binary, one version pin, no PATH ambiguity, and no
# risk of npm's own background auto-update silently drifting past CODEX_PINNED_VERSION.
# Reinstalls automatically if the installed binary doesn't match the pin (e.g. after the
# pin was bumped), since /data persists across restarts/rebuilds and a stale binary would
# otherwise never get replaced.
ensure_standalone_codex() {
  local installed_version
  installed_version="$(run_as_codex timeout 10 "${STANDALONE_CODEX}" --version 2>/dev/null)" || installed_version=""
  if [[ "${installed_version##* }" == "${CODEX_PINNED_VERSION}" ]]; then
    bashio::log.info "Codex version: ${installed_version}"
    return 0
  fi
  if [[ -n "${installed_version}" ]]; then
    bashio::log.info "Installed ${installed_version} differs from pinned ${CODEX_PINNED_VERSION}."
  fi
  bashio::log.info "Installing Codex standalone runtime (pinned ${CODEX_PINNED_VERSION})..."
  if ! run_as_codex timeout 300 env CODEX_NON_INTERACTIVE=true CODEX_RELEASE="${CODEX_PINNED_VERSION}" \
    bash -o pipefail -c 'curl -fsSL --connect-timeout 15 --max-time 60 https://chatgpt.com/codex/install.sh | sh'; then
    bashio::log.warning "Standalone Codex install failed."
    return 1
  fi
  installed_version="$(run_as_codex timeout 10 "${STANDALONE_CODEX}" --version 2>/dev/null)" || installed_version=""
  if [[ "${installed_version##* }" != "${CODEX_PINNED_VERSION}" ]]; then
    bashio::log.warning "Installer did not leave a working Codex ${CODEX_PINNED_VERSION}."
    return 1
  fi
  bashio::log.info "Codex version: ${installed_version}"
}

wait_for_codex_install() {
  local delay=15
  until ensure_standalone_codex && sync_managed_codex; do
    bashio::log.warning "Retrying the Codex install in ${delay}s."
    sleep "${delay}"
    if (( delay < 60 )); then
      delay=$((delay * 2))
    fi
  done
  ln -sf "${STANDALONE_CODEX}" /usr/local/bin/codex
}

sync_managed_codex() {
  case "${MODE}" in
    pair|run) ;;
    *) return 0 ;;
  esac

  # A daemon installed in a dedicated package can keep using its own selected
  # version across container upgrades independently of the standalone CLI.
  local selection="${HOME_DIR}/.codex/packages/app-server-daemon/current"
  [[ -e "${selection}" || -L "${selection}" ]] || return 0

  local managed_version
  managed_version="$(run_as_codex timeout 10 "${selection}/bin/codex" --version 2>/dev/null)" || managed_version=""
  [[ "${managed_version##* }" == "${CODEX_PINNED_VERSION}" ]] && return 0

  bashio::log.info "Selecting Codex ${CODEX_PINNED_VERSION} for the managed app-server."
  if ! run_as_codex timeout 120 "${STANDALONE_CODEX}" app-server daemon update --from-cli --yes; then
    bashio::log.warning "Managed app-server package update failed."
    return 1
  fi
}

watch_remote_control() {
  local previous_status="" status pairing_requested=false first_check=true
  while true; do
    status="stopped"
    if [[ -S "${APP_SERVER_CONTROL_DIR}/app-server-control.sock" ]]; then
      status="$(run_as_codex node /remote-status.cjs "${APP_SERVER_CONTROL_DIR}/app-server-control.sock")" ||
        status="unknown"
    fi

    if [[ "${status}" != "${previous_status}" ]]; then
      if [[ "${status}" == "connected" ]]; then
        bashio::log.info "Codex Direct Remote is online."
      else
        bashio::log.info "Remote Control status: ${status}."
      fi
      previous_status="${status}"
    fi

    case "${status}" in
      stopped|disabled|errored|unknown)
        if run_as_codex timeout 60 "${STANDALONE_CODEX}" remote-control start --json; then
          # Check promptly after the first successful start so pairing can proceed.
          if [[ "${first_check}" == "true" ]]; then
            first_check=false
            continue
          fi
        else
          bashio::log.warning "Remote Control start failed; will retry from the watch loop."
        fi
        ;;
      connected)
        if [[ "${MODE}" == "pair" && "${pairing_requested}" == "false" ]]; then
          if run_as_codex timeout 30 "${STANDALONE_CODEX}" remote-control pair --json; then
            pairing_requested=true
            bashio::log.info "Enter manualPairingCode in Codex Remote, then change mode to 'run'."
          else
            bashio::log.warning "Pair request failed; will retry from the watch loop."
          fi
        fi
        ;;
    esac
    sleep 60
    sync_ha_config_mirror
  done
}

# Opt-in SSH access (public-key only) for interactive shells / VS Code Remote-SSH; disabled
# unless ssh_authorized_keys is set, since password auth is never enabled and an empty key
# list would just open a port nobody can authenticate against.
ensure_ssh_server() {
  if ! bashio::config.has_value 'ssh_authorized_keys'; then
    bashio::log.info "ssh_authorized_keys not set; SSH access disabled."
    return 0
  fi

  mkdir -p "${SSH_HOST_KEY_DIR}" "${HOME_DIR}/.ssh"
  : > "${HOME_DIR}/.ssh/sshd.log"
  local key_type
  for key_type in rsa ecdsa ed25519; do
    local key_path="${SSH_HOST_KEY_DIR}/ssh_host_${key_type}_key"
    [[ -f "${key_path}" ]] || ssh-keygen -t "${key_type}" -f "${key_path}" -N "" -q
  done

  bashio::config 'ssh_authorized_keys' > "${SSH_AUTHORIZED_KEYS_FILE}"
  chmod 700 "${HOME_DIR}/.ssh"
  chmod 600 "${SSH_AUTHORIZED_KEYS_FILE}"
  chown -R "${USER_NAME}:${USER_NAME}" "${HOME_DIR}/.ssh" "${SSH_HOST_KEY_DIR}"

  cat > /etc/ssh/sshd_config_codex <<EOF
Port 2222
HostKey ${SSH_HOST_KEY_DIR}/ssh_host_rsa_key
HostKey ${SSH_HOST_KEY_DIR}/ssh_host_ecdsa_key
HostKey ${SSH_HOST_KEY_DIR}/ssh_host_ed25519_key
PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
AllowUsers ${USER_NAME}
Subsystem sftp /usr/lib/ssh/sftp-server
PidFile ${HOME_DIR}/.ssh/sshd.pid
EOF

  /usr/sbin/sshd -f /etc/ssh/sshd_config_codex -D -e >>"${HOME_DIR}/.ssh/sshd.log" 2>&1 &
  local sshd_pid=$!
  sleep 1
  # sshd normally self-daemonizes (fork+detach); relying on fd redirection surviving that
  # internal fork is fragile, so we keep it in the foreground (-D) and background it ourselves
  if ! kill -0 "${sshd_pid}" 2>/dev/null; then
    bashio::log.warning "sshd exited immediately; last log lines:"
    tail -n 30 "${HOME_DIR}/.ssh/sshd.log" 2>/dev/null | while IFS= read -r line; do
      bashio::log.warning "[sshd] ${line}"
    done
    return 1
  fi
  # there is no syslog daemon in this image, so sshd's own auth decisions (-e above) would
  # otherwise go nowhere; stream them into the add-on log so auth failures are diagnosable
  # (BusyBox tail has no -F, only -f; -F silently exited immediately, dropping all logging)
  ( tail -n0 -f "${HOME_DIR}/.ssh/sshd.log" | while IFS= read -r line; do
      bashio::log.info "[sshd] ${line}"
    done & )
  bashio::log.info "SSH server listening on container port 2222 (public-key only, user '${USER_NAME}', pid ${sshd_pid})."
}

MODE="$(bashio::config 'mode')"
GIT_BRANCH="$(bashio::config 'git_branch')"
if bashio::config.has_value 'codex_version'; then
  CODEX_PINNED_VERSION="$(bashio::config 'codex_version')"
else
  CODEX_PINNED_VERSION="${DEFAULT_CODEX_VERSION}"
fi

ensure_ssh_server || true
sync_ha_config_mirror
# any prior app-server-control state is guaranteed stale after a fresh container start
# (its PID tracking refers to a process from a namespace that no longer exists); clearing
# it avoids "failed to read start time for pid-managed app server" errors from a stale entry
rm -rf "${APP_SERVER_CONTROL_DIR}"
bashio::log.info "Mode: ${MODE}"
bashio::log.info "Persistent state: ${HOME_DIR}/.codex"
bashio::log.info "Project: ${PROJECT_DIR}"

if bashio::config.has_value 'git_repo' && [[ ! -e "${PROJECT_DIR}/.git" ]] && [[ -z "$(ls -A "${PROJECT_DIR}" 2>/dev/null)" ]]; then
  GIT_REPO="$(bashio::config 'git_repo')"
  # strip any embedded credentials (user:token@) before this ever reaches the log
  GIT_REPO_SAFE="$(echo "${GIT_REPO}" | sed -E 's#^(https?://)[^@/]*@#\1#')"
  bashio::log.info "Cloning ${GIT_REPO_SAFE} (${GIT_BRANCH})..."
  run_as_codex git clone --branch "${GIT_BRANCH}" --single-branch "${GIT_REPO}" "${PROJECT_DIR}" || \
    bashio::log.warning "Clone failed; continue setup and clone later."
fi

case "${MODE}" in
  login)
    wait_for_codex_install
    bashio::log.info "Starting Codex device authentication."
    bashio::log.info "Complete the URL/code shown below, then change mode to 'pair'."
    if run_as_codex "${STANDALONE_CODEX}" login --device-auth; then
      bashio::log.info "Login step finished. Change mode to 'pair' and restart."
    else
      bashio::log.warning "Login did not complete; restart in 'login' mode to retry."
    fi
    idle_forever
    ;;

  pair|run)
    wait_for_codex_install
    watch_remote_control
    ;;

  stop)
    if [[ -x "${STANDALONE_CODEX}" ]]; then
      run_as_codex "${STANDALONE_CODEX}" remote-control stop --json || true
    fi
    bashio::log.info "Stopped. Change mode before starting again."
    idle_forever
    ;;

  doctor)
    wait_for_codex_install
    run_as_codex "${STANDALONE_CODEX}" doctor --json || true
    bashio::log.info "Diagnostics complete. Change mode before starting again."
    idle_forever
    ;;

  *)
    bashio::log.fatal "Unknown mode: ${MODE}"
    exit 2
    ;;
esac
