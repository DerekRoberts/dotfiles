#!/usr/bin/env bash
# pr-ready-check.sh — mechanically verify whether a pull request meets the Ready rule:
#   1. PR state is OPEN and mergeable is MERGEABLE.
#   2. Head is not behind PR base ref (0 commits on base not in head).
#   3. CI checks have 0 pending and 0 failing (CANCELLED/TIMED_OUT/FAILURE count as fail).
#   4. Unresolved reviewThreads == 0 (including outdated threads).
#
# After a push, --watch waits for this PR's checks (fail-fast on CI failures or
# unresolved review threads) with a 30-minute cap. The script does the waiting
# so the caller is not burning AI credits.
# Exit 0 if Ready, 1 if not Ready or a check failed, 2 on usage error, 3 if the
# cap was hit (stuck, not failed): leave the PR not-Ready for a later pass.
#
# Usage:
#   pr-ready-check.sh [PR_NUMBER] [--repo OWNER/REPO] [--watch] [--timeout SECONDS]
set -euo pipefail

pr=""
repo=""
watch=0
timeout=1800

while [[ $# -gt 0 ]]; do
    case "$1" in
        --repo)
            repo="$2"
            shift 2
            ;;
        --watch)
            watch=1
            shift
            ;;
        --timeout)
            timeout="$2"
            shift 2
            ;;
        -h|--help)
            echo "Usage: $0 [PR_NUMBER] [--repo OWNER/REPO] [--watch] [--timeout SECONDS]"
            exit 0
            ;;
        *)
            if [[ -z "$pr" && "$1" =~ ^[0-9]+$ ]]; then
                pr="$1"
                shift
            else
                echo "Unknown argument: $1" >&2
                exit 2
            fi
            ;;
    esac
done

# Resolve repo and PR number if not provided
if [[ -z "$repo" ]]; then
    repo="$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null || true)"
    if [[ -z "$repo" ]]; then
        echo "Error: Could not determine GitHub repository. Specify with --repo OWNER/REPO." >&2
        exit 2
    fi
fi

if [[ -z "$pr" ]]; then
    pr="$(gh pr view --json number -q .number 2>/dev/null || true)"
    if [[ -z "$pr" ]]; then
        echo "Error: Could not determine PR number for current branch. Specify PR_NUMBER." >&2
        exit 2
    fi
fi

owner="${repo%%/*}"
name="${repo#*/}"

WORK_TMP="$(mktemp -d)"
trap 'rm -rf "$WORK_TMP"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

run_with_budget() {
    # Bound a command by a remaining-seconds budget when one is passed, so a
    # slow GitHub call cannot run past the watch cap unnoticed.
    local budget="${1:-}"
    shift
    if [[ -n "$budget" ]] && command -v timeout >/dev/null 2>&1; then
        if [[ "$budget" -lt 1 ]]; then
            return 124
        fi
        timeout "${budget}s" "$@"
    else
        "$@"
    fi
}

gh_api_get_optional() {
    # Run gh api GET (optionally paginated); treat HTTP 404 and the GitHub Free
    # plan-gate HTTP 403 as "not configured" (exit 0, empty stdout). Propagate
    # timeouts (124) and all other errors loudly.
    local budget="$1"
    local paginate="$2"
    local endpoint="$3"
    local err_file="$WORK_TMP/gh_api.err"
    local out status=0
    local -a cmd=(gh api)
    if [[ "$paginate" -eq 1 ]]; then
        cmd+=(--paginate)
    fi
    cmd+=("$endpoint")
    out="$(run_with_budget "$budget" "${cmd[@]}" 2>"$err_file")" || status=$?
    if [[ "$status" -ne 0 ]]; then
        if [[ "$status" -eq 124 ]]; then
            return 124
        fi
        if grep -qE 'HTTP 404|"status":"404"' "$err_file"; then
            return 0
        fi
        if grep -qE 'HTTP 403|"status":"403"' "$err_file" && grep -qi 'Upgrade to GitHub Pro or make this repository public to enable this feature' "$err_file"; then
            return 0
        fi
        cat "$err_file" >&2
        return "$status"
    fi
    printf '%s' "$out"
}

