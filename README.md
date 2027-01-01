# Dotfiles

Declarative, single-command workstation setup and configuration for **Fedora Kinoite** (KDE Plasma OSTree).

## Features

- **Zero OS Layering**: Keeps the base OSTree image pristine; all userland tools run in userspace (`~/.local/bin`, `~/.nvm`, `~/.local/share/flatpak`).
- **Two Distinct Profiles**:
  - `setup.sh` (or `--dev`, default): Full developer workstation with CLI toolchain, AI agent environments, Git config & signing, and cloned repositories.
  - `setup.sh --desktop`: Zero-maintenance daily driver for family and friends with no dev tooling or interactive Git prompts.
- **Opinionated Core Desktop (Both Profiles)**:
  - Strict 2-bucket directory layout (`~/Documents` for long-term storage, `~/Downloads` for temporary/scratch files).
  - Spectacle screenshots and video screen recordings route automatically into `~/Downloads`.
  - Left auto-hiding panel (`dodgewindows`, 72px), `DarkestHour` wallpaper, and natural scrolling.
- **Automated Updates**: Systemd user service (`dotfiles-update.service`) running `updown --background` at login with a 23-hour idempotency guard.
- **Dropbox Backup (`rclone`)**: 2-hourly systemd user timer (`dt14-dropbox-mirror.timer`) running `dt14-dropbox-backup` to one-way sync `~/Documents` → `dropbox:dt14-documents` without a local `~/Dropbox` daemon.
- **Offline Media Backup (`restic`)**: Daily systemd user timer (`dt14-media-backup.timer`) running `dt14-backup --all-media` to back up `~/Documents` to encrypted `restic` repos on `DT14-BACKUP-*` removable media (no `rpm-ostree` or `sudo`).

## Quick Start

**Fresh machine (curl bootstrap):**

```bash
curl -fsSL https://raw.githubusercontent.com/DerekRoberts/dotfiles/main/setup.sh | bash
source ~/.bashrc
```

**Already cloned:**

```bash
~/Repos/dotfiles/setup.sh
source ~/.bashrc
```

**macOS:** these dotfiles configure bash, but the default login shell is zsh. Setup switches the login shell to `/bin/bash` (`chsh`, asks for your password) when run from a terminal; open a new terminal afterwards instead of sourcing `~/.bashrc`. If zsh ever sources the bashrc it stops with a hint rather than mangling the prompt. Apps keep the shell they got at login (and MDM can reset it), so setup also puts a small block at the top of `~/.zshrc` that replaces any interactive zsh in a terminal with `bash -l`; `zsh -c` is untouched, and `DOTFILES_STAY_ZSH=1 zsh` opts out.

**macOS (Apple Silicon):** no Homebrew. Setup needs the Xcode Command Line Tools (it starts their installer and exits if they are missing; re-run afterwards). CLI tools go to `~/.local/bin`; Python (`python3`) is installed with `uv`. Compose files run through `podman compose`, which uses the bundled `docker-compose` (no Docker needed), same as Linux. Podman is the one exception to `~/.local`: its VM helpers must be signed with hypervisor entitlements, which upstream ships only in Red Hat's notarized `.pkg`, so setup verifies that signature and installs it to `/opt/podman` (one sudo prompt), then creates and starts a `podman machine` (8 GiB, at most half of RAM) if none exists. `updown` keeps all of these current.

## Profiles & Presets

```bash
./setup.sh              # Full developer workstation (default)
./setup.sh --desktop    # Minimal desktop essentials for family/friends
./setup.sh --dev        # Explicit dev stack preset
./setup.sh --help       # Show usage and options
```

