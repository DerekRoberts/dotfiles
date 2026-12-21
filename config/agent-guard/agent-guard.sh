#!/bin/sh
# agent-guard — a readable reminder of the Hard Stops in config/instructions.md
# for a helpful AI agent that forgot one. Not security: it only knows the plain
# forms an agent would normally type.
#
#   agent-guard shell "<command>" [cwd]
#   agent-guard mcp "<tool_name>" "<args json>"
#
# Exit 0 = allow. Exit 2 = deny, reason on stderr.

export PATH="${HOME}/.local/bin:${PATH}"

find_ready_check() {
    if command -v pr-ready-check >/dev/null 2>&1; then
        command -v pr-ready-check
    elif [ -x "$HOME/.local/bin/pr-ready-check" ]; then
        echo "$HOME/.local/bin/pr-ready-check"
    elif [ -x "$(dirname "$0")/../../scripts/pr-ready-check.sh" ]; then
        echo "$(dirname "$0")/../../scripts/pr-ready-check.sh"
    elif [ -x "$(dirname "$0")/../scripts/pr-ready-check.sh" ]; then
        echo "$(dirname "$0")/../scripts/pr-ready-check.sh"
    elif [ -x "$(dirname "$0")/pr-ready-check" ]; then
        echo "$(dirname "$0")/pr-ready-check"
    else
        return 1
    fi
}

deny() {
    echo "agent-guard: $1 needs the user's approval. Stop and ask the user instead." >&2
    exit 2
}

# gh pr create must link an issue: Closes/Fixes/Resolves/Refs #N,
# owner/repo#N, or an issue URL, in that command (and its heredoc) or its
# --body-file. AGENT_GUARD_NO_ISSUE=1 in front of the command is the override.
resolve_path() {
    case "$1" in
        \~) echo "$HOME" ;;
        \~/*) echo "$HOME/${1#\~/}" ;;
        /*) echo "$1" ;;
        *) echo "$cwd/$1" ;;
    esac
}
pr_create() {
    # Inspect only this gh pr create command, any attached heredoc, and its
    # --body-file so unrelated commands cannot satisfy the check.
    text="$c"
    hd_delim="$(printf '%s\n' "$c" | sed -nE "s/.*[[:space:]]<<(-?)[[:space:]]*('([[:alnum:]_.-]+)'|\"([[:alnum:]_.-]+)\"|([[:alnum:]_.-]+))[[:space:]]*$/\1:\3\4\5/p")"
    if [ -n "$hd_delim" ]; then
        hd_dash=""
        case "$hd_delim" in -*) hd_dash=1 ;; esac
        hd_delim="${hd_delim#*:}"
        while IFS= read -r hd_line; do
            text="$text
$hd_line"
            cmp_line="$hd_line"
            if [ -n "$hd_dash" ]; then
                while [ "${cmp_line#	}" != "$cmp_line" ]; do
                    cmp_line="${cmp_line#	}"
                done
            fi
            [ "$cmp_line" = "$hd_delim" ] && break
        done
    fi
    bf="$(printf '%s\n' "$c" | sed -nE "s/.*(--body-file|[[:space:]]-F)[=[:space:]]+(\"([^\"]*)\"|'([^']*)'|([^[:space:]\"']+)).*/\3\4\5/p")"
    if [ -n "$bf" ] && [ "$bf" != - ]; then
        bf="$(resolve_path "$bf")"
        if [ -f "$bf" ]; then
            text="$text
$(cat "$bf")"
        fi
    fi
    printf '%s\n' "$text" | grep -Eiq '(^|[^[:alnum:]])(close[sd]?|fix(e[sd])?|resolve[sd]?|refs?)[:[:space:]]+([[:alnum:]_.-]+/[[:alnum:]_.-]+)?#[0-9]+|(^|[^[:alnum:]_./-])[[:alnum:]_.-]+/[[:alnum:]_.-]+#[0-9]+|github\.com/[^/[:space:]]+/[^/[:space:]]+/issues/[0-9]+' && return
    echo "agent-guard: gh pr create needs an issue reference in the PR body (Closes #N, Refs #N, or owner/repo#N). If no issue exists, prefix the command with AGENT_GUARD_NO_ISSUE=1." >&2
    exit 2
}

