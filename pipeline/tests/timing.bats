#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

# Suite for the run's clocks: the `timing` key of the state file, which init,
# phase-start, phase-done and question write, and the `timing` key metrics
# derives from it. Every attempt of a phase is kept, a wait for the owner is
# told apart from work, and what was not measured is named, never counted as 0.

load ../../tests/helper

setup() {
  PROG="${PROGRESS_SH_UNDER_TEST:-$ROOT/pipeline/scripts/progress.sh}"
  WORK="$BATS_TEST_TMPDIR/work"
  mkdir -p "$WORK"
  cd "$WORK" || return 1
  F=001-demo
  RD=".delivery-kit/runs/$F"
  SF="$RD/progress.json"
  MF="$RD/pipeline-run.json"
  # A clock the test sets: progress.sh reads its stamps from `date -u +<format>`.
  CLOCK="$BATS_TEST_TMPDIR/clock"
  STUBS="$BATS_TEST_TMPDIR/stubs"
  mkdir -p "$STUBS"
  local real
  real="$(command -v date)"
  cat > "$STUBS/date" <<STUB
#!/usr/bin/env bash
if [ "\${1:-}" = -u ] && [ -f "$CLOCK" ]; then cat "$CLOCK"; exit 0; fi
exec "$real" "\$@"
STUB
  chmod +x "$STUBS/date"
  export PATH="$STUBS:$PATH"
  at 10:00:00
  start_ready begun_fresh
}

# at <hh:mm:ss> — the time every stamp reads from now on.
at() { printf '2026-12-25T%sZ\n' "$1" > "$CLOCK"; }

p() { bash "$PROG" "$@" > /dev/null || { echo "refused: $*"; return 1; }; }

