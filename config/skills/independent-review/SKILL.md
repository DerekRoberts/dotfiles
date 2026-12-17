---
name: independent-review
description: >-
  Before marking any PR Ready, have a fresh reviewer (a separate agent or
  subagent, not the one that wrote the change) read the full diff. Small
  findings are fixed in the same PR; only real scope creep is flagged.
  Findings are never posted as PR comments.
---

> This file lives in `DerekRoberts/dotfiles` at `config/skills/independent-review/`. `scripts/setup/ai.sh` copies every directory under `config/skills/` into `~/.agents/skills/` (and links them for Claude Code). If a skill loader is not available, read this file from that path or from `~/Repos/dotfiles/config/skills/independent-review/SKILL.md`.

# Independent review before Ready

Follow this skill before marking any PR Ready, after the author believes the change is complete. This is a judgment pass on the diff. It does not replace `verify-against-brief` (brief checks and, for high-stakes PRs, existing scanners and tests) or the PR Review Threads rule (handling comments already on the PR).

## Who reviews

- The reviewer must be a separate agent or subagent from the one that wrote the change. The author must not review their own diff.
- The reviewer reads the full current diff and the **original ask or brief** verbatim (the author must include it in the handoff, or for work without one, the goal and done criteria recorded before editing) — never a paraphrased checklist or pre-justified implementation summary. If the handoff omits the verbatim ask/goal or steers the reviewer toward the author's choices, the reviewer **rejects the review** until given the raw ask and `git diff` alone.

## What to check

- Correctness: the change does what the brief or ask requires, and nothing obviously broken.
- Edge cases and failure modes: likely, costly, or silent failures (see Implementation Discipline), including races, skipped paths, already-exists cases, and dry-run/rehearsal side effects (e.g., failure notifiers or issue creators firing when `dry_run` is `"true"`).
- Safety: no secrets, no unsafe defaults, and no weaker Hard Stops or production safeguards.
- Fit with the stated goal (no unrequested changes): every modified line — including existing settings like `runs-on`, `timeout-minutes`, or unrelated config — must trace to the original ask. Flag unrequested edits to existing values and any missed part of the ask.
- No redundant defaults: compare action/config inputs **added or changed by the PR** against the target `action.yml` or schema defaults, and flag only those where omitting the input preserves behavior.

## What to do with findings

- Small findings (including any unrequested diff line, redundant changed/added default, or dry-run side effect) are **blocking** — never wave them through as "minor" or "non-blocking". Fix them in the same PR; do not open an issue or send them to triage.
- Flag only real scope creep (a change that does not belong in this PR) to the user in chat, and leave it out of the PR.
- Never post reviewer findings as PR comments, reviews, or review threads. Report them in chat (to the author agent or the user). Comments that other bots already posted on the PR are still handled by the PR Review Threads rule; this pass does not add more.
- After any fix commit is pushed, a reviewer separate from the author reads the full current diff again (do not rely on the earlier review). The PR is not Ready until CI is green again and every finding is either fixed and confirmed in that re-read or flagged as scope creep.
- Record `Independent review: <head-sha>` (at least the 7-char short SHA of the reviewed head commit) in the PR body only after the final head commit passes that review (and update it after any post-fix re-read). `~/Repos/brain/scripts/ready-check.sh` rejects PRs whose marker is missing or stale.
