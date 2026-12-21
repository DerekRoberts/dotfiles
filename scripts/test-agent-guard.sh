#!/usr/bin/env bash
# test-agent-guard.sh — the agent-guard rules, as examples.
# Usage: bash scripts/test-agent-guard.sh
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/config/agent-guard"
SCRIPTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
fails=0
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
install -m 755 "$SCRIPTS_DIR/pr-ready-check.sh" "$TMP/pr-ready-check"
export PATH="$TMP:$PATH"

expect() {
    local want="$1" got="deny"; shift
    if sh "$DIR/agent-guard.sh" "$@" 2>/dev/null; then got="allow"; fi
    if [[ "$got" == "$want" ]]; then echo "ok   $want: ${*:2}"; else echo "FAIL want $want: ${*:2}"; fails=1; fi
}
allow() { expect allow shell "$@"; }
deny()  { expect deny shell "$@"; }

# Everyday work
allow 'gh pr create --title "t" --body "Closes #1"'
allow 'gh pr edit 12 --body "b"'
allow 'gh pr view 12'
allow 'git push -u origin feat/x'
allow 'git commit -m "docs: explain why gh pr merge is blocked"'

# gh pr create must reference an issue (or opt out explicitly)
allow 'gh pr create --title t --body "Problem. Closes #12"'
allow 'gh pr create --title t --body "Fixes #3"'
allow 'gh pr create --title t --body "Refs: bcgov/nr-fom#7"'
allow 'gh pr create --title t --body "See https://github.com/o/r/issues/5"'
allow 'cd /tmp && gh pr create --title t --body "refs #9"'
allow "gh pr create --title t --body-file - <<'EOF'
Problem.

Closes #4
EOF"
deny  'gh pr create --title t --body b'
deny  'gh pr create --title t --body "prefs #3"'
deny  'gh pr create --title t --body "issue #3"'
deny  'gh pr create --fill'
allow 'AGENT_GUARD_NO_ISSUE=1 gh pr create --title t --body b'
printf 'Problem.\n\nRefs #8\n' > "$TMP/body-ref.md"
printf 'Problem only.\n' > "$TMP/body-none.md"
allow 'gh pr create --title t --body-file body-ref.md' "$TMP"
allow "gh pr create --title t -F $TMP/body-ref.md"
deny  'gh pr create --title t --body-file body-none.md' "$TMP"
deny  'gh pr create --title t --body-file missing.md' "$TMP"
allow 'gh pr create --title t --body "o/r#7"'
deny  'echo "Refs #1" && gh pr create --title t --body b'
deny  'gh pr create --title t1 --body b1 && gh pr create --title t2 --body "Refs #2"'
deny  'gh pr create --title t --body "foo" && echo "Refs #1"'
deny  'gh pr create --title t --body-file - <<'\''EOF'\''
No ref here.
EOF
gh pr create --title t2 --body "Refs #2"'
allow 'gh pr create --title t --body-file - <<'\''EOF'\''
Problem.

Closes #4
EOF
gh pr view 1'
deny  'gh pr create --title t --body-file - <<'\''EOF'\''
Problem.

Closes #4
EOF
gh pr merge 1'
deny  'gh pr create --title t --body-file - <<-EOF
	Problem.

	Closes #4
	EOF
gh pr merge 1'
allow 'gh pr create --title t --body-file - <<-EOF
	Problem.

	Closes #4
	EOF'
# Heredoc combined with chained commands must never swallow subsequent guards
deny  'gh pr create --title t --body-file - <<'\''EOF'\'' && gh pr merge 1
Problem.

Closes #4
EOF'
deny  'gh pr create --title t --body-file - <<'\''EOF'\''; gh pr merge 1
Problem.

Closes #4
EOF'
deny  'gh pr create --title t --body-file - <<'\''EOF'\'' && git push --force
Refs #1
EOF'
deny  'gh pr create --title t --body-file - <<'\''EOF'\'' && echo '\''Refs #1'\''
No ref here.
EOF'
deny  'gh pr create --title t1 --body-file - <<'\''EOF'\'' && gh pr create --title t2 --body '\''Refs #2'\''
No ref here.
EOF'
allow 'gh pr create --title t --body-file - <<'\''EOF'\'' --draft
Problem.

