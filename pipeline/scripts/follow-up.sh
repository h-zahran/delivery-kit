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
# approved outlives the push, and a yes that is used up: it says which commit may
# have landed, whatever came after. Only a later yes takes its place. A yes counts
# while step is approved, and never comes back after that. pushed is the end of
# it: every place was seen to hold the commit, so nothing is pushed any more,
# whatever a place holds later.

# fu_load <state file> [last] — the open follow-up, or with last the newest one.
# FU_ID is 0 where there is none, and the parts of the pull request are then those
# of the last one, as follow-ups shows it, or the run's own, which knows what was
# pushed since where it is the same. Every value goes to git, to gh or into a command, so one of
# another shape reads as empty. FU_WAS is the whole entry as it was read.
# shellcheck disable=SC2016 # a jq program: its $ names are jq's
FU_JQ='def hex: if type == "string" and test("\\A[0-9a-f]{40}([0-9a-f]{24})?\\z") then . else "" end;
  def line: if type == "string" and (test("[\u0000-\u001f\u007f]|'"$HIDDEN_CHARS"'") | not) then . else "" end;
  (.followUps | if type == "array" then . else [] end) as $all
  | ($all[-1] | if type == "object" and ($last or .ended == null) then . else null end) as $f
  | (try ($all[-1] | pr) catch null) as $before | pr as $own
  | (if $f != null then ($f | pr) elif $before == null or ($own != null and $own.address == $before.address) then $own else $before end) as $pr
  | ($all | length), ($f.id | if type == "number" then . else 0 end), ($f.step | line), ($f.remoteHead | hex), ($f.accepted | hex),
    (try $f.approved.head catch null | hex), ($f.outcome | line), ($f.endHead | hex),
    ($pr.address | line), ($pr.head | hex), ($pr.home | line), ($pr.pushAddress | hex), (.branch | line), ($f | tojson), "."'
