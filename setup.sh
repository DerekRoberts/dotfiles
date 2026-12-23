#!/bin/bash
#
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/DerekRoberts/dotfiles/main/setup.sh | bash
#   setup.sh --dev      # Full dev stack, non-interactive (default)
#   setup.sh --desktop  # Desktop essentials (Chrome + VLC + Insync minimal)
#   setup.sh --help     # Show usage

set -euo pipefail

# ── macOS prerequisite: Xcode Command Line Tools ─────────────────────────────
# /usr/bin/git, make and the compilers are stubs until the CLT are installed,
# so the clone below and every later git call would fail.

if [[ "$(uname -s)" == "Darwin" && "${1:-}" != "--help" && "${1:-}" != "-h" ]] \
    && ! xcode-select -p >/dev/null 2>&1; then
    echo "Xcode Command Line Tools are required (git, make, compilers)."
    xcode-select --install 2>/dev/null || true
    echo "Finish the installer dialog, then re-run this setup."
    exit 1
fi

# ── Bootstrap: self-location or curl/pipe clone ──────────────────────────────

SETUP_PATH="$(readlink -f "${BASH_SOURCE[0]:-}" 2>/dev/null || true)"

if [[ -n "$SETUP_PATH" && -f "$SETUP_PATH" ]]; then
    DOTFILES_DIR="$(cd "$(dirname "$SETUP_PATH")" && pwd)"
else
    DOTFILES_DIR="${DOTFILES_DIR:-$HOME/Repos/dotfiles}"
    DOTFILES_REPO="${DOTFILES_REPO:-https://github.com/DerekRoberts/dotfiles.git}"
    DOTFILES_BRANCH="${DOTFILES_BRANCH:-main}"

    if [[ "$(git -C "$DOTFILES_DIR" rev-parse --show-toplevel 2>/dev/null)" != "$DOTFILES_DIR" ]]; then
        echo "Cloning dotfiles to $DOTFILES_DIR..."
        mkdir -p "$(dirname "$DOTFILES_DIR")"
        command git clone --recurse-submodules -b "$DOTFILES_BRANCH" "$DOTFILES_REPO" "$DOTFILES_DIR"
    else
        echo "Updating dotfiles ($DOTFILES_BRANCH)..."
        command git -C "$DOTFILES_DIR" pull --ff-only origin "$DOTFILES_BRANCH" 2>/dev/null || true
        command git -C "$DOTFILES_DIR" submodule update --init --recursive 2>/dev/null || true
    fi
    exec bash "$DOTFILES_DIR/setup.sh" "$@"
fi

# ── Usage ─────────────────────────────────────────────────────────────────────

usage() {
    cat << EOF

Usage:
  setup.sh [OPTIONS]

Default (no flags): full dev stack, same as --dev.

Options:
  --dev       Full developer stack: Node LTS, CLI tools, Chrome, VLC, Yakuake, Insync,
              Antigravity hub, Cursor, Grok Bot, oc, Ponytail, GitHub MCP, and repositories
              (macOS: CLI tools, Python and podman-compose via uv, Podman + VM, repositories)
  --desktop   Minimal desktop essentials: Chrome, VLC, and Insync
  --ai        Configure AI assistant environment only (~/.gemini, ~/.agents/skills, Cursor, Ponytail, GitHub MCP)
  --help, -h  Show this help

Environment variables:
  UPDATE              Set UPDATE=1 to re-check GitHub CLI tools and oc
  OC_VERSION          Override oc version tag (default: latest)
EOF
}

# ── Main ─────────────────────────────────────────────────────────────────────

PROFILE="dev"
case "${1:-}" in
    --help|-h)
        usage
        exit 0
        ;;
    --ai)
        bash "$DOTFILES_DIR/scripts/setup/ai.sh"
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

# shellcheck source=scripts/lib.sh
. "$DOTFILES_DIR/scripts/lib.sh"

