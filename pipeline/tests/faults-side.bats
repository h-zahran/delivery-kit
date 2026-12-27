#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

# Suite for faults.sh: faults side by side, the lock, and what a stop leaves.

load ../../tests/helper
load faults-helper

setup() { faults_setup; }

# busy <n> — a whole command that notes how many of itself run at once.
busy() {
  cat > busy.sh <<SH
d="$BATS_TEST_TMPDIR/at"; mkdir -p "\$d"
: > "\$d/\$\$"; ls "\$d" | wc -l >> "$BATS_TEST_TMPDIR/most"
sleep 1; rm "\$d/\$\$"
bash t.sh
SH
  git add -A && git commit -qm busy
  b() { fault "$1" "$(edit UNREAD=1 "UNREAD=$2")" | jq -c '.whole = ["bash", "busy.sh"]'; }
  list "$(b A 2),$(b B 3),$(b C 4),$(b D 5),$(b E 6),$(b G 7)"
}

@test "at most four faults run at once" {
  busy
  cpus 64
  fr
  ends 0
  most="$(sort -n "$BATS_TEST_TMPDIR/most" | tail -1 | tr -d ' ')"
  [ "$most" -le 4 ] && [ "$most" -ge 2 ] || { echo "at once: $most"; false; }
  grep -qF '4 at once' "$OUT"
}

@test "never more faults run at once than half the CPUs" {
  busy
  cpus 2
  fr
  ends 0
  [ "$(sort -n "$BATS_TEST_TMPDIR/most" | tail -1 | tr -d ' ')" = 1 ]
}

@test "the setting is told where people look for it, with the values the script takes" {
  grep -qF 'case "$MAX" in [1-4]) ;; *) die' "$FR"
  grep -qxF '| `maxParallelFaults` | 4 | Planted faults at once, 1 to 4; 1 when tests share a database or port |' "$ROOT/pipeline/skills/pipeline/phases/preflight.md"
  row="$(grep -F '| `maxParallelFaults` |' "$ROOT/pipeline/docs/configuration.md")"
  for w in '1, 2, 3 or 4, and never more than half the CPUs' 'a database or a fixed port' 'Any other value stops the script' '(phases.md#planting-faults)'; do
    [[ "$row" == *"$w"* ]] || { echo "the row lost: $w"; false; }
  done
}

@test "maxParallelFaults lowers it, and a value that is not 1 to 4 is refused" {
  busy
  printf '{"config":{"maxParallelFaults":1}}\n' > "$RD/progress.json"
  fr
  ends 0
  [ "$(sort -n "$BATS_TEST_TMPDIR/most" | tail -1 | tr -d ' ')" = 1 ]
  rm "$RES"
  for v in 0 5 '"2"' 1.5 true '[]'; do
    printf '{"config":{"maxParallelFaults":%s}}\n' "$v" > "$RD/progress.json"
    refused "maxParallelFaults"
  done
}

# meet <words> — two faults whose commands wait for each other, and then one says <words>
# and fails a test it would pass alone. Each leaves a mark, and looks once a second for the
# mark of the other. When they meet, the marks stay: one that is taken away can be missed.
# The other one stays 3 s longer, so a second try that is not alone fails as the first did.
meet() {
  cat > meet.sh <<SH
. ./src/lib.sh
d="$BATS_TEST_TMPDIR/meet"; mkdir -p "\$d"
if [ "\$UNREAD" = 1 ]; then bash t.sh; exit; fi
: > "\$d/\$UNREAD"
i=0; while [ "\$(ls "\$d" | wc -l)" -lt 2 ] && [ "\$i" -lt 10 ]; do sleep 1; i=\$((i + 1)); done
if [ "\$(ls "\$d" | wc -l)" -lt 2 ]; then rm -f "\$d/\$UNREAD"
elif [ "\$UNREAD" = 3 ]; then sleep 3; : > "$BATS_TEST_TMPDIR/left"
elif [ ! -e "$BATS_TEST_TMPDIR/left" ]; then echo "not ok 1 low"; echo "# $1"; exit 1; fi
bash t.sh
SH
  git add -A && git commit -qm meet
  m() { fault "$1" "$(edit UNREAD=1 "UNREAD=$2")" | jq -c '.whole = ["bash", "meet.sh"]'; }
  list "$(m A 2),$(m B 3)"
}