Closes #4
EOF'
allow 'gh pr create --title t --body-file - <<'\''EOF'\'' 2>&1
Problem.

Closes #4
EOF'
allow 'gh pr create --title t --body-file - <<\EOF
Problem.

Closes #4
EOF'
allow 'gh pr create --title t --body "a && b" --body-file - <<'\''EOF'\''
Problem.

Closes #4
EOF'
allow 'gh pr create --title t --body-file - <<'\''EOF'\''
Mentioning gh pr merge 1 inside PR body prose.
Closes #4
EOF'
deny  'echo "a << b" && gh pr merge 1'
# Flag parsing must ignore -F / --body-file inside --title or --body values
allow 'gh pr create --body-file body-ref.md --title "fix -F handling"' "$TMP"
allow 'gh pr create --body-file body-ref.md --body "see -F flag"' "$TMP"
deny  'gh pr create --title '\''use --body-file body-ref.md'\'' --body '\''no ref'\''' "$TMP"
allow "gh pr create --title t -F$TMP/body-ref.md"
deny  'cat <<<"EOF" && gh pr merge 1'
deny  'AGENT_GUARD_NO_ISSUE=1 gh pr create --title t --body-file - <<'\''EOF'\'' && gh pr merge 1
No ref.
EOF'
# Multiline quotes, comments, background &, repeated flags, multiple heredocs, --recover
deny  'gh pr create --title t --body "Closes #1
line 2" && gh pr merge 1'
deny  'gh pr create --title t --body '\''Closes #1
line 2'\''; gh pr merge 1'
allow 'gh pr create --title t --body "Problem statement
Closes #1"'
allow 'gh pr create --title t --body "line 1
line 2" --body-file body-ref.md' "$TMP"
deny  'gh pr create --title t --body-file body-ref.md --body-file body-none.md' "$TMP"
deny  'gh pr create --title t --body-file body-ref.md --body-file - <<'\''EOF'\''
no ref
EOF' "$TMP"
deny  'echo ok # <<EOF
gh pr merge 1'
deny  'gh pr create --title t --body-file - <<'\''EOF'\'' # see <<END
Closes #1
EOF
gh pr merge 1'
deny  'gh pr create --title t --body-file - <<'\''EOF'\'' & gh pr merge 1
Closes #1
EOF'
deny  'gh pr create --title t --body-file - <<'\''A'\'' <<'\''B'\''
Closes #1
A
no ref
B'
deny  "gh pr create --title t --recover -F$TMP/body-ref.md --body none"
# Backslash line continuations
deny  'gh pr merge 1 \
--squash'
deny  'git push \
--force'
deny  'gh pr create --title t \
--body-file body-none.md' "$TMP"
allow 'gh pr create --title t \
--body-file body-ref.md' "$TMP"
deny  "gh pr merge 1\\"
# Arithmetic shift, double-quoted/continued/empty heredoc delimiters, fd heredocs,
# # after escaped space, >| clobber, redirect attached to arg, unused heredoc, cd -L
deny  "echo \$((1 << 2)) && gh pr merge 1"
deny  'gh pr create --title t --body-file - <<"E\F"
Closes #1
E\F
gh pr merge 1'
deny  'gh pr create --title t --body-file - <<E\
F
Closes #1
EF
gh pr merge 1'
allow 'gh pr create --title t --body-file - <<""
Closes #1

