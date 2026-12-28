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
  # The same from one that gives nothing and says that all is well.
  sed -i.x 's/exit 2;/exit 0;/' "$BATS_TEST_TMPDIR/bin/cat"
  kept B
}

@test "an exit that could not be worked out is not 0" {
  # 0 says that all is proven.
  recorded
  broken jq '*"IN(\"CAUGHT\", \"SURVIVED\") | not"*'
  kept A
  sed -i.x 's/exit 2;/exit 0;/' "$BATS_TEST_TMPDIR/bin/jq"
  fr --again B
  ends 2
}

@test "--again does not take a copy that could not be made for a run that disagrees" {
  recorded
  broken cp '*"/a1.whole.alone.d "'
  kept B
}

@test "no copy for the run with no fault does not take back what was found" {
  # Every result became INCONCLUSIVE, and an old SURVIVED was gone.
  recorded
  broken cp '*"/k0.z.d "'
  kept B
  [[ "$(cat "$ERR")" == *"no copy could be made"* ]]
  # The first run with no fault.
  rm "$RES"
  broken cp '*"/k0.a.d "'
  refused "$NOT_WHOLE"
  met
  [[ "$(cat "$ERR")" == *"no copy could be made"* ]]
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
  # A folder is no record: the new one would go into it.
  rm "$RES"
  mkdir "$RES"
  fr
  ends 1
  [[ "$(cat "$ERR")" == *"faults-tests.results.json is not a file"* ]]
  rmdir "$RES"
  # Two of them are none that can be read, too.
  cat "$BATS_TEST_TMPDIR/before" "$BATS_TEST_TMPDIR/before" > "$RES"
  fr
  ends 1
  [[ "$(cat "$ERR")" == *"faults-tests.results.json could not be read"* ]]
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
    # The one of macOS fails for a link that leads nowhere.
    sed -i.x 's/: > .*exit 2;/for f in "$@"; do [ -e "$f" ] || exit 1; done;/' "$BATS_TEST_TMPDIR/bin/realpath"
    grep -qF '|| exit 1; done;' "$BATS_TEST_TMPDIR/bin/realpath"
    fr
    ends 0
  fi
}

# closes <mode> <-r|-x> — whether that mode takes that right from a folder here. The folder is
# opened again: the rm of macOS cannot take away a closed one, and bats then ends with 1.
closes() {
  local d="$BATS_TEST_TMPDIR/closes" rc=0
  mkdir "$d"
  chmod "$1" "$d"
  if [ "$2" "$d" ]; then rc=1; fi
  chmod 755 "$d"
  rmdir "$d"
  return "$rc"
}

@test "a folder that nobody may look into does not stop the call" {
  # Such as one that a database in a container made in FAULT_SHARED. A search fails at it.
  printf '{"runner":"tap","setup":["bash","-c","mkdir \\"$FAULT_SHARED/shut\\"; echo > \\"$FAULT_SHARED/shut/f\\"; chmod 000 \\"$FAULT_SHARED/shut\\""]}\n' > "$RD/fault-setup.json"
  list "$(fault A "$(L11)")"
  fr
  ends 0
  verdict A CAUGHT
  # It is no reason to pass over another failure.
  rm "$RES"
  broken find '*" -type l "*'
  refused "$NOT_WHOLE"
  met
  broken find '*" -links +1 "*'
  refused "$NOT_WHOLE"
  met
  rm "$BATS_TEST_TMPDIR/bin/find"
  # Nor does it hide a link into the project, when what asks for a folder fails.
  cp "$RD/fault-setup.json" "$BATS_TEST_TMPDIR/shut.json"
  sed -i.x 's/"mkdir /"ln -s \\"$FAULT_SOURCE\/src\\" dep; mkdir /' "$RD/fault-setup.json"
  refused 'leads back into the project'
  broken test '*'
  refused 'leads back into the project'
  if closes 000 -x; then
    broken sh '*'
    refused "$NOT_WHOLE"
    met
  fi
  rm -f "$BATS_TEST_TMPDIR/bin/test" "$BATS_TEST_TMPDIR/bin/sh"
  cp "$BATS_TEST_TMPDIR/shut.json" "$RD/fault-setup.json"
  # One that gives no list and lets a known name through can hide a link into the project.
  sed -i.x 's/chmod 000/chmod 111/' "$RD/fault-setup.json"
  # On Windows each folder gives its list.
  if closes 111 -r; then refused "$NOT_WHOLE"; fi
}

