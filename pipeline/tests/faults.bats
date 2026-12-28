#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

# Suite for faults.sh: the script that plants faults in throwaway copies, runs the
# test meant to catch each one first, and goes on to the whole file when it does not.
# A verdict must never be better than what was seen: a filter that matches nothing, a
# file that does not load, a killed command and a broken copy are all not proven.
#
# Every runner here is a stub that prints what the real one printed (Node 24, pytest 9,
# Go, bats 1.11), captured and not remembered. A real one would be a skip in CI.
#
# faults-time.bats, faults-again.bats and faults-side.bats hold the rest: those wait on
# the clock, and side by side they end much sooner than one after another.

load ../../tests/helper
load faults-helper

setup() { faults_setup; }

# --- the verdicts ----------------------------------------------------------

@test "each verdict, from one list: caught, survived, not landed, and a file that does not load" {
  list "$(fault A "$(L11)" 'at the limit' 'at the limit'),$(fault B "$(edit UNREAD=1 UNREAD=2)" low low),$(fault C "$(edit 'no such text' x)" low low),$(fault D "$(edit 'ok() {' 'ok() { (')" low low),$(fault E "$(L11)")"
  before="$(git status --porcelain; cksum < src/lib.sh; git rev-parse HEAD)"
  fr
  ends 2
  verdict A CAUGHT
  verdict B SURVIVED
  verdict C NOT-LANDED "0 times"
  verdict D INCONCLUSIVE "names no failed test"
  verdict E CAUGHT
  # The test that caught it is named, and its own lines are shown to be read.
  [ "$(jq -c '.results[] | select(.id == "A") | .by' "$RES")" = '["at the limit"]' ]
  grep -qF '# the limit let the wrong number in: at the limit' "$OUT"
  # A caught fault stops at its focus. A green one goes on to the whole file.
  [ "$(runs A)" = "beside:focus" ]
  [ "$(runs B)" = "beside:focus beside:whole" ]
  [ "$(runs E)" = "beside:whole" ]
  grep -qF 'not proven: C D' "$OUT"
  # The project is as it was.
  [ "$(git status --porcelain; cksum < src/lib.sh; git rev-parse HEAD)" = "$before" ]
  # Nothing is left behind.
  [ -z "$(ls -A "$TMPDIR")" ] || { ls -A "$TMPDIR"; false; }
  [ ! -e "$RD/faults.lock" ]
}

@test "a file in which no fault was caught is named, because the tests can load another copy of it" {
  list "$(fault A "$(edit UNREAD=1 UNREAD=2)"),$(fault B "$(edit UNREAD=1 UNREAD=3)")"
  fr
  ends 0
  grep -qF 'no fault in src/lib.sh was caught' "$OUT"
  list "$(fault A "$(edit UNREAD=1 UNREAD=2)"),$(fault B "$(L11)")"
  fr
  ends 0
  if grep -qF 'no fault in' "$OUT"; then echo "one was caught"; false; fi
}

@test "exit 0 when every fault is caught or survived" {
  list "$(fault A "$(L11)" 'at the limit' 'at the limit')"
  fr
  ends 0
  if grep -qF 'not proven' "$OUT"; then cat "$OUT"; false; fi
}

@test "a focus that matches no test is not used, and the whole file decides" {
  # Mutation: read "no test ran" as green, and B is SURVIVED on a run of nothing.
  list "$(fault A "$(L11)" 'at the limit' 'at the limt'),$(fault B "$(edit UNREAD=1 UNREAD=2)" low lwo)"
  fr
  ends 0
  verdict A CAUGHT
  verdict B SURVIVED
  [ "$(runs A)" = "beside:focus beside:whole" ]
  [ "$(runs B)" = "beside:focus beside:whole" ]
  # And the reader learns that the focus did not work.
  verdict B SURVIVED "focus was not used"
}

@test "a test that needs the ones before it cannot catch a fault alone" {
  # Alone it fails with no fault too. Without that run its failure would read CAUGHT.
  cat > order.sh <<'SH'
. ./src/lib.sh
[ -n "${1:-}" ] || { ready=1; echo "ok 1 first"; }
if [ "${ready:-}" = 1 ]; then echo "ok 2 second"; else echo "not ok 2 second"; exit 1; fi
SH
  git add -A && git commit -qm order
  o() { fault "$1" "$2" second x | jq -c '.whole = ["bash", "order.sh"] | .focus = ["bash", "order.sh", "second"]'; }
  list "$(o A "$(edit UNREAD=1 UNREAD=2)"),$(o B "$(edit UNREAD=1 UNREAD=3)")"
  fr
  ends 0
  verdict A SURVIVED "with no fault it failed: second"
  verdict B SURVIVED
}