gh pr view 1'
allow 'gh pr create --title t --body-file - <<'\''A'\'' 3<<'\''B'\''
Closes #1
A
no ref
B'
cp "$TMP/body-ref.md" "$TMP/my #ref.md"
allow 'gh pr create --title t --body-file my\ #ref.md' "$TMP"
allow 'gh pr create >|/dev/null --body-file body-ref.md --title t' "$TMP"
allow 'gh pr create --title t --body-file body-ref.md>/dev/null' "$TMP"
deny  'gh pr create --title t --body-file body-none.md <<'\''EOF'\''
Closes #1
EOF' "$TMP"
mkdir -p "$TMP/real/nested" && ln -sfn "$TMP/real/nested" "$TMP/link"
allow 'cd -L -- link/.. && gh pr create --title t --body-file body-ref.md' "$TMP"
deny  'cd -P -- link/.. && gh pr create --title t --body-file body-ref.md' "$TMP"
deny  'echo foo \
#comment <<EOF
gh pr merge 1'
deny  "echo \$(( \$(echo 1; gh pr merge 1) ))"
deny  "echo \$((1
gh pr merge 1"
cp "$TMP/body-ref.md" "$TMP/123"
allow "gh pr create --title t --body-file '123'>/dev/null" "$TMP"
allow 'gh pr create --title t --body-file body-ref.md&>/dev/null' "$TMP"
allow 'gh pr create --title t --body-file body-ref.md&>>/dev/null' "$TMP"
deny  'gh pr create --title t --body-file - <<'\''A'\'' 00<<'\''B'\''
Closes #1
A
no ref
B'
allow $'cd -L\t-- link/.. && gh pr create --title t --body-file body-ref.md' "$TMP"
mkdir -p "$TMP/cdbase/sub" && cp "$TMP/body-ref.md" "$TMP/cdbase/sub/body-ref.md"
CDPATH="$TMP/cdbase" expect allow shell 'cd sub && gh pr create --title t --body-file body-ref.md' "$TMP/real"
deny  'gh issue view https://github.com/o/r/issues/8 && gh pr create --title t --body-file body-none.md' "$TMP"
cp "$TMP/body-ref.md" "$TMP/body ref.md"
allow 'gh pr create --title t --body-file "body ref.md"' "$TMP"
allow "gh pr create --title t -F 'body ref.md'" "$TMP"
allow 'gh pr create --title t --body-file="body ref.md"' "$TMP"
mkdir -p "$TMP/sub" && cp "$TMP/body-ref.md" "$TMP/sub/linked.md"
allow 'cd sub && gh pr create --title t --body-file linked.md' "$TMP"
deny  'cd sub && gh pr create --title t --body-file body-ref.md' "$TMP"
deny  'cd sub && cd - && gh pr create --title t --body-file linked.md' "$TMP"
allow 'cd sub && cd - && gh pr create --title t --body-file body-ref.md' "$TMP"
allow 'cd -P -- sub && gh pr create --title t --body-file linked.md' "$TMP"
allow 'cd  "sub" && gh pr create --title t --body-file linked.md' "$TMP"
allow 'cd -P -- "sub" && gh pr create --title t --body-file linked.md' "$TMP"
deny  'gh pr create --title t --body "https://example.com/foo/bar#1"'
deny  "gh issue create --title t -F $TMP/body-ref.md && gh pr create --title t --body b"
mkdir -p "$TMP/home" && cp "$TMP/body-ref.md" "$TMP/home/b.md"
HOME="$TMP/home" expect allow shell 'gh pr create --title t --body-file ~/b.md'

# Merging
deny  'gh pr merge 12 --squash'
deny  'unset GITHUB_TOKEN && gh pr merge 12'
deny  'gh api -X PUT repos/o/r/pulls/12/merge'
allow 'gh api repos/o/r/pulls/12/merge'

# Force-push and tags
deny  'git push --force origin feat/x'
deny  'git push -f'
deny  'git push --force-with-lease'
deny  'git push --tags'
deny  'git tag v1.2.3'
allow 'git tag -l'
deny  'git update-ref refs/tags/v1 HEAD'
allow 'git update-ref refs/heads/x HEAD'
REPO="$TMP/repo"
git init -q "$REPO" && git -C "$REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m i
git -C "$REPO" tag v1.2.3
deny  'git push origin v1.2.3' "$REPO"
deny  'git push origin +v1.2.3:v1.2.3' "$REPO"
deny  'git push origin refs/tags/v9'
allow 'git push origin main' "$REPO"
allow 'git push -u origin feat/x' "$REPO"