if [ "$1" = mcp ]; then
    tool="$2"
    case "$tool" in
        transfer_issue) ;;
        merge_pull_request)  deny "merging a PR" ;;
        *unresolve*)         deny "unresolving a review thread" ;;
        resolve_*|*resolve*thread*) ;;
        *comment*|*review*)  case "$tool" in list_*|get_*) ;; *) deny "commenting or reviewing" ;; esac ;;
        *secret*|update_repository*|delete_repository*) deny "changing repo settings" ;;
        update_issue|update_pull_request|issue_write|pull_request_write)
            # JSON allows whitespace around ":" and the state may be any case.
            args="$(printf '%s' "$3" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')"
            case "$args" in *'"state":"open"'*) deny "reopening an issue or PR" ;; esac ;;
    esac
    exit 0
fi

# Reads a "gh api" command into: path (the endpoint), method (-X/--method,
# or POST when it sends fields with -f/-F/--input), and state (a field sets
# "state" to anything but "closed", i.e. reopens), and open (a field other
# than the query has the value OPEN, e.g. a GraphQL variable -f nextState=OPEN).
gh_field() {
    case "$1" in state=closed|[\"\']state=closed*) ;; state=*|[\"\']state=*) state=1 ;; esac
    case "$1" in query=*|[\"\']query=*) return ;; esac
    v="$(printf '%s' "${1#*=}" | tr -d "\"'" | tr '[:upper:]' '[:lower:]')"
    [ "$v" != open ] || open=1
}
gh_api() {
    path='' method='' fields='' state='' open=''
    set -f
    # shellcheck disable=SC2086 # split into words on purpose
    set -- $1
    set +f
    shift 2
    while [ $# -gt 0 ]; do
        case "$1" in
            -X|--method)               method="$2"; shift ;;
            -X*)                       method="${1#-X}" ;;
            --method=*)                method="${1#*=}" ;;
            -f|-F|--field|--raw-field) fields=1
                                       gh_field "$2"; shift ;;
            -f*|-F*|--field=*|--raw-field=*)
                                       fields=1
                                       case "$1" in
                                           -f*) v="${1#-f}" ;;
                                           -F*) v="${1#-F}" ;;
                                           *)   v="${1#*=}" ;;
                                       esac
                                       gh_field "$v" ;;
            --input|--input=*)         fields=1; [ "$1" = --input ] && shift ;;
            -H|--header|-q|--jq|-t|--template|--hostname|--cache|-p|--preview) shift ;;
            -*) ;;
            *)                         [ -n "$path" ] || path="$1" ;;
        esac
        shift
    done
    [ -n "$method" ] || { [ -n "$fields" ] && method=POST; }
    method="$(printf '%s' "${method:-GET}" | tr '[:lower:]' '[:upper:]')"
}

cmd="$2" dir="${3:-$PWD}"