@test "a failure that names a shared port runs again alone, and two answers that disagree prove nothing" {
  meet 'Error: listen EADDRINUSE: address already in use :::3000'
  fr
  ends 2
  verdict A INCONCLUSIVE "disagree"
  [ "$(runs A)" = "beside:whole alone:whole" ]
  verdict B SURVIVED
  [ "$(runs B)" = "beside:whole" ]
}

@test "what ran alone rests on the last no-fault run too" {
  # The second answer agrees, and then the file is red with no fault: neither is proven.
  meet 'Error: listen EADDRINUSE: address already in use :::3000'
  cat >> meet.sh <<SH
SH
  sed -i.bak 's|^if \[ "$UNREAD" = 1 \].*|if [ "$UNREAD" = 1 ]; then if [ -e "'"$BATS_TEST_TMPDIR"'/left" ]; then echo "not ok 1 low"; exit 1; fi; bash t.sh; exit; fi|' meet.sh
  rm meet.sh.bak
  grep -qF 'left" ]; then echo "not ok 1 low"; exit 1; fi; bash t.sh' meet.sh
  git add -A && git commit -qm red
  fr
  ends 2
  verdict A INCONCLUSIVE "after the faults"
  verdict B INCONCLUSIVE "after the faults"
}

@test "a failure that only speaks of a report or a lock does not run again" {
  meet 'the report names the lock, the port and the memory'
  fr
  ends 0
  verdict A CAUGHT
  [ "$(runs A)" = "beside:whole" ]
}

@test "a second call waits for the first, and a lock whose owner is gone is taken over" {
  list "$(fault A "$(L11)")"
  sleep 300 3>&- & holder=$!
  printf '%s\n' "$holder" > "$RD/faults.lock"
  printf '{"runner":"tap","batchSeconds":4}\n' > "$RD/fault-setup.json"
  refused "another call is running"
  [ "$(cat "$RD/faults.lock")" = "$holder" ]
  kill "$holder"; wait "$holder" 2> /dev/null || true
  printf '{"runner":"tap"}\n' > "$RD/fault-setup.json"
  fr
  ends 0
  [ ! -e "$RD/faults.lock" ]
  # What is no file cannot hold a call for ever.
  rm "$RES"
  mkdir "$RD/faults.lock"
  refused "is not a plain file"
  rmdir "$RD/faults.lock"
  mkfifo "$RD/faults.lock"
  refused "is not a plain file"
}

@test "only one call at a time puts its lock in the place of a dead one" {
  # Mutation: do not ask for the second lock, and of two that wait both can go on.
  list "$(fault A "$(L11)")"
  sleep 60 3>&- &
  other=$!
  printf '{"runner":"tap","batchSeconds":4}\n' > "$RD/fault-setup.json"
  printf '999999999\n' > "$RD/faults.lock"
  printf '%s\n' "$other" > "$RD/faults.lock.next"
  refused "faults.lock.next"
  [ "$(cat "$RD/faults.lock")" = 999999999 ]
  rm "$RD/faults.lock.next"
  kill "$other"
  printf '{"runner":"tap"}\n' > "$RD/fault-setup.json"
  fr
  ends 0
  [ ! -e "$RD/faults.lock" ] && [ ! -e "$RD/faults.lock.next" ]
}