fetch_pr_meta() {
    local budget="${1:-}"
    local err_file="${2:-$WORK_TMP/meta.err}"
    # shellcheck disable=SC2016
    local query='
query($owner: String!, $name: String!, $pr: Int!) {
  repository(owner: $owner, name: $name) {
    pullRequest(number: $pr) {
      baseRefName
      headRefOid
      reviewThreads(first: 100) {
        nodes {
          id
          isResolved
          comments(first: 1) {
            nodes {
              path
              line
              author { login }
            }
          }
        }
      }
    }
  }
}'
    local out status=0
    out="$(run_with_budget "$budget" gh api graphql -f query="$query" -F owner="$owner" -F name="$name" -F pr="$pr" 2>"$err_file")" || status=$?
    if [[ "$status" -ne 0 ]]; then
        # gh api graphql exits non-zero when a response contains .errors[], even
        # alongside usable data. Pass partial responses through when both
        # headRefOid and baseRefName are valid strings so wait_for_ci can keep
        # polling CI and handle review-thread errors cleanly.
        if [[ "$status" -ne 124 && -n "$out" ]] \
            && printf '%s' "$out" | jq -e '(.errors | type) == "array" and (.data.repository.pullRequest.headRefOid | type == "string" and length > 0) and (.data.repository.pullRequest.baseRefName | type == "string" and length > 0)' >/dev/null 2>&1; then
            printf '%s' "$out"
            return 0
        fi
        if [[ "$status" -ne 124 ]]; then
            cat "$err_file" >&2
        fi
        return "$status"
    fi
    printf '%s' "$out"
}

