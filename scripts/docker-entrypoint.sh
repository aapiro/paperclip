#!/bin/sh
set -e

# Capture runtime UID/GID from environment variables, defaulting to 1000
PUID=${USER_UID:-1000}
PGID=${USER_GID:-1000}

# Adjust the node user's UID/GID if they differ from the runtime request
# and fix volume ownership only when a remap is needed
changed=0

if [ "$(id -u node)" -ne "$PUID" ]; then
    echo "Updating node UID to $PUID"
    usermod -o -u "$PUID" node
    changed=1
fi

if [ "$(id -g node)" -ne "$PGID" ]; then
    echo "Updating node GID to $PGID"
    groupmod -o -g "$PGID" node
    usermod -g "$PGID" node
    changed=1
fi

if [ "$changed" = "1" ]; then
    chown -R node:node /paperclip
fi

# Synthesize a minimal config.json from environment when running in container deploys
# (Dokploy, docker compose, etc.). The server itself reads env vars directly, but the
# CLI (e.g. `paperclipai auth bootstrap-ceo`) refuses to proceed without a config file.
CONFIG_PATH="${PAPERCLIP_CONFIG:-/paperclip/instances/default/config.json}"
if [ -n "$DATABASE_URL" ] && [ ! -f "$CONFIG_PATH" ]; then
    mkdir -p "$(dirname "$CONFIG_PATH")"
    PAPERCLIP_PUBLIC_URL_VAL="${PAPERCLIP_PUBLIC_URL:-http://localhost:3100}"
    cat > "$CONFIG_PATH" <<JSON
{
  "\$meta": {"version": 1, "updatedAt": "$(date -u +%Y-%m-%dT%H:%M:%SZ)", "source": "onboard"},
  "database": {
    "mode": "postgres",
    "connectionString": "$DATABASE_URL",
    "embeddedPostgresDataDir": "/paperclip/instances/default/db",
    "embeddedPostgresPort": 54329,
    "backup": {"enabled": false, "intervalMinutes": 60, "retentionDays": 7, "dir": "/paperclip/instances/default/data/backups"}
  },
  "logging": {"mode": "file", "logDir": "/paperclip/instances/default/logs"},
  "server": {
    "deploymentMode": "${PAPERCLIP_DEPLOYMENT_MODE:-authenticated}",
    "exposure": "${PAPERCLIP_DEPLOYMENT_EXPOSURE:-public}",
    "host": "0.0.0.0",
    "port": 3100,
    "allowedHostnames": ["${PAPERCLIP_HOST:-localhost}"],
    "serveUi": true
  },
  "auth": {"baseUrlMode": "explicit", "publicBaseUrl": "$PAPERCLIP_PUBLIC_URL_VAL", "disableSignUp": false},
  "telemetry": {"enabled": false}
}
JSON
    chown node:node "$CONFIG_PATH"
    chmod 600 "$CONFIG_PATH"
fi

exec gosu node "$@"
