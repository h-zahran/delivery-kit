# faults-helper.bash — a small project with a test file, and the words that the suites of
# faults.sh share.
# shellcheck shell=bash disable=SC2034,SC2119,SC2120

faults_setup() {
  FR="$ROOT/pipeline/scripts/faults.sh"
  WORK="$BATS_TEST_TMPDIR/work"
  F=001-demo
  RD=".delivery-kit/runs/$F"
  LIST="$RD/faults-tests.json"
  RES="$RD/faults-tests.results.json"
  OUT="$BATS_TEST_TMPDIR/out"
  ERR="$BATS_TEST_TMPDIR/err"
  export TMPDIR="$BATS_TEST_TMPDIR/t"
  mkdir -p "$WORK/src" "$TMPDIR" "$BATS_TEST_TMPDIR/bin"
  # Eight CPUs, so four at once, whatever machine this is.
  cpus 8
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  # A link is a copy in Git Bash without these.
  export MSYS=winsymlinks:nativestrict
  cd "$WORK" || return
  git init -q .
  git config core.symlinks true
  git config user.name t
  git config user.email t@example.invalid
  git config commit.gpgsign false
  printf '.delivery-kit/\nignored.txt\n' > .gitignore
  # The code: three facts about a limit, and a line that no test reads.
  cat > src/lib.sh <<'SH'
LIMIT=10
UNREAD=1
ok() { [ "$1" -lt "$LIMIT" ]; }
SH
  # The tests: a TAP runner. An argument is the name of the one test to run.
  cat > t.sh <<'SH'
. ./src/lib.sh || exit 7
want="${1:-}"; n=0; bad=0
t() {
  [ -z "$want" ] || [ "$want" = "$1" ] || return 0
  n=$((n + 1))
  if "$2"; then echo "ok $n $1"; else echo "not ok $n $1"; echo "# the limit let the wrong number in: $1"; bad=1; fi
}
low() { ok 1; }
edge() { ! ok 10; }
far() { ! ok 99; }
t "low" low
t "at the limit" edge
t "far" far
echo "1..$n"
exit "$bad"
SH
  git add -A
  git commit -q -m base
  mkdir -p "$RD"
  printf '{"config":{}}\n' > "$RD/progress.json"
  printf '{"runner":"tap"}\n' > "$RD/fault-setup.json"
}

cpus() { printf '#!/bin/sh\necho %s\n' "$1" > "$BATS_TEST_TMPDIR/bin/nproc"; chmod +x "$BATS_TEST_TMPDIR/bin/nproc"; }

# list <faults as JSON objects, joined by commas>
list() { printf '[%s]\n' "$1" > "$LIST"; jq -e . "$LIST" > /dev/null; }

# edit <old> <new> [<file>] — one edit as JSON.
edit() { jq -nc --arg o "$1" --arg n "$2" --arg f "${3:-src/lib.sh}" '{file: $f, old: $o, new: $n}'; }

# fault <id> <edit> [<test> <focus argument>] — whole is always the whole file.
fault() {
  jq -nc --arg id "$1" --argjson e "$2" --arg t "${3:-}" --arg a "${4:-}" \
    '{id: $id, edits: [$e], whole: ["bash", "t.sh"]}
     + (if $t == "" then {} else {test: $t} end)
     + (if $a == "" then {} else {focus: ["bash", "t.sh", $a]} end)'
}

# only <id> <edit> <test> <script> [<focus argument>] — a fault whose whole command is that
# script, with a commit for what the test wrote.
only() {
  git add -A && git commit -qm "$4"
  fault "$1" "$2" "$3" "${5:-}" | jq -c --arg s "$4" '.whole = ["bash", $s] | if .focus then .focus[1] = $s else . end'
}

# fr [<args>...] — the script on this run and list; status in $FS.
fr() { FS=0; bash "$FR" "$F" "$LIST" "$@" > "$OUT" 2> "$ERR" || FS=$?; }

# frs — the same command again while it says with 3 that time ran out, at most five times.
# For a test with a small batchSeconds: on a slow machine one call may not be enough.
frs() {
  local n=1
  fr
  while [ "$FS" -eq 3 ] && [ "$n" -lt 5 ]; do n=$((n + 1)); fr; done
}

ends() { [ "$FS" -eq "$1" ] || { echo "exit $FS, expected $1"; cat "$OUT" "$ERR"; return 1; }; }

# verdict <id> <verdict> [<part of why>]
verdict() {
  local got
  got="$(jq -r --arg i "$1" '.results[] | select(.id == $i) | .verdict + " " + .why' "$RES")"
  [[ "$got" == "$2 "* ]] || { echo "$1: $got"; cat "$OUT" "$ERR"; return 1; }
  [ -z "${3:-}" ] || [[ "$got" == *"$3"* ]] || { echo "$1: $got — expected: $3"; return 1; }
}

# runs <id> — the levels its evidence holds, in order.
runs() { jq -r --arg i "$1" '.results[] | select(.id == $i) | [.runs[] | .how + ":" + .level] | join(" ")' "$RES"; }

# refused <part of the message> — exit 1, the message, and no result.
refused() {
  fr
  ends 1 || return 1
  [[ "$(cat "$ERR")" == *"$1"* ]] || { echo "stderr: $(cat "$ERR")"; return 1; }
  [ ! -e "$RES" ] || { echo "a result was written"; return 1; }
}

# broken <program> <pattern of its arguments> [<how>] — it fails where the pattern matches,
# and works elsewhere. <how>: `part`, after the first line of what it gives; `there`, only
# where its last argument is a file that is there already. The program that was broken
# before works again.
broken() {
  local real give='' only=':'
  if [ -n "${BROKEN:-}" ]; then rm -f "$BATS_TEST_TMPDIR/bin/$BROKEN"; fi
  rm -f "$BATS_TEST_TMPDIR/met"
  hash -r
  BROKEN="$1"
  real="$(command -v "$1")"
  # shellcheck disable=SC2016 # read by the program that is written here
  case "${3:-}" in
    part) give='o="$("$real" "$@")"; printf "%s\n" "${o%%$n*}"; ' ;;
    there) only='[ -e "${!#}" ]' ;;
  esac
  cat > "$BATS_TEST_TMPDIR/bin/$1" <<SH
#!/bin/bash
real="$real"
n='
'
case " \$* " in
  $2) if $only; then : > "$BATS_TEST_TMPDIR/met"; ${give}exit 2; fi ;;
esac
exec "$real" "\$@"
SH
  chmod +x "$BATS_TEST_TMPDIR/bin/$1"
  hash -r
}
met() { [ -e "$BATS_TEST_TMPDIR/met" ] || { echo "$BROKEN was not asked for that"; return 1; }; }

L11() { edit 'LIMIT=10' 'LIMIT=11'; }