# Shared helpers for extracting and formatting unresolved review threads
# (including outdated threads).
filter_unresolved_threads() {
    printf '%s\n' "$1" | jq -e '
        if type != "object" then
            error("missing reviewThreads nodes")
        elif (.errors | type) == "array" and (.errors | length) > 0 then
            error((([.errors[] | objects | .message | strings | select(test("\\S"))] | .[0])) // "graphql error")
        elif (.data.repository.pullRequest.reviewThreads.nodes | type) == "array" then
            [.data.repository.pullRequest.reviewThreads.nodes[] | select(.isResolved == false)]
        else
            error("missing reviewThreads nodes")
        end
    '
}

print_unresolved_threads() {
    printf '%s\n' "$1" | jq -r '.[] | "    - Thread " + .id + " by @" + (.comments.nodes[0].author.login // "unknown") + " on " + (.comments.nodes[0].path // "file") + ":" + ((.comments.nodes[0].line // 0)|tostring)'
}

print_stuck() {
    local last_err="$1"
    local base_msg="${2:-CI checks on $repo #$pr still pending or unreported after ${timeout}s}"
    if [[ -n "$last_err" ]]; then
        echo "STUCK: ${base_msg} (last review thread error: $last_err). Leave not-Ready for a later pass (CI failure check or a re-check)." >&2
    else
        echo "STUCK: ${base_msg}. Leave not-Ready for a later pass (CI failure check or a re-check)." >&2
    fi
}

fetch_checks() {
    # Bound the request by a remaining-seconds budget when one is passed.
    # Treat "no checks reported" as an empty array; propagate timeouts and other errors.
    local budget="${1:-}"
    local err_file="${2:-$WORK_TMP/checks.err}"
    local out status=0
    out="$(run_with_budget "$budget" gh pr checks "$pr" --repo "$repo" --json name,state,bucket 2>"$err_file")" || status=$?
    if [[ "$status" -ne 0 ]]; then
        if [[ "$status" -eq 124 ]]; then
            return 124
        fi
        if grep -qi 'no checks reported' "$err_file"; then
            echo "[]"
            return 0
        fi
        cat "$err_file" >&2
        return "$status"
    fi
    printf '%s\n' "$out"
}

fetch_active_runs() {
    local head_oid="$1"
    local budget="${2:-}"
    local err_file="${3:-$WORK_TMP/runs.err}"
    local out status=0
    # Return queued/in-progress/waiting/requested/pending workflow runs on head_oid.
    # Jobs for a queued run do not exist yet, so gh pr checks and statusCheckRollup omit them.
    out="$(run_with_budget "$budget" gh api --paginate "repos/$owner/$name/actions/runs?head_sha=$head_oid&per_page=100" --jq '.workflow_runs[] | select(.status != "completed") | {name: (.name // "workflow"), status: (.status // "unknown")}' 2>"$err_file")" || status=$?
    if [[ "$status" -ne 0 ]]; then
        # gh api graphql exits non-zero when a response contains .errors[], even
        # alongside usable data. Pass partial responses through when both
        # headRefOid and baseRefName are valid strings so wait_for_ci can keep
        # polling CI and handle review-thread errors cleanly.
        if [[ "$status" -ne 124 && -n "$out" ]] \
            && printf '%s' "$out" | jq -e '(.errors | type) == "array" and (.data.repository.pullRequest.headRefOid | type == "string" and length > 0) and (.data.repository.pullRequest.baseRefName | type == "string" and length > 0)' >/dev/null 2>&1; then
            printf '%s' "$out"
            return 0
        fi
        if [[ "$status" -ne 124 ]]; then
            cat "$err_file" >&2
        fi
        return "$status"
    fi
    if [[ -z "$out" ]]; then
        echo "[]"
    elif ! printf '%s\n' "$out" | jq -s '.' 2>"$err_file"; then
        cat "$err_file" >&2
        return 65
    fi
}

is_permanent_api_error() {
    local err_file="$1"
    if grep -qE 'HTTP (401|404)|"status":"(401|404)"' "$err_file"; then
        return 0
    fi
    if grep -qE 'HTTP 403|"status":"403"' "$err_file" && ! grep -qiE 'rate limit|retry-after' "$err_file"; then
        return 0
    fi
    return 1
}

json_array_len() {
    printf '%s' "$1" | jq -ser 'if length == 1 and (.[0] | type == "array") and (.[0] | all(type == "object")) then .[0] | length else error("expected JSON array of objects") end'
}

fetch_required_contexts() {
    local base_ref="$1"
    local budget="${2:-}"
    local encoded_base rules_json="[]" prot_json="[]" status=0
    local rules_raw prot_raw start_ts rem_budget=""

    encoded_base="$(jq -rn --arg r "$base_ref" '$r | @uri')" || return 65
    start_ts="$(date +%s)"
    rem_budget="$budget"

    # Repository rulesets (modern GitHub branch protection)
    : > "$WORK_TMP/gh_api.err"
    rules_raw="$(gh_api_get_optional "$rem_budget" 1 "repos/$owner/$name/rules/branches/$encoded_base?per_page=100")" || status=$?
    if [[ "$status" -ne 0 ]]; then
        return "$status"
    fi
    if [[ -n "$rules_raw" ]]; then
        rules_json="$(printf '%s' "$rules_raw" | jq -s 'add // [] | [.[] | select(.type == "required_status_checks") | .parameters.required_status_checks[]?.context | select(type == "string" and length > 0)] | unique')" || return 65
    fi

    if [[ -n "$budget" ]]; then
        rem_budget=$((budget - ($(date +%s) - start_ts)))
        if [[ "$rem_budget" -lt 1 ]]; then
            return 124
        fi
    fi

    # Classic branch protection via read-only branch endpoint (avoids admin-only 403/404)
    : > "$WORK_TMP/gh_api.err"
    prot_raw="$(gh_api_get_optional "$rem_budget" 0 "repos/$owner/$name/branches/$encoded_base")" || status=$?
    if [[ "$status" -ne 0 ]]; then
        return "$status"
    fi
    if [[ -n "$prot_raw" ]]; then
        prot_json="$(printf '%s' "$prot_raw" | jq '(.protection.required_status_checks // {}) | if .enforcement_level == "off" then [] else ([.contexts[]?] + [.checks[]?.context] | map(select(type == "string" and length > 0)) | unique) end')" || return 65
    fi

    jq -n --argjson a "$rules_json" --argjson b "$prot_json" '($a + $b) | unique' || return 65
}

missing_required_contexts() {
    local required_json="$1"
    local checks_json="$2"
    printf '%s' "$required_json" > "$WORK_TMP/required.json"
    printf '%s' "$checks_json" > "$WORK_TMP/checks.json"
    jq -n --slurpfile req "$WORK_TMP/required.json" --slurpfile checks "$WORK_TMP/checks.json" \
        '($checks[0] | map(.name)) as $reported | [$req[0][] | select(. as $r | ($reported | index($r)) == null)]'
}

# Ready rule: CANCELLED/TIMED_OUT/FAILURE count as fail. gh puts cancellations
# in the `cancel` bucket, not `fail`.
list_failures() {
    echo "$1" | jq -r '.[] | select(.bucket == "fail" or .bucket == "cancel") | "    - " + (if .bucket == "cancel" then "CANCELLED: " else "FAILED: " end) + .name'
}

# Wait for this PR's checks, active workflow runs, and required contexts until
# they all finish, any check fails (including CANCELLED), an unresolved review
# thread appears, or the cap is hit. Prints progress; returns 0 (done, no
# failures), 1 (failed or unresolved threads), 3 (stuck).
wait_for_ci() {
    local start_time="$1"
    local head_oid="$2"
    local base_ref="$3"
    local required_json="$4"
    local meta_json="$5"
    local current_time elapsed remaining sleep_for
    local new_head_oid new_base_ref new_required_json meta_status req_status
    local checks_json active_runs_json missing_req_json
    local pending_count failing_count check_count active_run_count missing_req_count
    local checks_status runs_status checks_ok runs_ok
    local threads_json="[]" threads_status=0 unresolved_count=0 threads_err last_threads_err="" last_threads_key=""
    local reason_note err_key probe_budget
    local first_poll=1

    while true; do
        current_time="$(date +%s)"
        elapsed=$((current_time - start_time))
        remaining=$((timeout - elapsed))
        if [[ "$remaining" -le 0 ]]; then
            print_stuck "$last_threads_err"
            return 3
        fi

        # Refresh PR head SHA, base ref, and review threads on subsequent polls
        # so a new push does not leave --watch waiting on an obsolete SHA and
        # new review feedback fails fast.
        if [[ "$first_poll" -eq 0 ]]; then
            meta_status=0
            meta_json="$(fetch_pr_meta "$remaining" "$WORK_TMP/meta.err")" || meta_status=$?
            current_time="$(date +%s)"
            elapsed=$((current_time - start_time))
            remaining=$((timeout - elapsed))
            if [[ "$meta_status" -eq 124 ]]; then
                print_stuck "$last_threads_err" "Timed out querying PR metadata for $repo #$pr after ${timeout}s"
                return 3
            elif [[ "$meta_status" -ne 0 ]]; then
                if is_permanent_api_error "$WORK_TMP/meta.err"; then
                    echo "FAIL: Permanent API error querying PR metadata on $repo #$pr." >&2
                    return 1
                fi
                if [[ "$remaining" -le 0 ]]; then
                    print_stuck "$last_threads_err"
                    return 3
                fi
                echo "Waiting for GitHub PR metadata query on $repo #$pr (${elapsed}s / ${timeout}s)..."
                sleep_for=10
                if [[ "$remaining" -lt "$sleep_for" ]]; then
                    sleep_for="$remaining"
                fi
                sleep "$sleep_for"
                continue
            fi

            new_head_oid="$(printf '%s' "$meta_json" | jq -er '.data.repository.pullRequest.headRefOid // empty')" || {
                echo "FAIL: Could not resolve headRefOid for $repo #$pr." >&2
                return 1
            }
            new_base_ref="$(printf '%s' "$meta_json" | jq -er '.data.repository.pullRequest.baseRefName // empty')" || {
                echo "FAIL: Could not resolve baseRefName for $repo #$pr." >&2
                return 1
            }
            if [[ "$new_head_oid" != "$head_oid" ]]; then
                echo "Detected new head commit on $repo #$pr (${head_oid:0:7} -> ${new_head_oid:0:7}); refreshing watch."
                head_oid="$new_head_oid"
            fi
            if [[ "$new_base_ref" != "$base_ref" ]]; then
                if [[ "$remaining" -le 0 ]]; then
                    print_stuck "$last_threads_err"
                    return 3
                fi
                req_status=0
                new_required_json="$(fetch_required_contexts "$new_base_ref" "$remaining")" || req_status=$?
                current_time="$(date +%s)"
                elapsed=$((current_time - start_time))
                remaining=$((timeout - elapsed))
                if [[ "$req_status" -eq 124 ]]; then
                    print_stuck "$last_threads_err" "Timed out querying required checks for $repo #$pr after ${timeout}s"
                    return 3
                elif [[ "$req_status" -eq 65 ]]; then
                    echo "FAIL: Invalid required status checks JSON for $repo #$pr ($new_base_ref)." >&2
                    return 1
                elif [[ "$req_status" -ne 0 ]]; then
                    if is_permanent_api_error "$WORK_TMP/gh_api.err"; then
                        echo "FAIL: Permanent API error querying required status checks for $repo #$pr ($new_base_ref)." >&2
                        return 1
                    fi
                    if [[ "$remaining" -le 0 ]]; then
                        print_stuck "$last_threads_err"
                        return 3
                    fi
                    echo "Waiting for required status checks query for $repo #$pr ($new_base_ref; ${elapsed}s / ${timeout}s)..."
                    sleep_for=10
                    if [[ "$remaining" -lt "$sleep_for" ]]; then
                        sleep_for="$remaining"
                    fi
                    sleep "$sleep_for"
                    continue
                fi
                required_json="$new_required_json"
                base_ref="$new_base_ref"
            fi
            if [[ "$remaining" -le 0 ]]; then
                print_stuck "$last_threads_err"
                return 3
            fi
        fi
        first_poll=0

        # Parse review threads already returned in meta_json before blocking on
        # CI queries so a slow/timed-out workflow-run or checks probe cannot
        # hide known unresolved feedback.
        threads_status=0
        unresolved_count=0
        threads_json="[]"
        : > "$WORK_TMP/threads.err"
        threads_json="$(filter_unresolved_threads "$meta_json" 2>"$WORK_TMP/threads.err")" || threads_status=$?
        threads_err="$(sed -n '/[^[:space:]]/{s/^jq: error (at [^)]*): //;s/^jq: parse error: //;p;q;}' "$WORK_TMP/threads.err" 2>/dev/null || true)"
        if [[ -z "${threads_err//[[:space:]]/}" ]]; then
            threads_err=""
        fi
        if [[ "$threads_status" -ne 0 ]]; then
            threads_json="[]"
            if [[ -n "$threads_err" ]]; then
                last_threads_err="$threads_err"
            fi
        else
            last_threads_err=""
            last_threads_key=""
            unresolved_count="$(printf '%s' "$threads_json" | jq 'length')"
        fi

        probe_budget="$remaining"
        if [[ "$unresolved_count" -gt 0 && "$probe_budget" -gt 10 ]]; then
            probe_budget=10
        fi

        # Query active workflow runs BEFORE checks to avoid a TOCTOU race where a
        # finishing workflow disappears after checks were already read.
        runs_status=0
        runs_ok=1
        active_runs_json="$(fetch_active_runs "$head_oid" "$probe_budget" "$WORK_TMP/runs.err")" || runs_status=$?
        current_time="$(date +%s)"
        elapsed=$((current_time - start_time))
        remaining=$((timeout - elapsed))

        if [[ "$runs_status" -ne 0 ]]; then
            if [[ "$runs_status" -eq 124 ]]; then
                if [[ "$unresolved_count" -gt 0 ]]; then
                    echo "UNRESOLVED: $unresolved_count unresolved review thread(s) on $repo #$pr (${elapsed}s; exiting early while CI check status is unavailable)."
                    print_unresolved_threads "$threads_json"
                    return 1
                fi
                print_stuck "$last_threads_err"
                return 3
            fi
            if [[ "$runs_status" -eq 65 ]]; then
                echo "FAIL: Invalid workflow runs JSON returned for $repo #$pr." >&2
                return 1
            fi
            if is_permanent_api_error "$WORK_TMP/runs.err"; then
                echo "FAIL: Permanent API error querying workflow runs on $repo #$pr." >&2
                return 1
            fi
            if [[ "$remaining" -le 0 ]]; then
                if [[ "$unresolved_count" -gt 0 ]]; then
                    echo "UNRESOLVED: $unresolved_count unresolved review thread(s) on $repo #$pr (${elapsed}s; exiting early while CI check status is unavailable)."
                    print_unresolved_threads "$threads_json"
                    return 1
                fi
                print_stuck "$last_threads_err"
                return 3
            fi
            runs_ok=0
            active_runs_json="[]"
        fi

        active_run_count="$(json_array_len "$active_runs_json")" || {
            echo "FAIL: Invalid workflow runs JSON returned for $repo #$pr." >&2
            return 1
        }

        if [[ "$remaining" -le 0 ]]; then
            if [[ "$unresolved_count" -gt 0 ]]; then
                echo "UNRESOLVED: $unresolved_count unresolved review thread(s) on $repo #$pr (${elapsed}s; exiting early while CI check status is unavailable)."
                print_unresolved_threads "$threads_json"
                return 1
            fi
            print_stuck "$last_threads_err"
            return 3
        fi

        probe_budget="$remaining"
        if [[ "$unresolved_count" -gt 0 && "$probe_budget" -gt 10 ]]; then
            probe_budget=10
        fi

        checks_status=0
        checks_ok=1
        checks_json="$(fetch_checks "$probe_budget" "$WORK_TMP/checks.err")" || checks_status=$?
        current_time="$(date +%s)"
        elapsed=$((current_time - start_time))
        remaining=$((timeout - elapsed))

        if [[ "$checks_status" -ne 0 ]]; then
            if [[ "$checks_status" -eq 124 ]]; then
                if [[ "$unresolved_count" -gt 0 ]]; then
                    echo "UNRESOLVED: $unresolved_count unresolved review thread(s) on $repo #$pr (${elapsed}s; exiting early while CI check status is unavailable)."
                    print_unresolved_threads "$threads_json"
                    return 1
                fi
                print_stuck "$last_threads_err"
                return 3
            fi
            if is_permanent_api_error "$WORK_TMP/checks.err"; then
                echo "FAIL: Permanent API error querying CI checks on $repo #$pr." >&2
                return 1
            fi
            if [[ "$remaining" -le 0 ]]; then
                if [[ "$unresolved_count" -gt 0 ]]; then
                    echo "UNRESOLVED: $unresolved_count unresolved review thread(s) on $repo #$pr (${elapsed}s; exiting early while CI check status is unavailable)."
                    print_unresolved_threads "$threads_json"
                    return 1
                fi
                print_stuck "$last_threads_err"
                return 3
            fi
            checks_ok=0
            checks_json="[]"
        fi

        check_count="$(json_array_len "$checks_json")" || {
            echo "FAIL: Invalid CI checks JSON returned for $repo #$pr." >&2
            return 1
        }
        pending_count="$(printf '%s' "$checks_json" | jq -er '[.[] | select(.bucket == "pending")] | length')" || {
            echo "FAIL: Invalid CI checks JSON returned for $repo #$pr." >&2
            return 1
        }
        failing_count="$(printf '%s' "$checks_json" | jq -er '[.[] | select(.bucket == "fail" or .bucket == "cancel")] | length')" || {
            echo "FAIL: Invalid CI checks JSON returned for $repo #$pr." >&2
            return 1
        }

        # Conclusive failure is reported even if the fetch landed just past the cap.
        if [[ "$failing_count" -gt 0 ]]; then
            echo "FAILED: $failing_count CI check(s) failed on $repo #$pr."
            list_failures "$checks_json"
            return 1
        fi

        if [[ "$checks_ok" -eq 1 ]]; then
            missing_req_json="$(missing_required_contexts "$required_json" "$checks_json")" || {
                echo "FAIL: Could not compare required checks for $repo #$pr." >&2
                return 1
            }
            missing_req_count="$(printf '%s' "$missing_req_json" | jq -er 'length')" || {
                echo "FAIL: Invalid missing required checks JSON for $repo #$pr." >&2
                return 1
            }
        else
            missing_req_count=0
        fi

        if [[ "$checks_ok" -eq 1 && "$runs_ok" -eq 1 && "$check_count" -gt 0 && "$pending_count" -eq 0 && "$active_run_count" -eq 0 && "$missing_req_count" -eq 0 ]]; then
            # Conclusive completion, even if the fetch landed just past the cap.
            echo "CI checks finished on $repo #$pr (${elapsed}s; 0 pending, 0 failing)."
            return 0
        fi

        if [[ "$threads_status" -ne 0 ]]; then
            if [[ "$remaining" -le 0 ]]; then
                print_stuck "$last_threads_err"
                return 3
            fi
            err_key="${threads_err:-__EMPTY__}"
            if [[ "$err_key" != "$last_threads_key" ]]; then
                if [[ -n "$threads_err" ]]; then
                    echo "Note: could not check review threads on $repo #$pr ($threads_err); retrying..." >&2
                else
                    echo "Note: could not check review threads on $repo #$pr; retrying..." >&2
                fi
                last_threads_key="$err_key"
            fi
        elif [[ "$unresolved_count" -gt 0 ]]; then
            if [[ "$checks_ok" -eq 0 || "$runs_ok" -eq 0 ]]; then
                reason_note="exiting early while CI check status is unavailable"
            elif [[ "$check_count" -eq 0 && "$active_run_count" -eq 0 && "$missing_req_count" -eq 0 ]]; then
                reason_note="exiting early before CI checks appeared"
            else
                reason_note="exiting early while CI is still pending"
            fi
            echo "UNRESOLVED: $unresolved_count unresolved review thread(s) on $repo #$pr (${elapsed}s; $reason_note)."
            print_unresolved_threads "$threads_json"
            return 1
        fi

        if [[ "$remaining" -le 0 ]]; then
            print_stuck "$last_threads_err"
            return 3
        fi

        if [[ "$checks_ok" -eq 0 || "$runs_ok" -eq 0 ]]; then
            echo "Waiting for GitHub CI status query on $repo #$pr (${elapsed}s / ${timeout}s)..."
        elif [[ "$check_count" -eq 0 && "$active_run_count" -eq 0 && "$missing_req_count" -eq 0 ]]; then
            echo "Waiting for CI checks to appear on $repo #$pr (${elapsed}s / ${timeout}s)..."
        else
            echo "Waiting for CI on $repo #$pr (${pending_count} pending check(s), ${active_run_count} active workflow run(s), ${missing_req_count} missing required check(s); ${elapsed}s / ${timeout}s)..."
        fi
        # Sleep up to 10s, but not past the cap, so a short --timeout is honored.
        sleep_for=10
        if [[ "$remaining" -lt "$sleep_for" ]]; then
            sleep_for="$remaining"
        fi
        sleep "$sleep_for"
    done
}

check_pr() {
    # shellcheck disable=SC2016
    local query='
query($owner: String!, $name: String!, $pr: Int!) {
  repository(owner: $owner, name: $name) {
    pullRequest(number: $pr) {
      state
      mergeable
      baseRefName
      headRefName
      headRefOid
      commits(last: 1) {
        nodes {
          commit {
            statusCheckRollup {
              state
            }
          }
        }
      }
      reviewThreads(first: 100) {
        totalCount
        nodes {
          id
          isResolved
          comments(first: 1) {
            nodes {
              path
              line
              author { login }
            }
          }
        }
      }
    }
  }
}'

    local pr_data
    pr_data="$(gh api graphql -f query="$query" -F owner="$owner" -F name="$name" -F pr="$pr")"

    local state mergeable base_ref head_ref head_oid status_state
    state="$(echo "$pr_data" | jq -r '.data.repository.pullRequest.state // empty')"
    mergeable="$(echo "$pr_data" | jq -r '.data.repository.pullRequest.mergeable // empty')"
    base_ref="$(echo "$pr_data" | jq -r '.data.repository.pullRequest.baseRefName // empty')"
    head_ref="$(echo "$pr_data" | jq -r '.data.repository.pullRequest.headRefName // empty')"
    head_oid="$(echo "$pr_data" | jq -r '.data.repository.pullRequest.headRefOid // empty')"
    status_state="$(echo "$pr_data" | jq -r '.data.repository.pullRequest.commits.nodes[0].commit.statusCheckRollup.state // empty')"

    if [[ -z "$state" || -z "$head_oid" || -z "$base_ref" ]]; then
        echo "FAIL: Could not query PR #$pr in $repo"
        return 1
    fi

    local failed=0
    echo "=== Ready Check: $repo #$pr ==="

    # 1. PR State
    if [[ "$state" == "OPEN" ]]; then
        echo "  ✓ State: OPEN"
    else
        echo "  ✗ State: $state (must be OPEN)"
        failed=1
    fi

    # 2. Mergeability
    if [[ "$mergeable" == "MERGEABLE" ]]; then
        echo "  ✓ Mergeable: MERGEABLE"
    else
        echo "  ✗ Mergeable: $mergeable (must be MERGEABLE)"
        failed=1
    fi

    # 3. Behind base check
    local behind_by
    behind_by="$(gh api "repos/$owner/$name/compare/$base_ref...$head_ref" --jq '.behind_by' 2>/dev/null || echo "unknown")"
    if [[ "$behind_by" == "0" ]]; then
        echo "  ✓ Base ref alignment: 0 commits behind $base_ref"
    else
        echo "  ✗ Base ref alignment: $behind_by commits behind $base_ref (must be 0; merge $base_ref)"
        failed=1
    fi

    # 4. Review threads
    local unresolved_threads
    unresolved_threads="$(filter_unresolved_threads "$pr_data")"
    local unresolved_count
    unresolved_count="$(printf '%s' "$unresolved_threads" | jq 'length')"
    if [[ "$unresolved_count" -eq 0 ]]; then
        echo "  ✓ Review threads: 0 unresolved"
    else
        echo "  ✗ Review threads: $unresolved_count unresolved threads block Ready"
        print_unresolved_threads "$unresolved_threads"
        failed=1
    fi

    # 5. CI Status checks, active workflow runs, and required check contexts
    local checks_json="[]" active_runs_json="[]" required_json="[]" missing_req_json="[]"
    local checks_ok=1 runs_ok=1 req_ok=1
    local pending_count=0 failing_count=0 active_run_count=0 missing_req_count=0 total_pending=0

    # Query active workflow runs BEFORE checks to avoid a TOCTOU race where a
    # finishing workflow disappears after checks were already read.
    if ! active_runs_json="$(fetch_active_runs "$head_oid")"; then
        echo "  ✗ Workflow runs: failed to query active workflow runs for $head_oid"
        runs_ok=0
        active_runs_json="[]"
        failed=1
    elif ! active_run_count="$(json_array_len "$active_runs_json" 2>/dev/null)"; then
        echo "  ✗ Workflow runs: invalid JSON returned for active workflow runs"
        runs_ok=0
        active_runs_json="[]"
        failed=1
    fi

    if ! checks_json="$(fetch_checks)"; then
        echo "  ✗ CI Checks: failed to query check runs"
        checks_ok=0
        checks_json="[]"
        failed=1
    elif ! json_array_len "$checks_json" >/dev/null 2>&1; then
        echo "  ✗ CI Checks: invalid JSON returned for check runs"
        checks_ok=0
        checks_json="[]"
        failed=1
    else
        pending_count="$(printf '%s' "$checks_json" | jq -er '[.[] | select(.bucket == "pending")] | length')"
        failing_count="$(printf '%s' "$checks_json" | jq -er '[.[] | select(.bucket == "fail" or .bucket == "cancel")] | length')"
    fi

    if ! required_json="$(fetch_required_contexts "$base_ref")"; then
        echo "  ✗ Required checks: failed to query required status checks for $base_ref"
        req_ok=0
        required_json="[]"
        failed=1
    elif [[ "$checks_ok" -eq 1 ]]; then
        missing_req_json="$(missing_required_contexts "$required_json" "$checks_json")"
        missing_req_count="$(echo "$missing_req_json" | jq 'length')"
    fi

    total_pending=$((pending_count + active_run_count + missing_req_count))

    if [[ "$checks_ok" -eq 1 && "$runs_ok" -eq 1 && "$req_ok" -eq 1 && "$total_pending" -eq 0 && "$failing_count" -eq 0 && "$status_state" == "SUCCESS" ]]; then
        echo "  ✓ CI Checks: SUCCESS (0 pending, 0 failing)"
    else
        if [[ "$checks_ok" -eq 1 && "$runs_ok" -eq 1 && "$req_ok" -eq 1 ]]; then
            echo "  ✗ CI Checks: ${status_state:-UNKNOWN} ($total_pending pending, $failing_count failing)"
        elif [[ "$failing_count" -gt 0 || "$total_pending" -gt 0 || ( "$checks_ok" -eq 1 && -n "$status_state" && "$status_state" != "SUCCESS" ) ]]; then
            echo "  ✗ CI Checks: ${status_state:-UNKNOWN} (incomplete status; $total_pending pending, $failing_count failing)"
        fi
        if [[ "$failing_count" -gt 0 ]]; then
            list_failures "$checks_json"
        fi
        if [[ "$pending_count" -gt 0 ]]; then
            echo "$checks_json" | jq -r '.[] | select(.bucket == "pending") | "    - PENDING: " + .name'
        fi
        if [[ "$active_run_count" -gt 0 ]]; then
            echo "$active_runs_json" | jq -r '.[] | "    - PENDING WORKFLOW: " + .name + " (" + .status + ")"'
        fi
        if [[ "$missing_req_count" -gt 0 ]]; then
            echo "$missing_req_json" | jq -r '.[] | "    - PENDING REQUIRED: " + . + " (not yet reported)"'
        fi
        failed=1
    fi

    if [[ "$failed" -eq 0 ]]; then
        echo "==> PR #$pr is READY for review."
        return 0
    else
        echo "==> PR #$pr is NOT ready."
        return 1
    fi
}

if [[ "$watch" -eq 1 ]]; then
    watch_start="$(date +%s)"
    meta_status=0
    meta_json="$(fetch_pr_meta "$timeout")" || meta_status=$?
    if [[ "$meta_status" -eq 124 ]]; then
        echo "STUCK: Timed out querying PR metadata for $repo #$pr after ${timeout}s." >&2
        exit 3
    elif [[ "$meta_status" -ne 0 ]]; then
        echo "FAIL: Could not query PR metadata for $repo #$pr" >&2
        exit 1
    fi

    head_oid="$(printf '%s' "$meta_json" | jq -er '.data.repository.pullRequest.headRefOid // empty')" || {
        echo "FAIL: Could not resolve headRefOid for $repo #$pr." >&2
        exit 1
    }
    base_ref="$(printf '%s' "$meta_json" | jq -er '.data.repository.pullRequest.baseRefName // empty')" || {
        echo "FAIL: Could not resolve baseRefName for $repo #$pr." >&2
        exit 1
    }

    remaining=$((timeout - ($(date +%s) - watch_start)))
    req_status=0
    required_json="$(fetch_required_contexts "$base_ref" "$remaining")" || req_status=$?
    if [[ "$req_status" -eq 124 ]]; then
        echo "STUCK: Timed out querying required checks for $repo #$pr after ${timeout}s." >&2
        exit 3
    elif [[ "$req_status" -eq 65 ]]; then
        echo "FAIL: Invalid required status checks JSON for $repo #$pr ($base_ref)." >&2
        exit 1
    elif [[ "$req_status" -ne 0 ]]; then
        echo "FAIL: Could not query required status checks for $repo #$pr ($base_ref)" >&2
        exit 1
    fi

    ci_status=0
    wait_for_ci "$watch_start" "$head_oid" "$base_ref" "$required_json" "$meta_json" || ci_status=$?
    if [[ "$ci_status" -ne 0 ]]; then
        exit "$ci_status"
    fi
fi

check_pr