@test "two workers that ask about one focus at once both get an answer" {
  # In Git Bash a name that is there is away for a moment while mv gives it to a new file. A
  # worker that looked in that moment left its fault, and the call said that time ran out.
  cat > order.sh <<'SH'
. ./src/lib.sh
[ -n "${1:-}" ] || { ready=1; echo "ok 1 first"; }
if [ "${ready:-}" = 1 ]; then echo "ok 2 second"; else echo "not ok 2 second"; exit 1; fi
SH
  git add -A && git commit -qm order
  real="$(command -v mv)"
  mkdir "$BATS_TEST_TMPDIR/given" "$BATS_TEST_TMPDIR/asked"
  # An answer to a worker of its own waits for the answer to the other one, so the two do
  # meet. For a name that both give, the first stays for a second, and the next one takes
  # the name away in that second and brings it back after it.
  cat > "$BATS_TEST_TMPDIR/bin/mv" <<SH
#!/bin/bash
to="\${!#}"
case "\${to##*/}" in
  k[0-9].[az].why)
    if (set -C; : > "$BATS_TEST_TMPDIR/given/\${to##*/}") 2> /dev/null; then "$real" "\$@" && sleep 1; exit; fi
    sleep 0.5
    rm -f "\$to"
    sleep 2
    ;;
  *.why)
    : > "$BATS_TEST_TMPDIR/asked/\${to##*/}"
    both() { set -- "$BATS_TEST_TMPDIR/asked"/*; [ "\$#" -eq 2 ]; }
    n=0
    until both; do
      n=\$((n + 1))
      if [ "\$n" -gt 100 ]; then echo 'the two did not meet' >&2; exit 1; fi
      sleep 0.2
    done
    ;;
esac
exec "$real" "\$@"
SH
  chmod +x "$BATS_TEST_TMPDIR/bin/mv"
  o() { fault "$1" "$2" second x | jq -c '.whole = ["bash", "order.sh"] | .focus = ["bash", "order.sh", "second"]'; }
  list "$(o A "$(edit UNREAD=1 UNREAD=2)"),$(o B "$(edit UNREAD=1 UNREAD=3)")"
  fr
  set -- "$BATS_TEST_TMPDIR/asked"/*
  [ "$#" -eq 2 ]
  ends 0
  verdict A SURVIVED "with no fault it failed: second"
  verdict B SURVIVED "with no fault it failed: second"
}

# flaky <whole> [<words>] — two faults that share a focus. Worker 0 sees it pass with no
# fault. Worker 1 asked before that answer was there, and sees it fail when worker 0 has
# its verdict. <whole> is what the whole file does; <words> is printed by a focus that fails.
flaky() {
  cat > flaky.sh <<SH
. ./src/lib.sh
till() { n=0; until [ -e "\$1" ] || [ -e "\${2:-\$1}" ] || [ "\$n" -ge 50 ]; do sleep 0.2; n=\$((n + 1)); done; }
if [ -z "\${1:-}" ]; then
  $1
  echo "ok 1 low"
  exit 0
fi
if [ "\$LIMIT\$UNREAD" = 101 ]; then
  up="\$(dirname "\$PWD")"
  case "\$PWD" in
    *.by0.d) till "\${PWD%0.d}1.d"; echo "ok 1 low"; exit 0 ;;
    *.by1.d) till "\$up/r0" "\$up/w0" ;;
  esac
fi
echo "not ok 1 low${2:-}"
exit 1
SH
  git add -A && git commit -qm flaky
  o() { fault "$1" "$2" low x | jq -c '.whole = ["bash", "flaky.sh"] | .focus = ["bash", "flaky.sh", "low"]'; }
  list "$(o A "$(L11)"),$(o B "$(edit UNREAD=1 UNREAD=2)")"
}

@test "a catch does not stand on a focus that another worker then saw fail with no fault" {
  # The whole file does not see the fault.
  flaky :
  fr
  verdict A INCONCLUSIVE 'two runs disagree. First: CAUGHT'
  [ "$(runs A)" = "beside:focus alone:whole" ]
  verdict B SURVIVED 'Its focus was not used: with no fault it failed: low'
}

# late — the script, with its time up when the whole file would run for one fault alone.
late() {
  cp -R "$ROOT/pipeline/scripts" "$BATS_TEST_TMPDIR/scripts"
  sed 's/^  # --- alone: what a neighbour could have caused.*/  HARD=0/' "$FR" > "$BATS_TEST_TMPDIR/scripts/faults.sh"
  FR="$BATS_TEST_TMPDIR/scripts/faults.sh"
  [ "$(grep -c '^  HARD=0$' "$FR")" -eq 1 ]
}

@test "such a catch is not proven when the call has no time to run the whole file" {
  flaky :
  late
  fr
  verdict A INCONCLUSIVE 'its focus failed with the fault, and in another run with no fault too'
}

@test "nor is one that waits for a run alone, when the call has no time to run the whole file" {
  late
  # A time limit stopped it, or something beside it could be the reason.
  flaky : ' # timeout after 60s'
  fr
  verdict A INCONCLUSIVE 'its focus failed with the fault, and in another run with no fault too'
  rm "$RES"
  flaky : '
# EADDRINUSE'
  fr
  verdict A INCONCLUSIVE 'its focus failed with the fault, and in another run with no fault too'
}

# broken <program> <pattern of its arguments> [<file rule>] — it fails on these, where the
# rule holds for its last argument, and works on the others.
broken() {
  local real
  rm -f "$BATS_TEST_TMPDIR/bin/mv" "$BATS_TEST_TMPDIR/bin/jq" "$BATS_TEST_TMPDIR/met"
  hash -r
  real="$(command -v "$1")"
  cat > "$BATS_TEST_TMPDIR/bin/$1" <<SH
#!/bin/bash
case " \$* " in
  $2) if [ ${3:--n} "\${!#}" ]; then : > "$BATS_TEST_TMPDIR/met"; exit 2; fi ;;
esac
exec "$real" "\$@"
SH
  chmod +x "$BATS_TEST_TMPDIR/bin/$1"
  hash -r
}

@test "a catch that cannot be taken back, or a lost answer about a focus, records nothing" {
  flaky :
  # Only where r0 is there already.
  broken mv '*"/r0 "' -e
  refused 'could not be written'
  broken mv '*".by1.why "'
  refused 'could not be written'
  [ -e "$BATS_TEST_TMPDIR/met" ]
}

@test "evidence that cannot be written or read records nothing" {
  flaky :
  broken jq '*" --arg level focus --arg how beside --arg v CAUGHT "*'
  refused 'could not be written'
  [ -e "$BATS_TEST_TMPDIR/met" ]
  broken jq '*" -se last "*'
  refused 'could not be read'
}

@test "a last run with no fault that cannot be written records nothing" {
  list "$(fault A "$(L11)" "at the limit")"
  broken mv '*".z.why "'
  refused 'could not be written'
  [ -e "$BATS_TEST_TMPDIR/met" ]
}

@test "a focus that a time limit stopped, and that fails with no fault, leaves it to the whole file" {
  flaky 'if [ "$LIMIT" = 11 ]; then echo "not ok 1 low"; exit 1; fi' ' # timeout after 60s'
  fr
  verdict A CAUGHT
  [ "$(runs A)" = "beside:focus alone:whole" ]
}

# answers — focus_control as the script has it, for focus 1 and fault 2, on the files here.
answers() {
  work="$BATS_TEST_TMPDIR/w"
  FC=1
  HARD=0
  mkdir "$work"
  eval "$(sed -n '/^focus_control() {/,/^}/p; /^focus_answer() {/,/^}/p' "$FR")"
  declare -F focus_control focus_answer > /dev/null
  control() { echo "$*" >> "$work/asked"; }
}

@test "of two answers about a focus, the one that failed counts" {
  # Worker 0 saw it pass with no fault and worker 1 saw it fail. A third that took the
  # first answer would say CAUGHT for a test that fails without the fault.
  answers
  : > "$work/k1.a.by0.why"
  printf 'failed: low' > "$work/k1.a.by1.why"
  : > "$work/k1.a.by3.why"
  focus_control 2
  [ "$FOCUS" = k1.a.by1 ]
  [ ! -e "$work/asked" ]
  # The answer of another focus, and one that is not whole yet, are no answers.
  rm "$work"/k1.*
  printf 'failed: low' > "$work/k11.a.by0.why"
  printf 'failed: low' > "$work/k1.a.by0.why.part"
  focus_control 2
  [ -z "$FOCUS" ]
  [ "$(cat "$work/asked")" = "1 k1.a.by2 0" ]
}

