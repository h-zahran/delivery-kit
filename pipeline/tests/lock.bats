#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

# Suite for who may write to a run. lock-take has always refused a second
# session, but no other command looked at the lock: in run 058 a refused
# lock-take was followed by a phase-start, which wrote the state file of a run
# another session held. Every command that writes asks for the lock now. The
# id of a session is CLAUDE_CODE_SESSION_ID, which tests/helper.bash unsets:
# each test here says which session it is.

load ../../tests/helper

setup() {
  PROG="$ROOT/pipeline/scripts/progress.sh"
  WORK="$BATS_TEST_TMPDIR/work"
  mkdir -p "$WORK"
  cd "$WORK" || return 1
  export HOME="$BATS_TEST_TMPDIR/home" GIT_CONFIG_NOSYSTEM=1
  mkdir -p "$HOME"
  export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.invalid
  export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.invalid
  unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
  git init -q -b main .
  git config commit.gpgsign false
  printf '.delivery-kit/\n' > .gitignore
  git add .gitignore
  git commit -q -m base
  F=001-demo
  SF=".delivery-kit/runs/$F/progress.json"
  LOCK=.delivery-kit/lock
  bash "$PROG" init "$F" "$F" main other > /dev/null
}

# as <session|-> <command...> — progress.sh as that session, or as no session.
as() {
  local who="$1"; shift
  if [ "$who" = - ]; then run --separate-stderr bash "$PROG" "$@"
  else run --separate-stderr env CLAUDE_CODE_SESSION_ID="$who" bash "$PROG" "$@"; fi
}
passes() { as "$@"; [ "$status" -eq 0 ] || { echo "$*: exit $status: $stderr"; return 1; }; }

# everything — every file of the repository, git's own records and the state
# directory with them, by its bytes.
everything() { find . -type f -exec cksum {} + | LC_ALL=C sort; }

# writes_nothing <fragment> <session> <command...> — refused, with the
# fragment on stderr, nothing on stdout, and no byte of the repository changed.
writes_nothing() {
  local frag="$1" before after; shift
  before="$(everything)"
  as "$@"
  [ "$status" -eq 1 ] || { echo "$*: exit $status, expected 1 naming: $frag; $stderr"; return 1; }
  [[ "$stderr" == *"$frag"* ]] || { echo "$*: stderr lacks '$frag': $stderr"; return 1; }
  [ -z "$output" ] || { echo "$*: a refusal printed: $output"; return 1; }
  after="$(everything)"
  [ "$before" = "$after" ] || { echo "$*: refused, and wrote:"; diff <(echo "$before") <(echo "$after"); return 1; }
}

# listed <name> — the words of one of the script's own lists.
listed() { sed -n "s/^$1=\" \\(.*\\) \"\$/\\1/p" "$PROG"; }

@test "every command that writes is refused to a session that does not hold the lock, and writes nothing" {
  # The commands, from the script's own usage line, so one added later is
  # asked too: it is guarded unless someone lists it as free.
  local all free own c n=0
  all="$(bash "$PROG" 2>&1 | sed -n 's/.*<\(init[^>]*\)>.*/\1/p' | tr '|' ' ')"
  free="$(listed LOCK_FREE)" own="$(listed LOCK_OTHERS)"
  [ -n "$all" ] && [ -n "$free" ] && [ -n "$own" ] || { echo "a list was not found: '$all' '$free' '$own'"; false; }
  for c in $all; do
    # question is refused too, and says so with exit 0: its own test is below.
    [[ " $free $own question " != *" $c "* ]] || continue
    n=$((n + 1))
    rm -f "$LOCK"
    writes_nothing "does not hold the repository lock" one "$c" "$F"
    bash "$PROG" lock-take "$F" two
    writes_nothing "another session" one "$c" "$F"
  done
  [ "$n" -ge 15 ] || { echo "only $n commands were asked"; false; }
}

@test "the commands that need no lock are these, and no other" {
  # A command goes on this list only when it writes nothing, or writes nothing
  # that belongs to the session working on the run. follow-up-start takes the
  # lock itself, before it writes.
  [ "$(listed LOCK_FREE)" = "init lock-take read validate get board where notice summary follow-ups follow-up-start follow-up-show from-validate piece-next pending pending-check suite-key suite-record suite-lookup suite-base-run tap-check report-check rules metrics show-message" ] \
    || { echo "LOCK_FREE is: $(listed LOCK_FREE)"; false; }
  [ "$(listed LOCK_OTHERS)" = "lock-release abandon guide commit-list suite-base follow-up-finish" ] \
    || { echo "LOCK_OTHERS is: $(listed LOCK_OTHERS)"; false; }
}

