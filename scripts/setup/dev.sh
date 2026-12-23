#!/usr/bin/env bash
# dev.sh — Developer toolchains, wiring, AI assistant environments & repositories
#
# Usage:
#   scripts/setup/dev.sh
#   scripts/setup/dev.sh --help

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOTFILES_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

# ── Helpers ──────────────────────────────────────────────────────────────────

# shellcheck source=scripts/lib.sh
. "$DOTFILES_DIR/scripts/lib.sh"

# ── Git Configuration & Hooks ────────────────────────────────────────────────

wire_git() {
    section "Git Configuration & Hooks"

    info "Configuring Git global settings..."
    local installed_gitconfig="${DOTFILES_USER_CONFIG:-$HOME/.config/dotfiles}/gitconfig"
    if [[ -f "$DOTFILES_DIR/config/gitconfig" ]]; then
        install_copy "$DOTFILES_DIR/config/gitconfig" "$installed_gitconfig" 644
        command git config --global include.path "$installed_gitconfig"
        success "Git include path set → $installed_gitconfig"
    fi

    if [[ -f "$DOTFILES_DIR/scripts/git-setup.sh" ]]; then
        bash "$DOTFILES_DIR/scripts/git-setup.sh"
    fi

    local HOOKS_SRC_DIR="$DOTFILES_DIR/config/hooks"
    local HOOKS_DEST_DIR="$HOME/.githooks"
    if [[ -d "$HOOKS_SRC_DIR" ]]; then
        info "Installing global git hooks..."
        if [[ -L "$HOOKS_DEST_DIR" ]]; then
            rm -f "$HOOKS_DEST_DIR"
        fi
        mkdir -p "$HOOKS_DEST_DIR"
        for hook_file in "$HOOKS_SRC_DIR"/*; do
            [[ -f "$hook_file" ]] || continue
            local hook_name; hook_name="$(basename "$hook_file")"
            install_copy "$hook_file" "$HOOKS_DEST_DIR/$hook_name"
        done
        success "Global git hooks installed → $HOOKS_DEST_DIR"
    fi
}

configure_dropbox_rclone() {
    local rclone_bin="$HOME/.local/bin/rclone"
    local reply=""
    [[ -x "$rclone_bin" ]] || return 0
    grep -qx "dropbox:" < <("$rclone_bin" listremotes 2>/dev/null) && return 0

    if [[ -t 0 && -t 1 && -z "${CI:-}" ]]; then
        read -r -p "Authorize rclone 'dropbox' remote now? [y/N] " reply
        if [[ "$reply" =~ ^[Yy]$ ]]; then
            "$rclone_bin" config create dropbox dropbox \
                || warn "Dropbox authorization skipped or failed (run: rclone config create dropbox dropbox)"
        else
            info "Skipped Dropbox authorization (run: rclone config create dropbox dropbox)"
        fi
    else
        warn "rclone 'dropbox' remote not configured (run: rclone config create dropbox dropbox)"
    fi
}

configure_restic_backup() {
    local restic_bin="$HOME/.local/bin/restic"
    local pw_dir="$HOME/.config/restic"
    local pw_file="$pw_dir/password"
    local reply="" pw1="" pw2=""

    [[ -x "$restic_bin" ]] || return 0

    if [[ ! -f "$pw_file" ]]; then
        if [[ -t 0 && -t 1 && -z "${CI:-}" ]]; then
            read -r -p "Create restic backup passphrase at $pw_file now? [y/N] " reply
            if [[ "$reply" =~ ^[Yy]$ ]]; then
                read -r -s -p "Enter restic passphrase: " pw1; echo
                read -r -s -p "Confirm restic passphrase: " pw2; echo
                if [[ -z "$pw1" ]]; then
                    warn "Empty passphrase — skipped (create $pw_file with chmod 600)"
                elif [[ "$pw1" != "$pw2" ]]; then
                    warn "Passphrases did not match — skipped (create $pw_file with chmod 600)"
                else
                    mkdir -p "$pw_dir"
                    chmod 700 "$pw_dir"
                    install -m 600 /dev/null "$pw_file"
                    printf '%s\n' "$pw1" > "$pw_file"
                    success "Created $pw_file (chmod 600) — save a copy in your password manager"
                fi
                unset pw1 pw2
            else
                info "Skipped restic passphrase (create $pw_file with chmod 600)"
            fi
        else
            warn "restic password file not configured (create $pw_file with chmod 600)"
        fi
    fi

    if [[ -t 0 && -t 1 && -z "${CI:-}" ]] && command -v lsblk &>/dev/null; then
        local lsblk_out dev label mount_point
        lsblk_out="$(lsblk -rno PATH,LABEL 2>/dev/null || true)"
        while IFS=' ' read -r -u 3 dev label; do
            [[ -n "$dev" && "$label" =~ ^DT14-BACKUP($|-) ]] || continue
            mount_point="$(findmnt -n -o TARGET -S "$dev" 2>/dev/null | head -n1 || true)"
            if [[ -z "$mount_point" ]] && command -v udisksctl &>/dev/null; then
                udisksctl mount -b "$dev" --no-user-interaction >/dev/null 2>&1 || true
                mount_point="$(findmnt -n -o TARGET -S "$dev" 2>/dev/null | head -n1 || true)"
            fi
            [[ -n "$mount_point" && -d "$mount_point" && ! -f "$mount_point/.dt14-backup-target" ]] || continue
            read -r -p "Mark $label ($mount_point) as a dt14 backup target? [y/N] " reply
            if [[ "$reply" =~ ^[Yy]$ ]]; then
                touch "$mount_point/.dt14-backup-target"
                success "Created $mount_point/.dt14-backup-target"
            fi
        done 3<<< "$lsblk_out"
    fi
}

# ── Update Helpers & Cleanup ─────────────────────────────────────────────────

install_update_helpers() {
    section "Developer Utilities & Maintenance Helpers"

    if is_linux && [[ -f "$DOTFILES_DIR/scripts/update-antigravity.sh" ]]; then
        install_copy "$DOTFILES_DIR/scripts/update-antigravity.sh" "$HOME/.local/bin/update-antigravity"
        success "Installed update-antigravity → $HOME/.local/bin/update-antigravity"
    fi

    if [[ -f "$DOTFILES_DIR/scripts/pr-ready-check.sh" ]]; then
        install_copy "$DOTFILES_DIR/scripts/pr-ready-check.sh" "$HOME/.local/bin/pr-ready-check"
        success "Installed pr-ready-check → $HOME/.local/bin/pr-ready-check"
    fi

    if is_linux && [[ -f "$DOTFILES_DIR/scripts/dt14-dropbox-backup.sh" ]]; then
        install_copy "$DOTFILES_DIR/scripts/dt14-dropbox-backup.sh" "$HOME/.local/bin/dt14-dropbox-backup"
        success "Installed dt14-dropbox-backup → $HOME/.local/bin/dt14-dropbox-backup"
    fi

    if is_linux && [[ -f "$DOTFILES_DIR/scripts/dt14-backup.sh" ]]; then
        install_copy "$DOTFILES_DIR/scripts/dt14-backup.sh" "$HOME/.local/bin/dt14-backup"
        success "Installed dt14-backup → $HOME/.local/bin/dt14-backup"
    fi

    if [[ -L "$HOME/.copilot.md" ]]; then
        rm -f "$HOME/.copilot.md"
        info "Removed legacy ~/.copilot.md"
    fi
}

# ── AI Assistant Wiring (Antigravity, Cursor, Ponytail & MCP) ─────────────────

install_ai() {
    bash "$DOTFILES_DIR/scripts/setup/ai.sh"
}

# ── Native Standalone Tools & Toolchains ─────────────────────────────────────
#
# EXPECTED_SHA256, if set by a caller, is checked by fetch_tarball_bins before
# extraction. Only oc and helm use it: GitHub releases here publish no checksums.

# curl flags for tag lookups and binary downloads (timeouts keep updown from hanging)
GH_CURL_META=(--fail --silent --show-error --location --connect-timeout 10 --max-time 20 --retry 2)
GH_CURL_FILE=(--fail --silent --show-error --location --connect-timeout 10 --max-time 120 --retry 2)

asset_name_from_pattern() {
    local pattern="$1" tag="$2"
    local ver="${tag#v}"
    local asset="${pattern//\{tag\}/$tag}"
    printf '%s\n' "${asset//\{ver\}/$ver}"
}

is_archive_asset() {
    [[ "$1" =~ \.(tar\.gz|tgz|zip|bz2)$ ]]
}

# Final URL after /releases/latest redirect, e.g. .../releases/tag/v2.98.0
tag_from_release_url() {
    local url="$1"
    local tag="${url##*/tag/}"
    tag="${tag%%[?#]*}"
    tag="${tag//$'\r'/}"
    printf '%s\n' "$tag"
}

