# follow-up.sh - work on the pull request of a run that has ended.
# shellcheck shell=bash
# Sourced by progress.sh, never run. It needs people.sh, and what progress.sh
# defines before it is called: the state file, the lock and the suite results.
#
# The run is DONE, and its record stays as it was. A follow-up keeps one of its
# own, the last entry of followUps:
#   {id, started, step, pullRequest, remoteHead, accepted, approved, evidence,
#    ended, outcome, endHead}
# step is fixing, approved, pushed or ended. While ended is null the run holds
# the repository as a live run does (RUN_END_JQ says follow-up), and no phase of
# it starts. The one push needs a yes for one commit, over one head of the
# remote branch. The script never pushes: it checks, and prints the command.

# fu_load <state file> [last] — the open follow-up, or with last the newest one.
# FU_ID is 0 where there is none, and the parts of the pull request are then the
# run's own. Every value goes to git, to gh or into a command, so one of
# another shape reads as empty.
# shellcheck disable=SC2016 # a jq program: its $ names are jq's
FU_JQ='def hex: if type == "string" and test("\\A[0-9a-f]{40}([0-9a-f]{24})?\\z") then . else "" end;
  def line: if type == "string" and (test("[\u0000-\u001f\u007f]") | not) then . else "" end;
  (.followUps | if type == "array" then . else [] end) as $all
  | ($all[-1] | if type == "object" and ($last or .ended == null) then . else null end) as $f
  | (if $f == null then pr else ($f | pr) end) as $pr
  | ($all | length), ($f.id | if type == "number" then . else 0 end), ($f.step | line), ($f.remoteHead | hex), ($f.accepted | hex),
    (try $f.approved.head catch null | hex), ($f.outcome | line), ($f.endHead | hex),
    ($pr.address | line), ($pr.head | hex), ($pr.home | line), ($pr.pushAddress | hex), (.branch | line), "."'
fu_load() {
  local got last=false
  [ "${2:-}" != last ] || last=true
  got="$(jqs --argjson last "$last" "$PR_JQ $FU_JQ" "$1")" || die "$1 could not be read"
  { IFS= read -r FU_COUNT; IFS= read -r FU_ID; IFS= read -r FU_STEP; IFS= read -r FU_REMOTE; IFS= read -r FU_ACCEPTED
    IFS= read -r FU_YES; IFS= read -r FU_OUTCOME; IFS= read -r FU_END
    IFS= read -r FU_AT; IFS= read -r FU_HEAD; IFS= read -r FU_HOME; IFS= read -r FU_PUSH; IFS= read -r FU_BRANCH; } <<EOF
$got
EOF
}
# fu_open — the open one, or a refusal.
fu_open() {
  fu_load "$sf"
  [ "$FU_ID" != 0 ] || die "no follow-up of this run is open: /pipeline:follow-up starts one"
  { [ -n "$FU_REMOTE" ] && [ -n "$FU_AT" ] && [ -n "$FU_BRANCH" ] && [ -n "$FU_PUSH" ]; } \
    || die "$sf: the record of follow-up $FU_ID is not whole, so nothing is done with it"
}