@test "a worker with no time for its own answer about a focus takes the one that came meanwhile" {
  answers
  control() { : > "$work/k1.a.by0.why"; }
  focus_control 2
  [ "$FOCUS" = k1.a.by0 ]
}

@test "a focus must pass the named test with no fault, or its failure proves nothing" {
  # With no fault the focus runs another test. The whole file runs the named one, twice as
  # it should be, and does not see the fault.
  cat > other.sh <<'SH'
. ./src/lib.sh
if [ -z "${1:-}" ]; then echo "ok 1 low"; echo "ok 2 other"; exit 0; fi
if [ "$UNREAD" = 1 ]; then echo "ok 1 other"; else echo "not ok 1 low"; exit 1; fi
SH
  list "$(only A "$(edit UNREAD=1 UNREAD=2)" low other.sh low)"
  fr
  ends 0
  verdict A SURVIVED 'it passes no test named "low" with no fault'
}

@test "a catching test must have passed in the focus and in the whole file" {
  # In each no-fault run one of the two passes, and both fail with the fault.
  cat > two.sh <<'SH'
. ./src/lib.sh
if [ "$UNREAD" = 1 ] || [ -z "${1:-}" ]; then echo "ok 1 low"; if [ -n "${1:-}" ]; then echo "ok 2 alpha"; else echo "ok 2 beta"; fi; exit 0; fi
echo "ok 1 low"; echo "not ok 2 alpha"; echo "not ok 3 beta"; exit 1
SH
  list "$(only A "$(edit UNREAD=1 UNREAD=2)" low two.sh low)"
  fr
  ends 0
  verdict A SURVIVED "Its focus was not used"
}

@test "a whole file that is red with no fault leaves its focus nothing to stand on" {
  cat > half.sh <<'SH'
. ./src/lib.sh
if [ "$LIMIT" = 10 ]; then echo "ok 1 low"; bad=0; else echo "not ok 1 low"; bad=1; fi
if [ -z "${1:-}" ]; then echo "not ok 2 old"; bad=1; fi
exit "$bad"
SH
  list "$(only A "$(L11)" low half.sh low),$(fault B "$(L11)")"
  fr
  ends 2
  verdict A INCONCLUSIVE "with no fault failed: old"
  [ "$(runs A)" = "" ]
  verdict B CAUGHT
}

@test "a test that failed and then passed, because the runner tried it again, is no catch" {
  cat > again.sh <<'SH'
. ./src/lib.sh
if [ "$LIMIT" != 10 ]; then echo "not ok 1 low"; fi
echo "ok 1 low"
[ "$LIMIT" = 10 ] || exit 1
SH
  list "$(only A "$(L11)" low again.sh)"
  fr
  ends 2
  verdict A INCONCLUSIVE "names no failed test that passes with no fault"
}

@test "a green focus does not hide a catch by another test of the file" {
  # The focus names a test that this fault cannot turn red.
  list "$(fault A "$(L11)" low low)"
  fr
  ends 0
  verdict A CAUGHT "at the limit"
  [ "$(runs A)" = "beside:focus beside:whole" ]
  # The catcher is not the test the list named, and the line says so.
  grep -qF 'not by the test you named' "$OUT"
}

@test "survived needs the named test to have run: a name the file does not hold is not proven" {
  list "$(fault A "$(edit UNREAD=1 UNREAD=2)" 'at the limits')"
  fr
  ends 2
  verdict A INCONCLUSIVE "no test named"
}

@test "survived needs every test that passed with no fault to pass again" {
  # The fault makes the file end early with status 0: green, with a test missing.
  list "$(fault A "$(edit 't "far" far' 'echo "1..$n"; exit 0' t.sh)")"
  fr
  ends 2
  verdict A INCONCLUSIVE "did not run"
}

@test "tests that share a name are counted: one of two that did not run is not a pass" {
  cat > twins.sh <<'SH'
. ./src/lib.sh
echo "ok 1 edge"
if [ "$UNREAD" = 1 ]; then echo "ok 2 edge"; else echo "ok 2 edge # skip"; fi
SH
  git add -A && git commit -qm twins
  list "$(fault A "$(edit UNREAD=1 UNREAD=2)" edge | jq -c '.whole = ["bash", "twins.sh"]')"
  fr
  ends 2
  verdict A INCONCLUSIVE '"edge" did not run as often'
}

@test "a skipped test is not a passed one" {
  list "$(fault A "$(edit 't "far" far' 'echo "ok 3 far # skip not today"' t.sh)")"
  fr
  ends 2
  verdict A INCONCLUSIVE "did not run"
}

@test "a failed name that passed nowhere proves nothing" {
  # What Node prints for a file that cannot load: a failed line with the file's name.
  list "$(fault A "$(edit '. ./src/lib.sh || exit 7' 'echo "not ok 1 t.sh"; exit 1' t.sh)" low low)"
  fr
  ends 2
  verdict A INCONCLUSIVE "names no failed test"
}

@test "a file name that Node prints as a test is no test, unless the list names it" {
  # With a filter that matches nothing, Node prints the file as passed, and a file that
  # cannot load as failed. Read as a test, that is a catch by nothing.
  printf '{"runner":"node"}\n' > "$RD/fault-setup.json"
  printf 'x\n' > a.test.js
  cat > stub.sh <<'SH'
. ./src/lib.sh
if [ "$LIMIT" = 11 ]; then echo "✖ a.test.js (1.5ms)"; exit 1; fi
echo "✔ a.test.js (1.5ms)"
[ -n "${1:-}" ] || echo "✔ low (0.2ms)"
SH
  git add -A && git commit -qm stub
  a="$(fault A "$(L11)" low nosuch | jq -c '.whole = ["bash", "stub.sh"] | .focus = ["bash", "stub.sh", "nosuch"]')"
  list "$a,$(jq -c '.id = "B" | .test = "a.test.js" | del(.focus)' <<< "$a")"
  fr
  ends 2
  verdict A INCONCLUSIVE "names no failed test"
  [ "$(runs A)" = "beside:focus beside:whole" ]
  verdict B CAUGHT
}