@test "a refused lock-take followed by phase-start leaves the other session's run alone" {
  # Run 058, as it happened: the two joined by a semicolon.
  passes two lock-take "$F" two
  passes two phase-start "$F" F
  cp "$SF" before.json
  run env CLAUDE_CODE_SESSION_ID=one bash -c 'bash "$1" lock-take "$2" one; bash "$1" phase-start "$2" preflight' _ "$PROG" "$F"
  [ "$status" -ne 0 ]
  cmp "$SF" before.json
}

@test "the session that holds the lock works as before, start to end" {
  passes one lock-take "$F" one
  passes one phase-start "$F" B
  passes one state-set "$F" gates constitution '{"answer":"no"}'
  passes one branch-cut "$F"
  passes one question "$F" shown clarify
  passes one question "$F" answered
  passes one phase-done "$F" B
  passes one metrics "$F"
  # A resume of the same session takes the lock it has, and goes on.
  passes one lock-take "$F" one
  passes one phase-start "$F" C
  passes one state-set "$F" test_baseline '"x"'
  passes one state-set "$F" gates G '{"answer":"claude"}'
  passes one phase-start "$F" DONE
  passes one lock-release "$F"
  [ ! -e "$LOCK" ]
  # What a finished run still prints or closes needs no lock.
  passes one phase-done "$F" DONE
  passes one metrics "$F"
  passes one board "$F"
}

# Every writing command asks for the lock, and on Windows starting a program
# costs more than what it does. Asked with two, and seven more forks, the guard
# helped push two eval fixtures past the 60 s limit there.
@test "the lock is asked for with one program, whichever session holds it" {
  local real who
  real="$(command -v jq)"
  mkdir bin
  printf '%s\n' '#!/usr/bin/env bash' 'case " $* " in *" .delivery-kit/lock "*) echo x >> "$COUNT" ;; esac' "exec \"$real\" \"\$@\"" > bin/jq
  chmod +x bin/jq
  passes one lock-take "$F" one
  # The card reads the lock too, and there is none where git shows its folder.
  : > .gitignore
  for who in one -; do
    : > count
    COUNT="$PWD/count" PATH="$PWD/bin:$PATH" passes "$who" phase-start "$F" C
    [ "$(grep -c x count)" -eq 1 ] || { echo "session $who: the lock was read $(grep -c x count) times"; false; }
  done
}

# starts <session> <command...> — the programs that the command starts, in order,
# in STARTED. A whole run gives this script about 180 commands, and on Windows
# each program costs more to start than it takes to work.
starts() {
  local t real
  if [ ! -d shims ]; then
    mkdir shims
    for t in jq git awk date mktemp mv rm mkdir rmdir; do
      real="$(command -v "$t")"
      printf '#!/bin/sh\necho %s >> "$STARTS"\nexec "%s" "$@"\n' "$t" "$real" > "shims/$t"
      chmod +x "shims/$t"
    done
  fi
  : > starts
  # Only the script gets the shims: bats' own run starts programs too.
  env STARTS="$PWD/starts" PATH="$PWD/shims:$PATH" CLAUDE_CODE_SESSION_ID="$1" bash "$PROG" "${@:2}" > /dev/null
  STARTED="$(tr '\n' ' ' < starts)"
}

