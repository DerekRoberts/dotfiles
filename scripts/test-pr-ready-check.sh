#!/usr/bin/env bash
# test-pr-ready-check.sh — tests for pr-ready-check.sh with a stub gh CLI.
# Usage: bash scripts/test-pr-ready-check.sh
set -euo pipefail

SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/pr-ready-check.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"
fails=0

# Stub gh reads scenario files from $MOCK_DIR.
cat > "$TMP/bin/gh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

count_file="$MOCK_DIR/checks_call_count"
runs_count_file="$MOCK_DIR/runs_call_count"
gql_count_file="$MOCK_DIR/gql_call_count"
case "$1 ${2:-}" in
    "api graphql")
        gn=0
        [[ -f "$gql_count_file" ]] && gn="$(cat "$gql_count_file")"
        gn=$((gn + 1))
        printf '%s' "$gn" > "$gql_count_file"
        if [[ -f "$MOCK_DIR/graphql_${gn}.json" ]]; then
            cat "$MOCK_DIR/graphql_${gn}.json"
        else
            cat "$MOCK_DIR/graphql.json"
        fi
        if [[ -f "$MOCK_DIR/graphql_${gn}.rc" ]]; then
            exit "$(cat "$MOCK_DIR/graphql_${gn}.rc")"
        elif [[ -f "$MOCK_DIR/graphql.rc" ]]; then
            exit "$(cat "$MOCK_DIR/graphql.rc")"
        fi
        ;;
    "pr checks")
        n=0
        [[ -f "$count_file" ]] && n="$(cat "$count_file")"
        n=$((n + 1))
        printf '%s' "$n" > "$count_file"
        if [[ -f "$MOCK_DIR/checks_${n}.err" ]]; then
            cat "$MOCK_DIR/checks_${n}.err" >&2
            exit 1
        elif [[ -f "$MOCK_DIR/checks_${n}.json" ]]; then
            cat "$MOCK_DIR/checks_${n}.json"
        elif [[ -f "$MOCK_DIR/checks.err" ]]; then
            cat "$MOCK_DIR/checks.err" >&2
            exit 1
        else
            cat "$MOCK_DIR/checks.json"
        fi
        ;;
    "api --paginate")
        endpoint="$3"
        if [[ "$endpoint" == *"/actions/runs?"* ]]; then
            printf '%s\n' "$endpoint" >> "$MOCK_DIR/runs_endpoints.log"
            n=0
            [[ -f "$runs_count_file" ]] && n="$(cat "$runs_count_file")"
            n=$((n + 1))
            printf '%s' "$n" > "$runs_count_file"
            if [[ -f "$MOCK_DIR/runs_${n}.sleep" ]]; then
                exec "$REAL_SLEEP" "$(cat "$MOCK_DIR/runs_${n}.sleep")"
            elif [[ -f "$MOCK_DIR/runs.sleep" ]]; then
                exec "$REAL_SLEEP" "$(cat "$MOCK_DIR/runs.sleep")"
            elif [[ -f "$MOCK_DIR/runs_${n}.err" ]]; then
                cat "$MOCK_DIR/runs_${n}.err" >&2
                exit 1
            elif [[ -f "$MOCK_DIR/runs_${n}.jsonl" ]]; then
                cat "$MOCK_DIR/runs_${n}.jsonl"
            elif [[ -f "$MOCK_DIR/runs.err" ]]; then
                cat "$MOCK_DIR/runs.err" >&2
                exit 1
            elif [[ -f "$MOCK_DIR/runs.jsonl" ]]; then
                cat "$MOCK_DIR/runs.jsonl"
            fi
        elif [[ "$endpoint" == *"/rules/branches/"* ]]; then
            if [[ "$endpoint" == *"/rules/branches/release"* && -f "$MOCK_DIR/rules_release.json" ]]; then
                cat "$MOCK_DIR/rules_release.json"
            elif [[ -f "$MOCK_DIR/rules.err" ]]; then
                cat "$MOCK_DIR/rules.err" >&2
                exit 1
            elif [[ -f "$MOCK_DIR/rules.json" ]]; then
                cat "$MOCK_DIR/rules.json"
            else
                echo "[]"
            fi
        else
            echo "unexpected paginated endpoint: $endpoint" >&2
            exit 1
        fi
        ;;
    "api repos/"*)
        endpoint="$2"
        if [[ "$endpoint" == *"/compare/"* ]]; then
            echo 0
        elif [[ "$endpoint" == *"/branches/"* ]]; then
            if [[ -f "$MOCK_DIR/protection.err" ]]; then
                cat "$MOCK_DIR/protection.err" >&2
                exit 1
            elif [[ -f "$MOCK_DIR/protection.json" ]]; then
                cat "$MOCK_DIR/protection.json"
            else
                echo '{"protection":{"required_status_checks":{"enforcement_level":"off","contexts":[],"checks":[]}}}'
            fi
        else
            echo "unexpected api endpoint: $endpoint" >&2
            exit 1
        fi
        ;;
    *)
        echo "unexpected gh invocation: $*" >&2
        exit 1
        ;;
