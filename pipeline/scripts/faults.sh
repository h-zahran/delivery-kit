#!/usr/bin/env bash
# faults.sh — plant faults in throwaway copies of this working tree, and say for each
# one whether a test catches it.
#
#   faults.sh <feature> <list> [--again <id>]...
#
# <list> is .delivery-kit/runs/<feature>/faults-<name>.json, one JSON array:
#   [{"id": "F1",
#     "edits": [{"file": "src/a.js", "old": "n >= 0", "new": "n > 0"}],
#     "test":  "accepts zero",
#     "focus": ["node", "--test", "--test-name-pattern=accepts zero", "a.test.js"],
#     "whole": ["node", "--test", "a.test.js"]}]
# `test`, the name of the test meant to catch it as the runner prints it, and `focus`, the
# command that runs that test alone, are optional; a focus needs a test. Commands are
# argument lists: no shell splits or expands them.
#
# .delivery-kit/runs/<feature>/fault-setup.json holds what every list shares:
#   {"runner": "tap"}   tap, node, pytest (-v) or go (test -v), or, for any other one,
#                       "passed" and "failed", two patterns with a group (?<name>...),
#                       and "example": {"passed": <a real line>, "failed": <a real line>}
#   "setup"             a command run once in the first copy, for what git ignores. It
#                       gets FAULT_SOURCE, the project, and FAULT_SHARED, a folder all
#                       copies read and none should write: for node_modules and the like.
#                       It is read-only. In Git Bash a new file can still be made there,
#                       and ln -s in the setup makes a real link or fails, never a copy.
#                       That first copy is then moved. So what holds its full path, such
#                       as an editable install, goes in FAULT_SHARED or is made again.
#   "timeout"           the longest one command may take, in seconds. 300 unless less.
#   "batchSeconds"      how long one call goes on with its work. 540 unless less. The last
#                       no-fault runs and the cleaning may take up to 60 s more.
#   "facts"             what the next reader needs to know. This script ignores it.
#
# The focus runs first. Only a failed test that is named, and that passes in the same focus
# with no fault, ends it there. Everything else goes on to the whole command. Each whole
# command runs with no fault before the faults and after them, and a verdict stands on both
# being green.
#
#   CAUGHT        a named test failed that passes with no fault. Read its lines: a
#                 broken fixture proves nothing.
#   SURVIVED      the whole command ended with 0, and every test passed again.
#   NOT-LANDED    the edit changed nothing, or could not be made.
#   INCONCLUSIVE  anything else.
#   TOO-LONG      the fault cannot be tried inside one call.
#
# --again <id> runs the whole command of a fault that has a result again, alone. The two
# runs must agree, or the fault is INCONCLUSIVE, and stays so. The exit is about these.
#
# Exit: 0 every fault is CAUGHT or SURVIVED; 2 all have a verdict and some are not
# proven; 3 time ran out, so run the command that it prints last; 1 nothing could run, or a
# program failed, and it says what is recorded; 64 usage. A result that is said "so far" is none yet: it waits for a no-fault run.
#
# Results go to faults-<name>.results.json. They hold for these files, this list and
# this setup: a change of any of them starts again. A finished list with a setup starts
# again too, because what setup brings in can have changed.
set -u

unset CDPATH
SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/faults.sh"
HERE="${SELF%/*}"
for lib in hidden-chars.sh names.sh; do
  # shellcheck disable=SC1090 # the two files beside this one
  . "$HERE/$lib" || { printf 'faults: could not read %s\n' "$lib" >&2; exit 1; }
done

BATCH_MAX=540
LIMIT_MAX=300
# Not lower: bats names a hanging test only at its own limit, often 60 s. Stopped before
# that, the hang names no test (measured: 5 of the 237 faults of one run).
LIMIT_MIN=90
# Once a run has named the failed test, the wait above has done its work. From here on, or
# from 4 times the whole file with no fault, a run that is caught already is stopped. Only
# where a failed line is final: what prints TAP, or has its own patterns, can print that a
# test failed, try it again, and end well.
NAMED_MIN=30
FINAL=' node pytest go '

# A failure that says one of these can come from a fault running beside it. Exact errors,
# and not words: "port" is in "report", and a test about a lock says "lock".
SHARED='EADDRINUSE|address already in use|ECONNREFUSED|ECONNRESET|connection refused|database is locked|SQLITE_BUSY|out of memory|ENOMEM|cannot allocate memory|ENOSPC|no space left|EMFILE|too many open files|resource temporarily unavailable'
# A test that the runner itself stopped at its time limit.
TIMED='# timeout after [0-9]+s|test timed out after'

say() { printf 'faults: %s\n' "$*" >&2; }
die() { say "$*"; exit 1; }

# --- a program that fails --------------------------------------------------

# A program can fail in the middle: a full disk, no memory. What came until then looks like
# an answer, and can say too much. So each program with a say in a verdict or in the record
# has a function of its name here. It leaves a mark when the program fails, also in a pipe,
# in a subshell and in a worker, and sound stops the call before an answer is used for
# good. Where a failure is normal, the script says `command`. And no reader of a pipe stops
# early: the program that writes into it would fail then, with nothing wrong.
work=''
# checked <highest normal status> <program> [<argument>...]
checked() {
  local most="$1" rc=0
  shift
  command "$@" || rc=$?
  if [ "$rc" -gt "$most" ]; then lost; fi
  return "$rc"
}
awk() { checked 0 awk "$@"; }
cat() { checked 0 cat "$@"; }
cmp() { checked 1 cmp "$@"; }
comm() { checked 0 comm "$@"; }
cut() { checked 0 cut "$@"; }
find() { checked 0 find "$@"; }
git() { checked 0 git "$@"; }
grep() { checked 1 grep "$@"; }
head() { checked 0 head "$@"; }
jq() { checked 0 jq "$@"; }
mkdir() { checked 0 mkdir "$@"; }
mv() { checked 0 mv "$@"; }
sed() { checked 0 sed "$@"; }
sort() { checked 0 sort "$@"; }
tail() { checked 0 tail "$@"; }
tr() { checked 0 tr "$@"; }
wc() { checked 0 wc "$@"; }

# lost — something failed, or could not be written. The mark is a file that is there from
# the start and is emptied: that needs no room on the disk. Before there is a work folder
# each call is looked at by hand. The watcher of a command is killed in the middle of what
# it does, so a failure there says nothing: what it leaves is looked at when it is used.
WATCHER=''
lost() {
  if [ -z "$work" ] || [ -n "$WATCHER" ]; then return 0; fi
  { : > "$work/whole"; } 2> /dev/null
}
whole() { [ -s "$work/whole" ]; }
sound() {
  whole && return
  # A worker says this by a file that it empties: that needs no room on the disk.
  [ -s "$work/copied" ] || say 'no copy could be made'
  die "a program failed, or what it gave could not be written in ${TMPDIR:-/tmp}, so nothing of this call is recorded"
}

# line <name> <file> — the one line of a small file that this script wrote, in that
# variable. A line that was cut has no end. 0 then, as some are counted with.
line() {
  if ! IFS= read -r "$1" < "$2"; then
    lost
    printf -v "$1" 0
  fi
}

# With no time all waits would be for ever, so sound stands in each loop that waits.
now() { checked 0 date +%s || echo 0; }

JQB=''
jq_b_probe() { if command jq -b -n 1 > /dev/null 2>&1; then JQB=-b; fi; }
jqs() { jq ${JQB:+"$JQB"} "$@"; }

# plain — text that a terminal cannot act on: a test can print a control character that
# moves the cursor, or a hidden one that turns the text round.
plain() {
  LC_ALL=C awk '{ gsub(/\r$/, ""); gsub(/\t/, "  "); gsub(/[\001-\037\177]/, "?"); print }' \
    | jqs -Rr 'gsub("'"$HIDDEN_CHARS"'"; "?")' | tr -d '\r'
}
# ask <name> <argument of jq>... — what jq says, in that variable.
ask() {
  local name="$1" said
  shift
  said="$(jqs "$@")"
  printf -v "$name" '%s' "${said//$'\r'/}"
}

# --- one command -----------------------------------------------------------

# run_cmd <folder> <command file> <log> <limit> [<tag> <level> <named>] — RC, SECS, and
# KILLED when it was stopped: at the limit, or after <named> seconds when what it printed
# until then is a catch, and is final. A test that never ends often names itself early. The command leads a process group of its own, so its signals are as a caller has
# them, and one kill reaches all it started. The command file writes its own id first, for
# a stop of this script to find.
run_cmd() {
  local dir="$1" cmd="$2" log="$3" limit="$4" tag="${5:-}" level="${6:-}" named="${7:-}" final=0 t0 pid dog
  case "$FINAL" in *" $RUNNER "*) final=1 ;; esac
  KILLED=0
  RC=0
  mkdir -p "$dir.tmp"
  rm -f "$log.cut"
  # The watcher empties this file when it stops the command: that needs no room on the disk.
  { printf '1\n' > "$log.runs" && : > "$log"; } || lost
  t0="$(now)"
  set -m
  (cd "$dir" && TMPDIR="$dir.tmp" exec bash "$cmd" "$dir.pid") > "$log" 2>&1 < /dev/null &
  pid=$!
  (
    WATCHER=1
    s0="$SECONDS"
    while [ $((SECONDS - s0)) -lt "$limit" ]; do
      sleep 1
      # With its folder gone the test is gone too, and its number can be another program's.
      if [ ! -d "$work" ]; then exit 0; fi
      if ! kill -0 "$MAIN"; then break; fi
      if [ -n "$tag" ] && [ $((SECONDS - s0)) -ge "$named" ] && [ "$final" = 1 ]; then
        named=$((SECONDS - s0 + 5))
        read_names "$log" "$work/$tag.names"
        RC=143
        KILLED=1
        judge "k$WC.a" "$tag" "$level"
        if [ "$V" = CAUGHT ]; then break; fi
      fi
    done
    # What a runner prints when it is told to stop is not a result: Node calls the test
    # that was running a failed one.
    cat "$log" > "$log.part" && mv "$log.part" "$log.cut"
    : > "$log.runs" || [ -d "$work" ] || exit 0
    kill -TERM -- "-$pid" || kill -TERM "$pid"
    sleep 5
    kill -KILL -- "-$pid" || kill -KILL "$pid"
  ) > /dev/null 2>&1 &
  dog=$!
  set +m
  printf '%s\n' "$dog" > "$dir.dog" || lost
  wait "$pid" || RC=$?
  kill -KILL -- "-$dog" 2> /dev/null || kill -KILL "$dog" 2> /dev/null
  wait "$dog" 2> /dev/null
  # What the test left running, in its group or out of it.
  kill -KILL -- "-$pid" 2> /dev/null
  strays "$WORK_RE/${dir##*/}/"
  rm -f "$dir.pid" "$dir.dog"
  # The call was killed: nobody waits for this answer.
  if ! kill -0 "$MAIN" 2> /dev/null; then drop "$dir"; exit 1; fi
  SECS=$(($(now) - t0))
  printf '%s\n' "$SECS" >> "$work/spent" || lost
  if [ ! -s "$log.runs" ]; then KILLED=1; mv "$log.cut" "$log"; fi
}

