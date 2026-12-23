#!/usr/bin/env bash
# lib.sh — helpers shared by the setup scripts. Source it; don't run it.
#
#   # shellcheck source=scripts/lib.sh
#   . "$DOTFILES_DIR/scripts/lib.sh"

# ── OS & Arch Detection ──────────────────────────────────────────────────────

is_macos() { [[ "$(uname -s)" == "Darwin" ]]; }
is_linux() { [[ "$(uname -s)" == "Linux" ]]; }

arch_name() {
    case "$(uname -m)" in
        arm64|aarch64) echo "arm64" ;;
        x86_64|amd64)  echo "amd64" ;;
        *)             uname -m ;;
    esac
}

# ── macOS Podman ─────────────────────────────────────────────────────────────
#
# Podman's macOS VM stack (gvproxy, vfkit, krunkit) needs binaries signed with
# hypervisor entitlements. Upstream only ships those signed inside its
# notarized .pkg, which installs to /opt/podman, so that is the one macOS tool
# installed outside $HOME. Apple Silicon only: upstream ships no Intel build.

PODMAN_PKG_BIN="/opt/podman/bin/podman"

podman_pkg_supported() { is_macos && [[ "$(arch_name)" == "arm64" ]]; }
podman_pkg_installed() { [[ -x "$PODMAN_PKG_BIN" ]]; }

# ── macOS login shell ────────────────────────────────────────────────────────
#
# The dotfiles configure bash only. macOS defaults to zsh, which never reads
# ~/.bashrc. $SHELL lags a chsh until the next login, so ask Directory Services.
macos_login_shell() {
    # Never fail: callers run under set -e, and an account without a local
    # record (directory login) must not abort setup.
    { dscl . -read "/Users/$(id -un)" UserShell 2>/dev/null || true; } | awk '{print $2}'
}

# ── Output ───────────────────────────────────────────────────────────────────

info()    { echo "  → $*"; }
success() { echo "  ✓ $*"; }
warn()    { echo "  ⚠ $*" >&2; }
section() { echo ""; echo "=== $* ==="; }

# ── File installation ────────────────────────────────────────────────────────

# Copy src to dest. If dest is a symlink, replace the link — never write through
# it, dest may point at the git work tree.
install_copy() {
    local src="$1" dest="$2" mode="${3:-755}"
    mkdir -p "$(dirname "$dest")"
    if [[ -L "$dest" ]]; then
        rm -f "$dest"
    fi
    install -m "$mode" "$src" "$dest"
}

# Cursor global instructions (this machine, all projects). Never into a checkout.
# ~/.cursor/plugins/local/dotfiles/rules/*.mdc — user-scoped plugin rules loader.
install_cursor_global_instructions() {
    local src="$1"
    local plugin="${HOME}/.cursor/plugins/local/dotfiles"
    local dest tmp
    [[ -f "$src" ]] || return 1
    mkdir -p "$plugin/.cursor-plugin" "$plugin/rules"
    rm -f "${HOME}/.cursor/rules/dotfiles.mdc" "${HOME}/.cursor/rules/RULE.md"

    tmp="$(mktemp "$plugin/.cursor-plugin/plugin.XXXXXX")"
    printf '%s\n' '{"name":"dotfiles","description":"Global AI agent instructions from dotfiles","version":"1.0.0"}' > "$tmp"
    chmod 644 "$tmp"
    mv -f "$tmp" "$plugin/.cursor-plugin/plugin.json"

    dest="$plugin/rules/instructions.mdc"
    tmp="$(mktemp "${dest}.XXXXXX")"
    {
        printf '%s\n' '---' \
            'description: Global AI agent instructions and guardrails from dotfiles' \
            'globs:' \
            'alwaysApply: true' \
            '---' \
            ''
        cat "$src"
    } > "$tmp"
    chmod 644 "$tmp"
    mv -f "$tmp" "$dest"
}

