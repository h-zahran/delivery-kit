#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

# Suite for pipeline/scripts/progress.sh — state and lock mechanics.
# Every test runs in its own scratch repository under $BATS_TEST_TMPDIR so
# no test can see another's state, and nothing touches this repository's
# own working tree.

load ../../tests/helper

setup() {
  PROG="$ROOT/pipeline/scripts/progress.sh"
  WORK="$BATS_TEST_TMPDIR/work"
  mkdir -p "$WORK"
  cd "$WORK"
  start_ready begun_fresh
}

# begun — the run that most tests here begin with: a copy of the one that
# begun_fresh built for this file. A test about init runs init itself.
begun() { start_copy; }
begun_fresh() { bash "$PROG" init 001-demo b main web > /dev/null; }

@test "the project that each test copies is the one a fresh build gives" {
  start_same begun begun_fresh
}

@test "init creates a state file that validates and prints its path" {
  run bash "$PROG" init 001-demo feature-branch main web
  [ "$status" -eq 0 ]
  [ "$output" = ".delivery-kit/runs/001-demo/progress.json" ]
  run bash "$PROG" validate 001-demo
  [ "$status" -eq 0 ]
  [ "$(jq -r '.feature' .delivery-kit/runs/001-demo/progress.json)" = "001-demo" ]
  [ "$(jq -r '.current_phase' .delivery-kit/runs/001-demo/progress.json)" = "preflight" ]
}

@test "init is idempotent: an existing state file is never clobbered" {
  bash "$PROG" init 001-demo b main web
  bash "$PROG" phase-start 001-demo B
  run bash "$PROG" init 001-demo b main web
  [ "$status" -eq 0 ]
  # The phase recorded between the two inits survives the second one.
  [ "$(jq -r '.current_phase' .delivery-kit/runs/001-demo/progress.json)" = "B" ]
}

@test "validate reds loudly on malformed JSON, naming the file" {
  mkdir -p .delivery-kit/runs/001-demo
  printf 'not json' > .delivery-kit/runs/001-demo/progress.json
  run bash "$PROG" validate 001-demo
  [ "$status" -ne 0 ]
  [[ "$output" == *"progress.json"* ]]
  [[ "$output" == *"not valid JSON"* ]]
}

@test "validate reds on a missing required key, naming the key" {
  begun
  jq 'del(.current_phase)' .delivery-kit/runs/001-demo/progress.json > t.json
  mv t.json .delivery-kit/runs/001-demo/progress.json
  run bash "$PROG" validate 001-demo
  [ "$status" -ne 0 ]
  [[ "$output" == *"missing required key 'current_phase'"* ]]
}

@test "phase-start records the phase and a start timestamp at phase START" {
  begun
  bash "$PROG" phase-start 001-demo B
  [ "$(jq -r '.current_phase' .delivery-kit/runs/001-demo/progress.json)" = "B" ]
  [ -n "$(jq -r '.timestamps.B.started // empty' .delivery-kit/runs/001-demo/progress.json)" ]
}

@test "phase-start rejects an unknown phase by name" {
  begun
  run bash "$PROG" phase-start 001-demo X
  [ "$status" -ne 0 ]
  [[ "$output" == *"unknown phase 'X'"* ]]
}

@test "phase-done is idempotent: one completion, however many calls" {
  begun
  bash "$PROG" phase-done 001-demo B
  bash "$PROG" phase-done 001-demo B
  [ "$(jq -r '[.completed_phases[] | select(. == "B")] | length' .delivery-kit/runs/001-demo/progress.json)" = "1" ]
}

@test "from-validate accepts the current phase and a completed one" {
  begun
  bash "$PROG" phase-done 001-demo A
  bash "$PROG" phase-start 001-demo B
  run bash "$PROG" from-validate 001-demo B
  [ "$status" -eq 0 ]
  run bash "$PROG" from-validate 001-demo A
  [ "$status" -eq 0 ]
}

@test "from-validate refuses a phase whose artefact does not exist, naming it" {
  begun
  run bash "$PROG" from-validate 001-demo D
  [ "$status" -ne 0 ]
  [[ "$output" == *"'spec' artefact"* ]]
  # Record an artefact that exists and the same phase becomes legal.
  printf 'spec' > spec.md
  jq '.artifacts.spec = "spec.md"' .delivery-kit/runs/001-demo/progress.json > t.json
  mv t.json .delivery-kit/runs/001-demo/progress.json
  run bash "$PROG" from-validate 001-demo D
  [ "$status" -eq 0 ]
}

@test "lock-take refuses a live lock, naming the holder and the removal command" {
  begun
  bash "$PROG" lock-take 001-demo session-one
  bash "$PROG" init 002-other b main web
  run bash "$PROG" lock-take 002-other session-two
  [ "$status" -ne 0 ]
  [[ "$output" == *"001-demo"* ]]
  [[ "$output" == *"rm '"* ]]
}

@test "lock-take by the run and session that hold the lock succeeds quietly and leaves it as it is" {
  # A resume takes the lock at pre-flight and again in phase B. Mutation: drop
  # the holder check, and the second take stops on the run's own lock.
  begun
  bash "$PROG" lock-take 001-demo session-one
  cp .delivery-kit/lock lock.before
  run --separate-stderr bash "$PROG" lock-take 001-demo session-one
  [ "$status" -eq 0 ] || { echo "status $status: $stderr"; false; }
  [ -z "$output" ] && [ -z "$stderr" ] || { echo "stdout: $output stderr: $stderr"; false; }
  cmp lock.before .delivery-kit/lock
  # The same run under another session, and another run under the same
  # session, are still refused.
  run bash "$PROG" lock-take 001-demo session-two
  [ "$status" -ne 0 ]
  [[ "$output" == *"locked by a live run"* ]] && [[ "$output" == *"rm '"* ]]
  bash "$PROG" init 002-other b main web
  run bash "$PROG" lock-take 002-other session-one
  [ "$status" -ne 0 ]
  [[ "$output" == *"locked by a live run"* ]]
  cmp lock.before .delivery-kit/lock
}

@test "lock-take takes over a stale lock whose holder has no state file" {
  mkdir -p .delivery-kit
  jq -n '{feature: "ghost", session: "dead", taken_at: "2026-01-01T00:00:00Z"}' > .delivery-kit/lock
  bash "$PROG" init 001-demo b main web
  run bash "$PROG" lock-take 001-demo session-one
  [ "$status" -eq 0 ]
  [[ "$output" == *"stale"* ]]
  [ "$(jq -r '.feature' .delivery-kit/lock)" = "001-demo" ]
}

@test "a DONE state file makes its lock stale; release is idempotent and refuses strangers" {
  begun
  bash "$PROG" lock-take 001-demo session-one
  bash "$PROG" phase-start 001-demo DONE
  bash "$PROG" init 002-other b main web
  run bash "$PROG" lock-take 002-other session-two
  [ "$status" -eq 0 ]
  run bash "$PROG" lock-release 001-demo
  [ "$status" -ne 0 ]
  [[ "$output" == *"held by '002-other'"* ]]
  bash "$PROG" lock-release 002-other
  run bash "$PROG" lock-release 002-other
  [ "$status" -eq 0 ]
}

@test "a feature name that could escape the runs directory is refused by name" {
  run bash "$PROG" init '../escape' b main web
  [ "$status" -ne 0 ]
  [[ "$output" == *"letters of any language, digits, dot, dash, underscore"* ]]
}

# "." and ".." pass the character rule and name directories that already
# exist: `init ..` wrote .delivery-kit/progress.json and `init .` wrote
# runs/progress.json before this refusal (measured). Every all-dots name is
# refused by name, and nothing is written anywhere.
@test "a feature name made only of dots is refused by name and writes nothing" {
  local name
  for name in . .. ...; do
    run bash "$PROG" init "$name" b main web
    [ "$status" -ne 0 ] || { echo "init '$name' was accepted"; false; }
    [[ "$output" == *"feature name '$name' is only dots"* ]] || { echo "init '$name': $output"; false; }
  done
  [ ! -e .delivery-kit ] || { echo "a refused name still wrote: $(find .delivery-kit)"; false; }
  # A dotted name that holds something else is still a name.
  run bash "$PROG" init 1.2 b main web
  [ "$status" -eq 0 ]
  [ -f .delivery-kit/runs/1.2/progress.json ]
}

# phase_known used to be a substring match over the list, so a run of
# adjacent names passed: "C C.5" and "A B" were measured to be accepted by
# phase-start and by validate. Both shapes are refused now, everywhere.
@test "a run of adjacent phase names is refused by phase-start and by validate" {
  local sf=.delivery-kit/runs/001-demo/progress.json p
  begun
  for p in 'C C.5' 'A B' ' A' 'A '; do
    run bash "$PROG" phase-start 001-demo "$p"
    [ "$status" -ne 0 ] || { echo "phase-start accepted '$p'"; false; }
    [[ "$output" == *"unknown phase '$p'"* ]] || { echo "phase-start '$p': $output"; false; }
  done
  [ "$(jq -r .current_phase "$sf" | tr -d '\r')" = preflight ]
  for p in 'C C.5' 'A B'; do
    jq --arg p "$p" '.current_phase = $p' "$sf" > t.json
    mv t.json "$sf"
    run bash "$PROG" validate 001-demo
    [ "$status" -ne 0 ] || { echo "validate accepted current_phase '$p'"; false; }
    [[ "$output" == *"current_phase '$p' is not a phase this pipeline knows"* ]] || { echo "validate '$p': $output"; false; }
  done
}

# Every real phase name is still accepted. The list is read from the
# script's own refusal, which prints it, never typed here: a list written
# into the test goes stale the day a phase is added. from-validate checks
# the name before it looks for a state file, so for a run that does not
# exist an accepted name gets "no state file" and a refused one "unknown
# phase": one cheap process per name, and no jq.
@test "every phase name the script lists is accepted, whole" {
  local legal p n=0
  run bash "$PROG" from-validate 001-none ZZZ
  [ "$status" -ne 0 ]
  [[ "$output" == *"unknown phase 'ZZZ'"* ]] || false
  run bash "$PROG" phase-start 001-none ZZZ
  legal="${output#*legal:}"; legal="${legal%)*}"
  # The derivation is checked before it is trusted: an empty or broken one
  # would make the loop below pass on nothing.
  [[ " $legal " == *" preflight "* && " $legal " == *" C.5 "* && " $legal " == *" DONE "* ]] \
    || { echo "the legal list did not parse: '$legal' from: $output"; false; }
  for p in $legal; do
    run bash "$PROG" from-validate 001-none "$p"
    [ "$status" -ne 0 ]
    [[ "$output" == *"no state file at"* ]] || { echo "phase '$p' was refused: $output"; false; }
    n=$((n + 1))
  done
  [ "$n" -ge 3 ]
}

@test "stdout carries nothing even when stderr is talking" {
  begun
  jq -n '{feature: "ghost", session: "dead", taken_at: "2026-01-01T00:00:00Z"}' > .delivery-kit/lock
  run --separate-stderr bash "$PROG" lock-take 001-demo session-one
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [[ "$stderr" == *"stale"* ]]
}

# lock-take used to remove a stale lock and create its own in two steps, so
# two takers that both found one stale lock could both win: the second's
# removal deleted the first one's new lock. Every look at the lock and every
# change to it now happens under the guard directory <lock>.lock. A guard
# held by someone else makes lock-take wait, then refuse — and it must not
# have touched the stale lock meanwhile, which is what the old code did.
@test "lock-take and lock-release wait for the lock guard, then refuse and change nothing" {
  begun
  jq -n '{feature: "ghost", session: "dead", taken_at: "2026-01-01T00:00:00Z"}' > .delivery-kit/lock
  cp .delivery-kit/lock before.json
  mkdir .delivery-kit/lock.lock
  PROGRESS_LOCK_TRIES=2 run bash "$PROG" lock-take 001-demo session-one
  [ "$status" -ne 0 ] || { echo "lock-take claimed the repository past a held guard"; false; }
  [[ "$output" == *"is locked by another write"* ]] || { echo "$output"; false; }
  cmp before.json .delivery-kit/lock
  # lock-release is a check and a removal too: under a held guard it waits
  # and refuses, and the lock it would have removed stands.
  rmdir .delivery-kit/lock.lock
  rm .delivery-kit/lock
  bash "$PROG" lock-take 001-demo session-one
  cp .delivery-kit/lock mine.json
  mkdir .delivery-kit/lock.lock
  PROGRESS_LOCK_TRIES=2 run bash "$PROG" lock-release 001-demo
  [ "$status" -ne 0 ] || { echo "lock-release removed the lock past a held guard"; false; }
  [[ "$output" == *"is locked by another write"* ]] || { echo "$output"; false; }
  cmp mine.json .delivery-kit/lock
  rmdir .delivery-kit/lock.lock
  bash "$PROG" lock-release 001-demo
  [ ! -e .delivery-kit/lock ]
  [ ! -e .delivery-kit/lock.lock ]
}

# Stale recovery still works at both levels: a guard left by a taker that
# died is broken after a minute, and the stale lock under it is taken over.
@test "a guard left by a dead taker is broken, and a stale lock is still taken over" {
  begun
  jq -n '{feature: "ghost", session: "dead", taken_at: "2026-01-01T00:00:00Z"}' > .delivery-kit/lock
  mkdir .delivery-kit/lock.lock
  # POSIX -t, which GNU and BSD touch both read; years old, so far past a minute.
  touch -t 202001010000 .delivery-kit/lock.lock
  run bash "$PROG" lock-take 001-demo session-one
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"broke a stale lock"* ]] || false
  [[ "$output" == *"taking over a stale lock"* ]] || false
  [ "$(jq -r .feature .delivery-kit/lock | tr -d '\r')" = 001-demo ]
  [ ! -e .delivery-kit/lock.lock ]
}

# Three takers at once over one stale lock: exactly one wins, and the lock
# names it. Each waits on its own pid: a bare `wait` in bats also waits for
# its timeout watcher.
@test "takers at the same moment over one stale lock: exactly one wins" {
  local f pids=() wins=0 winner='' i
  for f in 001-a 002-b 003-c; do bash "$PROG" init "$f" b main web > /dev/null; done
  jq -n '{feature: "ghost", session: "dead", taken_at: "2026-01-01T00:00:00Z"}' > .delivery-kit/lock
  for f in 001-a 002-b 003-c; do
    # A long wait: each taker queues behind the others, slowly on a loaded runner.
    PROGRESS_LOCK_TRIES=300 bash "$PROG" lock-take "$f" "s-$f" > /dev/null 2> "err-$f.txt" &
    pids+=("$!")
  done
  i=0
  for f in 001-a 002-b 003-c; do
    if wait "${pids[$i]}"; then wins=$((wins + 1)); winner="$f"; fi
    i=$((i + 1))
  done
  [ "$wins" -eq 1 ] || { echo "$wins takers won"; cat err-*.txt; false; }
  [ "$(jq -r .feature .delivery-kit/lock | tr -d '\r')" = "$winner" ]
  [ ! -e .delivery-kit/lock.lock ]
}

# ---------------------------------------------------------------------------
# The `read` subcommand. Shipped skill documents instruct their readers to get a
# run's state through it rather than by reading the file, and one of them warns
# about a platform-specific hazard in its output — the warning this second test
# pins. Nothing tested either claim before these. A change that put a validation
# message on the data stream would have shipped green.
#
# No count of those documents appears here or in a test name. One did, briefly,
# and it was wrong: both skills rest on `read`, but only one carries the CRLF
# warning.
# ---------------------------------------------------------------------------

