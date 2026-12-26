#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

# Suite for faults.sh: hangs, time limits, and a call that runs out of time.

load ../../tests/helper
load faults-helper

setup() { faults_setup; }

@test "a command that hangs is stopped with all it started, and is not proven" {
  printf '{"runner":"tap","timeout":2}\n' > "$RD/fault-setup.json"
  list "$(fault A "$(edit UNREAD=1 "sleep 300 & echo \$! > $BATS_TEST_TMPDIR/pid; wait")" low low)"
  fr
  ends 2
  verdict A INCONCLUSIVE "did not end in 2 s"
  # Its own time limit is what would name the test.
  grep -qF 'time limit of its own' "$OUT"
  if kill -0 "$(cat "$BATS_TEST_TMPDIR/pid")" 2> /dev/null; then echo "what it started still runs"; false; fi
}

@test "a named failure printed before the hang counts, and must come back alone" {
  # Two faults, so something ran beside it, and it runs again alone.
  printf '{"runner":"tap","timeout":4}\n' > "$RD/fault-setup.json"
  list "$(fault A "$(edit 'UNREAD=1' $'echo "not ok 1 low # timeout after 1s"\nsleep 300')" low),$(fault B "$(L11)")"
  fr
  ends 0
  verdict A CAUGHT "the command did not end, alone too"
  [ "$(runs A)" = "beside:whole alone:whole" ]
  verdict B CAUGHT
}