# strays <pattern> — end what a test started in a group of its own, and the rest of that
# group. Where pgrep is there, and only what has the path of the copy in its arguments.
strays() {
  local p group mine=''
  command -v pgrep > /dev/null 2>&1 || return 0
  for p in $(pgrep -f -- "$1" 2> /dev/null); do
    group="$(ps -o pgid= -p "$p" 2> /dev/null | tr -d ' ')"
    [ -n "$mine" ] || mine="$(ps -o pgid= -p "$$" 2> /dev/null | tr -d ' ')"
    if [ -n "$group" ] && [ "$group" != "$mine" ]; then kill -KILL -- "-$group" 2> /dev/null; fi
    kill -KILL "$p" 2> /dev/null
  done
}

# wipe <folder>... — a test can leave a folder that cannot be opened or written. Only the
# folders get other rights: a file here can be a hard link to one that is not ours.
wipe() {
  if rm -rf -- "$@" 2> /dev/null; then return 0; fi
  command find "$@" -type d ! -perm -500 -exec chmod u+rwx {} \; 2> /dev/null
  command find "$@" -type d ! -perm -200 -exec chmod u+w {} + 2> /dev/null
  rm -rf -- "$@" 2> /dev/null
}
drop() { wipe "$1" "$1.tmp"; }