# Comments, reviews, closes (closing allowed, reopening denied)
allow 'gh pr ready --undo'
deny  'gh pr ready 99999999'
deny  'gh project item-edit --id 123 --single-select-option-id c66ba2dd'
deny  'gh pr comment 12 --body hi'
deny  'gh pr review 12 --approve'
allow 'gh pr close 12'
deny  'gh pr close 12 --comment superseded'
deny  'gh pr reopen 12'
deny  'gh issue comment 3 --body hi'
allow 'gh issue close 3'
deny  'gh issue close 3 -c done'
deny  'gh issue reopen 3'
deny  'gh issue delete 3'
allow 'gh issue create --title t --body b'
allow "gh api graphql -f query='mutation { resolveReviewThread(input: {threadId: \"PRRT_x\"}) { thread { isResolved } } }'"
allow "gh api graphql -f query='mutation { dismissPullRequestReview(input: {pullRequestReviewId: \"PRR_x\", message: \"Not applicable.\"}) { pullRequestReview { state } } }'"
deny  "gh api graphql -f query='mutation { submitPullRequestReview(input: {pullRequestReviewId: \"PRR_x\", event: APPROVE}) { pullRequestReview { state } } }'"

# Raw gh api writes: -X, --method, or -f/-F with no -X (implies POST)
deny  'gh api repos/o/r/issues/3/comments -f body=hi'
deny  'gh api repos/o/r/issues/3/comments -fbody=hi'
deny  'gh api repos/o/r/pulls/12/reviews --raw-field=event=APPROVE'
deny  'gh api repos/o/r/issues/3/comments --input=payload.json'
allow 'gh api -X PATCH repos/o/r/issues/3 -fstate=closed'
allow 'gh api --method=PATCH repos/o/r/pulls/12 --field=state=closed'
deny  'gh api -X POST repos/o/r/issues/3/comments -f body=hi'
deny  'gh api --method POST repos/o/r/pulls/12/comments -f body=hi'
deny  'gh api repos/o/r/pulls/12/comments/99/replies -F body=hi'
deny  'gh api -X PATCH repos/o/r/issues/comments/99 -f body=hi'
deny  'gh api -XDELETE repos/o/r/issues/comments/99'
deny  'gh api repos/o/r/pulls/12/reviews -f event=APPROVE'
allow 'gh api -X PATCH repos/o/r/issues/3 -f state=closed'
allow 'gh api --method=PATCH repos/o/r/pulls/12 -f state=closed'
deny  'gh api repos/o/r/pulls/12 -X PATCH -F state=open'
deny  'gh api -X PUT repos/o/r/actions/secrets/TOKEN -f encrypted_value=x -f key_id=1'
deny  'gh api -X DELETE repos/o/r/actions/secrets/TOKEN'
deny  'gh api repos/o/r/actions/variables -f name=N -f value=v'
deny  'gh api -X PATCH repos/o/r/actions/variables/N -f value=v'
deny  'gh api -X PUT repos/o/r/environments/prod/secrets/TOKEN -f encrypted_value=x'
deny  'gh api -X DELETE repos/o/r/environments/prod/variables/N'
deny  'gh api repos/o/r/branches/main/protection -X PUT --input p.json'
deny  'gh api repos/o/r/pulls/12/merge -X PUT'
allow 'gh api -X PATCH repos/o/r/pulls/12 -f title=t -f body=b'
allow 'gh api repos/o/r/pulls/12 -f body="see the /comments endpoint"'
allow 'gh api repos/o/r/pulls/12/comments --paginate'
allow 'gh api -X GET repos/o/r/issues/3/comments -f per_page=100'
allow 'gh api repos/o/r/actions/secrets'
allow 'gh api repos/o/r/environments/prod/variables'
allow 'gh api -X POST repos/o/r/issues -f title=t -f body=b'
allow 'gh api -X POST repos/o/r/pulls/12/requested_reviewers -f "reviewers[]=u"'