# The lists are exact, so a program that comes back is seen, and so is a check
# that is gone. In both: jq asks how the run stands, git whether the state folder
# is tracked, jq whose lock it is and whether the state file is valid. A jq that
# refuses -b, as 1.6 does off Windows, is asked twice before that is known, and
# then answers without it: two programs more, and the same work.
@test "a step of the run starts each program once for each thing it asks or writes" {
  local card='git mkdir date mktemp jq mv rm rmdir ' more='' way
  passes one lock-take "$F" one
  passes one phase-start "$F" B
  jq -b -n 1 > /dev/null 2>&1 || more='jq jq '
  for way in "the jq here:$more" 'a jq that refuses -b:jq jq '; do
    more="${way#*:}"
    # The new state is made, and takes the old one's place, inside the guard.
    starts one phase-done "$F" B
    [ "$STARTED" = "${more}jq git jq mkdir mktemp date jq mv rm rmdir $card" ] || { echo "${way%%:*}, phase-done: $STARTED"; false; }
    # state-set reads its value before it asks for the state file, and looks at
    # what gates holds now, twice, and at the file that it made.
    starts one state-set "$F" gates '{}'
    [ "$STARTED" = "${more}jq git jq jq jq mkdir jq jq mktemp jq jq mv rm rmdir $card" ] || { echo "${way%%:*}, state-set: $STARTED"; false; }
    # Nothing is written, so there is no guard and no card.
    starts one get "$F" current_phase
    [ "$STARTED" = "${more}jq jq " ] || { echo "${way%%:*}, get: $STARTED"; false; }
    printf '#!/bin/sh\necho jq >> "$STARTS"\nfor a in "$@"; do [ "$a" != -b ] || exit 2; done\nexec "%s" "$@"\n' "$(command -v jq)" > shims/jq
  done
}

# A lock file holds one lock. Two of them, or a list that holds one, say nothing
# about whose the run is, even where each one is this session's.
@test "a lock file that is not one lock lets no session write, and changes no card" {
  local shape card=.delivery-kit/cards/pipeline.json
  passes one lock-take "$F" one
  passes one phase-start "$F" B
  cp "$LOCK" mine; cp "$card" card; cp "$SF" state
  for shape in two list text empty; do
    case "$shape" in
      two) cat mine mine > "$LOCK" ;;
      list) jq -s . mine > "$LOCK" ;;
      text) echo mine > "$LOCK" ;;
      empty) : > "$LOCK" ;;
    esac
    writes_nothing 'lock' one phase-start "$F" C || { echo "with $shape"; false; }
    # abandon ends a run whoever holds the lock: it writes, and the card stays.
    passes one abandon "$F"
    [ "$(jq -r '.abandoned.phase' "$SF")" = B ]
    cmp "$card" card || { echo "$shape: the card was changed"; false; }
    cp mine "$LOCK"; cp state "$SF"
  done
}

# meddle <program> <word> <file> — in shims/, a <program> that works as always,
# and once, after a call that has <word> among its arguments, runs <file>: what
# another session does in that moment.
meddle() {
  local real
  real="$(command -v "$1")"
  mkdir -p shims
  cat > "shims/$1" <<SH
#!/usr/bin/env bash
"$real" "\$@"
rc=\$?
case " \$* " in *" $2 "*) if [ ! -e "$PWD/met" ]; then : > "$PWD/met"; bash "$PWD/$3" > /dev/null; fi ;; esac
exit \$rc
SH
  chmod +x "shims/$1"
}

# The lock and the state file are read by one program. It must be the last one
# before the command's own work: read any earlier, it would miss what changes
# while git reads the index, which takes its time in a large repository.
@test "a lock taken while git reads the index is seen, and so is a state file that changed" {
  local change
  passes one lock-take "$F" one
  passes one phase-start "$F" B
  cp "$LOCK" "$SF" "$BATS_TEST_TMPDIR/"
  printf '{"feature":"%s","session":"two"}\n' "$F" > two.json
  printf 'cp two.json %s\n' "$LOCK" > lock.sh
  printf 'jq "del(.gates)" %s > new.json && mv new.json %s\n' "$SF" "$SF" > state.sh
  for change in lock:'held by another session' state:'missing required key'; do
    meddle git ls-files "${change%%:*}.sh"
    rm -f met
    PATH="$PWD/shims:$PATH" as one phase-start "$F" C
    [ -e met ] || { echo "$change: nothing was changed under the command"; false; }
    [ "$status" -eq 1 ] && [[ "$stderr" == *"${change#*:}"* ]] || { echo "$change: exit $status: $stderr"; false; }
    [ "$(jq -r .current_phase "$SF")" = B ]
    cp "$BATS_TEST_TMPDIR/lock" "$LOCK"; cp "$BATS_TEST_TMPDIR/progress.json" "$SF"
  done
}

