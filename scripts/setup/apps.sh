#!/usr/bin/env bash
# apps.sh — Application installers (Flatpaks & standalone apps)
#
# Usage:
#   scripts/setup/apps.sh [--dev|--desktop|--all]
#   scripts/setup/apps.sh --help

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOTFILES_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

# ── Helpers ──────────────────────────────────────────────────────────────────

# shellcheck source=scripts/lib.sh
. "$DOTFILES_DIR/scripts/lib.sh"

# ── Flathub Remote ───────────────────────────────────────────────────────────

ensure_flathub() {
    if ! grep -Fxq "flathub" < <(flatpak remote-list --user --columns=name 2>/dev/null || true); then
        info "Adding Flathub remote..."
        flatpak remote-add --user --if-not-exists flathub \
            https://dl.flathub.org/repo/flathub.flatpakrepo
    fi
}

# ── Flatpak Applications ─────────────────────────────────────────────────────

install_flatpak_app() {
    local app_id="$1" label="$2"
    section "$label"
    if grep -Fxq "${app_id}"$'\t'"flathub" < <(flatpak list --user --columns=application,origin 2>/dev/null || true); then
        success "$label already installed (Flathub)"
    else
        if grep -Fxq "$app_id" < <(flatpak list --user --columns=application 2>/dev/null || true); then
            info "Replacing non-Flathub $label with Flathub..."
            flatpak uninstall --user -y "$app_id"
        fi
        ensure_flathub
        info "Installing $label via Flatpak..."
        flatpak install --user -y flathub "$app_id"
        success "$label installed"
    fi
}

install_chrome() {
    install_flatpak_app "com.google.Chrome" "Google Chrome"

    info "Configuring Chrome autostart..."
    local AUTOSTART_DIR="$HOME/.config/autostart"
    mkdir -p "$AUTOSTART_DIR"
    cat > "$AUTOSTART_DIR/com.google.Chrome.desktop" << 'DESKTOP'
[Desktop Entry]
Name=Google Chrome
Exec=flatpak run com.google.Chrome
Type=Application
X-Flatpak=com.google.Chrome
DESKTOP
    success "Chrome added to autostart"
}

install_vlc() {
    install_flatpak_app "org.videolan.VLC" "VLC Media Player"
}

install_firefox() {
    install_flatpak_app "org.mozilla.firefox" "Mozilla Firefox"
}

install_gwenview() {
    install_flatpak_app "org.kde.gwenview" "Gwenview"
}

install_signal() {
    install_flatpak_app "org.signal.Signal" "Signal"

    # Avoid SafeStorageBackendChangeError: Signal cannot migrate existing profiles across backends.
    # Only configure kwallet6 override when no profile backend exists or it is already kwallet6.
    local config_file="$HOME/.var/app/org.signal.Signal/config/Signal/config.json"
    local backend=""
    if [[ -f "$config_file" ]]; then
        if command -v jq &>/dev/null; then
            backend="$(jq -r '.safeStorageBackend // empty' "$config_file" 2>/dev/null || true)"
        elif command -v sed &>/dev/null; then
            backend="$(sed -n 's/.*"safeStorageBackend"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$config_file" 2>/dev/null || true)"
        fi
    fi

    if [[ -n "$backend" && "$backend" != "kwallet6" ]]; then
        warn "Existing Signal profile uses safeStorageBackend='$backend'; skipping kwallet6 override to prevent database decryption failure."
    else
        info "Configuring Signal kwallet6 password store override..."
        flatpak override --user --env=SIGNAL_PASSWORD_STORE=kwallet6 org.signal.Signal
        success "Signal password store override configured"
    fi
}