# read_names <log> <out> — one line for each test: P, F or S (skipped, or to do), then
# its name. Only lines a runner prints for one test. The forms were captured from Node 24,
# pytest 9, Go and bats 1.11. Node prints a file as a test when no test in it ran, and when
# it cannot load: such a line starts with p, f or s.
# shellcheck disable=SC2016 # an awk program: its $ names are its own
NAMES_AWK='
  function is_file(s,   l, got) {
    if (s !~ /[.][cm]?[jt]sx?$/) return 0
    if (!loaded) {
      loaded = 1
      while ((got = (getline l < ENVIRON["PATHS"])) > 0) while (sub(/^[^\/]*\//, "", l)) file[l] = 1
      if (got < 0) exit 3
    }
    gsub(/\\/, "/", s); sub(/^\.\//, "", s)
    return s in file
  }
  { gsub(/\033\[[0-9;]*[A-Za-z]/, ""); sub(/\r$/, ""); s = $0; r = "" }
  kind == "tap" {
    if (s ~ /^(    )*ok [0-9]+( |$)/) r = "P"
    else if (s ~ /^(    )*not ok [0-9]+( |$)/) r = "F"
    else next
    sub(/^ *(not )?ok [0-9]+ */, "", s); sub(/^- /, "", s)
    if (match(s, /(^| )#[ \t]*([Ss][Kk][Ii][Pp]([Pp][Ee][Dd])?|[Tt][Oo][Dd][Oo])([^A-Za-z0-9_-]|$)/)) { r = "S"; s = substr(s, 1, RSTART - 1) }
    else if (match(s, / # timeout after [0-9]+s$/)) s = substr(s, 1, RSTART - 1)
    gsub(/\\#/, "#", s)
  }
  kind == "node" {
    sub(/^ +/, "", s)
    if (s !~ / \([0-9.]+ms\)( # .*)?$/) next
    if (index(s, "\342\234\224 ") == 1) r = "P"
    else if (index(s, "\342\234\226 ") == 1) r = "F"
    else if (index(s, "\357\271\243 ") == 1) r = "S"
    else next
    if (s ~ /ms\) # /) r = "S"
    sub(/^[^ ]+ /, "", s); sub(/ \([0-9.]+ms\)( # .*)?$/, "", s)
  }
  kind == "pytest" {
    if (s !~ /::/) next
    sub(/ +\[ *[0-9]+%\]$/, "", s)
    if (!match(s, / (PASSED|FAILED|SKIPPED|XFAIL|XPASS)( \(.*\))?$/)) next
    r = substr(s, RSTART + 1, 1)
    if (r == "X") r = "S"
    s = substr(s, 1, RSTART - 1)
  }
  kind == "go" {
    if (s !~ /^ *--- (PASS|FAIL|SKIP): .+ \([0-9.]+s\)$/) next
    sub(/^ *--- /, "", s); r = substr(s, 1, 1)
    sub(/^[A-Z]+: /, "", s); sub(/ \([0-9.]+s\)$/, "", s)
  }
  r != "" && (s != "" || kind == "tap") {
    if (kind == "tap" || kind == "node") {
      sub(/^.*[\/\\]dk-faults[.][^\/\\]*[\/\\][^\/\\]*[\/\\]/, "", s)
      if (is_file(s)) r = tolower(r)
    }
    print r " " s
  }'
read_names() {
  if [ "$RUNNER" = own ]; then
    # shellcheck disable=SC2016 # a jq program: its $ names are its own
    jqs -Rr --slurpfile c "$work/setup.json" 'sub("\r$"; "") | gsub("\u001b\\[[0-9;]*[A-Za-z]"; "") as $l
      | $c[0] as $c | ([$l | capture($c.failed) | .name // ""] | first // null) as $f
      | if $f != null then "F " + $f else ([$l | capture($c.passed) | .name // ""] | first // null) | strings | "P " + . end' "$1" > "$2"
  else
    PATHS="$work/paths" LC_ALL=C awk -v kind="$RUNNER" "$NAMES_AWK" "$1" > "$2"
  fi
}

# --- the no-fault runs -----------------------------------------------------

# linked <command>... — the command, told to make a link where a link is to be. Git Bash
# makes a copy of the file otherwise, and a test that reads by that name never sees a
# fault. The tests are not told: they have what the person has.
LINKS='winsymlinks:nativestrict'
linked() { MSYS="${MSYS:-} $LINKS" "$@"; }

# room <at once> — a copy could not be made. The copies of faults beside it can have taken the
# room, so it is made again later. Else no run comes of this.
room() {
  if [ "$1" -gt 1 ]; then return 0; fi
  : > "$work/copied"
  lost
  return 1
}

# control <command> <tag> <end> — one no-fault run in a copy of its own. Writes <tag>.names,
# .words, .secs (the command) and .cost (with its copy), and last <tag>.why, which is empty
# when it was green. No <tag>.why: there was no time. The first one of a call has as much
# as any can have.
control() {
  local c="$1" tag="$2" end="$3" limit="$TIMEOUT" left why='' said t0 capped=0
  t0="$(now)"
  if [ "$t0" -ge "$end" ]; then return 0; fi
  if [ -f "$work/k$c.limit" ]; then line limit "$work/k$c.limit"; fi
  if ! linked cp -RPp "$work/ready" "$work/$tag.d"; then
    drop "$work/$tag.d"
    case "$tag" in *.by*) room "$TASKS" ;; *) room 1 ;; esac || return 0
    { : > "$work/$tag.names" && : > "$work/$tag.words" && printf '0\n' > "$work/$tag.secs" && printf '0\n' > "$work/$tag.cost" \
      && printf 'could not be tried: no copy could be made' > "$work/$tag.why"; } || lost
    return 0
  fi
  left=$((end - $(now)))
  if [ "$left" -lt 1 ]; then drop "$work/$tag.d"; return 0; fi
  if [ "$left" -lt "$limit" ]; then limit="$left"; capped=1; fi
  run_cmd "$work/$tag.d" "$work/k$c.sh" "$work/$tag.log" "$limit"
  drop "$work/$tag.d"
  if [ "$KILLED" = 1 ] && [ "$capped" = 1 ] && [ "$tag" != "k$FIRST.a" ]; then return 0; fi
  read_names "$work/$tag.log" "$work/$tag.names"
  words "$work/$tag.log" > "$work/$tag.words"
  # The first failed test, or whether one passed. A name that is a file is a test only when
  # the list names it.
  # shellcheck disable=SC2016 # an awk program: its $ names are its own
  said="$(LC_ALL=C awk '
    part == 1 { listed[$0] = 1; next }
    /^[Ff] / && !failed { failed = 1; name = substr($0, 3) }
    /^P ./ || (/^p / && substr($0, 3) in listed) { passed = 1 }
    END { if (failed) print "F" name; else print passed ? "P" : "none" }' part=1 "$work/k$c.tests" part=2 "$work/$tag.names")"
  if [ "$KILLED" = 1 ]; then why="did not end in $limit s"
  else
    case "$said" in
      F*) why="failed: ${said#F}" ;;
      *) if [ "$RC" -ne 0 ]; then why="ended with exit status $RC"; elif [ "$said" != P ]; then why='printed no passed test that can be read'; fi ;;
    esac
  fi
  { printf '%s\n' "$SECS" > "$work/$tag.secs" && printf '%s\n' "$(($(now) - t0))" > "$work/$tag.cost"; } || lost
  if ! printf '%s' "$why" > "$work/$tag.why.part" || ! mv "$work/$tag.why.part" "$work/$tag.why"; then lost; fi
}

green() { [ -f "$work/$1.why" ] && [ ! -s "$work/$1.why" ]; }

# focus_control <fault> — a focus that failed must pass with no fault: a test can need the
# ones before it. Asked only when one failed, and not again when an answer is there. Sets
# FOCUS to the tag of the answer, or to nothing when there was no time.
# Two workers can ask at once, so each writes under a name of its own: in Git Bash a file
# that takes the name of another is away for a moment, and the other worker looks then.
focus_control() {
  focus_answer
  if [ -n "$FOCUS" ]; then return 0; fi
  (control "$FC" "k$FC.a.by$1" "$HARD")
  # Again, for all: this one can have run out of time where another did not.
  focus_answer
}

# focus_answer — FOCUS from the answers that are there. One that is not green counts more
# than a green one: a focus that failed once with no fault proves nothing.
focus_answer() {
  local f
  FOCUS=''
  for f in "$work/k$FC.a.why" "$work/k$FC.a.by"*.why; do
    if [ ! -f "$f" ]; then continue; fi
    if [ -n "$FOCUS" ] && [ ! -s "$f" ]; then continue; fi
    FOCUS="${f##*/}"
    FOCUS="${FOCUS%.why}"
    if [ -s "$f" ]; then return 0; fi
  done
}

# --- one fault -------------------------------------------------------------

# overlay <fault> — the edited files, made once, in o<fault>.<n>, with their paths in
# o<fault>.<n>.path. Sets WHY and fails when an edit does not land.
overlay() {
  local i="$1" e=0 n k file made src p rest count
  line n "$work/f$i.edits"
  OVER=0
  while [ "$e" -lt "$n" ]; do
    line file "$work/f$i.e$e"
    k=0
    # One file can have two names, where the letter case does not count.
    while [ "$k" -lt "$OVER" ]; do
      line made "$work/o$i.$k.path"
      if [ "$work/ready/$made" -ef "$work/ready/$file" ]; then break; fi
      k=$((k + 1))
    done
    src="$work/o$i.$k"
    if [ "$k" -eq "$OVER" ]; then
      p="$work/ready"
      rest="$file"
      while [ -n "$rest" ]; do
        p="$p/${rest%%/*}"
        case "$rest" in */*) rest="${rest#*/}" ;; *) rest='' ;; esac
        if [ -L "$p" ]; then WHY="edit $((e + 1)): $file goes through a link"; return 1; fi
      done
      if [ ! -f "$p" ]; then WHY="edit $((e + 1)): there is no such file in the copy: $file"; return 1; fi
      jqs -Rsj . "$p" > "$src" 2> /dev/null || lost
      if ! cmp -s "$p" "$src"; then WHY="edit $((e + 1)): $file is not UTF-8 text"; return 1; fi
      printf '%s\n' "$file" > "$src.path" || lost
      OVER=$((OVER + 1))
    fi
    # shellcheck disable=SC2016 # a jq program: its $ names are its own
    ask count -Rs --slurpfile l "$work/list.json" --argjson i "$i" --argjson e "$e" \
      'split($l[0][$i].edits[$e].old) | length - 1' "$src"
    if [ "$count" != 1 ]; then WHY="edit $((e + 1)): the old text is in $file $count times, and it must be there once"; return 1; fi
    # shellcheck disable=SC2016 # a jq program: its $ names are its own
    if ! jqs -Rsj --slurpfile l "$work/list.json" --argjson i "$i" --argjson e "$e" \
      '$l[0][$i].edits[$e] as $d | split($d.old) | join($d.new)' "$src" > "$src.new" || ! mv "$src.new" "$src"; then
      lost
      WHY="edit $((e + 1)): $file could not be written"
      return 1
    fi
    e=$((e + 1))
  done
  k=0
  while [ "$k" -lt "$OVER" ]; do
    line made "$work/o$i.$k.path"
    if ! cmp -s "$work/o$i.$k" "$work/ready/$made"; then return 0; fi
    k=$((k + 1))
  done
  WHY='the edits change no byte'
  return 1
}

# judge <no-fault names> <tag> <focus|whole> [<other no-fault names>] — V and WHY, and in
# <tag>.by the failed tests that count: those that passed with no fault, and did not pass
# as often now. A file that does not load, and a fixture that breaks, print failed lines
# too. Tests can share a name, and a runner can try one again, so passes are counted. A
# name that is a file counts only when the list names it. With a second no-fault run, a
# test must have passed in both. A focus has only its own test to answer for.
# shellcheck disable=SC2016 # an awk program: its $ names are its own
JUDGE_AWK='
  BEGIN { want = ENVIRON["FAULT_TEST"] }
  { r = substr($0, 1, 1); name = substr($0, 3) }
  part == 1 { if (r == "P" || r == "p") was[name]++; next }
  part == 3 { if (r == "P" || r == "p") also[name] = 1; next }
  r == "P" || r == "p" { passed[name]++ }
  r == "F" || r == "f" { failed++; if (name != "" && (r == "F" || name == want) && name in was && (!both || name in also) && !(name in seen)) { seen[name] = 1; order[++m] = name } }
  END {
    for (i = 1; i <= m; i++) if (passed[order[i]] + 0 < was[order[i]]) by[++n] = order[i]
    if (level == "focus" && !(want in was)) { print "?"; print "it passes no test named \"" want "\" with no fault"; exit }
    if (rc != 0 && n > 0) {
      print "CAUGHT"; print "by \"" by[1] "\"" (n > 1 ? " and " (n - 1) " more" : "") (want != "" && !(want in seen) ? ", and not by the test you named" : "") (killed ? ", and the command did not end" : "")
      for (i = 1; i <= n; i++) print by[i]
      exit
    }
    if (killed) { print "?"; print "the command did not end in " limit " s and named no failed test. If the code hangs, give the runner a time limit of its own, such as --test-timeout=5000 in Node, so that it names the test"; exit }
    if (rc != 0) { print "?"; print "the command ended with " rc " and names no failed test that passes with no fault"; exit }
    if (failed) { print "?"; print "a test failed, but the command ended with 0"; exit }
    if (level == "focus") {
      if (want in passed) { print "SURVIVED"; print "the test passed" }
      else { print "?"; print "it ran no test named \"" want "\"" }
      exit
    }
    if (want != "" && !(want in was)) { print "?"; print "the command with no fault passes no test named \"" want "\""; exit }
    for (name in was) if (passed[name] + 0 < was[name]) { print "?"; print "nothing failed, but \"" name "\" did not run" (was[name] > 1 ? " as often as before" : ""); exit }
    print "SURVIVED"; print "every test passed"
  }'
judge() {
  FAULT_TEST="$TEST" LC_ALL=C awk -v rc="$RC" -v killed="$KILLED" -v limit="$LIMIT" -v level="$3" -v both="${4:+1}" "$JUDGE_AWK" \
    part=1 "$work/$1.names" part=3 "${4:+$work/$4.names}" part=2 "$work/$2.names" > "$work/$2.verdict"
  { IFS= read -r V && IFS= read -r WHY; } < "$work/$2.verdict" || lost
  sed 1,2d "$work/$2.verdict" > "$work/$2.by"
}

# attempt <fault> <focus|whole> <beside|alone> — one command with the fault in a
# fresh copy. Sets V and WHY, and SUSPECT when what runs beside it could be the reason: 1,
# or the level of a test that ran out of time. Writes one line of evidence. LEFT: the call
# ran out of time, which says nothing about the fault.
attempt() {
  local i="$1" level="$2" how="$3" c tag left capped=0 k=0 made to early
  tag="a$i.$level.$how"
  if [ "$level" = focus ]; then c="$FC"; else c="$WC"; fi
  SUSPECT=0
  KILLED=0
  RC=''
  SECS=0
  : > "$work/$tag.by"
  : > "$work/$tag.names"
  if [ "$(now)" -ge "$HARD" ]; then V=LEFT; return; fi
  if ! linked cp -RPp "$work/ready" "$work/$tag.d"; then
    V='?'
    WHY='no copy could be made'
    if [ "$how" = beside ]; then room "$TASKS"; else room 1; fi && SUSPECT=1
    drop "$work/$tag.d"
    return
  fi
  while [ "$k" -lt "$OVER" ]; do
    line made "$work/o$i.$k.path"
    to="$work/$tag.d/$made"
    # A setup can leave a file that cannot be written. The code with no fault must not be
    # what runs.
    { cat "$work/o$i.$k" > "$to" || { chmod u+w "$to" && cat "$work/o$i.$k" > "$to"; }; } 2> /dev/null
    if ! cmp -s "$work/o$i.$k" "$to"; then V='?'; WHY="the fault could not be written into the copy: $made"; drop "$work/$tag.d"; return; fi
    k=$((k + 1))
  done
  line LIMIT "$work/k$WC.limit"
  line early "$work/k$WC.named"
  left=$((HARD - $(now)))
  if [ "$left" -lt 1 ]; then V=LEFT; drop "$work/$tag.d"; return; fi
  if [ "$left" -lt "$LIMIT" ]; then LIMIT="$left"; capped=1; fi
  run_cmd "$work/$tag.d" "$work/k$c.sh" "$work/$tag.log" "$LIMIT" "$tag" "$level" "$early"
  drop "$work/$tag.d"
  read_names "$work/$tag.log" "$work/$tag.names"
  judge "k$WC.a" "$tag" "$level"
  if [ "$KILLED" = 1 ] && [ "$capped" = 1 ]; then V=LEFT; return; fi
  if [ "$level" = focus ] && [ "$V" = CAUGHT ]; then
    focus_control "$i"
    if [ -z "$FOCUS" ]; then V=LEFT; return; fi
    if green "$FOCUS"; then judge "$FOCUS" "$tag" focus "k$WC.a"
    else V='?'; WHY="with no fault it $(cat "$work/$FOCUS.why")"; : > "$work/$tag.by"; fi
  fi
  if [ "$V" != SURVIVED ]; then
    words "$work/$tag.log" > "$work/$tag.words"
    if [ -n "$(LC_ALL=C comm -13 "$work/k$WC.a.words" "$work/$tag.words")" ] \
      || { [ "$KILLED" = 0 ] && [ "$RC" -gt 128 ]; }; then SUSPECT=1
    elif [ "$V" = CAUGHT ] && { [ "$KILLED" = 1 ] || grep -aqE "$TIMED" "$work/$tag.log"; }; then SUSPECT="$level"; fi
  fi
  evidence "$tag" "$level" "$how"
}

# words <log> — the exact errors in it that a neighbour can cause, one on each line.
words() { LC_ALL=C grep -aoiE "$SHARED" "$1" | LC_ALL=C tr '[:upper:]' '[:lower:]' | LC_ALL=C sort -u; }

# evidence <tag> <level> <how> — one line for this run. No log is written over another.
evidence() {
  local tag="$1" log n
  n="$(grep -c . "$work/e$i")"
  log="$LOGS/$i-$((n + 1))-$2-$3.txt"
  rm -f -- "$log"
  tail -c 65536 "$work/$tag.log" > "$log" || lost
  # shellcheck disable=SC2016 # a jq program: its $ names are its own
  jqs -nc --arg level "$2" --arg how "$3" --arg v "$V" --arg why "$WHY" --arg log "$log" --argjson rc "$RC" \
    --argjson s "$SECS" --rawfile by "$work/$tag.by" \
    '{level: $level, how: $how, verdict: (if $v == "?" then "INCONCLUSIVE" else $v end), why: $why,
      by: ($by | split("\n") | map(select(. != ""))), exit: $rc, seconds: $s, log: $log}' >> "$work/e$i" || lost
}

# load <fault> — its commands and its test.
load() { { read -r FC && read -r WC && IFS= read -r TEST; } < "$work/f$1" || lost; }

# one_fault <fault> <beside|alone> [whole] — the focus, then the whole file unless the focus
# caught it. Sets V, WHY and SUSPECT.
one_fault() {
  local i="$1" how="$2" only="${3:-}" focus_passed=0 hung='' note=''
  SUSPECT=0
  load "$i"
  if ! overlay "$i"; then V=NOT-LANDED; return; fi
  if ! green "k$WC.a"; then V='?'; WHY="the whole command with no fault $(cat "$work/k$WC.a.why")"; return; fi
  if [ "$FC" != - ] && [ -z "$only" ]; then
    attempt "$i" focus "$how"
    case "$V" in
      CAUGHT | LEFT) return ;;
      SURVIVED) focus_passed=1 ;;
      # Another test of the file can still see it, and print its name before the hang.
      *) if [ "$KILLED" = 1 ]; then hung="$WHY"; else note=". Its focus was not used: $WHY"; fi ;;
    esac
  fi
  attempt "$i" whole "$how"
  if [ "$V" = LEFT ] && [ -n "$hung" ]; then V='?'; WHY="$hung"; SUSPECT=0; return; fi
  WHY="$WHY$note"
  # Passed alone and failed among the others: the other tests, or what ran beside it.
  if [ "$V" = CAUGHT ] && [ "$focus_passed" = 1 ] && grep -qxF -- "$TEST" "$work/a$i.whole.$how.by"; then SUSPECT=1; fi
}

# settle <fault> <verdict> <why> [<disagree>] — the result of one fault, whole or not at all.
settle() {
  # shellcheck disable=SC2016 # a jq program: its $ names are its own
  if ! jqs -s --slurpfile l "$work/list.json" --argjson i "$1" --arg v "$2" --arg why "$3" --argjson d "${4:-false}" \
    '{id: $l[0][$i].id, verdict: (if $v == "?" then "INCONCLUSIVE" else $v end), why: $why,
      by: (last(.[] | select(.verdict == "CAUGHT") | .by) // []), disagree: $d, runs: .}' "$work/e$1" > "$work/r$1.part" \
    || ! mv "$work/r$1.part" "$work/r$1"; then lost; fi
}

# stands <fault> <a|z> — a result stands only when the no-fault run after it is green.
stands() {
  local disagree
  if green "k$WC.$2"; then return 0; fi
  ask disagree .disagree "$work/r$1"
  settle "$1" '?' "after the faults, the whole command with no fault $(cat "$work/k$WC.$2.why"), so what it said before is not proven" "$disagree"
}

# --- the workers: this script again, one for each fault or no-fault run ----

case "${1:-}" in
  --control | --control-end | --one)
    work="$2"
    # shellcheck disable=SC1090,SC1091 # written by this script, quoted with %q
    . "$work/vars" || { lost; exit 0; }
    i="$3"
    kill -0 "$MAIN" 2> /dev/null || exit 0
    # Another one failed, so nothing of this call counts.
    whole || exit 0
    case "$1" in
      --control)
        # The first faults in the list come first. A late start waits for the next call.
        if [ "$(now)" -gt "$FIRST_BY" ] && [ "$i" != "$FIRST" ]; then exit 0; fi
        control "$i" "k$i.a" "$END"
        ;;
      --control-end) control "$i" "k$i.z" "$((END + BATCH / 18))" ;;
      --one)
        load "$i"
        cost=0
        line cost "$work/k$WC.a.cost"
        if [ $(($(now) + cost)) -gt "$START_BY" ]; then exit 0; fi
        : > "$work/e$i" || lost
        one_fault "$i" beside
        if [ "$V" = LEFT ]; then exit 0; fi
        if [ "$SUSPECT" != 0 ] && [ "$TASKS" -gt 1 ]; then
          printf '%s\n%s\n%s\n' "$V" "$WHY" "$SUSPECT" > "$work/w$i" || lost
        else
          settle "$i" "$V" "$WHY"
        fi
        ;;
    esac
    exit 0
    ;;
esac

# --- the call --------------------------------------------------------------

START="$(now)"
usage() { say 'usage: faults.sh <feature> <list> [--again <id>]...'; exit 64; }
[ $# -ge 2 ] || usage
feature="$1"
list="$2"
shift 2
again=()
while [ $# -gt 0 ]; do
  if [ "$1" != --again ] || [ -z "${2:-}" ]; then usage; fi
  again+=("$2")
  shift 2
done

for tool in jq git tar awk xargs; do
  type -P "$tool" > /dev/null || die "$tool is required and was not found on PATH"
done
jq_b_probe
# A GIT_DIR in the environment would lead every copy back to the project.
names="$(git rev-parse --local-env-vars)" || die 'git could not name the variables that it reads'
# shellcheck disable=SC2086 # one name on each line, none with a space
unset $names

run_name_ok "$feature" || die 'the feature name is letters of any language, digits, dot, dash and underscore only'
case "$feature" in .* | -*) die 'the feature name starts with a dot or a dash' ;; esac
pre="$(git rev-parse --show-prefix 2> /dev/null)" || die 'not inside a git work tree'
[ -z "$pre" ] || die "run this from the repository's top level"
TOP="$(pwd -P)"
RD=".delivery-kit/runs/$feature"
for d in .delivery-kit .delivery-kit/runs "$RD"; do
  [ ! -L "$d" ] || die "$d is a link, so it is not used"
  [ -d "$d" ] || die "there is no run at $RD"
done
tracked="$(git ls-files -- ':(literal,icase).delivery-kit')" || die 'git could not list the tracked files'
[ -z "$tracked" ] || die '.delivery-kit is tracked in git, so what it holds may not be yours. It is not used'

base="${list##*/}"
base="${base%.json}"
run_name_ok "$base" || die 'the name of the list is letters of any language, digits, dot, dash and underscore only'
list_s=''
shown list_s "$list"
case "$list" in
  "$RD"/faults-*.results.json) die "$list_s holds results, not faults" ;;
  "$RD"/faults-*.json) case "${list#"$RD"/}" in */*) die "the list must be $RD/faults-<name>.json" ;; esac ;;
  *) die "the list must be $RD/faults-<name>.json" ;;
esac
SETUP="$RD/fault-setup.json"
RESULTS="$RD/$base.results.json"
ALL_LOGS="$RD/$base.logs"
LOCK="$RD/faults.lock"
for f in "$list" "$SETUP" "$RD/progress.json" "$RESULTS" "$ALL_LOGS" "$LOCK" "$LOCK.next"; do
  [ ! -L "$f" ] || die "$f is a link, so it is not used"
done
[ ! -e "$RESULTS" ] || [ -f "$RESULTS" ] || die "$RESULTS is not a file"
[ -f "$list" ] || die "there is no list at $list_s"
[ -f "$SETUP" ] || die "there is no $SETUP. It holds at least {\"runner\": \"tap\"}: tap, node, pytest or go, or two patterns"
[ -f "$RD/progress.json" ] || die "there is no run at $RD"
[ -w "$RD" ] || die "$RD cannot be written"

MAX="$(jqs -r '.config? | if type == "object" and .maxParallelFaults != null then .maxParallelFaults else 4 end
  | if type == "number" and (. == 1 or . == 2 or . == 3 or . == 4) then floor else "bad" end' "$RD/progress.json" 2> /dev/null | tr -d '\r')"
case "$MAX" in [1-4]) ;; *) die "config.maxParallelFaults in $RD/progress.json is not 1, 2, 3 or 4" ;; esac

work="$(mktemp -d "${TMPDIR:-/tmp}/dk-faults.XXXXXX" 2> /dev/null)" || die 'could not make a temporary folder'
work="$(cd "$work" && pwd -P)" || die 'could not open the temporary folder'
MAIN=$$
XPID=''
NEW_LOGS=''
# shellcheck disable=SC2329 # called by the trap below
finish() {
  local f
  for f in "$LOCK" "$LOCK.next"; do
    if [ -f "$f" ] && [ "$(command cat "$f" 2> /dev/null)" = "$$" ]; then rm -f "$f"; fi
  done
  wipe "$work" ${NEW_LOGS:+"$NEW_LOGS"}
}
trap finish EXIT
printf '1\n' > "$work/copied"
printf '1\n' > "$work/whole"
whole || die "could not write in ${TMPDIR:-/tmp}"
# The same path as a pattern, for pgrep. A part of it would fit other programs too.
WORK_RE="$(printf '%s\n' "$work" | sed 's/[][\\.*^$+?(){}|]/\\&/g')"
sound
# A stop: the workers first, so that none starts another test, then the tests, each in a
# group of its own. Twice, for one that was just starting.
# shellcheck disable=SC2329 # called by the trap below
stop() {
  local f n=0
  trap '' TERM INT HUP
  exec 2> /dev/null
  if [ -n "$XPID" ]; then kill -KILL -- "-$XPID" || kill -KILL "$XPID"; fi
  while [ "$n" -lt 2 ]; do
    for f in "$work"/*.pid "$work"/*.dog; do
      [ -f "$f" ] || continue
      kill -KILL -- "-$(command cat "$f")" || kill -KILL "$(command cat "$f")"
    done
    strays "$WORK_RE/"
    n=$((n + 1))
    if [ "$n" -lt 2 ]; then sleep 1; fi
  done
  exit 143
}
trap stop TERM INT HUP

# --- the setup file and the list, each judged whole ------------------------

# shellcheck disable=SC2016 # a jq program: its $ names are its own
why="$(jqs -rs '
  def bad($p): try ("" | test($p) | false) catch true;
  if length != 1 or (.[0] | type) != "object" then "is not one JSON object"
  else .[0]
  | (keys - ["runner", "passed", "failed", "example", "setup", "timeout", "batchSeconds", "facts"]) as $more
  | if $more != [] then "holds a key that is not known: \($more[0])"
    elif has("runner") and (.runner | IN("tap", "node", "pytest", "go") | not) then "runner is not tap, node, pytest or go. For another one, give the patterns passed and failed"
    elif has("runner") and (has("passed") or has("failed")) then "gives a runner and patterns: give one of them"
    elif has("runner") | not then
      if ([.passed, .failed] | all(type == "string" and test("\\(\\?<name>"))) | not then "gives no runner, so it needs the patterns passed and failed, each with a group (?<name>...)"
      elif bad(.passed) or bad(.failed) then "holds a pattern that cannot be read"
      elif ([.example.passed?, .example.failed?] | all(type == "string")) | not then "needs example: {passed, failed}, one real line of each kind"
      else . as $s
      | def names($line; $p): [$line | capture($p).name | strings | select(. != "")] | length;
        if names(.example.passed; $s.passed) == 0 then "has a passed pattern that does not match the example of a passed test"
        elif names(.example.failed; $s.failed) == 0 then "has a failed pattern that does not match the example of a failed test"
        elif ([.example.passed | capture($s.failed)] | length) != 0 then "has a failed pattern that matches the example of a passed test"
        elif ([.example.failed | capture($s.passed)] | length) != 0 then "has a passed pattern that matches the example of a failed test"
        else empty end
      end
    else empty end,
    (if has("setup") and (.setup | type != "array" or length == 0 or any(type != "string") or .[0] == "") then "setup is not a list of arguments" else empty end),
    (if has("timeout") and (.timeout | type != "number" or . < 1 or . != floor) then "timeout is not a whole number of seconds" else empty end),
    (if has("batchSeconds") and (.batchSeconds | type != "number" or . < 1 or . != floor) then "batchSeconds is not a whole number of seconds" else empty end)
  end' "$SETUP" 2> /dev/null)" || why='is not one JSON object'
[ -z "$why" ] || die "$SETUP $(printf '%s\n' "$why" | head -n 1 | plain)"
cat "$SETUP" > "$work/setup.json" || lost

# shellcheck disable=SC2016 # a jq program: its $ names are its own
why="$(jqs -rs '
  def words: type == "array" and length > 0 and all(type == "string") and .[0] != "";
  def line: type == "string" and . != "" and (test("[\u0000-\u001f\u007f]") | not);
  if length != 1 or (.[0] | type) != "array" then "is not one JSON array of faults"
  elif .[0] == [] then "holds no fault"
  else .[0] | (.[] | if type != "object" then "holds a fault that is not an object"
    else (.id | if type == "string" and test("^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$") then . else null end) as $id
    | if $id == null then "holds a fault whose id is not 1 to 64 letters, digits, dots, dashes or underscores"
      else (keys - ["id", "edits", "test", "focus", "whole"]) as $more
      | "has in \($id) " + (
        if $more != [] then "a key that is not known: \($more[0])"
        elif (.whole | words) | not then "no whole: the command that runs the whole test file, as a list of arguments"
        elif has("focus") and (.focus | words | not) then "a focus that is not a list of arguments"
        elif has("focus") and (has("test") | not) then "a focus with no test: name the test it runs"
        elif has("test") and (.test | line | not) then "a test that is not a name on one line"
        elif (.edits | type != "array" or length == 0) then "no edits"
        else (.edits | map(
          if type != "object" or (keys != ["file", "new", "old"]) then "an edit that is not {file, old, new}"
          elif (.old | type != "string" or . == "") then "an edit whose old text is empty"
          elif (.new | type != "string") then "an edit whose new text is not text"
          elif (.file | line | not) or (.file | startswith("/") or test("^[A-Za-z]:|\\\\")) or (.file | split("/") | any(. == "" or . == "." or . == ".." or ascii_downcase == ".git"))
          then "an edit whose file is not a path inside the project"
          else empty end) | first // empty)
        end) end end),
    ([.[] | .id?] | group_by(.) | map(select(length > 1) | .[0] | tostring) | first // empty | "holds the id \(.) twice")
  end' "$list" 2> /dev/null)" || why='is not one JSON array of faults'
[ -z "$why" ] || die "$list_s $(printf '%s\n' "$why" | head -n 1 | plain)"
cat "$list" > "$work/list.json" || lost

# shellcheck disable=SC2016 # a jq program: its $ names are its own
{
  read -r RUNNER
  read -r TIMEOUT
  read -r BATCH
} <<EOF
$(jqs -r --argjson t "$LIMIT_MAX" --argjson b "$BATCH_MAX" '(.runner // "own"), ([.timeout // $t, $t] | min), ([.batchSeconds // $b, $b] | min)' "$work/setup.json" | tr -d '\r')
EOF
sound
END=$((START + BATCH))


# --- one call at a time in a run -------------------------------------------

# A second pool beside this one would be eight at once. The lock holds the process id and
# appears whole, by a link. Waiting takes from this call's time, so it is bounded.
printf '%s\n' "$$" > "$work/lock" || lost
# claim <path> — put the lock there, if nothing is there. A folder on another disk cannot
# take a hard link: then a copy that refuses to write over a file does the same.
claim() {
  ln "$work/lock" "$1" 2> /dev/null && return 0
  if [ -e "$1" ] || [ -L "$1" ]; then return 1; fi
  (set -C; command cat "$work/lock" > "$1") 2> /dev/null
}
# What the lock says, with a dot after it: empty is no lock, and a dot is an empty one.
lock_says() { command cat "$LOCK" 2> /dev/null && echo .; }
empty=0
while :; do
  sound
  if [ -L "$LOCK" ] || { [ -e "$LOCK" ] && [ ! -f "$LOCK" ]; }; then die "$LOCK is not a plain file, so it is not used"; fi
  if claim "$LOCK"; then break; fi
  says="$(lock_says)"
  holder="${says%.}"
  holder="${holder%$'\n'}"
  if [ $(($(now) - START)) -ge $((BATCH / 2)) ]; then
    die "another call is running for this feature (process ${holder:-not known}). Run this one again when it has ended. If that process is something else, remove $LOCK and $LOCK.next"
  fi
  gone=0
  case "$holder" in
    # Another call can be writing it at this moment: look twice.
    '') if [ -n "$says" ] && [ "$empty" = 1 ]; then gone=1; fi; empty=1 ;;
    *[!0-9]*) gone=1 ;;
    "$$") gone=1 ;;
    # A process of another user refuses the signal, and is there.
    *) if ! kill -0 "$holder" 2> /dev/null && [ ! -d "/proc/$holder" ]; then gone=1; fi ;;
  esac
  # Only the one that holds the second lock may put it in the place of a dead one, and it
  # looks again first: another call can have done it since.
  if [ "$gone" = 1 ] && claim "$LOCK.next"; then
    if [ "$(lock_says)" = "$says" ] && command mv -f "$LOCK.next" "$LOCK"; then break; fi
    rm -f "$LOCK.next"
  fi
  sleep 1
done
READY_FROM="$(now)"

# --- the ready copy --------------------------------------------------------

mkdir "$work/ready" "$work/shared"
git ls-files -co --exclude-standard -z > "$work/all" || die 'git could not list the files'
links=0
tars='0 0'
while IFS= read -r -d '' f; do
  # The second: a temporary folder can be inside the project.
  case "/$f" in /.delivery-kit/* | */dk-faults.*/*) continue ;; esac
  # A file that was deleted is not there. A folder here is a submodule or a repository
  # inside this one: git does not hold its files.
  if [ -L "./$f" ]; then links=$((links + 1)); printf './%s\0' "$f" || lost
  elif [ -f "./$f" ]; then { printf './%s\0' "$f" && printf './%s\0' "$f" >&3; } || lost
  elif [ -d "./$f" ]; then printf '%s\n' "$f" >> "$work/folders" || lost; fi
done < "$work/all" > "$work/files" 3> "$work/plain" || lost
sound
if [ -s "$work/files" ]; then
  tar --null -T "$work/files" -cf - 2> "$work/tar" | linked tar -xf - -C "$work/ready" 2>> "$work/tar"
  tars="${PIPESTATUS[*]}"
  # A link that Windows did not let be made is missing here, or is a copy of a file.
  made="$(find "$work/ready" -type l -print0 | tr -dc '\0' | wc -c | tr -d ' ')"
  sound
  if [ "$links" -gt 0 ] && [ "$made" != "$links" ]; then
    die 'a link in the project is not a link in the copy, so a fault behind it would not be seen. On Windows, turn on Developer Mode, which lets a program make links'
  fi
  copied="$(cd "$work/ready" && find . \( -type f -o -type l \) -print0 | tr -dc '\0' | wc -c | tr -d ' ')"
  wanted="$(tr -dc '\0' < "$work/files" | wc -c | tr -d ' ')"
  sound
  [ "$copied" = "$wanted" ] || die "the copy is not whole: $copied of $wanted files. $(head -n 1 "$work/tar" | plain)"
fi
if [ -s "$work/folders" ]; then say "not in the copies, because git does not hold its files: $(head -n 1 "$work/folders" | plain). Let setup fetch it if a test needs it"; fi
(
  cd "$work/ready" && git init -q --template= . && git add -A -f . \
    && git -c user.name=faults -c user.email=faults@example.invalid -c commit.gpgsign=false \
      -c core.hooksPath=/dev/null commit -q --no-verify --allow-empty -m 'the files under test'
) > "$work/git" 2>&1 || die "the copy could not be made a git repository: $(tail -n 1 "$work/git" | plain)"

# The tree says which files, modes and links. git can store a line ending another way than
# the file has it, so the bytes are summed too. Not through a link: it can lead anywhere.
if [ -s "$work/plain" ]; then
  (cd "$work/ready" && xargs -0 cksum < "$work/plain") > "$work/sums" 2> /dev/null || die 'a file in the copy could not be read'
  # A tar can end in a file, or only warn, such as of an owner that it could not set.
  if [ "$tars" != '0 0' ]; then
    same=1
    xargs -0 cksum < "$work/plain" 2> /dev/null | cmp -s "$work/sums" - || same=0
    while IFS= read -r -d '' f; do
      if [ -x "$f" ]; then [ -x "$work/ready/$f" ]; else [ ! -x "$work/ready/$f" ]; fi || same=0
    done < "$work/plain"
    [ "$same" = 1 ] || die "the copy is not whole: a file in it is not as in the project. Run the command again. $(head -n 1 "$work/tar" | plain)"
  fi
fi
KEY="$( {
  git -C "$work/ready" rev-parse 'HEAD^{tree}'
  git hash-object --no-filters "$work/list.json" "$work/setup.json"
  if [ -s "$work/plain" ]; then cat "$work/sums"; fi
} | git hash-object --stdin)"
[ -n "$KEY" ] || die 'the files could not be hashed'
sound

total=0 has_setup='' finished=0
ask total length "$work/list.json"
ask has_setup -r 'has("setup")' "$work/setup.json"
# The record of the last call. Read before anything old is removed: one that could not be
# read is not one that is not there.
NARROW=0
held=''
if [ -f "$RESULTS" ]; then
  why="$(command jq -rs 'if length == 1 and (.[0] | type == "object" and (.key | type) == "string" and (.results | type) == "array")
    then .[0] | "\(.key) \(.narrow == true)" else empty end' "$RESULTS" 2> /dev/null)" || why=''
  held="${why//$'\r'/}"
  [ -n "$held" ] || die "$RESULTS could not be read. If it is broken, remove it, and the list starts again"
fi
if [ "${held% *}" = "$KEY" ]; then
  jqs '.results | map({key: .id, value: .}) | from_entries' "$RESULTS" > "$work/old.json" || lost
  if [ "${held#* }" = true ]; then NARROW=1; fi
  # What setup brings in is not in the key. So a finished list starts again.
  ask finished '[.[] | select(.open | not)] | length' "$work/old.json"
  if [ "$has_setup" = true ] && [ "${#again[@]}" -eq 0 ] && [ "$finished" = "$total" ]; then held=''; fi
else
  [ "${#again[@]}" -eq 0 ] || die "--again needs a result for these files, this list and this setup, and there is none. Run the list first"
  held=''
fi
sound
if [ -z "$held" ]; then
  printf '{}\n' > "$work/old.json" || lost
fi
# Each call keeps its logs in a folder of its own, with the next number. So the logs of the
# old results stay until the record has changed, and what is left of a call that was killed
# writes over no log. A call that records nothing takes its folder away again.
n=0
for f in "$ALL_LOGS"/*; do
  f="${f##*/}"
  case "$f" in 0* | *[!0-9]* | ??????????*) continue ;; esac
  if [ "$f" -gt "$n" ]; then n="$f"; fi
done
LOGS="$ALL_LOGS/$((n + 1))"
[ -d "$ALL_LOGS" ] || mkdir "$ALL_LOGS"
# Not one that is there already: it would be taken away with what it holds.
mkdir "$LOGS" || die "$LOGS could not be made"
NEW_LOGS="$LOGS"

# --- what there is to do ---------------------------------------------------

# For each fault: its focus and whole commands as numbers, `-` for none, its test, and its
# files. The same command has one number. No value here holds a line feed.
# shellcheck disable=SC2016 # a jq program: its $ names are its own
jqs '[.[] | (.focus // empty), .whole] | unique' "$work/list.json" > "$work/commands.json" || lost
# shellcheck disable=SC2016 # a jq program: its $ names are its own
jqs -r --slurpfile c "$work/commands.json" 'to_entries[] | .key as $i | .value | .whole as $w
  | "F \($i)", (if has("focus") and .focus != $w then .focus as $f | $c[0] | index([$f]) else "-" end),
    ($c[0] | index([$w])), (.test // ""), (.edits[] | "E " + .file)' "$work/list.json" | tr -d '\r' > "$work/plan" || lost
while IFS= read -r l; do
  case "$l" in
    'F '*)
      i="${l#F }"
      e=0
      { read -r FC && read -r WC && IFS= read -r TEST; } || lost
      printf '%s\n' "$FC" "$WC" "$TEST" > "$work/f$i" || lost
      ;;
    'E '*)
      printf '%s\n' "${l#E }" > "$work/f$i.e$e" || lost
      e=$((e + 1))
      printf '%s\n' "$e" > "$work/f$i.edits" || lost
      ;;
  esac
done < "$work/plan" || lost
sound
# The faults this call works on: those with no result, or those named by --again. A result
# is open when its last no-fault run did not come: the first one of this call is that run,
# also when --again names it.
todo=()
if [ "${#again[@]}" -gt 0 ]; then
  id_s=''
  for id in "${again[@]}"; do
    # shellcheck disable=SC2016 # a jq program: its $ names are its own
    ask i -r --arg id "$id" --slurpfile o "$work/old.json" 'if $o[0][$id] == null then "none" else [.[].id] | index($id) end' "$work/list.json"
    sound
    shown id_s "$id"
    case "$i" in '' | *[!0-9]*) die "there is no result for $id_s in this list" ;; esac
    # Named twice is once: the second run would not know what the first one said.
    case " ${todo[*]-} " in *" $i "*) continue ;; esac
    todo+=("$i")
  done
