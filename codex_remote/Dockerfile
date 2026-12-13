# Pin the multi-architecture image index and update it alongside the tag.
FROM ghcr.io/home-assistant/base:3.24-2026.11.1@sha256:5021aac8a4b7f2a1397e23a9749dfe9f736463ffa471df6b200216c68d530fe6

ARG BUILD_VERSION
ARG BUILD_ARCH

# nodejs/npm (Alpine 3.24 ships Node.js 22+) so stdio MCP servers distributed via npm
# (e.g. `npx -y zigbee2mqtt-mcp`) can run; npx ships as part of the npm package.
RUN apk add --no-cache bash ca-certificates curl git jq ripgrep fd procps su-exec openssh gcompat sudo rsync nodejs npm websocat
# adduser -D leaves the shadow password "!"-locked, which sshd's platform_locked_account()
# check rejects for ALL auth methods (including pubkey), not just password; delete the
# password hash instead so the account is unlocked while password login stays disabled
# via sshd_config (PasswordAuthentication no / KbdInteractiveAuthentication no).
RUN adduser -D -u 1000 -h /data/home -s /bin/bash codex && passwd -d codex
# HA's homeassistant_config bind mount is always 0700 root:root (host-side, can't be
# relaxed via chmod/setfacl on a read-only mount), so reading it as the unprivileged
# codex user requires root escalation; scoped to just this user, no password prompt
# possible in a headless container anyway.
RUN echo 'codex ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/codex && chmod 0440 /etc/sudoers.d/codex

# Route npm's cache into the persistent /data/home volume (not the ephemeral rootfs) so
# packages fetched by `npx` survive add-on restarts/updates instead of re-downloading every
# boot. Set at the ENV level (not via `npm config set`) since /data/home doesn't exist yet
# at build time - it's created by run.sh at container startup.
ENV NPM_CONFIG_CACHE=/data/home/.npm

# Build-time smoke test: fail the build early if node/npm/npx aren't usable by the
# unprivileged codex user (the same way run.sh invokes them via su-exec).
RUN su-exec codex node --version \
    && su-exec codex npm --version \
    && su-exec codex npx --version

COPY run.sh /run.sh
COPY --chmod=0644 remote-status.cjs /remote-status.cjs
RUN chmod 0755 /run.sh

# BusyBox selects the job user from the crontab filename. Keep the spool in
# the image so only the unprivileged minute-tick command lives on the volume.
COPY scheduler/codex /etc/codex-crontabs/codex
COPY scheduler/run /etc/services.d/codex-scheduler/run
RUN chmod 0600 /etc/codex-crontabs/codex \
    && chmod 0755 /etc/services.d/codex-scheduler/run

LABEL io.hass.version="${BUILD_VERSION}" io.hass.type="app" io.hass.arch="${BUILD_ARCH}"
CMD ["/run.sh"]
