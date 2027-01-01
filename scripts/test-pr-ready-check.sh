#!/usr/bin/env bash
# test-pr-ready-check.sh — verify pr-ready-check.sh --watch early exit on
# unresolved review threads, waiting when none exist, timeout handling, and
# unchanged non---watch behavior using a fake gh on PATH.
# Usage: bash scripts/test-pr-ready-check.sh
set -euo pipefail

SCRIPTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHECK="$SCRIPTS_DIR/pr-ready-check.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fails=0

pass() { echo "ok   $1"; }
fail() { echo "FAIL $1"; fails=1; }

mkdir -p "$TMP/bin"

# Fake gh controlled by files in $MOCK_DIR:
#   checks_seq: newline-delimited JSON payloads (last repeats)
#   graphql_seq: newline-delimited JSON payloads, "ERROR", or "SLEEP:<sec>" (last repeats)
cat > "$TMP/bin/gh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

next_line() {
    local seq_file="$1" counter_file="$2"
    local idx=0 total line
    if [[ -f "$counter_file" ]]; then
        idx="$(cat "$counter_file")"
    fi
    idx=$((idx + 1))
    echo "$idx" > "$counter_file"
    total="$(wc -l < "$seq_file")"
    if [[ "$idx" -gt "$total" ]]; then
        idx="$total"
    fi
    line="$(sed -n "${idx}p" "$seq_file")"
    printf '%s' "$line"
}

if [[ "$1" == "pr" && "$2" == "checks" ]]; then
    val="$(next_line "$MOCK_DIR/checks_seq" "$MOCK_DIR/checks_count")"
    if [[ "$val" == "ERROR" ]]; then
        echo "simulated checks error" >&2
        exit 1
    fi
    printf '%s\n' "$val"
    exit 0
fi

if [[ "$1" == "api" && "$2" == "graphql" ]]; then
    val="$(next_line "$MOCK_DIR/graphql_seq" "$MOCK_DIR/graphql_count")"
    if [[ "$val" == "ERROR" ]]; then
        echo "simulated graphql error" >&2
        exit 1
    fi
    if [[ "$val" == SLEEP:* ]]; then
        sec="${val#SLEEP:}"
        exec sleep "$sec"
    fi
    printf '%s\n' "$val"
    exit 0
fi