# ── Download guards ──────────────────────────────────────────────────────────
#
# Nothing here is a substitute for signature verification; these guards only
# ensure that a URL or archive we got from the network can't redirect a fetch or
# an extraction somewhere we didn't intend.

# A URL parsed out of a network response must sit under an expected prefix
# before we fetch it and mark it executable.
require_url_prefix() {
    local url="$1" prefix="$2"
    [[ -n "$url" && "$url" == "$prefix"* ]]
}

# Compute sha256 hex digest portably (sha256sum on Linux, shasum -a 256 on macOS).
sha256_file() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | cut -d' ' -f1
    else
        shasum -a 256 "$1" | cut -d' ' -f1
    fi
}

# Verify a file against an expected sha256. Worth doing wherever upstream
# publishes one; most vendors used here don't, so callers pass it when they can.
verify_sha256() {
    local file="$1" expected="$2" actual
    [[ -n "$expected" ]] || return 1
    actual="$(sha256_file "$file")" || return 1
    [[ "$actual" == "$expected" ]]
}

# Reject archives whose members are absolute, traverse upwards, or are links
# aimed outside the extraction directory.

# ── Upstream endpoints ───────────────────────────────────────────────────────

CURSOR_DOWNLOAD_API='https://www.cursor.com/api/download?platform=linux-x64&releaseTrack=latest'
CURSOR_URL_PREFIX='https://downloads.cursor.com/'