# GraphQL mutations
deny  "gh api graphql -f query='mutation { addComment(input: {subjectId: \"I_x\", body: \"hi\"}) { clientMutationId } }'"
deny  "gh api graphql -f query='mutation { addPullRequestReview(input: {pullRequestId: \"PR_x\", event: APPROVE}) { clientMutationId } }'"
deny  "gh api graphql -f query='mutation { addPullRequestReviewThreadReply(input: {pullRequestReviewThreadId: \"PRRT_x\", body: \"hi\"}) { clientMutationId } }'"
allow "gh api graphql -f query='mutation { closeIssue(input: {issueId: \"I_x\"}) { clientMutationId } }'"
allow "gh api graphql -f query='mutation { closePullRequest(input: {pullRequestId: \"PR_x\"}) { clientMutationId } }'"
deny  "gh api graphql -f query='mutation { reopenIssue(input: {issueId: \"I_x\"}) { clientMutationId } }'"
allow "gh api graphql -f query='mutation { updatePullRequest(input: {pullRequestId: \"PR_x\", state: CLOSED}) { clientMutationId } }'"
deny  "gh api graphql -f query='mutation { updatePullRequest(input: {pullRequestId: \"PR_x\", state : OPEN}) { clientMutationId } }'"
allow "gh api graphql -f query='mutation { updateIssue(input: {id: \"I_x\", state : CLOSED}) { clientMutationId } }'"
deny  "gh api graphql -f query='mutation(\$s: IssueState) { updateIssue(input: {id: \"I_x\", state: \$s}) { clientMutationId } }' -f s=OPEN"
deny  "gh api graphql -f query='mutation(\$nextState: PullRequestUpdateState) { updatePullRequest(input: {pullRequestId: \"PR_x\", state: \$nextState}) { clientMutationId } }' -F nextState=open"
allow "gh api graphql -f query='mutation(\$nextState: PullRequestUpdateState) { updatePullRequest(input: {pullRequestId: \"PR_x\", state: \$nextState}) { clientMutationId } }' -f nextState=CLOSED"
deny  "gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \"PR_x\"}) { clientMutationId } }'"
deny  "gh api graphql -f query='mutation { enablePullRequestAutoMerge(input: {pullRequestId: \"PR_x\"}) { clientMutationId } }'"
deny  "gh api graphql -f query='mutation { unresolveReviewThread(input: {threadId: \"PRRT_x\"}) { thread { isResolved } } }'"
allow "gh api graphql -f query='mutation { updatePullRequest(input: {pullRequestId: \"PR_x\", title: \"t\"}) { pullRequest { state } } }'"
allow "gh api graphql -f query='query { repository(owner: \"o\", name: \"r\") { pullRequest(number: 1) { reviewThreads(first: 50) { nodes { id isResolved comments(first: 1) { nodes { body } } } } } } }'"

# Repo settings, secrets, variables
deny  'gh repo edit --visibility public'
deny  'gh repo archive o/r'
deny  'gh repo delete o/r'
deny  'gh secret set TOKEN'
deny  'gh variable delete NAME'
deny  'gh api -X PUT repos/o/r/branches/main/protection'
allow 'gh api repos/o/r/branches/main/protection'
allow 'gh repo view o/r'

# Crunchy: contributions and issue transfers allowed
allow 'gh pr create -R bcgov/action-crunchy --title t --body "Refs #1"'
allow 'git push' "$HOME/Repos/action-crunchy"
allow 'cd ~/Repos/action-crunchy && git commit -m x'
allow 'git commit -m x -- crunchy/file' "$HOME/Repos/actions-openshift"
deny  'gh pr merge 12 -R bcgov/action-crunchy'
allow 'gh issue transfer 7 bcgov/nr-fom'
allow 'gh issue transfer 7 bcgov/action-crunchy'

