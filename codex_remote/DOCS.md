# Modes

- `login`: `codex login --device-auth`
- `pair`: starts managed Remote Control and emits a short-lived manual pairing code
- `run`: normal always-on operation
- `stop`: stops managed Remote Control
- `doctor`: prints `codex doctor --json`

The image installs Codex via OpenAI's standalone installer at container startup, pinned by default to 0.177.4 in `run.sh`. The `codex_version` option overrides the default and triggers a reinstall when the installed version differs.

Optional SSH (public-key only, disabled unless `ssh_authorized_keys` is set) is available on container port 2222 for interactive shell / VS Code Remote-SSH access. See [README.md](../README.md).

## Scheduler

To enable the minute timer, install an executable script at
`/data/home/.config/codex-scheduler/minute-tick` and start the app in
`run` or `pair` mode. BusyBox cron runs the script once per minute as the
`codex` user. Keep job definitions under `/data/home` so they survive app
rebuilds. Removing execute permission disables subsequent ticks. Cron skips
an invocation if the preceding one is still running.

Recovery:
If the daemon becomes stale/unmanaged, restart the Home Assistant app/container first.
That kills orphan processes while preserving `/data`. Then use `mode: run` again.