# begun [<init's last arguments>] — a run whose state file is made at 10:00:00: a
# copy of the one that was built for this file, or one of its own with arguments.
# begun_fresh — always one of its own, for a run with another name.
begun() {
  if [ $# -eq 0 ]; then start_copy; else begun_fresh "$@"; fi
}

begun_fresh() {
  p init "$F" "$F" main other "$@"
  p state-set "$F" test_baseline '"12 ok, 0 not ok"'
  p state-set "$F" gates G '{"answer":"handoff"}'
}

# is <file> <jq filter> <expected, compact JSON>
is() {
  local got
  got="$(jq -c "$2" "$1" | tr -d '\r')"
  [ "$got" = "$3" ] || { echo "$2 is $got, expected $3"; return 1; }
}

metrics() { p metrics "$F"; }

# --- the run's start ----------------------------------------------------------

@test "init starts the run's clock, at pre-flight's stamp when it is given one" {
  begun
  is "$SF" '.timing' '{"version":1,"started":"2026-12-25T10:00:00Z","startedFrom":"init","ended":null,"attempts":[],"waits":[]}'
  F=002-early SF=.delivery-kit/runs/002-early/progress.json
  begun --started 2026-12-25T09:48:30Z
  is "$SF" '[.timing.started, .timing.startedFrom]' '["2026-12-25T09:48:30Z","preflight"]'
}

@test "a second init keeps the first start" {
  begun --started 2026-12-25T09:48:30Z
  at 11:00:00
  p init "$F" "$F" main other --started 2026-12-25T10:59:00Z
  is "$SF" '.timing.started' '"2026-12-25T09:48:30Z"'
}

@test "a start that is no stamp, or is later than now, is said and not used, and init goes on" {
  local v n=0
  for v in yesterday '' 2026-12-25 2026-12-25T10:00:01Z '2026-12-25T09:00:00Z ' 1766656800; do
    n=$((n + 1)); F="00$n-demo"
    run --separate-stderr bash "$PROG" init "$F" "$F" main other --started "$v"
    [ "$status" -eq 0 ] || { echo "init stopped on '$v': $stderr"; false; }
    [ "$output" = ".delivery-kit/runs/$F/progress.json" ] || { echo "stdout: $output"; false; }
    [[ "$stderr" == *"--started"* ]] || { echo "nothing said about '$v': $stderr"; false; }
    is ".delivery-kit/runs/$F/progress.json" '[.timing.started, .timing.startedFrom]' '["2026-12-25T10:00:00Z","init"]'
  done
}

# --- attempts -----------------------------------------------------------------

@test "every attempt of a phase is kept, the interrupted ones too" {
  begun
  at 10:01:00; p phase-start "$F" H
  # The session ends here. The next one resumes.
  at 12:00:00; p phase-start "$F" preflight
  at 12:02:00; p phase-done "$F" preflight
  at 12:02:10; p phase-start "$F" H
  at 12:32:10; p phase-done "$F" H
  is "$SF" '[.timing.attempts[] | [.id, .phase, .outcome, .started[11:19], (.ended // "-")[11:19]]]' \
    '[[1,"H","interrupted","10:01:00",""],[2,"preflight","done","12:00:00","12:02:00"],[3,"H","done","12:02:10","12:32:10"]]'
  # The key every release before this one reads is written as it always was.
  is "$SF" '.timestamps.H' '{"started":"2026-12-25T12:02:10Z","done":"2026-12-25T12:32:10Z"}'
}

@test "a second phase-done moves no end, and one with no start records no attempt" {
  begun
  p phase-start "$F" C
  at 10:05:00; p phase-done "$F" C
  at 18:00:00; p phase-done "$F" C
  is "$SF" '.timing.attempts[0].ended' '"2026-12-25T10:05:00Z"'
  p phase-done "$F" D
  is "$SF" '.timing.attempts | length' 1
}

@test "phase-start DONE ends the clock once, records no attempt, and writes the run file" {
  begun
  p phase-start "$F" O
  at 10:30:00; p phase-done "$F" O
  at 10:31:00; p phase-start "$F" DONE
  at 11:31:00; p phase-start "$F" DONE
  is "$SF" '[.timing.ended, (.timing.attempts | length)]' '["2026-12-25T10:31:00Z",1]'
  # Nobody ran metrics: the numbers of a finished run never depend on that.
  is "$MF" '[.current_phase, .timing.elapsedSeconds]' '["DONE",1860]'
}

@test "a run a release before this one began gets a clock with no start, and says so" {
  begun
  p phase-start "$F" C
  jq 'del(.timing)' "$SF" > t.json && mv t.json "$SF"
  # phase-done has no attempt to end, and makes up none.
  p phase-done "$F" C
  is "$SF" 'has("timing")' false
  p phase-start "$F" D
  is "$SF" '[.timing.started, .timing.startedFrom, (.timing.attempts | length)]' '[null,"unknown",1]'
  at 10:04:00; p phase-done "$F" D
  metrics
  is "$MF" '[.timing.coverage, .timing.elapsedSeconds, .timing.phases.D.seconds]' '["partial",null,240]'
  is "$MF" '[.timing.gaps[] | select(test("start of the run|phase C"))] | length' 2
}

@test "a timing key that does not read stops no phase" {
  begun
  local v
  for v in '"x"' '[]' '{}' '{"attempts":[{}],"waits":[]}' '{"attempts":[],"waits":[{"phase":[]}]}' '{"attempts":[1],"waits":[]}' '{"attempts":[],"waits":"x"}' null; do
    jq --argjson v "$v" '.timing = $v' "$SF" > t.json && mv t.json "$SF"
    p phase-done "$F" C || { echo "timing $v"; false; }
    metrics || { echo "timing $v"; false; }
    is "$MF" '.timing.status' '"missing"'
    p phase-start "$F" C || { echo "timing $v"; false; }
    is "$SF" '[.timing.startedFrom, (.timing.attempts | length)]' '["unknown",1]'
  done
}

# --- questions ----------------------------------------------------------------

@test "question records when it was shown and when it was answered, in the attempt that asked" {
  begun
  p phase-start "$F" K
  at 10:02:00; p question "$F" shown commit
  is "$SF" '.timing.waits' '[{"id":1,"attempt":1,"phase":"K","kind":"commit","shown":"2026-12-25T10:02:00Z","answered":null,"outcome":"open"}]'
  at 10:52:00; p question "$F" answered
  is "$SF" '.timing.waits[0] | [.answered, .outcome]' '["2026-12-25T10:52:00Z","answered"]'
}

@test "a question used wrongly is said, changes nothing and stops nothing" {
  begun
  p phase-start "$F" K
  local before
  wrong() {
    before="$(cksum < "$SF")"
    run --separate-stderr bash "$PROG" question "$F" "$@"
    [ "$status" -eq 0 ] || { echo "question $* stopped the run: $stderr"; return 1; }
    [ -n "$stderr" ] || { echo "question $* said nothing"; return 1; }
    [ -z "$output" ] || { echo "question $* printed: $output"; return 1; }
    [ "$(cksum < "$SF")" = "$before" ] || { echo "question $* wrote the state file"; return 1; }
  }
  wrong answered
  wrong
  wrong shown
  wrong shown 'two words'
  wrong shown $'x\ny'
  wrong shown "$(printf 'x%.0s' {1..41})"
  wrong asked commit
  wrong answered extra
  p question "$F" shown commit
  at 10:05:00
}

@test "a second question while one is open: the first was answered and nobody said so, so its wait is unknown" {
  begun
  p phase-start "$F" K
  at 10:02:00; p question "$F" shown commit
  at 10:12:00
  run --separate-stderr bash "$PROG" question "$F" shown push
  [ "$status" -eq 0 ] && [[ "$stderr" == *"no answer time"* ]] || { echo "$status $stderr"; false; }
  at 10:22:00; p question "$F" answered
  at 10:23:00; p phase-done "$F" K
  is "$SF" '[.timing.waits[] | [.kind, .shown[11:19], (.answered // "-")[11:19], .outcome]]' \
    '[["commit","10:02:00","","interrupted"],["push","10:12:00","10:22:00","answered"]]'
  metrics
  is "$MF" '.timing | [.ownerWaitSeconds, .coverage]' '[null,"partial"]'
}

@test "time worked never goes below 0: a wait counts against the attempt it was in" {
  begun
  p phase-start "$F" H
  p question "$F" shown pause
  at 10:05:00; p question "$F" answered
  # The session ends. The next attempt takes a minute.
  at 10:06:00; p phase-start "$F" H
  at 10:07:00; p phase-done "$F" H
  metrics
  is "$MF" '.timing.phases.H' '{"attempts":2,"interrupted":1,"seconds":60,"ownerWaitSeconds":300,"workSeconds":60}'
  is "$MF" '.timing.workSeconds' 60
}

@test "metrics: an open question has no length yet, DONE has no attempt to miss, and phases longer than the run are named" {
  begun
  p phase-start "$F" K
  p question "$F" shown commit
  metrics
  is "$MF" '.timing | [.ownerWaitSeconds, .coverage]' '[null,"whole"]'
  at 10:02:00; p question "$F" answered
  p phase-done "$F" K
  # The clock is set back: the run ends a minute after it began.
  at 10:01:00; p phase-start "$F" DONE
  p phase-done "$F" DONE
  metrics
  is "$MF" '.timing.betweenPhasesSeconds' null
  is "$MF" '[.timing.gaps[] | select(test("phase DONE"))] | length' 0
  is "$MF" '[.timing.gaps[] | select(test("phases are longer than the run"))] | length' 1
}

@test "metrics: a wait longer than the attempt it was in is named, not left out in silence" {
  begun
  p phase-start "$F" K
  at 10:01:00; p question "$F" shown commit
  at 10:03:00; p question "$F" answered
  # The clock is set back, then the phase ends.
  at 10:01:00; p phase-done "$F" K
  p phase-start "$F" L
  at 10:02:00; p phase-done "$F" L
  at 10:05:00; p phase-start "$F" DONE
  is "$MF" '.timing | [.phases.K.workSeconds, .workSeconds, .coverage]' '[null,60,"partial"]'
  is "$MF" '[.timing.gaps[] | select(test("attempt 1, phase K"))] | length' 1
}

@test "phase-done of one phase leaves a question another phase has open" {
  begun
  p phase-start "$F" K
  p question "$F" shown commit
  p phase-done "$F" G
  is "$SF" '.timing.waits[0].outcome' '"open"'
}

@test "phase-done closes a question left open, with no answer time" {
  begun
  p phase-start "$F" K
  p question "$F" shown commit
  at 10:05:00; p phase-done "$F" K
  is "$SF" '.timing.waits[0] | [.answered, .outcome]' '[null,"interrupted"]'
}

@test "days between two sessions are told apart from the time in the phases" {
  begun
  at 10:01:00; p phase-start "$F" C
  at 10:03:00; p phase-done "$F" C
  # --until C: the run is closed, and resumed four hours later.
  at 14:03:00; p phase-start "$F" preflight
  at 14:04:00; p phase-done "$F" preflight
  p phase-start "$F" D
  at 14:05:00; p phase-done "$F" D
  p phase-start "$F" DONE
  is "$MF" '.timing | [.elapsedSeconds, .beforeFirstPhaseSeconds, .betweenPhasesSeconds, .coverage]' '[14700,60,14400,"whole"]'
}

@test "a finished run that is entered again is running until its next DONE" {
  begun
  p phase-start "$F" O
  at 10:05:00; p phase-done "$F" O
  p phase-start "$F" DONE
  at 11:00:00; p phase-start "$F" N
  is "$SF" '.timing.ended' null
  at 11:01:00; p phase-done "$F" N
  p phase-start "$F" DONE
  is "$MF" '.timing | [.elapsedSeconds, .betweenPhasesSeconds]' '[3660,3300]'
}

@test "a question the session never saw answered is closed by the next phase-start, with no answer time" {
  begun
  p phase-start "$F" K
  p question "$F" shown commit
  at 20:00:00; p phase-start "$F" preflight
  is "$SF" '.timing.waits[0] | [.answered, .outcome]' '[null,"interrupted"]'
  p phase-start "$F" K
  p question "$F" shown commit
  at 20:01:00; p question "$F" answered
  is "$SF" '[.timing.waits[] | [.id, .attempt, .outcome]]' '[[1,1,"interrupted"],[2,3,"answered"]]'
}

@test "phase-done names a gate the owner answered with no question recorded, and passes" {
  begun
  # quiet/said <phase> <gates value>
  gate() {
    p phase-start "$F" "$2"
    p state-set "$F" gates "$2" "$3"
    [ -z "${4:-}" ] || { p question "$F" shown x; p question "$F" answered; }
    run --separate-stderr bash "$PROG" phase-done "$F" "$2"
    [ "$status" -eq 0 ] || { echo "phase-done $2 stopped: $stderr"; return 1; }
    case "$1" in
      said)  [[ "$stderr" == *"no question was recorded"* ]] || { echo "$2 $3: nothing said"; return 1; } ;;
      quiet) [ -z "$stderr" ] || { echo "$2 $3: said $stderr"; return 1; } ;;
    esac
  }
  # G's two first, while no review mode is recorded: a later write keeps it.
  gate quiet G '{"answer":"handoff"}'
  gate quiet G '"claude"'
  gate said  G '{"answer":"claude","reviewMode":"commits"}'
  gate said  K '{"answer":"yes"}'
  gate said  L '{"answer":"yes"}'
  # Nobody was asked here.
  gate quiet K '{"answer":"auto"}'
  gate quiet L '{"answer":"auto"}'
  gate quiet L '{"answer":"yes","joint":true}'
  gate quiet O '{"answer":"no release command"}'
  # Asked and measured.
  gate quiet K '{"answer":"yes"}' asked
  # A later attempt whose answer stands from the first asks nothing.
  gate quiet K '{"answer":"yes"}'
}