gh_latest_tag() {
    local repo="$1" url tag
    url="$(curl "${GH_CURL_META[@]}" -I -o /dev/null -w '%{url_effective}' \
        "https://github.com/${repo}/releases/latest")" || return 1
    tag="$(tag_from_release_url "$url")"
    [[ -n "$tag" && "$tag" != "$url" ]] || return 1
    printf '%s\n' "$tag"
}

install_bins_from_dir() {
    local src_dir="$1"
    shift
    local b found
    for b in "$@"; do
        found="$(find "$src_dir" -type f -name "$b" -print -quit)"
        if [[ -z "$found" ]]; then
            warn "Binary '$b' not found in archive"
            return 1
        fi
        chmod +x "$found"
        mv -f "$found" "$BIN_DIR/$b"
        if command -v restorecon &>/dev/null; then
            restorecon "$BIN_DIR/$b" 2>/dev/null || true
        fi
    done
}

bins_ready() {
    local b
    for b in "$@"; do
        [[ -x "$BIN_DIR/$b" ]] || return 1
    done
    return 0
}

fetch_gh_release() {
    local name="$1"
    local repo="$2"
    local asset_pattern="$3"
    local bin_names="${4:-$name}"
    local stamp_file="$HOME/.local/share/dotfiles/${name}.tag"
    local update="${UPDATE:-0}"
    local -a bins
    read -ra bins <<< "$bin_names"

    BIN_DIR="${BIN_DIR:-$HOME/.local/bin}"
    mkdir -p "$BIN_DIR"

    if bins_ready "${bins[@]}" && [[ -f "$stamp_file" && "$update" -eq 0 ]]; then
        return 0
    fi

    local tag
    if ! tag="$(gh_latest_tag "$repo")"; then
        warn "Could not resolve latest release tag for $repo"
        return 1
    fi

    if bins_ready "${bins[@]}" && [[ -f "$stamp_file" && "$(cat "$stamp_file")" == "$tag" ]]; then
        success "$name is up to date ($tag)"
        return 0
    fi

    info "Downloading $name ($tag)..."
    local asset_name url rc=0
    asset_name="$(asset_name_from_pattern "$asset_pattern" "$tag")"
    url="https://github.com/$repo/releases/download/${tag}/${asset_name}"

    if is_archive_asset "$asset_name"; then
        fetch_tarball_bins "$url" "${bins[@]}" || rc=1
    else
        fetch_raw_bin "$url" "$name" || rc=1
    fi

    if [[ "$rc" -eq 0 ]]; then
        mkdir -p "$(dirname "$stamp_file")"
        echo "$tag" > "$stamp_file"
        success "$name installed ($tag)"
    fi
    return "$rc"
}