@test "read puts pure JSON on stdout, and puts NOTHING there when the state is broken" {
  begun
  sf=.delivery-kit/runs/001-demo/progress.json

  # BYTE-IDENTICAL to the file, not merely parseable. A parser accepts leading
  # whitespace, so "jq accepts it" alone would still pass if read printed a
  # blank line first — measured in review, with exactly that mutation. The
  # contract says read PRINTS THE STATE FILE, and only a byte comparison says
  # that.
  bash "$PROG" read 001-demo > got.txt
  # Not `cmp -s`: the silent form tells you only that the assertion failed,
  # while plain cmp names the byte that differed — and it keeps "file missing"
  # (exit 2) distinguishable from "files differ" (exit 1).
  cmp got.txt "$sf"
  jq -e . < got.txt > /dev/null

  # Now break it. The fault belongs on stderr; a caller parsing stdout must see
  # ZERO BYTES — not "nothing bats can see". bats strips trailing newlines from
  # $output, so [ -z "$output" ] passes on a one-byte newline. Measure the file.
  jq '.completed_phases = "not-a-list"' "$sf" > t.json
  mv t.json "$sf"
  if bash "$PROG" read 001-demo > got2.txt 2> err.txt; then st=0; else st=$?; fi
  [ "$st" -ne 0 ]
  [ ! -s got2.txt ]
  grep -q "completed_phases must be an array" err.txt
}

@test "read honours the documented CRLF contract" {
  begun
  sf=.delivery-kit/runs/001-demo/progress.json
  # The condition is CONSTRUCTED, never waited for. It does not arise on every
  # machine, so a test that read whatever the file happened to hold would pass
  # everywhere and prove nothing on most of them.
  #
  # This line is the only thing that creates the condition, on every
  # system. Until the state file was written with `jq -b`, a Windows jq wrote
  # it in CRLF and this line changed nothing there; now every jq writes LF,
  # and a state file written by an older release on Windows is the CRLF file
  # this line stands in for.
  awk '{printf "%s\r\n", $0}' "$sf" > t.json
  mv t.json "$sf"

  # 1. A strict parser still accepts it — this is why the skills say "parse it
  #    with jq".
  run --separate-stderr bash "$PROG" read 001-demo
  [ "$status" -eq 0 ]
  jq -e . <<<"$output" > /dev/null

  # 2. Command substitution still captures cleanly — the skills' other blessed
  #    route. An exact comparison, so a retained carriage return fails it.
  v="$(bash "$PROG" read 001-demo | jq -r .current_phase)"
  [ "$v" = "preflight" ]

  # 3. And the idiom the skills FORBID does retain the stray character. This is
  #    the warning half: if this ever stopped being true, the shipped warning
  #    would be a lie with no test to notice.
  cr="$(printf '\r')"
  bash "$PROG" read 001-demo > out.txt
  kept=no
  while IFS= read -r l; do
    case "$l" in
      *'"feature"'*) case "$l" in *"$cr") kept=yes ;; esac ;;
    esac
  done < out.txt
  [ "$kept" = yes ]
}

# Every file progress.sh writes with jq is written with -b. A Windows jq
# without it wrote the state file in CRLF (measured, jq 1.8.1); on Linux and
# macOS jq writes LF either way, so the Windows job is where this goes red.
# The CR bytes are counted with tr, never matched by grep: Git Bash grep
# drops a CR from a pattern.
@test "every write leaves the state file, the lock and the metrics file with no CR" {
  local sf=.delivery-kit/runs/001-demo/progress.json
  # Checked after EACH write: a later write rewrites the whole file, so a
  # check made only at the end would see the last writer alone.
  nocr() {
    [ -s "$1" ] || { echo "$1 was not written ($2)"; return 1; }
    [ "$(LC_ALL=C tr -cd '\r' < "$1" | wc -c | tr -d ' ')" = 0 ] || { echo "$1 holds a CR after $2"; return 1; }
  }
  bash "$PROG" init 001-demo b main web
  nocr "$sf" init
  nocr .delivery-kit/runs/001-demo/pipeline-run.json init
  bash "$PROG" phase-start 001-demo B
  nocr "$sf" phase-start
  bash "$PROG" phase-done 001-demo B
  nocr "$sf" phase-done
  bash "$PROG" commit-add 001-demo tests 0123456789abcdef0123456789abcdef01234567 "" ""
  nocr "$sf" commit-add
  bash "$PROG" state-set 001-demo gates C '"x"'
  nocr "$sf" state-set
  bash "$PROG" lock-take 001-demo session-one
  nocr .delivery-kit/lock lock-take
  bash "$PROG" metrics 001-demo > /dev/null
  nocr .delivery-kit/runs/001-demo/pipeline-run.json metrics
}

# ---------------------------------------------------------------------------
# Refusal paths. A refusal is a PAIR: a non-zero exit and a message naming what
# was wrong. Each test below asserts the naming, because a test that asserts
# only the status passes with the message emptied — and the person meeting one
# of these is already in trouble and needs the name, not the number.
#
# Only the D branch of from-validate was covered before this block (see the
# test above named for it). It is deliberately not duplicated here.
# ---------------------------------------------------------------------------

@test "phase-done refuses an unknown phase, naming it" {
  begun
  run bash "$PROG" phase-done 001-demo ZZZ
  [ "$status" -ne 0 ]
  [[ "$output" == *"unknown phase 'ZZZ'"* ]]
}

@test "from-validate refuses E by naming the plan artefact" {
  begun
  run bash "$PROG" from-validate 001-demo E
  [ "$status" -ne 0 ]
  [[ "$output" == *"'plan' artefact"* ]]
  [[ "$output" == *"records none that exists"* ]]
}

@test "from-validate refuses the tasks group by naming the tasks artefact" {
  begun
  # Every phase in that group shares this one branch. Driving one proves the
  # branch; driving the rest would prove the case statement, which is not what
  # is at risk — and a count written here would go stale the moment the group
  # gains a phase, with nothing to redden it.
  run bash "$PROG" from-validate 001-demo F
  [ "$status" -ne 0 ]
  [[ "$output" == *"'tasks' artefact"* ]]
}

@test "from-validate's final refusal names the phase and all three reasons" {
  begun
  run bash "$PROG" from-validate 001-demo O
  [ "$status" -ne 0 ]
  # The enumeration IS the useful part: it tells the reader which of three
  # things to change. Assert all three, so none can be dropped quietly.
  [[ "$output" == *"--from O"* ]]
  [[ "$output" == *"not the current phase"* ]]
  [[ "$output" == *"not completed"* ]]
  [[ "$output" == *"no artefact rule admits it"* ]]
}

# --- what phase H and the ones after it stand on -------------------------------
# J calls a failure "not ours" when the baseline holds it, and H reads G's
# answer to know who builds. `--from H` was accepted with neither recorded.

# ready <feature> — the two records a run has once F.5 and G are done.
ready() {
  bash "$PROG" state-set "$1" test_baseline '"12 ok, 0 not ok"'
  bash "$PROG" state-set "$1" gates G '{"answer":"claude","reviewMode":"commits"}'
}
# edit <jq program> — the state file of 001-demo, changed by hand.
edit() {
  jq "$1" .delivery-kit/runs/001-demo/progress.json > t.json
  mv t.json .delivery-kit/runs/001-demo/progress.json
}
# starts <phase> / no_start <phase> <fragment> — phase-start on 001-demo; a
# refusal leaves the state file as it was, byte for byte.
starts() {
  run bash "$PROG" phase-start 001-demo "$1"
  [ "$status" -eq 0 ] || { echo "phase-start $1 was refused: $output"; return 1; }
}
no_start() {
  local sf=.delivery-kit/runs/001-demo/progress.json
  cp "$sf" "$BATS_TEST_TMPDIR/before.json"
  run bash "$PROG" phase-start 001-demo "$1"
  [ "$status" -eq 1 ] || { echo "phase-start $1 was accepted, expected: $2"; return 1; }
  [[ "$output" == *"$2"* ]] || { echo "phase-start $1 lacks '$2': $output"; return 1; }
  cmp -s "$sf" "$BATS_TEST_TMPDIR/before.json" || { echo "a refused phase-start $1 wrote the state file"; return 1; }
}

@test "every phase from H to O needs the test baseline and G's answer, at phase-start and at from-validate" {
  begun
  printf 'tasks' > tasks.md
  edit '.artifacts.tasks = "tasks.md" | .completed_phases = ["H.5","H.7","I","J","K","L","M","N","N.5","O"]'
  # The phases, from the script's own list, so one added later is asked too.
  local p late=false seen=0
  # shellcheck disable=SC1090
  for p in $(sed -n 's/^PHASES=" \(.*\) "$/\1/p' "$PROG"); do
    [ "$p" != H ] || late=true
    [ "$p" != DONE ] || break
    if [ "$late" = false ]; then starts "$p"; continue; fi
    seen=$((seen + 1))
    no_start "$p" "needs the test baseline"
    run bash "$PROG" from-validate 001-demo "$p"
    [ "$status" -eq 1 ] || { echo "from-validate $p accepted a run with no baseline"; false; }
    [[ "$output" == *"needs the test baseline"* ]] || { echo "from-validate $p: $output"; false; }
  done
  [ "$seen" -eq 11 ] || { echo "asked $seen phases"; false; }
  bash "$PROG" state-set 001-demo test_baseline '"12 ok, 0 not ok"'
  no_start H "needs G's answer"
  no_start O "needs G's answer"
  run bash "$PROG" from-validate 001-demo H
  [ "$status" -eq 1 ]
  [[ "$output" == *"needs G's answer"* ]] || { echo "$output"; false; }
  ready 001-demo
  run bash "$PROG" from-validate 001-demo H
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  starts H
  starts O
}

@test "phase-start DONE needs neither record, so a finished run can always close" {
  begun
  starts DONE
}

@test "a blank baseline and an answer that is neither claude nor handoff are missing" {
  begun
  ready 001-demo
  local v
  for v in '""' '"  \n"' 'null' '{}' '[]' '0' 'true'; do
    edit ".test_baseline = $v"
    no_start H "needs the test baseline" || { echo "baseline $v"; false; }
  done
  edit '.test_baseline = "x"'
  for v in 'null' '""' '"yes"' '"claudette"' '{}' '{"answer":""}' '{"answer":"ask"}' '{"answer":null,"reviewMode":"commits"}' '["claude"]' 'true'; do
    edit ".gates.G = $v"
    no_start H "needs G's answer" || { echo "answer $v"; false; }
  done
  edit 'del(.gates.G)'
  no_start H "needs G's answer"
}

@test "a suite that printed nothing cannot be recorded as a blank baseline" {
  begun
  local v
  for v in '""' '" \n "'; do
    run bash "$PROG" state-set 001-demo test_baseline "$v"
    [ "$status" -ne 0 ] || { echo "accepted $v"; false; }
    [[ "$output" == *"exit status"* ]] || { echo "says no way on: $output"; false; }
  done
  bash "$PROG" state-set 001-demo gates G '{"answer":"handoff"}'
  bash "$PROG" state-set 001-demo test_baseline '"exit 0, no output"'
  starts H
}

@test "G's answer is read in any letter case" {
  begun
  ready 001-demo
  edit '.gates.G = {answer: "Claude", reviewMode: "commits"}'
  starts H
  edit '.gates.G = {answer: "HANDOFF"}'
  starts H
}

@test "a run 1.13.3 left at preflight goes back in at the phase it had started" {
  begun
  ready 001-demo
  edit '.current_phase = "preflight" | .completed_phases = ["H", "I"] | .timestamps.J = {started: "2026-12-01T10:00:00Z"}'
  bash "$PROG" from-validate 001-demo J
  run bash "$PROG" from-validate 001-demo K
  [ "$status" -ne 0 ] || { echo "a phase never started was accepted"; false; }
  # Any other current phase is the place itself.
  edit '.current_phase = "I"'
  run bash "$PROG" from-validate 001-demo J
  [ "$status" -ne 0 ] || { echo "the reach rule is wider than the fault"; false; }
}

@test "a G left between its two questions is not a way past the review question" {
  begun
  ready 001-demo
  local v
  for v in '{"answer":"claude"}' '"claude"' '{"answer":"claude","reviewMode":null}' '{"answer":"claude","reviewMode":""}' '{"answer":"claude","reviewMode":"pending"}'; do
    edit ".gates.G = $v"
    no_start H "needs G's second answer" || { echo "answer $v"; false; }
  done
  edit '.gates.G.reviewMode = "pauses"'
  starts H
  # H has begun on an older release: its answer is not asked for again.
  edit '.gates.G = {answer: "claude"}'
  starts I
}

@test "the records older runs, handoff runs and runs with no test command hold are accepted" {
  begun
  ready 001-demo
  local v
  # An object is what four runs of 2026 recorded as their baseline.
  for v in '{"passed":12,"failed":0}' '"no test command: no suite ran"'; do
    edit ".test_baseline = $v"
    starts H || { echo "baseline $v"; false; }
  done
  for v in '"handoff (owner)"' '{"answer":"handoff"}' '"claude"' '"claude (owner, 2026-08-21; plan Decision 7)"' '"claude — pre-answered"' '{"answer":"claude"}'; do
    edit ".gates.G = $v"
    # A run that finished G before the review question existed holds claude alone.
    case "$v" in *claude*) edit '.completed_phases = ["G"]' ;; esac
    starts H || { echo "answer $v"; false; }
  done
  # B recorded that the project has no test command: there is no result to miss.
  edit '.test_baseline = "" | .gates.B = {testCommand: "none"}'
  starts H
}

@test "a baseline missing after H began is never to be taken from the present tree" {
  begun
  bash "$PROG" state-set 001-demo gates G '{"answer":"claude"}'
  no_start H "--from F.5"
  local how
  for how in '.timestamps.H = {started: "2026-12-20T10:00:00Z"}' '.completed_phases = ["H"]' '.commits = [{sha: "x", kind: "piece"}]'; do
    edit '.timestamps = {} | .completed_phases = [] | .commits = []'
    edit "$how"
    no_start J "would hide this feature's own failures" || { echo "after: $how"; false; }
    [[ "$output" == *"--recover-baseline"* ]] || { echo "names no way out: $output"; false; }
    [[ "$output" != *"--from F.5"* ]] || { echo "sends the run back to F.5: $output"; false; }
  done
}

@test "state-set never replaces the baseline once H began, but by --recover-baseline" {
  local sf=.delivery-kit/runs/001-demo/progress.json
  begun
  # Before H, F.5 may run as often as it likes.
  bash "$PROG" state-set 001-demo test_baseline '"first"'
  bash "$PROG" state-set 001-demo test_baseline '"second"'
  bash "$PROG" state-set 001-demo gates G '{"answer":"claude","reviewMode":"commits"}'
  starts H
  # The same text again is no change.
  bash "$PROG" state-set 001-demo test_baseline '"second"'
  run bash "$PROG" state-set 001-demo test_baseline '"3 not ok"'
  [ "$status" -eq 1 ] || { echo "the baseline was replaced after H began"; false; }
  [[ "$output" == *"H has begun"* ]] || { echo "$output"; false; }
  printf '"4 not ok"' > v.json
  run bash "$PROG" state-set 001-demo test_baseline --json-file v.json
  [ "$status" -eq 1 ]
  [ "$(jq -r .test_baseline "$sf")" = second ]
  # An empty one is not filled in silence either: that is how the feature's
  # own failures would come to read as older than it.
  edit '.test_baseline = ""'
  run bash "$PROG" state-set 001-demo test_baseline '"3 not ok"'
  [ "$status" -eq 1 ]
  [ "$(jq -r .test_baseline "$sf")" = "" ]
  bash "$PROG" state-set 001-demo test_baseline '"3 not ok"' --recover-baseline
  [ "$(jq -r .test_baseline "$sf")" = "3 not ok" ]
  bash "$PROG" state-set 001-demo test_baseline --json-file v.json --recover-baseline
  [ "$(jq -r .test_baseline "$sf")" = "4 not ok" ]
  # The flag is for that key alone.
  run bash "$PROG" state-set 001-demo last_task '"x"' --recover-baseline
  [ "$status" -eq 1 ]
  [[ "$output" == *"--recover-baseline"* ]] || { echo "$output"; false; }
}