@test "G's questions asked at F.5 are waits of F.5, and G is not called unasked" {
  begun --started 2026-12-25T10:00:00Z
  p phase-start "$F" F.5
  at 10:01:00; p question "$F" shown implementer
  at 10:04:00; p question "$F" answered
  p state-set "$F" gates G '{"answer":"claude"}'
  # Between the two questions the run is parked at F.5, and names no gate of G.
  run bash "$PROG" board "$F"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(jq -c '[.current_phase, .gate]' <<<"$output" | tr -d '\r')" = '["F.5",null]' ] || { echo "$output"; false; }
  p question "$F" shown review
  at 10:05:00; p question "$F" answered
  p state-set "$F" gates G '{"answer":"claude","reviewMode":"commits"}'
  at 10:09:00; p phase-done "$F" F.5
  p phase-start "$F" G
  run --separate-stderr bash "$PROG" phase-done "$F" G
  [ "$status" -eq 0 ]
  [ -z "$stderr" ] || { echo "phase-done G said: $stderr"; false; }
  p phase-start "$F" DONE
  is "$MF" '.timing | [.phases["F.5"].ownerWaitSeconds, .phases["F.5"].workSeconds, .phases.G.ownerWaitSeconds, .ownerWaitSeconds]' '[240,300,0,240]'
  is "$MF" '[.timing.gaps[] | select(test("no question was recorded"))]' '[]'
  # Another question of F.5 is none of G's.
  p phase-start "$F" F.5
  jq '.timing.waits |= map(.kind = "review-later")' "$SF" > "$BATS_TEST_TMPDIR/t.json"
  cp "$BATS_TEST_TMPDIR/t.json" "$SF"
  p phase-start "$F" G
  run --separate-stderr bash "$PROG" phase-done "$F" G
  [[ "$stderr" == *"no question was recorded"* ]] || { echo "phase-done G said: $stderr"; false; }
  # Who builds, asked alone, is G's too.
  jq '.timing.waits |= map(.kind = "builder")' "$SF" > "$BATS_TEST_TMPDIR/t.json"
  cp "$BATS_TEST_TMPDIR/t.json" "$SF"
  p phase-start "$F" G
  run --separate-stderr bash "$PROG" phase-done "$F" G
  [ -z "$stderr" ] || { echo "phase-done G said: $stderr"; false; }
  # What was asked at F.5 answers for no other gate.
  jq '.timing.waits |= map(.kind = "implementer")' "$SF" > "$BATS_TEST_TMPDIR/t.json"
  cp "$BATS_TEST_TMPDIR/t.json" "$SF"
  p phase-start "$F" K
  p state-set "$F" gates K '{"answer":"yes"}'
  run --separate-stderr bash "$PROG" phase-done "$F" K
  [[ "$stderr" == *"no question was recorded"* ]] || { echo "phase-done K said: $stderr"; false; }
}