fu_load() {
  local got last=false
  [ "${2:-}" != last ] || last=true
  got="$(jqs --argjson last "$last" "$PR_JQ $FU_JQ" "$1")" || die "$1 could not be read"
  { IFS= read -r FU_COUNT; IFS= read -r FU_ID; IFS= read -r FU_STEP; IFS= read -r FU_REMOTE; IFS= read -r FU_ACCEPTED
    IFS= read -r FU_YES; IFS= read -r FU_OUTCOME; IFS= read -r FU_END
    IFS= read -r FU_AT; IFS= read -r FU_HEAD; IFS= read -r FU_HOME; IFS= read -r FU_PUSH; IFS= read -r FU_BRANCH; IFS= read -r FU_WAS; } <<EOF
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
# and FU_FILES, the same as words. FU_TOUCHED is 1 where git tracks one of them.
# Fails where there are none. A submodule at another commit is one of them, also
# where a setting hides it, as one can come with the repository. What is loose
# inside it is the person's to hide.
fu_dirty() {
  local rec list rec_s all
  list="$(run_dir "$feature")/follow-up-status.nul"
  FU_DIRTY=() FU_FILES='' FU_TOUCHED=0
  for all in '' --ignore-submodules=dirty; do
    if [ -z "$all" ]; then status_to "$list"
    else git status --porcelain=v1 -z --untracked-files=no --no-renames "$all" > "$list" || die "git status failed"; fi
    while IFS= read -r -d '' rec; do
      in_state_dir "${rec:3}" && continue
      FU_DIRTY+=("${rec:3}")
      [ "${rec:0:2}" = '??' ] || FU_TOUCHED=1
    done < "$list"
    [ "$FU_TOUCHED" -eq 0 ] || break
  done
  rm -f "$list"
  [ "${#FU_DIRTY[@]}" -gt 0 ] || return 1
  for rec in "${FU_DIRTY[@]}"; do
    shown rec_s "$rec"
    FU_FILES="$FU_FILES${FU_FILES:+, }$rec_s"
  done
  if [ "${#FU_DIRTY[@]}" -eq 1 ]; then FU_FILES="1 file: $FU_FILES"; else FU_FILES="${#FU_DIRTY[@]} files: $FU_FILES"; fi
}
# fu_commit — prints the commit that is here, or nothing where a file is in none:
# what a result of a follow-up is of. The files themselves would not do: the run's
# own file can be one of them, and two commits can hold the same.
fu_commit() { if ! fu_dirty; then git rev-parse --verify --quiet HEAD || true; fi; }

# fu_tip — how far the branch counts for record-branch and guide: to the commit
# that an open follow-up has pushed, as what came after it is another's, or to
# HEAD. It prints nothing where a follow-up is open and no push of it is known.
fu_tip() {
  fu_load "$sf"
  if [ "$FU_ID" = 0 ]; then printf 'HEAD'
  elif [ "$FU_STEP" = pushed ]; then printf '%s' "$FU_YES"; fi
}
# fu_places — sets FU_URLS, every place a push to origin goes to, FU_NOW, a hash
# of them, and FU_SAID, the same as words. fu_plain <repository>: whether each of
# them is that repository on GitHub, as far as its text says. An ssh host of the
# person's own is none.
fu_places() {
  local u
  FU_NOW='' FU_SAID=''
  FU_URLS="$(push_address)" || return 1
  FU_NOW="$(address_id "$FU_URLS")"
  while IFS= read -r u; do FU_SAID="$FU_SAID${FU_SAID:+ and }$(address_said "$u")"; done <<EOF
$FU_URLS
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
$FU_URLS
EOF
  eval "$was"
  return "$ok"
}
# fu_place — asks each of the places what the branch holds: heads_read says what
# it sets. Fails where one gives no answer. LANDED then says where the commit is
# that the yes was for: at all of them, at a part, at none, or `other` where one
# holds what this follow-up did not leave there. A push landed too where someone
# has pushed on top of it since: FU_OVER is 1 where there is such a place. FU_GOT
# is 1 where the commit is at one of them, whatever the others hold, and FU_HAVE
# names those.
fu_place() {
  local id u yes=0 no=0 odd=0
  LANDED=other FU_GOT=0 FU_OVER=0 FU_HAVE=''
  fu_places || return 1
  heads_read "$FU_URLS" "$FU_BRANCH" || return 1
  while IFS= read -r u <&3 && read -r id <&4; do
    if [ "$id" = "$FU_REMOTE" ]; then no=1
    elif [ -n "$FU_YES" ] && [ "$id" = "$FU_YES" ]; then yes=1
    elif [ -n "$FU_YES" ] && fu_on_top "$id" "$u"; then yes=1 FU_OVER=1
    else odd=1; continue; fi
    [ "$id" = "$FU_REMOTE" ] || FU_HAVE="$FU_HAVE${FU_HAVE:+ and }$(address_said "$u")"
  done 3<<URLS 4<<HEADS
$FU_URLS
URLS
$HEADS
HEADS
  FU_GOT="$yes"
  case "$yes$no$odd" in 100) LANDED=all ;; 110) LANDED=part ;; 010) LANDED=none ;; esac
}
# fu_on_top <commit> [<place>] — whether that commit has the approved one below
# it. It may not be in this checkout: then it is fetched from the place, which
# changes no branch here, and not what the person fetched last.
fu_on_top() {
  case "$1" in ''|-) return 1 ;; esac
  if ! git cat-file -e "$1^{commit}" 2>/dev/null; then
    [ -n "${2:-}" ] || return 1
    GIT_TERMINAL_PROMPT=0 git -c gc.auto=0 -c maintenance.auto=false fetch -q --no-tags --no-write-fetch-head --no-recurse-submodules -- "$2" "refs/heads/$FU_BRANCH" > /dev/null 2>&1 < /dev/null || return 1
  fi
  git merge-base --is-ancestor "$FU_YES" "$1" 2>/dev/null
}
# fu_tracked — where git tracks the files of this run, FU_TRACKED is what its state
# file says, for the person to read: someone else could have written it. Each
# value is shown to its end, as a command can hide what it does there, and a name
# that is not plain letters stands in quotes, as a . in it is no step down.
# FU_KNOWN is a hash of it all as it stands in the file. git folds the case of
# ASCII letters alone, so for another name it is asked about every run.
fu_tracked() {
  local LC_ALL=C at="${sf%/*}" got
  FU_TRACKED='' FU_KNOWN=''
  case "$feature" in *[!\ -~]*) at="$STATE_ROOT/runs" ;; esac
  got="$(git --no-literal-pathspecs ls-files -- ":(literal,icase)$at")" || die "git could not say whether it tracks $at. Nothing is changed"
  [ -n "$got" ] || return 0
  # shellcheck disable=SC2016 # a jq program: its $ names are jq's
  got="$(jqs -c '{gates, config, pullRequest: (.pullRequest | if type == "object" then .address else . end),
      followUp: (.followUps | if type == "array" then .[-1] else null end | if type == "object" and .ended == null then {accepted, approved} else null end)}' "$sf")" \
    || die "$sf could not be read"
  FU_KNOWN="$(printf '%s' "$got" | git hash-object --stdin)"
  # tojson leaves no control character of ASCII in it, a line feed included.
  # shellcheck disable=SC2016 # a jq program: its $ names are jq's
  got="$(printf '%s' "$got" | jqs '. as $all | paths(type != "object" and type != "array") as $p | ($all | getpath($p)) as $v | select($v != null)
    | ($p | map(if type == "string" and (test("\\A[A-Za-z0-9_-]+\\z") | not) then tojson else tostring end) | join(".")) + ": " + ($v | tojson)
    | "  " + gsub("[\u007f]|'"$HIDDEN_CHARS"'"; "?")')" || die "$sf could not be read"
  FU_TRACKED="git tracks the file of this run, so someone else could have written what it holds:"$'\n'"$got"$'\n'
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
  PR_HOME='' PR_HEAD=''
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
$(git -c log.showSignature=false log --reverse --format='%H %s' "$1" --)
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
# another push address - or git tracks the record itself, it prints that and
# exits 3 with nothing written. The person says yes to it, and --accept takes the
# word that was printed with it: a hash of all that was shown, so a yes never
# covers what came after it. Where the push of a broken-off one has landed, only
# its end is left, whatever was committed since: that is of another follow-up.
cmd_follow_up_start() {
  local session="${2:-}" at='' accept='' end asks='' known rc=0 range said name fresh=1 word files='' nl=$'\n'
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
  [ "$rc" -eq 0 ] || die "$FU_WHY. Nothing is changed$([ "$rc" -ne 1 ] || [ "$fresh" -eq 1 ] || printf '. follow-up-finish %s ends the follow-up that is open' "$feature")"
  fu_place || die "origin could not be asked what its branch holds. Nothing is changed"
  fu_tracked
  known="$(jqs '[.commits[]? | objects | .sha | strings] | join(" ")' "$sf")" || die "$sf could not be read"
  if [ -n "$FU_PUSH" ] && [ "$FU_PUSH" != "$FU_NOW" ]; then
    asks="origin pushes to another place than the one the run pushed to: $FU_SAID"$'\n'
  fi
  if [ "$fresh" -eq 1 ]; then
    [ "$HEADS_ONE" -eq 1 ] || die "the places origin pushes to do not hold the same commit: $HEADS_SAID. Bring them together first. Nothing is changed"
    { [ "$THERE" = "$HEAD_ID" ] && [ "$PR_HEAD" = "$HEAD_ID" ]; } \
      || die "the branch here is at ${HEAD_ID:0:12}, origin's at ${THERE:-no commit}, and the pull request at ${PR_HEAD:0:12}: they are not one. Bring them together first, with a pull or a push of your own. Nothing is changed"
    ! fu_dirty || die "files here are in no commit, $FU_FILES. Commit them, or set them aside first. Nothing is changed"
    if [ -z "$FU_HEAD" ]; then
      asks="${asks}The run recorded no push to $FU_AT, whose branch is in $PR_HOME, and origin pushes to: $FU_SAID"$'\n'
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
    # A yes was for the places of then: at others, nothing can be told of it.
    { [ -z "$FU_YES" ] || [ "$FU_PUSH" = "$FU_NOW" ]; } \
      || die "origin pushes to another place than when the yes was given for ${FU_YES:0:12}: $FU_SAID. Set it back, or end this one with follow-up-finish $feature --keep. Nothing is changed"
    # GitHub can be behind a push for a moment, so either is right in the midst
    # of one. After it, nothing more is pushed, and what came on top is no matter.
    if [ "$FU_STEP" = pushed ]; then LANDED=all; fi
    case "$LANDED:$PR_HEAD" in
      all:*|"none:$FU_REMOTE"|"part:$FU_REMOTE") ;;
      part:*) fu_on_top "$PR_HEAD" || LANDED=other ;;
      *) LANDED=other ;;
    esac
    [ "$LANDED:$FU_STEP" != part:fixing ] \
      || die "a part of the places holds ${FU_YES:0:12}, and the yes for it was used up, so it goes no further: $HEADS_SAID. End this one with follow-up-finish $feature --keep, bring the places together, and start again. Nothing is changed"
    case "$LANDED" in
      all) FU_STEP=pushed ;;
      part) FU_STEP=approved ;;
      none)
        FU_STEP=fixing
        git merge-base --is-ancestor "$FU_REMOTE" HEAD 2>/dev/null \
          || die "the branch here does not hold ${FU_REMOTE:0:12}, which origin's is at: it was rewritten, or it is behind. End this one with follow-up-finish $feature --keep, bring the branches together, and start again. Nothing is changed"
        range="$FU_REMOTE..HEAD"
        if [ -n "$FU_ACCEPTED" ] && git merge-base --is-ancestor "$FU_REMOTE" "$FU_ACCEPTED" 2>/dev/null \
          && git merge-base --is-ancestor "$FU_ACCEPTED" HEAD 2>/dev/null; then range="$FU_ACCEPTED..HEAD"; fi
        said="$(fu_commits "$range" "$known")"
        asks="$asks${said:+Commits that no record of the run knows:$nl$said$nl}"
        if fu_dirty; then
          asks="${asks}Changes that no commit holds, $FU_FILES."$'\n'
          files="$(files_now)" || die "files here are in no commit, $FU_FILES, and what they hold cannot be told apart here, so a yes to it would be a yes to anything. Commit them, or set them aside first. Nothing is changed"
        fi ;;
      *) die "someone else pushed to the branch while this follow-up was open: origin's is at $HEADS_SAID, the pull request at ${PR_HEAD:0:12}, and it began at ${FU_REMOTE:0:12}. End it with follow-up-finish $feature --keep, bring the branches together, and start again. Nothing is changed" ;;
    esac
  fi
  asks="$FU_TRACKED$asks"
  FU_NEW="$fresh" FU_ACCEPT=''
  if [ -n "$asks" ]; then
    # The word also holds what is not shown whole: the bytes of the files, and
    # each address with its name, as two of them can read the same.
    word="$(printf '%s\n' "$HEAD_ID" "$FU_NOW" "$FU_KNOWN" "$files" "$asks" | git hash-object --stdin)"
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
  if [ "$FU_STEP" = approved ]; then
    printf 'Its push reached a part of the places only: %s. The yes stands for the rest of them: follow-up-push-check gives the command.\n' "$HEADS_SAID"
    return 0
  fi
  printf '%s not pushed, and an earlier yes is not used again.\n' "$(fu_many "$(git rev-list --count "$FU_REMOTE..HEAD")" 'commit is' 'commits are')"
}
# fu_record — writes what follow-up-start decided. lock-take calls it inside its
# guard, once it knows that this session gets the lock. A subshell of its own,
# as the state file has a guard too, and one process holds one at a time. What was
# decided holds only for the entry it was decided on: another session may have
# brought its push to an end since.
fu_record() {
  # shellcheck disable=SC2016 # a jq program: its $ names are jq's
  ( STATE_LOCK=''
    state_write "$sf" '(.followUps | if type == "array" then . else [] end) as $all
      | if ($all | length) != ($n | tonumber) or (try $all[-1].id catch null | . != ($id | tonumber) and $new == "0") or ($new == "0" and ($all[-1] | tojson) != $was) then error("the follow-ups changed meanwhile")
        elif ('"$RUN_END_JQ"') != (if $new == "1" then "done" else "follow-up" end) then error("the run or its follow-up is not what it was") else . end
      | (if $accept == "" then null else $accept end) as $a
      | if $new == "1" then .followUps = $all + [{id: (($n | tonumber) + 1), started: $t, step: $step,
          pullRequest: {address: $at, number: ($num | tonumber), repository: $repo, home: $home, branch: $b, pushAddress: $push, head: $remote},
          remoteHead: $remote, accepted: $a, approved: null, evidence: {}, ended: null}]
        else .followUps[(.followUps | length) - 1] |= (.step = $step | .remoteHead = $remote | .pullRequest.pushAddress = $push
          | (if $a == null then . else .accepted = $a end)) end' \
      --arg n "$FU_COUNT" --arg id "$FU_ID" --arg was "$FU_WAS" --arg new "$FU_NEW" --arg accept "$FU_ACCEPT" --arg t "$(now)" --arg step "$FU_STEP" \
      --arg at "$FU_AT" --arg num "$PR_NUMBER" --arg repo "$PR_REPO" --arg home "$PR_HOME" --arg b "$FU_BRANCH" --arg push "$FU_NOW" --arg remote "$FU_REMOTE"
  ) || die "the follow-up could not be written down, so nothing is changed: start it again"
}
# fu_list <range> <git log's own arguments> — the commits it names, oldest first,
# each with its files, a merge with all it brings in. Those in FU_SEEN are passed
# over, and those it prints are added to it. No setting of git leaves a file out:
# one that does so for a submodule can come with the repository.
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
$(git -c core.quotePath=false -c log.showSignature=false log --reverse --diff-merges=first-parent --no-renames --ignore-submodules=none --name-status --format='commit %H %P|%s' "$range" "$@" --)
EOF
}
# fu_count <range> — how many commits it has, as K lists them: what a merge
# brings in is shown as the files of the merge. A ? where they are not here.
# fu_all <range> <that number> — ends the line with those a merge brought in, and
# lists them all. A push takes them along, with what they added and took away
# again.
fu_count() { git rev-list --count --first-parent "$1" 2>/dev/null || printf '?'; }
fu_all() {
  local more line
  more=$(($(git rev-list --count "$1") - $2))
  [ "$more" -eq 0 ] || printf ', and %s that came in with a merge' "$more"
  printf '.\n'
  fu_list "$1" --first-parent
  [ "$more" -gt 0 ] || return 0
  line="$(fu_list "$1" --not --remotes=origin)"
  [ -z "$line" ] || printf 'Came in with a merge, and on no branch that origin is known to have:\n%s\n' "$line"
}