@test "what fails in the middle of a look at a test that still runs stops nothing" {
  # Such a look comes after 30 s, for a runner that prints as it goes. Here after 2.
  cp -R "${FR%/*}" "$BATS_TEST_TMPDIR/s"
  sed 's/"$((s > NAMED_MIN ? s : NAMED_MIN))"/2/' "$FR" > "$BATS_TEST_TMPDIR/s/faults.sh"
  ! cmp -s "$FR" "$BATS_TEST_TMPDIR/s/faults.sh"
  FR="$BATS_TEST_TMPDIR/s/faults.sh"
  cat > slow.py <<'SH'
. ./src/lib.sh
if [ "$LIMIT" = 11 ]; then sleep 8; echo "t.py::low FAILED"; exit 1; fi
echo "t.py::low PASSED"
SH
  printf '{"runner":"pytest"}\n' > "$RD/fault-setup.json"
  list "$(only A "$(L11)" '' slow.py | jq -c 'del(.test)')"
  # The first one is that look. The second one reads the whole log, when the test has ended.
  broken awk '*"/a0.whole.beside.log "'
  sed -i.x 's/exit 2;/[ -e "$0.once" ] || { : > "$0.once"; exit 2; };/' "$BATS_TEST_TMPDIR/bin/awk"
  fr
  ends 0
  met
  [ -e "$BATS_TEST_TMPDIR/bin/awk.once" ]
  verdict A CAUGHT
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

@test "a file that was copied in part is not the file under test" {
  # Two of its three tests are not in the copy, so no run misses them.
  list "$(fault A "$(L11)")"
  real="$(command -v tar)"
  cat > "$BATS_TEST_TMPDIR/bin/tar" <<SH
#!/bin/bash
"$real" "\$@" || exit
case " \$* " in *" -xf "*) ;; *) exit 0 ;; esac
sed '/^t "at the limit"/,\$d' t.sh > "\${!#}/t.sh"
exit 2
SH
  chmod +x "$BATS_TEST_TMPDIR/bin/tar"
  refused 'the copy is not whole'
  # The runner runs this one only when it may, and says nothing else.
  printf '. ./src/lib.sh\n[ "$LIMIT" = 10 ] || { echo "not ok 2 edge"; exit 1; }\necho "ok 2 edge"\n' > edge.sh
  printf '. ./src/lib.sh\n[ "$LIMIT" = 10 ] || { echo "not ok 3 no test"; exit 1; }\necho "ok 3 no test"\n' > none.sh
  chmod +x edge.sh
  printf 'echo "ok 1 low"\n[ ! -x edge.sh ] || bash edge.sh || exit\n[ ! -x none.sh ] || bash none.sh\n' > some.sh
  list "$(only A "$(L11)" '' some.sh | jq -c 'del(.test)')"
  printf '#!/bin/bash\n"%s" "$@" || exit\ncase " $* " in *" -xf "*) chmod -x "${!#}/edge.sh"; exit 2 ;; esac\n' "$real" > "$BATS_TEST_TMPDIR/bin/tar"
  # On Windows no such file may run, so there is nothing to lose.
  if [ -x edge.sh ]; then
    refused 'the copy is not whole'
    # Nor may it run one more.
    sed -i.x 's/chmod -x "\(.*\)\/edge.sh"/chmod +x "\1\/none.sh"/' "$BATS_TEST_TMPDIR/bin/tar"
    grep -qF '/none.sh"; exit 2' "$BATS_TEST_TMPDIR/bin/tar"
    refused 'the copy is not whole'
  fi
  list "$(fault A "$(L11)")"
  # A tar that only warns, such as of an owner that it could not set, is no reason to stop.
  printf '#!/bin/sh\n"%s" "$@"\nexit 2\n' "$real" > "$BATS_TEST_TMPDIR/bin/tar"
  fr
  ends 0
  verdict A CAUGHT
}

@test "a list of files that cannot be read does not make a file a test" {
  # Node prints a file that does not load as a failed test.
  cat > load.sh <<'SH'
. ./src/lib.sh
echo "ok 1 low"
if [ "$LIMIT" = 11 ]; then rm ../paths; echo "not ok 2 t.js"; exit 1; fi
echo "ok 2 t.js"
SH
  : > t.js
  list "$(only A "$(L11)" '' load.sh | jq -c 'del(.test)')"
  refused "$NOT_WHOLE"
}

@test "a fault that --again names twice runs once more, and a disagreement stays" {
  # Caught, then not, then caught.
  cat > turns.sh <<SH
. ./src/lib.sh
if [ "\$LIMIT" = 11 ]; then
  echo x >> "$BATS_TEST_TMPDIR/turns"
  if [ "\$(grep -c x "$BATS_TEST_TMPDIR/turns")" != 2 ]; then echo "not ok 1 low"; exit 1; fi
fi
echo "ok 1 low"
SH
  list "$(only A "$(L11)" low turns.sh)"
  fr
  verdict A CAUGHT
  fr --again A --again A
  ends 2
  verdict A INCONCLUSIVE 'two runs disagree'
  [ "$(runs A)" = "beside:whole alone:whole" ]
}