# Download a tarball to disk, refuse it if its members could escape the
# extraction directory, then install the named binaries out of it.
fetch_tarball_bins() {
    local url="$1"; shift
    local tmp_dir tmp_file rc=0
    tmp_dir="$(mktemp -d "${BIN_DIR}/.tmpdir.XXXXXX")"
    if [[ "$url" == *.zip ]]; then
        tmp_file="$tmp_dir/asset.zip"
    elif [[ "$url" == *.bz2 ]]; then
        tmp_file="$tmp_dir/asset.bz2"
    else
        tmp_file="$tmp_dir/asset.tar.gz"
    fi

    if ! curl "${GH_CURL_FILE[@]}" "$url" -o "$tmp_file"; then
        warn "Failed to download $url"
        rc=1
    elif [[ -n "${EXPECTED_SHA256:-}" ]] && ! verify_sha256 "$tmp_file" "$EXPECTED_SHA256"; then
        warn "Checksum mismatch for $url — refusing to install"
        rc=1
    elif [[ "$url" == *.zip ]] && ! unzip -q -o "$tmp_file" -d "$tmp_dir"; then
        warn "Failed to extract $url"
        rc=1
    elif [[ "$url" == *.bz2 ]] && ! bzip2 -dc "$tmp_file" > "$tmp_dir/$1"; then
        warn "Failed to extract $url"
        rc=1
    elif [[ "$url" != *.zip && "$url" != *.bz2 ]] && ! tar -xzf "$tmp_file" -C "$tmp_dir" --no-same-owner; then
        warn "Failed to extract $url"
        rc=1
    elif ! install_bins_from_dir "$tmp_dir" "$@"; then
        rc=1
    fi

    rm -rf "$tmp_dir"
    return "$rc"
}

# Download a bare binary to a temp file and swap it into place, so an
# interrupted download can't leave a truncated executable on PATH.
fetch_raw_bin() {
    local url="$1" name="$2"
    local tmp_dir rc=0
    tmp_dir="$(mktemp -d "${BIN_DIR}/.tmpdir.XXXXXX")"

    if ! curl "${GH_CURL_FILE[@]}" "$url" -o "$tmp_dir/$name"; then
        warn "Failed to download $url"
        rc=1
    else
        chmod +x "$tmp_dir/$name"
        mv -f "$tmp_dir/$name" "$BIN_DIR/$name"
        if command -v restorecon &>/dev/null; then
            restorecon "$BIN_DIR/$name" 2>/dev/null || true
        fi
    fi

    rm -rf "$tmp_dir"
    return "$rc"
}

# oc ships from Red Hat's mirror rather than a GitHub release, so it tracks the
# version in release.txt instead of a tag.
OC_MIRROR="https://mirror.openshift.com/pub/openshift-v4/clients/ocp"

install_oc() {
    local asset="openshift-client-linux.tar.gz"
    if is_macos; then
        asset="openshift-client-mac.tar.gz"
        if [[ "$(arch_name)" == "arm64" ]]; then
            asset="openshift-client-mac-arm64.tar.gz"
        fi
    fi
    local target="${OC_VERSION:-latest}"
    if [[ "$target" == "latest" ]]; then
        # Fetch into a variable rather than piping: an awk that exits on the
        # first match closes the pipe early and trips curl under pipefail.
        local release_txt
        release_txt="$(curl "${GH_CURL_META[@]}" "$OC_MIRROR/latest/release.txt")" || release_txt=""
        # release.txt indents the field: "  Version:  4.22.10"
        target="$(awk '/^[[:space:]]*Version:/ {print $2; exit}' <<< "$release_txt")"
    fi
    if [[ -z "$target" ]]; then
        warn "Could not resolve latest oc version"
        return 1
    fi

    local current
    current="$("$BIN_DIR/oc" version --client 2>/dev/null | awk '/Client Version:/ {print $3; exit}' || true)"
    if [[ "${UPDATE:-0}" -eq 0 && "$current" == "$target" ]]; then
        success "oc is up to date ($current)"
        return 0
    fi

    # Red Hat publishes per-release checksums.
    local sums EXPECTED_SHA256
    sums="$(curl "${GH_CURL_META[@]}" "$OC_MIRROR/${target}/sha256sum.txt")" || sums=""
    EXPECTED_SHA256="$(awk -v a="$asset" '$2 == a {print $1; exit}' <<< "$sums")"
    if [[ -z "$EXPECTED_SHA256" ]]; then
        warn "No published checksum for oc $asset ($target) — refusing to install"
        return 1
    fi

    info "Downloading oc ($target)..."
    fetch_tarball_bins "$OC_MIRROR/${target}/${asset}" oc || return 1
    success "oc installed ($target, checksum verified)"
}

# helm ships from get.helm.sh; the tag comes from GitHub's latest release and
# each tarball has a published .sha256sum next to it.
HELM_MIRROR="https://get.helm.sh"

install_helm() {
    local target="${HELM_VERSION:-latest}"
    if [[ "$target" == "latest" ]]; then
        target="$(gh_latest_tag "helm/helm")" || target=""
    fi
    if [[ -z "$target" ]]; then
        warn "Could not resolve latest helm version"
        return 1
    fi

    local current
    current="$("$BIN_DIR/helm" version --template '{{.Version}}' 2>/dev/null || true)"
    if [[ "${UPDATE:-0}" -eq 0 && "$current" == "$target" ]]; then
        success "helm is up to date ($current)"
        return 0
    fi

    local platform="linux-amd64"
    if is_macos; then
        platform="darwin-$(arch_name)"
    fi
    local asset="helm-${target}-${platform}.tar.gz"
    local sums EXPECTED_SHA256
    sums="$(curl "${GH_CURL_META[@]}" "$HELM_MIRROR/${asset}.sha256sum")" || sums=""
    EXPECTED_SHA256="$(awk -v a="$asset" '$2 == a {print $1; exit}' <<< "$sums")"
    if [[ -z "$EXPECTED_SHA256" ]]; then
        warn "No published checksum for helm $asset — refusing to install"
        return 1
    fi

    info "Downloading helm ($target)..."
    fetch_tarball_bins "$HELM_MIRROR/${asset}" helm || return 1
    success "helm installed ($target, checksum verified)"
}

# Run "$@" the way the old `fetch_gh_release ... || failed=1` lines did (a
# failure returns 1 rather than tripping set -e mid-function).
_tool_or_fail() {
    "$@" || return 1
}