@test "a helper file of a package further down is no test either" {
  # The command goes into the package, so Node prints the path from there. It also prints
  # a full path, or one with a backslash.
  mkdir -p packages/x/test
  printf 'x\n' > packages/x/test/helpers.js
  printf 'x\n' > packages/x/test/more.js
  cat > pkg.sh <<'SH'
. ./src/lib.sh
cd packages/x || exit 9
echo "✔ low (1.0ms)"
if [ "$LIMIT" = 10 ]; then echo "✔ test/helpers.js (1.0ms)"; echo "✔ $PWD/test/more.js (1.0ms)"
else echo "✖ test/helpers.js (1.0ms)"; echo "✖ test\\more.js (1.0ms)"; exit 1; fi
SH
  printf '{"runner":"node"}\n' > "$RD/fault-setup.json"
  one="$(only A "$(L11)" low pkg.sh)"
  list "$one,$(printf '%s\n' "$one" | jq -c '.id = "B" | .edits[0] += {old: "UNREAD=1", new: "UNREAD=2"}')"
  fr
  ends 2
  verdict A INCONCLUSIVE "names no failed test"
  # A full path is another one in each copy, and is the same file.
  verdict B SURVIVED
}

@test "a script that is its own test counts when the list names it" {
  printf 'x\n' > a.test.js
  printf '. ./src/lib.sh\nif [ "$LIMIT" = 10 ]; then echo "✔ a.test.js (1.0ms)"; else echo "✖ a.test.js (1.0ms)"; exit 1; fi\n' > own.sh
  printf '{"runner":"node"}\n' > "$RD/fault-setup.json"
  list "$(only A "$(L11)" a.test.js own.sh)"
  fr
  ends 0
  verdict A CAUGHT 'by "a.test.js"'
}

@test "a number sign in a name is no directive, and a test with no name is not lost" {
  cat > tap.sh <<'SH'
. ./src/lib.sh
echo "ok 1 low"
if [ "$LIMIT" != 11 ]; then echo "ok 2 issue #skipper"; fi
if [ "$LIMIT" = 12 ]; then echo "not ok 3"; elif [ "$LIMIT" != 13 ]; then echo "ok 3"; fi
SH
  one="$(only A "$(L11)" low tap.sh)"
  list "$one,$(printf '%s\n' "$one" | jq -c '.id = "B" | .edits[0].new = "LIMIT=12"'),$(printf '%s\n' "$one" | jq -c '.id = "C" | .edits[0].new = "LIMIT=13"')"
  fr
  ends 2
  verdict A INCONCLUSIVE '"issue #skipper" did not run'
  verdict C INCONCLUSIVE '"" did not run'
  verdict B INCONCLUSIVE "a test failed, but the command ended with 0"
}

@test "a failed line in a run that ends with 0 is not a catch" {
  list "$(fault A "$(edit 'LIMIT=10' $'LIMIT=11\ntrap "exit 0" EXIT')")"
  fr
  ends 2
  verdict A INCONCLUSIVE "ended with 0"
}

# --- the no-fault runs -----------------------------------------------------

@test "with no green no-fault run the call stops before any fault, and shows why" {
  printf 'exit 3\n' > src/lib.sh
  git commit -qam broken
  list "$(fault A "$(edit 'exit 3' 'exit 4')")"
  refused "no no-fault run was green"
  grep -qF 'exit status 3' "$ERR"
}

@test "a runner whose names cannot be read stops the call and names the option that prints them" {
  printf '{"runner":"pytest"}\n' > "$RD/fault-setup.json"
  list "$(fault A "$(L11)")"
  refused "pytest -v"
}

@test "a whole file that is red with no fault makes only its own faults not proven" {
  printf 'echo "not ok 1 always"; echo 1..1; exit 1\n' > red.sh
  git add -A && git commit -qm red
  list "$(fault A "$(L11)"),$(fault B "$(L11)" | jq -c '.whole = ["bash", "red.sh"]')"
  fr
  ends 2
  verdict A CAUGHT
  verdict B INCONCLUSIVE "with no fault"
}

@test "a no-fault run that is red at the end takes the verdicts back" {
  # The command counts its runs in a file outside the copy: green, then red.
  cat > count.sh <<SH
echo x >> "$BATS_TEST_TMPDIR/count"
if [ "\$(wc -l < "$BATS_TEST_TMPDIR/count")" -gt 2 ]; then echo "not ok 1 low"; exit 1; fi
bash t.sh
SH
  git add -A && git commit -qm count
  list "$(fault A "$(L11)" | jq -c '.whole = ["bash", "count.sh"]')"
  fr
  ends 2
  verdict A INCONCLUSIVE "after the faults"
}

# --- copies ----------------------------------------------------------------

@test "the copy holds what is new and changed, not what is ignored or deleted, and is a git repository" {
  printf 'echo "ok 1 gone"\n' > gone.sh
  git add -A && git commit -qm gone
  rm gone.sh
  printf 'new\n' > 'a new file.txt'
  printf 'secret\n' > ignored.txt
  printf 'LIMIT=10\nUNREAD=1\nCHANGED=1\nok() { [ "$1" -lt "$LIMIT" ]; }\n' > src/lib.sh
  cat > look.sh <<'SH'
. ./src/lib.sh
[ -f 'a new file.txt' ] && [ ! -e ignored.txt ] && [ ! -e gone.sh ] && [ "$CHANGED" = 1 ] \
  && [ ! -e .delivery-kit ] && [ -z "$(git status --porcelain)" ] || exit 9
echo "ok 1 looked"; echo 1..1
SH
  list "$(fault A "$(edit CHANGED=1 CHANGED=2)" | jq -c '.whole = ["bash", "look.sh"]')"
  fr
  # Green with no fault, or the call would have stopped. The fault makes it exit 9.
  ends 2
  verdict A INCONCLUSIVE "names no failed test"
}

@test "each command starts from a clean copy, and no fault meets another" {
  # The test writes beside itself, and goes red when it finds the file already there.
  cat > dirty.sh <<'SH'
[ ! -e mark ] || { echo "not ok 1 clean"; exit 1; }
: > mark
bash t.sh
SH
  git add -A && git commit -qm dirty
  list "$(fault A "$(edit UNREAD=1 UNREAD=2)" | jq -c '.whole = ["bash", "dirty.sh"]'),$(fault B "$(edit UNREAD=1 UNREAD=3)" | jq -c '.whole = ["bash", "dirty.sh"]')"
  fr
  ends 0
  verdict A SURVIVED
  verdict B SURVIVED
}