@test "old results keep their logs until new ones are recorded" {
  printf '{"runner":"tap","setup":["bash","-c","[ ! -e \\"$FAULT_SOURCE/.delivery-kit/stop\\" ]"]}\n' > "$RD/fault-setup.json"
  list "$(fault A "$(L11)")"
  fr
  ends 0
  log="$(jq -r '.results[0].runs[0].log' "$RES")"
  echo 'the old one' > "$log"
  # A finished list with a setup starts again, and this time the setup fails.
  : > .delivery-kit/stop
  fr
  ends 1
  [ "$(cat "$log")" = 'the old one' ]
  [ "$(find "$RD/faults-tests.logs" -type f)" = "$log" ]
  # What a call that was killed left is no log of the new results. A test of it that still
  # runs can write there.
  rm .delivery-kit/stop
  mkdir "$RD/faults-tests.logs/2"
  : > "$RD/faults-tests.logs/2/left"
  fr
  ends 0
  [ ! -e "$log" ]
  log="$(jq -r '.results[0].runs[0].log' "$RES")"
  [ -s "$log" ]
  [ "$(find "$RD/faults-tests.logs" -type f)" = "$log" ]
  [[ "$log" == */faults-tests.logs/3/* ]]
  # Killed after the record had its place: the next call keeps the logs that it names.
  mkdir "$RD/faults-tests.logs/1"
  echo 'the new one' > "$log"
  fr --again A
  ends 0
  [ "$(cat "$log")" = 'the new one' ]
  [ -s "$(jq -r '.results[0].runs[1].log' "$RES")" ]
  # Nor does a later call use the number of one that is gone.
  fr
  ends 0
  [ "$(jq -r '.results[0].runs[0].log' "$RES")" = "$RD/faults-tests.logs/5/${log##*/}" ]
}

@test "a call that is stopped as its results are recorded leaves their logs" {
  list "$(fault A "$(L11)")"
  real="$(command -v mv)"
  printf '#!/bin/bash\n"%s" "$@" || exit\ncase " $* " in *"/faults-tests.results.json "*) kill -TERM "$PPID"; sleep 1 ;; esac\n' "$real" \
    > "$BATS_TEST_TMPDIR/bin/mv"
  chmod +x "$BATS_TEST_TMPDIR/bin/mv"
  fr
  [ "$FS" -gt 3 ]
  verdict A CAUGHT
  [ -s "$(jq -r '.results[0].runs[0].log' "$RES")" ]
  # The same when it is mv that ends too early.
  rm "$RES"
  sed -i.x 's/kill -TERM "$PPID"; sleep 1/exit 1/' "$BATS_TEST_TMPDIR/bin/mv"
  fr
  ends 1
  [ -s "$(jq -r '.results[0].runs[0].log' "$RES")" ]
  # A bash that does not list files cannot see which numbers are used.
  rm -r "$BATS_TEST_TMPDIR/bin/mv" "$RES" "$RD/faults-tests.logs"
  fr
  ends 0
  FS=0
  bash -f "$FR" "$F" "$LIST" > "$OUT" 2> "$ERR" || FS=$?
  [ -s "$(jq -r '.results[0].runs[0].log' "$RES")" ]
}

@test "logs of results that an older version recorded stay until new ones are recorded" {
  list "$(fault A "$(L11)")"
  fr
  ends 0
  log="$(jq -r '.results[0].runs[0].log' "$RES")"
  old="$RD/faults-tests.logs/${log##*/}"
  mv "$log" "$old"
  jq --arg l "$old" '.results[0].runs[0].log = $l' "$RES" > "$BATS_TEST_TMPDIR/before"
  cp "$BATS_TEST_TMPDIR/before" "$RES"
  fr --again A
  ends 0
  [ -s "$old" ]
  [ -s "$(jq -r '.results[0].runs[1].log' "$RES")" ]
  # A changed list starts again.
  list "$(fault B "$(L11)")"
  fr
  ends 0
  [ ! -e "$old" ]
  [ -s "$(jq -r '.results[0].runs[0].log' "$RES")" ]
}

@test "a log that could not be kept is not left out without a word" {
  list "$(fault A "$(L11)")"
  broken tail '*" -c 65536 "*'
  refused "$NOT_WHOLE"
  met
}

@test "a small file of the script that was cut is no number" {
  # A full disk can cut the time limit. With 0 for it the test is stopped at once.
  list "$(fault A "$(L11)")"
  real="$(command -v cp)"
  cat > "$BATS_TEST_TMPDIR/bin/cp" <<SH
#!/bin/bash
"$real" "\$@" || exit
case "\${!#}" in */a0.whole.beside.d) : > "$BATS_TEST_TMPDIR/met"; printf 1 > "\${!#}/../k0.limit" ;; esac
SH
  chmod +x "$BATS_TEST_TMPDIR/bin/cp"
  BROKEN=cp
  refused "$NOT_WHOLE"
  met
}

@test "a worker that cannot read what it needs says so" {
  # Else its fault is called left, and the same command is asked for again and again.
  mkdir "$BATS_TEST_TMPDIR/w"
  printf '1\n' > "$BATS_TEST_TMPDIR/w/whole"
  printf 'N=(\n' > "$BATS_TEST_TMPDIR/w/vars"
  bash "$FR" --one "$BATS_TEST_TMPDIR/w" 0 2> "$ERR"
  [ ! -s "$BATS_TEST_TMPDIR/w/whole" ]
}