# fu_tested <last suite, JSON> — whether the suite and the analyzer have a result
# for the commit that is here, whatever it is: N pushes a commit so checked
# alone, and a yes to anything else would be a yes to what nobody tested. FU_WHY
# says which has none.
# shellcheck disable=SC2016 # a jq program: its $ names are jq's
FU_TESTED_JQ='
  def here: type == "object" and .head == $head;
  (if (try .gates.B.testCommand catch null) == "none" then true else ($suite | here and (.status == "done" or .status == "cited")) end) as $s
  | (try .followUps[-1].evidence.analyzer catch null | here) as $a
  | if $s and $a then "" elif $s then "the analyzer has" elif $a then "the full suite has" else "the full suite and the analyzer have" end'
fu_tested() {
  FU_WHY="$(jqs --argjson suite "$1" --arg head "$HEAD_ID" "$FU_TESTED_JQ" "$sf")" || die "$sf could not be read"
  [ -n "$FU_WHY" ] || return 0
  case "$FU_WHY" in *have) FU_WHY="$FU_WHY no result for this commit. Do both for it, and record them" ;; *) FU_WHY="$FU_WHY no result for this commit. Do it, and record it" ;; esac
  return 1
}
# fu_suite — the last run of the suite in this follow-up, as JSON, or null.
fu_suite() {
  local got
  got="$(jqs -c -s 'if length == 1 then .[0] else null end' "$(run_dir "$feature")/follow-up-$FU_ID-suite.json" 2>/dev/null)" || got=''
  printf '%s' "${got:-null}"
}

