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
        \~) printf '%s\n' "$HOME" ;;
        \~/*) printf '%s\n' "$HOME/${1#\~/}" ;;
        /*) printf '%s\n' "$1" ;;
        *) printf '%s\n' "$cwd/$1" ;;
    esac
}

# Split $cmd on unquoted &&, ||, ;, | while keeping heredoc bodies attached
# only to the command that opened them. Emits "C<cmd>" and "H<heredoc line>".
split_commands() {
    printf '%s\n' "$cmd" | awk '
    function trim(s) {
        sub(/^[ \t]+/, "", s)
        sub(/[ \t]+$/, "", s)
        return s
    }
    function strip_tabs(s) {
        sub(/^\t+/, "", s)
        return s
    }
    { lines[++n] = $0 }
    END {
        sq = sprintf("%c", 39)
        in_sq = 0; in_dq = 0; esc = 0; cont = 0; in_word = 0; pre_esc_word = 0; arith = 0
        seg = ""; ns = 0; nh = 0
        split("", segs); split("", hseg); split("", hdelim); split("", hdash); split("", hfd); split("", hbody); split("", arith_p)
        for (i = 1; i <= n; i++) {
            line = lines[i]
            len = length(line)
            if (!in_sq && !in_dq && !cont) {
                seg = ""; ns = 0; nh = 0; in_word = 0; arith = 0
                split("", segs); split("", hseg); split("", hdelim); split("", hdash); split("", hfd); split("", hbody); split("", arith_p)
            }
            cont = 0
            for (p = 1; p <= len; p++) {
                ch = substr(line, p, 1)
                if (esc) { seg = seg ch; esc = 0; in_word = 1; continue }
                if (in_sq) {
                    seg = seg ch
                    if (ch == sq) in_sq = 0
                    in_word = 1
                    continue
                }
                if (ch == "\\") { pre_esc_word = in_word; seg = seg ch; esc = 1; in_word = 1; continue }
                if (in_dq) {
                    seg = seg ch
                    if (ch == "\"") in_dq = 0
                    in_word = 1
                    continue
                }
                if (ch == sq) { seg = seg ch; in_sq = 1; in_word = 1; continue }
                if (ch == "\"") { seg = seg ch; in_dq = 1; in_word = 1; continue }
                if (ch == "$" && substr(line, p + 1, 2) == "((") {
                    arith++; arith_p[arith] = 0
                    seg = seg "$(("; p += 2; in_word = 1; continue
                }
                nx = substr(line, p + 1, 1)
                if (arith > 0) {
                    if (ch == "(") { arith_p[arith]++; seg = seg ch; continue }
                    if (ch == ")") {
                        if (arith_p[arith] > 0) { arith_p[arith]--; seg = seg ch; continue }
                        if (nx == ")") { seg = seg "))"; p++; arith--; continue }
                    }
                    if ((ch == "&" && nx == "&") || (ch == "|" && nx == "|")) {
                        segs[++ns] = trim(seg); seg = ""; in_word = 0; p++; continue
                    }
                    if (ch == ";" || ch == "|") {
                        segs[++ns] = trim(seg); seg = ""; in_word = 0; continue
                    }
                    seg = seg ch; continue
                }
                if (ch == " " || ch == "\t") {
                    seg = seg ch; in_word = 0; continue
                }
                if (ch == "#" && !in_word) {
                    break
                }
                if ((ch == "&" && nx == "&") || (ch == "|" && nx == "|")) {
                    segs[++ns] = trim(seg); seg = ""; in_word = 0; p++; continue
                }
                if (ch == ";" || ch == "|") {
                    segs[++ns] = trim(seg); seg = ""; in_word = 0; continue
                }
                pv = p > 1 ? substr(line, p - 1, 1) : ""
                if (ch == ">" && nx == "|") {
                    seg = seg ">|"; p++; in_word = 0; continue
                }
                if (ch == "&" && pv != ">" && pv != "<" && nx != ">") {
                    segs[++ns] = trim(seg); seg = ""; in_word = 0; continue
                }
                if (ch == "<" && nx == "<") {
                    if (substr(line, p + 2, 1) == "<") {
                        while (p <= len && substr(line, p, 1) == "<") { seg = seg "<"; p++ }
                        p--; in_word = 0; continue
                    }
                    fd_num = ""
                    if (match(seg, /(^|[ \t;|&()])[0-9]+$/)) {
                        fd_tok = substr(seg, RSTART, RLENGTH)
                        sub(/^[ \t;|&()]/, "", fd_tok)
                        fd_num = fd_tok
                    }
                    seg = seg "<<"
                    p += 2
                    dash = 0
                    if (substr(line, p, 1) == "-") { dash = 1; seg = seg "-"; p++ }
                    while (p <= len && (substr(line, p, 1) == " " || substr(line, p, 1) == "\t")) {
                        seg = seg substr(line, p, 1); p++
                    }
                    delim = ""; has_delim = 0; dsq = 0; ddq = 0; desc = 0
                    while (1) {
                        if (p > len) {
                            if (desc && i < n) {
                                seg = substr(seg, 1, length(seg) - 1)
                                i++; line = lines[i]; len = length(line); p = 1; desc = 0
                                continue
                            }
                            break
                        }
                        dc = substr(line, p, 1)
                        if (desc) {
                            if (ddq && dc != "$" && dc != "`" && dc != "\"" && dc != "\\") delim = delim "\\"
                            seg = seg dc; delim = delim dc; desc = 0; has_delim = 1; p++; continue
                        }
                        if (dsq) {
                            seg = seg dc
                            if (dc == sq) dsq = 0
                            else delim = delim dc
                            has_delim = 1; p++; continue
                        }
                        if (ddq) {
                            seg = seg dc
                            if (dc == "\\") desc = 1
                            else if (dc == "\"") ddq = 0
                            else delim = delim dc
                            has_delim = 1; p++; continue
                        }
                        if (dc == "\\") { seg = seg dc; desc = 1; p++; continue }
                        if (dc == sq) { seg = seg dc; dsq = 1; has_delim = 1; p++; continue }
                        if (dc == "\"") { seg = seg dc; ddq = 1; has_delim = 1; p++; continue }
                        if (dc ~ /[ \t;|&<>()]/) { p--; break }
                        seg = seg dc; delim = delim dc; has_delim = 1; p++
                    }
                    if (has_delim) {
                        nh++
                        hseg[nh] = ns + 1
                        hdelim[nh] = delim
                        hdash[nh] = dash
                        hfd[nh] = (fd_num == "" || fd_num ~ /^0+$/) ? 1 : 0
                    }
                    in_word = 0
                    continue
                }
                if (ch == "(" || ch == ")" || ch == ">" || ch == "<") in_word = 0
                else in_word = 1
                seg = seg ch
            }
            if (esc) {
                seg = substr(seg, 1, length(seg) - 1)
                esc = 0
                in_word = pre_esc_word
                cont = 1
                continue
            }
            if (in_sq || in_dq) {
                seg = seg "\nL"
                continue
            }
            segs[++ns] = trim(seg)
            for (h = 1; h <= nh; h++) {
                body = ""
                while (++i <= n) {
                    bl = lines[i]
                    cmp = hdash[h] ? strip_tabs(bl) : bl
                    if (cmp == hdelim[h]) break
                    body = body "H" bl "\n"
                }
                if (hfd[h]) hbody[hseg[h]] = body
            }
            for (s = 1; s <= ns; s++) {
                if (segs[s] != "") {
                    print "C" segs[s]
                    if (hbody[s] != "") printf "%s", hbody[s]
                }
            }
        }
        if (in_sq || in_dq || cont) {
            segs[++ns] = trim(seg)
            for (s = 1; s <= ns; s++) {
                if (segs[s] != "") print "C" segs[s]
            }
        }
    }'
}

# Extract --body-file / -F value using quote-aware flag tokenization so values
# of --title, --body, etc. are never mistaken for flags.
body_file_arg() {
    printf '%s\n' "$1" | awk '
    { lines[++ln] = $0 }
    END {
        sq = sprintf("%c", 39)
        in_sq = 0; in_dq = 0; esc = 0; in_tok = 0; tok = ""; tok_quoted = 0; nw = 0; skip_redir = 0
        for (li = 1; li <= ln; li++) {
            line = lines[li]; len = length(line)
            for (p = 1; p <= len; p++) {
                ch = substr(line, p, 1)
                if (esc) {
                    if (in_dq && ch != "$" && ch != "`" && ch != "\"" && ch != "\\") tok = tok "\\"
                    tok = tok ch; in_tok = 1; tok_quoted = 1; esc = 0; continue
                }
                if (in_sq) {
                    if (ch == sq) in_sq = 0
                    else tok = tok ch
                    in_tok = 1; tok_quoted = 1; continue
                }
                if (in_dq) {
                    if (ch == "\\") esc = 1
                    else if (ch == "\"") in_dq = 0
                    else tok = tok ch
                    in_tok = 1; tok_quoted = 1; continue
                }
                if (ch == "\\") { esc = 1; in_tok = 1; tok_quoted = 1; continue }
                if (ch == sq) { in_sq = 1; in_tok = 1; tok_quoted = 1; continue }
                if (ch == "\"") { in_dq = 1; in_tok = 1; tok_quoted = 1; continue }
                nx = substr(line, p + 1, 1)
                if ((ch == "&" && nx == ">") || ch == ">" || ch == "<") {
                    if (in_tok) {
                        if (skip_redir) skip_redir = 0
                        else if (tok_quoted || tok !~ /^[0-9]+$/) w[++nw] = tok
                        tok = ""; in_tok = 0; tok_quoted = 0
                    }
                    if (ch == "&" && nx == ">") {
                        p++
                        if (substr(line, p + 1, 1) == ">") p++
                    } else if (ch == ">" && (nx == ">" || nx == "|" || nx == "&")) p++
                    else if (ch == "<") {
                        if (nx == "&" || nx == ">") p++
                        else if (nx == "<") {
                            p++
                            nx2 = substr(line, p + 1, 1)
                            if (nx2 == "-" || nx2 == "<") p++
                        }
                    }
                    skip_redir = 1
                    continue
                }
                if (ch == " " || ch == "\t") {
                    if (in_tok) {
                        if (skip_redir) skip_redir = 0
                        else w[++nw] = tok
                        tok = ""; in_tok = 0; tok_quoted = 0
                    }
                    continue
                }
                tok = tok ch; in_tok = 1
            }
            if (in_sq || in_dq) {
                tok = tok "\n"
            } else if (esc) {
                esc = 0
            } else if (in_tok) {
                if (skip_redir) skip_redir = 0
                else w[++nw] = tok
                tok = ""; in_tok = 0; tok_quoted = 0
            }
        }
        if (in_tok && !skip_redir) w[++nw] = tok
        bf = ""
        for (i = 1; i <= nw; i++) {
            a = w[i]
            if (a == "--") break
            if ((a == "--body-file" || a == "-F") && i < nw) { bf = w[++i]; continue }
            if (index(a, "--body-file=") == 1) { bf = substr(a, 13); continue }
            if (index(a, "-F=") == 1) { bf = substr(a, 4); continue }
            if (index(a, "-F") == 1 && length(a) > 2) { bf = substr(a, 3); continue }
            if (a == "--title" || a == "-t" || a == "--body" || a == "-b" ||
                a == "--base" || a == "-B" || a == "--head" || a == "-H" ||
                a == "--repo" || a == "-R" || a == "--assignee" || a == "-a" ||
                a == "--label" || a == "-l" || a == "--milestone" || a == "-m" ||
                a == "--project" || a == "-p" || a == "--reviewer" || a == "-r" ||
                a == "--template" || a == "-T" || a == "--recover") { i++; continue }
        }
        if (bf != "") print bf
    }'
}

pr_create() {
    # Inspect only this gh pr create command, its effective --body-file, and
    # its stdin heredoc only when --body-file is "-".
    text="$c"
    bf="$(body_file_arg "$c")"
    if [ "$bf" = - ]; then
        text="$text
$hd_text"
    elif [ -n "$bf" ]; then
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

resolve_cd() {
    rc_mode="-L"
    rc_args="$(printf '%s' "$1" | sed -E 's/^[[:space:]]+//')"
    while [ -n "$rc_args" ]; do
        case "$rc_args" in
            "-L"|"-L	"*|"-L "*) rc_mode="-L"; rc_args="${rc_args#-L}" ;;
            "-P"|"-P	"*|"-P "*) rc_mode="-P"; rc_args="${rc_args#-P}" ;;
            "--"|"--	"*|"-- "*) rc_args="$(printf '%s' "${rc_args#--}" | sed -E 's/^[[:space:]]+//')"; break ;;
            *) break ;;
        esac
        rc_args="$(printf '%s' "$rc_args" | sed -E 's/^[[:space:]]+//')"
    done
    rc_target="$(printf '%s' "$rc_args" | tr -d "\"'")"
    case "$rc_target" in
        "") prev_cwd="$cwd"; cwd="$HOME"; return ;;
        "-") [ -z "$prev_cwd" ] || { tmp_cwd="$cwd"; cwd="$prev_cwd"; prev_cwd="$tmp_cwd"; }; return ;;
        \~) rc_target="$HOME" ;;
        \~/*) rc_target="$HOME/${rc_target#\~/}" ;;
    esac
    prev_cwd="$cwd"
    if [ "$rc_mode" = -P ]; then
        next_cwd="$(cd -- "$cwd" >/dev/null 2>&1 && cd -P -- "$rc_target" >/dev/null 2>&1 && pwd -P)" || next_cwd="$(resolve_path "$rc_target")"
    else
        next_cwd="$(cd -- "$cwd" >/dev/null 2>&1 && cd -L -- "$rc_target" >/dev/null 2>&1 && pwd -L)" || next_cwd="$(resolve_path "$rc_target")"
    fi
    cwd="$next_cwd"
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

# One simple command per line (quote- and heredoc-aware), so prose inside a
# commit message or heredoc is not mistaken for a command, and chained commands
# on a heredoc redirection line are still inspected.
split_commands | {
cwd="$dir"
prev_cwd=""
pending_raw=""
read_raw() {
    if [ -n "$pending_raw" ]; then
        raw="$pending_raw"
        pending_raw=""
    else
        IFS= read -r raw || return 1
    fi
}
while read_raw; do
    case "$raw" in
        C*) c="${raw#C}" ;;
        *) continue ;;
    esac
    while read_raw; do
        case "$raw" in
            L*) c="$c
${raw#L}" ;;
            *) pending_raw="$raw"; break ;;
        esac
    done
    case "$c" in
        "cd")   prev_cwd="$cwd"; cwd="$HOME" ;;
        "cd "*) resolve_cd "${c#cd }" ;;
        "gh issue transfer"*) continue ;;

        "gh pr merge"*)                                   deny "merging a PR" ;;
        "AGENT_GUARD_NO_ISSUE=1 gh pr create"*) continue ;;
        "gh pr create"*)
            hd_text=""
            while read_raw; do
                case "$raw" in
                    H*) hd_text="$hd_text
${raw#H}" ;;
                    *) pending_raw="$raw"; break ;;
                esac
            done
            pr_create ;;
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