esac
EOF
chmod +x "$TMP/bin/gh"

# Shorten watch sleeps so tests finish quickly while still using real wall-clock timeout.
REAL_SLEEP="$(command -v sleep)"
export REAL_SLEEP
cat > "$TMP/bin/sleep" <<EOF
#!/usr/bin/env bash
exec "$REAL_SLEEP" 0.25
EOF
chmod +x "$TMP/bin/sleep"

export PATH="$TMP/bin:$PATH"

new_mock() {
    rm -rf "$TMP/mock"
    mkdir -p "$TMP/mock"
    cat > "$TMP/mock/graphql.json" <<'JSON'
{
  "data": {
    "repository": {
      "pullRequest": {
        "state": "OPEN",
        "mergeable": "MERGEABLE",
        "baseRefName": "main",
        "headRefName": "feat/test",
        "headRefOid": "8efceed000000000000000000000000000000000",
        "commits": {
          "nodes": [
            { "commit": { "statusCheckRollup": { "state": "SUCCESS" } } }
          ]
        },
        "reviewThreads": { "totalCount": 0, "nodes": [] }
      }
    }
  }
}
JSON
    echo '[]' > "$TMP/mock/checks.json"
    echo '[]' > "$TMP/mock/rules.json"
    : > "$TMP/mock/runs.jsonl"
    export MOCK_DIR="$TMP/mock"
}

assert_case() {
    local label="$1" want_rc="$2" want_text="$3"
    shift 3
    local out rc=0
    out="$("$SCRIPT" 1046 --repo MinionTech/vexilon "$@" 2>&1)" || rc=$?
    if [[ "$rc" -eq "$want_rc" ]] && grep -qF "$want_text" <<< "$out"; then
        echo "ok   $label"
    else
        echo "FAIL $label (want rc=$want_rc containing '$want_text', got rc=$rc)"
        printf '%s\n' "$out" | sed 's/^/     /'
        fails=1
    fi
}

# 1. Fast check passed, main workflow queued, required check missing (no --watch)
new_mock
echo '[{"name":"GitGuardian Security Checks","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks.json"
echo '{"name":"PR","status":"queued"}' > "$MOCK_DIR/runs.jsonl"
echo '[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"GitGuardian Security Checks"},{"context":"PR Results"}]}}]' > "$MOCK_DIR/rules.json"
assert_case "no-watch: fast check passed, workflow queued, required missing" 1 "PENDING WORKFLOW: PR (queued)"
assert_case "no-watch: reports missing required check" 1 "PENDING REQUIRED: PR Results (not yet reported)"

# 2. Fast check passed, main workflow queued, no required checks configured (no --watch)
new_mock
echo '[{"name":"GitGuardian Security Checks","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks.json"
echo '{"name":"PR","status":"queued"}' > "$MOCK_DIR/runs.jsonl"
assert_case "no-watch: fast check passed, workflow queued (no required checks)" 1 "PENDING WORKFLOW: PR (queued)"

# 3. Fast check passed, workflow in_progress (no --watch)
new_mock
echo '[{"name":"GitGuardian Security Checks","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks.json"
echo '{"name":"PR","status":"in_progress"}' > "$MOCK_DIR/runs.jsonl"
assert_case "no-watch: active workflow in_progress" 1 "PENDING WORKFLOW: PR (in_progress)"

# 4. All checks passed, no active runs, ruleset required check missing
new_mock
echo '[{"name":"GitGuardian Security Checks","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks.json"
echo '[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"GitGuardian Security Checks"},{"context":"PR Results"}]}}]' > "$MOCK_DIR/rules.json"
assert_case "no-watch: ruleset required check missing" 1 "PENDING REQUIRED: PR Results (not yet reported)"

# 5. Classic branch protection required check missing (rulesets 404)
new_mock
echo '[{"name":"GitGuardian Security Checks","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks.json"
echo 'gh: Not Found (HTTP 404)' > "$MOCK_DIR/rules.err"
echo '{"protection":{"required_status_checks":{"enforcement_level":"non_admins","contexts":["ci-build"],"checks":[]}}}' > "$MOCK_DIR/protection.json"
assert_case "no-watch: classic protection required check missing" 1 "PENDING REQUIRED: ci-build (not yet reported)"