# Each "yes" of that one program is used once. snapshot asks git, and then for
# the state file again: a state file that changed in between is seen.
@test "a state file is judged again after another program has run" {
  passes one lock-take "$F" one
  passes one phase-start "$F" B
  printf 'jq "del(.gates)" %s > new.json && mv new.json %s\n' "$SF" "$SF" > state.sh
  meddle git rev-parse state.sh
  PATH="$PWD/shims:$PATH" as one snapshot "$F" piece
  [ -e met ]
  [ "$status" -eq 1 ] && [[ "$stderr" == *"$SF is missing required key 'gates'"* ]] || { echo "exit $status: $stderr"; false; }
}

# state-set reads its value first, and a large file takes its time.
@test "state-set judges the state file after it has read its value" {
  passes one lock-take "$F" one
  printf '"a result"\n' > value.json
  printf 'jq "del(.gates)" %s > new.json && mv new.json %s\n' "$SF" "$SF" > state.sh
  meddle jq -c state.sh
  PATH="$PWD/shims:$PATH" as one state-set "$F" last_task --json-file value.json
  [ -e met ]
  [ "$status" -eq 1 ] && [ "$stderr" = "progress.sh: $SF is missing required key 'gates'" ] || { echo "exit $status: $stderr"; false; }
}

# So does evidence: a reason that is not plain ASCII is read by jq, twice.
@test "evidence judges the state file after it has read its reason" {
  passes one lock-take "$F" one
  printf 'jq "del(.gates)" %s > new.json && mv new.json %s\n' "$SF" "$SF" > state.sh
  meddle jq -jn state.sh
  PATH="$PWD/shims:$PATH" as one evidence "$F" analyzer failed 'فشل التحليل'
  [ -e met ]
  [ "$status" -eq 1 ] && [ "$stderr" = "progress.sh: $SF is missing required key 'gates'" ] || { echo "exit $status: $stderr"; false; }
}

# The card's jq opens the lock itself, so the lock is looked at right before: a
# pipe that took its place would hold the command, and the card's guard, for ever.
@test "a lock that becomes a pipe while the card is made does not hold the command" {
  local pid tries=0
  passes one lock-take "$F" one
  mkfifo pipe 2> /dev/null || mkdir pipe
  printf 'rm %s && mv pipe %s\n' "$LOCK" "$LOCK" > pipe.sh
  meddle mktemp .delivery-kit/cards/pipeline.json.XXXXXX pipe.sh
  PATH="$PWD/shims:$PATH" CLAUDE_CODE_SESSION_ID=one bash "$PROG" phase-start "$F" B > /dev/null 2>&1 3>&- &
  pid=$!
  while kill -0 "$pid" 2> /dev/null && [ "$tries" -lt 200 ]; do sleep 0.1; tries=$((tries + 1)); done
  if [ "$tries" -ge 200 ]; then : > "$LOCK" & wait "$pid" || true; echo "the command waited at the pipe"; false; fi
  wait "$pid"
  [ -e met ]
  [ ! -f "$LOCK" ]
  [ "$(jq -r .current_phase "$SF")" = B ]
  [ ! -e .delivery-kit/cards/pipeline.json.lock ]
  [ "$(find .delivery-kit/cards -name 'pipeline.json.*' | grep -c .)" -eq 0 ]
}

# A jq that fails says nothing, whatever it printed first: each check then asks
# for itself.
@test "an answer from a jq that failed is no answer" {
  local real
  real="$(command -v jq)"
  passes one lock-take "$F" one
  mkdir -p shims
  printf '#!/usr/bin/env bash\ncase " $* " in *" --slurpfile lock "*) echo x >> "%s"; echo "ours valid"; exit 5 ;; esac\nexec "%s" "$@"\n' "$BATS_TEST_TMPDIR/asked" "$real" > shims/jq
  chmod +x shims/jq
  : > .gitignore  # no card, which reads the lock the same way
  PATH="$PWD/shims:$PATH" passes one phase-start "$F" B
  [ "$(grep -c x "$BATS_TEST_TMPDIR/asked")" -eq 1 ]
  PATH="$PWD/shims:$PATH" writes_nothing 'held by another session' two phase-start "$F" C
}

