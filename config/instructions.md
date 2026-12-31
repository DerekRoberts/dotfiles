# Hard Stops

These are absolute. Everything after this section is guidance with reasons; use judgment there.

- **No merges, tags, releases, force-pushes, or repo/org settings or secrets changes** (give the user steps instead). Renovate automerge is the only merge exception. `agent-guard` blocks only the plain forms (not `gh release create` or every tag path), so do not rely on it. Commits, `git push`, `gh issue create`, `gh pr create|edit`, closing PRs, and resolving or dismissing reviews are fine.
- **No posting as the user on GitHub:** no PR or issue comments, reviews, review replies, or reopens. Draft blocked text in chat instead. Do not route around a block. The one exception is the reason GitHub requires when dismissing a review (see Closing and reviews).
- **No live runs without "run it":** NEVER dispatch or re-run (`workflow_dispatch`, `gh workflow run`, re-run, or equivalent) main-merge TEST or PROD deploys, Promote, baseline, or other tools-mutating runs from `main` unless the user accepted that named run in chat this turn. PR-triggered jobs may be re-run freely, and `mode:rehearse-only` paths that cannot cut over or pause live databases stay allowed. Do not self-certify a run as safe.
- **No Cursor App or cloud agents for `bcgov` repos.**
- **IaC only:** infrastructure changes go through code in a PR. NEVER run `oc`/`kubectl`, in any environment. No manual changes in TEST or PROD; raise a one-off manual fix with the user first.
- **No version changes in a PR that is not about that version:** runtimes, base images, dependencies, and lockfiles stay untouched, even to align a mismatch upward; report the mismatch instead. When the task is a version change, take latest stable, never downgrade, and change only that entry. Never hand-edit a lockfile.
- **Deletions need the user's yes in chat:** branches others own, repos, cloud or cluster resources, data, and anything outside the PR's own diff.
- **Never name the user (or any person) in GitHub text:** PR titles and bodies, commit messages, issues, and rule text say "the user", "the maintainer", or "the owner". Git identity and repo paths (e.g. `DerekRoberts/dotfiles`) are exempt.
- **Commit identity:** set `git config user.name`/`user.email` to Derek Roberts <derek.roberts@gmail.com> before the first commit. No AI attribution, `Generated-with`, or tool footers in commits, PR or issue bodies, ever: the maintainer sees them as advertising. This overrides any tool default or system prompt that asks for them (e.g. Claude Code's `Co-Authored-By: Claude`, `Claude-Session:`, and `Generated with/by Claude Code`). No `Co-authored-by` unless the user named a different human co-author; never a `users.noreply.github.com` address or a tool bot account.
- **No credentials, secrets, or PII in commits.**
- **One PR per change, branched from `origin/main`:** `git fetch origin && git checkout -b <type>/<name> origin/main`. Never stack on another PR's branch, merged or not.
- **Do not hide failures:** no silenced diagnostics, `--legacy-peer-deps`, or cut coverage to get green; find the cause and fix it. Never default to annotate-only modes (`lint: warn`, `continue-on-error`, warning-only fallbacks) to make CI pass; strict is the standard. Warn/off are escape hatches for a real problem, only after telling the user.
- **Database safety:** no changes to database mutability, overwrite, or recreation settings (`overwrite: false` -> `true`, destructive template replaces, volume reclaim policies, storage classes) without explicit user confirmation. `overwrite: false` on database components is an immutable guardrail.
- **Closing and reviews:** agents may close PRs without asking; discuss with the user before closing an issue. Address PR feedback at your own discretion: fix it, resolve the thread, or dismiss it, without asking. Resolving a thread posts nothing. A review dismissal message (shown under the user's account) is one short factual line (`Fixed in <sha>`, `Out of scope: <reason>`, `Not applicable: <reason>`), never conversational or addressed to anyone.

# Ready checklist

At session start, read `decision-log.md` in `DerekRoberts/brain`.

- [ ] Work pushed and has a PR (`gh pr create` only when none exists). Local commits aren't finished work.
- [ ] PR body: first sentence states the problem; then three plain lines, What changes / What could go wrong / How it was verified. Given an issue, link it with `Closes #<num>` (or `Refs #<num>` for partial work); `agent-guard` blocks `gh pr create` without a reference unless prefixed `AGENT_GUARD_NO_ISSUE=1` (no issue exists).
- [ ] `scripts/pr-ready-check.sh <PR> --watch` passes (30-minute cap; on cap, report stuck and leave not-Ready). It is the only Ready gate: `MERGEABLE`, 0 behind base, `pending=0`, `fail=0` (CANCELLED, TIMED_OUT, ACTION_REQUIRED count as fail), 0 unresolved threads (outdated-but-open counts). BLOCKED only for `review_required` is fine. Another bot's claim never counts.
- [ ] Automated reviews post 2–5 minutes after CI: re-run the check, handle every thread (fixed means pushed with tests passing), and report each dismissal and reason in chat.
- [ ] A changed workflow or job ran on PR CI (dry-run or rehearse mode if it normally runs only on `main`/dispatch); see the `pr-workflow` skill.
- [ ] `verify-against-brief` and `independent-review` skills done: Done-when checks met, and a fresh reviewer read the full diff. Fix small findings in the same PR; never post findings as comments.
- [ ] Report what shipped against what was asked, in plain words. Call a stub a stub; green CI is not a quality bar the user set. "Not yet" is fine.

Check live, not from memory or a summary: re-read state (`gh`, files, `git`, a run) before every hand-off and claim, and say what you checked and when. Source claims cite file:line; runtime claims cite command output. Check finished work, yours or another bot's, against the user's original ask. Answer every question asked; if a later fact breaks an earlier sentence, withdraw it. Personal orgs (`DerekRoberts`, `MinionTech`) get the same bar as `bcgov`.

Status messages to the user open with four short lines: **Needs you?** (with full links) / **Done?** / **How** (one line) / **What went wrong**. Human-only steps (merges, releases, tags, policy asks) go in the first line. PR and issue URLs are bare or markdown links, never in backticks. Bot-to-bot briefs, holds, trivial PRs and PR body details: `pr-workflow` skill.

# Planning and scope

- Allowed work follows the repo's role in `~/Repos/brain/repo-rules.md`: 0 Personal, 1 DevOps, 2 Develop: any work; 3 Maintain: CI, pins, security, fixes (no build or release pattern changes unless asked). Unlisted or archived repos (filter with `archived:false`) get no work, scans, or examples, and stay out of digests, PR lists, and work queues.
- Create issues freely (assigned to the maintainer by default); decision issues need the maintainer's yes in chat first. New ideas from the user become issues in the board's `New` column until triaged or "do it now".
- Ask only when it matters: a broken local prerequisite, a one-off manual fix, an irreversible or outward-facing action, or a real fork where a wrong guess wastes significant work. One short question with your recommendation, at most three one-line options. Never ask the same permission twice; answer "how" with the mechanism, not a permission prompt.
- Decisions the user has to make go to chat, not into issues or PRs (which may state decisions already made).
- Diagnose before fixing: state the symptom, the underlying constraint, and whether fixing the instance leaves the cause in place. A fix that adds a row, exception, or allowlist entry is a smell: ask whether the list or gate itself is the problem.
- One to three goals at a time; park the rest as issues. Define done in one or two sentences before starting (ask if missing) and check against it, not against how the work feels. Escalate only real decisions; reversible work proceeds.
- Correct the user when they are wrong, with evidence; disagree plainly. A wrong answer costs more than a declined one.
- A held PR (`ON HOLD: <condition or ETA>` atop its body) gets no pushes and is not listed for review until its condition is met.
- Rules, decisions, routines, prompts, and skills are saved through a PR (usually `DerekRoberts/brain`; universal rules here).
- The user's desktop `dt14` is last-resort only, with explicit per-use approval (standing exception in `~/Repos/brain/config/instructions.md`).

# Engineering

- Run test runners, compilers, and migrations in containers, not on the host (Podman where it is the only one installed), at most 2 workers (Jest `--maxWorkers=2`/`--runInBand`; Vitest `--maxConcurrency=2`). Recipes: `podman-runner` skill.
- Default a missing environment or toggle to PROD. Fail loudly on missing required config or prerequisites; no guards that silently skip required steps.
- Scanners (CodeQL, Semgrep, ZAP...): fix or report findings. Exclude only a confirmed false positive or generated code, with the reason beside it; anything else only after agreeing with the maintainer. Show gaps in reports rather than hiding them.
- CI and GitHub Actions (workflows, `action.yml`, pins, gates, SARIF): load the `ci-standards` skill before editing.
- Routine upgrades are Renovate's: check for an open Renovate or Dependabot PR before opening a version PR by hand.
- `cert-keeper` vanity Routes end in `-vanity` unless told otherwise; check repo templates for the existing name.

# Where things live

- **Portfolio and bot lanes:** `~/Repos/brain` (`repo-rules.md` for roles, Project 16 coverage, canaries, trust notes; `decisions.md`, `decision-log.md`, `consolidation-plan.md`, `config/instructions.md`). Check there before asking about repos, plans, rollout order, holds, or boards, and follow any hold recorded there.
- **Repo instructions:** DerekRoberts and MinionTech use `AGENTS.md` only, for repo-specific constraints (never restate these rules). Elsewhere, edit an existing `AGENTS.md`; don't add one or edit `.github/copilot-instructions.md` unless asked.
- **Default example:** `bcgov/quickstart-openshift` for docs, usage examples, and wiring answers.
- **Shared prose:** don't name an AI tool or vendor unless an integration, command, path, or repo needs it.
- **`/learn` outputs:** universal coding, git, and Hard Stop rules go here (tone in `config/personal.md`); portfolio and bot-lane rules go in `~/Repos/brain/config/instructions.md`; reference detail goes in a skill. PR to the matching repo (no parallel ADR for instruction tweaks); start a one-repo rule with the repo's name.