# 6. Required check reported NEUTRAL/skipping counts as reported -> READY
new_mock
echo '[{"name":"GitGuardian Security Checks","state":"SUCCESS","bucket":"pass"},{"name":"CodeRabbit","state":"NEUTRAL","bucket":"skipping"}]' > "$MOCK_DIR/checks.json"
echo '[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"GitGuardian Security Checks"},{"context":"CodeRabbit"}]}}]' > "$MOCK_DIR/rules.json"
assert_case "no-watch: neutral required check counts as reported" 0 "is READY for review"

# 7. "no checks reported" while workflow queued is pending, not API failure
new_mock
echo "no checks reported on the 'feat/test' branch" > "$MOCK_DIR/checks.err"
echo '{"name":"PR","status":"queued"}' > "$MOCK_DIR/runs.jsonl"
assert_case "no-watch: no checks reported with queued workflow" 1 "PENDING WORKFLOW: PR (queued)"

# 8. Non-404 error on actions/runs fails loudly
new_mock
echo '[{"name":"GitGuardian Security Checks","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks.json"
echo 'gh: Internal Server Error (HTTP 500)' > "$MOCK_DIR/runs.err"
assert_case "no-watch: actions/runs API error fails loudly" 1 "failed to query active workflow runs"

# 9. Non-404 error on rulesets API fails loudly
new_mock
echo '[{"name":"GitGuardian Security Checks","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks.json"
echo 'gh: Internal Server Error (HTTP 500)' > "$MOCK_DIR/rules.err"
assert_case "no-watch: rulesets API error fails loudly" 1 "failed to query required status checks"

# 10. --watch: poll 1 has fast check passed + queued workflow + missing required check; poll 2 finishes -> READY
new_mock
echo '[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"GitGuardian Security Checks"},{"context":"PR Results"}]}}]' > "$MOCK_DIR/rules.json"
echo '[{"name":"GitGuardian Security Checks","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks_1.json"
echo '{"name":"PR","status":"queued"}' > "$MOCK_DIR/runs_1.jsonl"
echo '[{"name":"GitGuardian Security Checks","state":"SUCCESS","bucket":"pass"},{"name":"PR Results","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks_2.json"
: > "$MOCK_DIR/runs_2.jsonl"
echo '[{"name":"GitGuardian Security Checks","state":"SUCCESS","bucket":"pass"},{"name":"PR Results","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks_3.json"
: > "$MOCK_DIR/runs_3.jsonl"
assert_case "watch: waits for queued workflow and required check then READY" 0 "1 active workflow run(s), 1 missing required check(s)" --watch --timeout 10

# 11. --watch: fails fast when queued workflow later fails
new_mock
echo '[{"name":"GitGuardian Security Checks","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks_1.json"
echo '{"name":"PR","status":"queued"}' > "$MOCK_DIR/runs_1.jsonl"
echo '[{"name":"GitGuardian Security Checks","state":"SUCCESS","bucket":"pass"},{"name":"PR Results","state":"FAILURE","bucket":"fail"}]' > "$MOCK_DIR/checks_2.json"
: > "$MOCK_DIR/runs_2.jsonl"
assert_case "watch: fail-fast after queued workflow fails" 1 "FAILED: PR Results" --watch --timeout 10

# 12. --watch --timeout 1: workflow stays queued -> exits 3 (STUCK)
new_mock
echo '[{"name":"GitGuardian Security Checks","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks.json"
echo '{"name":"PR","status":"queued"}' > "$MOCK_DIR/runs.jsonl"
assert_case "watch: timeout while workflow queued exits STUCK (3)" 3 "STUCK:" --watch --timeout 1

# 13. --watch: non-404 error on required checks fails before polling
new_mock
echo 'gh: Internal Server Error (HTTP 500)' > "$MOCK_DIR/rules.err"
assert_case "watch: rulesets API error exits 1" 1 "Could not query required status checks" --watch --timeout 5

# 14. Substring check name does not satisfy required context (exact match)
new_mock
echo '[{"name":"PR","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks.json"
echo '[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"PR Results"}]}}]' > "$MOCK_DIR/rules.json"
assert_case "no-watch: substring check name does not satisfy required check" 1 "PENDING REQUIRED: PR Results (not yet reported)"

# 15. --watch: missing required check with zero active workflow runs waits then READY
new_mock
echo '[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"GitGuardian Security Checks"},{"context":"PR Results"}]}}]' > "$MOCK_DIR/rules.json"
echo '[{"name":"GitGuardian Security Checks","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks_1.json"
echo '[{"name":"GitGuardian Security Checks","state":"SUCCESS","bucket":"pass"},{"name":"PR Results","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks_2.json"
echo '[{"name":"GitGuardian Security Checks","state":"SUCCESS","bucket":"pass"},{"name":"PR Results","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks_3.json"
assert_case "watch: waits for missing required check with zero active runs" 0 "0 active workflow run(s), 1 missing required check(s)" --watch --timeout 10