@test "pre-flight on a resume leaves the phase the run stopped at" {
  local sf=.delivery-kit/runs/001-demo/progress.json
  begun
  starts preflight
  [ "$(jq -r .current_phase "$sf")" = preflight ]
  ready 001-demo
  starts H
  # The resume: pre-flight records itself, and stops before it ends.
  starts preflight
  [ "$(jq -r .current_phase "$sf")" = H ] || { echo "the place was lost: $(jq -r .current_phase "$sf")"; false; }
  [ -n "$(jq -r '.timestamps.preflight.started // empty' "$sf")" ]
  bash "$PROG" phase-done 001-demo preflight
  [ "$(jq -r .current_phase "$sf")" = H ]
  # Any other phase still moves it, backwards too.
  starts F.5
  [ "$(jq -r .current_phase "$sf")" = F.5 ]
}

@test "lock-take with no session id names the missing argument" {
  begun
  run bash "$PROG" lock-take 001-demo
  [ "$status" -ne 0 ]
  [[ "$output" == *"needs a session id"* ]]
}

@test "a lock that cannot be created names the race and the remedy" {
  begun
  # This test does NOT run a race, and must not be "fixed" into one: a race is
  # unreliable to lose on purpose, and a test that passes only sometimes is
  # worse than no test. The guard above the protected write tests for a regular
  # FILE, so a directory at that path passes the guard untouched and then makes
  # the write fail. Same branch, different door, deterministic.
  mkdir -p .delivery-kit/lock
  run bash "$PROG" lock-take 001-demo session-one
  [ "$status" -ne 0 ]
  [[ "$output" == *"lost the lock race"* ]]
  [[ "$output" == *"run lock-take again"* ]]
}

@test "too few arguments prints usage, enumerating every subcommand" {
  # Both shapes reach it: no arguments at all, and a subcommand with no feature.
  run bash "$PROG"
  [ "$status" -ne 0 ]
  [[ "$output" == *"usage:"* ]]
  run bash "$PROG" read
  [ "$status" -ne 0 ]
  # Assert the WHOLE enumeration in one comparison. Asserting a few names is not
  # enough: one of the eight is a substring of another, so `validate` still
  # matches after `validate|` is deleted — and a review measured five of the
  # eight silently droppable under an earlier three-name assertion. Any drop,
  # and any reorder, reddens this line. (An earlier draft of this comment said
  # three names were substrings; measured, it is exactly one.) The list grew
  # from eight to ten with commit-add and piece-next, to twenty with the
  # commit mechanics (snapshot to drop-stale), to twenty-one with
  # remainder-commit, to twenty-four with suite-key, suite-record and
  # suite-lookup, to twenty-five with show-message, to twenty-nine with
  # ask-later, pending, answer and pending-check, and to thirty-one with
  # abandon and get, and to thirty-two with board, and to thirty-three with
  # suite-base (feature 053; its internal suite-base-run, started by
  # suite-base alone, is not listed), and to thirty-four with question, edited here rather than pinned by a
  # second, weaker test beside this one.
  [[ "$output" == *"<init|branch-cut|read|validate|phase-start|phase-done|rules|where|review-mode|question|notice|evidence|pull-request|summary|follow-ups|follow-up-start|follow-up-show|follow-up-approve|follow-up-push-check|follow-up-finish|from-validate|lock-take|lock-release|commit-add|piece-next|snapshot|spec-commit|piece-commit|late-commit|remainder-commit|show-message|record-branch|guide|commit-list|metrics|i-measure|state-set|drop-stale|suite-key|suite-record|suite-lookup|suite-base|tap-check|report-check|ask-later|pending|answer|pending-check|abandon|get|board>"* ]]
}

@test "validate names the file and the key when completed_phases is not a list" {
  begun
  jq '.completed_phases = "not-a-list"' .delivery-kit/runs/001-demo/progress.json > t.json
  mv t.json .delivery-kit/runs/001-demo/progress.json
  run bash "$PROG" validate 001-demo
  [ "$status" -ne 0 ]
  # The path matters as much as the key: a repository can hold several state
  # files, and naming only the key sends the reader to the wrong one.
  [[ "$output" == *"runs/001-demo/progress.json"* ]]
  [[ "$output" == *"completed_phases must be an array"* ]]
}

@test "validate names the file and the value when current_phase is unknown" {
  begun
  jq '.current_phase = "ZZZ"' .delivery-kit/runs/001-demo/progress.json > t.json
  mv t.json .delivery-kit/runs/001-demo/progress.json
  run bash "$PROG" validate 001-demo
  [ "$status" -ne 0 ]
  [[ "$output" == *"runs/001-demo/progress.json"* ]]
  [[ "$output" == *"current_phase 'ZZZ'"* ]]
  [[ "$output" == *"is not a phase this pipeline knows"* ]]
}

# --- commit-add ---------------------------------------------------------------
#
# Full 40-character ids, written out. A helper that repeats one character cannot
# build an id that starts with a given prefix, so every prefix rule below would
# pass whatever the code did. Each one was measured at 40 characters.
SHA_A=abc1234000000000000000000000000000000001
SHA_B=7be8232ef0000000000000000000000000000002
SHA_C=fdb79bb000000000000000000000000000000003
SHA_D=d000000000000000000000000000000000000004
SHA_E=eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee

ca_init() {
  bash "$PROG" init 001-demo b main web > /dev/null
  SF=.delivery-kit/runs/001-demo/progress.json
}

# The four shapes measured in real state files written before commit-add
# existed: a 7-character id, a full id, a 9-character id, and an id followed by
# the commit subject.
seed_legacy() {
  jq --arg e "$SHA_E" '.commits = ["abc1234", $e, "7be8232ef", "fdb79bb feat(pipeline): pre-flight names git"]' \
    "$SF" > t.json
  mv t.json "$SF"
}

# refuses_via <subcommand> <fragment> <arguments...>
# A refusal is only proven when all four hold. The exit code alone proves
# nothing: before commit-add and piece-next existed, the helper already exited
# 1 on either, with a usage line — so every check here names the fragment the
# contract promises, and the state file must come through byte-identical.
#
# stdout goes to a FILE and must be zero bytes: bats strips trailing newlines
# from $output, so [ -z "$output" ] passes on a one-byte newline (the comment
# on the read test above says so, and a reviewer measured a refusal that also
# printed "\n" passing every refusal test that way). Plain cmp, not cmp -s,
# for the reason given on the read test.
refuses_via() {
  local sub="$1" frag="$2" rc=0; shift 2
  cp "$SF" before.json
  bash "$PROG" "$sub" "$@" > out.txt 2> err.txt || rc=$?
  [ "$rc" -ne 0 ] || { echo "exit 0, expected a refusal naming: $frag"; return 1; }
  stderr="$(cat err.txt)"
  [[ "$stderr" == *"$frag"* ]] || { echo "stderr lacks '$frag': $stderr"; return 1; }
  [ ! -s out.txt ] || { echo "a refusal printed on stdout: $(od -c out.txt)"; return 1; }
  cmp before.json "$SF" || { echo "a refusal changed the state file"; return 1; }
}

# no_stdout <subcommand> <arguments...> — succeeds, and prints zero bytes.
no_stdout() {
  bash "$PROG" "$@" > out.txt
  [ ! -s out.txt ] || { echo "stdout was not empty: $(od -c out.txt)"; return 1; }
}
refuses() { refuses_via commit-add "$@"; }

hex() { printf '%s' "$1" | od -An -tx1 | tr -d ' \n'; }

# The eight kinds, written out here on purpose from
# contracts/progress-commands.md: a second view of the set, pinned equal to the
# script's. Walking the script's own list would be circular — dropping a kind
# would drop it from both.
CONTRACT_KINDS=(spec piece converge simplify review tests constitution other)

@test "commit-add records one piece entry with its fields in order and arrays typed" {
  ca_init
  # Unsorted on purpose: sorted input would pass a write that sorted it.
  # commit-add prints nothing on stdout — zero bytes, measured from a file: the
  # orchestrator reads stdout, and a stray line there would be taken for an answer.
  no_stdout commit-add 001-demo piece "$SHA_A" "Phase 1: Setup" T002,T001 z.sh "b c.md"
  [ "$(jq -c '.commits[0] | keys_unsorted' "$SF")" = '["sha","kind","piece","tasks","files"]' ]
  jq -e '.commits[0].tasks | type == "array"' "$SF" > /dev/null
  jq -e '.commits[0].files | type == "array"' "$SF" > /dev/null
  [ "$(jq -r '.commits[0].sha' "$SF")" = "$SHA_A" ]
  [ "$(jq -r '.commits[0].kind' "$SF")" = "piece" ]
  [ "$(jq -r '.commits[0].piece' "$SF")" = "Phase 1: Setup" ]
  [ "$(jq -c '.commits[0].tasks' "$SF")" = '["T002","T001"]' ]
  [ "$(jq -c '.commits[0].files' "$SF")" = '["z.sh","b c.md"]' ]
  bash "$PROG" validate 001-demo
  # Written through a temporary file and moved into place, so none is left.
  [ ! -e "$SF.tmp" ]
}

@test "commit-add appends a second entry and leaves the first untouched" {
  ca_init
  bash "$PROG" commit-add 001-demo spec "$SHA_A" "" "" specs/x/spec.md
  first="$(jq -c '.commits[0]' "$SF")"
  bash "$PROG" commit-add 001-demo piece "$SHA_B" "Phase 1: Setup" T001 a.sh
  [ "$(jq '.commits | length' "$SF")" -eq 2 ]
  [ "$(jq -c '.commits[0]' "$SF")" = "$first" ]
  [ "$(jq -r '.commits[1].sha' "$SF")" = "$SHA_B" ]
}

@test "commit-add keeps old-style bare-string entries in place and appends after them" {
  ca_init
  seed_legacy
  before="$(jq -c '.commits' "$SF")"
  bash "$PROG" commit-add 001-demo other "$SHA_D" "" "" notes.txt
  [ "$(jq '.commits | length' "$SF")" -eq 5 ]
  [ "$(jq -c '.commits[:4]' "$SF")" = "$before" ]
  jq -e '.commits[4] | type == "object"' "$SF" > /dev/null
  # Both shapes in one list still validate.
  bash "$PROG" validate 001-demo
}

@test "commit-add treats an identical re-record as done and writes nothing" {
  ca_init
  bash "$PROG" commit-add 001-demo piece "$SHA_A" "Phase 1: Setup" T001,T002 a.sh
  cp "$SF" before.json
  # A re-run after a crash between recording and the next step repeats the call
  # exactly. It must succeed, or re-entering the phase would fail on work that
  # is already done.
  no_stdout commit-add 001-demo piece "$SHA_A" "Phase 1: Setup" T001,T002 a.sh
  cmp before.json "$SF"
}

@test "commit-add accepts kind tests with no files and records an empty array" {
  ca_init
  bash "$PROG" commit-add 001-demo tests "$SHA_A" "" ""
  jq -e '.commits[0].files | type == "array" and length == 0' "$SF" > /dev/null
  jq -e '.commits[0].tasks | type == "array" and length == 0' "$SF" > /dev/null
}

@test "commit-add stores a path with a space and non-ASCII bytes exactly" {
  ca_init
  bash "$PROG" commit-add 001-demo other "$SHA_A" "" "" 'dir/a b ü—🎯.md'
  # Compared as bytes against a literal, never against another jq round-trip:
  # on Windows the shell rewrites some arguments before a native jq sees them,
  # and a round-trip through the same rewrite would compare equal regardless.
  got="$(jq -r '.commits[0].files[0]' "$SF")"
  [ "$(hex "$got")" = "6469722f61206220c3bce28094f09f8eaf2e6d64" ]
}

@test "commit-add stores a path that starts with a dash as data, not an option" {
  ca_init
  bash "$PROG" commit-add 001-demo other "$SHA_A" "" "" -dash.txt
  [ "$(jq -c '.commits[0].files' "$SF")" = '["-dash.txt"]' ]
}

@test "commit-add accepts each of the eight kinds the contract names" {
  ca_init
  [ "${#CONTRACT_KINDS[@]}" -eq 8 ]
  i=0
  for k in "${CONTRACT_KINDS[@]}"; do
    i=$((i + 1))
    bash "$PROG" commit-add 001-demo "$k" "$(printf '%039d%d' 0 "$i")" "P$i" "T00$i" "f$i.txt"
  done
  [ "$(jq -r '[.commits[].kind] | join(" ")' "$SF")" = "${CONTRACT_KINDS[*]}" ]
}

@test "commit-add refuses too few arguments by name" {
  ca_init
  refuses "commit-add needs" 001-demo piece "$SHA_A" "Phase 1: Setup"
}

@test "commit-add refuses an unknown kind and lists all eight legal ones" {
  ca_init
  refuses "unknown kind" 001-demo bogus "$SHA_A" "" "" a.txt
  for k in "${CONTRACT_KINDS[@]}"; do
    [[ "$stderr" == *"$k"* ]] || { echo "the message does not list '$k'"; false; }
  done
  # And lists nothing else: the whole set, in order, bounded by its brackets,
  # so a ninth kind added to the script alone goes red here.
  [[ "$stderr" == *"(legal: ${CONTRACT_KINDS[*]})"* ]] || { echo "the legal list is not exactly the contract's eight: $stderr"; false; }
}

@test "commit-add refuses a multi-word kind that is a substring of the list" {
  ca_init
  # " spec piece " with its spaces IS a substring of the legal list, so the
  # bare membership idiom would accept it. Measured before this was written.
  refuses "unknown kind" 001-demo "spec piece" "$SHA_A" "" "" a.txt
}

@test "commit-add refuses an empty commit id" {
  ca_init
  refuses "needs a commit id" 001-demo other "" "" "" a.txt
}

@test "commit-add refuses a 39-character commit id" {
  ca_init
  refuses "not a full commit id" 001-demo other "${SHA_A:0:39}" "" "" a.txt
}

@test "commit-add refuses a 41-character commit id" {
  ca_init
  refuses "not a full commit id" 001-demo other "${SHA_A}0" "" "" a.txt
}

@test "commit-add refuses an uppercase commit id" {
  ca_init
  refuses "not a full commit id" 001-demo other ABC1234000000000000000000000000000000001 "" "" a.txt
}

@test "commit-add refuses a recorded id with a different kind" {
  ca_init
  bash "$PROG" commit-add 001-demo piece "$SHA_A" "Phase 1: Setup" T001,T002 a.sh b.sh
  refuses "already recorded with different details" 001-demo other "$SHA_A" "Phase 1: Setup" T001,T002 a.sh b.sh
}

@test "commit-add refuses a recorded id with a different piece" {
  ca_init
  bash "$PROG" commit-add 001-demo piece "$SHA_A" "Phase 1: Setup" T001,T002 a.sh b.sh
  refuses "already recorded with different details" 001-demo piece "$SHA_A" "Phase 2: Other" T001,T002 a.sh b.sh
}

@test "commit-add refuses a recorded id with different tasks" {
  ca_init
  bash "$PROG" commit-add 001-demo piece "$SHA_A" "Phase 1: Setup" T001,T002 a.sh b.sh
  refuses "already recorded with different details" 001-demo piece "$SHA_A" "Phase 1: Setup" T001 a.sh b.sh
}

