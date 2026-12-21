---
name: pr-workflow
description: >-
  Reference detail behind the Ready checklist in config/instructions.md: PR
  body format, issue linking, holds, trivial and self-started PRs, CI coverage
  for changed workflow jobs, review threads, issue creation and board routing,
  and bot-to-bot briefs. Use when opening or editing a PR, creating or routing
  an issue, writing a brief for another bot, deciding whether a change can skip
  the implementer handoff, or placing a hold.
---

> This file lives in `DerekRoberts/dotfiles` at `config/skills/pr-workflow/`. `scripts/setup/ai.sh` copies every directory under `config/skills/` into `~/.agents/skills/`. It holds the reference detail moved out of the always-loaded `config/instructions.md`; the Hard Stops and the Ready checklist there win on any conflict.

## PR body

- First sentence: the problem the PR solves.
- Then three plain lines: What changes / What could go wrong / How it was verified.
- Issue link: `Closes #<num>` only for an issue you were given and the PR fully resolves; `Refs #<num>` for partial work or a related issue. `agent-guard` denies `gh pr create` when the command (or its `--body-file`) has no `Closes`/`Fixes`/`Resolves`/`Refs #<num>`, `owner/repo#<num>`, or issue URL. When there is genuinely no issue (a trivial PR), prefix the command with `AGENT_GUARD_NO_ISSUE=1`.
- Links in bodies and chat are bare URLs or markdown links, never in backticks (backticked URLs are not clickable).
- When a PR is urgent or blocks other work, put a `Merge now` line with the link and one reason at the top of the hand-off.
- Squash merge adds a co-author when the commit author email differs from the merger's, so set the commit identity before the first commit.

## Holds

Other admins use these repos, so a hold goes at the top of the PR description as `ON HOLD: <condition or ETA>`. Don't push to or list for review a held PR until its condition is met.

## Trivial PRs

Trivial PRs may skip the implementer handoff and be opened directly:

- Docs/prose only, or verifiable data (a pinned SHA, a version number with the source cited). Single file, small diff (roughly under 20 lines changed).
- No behaviour change: no code, workflows, scripts, tests, or infra config.
- Anything needing tests, a build, or judgement about behaviour goes to an implementer via an issue.
- Any repo the maintainer has write access to, including work (`bcgov`) repos: every PR is reviewed by the maintainer before merge (confirmed 2026-12-05). Unlisted and archived repos still get no work.
- Verify by reading the branch back and diffing before opening the PR.

Self-started PRs are fine when judged appropriate (especially small, reversible fixes); filing an issue is the default when deferring work for later triage, so chat is not overloaded. The maintainer's review is the merge gate.

## CI coverage for changed workflows

A PR that changes a workflow or job needs PR CI to have run that job path (use a PR dry-run or rehearse mode for jobs that normally run only on `main` or dispatch). If path filters skip it, fix the trigger, or push a temporary trigger and remove it before Ready, then confirm the removal leaves the tested job's inputs unchanged or re-run it on the final head.

## Review threads

Automated reviews take 2–5 minutes to post, so check after CI. Handle every thread per Hard Stops (Closing and reviews): fix, resolve, or dismiss with one factual line. Fixed means pushed with tests passing. Report each dismissal and its reason to the user in chat.

## Issues

- Bot-created issues for Project 16 repos go to its `New` column (Vexilon uses its MinionTech board). No `idea` label.
- Discuss closing an issue with the user first: the user is not always allowed to close it.
- `DerekRoberts/brain` and `DerekRoberts/dotfiles` have no Project board and are excluded from automated queues; work their issues only when explicitly asked.

## Working between bots

- Briefs state the goal, why it matters, the guardrails (Hard Stops plus anything task-specific), and the done-checks that prove it. Leave the how to the builder; step-by-step instructions age badly and hide the intent.
- The builder runs the same verification the planner will (green checks, mergeable, 0 behind, scope claims true, independent review) and puts that proof in the PR body before a Ready ping. A Ready the planner can disprove costs both bots a round trip.
- When output misses the brief, fix the brief and restart rather than stacking corrections on the same thread.
- Status hand-offs include the three-line PR summary after the four status lines.
