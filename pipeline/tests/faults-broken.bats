#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

# faults.sh where a program that it starts fails in the middle: a full disk, no memory. What
# came until then can look like an answer. The call stops, and what was recorded stays.
# Each case here gave a wrong verdict, or lost a result without a word.

load ../../tests/helper
load faults-helper

setup() { faults_setup; }

NOT_WHOLE='nothing of this call is recorded'

@test "a no-fault run that was read in part does not let a fault survive" {
  # The fault takes a test away, and the part that was read does not name that test.
  list "$(fault A "$(edit 't "far" far' '' t.sh)")"
  broken awk '*"/k0.a.log "' part
  refused "$NOT_WHOLE"
  met
}

@test "a test whose temporary folder could not be made does not catch a fault" {
  cat > needs.sh <<'SH'
. ./src/lib.sh
if [ -d "$TMPDIR" ]; then echo "ok 1 low"; else echo "not ok 1 low"; exit 1; fi
SH
  list "$(only A "$(edit UNREAD=1 UNREAD=2)" low needs.sh)"
  broken mkdir '*"/a0.whole.beside.d.tmp "'
  refused "$NOT_WHOLE"
  met
}

@test "a fault that could not be compared with the code is not one that was planted" {
  list "$(fault A "$(edit LIMIT=10 LIMIT=10)")"
  broken cmp '*"/o0.0 "*"/ready/src/lib.sh "'
  refused "$NOT_WHOLE"
  met
}

@test "a list or a setup that could not be copied is not an empty one" {
  list "$(fault A "$(L11)")"
  broken cat '*"/faults-tests.json "'
  refused "$NOT_WHOLE"
  met
  broken cat '*"/fault-setup.json "'
  refused "$NOT_WHOLE"
  met
}

@test "a git that does not name its variables stops the call: one could lead back to the project" {
  list "$(fault A "$(L11)")"
  broken git '*" --local-env-vars "'
  refused 'git could not'
  met
}

# recorded — a list with results: A had two runs that disagree, and B survived.
recorded() {
  list "$(fault A "$(L11)"),$(fault B "$(edit UNREAD=1 UNREAD=2)")"
  fr
  ends 0
  jq '(.results[] | select(.id == "A")) |= (.disagree = true | .verdict = "INCONCLUSIVE" | .why = "two runs disagree")' \
    "$RES" > "$BATS_TEST_TMPDIR/before"
  cp "$BATS_TEST_TMPDIR/before" "$RES"
}
# kept <id> — --again of that one says that it failed, and the record is as it was.
kept() {
  fr --again "$1"
  ends 1 && met || return 1
  [[ "$(cat "$ERR")" == *"$NOT_WHOLE"* ]] || { cat "$ERR"; return 1; }
  cmp "$RES" "$BATS_TEST_TMPDIR/before"
}

@test "--again does not forget that two runs disagreed" {
  # It was forgotten, and one more run made it CAUGHT.
  recorded
  broken jq '*"if .disagree then"*'
  kept A
}

@test "--again does not leave its new result out" {
  # It was left out, and the exit was 0.
  recorded
  broken cat '*"/r1 "'
  kept B
}

@test "an exit that could not be worked out is not 0" {
  # 0 says that all is proven.
  recorded
  broken jq '*"IN(\"CAUGHT\", \"SURVIVED\") | not"*'
  kept A
}

@test "--again does not take a copy that could not be made for a run that disagrees" {
  recorded
  broken cp '*"/a1.whole.alone.d "'
  kept B
}

@test "results that could not be read are not taken for none" {
  recorded
  broken jq '*"from_entries"*"faults-tests.results.json "'
  kept A
  # One that holds something else is named, and stays for the person to look at.
  echo '[' > "$RES"
  fr
  ends 1
  [[ "$(cat "$ERR")" == *"faults-tests.results.json could not be read"* ]]
  [ "$(cat "$RES")" = '[' ]
}

@test "a copy that could not be made beside another is made when that one is gone" {
  list "$(fault A "$(L11)"),$(fault B "$(edit UNREAD=1 UNREAD=2)")"
  broken cp '*"/a0.whole.beside.d "'
  fr
  met
  ends 0
  verdict A CAUGHT
  [ "$(runs A)" = "alone:whole" ]
  # With nothing beside it there is no better time.
  rm "$RES"
  printf '{"config":{"maxParallelFaults":1}}\n' > "$RD/progress.json"
  refused "$NOT_WHOLE"
}

@test "results that are recorded and could not be shown are said to be so" {
  list "$(fault A "$(L11)")"
  broken jq '*" not landed, "*'
  fr
  ends 1
  met
  [[ "$(cat "$ERR")" == *"are recorded"*"could not all be shown"* ]]
  verdict A CAUGHT
}

@test "a search for hard links that fails changes no right in the project" {
  printf '{"runner":"tap","setup":["bash","-c","ln \\"$FAULT_SOURCE/t.sh\\" \\"$FAULT_SHARED/t.sh\\""]}\n' > "$RD/fault-setup.json"
  list "$(fault A "$(L11)")"
  before="$(ls -l t.sh)"
  broken find '*" -links +1 "*'
  refused "$NOT_WHOLE"
  met
  [ "$(ls -l t.sh | cut -c 1-10)" = "${before:0:10}" ]
}

@test "a link that could not be followed stops the call, and one that leads nowhere does not" {
  printf '{"runner":"tap","setup":["bash","-c","echo > x; ln -s x gone; ln -s src here; ln -s t.sh too; rm x"]}\n' > "$RD/fault-setup.json"
  list "$(fault A "$(L11)")"
  # Some take only one path at a time.
  real="$(command -v readlink)"
  printf '#!/bin/sh\n[ "$#" -le 1 ] || { echo "one path only" >&2; exit 1; }\nexec "%s" "$@"\n' "$real" > "$BATS_TEST_TMPDIR/bin/readlink"
  chmod +x "$BATS_TEST_TMPDIR/bin/readlink"
  fr
  ends 0
  verdict A CAUGHT
  rm "$RES" "$BATS_TEST_TMPDIR/bin/readlink"
  broken readlink '*'
  refused "$NOT_WHOLE"
  met
  if command -v realpath > /dev/null; then
    broken realpath '*'
    refused "$NOT_WHOLE"
    met
  fi
}

@test "what a hanging command said and could not be kept is no answer" {
  cat > hang.sh <<'SH'
. ./src/lib.sh
if [ "$LIMIT" = 11 ]; then echo "not ok 1 low"; echo "# the limit"; sleep 60; fi
echo "ok 1 low"
SH
  list "$(only A "$(L11)" low hang.sh)"
  printf '{"runner":"tap","timeout":2}\n' > "$RD/fault-setup.json"
  broken cat '*"/a0.whole.beside.log "'
  refused "$NOT_WHOLE"
  met
}

@test "a large file that is not text, and a caller that ignores a closed pipe, stop nothing" {
  # More than a pipe holds, and wrong from the first byte.
  { printf '\377'; head -c 300000 /dev/zero | tr '\0' 'x'; } > big.bin
  git add -A && git commit -qm big
  list "$(fault A "$(L11)"),$(fault B "$(edit x y big.bin)")"
  trap '' PIPE
  fr
  trap - PIPE
  ends 2
  verdict A CAUGHT
  verdict B NOT-LANDED 'is not UTF-8 text'
}
