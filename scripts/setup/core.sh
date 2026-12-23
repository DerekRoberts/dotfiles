#!/usr/bin/env bash
# core.sh — Core system, shell, and userspace wiring
#
# Usage:
#   scripts/setup/core.sh [--dev|--desktop]
#   scripts/setup/core.sh --help

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOTFILES_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
BASHRC="$HOME/.bashrc"
# Installed copies — never source or include the git work tree at runtime.
DOTFILES_USER_CONFIG="${DOTFILES_USER_CONFIG:-$HOME/.config/dotfiles}"

# ── Helpers ──────────────────────────────────────────────────────────────────

# shellcheck source=scripts/lib.sh
. "$DOTFILES_DIR/scripts/lib.sh"

# Git aliases that start with ! run a shell. The installed gitconfig copy is
# an execution surface; keep aliases as git builtins only.

# ── Shell Wiring ─────────────────────────────────────────────────────────────

wire_bashrc() {
    section "Shell Profile Wiring"
    
    info "Note: For a containerized userspace, consider using 'distrobox enter dev' or 'toolbox enter dev' after setup."

    local installed_bashrc="$DOTFILES_USER_CONFIG/bashrc"
    if [[ -f "$DOTFILES_DIR/config/bashrc" ]]; then
        install_copy "$DOTFILES_DIR/config/bashrc" "$installed_bashrc" 644
        success "Installed $installed_bashrc"
    fi

    if [[ ! -f "$BASHRC" ]]; then
        touch "$BASHRC"
    fi

    if [[ -f "$BASHRC" && -f "$installed_bashrc" ]]; then
        info "Updating ~/.bashrc sourcing..."
        # Keep the pre-dotfiles original only. Re-running must not accumulate
        # backups of a file this script itself wrote.
        if [[ ! -f "$BASHRC.orig" ]]; then
            cp "$BASHRC" "$BASHRC.orig"
        fi

        local tmp_bashrc tmp_next
        tmp_bashrc="$(mktemp "${BASHRC%/*}/.bashrc.XXXXXX")"
        cp "$BASHRC" "$tmp_bashrc"

        if is_linux; then
            # Filter broken Fedora gnupg2 profile.d tty warning during /etc/bashrc sourcing in flatpak/subshells
            tmp_next="$(mktemp "${BASHRC%/*}/.bashrc.XXXXXX")"
            sed -e '/tty: ttyname error/! s|\. /etc/bashrc|. /etc/bashrc 2> >(grep -v '"'"'tty: ttyname error'"'"' >\&2)|' "$tmp_bashrc" > "$tmp_next"
            mv -f "$tmp_next" "$tmp_bashrc"
        fi

        # Drop our own loader before re-appending it
        tmp_next="$(mktemp "${BASHRC%/*}/.bashrc.XXXXXX")"
        sed '/^# Source personal dotfiles configuration$/,/^fi$/d' "$tmp_bashrc" > "$tmp_next"
        mv -f "$tmp_next" "$tmp_bashrc"

        printf '\n# Source personal dotfiles configuration\nif [ -f "%s" ]; then\n    . "%s"\nfi\n' "$installed_bashrc" "$installed_bashrc" >> "$tmp_bashrc"
        chmod 644 "$tmp_bashrc"
        mv -f "$tmp_bashrc" "$BASHRC"
        success "bashrc sourcing updated"
    fi

    # Ensure ~/.bash_profile forwards to ~/.bashrc for login shells
    local BASH_PROFILE="$HOME/.bash_profile"
    if [[ ! -f "$BASH_PROFILE" ]] && is_macos; then
        # Preserve whichever lower-priority login file Bash would otherwise run
        if [[ -f "$HOME/.bash_login" ]]; then
            # shellcheck disable=SC2016
            printf 'if [ -f "$HOME/.bash_login" ]; then\n    . "$HOME/.bash_login"\nfi\n' > "$BASH_PROFILE"
        elif [[ -f "$HOME/.profile" ]]; then
            # shellcheck disable=SC2016
            printf 'if [ -f "$HOME/.profile" ]; then\n    . "$HOME/.profile"\nfi\n' > "$BASH_PROFILE"
        else
            touch "$BASH_PROFILE"
        fi
    fi
    if [[ -f "$BASH_PROFILE" ]]; then
        # shellcheck disable=SC2016
        if ! grep -q '\. ~/.bashrc' "$BASH_PROFILE" && \
           ! grep -q 'source ~/.bashrc' "$BASH_PROFILE" && \
           ! grep -Fq '. "$HOME/.bashrc"' "$BASH_PROFILE" && \
           ! grep -Fq 'source "$HOME/.bashrc"' "$BASH_PROFILE" && \
           ! grep -Fq '. "${HOME}/.bashrc"' "$BASH_PROFILE" && \
           ! grep -Fq 'source "${HOME}/.bashrc"' "$BASH_PROFILE"; then
            info "Wiring ~/.bash_profile to source ~/.bashrc..."
            # shellcheck disable=SC2016
            printf '\nif [ -f "$HOME/.bashrc" ]; then\n    . "$HOME/.bashrc"\nfi\n' >> "$BASH_PROFILE"
            success "bash_profile sourcing wired"
        fi
    fi
}

# ── Maintenance Tools & Systemd Units ────────────────────────────────────────

install_maintenance_tools() {
    section "Maintenance Tools & Services"

    info "Installing maintenance scripts to ~/.local/bin..."
    mkdir -p "$HOME/.local/bin"
    if [[ -f "$DOTFILES_DIR/scripts/updown.sh" ]]; then
        install_copy "$DOTFILES_DIR/scripts/updown.sh" "$HOME/.local/bin/updown"
        success "Installed updown → $HOME/.local/bin/updown"
    fi
    if [[ -f "$DOTFILES_DIR/scripts/gh-wrapper.sh" ]]; then
        # Own dir, not ~/.local/bin, so gh installs and upgrades never clobber it
        mkdir -p "$HOME/.local/share/dotfiles/bin"
        install_copy "$DOTFILES_DIR/scripts/gh-wrapper.sh" "$HOME/.local/share/dotfiles/bin/gh"
        success "Installed gh wrapper (drops GITHUB_TOKEN) → $HOME/.local/share/dotfiles/bin/gh"
    fi

    if is_linux && [[ -d "$DOTFILES_DIR/config/systemd" ]]; then
        info "Configuring systemd user services..."
        local SYSTEMD_USER_DIR="$HOME/.config/systemd/user"
        mkdir -p "$SYSTEMD_USER_DIR"
        for unit in "$DOTFILES_DIR/config/systemd"/*; do
            [[ -f "$unit" ]] || continue
            install_copy "$unit" "$SYSTEMD_USER_DIR/$(basename "$unit")" 644
        done
        if command -v systemctl &>/dev/null; then
            systemctl --user daemon-reload >/dev/null 2>&1 || true
            if [[ -f "$DOTFILES_DIR/config/systemd/dotfiles-update.service" ]]; then
                systemctl --user enable dotfiles-update.service >/dev/null 2>&1 || true
            fi
            if [[ -f "$DOTFILES_DIR/config/systemd/kio-trash-sync.path" ]]; then
                systemctl --user enable --now kio-trash-sync.path >/dev/null 2>&1 || true
            fi
        fi
        success "systemd user units installed & enabled"
    fi
}

# ── User Directories & Dolphin Places ────────────────────────────────────────

configure_user_dirs() {
    local PROFILE="${1:-dev}"
    section "XDG User Directories & Places"

    local CONFIG_FILE="$HOME/.config/user-dirs.dirs"
    info "Writing strict XDG directory definitions..."

    mkdir -p "$HOME/.config"
    cat > "$CONFIG_FILE" << EOF
XDG_DESKTOP_DIR="\$HOME/Downloads"
XDG_DOCUMENTS_DIR="\$HOME/Documents"
XDG_DOWNLOAD_DIR="\$HOME/Downloads"
XDG_MUSIC_DIR="\$HOME/Documents"
XDG_PICTURES_DIR="\$HOME/Documents"
XDG_PROJECTS_DIR="\$HOME/Documents"
XDG_PUBLICSHARE_DIR="\$HOME/Documents"
XDG_TEMPLATES_DIR="\$HOME/Documents"
XDG_VIDEOS_DIR="\$HOME/Documents"
EOF

    # Prevent xdg-user-dirs-update from recreating default folders
    echo "enabled=False" > "$HOME/.config/user-dirs.conf"

    info "Cleaning up unused default directories (if empty)..."
    for dir in Desktop Music Pictures Public Templates Videos; do
        if [[ -d "$HOME/$dir" ]]; then
            local non_meta_files
            non_meta_files="$(find "$HOME/$dir" -mindepth 1 -maxdepth 1 ! -name ".directory" 2>/dev/null)"
            if [[ -z "$non_meta_files" ]]; then
                rm -rf "${HOME:?}/${dir:?}"
            fi
        fi
    done

    # Ensure Downloads explicitly defines the folder-downloads icon metadata
    if [[ -d "$HOME/Downloads" ]]; then
        local tmp_dir
        tmp_dir="$(mktemp "${HOME}/Downloads/.dir.XXXXXX")"
        echo -e "[Desktop Entry]\nIcon=folder-downloads\nType=Directory" > "$tmp_dir"
        chmod 644 "$tmp_dir"
        mv -f "$tmp_dir" "$HOME/Downloads/.directory"
    fi

    info "Configuring Dolphin sidebar places..."
    if [[ -f "$DOTFILES_DIR/config/kde/user-places.xbel" ]]; then
        mkdir -p "$HOME/.local/share"
        local staged_file
        staged_file="$(mktemp "${HOME}/.local/share/user-places.XXXXXX")"
        if [[ "$PROFILE" == "desktop" && ! -d "$HOME/Repos" ]]; then
            sed -e '/<bookmark href="file:\/\/\/var\/home\/derek\/Repos">/,/<\/bookmark>/d' -e "s|/var/home/derek|$HOME|g" "$DOTFILES_DIR/config/kde/user-places.xbel" > "$staged_file"
        else
            sed "s|/var/home/derek|$HOME|g" "$DOTFILES_DIR/config/kde/user-places.xbel" > "$staged_file"
        fi
        chmod 644 "$staged_file"
        mv -f "$staged_file" "$HOME/.local/share/user-places.xbel"
        success "Dolphin sidebar configured"
    fi

    # Invalidate and rebuild KDE system configuration cache for XDG user directories
    rebuild_ksycoca
    info "KDE sycoca cache rebuilt"
}

# ── Application MIME Defaults & Spectacle ────────────────────────────────────

configure_mime_defaults() {
    section "Default Applications & File Associations"

    info "Configuring default application associations..."
    
    local chrome="com.google.Chrome.desktop"
    local gwenview="org.kde.gwenview.desktop"
    local vlc="org.videolan.VLC.desktop"
    local ark="org.kde.ark.desktop"
    
    for mime in x-scheme-handler/http x-scheme-handler/https text/html application/xhtml+xml x-scheme-handler/mailto text/calendar x-scheme-handler/tel application/pdf; do
        xdg-mime default "$chrome" "$mime" 2>/dev/null || true
    done
    
    for mime in image/jpeg image/png image/gif image/webp image/bmp image/svg+xml image/tiff image/avif; do
        xdg-mime default "$gwenview" "$mime" 2>/dev/null || true
    done
    
    for mime in audio/mpeg audio/mp3 audio/mp4 audio/flac audio/ogg audio/x-wav audio/wav audio/aac audio/x-vorbis+ogg audio/x-opus+ogg video/mp4 video/x-matroska video/webm video/quicktime video/x-msvideo video/mpeg video/ogg video/x-flv; do
        xdg-mime default "$vlc" "$mime" 2>/dev/null || true
    done
    
    for mime in application/zip application/x-tar application/x-7z-compressed application/x-compressed-tar application/x-bzip-compressed-tar application/x-xz-compressed-tar application/x-rar; do
        xdg-mime default "$ark" "$mime" 2>/dev/null || true
    done
    
    xdg-mime default "org.kde.kwrite.desktop" "text/plain" 2>/dev/null || true
    xdg-mime default "org.kde.dolphin.desktop" "inode/directory" 2>/dev/null || true
    xdg-mime default "openstreetmap-geo-handler.desktop" "x-scheme-handler/geo" 2>/dev/null || true
    xdg-mime default "antigravity.desktop" "x-scheme-handler/antigravity" 2>/dev/null || true
    if command -v kwriteconfig6 &>/dev/null; then
        kwriteconfig6 --file kdeglobals --group General --key TerminalApplication org.kde.konsole.desktop
        kwriteconfig6 --file kdeglobals --group General --key TerminalService org.kde.konsole.desktop
        kwriteconfig6 --file kdeglobals --group KDE --key DndBehavior MoveIfSameDevice
    fi
    success "Default applications and drag-and-drop behavior configured"

    if command -v kwriteconfig6 &>/dev/null; then
        info "Configuring Spectacle save locations to ~/Downloads..."
        local key
        for key in imageSaveLocation lastImageSaveLocation lastImageSaveAsLocation; do
            kwriteconfig6 --file spectaclerc --group ImageSave --key "$key" "file://$HOME/Downloads"
        done
        for key in videoSaveLocation lastVideoSaveLocation lastVideoSaveAsLocation; do
            kwriteconfig6 --file spectaclerc --group VideoSave --key "$key" "file://$HOME/Downloads"
        done
        success "Spectacle configured to save screenshots and recordings to ~/Downloads"
    fi
}

# ── Security Hardening ───────────────────────────────────────────────────────

# macOS: make /bin/bash the login shell so Terminal loads these dotfiles.
# chsh asks for the account password, so only try with a terminal attached
# (curl | bash still has one on /dev/tty).
set_macos_login_shell() {
    local current
    current="$(macos_login_shell)"
    if [[ "$current" == "/bin/bash" ]]; then
        return 0
    fi
    if ! grep -qx '/bin/bash' /etc/shells; then
        warn "/bin/bash is not listed in /etc/shells — login shell left as ${current:-unknown}"
        return 0
    fi
    if ! { : </dev/tty; } 2>/dev/null; then
        warn "Login shell is ${current:-unknown}; these dotfiles need bash (run: chsh -s /bin/bash)"
        return 0
    fi
    info "Switching login shell ${current:-unknown} → /bin/bash (asks for your password)..."
    if chsh -s /bin/bash </dev/tty; then
        success "Login shell is now /bin/bash (open a new terminal)"
    else
        warn "chsh failed — run: chsh -s /bin/bash"
    fi
}

# macOS: hand interactive zsh over to bash. Apps keep the $SHELL they got at
# login (zsh until the next logout, or for good if MDM resets the account's
# shell), so editor terminals and new windows would otherwise still start zsh.
# Only an interactive zsh on a terminal started as a plain shell is replaced:
# `zsh -c` sets ZSH_EXECUTION_STRING and `zsh -i script` changes ZSH_ARGZERO,
# so both are left alone (shinstdin can't be used: zsh sets it after .zshrc).
# Warp drives zsh with its own bootstrap, so it is skipped too.
# DOTFILES_STAY_ZSH=1 opts out for one shell.
wire_zsh_handoff() {
    local zdotdir zshrc dir tmp mode=""
    local begin='# >>> dotfiles: zsh -> bash handoff >>>'
    local end='# <<< dotfiles: zsh -> bash handoff <<<'

    # ZDOTDIR may be set in ~/.zshenv; ask zsh where its .zshrc lives.
    zdotdir="$(zsh -fc '[[ -r ${ZDOTDIR:-$HOME}/.zshenv ]] && . ${ZDOTDIR:-$HOME}/.zshenv >/dev/null 2>&1; print -r -- ${ZDOTDIR:-$HOME}' 2>/dev/null || true)"
    zshrc="${zdotdir:-$HOME}/.zshrc"

    # Write through a symlink (stow, chezmoi) to its target; never replace it.
    if [[ -L "$zshrc" ]]; then
        if ! zshrc="$(readlink -f "$zshrc" 2>/dev/null)" || [[ ! -f "$zshrc" ]]; then
            warn "$zdotdir/.zshrc is a broken symlink — skipped zsh → bash handoff"
            return 0
        fi
    fi
    dir="$(dirname "$zshrc")"
    if [[ -f "$zshrc" ]]; then
        mode="$(stat -f '%Lp' "$zshrc" 2>/dev/null || true)"
        # Markers must pair up in order (begin, end, begin, end...). An unclosed,
        # reversed or nested block would make the filter below drop the rest of
        # the file.
        if ! awk -v b="$begin" -v e="$end" '
            $0 == b { if (open) bad = 1; open = 1 }
            $0 == e { if (!open) bad = 1; open = 0 }
            END { exit (bad || open) }' "$zshrc"; then
            warn "$zshrc has unpaired or out-of-order dotfiles handoff markers — fix it by hand; left unchanged"
            return 0
        fi
    elif ! touch "$zshrc" 2>/dev/null; then
        warn "Cannot create $zshrc — skipped zsh → bash handoff"
        return 0
    fi

    tmp="$(mktemp "$dir/.zshrc.XXXXXX")" || { warn "Cannot write in $dir — skipped zsh → bash handoff"; return 0; }
    # Our block first so nothing else in .zshrc runs before it; keep the rest.
    # shellcheck disable=SC2016  # literal text for .zshrc; zsh expands it later
    if ! {
        printf '%s\n' "$begin" \
            'if [[ -o interactive && -t 0 && -z "${ZSH_EXECUTION_STRING:-}" && "${${ZSH_ARGZERO##*/}#-}" == zsh' \
            '      && "${TERM_PROGRAM:-}" != WarpTerminal && -z "${DOTFILES_STAY_ZSH:-}" && -x /bin/bash ]]; then' \
            '    exec /bin/bash -l' \
            'fi' \
            "$end"
        awk -v b="$begin" -v e="$end" '$0 == b {skip = 1; next} $0 == e {skip = 0; next} !skip' "$zshrc"
    } > "$tmp"; then
        rm -f "$tmp"
        warn "Could not rewrite $zshrc — left unchanged"
        return 0
    fi
    chmod "${mode:-644}" "$tmp"
    mv -f "$tmp" "$zshrc"
    success "Interactive zsh now hands over to bash ($zshrc)"
}