if is_macos; then
    echo "=== Bootstrapping Dotfiles (macOS) ==="
else
    echo "=== Bootstrapping Dotfiles (Fedora Kinoite) ==="
fi

# Layering Insync, removing base Firefox, and initial firewall hardening are the
# only privileged steps. Check all upfront so sudo is prompted at most once.
OSTREE_NEEDS_REBOOT=0
SUDO_REASONS=()
if is_linux; then
    if ! insync_is_live; then
        SUDO_REASONS+=("layer Insync via rpm-ostree (available after reboot)")
        OSTREE_NEEDS_REBOOT=1
    fi
    if base_firefox_is_present; then
        SUDO_REASONS+=("remove base Firefox RPM via rpm-ostree (effective after reboot)")
        OSTREE_NEEDS_REBOOT=1
    elif firefox_removal_staged; then
        OSTREE_NEEDS_REBOOT=1
    fi
    if firewall_needs_hardening; then
        SUDO_REASONS+=("set default firewalld zone to public (with kdeconnect, without ssh)")
    fi
elif [[ "$PROFILE" == "dev" ]] && podman_pkg_supported && ! podman_pkg_installed; then
    SUDO_REASONS+=("install Podman from Red Hat's signed .pkg to /opt/podman")
fi
if [[ "${#SUDO_REASONS[@]}" -gt 0 ]]; then
    echo "Prompting for sudo to:"
    printf '  - %s\n' "${SUDO_REASONS[@]}"
    sudo -v
    while true; do sudo -n true; sleep 60; kill -0 "$$" || exit; done 2>/dev/null &
fi
export DOTFILES_DEFER_REBOOT_PROMPT=1

# 1. Core system and shell profile wiring
bash "$DOTFILES_DIR/scripts/setup/core.sh" "--$PROFILE"

# 2. Desktop layout, system tray, natural scrolling & notifications
if is_linux; then
    bash "$DOTFILES_DIR/scripts/setup/desktop.sh" "--$PROFILE"
else
    info "Skipping KDE desktop configuration on macOS"
fi

# 3. Application installers
if is_linux; then
    bash "$DOTFILES_DIR/scripts/setup/apps.sh" "--$PROFILE"
else
    info "Skipping Flatpak/rpm-ostree app installers on macOS"
fi

# 4. Developer toolchains, AI assistants & repositories
if [[ "$PROFILE" == "dev" ]]; then
    echo "Profile: dev (full stack)"
    bash "$DOTFILES_DIR/scripts/setup/dev.sh"
else
    echo "Profile: desktop (essentials)"
fi

if command -v kbuildsycoca6 &>/dev/null; then
    kbuildsycoca6 --noincremental >/dev/null 2>&1 || true
fi

if command -v systemctl &>/dev/null && systemctl --user is-active plasma-plasmashell &>/dev/null; then
    systemctl --user restart plasma-plasmashell >/dev/null 2>&1 || true
fi

echo ""
echo "✅ Setup complete!"
if is_macos && [[ "$(macos_login_shell)" != "/bin/bash" ]]; then
    echo "   These dotfiles configure bash, but your login shell is $(macos_login_shell)."
    echo "   Run: chsh -s /bin/bash   (then open a new terminal)"
elif is_macos && [[ "${SHELL##*/}" != "bash" ]]; then
    echo "   Login shell is now bash: open a new terminal"
else
    echo "   Run: source ~/.bashrc   (or restart terminal)"
fi
if is_linux && [[ -f "$DOTFILES_DIR/scripts/tpm-enroll.sh" ]]; then
    echo "   Optional: To enable TPM 2.0 LUKS auto-unlock, run:"
    echo "             $DOTFILES_DIR/scripts/tpm-enroll.sh"
fi
if [[ "$OSTREE_NEEDS_REBOOT" -eq 1 ]]; then
    prompt_reboot_for_ostree
fi