# One simple command per line, so a commit message that mentions
# "gh pr merge" is not mistaken for one.
printf '%s\n' "$cmd" | sed -E 's/(&&|\|\||;|\|)/\n/g' | {
cwd="$dir"
prev_cwd=""
while read -r c; do
    case "$c" in
        "cd")   prev_cwd="$cwd"; cwd="$HOME" ;;
        "cd -") [ -z "$prev_cwd" ] || { tmp_cwd="$cwd"; cwd="$prev_cwd"; prev_cwd="$tmp_cwd"; } ;;
        "cd "*) next_cwd="$(resolve_path "$(printf '%s' "${c#cd }" | tr -d "\"'")")"; prev_cwd="$cwd"; cwd="$next_cwd" ;;
        "gh issue transfer"*) continue ;;

        "gh pr merge"*)                                   deny "merging a PR" ;;
        "AGENT_GUARD_NO_ISSUE=1 gh pr create"*) continue ;;
        "gh pr create"*)                                  pr_create ;;
        "gh pr ready"*"--undo"*) continue ;;
        "gh pr ready"*)
            pr_arg="${c#gh pr ready}"
            rc="$(find_ready_check)" || rc=""
            if [ -n "$rc" ]; then
                # shellcheck disable=SC2086
                if ! (cd "$dir" && "$rc" $pr_arg >/dev/null 2>&1); then
                    deny "marking PR ready before 'pr-ready-check' passes (unresolved review threads or pending/failing CI)"
                fi
            else
                deny "marking PR ready: 'pr-ready-check' utility not found"
            fi ;;
        "gh project item-edit"*)
            case "$c" in
                *c66ba2dd*|*[Aa]ctive*)
                    rc="$(find_ready_check)" || rc=""
                    if [ -n "$rc" ]; then
                        if ! (cd "$dir" && "$rc" >/dev/null 2>&1); then
                            deny "moving project card to Active before 'pr-ready-check' passes on the PR"
                        fi
                    else
                        deny "moving project card to Active: 'pr-ready-check' utility not found"
                    fi ;;
            esac ;;
        "gh pr comment"*|"gh pr review"*|"gh pr reopen"*) deny "commenting on, reviewing, or reopening a PR" ;;
        "gh pr close"*" -c"*|"gh pr close"*" --comment"*|"gh issue close"*" -c"*|"gh issue close"*" --comment"*) deny "commenting" ;;
        "gh issue comment"*|"gh issue reopen"*|"gh issue delete"*) deny "commenting on, reopening, or deleting an issue" ;;
        "gh repo edit"*|"gh repo archive"*|"gh repo delete"*)     deny "changing repo settings" ;;
        "gh secret set"*|"gh secret delete"*|"gh variable set"*|"gh variable delete"*) deny "changing secrets or variables" ;;
        "gh api "*)
            gh_api "$c"
            case "$path" in
                graphql|[\"\']graphql[\"\'])
                    # Mutations by name. resolveReviewThread,
                    # dismissPullRequestReview, closeIssue and closePullRequest are allowed.
                    # GraphQL ignores whitespace around ":", so "state :" is "state:".
                    graphql_cmd="$(printf '%s' "$c" | sed -E 's/state[[:space:]]*:[[:space:]]*/state:/g')"
                    case "$graphql_cmd" in
                        *unresolveReviewThread*) deny "unresolving a review thread" ;;
                        *markPullRequestReadyForReview*)
                            rc="$(find_ready_check)" || rc=""
                            if [ -n "$rc" ]; then
                                if ! (cd "$dir" && "$rc" >/dev/null 2>&1); then
                                    deny "marking PR ready before 'pr-ready-check' passes"
                                fi
                            else
                                deny "marking PR ready: 'pr-ready-check' utility not found"
                            fi ;;
                        *mergePullRequest*|*enablePullRequestAutoMerge*) deny "merging a PR" ;;
                        *addComment*|*updateIssueComment*|*deleteIssueComment*|*minimizeComment*) deny "commenting" ;;
                        *addPullRequestReview*|*submitPullRequestReview*) deny "reviewing" ;;
                        *updatePullRequestReview*|*deletePullRequestReview*) deny "reviewing" ;;
                        *reopenIssue*|*deleteIssue*|*reopenPullRequest*) deny "reopening or deleting an issue or PR" ;;
                        *updateIssue*state:OPEN*|*updatePullRequest*state:OPEN*) deny "reopening an issue or PR" ;;
                        *updateIssue*|*updatePullRequest*) [ -z "$open" ] || deny "reopening an issue or PR" ;;
                    esac
                    continue ;;
            esac
            [ "$method" = GET ] && continue
            case "$path" in
                */pulls/*/merge*)                          deny "merging a PR" ;;
                */comments*|*/reviews*)                    deny "commenting or reviewing" ;;
                */protection*|*/rulesets*|*/collaborators*) deny "changing repo settings" ;;
                */secrets*|*/variables*)                   deny "changing secrets or variables" ;;
                */issues/[0-9]*|*/pulls/[0-9]*)            [ -z "$state" ] || deny "reopening an issue or PR" ;;
            esac ;;

        "git push"*" -f"|"git push"*" -f "*|"git push"*" --force"*) deny "force-pushing" ;;
        "git push"*" --tags"*)                            deny "pushing tags" ;;
        "git push"*)
            # A tag pushed by name, e.g. "git push origin v1.2.3" or "+v1:v1".
            for a in ${c#git push}; do
                a="${a#+}" a="${a%%:*}"
                case "$a" in
                    -*) ;;
                    refs/tags/*) deny "pushing tags" ;;
                    *) git -C "$dir" show-ref --verify --quiet "refs/tags/$a" 2>/dev/null && deny "pushing tags" ;;
                esac
            done ;;
        "git update-ref"*"refs/tags/"*)                   deny "creating a tag" ;;
        "git tag"|"git tag -l"*|"git tag --list"*)        ;;
        "git tag "*)                                      deny "creating a tag" ;;
    esac
done
exit 0
}