# fu_here — sets HEAD_ID, or FU_WHY where this checkout is not on the branch.
fu_here() {
  FU_WHY=''
  HEAD_ID="$(git rev-parse --verify --quiet HEAD)" || die "HEAD names no commit"
  [ "$(git symbolic-ref -q HEAD || true)" = "refs/heads/$FU_BRANCH" ] \
    || { FU_WHY="this checkout is not on the run's branch"; return 1; }
}
# fu_dirty — FU_DIRTY, the paths git status lists outside the state directory,
# and FU_FILES, the same as words. Fails where there are none.
fu_dirty() {
  local rec list rec_s
  list="$(run_dir "$feature")/follow-up-status.nul"
  FU_DIRTY=() FU_FILES=''
  status_to "$list"
  while IFS= read -r -d '' rec; do
    in_state_dir "${rec:3}" || FU_DIRTY+=("${rec:3}")
  done < "$list"
  rm -f "$list"
  [ "${#FU_DIRTY[@]}" -gt 0 ] || return 1
  for rec in "${FU_DIRTY[@]}"; do
    shown rec_s "$rec"
    FU_FILES="$FU_FILES${FU_FILES:+, }$rec_s"
  done
  if [ "${#FU_DIRTY[@]}" -eq 1 ]; then FU_FILES="1 file: $FU_FILES"; else FU_FILES="${#FU_DIRTY[@]} files: $FU_FILES"; fi
}
# fu_place — sets FU_NOW, a hash of every place a push to origin goes to, and
# THERE, the commit its branch holds. Fails where origin gives no answer.
fu_place() {
  local url
  url="$(push_address)" || die "there is no remote named origin"
  fu_places || die "there is no remote named origin"
  THERE="$(remote_head "${url%%$'\n'*}" "$FU_BRANCH")"
}
# fu_places — sets FU_NOW, and FU_SAID, every place a push to origin goes to, as
# words. fu_plain <repository>: whether each of them is that repository on
# GitHub, as far as its text says. An ssh host of the person's own is none.
fu_places() {
  local url u
  url="$(push_address)" || return 1
  FU_NOW="$(address_id "$url")" FU_SAID=''
  while IFS= read -r u; do FU_SAID="$FU_SAID${FU_SAID:+ and }$(address_said "$u")"; done <<EOF
$url
EOF
}
fu_plain() {
  local u ok=0 was
  was="$(shopt -p nocasematch || true)"
  shopt -s nocasematch
  while IFS= read -r u; do
    case "$u" in *[?#]*) ok=1 ;; esac
    case "$(address_said "$u")" in "github.com/$1"|"github.com/$1.git"|"github.com:$1"|"github.com:$1.git"|"ssh.github.com:443/$1.git") ;; *) ok=1 ;; esac
  done <<EOF
$(push_address)
EOF
  eval "$was"
  return "$ok"
}
# fu_ask <address> — asks GitHub whether the pull request is open, of this
# branch, and whether the person may push to it. Sets PR_HOME, the repository
# its branch is in, and PR_HEAD. FU_WHY says why not: status 1 for a no, 2 where
# there is no answer to go by.
# shellcheck disable=SC2016 # a jq program: its $ names are jq's
FU_PULL_JQ='def line: if type == "string" and (test("[\u0000-\u001f\u007f]") | not) then . else "" end;
  if length == 1 and (.[0] | type) == "object" then .[0] else error("another answer") end
  | (.state | line), (.head.ref | line), (.head.sha | line), (.head.repo | if type == "object" then .full_name else "" end | line), "."'
fu_ask() {
  local got state ref LC_ALL=C re='^[A-Za-z0-9_-]+/[A-Za-z0-9._-]+$'
  pr_parts "$1" || return 2
  FU_WHY="the pull request could not be read from GitHub: is gh here, and signed in?"
  gh_find || return 2
  got="$(gh_get "repos/$PR_REPO/pulls/$PR_NUMBER")" || return 2
  got="$(printf '%s' "$got" | jqs -s "$FU_PULL_JQ" 2>/dev/null)" || return 2
  { IFS= read -r state; IFS= read -r ref; IFS= read -r PR_HEAD; IFS= read -r PR_HOME; } <<EOF
$got
EOF
  if [ "$state" != open ]; then FU_WHY="the pull request is not open"; return 1; fi
  if [ "$ref" != "$FU_BRANCH" ]; then FU_WHY="the pull request is of another branch than the run's"; return 1; fi
  if ! [[ "$PR_HOME" =~ $re ]]; then FU_WHY="the repository the pull request comes from is gone"; return 1; fi
  got="$(gh_get "repos/$PR_HOME")" || return 2
  got="$(printf '%s' "$got" | jqs -s '.[0].permissions.push | tostring' 2>/dev/null)" || return 2
  case "$got" in
    true) FU_WHY='' ;;
    false) FU_WHY="you may not push to $PR_HOME"; return 1 ;;
    *) FU_WHY="GitHub did not say whether you may push to $PR_HOME"; return 2 ;;
  esac
}
# fu_commits <range> [<skip>] — one line a commit, oldest first, less the ids in
# skip. A message comes from anyone, so it is shown as the kit shows any text.
fu_commits() {
  local c c_s
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    case " ${2:-} " in *" ${c%% *} "*) continue ;; esac
    shown c_s "${c#* }"
    printf '  %s %s\n' "${c:0:12}" "$c_s"
  done <<EOF