# GitHub MCP tools
expect deny  mcp merge_pull_request '{}'
expect deny  mcp add_issue_comment '{}'
expect deny  mcp add_comment_to_pending_review '{}'
expect deny  mcp create_pull_request_review '{}'
expect allow mcp list_pull_request_reviews '{}'
expect allow mcp resolve_review_thread '{"threadId":"PRRT_x"}'
expect deny  mcp unresolve_review_thread '{"threadId":"PRRT_x"}'
expect allow mcp create_pull_request '{"repo":"r"}'
expect allow mcp update_issue '{"issue_number":3,"state":"closed"}'
expect deny  mcp update_issue '{"issue_number":3,"state":"open"}'
expect deny  mcp update_issue '{"issue_number":3, "state": "OPEN"}'
expect deny  mcp update_pull_request '{"pullNumber":12,"state" : "Open"}'
expect allow mcp update_pull_request '{"pullNumber":12, "state": "CLOSED"}'
expect allow mcp update_pull_request '{"pullNumber":12,"state":"closed"}'
expect allow mcp update_pull_request '{"pullNumber":12,"title":"t","body":"b"}'
expect allow mcp list_issues '{"state":"open"}'
expect allow mcp create_or_update_file '{"repo":"action-crunchy"}'
expect allow mcp transfer_issue '{"repo":"action-crunchy"}'

# Cursor adapter
install -m 755 "$DIR/agent-guard.sh" "$TMP/agent-guard"
cursor() {
    jq -cn --arg c "$1" '{hook_event_name: "beforeShellExecution", command: $c, cwd: "/tmp"}' \
        | PATH="$TMP:$PATH" sh "$DIR/cursor-hook.sh" | jq -r .permission
}
if [[ "$(cursor 'gh pr view 1')" == allow && "$(cursor 'gh pr merge 1')" == deny ]]; then
    echo "ok   cursor adapter"
else
    echo "FAIL cursor adapter"; fails=1
fi

# Claude Code adapter
install -m 755 "$DIR/agent-guard.sh" "$TMP/home/.local/bin/agent-guard" 2>/dev/null \
    || { mkdir -p "$TMP/home/.local/bin" && install -m 755 "$DIR/agent-guard.sh" "$TMP/home/.local/bin/agent-guard"; }
install -m 755 "$SCRIPTS_DIR/pr-ready-check.sh" "$TMP/home/.local/bin/pr-ready-check"
claude() {
    # $1 = want (allow|deny), $2 = label, $3 = hook JSON
    local want="$1" got="allow" out
    out="$(printf '%s' "$3" | HOME="$TMP/home" sh "$DIR/claude-hook.sh" 2>&1)" || {
        [[ $? -eq 2 ]] && got="deny" || got="error"
    }
    if [[ "$got" == "$want" ]]; then echo "ok   claude $want: $2"; else echo "FAIL claude want $want got $got: $2 ($out)"; fails=1; fi
}
bash_call() { jq -cn --arg c "$1" '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $c}, cwd: "/tmp"}'; }
claude allow 'gh pr view 1' "$(bash_call 'gh pr view 1')"
claude deny  'gh pr ready without check' "$(bash_call 'gh pr ready 99999999')"
claude deny  'gh pr merge 1' "$(bash_call 'gh pr merge 1 --squash')"
claude deny  'git push --force' "$(bash_call 'git push --force origin feat/x')"
claude allow 'git push' "$(bash_call 'git push -u origin feat/x')"
claude deny  'github MCP merge' '{"hook_event_name":"PreToolUse","tool_name":"mcp__github__merge_pull_request","tool_input":{"pullNumber":1}}'
claude deny  'plugin github MCP comment' '{"hook_event_name":"PreToolUse","tool_name":"mcp__plugin_github_github__add_issue_comment","tool_input":{"body":"x"}}'
claude allow 'github MCP list' '{"hook_event_name":"PreToolUse","tool_name":"mcp__github__list_issues","tool_input":{"state":"open"}}'
claude allow 'other MCP server' '{"hook_event_name":"PreToolUse","tool_name":"mcp__memory__create_entities","tool_input":{}}'
claude allow 'non-Bash tool' '{"hook_event_name":"PreToolUse","tool_name":"Read","tool_input":{"file_path":"/tmp/x"}}'

exit "$fails"