# --- what metrics derives -----------------------------------------------------

@test "metrics adds the attempts up, takes the owner's time out, and names what is missing" {
  begun --started 2026-12-25T09:50:00Z
  p state-set "$F" gates K '{"answer":"yes"}'
  at 10:01:00; p phase-start "$F" K
  at 10:03:00; p question "$F" shown commit
  at 10:43:00; p question "$F" answered
  at 10:44:00; p phase-done "$F" K
  at 10:45:00; p phase-start "$F" K
  at 10:46:00; p phase-done "$F" K
  at 10:50:00; p phase-start "$F" DONE
  is "$MF" '.timing | [.status, .elapsedSeconds, .beforeFirstPhaseSeconds, .ownerWaitSeconds, .elapsedWithoutWaitsSeconds]' '["recorded",3600,660,2400,1200]'
  is "$MF" '.timing.phases' '{"K":{"attempts":2,"interrupted":0,"seconds":2640,"ownerWaitSeconds":2400,"workSeconds":240}}'
  is "$MF" '[.timing.workSeconds, ([.timing.attempts[].workSeconds])]' '[240,[180,60]]'
  is "$MF" '[.timing.attempts[].seconds]' '[2580,60]'
  is "$MF" '[.timing.coverage, .timing.gaps]' '["whole",[]]'
}

