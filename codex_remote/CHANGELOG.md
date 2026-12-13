# Changelog

All notable changes to this add-on are documented here. Format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## 1.0.12

- Retry standalone Codex installation with backoff and check the installed version as the `codex` user.
- Report the Remote Control connection state from the app-server's local control socket.
- Update the Home Assistant base to `3.24-2026.11.1` and the default Codex CLI to `0.177.4`.
- Update an existing managed app-server package when it differs from the selected CLI version.
- Add amd64 and aarch64 smoke tests for startup recovery, the standalone installer, SSH and the scheduler.

## 1.0.11

### Added
- An optional s6-supervised minute timer for a persistent user scheduler.
  It starts with the app in run or pair mode and executes jobs as `codex`.

## 1.0.10

### Changed
- Updated the default pinned Codex CLI release from 0.151.0 to 0.171.0, the latest stable
  release. Existing installations that do not set `codex_version` will detect the mismatch
  and reinstall the standalone runtime automatically on the next start.

## 1.0.7

### Added
- Node.js and npm (Alpine 3.24 ships 22.x) in the image, so stdio MCP servers distributed
  through npm (e.g. `npx -y zigbee2mqtt-mcp`) can be launched by Codex. `node`, `npm`, and
  `npx` are on `PATH` for the `codex` user, and npm's cache is pointed at
  `/data/home/.npm` (via `NPM_CONFIG_CACHE`) so packages downloaded for MCP servers survive
  add-on restarts/updates instead of re-downloading from the persistent `/data` volume each
  boot. A build-time smoke test (`node`/`npm`/`npx --version` as the `codex` user) guards
  against a broken install slipping into a published image.

## 1.0.6

### Changed
- The `~/ha_config_ro` mirror's exclude list now also skips any directory named `frontend/` or `*_frontend/` (e.g. `custom_components/hacs/hacs_frontend`, `custom_components/ugreen/frontend`) and `__pycache__/`. On a real-world config with several HACS-installed integrations, these compiled/vendored JS UI bundles accounted for ~93MB of a ~95MB mirror — 10-50x the size of the integration's actual Python source — while being irrelevant to reading config/automations. `custom_components/` itself is still mirrored (its Python source can be worth reading), only these vendored asset subdirectories are skipped.

## 1.0.5

### Changed
- The `~/ha_config_ro` mirror's exclude list expanded beyond `.storage/`/the recorder DB/`www/`/`tts/`/`media/`/`backups/` to also skip `.git/`, `.cache/`, `.cloud/`, `deps/`, `esphome/`, `zigbee2mqtt/`, `image/`, `tmp_backups/`, `*.log`, and the `go2rtc-*` binary — on a real-world config these dominated the mirror size (measured at 244MB before this change) without being needed to read `configuration.yaml`/automations/scripts. Also switched from `--delete` to `--delete --delete-excluded`, since plain `--delete` protects already-excluded paths from removal — needed so a mirror populated by an older version of this script actually gets cleaned up on its next sync instead of the newly-excluded directories lingering forever.

## 1.0.4

### Changed
- The HA config mirror moved from `/data/ha_config_ro` to `/data/home/ha_config_ro` (i.e. `~/ha_config_ro` for the `codex` user), so it shows up directly in the home-scoped file explorer that SSH/VS Code Remote-SSH sessions land in, instead of requiring a separate `/data/ha_config_ro` folder to be added to the workspace.
- `ha_config_ro/**` added to `backup_exclude`: it's a disposable cache regenerated every ~60s from `/homeassistant`, not source data, so including it in every Supervisor backup only wasted space and needlessly duplicated sensitive HA config across backup archives.

## 1.0.3