# Resolve the current Cursor AppImage URL. The API response decides what we
# fetch and mark executable, so refuse anything that isn't on Cursor's CDN.
cursor_latest_url() {
    local url
    url="$(curl -fsSL --connect-timeout 10 --max-time 20 "$CURSOR_DOWNLOAD_API" \
        | grep -o '"downloadUrl":"[^"]*"' | cut -d'"' -f4 || true)"
    require_url_prefix "$url" "$CURSOR_URL_PREFIX" || return 1
    printf '%s\n' "$url"
}


# Stop this user's processes whose command line contains one of the patterns.
# Used before replacing a managed binary. Skips this shell and its parent so
# `pkill -f` cannot match the updater's own argv. No match is not an error.
kill_running_apps() {
    local uid pattern pid
    uid="$(id -u)"
    for pattern in "$@"; do
        [[ -n "$pattern" ]] || continue
        while read -r pid; do
            [[ "$pid" == "$$" || "$pid" == "$PPID" ]] && continue
            kill "$pid" 2>/dev/null || true
        done < <(pgrep -u "$uid" -f -- "$pattern" || true)
    done
}

# Newest Grok Bot AppImage the user dropped in ~/Downloads (browser fetch from
# https://x.ai/bot / https://cursor.com/download/bot). There is no stable
# unauthenticated AppImage URL to anchor the way Cursor's API is anchored.
grok_bot_downloads_appimage() {
    local f newest="" glob_state
    glob_state="$(shopt -p nullglob)"
    shopt -s nullglob
    for f in "$HOME/Downloads"/Grok_Bot_*.AppImage "$HOME/Downloads"/grok-bot*.AppImage; do
        [[ -f "$f" ]] || continue
        if [[ -z "$newest" || "$f" -nt "$newest" ]]; then
            newest="$f"
        fi
    done
    eval "$glob_state"
    [[ -n "$newest" ]] || return 1
    printf '%s\n' "$newest"
}

# Copy that AppImage to ~/.local/bin when missing, or when UPDATE=1 and the
# Downloads file's sha256 differs. 0 = dest exists; 1 = nothing to install.
stage_grok_bot_appimage() {
    local dest="$HOME/.local/bin/grok-bot.AppImage"
    local stamp="$HOME/.local/share/dotfiles/grok-bot.sha256"
    local src="" tmp actual
    src="$(grok_bot_downloads_appimage 2>/dev/null || true)"
    mkdir -p "$(dirname "$dest")" "$(dirname "$stamp")"

    if [[ -x "$dest" && "${UPDATE:-0}" -eq 0 ]]; then
        return 0
    fi
    if [[ -n "$src" ]]; then
        actual="$(sha256_file "$src")" || return 1
        if [[ -x "$dest" && -f "$stamp" && "$(<"$stamp")" == "$actual" ]]; then
            return 0
        fi
        kill_running_apps "$dest"
        tmp="$(mktemp "${dest}.XXXXXX")"
        if ! cp -f "$src" "$tmp" || ! chmod +x "$tmp" || ! mv -f "$tmp" "$dest"; then
            rm -f "$tmp"
            return 1
        fi
        printf '%s\n' "$actual" > "$stamp"
        if command -v restorecon &>/dev/null; then
            restorecon "$dest" 2>/dev/null || true
        fi
        return 0
    fi
    [[ -x "$dest" ]]
}

# Kinoite has no libfuse.so.2. Grok Bot's integrator rewrites
# ~/.local/share/applications/grok-bot.desktop on launch so Exec is
# ~/.local/share/grok-bot/appimage with no arguments, and replaces that path
# with a symlink to the real AppImage. A wrapper or a copy at that path is
# overwritten on the next launch. The runtime reads APPIMAGE_EXTRACT_AND_RUN
# before it tries FUSE, and plasmashell is a systemd user service, so the
# variable has to live in the user manager environment.
install_appimage_extract_env() {
    local env_dir="$HOME/.config/environment.d"
    local dest tmp
    mkdir -p "$env_dir"
    dest="$env_dir/appimage.conf"
    tmp="$(mktemp "${dest}.XXXXXX")"
    if ! printf '%s\n' 'APPIMAGE_EXTRACT_AND_RUN=1' > "$tmp" \
        || ! chmod 644 "$tmp" \
        || ! mv -f "$tmp" "$dest"; then
        rm -f "$tmp"
        return 1
    fi
}

# Load nvm, select default/LTS Node, and require npm from nvm's prefix under $HOME.
load_nvm() {
    export NVM_DIR="${NVM_DIR:-$HOME/.nvm}"
    [[ -s "$NVM_DIR/nvm.sh" ]] || return 1
    # shellcheck source=/dev/null
    \. "$NVM_DIR/nvm.sh"
    nvm use default >/dev/null 2>&1 || nvm use --lts >/dev/null 2>&1 || return 1
    local npm_bin prefix
    npm_bin="$(type -p npm 2>/dev/null)" || return 1
    [[ "$npm_bin" == "$NVM_DIR"/* ]] || return 1
    prefix="$(npm prefix -g)" || return 1
    [[ "$prefix" == "$HOME"/* ]] || return 1
}

# ── Version checks ───────────────────────────────────────────────────────────

# True when the installed version matches a known latest version. An unknown
# latest (lookup failed) or a missing install never counts as current.
version_is_current() {
    local current="$1" latest="$2"
    [[ -n "$latest" && "$latest" != "unknown" ]] || return 1
    [[ -n "$current" && "$current" != "none" ]] || return 1
    [[ "$current" == "$latest" ]]
}

# ── Step timing & parallel jobs ──────────────────────────────────────────────
#
# LOG_PREFIX, when set by the caller, goes in front of timing lines.

_report_elapsed() {
    local name="$1" start="$2" rc="$3" end
    end="$(date +%s)"
    if [[ "$rc" -eq 0 ]]; then
        printf '%s⏱ %s: %ss\n' "${LOG_PREFIX-}" "$name" "$((end - start))"
    else
        printf '%s⏱ %s: %ss (exit %s)\n' "${LOG_PREFIX-}" "$name" "$((end - start))" "$rc"
    fi
}

# timed_step NAME CMD... — run CMD in a subshell and print its elapsed time,
# also when CMD fails or set -e stops it. Returns CMD's status. CMD runs in the
# same errexit context as the caller, so call it plainly to keep set -e.
timed_step() {
    local name="$1" start
    shift
    start="$(date +%s)"
    (
        # Globals, not locals: a set -e exit can unwind function scopes
        # before the trap runs. The subshell keeps them from leaking.
        _STEP_NAME="$name"
        _STEP_START="$start"
        trap '_report_elapsed "$_STEP_NAME" "$_STEP_START" "$?"' EXIT
        "$@"
    )
}

# prefix_lines PREFIX — copy stdin to stdout with PREFIX in front of every
# line, so parallel jobs stay readable in the journal.
prefix_lines() {
    local prefix="$1" line
    while IFS= read -r line || [[ -n "$line" ]]; do
        printf '%s%s\n' "$prefix" "$line"
    done
}

PARALLEL_PIDS=()
PARALLEL_NAMES=()

# spawn_step PREFIX CMD... — run CMD in the background, stdout and stderr
# merged and prefixed. Collect it with wait_steps. Steps spawned together must
# not write the same files or take the same package-manager lock.
spawn_step() {
    local prefix="$1"
    shift
    ( "$@" 2>&1 | prefix_lines "$prefix" ) &
    PARALLEL_PIDS+=("$!")
    PARALLEL_NAMES+=("$prefix")
}

# wait_steps — wait for every spawned step. Returns 1 if any failed.
wait_steps() {
    local i rc=0
    for i in "${!PARALLEL_PIDS[@]}"; do
        if ! wait "${PARALLEL_PIDS[$i]}"; then
            printf '%s⚠ step failed\n' "${PARALLEL_NAMES[$i]}" >&2
            rc=1
        fi
    done
    PARALLEL_PIDS=()
    PARALLEL_NAMES=()
    return "$rc"
}

# ── Run logs ─────────────────────────────────────────────────────────────────

# rotate_logs FILE [KEEP] — shift FILE to FILE.1, FILE.1 to FILE.2, and so on,
# keeping KEEP files in all (default 5: FILE and FILE.1 to FILE.4).
rotate_logs() {
    local file="$1" keep="${2:-5}" i
    rm -f "${file}.$((keep - 1))"
    for (( i = keep - 2; i >= 1; i-- )); do
        if [[ -f "${file}.${i}" ]]; then
            mv -f "${file}.${i}" "${file}.$((i + 1))"
        fi
    done
    if [[ -f "$file" ]]; then
        mv -f "$file" "${file}.1"
    fi
}

# stamp_lines — copy stdin to stdout with a local ISO 8601 timestamp in front
# of every line. Keeps reading if a write fails, so writers never block.
stamp_lines() {
    local line
    while IFS= read -r line || [[ -n "$line" ]]; do
        if [[ "${BASH_VERSINFO[0]:-0}" -ge 4 ]]; then
            printf '%(%Y-%m-%dT%H:%M:%S%z)T %s\n' -1 "$line" || true
        else
            printf '%s %s\n' "$(date '+%Y-%m-%dT%H:%M:%S%z')" "$line" || true
        fi
    done
}

# ── Insync ───────────────────────────────────────────────────────────────────

# Live on this boot? One check: a real executable on PATH. Layering is setup's
# only privileged step; after that, `rpm-ostree upgrade` (updown) owns versions.
insync_is_live() {
    type -p insync >/dev/null 2>&1
}

# True when base-image `firefox` is still present on this boot and already staged
# for removal in the next-boot deployment (`.deployments[0]`).
firefox_removal_staged() {
    command -v rpm-ostree >/dev/null 2>&1 || return 1
    rpm -q firefox >/dev/null 2>&1 || return 1
    command -v python3 >/dev/null 2>&1 || return 1
    rpm-ostree status --json 2>/dev/null | python3 -c '
import json, sys
try:
    d = json.load(sys.stdin).get("deployments", [])
    sys.exit(0 if d and "firefox" in d[0].get("requested-base-removals", []) else 1)
except Exception:
    sys.exit(1)
' 2>/dev/null
}

# Base-image Firefox RPM still present and not yet staged for removal?
base_firefox_is_present() {
    command -v rpm-ostree >/dev/null 2>&1 || return 1
    rpm -q firefox >/dev/null 2>&1 || return 1
    ! firefox_removal_staged
}

# ── Firewall ─────────────────────────────────────────────────────────────────

# True when an SSH service or socket-activated listener is active.
ssh_listener_active() {
    command -v systemctl >/dev/null 2>&1 || return 1
    systemctl is-active --quiet sshd 2>/dev/null || systemctl is-active --quiet sshd.socket 2>/dev/null
}

# True when firewalld is active on the wide-open FedoraWorkstation default zone,
# permits ssh in public while sshd is inactive, or lacks kdeconnect in public.
firewall_needs_hardening() {
    command -v firewall-cmd >/dev/null 2>&1 || return 1
    firewall-cmd --state >/dev/null 2>&1 || return 1
    local zone
    zone="$(firewall-cmd --get-default-zone 2>/dev/null || true)"
    [[ "$zone" == "FedoraWorkstation" ]] && return 0
    [[ "$zone" == "public" ]] || return 1
    if ! ssh_listener_active; then
        firewall-cmd --zone=public --query-service=ssh >/dev/null 2>&1 && return 0
        firewall-cmd --zone=public --query-service=ssh --permanent >/dev/null 2>&1 && return 0
    fi
    if firewall-cmd --info-service=kdeconnect >/dev/null 2>&1; then
        firewall-cmd --zone=public --query-service=kdeconnect >/dev/null 2>&1 || return 0
        firewall-cmd --zone=public --query-service=kdeconnect --permanent >/dev/null 2>&1 || return 0
    fi
    return 1
}

# Staged rpm-ostree changes do not take effect until reboot. Ask when stdin is
# a TTY; otherwise print the reminder (curl|bash / CI must not block on `read`).
prompt_reboot_for_ostree() {
    echo ""
    echo "rpm-ostree changes were staged and will take effect after reboot."
    if [[ ! -t 0 ]]; then
        echo "Reboot when ready."
        return 0
    fi
    local ans=""
    read -r -p "Reboot now? [y/N] " ans || true
    case "$ans" in
        y|Y|yes|YES)
            sudo systemctl reboot
            ;;
    esac
}

# ── Icon themes ──────────────────────────────────────────────────────────────

# The Insync installer used to copy its icons into directories that shadow the
# system icon themes: ~/.local/share/icons/{breeze,breeze-dark} holding only
# status icons and no index.theme, plus hicolor's size directories dumped into
# ~/.icons, where each name is read as a theme. A theme directory that ranks
# ahead of /usr/share/icons but has no index.theme makes every lookup against
# that theme fail — which is what leaves the Dolphin launcher icon blank.
# Insync's icons belong in hicolor alone; every theme already falls back to it.
# Move offenders aside rather than deleting, in case something else landed there.

# ── KDE ──────────────────────────────────────────────────────────────────────

# Invalidate and rebuild KDE system configuration cache.
rebuild_ksycoca() {
    if command -v kbuildsycoca6 &>/dev/null; then
        kbuildsycoca6 --noincremental >/dev/null 2>&1 || true
    fi
}

# Restart plasmashell if active under systemd. Best effort: absent on a headless run.
plasmashell_restart() {
    if command -v systemctl &>/dev/null && systemctl --user is-active plasma-plasmashell &>/dev/null; then
        systemctl --user restart plasma-plasmashell >/dev/null 2>&1 || true
    fi
}

# Plasma 6 ships qdbus under several names depending on the image.
qdbus_bin() {
    local b
    for b in qdbus-qt6 qdbus6 qdbus; do
        if command -v "$b" &>/dev/null; then
            printf '%s\n' "$b"
            return 0
        fi
    done
    return 1
}

# Ask KWin to re-read its configuration. Best effort: absent on a headless run.
kwin_reconfigure() {
    local q
    q="$(qdbus_bin)" || return 0
    "$q" org.kde.KWin /KWin org.kde.KWin.reconfigure >/dev/null 2>&1 || true
}

