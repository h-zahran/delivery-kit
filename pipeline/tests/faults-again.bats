#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

# Suite for faults.sh: what runs again. --again, answers that disagree, and results that
# wait for the last no-fault run.

load ../../tests/helper
load faults-helper

setup() { faults_setup; }

# late <what the third run does> — a whole file whose third run is slow or red. The third
# is the last one with no fault.
late() {
  rm -f "$BATS_TEST_TMPDIR/count" "$RES"
  cat > late.sh <<SH
echo x >> "$BATS_TEST_TMPDIR/count"
n="\$(grep -c x "$BATS_TEST_TMPDIR/count")"
$1
. ./t.sh
SH
}

@test "a last no-fault run that has no time comes first in the next call, and no fault runs twice" {
  late 'if [ "$n" = 3 ]; then sleep 300; fi'
  # With a setup too: a list that is not finished does not start again.
  printf '{"runner":"tap","batchSeconds":12,"setup":["true"]}\n' > "$RD/fault-setup.json"
  list "$(only A "$(L11)" 'at the limit' late.sh)"
  fr
  ends 3
  grep -qF 'CAUGHT so far A' "$OUT"
  grep -qF '0 caught' "$OUT"
  fr
  ends 0
  verdict A CAUGHT
  [ "$(runs A)" = "beside:whole" ]
  [ "$(jq '.results[0].open' "$RES")" = null ]
  [ "$(grep -c x "$BATS_TEST_TMPDIR/count")" -eq 4 ]
}

@test "a contradiction found by --again is kept when its last no-fault run has no time" {
  # Runs: with no fault, the fault, with no fault. Then again: with no fault, the fault,
  # which passes this time, and one with no fault that never ends.
  late 'if [ "$n" = 5 ]; then echo "ok 1 low"; echo "ok 2 at the limit"; echo "ok 3 far"; exit 0; fi; if [ "$n" = 6 ]; then sleep 300; fi'
  printf '{"runner":"tap","batchSeconds":12}\n' > "$RD/fault-setup.json"
  list "$(only A "$(L11)" 'at the limit' late.sh)"
  fr
  ends 0
  verdict A CAUGHT
  fr --again A
  ends 3
  [ "$(tail -n 1 "$OUT")" = "bash $FR $F $LIST --again A" ]
  [ "$(jq -c '.results[0] | [.open, .disagree]' "$RES")" = '[true,true]' ]
  # The next call gives it that run, and does not plant the fault once more.
  fr --again A
  ends 2
  verdict A INCONCLUSIVE "disagree"
  [ "$(grep -c x "$BATS_TEST_TMPDIR/count")" -eq 7 ]
}

@test "a last no-fault run that comes in the next call and is red takes the verdict back for good" {
  # Mutation: stop at a call with nothing green before this is written down, and a third
  # call that is green says CAUGHT.
  late 'if [ "$n" = 3 ]; then sleep 300; fi; if [ "$n" = 4 ]; then echo "not ok 1 low"; exit 1; fi'
  printf '{"runner":"tap","batchSeconds":12}\n' > "$RD/fault-setup.json"
  list "$(only A "$(L11)" 'at the limit' late.sh)"
  fr
  ends 3
  fr
  ends 2
  verdict A INCONCLUSIVE "after the faults"
  fr
  ends 2
  verdict A INCONCLUSIVE "after the faults"
}

# waits — a whole file that first sleeps for what the file s says, so that the answers can
# be had at once and be asked for again slowly.
waits() {
  printf 'sleep "$(cat "%s")"\n. ./t.sh\n' "$BATS_TEST_TMPDIR/s" > wait.sh
  printf '0\n' > "$BATS_TEST_TMPDIR/s"
}

@test "--again of many faults ends in time too" {
  # Mutation: go on when the time is over, and this takes 3 s for each of the ten.
  waits
  printf '{"runner":"tap","batchSeconds":20}\n' > "$RD/fault-setup.json"
  one="$(only A0 "$(L11)" low wait.sh)"
  list "$one,$(for i in 1 2 3 4 5 6 7 8; do printf '%s\n' "$one" | jq -c --arg i "A$i" '.id = $i'; echo ,; done)$(printf '%s\n' "$one" | jq -c '.id = "A9"')"
  frs
  ends 0
  printf '3\n' > "$BATS_TEST_TMPDIR/s"
  s="$(date +%s)"
  fr --again A0 --again A1 --again A2 --again A3 --again A4 --again A5 --again A6 --again A7 --again A8 --again A9
  s=$(($(date +%s) - s))
  ends 3
  [ "$s" -lt 32 ] || { echo "$s s"; false; }
  # The command it prints asks for those that are left, and for no other.
  grep -qE -- "$LIST( --again A[1-9])+\$" "$OUT"
  if grep -qE -- "$LIST.* --again A0" "$OUT"; then echo "A0 is asked for again"; false; fi
}

@test "an answer that is contradicted stays so when there is no time to run it again" {
  waits
  printf '{"runner":"tap","batchSeconds":12}\n' > "$RD/fault-setup.json"
  list "$(only A "$(L11)" low wait.sh)"
  frs
  ends 0
  jq '.results[0] += {disagree: true, verdict: "INCONCLUSIVE"}' "$RES" > "$RES.x" && mv "$RES.x" "$RES"
  printf '5\n' > "$BATS_TEST_TMPDIR/s"
  fr --again A
  ends 1
  grep -qF 'no time to run it again' "$ERR"
  [ "$(jq -c '.results[0] | [.disagree, .verdict, (.runs | length)]' "$RES")" = '[true,"INCONCLUSIVE",1]' ]
}

@test "--again runs the whole file alone, and a result that is contradicted stays contradicted" {
  list "$(fault A "$(L11)" 'at the limit' 'at the limit'),$(fault B "$(edit UNREAD=1 UNREAD=2)")"
  fr; ends 0
  fr --again A
  ends 0
  verdict A CAUGHT
  [ "$(runs A)" = "beside:focus alone:whole" ]
  [ "$(runs B)" = "beside:whole" ]
  fr --again Z
  ends 1
  grep -qF 'no result for Z' "$ERR"
  # The record says SURVIVED for a fault that a run alone catches.
  jq '(.results[] | select(.id == "A") | .verdict) = "SURVIVED"' "$RES" > "$RES.x" && mv "$RES.x" "$RES"
  fr --again A
  ends 2
  verdict A INCONCLUSIVE "disagree"
  fr --again A
  ends 2
  verdict A INCONCLUSIVE "disagree"
  # Each run kept a log of its own.
  [ "$(jq -r '.results[0].runs[].log' "$RES" | sort -u | wc -l)" -eq 4 ]
  [ "$(jq -r '.results[0].runs[].log' "$RES" | tr -d '\r' | while IFS= read -r f; do [ -s "$f" ] && echo x; done | wc -l)" -eq 4 ]
}

@test "--again answers for the faults it names, not for the ones the list still has to run" {
  list "$(fault A "$(L11)"),$(fault B "$(L11)")"
  fr; ends 0
  jq '.results |= map(select(.id == "A"))' "$RES" > "$RES.x" && mv "$RES.x" "$RES"
  fr --again A
  ends 0
  grep -qF '1 faults of this list have no result yet' "$OUT"
  # Nor for one that has a result which proves nothing.
  jq '.results += [.results[0] | .id = "B" | .verdict = "INCONCLUSIVE"]' "$RES" > "$RES.x" && mv "$RES.x" "$RES"
  fr --again A
  ends 0
  fr
  ends 2
}
