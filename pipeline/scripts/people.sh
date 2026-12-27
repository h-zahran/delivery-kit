# people.sh - what a run says to the person beside it: where it is, what it
# waits for, and at the end what was made sure of.
# shellcheck shell=bash
# Sourced by progress.sh, never run. It needs PHASES, PHASE_LABELS, warn, die,
# phase_known, shown and need_feature from there. The run says these lines in the
# person's language; the numbers, the letters of the phases and a name stay.

# --- where the run is ------------------------------------------------------------

# WHERE_JQ — the stops still in front of a run, from its state file: one word for
# each phase that will ask, `C`, `G`, `H:pauses`, `H:handoff`, `K`, `L`, `O`. An
# answer that is recorded is not asked again. $starting is true when the phase
# that is asked about has not been recorded as started yet, so H is counted right
# for a package: H waits for its report the first time, and works after that.
# What --auto and --auto-release change is not judged here: an `auto` in the
# record is of an earlier command line.
# shellcheck disable=SC2016 # a jq program: its $ names are jq's
WHERE_JQ='
  def answer: if type == "object" then .answer else . end;
  def open: answer | . == null or (type == "string" and test("^auto"));
  (if (.gates | type) == "object" then .gates else {} end) as $g
  | (if (.config | type) == "object" then .config else {} end) as $c
  | ([.completed_phases[]? | strings]) as $done
  | (($g.G | answer) | if type == "string" then . else $c.implementer end
     | if type == "string" then . else "" end) as $who
  | ($g.G | if type == "object" then .reviewMode else null end) as $mode
  | (if (try (.timing.attempts | type) catch null) == "array"
     then [.timing.attempts[] | objects | select(.phase == "H")] | length
     elif (try .timestamps.H.started catch null) != null then 1 else 0 end) as $built
  | ([(if $g.C == null and ($done | index("C")) == null then "C" else empty end),
      (if ($done | index("G")) != null or ($who | test("^handoff"; "i"))
          or (($who | test("^claude"; "i")) and ($mode == "commits" or $mode == "pauses")) then empty else "G" end),
      (if ($who | test("^handoff"; "i"))
       then (if $built + (if $starting then 1 else 0 end) <= 1 then "H:handoff" else empty end)
       elif $mode == "pauses" then "H:pauses" else empty end),
      (if $g.K | open then "K" else empty end),
      (if $g.L | open then "L" else empty end),
      (if ($c.releaseCommand | type) == "string" and ($c.releaseCommand | test("[^[:space:]]")) and $g.O == null
       then "O" else empty end)] | join(" "))'

# where_flags <flag>... — reads what this command line changes. 1 when a word is
# none of the four: a line made without it could name a stop that never comes.
WHERE_AUTO='' WHERE_PUBLISH='' WHERE_DRY='' WHERE_UNTIL=''
where_flags() {
  WHERE_AUTO='' WHERE_PUBLISH='' WHERE_DRY='' WHERE_UNTIL=''
  while [ $# -gt 0 ]; do
    case "$1" in
      --auto) WHERE_AUTO=1 ;;
      --auto-release) WHERE_PUBLISH=1 ;;
      --dry-run) WHERE_DRY=1 ;;
      --until)
        [ -n "${2:-}" ] && phase_known "$2" || return 1
        WHERE_UNTIL="$2"; shift ;;
      *) return 1 ;;
    esac
    shift
  done
}

# where_line <phase> <stop>... — sets WHERE to one line: the phase's number of
# twenty and its name, the next phase, and the next planned stop or the place the
# run ends. "Planned", because a failure or a limit can stop any run.
WHERE=''
where_line() {
  local at="$1" names=() labels=() i=0 j n=0 p s when='' stop='No planned stop is left.'
  shift
  # shellcheck disable=SC2206 # the phases are one word each
  names=($PHASES)
  IFS='|' read -r -a labels <<EOF
$PHASE_LABELS
EOF
  n=$((${#names[@]} - 2))
  while [ "${names[$i]}" != "$at" ]; do i=$((i + 1)); done
  if [ "$at" = DONE ]; then WHERE="[$n of $n] DONE. The run ends here."; return 0; fi
  j=$i
  while [ "${names[$j]}" != DONE ]; do
    p="${names[$j]}"
    for s in "$@"; do
      case "$s" in "$p"|"$p":*) ;; *) continue ;; esac
      case "$s" in K|L) [ -z "$WHERE_AUTO" ] || continue ;; O) [ -z "$WHERE_PUBLISH" ] || continue ;; esac
      # After the test baseline a dry run only prints what would come.
      if [ -n "$WHERE_DRY" ] && [ "$s" != C ]; then continue; fi
      case "$s" in
        C) when=' when it has questions' ;;
        H:pauses) when=' before each piece is committed' ;;
        H:handoff) when=' until the report on the package is back' ;;
        *) when='' ;;
      esac
      if [ "$j" -gt "$i" ]; then
        stop="Next planned stop: $p — ${labels[$j]}${when:+,$when}."
      elif [ "$s" = H:handoff ]; then
        stop="It waits here$when."
      else
        stop="It stops for you here$when."
      fi
      break 2
    done
    if [ -n "$WHERE_DRY" ] && [ "$p" = F.5 ]; then stop="The dry run stops after F.5 — ${labels[$j]}."; break; fi
    if [ "$p" = "$WHERE_UNTIL" ]; then
      if [ "$j" -gt "$i" ]; then stop="The run stops after $p — ${labels[$j]} (--until)."
      else stop='The run stops after this phase (--until).'; fi
      break
    fi
    j=$((j + 1))
  done
  if [ "$at" = preflight ]; then WHERE='[pre-flight]'; else WHERE="[$i of $n] $at —"; fi
  WHERE="$WHERE ${labels[$i]}. Next: ${names[$((i + 1))]}"
  [ "${names[$((i + 1))]}" = DONE ] || WHERE="$WHERE — ${labels[$((i + 1))]}"
  WHERE="$WHERE. $stop"
}