@test "a call that is killed outright leaves no test running" {
  printf 'echo $$ >> "%s"; sleep 300\n' "$BATS_TEST_TMPDIR/pids" > hang.sh
  list "$(only A "$(L11)" low hang.sh)"
  bash "$FR" "$F" "$LIST" > "$OUT" 2> "$ERR" 3>&- &
  pid=$!
  i=0; while [ ! -s "$BATS_TEST_TMPDIR/pids" ] && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
  kill -KILL "$pid"
  wait "$pid" 2> /dev/null || true
  p="$(cat "$BATS_TEST_TMPDIR/pids")"
  i=0; while kill -0 "$p" 2> /dev/null && [ "$i" -lt 150 ]; do sleep 0.1; i=$((i + 1)); done
  if kill -0 "$p" 2> /dev/null; then echo "$p still runs"; false; fi
  [ "$(grep -c . "$BATS_TEST_TMPDIR/pids")" -eq 1 ]
}

@test "a path that reads as a pattern does not end another program" {
  # In a|b the first part alone fits what the other program has in its arguments. Where
  # there is no pgrep, nothing looks at arguments, and this shows only that the path works.
  # A name on Windows holds no |, and nothing there has a pgrep.
  name='p|q'
  case "$(uname -s)" in MINGW* | MSYS* | CYGWIN*) name='p(q)+' ;; esac
  mkdir "$BATS_TEST_TMPDIR/$name"
  bash -c 'sleep 60; :' "$BATS_TEST_TMPDIR/p" 3>&- &
  other=$!
  list "$(fault A "$(L11)")"
  TMPDIR="$BATS_TEST_TMPDIR/$name" fr
  ends 0
  kill -0 "$other"
  kill "$other"
}

@test "a stop ends the test processes, frees the lock and removes the copies" {
  # Two more are in a group of their own, as a server behind a shell can be. Only the first
  # of them has the path in its arguments, and only pgrep finds it.
  own=''
  if command -v pgrep > /dev/null; then
    printf 'sleep 300 & echo $! >> "%s"; echo $$ >> "%s"; wait\n' "$BATS_TEST_TMPDIR/pids" "$BATS_TEST_TMPDIR/pids" > serve.sh
    own='set -m; bash "$PWD/serve.sh" & sleep 0.3'
  fi
  printf '%s\necho $$ >> "%s"; sleep 300\n' "$own" "$BATS_TEST_TMPDIR/pids" > hang.sh
  git add -A && git commit -qm hang
  list "$(fault A "$(L11)" | jq -c '.whole = ["bash", "hang.sh"]')"
  bash "$FR" "$F" "$LIST" > "$OUT" 2> "$ERR" 3>&- &
  pid=$!
  i=0; while ! grep -q . "$BATS_TEST_TMPDIR/pids" 2> /dev/null && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
  sleep 1
  kill -TERM "$pid"
  rc=0; wait "$pid" || rc=$?
  [ "$rc" -eq 143 ] || { echo "exit $rc"; cat "$ERR"; false; }
  while read -r p; do if kill -0 "$p" 2> /dev/null; then echo "$p still runs"; false; fi; done < "$BATS_TEST_TMPDIR/pids"
  [ ! -e "$RD/faults.lock" ]
  [ -z "$(ls -A "$TMPDIR")" ]
  # The clock that would have stopped the test is gone too: it has this script's arguments.
  if ps -e -o args 2> /dev/null | grep -F "$TMPDIR/dk-faults" | grep -vF grep; then echo "a clock still runs"; false; fi
}

@test "a test has its signals as the caller has them" {
  # A command started with & and no job control cannot trap INT (run 059, five faults).
  # The suite itself may have been started that way, so the caller is asked first.
  local want
  want="$(bash -c "$INT_PROBE")"
  printf '%s\nbash t.sh\n' "$INT_PROBE > '$BATS_TEST_TMPDIR/int'" > int.sh
  git add -A && git commit -qm int
  list "$(fault A "$(L11)" | jq -c '.whole = ["bash", "int.sh"]')"
  fr
  ends 0
  echo "the caller: $want, the test: $(cat "$BATS_TEST_TMPDIR/int")"
  [ "$(cat "$BATS_TEST_TMPDIR/int")" = "$want" ]
}