# 16. Ruleset with null/empty context entries is ignored safely
new_mock
echo '[{"name":"GitGuardian Security Checks","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks.json"
echo '[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"GitGuardian Security Checks"},{"context":null},{"context":""},{}]}}]' > "$MOCK_DIR/rules.json"
assert_case "no-watch: null and empty required contexts are ignored" 0 "is READY for review"

# 17. fetch_checks API error does not emit spurious PENDING REQUIRED lines
new_mock
echo 'gh: Internal Server Error (HTTP 500)' > "$MOCK_DIR/checks.err"
echo '[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"PR Results"}]}}]' > "$MOCK_DIR/rules.json"
out_17="$("$SCRIPT" 1046 --repo MinionTech/vexilon 2>&1)" || rc_17=$?
if [[ "${rc_17:-0}" -eq 1 ]] && grep -qF "failed to query check runs" <<< "$out_17" && ! grep -qF "PENDING REQUIRED" <<< "$out_17"; then
    echo "ok   no-watch: checks API error suppresses spurious PENDING REQUIRED"
else
    echo "FAIL no-watch: checks API error suppresses spurious PENDING REQUIRED (rc=${rc_17:-0})"
    printf '%s\n' "$out_17" | sed 's/^/     /'
    fails=1
fi

# 18. --watch: permanent HTTP 404 from actions/runs fails fast (exit 1, not STUCK 3)
new_mock
echo '[{"name":"GitGuardian Security Checks","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks.json"
echo 'gh: Not Found (HTTP 404)' > "$MOCK_DIR/runs.err"
assert_case "watch: permanent 404 on actions/runs fails fast" 1 "Permanent API error querying workflow runs" --watch --timeout 10

# 19. Paginated rulesets output (multiple JSON arrays concatenated) merges cleanly
new_mock
echo '[{"name":"GitGuardian Security Checks","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks.json"
printf '%s\n%s\n' \
    '[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"GitGuardian Security Checks"}]}}]' \
    '[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"PR Results"}]}}]' \
    > "$MOCK_DIR/rules.json"
assert_case "no-watch: paginated rulesets merge required contexts" 1 "PENDING REQUIRED: PR Results (not yet reported)"

# 20. --watch: malformed JSON from gh pr checks fails loudly (exit 1)
new_mock
echo 'not-json' > "$MOCK_DIR/checks.json"
assert_case "watch: malformed checks JSON fails loudly" 1 "Invalid CI checks JSON" --watch --timeout 10

# 21. --watch: empty output from gh pr checks fails loudly (exit 1)
new_mock
: > "$MOCK_DIR/checks.json"
assert_case "watch: empty checks JSON fails loudly" 1 "Invalid CI checks JSON" --watch --timeout 10

# 22. no-watch: malformed JSON from gh pr checks fails cleanly without raw jq error
new_mock
echo 'not-json' > "$MOCK_DIR/checks.json"
assert_case "no-watch: malformed checks JSON fails cleanly" 1 "invalid JSON returned for check runs"

# 23. no-watch: empty output from gh pr checks fails cleanly without raw jq error
new_mock
: > "$MOCK_DIR/checks.json"
assert_case "no-watch: empty checks JSON fails cleanly" 1 "invalid JSON returned for check runs"

# 24. no-watch: non-object array element in checks JSON fails cleanly
new_mock
echo '[1]' > "$MOCK_DIR/checks.json"
assert_case "no-watch: non-object element in checks JSON fails cleanly" 1 "invalid JSON returned for check runs"

# 25. --watch: non-rate-limit HTTP 403 on actions/runs fails fast (exit 1)
new_mock
echo '[{"name":"GitGuardian Security Checks","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks.json"
echo 'gh: Resource not accessible by integration (HTTP 403)' > "$MOCK_DIR/runs.err"
assert_case "watch: permanent 403 on actions/runs fails fast" 1 "Permanent API error querying workflow runs" --watch --timeout 10

