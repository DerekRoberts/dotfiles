#!/usr/bin/env bash
# dt14-dropbox-backup.sh — mirror the Insync folder (~/Documents) to Dropbox
# using rclone. One-way sync: Dropbox holds a straight backup mirror of local
# files; deletions propagate on the next run.

set -euo pipefail

export PATH="$HOME/.local/bin:$PATH"

INSYNC_DIR="${INSYNC_DIR:-$HOME/Documents}"
RCLONE_REMOTE="${RCLONE_REMOTE:-dropbox}"
RCLONE_DEST="${RCLONE_DEST:-${RCLONE_REMOTE}:dt14-documents}"
LOG_DIR="${LOG_DIR:-$HOME/.local/share/dt14-backup}"
BACKUP_NOTIFY_TITLE="${BACKUP_NOTIFY_TITLE:-dt14 Dropbox backup}"
LOG_FILE="$LOG_DIR/dropbox.log"

mkdir -p "$LOG_DIR"

log() {
    printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$LOG_FILE"
}

notify() {
    notify-send "$BACKUP_NOTIFY_TITLE" "$1" 2>/dev/null || true
}

fail() {
    log "ERROR: $1"
    notify "Failed: $1"
    exit 1
}

exec 9>"$LOG_DIR/dropbox.lock"
flock -n 9 || {
    log "another Dropbox backup is running, exiting"
    exit 0
}

command -v rclone >/dev/null 2>&1 || fail "rclone not found in PATH"
[[ -d "$INSYNC_DIR" ]] || fail "Insync folder $INSYNC_DIR not found"
DEST_REMOTE="${RCLONE_DEST%%:*}"
grep -qx "${DEST_REMOTE}:" < <(rclone listremotes 2>/dev/null) \
    || fail "rclone remote '${DEST_REMOTE}' not configured (run: rclone config)"

log "starting rclone sync $INSYNC_DIR -> $RCLONE_DEST"
if ! rclone sync "$INSYNC_DIR" "$RCLONE_DEST" --exclude ".DS_Store" >> "$LOG_FILE" 2>&1; then
    fail "rclone sync failed (see $LOG_FILE)"
fi

log "done: Dropbox backup complete"