# look_once's list is a promise about the commands on it: the first thing that
# each starts is the check of the state file. So each is run, with a copy of the
# script that says when it comes to that check, and stops there. Words that a
# person writes are Arabic here: to read those, a command starts jq. This jq takes
# -b whatever the one below it does, as a refusal is asked about in between.
@test "each command that is looked at once asks for the state before it starts another program" {
  local c n=0 real
  passes one lock-take "$F" one
  starts one get "$F" feature
  real="$(command -v jq)"
  printf '#!/bin/sh\ncase " $* " in *" lock "*) echo look ;; *) echo jq ;; esac >> "$STARTS"\n[ "$1" != -b ] || shift\nexec "%s" "$@"\n' "$real" > shims/jq
  cp -R "$ROOT/pipeline/scripts" copy
  awk '{ print } $0 == "valid_state() {" { print "  echo asked >> \"$STARTS\"; exit 0"; n++ } END { exit n != 1 }' "$PROG" > copy/progress.sh
  PROG="$PWD/copy/progress.sh"
  for c in $(listed LOOK_ONCE); do
    n=$((n + 1))
    case "$c" in
      phase-start) set -- B --حتى ;;
      phase-done) set -- B ;;
      i-measure) set -- skip simplify small ;;
      question) set -- shown commit ;;
      snapshot) set -- مرحلة ;;
      piece-commit) set -- رسالة.txt ;;
      late-commit) set -- J رسالة.txt --record ;;
      remainder-commit) set -- رسالة.txt --kind other ;;
      show-message) set -- رسالة.txt --record ;;
      record-branch|drop-stale|commit-list) set -- فرع ;;
      guide) set -- فرع --parts ;;
      review-mode) set -- commits ;;
      ask-later) set -- B سؤال.txt ;;
      answer) set -- P1 جواب.txt ;;
      get) set -- .مفتاح ;;
      where) set -- --auto ;;
      spec-commit|pending|pending-check|metrics|board|piece-next) set -- ;;
      *) echo "$c is new on the list: say here how it is called"; false ;;
    esac
    starts one "$c" "$F" "$@"
    [[ " $STARTED" == *' look asked ' ]] || { echo "$c starts something else first, or never asks: $STARTED"; false; }
  done
  [ "$n" -ge 20 ] || { echo "only $n commands were run"; false; }
  # And no command that is not on the list trusts the answer.
  [ "$(cat "$ROOT"/pipeline/scripts/*.sh | grep -c '^ *valid_state ')" -eq "$n" ]
}

@test "phase-done DONE closes a finished run while another run holds the lock" {
  passes one lock-take "$F" one
  passes one phase-start "$F" DONE
  passes one lock-release "$F"
  # The repository is free, so the next run takes it before this one's last word.
  passes two init 002-next b main other
  passes two lock-take 002-next two
  cp "$LOCK" lock.before
  passes one phase-done "$F" DONE
  passes - phase-done "$F" DONE
  jq -e '.completed_phases | index("DONE")' "$SF" > /dev/null || { cat "$SF"; false; }
  cmp lock.before "$LOCK"
  # Nothing else of the finished run gets through.
  as one phase-start "$F" N
  [ "$status" -eq 1 ] || { echo "a finished run wrote past another run's lock"; false; }
}

@test "phase-done DONE with no lock is for a finished run alone" {
  passes - phase-start "$F" F
  writes_nothing "does not hold the repository lock" one phase-done "$F" DONE
}

@test "a finished run that is entered again holds its lock against another session" {
  passes one lock-take "$F" one
  passes one phase-start "$F" DONE
  passes one lock-release "$F"
  # --from N on it: the lock, then pre-flight, which can wait for the owner.
  passes one lock-take "$F" one
  passes one phase-start "$F" preflight
  as two lock-take "$F" two
  [ "$status" -eq 1 ] || { echo "the lock of a run at work was taken over: $stderr"; false; }
  [ "$(jq -r .session "$LOCK")" = one ]
}

