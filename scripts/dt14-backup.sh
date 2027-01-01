#!/usr/bin/env bash
# dt14-backup.sh — back up the Insync folder (~/Documents) to an encrypted
# restic repo on removable media (SD card in the dock or a rotating flash drive).
#
# Runs on a daily systemd user timer (--all-media), or by hand:
#   dt14-backup --all-media      # every DT14-BACKUP-* device present
#   dt14-backup /dev/sda1        # one specific partition

set -euo pipefail

export PATH="$HOME/.local/bin:$PATH"

INSYNC_DIR="${INSYNC_DIR:-$HOME/Documents}"
RESTIC_PASSWORD_FILE="${RESTIC_PASSWORD_FILE:-$HOME/.config/restic/password}"
LOG_DIR="${LOG_DIR:-$HOME/.local/share/dt14-backup}"
LOG_FILE="$LOG_DIR/backup.log"
BACKUP_LABEL_PREFIX="${BACKUP_LABEL_PREFIX:-DT14-BACKUP}"
MARKER_FILE="${BACKUP_MARKER_FILE:-.dt14-backup-target}"
BACKUP_NOTIFY_TITLE="${BACKUP_NOTIFY_TITLE:-dt14 media backup}"
READ_DATA_SUBSET="${READ_DATA_SUBSET:-5%}"
KEEP_WEEKLY="${KEEP_WEEKLY:-8}"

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

backup_device() {
    local dev="$1" label mount_point repo

    [[ -b "$dev" ]] || { log "ERROR: $dev is not a block device"; return 1; }

    label="$(lsblk -no LABEL "$dev" 2>/dev/null || true)"
    if [[ ! "$label" =~ ^"${BACKUP_LABEL_PREFIX}"($|-) ]]; then
        log "ERROR: $dev label '$label' does not match ${BACKUP_LABEL_PREFIX}*"
        return 1
    fi

    mount_point="$(findmnt -n -o TARGET -S "$dev" 2>/dev/null | head -n1 || true)"
    if [[ -z "$mount_point" ]]; then
        log "mounting $dev ($label) via udisksctl"
        udisksctl mount -b "$dev" --no-user-interaction >> "$LOG_FILE" 2>&1 \
            || { log "ERROR: failed to mount $dev ($label)"; notify "backup to $label failed: mount error"; return 1; }
        mount_point="$(findmnt -n -o TARGET -S "$dev" 2>/dev/null | head -n1 || true)"
    fi

    if [[ -z "$mount_point" || ! -d "$mount_point" ]]; then
        log "ERROR: could not determine mount point for $dev ($label)"
        notify "backup to $label failed: no mount point"
        return 1
    fi

    if [[ ! -f "$mount_point/$MARKER_FILE" ]]; then
        log "ERROR: $mount_point missing $MARKER_FILE — refusing to write"
        notify "backup to $label skipped: missing $MARKER_FILE"
        return 1
    fi

    repo="$mount_point/restic-repo"
    if [[ ! -f "$repo/config" ]]; then
        log "initializing restic repo at $repo"
        restic -r "$repo" --password-file "$RESTIC_PASSWORD_FILE" init >> "$LOG_FILE" 2>&1 \
            || { log "ERROR: restic init failed on $label"; notify "backup to $label failed: restic init"; return 1; }
    fi

    log "backing up $INSYNC_DIR -> $repo ($label)"
    restic -r "$repo" --password-file "$RESTIC_PASSWORD_FILE" backup "$INSYNC_DIR" >> "$LOG_FILE" 2>&1 \
        || { log "ERROR: restic backup failed on $label"; notify "backup to $label failed: restic backup"; return 1; }

    log "pruning snapshots on $label (keep-weekly=$KEEP_WEEKLY)"
    restic -r "$repo" --password-file "$RESTIC_PASSWORD_FILE" forget \
        --keep-weekly "$KEEP_WEEKLY" --prune >> "$LOG_FILE" 2>&1 \
        || { log "ERROR: restic forget/prune failed on $label"; notify "backup to $label failed: restic prune"; return 1; }

    log "verifying $READ_DATA_SUBSET of stored data on $label"
    restic -r "$repo" --password-file "$RESTIC_PASSWORD_FILE" check \
        --read-data-subset="$READ_DATA_SUBSET" >> "$LOG_FILE" 2>&1 \
        || { log "ERROR: restic check failed on $label — media may be degrading, replace it"; notify "backup to $label failed: restic check — media may be degrading"; return 1; }

    log "done: backup to $label complete and verified"
    notify "backup to $label complete and verified"
    return 0
}

exec 9>"$LOG_DIR/media.lock"
flock -n 9 || {
    log "another media backup is running, exiting"
    exit 0
}

command -v restic >/dev/null 2>&1 || fail "restic not found in PATH"
[[ -d "$INSYNC_DIR" ]] || fail "Insync folder $INSYNC_DIR not found"
[[ -r "$RESTIC_PASSWORD_FILE" ]] || fail "restic password file $RESTIC_PASSWORD_FILE not found (create with chmod 600)"

case "${1:-}" in
    --all-media)
        log "all-media run"
        lsblk_out="$(lsblk -rno PATH,LABEL 2>/dev/null)" || fail "lsblk failed while scanning backup media"
        mapfile -t devices < <(awk -v pfx="$BACKUP_LABEL_PREFIX" 'index($2, pfx) == 1 && (length($2) == length(pfx) || substr($2, length(pfx)+1, 1) == "-") {print $1}' <<< "$lsblk_out")
        if [[ "${#devices[@]}" -eq 0 ]]; then
            log "no ${BACKUP_LABEL_PREFIX}* media found, nothing to do"
            exit 0
        fi
        failed=0
        for dev in "${devices[@]}"; do
            backup_device "$dev" || failed=1
        done
        exit "$failed"
        ;;
    /dev/*)
        backup_device "$1"
        ;;
    *)
        fail "usage: $0 --all-media | /dev/<partition>"
        ;;
esac