# tool_job NAME CMD... — background job with "[NAME] " on every line and
# its elapsed time. Collected by wait_steps in install_cli_tools.
tool_job() {
    local name="$1"
    shift
    spawn_step "[$name] " timed_step "$name" _tool_or_fail "$@"
}

install_cli_tools() {
    info "Installing standalone binaries..."
    BIN_DIR="${BIN_DIR:-$HOME/.local/bin}"
    mkdir -p "$BIN_DIR"
    if [[ ":$PATH:" != *":${BIN_DIR}:"* ]]; then
        export PATH="${BIN_DIR}:${PATH}"
    fi

    # One background job per tool: each looks up its own release and writes
    # only its own binaries, stamp and mktemp dir, so they can run at once.
    local arch failed=0
    arch="$(arch_name)"
    if is_macos; then
        local uv_arch="aarch64" sc_arch="aarch64" gl_arch="arm64"
        if [[ "$arch" != "arm64" ]]; then
            uv_arch="x86_64"
            sc_arch="x86_64"
            gl_arch="x64"
        fi
        tool_job jq             fetch_gh_release "jq"             "jqlang/jq"           "jq-macos-${arch}"
        tool_job gh             fetch_gh_release "gh"             "cli/cli"             "gh_{ver}_macOS_${arch}.zip"
        tool_job gitleaks       fetch_gh_release "gitleaks"       "gitleaks/gitleaks"   "gitleaks_{ver}_darwin_${gl_arch}.tar.gz"
        tool_job docker-compose fetch_gh_release "docker-compose" "docker/compose"      "docker-compose-darwin-${uv_arch}"
        tool_job shellcheck     fetch_gh_release "shellcheck"     "koalaman/shellcheck" "shellcheck-{tag}.darwin.${sc_arch}.tar.gz"
        tool_job actionlint     fetch_gh_release "actionlint"     "rhysd/actionlint"    "actionlint_{ver}_darwin_${arch}.tar.gz"
        tool_job uv             fetch_gh_release "uv"             "astral-sh/uv"        "uv-${uv_arch}-apple-darwin.tar.gz" "uv uvx"
    else
        tool_job jq             fetch_gh_release "jq"             "jqlang/jq"           "jq-linux-amd64"
        tool_job gh             fetch_gh_release "gh"             "cli/cli"             "gh_{ver}_linux_amd64.tar.gz"
        tool_job gitleaks       fetch_gh_release "gitleaks"       "gitleaks/gitleaks"   "gitleaks_{ver}_linux_x64.tar.gz"
        tool_job docker-compose fetch_gh_release "docker-compose" "docker/compose"      "docker-compose-linux-x86_64"
        tool_job shellcheck     fetch_gh_release "shellcheck"     "koalaman/shellcheck" "shellcheck-{tag}.linux.x86_64.tar.gz"
        tool_job actionlint     fetch_gh_release "actionlint"     "rhysd/actionlint"    "actionlint_{ver}_linux_amd64.tar.gz"
        tool_job uv             fetch_gh_release "uv"             "astral-sh/uv"        "uv-x86_64-unknown-linux-gnu.tar.gz" "uv uvx"
        tool_job rclone         fetch_gh_release "rclone"         "rclone/rclone"       "rclone-{tag}-linux-amd64.zip"
        tool_job restic         fetch_gh_release "restic"         "restic/restic"       "restic_{ver}_linux_amd64.bz2"
    fi
    tool_job oc             install_oc
    tool_job helm           install_helm
    wait_steps || failed=1

    # Clean up legacy podman-compose python wrapper script
    if [[ -x "$BIN_DIR/docker-compose" && -f "$BIN_DIR/podman-compose" ]]; then
        rm -f "$BIN_DIR/podman-compose"
    fi

    # Sequential, not tool_job: the pkg may prompt for sudo, and the uv steps
    # need the uv binary the jobs above just installed.
    if is_macos; then
        install_podman_pkg || failed=1
        install_uv_python || failed=1
    fi
    return "$failed"
}

# ── macOS: Podman & Python ───────────────────────────────────────────────────

PODMAN_REPO="podman-container-tools/podman"
# Team ID on Red Hat's "Developer ID Installer" certificate.
PODMAN_PKG_TEAM_ID="HYSCB8KRL2"

# Install or upgrade Podman from Red Hat's notarized .pkg (see lib.sh for why
# this is not a ~/.local install). Refuses any pkg that Gatekeeper does not
# accept as signed by Red Hat's installer certificate.
install_podman_pkg() {
    if ! podman_pkg_supported; then
        warn "Skipping podman: upstream publishes no Intel macOS build"
        return 0
    fi

    local rc=0
    if ! podman_pkg_installed || [[ "${UPDATE:-0}" -eq 1 ]]; then
        _podman_pkg_install_or_upgrade || rc=$?
    else
        success "podman already installed ($("$PODMAN_PKG_BIN" --version 2>/dev/null | awk '{print $NF}'))"
    fi

    # Earlier versions of this script put the remote-only CLI in ~/.local/bin,
    # where it shadows /opt/podman/bin/podman and drifts from the VM helpers.
    # Remove it only once /opt/podman exists, and only when our own stamp
    # proves we put it there, so a failed install never leaves no podman.
    local legacy_stamp="$HOME/.local/share/dotfiles/podman.tag"
    if podman_pkg_installed && [[ -f "$legacy_stamp" ]]; then
        rm -f "$BIN_DIR/podman" "$legacy_stamp"
        info "Removed legacy ~/.local/bin/podman (replaced by /opt/podman)"
    fi
    return "$rc"
}