# A lock is a file anyone can write, and lock-take's refusal ends in commands a
# person copies. So no value from the lock goes into one unless it is a run's
# name, and none puts a terminal escape on the screen.
@test "lock-take puts no text from the lock into a command unless it is a run's name" {
  local h esc n=0
  esc="$(printf '\033')"
  for h in 'x; touch PWNED #' 'x$(touch PWNED)' 'x`id`' "x' y" $'x\ntouch PWNED'; do
    mkdir -p ".delivery-kit/runs/$h" 2> /dev/null || continue
    cp "$SF" ".delivery-kit/runs/$h/progress.json"
    jq -n --arg h "$h" --arg s "s${esc}[31m" '{feature: $h, session: $s, taken_at: ("t" + $s)}' > "$LOCK"
    # Git Bash makes a folder with a line feed in its name, and jq there prints
    # a carriage return before it: no such run is found, so nothing is refused.
    [ "$(jq -r .feature "$LOCK")" = "$h" ] || continue
    cp "$LOCK" lock.before
    as one lock-take "$F" one
    [ "$status" -eq 1 ] || { echo "a live run's lock was taken over: $h"; false; }
    [[ "$stderr" != *"lock-release"* ]] || { echo "a command holds the lock's text: $stderr"; false; }
    [[ "$stderr" == *"names no valid run"*"rm '$LOCK'"* ]] || { echo "no way out is named: $stderr"; false; }
    [[ "$stderr" != *"$esc"* ]] || { echo "an escape reached the screen"; false; }
    cmp lock.before "$LOCK"
    n=$((n + 1))
  done
  # A line feed in a folder's name is not possible on every system.
  [ "$n" -ge 4 ] || { echo "only $n hostile names were tried"; false; }
  # A name in any language is a run's name, and its command is whole.
  h=001-ميزة
  passes two init "$h" b main other
  jq -n --arg h "$h" '{feature: $h, session: "two", taken_at: "t"}' > "$LOCK"
  as one lock-take "$F" one
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"feature: $h"*"progress.sh lock-release $h --other-session"* ]] || { echo "$stderr"; false; }
}

@test "a lock another run holds stops a session's writes to this run" {
  bash "$PROG" init 002-other b main web > /dev/null
  passes one lock-take 002-other one
  # The same session, but the lock is for the other run.
  writes_nothing "held by run '002-other'" one phase-start "$F" B
}

@test "a lock that names no holder is not this session's" {
  local v
  for v in 'not json' '' '[]' '{"feature":"001-demo"}' '{"feature":"001-demo","session":""}' '{"session":"one"}'; do
    printf '%s' "$v" > "$LOCK"
    writes_nothing "lock" one phase-start "$F" B || { echo "lock: $v"; false; }
  done
}

@test "with no session id, a command works on a free lock and on its own run's, and never beside another live run" {
  # A person at a terminal, a script, or CI: nothing says which session it is.
  passes - phase-start "$F" B
  passes two lock-take "$F" two
  passes - phase-start "$F" C
  bash "$PROG" lock-release "$F"
  bash "$PROG" init 002-other b main web > /dev/null
  passes two lock-take 002-other two
  writes_nothing "held by run '002-other'" - phase-start "$F" D
  # A finished run's lock holds nobody back.
  passes two phase-start 002-other DONE
  passes - phase-start "$F" D
}

@test "abandon, lock-release, guide and commit-list never act on a run another session holds" {
  passes two lock-take "$F" two
  local c
  for c in abandon lock-release guide commit-list; do
    writes_nothing "another session" one "$c" "$F"
  done
  # With the lock free, no session is working on the run.
  passes two lock-release "$F"
  passes one lock-release "$F"
  passes one abandon "$F"
}

@test "--other-session is the way out once the other session is gone" {
  passes two lock-take "$F" two
  as one lock-release "$F"
  [[ "$stderr" == *"lock-release $F --other-session"* ]] || { echo "the refusal names no way out: $stderr"; false; }
  passes one lock-release "$F" --other-session
  [ ! -e "$LOCK" ]
  passes one lock-take "$F" one
  passes one phase-start "$F" B
  passes two lock-release "$F" --other-session
  passes two lock-take "$F" two
  passes one abandon "$F" --other-session
  [ "$(jq -r '.abandoned.phase' "$SF")" = B ]
  [ ! -e "$LOCK" ]
  # It opens a run's own lock, never another run's.
  bash "$PROG" init 002-other b main web > /dev/null
  bash "$PROG" init 003-third b main web > /dev/null
  passes two lock-take 002-other two
  as one lock-release 003-third --other-session
  [ "$status" -eq 1 ]
  [ -e "$LOCK" ]
  as one lock-release 002-other --others
  [ "$status" -eq 1 ]
  [ -e "$LOCK" ]
}

@test "lock-take refuses an id that is not this session's, which would lock the session out" {
  writes_nothing "not this session's id" one lock-take "$F" two
  passes one lock-take "$F" one
}