@test "commit-add refuses a recorded id with different files" {
  ca_init
  bash "$PROG" commit-add 001-demo piece "$SHA_A" "Phase 1: Setup" T001,T002 a.sh b.sh
  refuses "already recorded with different details" 001-demo piece "$SHA_A" "Phase 1: Setup" T001,T002 a.sh
}

@test "commit-add refuses an id claimed by a 7-character old-style entry" {
  ca_init
  seed_legacy
  refuses "already recorded by an old-style entry" 001-demo other "$SHA_A" "" "" a.txt
}

@test "commit-add refuses an id claimed by a 9-character old-style entry" {
  ca_init
  seed_legacy
  refuses "already recorded by an old-style entry" 001-demo other "$SHA_B" "" "" a.txt
}

@test "commit-add refuses an id claimed by an old-style entry's first word" {
  ca_init
  seed_legacy
  # "fdb79bb feat(pipeline): ..." — only the first word is an id. Comparing the
  # whole string would never match, and the duplicate would slip through.
  refuses "already recorded by an old-style entry" 001-demo other "$SHA_C" "" "" a.txt
}

@test "commit-add refuses an id equal to a full old-style entry" {
  ca_init
  seed_legacy
  refuses "already recorded by an old-style entry" 001-demo other "$SHA_E" "" "" a.txt
}

@test "commit-add does not let a 6-character old-style word claim an id" {
  ca_init
  jq '.commits = ["abc123"]' "$SF" > t.json
  mv t.json "$SF"
  # Six characters is below the shortest id git prints. A word that short must
  # match nothing, or one odd old entry could claim every id that shares it.
  bash "$PROG" commit-add 001-demo other "$SHA_A" "" "" a.txt
  [ "$(jq '.commits | length' "$SF")" -eq 2 ]
}

@test "commit-add refuses an unknown feature" {
  ca_init
  refuses "no state file" 002-nope other "$SHA_A" "" "" a.txt
}

@test "commit-add refuses a piece with no piece name" {
  ca_init
  refuses "needs a piece name" 001-demo piece "$SHA_A" "" T001 a.txt
}

@test "commit-add refuses a piece with no task ids" {
  ca_init
  refuses "needs its task ids" 001-demo piece "$SHA_A" "Phase 1: Setup" "" a.txt
}

@test "commit-add refuses a task id that is not a T and digits" {
  # The review guide prints the ids in a table cell: an id is data of one
  # known shape, never markup.
  ca_init
  refuses "task id '<b>x</b>'" 001-demo piece "$SHA_A" "Phase 1: Setup" 'T001,<b>x</b>' a.txt
  refuses "task id 'T1|x'" 001-demo piece "$SHA_A" "Phase 1: Setup" 'T1|x' a.txt
  refuses "task id 't001'" 001-demo piece "$SHA_A" "Phase 1: Setup" 't001' a.txt
  refuses "task id 'T'" 001-demo review "$SHA_A" "" 'T' a.txt
  refuses "task id 'T1 '" 001-demo piece "$SHA_A" "Phase 1: Setup" 'T1 ' a.txt
}

@test "commit-add refuses a piece name holding a carriage return" {
  ca_init
  refuses "piece name holds a control character" 001-demo piece "$SHA_A" $'Phase 1: Setup\r' T001 a.txt
}

@test "commit-add refuses a piece name holding a line feed" {
  ca_init
  refuses "piece name holds a control character" 001-demo piece "$SHA_A" $'Phase 1:\nSetup' T001 a.txt
}

@test "commit-add refuses a piece name holding the unit separator" {
  ca_init
  refuses "piece name holds a control character" 001-demo piece "$SHA_A" $'Phase 1:\x1fSetup' T001 a.txt
}

@test "commit-add refuses a review entry with no files" {
  ca_init
  refuses "needs the files it changed" 001-demo review "$SHA_A" "" ""
}

# --- piece-next ---------------------------------------------------------------
#
# The fixture copies two real headings byte for byte (an em dash, an emoji,
# parentheses), keeps a phase with no task, nests tasks under `### `
# subheadings, marks one task with a lowercase x, carries a lettered phase,
# and plants decoy task lines under headings that are not pieces.
FIXTURE="$ROOT/pipeline/tests/fixtures/tasks-pieces/tasks.md"

pn_init() {
  ca_init
  mkdir -p specs
  cp "$FIXTURE" specs/tasks.md
  jq '.artifacts.tasks = "specs/tasks.md"' "$SF" > t.json
  mv t.json "$SF"
}

# The fixture's own heading text after "## ", found by a fixed prefix.
fixture_heading() {
  local line
  line="$(grep -F -- "## $1" "$FIXTURE")"
  printf '%s' "${line#\#\# }"
}

# record <heading> <ids> — records a piece under a fresh full id.
PN_N=0
record() {
  PN_N=$((PN_N + 1))
  bash "$PROG" commit-add 001-demo piece "$(printf 'f%039d' "$PN_N")" "$1" "$2" specs/tasks.md
}

# pn_refuses <fragment> [feature] — refuses_via for piece-next, which now also
# proves a refusal left the state file untouched.
pn_refuses() { refuses_via piece-next "$1" "${2:-001-demo}"; }

@test "piece-next prints the first piece as two lines: heading, then task ids" {
  pn_init
  # --keep-empty-lines, or a stray blank line after the ids would be hidden:
  # measured, bats drops it from `lines` without the flag and counts it with.
  run --keep-empty-lines --separate-stderr bash "$PROG" piece-next 001-demo
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  [ "${lines[0]}" = "Phase 1: Setup" ]
  [ "${lines[1]}" = "T001,T002" ]
}

@test "piece-next skips a recorded piece and a heading with no task" {
  pn_init
  record "Phase 1: Setup" T001,T002
  run --separate-stderr bash "$PROG" piece-next 001-demo
  [ "$status" -eq 0 ]
  # Phase 2 has no task, so it is not a piece. Phase 3's three tasks all sit
  # under `### ` subheadings, which do not end the piece.
  [ "${lines[0]}" = "$(fixture_heading 'Phase 3: ')" ]
  [ "${lines[1]}" = "T003,T004,T005" ]
}

@test "piece-next skips a phase recorded under kind converge" {
  pn_init
  bash "$PROG" commit-add 001-demo converge "$(printf 'c%039d' 1)" "Phase 1: Setup" T001,T002 specs/tasks.md
  run --separate-stderr bash "$PROG" piece-next 001-demo
  [ "${lines[0]}" = "$(fixture_heading 'Phase 3: ')" ]
}

@test "piece-next does not skip a heading named by a review entry" {
  pn_init
  bash "$PROG" commit-add 001-demo review "$(printf 'c%039d' 1)" "Phase 1: Setup" "" a.sh
  run --separate-stderr bash "$PROG" piece-next 001-demo
  [ "${lines[0]}" = "Phase 1: Setup" ]
}

@test "piece-next walks every piece once, in order, then prints nothing" {
  pn_init
  expected="Phase 1: Setup|T001,T002
$(fixture_heading 'Phase 3: ')|T003,T004,T005
$(fixture_heading 'Phase 4: ')|T006
$(fixture_heading 'Phase 9b: ')|T007"
  # Bounded: a piece that repeats is the failure this test exists to catch, and
  # an unbounded loop would turn it into a hang instead of a named red.
  bound=$(( $(grep -c '^## Phase ' specs/tasks.md) + 1 ))
  seen=""; all=""; n=0
  while :; do
    n=$((n + 1))
    [ "$n" -le "$bound" ] || { echo "no end after $bound calls; last heading: $heading"; false; }
    out="$(bash "$PROG" piece-next 001-demo)"
    all="$all$out"
    [ -n "$out" ] || break
    heading="${out%%$'\n'*}"; ids="${out#*$'\n'}"
    seen="$seen${seen:+$'\n'}$heading|$ids"
    record "$heading" "$ids"
  done
  [ "$seen" = "$expected" ]
  # T006 is marked with a lowercase x, and Phase 9b carries a letter: both
  # arrived above. The decoys under non-piece headings never do.
  # Every id from T900 up is a decoy: a non-piece heading, a Phase heading
  # with no number, with no colon, with an uppercase suffix, an indented task.
  for d in T900 T901 T902 T903 T904 T905; do
    [[ "$all" != *"$d"* ]] || { echo "decoy $d was printed"; false; }
  done
  # "Nothing left" is zero bytes, not a blank line: a caller reading one line
  # would take a blank for a piece with an empty name.
  no_stdout piece-next 001-demo
}

@test "piece-next prints both real headings byte for byte" {
  pn_init
  record "Phase 1: Setup" T001,T002
  run --separate-stderr bash "$PROG" piece-next 001-demo
  # The emoji, the em dash and the parentheses, compared as bytes.
  [ "$(hex "${lines[0]}")" = "$(hex "$(fixture_heading 'Phase 3: ')")" ]
  record "${lines[0]}" "${lines[1]}"
  run --separate-stderr bash "$PROG" piece-next 001-demo
  [ "$(hex "${lines[0]}")" = "$(hex "$(fixture_heading 'Phase 4: ')")" ]
}

@test "piece-next reads a CRLF tasks file exactly like an LF one" {
  pn_init
  # awk, not sed: BSD sed on macOS writes a literal r for \r.
  #
  # ON WINDOWS THIS CASE DOES NOT EXERCISE THE SCRIPT'S OWN CR STRIPPING. The
  # native jq there removes the CR itself when it reads a file — measured — so
  # only the Linux and macOS runs prove the script strips it.
  awk '{printf "%s\r\n", $0}' "$FIXTURE" > specs/tasks.md
  # --keep-empty-lines, or a stray blank line after the ids would be hidden:
  # measured, bats drops it from `lines` without the flag and counts it with.
  run --keep-empty-lines --separate-stderr bash "$PROG" piece-next 001-demo
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  [ "${lines[0]}" = "Phase 1: Setup" ]
  [ "${lines[1]}" = "T001,T002" ]
  [[ "$output" != *$'\r'* ]]
}

@test "piece-next writes neither the state file nor the tasks file" {
  pn_init
  cp "$SF" state.before
  cp specs/tasks.md tasks.before
  # Compared after a call that PRINTED a piece: a check made after a refusal
  # passes on a command that does nothing at all.
  run --separate-stderr bash "$PROG" piece-next 001-demo
  [ "${lines[0]}" = "Phase 1: Setup" ]
  cmp state.before "$SF"
  cmp tasks.before specs/tasks.md
}

@test "piece-next refuses an unknown feature" {
  pn_init
  pn_refuses "no state file" 002-nope
}

@test "piece-next refuses a run that records no tasks file" {
  ca_init
  pn_refuses "records no tasks file"
}

@test "piece-next refuses a recorded tasks file that does not exist" {
  ca_init
  jq '.artifacts.tasks = "specs/missing.md"' "$SF" > t.json
  mv t.json "$SF"
  pn_refuses "tasks file not found"
}

@test "piece-next refuses a tasks file with no Phase heading" {
  pn_init
  printf '# Tasks\n\n## Dependencies\n\n- [ ] T001 not a piece\n' > specs/tasks.md
  pn_refuses "no piece"
}

@test "piece-next refuses a tasks file whose only Phase heading has no task" {
  pn_init
  printf '# Tasks\n\n## Phase 1: Setup\n\nProse only.\n' > specs/tasks.md
  pn_refuses "no piece"
}

# A numbered sub-phase, `## Phase 3.1:`, is no piece heading, and its tasks
# were skipped with no word: piece-next offered the whole-number pieces, then
# said every piece was done. Such a heading with a task under it is refused
# by name, before any piece, whatever else the file holds. One with no task
# has nothing to skip. Mutation: drop the "decimal" answer from the walk.
@test "piece-next refuses a numbered sub-phase heading that holds tasks, naming it" {
  pn_init
  printf '%s\n' '# Tasks' '' '## Phase 1: Setup' '' '- [ ] T001 a task' '' \
    '## Phase 3.1: Tests first' '' '- [ ] T002 a task under a sub-phase' > specs/tasks.md
  pn_refuses "the heading '## Phase 3.1: Tests first' in specs/tasks.md holds unticked tasks, but a piece heading must be '## Phase <whole number>:', as '## Phase 3:'"
  printf '%s\n' '# Tasks' '' '## Phase 3.1: Tests first' '' '- [ ] T002 a task' > specs/tasks.md
  pn_refuses "the heading '## Phase 3.1: Tests first'"
  # With no task under it, nothing is skipped, and the pieces go on.
  printf '%s\n' '# Tasks' '' '## Phase 3.1: Notes' '' 'Prose.' '' '## Phase 1: Setup' '' '- [ ] T001 a task' > specs/tasks.md
  run --separate-stderr bash "$PROG" piece-next 001-demo
  [ "$status" -eq 0 ] || { echo "$stderr"; false; }
  [ "${lines[0]}" = "Phase 1: Setup" ]
}

# A sub-phase whose every task is ticked, done by hand on a resumed run, has
# nothing left unbuilt: it passes, as before, and the pieces go on. One
# unticked task among ticked ones is still refused.
# Mutation: collect ticked tasks under a sub-phase too.
@test "piece-next passes a numbered sub-phase heading whose every task is ticked" {
  pn_init
  printf '%s\n' '# Tasks' '' '## Phase 3.1: Tests first' '' '- [X] T002 done by hand' '- [x] T003 also done' '' \
    '## Phase 1: Setup' '' '- [ ] T001 a task' > specs/tasks.md
  run --separate-stderr bash "$PROG" piece-next 001-demo
  [ "$status" -eq 0 ] || { echo "$stderr"; false; }
  [ "${lines[0]}" = "Phase 1: Setup" ]
  [ "${lines[1]}" = "T001" ]
  printf '%s\n' '# Tasks' '' '## Phase 3.1: Tests first' '' '- [X] T002 done by hand' '- [ ] T003 not yet' '' \
    '## Phase 1: Setup' '' '- [ ] T001 a task' > specs/tasks.md
  pn_refuses "the heading '## Phase 3.1: Tests first' in specs/tasks.md holds unticked tasks"
}

@test "piece-next refuses a heading holding the unit separator" {
  pn_init
  printf '## Phase 1: Set\037up\n\n- [ ] T001 a task\n' > specs/tasks.md
  pn_refuses "heading holds a control character"
}

@test "piece-next refuses a heading holding a carriage return mid-line" {
  pn_init
  # Mid-line, so it is kept on every OS: Windows jq strips only the CR before a
  # line feed. commit-add would refuse this name, so offering it would stall.
  printf '## Phase 1: Set\rup\n\n- [ ] T001 a task\n' > specs/tasks.md
  pn_refuses "heading holds a control character"
}

# --- added at the deep review ---------------------------------------------------

@test "commit-add is not blocked by an empty old-style entry" {
  ca_init
  jq '.commits = [""]' "$SF" > t.json
  mv t.json "$SF"
  # An empty string has no first word. Before this was fixed, the duplicate
  # check failed on it for EVERY id, with jq's own error and exit 5 — an old
  # entry that must match nothing blocked every record the run would make.
  bash "$PROG" commit-add 001-demo other "$SHA_A" "" "" a.txt
  [ "$(jq '.commits | length' "$SF")" -eq 2 ]
}

@test "commit-add refuses an empty path in its file list" {
  ca_init
  # An unset variable expands to an empty argument: the shape a broken caller
  # produces, and one a check for a merely non-empty list would let through.
  refuses "empty path" 001-demo other "$SHA_A" "" "" a.txt ""
}