# 26. --watch: head commit changes mid-poll; switches from old queued run to new head
new_mock
cp "$MOCK_DIR/graphql.json" "$MOCK_DIR/graphql_1.json"
sed 's/8efceed000000000000000000000000000000000/1111111000000000000000000000000000000000/' "$MOCK_DIR/graphql.json" > "$MOCK_DIR/graphql_2.json"
cp "$MOCK_DIR/graphql_2.json" "$MOCK_DIR/graphql_3.json"
cp "$MOCK_DIR/graphql_2.json" "$MOCK_DIR/graphql_4.json"
echo '[{"name":"GitGuardian Security Checks","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks.json"
echo '{"name":"PR","status":"queued"}' > "$MOCK_DIR/runs_1.jsonl"
: > "$MOCK_DIR/runs_2.jsonl"
: > "$MOCK_DIR/runs_3.jsonl"
assert_case "watch: refreshes headRefOid on subsequent polls" 0 "Detected new head commit" --watch --timeout 10
if grep -qF "head_sha=1111111000000000000000000000000000000000" "$MOCK_DIR/runs_endpoints.log"; then
    echo "ok   watch: queries actions/runs with refreshed head_sha"
else
    echo "FAIL watch: actions/runs did not use refreshed head_sha"
    cat "$MOCK_DIR/runs_endpoints.log" >&2 || true
    fails=1
fi

# 27. --watch: baseRefName changes mid-poll; reloads required checks for new base
new_mock
cp "$MOCK_DIR/graphql.json" "$MOCK_DIR/graphql_1.json"
sed 's/"baseRefName": "main"/"baseRefName": "release"/' "$MOCK_DIR/graphql.json" > "$MOCK_DIR/graphql_2.json"
cp "$MOCK_DIR/graphql_2.json" "$MOCK_DIR/graphql_3.json"
cp "$MOCK_DIR/graphql_2.json" "$MOCK_DIR/graphql_4.json"
echo '[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"GitGuardian Security Checks"},{"context":"release-gate"}]}}]' > "$MOCK_DIR/rules_release.json"
echo '[{"name":"GitGuardian Security Checks","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks_1.json"
echo '{"name":"PR","status":"queued"}' > "$MOCK_DIR/runs_1.jsonl"
echo '[{"name":"GitGuardian Security Checks","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks_2.json"
: > "$MOCK_DIR/runs_2.jsonl"
echo '[{"name":"GitGuardian Security Checks","state":"SUCCESS","bucket":"pass"},{"name":"release-gate","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks_3.json"
: > "$MOCK_DIR/runs_3.jsonl"
echo '[{"name":"GitGuardian Security Checks","state":"SUCCESS","bucket":"pass"},{"name":"release-gate","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks_4.json"
: > "$MOCK_DIR/runs_4.jsonl"
assert_case "watch: reloads required checks when baseRefName changes" 0 "0 active workflow run(s), 1 missing required check(s)" --watch --timeout 10

# 28. GitHub Free plan-gate HTTP 403 on rulesets is treated as unconfigured
new_mock
echo '[{"name":"GitGuardian Security Checks","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks.json"
echo 'gh: Upgrade to GitHub Pro or make this repository public to enable this feature. (HTTP 403)' > "$MOCK_DIR/rules.err"
assert_case "no-watch: plan-gate 403 on rulesets treated as unconfigured" 0 "is READY for review"

# 29. Other HTTP 403 on rulesets still fails loudly
new_mock
echo '[{"name":"GitGuardian Security Checks","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks.json"
echo 'gh: Resource not accessible by integration (HTTP 403)' > "$MOCK_DIR/rules.err"
assert_case "no-watch: non-plan-gate 403 on rulesets fails loudly" 1 "failed to query required status checks"

# 30. GitHub Free plan-gate HTTP 403 on branch endpoint is treated as unconfigured
new_mock
echo '[{"name":"GitGuardian Security Checks","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks.json"
echo 'gh: Upgrade to GitHub Pro or make this repository public to enable this feature. (HTTP 403)' > "$MOCK_DIR/protection.err"
assert_case "no-watch: plan-gate 403 on branch protection treated as unconfigured" 0 "is READY for review"

# 31. Other HTTP 403 on branch endpoint still fails loudly
new_mock
echo '[{"name":"GitGuardian Security Checks","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks.json"
echo 'gh: Resource not accessible by integration (HTTP 403)' > "$MOCK_DIR/protection.err"
assert_case "no-watch: non-plan-gate 403 on branch protection fails loudly" 1 "failed to query required status checks"

# Helper to emit a full graphql payload with custom reviewThreads JSON
write_gql() {
    local dest="$1" threads_json="$2" errors_json="${3:-}"
    if [[ -n "$errors_json" ]]; then
        jq -n --argjson t "$threads_json" --argjson e "$errors_json" '{
            errors: $e,
            data: { repository: { pullRequest: {
                state: "OPEN", mergeable: "MERGEABLE", baseRefName: "main",
                headRefName: "feat/test", headRefOid: "8efceed000000000000000000000000000000000",
                commits: { nodes: [ { commit: { statusCheckRollup: { state: "PENDING" } } } ] },
                reviewThreads: { totalCount: ($t | length), nodes: $t }
            } } }
        }' > "$dest"
    else
        jq -n --argjson t "$threads_json" '{
            data: { repository: { pullRequest: {
                state: "OPEN", mergeable: "MERGEABLE", baseRefName: "main",
                headRefName: "feat/test", headRefOid: "8efceed000000000000000000000000000000000",
                commits: { nodes: [ { commit: { statusCheckRollup: { state: "PENDING" } } } ] },
                reviewThreads: { totalCount: ($t | length), nodes: $t }
            } } }
        }' > "$dest"
    fi
}