$(git log --reverse --format='%H %s' "$1" --)
EOF
}
# fu_many <n> <one> <more> — "1 commit is", "2 commits are".
fu_many() { if [ "$1" = 1 ]; then printf '1 %s' "$2"; else printf '%s %s' "$1" "$3"; fi; }

# follow-up-start <feature> <session> [--pull-request <address>] [--accept <word>]
# — opens one, or goes on with the one that was broken off, and takes the lock.
# The record and the lock are written inside the lock's own guard, so no other
# session can enter between them. It starts only where the head here, the one
# origin holds, the pull request's, and the commit the run pushed last are one.
# Where something is there that no record of the run knows - a commit, a change,
# another push address - it prints that and exits 3 with nothing written. The
# person says yes to it, and --accept takes the word that was printed with it:
# a hash of all that was shown, so a yes never covers what came after it.
cmd_follow_up_start() {
  local session="${2:-}" at='' accept='' end asks='' known rc=0 range said name fresh=1 word nl=$'\n'
  feature="$1"
  local use='usage: follow-up-start <feature> <session> [--pull-request <address>] [--accept <word>]'
  [ -n "$session" ] || die "follow-up-start needs a session id"
  shift 2
  while [ $# -gt 0 ]; do
    [ $# -ge 2 ] && [ -n "$2" ] || die "$use"
    case "$1" in
      --pull-request) at="$2" ;;
      --accept) accept="$2" ;;
      *) die "$use" ;;
    esac
    shift 2
  done
  need_git_top
  sf="$(cmd_validate "$feature")"
  commits_ok "$sf"
  end="$(jqs "$RUN_END_JQ" "$sf")" || die "$sf could not be read"
  case "$end" in
    "done"|follow-up) ;;
    *) die "run '$feature' has not reached its end: /pipeline --resume goes on with it, and a follow-up comes after DONE" ;;
  esac
  fu_load "$sf"
  if [ "$FU_ID" != 0 ]; then
    fu_open; fresh=0
    { [ -z "$at" ] || [ "$at" = "$FU_AT" ]; } || die "the follow-up that is open is of another pull request, $FU_AT. End it first: follow-up-finish $feature --keep"
  fi
  name="$(name_problem "$FU_BRANCH")"
  { [ -n "$FU_BRANCH" ] && [ -z "$name" ]; } || die "$sf records no branch a command can name"
  if [ "$fresh" -eq 1 ] && [ -n "$at" ] && [ "$at" != "$FU_AT" ]; then
    pr_parts "$at" || die "$FU_WHY"
    FU_AT="$at" FU_HEAD=''
  fi
  [ -n "$FU_AT" ] || die "no pull request is recorded for this run: give its address with --pull-request"
  fu_here || die "$FU_WHY, which is $FU_BRANCH. Nothing is changed"
  fu_ask "$FU_AT" || rc=$?
  [ "$rc" -eq 0 ] || die "$FU_WHY. Nothing is changed"
  fu_place || die "origin could not be asked what its branch holds. Nothing is changed"
  known="$(jqs '[.commits[]? | objects | .sha | strings] | join(" ")' "$sf")" || die "$sf could not be read"
  if [ -n "$FU_PUSH" ] && [ "$FU_PUSH" != "$FU_NOW" ]; then
    asks="origin pushes to another place than the one the run pushed to: $FU_SAID"$'\n'
  fi
  if [ "$fresh" -eq 1 ]; then
    { [ "$THERE" = "$HEAD_ID" ] && [ "$PR_HEAD" = "$HEAD_ID" ]; } \
      || die "the branch here is at ${HEAD_ID:0:12}, origin's at ${THERE:-no commit}, and the pull request at ${PR_HEAD:0:12}: they are not one. Bring them together first, with a pull or a push of your own. Nothing is changed"
    ! fu_dirty || die "files here are in no commit, $FU_FILES. Commit them, or set them aside first. Nothing is changed"
    if [ -z "$FU_HEAD" ]; then
      asks="${asks}The run recorded no push to this pull request, and origin pushes to: $FU_SAID"$'\n'
      range="$(base_of "$sf")..HEAD" || exit 1
      said="$(fu_commits "$range" "$known")"
      asks="$asks${said:+Commits that the run did not make:$nl$said$nl}"
    elif [ "$FU_HEAD" != "$HEAD_ID" ]; then
      if git merge-base --is-ancestor "$FU_HEAD" HEAD 2>/dev/null; then
        asks="${asks}Commits that came after the run's last push:"$'\n'"$(fu_commits "$FU_HEAD..HEAD")"$'\n'
      else
        range="$(base_of "$sf")..HEAD" || exit 1
        asks="${asks}The branch was rewritten after the run's last push. It holds now:"$'\n'"$(fu_commits "$range")"$'\n'
      fi
    fi
    FU_REMOTE="$HEAD_ID" FU_STEP=fixing
  else
    FU_STEP=fixing
    if [ -n "$FU_YES" ] && [ "$THERE" = "$FU_YES" ]; then
      # The push was made, and what came after it was lost.
      FU_REMOTE="$THERE"
      [ "$THERE" != "$HEAD_ID" ] || FU_STEP=pushed
    fi
    [ "$THERE" = "$FU_REMOTE" ] \
      || die "someone else pushed to the branch while this follow-up was open: origin's is at ${THERE:-no commit}, and it began at ${FU_REMOTE:0:12}. End it with follow-up-finish $feature --keep, bring the branches together, and start again. Nothing is changed"
    git merge-base --is-ancestor "$FU_REMOTE" HEAD 2>/dev/null \
      || die "the branch here does not hold ${FU_REMOTE:0:12}, which origin's is at: it was rewritten, or it is behind. End this one with follow-up-finish $feature --keep, bring the branches together, and start again. Nothing is changed"
    range="$FU_REMOTE..HEAD"
    if [ -n "$FU_ACCEPTED" ] && git merge-base --is-ancestor "$FU_REMOTE" "$FU_ACCEPTED" 2>/dev/null \
      && git merge-base --is-ancestor "$FU_ACCEPTED" HEAD 2>/dev/null; then range="$FU_ACCEPTED..HEAD"; fi
    said="$(fu_commits "$range" "$known")"
    asks="$asks${said:+Commits that no record of the run knows:$nl$said$nl}"
    if fu_dirty; then asks="${asks}Changes that no commit holds, $FU_FILES."$'\n'; fi
  fi
  FU_NEW="$fresh" FU_ACCEPT=''
  if [ -n "$asks" ]; then
    # The word also holds what is not shown whole: the bytes of the files, and
    # each address with its name, as two of them can read the same.
    word="$(printf '%s\n' "$HEAD_ID" "$FU_NOW" "$(files_now || true)" "$asks" | git hash-object --stdin)"
    if [ "$accept" != "$word" ]; then
      [ -z "$accept" ] || printf 'What is there is another now than the yes was for. '
      printf '%sShow this to the person. With their yes, run follow-up-start again with --accept %s\n' "$asks" "$word"
      exit 3
    fi
    FU_ACCEPT="$HEAD_ID"
  fi
  cmd_lock_take "$feature" "$session" fu_record
  if [ "$fresh" -eq 1 ]; then
    printf 'Follow-up %s of %s is open: %s, branch %s of %s, at %s.\n' "$((FU_COUNT + 1))" "$feature" "$FU_AT" "$FU_BRANCH" "$PR_HOME" "${HEAD_ID:0:12}"
    return 0
  fi
  printf 'Follow-up %s of %s goes on: %s, branch %s of %s. ' "$FU_ID" "$feature" "$FU_AT" "$FU_BRANCH" "$PR_HOME"
  if [ "$FU_STEP" = pushed ]; then
    printf 'Its push is done and is not made again: the text of the pull request and the end are left.\n'
    return 0
  fi
  printf '%s not pushed, and an earlier yes is not used again.\n' "$(fu_many "$(git rev-list --count "$FU_REMOTE..HEAD")" 'commit is' 'commits are')"
}
# fu_record — writes what follow-up-start decided. lock-take calls it inside its
# guard, once it knows that this session gets the lock. A subshell of its own,
# as the state file has a guard too, and one process holds one at a time.
fu_record() {
  # shellcheck disable=SC2016 # a jq program: its $ names are jq's
  ( STATE_LOCK=''
    state_write "$sf" '(.followUps | if type == "array" then . else [] end) as $all
      | if ($all | length) != ($n | tonumber) or (try $all[-1].id catch null | . != ($id | tonumber) and $new == "0") then error("the follow-ups changed meanwhile") else . end
      | (if $accept == "" then null else $accept end) as $a
      | if $new == "1" then .followUps = $all + [{id: (($n | tonumber) + 1), started: $t, step: $step,
          pullRequest: {address: $at, number: ($num | tonumber), repository: $repo, home: $home, branch: $b, pushAddress: $push, head: $remote},
          remoteHead: $remote, accepted: $a, approved: null, evidence: {}, ended: null}]
        else .followUps[-1] |= (.step = $step | .remoteHead = $remote | .pullRequest.pushAddress = $push
          | (if $step == "pushed" then . else .approved = null end) | (if $a == null then . else .accepted = $a end)) end' \
      --arg n "$FU_COUNT" --arg id "$FU_ID" --arg new "$FU_NEW" --arg accept "$FU_ACCEPT" --arg t "$(now)" --arg step "$FU_STEP" \
      --arg at "$FU_AT" --arg num "$PR_NUMBER" --arg repo "$PR_REPO" --arg home "$PR_HOME" --arg b "$FU_BRANCH" --arg push "$FU_NOW" --arg remote "$FU_REMOTE"
  ) || die "the follow-up could not be written down, so none is open"
}
# fu_list <range> <git log's own arguments> — the commits it names, oldest first,
# each with its files, a merge with all it brings in. Those in FU_SEEN are passed
# over, and those it prints are added to it.
fu_list() {
  local line line_s id over=0 range="$1"
  shift
  while IFS= read -r line; do
    case "$line" in
      '') continue ;;
      commit\ *)
        # The commit, its parents, a |, and its first line.
        line="${line#commit }"; id="${line%% *}"; over=0
        case "$FU_SEEN" in *" $id"*) over=1; continue ;; esac
        FU_SEEN="$FU_SEEN $id"
        shown line_s "${line#*|}"
        case "${line%%|*}" in *' '*' '*) line_s="$line_s (a merge)" ;; esac
        printf '  %s %s\n' "${line:0:12}" "$line_s" ;;
      *) [ "$over" -eq 1 ] || { shown line_s "${line//$'\t'/ }"; printf '    %s\n' "$line_s"; } ;;
    esac
  done <<EOF