_podman_pkg_install_or_upgrade() {
    local tag current=""
    if ! tag="$(gh_latest_tag "$PODMAN_REPO")"; then
        warn "Could not resolve latest release tag for $PODMAN_REPO"
        return 1
    fi
    if podman_pkg_installed; then
        current="v$("$PODMAN_PKG_BIN" --version 2>/dev/null | awk '{print $NF}')"
        if [[ "$current" == "$tag" ]]; then
            success "podman is up to date ($tag)"
            return 0
        fi
    fi

    # updown runs unattended: don't hang on a password prompt.
    if ! sudo -n true 2>/dev/null && [[ ! -t 0 ]]; then
        if podman_pkg_installed; then
            warn "podman $current → $tag needs sudo; re-run setup.sh or dev.sh --tools in a terminal"
            return 0
        fi
        warn "podman install needs sudo; re-run setup.sh in a terminal"
        return 1
    fi

    info "Downloading podman ($tag)..."
    local url dl_dir root_dir rc=0 assessment running=""
    url="https://github.com/$PODMAN_REPO/releases/download/${tag}/podman-installer-macos-arm64.pkg"
    dl_dir="$(mktemp -d "${TMPDIR:-/tmp}/podman-pkg.XXXXXX")"
    if ! curl "${GH_CURL_FILE[@]}" --max-time 600 "$url" -o "$dl_dir/podman.pkg"; then
        warn "Failed to download $url"
        rm -rf "$dl_dir"
        return 1
    fi

    # Check and install a root-owned copy, so nothing running as this user can
    # swap the pkg between the signature check and the root install.
    if ! root_dir="$(sudo mktemp -d)" \
        || ! sudo install -m 644 -o root "$dl_dir/podman.pkg" "$root_dir/podman.pkg"; then
        warn "Could not stage podman.pkg in a root-owned directory"
        rm -rf "$dl_dir"
        [[ -z "${root_dir:-}" ]] || sudo rm -rf "$root_dir"
        return 1
    fi
    rm -rf "$dl_dir"

    if ! assessment="$(sudo spctl --assess --type install -vv "$root_dir/podman.pkg" 2>&1)" \
        || [[ "$assessment" != *"Developer ID Installer: Red Hat, Inc. (${PODMAN_PKG_TEAM_ID})"* ]]; then
        warn "podman.pkg is not signed by Red Hat (${PODMAN_PKG_TEAM_ID}) — refusing to install"
        rc=1
    else
        # Don't swap gvproxy/vfkit/krunkit out from under a running VM.
        if podman_pkg_installed; then
            running="$("$PODMAN_PKG_BIN" machine list --format '{{.Name}} {{.Running}}' 2>/dev/null \
                | awk '$2 == "true" {sub(/\*$/, "", $1); print $1}')"
            if [[ -n "$running" ]]; then
                info "Stopping podman machine $running for the upgrade..."
                "$PODMAN_PKG_BIN" machine stop "$running" >/dev/null 2>&1 || true
            fi
        fi
        if sudo installer -pkg "$root_dir/podman.pkg" -target / >/dev/null; then
            success "podman installed ($tag) → /opt/podman"
        else
            warn "podman .pkg install failed"
            rc=1
        fi
        if [[ -n "$running" ]]; then
            "$PODMAN_PKG_BIN" machine start "$running" >/dev/null 2>&1 \
                || warn "podman machine $running did not restart (try: podman machine start; after a major upgrade: podman machine reset)"
        fi
    fi
    sudo rm -rf "$root_dir"
    return "$rc"
}

# A uv-managed CPython as the default `python`/`python3` in ~/.local/bin, ahead
# of the Command Line Tools' stub on PATH. UPDATE=1 moves it to the newest patch.
# uv commands run from / so a project's .python-version can't pick the default.
install_uv_python() {
    local uv="$BIN_DIR/uv"
    if [[ ! -x "$uv" ]]; then
        warn "uv missing — skipping Python"
        return 1
    fi
    if ! (cd / && "$uv" python install --default --quiet); then
        warn "uv python install failed"
        return 1
    fi
    if [[ "${UPDATE:-0}" -eq 1 ]]; then
        (cd / && "$uv" python upgrade --quiet) || warn "uv python upgrade failed"
    fi
    success "Python $("$BIN_DIR/python3" --version 2>/dev/null | awk '{print $2}') (uv) → $BIN_DIR/python3"
}

# Containers on macOS run in a Linux VM. Create and start the default one when
# no machine exists yet; never touch an existing machine. Full setup only (not
# --tools): the first init pulls a ~1 GB image.
ensure_podman_machine() {
    podman_pkg_installed || return 0
    local machines
    machines="$("$PODMAN_PKG_BIN" machine list --quiet 2>/dev/null || true)"
    if [[ -n "$machines" ]]; then
        info "podman machine already exists: $(echo "$machines" | tr '\n' ' ')"
        return 0
    fi
    info "Creating and starting the default podman machine (downloads the VM image)..."
    if "$PODMAN_PKG_BIN" machine init --now; then
        success "podman machine running"
    else
        warn "podman machine init failed (retry: podman machine init --now)"
    fi
}


# macOS runs containers in a `podman machine` VM, which needs helper binaries
# (gvproxy, plus krunkit for the libkrun provider or vfkit for applehv). The
# podman-remote zip installed above has none. The upstream installer pkg puts
# them in /opt/podman/bin, which that podman-remote does not search. The
# default VM gets 2 GiB, too little for C++ builds such as tippecanoe.
PODMAN_PKG_HELPER_DIR="/opt/podman/bin"
PODMAN_MACHINE_MEMORY_MIB=8192

# True if podman's default search path has helper $1. Podman looks each helper
# up on its own, so helpers may sit in different dirs.
podman_default_helper() {
    local bindir dir
    bindir="$(dirname "$(realpath "$(command -v podman)" 2>/dev/null || command -v podman)")"
    for dir in "$bindir/../libexec/podman" \
        /usr/local/opt/podman/libexec/podman /opt/homebrew/opt/podman/libexec/podman \
        /opt/homebrew/bin /usr/local/bin /usr/local/libexec/podman /usr/local/lib/podman; do
        if [[ -x "$dir/$1" ]]; then
            return 0
        fi
    done
    return 1
}