@test "a link that is tracked is copied as a link, and what it leads to is not read" {
  # Mutation: sum the bytes through the link, and the call never ends.
  ln -s /dev/zero zero
  # Git for Windows holds no link to a device. A link to a file still shows that one is copied.
  git add -A || { rm zero; ln -s src/lib.sh zero; git add -A; }
  git commit -qm zero
  list "$(fault A "$(L11)")"
  fr
  ends 0
  verdict A CAUGHT
}

@test "a link that was copied as a file is refused, because no fault would be seen through it" {
  # Git Bash makes a copy where a link was, when Windows does not let it make one. This tar
  # does so on every machine: it puts in what the link leads to.
  # Mutation: do not count the links, and the fault reads SURVIVED.
  tar="$(command -v tar)"
  printf '#!/bin/sh\ncase " $* " in *" -cf "*) exec "%s" -h "$@" ;; esac\nexec "%s" "$@"\n' "$tar" "$tar" > "$BATS_TEST_TMPDIR/bin/tar"
  chmod +x "$BATS_TEST_TMPDIR/bin/tar"
  ln -s lib.sh src/alias.sh
  sed 's/lib[.]sh/alias.sh/' t.sh > t2.sh
  list "$(only A "$(L11)" "at the limit" t2.sh)"
  refused "is not a link in the copy"
  # A link to a folder brings more files than git lists, and the reason is the same.
  rm src/alias.sh t2.sh
  ln -s src code
  refused "is not a link in the copy"
}

@test "a fault behind a link is seen through it, with no word from the person on how Git Bash makes one" {
  # Mutation: take the word away from tar, cp or setup. Git Bash then makes a copy there,
  # and the fault reads SURVIVED. The log of what each was told shows it on every machine.
  for tool in tar cp; do
    printf '#!/bin/sh\necho "%s $1 ${MSYS:-none} $2" >> "%s/told"\nexec "%s" "$@"\n' "$tool" "$BATS_TEST_TMPDIR" "$(command -v "$tool")" > "$BATS_TEST_TMPDIR/bin/$tool"
    chmod +x "$BATS_TEST_TMPDIR/bin/$tool"
  done
  ln -s lib.sh src/alias.sh
  # One link that git holds, and one that setup makes.
  { printf 'echo "test - ${MSYS:-none}" >> "%s/told"\n' "$BATS_TEST_TMPDIR"; sed 's/lib[.]sh/alias.sh/' t.sh; } > t2.sh
  sed 's/src.lib[.]sh/dep/' t.sh > t3.sh
  printf 'dep\n' >> .gitignore
  printf 'echo "setup - ${MSYS:-none}" >> "%s/told"\nln -s src/lib.sh dep\n' "$BATS_TEST_TMPDIR" > prep.sh
  # A hard link in the shared folder, so that this folder is copied too.
  printf 'echo x > "$FAULT_SHARED/x"\nln "$FAULT_SHARED/x" "$FAULT_SHARED/y"\n' >> prep.sh
  printf '{"runner":"tap","setup":["bash","prep.sh"]}\n' > "$RD/fault-setup.json"
  list "$(only A "$(L11)" "at the limit" t2.sh),$(fault B "$(L11)" | jq -c '.whole = ["bash", "t3.sh"]')"
  unset MSYS
  fr
  ends 0
  verdict A CAUGHT
  verdict B CAUGHT
  for who in 'tar -xf' 'cp -RPp' 'setup -'; do
    grep -qF -- "$who " "$BATS_TEST_TMPDIR/told"
    ! grep -F -- "$who " "$BATS_TEST_TMPDIR/told" | grep -vF 'winsymlinks:nativestrict' || { echo "$who was not told"; false; }
  done
  grep -q 'cp -RPp .*/shared$' "$BATS_TEST_TMPDIR/told"
  # The tests have what the person has.
  grep -qF 'test - none' "$BATS_TEST_TMPDIR/told"
  ! grep -F 'test - ' "$BATS_TEST_TMPDIR/told" | grep -F winsymlinks || { echo "the tests were told"; false; }
}

@test "a temporary folder inside the project does not make each call a new project" {
  mkdir "$WORK/tmp"
  printf 'x\n' > "$WORK/tmp/mine"
  list "$(fault A "$(L11)")"
  TMPDIR="$WORK/tmp" fr
  ends 0
  key="$(jq -r .key "$RES")"
  TMPDIR="$WORK/tmp" fr
  ends 0
  grep -qF 'nothing left to run' "$OUT"
  [ "$(jq -r .key "$RES")" = "$key" ]
}

@test "the hooks of the person who runs it do not run in the copies" {
  mkdir "$BATS_TEST_TMPDIR/hooks"
  printf '#!/bin/sh\necho ran >> "%s/hooked"\n' "$BATS_TEST_TMPDIR" > "$BATS_TEST_TMPDIR/hooks/post-commit"
  chmod +x "$BATS_TEST_TMPDIR/hooks/post-commit"
  printf '[core]\n\thooksPath = %s/hooks\n' "$BATS_TEST_TMPDIR" > "$BATS_TEST_TMPDIR/gitconfig"
  list "$(fault A "$(L11)")"
  GIT_CONFIG_GLOBAL="$BATS_TEST_TMPDIR/gitconfig" fr
  ends 0
  [ ! -e "$BATS_TEST_TMPDIR/hooked" ]
}

@test "setup runs once, before the copies, and its shared folder cannot be written" {
  # Root writes in it all the same, and Git Bash has no such rule for a folder.
  held=no
  mkdir "$BATS_TEST_TMPDIR/held"; chmod a-w "$BATS_TEST_TMPDIR/held"
  if ! ( : > "$BATS_TEST_TMPDIR/held/x" ) 2> /dev/null; then held=yes; fi
  cat > prep.sh <<SH
echo x >> "$BATS_TEST_TMPDIR/setups"
[ -f "\$FAULT_SOURCE/ignored.txt" ] || exit 1
mkdir "\$FAULT_SHARED/dep"; cp "\$FAULT_SOURCE/ignored.txt" "\$FAULT_SHARED/dep/x"
ln -s "\$FAULT_SHARED/dep" dep
SH
  cat > use.sh <<SH
[ "\$(cat dep/x)" = fetched ] || exit 8
[ -z "\${FAULT_SOURCE:-}" ] || exit 9
if [ $held = yes ] && ( : > dep/y ) 2>/dev/null; then exit 10; fi
bash t.sh
SH
  git add -A && git commit -qm prep
  printf 'fetched\n' > ignored.txt
  printf '{"runner":"tap","setup":["bash","prep.sh"]}\n' > "$RD/fault-setup.json"
  list "$(fault A "$(L11)" | jq -c '.whole = ["bash", "use.sh"]'),$(fault B "$(edit UNREAD=1 UNREAD=2)" | jq -c '.whole = ["bash", "use.sh"]')"
  fr
  ends 0
  verdict A CAUGHT
  verdict B SURVIVED
  [ "$(wc -l < "$BATS_TEST_TMPDIR/setups" | tr -d ' ')" = 1 ]
}

