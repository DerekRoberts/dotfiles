#!/usr/bin/env bash
# ai.sh — AI assistant environments, instructions, skills & MCP configurations
#
# Usage:
#   scripts/setup/ai.sh
#   scripts/setup/ai.sh --help

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOTFILES_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

# ── Helpers ──────────────────────────────────────────────────────────────────

# shellcheck source=scripts/lib.sh
. "$DOTFILES_DIR/scripts/lib.sh"

# ── AI Instructions & Skills ─────────────────────────────────────────────────

# Write src to a file setup owns outright, with an optional header first.
install_rules_file() {
    local src="$1" dest="$2" header="${3:-}" tmp
    mkdir -p "${dest%/*}"
    tmp="$(mktemp "${dest}.XXXXXX")"
    printf '%s' "$header" > "$tmp"
    cat "$src" >> "$tmp"
    chmod 644 "$tmp"
    mv -f "$tmp" "$dest"
    success "Installed ${dest/#$HOME/\~}"
}

# Put src between markers in a shared file, keeping anything else in it.
install_managed_block() {
    local src="$1" dest="$2" tmp
    mkdir -p "${dest%/*}"
    touch "$dest"
    tmp="$(mktemp "${dest}.XXXXXX")"
    {
        sed '/^<!-- dotfiles:begin/,/^<!-- dotfiles:end -->/d' "$dest"
        echo '<!-- dotfiles:begin (managed by dotfiles setup; edit config/instructions.md) -->'
        cat "$src"
        echo '<!-- dotfiles:end -->'
    } > "$tmp"
    chmod 644 "$tmp"
    mv -f "$tmp" "$dest"
    success "Updated managed block in ${dest/#$HOME/\~}"
}

