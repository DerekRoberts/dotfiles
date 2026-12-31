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

    if [[ -d "$DOTFILES_DIR/config/skills" ]]; then
        if command -v git &>/dev/null && [[ -f "$DOTFILES_DIR/.gitmodules" ]] && [[ "$(git -C "$DOTFILES_DIR" rev-parse --show-toplevel 2>/dev/null)" == "$DOTFILES_DIR" ]]; then
            git -C "$DOTFILES_DIR" submodule update --init --recursive 2>/dev/null || true
        fi

        for skill_dir in "$DOTFILES_DIR/config/skills"/*; do
            [[ -d "$skill_dir" ]] || continue
            if [[ -z "$(ls -A "$skill_dir" 2>/dev/null)" ]]; then
                warn "Skill directory $(basename "$skill_dir") is empty — skipping"
                continue
            fi
            local skill_name; skill_name="$(basename "$skill_dir")"
            local target_dir="$HOME/.agents/skills/$skill_name"
            local tmp_dir
            tmp_dir="$(mktemp -d "$HOME/.agents/skills/.${skill_name}.XXXXXX")"
            if cp -a "$skill_dir/." "$tmp_dir"; then
                local backup_dir="${tmp_dir}.old"
                if [[ -e "$target_dir" || -L "$target_dir" ]]; then
                    mv "$target_dir" "$backup_dir"
                fi
                if mv "$tmp_dir" "$target_dir"; then
                    rm -rf "$backup_dir"
                else
                    [[ -e "$backup_dir" || -L "$backup_dir" ]] && mv "$backup_dir" "$target_dir"
                    rm -rf "$tmp_dir"
                    warn "Failed to install skill $skill_name"
                fi
            else
                rm -rf "$tmp_dir"
                warn "Failed to copy skill $skill_name"
            fi
        done
        success "AI skills installed"
    fi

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

    # Claude Code reads personal skills from ~/.claude/skills/<name> and follows
    # symlinks, so link each of our skills to the one real copy. Anything else
    # in that directory (including synced/, which claude.ai owns) is left alone.
    local claude_skills="$HOME/.claude/skills" name
    mkdir -p "$claude_skills"
    for skill_dir in "$DOTFILES_DIR/config/skills"/*; do
        [[ -d "$skill_dir" ]] || continue
        name="$(basename "$skill_dir")"
        [[ -d "$HOME/.agents/skills/$name" ]] || continue
        if [[ -e "$claude_skills/$name" && ! -L "$claude_skills/$name" ]]; then
            warn "$claude_skills/$name is a real directory — leaving it alone"
            continue
        fi
        ln -sfn "$HOME/.agents/skills/$name" "$claude_skills/$name"
    done
    success "Claude Code skills linked (~/.claude/skills)"

    # Global Cursor instructions: user-scoped local plugin only (not per-checkout).
    local CURSOR_USER_DIR="$HOME/.config/Cursor/User"
    if is_macos; then
        CURSOR_USER_DIR="$HOME/Library/Application Support/Cursor/User"
    fi
    if [[ -f "$INSTRUCTIONS_FILE" ]]; then
        info "Configuring Cursor instructions..."
        install_cursor_global_instructions "$INSTRUCTIONS_FILE"
        success "Cursor instructions installed (~/.cursor/plugins/local/dotfiles)"
    fi

    # Other tools' user-level rules locations (see README for doc links).
    install_rules_file "$INSTRUCTIONS_FILE" "$HOME/.claude/rules/dotfiles.md"
    install_managed_block "$INSTRUCTIONS_FILE" "$HOME/.config/kilo/AGENTS.md"

    info "Configuring Cursor default workspace paths and update settings..."
    local CURSOR_SETTINGS="$CURSOR_USER_DIR/settings.json"
    mkdir -p "$CURSOR_USER_DIR"
    if [[ ! -s "$CURSOR_SETTINGS" ]]; then
        echo "{}" > "$CURSOR_SETTINGS"
    fi
    # Parse JSONC string-aware (preserving URLs/strings with //), merge settings, and write back formatted JSON
    local tmp_file
    tmp_file="$(mktemp "${CURSOR_SETTINGS%/*}/settings.XXXXXX")"
    local manage_cursor_updates="0"
    if is_linux; then
        manage_cursor_updates="1"
    fi
    if python3 -c '
import json, re, sys

settings_path, out_path, manage_updates = sys.argv[1], sys.argv[2], sys.argv[3] == "1"
try:
    with open(settings_path, "r", encoding="utf-8") as f:
        text = f.read()
except FileNotFoundError:
    text = "{}"

# Strip comments (single-line and multi-line) while preserving quoted strings
text = re.sub(r"(\"(?:\\.|[^\"\\])*\")|//[^\r\n]*|/\*[\s\S]*?\*/", lambda m: m.group(1) or "", text)
# Strip trailing commas before closing braces/brackets while preserving quoted strings
text = re.sub(r"(\"(?:\\.|[^\"\\])*\")|,\s*([\]}])", lambda m: m.group(1) or m.group(2), text)