@test "commit-add refuses an empty task id anywhere in its task list" {
  ca_init
  refuses "empty task id" 001-demo piece "$SHA_A" "Phase 1: Setup" "T001,,T002" a.txt
  refuses "empty task id" 001-demo piece "$SHA_A" "Phase 1: Setup" ",T001" a.txt
  refuses "empty task id" 001-demo piece "$SHA_A" "Phase 1: Setup" "T001," a.txt
}

@test "piece-next ignores old-style entries, even one equal to a heading" {
  pn_init
  # Most state files written before commit-add existed hold bare strings (the
  # dated count is in the feature's spec). One equal to a heading names no
  # kind, so it is not a recorded piece — and reading a bare string as an
  # entry with a kind would crash the walk on every one of those files.
  jq '.commits = ["abc1234", "Phase 1: Setup"]' "$SF" > t.json
  mv t.json "$SF"
  run --separate-stderr bash "$PROG" piece-next 001-demo
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "Phase 1: Setup" ]
  [ "${lines[1]}" = "T001,T002" ]
}

@test "piece-next refuses a heading holding a NUL" {
  pn_init
  # Command substitution drops a NUL with only a warning, so the name printed
  # would never equal the heading in the file, and the piece would come back
  # after it was recorded. Measured before this was fixed.
  printf '## Phase 1: Set\000up\n\n- [ ] T001 a task\n' > specs/tasks.md
  pn_refuses "heading holds a control character"
}

@test "commit-add refuses a converge entry whose piece name holds a carriage return" {
  ca_init
  # piece-next counts converge entries as recorded too, so a converge name
  # carrying a CR stalls a run exactly as a piece name would.
  refuses "piece name holds a control character" 001-demo converge "$SHA_A" $'Phase 7: Gaps\r' T001 a.txt
}

@test "commit-add refuses a lowercase id holding a letter that is not hex" {
  ca_init
  refuses "not a full commit id" 001-demo other abc123g000000000000000000000000000000001 "" "" a.txt
}

@test "piece-next matches a recorded name exactly, never as a prefix" {
  pn_init
  # "Phase 1" is a prefix of the heading "Phase 1: Setup", not the heading.
  record "Phase 1" T001,T002
  run --separate-stderr bash "$PROG" piece-next 001-demo
  [ "${lines[0]}" = "Phase 1: Setup" ]
}

# --- added at the pull-request review ------------------------------------------

@test "commit-add refuses a state file whose commits is not a list" {
  ca_init
  jq '.commits = "abc"' "$SF" > t.json
  mv t.json "$SF"
  refuses "commits must be a list" 001-demo other "$SHA_A" "" "" a.txt
}

@test "piece-next refuses a state file whose commits is not a list" {
  pn_init
  jq '.commits = "abc"' "$SF" > t.json
  mv t.json "$SF"
  # Read as "nothing recorded", it would offer every piece again.
  pn_refuses "commits must be a list"
}

# --- validate as one jq program -------------------------------------------------
# validate answers from ONE jq program over the slurped file, and falls back to
# the old one-process-per-check form only for a file that is not exactly one
# JSON document. These pin the translations that program makes, where the old
# form got its answer from a jq ERROR or exit status rather than a value.

@test "validate names the first required key when the document is not an object" {
  mkdir -p .delivery-kit/runs/001-demo
  for doc in '[1]' 'true' '5' '"str"'; do
    printf '%s' "$doc" > .delivery-kit/runs/001-demo/progress.json
    run bash "$PROG" validate 001-demo
    [ "$status" -eq 1 ]
    [ "$output" = "progress.sh: .delivery-kit/runs/001-demo/progress.json is missing required key 'feature'" ]
  done
}

@test "validate calls a null or false document, or an empty file, not valid JSON" {
  mkdir -p .delivery-kit/runs/001-demo
  for doc in 'null' 'false' ''; do
    printf '%s' "$doc" > .delivery-kit/runs/001-demo/progress.json
    run bash "$PROG" validate 001-demo
    [ "$status" -eq 1 ]
    [ "$output" = "progress.sh: .delivery-kit/runs/001-demo/progress.json is not valid JSON" ]
  done
}

@test "validate names the first fault when two rules are broken at once" {
  begun
  sf=.delivery-kit/runs/001-demo/progress.json
  cp "$sf" good.json
  jq 'del(.artifacts) | del(.gates)' good.json > "$sf"
  run bash "$PROG" validate 001-demo
  [ "$output" = "progress.sh: $sf is missing required key 'gates'" ]
  jq '.completed_phases = "x" | .current_phase = "ZZZ"' good.json > "$sf"
  run bash "$PROG" validate 001-demo
  [ "$output" = "progress.sh: $sf: completed_phases must be an array" ]
}

@test "validate prints a current_phase that is not a string as jq prints it" {
  begun
  sf=.delivery-kit/runs/001-demo/progress.json
  jq '.current_phase = 5' "$sf" > t.json
  mv t.json "$sf"
  run bash "$PROG" validate 001-demo
  [ "$status" -eq 1 ]
  [ "$output" = "progress.sh: $sf: current_phase '5' is not a phase this pipeline knows" ]
  jq '.current_phase = null' "$sf" > t.json
  mv t.json "$sf"
  run bash "$PROG" validate 001-demo
  [ "$output" = "progress.sh: $sf: current_phase '' is not a phase this pipeline knows" ]
}

@test "validate spawns ONE jq process on a valid state file" {
  # The point of the one program: a jq that cannot run it would fall back to
  # the per-check form and stay green everywhere else, only slower. A shim on
  # PATH counts the processes, and the count is the assertion.
  begun
  real="$(command -v jq)"
  mkdir -p shim
  printf '#!/usr/bin/env bash\nprintf x >> "%s/jq.log"\nexec "%s" "$@"\n' "$PWD" "$real" > shim/jq
  chmod +x shim/jq
  : > jq.log
  PATH="$PWD/shim:$PATH" run bash "$PROG" validate 001-demo
  [ "$status" -eq 0 ]
  [ "$(cat jq.log)" = "x" ]
  # And the shim is live: the fallback a two-document file takes counts more.
  sf=.delivery-kit/runs/001-demo/progress.json
  jq -c . "$sf" > two.json; jq -c . "$sf" >> two.json; mv two.json "$sf"
  : > jq.log
  PATH="$PWD/shim:$PATH" run bash "$PROG" validate 001-demo
  [ "$(wc -c < jq.log)" -gt 1 ]
}

# --- review 4 of PR #68 -------------------------------------------------------

@test "a copy of progress.sh without hidden-chars.sh beside it stops, saying so and naming no path" {
  # Review 4, minor: the script sources hidden-chars.sh from its own folder.
  # A copy made without it failed every subcommand with bash's own error,
  # which names the copy's full path (a user name in a log someone pastes).
  local lone="$BATS_TEST_TMPDIR/lone"
  mkdir -p "$lone"
  cp "$PROG" "$lone/progress.sh"
  run --separate-stderr bash "$lone/progress.sh" validate 001-demo
  [ "$status" -eq 1 ]
  [ "$stderr" = 'progress.sh: hidden-chars.sh is missing beside progress.sh' ] \
    || { echo "stderr: $stderr"; false; }
  [ -z "$output" ]
}

@test "a scratch-file name inherited from the environment is never removed on exit" {
  # Review 4, minor: the EXIT trap removes each scratch file this process
  # made. A name the caller's environment already held is not one of them:
  # `TR_MSG=<file> progress.sh validate no-such-run` removed the file. All
  # five names, and the lock's (an empty folder, which rmdir removes), in
  # one call.
  local n f
  for n in SK_SCRATCH TEXT_COPY TR_MSG TR_ERR SHOW_MSG; do printf 'keep\n' > "$WORK/$n.keep"; done
  mkdir "$WORK/STATE_LOCK.keep"
  run --separate-stderr env SK_SCRATCH="$WORK/SK_SCRATCH.keep" TEXT_COPY="$WORK/TEXT_COPY.keep" \
    TR_MSG="$WORK/TR_MSG.keep" TR_ERR="$WORK/TR_ERR.keep" SHOW_MSG="$WORK/SHOW_MSG.keep" \
    STATE_LOCK="$WORK/STATE_LOCK.keep" bash "$PROG" validate no-such-run
  [ "$status" -eq 1 ]
  [ "$stderr" = 'progress.sh: no state file at .delivery-kit/runs/no-such-run/progress.json' ] \
    || { echo "stderr: $stderr"; false; }
  for n in SK_SCRATCH TEXT_COPY TR_MSG TR_ERR SHOW_MSG; do
    f="$WORK/$n.keep"
    [ "$(cat "$f" 2>/dev/null)" = keep ] || { echo "the file named by an inherited $n was removed"; false; }
  done
  [ -d "$WORK/STATE_LOCK.keep" ] || { echo "the folder named by an inherited STATE_LOCK was removed"; false; }
}

# ---------------------------------------------------------------------------
# abandon and get.
# ---------------------------------------------------------------------------

# The skill's abandon keeps the state file, so before this command a run the
# owner abandoned read as live for ever. abandon records a terminal marker
# beside the phase the run stopped at, keeps every other key, and releases
# the repository lock this run holds.
@test "abandon marks the run, keeps the state file and its phase, and releases its own lock" {
  local sf=.delivery-kit/runs/001-demo/progress.json
  begun
  bash "$PROG" phase-start 001-demo F
  bash "$PROG" lock-take 001-demo session-one
  jq 'del(.abandoned)' "$sf" > before.json
  run --separate-stderr bash "$PROG" abandon 001-demo
  [ "$status" -eq 0 ] || { echo "$stderr"; false; }
  [ -z "$output" ]
  [[ "$stderr" == *"released the repository lock"* ]] || false
  [ ! -e .delivery-kit/lock ]
  jq -e '.abandoned | type == "object" and (.at | type) == "string" and .phase == "F"' "$sf" > /dev/null
  [ "$(jq -r .current_phase "$sf" | tr -d '\r')" = F ]
  # Nothing but the marker changed.
  [ "$(jq -c 'del(.abandoned)' "$sf")" = "$(jq -c . before.json)" ]
  bash "$PROG" validate 001-demo
}

@test "abandon twice keeps the first record; a DONE run is refused; another run's lock stands" {
  local sf=.delivery-kit/runs/001-demo/progress.json at
  begun
  bash "$PROG" init 002-other b main web
  bash "$PROG" lock-take 002-other session-two
  bash "$PROG" abandon 001-demo
  at="$(jq -r .abandoned.at "$sf")"
  [ "$(jq -r .feature .delivery-kit/lock | tr -d '\r')" = 002-other ]
  run bash "$PROG" abandon 001-demo
  [ "$status" -eq 0 ]
  [[ "$output" == *"already abandoned"* ]] || false
  [ "$(jq -r .abandoned.at "$sf")" = "$at" ]
  [ "$(jq -r .feature .delivery-kit/lock | tr -d '\r')" = 002-other ]
  bash "$PROG" phase-start 002-other DONE
  run bash "$PROG" abandon 002-other
  [ "$status" -ne 0 ]
  [[ "$output" == *"002-other is DONE"* ]] || false
  jq -e 'has("abandoned") | not' .delivery-kit/runs/002-other/progress.json > /dev/null
  run bash "$PROG" abandon 003-none
  [ "$status" -ne 0 ]
  [[ "$output" == *"no state file"* ]] || false
}

# An abandoned run is not live, so a lock it still holds is stale — the
# shape a crash between abandon's two steps leaves.
@test "a lock held by an abandoned run is stale to lock-take" {
  begun
  bash "$PROG" init 002-other b main web
  bash "$PROG" lock-take 001-demo session-one
  cp .delivery-kit/lock held.json
  bash "$PROG" abandon 001-demo
  cp held.json .delivery-kit/lock
  run bash "$PROG" lock-take 002-other session-two
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"taking over a stale lock"* ]] || false
  [ "$(jq -r .feature .delivery-kit/lock | tr -d '\r')" = 002-other ]
}

# A state file a 1.4.0 release wrote, with no abandoned key, still validates
# and is still live to lock-take: the marker is additive.
@test "a state file without the marker still validates and its lock is still live" {
  local sf=.delivery-kit/runs/001-demo/progress.json
  mkdir -p .delivery-kit/runs/001-demo .delivery-kit/runs/002-other
  jq -n '{feature: "001-demo", branch: "b", baseBranch: "main", projectType: "web",
    current_phase: "H", completed_phases: ["preflight","A","B"], timestamps: {}, artifacts: {},
    pr_url: "", commits: [], implementer: "", test_baseline: "", last_task: "",
    deferred_ambiguities: [], analyze_changelog: [], config: {}, speckit: {}, capabilities: {}, gates: {}}' > "$sf"
  bash "$PROG" validate 001-demo
  bash "$PROG" lock-take 001-demo session-one
  bash "$PROG" init 002-other b main web
  run bash "$PROG" lock-take 002-other session-two
  [ "$status" -ne 0 ]
  [[ "$output" == *"locked by a live run"* ]] || false
}

# get prints one value through jq -b: a key's string raw, a filter's lines
# with no CR, JSON for anything else. It writes nothing.
@test "get prints a key or a filter's answer with no CR, and writes nothing" {
  local sf=.delivery-kit/runs/001-demo/progress.json
  begun
  bash "$PROG" state-set 001-demo config '{"codeRoots": ["src", "lib"]}'
  cp "$sf" before.json
  bash "$PROG" get 001-demo current_phase > out.txt
  [ "$(cat out.txt)" = preflight ]
  bash "$PROG" get 001-demo '.config.codeRoots[]' > out.txt
  [ "$(LC_ALL=C tr -cd '\r' < out.txt | wc -c | tr -d ' ')" = 0 ] || { echo "get printed a CR"; false; }
  [ "$(cat out.txt)" = "$(printf 'src\nlib')" ]
  bash "$PROG" get 001-demo config > out.txt
  [ "$(LC_ALL=C tr -cd '\r' < out.txt | wc -c | tr -d ' ')" = 0 ] || { echo "get printed a CR for a key"; false; }
  [ "$(jq -c . out.txt)" = '{"codeRoots":["src","lib"]}' ]
  cmp before.json "$sf"
  run bash "$PROG" get 001-demo
  [ "$status" -ne 0 ]
  [[ "$output" == *"usage: get"* ]] || false
  run bash "$PROG" get 001-demo --rawfile
  [ "$status" -ne 0 ]
  [[ "$output" == *"starts with a dash"* ]] || false
  # A single dash too: a guard on "--" alone would let -r reach jq.
  run bash "$PROG" get 001-demo -r
  [ "$status" -ne 0 ]
  [[ "$output" == *"'-r' starts with a dash"* ]] || false
}

# board is pipeline:status's phase board. The skill used to keep its own
# copy of the phase list, which nothing tied to PHASES; the rows come from
# the script now, so the expected list here is read from the script too.
@test "board lists every phase of PHASES but DONE, in order, each done, current or pending" {
  local sf=.delivery-kit/runs/001-demo/progress.json want got
  want="$(awk -F'"' '/^PHASES="/ { print $2; exit }' "$PROG")"
  [[ $want == " preflight "*" C.5 "*" H.7 "*" O DONE " ]] || { echo "PHASES did not parse: '$want'"; false; }
  bash "$PROG" init 001-demo b main web
  bash "$PROG" phase-done 001-demo preflight
  bash "$PROG" phase-start 001-demo A
  bash "$PROG" phase-done 001-demo A
  bash "$PROG" phase-start 001-demo B
  cp "$sf" before.json
  bash "$PROG" board 001-demo > out.json
  [ "$(LC_ALL=C tr -cd '\r' < out.json | wc -c | tr -d ' ')" = 0 ] || { echo "board printed a CR"; false; }
  got="$(jq -r '[.board[].phase] | join(" ")' out.json)"
  [ " $got DONE " = "$want" ] || { echo "board rows: $got"; false; }
  [ "$(jq -r '[.board[].state] | .[0:4] | join(" ")' out.json)" = "done done current pending" ]
  [ "$(jq -r '[.board[] | select(.state != "pending")] | length' out.json)" = 3 ]
  jq -e '.feature == "001-demo" and .current_phase == "B" and .lock == null' out.json > /dev/null
  cmp before.json "$sf"
  [ ! -e .delivery-kit/lock ] && [ ! -e .delivery-kit/lock.lock ]
  run bash "$PROG" board 001-demo extra
  [ "$status" -ne 0 ]
  [[ "$output" == *"usage: board <feature>"* ]] || false
}