$(git -c core.quotePath=false log --reverse --diff-merges=first-parent --no-renames --name-status --format='commit %H %P|%s' "$range" "$@" --)
EOF
}


# follow-up-show <feature> [--ci] — what the open follow-up would push and
# where, and what was made sure of: the text of its question. After the end, the
# same of the last one. It writes nothing. The files of a commit are printed as
# git quotes them.
# shellcheck disable=SC2016 # a jq program: its $ names are jq's
FU_SHOW_JQ='
  def of_files: if $files == "" or .files == null then " Whether it is of the files as they are now is not known."
    elif .files == $files then " It is of the files as they are now." else " The files are not the same now." end;
  def ran($k): (try .followUps[-1].evidence[$k] catch null)
    | if type != "object" or (.outcome | one_of(["passed", "failed", "skipped"]) | not) then "not recorded."
      else "\(.outcome)" + (if .why == null then "." else ": \(.why | clean(200))." end) + of_files end;
  "Full suite: \(suite_says($suite; $files; false).text)", "Analyzer: \(ran("analyzer"))", "Runtime check: \(ran("runtime"))"'
cmd_follow_up_show() {
  local suite files range state line n=0 word more=0 where='' FU_SEEN=''
  feature="$1"
  case "$#:${2:-}" in 1:|2:--ci) ;; *) die "usage: follow-up-show <feature> [--ci]" ;; esac
  need_git_top
  sf="$(cmd_validate "$feature")"
  fu_load "$sf" last
  { [ "$FU_ID" != 0 ] && [ -n "$FU_HEAD" ]; } || die "this run has had no follow-up"
  fu_here || true
  if [ "$FU_STEP" = ended ]; then
    range="$FU_HEAD..$FU_END"; state="ended: $(fu_outcome "$FU_OUTCOME")"; word='not pushed'
    [ "$FU_OUTCOME" != pushed ] || word=pushed
    [ -n "$FU_END" ] || range=HEAD..HEAD
  else
    range="$FU_HEAD..HEAD"; state=open; word='not pushed'
    [ "$FU_STEP" != pushed ] || { word=pushed; state='open, and its push is done'; }
  fi
  # As K lists them: what a merge brings in is shown as the files of the merge.
  n="$(git rev-list --count --first-parent "$range" 2>/dev/null)" || n='?'
  [ "$n" = '?' ] || more=$(($(git rev-list --count "$range") - n))
  if [ "$FU_STEP" = ended ]; then where='.'
  elif ! fu_places; then where=", and there is no remote named origin."
  else
    where=", where origin pushes to: $FU_SAID"
    fu_plain "$FU_HOME" || where="$where"$'\n'"That is not plainly $FU_HOME on GitHub: look at it before you say yes."
  fi
  printf 'Follow-up: %s of %s, %s.\nPull request: %s\nGoes to: branch %s of %s%s\n' "$FU_ID" "$feature" "$state" "$FU_AT" "$FU_BRANCH" "$FU_HOME" "$where"
  case "$n" in
    0) printf 'Commits: none.\n' ;;
    '?') printf 'Commits: they are not in this checkout any more.\n' ;;
    *) printf 'Commits: %s, %s%s.\n' "$n" "$word" "$([ "$more" -eq 0 ] || printf ', and %s that came in with a merge' "$more")"
       fu_list "$range" --first-parent
       # The push takes these along too, with what they added and took away again.
       if [ "$more" -gt 0 ]; then
         line="$(fu_list "$range" --not --remotes=origin)"
         [ -z "$line" ] || printf 'Came in with a merge, and on no branch that origin is known to have:\n%s\n' "$line"
       fi ;;
  esac
  if [ "$FU_STEP" != ended ] && fu_dirty; then printf 'Not committed: %s\n' "$FU_FILES"; else FU_FILES=''; fi
  suite="$(jqs -c -s 'if length == 1 then .[0] else null end' "$(run_dir "$feature")/follow-up-$FU_ID-suite.json" 2>/dev/null)" || suite=null
  files="$(files_now)" || files=''
  jq ${JQB:+"$JQB"} -r --argjson suite "${suite:-null}" --arg files "$files" "$SAYS_JQ $FU_SHOW_JQ" "$sf"
  if [ $# -eq 2 ]; then
    pr_parts "$FU_AT" || die "$FU_WHY"
    # The commit the pull request is at: the last one that was pushed.
    line="$FU_HEAD"
    if [ -n "$FU_YES" ] && [ "$word" = pushed ]; then line="$FU_YES"; fi
    ci_read "$PR_REPO" "$line"
    printf 'CI: %s\n' "$CI_SAYS"
  fi
  if [ "$word" != pushed ] && [ "$FU_STEP" != ended ] && [ "$n" != 0 ] && [ -z "$FU_FILES" ]; then printf 'A yes is for commit %s.\n' "$HEAD_ID"; fi
}
fu_outcome() {
  case "$1" in pushed) printf 'pushed' ;; nothing) printf 'there was nothing to push' ;; kept) printf 'kept on this machine' ;; *) printf 'how is not known' ;; esac
}