@test "metrics: an attempt or a question with no end has null seconds and makes the coverage partial" {
  begun
  p phase-start "$F" K
  p question "$F" shown commit
  at 12:00:00; p phase-start "$F" preflight
  at 12:01:00; p phase-done "$F" preflight
  metrics
  is "$MF" '.timing | [.elapsedSeconds, .elapsedWithoutWaitsSeconds, .ownerWaitSeconds, .coverage]' '[null,null,null,"partial"]'
  is "$MF" '.timing.phases.K' '{"attempts":1,"interrupted":1,"seconds":null,"ownerWaitSeconds":null,"workSeconds":null}'
  is "$MF" '[.timing.attempts[0].seconds, .timing.waits[0].seconds]' '[null,null]'
  is "$MF" '[.timing.gaps[] | select(test("interrupted")) | select(test("phase K"))] | length' 1
  is "$MF" '[.timing.gaps[] | select(test("question 1"))] | length' 1
}

@test "metrics: a clock that moved back reads null and is named, never a number below 0" {
  begun
  at 10:10:00; p phase-start "$F" H
  at 10:20:00; p question "$F" shown pause
  at 10:00:00; p question "$F" answered
  at 09:00:00; p phase-done "$F" H
  metrics
  is "$MF" '[.timing.attempts[0].seconds, .timing.waits[0].seconds, .timing.phases.H.seconds]' '[null,null,null]'
  is "$MF" '.timing | [.coverage, (.gaps | length)]' '["partial",2]'
}