install_ai_wiring() {
    section "AI Assistant Instructions & Skills"

    # Shared rules plus portfolio/bot-lane rules (when ~/Repos/brain is present)
    # and the personal layer (config/personal.md), as one file that every AI tool
    # below receives.
    local INSTRUCTIONS_FILE="$HOME/.local/share/dotfiles/instructions.md"
    local BRAIN_INSTRUCTIONS="${BRAIN_INSTRUCTIONS:-$HOME/Repos/brain/config/instructions.md}"
    mkdir -p "${INSTRUCTIONS_FILE%/*}"
    cat "$DOTFILES_DIR/config/instructions.md" > "$INSTRUCTIONS_FILE"
    if [[ -f "$BRAIN_INSTRUCTIONS" ]]; then
        printf '\n' >> "$INSTRUCTIONS_FILE"
        cat "$BRAIN_INSTRUCTIONS" >> "$INSTRUCTIONS_FILE"
    fi
    if [[ -f "$DOTFILES_DIR/config/personal.md" ]]; then
        printf '\n' >> "$INSTRUCTIONS_FILE"
        cat "$DOTFILES_DIR/config/personal.md" >> "$INSTRUCTIONS_FILE"
    fi
    info "Configuring Antigravity global instructions and skills..."
    mkdir -p "$HOME/.gemini/config" "$HOME/.gemini/antigravity" "$HOME/.agents/skills"
    chmod 700 "$HOME/.gemini" "$HOME/.gemini/config"
    if [[ -f "$INSTRUCTIONS_FILE" ]]; then
        local tmp_file
        tmp_file="$(mktemp "$HOME/.gemini/GEMINI.md.XXXXXX")"
        cp -f "$INSTRUCTIONS_FILE" "$tmp_file"
        chmod 644 "$tmp_file"
        mv -f "$tmp_file" "$HOME/.gemini/GEMINI.md"
        success "Installed ~/.gemini/GEMINI.md"
    fi

    if [[ -d "$DOTFILES_DIR/config/skills" ]] \
        && command -v git &>/dev/null \
        && [[ -f "$DOTFILES_DIR/.gitmodules" ]] \
        && [[ "$(git -C "$DOTFILES_DIR" rev-parse --show-toplevel 2>/dev/null)" == "$DOTFILES_DIR" ]]; then
        git -C "$DOTFILES_DIR" submodule update --init --recursive 2>/dev/null || true
    fi

    local claude_skills="$HOME/.claude/skills"
    mkdir -p "$claude_skills"

    local BRAIN_SKILLS_DIR="${BRAIN_SKILLS_DIR:-$HOME/Repos/brain/skills}"
    local skills_src skill_dir skill_name target_dir tmp_dir backup_dir
    for skills_src in "$DOTFILES_DIR/config/skills" "$BRAIN_SKILLS_DIR"; do
        [[ -d "$skills_src" ]] || continue
        for skill_dir in "$skills_src"/*; do
            [[ -d "$skill_dir" ]] || continue
            skill_name="$(basename "$skill_dir")"
            if [[ -z "$(ls -A "$skill_dir" 2>/dev/null)" ]]; then
                warn "Skill directory $skill_name is empty — skipping"
                continue
            fi
            target_dir="$HOME/.agents/skills/$skill_name"
            tmp_dir="$(mktemp -d "$HOME/.agents/skills/.${skill_name}.XXXXXX")"
            if cp -a "$skill_dir/." "$tmp_dir"; then
                backup_dir="${tmp_dir}.old"
                if [[ -e "$target_dir" || -L "$target_dir" ]]; then
                    mv "$target_dir" "$backup_dir"
                fi
                if mv "$tmp_dir" "$target_dir"; then
                    rm -rf "$backup_dir"
                else
                    [[ -e "$backup_dir" || -L "$backup_dir" ]] && mv "$backup_dir" "$target_dir"
                    rm -rf "$tmp_dir"
                    warn "Failed to install skill $skill_name"
                    continue
                fi
            else
                rm -rf "$tmp_dir"
                warn "Failed to copy skill $skill_name"
                continue
            fi

            # Claude Code reads personal skills from ~/.claude/skills/<name> and follows
            # symlinks, so link each of our skills to the one real copy. Anything else
            # in that directory (including synced/, which claude.ai owns) is left alone.
            if [[ -e "$claude_skills/$skill_name" && ! -L "$claude_skills/$skill_name" ]]; then
                warn "$claude_skills/$skill_name is a real directory — leaving it alone"
            else
                ln -sfn "$target_dir" "$claude_skills/$skill_name"
            fi
        done
    done
    success "AI skills installed and linked (~/.agents/skills, ~/.claude/skills)"

    # Both Antigravity lookup paths point at the one real skills directory.
    # Link directly rather than chaining, so neither can become a cycle.
    local link
    for link in "$HOME/.gemini/config/skills" "$HOME/.gemini/antigravity/skills"; do
        if [[ -d "$link" && ! -L "$link" ]]; then
            warn "$link is a real directory — leaving it alone"
            continue
        fi
        ln -sfn "$HOME/.agents/skills" "$link"
    done

    # Tool user-level rules locations (see README for doc links).
    install_rules_file "$INSTRUCTIONS_FILE" "$HOME/.claude/rules/dotfiles.md"
    install_managed_block "$INSTRUCTIONS_FILE" "$HOME/.config/kilo/AGENTS.md"
}

# ── Agent Guard ──────────────────────────────────────────────────────────────

# Tool-neutral Hard Stops check (~/.local/bin/agent-guard).
install_agent_guard() {
    section "Agent Guard"

    local src="$DOTFILES_DIR/config/agent-guard"
    install_copy "$src/agent-guard.sh" "$HOME/.local/bin/agent-guard"
    success "Installed agent-guard → $HOME/.local/bin/agent-guard"
}

# ── Claude Code CLI ──────────────────────────────────────────────────────────

install_claude_code() {
    section "Claude Code CLI"

    if command -v claude &>/dev/null || [[ -x "$HOME/.local/bin/claude" ]]; then
        success "Claude Code already installed"
        return 0
    fi

    if ! command -v curl &>/dev/null; then
        warn "curl not found — skipping Claude Code install"
        return 0
    fi

    info "Installing Claude Code via official native installer..."
    local tmp_script
    tmp_script="$(mktemp "${TMPDIR:-/tmp}/claude-install.XXXXXX")"
    if curl -fsSL --connect-timeout 10 --max-time 60 --retry 2 "https://claude.ai/install.sh" -o "$tmp_script" \
        && [[ -s "$tmp_script" ]]; then
        if bash "$tmp_script"; then
            if command -v restorecon &>/dev/null && [[ -e "$HOME/.local/bin/claude" ]]; then
                restorecon "$HOME/.local/bin/claude" 2>/dev/null || true
            fi
            success "Claude Code installed (~/.local/bin/claude)"
        else
            warn "Claude Code installer exited with an error"
        fi
    else
        warn "Failed to download Claude Code installer (https://claude.ai/install.sh)"
    fi
    rm -f "$tmp_script"
}

# ── GitHub MCP Server ────────────────────────────────────────────────────────

write_github_mcp_config() {
    local config_file="$1"
    local mcp_cmd="$2"

    mkdir -p "$(dirname "$config_file")"
    chmod 700 "$(dirname "$config_file")"
    if [[ ! -s "$config_file" ]]; then
        echo '{"mcpServers": {}}' > "$config_file"
    fi

    local tmp_file
    tmp_file="$(mktemp "$(dirname "$config_file")/mcp.XXXXXX")"

    if jq --arg cmd "$mcp_cmd" \
        '.mcpServers.github = {"command": $cmd}' \
        "$config_file" > "$tmp_file"; then
        chmod 600 "$tmp_file"
        mv -f "$tmp_file" "$config_file"
    else
        rm -f "$tmp_file"
        warn "Failed to write GitHub MCP config"
        return 1
    fi
}

setup_github_mcp() {
    section "GitHub MCP Server (Antigravity / Gemini)"

    local config_dir="$HOME/.gemini/config"
    local config_file="$config_dir/mcp_config.json"
    local mcp_cmd="$HOME/.local/share/dotfiles/bin/mcp-github"

    install_copy "$DOTFILES_DIR/scripts/mcp-github.sh" "$mcp_cmd"

    if ! command -v gh &>/dev/null; then
        warn "GitHub CLI ('gh') is not installed — MCP wrapper configured, run 'gh auth login' after installing gh."
    elif [[ -z "$(unset GITHUB_TOKEN GH_TOKEN; gh auth token --hostname github.com 2>/dev/null || true)" ]]; then
        warn "No active GitHub CLI login found — MCP wrapper configured, run 'gh auth login' before using GitHub MCP."
    fi

    mkdir -p "$HOME/.gemini" "$config_dir"
    chmod 700 "$HOME/.gemini" "$config_dir"
    if write_github_mcp_config "$config_file" "$mcp_cmd"; then
        success "GitHub MCP Server configured at $config_file (tokenless wrapper: $mcp_cmd)"
    fi
}

# Claude Code adapter: PreToolUse on Bash and GitHub MCP tools, merged into
# ~/.claude/settings.json so everything else in it survives. onFailure "block"
# makes a missing or crashing hook stop the call instead of waving it through.
install_claude_hook() {
    section "Claude Code Agent Guard"

    local src="$DOTFILES_DIR/config/agent-guard/claude-hook.sh"
    local dest_hook="$HOME/.claude/hooks/agent-guard.sh"
    local settings="$HOME/.claude/settings.json"

    if ! command -v jq &>/dev/null; then
        warn "jq not found — skipping the Claude Code hook"
        return 0
    fi
    install_copy "$src" "$dest_hook"
    [[ -s "$settings" ]] || echo '{}' > "$settings"

    local tmp_file
    tmp_file="$(mktemp "${settings}.XXXXXX")"
    if jq --arg cmd "$dest_hook" '
        .hooks = ((.hooks // {})
            | .PreToolUse = (((.PreToolUse // []) | map(select(((.hooks // []) | map(.command)) | index($cmd) | not)))
                + [{matcher: "Bash|mcp__.*github.*",
                    hooks: [{type: "command", command: $cmd, timeout: 10, onFailure: "block"}]}]))
        ' "$settings" > "$tmp_file"; then
        chmod 600 "$tmp_file"
        mv -f "$tmp_file" "$settings"
        success "Claude Code hook installed → ${settings/#$HOME/\~}"
    else
        rm -f "$tmp_file"
        warn "Failed to merge the Claude Code hook into $settings"
        return 1
    fi
}

# ── Main ─────────────────────────────────────────────────────────────────────

usage() {
    cat << EOF
Usage:
  scripts/setup/ai.sh [OPTIONS]

Configures AI assistant environments, Claude Code CLI, prompt instructions,
agent skills, agent-guard, and GitHub MCP server.

Options:
  --help, -h   Show this help
EOF
}

main() {
    case "${1:-}" in
        --help|-h)
            usage
            exit 0
            ;;
        "")
            ;;
        *)
            echo "Unknown option: $1" >&2
            usage >&2
            exit 1
            ;;
    esac

    echo "=== Configuring AI Assistant Environment ==="
    install_claude_code
    install_ai_wiring
    install_agent_guard
    install_claude_hook
    setup_github_mcp
    success "AI assistant configuration complete"
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    main "$@"
fi