# follow-up-show <feature> [--ci] — what the open follow-up would push and
# where, and what was made sure of: the text of its question. After the end, the
# same of the last one. It writes nothing. The files of a commit are printed as
# git quotes them.
# shellcheck disable=SC2016 # a jq program: its $ names are jq's
FU_SHOW_JQ='
  def of_files: if .head == null then " Whether it is of the files as they are now is not known."
    elif .head == $files then " It is of the files as they are now." else " The files are not the same now." end;
  def ran($k): (try .followUps[-1].evidence[$k] catch null)
    | if type != "object" or (.outcome | one_of(["passed", "failed", "skipped"]) | not) then "not recorded."
      else "\(.outcome)" + (if .why == null then "." else ": \(.why | clean(200))." end) + of_files end;
  "Full suite: \(suite_says($suite | if type == "object" then .files = (if .touched == true then null else .head end) else . end; $files; false).text)"
    + (if ($suite | type) == "object" and $suite.touched == true and $suite.head == $files then " Files of the project changed while it ran, and it began on this commit." else "" end), "Analyzer: \(ran("analyzer"))", "Runtime check: \(ran("runtime"))"'
cmd_follow_up_show() {
  local suite files range state line tip n=0 word where='' since='' FU_SEEN=''
  feature="$1"
  case "$#:${2:-}" in 1:|2:--ci) ;; *) die "usage: follow-up-show <feature> [--ci]" ;; esac
  need_git_top
  sf="$(cmd_validate "$feature")"
  fu_load "$sf" last
  { [ "$FU_ID" != 0 ] && [ -n "$FU_REMOTE" ]; } || die "this run has had no follow-up"
  tip="refs/heads/$FU_BRANCH"
  if [ "$FU_STEP" = ended ]; then
    range="$FU_REMOTE..$FU_END"; state="ended: $(fu_outcome "$FU_OUTCOME")"; word='not pushed'
    case "$FU_OUTCOME" in pushed|partly) word="$(fu_outcome "$FU_OUTCOME")" ;; nothing|kept) ;; *) word='and whether they were pushed is not known' ;; esac
    [ -n "$FU_END" ] || range="$tip..$tip"
  else
    range="$FU_REMOTE..$tip"; state=open; word='not pushed'
    [ "$FU_STEP" != approved ] || [ -z "$FU_YES" ] || { word='with a yes to push them'; range="$FU_REMOTE..$FU_YES"; since="$FU_YES..$tip"; }
    [ "$FU_STEP" != pushed ] || { word=pushed; state='open, and its push is done'; range="$FU_REMOTE..${FU_YES:-$tip}"; }
  fi
  n="$(fu_count "$range")"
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
    *) printf 'Commits: %s, %s' "$n" "$word"; fu_all "$range" "$n" ;;
  esac
  if [ -n "$since" ]; then
    line="$(fu_count "$since")"
    case "$line" in 0|'?') ;; *) printf 'Commits since that yes, which it does not cover: %s' "$line"; fu_all "$since" "$line" ;; esac
  fi
  if [ "$FU_STEP" != ended ] && fu_dirty; then printf 'Not committed: %s\n' "$FU_FILES"; else FU_FILES=''; fi
  suite="$(fu_suite)"
  # What a result has to be of: this commit, with nothing beside it.
  files="$(fu_commit)"
  jq ${JQB:+"$JQB"} -r --argjson suite "$suite" --arg files "${files:-changed}" "$SAYS_JQ $FU_SHOW_JQ" "$sf"
  if [ $# -eq 2 ]; then
    pr_parts "$FU_AT" || die "$FU_WHY"
    # The commit the pull request is at: the last one that was pushed. Where that
    # is not known, GitHub says it.
    case "$word" in
      pushed) line="$FU_YES" ;;
      'not pushed') line="$FU_REMOTE" ;;
      *) fu_ask "$FU_AT" || true; line="$PR_HEAD" ;;
    esac
    if [[ "$line" =~ ^[0-9a-f]{40,64}$ ]]; then ci_read "$PR_REPO" "$line"
    else CI_SAYS='not read: which commit the pull request is at is not known.'; fi
    printf 'CI: %s\n' "$CI_SAYS"
  fi
  if [ "$word" = pushed ] || [ "$FU_STEP" = ended ] || [ "$n" = 0 ]; then return 0; fi
  # A yes is offered only where follow-up-approve would take it.
  if ! fu_here; then :
  elif [ -n "$FU_FILES" ]; then FU_WHY='files here are in no commit'
  elif [ "$FU_NOW" != "$FU_PUSH" ]; then FU_WHY='origin pushes to another place than when this follow-up began'
  elif fu_tested "$suite"; then printf 'A yes is for commit %s.\n' "$HEAD_ID"; return 0; fi
  printf 'No yes is taken yet: %s.\n' "$FU_WHY"
}
fu_outcome() {
  case "$1" in pushed) printf 'pushed' ;; partly) printf 'pushed to a part of the places' ;; nothing) printf 'there was nothing to push' ;; kept) printf 'kept on this machine' ;; *) printf 'how is not known' ;; esac
}