@test "a setup that fails, or that links back into the project, stops the call" {
  list "$(fault A "$(L11)")"
  printf '{"runner":"tap","setup":["bash","-c","echo no network; exit 4"]}\n' > "$RD/fault-setup.json"
  refused "setup ended with 4"
  grep -qF 'no network' "$ERR"
  printf 'x\n' > ignored.txt
  printf '{"runner":"tap","setup":["bash","-c","ln -s \\"$FAULT_SOURCE/ignored.txt\\" dep"]}\n' > "$RD/fault-setup.json"
  refused "leads back into the project"
  # A relative link, and one that goes round by a third place.
  printf '{"runner":"tap","setup":["bash","-c","ln -s \\"../../../work/ignored.txt\\" dep"]}\n' > "$RD/fault-setup.json"
  refused "leads back into the project"
  ln -s "$WORK" "$BATS_TEST_TMPDIR/round"
  printf '{"runner":"tap","setup":["bash","-c","ln -s \\"$FAULT_SOURCE/../round/ignored.txt\\" dep"]}\n' > "$RD/fault-setup.json"
  refused "leads back into the project"
  # One that leads elsewhere is the reader's own business.
  printf 'y\n' > "$BATS_TEST_TMPDIR/elsewhere"
  printf '{"runner":"tap","setup":["bash","-c","ln -s \\"$FAULT_SOURCE/../elsewhere\\" dep"]}\n' > "$RD/fault-setup.json"
  fr
  ends 0
}

@test "what setup makes with the full path of the first copy cannot hide a fault" {
  # Every copy would read the first one, which never holds a fault: all would survive.
  # Mutation: leave the first copy where setup ran, and A is SURVIVED.
  printf '. ./dep || exit 9\nif ok 10; then echo "not ok 1 edge"; exit 1; else echo "ok 1 edge"; fi\n' > dep.sh
  printf 'dep\n' >> .gitignore
  printf '{"runner":"tap","setup":["bash","-c","echo \\". $PWD/src/lib.sh\\" > dep"]}\n' > "$RD/fault-setup.json"
  list "$(only A "$(L11)" edge dep.sh)"
  refused "which has moved"
  # A link says it at once.
  printf '{"runner":"tap","setup":["bash","-c","ln -s \\"$PWD/src/lib.sh\\" dep"]}\n' > "$RD/fault-setup.json"
  refused "holds the full path of the first copy"
  # A relative one leads to the copy it is in.
  printf '{"runner":"tap","setup":["ln","-s","src/lib.sh","dep"]}\n' > "$RD/fault-setup.json"
  fr
  ends 0
  verdict A CAUGHT
}

@test "a hard link in the shared folder is made a copy, so nothing changes in the project" {
  printf 'mine\n' > ignored.txt
  chmod 644 ignored.txt
  was="$(ls -l ignored.txt | cut -c 1-10)"
  # The project and the temporary folder are on one disk here, as they often are.
  printf '{"runner":"tap","setup":["bash","-c","ln \\"$FAULT_SOURCE/ignored.txt\\" \\"$FAULT_SHARED/dep\\" && ln -s \\"$FAULT_SHARED/dep\\" dep"]}\n' > "$RD/fault-setup.json"
  printf 'chmod u+w dep 2> /dev/null; echo changed > dep; bash t.sh\n' > write.sh
  list "$(only A "$(L11)" low write.sh)"
  fr
  ends 0
  [ "$(cat ignored.txt)" = mine ]
  [ "$(ls -l ignored.txt | cut -c 1-10)" = "$was" ]
}

@test "a file that setup leaves read-only still gets its fault" {
  # Mutation: do not look whether the write worked, and the code with no fault is what runs.
  printf '{"runner":"tap","setup":["chmod","444","src/lib.sh"]}\n' > "$RD/fault-setup.json"
  list "$(fault A "$(L11)")"
  fr
  ends 0
  verdict A CAUGHT
}

@test "a finished list with a setup starts again, because what setup brings in can change" {
  printf 'LIMIT=10\n' > ignored.txt
  printf '{"runner":"tap","setup":["bash","-c","cp \\"$FAULT_SOURCE/ignored.txt\\" dep"]}\n' > "$RD/fault-setup.json"
  printf '. ./dep\nmine="$LIMIT"\n. ./src/lib.sh\nif [ "$LIMIT" = "$mine" ]; then echo "ok 1 same"; else echo "not ok 1 same"; exit 1; fi\n' > dep.sh
  list "$(fault A "$(L11)" | jq -c '.whole = ["bash", "dep.sh"]')"
  fr
  ends 0
  verdict A CAUGHT
  printf 'LIMIT=12\n' > ignored.txt
  # With no fault it is red now, and the old CAUGHT must not be said again.
  fr
  ends 1
}

@test "an edit never follows a link, leaves the copy, or takes text that is there twice" {
  mkdir "$BATS_TEST_TMPDIR/outside"
  printf 'LIMIT=10\n' > "$BATS_TEST_TMPDIR/outside/x"
  ln -s "$BATS_TEST_TMPDIR/outside" out
  ln -s "$BATS_TEST_TMPDIR/outside/x" one
  printf 'caf\351 LIMIT=10\n' > latin.txt
  git add -A && git commit -qm links
  list "$(fault A "$(edit LIMIT=10 LIMIT=11 out/x)"),$(fault B "$(edit LIMIT=10 LIMIT=11 one)"),$(fault C "$(edit LIMIT x)"),$(fault D "$(edit LIMIT=10 LIMIT=11 latin.txt)"),$(fault E "$(edit LIMIT=10 LIMIT=10)"),$(fault G "$(edit LIMIT=10 LIMIT=11 nowhere.sh)")"
  fr
  ends 2
  verdict A NOT-LANDED "link"
  verdict B NOT-LANDED "link"
  verdict C NOT-LANDED "2 times"
  verdict D NOT-LANDED "not UTF-8 text"
  verdict E NOT-LANDED "no byte"
  verdict G NOT-LANDED "no such file"
  [ "$(cat "$BATS_TEST_TMPDIR/outside/x")" = LIMIT=10 ]
  list "$(fault A "$(edit LIMIT=10 LIMIT=11 ../work/src/lib.sh)")"
  rm "$RES"
  refused "inside the project"
}