# where <feature> [flags] — the line at any time, and in H the piece. Read-only.
cmd_where() {
  local got at ended words tasks piece
  feature="$1"; shift
  where_flags "$@" || die "usage: where <feature> [--auto] [--auto-release] [--until <phase>] [--dry-run]"
  sf="$(cmd_validate "$feature")"
  # shellcheck disable=SC2016 # a jq program: its $ names are jq's
  got="$(jqs --argjson starting false '. as $s
    | (if (.abandoned // false) != false then "ended" else "live" end) + "|" + .current_phase + "|" + ('"$WHERE_JQ"')
      + "|" + (if .current_phase == "H" and (try .gates.G.reviewMode catch null) != null
               then (.artifacts.tasks | if type == "string" then . else "" end) else "" end)' "$sf")" || die "$sf could not be read"
  ended="${got%%|*}"; got="${got#*|}"; at="${got%%|*}"; got="${got#*|}"
  words="${got%%|*}"; tasks="${got#*|}"
  phase_known "$at" || die "$sf names no phase of a run: '$at'"
  # shellcheck disable=SC2086 # the stops are one word each
  where_line "$at" $words
  if [ "$ended" = ended ]; then
    WHERE="${WHERE#*] }"; printf 'The run was ended by its owner in %s.\n' "${WHERE%%. Next: *}"; return 0
  fi
  printf '%s\n' "$WHERE"
  { [ -n "$tasks" ] && [ -f "$tasks" ]; } || return 0
  # shellcheck disable=SC2016 # a jq program: its $ names are jq's
  piece="$(jqs --rawfile t "$tasks" "$PIECES_JQ"'
    piece_done as $done | [piece_slots($t)[] | select(.sub != true) | .h] as $all
    | ([range(0; $all | length) | select($all[.] as $h | any($done[]; . == $h) | not)] | first) as $i
    | if ($all | length) == 0 then "" elif $i == null then "All \($all | length) pieces are committed."
      else "Piece \($i + 1) of \($all | length): " + $all[$i] end' "$sf" 2>/dev/null)" || return 0
  [ -n "$piece" ] || return 0
  shown piece "$piece"
  printf '%s\n' "$piece"
}

# --- the notice of a stop ----------------------------------------------------------

# kind_ok <word> — the name of a stop: one word, as commit or push.
kind_ok() {
  case "$1" in ''|*[!abcdefghijklmnopqrstuvwxyz0123456789-]*) return 1 ;; esac
  [ "${#1}" -le 40 ]
}

# notice_print <kind> [<feature>] — what the run waits for, why, and what comes
# after the answer, then one line for a notification. That line can leave the
# machine, so it holds words of this file and the run's name, and never the
# question, a path, a commit or an output. A kind that is not here is the run's
# own word, so it is not repeated: it gets the general form.
notice_print() {
  local name="${2:-}" a='' b='' c='' n='' first='Waiting for: ' last='After your answer: ' note
  case "$1" in
    clarify)
      a='your answer to a question about the specification.'
      b='the answer changes what is built, and only you know it.'
      c='it is written into the specification, and the next question or the next phase comes.'
      n='a question about the specification' ;;
    implementer)
      a='your choice: build here with commits, build here with pauses, or a package for a cheaper model.'
      b='building is where most of the work is spent, and a build here makes commits on your machine.'
      c='a build here commits the specification and starts on the first piece. A package is written, and the run stops until its report is back.'
      n='who builds it, and how you review it' ;;
    builder)
      a='your choice: build here, or a package for a cheaper model.'
      b='building is where most of the work is spent. How you review a build here is chosen already.'
      c='a build here commits the specification and starts on the first piece. A package is written, and the run stops until its report is back.'
      n='who builds it' ;;
    review)
      a='your choice: a commit for each piece, or a pause before each.'
      b='a build here makes commits on your machine without asking again.'
      c='the specification is committed and the first piece starts.'
      n='how you review the pieces' ;;
    pause)
      a='your look at the piece that was just built.'
      b='you chose to see each piece before it is committed.'
      c='go on: it is committed and the next piece starts. Fix this: the run changes it and shows it again. Stop here: the run is kept, and you can go on later.'
      n='a piece to look at' ;;
    commit)
      a='your yes or no to the commits you see.'
      b='this is what the branch will hold.'
      c='yes: what is left is committed, and the run goes on to the push. No: nothing more is committed, and the run stops here.'
      n='commits to approve' ;;
    commit-and-push)
      a='your yes or no to the commits, the branch and the pull request you see.'
      b='a yes sends them to the remote, where others can read them.'
      c='yes: the branch is pushed and the pull request is opened, with no second question. No: nothing leaves your machine, and the run stops here.'
      n='commits and a pull request to approve' ;;
    push)
      a='your yes or no to the branch, the title and the text of the pull request you see.'
      b='a yes sends the commits to the remote, where others can read them.'
      c='yes: the branch is pushed and the pull request is opened. No: nothing leaves your machine, and the run stops here.'
      n='a push to approve' ;;
    release)
      a='your yes or no to the release command you see.'
      b='it publishes, and that is the hardest step to take back.'
      c='yes: the command runs once. No: nothing is published, and the run ends without a release.'
      n='a release to approve' ;;
    constitution)
      a='your yes or no to writing the rules of this project now.'
      b='the plan is checked against them, and they are yours to write.'
      c='the run goes on either way, and does not ask this again.'
      n='an offer to write the rules of the project' ;;
    gitignore)
      a='your yes or no to one line in .gitignore.'
      b='without it, git lists the files the run keeps for itself.'
      c='the run goes on either way.'
      n='a line for .gitignore' ;;
    resume)
      a='your choice: go on with the run that is open, start it from another phase, or end it.'
      b='a run here has not reached its end, and two at once could undo each other.'
      c='the run you choose starts at the phase you choose. A run you end keeps its files.'
      n='a run that is not finished' ;;
    tracked)
      a='your word that the answers in the file of this run are yours.'
      b='git tracks that file, so someone else could have written them.'
      c='yes: the run goes on with them. No: it stops, and nothing is changed.'
      n='answers to confirm' ;;
    tests)
      a='the command that runs your tests, or your word to go on without one.'
      b='none is set and none was found, and without one nothing shows that the feature broke something.'
      c='it is recorded and the run goes on. Without one, no test result is claimed anywhere.'
      n='the command that runs your tests' ;;
    limit)
      a='your decision on what is still open.'
      b='this phase has tried as often as it may, and the rest is not solved.'
      c='the run goes on with what you accept, and records it, or it stops here.'
      n='a limit was reached' ;;
    tool)
      a='a tool that is not on this machine, or your word to go on without it.'
      b='the next step needs it, and the run installs nothing by itself.'
      c='the run goes on, or leaves out the step you see and says so.'
      n='a tool is missing' ;;
    outside)
      a='your yes or no to files outside this feature, or to a commit that cannot be shown.'
      b='they would leave with the feature, and nothing in it asked for them.'
      c='yes: they stay in. No: the run stops here, and changes nothing.'
      n='files outside the feature' ;;
    rejected)
      a='your decision on a commit that a check of your project refused.'
      b='the check is yours, so the run never goes round it.'
      c='the commit is made again after the fix, or the run stops here.'
      n='a commit was refused' ;;
    runtime)
      a='your decision on a check that failed when the program ran.'
      b='the program ran, and did not do what it should.'
      c='the run fixes it and checks again, or records what you accept.'
      n='the program failed its check' ;;
    pending)
      a='your answers to the questions that were kept for this stop.'
      b='they changed nothing until here, and from here on they do.'
      c='each is recorded in your words, and the run goes on.'
      n='questions that were kept for you' ;;
    follow-up-start)
      a='your word on what you see: the run does not know who made it.'
      b='it is on the branch now, so a follow-up would build on it and could push it.'
      c='yes: the follow-up starts from there. No: it does not start, and nothing is changed.'
      n='a change it does not know' ;;
    follow-up-push)
      a='your yes or no to the commits you see.'
      b='a yes sends them to the pull request, where others can read them.'
      c='yes: they are pushed to that branch, once. No: they stay on your machine, and you are asked again when you want it.'
      n='fixes for the pull request to approve' ;;
    stopped)
      first='The run '; last='To go on: '
      a='stopped where you asked it to.'
      b='the command named this place. What was done is kept, and nothing holds the repository.'
      c='/pipeline --resume'
      n='it stopped where you asked' ;;
    handoff)
      first='The run '; last='To go on: '
      a='waits for the report on the package.'
      b='you chose another model to build it.'
      c='give it the package. When its report is back, /pipeline --resume, and name the report.'
      n='it waits for the report on the package' ;;
    failed)
      first='The run '; last='To go on: '
      a='stopped because a step failed.'
      b='what failed is said here. Nothing was undone, so you can see it as it is.'
      c='repair it or decide, then /pipeline --resume'
      n='it stopped because a step failed' ;;
    done)
      first='The run '; last='To go on: '
      a='is finished.'
      b='every phase is done or was left out for a reason that is named.'
      c='nothing is needed. When the pull request has comments or checks, /pipeline:follow-up reads them.'
      n='it is finished' ;;
    *)
      a='your answer to the question here.'
      b='the run cannot decide this for you.'
      c='the run goes on from this point.'
      n='a question' ;;
  esac
  case "$first" in 'Waiting for: ') n="it waits for you — $n" ;; esac
  # The tool that sends it takes less than 200 characters. A long name is left
  # out whole: a part of one could be another run's.
  note="Delivery pipeline${name:+, $name}: $n"
  if [ "${#note}" -ge 200 ]; then note="Delivery pipeline: $n"; fi
  printf '%s%s\nWhy: %s\n%s%s\nNotification: %s\n' "$first" "$a" "$b" "$last" "$c" "$note"
}

