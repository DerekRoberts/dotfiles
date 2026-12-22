---
name: handle-my-tasks
description: >-
  Use when the user says "handle my tasks", "work the board", "work my queue"
  or similar. Picks items from tracked queues in priority order (bcgov
  Project 16, then MinionTech Project 1; excluding DerekRoberts/brain and
  DerekRoberts/dotfiles unless explicitly asked) and has Sonnet worker
  subagents build them as PRs, while this session (Opus) plans, checks and
  reports. Add "dry run" to only list what it would pick.
---

> Installed by `scripts/setup/ai.sh`. This skill holds the procedure only; the rules live in `~/Repos/brain` and are read live each run, never copied here.

## Run

1. **Read the rules first.** Read `~/Repos/brain/config/instructions.md` (Bot Lanes: pick order, claiming, Active, Waiting), `~/Repos/brain/repo-rules.md` (role per repo), and `~/Repos/brain/bots/project-queue.md`, and verify `~/Repos/brain/scripts/queue-next.sh` is present and executable. If any is missing, stop and say so.
2. **Pick candidates via script.** Capture stdout and exit status so exit `1` does not abort under `set -e`:
   ```bash
   rc=0; out="$(~/Repos/brain/scripts/queue-next.sh --json --all)" || rc=$?
   ```
   (Use `--json --limit N` only when skipping later tiers and `.skipped` reporting.) `queue-next.sh` handles priority order (Tier 1 `bcgov` Project 16 `Next` top-down, or `Backlog` when `Next` is empty → Tier 2 `MinionTech` Project 1 `Next` top-down, or `Backlog` when `Next` is empty; `DerekRoberts/brain` and `DerekRoberts/dotfiles` are excluded unless explicitly asked), unlisted / Role 3 / archived filtering, live open-PR / branch claim checks, and returns board `item_id`s. Exit `0` = picks found; `1` = `.picks` empty (still run Step 3 on `.skipped` for continuable existing work before Step 4 in both normal and `dry run` modes, stopping cleanly only if none qualify); `2`/`3` = usage/API/config error (stop and report).
3. **Done-state, role-scope & existing-work check (judgment only).** First check `.skipped` for any open-PR/branch claim owned by the user/bots or clearly abandoned that Bot Lanes' existing-work rule says to continue, then walk `.picks` in order until you fill up to the Step 4 cap. For every candidate (both continuable `.skipped` claims and `.picks`), run `gh issue view` to confirm the issue has a clear done state (the user, not you, supplies a missing brief), does not need the maintainer's decision, and (for Role `2 Maintain` repos in `repo-rules.md`) stays within allowed maintenance work; skip and record the reason for any failing check, then advance.
4. **Cap.** Take at most 2 eligible items per run unless the user names more. If the user said "dry run", stop here: list each pick and each skip (both `.skipped` from the script and any Step 3 skips) with its reason.
5. **Delegate.** Spawn one worker per item with the Agent tool: `model: "sonnet"`, `isolation: "worktree"`, in parallel. Each prompt must stand alone (workers do not see this chat): issue link and body, repo role and scope, the done state, the path `~/Repos/dotfiles/config/instructions.md` and `~/Repos/brain/config/instructions.md` to follow (including `verify-against-brief` and `independent-review` with `Independent review: <head-sha>` in the PR body before Ready), and the required return: PR link plus the three-line summary (What changes / What could go wrong / How it was verified). Do not read repos or run tests in this session.
6. **Check each result live.** Run `~/Repos/brain/scripts/ready-check.sh --watch <owner/repo> <PR>` (required for Ready status, `Independent review: <head-sha>` verification, and the Step 7 `Active` card-move guard) and check `gh pr view` / diff against the issue's original ask, not the worker's report. Send fixes back to the worker; never report a PR ready from the worker's word.
7. **Card.** When a PR for a board-tracked item (`bcgov` Project 16 or `MinionTech` Project 1) meets the Core ready rule, make sure its card (`item_id` from `queue-next.sh`, or look it up via `gh project item-list` if null) is in `Active` (move it with `gh project item-edit` if automation has not).
8. **Report.** Answer first: what you picked, what you skipped and why. Then per PR: full link and the three lines. End with the human-only steps (merges, anything blocked).