@test "two spellings of one file make one file" {
  # Where the letter case does not count, src/LIB.sh is src/lib.sh, and the second edit
  # must not undo the first.
  one="$(jq -nc '{id: "A", edits: [{file: "src/lib.sh", old: "LIMIT=10", new: "LIMIT=11"}, {file: "src/LIB.sh", old: "UNREAD=1", new: "UNREAD=2"}], whole: ["bash", "t.sh"]}')"
  list "$one"
  fr
  if [ -e src/LIB.sh ]; then verdict A CAUGHT; else verdict A NOT-LANDED "no such file"; fi
  # Two names of one file show the same everywhere. The copies hold two files then, so the
  # second edit is seen only when it joined the first.
  printf '{"runner":"tap","setup":["ln","src/lib.sh","src/two.sh"]}\n' > "$RD/fault-setup.json"
  list "$(printf '%s\n' "$one" | jq -c '.edits |= [.[1], .[0]] | .edits[0].file = "src/lib.sh" | .edits[1].file = "src/two.sh"')"
  fr
  ends 0
  verdict A CAUGHT "at the limit"
}

@test "several edits make one fault, in order, and the text is data" {
  printf 'A=1\nB=1\n' > two.sh
  printf '. ./two.sh\nif [ "$A" = "$B" ]; then echo "ok 1 same"; else echo "not ok 1 same"; exit 1; fi\necho 1..1\n' > same.sh
  git add -A && git commit -qm two
  one="$(edit A=1 A=2 two.sh)"
  both="$(fault A "$one" | jq -c --argjson e "$(edit B=1 B=2 two.sh)" '.edits += [$e] | .whole = ["bash", "same.sh"]')"
  evil="$(edit A=1 "A='\$(touch $BATS_TEST_TMPDIR/ran)\`touch $BATS_TEST_TMPDIR/ran\`'" two.sh)"
  list "$both,$(fault B "$one" | jq -c '.whole = ["bash", "same.sh"]'),$(fault C "$evil" | jq -c '.whole = ["bash", "same.sh"]')"
  fr
  ends 0
  verdict A SURVIVED
  verdict B CAUGHT
  verdict C CAUGHT
  [ ! -e "$BATS_TEST_TMPDIR/ran" ]
}

@test "a git name in the environment does not lead a copy back to the project" {
  printf 'git rev-parse --show-toplevel > "%s"; bash t.sh\n' "$BATS_TEST_TMPDIR/where" > where.sh
  git add -A && git commit -qm where
  list "$(fault A "$(L11)" | jq -c '.whole = ["bash", "where.sh"]')"
  GIT_DIR="$WORK/.git" GIT_WORK_TREE="$WORK" fr
  ends 0
  if [ "$(cat "$BATS_TEST_TMPDIR/where")" = "$WORK" ]; then echo "the copy used the project's git"; false; fi
}

# --- the runners' own lines ------------------------------------------------

# reads <runner> <green text> <red text> <the failed test's name> — the stub prints one
# text with no fault and the other with it; the fault must be caught by that name.
reads() {
  printf '%s\n' "$2" > green.out
  printf '%s\n' "$3" > red.out
  printf '. ./src/lib.sh\nif [ "$LIMIT" = 10 ]; then cat green.out; else cat red.out; exit 1; fi\n' > stub.sh
  git add -A && git commit -qm stub
  printf '{"runner":"%s"}\n' "$1" > "$RD/fault-setup.json"
  list "$(fault A "$(L11)" "$4" | jq -c '.whole = ["bash", "stub.sh"]'),$(fault B "$(edit UNREAD=1 UNREAD=2)" "$4" | jq -c '.whole = ["bash", "stub.sh"]')"
  fr
  ends 0 || return 1
  verdict A CAUGHT || return 1
  verdict B SURVIVED || return 1
  [ "$(jq -r '.results[0].by[0]' "$RES")" = "$4" ] || { jq -c '.results[0].by' "$RES"; return 1; }
}

@test "reads Node's own lines, colour and suites included" {
  reads node $'▶ limits\n  ✔ edge (10) (1.86424ms)\n  \033[32m✔ low \033[90m(2.861077ms)\033[39m\033[39m\n✔ limits (7.780719ms)\n✔ one # two (0.410704ms)\n✔ later (0.417155ms) # TODO\n﹣ not here (0.59494ms) # no\nℹ tests 5' \
    $'▶ limits\n  ✖ edge (10) (2.253663ms)\n  ✔ low (2.190814ms)\n✖ limits (6.563337ms)\n✔ one # two (0.345691ms)\n\n✖ failing tests:\n\ntest at m.test.js:2:28\n✖ edge (10) (2.253663ms)\n  AssertionError [ERR_ASSERTION]: true == false' \
    'edge (10)'
}

@test "reads nested TAP with escapes, as Node writes it, and TAP as bats writes it" {
  reads tap $'TAP version 13\n# Subtest: limits\n    # Subtest: edge\n    ok 1 - edge \\# 10\n      ---\n      duration_ms: 2.2\n      ...\n    1..1\nok 1 - limits\nok 2 - later # TODO\nok 3 - not here # SKIP no\n1..3' \
    $'TAP version 13\n    not ok 1 - edge \\# 10\nnot ok 1 - limits\n1..3' 'edge # 10'
  rm "$RES"
  reads tap $'1..2\nok 1 one # two\nok 2 with (parens)' $'1..2\nnot ok 1 one # two\n# (in test file a.bats, line 2)\nok 2 with (parens)' 'one # two'
}

@test "reads pytest -v, and an error in a fixture is not a failed test" {
  reads pytest $'collected 3 items\n\ntest_m.py::TestT::test_edge PASSED                          [ 33%]\ntest_m.py::test_par[a b] PASSED                             [ 66%]\ntest_m.py::test_skip SKIPPED (no)                           [100%]' \
    $'test_m.py::TestT::test_edge FAILED                          [ 33%]\ntest_m.py::test_par[a b] PASSED                             [ 66%]\nFAILED test_m.py::TestT::test_edge - assert not True' 'test_m.py::TestT::test_edge'
  printf 'test_m.py::TestT::test_edge ERROR                           [ 33%%]\nERROR test_m.py::TestT::test_edge - RuntimeError: x\n' > red.out
  fr
  ends 2
  verdict A INCONCLUSIVE "names no failed test"
}