else
  # shellcheck disable=SC2016 # a jq program: its $ names are its own
  while read -r i; do todo+=("$i"); done < <(jqs -r --slurpfile o "$work/old.json" '[to_entries[] | {key, old: $o[0][.value.id]}]
    | (.[] | select(.old.open) | .key), (.[] | select(.old == null) | .key)' "$work/list.json" | tr -d '\r')
  if [ "$NARROW" = 1 ] && [ "${#todo[@]}" -gt 1 ]; then todo=("${todo[0]}"); fi
fi
sound

# The first of: half the CPUs, the setting. At least 1. nproc first: it respects affinity.
cpus="$(nproc 2> /dev/null)" || cpus=''
case "$cpus" in
  '' | *[!0-9]*)
    cpus="$(getconf _NPROCESSORS_ONLN 2> /dev/null)" || cpus=''
    case "$cpus" in '' | *[!0-9]*) cpus=2 ;; esac
    ;;
esac
N=$((10#$cpus / 2))
if [ "$N" -gt "$MAX" ]; then N="$MAX"; fi
if [ "$N" -lt 1 ]; then N=1; fi

vars() {
  printf '%s=%q\n' RUNNER "$RUNNER" TIMEOUT "$TIMEOUT" BATCH "$BATCH" END "$END" FIRST "${FIRST:-}" FIRST_BY "${FIRST_BY:-0}" \
    HARD "${HARD:-0}" START_BY "${START_BY:-0}" TASKS "${TASKS:-1}" LOGS "$LOGS" JQB "$JQB" MAIN "$MAIN" WORK_RE "$WORK_RE" > "$work/vars" || lost
}

# pool <mode> <file of numbers> — a worker for each, at most N at once. In a group of its
# own, so that a stop reaches it.
pool() {
  if [ ! -s "$2" ]; then return 0; fi
  vars
  sound
  set -m
  xargs -n 1 -P "$N" bash "$SELF" "$1" "$work" < "$2" > /dev/null 2>> "$work/err" &
  XPID=$!
  set +m
  wait "$XPID" 2> /dev/null
  XPID=''
}

# bad_link <copy> — where a link in it, or in the shared folder, leads, when that is in the
# project or in the first copy by its full path. A test that writes through the one would
# write into the project, and a test that reads through the other would never see a fault.
# realpath says it best. The text of the link is for a machine without it, and is not read
# when it goes up and down. A link that leads nowhere is not followed by every realpath.
bad_link() {
  local l
  look links "$1" "$work/shared"
  if [ ! -s "$work/links" ]; then return 0; fi
  while IFS= read -r -d '' l; do
    if [ -e "$l" ]; then printf '%s\0' "$l" || lost; else printf '%s\0' "$l" >&3 || lost; fi
  done < "$work/links" > "$work/links.there" 3> "$work/links.gone" || lost
  {
    if type -P realpath > /dev/null; then
      each realpath "$work/links.there" | sed 's/^/R/'
      if [ -s "$work/links.gone" ]; then command xargs -0 realpath < "$work/links.gone" | sed 's/^/R/'; fi
    fi
    each readlink "$work/links" | sed 's/^/T/'
  } 2> /dev/null | TOP="$TOP" HERE="$PWD" MINE="$work/" COPY="$1" LC_ALL=C awk '
    function inside(p) { return s == p || index(s, p "/") == 1 }
    bad { next }
    { kind = substr($0, 1, 1); s = substr($0, 2) }
    kind == "T" && inside(ENVIRON["COPY"]) { print; bad = 1; next }
    s !~ /\/\.\.(\/|$)/ && index(s, ENVIRON["MINE"]) != 1 && (inside(ENVIRON["TOP"]) || inside(ENVIRON["HERE"])) { print; bad = 1 }'
}
# look <links|hard> <folder>... — the links in them, or the files with a second name, in the
# file of that name. A folder that may not be entered, such as one that a database in a
# container made, is passed over: a search fails at it with nothing wrong, and no test gets
# through it. That second search starts a program for each folder, so it comes only then.
# Where that program fails the folder is not passed over.
look() {
  local to="$1" what
  shift
  what=(-type l)
  if [ "$to" = hard ]; then what=(-type f -links +1); fi
  if command find "$@" "${what[@]}" -print0 > "$work/$to"; then return 0; fi
  command find "$@" -type d -exec sh -c '[ ! -x "$1" ]' _ {} \; -prune -o "${what[@]}" -print0 > "$work/$to" 2> /dev/null || lost
}
# each <program> <file of paths> — what it says of each. Some take one path at a time.
each() {
  if [ ! -s "$2" ]; then return 0; fi
  if ! command xargs -0 "$1" < "$2" > "$2.said" && ! command xargs -0 -n 1 "$1" < "$2" > "$2.said"; then lost; fi
  cat "$2.said"
}
no_bad_link() {
  local to
  to="$(bad_link "$1" | cut -c 2- | plain)"
  sound
  case "$to" in
    '') ;;
    "$1"*) die "a link in the copy holds the full path of the first copy: $to. Every copy would read that one. Make the link relative, or put what it leads to in FAULT_SHARED" ;;
    *) die "a link in the copy leads back into the project, to $to. Copy that, or put it in FAULT_SHARED and link to it there" ;;
  esac
}