data = json.loads(text) if text.strip() else {}
data.update({
    "git.defaultCloneDirectory": "~/Repos",
    "files.dialog.defaultPath": "~/Repos",
})
if manage_updates:
    data["update.mode"] = "none"

with open(out_path, "w", encoding="utf-8") as f:
    json.dump(data, f, indent=4)
    f.write("\n")
' "$CURSOR_SETTINGS" "$tmp_file" "$manage_cursor_updates"; then
        mv -f "$tmp_file" "$CURSOR_SETTINGS"
        success "Cursor default project paths and update settings configured"
    else
        rm -f "$tmp_file"
        warn "Failed to update Cursor settings"
        return 1
    fi
}

# ── Agent Guard ──────────────────────────────────────────────────────────────

# Tool-neutral Hard Stops check (~/.local/bin/agent-guard) plus the Cursor
# adapter. Merges our entries into ~/.cursor/hooks.json so other hooks survive.
install_agent_guard() {
    section "Agent Guard"

    local src="$DOTFILES_DIR/config/agent-guard"
    install_copy "$src/agent-guard.sh" "$HOME/.local/bin/agent-guard"
    success "Installed agent-guard → $HOME/.local/bin/agent-guard"

    if ! command -v jq &>/dev/null; then
        warn "jq not found — skipping the Cursor adapter"
        return 0
    fi
    local dest_json="$HOME/.cursor/hooks.json"
    install_copy "$src/cursor-hook.sh" "$HOME/.cursor/hooks/agent-guard.sh"
    [[ -s "$dest_json" ]] || echo '{"version": 1, "hooks": {}}' > "$dest_json"

    local tmp_file
    tmp_file="$(mktemp "$HOME/.cursor/hooks.XXXXXX")"
    if jq --slurpfile ours "$src/cursor-hooks.json" '
        .version = 1
        | .hooks = reduce ($ours[0].hooks | to_entries[]) as $e ((.hooks // {});
            .[$e.key] = (((.[$e.key] // []) | map(select(.command != $e.value[0].command))) + $e.value))
        ' "$dest_json" > "$tmp_file"; then
        chmod 644 "$tmp_file"
        mv -f "$tmp_file" "$dest_json"
        success "Cursor adapter installed → $dest_json"
    else
        rm -f "$tmp_file"
        warn "Failed to merge Cursor hooks into $dest_json"
        return 1
    fi
}

# ── Ponytail Plugin & Rules ──────────────────────────────────────────────────

install_ponytail() {
    section "Ponytail (Lazy Senior Dev)"

    # Pinned to a commit: this file becomes standing instructions for every
    # agent session, so it must not change under us when upstream moves main.
    # Bump PONYTAIL_REF deliberately after reading the diff.
    local PONYTAIL_REF="2ed6c52c9d7e5e56942508591085fd45dea277d3"

    info "Configuring Ponytail for Cursor..."
    local CURSOR_RULES_DIR="$HOME/.cursor/rules"
    mkdir -p "$CURSOR_RULES_DIR"
    if [[ -f "$CURSOR_RULES_DIR/ponytail.mdc" ]]; then
        success "Cursor rule already present"
    else
        local PONYTAIL_URL="https://raw.githubusercontent.com/DietrichGebert/ponytail/${PONYTAIL_REF}/.cursor/rules/ponytail.mdc"
        if curl -fsSL "$PONYTAIL_URL" -o "$CURSOR_RULES_DIR/ponytail.mdc.tmp" \
            && [[ -s "$CURSOR_RULES_DIR/ponytail.mdc.tmp" ]]; then
            mv -f "$CURSOR_RULES_DIR/ponytail.mdc.tmp" "$CURSOR_RULES_DIR/ponytail.mdc"
            success "Cursor rule downloaded to $CURSOR_RULES_DIR/ponytail.mdc"
        else
            rm -f "$CURSOR_RULES_DIR/ponytail.mdc.tmp"
            warn "Failed to download Cursor rule"
        fi
    fi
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
# Also turns off the attribution Claude Code adds to commits and PRs by default.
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
        | .attribution = {commit: "", pr: "", sessionUrl: false}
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

Configures AI assistant environments, prompt instructions, agent skills,
agent-guard, Ponytail plugin/rules, and GitHub MCP server.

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
    install_ai_wiring
    install_agent_guard
    install_claude_hook
    install_ponytail
    setup_github_mcp
    success "AI assistant configuration complete"
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    main "$@"
fi