@test "a hang that has named its test is stopped before the limit, and one that has not is not" {
  # The real wait is 30 s, which is too long for a test. All else is the script itself.
  mkdir "$BATS_TEST_TMPDIR/scripts"
  cp "${FR%/*}"/* "$BATS_TEST_TMPDIR/scripts/"
  FR="$BATS_TEST_TMPDIR/scripts/faults.sh"
  sed 's/^NAMED_MIN=30$/NAMED_MIN=2/' "$FR" > "$FR.x" && mv "$FR.x" "$FR"
  grep -qx 'NAMED_MIN=2' "$FR"
  cat > hang.sh <<'SH'
. ./src/lib.sh
if [ "$UNREAD" = 1 ]; then echo "--- PASS: low (0.00s)"; echo "ok 1 low"; exit 0; fi
if [ "$UNREAD" = 2 ]; then echo "--- FAIL: low (0.00s)"; echo "not ok 1 low"; fi
sleep 300
SH
  one="$(only A "$(edit UNREAD=1 UNREAD=2)" low hang.sh)"
  printf '{"runner":"go","timeout":9}\n' > "$RD/fault-setup.json"
  list "$one,$(printf '%s\n' "$one" | jq -c '.id = "B" | .edits[0].new = "UNREAD=3"')"
  fr
  ends 2
  verdict A CAUGHT "the command did not end"
  jq -e '.results[0].runs | length == 2 and all(.[]; .seconds < 8)' "$RES" || { jq -c '.results[0].runs' "$RES"; false; }
  verdict B INCONCLUSIVE "did not end in 9 s"
  # What prints TAP can be a runner that tries a test again after its failed line.
  printf '{"runner":"tap","timeout":9}\n' > "$RD/fault-setup.json"
  list "$one"
  fr
  ends 0
  verdict A CAUGHT "the command did not end"
  jq -e '.results[0].runs | all(.[]; .seconds >= 9)' "$RES" || { jq -c '.results[0].runs' "$RES"; false; }
}

@test "a run that would have ended with 0 is not stopped early and called a catch" {
  # Alone it prints the failure, goes on, and ends well. Mutation: stop it once the name
  # has failed again, and the stop itself gives the exit status that a catch needs.
  cat > slow.sh <<SH
. ./src/lib.sh
if [ "\$UNREAD" = 1 ]; then echo "ok 1 low"; exit 0; fi
echo "not ok 1 low # timeout after 1s"
if [ -e "$BATS_TEST_TMPDIR/seen" ]; then sleep 8; exit 0; fi
: > "$BATS_TEST_TMPDIR/seen"
exit 1
SH
  list "$(only A "$(edit UNREAD=1 UNREAD=2)" low slow.sh),$(fault B "$(L11)")"
  fr
  ends 2
  verdict A INCONCLUSIVE "disagree"
}

@test "what a runner prints because it is stopped is not a result" {
  # Node calls the test that was running a failed one.
  cat > term.sh <<'SH'
. ./src/lib.sh
if [ "$UNREAD" = 1 ]; then echo "ok 1 low"; exit 0; fi
trap 'echo "not ok 1 low"; exit 1' TERM
sleep 300 &
wait
SH
  printf '{"runner":"tap","timeout":3}\n' > "$RD/fault-setup.json"
  list "$(only A "$(edit UNREAD=1 UNREAD=2)" low term.sh)"
  fr
  ends 2
  verdict A INCONCLUSIVE "did not end in 3 s"
}

@test "a focus that hangs goes on to the whole file, where another test can still see the fault" {
  printf '{"runner":"tap","timeout":3}\n' > "$RD/fault-setup.json"
  cat > late.sh <<'SH'
. ./src/lib.sh
if [ -z "${1:-}" ]; then
  if [ "$LIMIT" = 10 ]; then echo "ok 1 first"; else echo "not ok 1 first"; fi
fi
if [ "$LIMIT" != 10 ]; then sleep 300; fi
echo "ok 2 low"
SH
  git add -A && git commit -qm late
  list "$(fault A "$(L11)" low low | jq -c '.whole = ["bash", "late.sh"] | .focus = ["bash", "late.sh", "low"]')"
  fr
  ends 0
  verdict A CAUGHT 'by "first"'
  [ "$(runs A)" = "beside:focus beside:whole" ]
}

@test "a hang that names no test is not run again: it is not proven either way" {
  printf '{"runner":"tap","timeout":2}\n' > "$RD/fault-setup.json"
  list "$(fault A "$(edit UNREAD=1 'sleep 300')"),$(fault B "$(L11)")"
  fr
  ends 2
  verdict A INCONCLUSIVE "did not end in 2 s"
  [ "$(runs A)" = "beside:whole" ]
}

@test "a named timeout that does not come back alone is not a catch" {
  # Beside another it says the runner stopped the test. Alone it passes.
  cat > once.sh <<SH
. ./src/lib.sh
if [ "\$UNREAD" = 2 ] && [ ! -e "$BATS_TEST_TMPDIR/said" ]; then
  : > "$BATS_TEST_TMPDIR/said"; echo "not ok 1 low # timeout after 60s"; exit 1
fi
bash t.sh
SH
  git add -A && git commit -qm once
  list "$(fault A "$(edit UNREAD=1 UNREAD=2)" | jq -c '.whole = ["bash", "once.sh"]'),$(fault B "$(L11)")"
  fr
  ends 2
  verdict A INCONCLUSIVE "disagree"
}

@test "a call that runs out of time says what is left, keeps what is done, and goes on" {
  # The third run is fault B's, and it never ends. The time that is over is so one wait,
  # and not a sum that a slow machine changes.
  c="$BATS_TEST_TMPDIR/count"
  printf 'echo x >> "%s"\nif [ "$(grep -c x "%s")" = 3 ]; then sleep 300; fi\n. ./t.sh\n' "$c" "$c" > slow.sh
  git add -A && git commit -qm slow
  printf '{"config":{"maxParallelFaults":1}}\n' > "$RD/progress.json"
  printf '{"runner":"tap","batchSeconds":15}\n' > "$RD/fault-setup.json"
  s() { fault "$1" "$2" | jq -c '.whole = ["bash", "slow.sh"]'; }
  list "$(s A "$(L11)"),$(s B "$(edit UNREAD=1 UNREAD=2)"),$(s C "$(edit UNREAD=1 UNREAD=3)"),$(s D "$(L11)")"
  fr
  ends 3
  done1="$(jq '.results | length' "$RES")"
  [ "$done1" -ge 1 ] && [ "$done1" -lt 4 ]
  grep -qF 'Run the same command again' "$OUT"
  [ "$(tail -n 1 "$OUT")" = "bash $FR $F $LIST" ]
  first="$(jq -c '.results[0] | [.id, .runs]' "$RES")"
  n=1
  while [ "$FS" -eq 3 ] && [ "$n" -lt 5 ]; do n=$((n + 1)); fr; done
  ends 0
  [ "$(jq '.results | length' "$RES")" = 4 ]
  # The first call's result was kept, not run again. (It may have waited for a no-fault
  # run until the next call, so its other fields can change.)
  [ "$(jq -c '.results[0] | [.id, .runs]' "$RES")" = "$first" ]
  verdict D CAUGHT
}

@test "a fault that never fits in a call does not hold up the others" {
  # Its hang is longer than what a call has, so it never gets an answer. It is said to be
  # too long in the end, and exit 3 ends too.
  printf '{"config":{"maxParallelFaults":1}}\n' > "$RD/progress.json"
  printf '{"runner":"tap","batchSeconds":7}\n' > "$RD/fault-setup.json"
  list "$(fault A "$(edit UNREAD=1 'sleep 300')"),$(fault B "$(L11)")"
  frs
  ends 2
  verdict A TOO-LONG "a call of its own"
  verdict B CAUGHT
}

@test "a fault too long for any call is said once, and never left over" {
  # Three times 6 s is more than a call has, and three times what B needs is much less.
  printf 'echo x >> "%s/count"; sleep 6; bash t.sh\n' "$BATS_TEST_TMPDIR" > slow.sh
  git add -A && git commit -qm slow
  printf '{"runner":"tap","batchSeconds":16}\n' > "$RD/fault-setup.json"
  list "$(fault A "$(L11)" | jq -c '.whole = ["bash", "slow.sh"]'),$(fault B "$(L11)")"
  # On a slow machine the first call can have no time left for B, and says so with 3.
  frs
  ends 2
  verdict A TOO-LONG "smaller"
  [ "$(grep -c x "$BATS_TEST_TMPDIR/count")" -eq 1 ]
  verdict B CAUGHT
}

@test "a changed file, list or setup starts again" {
  list "$(fault A "$(L11)")"
  fr; ends 0
  key="$(jq -r .key "$RES")"
  fr; ends 0
  [ "$(jq -r .key "$RES")" = "$key" ]
  grep -qF 'nothing left to run' "$OUT"
  printf '# more\n' >> src/lib.sh
  fr; ends 0
  k2="$(jq -r .key "$RES")"; [ "$k2" != "$key" ]
  if grep -qF 'nothing left to run' "$OUT"; then echo "an old result was used for changed files"; false; fi
  printf '{"runner":"tap","timeout":100}\n' > "$RD/fault-setup.json"
  fr; ends 0
  [ "$(jq -r .key "$RES")" != "$k2" ]
}

@test "a changed line ending is a changed file, also when git stores it the same" {
  printf '* text=auto\n' > .gitattributes
  git add -A && git commit -qm attributes
  list "$(fault A "$(L11)")"
  fr; ends 0
  printf 'x\r\n' > new.txt; fr; ends 0
  key="$(jq -r .key "$RES")"
  printf 'x\n' > new.txt; fr; ends 0
  [ "$(jq -r .key "$RES")" != "$key" ]
}