# notice <kind> [<feature>] — the notice by itself: for a stop before there is a
# state file, and for one that asks nothing. No jq, no git, no file.
cmd_notice() {
  { [ $# -ge 1 ] && [ $# -le 2 ] && kind_ok "$1"; } || die "usage: notice <kind> [<feature>]; a kind is one word, as commit or push"
  [ $# -eq 1 ] || need_feature "$2"
  notice_print "$@"
}

# --- what was made sure of ---------------------------------------------------------

# evidence <feature> <analyzer|runtime> <passed|failed|skipped> [<words>] — what
# the analyzer or the runtime check came to, in the phase that ran it: the
# script runs neither, so it holds what the run says. The words are why.
cmd_evidence() {
  local words="${4:-}" head=''
  feature="$1"
  case "$#:${2:-}:${3:-}" in
    [34]:analyzer:passed|[34]:analyzer:failed|[34]:analyzer:skipped|[34]:runtime:passed|[34]:runtime:failed|[34]:runtime:skipped) ;;
    *) die "usage: evidence <feature> <analyzer|runtime> <passed|failed|skipped> [<why, in a few words>]" ;;
  esac
  [ -z "$words" ] || shown words "$words"
  sf="$(cmd_validate "$feature")"
  # A follow-up keeps its own, with the commit it is of. It has no phases to tell
  # an older result by.
  case "$(jqs "$RUN_END_JQ" "$sf")" in follow-up) need_git_top; head="$(fu_commit)" ;; esac
  # shellcheck disable=SC2016 # a jq program: its $ names are jq's
  state_write "$sf" '((try (.timing.attempts | last | .id | numbers) catch null) // null) as $a
    | ({outcome: $o, at: $t} + if $w == "" then {} else {why: $w} end) as $e
    | if ('"$RUN_END_JQ"') == "follow-up" then .followUps[(.followUps | length) - 1].evidence[$k] = $e + {head: (if $h == "" then null else $h end)}
      else .evidence = ((.evidence | if type == "object" then . else {} end) + {($k): ($e + {phase: .current_phase, attempt: $a})}) end' \
    --arg k "$2" --arg o "$3" --arg w "$words" --arg t "$(now)" --arg h "$head"
}