@test "reads go test -v, subtests included" {
  reads go $'=== RUN   TestEdge\n--- PASS: TestEdge (0.00s)\n    --- PASS: TestEdge/at_the_limit (0.00s)\n--- SKIP: TestSkip (0.00s)\nPASS\nok  \tx\t0.016s' \
    $'=== RUN   TestEdge\n    m_test.go:8: 10 passed\n    --- FAIL: TestEdge/at_the_limit (0.00s)\n--- FAIL: TestEdge (0.00s)\nFAIL' 'TestEdge/at_the_limit'
}

@test "any other runner gives two patterns, checked on a real line of each kind" {
  own() { jq -nc --arg p "$1" --arg f "$2" '{passed: $p, failed: $f, example: {passed: "  PASS adds two (3 ms)", failed: "  FAIL adds two (5 ms)"}}' > "$RD/fault-setup.json"; }
  printf '. ./src/lib.sh\nif [ "$LIMIT" = 10 ]; then echo "  PASS adds two (3 ms)"; else echo "  FAIL adds two (4 ms)"; exit 1; fi\n' > stub.sh
  git add -A && git commit -qm stub
  list "$(fault A "$(L11)" 'adds two' | jq -c '.whole = ["bash", "stub.sh"]'),$(fault B "$(edit UNREAD=1 UNREAD=2)" 'adds two' | jq -c '.whole = ["bash", "stub.sh"]')"
  own '^ *PASS (?<name>.+) \([0-9]+ ms\)$' '^ *BAD (?<name>.+) \([0-9]+ ms\)$'
  refused "example"
  own '^ *PASS (?<name>.+) \([0-9]+ ms\)$' '^ *[A-Z]+ (?<name>.+) \([0-9]+ ms\)$'
  refused "example"
  own '^ *[A-Z]+ (?<name>.+) \([0-9]+ ms\)$' '^ *FAIL (?<name>.+) \([0-9]+ ms\)$'
  refused "example"
  own '^ *PASS(?<name>) ' '^ *FAIL (?<name>.+) \([0-9]+ ms\)$'
  refused "example"
  own '(' 'x'
  refused "pattern"
  own '^ *PASS (?<name>.+) \([0-9]+ ms\)$' '^ *FAIL (?<name>.+) \([0-9]+ ms\)$'
  fr
  ends 0
  verdict A CAUGHT
  verdict B SURVIVED
  # A failed line whose name is empty is still a failed line.
  own '^ *PASS (?<name>.+) \([0-9]+ ms\)$' '^ *FAIL ?(?<name>.*) \([0-9]+ ms\)$'
  printf '. ./src/lib.sh\necho "  PASS adds two (3 ms)"\nif [ "$LIMIT" != 10 ]; then echo "  FAIL (4 ms)"; fi\n' > stub.sh
  git add -A && git commit -qm stub
  fr
  ends 2
  verdict A INCONCLUSIVE "a test failed, but the command ended with 0"
}

# --- what it refuses -------------------------------------------------------

@test "a list that is not what it says is refused whole, before any copy" {
  good="$(fault A "$(L11)")"
  while IFS='|' read -r filter want; do
    printf '%s\n' "$good" | jq -c "[$filter]" > "$LIST"
    refused "$want"
  done <<'ROWS'
.,.|twice
.id = "../x"|id
del(.whole)|whole
.whole = "bash t.sh"|whole
.whole = []|whole
.focus = ["bash", 1]|focus
.focus = ["bash", "t.sh", "low"]|focus with no test
.edits = []|edits
.edits[0].old = ""|old
.edits[0].file = "/etc/passwd"|inside the project
.edits[0].file = ".git/config"|inside the project
.do = ["rm", "x"]|do
.tests = "x"|tests
.test = "a\nb"|test
empty|no fault
ROWS
  printf 'not json\n' > "$LIST"
  refused "not one JSON"
}

@test "a run directory that is tracked, linked or missing is refused" {
  list "$(fault A "$(L11)")"
  git add -f "$LIST" && git commit -qm tracked
  refused "tracked"
  git rm -q --cached "$LIST" && git commit -qm untracked
  mv .delivery-kit "$BATS_TEST_TMPDIR/dk" && ln -s "$BATS_TEST_TMPDIR/dk" .delivery-kit
  refused "link"
  rm .delivery-kit
  FS=0; bash "$FR" "$F" "$LIST" > "$OUT" 2> "$ERR" || FS=$?
  ends 1
  # Nor one file in it: the script would read or write in another place.
  mv "$BATS_TEST_TMPDIR/dk" .delivery-kit
  for f in fault-setup.json faults-tests.json progress.json faults-tests.results.json faults-tests.logs; do
    [ ! -e "$RD/$f" ] || mv "$RD/$f" "$BATS_TEST_TMPDIR/real"
    ln -s "$BATS_TEST_TMPDIR/real" "$RD/$f"
    refused "$f is a link"
    rm "$RD/$f"
    [ ! -e "$BATS_TEST_TMPDIR/real" ] || mv "$BATS_TEST_TMPDIR/real" "$RD/$f"
  done
  FS=0; bash "$FR" ../x "$LIST" > "$OUT" 2> "$ERR" || FS=$?
  ends 1
  FS=0; (cd src && bash "$FR" "$F" "../$LIST") > "$OUT" 2> "$ERR" || FS=$?
  ends 1
  FS=0; bash "$FR" > "$OUT" 2> "$ERR" || FS=$?
  ends 64
}

@test "what a test prints cannot act on the terminal" {
  list "$(fault A "$(edit 'LIMIT=10' $'LIMIT=11\nprintf \'\\033]0;owned\\007\\n\'')" 'at the limit' 'at the limit')"
  # An escape, the same as one character (U+009B), and a mark that turns text round (U+202E).
  printf 'printf "not ok 1 at the limit\\n# \\033]0;owned\\007 \\302\\233 \\342\\200\\256\\n"; exit 1\n' > esc.sh
  git add -A && git commit -qm esc
  list "$(fault A "$(edit 'bash t.sh' 'bash esc.sh' go.sh)" 'at the limit' | jq -c '.whole = ["bash", "go.sh"]')"
  printf 'bash t.sh\n' > go.sh
  fr
  ends 0
  if LC_ALL=C grep -q "$(printf '\033')" "$OUT"; then echo "an escape reached the screen"; false; fi
  if LC_ALL=C grep -qF -e "$(printf '\302\233')" -e "$(printf '\342\200\256')" "$OUT"; then echo "a hidden character reached the screen"; false; fi
  grep -qF 'owned' "$OUT"
}