# A resume re-enters current_phase, so the phase it names is current even
# when it is also completed: a run re-entered with --from, or stopped between
# phase-done and the next phase-start.
@test "board marks the current phase current even when it is also completed" {
  begun
  bash "$PROG" phase-start 001-demo F
  bash "$PROG" phase-done 001-demo F
  bash "$PROG" phase-done 001-demo G
  bash "$PROG" board 001-demo > out.json
  [ "$(jq -r '.board[] | select(.phase == "F") | .state' out.json)" = current ]
  [ "$(jq -r '.board[] | select(.phase == "G") | .state' out.json)" = done ]
  [ "$(jq -r '[.board[] | select(.state == "current")] | length' out.json)" = 1 ]
  # A finished run: DONE is no row, so no row is current.
  bash "$PROG" phase-start 001-demo DONE
  bash "$PROG" board 001-demo > out.json
  [ "$(jq -r '[.board[] | select(.state == "current")] | length' out.json)" = 0 ]
  [ "$(jq -r '.board[] | select(.phase == "F") | .state' out.json)" = done ]
}

# The status skill reports who holds the repository lock, and board judges
# a lock stale by lock-take's own rule (lock_holder_run): in the two tests
# after this one, each verdict is checked against what lock-take then does
# with that same lock.
@test "board reports the lock's holder, session and time, with real booleans" {
  begun
  bash "$PROG" lock-take 001-demo session-one
  cp .delivery-kit/lock lock.before
  bash "$PROG" board 001-demo > out.json
  jq -e '.lock.feature == "001-demo" and .lock.session == "session-one" and (.lock.taken_at | type == "string" and length == 20 and endswith("Z"))' out.json > /dev/null \
    || { echo "lock: $(jq -c .lock out.json)"; false; }
  jq -e '.lock.readable == true and .lock.holder_run == "live" and .lock.stale == false and .lock.this_run == true' out.json > /dev/null
  for k in readable stale this_run; do
    jq -e --arg k "$k" '.lock[$k] | type == "boolean"' out.json > /dev/null || { echo "lock.$k is not a boolean"; false; }
  done
  cmp lock.before .delivery-kit/lock
  [ ! -e .delivery-kit/lock.lock ]
}

# board_vs_lock_take <holder:holder_run:stale>... — for each shape, a lock
# naming that holder: board's verdict, then what lock-take does with it.
board_vs_lock_take() {
  local h want
  for h in "$@"; do
    want="${h#*:}"
    printf '{"feature":"%s","session":"s-%s","taken_at":"t"}\n' "${h%%:*}" "${h%%:*}" > .delivery-kit/lock
    bash "$PROG" board 001-demo > out.json
    jq -e --arg f "${h%%:*}" --arg r "${want%%:*}" --argjson s "${want#*:}" \
      '.lock.feature == $f and .lock.session == ("s-" + $f) and .lock.holder_run == $r and .lock.stale == $s and .lock.this_run == false' out.json > /dev/null \
      || { echo "$h: $(jq -c .lock out.json)"; false; }
    run bash "$PROG" lock-take 001-demo session-two
    if [ "${want#*:}" = true ]; then
      [ "$status" -eq 0 ] || { echo "board said stale, lock-take refused: $h: $output"; false; }
      [[ "$output" == *"taking over a stale lock"* ]] || false
    else
      [ "$status" -ne 0 ] || { echo "board said not stale, lock-take took it: $h"; false; }
      [[ "$output" == *"locked by a live run"* ]] || false
    fi
  done
}

# Split in two only for time: on a loaded Windows machine one test of all
# five shapes ran past the 60 s limit (measured twice).
@test "board calls a lock stale when lock-take takes it over: no state file, DONE, abandoned" {
  begun
  bash "$PROG" init 002-done b main web
  bash "$PROG" phase-start 002-done DONE
  bash "$PROG" init 002-ab b main web
  bash "$PROG" abandon 002-ab 2> /dev/null
  board_vs_lock_take 002-gone:missing:true 002-done:done:true 002-ab:abandoned:true
}

@test "board calls a lock not stale when lock-take refuses it: a live run, an unreadable state file" {
  begun
  bash "$PROG" init 002-live b main web
  mkdir -p .delivery-kit/runs/002-bad
  printf 'not json' > .delivery-kit/runs/002-bad/progress.json
  board_vs_lock_take 002-live:live:false 002-bad:unreadable:false
}

# A lock board cannot parse is reported, not a reason to stop: the status
# skill says so rather than guess its holder. Its stale verdict is still
# lock-take's, checked here against what lock-take then does: a file it
# cannot parse names no holder and is taken over; a directory at the path
# is never judged by lock-take, whose claim then fails, so it is not stale.
@test "board reports a lock it cannot read as unreadable, and stale as lock-take would" {
  begun
  printf 'not json' > .delivery-kit/lock
  bash "$PROG" board 001-demo > out.json
  jq -e '.lock == {feature: null, session: null, taken_at: null, readable: false, holder_run: "missing", stale: true, this_run: false, this_session: null}' out.json > /dev/null \
    || { echo "lock: $(jq -c .lock out.json)"; false; }
  run bash "$PROG" lock-take 001-demo session-two
  [ "$status" -eq 0 ] || { echo "board said stale, lock-take refused: $output"; false; }
  printf '{"feature":"001-demo"}{"feature":"001-demo"}' > .delivery-kit/lock
  bash "$PROG" board 001-demo > out.json
  jq -e '.lock.readable == false and .lock.feature == null and .lock.stale == true' out.json > /dev/null \
    || { echo "two documents: $(jq -c .lock out.json)"; false; }
  run bash "$PROG" lock-take 001-demo session-two
  [ "$status" -eq 0 ] || { echo "board said stale, lock-take refused two documents: $output"; false; }
  rm .delivery-kit/lock
  mkdir .delivery-kit/lock
  bash "$PROG" board 001-demo > out.json
  jq -e '.lock.readable == false and .lock.stale == false and (.lock.stale | type == "boolean")' out.json > /dev/null \
    || { echo "a directory: $(jq -c .lock out.json)"; false; }
  run bash "$PROG" lock-take 001-demo session-two
  [ "$status" -ne 0 ] || { echo "board said not stale, lock-take claimed past a directory"; false; }
  [[ "$output" == *"lost the lock race"* ]] || { echo "$output"; false; }
  [ -d .delivery-kit/lock ] && [ ! -e .delivery-kit/lock.lock ]
}

# board never takes a lock: neither the repository lock's guard nor the
# state file's. Each guard is held here, fresh, by this test, and one try is
# all a lock attempt gets, so a board that tried to take either would fail
# at once. Checking only that no guard is left after board proves nothing:
# the exit trap removes a guard board took itself.
@test "board takes no lock: it runs while both guards are held, and leaves them" {
  local sf=.delivery-kit/runs/001-demo/progress.json
  begun
  bash "$PROG" lock-take 001-demo session-one
  mkdir .delivery-kit/lock.lock "$sf.lock"
  run env PROGRESS_LOCK_TRIES=0 bash "$PROG" board 001-demo
  [ "$status" -eq 0 ] || { echo "board waited on a guard: $output"; false; }
  [[ "$output" != *"locked by another write"* ]] || false
  [ -d .delivery-kit/lock.lock ] && [ -d "$sf.lock" ] || { echo "board removed a guard it does not hold"; false; }
  # The control: the same guard, one try, stops a command that does lock.
  run env PROGRESS_LOCK_TRIES=0 bash "$PROG" lock-release 001-demo
  [ "$status" -ne 0 ] && [[ "$output" == *"locked by another write"* ]] \
    || { echo "the control did not stop on the held guard: $output"; false; }
  rmdir .delivery-kit/lock.lock "$sf.lock"
}

# The metrics file used to exist only if the orchestrator remembered to run
# metrics; runs were measured without one. init makes it, on a fresh run
# and on a resume where it is missing, and leaves one that exists alone: the
# keys the orchestrator added there are kept. init's stdout is still its
# path alone.
@test "init makes the metrics file when it is absent and leaves an existing one alone" {
  local M=.delivery-kit/runs/001-demo/pipeline-run.json
  run --separate-stderr bash "$PROG" init 001-demo b main web
  [ "$status" -eq 0 ]
  [ "$output" = ".delivery-kit/runs/001-demo/progress.json" ]
  [ -f "$M" ] || { echo "init made no metrics file"; false; }
  jq -e '.feature == "001-demo" and .current_phase == "preflight" and .commits.total == 0' "$M" > /dev/null
  # A resume leaves an existing file alone, the keys the orchestrator added
  # with it: init does not rewrite it, even after the state moved on.
  jq '.agents_dispatched = {F: 3}' "$M" > t.json; mv t.json "$M"
  cp "$M" kept.json
  bash "$PROG" phase-start 001-demo C
  run --separate-stderr bash "$PROG" init 001-demo b main web
  [ "$status" -eq 0 ]
  [ "$output" = ".delivery-kit/runs/001-demo/progress.json" ]
  cmp kept.json "$M"
  # A resume that finds none makes one.
  rm "$M"
  bash "$PROG" phase-start 001-demo D
  bash "$PROG" init 001-demo b main web > /dev/null
  jq -e '.current_phase == "D"' "$M" > /dev/null
  # One it cannot read does not stop init, and is not overwritten by it.
  printf '[1]' > "$M"
  run --separate-stderr bash "$PROG" init 001-demo b main web
  [ "$status" -eq 0 ]
  [ "$(cat "$M")" = '[1]' ]
}

# --- review of the hardening lane ----------------------------------------------

# abandon is terminal. Before this, init, lock-take and phase-start accepted
# an abandoned run, and while it worked again its lock read as stale, so a
# second run's lock-take took the repository mid-phase. Each command that
# would resume it refuses it by name; the read-only commands, metrics and
# abandon itself still work.
@test "an abandoned run is refused by name by every command but the read-only ones" {
  local sf=.delivery-kit/runs/001-demo/progress.json c list ok n=0
  begun
  bash "$PROG" phase-start 001-demo F
  bash "$PROG" lock-take 001-demo session-one
  bash "$PROG" abandon 001-demo 2> /dev/null
  [ ! -e .delivery-kit/lock ]
  cp "$sf" before.json
  # The commands that still work on an abandoned run, written here as the
  # contract: they read it, refresh its metrics, mark it again, or release
  # a lock; tap-check and report-check read a result, never a run; rules
  # and notice read the plugin; where says where it ended, follow-ups lists
  # the runs that reached DONE, and follow-up-show reads; suite-base's start
  # refuses an abandoned run itself, and its wait may stop a base suite
  # runner the abandoned run left (feature 053). Every other command the
  # usage line lists is refused — a command added later included, since the
  # list is read from the script's usage.
  ok=" read validate get board metrics abandon lock-release piece-next show-message guide commit-list pending pending-check suite-key suite-record suite-lookup suite-base tap-check report-check rules where notice summary follow-ups follow-up-show "
  run bash "$PROG"
  list="${output#*<}"; list="${list%%>*}"
  [[ "|$list|" == *"|init|"* && "|$list|" == *"|state-set|"* && "|$list|" == *"|get|"* ]] \
    || { echo "the usage list did not parse: $list"; false; }
  for c in ${list//|/ }; do
    case "$ok" in *" $c "*) continue ;; esac
    run bash "$PROG" "$c" 001-demo x y z
    # question is refused like the rest, and exits 0: a clock stops no run.
    { [ "$status" -ne 0 ] || [ "$c" = question ]; } || { echo "$c ran on an abandoned run"; false; }
    [[ "$output" == *"run '001-demo' was abandoned: an abandoned run is ended, and $c is refused on it"* ]] \
      || { echo "$c: $output"; false; }
    n=$((n + 1))
  done
  [ "$n" -ge 10 ] || { echo "only $n commands were refused"; false; }
  # The real shapes that resumed one before: each refused, nothing written.
  for c in "init 001-demo b main web" "from-validate 001-demo F" "lock-take 001-demo session-two" "phase-start 001-demo G" "phase-done 001-demo F" "state-set 001-demo gates C \"x\""; do
    # shellcheck disable=SC2086 # the command line is split into words on purpose
    eval "run bash \"\$PROG\" $c"
    [ "$status" -ne 0 ] || { echo "accepted an abandoned run: $c"; false; }
    [[ "$output" == *"run '001-demo' was abandoned"* ]] || { echo "$c: $output"; false; }
  done
  [ ! -e .delivery-kit/lock ] || { echo "lock-take took the lock for an abandoned run"; false; }
  cmp before.json "$sf"
  for c in $ok; do
    run bash "$PROG" "$c" 001-demo
    [[ "$output" != *"was abandoned: an abandoned run is ended"* ]] || { echo "$c was refused: $output"; false; }
  done
  bash "$PROG" validate 001-demo
  bash "$PROG" read 001-demo > /dev/null
  [ "$(bash "$PROG" get 001-demo current_phase)" = F ]
  bash "$PROG" metrics 001-demo > /dev/null
  run bash "$PROG" abandon 001-demo
  [ "$status" -eq 0 ]
  [[ "$output" == *"already abandoned"* ]] || false
}