# pull-request <feature> [<address>] — the run's pull request and the commit
# that was pushed to it: at L with its address, and after each later push. The
# commit is what every place a push to origin goes to says its branch holds,
# never what was meant to be pushed. In a follow-up it is the commit the yes was
# for, and the pull request is that of the follow-up, whose push is then done for
# good. Where that commit is at none of the places, its yes is used up. The push address can hold a
# password, so only a hash of it is kept, for the follow-up to see that it is the
# same.
cmd_pull_request() {
  local at="${2:-}" b head url step=''
  feature="$1"
  [ $# -le 2 ] || die "usage: pull-request <feature> [<address of the pull request>]"
  need_git_top
  sf="$(cmd_validate "$feature")"
  fu_load "$sf"
  if [ $# -eq 1 ]; then
    at="$FU_AT"
    [ -n "$at" ] || die "no pull request is recorded for this run: give its address"
  fi
  { [ "$FU_ID" = 0 ] || [ "$at" = "$FU_AT" ]; } || die "the follow-up that is open is of another pull request, $FU_AT. Nothing is recorded"
  pr_parts "$at" || die "$FU_WHY"
  b="$(jqs '.branch? | strings' "$sf")" || b=''
  { [ -n "$b" ] && [ "$(git symbolic-ref -q HEAD || true)" = "refs/heads/$b" ]; } || die "this checkout is not on the run's branch, so what was pushed cannot be told"
  head="$(git rev-parse --verify --quiet HEAD)" || die "HEAD names no commit"
  url="$(push_address)" || die "there is no remote named origin"
  if [ "$FU_ID" != 0 ] && [ -n "$FU_YES" ]; then
    head="$FU_YES"
    fu_place || die "origin could not be asked what its branch holds, so nothing is recorded"
    [ "$FU_NOW" = "$FU_PUSH" ] || die "origin pushes to another place than the yes was for, so what was pushed cannot be told. Nothing is recorded"
    if [ "$LANDED" = all ]; then THERE="$head" step=pushed
    elif [ "$FU_STEP" = pushed ]; then
      die "the push of ${head:0:12} was done, but origin's branch holds $HEADS_SAID now, so the text of the pull request stays as it is. follow-up-finish $feature ends this follow-up. Nothing is recorded"
    elif [ "$FU_GOT" -eq 1 ]; then
      die "the push reached a part of the places only, $FU_HAVE: origin's branch holds $HEADS_SAID. $(fu_rest). Nothing is recorded"
    elif [ "$FU_STEP" = approved ]; then
      fu_used
      if [ "$LANDED" = none ]; then FU_WHY="the push of ${head:0:12} did not land: origin's branch holds $HEADS_SAID"
      else FU_WHY="whether the push of ${head:0:12} landed is not known: origin's branch holds $HEADS_SAID, which this follow-up did not leave there"; fi
      die "$FU_WHY. The yes is used up: put right what stopped it, show it, and ask again"
    else THERE=''; fi
  else heads_read "$url" "$b" || die "origin could not be asked what its branch holds, so nothing is recorded"; fi
  [ "$THERE" = "$head" ] || die "origin's branch holds $HEADS_SAID, and what was pushed is $head: the push did not land, or a commit was made after it. Nothing is recorded"
  # shellcheck disable=SC2016 # a jq program: its $ names are jq's
  state_write "$sf" '.pr_url = $at | .pullRequest = {address: $at, number: ($n | tonumber), repository: $r, branch: $b, pushAddress: $u, head: $h, at: $t}
      | if $step == "" then . elif (.followUps[-1] | tojson) != $was then error("the follow-up changed meanwhile")
        else .followUps[(.followUps | length) - 1].step = $step end' --arg step "$step" --arg was "$FU_WAS" \
    --arg at "$at" --arg n "$PR_NUMBER" --arg r "$PR_REPO" --arg b "$b" \
    --arg u "$(address_id "$url")" --arg h "$head" --arg t "$(now)"
}

# pr_parts <address> — sets PR_REPO and PR_NUMBER. It fails, with the reason in
# FU_WHY, for an address of another form: its parts go to gh.
pr_parts() {
  local LC_ALL=C re='^https://github\.com/([A-Za-z0-9_-]+)/([A-Za-z0-9._-]+)/pull/([1-9][0-9]*)$'
  FU_WHY='the address of a pull request is https://github.com/<owner>/<repository>/pull/<number>, and nothing after it'
  [[ "$1" =~ $re ]] || return 1
  case "${BASH_REMATCH[2]}" in .|..) return 1 ;; esac
  PR_REPO="${BASH_REMATCH[1]}/${BASH_REMATCH[2]}" PR_NUMBER="${BASH_REMATCH[3]}" FU_WHY=''
}

# push_address — every place a push to origin goes to, one a line: a remote can
# have more than one. address_id <them> — a hash of them.
# remote_head <it> <branch> — the commit its branch holds, or nothing where it
# has none; fails where it gives no answer. git asks for no password there.
push_address() {
  local u
  u="$(git remote get-url --push --all origin 2>/dev/null)" && [ -n "$u" ] && printf '%s' "${u//$'\r'/}"
}
# address_said <address> — it as words for the person. A name and a password
# before the host, and what follows a ? or a #, are left out: a token can be in
# them. The host ends at the first of / ? #, as it does for git, so an @ after
# that names no host: it can be the end of a password with one of them in it.
# https and ssh go without saying; another way to get there is said.
address_said() {
  local LC_ALL=C u="$1" said_s way=''
  case "$u" in
    [A-Za-z]:[/\\]*) ;;
    *://*)
      way="${u%%://*}://"; u="${u#*://}"; said_s="${u%%[/?#]*}"; u="${u#"$said_s"}"
      case "$way" in https://|ssh://) way='' ;; esac
      case "$u" in *@*) ;; *) u="$way${said_s##*@}${u%%[?#]*}" ;; esac ;;
    /*|.*) ;;
    *:*) said_s="${u%%:*}"; u="${said_s##*@}${u#"$said_s"}" ;;
  esac
  case "$u" in *@*) u='an address with an @ in its path, which is not shown' ;; esac
  shown said_s "$u"
  printf '%s' "$said_s"
}
address_id() { printf '%s' "$1" | git hash-object --stdin; }
remote_head() {
  local out id ref
  out="$(GIT_TERMINAL_PROMPT=0 git ls-remote -- "$1" "refs/heads/$2" 2>/dev/null < /dev/null)" || return 1
  while read -r id ref; do
    [ "$ref" != "refs/heads/$2" ] || { printf '%s' "$id"; return 0; }
  done <<EOF
$out
EOF
}

# heads_read <places> <branch> — what the branch holds at each of them. HEADS
# has one line for each, the commit or `-`. THERE is the commit where all hold
# one, and nothing where they differ or hold none; HEADS_ONE is 1 where they are
# one, and HEADS_SAID is all of it as words. Fails where one gives no answer.
heads_read() {
  local u id n=0
  THERE='' HEADS='' HEADS_ONE=1 HEADS_SAID=''
  while IFS= read -r u; do
    id="$(remote_head "$u" "$2")" || return 1
    n=$((n + 1))
    if [ "$n" -eq 1 ]; then THERE="$id"; elif [ "$id" != "$THERE" ]; then HEADS_ONE=0; fi
    u="$(address_said "$u")"
    HEADS="$HEADS${id:--}"$'\n'
    if [ -n "$id" ]; then id="${id:0:12}"; else id='no commit'; fi
    HEADS_SAID="$HEADS_SAID${HEADS_SAID:+, }$id at $u"
  done <<EOF
$1
EOF
  if [ "$HEADS_ONE" -eq 0 ]; then THERE=''; elif [ "$n" -eq 1 ]; then HEADS_SAID="$id"; fi
}

# PR_JQ — def pr: the recorded pull request, or null where it is none a command
# here could have written: its parts go to git and to gh.
# shellcheck disable=SC2016 # a jq program: \\A and \\z are its regex's
PR_JQ='def pr: .pullRequest | if type == "object"
    and (.address | type == "string" and test("\\Ahttps://github\\.com/[A-Za-z0-9_-]+/[A-Za-z0-9._-]+/pull/[1-9][0-9]*\\z") and (test("/\\.{1,2}/") | not))
    and (.head | type == "string" and test("\\A[0-9a-f]{40}([0-9a-f]{24})?\\z"))
    and (.branch | type) == "string" then . else null end;'

# ci_read <repository> <commit> — asks GitHub once what the checks of the commit
# say, and sets CI_SAYS and CI_OK. Two lists, as GitHub keeps two kinds, each
# with the latest of a check that ran again. Only words known to be good pass:
# one that GitHub adds later counts as a failure. No name in them is trusted.
CI_SAYS='' CI_OK=false
# shellcheck disable=SC2016 # a jq program: its $ names are jq's
CI_JQ='
  def clean: tostring | gsub("[\u0000-\u001f\u007f]|'"$HIDDEN_CHARS"'"; "?") | .[:40];
  def many($n): if $n == 1 then "1 check" else "\($n) checks" end;
  if all(.[]; type == "object" and ((.check_runs | type) == "array" or (.statuses | type) == "array"))
     and any(.[]; .check_runs != null) and any(.[]; .statuses != null) then
    [ (.[].check_runs[]? | {n: .name, s: (if .status != "completed" then "wait"
         elif .conclusion == "success" or .conclusion == "neutral" then "ok" elif .conclusion == "skipped" then "skip" else "bad" end)}),
      (.[].statuses[]? | {n: .context, s: (if .state == "success" then "ok" elif .state == "pending" then "wait" else "bad" end)}) ] as $all
    | ($all | length) as $n | [$all[] | select(.s == "bad") | .n | clean] as $bad
    | ([$all[] | select(.s == "wait")] | length) as $wait
    | if $n == 0 then "no check is reported for that commit."
      elif $bad != [] then "failed for that commit: \($bad | length) of \($n) checks: " + ($bad[:5] | join(", ")) + (if ($bad | length) > 5 then ", and more." else "." end)
      elif $wait > 0 then "pending for that commit: \($wait) of \($n) checks \(if $wait == 1 then "has" else "have" end) not ended."
      elif all($all[]; .s == "skip") then "no check ran for that commit: \($n) \(if $n == 1 then "was" else "were" end) skipped."
      else ([$all[] | select(.s == "skip")] | length) as $left
        | "passed for that commit: \(many($n - $left))" + (if $left == 0 then "" elif $left == 1 then ", and 1 was skipped" else ", and \($left) were skipped" end) + "." end
  else error("another answer") end'
ci_read() {
  local runs states
  CI_SAYS='could not be read.' CI_OK=false
  gh_find || return 0
  runs="$(gh_get "repos/$1/commits/$2/check-runs?per_page=100")" || return 0
  states="$(gh_get "repos/$1/commits/$2/status?per_page=100")" || return 0
  runs="$(printf '%s\n%s\n' "$runs" "$states" | jqs -s "$CI_JQ" 2>/dev/null)" || return 0
  [ -n "$runs" ] || return 0
  CI_SAYS="$runs"
  case "$runs" in passed*) CI_OK=true ;; esac
}
# gh_find — sets GH to the first of the names pre-flight looks for too: Windows
# can have it as gh.cmd alone, which a bare gh does not reach.
gh_find() {
  for GH in gh gh.exe gh.cmd; do
    if command -v "$GH" > /dev/null 2>&1; then return 0; fi
  done
  return 1
}
# gh_get <path> — after gh_find: one question to GitHub's API, every page of the answer. It
# asks nobody anything, and what gh says of a failure is dropped: it can name a
# folder or an account.
gh_get() { GH_PROMPT_DISABLED=1 GH_NO_UPDATE_NOTIFIER=1 "$GH" api --hostname github.com --paginate "$1" 2>/dev/null < /dev/null; }

# SAYS_JQ — the words summary and follow-up-show have in common.
# suite_says($suite; $files; $named): the last run of the suite, whether it is of
# the files as they are now, and with $named the phase it is from.
# shellcheck disable=SC2016 # a jq program: its $ names are jq's
SAYS_JQ='
  def clean($n): tostring | gsub("[\u0000-\u001f\u007f]|'"$HIDDEN_CHARS"'"; "?") | .[:$n];
  def phase_word: if type == "string" and test("\\A([A-Z](\\.[0-9])?|preflight|DONE)\\z") then . else "a phase" end;
  def one_of($l): . as $x | any($l[]; . == $x);
  def suite_says($suite; $files; $named):
    (if $named then ", run in \($suite.phase | phase_word)" else "" end) as $in
    | if (try .gates.B.testCommand catch null) == "none" then {ok: false, text: "none ran: this project has no test command."}
      elif ($suite | type) != "object" or ($suite.status | one_of(["started", "done", "cited"]) | not) then {ok: false, text: "not recorded."}
      elif $suite.status == "started" then {ok: false, text: "started\(if $named then " in \($suite.phase | phase_word)" else "" end), and its result is not recorded."}
      else ($files != "" and $suite.files == $files) as $same
        | {ok: ($suite.verdict == "green" and $same),
           text: ((if $suite.verdict == "green" then "passed, \($suite | if (.ok | type) == "number" and (.skipped | type) == "number" then .ok - .skipped else .ok end | clean(20)) of \($suite.plan | clean(20)) tests"
                     + (if $suite.skipped == 0 then "" else ", \($suite.skipped | clean(20)) skipped" end)
                     + (if $suite.status == "cited" then ", recorded \($suite.recordedAt | clean(40)) by run \($suite.feature | clean(80)) and cited"
                          + (if $named then " in \($suite.phase | phase_word)." else "." end)
                        else "\($in)." end)
                   else "not passed\($in): \($suite.why | clean(300))." end)
             + (if $same then " It is of the files as they are now."
                elif $files == "" or $suite.files == null then " Whether it is of the files as they are now is not known."
                else " The files are not the same now." end))} end;'

# summary <feature> [--ci] — about ten lines on a run that ended, or on one that
# still goes: each says what a record proves, and that there is none where there
# is none. A phase that is done proves no result. The last line names what was
# not made sure of. It writes nothing, and nothing that is missing stops it.
# With --ci it asks GitHub once about the commit that was pushed; it never waits.
# shellcheck disable=SC2016 # a jq program: its $ names are jq's
SUMMARY_JQ='
  def dur: if . < 60 then "\(.) s" elif . < 3600 then "\(. / 60 | floor) min" else "\(. / 3600 | floor) h \((. % 3600) / 60 | floor) min" end;
  def last_of($p): [try (.timing.attempts[] | select(.phase == $p) | .id | numbers) catch empty] | last;
  # Of the phase that asks for it or of its own, whichever began last.
  def evidence($k; $p): . as $s | (.evidence | if type == "object" then .[$k] else null end)
    | (if type == "object" then .phase else $p end) as $q | ($s | last_of($p)) as $np | ($s | last_of($q)) as $nq
    | (if $np != null and ($nq == null or $np >= $nq) then $p else $q end) as $w | ($s | last_of($w)) as $n
    | if type != "object" or (.outcome | one_of(["passed", "failed", "skipped"]) | not) then {ok: false, text: "not recorded."}
      else (if $n == null then false elif (.attempt | type) == "number" then .attempt < $n else .phase != $w end) as $old
        | {ok: (.outcome == "passed" and ($old | not)),
           text: ("\(.outcome), in \(.phase | phase_word)" + (if .why == null then "." else ": \(.why | clean(200))." end)
             + (if $old then " \(if .phase == $w then "The last \($w | phase_word)" else $w end) recorded none." else "" end))} end;
  . as $s
  | (try ((if (.timing | clocks_ok) and .timing.ended == null then .timing.ended = $now | .so_far = " so far" else . end)
      | .so_far as $far | timing_of | {all: .elapsedSeconds, owner: .ownerWaitSeconds, far: $far}) catch {}) as $time
  | [.commits | if type == "array" then .[] else empty end | if type == "object" then (.kind // "unknown") else "old" end] as $commits
  | (.gates | if type == "object" then . else {} end) as $g
  | suite_says($suite; $files; true) as $tests
  | evidence("analyzer"; "N") as $analyzer | evidence("runtime"; "N.5") as $runtime
  | (try phase_i(($iparts | split(" ")); ($ilenses | split(" "))) catch {status: "missing"}) as $i
  | (if $i.status != "measured" or $i.findings.status != "read" then {ok: false, text: "not recorded."}
     else [$i.findings.byLens[] | objects] as $l
       | def sum($k): [$l[] | .[$k] | numbers] | add // 0;
         ([("CRITICAL", "HIGH", "MEDIUM", "LOW") | . as $k | sum($k) | select(. > 0) | "\(.) \($k)"]) as $sev
       | ([("CRITICAL", "HIGH", "MEDIUM", "LOW") | sum(.)] | add) as $n
       | ([("fixed", "deferred", "declined") | . as $k | sum($k) | select(. > 0) | "\(.) \($k)"]) as $did
       | [($ilenses | split(" "))[] | . as $k | select($i.parts[$k].status == "skipped")] as $left
       | [($ilenses | split(" "))[] | . as $k | select($i.parts[$k].status != "skipped" and $i.parts[$k].status != "done")] as $gone
       | {ok: ($left == [] and $gone == [] and $i.findings.unreadableLines == 0),
          text: ((if $n == 0 then "no finding" else "\($n) finding\(if $n == 1 then "" else "s" end) (\($sev | join(", ")))"
                    + (if $did == [] then "" else ": \($did | join(", "))" end) end) + "."
            + (if $left == [] then "" else " Not run: \($left | join(", "))." end)
            + (if $gone == [] then "" else " Not recorded: \($gone | join(", "))." end)
            + (if $i.findings.unreadableLines == 0 then "" else " Lines of the findings that could not be read: \($i.findings.unreadableLines)." end))} end) as $review
  | [("F", "H.5", "H.7", "I", "J", "M", "N", "N.5") as $p | $g[$p] | if type == "object" then .answer else . end
      | strings | select(test("[^[:space:]]") and (test("^auto") | not)) | "at \($p): \"\(clean(120))\""] as $accepted
  | ("Time: " + (if $time.all == null then "not recorded."
      else ($time.all | dur) + ($time.far // "")
        + (if $time.owner == null then ". How much of it waited for you is not known."
           elif $time.owner == 0 then ", and none of it waited for you." else ", and \($time.owner | dur) of it waited for you." end) end)),
    ("Commits: " + (if $commits == [] then "none is recorded."
      else "\($commits | length) (" + ([($kinds | split(" "))[] | select(. != "") | . as $k | [$commits[] | select(. == $k)] | length | select(. > 0) | "\(.) \($k)"]
        + ([$commits[] | select(. == "old")] | length | if . > 0 then ["\(.) of an older release"] else [] end)
        + ([$commits[] | select(. != "old" and (one_of($kinds | split(" ")) | not))] | length | if . > 0 then ["\(.) of an unknown kind"] else [] end) | join(", ")) + ")." end)),
    "Full suite: \($tests.text)", "Analyzer: \($analyzer.text)", "Review: \($review.text)", "Runtime check: \($runtime.text)",
    ("Accepted by you: " + (if $accepted == [] then "nothing is recorded." else ($accepted | join("; ")) + "." end)),
    ("Pull request: " + (pr | if . == null then "none is recorded." else "\(.address). Commit \(.head[:12]) was pushed."
      + (if $ahead == "" then " How the branch stands now is not known." elif $ahead == "0" then ""
         elif $ahead == "1" then " 1 commit after it is not pushed." else " \($ahead) commits after it are not pushed." end) end)),
    "CI: \($ci)",
    (.followUps | if type == "array" and . != [] then "After the run: \(length) follow-up\(if length == 1 then "" else "s" end). "
      + (.[-1] | if type != "object" then "The last one cannot be read." elif .ended == null then "The last one is open."
          else "The last one ended: " + (if .outcome == "pushed" then "pushed." elif .outcome == "nothing" then "there was nothing to push." elif .outcome == "kept" then "kept on this machine." elif .outcome == "partly" then "pushed to a part of the places." else "how is not known." end) end) else empty end),
    ("Not made sure of: " + ([(if $tests.ok then empty else "the full suite" end), (if $analyzer.ok then empty else "the analyzer" end),
        (if $review.ok then empty else "the review" end), (if $runtime.ok then empty else "the runtime check" end), (if $ciok and $ahead == "0" then empty else "CI" end)]
      | if . == [] then "nothing on this list." else join(", ") + "." end))'
cmd_summary() {
  local suite files='' ahead='' got repo head b
  feature="$1"
  case "$#:${2:-}" in 1:|2:--ci) ;; *) die "usage: summary <feature> [--ci]" ;; esac
  need_git_top
  sf="$(cmd_validate "$feature")"
  suite="$(jqs -c -s 'if length == 1 then .[0] else null end' "$(run_dir "$feature")/last-suite.json" 2>/dev/null)" || suite=null
  files="$(files_now)" || files=''
  # The branch last: it is the one that no pattern was asked of.
  got="$(jqs "$PR_JQ"' pr | if . == null then "" else (.address | split("/") | .[3] + "/" + .[4]) + " " + .head + " " + .branch end' "$sf")" || got=''
  CI_SAYS='not read.' CI_OK=false
  if [ -n "$got" ]; then
    repo="${got%% *}"; got="${got#* }"; head="${got%% *}"; b="${got#* }"
    if [ "$(git symbolic-ref -q HEAD || true)" = "refs/heads/$b" ] && git merge-base --is-ancestor "$head" HEAD 2>/dev/null; then
      ahead="$(git rev-list --count "$head..HEAD" 2>/dev/null)" || ahead=''
    fi
    if [ $# -eq 2 ]; then ci_read "$repo" "$head"; fi
  elif [ $# -eq 2 ]; then CI_SAYS='not read: no pull request is recorded.'
  fi
  jq ${JQB:+"$JQB"} -r --argjson suite "${suite:-null}" --arg files "$files" --arg ahead "$ahead" --arg ci "$CI_SAYS" --argjson ciok "$CI_OK" \
    --arg now "$(now)" --arg kinds "$KINDS" --arg iparts "$I_PARTS" --arg ilenses "$I_LENSES" "$METRICS_DEFS $PR_JQ $SAYS_JQ $SUMMARY_JQ" "$sf"
}