ran=0
if [ "${#todo[@]}" -gt 0 ]; then
  ran=1
  : > "$work/spent"
  printf '%s\n' "${todo[@]}" > "$work/faults" || lost
  # commands_of <file of faults> [focus] — the numbers of their commands, each once.
  commands_of() {
    while read -r i; do
      load "$i"
      if [ -n "${2:-}" ] && [ "$FC" != - ]; then printf '%s\n' "$FC"; fi
      printf '%s\n' "$WC"
    done < "$1" | awk '!seen[$0]++'
  }
  commands_of "$work/faults" > "$work/controls" || lost
  while read -r c; do
    {
      # shellcheck disable=SC2016 # read by the command file's own shell
      printf 'printf "%%s\\n" "$$" > "$1"\n' || lost
      # shellcheck disable=SC2016 # a jq program: its $ names are its own
      jqs -r --argjson c "$c" '"exec " + (.[$c] | @sh)' "$work/commands.json" | tr -d '\r'
    } > "$work/k$c.sh" || lost
    : > "$work/k$c.tests" || lost
  done < <(commands_of "$work/faults" focus)
  while read -r i; do
    load "$i"
    if [ -z "$TEST" ]; then continue; fi
    printf '%s\n' "$TEST" >> "$work/k$WC.tests" || lost
    if [ "$FC" != - ]; then printf '%s\n' "$TEST" >> "$work/k$FC.tests" || lost; fi
  done < "$work/faults"
  sound

  no_bad_link "$work/ready"
  if [ "$has_setup" = true ]; then
    # Setup runs in a folder that is gone after it. So what holds its full path does not
    # work, and the no-fault run says so. If it worked, every copy would read the first
    # one, and no fault would ever be seen.
    mv "$work/ready" "$work/first" || die 'the first copy could not be moved'
    {
      # shellcheck disable=SC2016 # read by the command file's own shell
      printf 'printf "%%s\\n" "$$" > "$1"\nexport FAULT_SOURCE=%q FAULT_SHARED=%q MSYS=%q\n' "$TOP" "$work/shared" "${MSYS:-} $LINKS" || lost
      jqs -r '"exec " + (.setup | @sh)' "$work/setup.json" | tr -d '\r'
    } > "$work/setup.sh" || lost
    sound
    left=$((END - $(now)))
    if [ "$left" -gt "$TIMEOUT" ]; then left="$TIMEOUT"; fi
    run_cmd "$work/first" "$work/setup.sh" "$work/setup.log" "$left" 2>> "$work/err"
    if [ "$RC" -ne 0 ]; then
      tail -n 15 "$work/setup.log" | plain >&2
      if [ "$KILLED" = 1 ]; then die "setup did not end in $left s"; fi
      die "setup ended with $RC"
    fi
    no_bad_link "$work/first"
    # A hard link is the file itself: a test could write into it, and so would chmod.
    look hard "$work/shared"
    sound
    if [ -s "$work/hard" ]; then
      if ! linked cp -RPp "$work/shared" "$work/own" || ! wipe "$work/shared" || ! mv "$work/own" "$work/shared"; then die 'FAULT_SHARED could not be copied'; fi
    fi
    chmod -R a-w "$work/shared" 2> /dev/null
    mv "$work/first" "$work/ready" || die 'the first copy could not be moved'
  fi
  # The files that Node can print as a test.
  case "$RUNNER" in node | tap) (cd "$work/ready" && find . \( -name node_modules -o -name .git \) -prune -o -type f -print) > "$work/paths" || lost ;; esac
  READY=$(($(now) - READY_FROM))
  if [ "$READY" -gt $((BATCH / 2)) ]; then die "the first copy took $READY s, and one call has $BATCH s. This project needs a harness of your own"; fi

  # --- each whole file with no fault, first ---
  FIRST=''
  line FIRST "$work/controls"
  FIRST_BY=$(($(now) + BATCH / 6))
  pool --control "$work/controls"
  sound
  green_n=0
  while read -r c; do
    if [ ! -f "$work/k$c.a.why" ]; then continue; fi
    line s "$work/k$c.a.secs"
    s=$((s * 4))
    printf '%s\n' "$((s > NAMED_MIN ? s : NAMED_MIN))" > "$work/k$c.named" || lost
    if [ "$s" -lt "$LIMIT_MIN" ]; then s="$LIMIT_MIN"; fi
    if [ "$s" -gt "$TIMEOUT" ]; then s="$TIMEOUT"; fi
    printf '%s\n' "$s" > "$work/k$c.limit" || lost
    if green "k$c.a"; then green_n=$((green_n + 1)); fi
  done < "$work/controls"
  # --- what the last call left open: this no-fault run is the one it had no time for ---
  closed=0
  # shellcheck disable=SC2016 # a jq program: its $ names are its own
  open=" $(jqs -r --slurpfile o "$work/old.json" 'to_entries[] | select($o[0][.value.id].open) | .key' "$work/list.json" | tr -d '\r' | tr '\n' ' ')"
  for i in "${todo[@]}"; do
    case "$open" in *" $i "*) ;; *) continue ;; esac
    load "$i"
    # shellcheck disable=SC2016 # a jq program: its $ names are its own
    jqs -c --slurpfile l "$work/list.json" --argjson i "$i" '.[$l[0][$i].id]' "$work/old.json" > "$work/r$i" || lost
    jqs -c '.runs[]' "$work/r$i" > "$work/e$i" || lost
    if [ ! -f "$work/k$WC.a.why" ]; then : > "$work/open$i" || lost; continue; fi
    if ! jqs -c 'del(.open)' "$work/r$i" > "$work/r$i.part" || ! mv "$work/r$i.part" "$work/r$i"; then lost; fi
    stands "$i" a
    closed=1
  done
  sound
  if [ "$green_n" -eq 0 ] && [ "$closed" = 0 ]; then
    c="$FIRST"
    say "no no-fault run was green, so no fault was planted. The first one $(plain < "$work/k$c.a.why" 2> /dev/null):"
    # shellcheck disable=SC2016 # a jq program: its $ names are its own
    say "  $(jqs -r --argjson c "$c" '.[$c] | join(" ")' "$work/commands.json" | plain)"
    tail -n 15 "$work/k$c.a.log" 2> /dev/null | plain >&2
    if grep -qF "$work/first" "$work/k$c.a.log" 2> /dev/null; then
      say 'it looks for the folder that setup ran in, which has moved. Make what setup brings in relative, or put it in FAULT_SHARED'
    fi
    if grep -q 'no passed test' "$work/k$c.a.why" 2> /dev/null; then
      case "$RUNNER" in
        pytest) say 'pytest names each test only with pytest -v' ;;
        go) say 'go names each test only with go test -v' ;;
        node) say 'node names each test with its spec reporter: --test-reporter=spec' ;;
        tap) say 'TAP is a line "ok 1 name" for each test' ;;
        own) say 'the passed pattern matched no line. Some runners name each test only with an option, such as --verbose' ;;
      esac
    fi
    exit 1
  fi

  # --- which faults this call can take ---
  # Each whole file runs again with no fault at the end. That may take half of what is
  # left, so a list with many files is done in more than one call. The first fault is
  # always taken.
  T_NOW="$(now)"
  used=' '
  sum=0
  most=0
  w=0
  reserve=0
  : > "$work/pool" || lost
  taken=()
  for i in "${todo[@]}"; do
    load "$i"
    if [ ! -f "$work/k$WC.a.why" ] || [ -f "$work/r$i" ]; then continue; fi
    line w "$work/k$WC.a.cost"
    if [ $((READY + 3 * w + BATCH / 50)) -gt "$BATCH" ]; then
      # An answer that is there stays: this one is not better.
      if [ "${#again[@]}" -gt 0 ]; then continue; fi
      : > "$work/e$i" || lost
      settle "$i" TOO-LONG "its whole command takes $w s, and it has to run three times in one call of $BATCH s. Give it a smaller whole command, or a harness of your own"
      continue
    fi
    case "$used" in *" $WC "*) ;; *)
      n_sum=$((sum + w))
      n_most="$most"
      if [ "$w" -gt "$n_most" ]; then n_most="$w"; fi
      # Half as much again: a machine can be slower at the end than at the start.
      r=$(((n_sum + n_most * (N - 1)) * 3 / (2 * N) + 1))
      if [ "${#taken[@]}" -gt 0 ] && [ "$r" -gt $(((END - T_NOW) / 2)) ]; then continue; fi
      used="$used$WC "
      sum="$n_sum"
      most="$n_most"
      reserve="$r"
      ;;
    esac
    taken+=("$i")
    printf '%s\n' "$i" >> "$work/pool" || lost
  done
  TASKS="${#taken[@]}"
  if [ "$N" -eq 1 ]; then TASKS=1; fi
  HARD=$((END - reserve))
  # What fails beside another is run again alone, so the last part of the time is for that.
  START_BY="$HARD"
  if [ "$TASKS" -gt 1 ]; then START_BY=$((HARD - BATCH / 10)); fi

  if [ "${#again[@]}" -eq 0 ]; then pool --one "$work/pool"
  else
    for i in ${taken[@]+"${taken[@]}"}; do
      # shellcheck disable=SC2016 # a jq program: its $ names are its own
      jqs -c --slurpfile l "$work/list.json" --argjson i "$i" '.[$l[0][$i].id].runs[]' "$work/old.json" > "$work/e$i" || lost
      # shellcheck disable=SC2016 # a jq program: its $ names are its own
      jqs -r --slurpfile l "$work/list.json" --argjson i "$i" '.[$l[0][$i].id] | (if .disagree then "DISAGREE" else .verdict end), .why' "$work/old.json" | tr -d '\r' > "$work/w$i" || lost
      printf 'again\n' >> "$work/w$i" || lost
    done
  fi
  sound

  # A catch by a focus that failed in another worker's no-fault run, which ended later: the
  # whole file has to say it too. Until it does, the catch is not proven, in this call and
  # in the next.
  for i in ${taken[@]+"${taken[@]}"}; do
    if [ "${#again[@]}" -gt 0 ] || [ ! -s "$work/e$i" ]; then continue; fi
    load "$i"
    if [ "$FC" = - ]; then continue; fi
    focus_answer
    if [ -z "$FOCUS" ] || green "$FOCUS"; then continue; fi
    # Settled, or waiting for a run alone: its last run says it.
    ask why -sr 'last | if .verdict == "CAUGHT" and .level == "focus" then .why | gsub("\n"; " ") else "" end' "$work/e$i"
    if [ -z "$why" ]; then continue; fi
    printf 'CAUGHT\n%s\nagain\n' "$why" > "$work/w$i" || lost
    settle "$i" '?' "its focus failed with the fault, and in another run with no fault too"
  done

  # --- alone: what a neighbour could have caused, and what the reader asks for ---
  for i in ${taken[@]+"${taken[@]}"}; do
    if [ ! -f "$work/w$i" ]; then continue; fi
    sound
    if [ "$(now)" -ge "$HARD" ]; then break; fi
    { IFS= read -r first && IFS= read -r first_why && read -r kind; } < "$work/w$i" || lost
    case "$kind" in
      focus | whole)
        # The runner stopped this test at a time limit. It has to fail again.
        load "$i"
        overlay "$i"
        attempt "$i" "$kind" alone
        if [ "$V" = CAUGHT ] && ! grep -qxFf "$work/a$i.$kind.beside.by" "$work/a$i.$kind.alone.by"; then V='?'; WHY="another test failed, $WHY"; fi
        ;;
      again) one_fault "$i" alone whole ;;
      *) one_fault "$i" alone ;;
    esac 2>> "$work/err"
    if [ "$V" = LEFT ]; then continue; fi
    case "$first" in
      DISAGREE) settle "$i" '?' "$first_why" true ;;
      CAUGHT | SURVIVED)
        if [ "$V" = "$first" ]; then settle "$i" "$V" "$WHY, alone too"
        else settle "$i" '?' "two runs disagree. First: $first, $first_why. Alone: ${V/\?/not proven}, $WHY" true; fi
        ;;
      *) settle "$i" "$V" "$WHY" ;;
    esac
  done

  # --- each whole file with no fault, last: a verdict stands on both ---
  : > "$work/ran" || lost
  for i in ${taken[@]+"${taken[@]}"}; do
    if [ -f "$work/r$i" ] && [ -s "$work/e$i" ]; then printf '%s\n' "$i" >> "$work/ran" || lost; fi
  done
  commands_of "$work/ran" > "$work/ends" || lost
  pool --control-end "$work/ends"
  while read -r i; do
    load "$i"
    if ! green "k$WC.a"; then continue; fi
    if [ -f "$work/k$WC.z.why" ]; then stands "$i" z
    else
      if ! jqs '.open = true' "$work/r$i" > "$work/r$i.part" || ! mv "$work/r$i.part" "$work/r$i"; then lost; fi
      : > "$work/open$i" || lost
    fi
  done < "$work/ran"

  # One fault had a call of its own and did not finish: it must not hold up the others.
  if [ "$NARROW" = 1 ] && [ "${#again[@]}" -eq 0 ] && [ ! -f "$work/r${todo[0]}" ]; then
    [ -f "$work/e${todo[0]}" ] || : > "$work/e${todo[0]}"
    settle "${todo[0]}" TOO-LONG "it did not finish in a call of its own. Give it a smaller whole command, or a harness of your own"
  fi