THREAD_UNRESOLVED='[{"id":"PRRT_123","isResolved":false,"comments":{"nodes":[{"path":"scripts/foo.sh","line":42,"author":{"login":"coderabbitai"}}]}}]'
THREAD_RESOLVED='[{"id":"PRRT_999","isResolved":true,"comments":{"nodes":[{"path":"scripts/foo.sh","line":10,"author":{"login":"coderabbitai"}}]}}]'
THREAD_MULTI='[{"id":"PRRT_1","isResolved":false,"comments":{"nodes":[{"path":"a.sh","line":10,"author":{"login":"coderabbitai"}}]}},{"id":"PRRT_2","isResolved":false,"comments":{"nodes":[{"path":"b.sh","line":null,"author":{"login":"kilo-code-bot"}}]}}]'

# 32. --watch: exits 1 early on unresolved review thread while CI is pending (poll 1)
new_mock
write_gql "$MOCK_DIR/graphql.json" "$THREAD_UNRESOLVED"
echo '[{"name":"e2e","state":"IN_PROGRESS","bucket":"pending"}]' > "$MOCK_DIR/checks.json"
out="$("$SCRIPT" 1046 --repo MinionTech/vexilon --watch --timeout 10 2>&1)" && rc=0 || rc=$?
if [[ "$rc" -eq 1 ]] \
    && [[ "$(cat "$MOCK_DIR/checks_call_count")" -eq 1 ]] \
    && grep -qF "exiting early while CI is still pending" <<< "$out" \
    && grep -qF "Thread PRRT_123 by @coderabbitai on scripts/foo.sh:42" <<< "$out"; then
    echo "ok   watch: exits early on unresolved thread while CI pending"
else
    echo "FAIL watch: early exit poll 1 (rc=$rc checks=$(cat "$MOCK_DIR/checks_call_count" 2>/dev/null || echo 0)): $out"
    fails=1
fi

# 33. --watch: exits 1 early when unresolved thread appears on poll 2 (meta refresh)
new_mock
write_gql "$MOCK_DIR/graphql_1.json" '[]'
write_gql "$MOCK_DIR/graphql_2.json" "$THREAD_UNRESOLVED"
echo '[{"name":"e2e","state":"IN_PROGRESS","bucket":"pending"}]' > "$MOCK_DIR/checks.json"
out="$("$SCRIPT" 1046 --repo MinionTech/vexilon --watch --timeout 10 2>&1)" && rc=0 || rc=$?
if [[ "$rc" -eq 1 ]] \
    && [[ "$(cat "$MOCK_DIR/gql_call_count")" -eq 2 ]] \
    && grep -qF "Thread PRRT_123 by @coderabbitai on scripts/foo.sh:42" <<< "$out"; then
    echo "ok   watch: exits early when unresolved thread appears on poll 2"
else
    echo "FAIL watch: early exit poll 2 (rc=$rc gql=$(cat "$MOCK_DIR/gql_call_count" 2>/dev/null || echo 0)): $out"
    fails=1
fi

# 34. --watch: waits when only resolved threads exist, then READY when CI completes
new_mock
write_gql "$MOCK_DIR/graphql.json" "$THREAD_RESOLVED"
sed -i 's/"PENDING"/"SUCCESS"/' "$MOCK_DIR/graphql.json"
echo '[{"name":"e2e","state":"IN_PROGRESS","bucket":"pending"}]' > "$MOCK_DIR/checks_1.json"
echo '[{"name":"e2e","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks_2.json"
echo '[{"name":"e2e","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks_3.json"
assert_case "watch: waits on resolved-only threads then READY" 0 "is READY for review" --watch --timeout 10

# 35. --watch: CI failure takes precedence over unresolved thread
new_mock
write_gql "$MOCK_DIR/graphql.json" "$THREAD_UNRESOLVED"
echo '[{"name":"e2e","state":"FAILURE","bucket":"fail"}]' > "$MOCK_DIR/checks.json"
out="$("$SCRIPT" 1046 --repo MinionTech/vexilon --watch --timeout 10 2>&1)" && rc=0 || rc=$?
if [[ "$rc" -eq 1 ]] && grep -qF "FAILED:" <<< "$out" && ! grep -qF "UNRESOLVED:" <<< "$out"; then
    echo "ok   watch: CI failure reported before unresolved thread"