| Component / Feature | `--desktop` (Family & Friends) | `--dev` / Default (owner) |
|---|:---:|:---:|
| **Desktop Environment** (Spectacle $\to$ Downloads, Left Panel, Natural Scroll) | ✅ | ✅ |
| **Silent OS & App Updates** (`updown` via systemd) | ✅ | ✅ |
| **Essential Desktop Apps** (Chrome, VLC, Insync) | ✅ | ✅ |
| **Git Setup & SSH Commit Signing** (`git-setup.sh`) | ❌ *(Untouched)* | ✅ |
| **Global Git Hooks (gitleaks secret scanning)** | ❌ | ✅ |
| **Developer CLI Suite** (`gh`, `jq`, `gitleaks`, `shellcheck`, `actionlint`, `uv`, `docker-compose`, `oc`, `helm`; plus Podman and `python3` on Apple Silicon Macs) | ❌ | ✅ |
| **Podman VM on macOS** (points podman at the Podman installer pkg's VM helpers when it can't find its own, and creates and starts the `podman machine` VM with, or raises a stopped one to, 8 GiB, at most half of RAM, warning with the exact command when it can't; full `setup.sh`/`dev.sh` run only, not `--tools`) | ❌ | ✅ |
| **Node.js LTS** (via NVM) | ❌ | ✅ |
| **AI Assistants & Prompt Rules** (Claude Code, Grok Bot, Antigravity Hub) | ❌ | ✅ |
| **Drop-Down Terminal** (Yakuake) | ❌ | ✅ |
| **GitHub Work Repositories** (`~/Repos`) | ❌ | ✅ |


## Environment Variables

| Variable | Default | Purpose |
|----------|---------|---------|
| `UPDATE` | `0` | Set `UPDATE=1` to re-check GitHub CLI tools (`scripts/setup/dev.sh --tools`), `oc` and `helm` |
| `OC_VERSION` | `latest` | Override version tag for `oc` |
| `HELM_VERSION` | `latest` | Override version tag for `helm` (e.g. `v4.3.1`) |
| `DOTFILES_REPOS_FILE` | *(auto)* | Override repos file for `scripts/clone-repos.sh` (defaults to `~/Repos/brain/config/repos.txt`, `~/.config/dotfiles/repos.txt`, then `config/repos.txt`) |
| `BACKUP_LABEL_PREFIX` | `DT14-BACKUP` | Partition label prefix matched by `dt14-backup` and `dev.sh` |
| `BACKUP_MARKER_FILE` | `.dt14-backup-target` | Marker file required on backup target media |
| `BACKUP_NOTIFY_TITLE` | `dt14 media backup` / `dt14 Dropbox backup` | Desktop notification title for backup scripts |
| `GITIGNORE_URL` | `bcgov/quickstart-openshift` `.gitignore` | Upstream template fetched by `scripts/git-setup.sh` |

## AI Agent Guardrails

The rules live in one place each; this README links to them instead of restating them.

- **Policy:** [`config/instructions.md`](config/instructions.md) (Hard Stops, Ready checklist, Planning, Engineering; kept small so the combined always-loaded file is not truncated, with reference detail in the [`pr-workflow`](config/skills/pr-workflow/SKILL.md) skill), [`DerekRoberts/brain` `config/instructions.md`](https://github.com/DerekRoberts/brain/blob/main/config/instructions.md) (Portfolio & Bot Lanes, when `~/Repos/brain` is present), plus [`config/personal.md`](config/personal.md) for tone. Skills in [`config/skills/`](config/skills/) load on demand.
- **Reminder hook:** [`config/agent-guard/agent-guard.sh`](config/agent-guard/agent-guard.sh), installed as `~/.local/bin/agent-guard`. It denies the plain forms of the Hard Stops (merges, force-pushes, tags, comments, reviews, reopens, deletes, settings, secrets) and tells the agent to ask the user. It also denies `gh pr create` without an issue reference (`Closes #N`/`Refs #N`) unless prefixed `AGENT_GUARD_NO_ISSUE=1`. A reminder, not a sandbox. The rules read best as examples in [`scripts/test-agent-guard.sh`](scripts/test-agent-guard.sh). Claude Code is wired through `config/agent-guard/claude-hook.sh`; other tools can call `agent-guard shell "<command>" [cwd]` or `agent-guard mcp <tool> <args-json>` from their own pre-command hook.
- **Git hooks:** [`config/hooks/`](config/hooks/), installed to `~/.githooks`: gitleaks on pre-commit, no direct pushes to `main`/`master` on pre-push, and on commit-msg unwanted `Co-authored-by` trailers (AI tools and `*@users.noreply.github.com`) dropped plus `Generated with` lines blocked. Conventional Commits are enforced on **PR titles** where CI uses [`bcgov/actions/pr-validate`](https://github.com/bcgov/actions/tree/main/pr-validate), not on local commit subjects. Cloud agents do not install these hooks; paste the [`cloud-agent-kickoff`](config/skills/cloud-agent-kickoff/SKILL.md) standing block into every handoff (it links to [`config/instructions.md`](config/instructions.md) Hard Stops instead of restating hook-enforced rules).
- **Shell:** [`config/bashrc`](config/bashrc) unsets ambient `GITHUB_TOKEN`/`GH_TOKEN` for agents.

`scripts/setup/ai.sh` installs Claude Code via the official native installer (`https://claude.ai/install.sh`), concatenates `config/instructions.md`, `~/Repos/brain/config/instructions.md` (when present), and `config/personal.md` into `~/.local/share/dotfiles/instructions.md`, and installs it for each tool:

| Tool | Installed to | Docs |
| :--- | :--- | :--- |
| Antigravity | `~/.gemini/GEMINI.md` | |
| Claude Code | `~/.local/bin/claude` (self-updating native installer), `~/.claude/rules/dotfiles.md`, our skills linked into `~/.claude/skills/`, and the agent-guard hook merged into `~/.claude/settings.json` | [Setup](https://code.claude.com/docs/en/setup), [User-level rules](https://code.claude.com/docs/en/memory), [hooks](https://code.claude.com/docs/en/hooks), [skills](https://code.claude.com/docs/en/skills) |
| Kilo | managed block in `~/.config/kilo/AGENTS.md` (other content kept) | [Global instructions](https://kilo.ai/docs/customize/custom-instructions) |

Humans can bypass a hook in an emergency with `git commit --no-verify`, or a shell wrapper with the `command` builtin.

## Supply Chain & Trust Model

This repo's job is downloading and executing third-party software, and
`dotfiles-update.service` does it unattended at graphical login. That makes the
upstreams below part of the trusted computing base: compromise any one of them
and you get code execution on this machine at next login. What is verifiable is
verified; the rest is documented here rather than left implicit.

| Component | Integrity check | Notes |
| --- | --- | --- |
| `oc` | **sha256 verified** | Red Hat publishes `sha256sum.txt` per release; a mismatch aborts the install. |
| `helm` | **sha256 verified** | Downloaded from `get.helm.sh`, which publishes a `.sha256sum` per tarball; a missing checksum or a mismatch aborts the install. |
| `jq`, `gh`, `gitleaks`, `docker-compose`, `shellcheck`, `actionlint`, `uv` | TLS only | GitHub release assets, resolved from the `/releases/latest` redirect. No upstream checksums. Archives are rejected if their members are absolute, traversing, or link outside the extraction directory. |
| Grok Bot AppImage | User-supplied file | Copied from `~/Downloads/Grok_Bot_*.AppImage` (browser download from `https://x.ai/bot` / `https://cursor.com/download/bot`). No unauthenticated AppImage URL to pin. `.deb`/`.rpm` are unused on Kinoite. |
| Antigravity hub | TLS + URL anchored | URL scraped from the download page, must be under `storage.googleapis.com/antigravity-public/`; archive checked for path traversal. |
| Claude Code CLI | TLS only | Installed once via Anthropic's official native installer (`https://claude.ai/install.sh`) to `~/.local/bin/claude`; self-updates in the background. |
| Insync | TLS + URL anchored + digest | URL anchored to `cdn.insynchq.com`. **Insync ships unsigned RPMs** (no `SIGPGP`/`RSAHEADER`), so there is nothing to verify against a key. `rpmkeys --checksig` confirms the package's own digests, and the installed hash is recorded to `~/.local/share/dotfiles/insync.sha256`. |
| `nvm` | Pinned tag | Installer fetched at a resolved release tag, not `main`. |

Two other deliberate trade-offs:

* **AppImages extract instead of mounting.** Fedora 44 Atomic dropped FUSE 2
  (`libfuse.so.2`). Grok Bot rewrites its desktop file on launch to exec
  `~/.local/share/grok-bot/appimage` with no flags, and replaces that path
  with a symlink to the AppImage, so the session sets
  `APPIMAGE_EXTRACT_AND_RUN=1` in `~/.config/environment.d/appimage.conf`.
  It takes effect on the next login. The fallback `grok-bot.desktop` and the
  `grok-bot` terminal wrapper also pass `--no-sandbox` because the AppImage
  cannot use Chromium's SUID sandbox on Kinoite. That gives up renderer
  isolation: content rendered through those launch paths is less contained if a
  renderer bug is exploited.
  Grok Bot's own AppRun adds `--no-sandbox` only when user namespaces are
  unavailable, so the integrator's menu launcher keeps the sandbox when
  namespaces work.
* **`tpm-enroll.sh` binds to PCR 7 by default**, which measures Secure Boot
  state only — unlocking requires no secret from you, so someone with physical
  access and a kernel Secure Boot already trusts can have the TPM release the
  key. Harden with `TPM2_PIN=yes` (recommended) or `TPM2_PCRS=7+11` to also
  bind the booted kernel, which requires re-running after each kernel update.

## Dropbox Backup (`rclone`)

In `--dev` (default) mode, `setup.sh` installs `rclone` and `dt14-dropbox-backup` to `~/.local/bin/`, prompts to authorize the `dropbox:` remote (`rclone config create dropbox dropbox`), and enables `dt14-dropbox-mirror.timer` (every 2 hours, `Persistent=true`).

Linux only: on macOS, setup installs neither `rclone` nor the Dropbox backup.

- **Run now:** `systemctl --user start dt14-dropbox-mirror.service`
- **View log / status:** `tail -f ~/.local/share/dt14-backup/dropbox.log` or `systemctl --user status dt14-dropbox-mirror.service`
- **Live transfer progress:** `~/.local/bin/rclone sync ~/Documents dropbox:dt14-documents -P --exclude ".DS_Store"`
- **Check remote size:** `~/.local/bin/rclone size dropbox:dt14-documents`

## Offline Media Backup (`restic`)

In `--dev` (default) mode, `setup.sh` installs `restic` and `dt14-backup` to `~/.local/bin/`, prompts on first run to create `~/.config/restic/password` (`chmod 600`) and mark any attached `DT14-BACKUP-*` drive with `.dt14-backup-target`, and enables `dt14-media-backup.timer` (daily at `02:00`, `Persistent=true`). No `rpm-ostree` layering or `sudo` is required (`udisksctl` handles unprivileged mounting when an active user polkit session is present; the user systemd timer fires during an active login session and catches missed runs on next login).

Linux only: on macOS, setup installs neither `restic` nor the media backup.

Save a copy of your `~/.config/restic/password` passphrase in your password manager, label each target drive `DT14-BACKUP` (11-char exFAT max) or `DT14-BACKUP-SD` / `DT14-BACKUP-A` / `DT14-BACKUP-B` (`ext4`), and run the initial backup when ready (`~/.local/bin/dt14-backup --all-media` or `systemctl --user start --no-block dt14-media-backup.service`).

- **View log / status:** `tail -f ~/.local/share/dt14-backup/backup.log` or `systemctl --user status dt14-media-backup.service`

## Repository Structure

```
├── setup.sh                           # Main idempotent workstation setup
├── .github/workflows/ci.yml           # ShellCheck & integration tests
├── config/
│   ├── bashrc                         # Shell configuration (copied to ~/.config/dotfiles/bashrc)
│   ├── gitconfig                      # Global git include (copied to ~/.config/dotfiles/gitconfig)
│   ├── hooks/                         # Global git hooks (copied to ~/.githooks)
│   ├── instructions.md                # Unified AI agent instructions & guardrails
│   ├── personal.md                    # Personal tone & taste, appended to instructions.md
│   ├── skills/
│   │   ├── apply-maintenance-mode/    # Draft: take over an app, then maintenance mode
│   │   ├── ci-standards/              # CI and GitHub Actions authoring rules
│   │   ├── cloud-agent-kickoff/       # Standing wishes for cloud-agent handoffs
│   │   ├── derive-uat-checklist/      # UAT checklist and tests from app material
│   │   ├── handle-my-tasks/           # "Handle my tasks": Project 16 items built by Sonnet workers
│   │   ├── independent-review/        # Fresh reviewer reads the full diff before Ready
│   │   ├── podman-runner/             # Containerized execution & resource limits
│   │   ├── preflight/                 # Ground external prompts against reality
│   │   └── verify-against-brief/      # Check PRs against the brief before Ready
│   ├── kde/
│   │   └── user-places.xbel           # Dolphin sidebar bookmarks
│   ├── systemd/
│   │   ├── dotfiles-update.service     # User systemd service for updates
│   │   ├── dt14-dropbox-mirror.service # Oneshot rclone sync service
│   │   ├── dt14-dropbox-mirror.timer   # 2-hourly Dropbox backup timer
│   │   ├── dt14-media-backup.service   # Oneshot restic media backup service
│   │   ├── dt14-media-backup.timer     # Daily restic media backup timer
│   │   ├── kio-trash-sync.path         # Watches Trash dir for external/Flatpak changes
│   │   └── kio-trash-sync.service      # Syncs KDE trashrc empty status
│   └── repos.txt                      # Repositories cloned during dev setup
├── scripts/
│   ├── setup/                         # Modular setup subsystem scripts
│   │   ├── core.sh                    # Shell profiles, XDG dirs, systemd, Dolphin places & MIME defaults
│   │   ├── desktop.sh                 # KDE Plasma layout, panel, notifications & natural scrolling
│   │   ├── apps.sh                    # Application installers (Chrome, VLC, Yakuake, Insync)
│   │   └── dev.sh                     # Toolchains (jq, gh, uv, rclone, restic, nvm; `--tools` for CLIs only), AI assistants, oc, helm & repos
│   ├── lib.sh                         # Shared helpers: output, install_copy, download guards
│   ├── dt14-backup.sh                 # Encrypted restic backup of ~/Documents to DT14-BACKUP-* media
│   ├── dt14-dropbox-backup.sh         # One-way rclone sync of ~/Documents to dropbox:dt14-documents
│   ├── updown.sh                      # Workstation updater script (installed to ~/.local/bin/updown)
│   ├── clone-repos.sh                 # Idempotent repository cloner
│   ├── tpm-enroll.sh                  # Optional TPM2 disk unlock helper (see Supply Chain below)
│   ├── update-antigravity.sh          # Runtime updater for Antigravity Hub
│   └── git-setup.sh                   # Interactive git config & signing helper
```