@test "board says whether the lock is this session's, another's, or cannot be told" {
  passes two lock-take "$F" two
  passes two board "$F"; [ "$(jq -c '[.lock.this_run, .lock.this_session]' <<<"$output")" = '[true,true]' ]
  passes one board "$F"; [ "$(jq -c '[.lock.this_run, .lock.this_session]' <<<"$output")" = '[true,false]' ]
  passes - board "$F";   [ "$(jq -c '[.lock.this_run, .lock.this_session]' <<<"$output")" = '[true,null]' ]
  printf 'not json' > "$LOCK"
  passes one board "$F"; [ "$(jq -c '[.lock.readable, .lock.this_session]' <<<"$output")" = '[false,false]' ]
}

@test "a refusal prints no control character a lock file holds" {
  printf '{"feature":"001-demo","session":"a\\u001b[31mb","taken_at":"c\\u001b[31md"}' > "$LOCK"
  as one phase-start "$F" B
  [ "$status" -eq 1 ]
  [[ "$stderr" != *$'\x1b'* ]] || { echo "an escape reached the terminal"; false; }
}

# while_waiting <command...> — run the command as session one while another
# writer holds the guard <lock>.lock or <state file>.lock, let session two take
# the repository lock meanwhile, then free the guard.
while_waiting() {
  local guard="$1" pid rc=0; shift
  mkdir "$guard"
  CLAUDE_CODE_SESSION_ID=one bash "$PROG" "$@" > /dev/null 2> err.txt 3>&- &
  pid=$!
  sleep 1
  jq -n --arg f "$F" '{feature: $f, session: "two", taken_at: "2026-12-25T10:00:00Z"}' > "$LOCK"
  rmdir "$guard"
  wait "$pid" || rc=$?
  [ "$rc" -eq 1 ] || { echo "$*: exit $rc: $(cat err.txt)"; return 1; }
  grep -q 'another session' err.txt || { echo "$*: $(cat err.txt)"; return 1; }
  [ "$(jq -r .session "$LOCK")" = two ] || { echo "$*: the other session lost its lock"; return 1; }
}

@test "a session that takes the lock while abandon or lock-release waits keeps its lock and its run" {
  passes one lock-take "$F" one
  while_waiting "$LOCK.lock" lock-release "$F"
  rm -f "$LOCK"
  while_waiting "$SF.lock" abandon "$F"
  [ "$(jq 'has("abandoned")' "$SF")" = false ] || { echo "the run was abandoned under its session"; false; }
}

@test "a run another session holds is not abandoned through another spelling of its name" {
  # Windows and macOS read 001-DEMO as 001-demo: one file, two names. A hard
  # link is the same thing on a file system that tells the two apart.
  passes two lock-take "$F" two
  if [ ! -e .delivery-kit/runs/001-DEMO/progress.json ]; then
    mkdir .delivery-kit/runs/001-DEMO
    ln "$SF" .delivery-kit/runs/001-DEMO/progress.json
  fi
  writes_nothing "another session" one abandon 001-DEMO
}

@test "a refused lock-take names the way to end the hold of a session that is gone" {
  passes two lock-take "$F" two
  as one lock-take "$F" one
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"progress.sh lock-release $F --other-session"* ]] || { echo "$stderr"; false; }
}

@test "question stops nothing where the session may not write: it says so, writes nothing and exits 0" {
  local before
  quietly_refused() {
    before="$(everything)"
    as one question "$F" "$@"
    [ "$status" -eq 0 ] || { echo "question $* stopped the run: exit $status, $stderr"; return 1; }
    [[ "$stderr" == *"no question time is recorded"* ]] || { echo "question $*: $stderr"; return 1; }
    [ "$before" = "$(everything)" ] || { echo "question $* wrote"; return 1; }
  }
  quietly_refused shown resume
  passes two lock-take "$F" two
  quietly_refused shown resume
  quietly_refused answered
  passes two abandon "$F"
  quietly_refused shown resume
  printf 'not json' > "$SF"
  quietly_refused shown resume
  as one question
  [ "$status" -eq 0 ] || { echo "question with no run named stopped: $status"; false; }
}

@test "a thing at the lock's path that is no file is named, with the way out" {
  mkdir "$LOCK"
  writes_nothing "is not a file" one phase-start "$F" B
  # With no session id nothing asks for the lock, as before.
  passes - phase-start "$F" B
}

@test "suite-base on an abandoned run says the run was abandoned, not that a lock is missing" {
  passes one abandon "$F"
  as one suite-base "$F" start
  [[ "$output$stderr" == *abandoned* ]] || { echo "$status $output $stderr"; false; }
}