install_yakuake() {
    install_flatpak_app "org.kde.yakuake" "Yakuake (Drop-down Terminal)"

    info "Configuring Yakuake autostart..."
    local AUTOSTART_DIR="$HOME/.config/autostart"
    mkdir -p "$AUTOSTART_DIR"
    cat > "$AUTOSTART_DIR/org.kde.yakuake.desktop" << 'DESKTOP'
[Desktop Entry]
Categories=Qt;KDE;System;TerminalEmulator;
Comment=A drop-down terminal emulator based on KDE Konsole technology.
DBusActivatable=true
Exec=flatpak run org.kde.yakuake
GenericName=Drop-down Terminal
Icon=org.kde.yakuake
Name=Yakuake
StartupNotify=false
Terminal=false
Type=Application
X-Flatpak=org.kde.yakuake
DESKTOP

    info "Setting Yakuake toggle shortcut to Ctrl+Space and disabling tray icon..."
    if command -v kwriteconfig6 &>/dev/null; then
        kwriteconfig6 --file kglobalshortcutsrc --group yakuake --key toggle-window-state "Ctrl+Space,F12,Open/Retract Yakuake"

        # Hide the system tray icon natively (Flatpak Yakuake config)
        local YAKUAKE_CONFIG="$HOME/.var/app/org.kde.yakuake/config/yakuakerc"
        mkdir -p "$(dirname "$YAKUAKE_CONFIG")"
        kwriteconfig6 --file "$YAKUAKE_CONFIG" --group Window --key ShowSystrayIcon false

        # Grant Flatpak sandbox access to ~/Repos so Konsole does not fall back to $HOME
        mkdir -p "$HOME/Repos"
        flatpak override --user --filesystem="$HOME/Repos" org.kde.yakuake

        # Configure default profile to start in ~/Repos
        local YAKUAKE_DATA="$HOME/.var/app/org.kde.yakuake/data/konsole"
        local YAKUAKE_KONSOLERC="$HOME/.var/app/org.kde.yakuake/config/konsolerc"
        mkdir -p "$YAKUAKE_DATA"
        cat > "$YAKUAKE_DATA/Repos.profile" << EOF
[General]
Directory=$HOME/Repos
Name=Repos
Parent=FALLBACK/
EOF
        kwriteconfig6 --file "$YAKUAKE_CONFIG" --group "Desktop Entry" --key DefaultProfile "Repos.profile"
        kwriteconfig6 --file "$YAKUAKE_KONSOLERC" --group "Desktop Entry" --key DefaultProfile "Repos.profile"

        kwin_reconfigure
    else
        warn "kwriteconfig6 not found — cannot set global shortcut automatically."
    fi
}

# ── Standalone Applications ──────────────────────────────────────────────────

ensure_insync_repo() {
    if [[ -f /etc/yum.repos.d/insync.repo ]]; then
        return 0
    fi
    sudo curl -fsSL https://d2t3ff60b2tol4.cloudfront.net/repomd.xml.key -o /etc/pki/rpm-gpg/RPM-GPG-KEY-insync || true
    sudo bash -c "cat > /etc/yum.repos.d/insync.repo << 'EOF'
[insync]
name=insync repo
baseurl=http://yum.insync.io/fedora/\$releasever/
gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-insync
enabled=1
metadata_expire=120m
type=rpm-md
EOF"
}

install_insync() {
    section "Insync"
    if insync_is_live; then
        success "Insync is available"
        return
    fi
    info "Installing Insync natively via rpm-ostree (will prompt for sudo)..."
    ensure_insync_repo
    # Inherit the cached sudo credential so we don't pop a separate graphical polkit prompt
    sudo rpm-ostree install insync || warn "Failed to layer Insync"
}

remove_base_firefox() {
    if ! base_firefox_is_present; then
        return 0
    fi
    section "Base Firefox"
    local pkgs=(firefox)
    if rpm -q firefox-langpacks >/dev/null 2>&1; then
        pkgs+=(firefox-langpacks)
    fi
    info "Removing base Firefox RPM(s) via rpm-ostree (will prompt for sudo)..."
    sudo rpm-ostree override remove "${pkgs[@]}" || {
        warn "Failed to override-remove base Firefox"
        return 1
    }
}

# ── Main ─────────────────────────────────────────────────────────────────────

usage() {
    cat << EOF
Usage:
  scripts/setup/apps.sh [OPTIONS]

Options:
  --dev, --all   Install full application suite: Chrome, Firefox, Gwenview, VLC, Signal, Yakuake, Insync (default)
  --desktop      Install minimal desktop apps: Chrome, Firefox, Gwenview, VLC, Signal, Insync
  --help, -h     Show this help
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
        --dev|--all|"")
            PROFILE="dev"
            ;;
        *)
            echo "Unknown option: $1" >&2
            usage >&2
            exit 1
            ;;
    esac

    # Insync layering and base Firefox removal are the only steps that need root.
    # Cache sudo once upfront and offer a reboot afterward (unless setup.sh will).
    local ostree_needs_reboot=0
    if ! insync_is_live || base_firefox_is_present; then
        sudo -v
        ostree_needs_reboot=1
    elif firefox_removal_staged; then
        ostree_needs_reboot=1
    fi

    echo "=== Installing Applications ($PROFILE profile) ==="
    install_chrome
    install_firefox
    install_gwenview
    install_vlc
    install_signal
    if [[ "$PROFILE" == "dev" ]]; then
        install_yakuake
    fi
    install_insync
    remove_base_firefox
    rebuild_ksycoca
    success "Application installation complete"
    if [[ "$ostree_needs_reboot" -eq 1 && -z "${DOTFILES_DEFER_REBOOT_PROMPT:-}" ]]; then
        prompt_reboot_for_ostree
    fi
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    main "$@"
fi