# fu_same — whether all is as it was when the follow-up looked last: the branch,
# a clean tree, the place and the head on origin. FU_WHY says what is another;
# status 2 where origin gave no answer.
fu_same() {
  fu_here || return 1
  if fu_dirty; then FU_WHY="files here are in no commit, $FU_FILES"; return 1; fi
  fu_place || { FU_WHY="origin could not be asked what its branch holds"; return 2; }
  if [ "$FU_NOW" != "$FU_PUSH" ]; then FU_WHY="origin pushes to another place than when this follow-up began"; return 1; fi
  if [ "$THERE" = "$FU_REMOTE" ]; then return 0; fi
  if [ -n "$FU_YES" ] && [ "$THERE" = "$FU_YES" ]; then return 0; fi
  FU_WHY="someone else pushed to the branch: origin's is at ${THERE:-no commit}"
  return 1
}

# follow-up-approve <feature> <commit> — the person's yes, for that commit over
# the head origin holds now. The whole id, as follow-up-show prints it: a yes
# for what was seen, never for whatever is there by now.
cmd_follow_up_approve() {
  feature="$1"
  { [ $# -eq 2 ] && [ -n "$2" ]; } || die "usage: follow-up-approve <feature> <commit>"
  need_git_top
  sf="$(cmd_validate "$feature")"
  fu_open
  fu_same || die "$FU_WHY. No yes is recorded"
  [ "$THERE" = "$FU_REMOTE" ] || die "the push of this follow-up is done already: follow-up-finish $feature ends it, and a new one takes what came after"
  [ "$2" = "$HEAD_ID" ] || die "that is not the commit this checkout is at, $HEAD_ID: show it, and ask again. No yes is recorded"
  [ "$HEAD_ID" != "$THERE" ] || die "there is nothing to push: origin holds this commit already"
  git merge-base --is-ancestor "$THERE" HEAD 2>/dev/null || die "the branch here does not hold origin's head, so a push would have to be forced: none is. No yes is recorded"
  # shellcheck disable=SC2016 # a jq program: its $ names are jq's
  state_write "$sf" '.followUps[-1] |= (.step = "approved" | .approved = {head: $h, remoteHead: $r, at: $t})' \
    --arg h "$HEAD_ID" --arg r "$THERE" --arg t "$(now)"
}

# follow-up-push-check <feature> — right before the push: all of it once more,
# GitHub too, and then the one command that is allowed. It names the commit and
# the branch, so nothing committed meanwhile goes with it, and no tag: a tag can
# start a release. Where something is another, the yes is used up. Where it could
# not be read, the push waits and the yes stays.
cmd_follow_up_push_check() {
  local rc=0
  feature="$1"
  [ $# -eq 1 ] || die "usage: follow-up-push-check <feature>"
  need_git_top
  sf="$(cmd_validate "$feature")"
  fu_open
  [ -n "$FU_YES" ] || die "no yes is recorded for a push: show the commits, ask, and record it with follow-up-approve"
  fu_same || rc=$?
  if [ "$rc" -eq 0 ]; then
    if [ "$THERE" = "$FU_YES" ]; then printf 'The push is done already, and is not made again.\n'; return 0; fi
    if [ "$HEAD_ID" != "$FU_YES" ]; then FU_WHY="this checkout is at another commit than the yes was for: test it, then ask again"; rc=1; fi
  fi
  if [ "$rc" -eq 0 ]; then
    fu_ask "$FU_AT" || rc=$?
    if [ "$rc" -eq 0 ] && [ "$PR_HOME" != "$FU_HOME" ]; then FU_WHY="the pull request comes from another repository now"; rc=1; fi
  fi
  if [ "$rc" -eq 1 ]; then
    state_write "$sf" '.followUps[-1] |= (.step = "fixing" | .approved = null)'
    die "$FU_WHY. The yes is used up, and nothing may be pushed: put it right, show it, and ask again"
  fi
  [ "$rc" -eq 0 ] || die "$FU_WHY. Nothing may be pushed until it can be read. The yes stays"
  printf "git push --no-follow-tags origin %s:'refs/heads/%s'\n" "$HEAD_ID" "$FU_BRANCH"
}

# follow-up-finish <feature> [--keep] — ends it and lets go of the lock, in one
# step. It ends as pushed when origin holds the approved commit and nothing came
# after it, and as nothing when there is nothing to push. Commits or changes
# that are left stop it, unless --keep says that they stay on this machine.
cmd_follow_up_finish() {
  local how='' n rc=0
  feature="$1"
  case "$#:${2:-}" in 1:) ;; 2:--keep) how=kept ;; *) die "usage: follow-up-finish <feature> [--keep]" ;; esac
  need_git_top
  sf="$(cmd_validate "$feature")"
  fu_open
  fu_here || [ "$how" = kept ] || die "$FU_WHY, so what is left cannot be told"
  n="$(git rev-list --count "$FU_REMOTE..HEAD" 2>/dev/null)" || n=0
  if [ -z "$how" ]; then
    ! fu_dirty || die "files here are in no commit, $FU_FILES. Commit them, or end it with --keep"
    if [ "$HEAD_ID" = "$FU_REMOTE" ] && [ "$FU_STEP" != pushed ]; then how=nothing
    else
      fu_place || die "origin could not be asked whether the push landed. End it later, or with --keep"
      { [ -n "$FU_YES" ] && [ "$THERE" = "$FU_YES" ] && [ "$HEAD_ID" = "$THERE" ]; } \
        || die "$(fu_many "$n" 'commit is' 'commits are') not pushed. Show them and ask, or end it with --keep, and they stay on this machine"
      how=pushed
    fi
  fi
  lf="$(lock_file)"; mkdir -p "$STATE_ROOT"
  state_lock "$lf"
  # Asked again, now that no one else can change the lock.
  lock_ours "$feature" follow-up-finish
  # shellcheck disable=SC2016 # a jq program: its $ names are jq's
  ( STATE_LOCK=''
    state_write "$sf" '.followUps[-1] |= (.step = "ended" | .ended = $t | .outcome = $o | .endHead = $h)' --arg t "$(now)" --arg o "$how" --arg h "$HEAD_ID"
  ) || die "the end could not be written down: the follow-up is still open"
  if [ -f "$lf" ] && [ "$(lock_holder "$lf")" = "$feature" ]; then CARD_SESSION="$(lock_session "$lf")"; rm -f "$lf"; fi
  state_unlock
  CARD_DUE=1
  case "$how" in
    kept) how="$(fu_many "$n" 'commit stays' 'commits stay') on this machine" ;;
    *) how="$(fu_outcome "$how")" ;;
  esac
  printf 'Follow-up %s of %s ended: %s.\n' "$FU_ID" "$feature" "$how"
}