### Changed
- The `/homeassistant` → `/data/ha_config_ro` mirror added in 1.0.2 now uses `rsync -a --delete` instead of `cp -a`, so the ~60s periodic refresh only touches changed files instead of rewriting the whole tree every cycle, and excludes `.storage/` (HA's own internal auth tokens/state), the recorder database, `www/`, `tts/`, `media/`, and `backups/` — none of that is needed to read `configuration.yaml`/automations/scripts, and skipping it keeps the mirror smaller and faster on installs with a large `/config`.

## 1.0.2

### Fixed
- The `sudo` grant added in 1.0.1 for reading `/homeassistant` doesn't actually help from inside a Codex session: Codex's own exec sandbox sets `no_new_privileges`, which silently blocks the setuid `sudo` binary from escalating there (it works fine over plain SSH, which isn't inside that sandbox). `run.sh` now also mirrors `/homeassistant` to a plain `codex`-owned copy at `/data/ha_config_ro` at startup and every ~60s while running, so a read from that path needs no privilege escalation at all and works from Codex sessions too. `sudo` is left in place for interactive SSH use.

## 1.0.1

### Added
- Passwordless, unrestricted `sudo` for the `codex` user (`/etc/sudoers.d/codex`). The `homeassistant_config` mount is `0700 root:root` on the host side (some Supervisor versions expose it at `/homeassistant` rather than the previously-assumed `/homeassistant_config`) and can't be made readable via `chmod`/`setfacl` since it's a read-only bind mount, so `sudo` is the only practical way for the unprivileged `codex` user to read it. This grant is broader than just `/config` access — see README's "Home Assistant config access" section for the tradeoff.

### Fixed
- `apparmor.txt` referenced `/homeassistant_config/**` for the optional config mount; corrected to `/homeassistant/**` to match the actual mount point.

## 1.0.0

### Added
- README "Example use case" section describing pairing with [ha-mcp](https://github.com/homeassistant-ai/ha-mcp) to manage Home Assistant (automations, dashboards, templates) from a Codex mobile chat session.

## 0.7.1

### Fixed
- `apparmor.txt` had no `capability`/`network` rules, so the container failed to start at all (`chown: Operation not permitted` on every `/data/home` path). The profile now runs in `complain` mode (logs denials instead of enforcing them) with the missing capability/network rules added, until it can be verified clean on real hardware and enforcement re-enabled.
- `remote_control_alive` now wraps the `remote-control status` call in `timeout 10` so a hang can't stall the watch loop indefinitely.
- `codex_version` is now validated against a strict `X.Y.Z` pattern instead of any string, so a malformed value (e.g. a `v`-prefixed version) can't cause a reinstall loop on every restart.

### Removed
- `media/codex-remote.png`, a redundant ~1MB copy of the source image `icon.png` was generated from; unused otherwise.

## 0.7.0

### Added
- `icon.png` at the add-on root (Supervisor store/info page icon).
- `apparmor.txt`: a custom AppArmor profile (first pass, not yet verified against real hardware — disable via `apparmor: false` in `config.yaml` or delete the file if it causes unexpected denials).
- `codex_version` config option to override the pinned Codex CLI release without editing `run.sh`.
- Read-only access to Home Assistant's own `/config` (`map: homeassistant_config, read_only: true`). This is an install/update-time permission grant, not a runtime toggle — see README's "Home Assistant config access" section.
- `backup_exclude` for `home/.ssh_host_keys/**` (auto-regenerates; excluding it avoids storing private host keys in every Supervisor backup with no real backup value).

### Fixed
- Codex CLI version pin was only applied on first install; changing the pin (or now, `codex_version`) had no effect on an already-provisioned `/data`. The add-on now compares the installed binary's version against the pin on every startup and reinstalls on a mismatch.
- `sshd.log` grew unbounded across restarts; it is now truncated each time the SSH server is (re)started.
- Stale `app-server-control` state (from a previous container lifetime) could cause `remote-control start` to fail with "failed to read start time for pid-managed app server"; this state is now cleared on every startup.

### Changed
- Base image is now pinned to `ghcr.io/home-assistant/base:3.24-2026.08.0` instead of `:latest`, for reproducible builds (Supervisor's old `build.yaml`/`BUILD_FROM` mechanism is deprecated as of Supervisor 2026.04.0).
- The `pair`/`run` watch loops now use `codex remote-control status --json` to check daemon health (falling back to the previous `pgrep` process match if that subcommand isn't supported), and poll every 60s instead of every 300s.
- Corrected README wording that claimed "no inbound ports" — container port 2222 is always mapped, but nothing listens on it unless `ssh_authorized_keys` is set.

## 0.6.0

### Added
- This `CHANGELOG.md`, shown by Home Assistant Supervisor on the add-on's info page and in the update dialog.

## 0.5.8

### Removed
- Diagnostic-only debug logging added while troubleshooting SSH (authorized_keys fingerprint dump, path ownership dump, `sshd` `LogLevel DEBUG3`, `StrictModes no`) — no longer needed now that the root cause is fixed.

## 0.5.7

### Fixed
- SSH public-key login was rejected for the `codex` user because `adduser -D` leaves the account "locked" (shadow password prefixed with `!`), and `sshd` refuses login for locked accounts regardless of auth method. The account is now unlocked with `passwd -d` while password login stays disabled via `sshd_config`.

## 0.5.6

### Changed
- `sshd` now runs in the foreground (`-D`) and is backgrounded by the add-on itself, instead of relying on `sshd`'s own daemonizing fork to preserve log-file redirection.

## 0.5.4 – 0.5.5

### Fixed
- SSH auth log streaming produced no output because BusyBox `tail` doesn't support `-F` (only `-f`).

## 0.5.3

### Added
- Stream `sshd`'s own authentication log into the add-on log (this image has no syslog daemon), to make public-key auth failures diagnosable.

## 0.5.1 – 0.5.2

### Added
- Startup logging of the configured `ssh_authorized_keys` fingerprint and `/data` path ownership/permissions, to help verify SSH key setup.

## 0.5.0

### Added
- Optional SSH server (public-key only) on container port 2222 for interactive shell / VS Code Remote-SSH access, enabled by setting `ssh_authorized_keys`.

## 0.4.0

### Changed
- Consolidated Codex install to the standalone installer only, removing the npm-based install path. This closes a bug where npm's own copy could silently auto-update past the pinned `CODEX_PINNED_VERSION`.

## 0.3.0

### Fixed
- Version bump to force Supervisor to pick up the standalone-install fix (a repository refresh + version bump is required for Supervisor to fetch new commits).

## 0.2.0

### Added
- Initial Codex Direct Remote add-on: headless OpenAI Codex Remote Control host for Home Assistant OS, with `login` / `pair` / `run` / `stop` / `doctor` modes and optional `git_repo` project cloning.