# fu_where — whether the places are the ones this follow-up began with, and hold
# what it left there. FU_WHY says what is another; status 2 where one gave no
# answer.
fu_where() {
  fu_place || { FU_WHY="origin could not be asked what its branch holds"; return 2; }
  if [ "$FU_NOW" != "$FU_PUSH" ]; then FU_WHY="origin pushes to another place than when this follow-up began"; return 1; fi
  if [ "$LANDED" = other ]; then FU_WHY="someone else pushed to the branch: origin's is at $HEADS_SAID"; return 1; fi
}
# fu_rest — what may still happen with a push that reached a part of the places.
fu_rest() {
  if [ "$FU_STEP" = approved ]; then printf 'follow-up-push-check %s lets the same commit go to the rest, or follow-up-finish %s --keep ends it as it is' "$feature" "$feature"
  else printf 'It goes no further, as the yes for it was used up: follow-up-finish %s --keep ends it as it is' "$feature"; fi
}
# fu_write <jq program> [<jq arguments>] — changes the entry that was read, and no
# other: where another session changed it meanwhile, nothing is written.
# fu_done: every place was seen to hold the approved commit. fu_used: its yes is
# used up, and which commit it was for stays known.
fu_write() {
  local prog="$1"
  shift
  # shellcheck disable=SC2016 # a jq program: its $ names are jq's
  state_write "$sf" 'if (.followUps[-1] | tojson) == $was then . else error("the follow-up changed meanwhile") end
    | .followUps[(.followUps | length) - 1] |= ('"$prog"')' --arg was "$FU_WAS" "$@"
}
fu_done() { fu_write '.step = "pushed"'; }
fu_used() { fu_write '.step = "fixing"'; }
# fu_clean — the same of this checkout: its branch, with nothing uncommitted.
fu_clean() {
  fu_here || return 1
  if fu_dirty; then FU_WHY="files here are in no commit, $FU_FILES"; return 1; fi
}