# The guard on jq -b is a probe, and a test of the probe alone cannot see a
# literal -b put back at a site the commands above never reach. So the text
# is held: no jq in pipeline/scripts is passed -b except by the probe.
@test "no script passes jq a literal -b outside the probe" {
  local f hits n=0
  for f in "$ROOT"/pipeline/scripts/*.sh; do
    n=$((n + 1))
    hits="$(awk '/^[[:space:]]*#/ { next } /jq_b_probe\(\)/ { next }
      /(^|[^A-Za-z_])jq[[:space:]]/ && / -b([[:space:]]|$)/ { print FILENAME ":" FNR ": " $0 }' "$f")"
    [ -z "$hits" ] || { echo "$hits"; false; }
  done
  [ "$n" -ge 2 ] || { echo "no scripts were read"; false; }
  # A name can carry it too: only the two that ask jq may set one to -b.
  hits="$(awk '/^[[:space:]]*#/ { next } /^[a-z_]+\(\)/ { f = $1 } /=-b/ && f != "jq_b_probe()" && f != "jq_first()" { print FILENAME ":" FNR ": " $0 }' "$ROOT"/pipeline/scripts/*.sh)"
  [ -z "$hits" ] || { echo "$hits"; false; }
  # Positive control: the same rule finds a literal -b in a line shaped like one.
  printf '  v="$(jq -b -r "$@")"\n' > probe.sh
  [ -n "$(awk '/(^|[^A-Za-z_])jq[[:space:]]/ && / -b([[:space:]]|$)/' probe.sh)" ]
}

# An empty or blank state file is not JSON, on every jq: jq 1.6's -e exits
# 0 on an empty file, which read as "current_phase ''".
@test "an empty or blank state file is named not valid JSON" {
  local sf=.delivery-kit/runs/001-demo/progress.json
  mkdir -p .delivery-kit/runs/001-demo
  for body in '' ' ' "$(printf '\n\t\r\n')"; do
    printf '%s' "$body" > "$sf"
    run bash "$PROG" validate 001-demo
    [ "$status" -ne 0 ]
    [[ "$output" == *"progress.json is not valid JSON"* ]] || { echo "$output"; false; }
  done
}

# abandon's own release of the lock happens under the guard, as
# lock-release's does: under a held guard it waits, refuses and leaves the
# lock as it was. The marker, written first, stands, and a second abandon
# finishes the release.
@test "abandon waits for the lock guard before it releases the lock, then refuses and changes nothing" {
  begun
  bash "$PROG" lock-take 001-demo session-one
  cp .delivery-kit/lock mine.json
  mkdir .delivery-kit/lock.lock
  PROGRESS_LOCK_TRIES=2 run bash "$PROG" abandon 001-demo
  [ "$status" -ne 0 ] || { echo "abandon released the lock past a held guard"; false; }
  [[ "$output" == *"is locked by another write"* ]] || { echo "$output"; false; }
  cmp mine.json .delivery-kit/lock
  rmdir .delivery-kit/lock.lock
  bash "$PROG" abandon 001-demo 2> /dev/null
  [ ! -e .delivery-kit/lock ]
}

# The race, forced. A jq shim sleeps after it answers lock-take's read of the
# holder, longer for each taker, so without the guard all three read the one
# stale lock, then each removes the last one's new lock and claims its own:
# three winners, every time. With the guard each read waits its turn.
@test "takers delayed between reading a stale lock and claiming it: still exactly one wins" {
  local f pids=() wins=0 winner='' i real
  real="$(command -v jq)"
  mkdir -p shim
  printf '%s\n' '#!/usr/bin/env bash' \
    "\"$real\" \"\$@\"; rc=\$?" \
    "case \"\$*\" in *'.feature // empty'*) sleep \"\${TAKER_DELAY:-0}\" ;; esac" \
    'exit "$rc"' > shim/jq
  chmod +x shim/jq
  for f in 001-a 002-b 003-c; do bash "$PROG" init "$f" b main web > /dev/null; done
  jq -n '{feature: "ghost", session: "dead", taken_at: "2026-01-01T00:00:00Z"}' > .delivery-kit/lock
  i=1
  for f in 001-a 002-b 003-c; do
    PATH="$PWD/shim:$PATH" TAKER_DELAY="$i" PROGRESS_LOCK_TRIES=600 \
      bash "$PROG" lock-take "$f" "s-$f" > /dev/null 2> "err-$f.txt" &
    pids+=("$!")
    i=$((i + 1))
  done
  i=0
  for f in 001-a 002-b 003-c; do
    if wait "${pids[$i]}"; then wins=$((wins + 1)); winner="$f"; fi
    i=$((i + 1))
  done
  [ "$wins" -eq 1 ] || { echo "$wins takers won"; cat err-*.txt; false; }
  [ "$(jq -r .feature .delivery-kit/lock | tr -d '\r')" = "$winner" ]
  [ ! -e .delivery-kit/lock.lock ]
}

# The rule for "is this run ended" lives in progress.sh and, copied, in
# preflight.sh. The two lines are held equal here, and the rule's edges are
# driven: abandoned false or null is a live run; any other value ends it.
@test "the run-end rule is one line in both scripts, and abandoned false or null is live" {
  local a b v sf=.delivery-kit/runs/001-demo/progress.json
  a="$(grep -- "^RUN_END_JQ=" "$PROG")"
  b="$(grep -- "^RUN_END_JQ=" "$ROOT/pipeline/scripts/preflight.sh")"
  [ -n "$a" ] && [ "$a" = "$b" ] || { printf 'the two copies differ:\n%s\n%s\n' "$a" "$b"; false; }
  bash "$PROG" init 001-demo b main web
  bash "$PROG" init 002-other b main web
  for v in false null; do
    jq --argjson v "$v" '.abandoned = $v' "$sf" > t.json; mv t.json "$sf"
    bash "$PROG" phase-start 001-demo B || { echo "abandoned: $v was refused"; false; }
    rm -f .delivery-kit/lock
    bash "$PROG" lock-take 001-demo session-one
    run bash "$PROG" lock-take 002-other session-two
    [ "$status" -ne 0 ] || { echo "abandoned: $v made the lock stale"; false; }
    [[ "$output" == *"locked by a live run"* ]] || { echo "$output"; false; }
  done
  jq '.abandoned = true' "$sf" > t.json; mv t.json "$sf"
  run bash "$PROG" lock-take 002-other session-two
  [ "$status" -eq 0 ] || { echo "abandoned: true left the lock live: $output"; false; }
}

# jq 1.6, the apt default on Ubuntu 22.04 and Debian 12, refuses -b off
# Windows. A shim first on PATH refuses -b as it does and passes everything
# else through: every command still works, because -b is probed, never
# assumed. The shim's log proves the probe met the refusal.
@test "a jq that refuses -b still runs init, every state write, get, lock-take and metrics" {
  local real sf=.delivery-kit/runs/001-demo/progress.json
  real="$(command -v jq)"
  mkdir -p shim
  printf '%s\n' '#!/usr/bin/env bash' \
    'for a in "$@"; do case "$a" in -b|--binary) printf x >> "'"$PWD"'/refused.log"; echo "jq: Unknown option: $a" >&2; exit 2 ;; esac; done' \
    "exec \"$real\" \"\$@\"" > shim/jq
  chmod +x shim/jq
  : > refused.log
  PATH="$PWD/shim:$PATH" bash "$PROG" init 001-demo b main web > /dev/null
  PATH="$PWD/shim:$PATH" bash "$PROG" phase-start 001-demo B
  PATH="$PWD/shim:$PATH" bash "$PROG" phase-done 001-demo B
  PATH="$PWD/shim:$PATH" bash "$PROG" commit-add 001-demo tests 0123456789abcdef0123456789abcdef01234567 "" ""
  PATH="$PWD/shim:$PATH" bash "$PROG" state-set 001-demo gates C '"x"'
  [ "$(PATH="$PWD/shim:$PATH" bash "$PROG" get 001-demo '.gates.C')" = x ]
  PATH="$PWD/shim:$PATH" bash "$PROG" lock-take 001-demo session-one
  PATH="$PWD/shim:$PATH" bash "$PROG" metrics 001-demo > /dev/null
  PATH="$PWD/shim:$PATH" bash "$PROG" board 001-demo > board.json
  jq -e '.current_phase == "B" and .lock.feature == "001-demo"' board.json > /dev/null
  bash "$PROG" validate 001-demo
  jq -e '.current_phase == "B" and .completed_phases == ["B"] and (.commits | length) == 1 and .gates.C == "x"' "$sf" > /dev/null
  [ -s refused.log ] || { echo "the shim never saw -b: it proved nothing"; false; }
  # The first jq of a command is the one that is refused, and it asks whether
  # the run was abandoned: that is asked again, never passed over.
  PATH="$PWD/shim:$PATH" bash "$PROG" abandon 001-demo 2> /dev/null
  PATH="$PWD/shim:$PATH" run bash "$PROG" phase-start 001-demo C
  [ "$status" -eq 1 ]
  [[ "$output" == *"run '001-demo' was abandoned"* ]] || { echo "$output"; false; }
}

# Glob characters are names, never patterns: a compare that globbed would
# accept each of these.
@test "a phase name holding a glob character is refused" {
  local p
  begun
  for p in '*' '?' '[A]' 'C*'; do
    run bash "$PROG" phase-start 001-demo "$p"
    [ "$status" -ne 0 ] || { echo "phase-start accepted '$p'"; false; }
    [[ "$output" == *"unknown phase '$p'"* ]] || { echo "phase-start '$p': $output"; false; }
  done
}

@test "an empty feature name and one ending in a dot are refused, each by its own message" {
  run bash "$PROG" init '' b main web
  [ "$status" -ne 0 ]
  [[ "$output" == *"feature name '' — letters of any language, digits, dot, dash, underscore only"* ]] || { echo "$output"; false; }
  run bash "$PROG" init a. b main web
  [ "$status" -ne 0 ]
  [[ "$output" == *"feature name 'a.' ends with a dot"* ]] || { echo "$output"; false; }
  [ ! -e .delivery-kit ]
  run bash "$PROG" init .hidden b main web
  [ "$status" -eq 0 ]
}

# Feature 058: state-set takes its JSON from a file, so a value from a tracked
# file never goes through a shell. The checks after the read are the inline
# form's: the tests below pin the ones a file could get around.
@test "state-set --json-file stores a whole key and a sub-key, byte-exact, and no shell reads it" {
  local sf=.delivery-kit/runs/001-demo/progress.json want
  begun
  # The bytes are written by printf, so this test types the value once only.
  printf '%s\n' '["Task: it'"'"'s $(touch marker) `touch marker2`"]' > list.json
  bash "$PROG" state-set 001-demo config commitTrailers --json-file list.json
  want="$(jq -c . list.json)"
  [ "$(jq -c '.config.commitTrailers' "$sf")" = "$want" ] || { jq -c '.config' "$sf"; false; }
  [ ! -e marker ]
  [ ! -e marker2 ]
  printf '%s\n' '{"planFile":"it'"'"'s.md","commitTrailers":[]}' > whole.json
  bash "$PROG" state-set 001-demo config --json-file whole.json
  [ "$(jq -c '.config' "$sf")" = '{"planFile":"it'"'"'s.md","commitTrailers":[]}' ]
  # A leading dash is a path, never a flag to jq.
  printf '"x"\n' > ./-dash.json
  bash "$PROG" state-set 001-demo test_baseline --json-file -dash.json
  [ "$(jq -r '.test_baseline' "$sf")" = x ]
  # A sub-key write through a file and through the inline form store the same.
  printf '"y"\n' > y.json
  bash "$PROG" state-set 001-demo gates C --json-file y.json
  cp "$sf" by-file.json
  bash "$PROG" state-set 001-demo gates C '"y"'
  cmp by-file.json "$sf"
}

@test "state-set --json-file refuses what is not one JSON document, writes nothing, prints no content" {
  local sf=.delivery-kit/runs/001-demo/progress.json bad want
  begun
  cp "$sf" before.json
  mkdir folder
  : > empty.json
  printf '"SECRETWORD" "SECRETWORD"\n' > two.json
  printf '{"a": SECRETWORD\n' > broken.json
  for bad in missing.json folder empty.json two.json broken.json; do
    run --separate-stderr bash "$PROG" state-set 001-demo config --json-file "$bad"
    [ "$status" -eq 1 ] || { echo "$bad: status $status"; false; }
    [ -z "$output" ] || { echo "$bad: stdout: $output"; false; }
    # The whole line: bash's own redirect error also names the path.
    case "$bad" in
      missing.json|folder) want="progress.sh: no readable file at $bad" ;;
      *) want="progress.sh: $bad does not hold one JSON document" ;;
    esac
    [ "$stderr" = "$want" ] || { echo "$bad: stderr: $stderr"; false; }
    cmp before.json "$sf"
  done
}

@test "state-set --json-file with no path, or an empty one, is a usage fault" {
  # Mutation: read the flag as the inline value, and these are JSON faults.
  local sf=.delivery-kit/runs/001-demo/progress.json
  local want='progress.sh: usage: state-set <feature> <key> [<sub-key>] <json> | --json-file <path>'
  begun
  cp "$sf" before.json
  run --separate-stderr bash "$PROG" state-set 001-demo config --json-file
  [ "$status" -eq 1 ]
  [ "$stderr" = "$want" ] || { echo "$stderr"; false; }
  run --separate-stderr bash "$PROG" state-set 001-demo config --json-file ""
  [ "$status" -eq 1 ]
  [ "$stderr" = "$want" ] || { echo "$stderr"; false; }
  run --separate-stderr bash "$PROG" state-set 001-demo config sub --json-file
  [ "$status" -eq 1 ]
  [ "$stderr" = "$want" ] || { echo "$stderr"; false; }
  run --separate-stderr bash "$PROG" state-set 001-demo config sub --json-file ""
  [ "$status" -eq 1 ]
  [ "$stderr" = "$want" ] || { echo "$stderr"; false; }
  cmp before.json "$sf"
}

@test "state-set --json-file refuses an empty sub-key" {
  # Mutation: drop the check, and the value lands under an empty name.
  local sf=.delivery-kit/runs/001-demo/progress.json
  begun
  cp "$sf" before.json
  printf '"x"\n' > x.json
  run --separate-stderr bash "$PROG" state-set 001-demo config '' --json-file x.json
  [ "$status" -eq 1 ]
  [ "$stderr" = 'progress.sh: the sub-key is empty' ] || { echo "$stderr"; false; }
  cmp before.json "$sf"
}

@test "state-set --json-file stores a 300 KB test_baseline, past one argument's limit, byte-exact" {
  # A verbose suite's baseline passes Linux's 128 KiB an argument. Mutation:
  # pass the value to jq as one argument again, and it is refused as too large.
  local sf=.delivery-kit/runs/001-demo/progress.json
  begun
  { printf '"'; head -c 307200 /dev/zero | tr '\0' a; printf '\\nok 1 the end"\n'; } > big.json
  run --separate-stderr bash "$PROG" state-set 001-demo test_baseline --json-file big.json
  [ "$status" -eq 0 ] || { echo "status $status: ${stderr:0:300}"; false; }
  [ -z "$output" ] && [ -z "$stderr" ] || { echo "stdout: ${output:0:200} stderr: ${stderr:0:200}"; false; }
  [ "$(jq -c .test_baseline "$sf")" = "$(jq -c . big.json)" ]
  run bash "$PROG" validate 001-demo
  [ "$status" -eq 0 ]
  # A sub-key write of the same size, and the type check still holds.
  { printf '{"log":'; cat big.json; printf '}\n'; } > obj.json
  bash "$PROG" state-set 001-demo measurements suite --json-file obj.json
  [ "$(jq -c .measurements.suite "$sf")" = "$(jq -c . obj.json)" ]
  cp "$sf" before.json
  run --separate-stderr bash "$PROG" state-set 001-demo test_baseline --json-file obj.json
  [ "$status" -eq 1 ]
  [ "$stderr" = "progress.sh: 'test_baseline' must be a JSON string" ] || { echo "${stderr:0:300}"; false; }
  cmp before.json "$sf"
}

@test "state-set --json-file stores a value past every platform's argument limit, and leaves no copy" {
  # 128 KiB an argument on Linux, 32 KB a command line on Windows, 1 MiB a
  # whole list on macOS, so 2 MiB is over all three. Mutation: pass the value
  # as one argument, and it is refused; keep the copy, and the run directory
  # gains a file.
  local sf=.delivery-kit/runs/001-demo/progress.json
  begun
  ls -A .delivery-kit/runs/001-demo > files.before
  { printf '"SECRETWORD'; head -c 2097152 /dev/zero | tr '\0' a; printf '"\n'; } > big.json
  run --separate-stderr bash "$PROG" state-set 001-demo test_baseline --json-file big.json
  [ "$status" -eq 0 ] || { echo "status $status: ${stderr:0:200}"; false; }
  [ -z "$output" ] && [ -z "$stderr" ] || { echo "stdout: ${output:0:200} stderr: ${stderr:0:200}"; false; }
  [ "$(jq -c .test_baseline "$sf")" = "$(jq -c . big.json)" ]
  ls -A .delivery-kit/runs/001-demo | cmp files.before -
}

@test "state-set --json-file prints a path masked in each refusal" {
  # Mutation: print the path raw in either of the two refusals.
  local sf=.delivery-kit/runs/001-demo/progress.json
  begun
  cp "$sf" before.json
  # A control byte cannot be in a file name on Windows, so a file that exists
  # has a non-ASCII name, and the ESC is on a path that does not exist.
  run --separate-stderr bash "$PROG" state-set 001-demo config --json-file $'a\033[31m.json'
  [ "$status" -eq 1 ]
  [ "$stderr" = 'progress.sh: no readable file at a?[31m.json' ] || { echo "$stderr" | od -c | head -5; false; }
  printf '{"a":\n' > $'a\342\200\256b.json'
  run --separate-stderr bash "$PROG" state-set 001-demo config --json-file $'a\342\200\256b.json'
  [ "$status" -eq 1 ]
  [ "$stderr" = 'progress.sh: a???b.json does not hold one JSON document' ] || { echo "$stderr" | od -c | head -5; false; }
  cmp before.json "$sf"
}

@test "state-set --json-file passes through the same checks as the inline form" {
  local sf=.delivery-kit/runs/001-demo/progress.json
  begun
  cp "$sf" before.json
  # The type check on a whole key.
  printf '["SECRETWORD"]\n' > list.json
  run --separate-stderr bash "$PROG" state-set 001-demo config --json-file list.json
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"'config' must be a JSON object"* ]] || { echo "$stderr"; false; }
  [[ "$stderr" != *SECRETWORD* ]] || { echo "$stderr"; false; }
  # A key it does not own.
  printf '{}\n' > obj.json
  run --separate-stderr bash "$PROG" state-set 001-demo commits --json-file obj.json
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"state-set does not write 'commits'"* ]] || { echo "$stderr"; false; }
  # The gates.pending guard, on a sub-key and on the whole key.
  run --separate-stderr bash "$PROG" state-set 001-demo gates pending --json-file obj.json
  [ "$status" -eq 1 ]
  [[ "$stderr" == *'gates.pending is written only by ask-later and answer'* ]] || { echo "$stderr"; false; }
  printf '{"pending":[]}\n' > forged.json
  run --separate-stderr bash "$PROG" state-set 001-demo gates --json-file forged.json
  [ "$status" -eq 1 ]
  [[ "$stderr" == *'a whole-gates write must keep gates.pending'* ]] || { echo "$stderr"; false; }
  cmp before.json "$sf"
}

@test "state-set keeps the inline form and its usage names the file form" {
  local sf=.delivery-kit/runs/001-demo/progress.json
  begun
  bash "$PROG" state-set 001-demo gates C '"x"'
  [ "$(jq -r '.gates.C' "$sf")" = x ]
  run --separate-stderr bash "$PROG" state-set 001-demo gates C D E
  [ "$status" -eq 1 ]
  [[ "$stderr" == *'usage: state-set <feature> <key> [<sub-key>] <json> | --json-file <path>'* ]] || { echo "$stderr"; false; }
}

# Feature 058: a run's name is also a folder. Letters of any language are legal.
# Mutation: restore the ASCII class in names.sh.
@test "a feature name in any language is a run, and a hidden character or a space is refused" {
  local sf
  bash "$PROG" init '001-الدفع' b main web > /dev/null
  sf='.delivery-kit/runs/001-الدفع/progress.json'
  [ -f "$sf" ]
  [ "$(jq -r .feature "$sf")" = '001-الدفع' ]
  bash "$PROG" phase-start '001-الدفع' B
  [ "$(bash "$PROG" get '001-الدفع' current_phase)" = B ]
  run --separate-stderr bash "$PROG" init '001-ال دفع' b main web
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"feature name '001-ال دفع' — letters of any language, digits, dot, dash, underscore only"* ]] || { echo "$stderr"; false; }
  run --separate-stderr bash "$PROG" init $'a\342\200\256b' b main web
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"feature name 'a???b' — letters of any language"* ]] || { echo "$stderr"; false; }
  run --separate-stderr bash "$PROG" init $'a\377b' b main web
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"feature name 'a?b' — letters of any language"* ]] || { echo "$stderr"; false; }
}

@test "a copy of progress.sh without names.sh beside it stops, saying so and naming no path" {
  local d="$BATS_TEST_TMPDIR/copy"
  mkdir -p "$d"
  cp "$PROG" "$d/progress.sh"
  cp "$ROOT/pipeline/scripts/hidden-chars.sh" "$d/"
  run --separate-stderr bash "$d/progress.sh" read 001-demo
  [ "$status" -eq 1 ]
  [ "$stderr" = 'progress.sh: names.sh is missing beside progress.sh' ] || { echo "$stderr"; false; }
}

# init wrote the state file in place, so a jq that died part way left half a
# file, and every later command stopped on it as not JSON. It now writes a
# temporary file beside it and moves it into place. The shim passes every jq
# call through but init's, where it prints half an object and fails.
# Mutation: write straight to "$sf" again.
@test "init that fails part way leaves no state file, and the next init makes it" {
  local real sf=.delivery-kit/runs/001-demo/progress.json
  real="$(command -v jq)"
  mkdir -p shim
  printf '%s\n' '#!/usr/bin/env bash' \
    "case \"\$*\" in *'current_phase: \"preflight\"'*) printf '{\"feature\": '; exit 1 ;; esac" \
    "exec \"$real\" \"\$@\"" > shim/jq
  chmod +x shim/jq
  PATH="$PWD/shim:$PATH" run bash "$PROG" init 001-demo b main web
  [ "$status" -ne 0 ] || { echo "the shim did not fail init"; false; }
  [ ! -e "$sf" ] || { echo "a broken state file was left:"; cat "$sf"; false; }
  [ -z "$(ls -A .delivery-kit/runs/001-demo)" ] || { ls -A .delivery-kit/runs/001-demo; false; }
  run bash "$PROG" init 001-demo b main web
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  bash "$PROG" validate 001-demo
}

# A guard older than a minute is broken. It was removed in place, by rm and
# rmdir, so two writers that both found it stale could both remove it, and
# the second removed the guard the first had just made; and a guard holding
# any file but owner could never be removed, so every write waited, then
# stopped. It is now renamed aside to a name of this writer's own, one
# atomic step only one writer can win, and removed there. A race test would
# be flaky; this tests the rename: a stale guard with a stray file in it.
# Mutation: break the guard with lock_remove "$l" in place again.
@test "a stale guard is moved aside and removed, even one holding a stray file" {
  begun
  mkdir .delivery-kit/runs/001-demo/progress.json.lock
  printf '1\n' > .delivery-kit/runs/001-demo/progress.json.lock/owner
  printf 'x\n' > .delivery-kit/runs/001-demo/progress.json.lock/stray
  touch -t 202001010000 .delivery-kit/runs/001-demo/progress.json.lock
  PROGRESS_LOCK_TRIES=2 run bash "$PROG" phase-start 001-demo B
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"broke a stale lock"* ]] || { echo "$output"; false; }
  [ "$(jq -r .current_phase .delivery-kit/runs/001-demo/progress.json)" = B ]
  [ -z "$(ls -A .delivery-kit/runs/001-demo | grep -v -e '^progress.json$' -e '^pipeline-run.json$')" ] \
    || { ls -A .delivery-kit/runs/001-demo; false; }
}

# The race itself, made deterministic: a find shim answers "stale" for the
# guard, as it did for a writer that looked just before another broke it and
# made its own. The guard at the path is that other writer's, fresh, and must
# survive: the copy moved aside is judged again and put back.
# Mutation: drop the second look, so the copy moved aside is always removed.
@test "a guard another writer has just made is put back, never removed, by a writer that saw it stale" {
  local real
  begun
  real="$(command -v find)"
  mkdir -p shim
  printf '%s\n' '#!/usr/bin/env bash' \
    "case \"\$1\" in *.lock) printf '%s\n' \"\$1\"; exit 0 ;; esac" \
    "exec \"$real\" \"\$@\"" > shim/find
  chmod +x shim/find
  mkdir .delivery-kit/runs/001-demo/progress.json.lock
  printf 'other\n' > .delivery-kit/runs/001-demo/progress.json.lock/owner
  PATH="$PWD/shim:$PATH" PROGRESS_LOCK_TRIES=2 run bash "$PROG" phase-start 001-demo B
  [ "$status" -ne 0 ] || { echo "the write went ahead past another writer's guard"; false; }
  [[ "$output" == *"is locked by another write"* ]] || { echo "$output"; false; }
  [ "$(cat .delivery-kit/runs/001-demo/progress.json.lock/owner)" = other ]
  [ "$(jq -r .current_phase .delivery-kit/runs/001-demo/progress.json)" = preflight ]
  [ -z "$(ls -A .delivery-kit/runs/001-demo | grep stale)" ] || { ls -A .delivery-kit/runs/001-demo; false; }
}

# A committed link or submodule under .delivery-kit, or any entry at it, its
# runs/ or its suite-results/, took the run's state and lock wherever it
# pointed. Every command that may write there refuses it, init, lock-take,
# state-set and suite-record among them; a tracked regular state file inside
# a real folder, and an untracked link, are not refused.
# Mutation: make state_root_untracked return at once.
@test "every writing command refuses a tracked link in the state directory, and only that" {
  local out="$BATS_TEST_TMPDIR/elsewhere"
  local why="is tracked in git in the run's state directory as a link, a submodule, or an entry where .delivery-kit"
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
  mkdir -p "$out"
  git init -q .
  gc() { git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -m "$1"; }
  # Git Bash makes a COPY for a bare ln -s, and git for Windows stores a link
  # as a link only with core.symlinks on: nativestrict makes a real link or fails.
  export MSYS=winsymlinks:nativestrict; git config core.symlinks true
  ln -s "$out" .DELIVERY-KIT
  [ -L .DELIVERY-KIT ] || { echo "fixture: no link was made"; false; }
  git add .DELIVERY-KIT; gc link
  run --separate-stderr bash "$PROG" init 001-demo b main web
  [ "$status" -eq 1 ] || { echo "init went ahead past a tracked link"; false; }
  [[ "$stderr" == *"'.DELIVERY-KIT' $why"* ]] || { echo "$stderr"; false; }
  run --separate-stderr bash "$PROG" lock-take 001-demo s1
  [ "$status" -eq 1 ] || { echo "lock-take went ahead past a tracked link"; false; }
  [[ "$stderr" == *"'.DELIVERY-KIT' $why"* ]] || { echo "$stderr"; false; }
  [ -z "$(ls -A "$out")" ] || { ls -A "$out"; false; }
  # Untracked, the link is the developer's own: both go ahead through it.
  # (Lower case here, so a file system that heeds case follows it too. A new
  # link, not mv: where the two names are one, mv may take the second for the
  # folder the link leads to and move the link into it.)
  git rm -q --cached .DELIVERY-KIT; gc 'no link'
  rm .DELIVERY-KIT; ln -s "$out" .delivery-kit
  [ -L .delivery-kit ] || { echo "fixture: no lower-case link was made"; false; }
  bash "$PROG" init 001-demo b main web > /dev/null
  bash "$PROG" lock-take 001-demo s1
  [ -f "$out/runs/001-demo/progress.json" ]
  bash "$PROG" lock-release 001-demo
  rm .delivery-kit
  # A link at one run's folder, deep inside: a state write refuses it.
  bash "$PROG" init 002-demo b main web > /dev/null
  ln -s "$out" .delivery-kit/runs/001-x
  git add .delivery-kit/runs/001-x; gc 'a run link'
  run --separate-stderr bash "$PROG" state-set 002-demo gates C '"x"'
  [ "$status" -eq 1 ] || { echo "state-set went ahead past a tracked run link"; false; }
  [[ "$stderr" == *"'.delivery-kit/runs/001-x' $why"* ]] || { echo "$stderr"; false; }
  git rm -q --cached .delivery-kit/runs/001-x; rm .delivery-kit/runs/001-x; gc 'no run link'
  # A link at suite-results: suite-record refuses it before anything else.
  ln -s "$out" .delivery-kit/suite-results
  git add .delivery-kit/suite-results; gc 'a results link'
  printf '1..1\nok 1 x\n' > t.tap
  run --separate-stderr bash "$PROG" suite-record 002-demo k t.tap 0
  [ "$status" -eq 1 ] || { echo "suite-record went ahead past a tracked results link"; false; }
  [[ "$stderr" == *"'.delivery-kit/suite-results' $why"* ]] || { echo "$stderr"; false; }
  git rm -q --cached .delivery-kit/suite-results; rm .delivery-kit/suite-results; gc 'no results link'
  # A tracked regular state file inside a real folder is the tracked-state check's.
  git add -f .delivery-kit/runs/002-demo/progress.json; gc state
  run --separate-stderr bash "$PROG" init 002-demo b main web
  [ "$status" -eq 0 ] || { echo "$stderr"; false; }
  run --separate-stderr bash "$PROG" lock-take 002-demo s1
  [ "$status" -eq 0 ] || { echo "$stderr"; false; }
  run --separate-stderr bash "$PROG" state-set 002-demo gates C '"x"'
  [ "$status" -eq 0 ] || { echo "$stderr"; false; }
}

# git names the entries, awk judges them, and no other program stands between:
# the first entry is judged, the last is, and none gets by where a program is
# broken. git names one bad entry in the refusal, the first.
@test "a tracked link is found at each place in git's list, whatever else is broken" {
  local real t at want
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
  git init -q .
  bash "$PROG" init 001-demo b main web > /dev/null
  real="$(command -v git)"
  mkdir -p bin
  # The list is planted, so that an entry stands where the test says.
  printf '#!/usr/bin/env bash\ncase " $* " in *" ls-files -s "*) cat_list() { while IFS= read -r l; do printf "%%s\\n" "$l"; done; }; cat_list < "%s"; exit "$(< "%s")" ;; esac\nexec "%s" "$@"\n' "$PWD/list" "$PWD/rc" "$real" > bin/git
  # A cat, head, sed and tr that say nothing and are content.
  for t in cat head sed tr; do printf '#!/bin/sh\nexit 0\n' > "bin/$t"; done
  chmod +x bin/*
  ok='100644 0000000000000000000000000000000000000000 0\t.delivery-kit/a\n'
  for at in first last both; do
    case "$at" in
      first) printf "120000 0 0\\t.delivery-kit/x\\n$ok$ok" > list; want=x ;;
      last) printf "$ok${ok}160000 0 0\\t.delivery-kit/y\\n" > list; want=y ;;
      both) printf "${ok}120000 0 0\\t.delivery-kit/x\\n${ok}120000 0 0\\t.delivery-kit/y\\n" > list; want=x ;;
    esac
    echo 0 > rc
    PATH="$PWD/bin:$PATH" run --separate-stderr bash "$PROG" phase-start 001-demo B
    [ "$status" -eq 1 ] && [[ "$stderr" == *"'.delivery-kit/$want' is tracked in git"* ]] || { echo "$at: exit $status: $stderr"; false; }
  done
  # git that fails is never taken for a list, with entries or without one.
  for at in "$ok" ''; do
    printf "$at" > list; echo 1 > rc
    PATH="$PWD/bin:$PATH" run --separate-stderr bash "$PROG" phase-start 001-demo B
    [ "$status" -eq 1 ] && [[ "$stderr" == *'the index could not be read'* ]] || { echo "git failed: exit $status: $stderr"; false; }
  done
  # And an awk that fails judges nothing.
  printf "$ok" > list; echo 0 > rc
  printf '#!/bin/sh\nexit 2\n' > bin/awk; chmod +x bin/awk
  PATH="$PWD/bin:$PATH" run --separate-stderr bash "$PROG" phase-start 001-demo B
  [ "$status" -eq 1 ] && [[ "$stderr" == *'the index could not be read'* ]] || { echo "awk failed: exit $status: $stderr"; false; }
  # Harmless entries alone: the command goes on.
  rm bin/awk
  PATH="$PWD/bin:$PATH" run --separate-stderr bash "$PROG" phase-start 001-demo B
  [ "$status" -eq 0 ] || { echo "harmless: exit $status: $stderr"; false; }
}