if [[ "$1" == "api" && "$2" == repos/*/compare/* ]]; then
    echo 0
    exit 0
fi

echo "unexpected gh args: $*" >&2
exit 99
EOF
chmod +x "$TMP/bin/gh"

# Fast fake sleep so polling loops complete immediately (real sleep stays on
# PATH as `sleep` when use_fast_sleep=0 for timeout budget tests).
cat > "$TMP/bin/fast-sleep" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$TMP/bin/fast-sleep"

run_case() {
    local mock_dir="$1" use_fast_sleep="$2"
    shift 2
    local rc=0 out="" path_prefix="$TMP/bin"
    if [[ "$use_fast_sleep" == "1" ]]; then
        mkdir -p "$mock_dir/fastbin"
        ln -sf "$TMP/bin/gh" "$mock_dir/fastbin/gh"
        ln -sf "$TMP/bin/fast-sleep" "$mock_dir/fastbin/sleep"
        path_prefix="$mock_dir/fastbin"
    fi
    out="$(MOCK_DIR="$mock_dir" PATH="$path_prefix:$PATH" "$CHECK" 42 --repo owner/repo "$@" 2>&1)" || rc=$?
    LAST_RC="$rc"
    LAST_OUT="$out"
}

PENDING='[{"name":"e2e","state":"IN_PROGRESS","bucket":"pending"}]'
PASSING='[{"name":"e2e","state":"SUCCESS","bucket":"pass"}]'
FAILED='[{"name":"e2e","state":"FAILURE","bucket":"fail"}]'

GQL_UNRESOLVED='{"data":{"repository":{"pullRequest":{"state":"OPEN","mergeable":"MERGEABLE","baseRefName":"main","headRefName":"feat","headRefOid":"abc","commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"PENDING"}}}]},"reviewThreads":{"nodes":[{"id":"PRRT_123","isResolved":false,"comments":{"nodes":[{"path":"scripts/foo.sh","line":42,"author":{"login":"coderabbitai"}}]}}]}}}}}'
GQL_MULTI_UNRESOLVED='{"data":{"repository":{"pullRequest":{"state":"OPEN","mergeable":"MERGEABLE","baseRefName":"main","headRefName":"feat","headRefOid":"abc","commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"PENDING"}}}]},"reviewThreads":{"nodes":[{"id":"PRRT_1","isResolved":false,"comments":{"nodes":[{"path":"a.sh","line":10,"author":{"login":"coderabbitai"}}]}},{"id":"PRRT_2","isResolved":false,"comments":{"nodes":[{"path":"b.sh","line":null,"author":{"login":"kilo-code-bot"}}]}}]}}}}}'
GQL_RESOLVED_ONLY='{"data":{"repository":{"pullRequest":{"state":"OPEN","mergeable":"MERGEABLE","baseRefName":"main","headRefName":"feat","headRefOid":"abc","commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"SUCCESS"}}}]},"reviewThreads":{"nodes":[{"id":"PRRT_999","isResolved":true,"comments":{"nodes":[{"path":"scripts/foo.sh","line":10,"author":{"login":"coderabbitai"}}]}}]}}}}}'
GQL_NO_THREADS='{"data":{"repository":{"pullRequest":{"state":"OPEN","mergeable":"MERGEABLE","baseRefName":"main","headRefName":"feat","headRefOid":"abc","commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"SUCCESS"}}}]},"reviewThreads":{"nodes":[]}}}}}'

# 1. Early exit when unresolved review thread appears while CI is pending
d="$TMP/c1"; mkdir -p "$d"
printf '%s\n' "$PENDING" > "$d/checks_seq"
printf '%s\n' "$GQL_UNRESOLVED" > "$d/graphql_seq"
run_case "$d" 1 --watch --timeout 30
if [[ "$LAST_RC" -eq 1 ]] \
    && [[ "$(cat "$d/checks_count")" -eq 1 ]] \
    && grep -q 'UNRESOLVED:' <<<"$LAST_OUT" \
    && grep -q 'PRRT_123' <<<"$LAST_OUT" \
    && grep -q '@coderabbitai' <<<"$LAST_OUT" \
    && grep -q 'scripts/foo.sh:42' <<<"$LAST_OUT"; then
    pass "early exit on unresolved thread while CI pending"
else
    fail "early exit on unresolved thread (rc=$LAST_RC checks=$(cat "$d/checks_count" 2>/dev/null || echo 0)): $LAST_OUT"
fi

# 2. Wait when only resolved threads exist, then pass when CI finishes
d="$TMP/c2"; mkdir -p "$d"
printf '%s\n%s\n' "$PENDING" "$PASSING" > "$d/checks_seq"
printf '%s\n' "$GQL_RESOLVED_ONLY" > "$d/graphql_seq"
run_case "$d" 1 --watch --timeout 30
if [[ "$LAST_RC" -eq 0 ]] \
    && [[ "$(cat "$d/checks_count")" -eq 3 ]] \
    && [[ "$(cat "$d/graphql_count")" -eq 2 ]] \
    && grep -q 'PR #42 is READY for review.' <<<"$LAST_OUT"; then
    pass "waits when only resolved threads exist and passes when CI completes"
else
    fail "wait on resolved-only threads (rc=$LAST_RC checks=$(cat "$d/checks_count" 2>/dev/null || echo 0) gql=$(cat "$d/graphql_count" 2>/dev/null || echo 0)): $LAST_OUT"
fi

# 3. CI failure takes precedence over unresolved thread
d="$TMP/c3"; mkdir -p "$d"
printf '%s\n' "$FAILED" > "$d/checks_seq"
printf '%s\n' "$GQL_UNRESOLVED" > "$d/graphql_seq"
run_case "$d" 1 --watch --timeout 30
if [[ "$LAST_RC" -eq 1 ]] \
    && [[ ! -f "$d/graphql_count" ]] \
    && grep -q 'FAILED:' <<<"$LAST_OUT" \
    && grep -q 'e2e' <<<"$LAST_OUT"; then
    pass "reports CI failure immediately without masking it"
else
    fail "CI failure before thread check (rc=$LAST_RC): $LAST_OUT"
fi

# 4. Transient GraphQL error retries inside wait_for_ci and succeeds once CI finishes
d="$TMP/c4"; mkdir -p "$d"
printf '%s\n%s\n%s\n' "$PENDING" "$PENDING" "$PASSING" > "$d/checks_seq"
printf '%s\n%s\n' "ERROR" "$GQL_NO_THREADS" > "$d/graphql_seq"
run_case "$d" 1 --watch --timeout 30
if [[ "$LAST_RC" -eq 0 ]] \
    && [[ "$(cat "$d/graphql_count")" -eq 3 ]] \
    && grep -q 'could not check review threads.*simulated graphql error' <<<"$LAST_OUT" \
    && grep -q 'PR #42 is READY for review.' <<<"$LAST_OUT"; then
    pass "retries transient GraphQL error in loop with reason and succeeds when CI finishes"
else
    fail "transient graphql error retry (rc=$LAST_RC gql=$(cat "$d/graphql_count" 2>/dev/null || echo 0)): $LAST_OUT"
fi

# 4b. Malformed / GraphQL errors[] / empty / whitespace / non-object payloads retry cleanly in loop
d="$TMP/c4b"; mkdir -p "$d"
printf '%s\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n' \
    "$PENDING" "$PENDING" "$PENDING" "$PENDING" "$PENDING" "$PENDING" \
    "$PENDING" "$PENDING" "$PENDING" "$PENDING" "$PENDING" "$PASSING" > "$d/checks_seq"
printf '%s\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n' \
    '{"errors":[{"message":"rate limit"}]}' \
    '{"errors":[{"message":{"a":1}}]}' \
    '{"errors":[{"message":""}]}' \
    '{"errors":[{"message":"   "}]}' \
    '{"errors":["boom"]}' \
    '{"errors":[{},{"message":"real reason"}]}' \
    '' \
    '   ' \
    'not json' \
    '[]' \
    '{"data":{}}' \
    "$GQL_NO_THREADS" > "$d/graphql_seq"
run_case "$d" 1 --watch --timeout 30
if [[ "$LAST_RC" -eq 0 ]] \
    && [[ "$(cat "$d/graphql_count")" -eq 12 ]] \
    && grep -q 'could not check review threads.*(rate limit)' <<<"$LAST_OUT" \
    && grep -q 'could not check review threads.*(graphql error)' <<<"$LAST_OUT" \
    && grep -q 'could not check review threads.*(real reason)' <<<"$LAST_OUT" \
    && grep -q 'could not check review threads.*(empty graphql response)' <<<"$LAST_OUT" \
    && grep -q 'could not check review threads.*(missing reviewThreads nodes)' <<<"$LAST_OUT" \
    && [[ "$(grep -c 'could not check review threads' <<<"$LAST_OUT")" -eq 6 ]] \
    && ! grep -q 'jq:' <<<"$LAST_OUT" \
    && grep -q 'PR #42 is READY for review.' <<<"$LAST_OUT"; then
    pass "retries GraphQL errors[], whitespace, invalid JSON, non-object, and missing nodes with clean reasons"
else
    fail "graphql malformed payloads retry (rc=$LAST_RC gql=$(cat "$d/graphql_count" 2>/dev/null || echo 0)): $LAST_OUT"
fi

# 4c. Early exit wording when no CI checks have appeared yet
d="$TMP/c4c"; mkdir -p "$d"
printf '%s\n' '[]' > "$d/checks_seq"
printf '%s\n' "$GQL_UNRESOLVED" > "$d/graphql_seq"
run_case "$d" 1 --watch --timeout 30
if [[ "$LAST_RC" -eq 1 ]] \
    && grep -q 'before CI checks appeared' <<<"$LAST_OUT" \
    && grep -q 'PRRT_123' <<<"$LAST_OUT"; then
    pass "reports accurate wording when unresolved thread appears before CI checks"
else
    fail "early exit before CI checks (rc=$LAST_RC): $LAST_OUT"
fi

# 4d. Early exit wording when fetch_checks failed transiently
d="$TMP/c4d"; mkdir -p "$d"
printf '%s\n' 'ERROR' > "$d/checks_seq"
printf '%s\n' "$GQL_UNRESOLVED" > "$d/graphql_seq"
run_case "$d" 1 --watch --timeout 30
if [[ "$LAST_RC" -eq 1 ]] \
    && grep -q 'while CI check status is unavailable' <<<"$LAST_OUT" \
    && grep -q 'PRRT_123' <<<"$LAST_OUT"; then
    pass "reports accurate wording when CI check fetch fails and thread is unresolved"
else
    fail "early exit on checks error (rc=$LAST_RC): $LAST_OUT"
fi

# 4e. Multiple unresolved threads including outdated (line: null)
d="$TMP/c4e"; mkdir -p "$d"
printf '%s\n' "$PENDING" > "$d/checks_seq"
printf '%s\n' "$GQL_MULTI_UNRESOLVED" > "$d/graphql_seq"
run_case "$d" 1 --watch --timeout 30
if [[ "$LAST_RC" -eq 1 ]] \
    && grep -q '2 unresolved review thread(s)' <<<"$LAST_OUT" \
    && grep -q 'PRRT_1 by @coderabbitai on a.sh:10' <<<"$LAST_OUT" \
    && grep -q 'PRRT_2 by @kilo-code-bot on b.sh:0' <<<"$LAST_OUT"; then
    pass "prints multiple unresolved threads including outdated (line: null)"
else
    fail "multiple unresolved threads (rc=$LAST_RC): $LAST_OUT"
fi

# 5. Non---watch behavior unchanged (exits 1 listing thread + pending CI)
d="$TMP/c5"; mkdir -p "$d"
printf '%s\n' "$PENDING" > "$d/checks_seq"
printf '%s\n' "$GQL_UNRESOLVED" > "$d/graphql_seq"
run_case "$d" 1
if [[ "$LAST_RC" -eq 1 ]] \
    && grep -q '=== Ready Check: owner/repo #42 ===' <<<"$LAST_OUT" \
    && grep -q 'PRRT_123' <<<"$LAST_OUT" \
    && grep -q 'PENDING: e2e' <<<"$LAST_OUT"; then
    pass "non---watch behavior unchanged"
else
    fail "non---watch behavior unchanged (rc=$LAST_RC): $LAST_OUT"
fi

# 6. Timeout budget bounds hanging GraphQL call and exits 3 (stuck)
d="$TMP/c6"; mkdir -p "$d"
printf '%s\n' "$PENDING" > "$d/checks_seq"
printf '%s\n' "SLEEP:10" > "$d/graphql_seq"
start_ts="$(date +%s)"
run_case "$d" 0 --watch --timeout 2
end_ts="$(date +%s)"
elapsed=$((end_ts - start_ts))
if [[ "$LAST_RC" -eq 3 ]] && [[ "$elapsed" -le 5 ]] && grep -q 'STUCK:' <<<"$LAST_OUT"; then
    pass "hanging GraphQL call bounded by --timeout and exits 3"
else
    fail "hanging GraphQL call (rc=$LAST_RC elapsed=${elapsed}s): $LAST_OUT"
fi

# 7. --watch exits 3 (stuck) when CI stays pending with 0 unresolved threads
d="$TMP/c7"; mkdir -p "$d"
printf '%s\n' "$PENDING" > "$d/checks_seq"
printf '%s\n' "$GQL_NO_THREADS" > "$d/graphql_seq"
run_case "$d" 0 --watch --timeout 1
if [[ "$LAST_RC" -eq 3 ]] && grep -q 'STUCK:' <<<"$LAST_OUT"; then
    pass "exits 3 (stuck) when timeout reached with 0 unresolved threads"
else
    fail "stuck timeout with no threads (rc=$LAST_RC): $LAST_OUT"
fi

# 8. Persistent fast-failing GraphQL error deduplicates notes and prints last error on STUCK
d="$TMP/c8"; mkdir -p "$d"
printf '%s\n' "$PENDING" > "$d/checks_seq"
printf '%s\n' "ERROR" > "$d/graphql_seq"
mkdir -p "$d/slowbin"
ln -sf "$TMP/bin/gh" "$d/slowbin/gh"
REAL_SLEEP="$(command -v sleep)"
cat > "$d/slowbin/sleep" <<EOF
#!/usr/bin/env bash
exec "$REAL_SLEEP" 1
EOF
chmod +x "$d/slowbin/sleep"
out="$(MOCK_DIR="$d" PATH="$d/slowbin:$PATH" "$CHECK" 42 --repo owner/repo --watch --timeout 3 2>&1)" && rc=0 || rc=$?
note_count="$(grep -c 'could not check review threads' <<<"$out" || true)"
if [[ "$rc" -eq 3 ]] \
    && [[ "$(cat "$d/graphql_count")" -ge 2 ]] \
    && [[ "$note_count" -eq 1 ]] \
    && grep -q 'STUCK:.*last review thread error: simulated graphql error' <<<"$out"; then
    pass "persistent GraphQL error deduplicates notes and reports last error on STUCK"
else
    fail "persistent error STUCK (rc=$rc gql=$(cat "$d/graphql_count" 2>/dev/null || echo 0) notes=$note_count): $out"
fi

exit "$fails"