@test "metrics: a phase still running is no gap, and the file is the same when it is written twice" {
  begun
  p phase-start "$F" C
  metrics; cp "$MF" first.json
  at 10:30:00
  metrics
  cmp first.json "$MF"
  is "$MF" '[.timing.coverage, .timing.phases.C.seconds]' '["whole",null]'
}

@test "metrics: a wait nobody measured makes the owner's time unknown, never 0" {
  begun
  p state-set "$F" gates K '{"answer":"yes"}'
  p phase-start "$F" C
  at 10:01:00; p phase-done "$F" C
  p phase-start "$F" K
  at 10:31:00; p phase-done "$F" K
  at 10:40:00; p phase-start "$F" DONE
  is "$MF" '.timing | [.elapsedSeconds, .ownerWaitSeconds, .elapsedWithoutWaitsSeconds, .coverage]' '[2400,null,null,"partial"]'
  # A phase where nothing was asked has no wait, and that is known.
  is "$MF" '[.timing.phases.K.ownerWaitSeconds, .timing.phases.C.ownerWaitSeconds]' '[null,0]'
  is "$MF" '[.timing.gaps[] | select(test("phase K holds the answer of the owner"))] | length' 1
}

@test "metrics: a total no clock can hold is null and named: a run that ends before it starts, waits longer than the run" {
  begun
  p phase-start "$F" K
  p question "$F" shown commit
  at 10:03:00; p question "$F" answered
  # The machine's clock is set back two minutes.
  at 10:01:00; p phase-start "$F" DONE
  is "$MF" '.timing | [.elapsedSeconds, .ownerWaitSeconds, .elapsedWithoutWaitsSeconds, .coverage]' '[60,180,null,"partial"]'
  is "$MF" '[.timing.gaps[] | select(test("clock moved"))] | length' 1
  F=002-back RD=.delivery-kit/runs/002-back
  SF="$RD/progress.json" MF="$RD/pipeline-run.json"
  at 10:00:00; begun_fresh
  p phase-start "$F" C
  p phase-done "$F" C
  at 09:00:00; p phase-start "$F" DONE
  is "$MF" '.timing | [.elapsedSeconds, .coverage]' '[null,"partial"]'
  is "$MF" '[.timing.gaps[] | select(test("clock moved"))] | length' 1
}