else
    echo "FAIL watch: CI failure precedence (rc=$rc): $out"
    fails=1
fi

# 36. --watch: accurate wording when unresolved thread appears before CI checks
new_mock
write_gql "$MOCK_DIR/graphql.json" "$THREAD_UNRESOLVED"
echo "no checks reported on the 'feat/test' branch" > "$MOCK_DIR/checks.err"
assert_case "watch: wording before CI checks appear" 1 "exiting early before CI checks appeared" --watch --timeout 10

# 37. --watch: accurate wording when check status fetch fails transiently
new_mock
write_gql "$MOCK_DIR/graphql.json" "$THREAD_UNRESOLVED"
echo 'gh: Internal Server Error (HTTP 500)' > "$MOCK_DIR/checks.err"
assert_case "watch: wording while CI check status unavailable" 1 "exiting early while CI check status is unavailable" --watch --timeout 10

# 37b. --watch: accurate wording when workflow runs fetch fails transiently
new_mock
write_gql "$MOCK_DIR/graphql.json" "$THREAD_UNRESOLVED"
echo '[{"name":"GitGuardian Security Checks","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks.json"
echo 'gh: Internal Server Error (HTTP 500)' > "$MOCK_DIR/runs.err"
assert_case "watch: wording while workflow run status unavailable" 1 "exiting early while CI check status is unavailable" --watch --timeout 10

# 38. --watch: multiple unresolved threads including outdated (line: null)
new_mock
write_gql "$MOCK_DIR/graphql.json" "$THREAD_MULTI"
echo '[{"name":"e2e","state":"IN_PROGRESS","bucket":"pending"}]' > "$MOCK_DIR/checks.json"
out="$("$SCRIPT" 1046 --repo MinionTech/vexilon --watch --timeout 10 2>&1)" && rc=0 || rc=$?
if [[ "$rc" -eq 1 ]] \
    && grep -qF "2 unresolved review thread(s)" <<< "$out" \
    && grep -qF "PRRT_1 by @coderabbitai on a.sh:10" <<< "$out" \
    && grep -qF "PRRT_2 by @kilo-code-bot on b.sh:0" <<< "$out"; then
    echo "ok   watch: prints multiple unresolved threads including outdated"
else
    echo "FAIL watch: multiple unresolved threads (rc=$rc): $out"
    fails=1
fi

# 39. --watch: partial GraphQL errors[] retries cleanly with deduplication and clean reason
new_mock
write_gql "$MOCK_DIR/graphql_1.json" '[]' '[{"message":"rate limit"}]'
write_gql "$MOCK_DIR/graphql_2.json" '[]' '[{"message":{"a":1}}]'
write_gql "$MOCK_DIR/graphql_3.json" '[]' '[{"message":""}]'
write_gql "$MOCK_DIR/graphql_4.json" '[]' '[{"message":"   "}]'
write_gql "$MOCK_DIR/graphql_5.json" '[]' '["boom"]'
write_gql "$MOCK_DIR/graphql_6.json" '[]' '[{},{"message":"real reason"}]'
jq 'del(.data.repository.pullRequest.reviewThreads)' "$MOCK_DIR/graphql.json" > "$MOCK_DIR/graphql_7.json"
write_gql "$MOCK_DIR/graphql_8.json" '[]'
sed -i 's/"PENDING"/"SUCCESS"/' "$MOCK_DIR/graphql_8.json"
for i in 1 2 3 4 5 6 7; do
    echo '[{"name":"e2e","state":"IN_PROGRESS","bucket":"pending"}]' > "$MOCK_DIR/checks_${i}.json"
done
echo '[{"name":"e2e","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks_8.json"
echo '[{"name":"e2e","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks_9.json"
out="$("$SCRIPT" 1046 --repo MinionTech/vexilon --watch --timeout 10 2>&1)" && rc=0 || rc=$?
if [[ "$rc" -eq 0 ]] \
    && grep -qF "could not check review threads on MinionTech/vexilon #1046 (rate limit)" <<< "$out" \
    && grep -qF "could not check review threads on MinionTech/vexilon #1046 (graphql error)" <<< "$out" \
    && grep -qF "could not check review threads on MinionTech/vexilon #1046 (real reason)" <<< "$out" \
    && grep -qF "could not check review threads on MinionTech/vexilon #1046 (missing reviewThreads nodes)" <<< "$out" \
    && [[ "$(grep -c 'could not check review threads' <<< "$out")" -eq 4 ]] \
    && ! grep -qF 'jq:' <<< "$out" \
    && grep -qF "is READY for review" <<< "$out"; then
    echo "ok   watch: retries malformed/errors[] GraphQL payloads with deduped clean reasons"