# follow-up-approve <feature> <commit> — the person's yes, for that commit over
# the head origin holds now. The whole id, as follow-up-show prints it: a yes
# for what was seen, never for whatever is there by now. With --no it is their no,
# which also takes back a yes of before that no push has used.
cmd_follow_up_approve() {
  feature="$1"
  { [ $# -eq 2 ] && [ -n "$2" ]; } || die "usage: follow-up-approve <feature> <commit|--no>"
  need_git_top
  sf="$(cmd_validate "$feature")"
  fu_open
  [ "$FU_STEP" != pushed ] || die "the push of this follow-up is done already: follow-up-finish $feature ends it, and what came after is not part of it"
  if [ "$2" = --no ]; then fu_used; return 0; fi
  fu_where || die "$FU_WHY. No yes is recorded"
  case "$LANDED" in
    all) fu_done; die "the push of this follow-up is done already: follow-up-finish $feature ends it, and what came after is not part of it" ;;
    part) die "the push of this follow-up has begun, and reached a part of the places: $HEADS_SAID. $(fu_rest). No other yes is recorded" ;;
  esac
  fu_clean || die "$FU_WHY. No yes is recorded"
  [ "$2" = "$HEAD_ID" ] || die "that is not the commit this checkout is at, $HEAD_ID: show it, and ask again. No yes is recorded"
  [ "$HEAD_ID" != "$THERE" ] || die "there is nothing to push: origin holds this commit already"
  git merge-base --is-ancestor "$THERE" HEAD 2>/dev/null || die "the branch here does not hold origin's head, so a push would have to be forced: none is. No yes is recorded"
  fu_tested "$(fu_suite)" || die "$FU_WHY, then show it and ask again. No yes is recorded"
  # shellcheck disable=SC2016 # a jq program: its $ names are jq's
  fu_write '.step = "approved" | .approved = {head: $h, remoteHead: $r, at: $t}' \
    --arg h "$HEAD_ID" --arg r "$THERE" --arg t "$(now)"
}