fi

# --- the record, and what is said ------------------------------------------

# All that the exit and the next command rest on is worked out first, and then the record
# takes its place. So a call that fails leaves the old one as it was.
sound
: > "$work/new" || lost
unfinished=()
settled=0
for i in ${todo[@]+"${todo[@]}"}; do
  if [ -f "$work/r$i" ]; then
    cat "$work/r$i" >> "$work/new" || lost
    settled=$((settled + 1))
  fi
  if [ ! -f "$work/r$i" ] || [ -f "$work/open$i" ]; then unfinished+=("$i"); fi
done
jqs -s '.' "$work/new" > "$work/new.json" || lost
new=0 left=0 unproven=''
ask new length "$work/new.json"
if [ "$new" != "$settled" ]; then lost; fi
# A call that finished nothing takes only the first fault next time.
narrow=false
if [ "$ran" = 1 ] && [ "$new" = 0 ] && [ "${#again[@]}" -eq 0 ]; then narrow=true; fi
# shellcheck disable=SC2016 # a jq program: its $ names are its own
jqs --slurpfile o "$work/old.json" --slurpfile n "$work/new.json" --arg key "$KEY" --argjson narrow "$narrow" \
  '($o[0] + ($n[0] | map({key: .id, value: .}) | from_entries)) as $r
   | {key: $key, narrow: $narrow, results: [.[] | $r[.id] | select(. != null)]}' "$work/list.json" > "$work/results.json" || lost