else
    echo "FAIL watch: malformed/errors[] retry (rc=$rc): $out"
    fails=1
fi

# 40. --watch: persistent review-thread error deduplicates notes and prints last error on STUCK
new_mock
write_gql "$MOCK_DIR/graphql.json" '[]' '[{"message":"persistent boom"}]'
echo '[{"name":"e2e","state":"IN_PROGRESS","bucket":"pending"}]' > "$MOCK_DIR/checks.json"
out="$("$SCRIPT" 1046 --repo MinionTech/vexilon --watch --timeout 3 2>&1)" && rc=0 || rc=$?
if [[ "$rc" -eq 3 ]] \
    && [[ "$(grep -c 'could not check review threads' <<< "$out")" -eq 1 ]] \
    && grep -qE 'STUCK:.*last review thread error: persistent boom' <<< "$out"; then
    echo "ok   watch: persistent thread error deduplicates and reports last error on STUCK"
else
    echo "FAIL watch: persistent thread error STUCK (rc=$rc): $out"
    fails=1
fi

# 41. no-watch: unchanged unresolved review thread reporting
new_mock
write_gql "$MOCK_DIR/graphql.json" "$THREAD_UNRESOLVED"
echo '[{"name":"e2e","state":"IN_PROGRESS","bucket":"pending"}]' > "$MOCK_DIR/checks.json"
out="$("$SCRIPT" 1046 --repo MinionTech/vexilon 2>&1)" && rc=0 || rc=$?
if [[ "$rc" -eq 1 ]] \
    && grep -qF "=== Ready Check: MinionTech/vexilon #1046 ===" <<< "$out" \
    && grep -qF "PRRT_123" <<< "$out" \
    && grep -qF "PENDING: e2e" <<< "$out"; then
    echo "ok   no-watch: unchanged unresolved thread and pending CI reporting"
else
    echo "FAIL no-watch: unchanged (rc=$rc): $out"
    fails=1
fi

# 42. --watch: gh api graphql exit 1 with partial errors[] + valid meta keeps polling and handles thread error
new_mock
write_gql "$MOCK_DIR/graphql_1.json" '[]' '[{"message":"partial thread error"}]'
echo 1 > "$MOCK_DIR/graphql_1.rc"
write_gql "$MOCK_DIR/graphql_2.json" '[]'
sed -i 's/"PENDING"/"SUCCESS"/' "$MOCK_DIR/graphql_2.json"
write_gql "$MOCK_DIR/graphql_3.json" '[]'
sed -i 's/"PENDING"/"SUCCESS"/' "$MOCK_DIR/graphql_3.json"
echo '[{"name":"e2e","state":"IN_PROGRESS","bucket":"pending"}]' > "$MOCK_DIR/checks_1.json"
echo '[{"name":"e2e","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks_2.json"
echo '[{"name":"e2e","state":"SUCCESS","bucket":"pass"}]' > "$MOCK_DIR/checks_3.json"
out="$("$SCRIPT" 1046 --repo MinionTech/vexilon --watch --timeout 10 2>&1)" && rc=0 || rc=$?
if [[ "$rc" -eq 0 ]] \
    && grep -qF "could not check review threads on MinionTech/vexilon #1046 (partial thread error)" <<< "$out" \
    && grep -qF "is READY for review" <<< "$out"; then
    echo "ok   watch: gh api graphql exit 1 with usable meta + errors[] retries cleanly"
else
    echo "FAIL watch: partial graphql exit 1 (rc=$rc): $out"
    fails=1
fi

# 43. --watch: workflow-run query timeout does not hide already-known unresolved threads
new_mock
write_gql "$MOCK_DIR/graphql.json" "$THREAD_UNRESOLVED"
echo '[{"name":"e2e","state":"IN_PROGRESS","bucket":"pending"}]' > "$MOCK_DIR/checks.json"
echo 10 > "$MOCK_DIR/runs.sleep"
out="$("$SCRIPT" 1046 --repo MinionTech/vexilon --watch --timeout 3 2>&1)" && rc=0 || rc=$?
if [[ "$rc" -eq 1 ]] \
    && grep -qF "UNRESOLVED: 1 unresolved review thread(s)" <<< "$out" \
    && grep -qF "exiting early while CI check status is unavailable" <<< "$out" \
    && grep -qF "Thread PRRT_123 by @coderabbitai on scripts/foo.sh:42" <<< "$out"; then
    echo "ok   watch: workflow-run timeout still exits 1 with known unresolved threads"
else
    echo "FAIL watch: workflow-run timeout with threads (rc=$rc): $out"
    fails=1
fi

exit "$fails"