# follow-up-push-check <feature> — right before the push: all of it once more,
# GitHub too, and then the one command that is allowed. It names the commit and
# the branch, so nothing committed meanwhile goes with it, and no tag: a tag can
# start a release. git refuses it where a submodule's commit it names is nowhere
# but here, and pushes no submodule by itself. Where something is another, the
# yes is used up, and the commit it was for stays known. Where it could not be
# read, the push waits and the yes stays. It stays too where the push has reached
# a part of the places: the same command brings it to the rest.
cmd_follow_up_push_check() {
  local rc=0
  feature="$1"
  [ $# -eq 1 ] || die "usage: follow-up-push-check <feature>"
  need_git_top
  sf="$(cmd_validate "$feature")"
  fu_open
  case "$FU_STEP:$FU_YES" in
    approved:?*) ;;
    pushed:*) printf 'The push is done already, and is not made again.\n'; return 0 ;;
    *) die "no yes is recorded for a push: show the commits, ask, and record it with follow-up-approve" ;;
  esac
  fu_where || rc=$?
  if [ "$rc" -eq 0 ]; then
    case "$LANDED" in
      all) fu_done; printf 'The push is done already, and is not made again.\n'; return 0 ;;
      none)
        if ! fu_clean; then rc=1
        elif [ "$HEAD_ID" != "$FU_YES" ]; then FU_WHY="this checkout is at another commit than the yes was for: test it, then ask again"; rc=1; fi ;;
    esac
  fi
  if [ "$rc" -eq 0 ]; then
    fu_ask "$FU_AT" || rc=$?
    if [ "$rc" -ne 0 ]; then :
    elif [ "$PR_HOME" != "$FU_HOME" ]; then FU_WHY="the pull request comes from another repository now"; rc=1
    elif [ "$PR_HEAD" != "$FU_REMOTE" ] && ! fu_on_top "$PR_HEAD"; then FU_WHY="the pull request is at another commit than origin's branch, ${PR_HEAD:0:12}"; rc=1; fi
  fi
  if [ "$rc" -eq 1 ] && [ "$FU_GOT" -eq 1 ]; then
    die "$FU_WHY. The push reached a part of the places already: $HEADS_SAID. Nothing more may be pushed until this is put right, and follow-up-finish $feature --keep ends it as it is"
  fi
  if [ "$rc" -eq 1 ]; then
    fu_used
    die "$FU_WHY. The yes is used up, and nothing may be pushed: put it right, show it, and ask again"
  fi
  [ "$rc" -eq 0 ] || die "$FU_WHY. Nothing may be pushed until it can be read. The yes stays"
  # A no, or another session, may have come while the places and GitHub were
  # asked. This write changes nothing, and is refused where the entry is another.
  lock_ours "$feature" follow-up-push-check
  fu_write '.'
  [ "$FU_OVER" -eq 0 ] || warn "one of the places holds a later commit on top of this one, so git refuses the push there: that is as it should be. pull-request says whether every place has it"
  printf "git push --no-follow-tags --recurse-submodules=check origin %s:'refs/heads/%s'\n" "$FU_YES" "$FU_BRANCH"
}

