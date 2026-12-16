#!/bin/bash
# Verify sushe deployment
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(dirname "$SCRIPT_DIR")"

# shellcheck source=/dev/null
source "$REPO_DIR/.env"

SERVICE_USER="${REMOTE_USER:-sushe}"
REMOTE_APP_DIR="/home/$SERVICE_USER/sushe"
REMOTE_YTDLP_PATH="$REMOTE_APP_DIR/bin/yt-dlp"
REMOTE_ENV_PATH="$REMOTE_APP_DIR/.env"
SSH_USER="$(ssh "$SSH_HOST" 'id -un')"

run_remote() {
    local remote_command
    printf -v remote_command '%q ' "$@"
    # shellcheck disable=SC2029 # printf %q has quoted each remote argument.
    ssh "$SSH_HOST" "$remote_command"
}

run_remote_as_service_owner() {
    if [[ "$SSH_USER" == "$SERVICE_USER" ]]; then
        run_remote "$@"
    else
        run_remote sudo "$@"
    fi
}

# The CGroup section prints command lines, and telegram-bot-api has its API
# secrets there.
show_status() {
    run_remote systemctl status "$1" --no-pager --lines=0 | sed '/CGroup:/,$d'
}

echo "=== Telegram Bot API Server ==="
show_status telegram-bot-api

echo ""
echo "=== Sushe Bot ==="
show_status sushe

echo ""
echo "=== Recent Sushe logs ==="
if [[ "$SSH_USER" == "$SERVICE_USER" ]]; then
    ssh "$SSH_HOST" "sudo sushe-logs -n 20 --no-pager"
else
    ssh "$SSH_HOST" "sudo journalctl -u sushe -n 20 --no-pager"
fi

echo ""
echo "=== Sushe yt-dlp runtime ==="
REMOTE_CONFIG="$(run_remote_as_service_owner grep -Fx \
    "SUSHE_YTDLP=$REMOTE_YTDLP_PATH" "$REMOTE_ENV_PATH")"
STARTED_AT="$(run_remote systemctl show sushe -p ExecMainStartTimestamp --value)"
if [[ "$SSH_USER" == "$SERVICE_USER" ]]; then
    LIVE_CONFIG="$(run_remote sudo sushe-logs --since "$STARTED_AT" \
        --grep 'yt-dlp executable configured' -n 1 --no-pager \
        | grep -F "path=$REMOTE_YTDLP_PATH")"
else
    LIVE_CONFIG="$(run_remote sudo journalctl -u sushe --since "$STARTED_AT" \
        --grep 'yt-dlp executable configured' -n 1 --no-pager \
        | grep -F "path=$REMOTE_YTDLP_PATH")"
fi

YTDLP_VERSION="$(run_remote_as_service_owner "$REMOTE_YTDLP_PATH" --version)"
echo "Remote config: $REMOTE_CONFIG"
echo "Live application: $LIVE_CONFIG"
echo "Version: $YTDLP_VERSION"
echo "Last nightly update:"
run_remote_as_service_owner tail -n 3 "$REMOTE_APP_DIR/yt-dlp-update.log" \
    || echo "WARNING: no nightly update log; is the crontab entry installed?" >&2