# shellcheck disable=SC2016 # a jq program: its $ names are its own
ask left --argjson total "$total" '$total - ([.results[] | select(.open | not)] | length)' "$work/results.json"
# shellcheck disable=SC2016 # a jq program: its $ names are its own
ask unproven --slurpfile n "$work/new.json" --argjson a "${#again[@]}" \
  '(if $a > 0 then $n[0] else .results end) | any(.[]; .verdict | IN("CAUGHT", "SURVIVED") | not)' "$work/results.json"
next="bash $(printf '%q %q %q' "$SELF" "$feature" "$list")"
if [ "${#again[@]}" -gt 0 ]; then
  for i in ${unfinished[@]+"${unfinished[@]}"}; do
    # shellcheck disable=SC2016 # a jq program: its $ names are its own
    ask id -r --argjson i "$i" '.[$i].id' "$work/list.json"
    next="$next --again $id"
  done
fi
sound
rm -rf -- "$RESULTS.part"
# First, as the call or its mv can be stopped when the record has its place.
if [ "$ran" = 1 ]; then NEW_LOGS=''; fi
if ! cat "$work/results.json" > "$RESULTS.part" || ! mv "$RESULTS.part" "$RESULTS"; then die "$RESULTS could not be written"; fi
if [ -z "$held" ]; then
  for f in "$ALL_LOGS"/*; do
    if [ "$f" != "$LOGS" ]; then rm -rf -- "$f"; fi
  done
fi

# What to say of each: the ones of this call, or all when there was nothing to run.
if [ "$ran" = 0 ]; then jqs .results "$work/results.json" > "$work/new.json" || lost; fi
# shellcheck disable=SC2016 # a jq program: its $ names are its own
jqs -r '.[]
  | "V \(.verdict)\(if .open then " so far" else "" end) \(.id): \(.why | gsub("\n"; " "))" + (if .runs == [] then "" else " (" + ([.runs[] | "\(.level) \(.seconds) s" + (if .how == "alone" then " alone" else "" end)] | join(", ")) + ")" end),
    (select(.verdict != "SURVIVED") | .runs | (map(select(.verdict == "CAUGHT")) | last) // last // empty | "L \(.log)", "N \(.by[0] // "")")' "$work/new.json" | tr -d '\r' > "$work/lines" || lost
spent=0
if [ "$ran" = 1 ]; then spent="$(awk '{ s += $1 } END { print s + 0 }' "$work/spent")"; fi
{
  [ "$ran" = 1 ] || printf 'nothing left to run: these are the results already recorded\n'
  while IFS= read -r l; do
    case "$l" in
      'V '*) printf '%s\n' "${l#V }"; continue ;;
      'L '*) log="${l#L }"; continue ;;
    esac
    name="${l#N }"
    if [ -z "$log" ] || [ ! -f "$log" ]; then continue; fi
    # The last place the runner names the failed test, with the lines after it. With no
    # name, the end of what was printed.
    if [ -n "$name" ]; then
      FAULT_NAME="$name" LC_ALL=C awk '
        { line[NR] = $0; if (index($0, ENVIRON["FAULT_NAME"]) && $0 !~ /(^|[^A-Za-z])(ok [0-9]|PASS)/ || $0 ~ /not ok/ && index($0, ENVIRON["FAULT_NAME"])) at = NR }
        END { if (!at) at = NR > 8 ? NR - 8 : 1; for (i = at; i <= NR && i < at + 9; i++) print "    " line[i] }' "$log"
    else
      tail -n 5 "$log" | sed 's/^/    /'
    fi
    printf '    all of it: %s\n' "$log"
  done < "$work/lines"
  # shellcheck disable=SC2016 # a jq program: its $ names are its own
  jqs -r --slurpfile l "$work/list.json" --argjson total "$total" --argjson n "$N" --argjson s "$(($(now) - START))" \
    --argjson spent "$spent" '
    (.results | map(select(.open | not))) as $r
    | def count($v): [$r[] | select(.verdict == $v)] | length;
    "\($total) faults: \(count("CAUGHT")) caught, \(count("SURVIVED")) survived, \(count("NOT-LANDED")) not landed, \(count("INCONCLUSIVE")) inconclusive, \(count("TOO-LONG")) too long, \($total - ($r | length)) left",
    "\([$r[] | select([.runs[].level] | index("focus") and index("whole"))] | length) went on from the focus to the whole file, \([$r[] | select(any(.runs[]; .how == "alone"))] | length) ran again alone. This call: \($spent) s of commands in \($s) s, \($n) at once",
    ([$r[] | select(.verdict | IN("NOT-LANDED", "INCONCLUSIVE", "TOO-LONG")) | .id] | if . == [] then empty else "not proven: " + join(" ") end),
    ($r | map({key: .id, value: .verdict}) | from_entries) as $v
    | [$l[0][] | .id as $id | .edits[].file | {file: ., v: $v[$id]}] | group_by(.file)[]
    | select(any(.[]; .v == "SURVIVED") and all(.[]; .v != "CAUGHT"))
    | "no fault in \(.[0].file) was caught. Make sure that the tests load it from the copy, and not from an installed package or the project"' "$work/results.json" | tr -d '\r'
  printf 'results: %s\n' "$RESULTS"
} | plain

whole || die "the results are recorded in $RESULTS, but they could not all be shown"

if [ "${#again[@]}" -gt 0 ]; then
  if [ "$left" -gt 0 ]; then printf '%s faults of this list have no result yet: run it without --again too\n' "$left"; fi
  if [ "${#unfinished[@]}" -gt 0 ]; then
    if [ "$new" = 0 ]; then die 'there was no time to run it again. Raise batchSeconds, or give it a smaller whole command'; fi
    printf 'time ran out. Run this next:\n%s\n' "$next"
    exit 3
  fi
elif [ "$left" -gt 0 ]; then
  printf 'time ran out: %s faults are left. Run the same command again:\n%s\n' "$left" "$next"
  exit 3
fi
[ "$unproven" = false ] || exit 2
exit 0