# follow-up-finish <feature> [--keep] — ends it and lets go of the lock, in one
# step. It ends as pushed when every place holds the approved commit, whatever
# was committed after it, and as nothing when there is nothing to push. Commits
# or changes that are left stop it, unless --keep says that they stay on this
# machine. --keep ends it whatever the state is, and says what is known of it. Of
# other places than the yes was for, nothing is known.
cmd_follow_up_finish() {
  local how='' n=0 keep=0 tip end
  feature="$1"
  case "$#:${2:-}" in 1:) ;; 2:--keep) keep=1 ;; *) die "usage: follow-up-finish <feature> [--keep]" ;; esac
  need_git_top
  sf="$(cmd_validate "$feature")"
  fu_open
  tip="$(git rev-parse --verify --quiet "refs/heads/$FU_BRANCH")" || tip=''
  LANDED=none end="$tip"
  # A yes may have become a push that nobody wrote down. Where the branch was
  # deleted since, the pull request still says what it held: of one place, and
  # never of a second.
  if [ "$FU_STEP" = pushed ]; then LANDED=all
  elif [ -n "$FU_YES" ]; then
    if ! fu_place; then LANDED=unknown HEADS_SAID=''
    elif [ "$FU_NOW" != "$FU_PUSH" ]; then LANDED=unknown HEADS_SAID="origin pushes to another place than the yes was for"
    elif [ "$LANDED$HEADS" = "other-"$'\n' ]; then
      fu_ask "$FU_AT" || true
      if fu_on_top "$PR_HEAD"; then LANDED=all; fi
    fi
    if [ "$LANDED$FU_GOT" = other1 ]; then LANDED=part
    elif [ "$LANDED" = other ]; then LANDED=unknown HEADS_SAID="origin's branch holds $HEADS_SAID"; fi
  fi
  case "$LANDED:$keep" in
    all:*) how=pushed end="$FU_YES" ;;
    part:0) die "the push reached a part of the places only: $HEADS_SAID. $(fu_rest)" ;;
    part:1) how=partly end="$FU_YES" ;;
    unknown:0) die "whether the push landed is not known: ${HEADS_SAID:-origin could not be asked}. End it later, or with --keep" ;;
    unknown:1) how=unknown ;;
    none:1) how=kept ;;
    *)
      fu_clean || die "$FU_WHY. Put it right, or end it with --keep"
      if [ "$HEAD_ID" = "$FU_REMOTE" ]; then how=nothing
      else
        n="$(git rev-list --count "$FU_REMOTE..HEAD" 2>/dev/null)" || n='?'
        die "$(fu_many "$n" 'commit is' 'commits are') not pushed. Show them and ask, or end it with --keep, and they stay on this machine"
      fi ;;
  esac
  lf="$(lock_file)"; mkdir -p "$STATE_ROOT"
  state_lock "$lf"
  # Asked again, now that no one else can change the lock.
  lock_ours "$feature" follow-up-finish
  # shellcheck disable=SC2016,SC2034 # a jq program: its $ names are jq's; STATE_LOCK is progress.sh's
  ( STATE_LOCK=''
    fu_write '.step = "ended" | .ended = $t | .outcome = $o | .endHead = $h' --arg t "$(now)" --arg o "$how" --arg h "$end"
  ) || die "the end could not be written down: the follow-up is still open"
  # shellcheck disable=SC2034 # read by progress.sh, which writes the card
  if [ -f "$lf" ] && [ "$(lock_holder "$lf")" = "$feature" ]; then CARD_SESSION="$(lock_session "$lf")"; rm -f "$lf"; fi
  state_unlock
  # shellcheck disable=SC2034 # the same
  CARD_DUE=1
  case "$how" in
    kept)
      n="$(git rev-list --count "$FU_REMOTE..$tip" 2>/dev/null)" || n=0
      how="$(fu_many "$n" 'commit stays' 'commits stay') on this machine" ;;
    pushed|partly)
      n="$(git rev-list --count "$FU_YES..$tip" 2>/dev/null)" || n=0
      how="$(fu_outcome "$how")"
      [ "$n" = 0 ] || how="$how. $(fu_many "$n" 'commit that came after it stays' 'commits that came after it stay') on this machine" ;;
    *) how="$(fu_outcome "$how")" ;;
  esac
  printf 'Follow-up %s of %s ended: %s.\n' "$FU_ID" "$feature" "$how"
}

# follow-ups [<number>] — the runs that have ended, one a line, with the branch
# and the pull request of each, so that the right one is found: the one of its
# last follow-up, as an older run recorded none of its own. It reads, takes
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
      | (try (.followUps[-1] | pr) catch null // pr) as $pr | select($want == "" or ($pr != null and ($pr.address | endswith("/" + $want))))
      | (.branch | line) as $b | select($b != null) | ($b | gsub("'"$HIDDEN_CHARS"'"; "?")) as $b
      | ": branch \($b), " + (if $pr == null then "no pull request recorded" else $pr.address end) + (if $end == "follow-up" then ", a follow-up is open" else "" end)' "$s" 2>/dev/null)" || line=''
    [ -z "$line" ] || printf '%s%s\n' "$name" "$line"
  done
}