# Points podman at the pkg's helpers only when its default search path lacks
# them, via a drop-in. helper_binaries_dir replaces podman's search list, so
# the drop-in is removed whenever it is not needed, and a helper_binaries_dir
# set in any other containers.conf file (or CONTAINERS_CONF, which makes
# podman read only that file) is never overridden.
# Sets PODMAN_HELPERS_MISSING=1 when podman machine start would fail.
PODMAN_HELPERS_MISSING=0
setup_podman_helpers() {
    local cfg="${XDG_CONFIG_HOME:-$HOME/.config}/containers"
    local conf="$cfg/containers.conf.d/50-dotfiles-podman-helpers.conf"
    local user_conf="" f
    local -a candidates
    if [[ -n "${CONTAINERS_CONF:-}" ]]; then
        candidates=("$CONTAINERS_CONF")
    else
        candidates=(/etc/containers/containers.conf /etc/containers/containers.conf.d/*.conf
            "$cfg/containers.conf" "$cfg/containers.conf.d/"*.conf)
    fi

    # The VM runner depends on the provider: krunkit (libkrun, the default on
    # Apple Silicon) or vfkit (applehv, the only one on Intel).
    local vm_type vm_helper=krunkit
    vm_type="$(podman_capture machine info --format '{{.Host.VMType}}')" || vm_type=""
    if [[ "$vm_type" == "applehv" ]]; then
        vm_helper=vfkit
    fi
    for f in "${candidates[@]}"; do
        if [[ "$f" != "$conf" ]] && grep -Eqs '^[[:space:]]*["'"'"']?helper_binaries_dir["'"'"']?[[:space:]]*=' "$f"; then
            user_conf="$f"
            break
        fi
    done

    local need=0
    # podman also looks up the VM runner (not gvproxy) on PATH.
    if podman_default_helper gvproxy && { podman_default_helper "$vm_helper" || command -v "$vm_helper" &>/dev/null; }; then
        need=0
    elif [[ -x "$PODMAN_PKG_HELPER_DIR/gvproxy" && -x "$PODMAN_PKG_HELPER_DIR/$vm_helper" ]]; then
        need=1
    elif [[ -z "$user_conf" ]]; then
        PODMAN_HELPERS_MISSING=1
        warn "podman machine helpers (gvproxy, $vm_helper) not found, so podman machine start will fail: install the Podman pkg (podman-installer-macos-arm64.pkg, admin rights; no Intel pkg upstream) from https://github.com/podman-container-tools/podman/releases, then re-run"
    fi
    if (( need )) && [[ -n "$user_conf" ]]; then
        info "helper_binaries_dir is set in $user_conf; not pointing podman at $PODMAN_PKG_HELPER_DIR"
        need=0
    elif (( need )) && [[ -n "${CONTAINERS_CONF:-}" ]]; then
        PODMAN_HELPERS_MISSING=1
        warn "CONTAINERS_CONF is set, so podman reads only $CONTAINERS_CONF: add helper_binaries_dir = [\"$PODMAN_PKG_HELPER_DIR\"] to its [engine] section"
        need=0
    fi

    if (( ! need )); then
        if [[ -f "$conf" ]]; then
            rm -f "$conf"
            info "Removed podman helper_binaries_dir drop-in (not needed)"
        fi
        return 0
    fi

    local want tmp
    want="$(printf '[engine]\nhelper_binaries_dir = ["%s"]' "$PODMAN_PKG_HELPER_DIR")"
    if [[ "$(cat "$conf" 2>/dev/null)" != "$want" ]]; then
        mkdir -p "$(dirname "$conf")"
        tmp="$(mktemp "$(dirname "$conf")/.helpers.XXXXXX")"
        printf '%s\n' "$want" > "$tmp"
        mv -f "$tmp" "$conf"
        success "podman helper_binaries_dir set to $PODMAN_PKG_HELPER_DIR"
    fi
}

# Prints podman's stdout. On failure, warns with its stderr and returns 1;
# stderr is kept out of the output, which callers parse.
podman_capture() {
    local errf out rc=0
    errf="$(mktemp)"
    out="$(podman "$@" 2>"$errf")" || rc=$?
    if (( rc )); then
        warn "podman $* failed: $(cat "$errf")"
    fi
    rm -f "$errf"
    printf '%s' "$out"
    return "$rc"
}

# Every podman failure here warns and returns 0: the VM is not needed by the
# rest of setup, which must keep running.
setup_podman_machine() {
    is_macos || return 0
    command -v podman &>/dev/null || return 0

    setup_podman_helpers

    # Never give the VM more than half the host's memory.
    local host_bytes target_mib
    host_bytes="$(sysctl -n hw.memsize 2>/dev/null)" || host_bytes=""
    if [[ ! "$host_bytes" =~ ^[0-9]+$ ]]; then
        warn "Could not read host memory (sysctl hw.memsize); skipping podman machine sizing"
        return 0
    fi
    target_mib=$(( host_bytes / 1048576 / 2 ))
    if (( target_mib >= PODMAN_MACHINE_MEMORY_MIB )); then
        target_mib=$PODMAN_MACHINE_MEMORY_MIB
    else
        info "Host has $(( host_bytes / 1048576 )) MiB; podman machine capped at ${target_mib} MiB (half of RAM)"
    fi

    local list name
    list="$(podman_capture machine list --format '{{.Name}} {{.Default}}')" || return 0
    if [[ -z "$list" ]]; then
        info "Creating podman machine (${target_mib} MiB; downloads a VM image of about 1 GB)..."
        if ! podman machine init --memory "$target_mib"; then
            warn "podman machine init failed; retry with: podman machine init --memory ${target_mib}"
            return 0
        fi
        if (( PODMAN_HELPERS_MISSING )); then
            success "podman machine created; it starts once the helpers above are installed"
        else
            success "podman machine created; start it with: podman machine start"
        fi
        return 0
    fi

    # The machine marked default; else the only one, else podman's default
    # name. Default may be unmarked when the default connection is rootful.
    name="$(awk '{ sub(/\*$/, "", $1) } $2 == "true" { print $1; exit }' <<< "$list")"
    if [[ -z "$name" ]]; then
        name="$(awk '{ sub(/\*$/, "", $1); n++; last = $1; if ($1 == "podman-machine-default") pmd = 1 }
            END { if (n == 1) print last; else if (pmd) print "podman-machine-default" }' <<< "$list")"
    fi
    if [[ -z "$name" ]]; then
        warn "No default podman machine among several; skipping memory check"
        return 0
    fi

    local out state mem
    out="$(podman_capture machine inspect "$name" --format '{{.State}} {{.Resources.Memory}}')" || return 0
    read -r state mem <<< "$out"
    if [[ ! "$mem" =~ ^[0-9]+$ ]]; then
        warn "Unexpected podman machine inspect output for $name: $out"
        return 0
    fi

    if (( mem >= target_mib )); then
        info "podman machine $name has ${mem} MiB"
    elif [[ "$state" != "stopped" ]]; then
        # Stopping it here would kill the user's running containers.
        warn "podman machine $name has ${mem} MiB (want ${target_mib}) and is ${state}; run: podman machine stop $name && podman machine set $name --memory ${target_mib} && podman machine start $name"
    elif podman machine set "$name" --memory "$target_mib"; then
        success "podman machine $name memory raised from ${mem} to ${target_mib} MiB"
    else
        warn "podman machine set failed; retry with: podman machine set $name --memory ${target_mib}"
    fi
}


install_native_tools() {
    section "Native Dev Tools & Toolchains"
    install_cli_tools || true
    setup_podman_machine

    # Podman socket (Linux) or VM (macOS)
    if is_macos; then
        ensure_podman_machine
    elif command -v systemctl &>/dev/null; then
        if systemctl --user is-active podman.socket &>/dev/null; then
            info "podman.socket is already active"
        else
            info "Enabling & starting podman.socket..."
            systemctl --user enable --now podman.socket 2>/dev/null || warn "Failed to enable podman.socket"
        fi
    fi

    # nvm & Node LTS
    if [[ ! -s "$HOME/.nvm/nvm.sh" ]]; then
        info "Installing nvm..."
        local nvm_tag
        nvm_tag="$(gh_latest_tag "nvm-sh/nvm" || true)"
        nvm_tag="${nvm_tag:-v0.40.1}"
        curl -fsSL --connect-timeout 10 --max-time 60 --retry 2 \
            -o- "https://raw.githubusercontent.com/nvm-sh/nvm/${nvm_tag}/install.sh" | PROFILE=/dev/null bash
        success "nvm installed ($nvm_tag)"
    fi

    export NVM_DIR="$HOME/.nvm"
    if [ -s "$NVM_DIR/nvm.sh" ]; then
        # shellcheck source=/dev/null
        \. "$NVM_DIR/nvm.sh"
        info "Ensuring Node LTS is installed..."
        nvm install --lts >/dev/null 2>&1
        nvm alias default 'lts/*' >/dev/null 2>&1
        success "Node LTS installed & set as default"
    fi
    success "Native tools installed"
}

# ── AI Tools & Editors ───────────────────────────────────────────────────────

install_antigravity() {
    section "Antigravity Hub"
    local UPDATER="$DOTFILES_DIR/scripts/update-antigravity.sh"
    if [[ ! -f "$UPDATER" ]]; then
        warn "scripts/update-antigravity.sh not found — skipping"
        return
    fi
    bash "$UPDATER"

    local ANTI_BIN=""
    local candidate
    for candidate in \
        "$HOME/.local/bin/antigravity/antigravity-app" \
        "$HOME/.local/bin/antigravity/antigravity"; do
        if [[ -x "$candidate" ]]; then
            ANTI_BIN="$candidate"
            break
        fi
    done

    local APPS_DIR="$HOME/.local/share/applications"
    if [[ -n "$ANTI_BIN" ]]; then
        mkdir -p "$APPS_DIR"
        cat > "$APPS_DIR/antigravity.desktop" << DESKTOP
[Desktop Entry]
Name=Antigravity
Comment=AI coding assistant
Exec=$ANTI_BIN
Icon=antigravity
Terminal=false
Type=Application
Categories=Development;
StartupNotify=true
StartupWMClass=Antigravity
DESKTOP
        success "Antigravity hub installed with desktop entry"
    fi
}

install_cursor() {
    section "Cursor (AppImage)"
    local BIN_DIR="$HOME/.local/bin"
    local CURSOR_BIN="$BIN_DIR/cursor.AppImage"
    local APPS_DIR="$HOME/.local/share/applications"

    local STAMP_FILE="$HOME/.local/share/dotfiles/cursor.url"
    local update="${UPDATE:-0}"

    if [[ -x "$CURSOR_BIN" && -f "$STAMP_FILE" && "$update" -eq 0 ]]; then
        success "Cursor already installed"
    else
        info "Fetching latest Cursor AppImage URL..."
        local CURSOR_URL
        if ! CURSOR_URL="$(cursor_latest_url)"; then
            warn "Cursor download URL missing or outside $CURSOR_URL_PREFIX — skipping"
            warn "Manual download: https://www.cursor.com/downloads"
            return 1
        fi

        if [[ -x "$CURSOR_BIN" && -f "$STAMP_FILE" && "$(<"$STAMP_FILE")" == "$CURSOR_URL" ]]; then
            success "Cursor is up to date"
        else
            info "Downloading Cursor: $CURSOR_URL"
            mkdir -p "$BIN_DIR"
            local tmp_bin
            tmp_bin="$(mktemp "${CURSOR_BIN}.XXXXXX")"
            if ! curl -fsSL "$CURSOR_URL" -o "$tmp_bin" \
                || ! chmod +x "$tmp_bin" \
                || ! mv -f "$tmp_bin" "$CURSOR_BIN"; then
                rm -f "$tmp_bin"
                warn "Failed to download or stage Cursor AppImage"
                return 1
            fi

            if command -v restorecon &>/dev/null; then
                restorecon "$CURSOR_BIN" 2>/dev/null || true
            fi

            mkdir -p "$(dirname "$STAMP_FILE")"
            echo "$CURSOR_URL" > "$STAMP_FILE"
            success "Cursor AppImage installed to $CURSOR_BIN"
        fi
    fi

    # Always ensure desktop launcher and CLI wrapper are configured idempotently
    mkdir -p "$APPS_DIR" "$BIN_DIR"
    # --appimage-extract-and-run: Kinoite/Fedora 44 omits libfuse.so.2 (FUSE 2).
    # --no-sandbox: AppImage cannot use Chromium's SUID sandbox on Kinoite.
    cat > "$APPS_DIR/cursor.desktop" << DESKTOP
[Desktop Entry]
Name=Cursor
Comment=AI-first code editor
Exec=$CURSOR_BIN --appimage-extract-and-run --no-sandbox %F
Icon=cursor
Terminal=false
Type=Application
Categories=Development;IDE;TextEditor;
MimeType=text/plain;inode/directory;
StartupNotify=true
StartupWMClass=Cursor
DESKTOP

    cat > "$BIN_DIR/cursor" << 'WRAPPER'
#!/usr/bin/env bash
exec "$HOME/.local/bin/cursor.AppImage" --appimage-extract-and-run --no-sandbox "$@"
WRAPPER
    chmod +x "$BIN_DIR/cursor"

    success "Cursor desktop launcher and CLI wrapper configured"
}

install_grok_bot() {
    section "Grok Bot (AppImage)"
    local BIN_DIR="$HOME/.local/bin"
    local GROK_BIN="$BIN_DIR/grok-bot.AppImage"
    local APPS_DIR="$HOME/.local/share/applications"

    if ! stage_grok_bot_appimage; then
        warn "Grok Bot AppImage missing — drop Grok_Bot_*.AppImage in ~/Downloads"
        warn "Download: https://cursor.com/download/bot (Linux AppImage). .deb/.rpm stay unused on Kinoite."
        return 0
    fi

    mkdir -p "$APPS_DIR" "$BIN_DIR"
    install_appimage_extract_env
    # Fallback launcher until Grok Bot's integrator rewrites this file.
    # The rewritten Exec has no flags; APPIMAGE_EXTRACT_AND_RUN covers that.
    # --no-sandbox: AppImage cannot use Chromium's SUID sandbox on Kinoite.
    # Grok Bot's AppRun adds it itself when user namespaces are unavailable.
    cat > "$APPS_DIR/grok-bot.desktop" << DESKTOP
[Desktop Entry]
Name=Grok Bot
Comment=AI teammates on a cloud computer
Exec=$GROK_BIN --appimage-extract-and-run --no-sandbox %U
Icon=grok-bot
Terminal=false
Type=Application
Categories=Network;Office;
StartupNotify=true
StartupWMClass=Grok Bot
DESKTOP

    cat > "$BIN_DIR/grok-bot" << 'WRAPPER'
#!/usr/bin/env bash
exec "$HOME/.local/bin/grok-bot.AppImage" --appimage-extract-and-run --no-sandbox "$@"
WRAPPER
    chmod +x "$BIN_DIR/grok-bot"

    success "Grok Bot installed to $GROK_BIN"
}

install_repos() {
    section "Repositories"
    bash "$DOTFILES_DIR/scripts/clone-repos.sh" || warn "Some repositories could not be cloned. Run 'scripts/clone-repos.sh' once your SSH key is authorized on GitHub."
}

# ── Main ─────────────────────────────────────────────────────────────────────

usage() {
    cat << EOF
Usage:
  scripts/setup/dev.sh [OPTIONS]

Options:
  --ai         Deploy AI assistant environment only (~/.gemini, ~/.agents/skills, Cursor, Ponytail, GitHub MCP)
  --tools, -t  Install/update standalone CLI tools only (jq, gh, gitleaks,
               docker-compose, shellcheck, actionlint, uv, and more). Skips nvm,
               the podman socket and macOS podman machine setup.
  --help, -h   Show this help

Environment:
  UPDATE=1     Re-check upstream for newer CLI tool tags, Cursor, and Grok Bot even if binaries exist
EOF
}

main() {
    case "${1:-}" in
        --help|-h)
            usage
            exit 0
            ;;
        --ai)
            install_ai
            exit $?
            ;;
        --tools|-t)
            section "Standalone CLI Tools"
            install_cli_tools
            exit $?
            ;;
        "")
            ;;
        *)
            echo "Unknown option: $1" >&2
            usage >&2
            exit 1
            ;;
    esac

    echo "=== Configuring Developer Stack ==="
    wire_git
    install_update_helpers
    install_native_tools
    if is_linux; then
        configure_dropbox_rclone
        configure_restic_backup
    fi
    if [[ -x "$HOME/.local/bin/dt14-dropbox-backup" && -x "$HOME/.local/bin/rclone" ]] \
        && [[ -f "$HOME/.config/systemd/user/dt14-dropbox-mirror.timer" ]] \
        && command -v systemctl &>/dev/null; then
        systemctl --user daemon-reload >/dev/null 2>&1 || true
        systemctl --user enable --now dt14-dropbox-mirror.timer >/dev/null 2>&1 || true
    fi
    if [[ -x "$HOME/.local/bin/dt14-backup" && -x "$HOME/.local/bin/restic" ]] \
        && [[ -f "$HOME/.config/systemd/user/dt14-media-backup.timer" ]] \
        && command -v systemctl &>/dev/null; then
        systemctl --user daemon-reload >/dev/null 2>&1 || true
        systemctl --user enable --now dt14-media-backup.timer >/dev/null 2>&1 || true
    fi
    if is_linux; then
        install_antigravity
        install_cursor
        install_grok_bot
    else
        info "Skipping Linux desktop app installers (Antigravity, Cursor, Grok Bot) on macOS"
    fi
    install_repos
    install_ai
    rebuild_ksycoca
    success "Developer stack configuration complete"
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    main "$@"
fi
