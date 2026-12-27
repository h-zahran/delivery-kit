# people.sh - what a run says to the person beside it: where it is, and what it
# waits for.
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
      b='the tests passed and the program did not do what it should.'
      c='the run fixes it and checks again, or records what you accept.'
      n='the program failed its check' ;;
    pending)
      a='your answers to the questions that were kept for this stop.'
      b='they changed nothing until here, and from here on they do.'
      c='each is recorded in your words, and the run goes on.'
      n='questions that were kept for you' ;;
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
