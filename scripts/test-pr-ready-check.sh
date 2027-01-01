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
            if [[ -f "$MOCK_DIR/runs_${n}.err" ]]; then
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

exit "$fails"