# follow-ups [<number>] — the runs that have ended, one a line, with the branch
# and the pull request of each, so that the right one is found. It reads, takes
# no feature and no lock, and leaves out a file it cannot read.
cmd_follow_ups() {
  local want="${1:-}" s name line
  case "$#:$want" in 0:|1:[1-9]*) ;; *) die "usage: follow-ups [<number of the pull request>]" ;; esac
  case "$want" in *[!0-9]*) die "usage: follow-ups [<number of the pull request>]" ;; esac
  jq_b_probe
  for s in "$STATE_ROOT"/runs/*/progress.json "$STATE_ROOT"/runs/.[!.]*/progress.json "$STATE_ROOT"/runs/..?*/progress.json; do
    [ -f "$s" ] || continue
    name="${s%/progress.json}"; name="${name##*/}"
    feature_ok "$name" || continue
    # shellcheck disable=SC2016 # a jq program: its $ names are jq's
    line="$(jqs -s --arg want "$want" "$PR_JQ"' def line: if type == "string" and . != "" and (test("[\u0000-\u001f\u007f]") | not) then . else null end;
      if length == 1 then .[0] else empty end | select(type == "object")
      | (try ('"$RUN_END_JQ"') catch "") as $end | select($end == "done" or $end == "follow-up")
      | pr as $pr | select($want == "" or ($pr != null and ($pr.address | endswith("/" + $want))))
      | (.branch | line) as $b | select($b != null)
      | ": branch \($b), " + (if $pr == null then "no pull request recorded" else $pr.address end) + (if $end == "follow-up" then ", a follow-up is open" else "" end)' "$s" 2>/dev/null)" || line=''
    [ -z "$line" ] || printf '%s%s\n' "$name" "$line"
  done
}