harden_security() {
    section "Security Hardening"

    if [[ -d "$HOME/.config/gh" ]]; then
        chmod 700 "$HOME/.config/gh"
        success "Restricted ~/.config/gh permissions (700)"
    fi

    if ! firewall_needs_hardening; then
        if command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
            success "Firewall already hardened (zone: $(firewall-cmd --get-default-zone 2>/dev/null || echo unknown))"
        fi
        return 0
    fi

    local zone
    zone="$(firewall-cmd --get-default-zone 2>/dev/null || true)"
    if [[ "$zone" == "FedoraWorkstation" ]]; then
        info "Switching firewalld default zone from FedoraWorkstation to public..."
        sudo firewall-cmd --set-default-zone=public >/dev/null
    fi
    if ! ssh_listener_active; then
        if firewall-cmd --zone=public --query-service=ssh --permanent >/dev/null 2>&1; then
            info "Removing unused ssh service from public firewalld zone..."
            sudo firewall-cmd --zone=public --remove-service=ssh --permanent >/dev/null
        fi
        if firewall-cmd --zone=public --query-service=ssh >/dev/null 2>&1; then
            sudo firewall-cmd --zone=public --remove-service=ssh >/dev/null
        fi
    fi
    if firewall-cmd --info-service=kdeconnect >/dev/null 2>&1; then
        if ! firewall-cmd --zone=public --query-service=kdeconnect --permanent >/dev/null 2>&1; then
            info "Allowing kdeconnect in public firewalld zone..."
            sudo firewall-cmd --zone=public --add-service=kdeconnect --permanent >/dev/null
        fi
        if ! firewall-cmd --zone=public --query-service=kdeconnect >/dev/null 2>&1; then
            sudo firewall-cmd --zone=public --add-service=kdeconnect >/dev/null
        fi
    fi
    success "Firewall hardened (default zone: $(firewall-cmd --get-default-zone 2>/dev/null || echo public))"
}

# ── Main ─────────────────────────────────────────────────────────────────────

usage() {
    cat << EOF
Usage:
  scripts/setup/core.sh [OPTIONS]

Options:
  --dev       Apply dev profile directory and places wiring (default)
  --desktop   Apply desktop profile directory wiring
  --help, -h  Show this help
EOF
}

main() {
    local PROFILE="dev"
    case "${1:-}" in
        --help|-h)
            usage
            exit 0
            ;;
        --desktop)
            PROFILE="desktop"
            ;;
        --dev|"")
            PROFILE="dev"
            ;;
        *)
            echo "Unknown option: $1" >&2
            usage >&2
            exit 1
            ;;
    esac

    echo "=== Configuring Core System & Shell ($PROFILE profile) ==="
    wire_bashrc
    install_maintenance_tools
    if is_linux; then
        configure_user_dirs "$PROFILE"
        configure_mime_defaults
    else
        set_macos_login_shell
        wire_zsh_handoff
    fi
    harden_security
    success "Core configuration complete"
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    main "$@"
fi
