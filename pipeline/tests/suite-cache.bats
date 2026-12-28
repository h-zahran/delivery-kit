#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

# Suite for progress.sh's suite results: suite-key, suite-record and
# suite-lookup. A full run of testCommand is kept per exact tree, and J, N
# and a later run's F.5 may cite a GREEN result instead of running again —
# so every way a result could stop describing the tree in front of it must
# refuse: a dirty tree, a tree that changed while the suite ran, another
# command, another platform, a red verdict. Every test builds its own
# throwaway repository under $BATS_TEST_TMPDIR.
#
# PROGRESS_SH_UNDER_TEST points the suite at another copy of the script, for
# mutation runs: mutate a copy, point the suite at it, watch a test go red.

load ../../tests/helper

setup() {
  PROG="${PROGRESS_SH_UNDER_TEST:-$ROOT/pipeline/scripts/progress.sh}"
  [ -f "$PROG" ] || { echo "no script at $PROG"; return 1; }
  WORK="$BATS_TEST_TMPDIR/work"
  mkdir -p "$WORK"
  cd "$WORK"
  # The developer's own git configuration must not reach these repositories.
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  export GIT_CONFIG_NOSYSTEM=1
  export XDG_CONFIG_HOME="$HOME/.config"
  export GIT_CONFIG_GLOBAL="$HOME/.gitconfig"
  export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.invalid
  export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.invalid
  unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
  F=001-demo
  SF=".delivery-kit/runs/$F/progress.json"
  TAP=".delivery-kit/runs/$F/suite.tap"
  OUT="$BATS_TEST_TMPDIR/out.txt"
  ERR="$BATS_TEST_TMPDIR/err.txt"
  start_ready repo_fresh
}

# repo — a committed tree (README.md, src/keep.sh, a .gitignore that ignores
# *.log and NOT .delivery-kit/, so the state directory shows in git status
# and the key must leave it out by itself), and a state file for $F whose
# config.testCommand is "run-the-suite".
repo() {
  start_copy
  git config core.hooksPath "$BATS_TEST_TMPDIR/hooks"
}

repo_fresh() {
  git init -q .
  git symbolic-ref HEAD refs/heads/main
  git config user.name test
  git config user.email test@example.invalid
  git config commit.gpgsign false
  git config core.autocrlf false
  mkdir -p src
  printf 'base\n' > README.md
  printf 'keep\n' > src/keep.sh
  printf '*.log\n' > .gitignore
  git add README.md src/keep.sh .gitignore
  git commit -q -m base
  state "$F"
}

# state <feature> [<command>] — a state file whose config.testCommand is the
# command, "run-the-suite" when none is given.
state() {
  local sf=".delivery-kit/runs/$1/progress.json"
  bash "$PROG" init "$1" "$1" main other > /dev/null
  jq --arg c "${2:-run-the-suite}" '.config.testCommand = $c' "$sf" > "$BATS_TEST_TMPDIR/t.json"
  mv "$BATS_TEST_TMPDIR/t.json" "$sf"
}

# runs <args...> — the script, stdout to $OUT, stderr to $ERR; exit 0.
runs() {
  local rc=0
  bash "$PROG" "$@" > "$OUT" 2> "$ERR" || rc=$?
  [ "$rc" -eq 0 ] || { echo "exit $rc, expected 0: $(cat "$ERR")"; return 1; }
}

# refuses <fragment> <args...> — exit 1, the fragment on stderr, nothing on
# stdout.
refuses() {
  local frag="$1" rc=0; shift
  bash "$PROG" "$@" > "$OUT" 2> "$ERR" || rc=$?
  [ "$rc" -eq 1 ] || { echo "exit $rc, expected 1 naming: $frag"; cat "$ERR"; return 1; }
  [[ "$(cat "$ERR")" == *"$frag"* ]] || { echo "stderr lacks '$frag': $(cat "$ERR")"; return 1; }
  [ ! -s "$OUT" ] || { echo "a refusal printed on stdout: $(cat "$OUT")"; return 1; }
}

# key — suite-key's answer, which must be one hex object id.
key() {
  runs suite-key "$F" || return 1
  K="$(cat "$OUT")"
  [[ "$K" =~ ^[0-9a-f]{40}([0-9a-f]{24})?$ ]] || { echo "not a key: '$K'"; return 1; }
}

# tap <lines...> — the TAP file, one argument a line, LF endings.
tap() { printf '%s\n' "$@" > "$TAP"; }

# record <rc> — suite-key, then suite-record of $TAP with that exit code;
# the verdict lands in V.
record() {
  key || return 1
  runs suite-record "$F" "$K" "$TAP" "$1" || return 1
  V="$(cat "$OUT")"
}

# verdict_is <green|red> <rc> <lines...>
verdict_is() {
  local want="$1" rc="$2"; shift 2
  tap "$@"
  record "$rc" || return 1
  [ "$V" = "$want" ] || { echo "verdict '$V', expected '$want' for: $*"; return 1; }
}

records() { find .delivery-kit/suite-results -name '*.json' 2>/dev/null | wc -l | tr -d ' '; }

# reuse <commit|files|off> [<feature>] — config.suiteReuse for the run.
reuse() {
  local sf=".delivery-kit/runs/${2:-$F}/progress.json"
  jq --arg m "$1" '.config.suiteReuse = $m' "$sf" > "$BATS_TEST_TMPDIR/t.json"
  mv "$BATS_TEST_TMPDIR/t.json" "$sf"
}

@test "the project that each test copies is the one a fresh build gives" {
  start_same start_copy repo_fresh
}

@test "suite-key prints one key on a clean tree, the same key each time" {
  repo
  key
  local first="$K"
  key
  [ "$K" = "$first" ]
}

@test "under files, a changed tracked file changes the key, staged or not, and committing it does not" {
  repo
  reuse files
  key
  local clean="$K"
  printf 'changed\n' >> README.md
  key
  local dirty="$K"
  [ "$dirty" != "$clean" ] || { echo "a changed tracked file left the key as it was"; false; }
  # Staging changes nothing the suite reads, and neither does the commit: N
  # can cite J's run after K commits the files it ran on.
  git add README.md
  key
  [ "$K" = "$dirty" ] || { echo "staging a change moved the key"; false; }
  git commit -q -m changed
  key
  [ "$K" = "$dirty" ] || { echo "committing a change moved the key"; false; }
  git revert --no-edit HEAD > /dev/null
  key
  [ "$K" = "$clean" ]
}

@test "under commit, the default, staging a change and committing it each change the key" {
  repo
  key
  local clean="$K"
  printf 'changed\n' >> README.md
  key
  local dirty="$K"
  [ "$dirty" != "$clean" ]
  git add README.md
  key
  local staged="$K"
  [ "$staged" != "$dirty" ] || { echo "under commit, staging a change left the key as it was"; false; }
  git commit -q -m changed
  key
  [ "$K" != "$staged" ] || { echo "under commit, a commit left the key as it was"; false; }
  # Staged only: the file is still on disk, but now untracked.
  git revert --no-edit HEAD > /dev/null
  key
  local back="$K"
  git rm -q --cached src/keep.sh
  key
  [ "$K" != "$back" ] || { echo "under commit, a file that left the index left the key as it was"; false; }
}

@test "an untracked file changes the key, by its name and its bytes, but an ignored one is not seen" {
  repo
  key
  local clean="$K"
  printf 'noise\n' > build.log
  key
  [ "$K" = "$clean" ] || { echo "an ignored file moved the key"; false; }
  mkdir -p deep/er
  printf 'new\n' > deep/er/new.txt
  key
  local one="$K"
  [ "$one" != "$clean" ] || { echo "a new untracked file left the key as it was"; false; }
  printf 'other\n' > deep/er/new.txt
  key
  [ "$K" != "$one" ] || { echo "an untracked file's bytes are not in the key"; false; }
  printf 'new\n' > deep/er/new.txt
  key
  [ "$K" = "$one" ]
  # The same bytes under another name: a test can read a file by its name.
  mv deep/er/new.txt deep/er/renamed.txt
  key
  [ "$K" != "$one" ] || { echo "renaming an untracked file left the key as it was"; false; }
  rm -r deep
  key
  [ "$K" = "$clean" ]
}

@test "a deleted tracked file changes the key, and is not the same as an empty one" {
  repo
  key
  local clean="$K"
  rm src/keep.sh
  key
  local gone="$K"
  [ "$gone" != "$clean" ] || { echo "a deleted tracked file left the key as it was"; false; }
  : > src/keep.sh
  key
  [ "$K" != "$gone" ] && [ "$K" != "$clean" ] || { echo "an emptied file keyed as a deleted or an unchanged one"; false; }
  # Deleted from the index too: the path is in neither list.
  git rm -q -f src/keep.sh
  key
  [ "$K" != "$gone" ] && [ "$K" != "$clean" ] || { echo "a file removed from the index keyed as one only deleted from disk"; false; }
}

@test "which of two files with the same bytes was deleted is in the key" {
  repo
  printf 'same\n' > a1.txt
  printf 'same\n' > a2.txt
  git add a1.txt a2.txt
  git commit -q -m twins
  rm a1.txt
  key
  local first="$K"
  git checkout -q -- a1.txt
  rm a2.txt
  key
  [ "$K" != "$first" ] || { echo "deleting one twin keyed as deleting the other"; false; }
}

@test "a change of line endings alone changes the key" {
  repo
  key
  local clean="$K"
  printf 'base\r\n' > README.md
  key
  [ "$K" != "$clean" ] || { echo "CRLF in place of LF left the key as it was"; false; }
  printf 'side\n' > side.txt
  key
  local lf="$K"
  printf 'side\r\n' > side.txt
  key
  [ "$K" != "$lf" ] || { echo "CRLF in an untracked file left the key as it was"; false; }
}

@test "a mode change git sees changes the key" {
  repo
  key
  local clean="$K"
  # The index mode, which every system can change.
  git update-index --chmod=+x src/keep.sh
  key
  [ "$K" != "$clean" ] || { echo "an index mode change left the key as it was"; false; }
  git update-index --chmod=-x src/keep.sh
  key
  [ "$K" = "$clean" ]
}

@test "the mode on disk moves the key where git sees it, on every system" {
  repo
  reuse files
  # 100755 in the index, a plain file on disk: with core.fileMode false git
  # reads no mode on disk, with true it reports the pair 100755 100644.
  git update-index --chmod=+x src/keep.sh
  git commit -q -m 'keep.sh executable in the index'
  chmod -x src/keep.sh
  git config core.fileMode false
  key
  local off="$K"
  git config core.fileMode true
  git diff-files --raw -- src/keep.sh > "$BATS_TEST_TMPDIR/df.txt"
  grep -q -- '^:100755 100644 ' "$BATS_TEST_TMPDIR/df.txt" || { echo "git sees no mode pair: $(cat "$BATS_TEST_TMPDIR/df.txt")"; false; }
  key
  [ "$K" != "$off" ] || { echo "a mode git sees on disk left the key as it was"; false; }
}

@test "a sibling of the state directory with the same prefix is in the key" {
  repo
  key
  local clean="$K"
  mkdir -p .delivery-kitX
  printf 'x\n' > .delivery-kitX/f.txt
  key
  [ "$K" != "$clean" ] || { echo ".delivery-kitX/ was left out with .delivery-kit/"; false; }
}

@test "suite-key leaves .delivery-kit/ out of the tree it judges" {
  repo
  # The state file itself is untracked here and not ignored: the key exists
  # only because the state directory is left out.
  [ -n "$(git status --porcelain --untracked-files=all -- .delivery-kit)" ]
  key
  local before="$K"
  printf 'scratch\n' > .delivery-kit/runs/$F/scratch.txt
  key
  [ "$K" = "$before" ]
}

@test "suite-key has no key when an index entry hides a change from git status" {
  repo
  git update-index --assume-unchanged README.md
  printf 'hidden\n' >> README.md
  [ -z "$(git status --porcelain -- README.md)" ]
  refuses "assume-unchanged or skip-worktree" suite-key "$F"
  git update-index --no-assume-unchanged README.md
  git checkout -q -- README.md
  git update-index --skip-worktree README.md
  refuses "assume-unchanged or skip-worktree" suite-key "$F"
}

@test "suite-key has no key when config.testCommand is not recorded" {
  repo
  jq 'del(.config.testCommand)' "$SF" > t.json && mv t.json "$SF"
  refuses "config.testCommand is not recorded as a string" suite-key "$F"
  jq '.config.testCommand = null' "$SF" > t.json && mv t.json "$SF"
  refuses "config.testCommand is not recorded as a string" suite-key "$F"
}

@test "the key changes with any committed change, with the command, and with the platform" {
  repo
  key
  local base="$K"
  printf 'one more line\n' >> src/keep.sh
  git commit -q -am 'a change'
  key
  [ "$K" != "$base" ]
  local changed="$K"
  # The same files reached by another commit: under commit, another key;
  # under files, the same key.
  git revert --no-edit HEAD > /dev/null
  key
  [ "$K" != "$base" ] || { echo "under commit, another commit kept the key"; false; }
  [ "$changed" != "$base" ]
  reuse files
  key
  local fbase="$K"
  git revert --no-edit HEAD > /dev/null
  git revert --no-edit HEAD > /dev/null
  key
  [ "$K" = "$fbase" ] || { echo "under files, the same files under another commit moved the key"; false; }
  reuse commit
  key
  base="$K"
  # Another command: another key.
  jq '.config.testCommand = "run-the-suite --fast"' "$SF" > t.json && mv t.json "$SF"
  key
  [ "$K" != "$base" ]
  jq '.config.testCommand = "run-the-suite"' "$SF" > t.json && mv t.json "$SF"
  key
  [ "$K" = "$base" ]
  # Another platform: another key.
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\necho OtherOS\n' > "$BATS_TEST_TMPDIR/bin/uname"
  chmod +x "$BATS_TEST_TMPDIR/bin/uname"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" key
  [ "$K" != "$base" ]
}

@test "suite-record refuses when the tree changed between the key and the record" {
  repo
  key
  tap '1..1' 'ok 1 one'
  # A commit made while the suite ran.
  printf 'later\n' >> README.md
  git commit -q -am later
  refuses "nothing recorded — what the key covers (the files, the git state its mode reads, the command, the platform) is not what it was when the key was taken" \
    suite-record "$F" "$K" "$TAP" 0
  [ "$(records)" = 0 ]
  # A file a test left behind.
  key
  printf 'left\n' > leftover.txt
  refuses "is not what it was when the key was taken" suite-record "$F" "$K" "$TAP" 0
  [ "$(records)" = 0 ]
  # A TAP file written inside the tree, outside .delivery-kit/, is such a file.
  rm leftover.txt
  key
  printf '1..1\nok 1 one\n' > suite.tap
  refuses "is not what it was when the key was taken" suite-record "$F" "$K" suite.tap 0
  [ "$(records)" = 0 ]
  # A tree that has no key now records nothing either.
  rm suite.tap
  key
  git update-index --assume-unchanged README.md
  refuses "nothing recorded — no suite key now" suite-record "$F" "$K" "$TAP" 0
  [ "$(records)" = 0 ]
}

@test "suite-record refuses a bad exit code and a missing TAP file" {
  repo
  key
  tap '1..1' 'ok 1 one'
  refuses "is not a number" suite-record "$F" "$K" "$TAP" x
  refuses "is not a number" suite-record "$F" "$K" "$TAP" -1
  refuses "does not exist" suite-record "$F" "$K" .delivery-kit/none.tap 0
  refuses "usage: suite-record" suite-record "$F" "$K" "$TAP"
  [ "$(records)" = 0 ]
}

@test "a green run is recorded with its counts" {
  repo
  verdict_is green 0 '1..3' 'ok 1 one' '# a comment' 'ok 2 two' '' 'ok 3 three'
  local rec=".delivery-kit/suite-results/$K.json"
  [ -f "$rec" ]
  [ "$(jq -c '[.verdict, .plan, .ok, .skipped, .notOk, .nonTap, .rc, .feature, .command, .tree]' "$rec" | tr -d '\r')" \
    = "[\"green\",3,3,0,0,0,0,\"$F\",\"run-the-suite\",\"$(git rev-parse 'HEAD^{tree}')\"]" ]
  [ "$(jq -r '.rc | type' "$rec" | tr -d '\r')" = number ]
}

@test "a skip is red, and is counted" {
  repo
  verdict_is red 0 '1..2' 'ok 1 one' 'ok 2 two # skip not here'
  [ "$(jq -c '[.ok, .skipped]' ".delivery-kit/suite-results/$K.json" | tr -d '\r')" = '[2,1]' ]
  refuses "is red, and a red result is never reused" suite-lookup "$F"
}

@test "a TAP file with CRLF endings reads as it does with LF" {
  repo
  printf '1..2\r\nok 1 one\r\nok 2 two\r\n' > "$TAP"
  record 0
  [ "$V" = green ]
}

@test "a plan that does not match the ok count is red" {
  repo
  verdict_is red 0 '1..3' 'ok 1 one' 'ok 2 two'
  verdict_is red 0 '1..1' 'ok 1 one' 'ok 2 two'
}

@test "a not ok is red even when the ok count matches the plan" {
  repo
  verdict_is red 0 '1..2' 'ok 1 one' 'ok 2 two' 'not ok 3 three'
  [ "$(jq -r .notOk ".delivery-kit/suite-results/$K.json" | tr -d '\r')" = 1 ]
}

@test "a line that is neither TAP nor a comment is red" {
  repo
  verdict_is red 0 '1..2' 'ok 1 one' 'warning: something' 'ok 2 two'
}

@test "a non-zero exit code is red even when every test is ok" {
  repo
  verdict_is red 1 '1..2' 'ok 1 one' 'ok 2 two'
}

@test "no plan, a plan inside the tests, two plans, an empty plan and an empty file are red" {
  repo
  verdict_is red 0 'ok 1 one'
  # A plan after the tests is TAP too, and is read since rules 3.
  verdict_is green 0 'ok 1 one' '1..1'
  verdict_is red 0 'ok 1 one' '1..2' 'ok 2 two'
  verdict_is red 0 '1..1' 'ok 1 one' '1..1'
  verdict_is red 0 '1..0'
  : > "$TAP"
  record 0
  [ "$V" = red ]
}

@test "suite-lookup finds a green record for this tree, from any run" {
  repo
  verdict_is green 0 '1..2' 'ok 1 one' 'ok 2 two'
  runs suite-lookup "$F"
  [ "$(sed -n 1p "$OUT")" = ".delivery-kit/suite-results/$K.json" ]
  # The cited line names the commit and the command the record stands for
  # (feature 053, the issue's rule: a cited result names its commit, its
  # command and its counts).
  [[ "$(sed -n 2p "$OUT")" == "1..2, 2 ok (0 skipped), 0 not ok, exit 0 — recorded "*" by run $F on commit $(git rev-parse HEAD), command \"run-the-suite\"" ]] \
    || { echo "the summary does not name the commit and command: $(cat "$OUT")"; false; }
  # A later run on the same tree, with the same command, reuses it.
  state 002-later
  runs suite-lookup 002-later
  [ "$(sed -n 1p "$OUT")" = ".delivery-kit/suite-results/$K.json" ]
}

@test "suite-lookup finds nothing before a record, or after a change, committed or not" {
  repo
  refuses "none is recorded for these files, command and platform" suite-lookup "$F"
  verdict_is green 0 '1..1' 'ok 1 one'
  printf 'dirty\n' >> README.md
  refuses "none is recorded for these files, command and platform" suite-lookup "$F"
  git commit -q -am 'a change'
  refuses "none is recorded for these files, command and platform" suite-lookup "$F"
  git update-index --assume-unchanged README.md
  refuses "no reusable result — no suite key" suite-lookup "$F"
}

@test "under files, a green result on uncommitted work is reused after the work is committed" {
  repo
  reuse files
  printf 'fixed\n' >> src/keep.sh
  verdict_is green 0 '1..1' 'ok 1 one'
  local rec=".delivery-kit/suite-results/$K.json"
  runs suite-lookup "$F"
  [ "$(sed -n 1p "$OUT")" = "$rec" ]
  # K commits the files J ran on; under files, N still cites that run.
  git commit -q -am 'K commit'
  runs suite-lookup "$F"
  [ "$(sed -n 1p "$OUT")" = "$rec" ]
  # One byte more, and it is another set of files.
  printf 'x' >> src/keep.sh
  refuses "none is recorded for these files, command and platform" suite-lookup "$F"
}

@test "under files, a new untracked file and an unstaged deletion read the same once committed" {
  repo
  reuse files
  printf 'new test\n' > src/a-new.sh
  rm README.md
  verdict_is green 0 '1..1' 'ok 1 one'
  local rec=".delivery-kit/suite-results/$K.json"
  git add src/a-new.sh README.md
  git commit -q -m 'J adds a test file and deletes another'
  runs suite-lookup "$F"
  [ "$(sed -n 1p "$OUT")" = "$rec" ] || { echo "J's run on the same files was not reused after the commit"; false; }
}

@test "under commit, a green result on uncommitted work is not reused after the work is committed" {
  repo
  printf 'fixed\n' >> src/keep.sh
  verdict_is green 0 '1..1' 'ok 1 one'
  runs suite-lookup "$F"
  git commit -q -am 'J late commit'
  refuses "none is recorded for these files, command and platform under suiteReuse commit" suite-lookup "$F"
}

# The git state a suite can read, changed with the files left alone: a
# commit message (a trailer the suite checks in `git log -1`), staged bytes
# (a suite comparing `git show :path` with the file), and HEAD moved past
# the base (a branch-range check over main...HEAD).
@test "under commit a changed commit message, staged bytes or a moved HEAD each misses" {
  repo
  verdict_is green 0 '1..1' 'ok 1 one'
  git commit -q --amend -m 'base, with a trailer the suite refuses'
  refuses "none is recorded" suite-lookup "$F"
  verdict_is green 0 '1..1' 'ok 1 one'
  git update-index --cacheinfo "100644,$(printf 'staged\n' | git hash-object -w --stdin),README.md"
  [ "$(cat README.md)" = base ]
  refuses "none is recorded" suite-lookup "$F"
  git reset -q
  runs suite-lookup "$F"
  git commit -q --allow-empty -m 'HEAD past main'
  refuses "none is recorded" suite-lookup "$F"
}

@test "under files the same three git changes reuse the result" {
  repo
  reuse files
  verdict_is green 0 '1..1' 'ok 1 one'
  git commit -q --amend -m 'base, with a trailer the suite refuses'
  runs suite-lookup "$F"
  git update-index --cacheinfo "100644,$(printf 'staged\n' | git hash-object -w --stdin),README.md"
  runs suite-lookup "$F"
  git reset -q
  git commit -q --allow-empty -m 'HEAD past main'
  runs suite-lookup "$F"
}

@test "with suiteReuse off nothing is kept or reused, and a bad value has no key" {
  repo
  verdict_is green 0 '1..1' 'ok 1 one'
  local k="$K"
  reuse off
  refuses "config.suiteReuse is off" suite-lookup "$F"
  refuses "config.suiteReuse is off" suite-key "$F"
  refuses "nothing recorded — no suite key now: config.suiteReuse is off" suite-record "$F" "$k" "$TAP" 0
  reuse sometimes
  refuses "is none of commit, files or off" suite-key "$F"
  jq '.config.suiteReuse = true' "$SF" > "$BATS_TEST_TMPDIR/t.json" && mv "$BATS_TEST_TMPDIR/t.json" "$SF"
  refuses "is none of commit, files or off" suite-key "$F"
  jq '.config.suiteReuse = null' "$SF" > "$BATS_TEST_TMPDIR/t.json" && mv "$BATS_TEST_TMPDIR/t.json" "$SF"
  runs suite-lookup "$F"
}

@test "under commit, a record under the right file name whose head is another commit is refused" {
  repo
  verdict_is green 0 '1..1' 'ok 1 one'
  local rec=".delivery-kit/suite-results/$K.json" first other
  first="$(git rev-parse HEAD)"
  git commit -q --allow-empty -m other
  other="$(git rev-parse HEAD)"
  git reset -q --hard "$first"
  runs suite-lookup "$F"
  # Forged: the key, mode and digests are this tree's; only head differs.
  jq --arg h "$other" '.head = $h' "$rec" > "$BATS_TEST_TMPDIR/forged.json"
  mv "$BATS_TEST_TMPDIR/forged.json" "$rec"
  refuses "records other files, another command, platform or mode" suite-lookup "$F"
}

@test "a record made under one mode is never reused under another" {
  repo
  reuse files
  verdict_is green 0 '1..1' 'ok 1 one'
  local rec=".delivery-kit/suite-results/$K.json"
  reuse commit
  refuses "none is recorded" suite-lookup "$F"
  key
  # Copied under the other mode's key, its mode and head still say files.
  cp "$rec" ".delivery-kit/suite-results/$K.json"
  jq --arg k "$K" '.key = $k' "$rec" > ".delivery-kit/suite-results/$K.json"
  refuses "records other files, another command, platform or mode" suite-lookup "$F"
  jq --arg k "$K" --arg h "$(git rev-parse HEAD)" '.key = $k | .head = $h' "$rec" > ".delivery-kit/suite-results/$K.json"
  refuses "records other files, another command, platform or mode" suite-lookup "$F"
}

@test "the summary names the tree under files mode, and a command with a quote and a line break stays one line" {
  repo
  local cmd
  cmd="$(printf 'run "the" suite\nsecond line')"
  state "$F" "$cmd"
  reuse files
  verdict_is green 0 '1..1' 'ok 1 one'
  runs suite-lookup "$F"
  [ "$(wc -l < "$OUT" | tr -d ' ')" = 2 ] || { echo "the cited block is not two lines: $(cat "$OUT")"; false; }
  local want
  want="on tree $(git rev-parse 'HEAD^{tree}'), command $(jq -cn --arg c "$cmd" '$c')"
  [[ "$(sed -n 2p "$OUT")" == *"by run $F $want" ]] || { echo "want '$want' in: $(cat "$OUT")"; false; }
  [[ "$(sed -n 2p "$OUT")" != *"on commit"* ]] || { echo "files mode keys no commit, yet the summary names one"; false; }
  # A tree that is no object id is not printed: nothing compares it, so the
  # cited line takes no text from it. Mutation: print .tree as it is.
  local rec=".delivery-kit/suite-results/$K.json"
  jq '.tree = "planted\ntext"' "$rec" > "$BATS_TEST_TMPDIR/t.json" && mv "$BATS_TEST_TMPDIR/t.json" "$rec"
  runs suite-lookup "$F"
  [ "$(wc -l < "$OUT" | tr -d ' ')" = 2 ] || { echo "the cited block is not two lines: $(cat "$OUT")"; false; }
  [[ "$(sed -n 2p "$OUT")" == *"by run $F on a tree it does not name, command "* ]] || { echo "an unchecked tree reached the cited line: $(cat "$OUT")"; false; }
}

@test "a fresh run reuses a green result an earlier run recorded on the same uncommitted files" {
  repo
  mkdir -p work
  printf 'wip\n' > work/new.sh
  printf 'more\n' >> README.md
  verdict_is green 0 '1..1' 'ok 1 one'
  state 002-fresh
  runs suite-lookup 002-fresh
  [ "$(sed -n 1p "$OUT")" = ".delivery-kit/suite-results/$K.json" ]
  [[ "$(sed -n 2p "$OUT")" == *"by run $F on commit "* ]] || { echo "the summary does not name the run that recorded it: $(cat "$OUT")"; false; }
}

# spec <feature> <dir> — an untracked spec file for the run, recorded as
# its artifacts.spec, as B leaves it.
spec() {
  local sf=".delivery-kit/runs/$1/progress.json"
  mkdir -p "$2"
  printf '# spec\n' > "$2/spec.md"
  jq --arg s "$2/spec.md" '.artifacts.spec = $s' "$sf" > "$BATS_TEST_TMPDIR/t.json"
  mv "$BATS_TEST_TMPDIR/t.json" "$sf"
}

@test "F.5 with --base reuses an earlier run's green result on the tree before its own untracked spec" {
  repo
  verdict_is green 0 '1..2' 'ok 1 one' 'ok 2 two'
  local rec=".delivery-kit/suite-results/$K.json"
  state 002-next
  spec 002-next specs/002-next
  # The spec files are bytes the suite could read: these files have no record.
  refuses "none is recorded for these files, command and platform" suite-lookup 002-next
  runs suite-lookup 002-next --base
  [ "$(sed -n 1p "$OUT")" = "$rec" ]
  [[ "$(sed -n 2p "$OUT")" == "1..2, 2 ok (0 skipped), 0 not ok, exit 0 — recorded "*" by run $F on commit $(git rev-parse HEAD), command \"run-the-suite\" — for these files without the untracked specs/002-next/" ]] \
    || { echo "the summary does not say the spec directory was left out: $(cat "$OUT")"; false; }
}

@test "--base leaves out only the run's untracked spec directory" {
  repo
  verdict_is green 0 '1..1' 'ok 1 one'
  state 002-next
  spec 002-next specs/002-next
  # Any other change misses: an untracked file elsewhere, a tracked change.
  printf 'other\n' > notes.txt
  refuses "and without the untracked specs/002-next/, none is recorded for these files, command and platform" suite-lookup 002-next --base
  rm notes.txt
  printf 'x\n' >> README.md
  refuses "none is recorded" suite-lookup 002-next --base
  git checkout -q -- README.md
}

@test "--base does not leave out a sibling spec directory with the same prefix" {
  repo
  verdict_is green 0 '1..1' 'ok 1 one'
  state 002-next
  spec 002-next specs/002-next
  mkdir -p specs/002-nextX
  printf 'x\n' > specs/002-nextX/x.txt
  refuses "and without the untracked specs/002-next/, none is recorded" suite-lookup 002-next --base
}

@test "--base refuses a spec under .delivery-kit/ or outside the repository, naming no path" {
  repo
  state 002-next
  spec 002-next .delivery-kit/specs
  refuses "sits under .delivery-kit/, which is left out already" suite-lookup 002-next --base
  mkdir -p "$BATS_TEST_TMPDIR/elsewhere"
  printf '# spec\n' > "$BATS_TEST_TMPDIR/elsewhere/spec.md"
  jq --arg s "$BATS_TEST_TMPDIR/elsewhere/spec.md" '.artifacts.spec = $s' .delivery-kit/runs/002-next/progress.json > "$BATS_TEST_TMPDIR/t.json"
  mv "$BATS_TEST_TMPDIR/t.json" .delivery-kit/runs/002-next/progress.json
  refuses "names a spec file outside this repository" suite-lookup 002-next --base
  [[ "$(cat "$ERR")" != *"$BATS_TEST_TMPDIR"* ]] || { echo "the refusal printed a path: $(cat "$ERR")"; false; }
  jq '.artifacts.spec = "/no/such/spec.md"' .delivery-kit/runs/002-next/progress.json > "$BATS_TEST_TMPDIR/t.json"
  mv "$BATS_TEST_TMPDIR/t.json" .delivery-kit/runs/002-next/progress.json
  refuses "names no spec file that exists" suite-lookup 002-next --base
  [[ "$(cat "$ERR")" != *"/no/such"* ]] || { echo "the refusal printed a path: $(cat "$ERR")"; false; }
}

@test "--base does not leave out a spec directory already tracked" {
  repo
  verdict_is green 0 '1..1' 'ok 1 one'
  state 002-next
  spec 002-next specs/002-next
  git add specs/002-next/spec.md
  git commit -q -m spec
  refuses "none is recorded" suite-lookup 002-next --base
}

@test "--base needs a spec file in a directory of its own, and is lookup's alone" {
  repo
  verdict_is green 0 '1..1' 'ok 1 one'
  state 002-next
  printf 'x\n' > stray.txt
  refuses "and none without the spec directory: " suite-lookup 002-next --base
  printf '# spec\n' > spec.md
  jq '.artifacts.spec = "spec.md"' .delivery-kit/runs/002-next/progress.json > t.json && mv t.json .delivery-kit/runs/002-next/progress.json
  refuses "no spec directory to leave out" suite-lookup 002-next --base
  refuses "usage: suite-lookup <feature> [--base]" suite-lookup 002-next --other
  refuses "usage: suite-lookup <feature> [--base]" suite-lookup 002-next --base extra
  refuses "usage: suite-key <feature>" suite-key 002-next --base
}

@test "a red result is never reused, and a later red replaces a green" {
  repo
  verdict_is red 0 '1..2' 'ok 1 one' 'not ok 2 two'
  refuses "is red, and a red result is never reused" suite-lookup "$F"
  verdict_is green 0 '1..2' 'ok 1 one' 'ok 2 two'
  runs suite-lookup "$F"
  verdict_is red 1 '1..2' 'ok 1 one' 'ok 2 two'
  refuses "is red, and a red result is never reused" suite-lookup "$F"
  # Red only by the verdict: the counts a record keeps all look green.
  verdict_is red 0 '1..1' 'ok 1 one' '1..1'
  refuses "is red, and a red result is never reused" suite-lookup "$F"
}

@test "suite-lookup misses for another command or another platform" {
  repo
  verdict_is green 0 '1..1' 'ok 1 one'
  state 002-other "run-the-suite --other"
  refuses "none is recorded for these files, command and platform" suite-lookup 002-other
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\necho OtherOS\n' > "$BATS_TEST_TMPDIR/bin/uname"
  chmod +x "$BATS_TEST_TMPDIR/bin/uname"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" refuses "none is recorded for these files, command and platform" suite-lookup "$F"
  runs suite-lookup "$F"
}

@test "suite-lookup judges the record's counts and identity again" {
  repo
  verdict_is red 0 '1..3' 'ok 1 one' 'ok 2 two'
  local rec=".delivery-kit/suite-results/$K.json"
  # Edited by hand to read green without the counts of a green run.
  jq '.verdict = "green"' "$rec" > t.json && mv t.json "$rec"
  refuses "is red" suite-lookup "$F"
  jq '.ok = 3 | .rc = "0"' "$rec" > t.json && mv t.json "$rec"
  refuses "is red" suite-lookup "$F"
  jq '.rc = 0 | .command = "something else"' "$rec" > t.json && mv t.json "$rec"
  refuses "records other files, another command, platform or mode" suite-lookup "$F"
  printf 'not json' > "$rec"
  refuses "is not one readable record" suite-lookup "$F"
}

@test "suite-key refuses, never issues a key, when the index-tag check itself fails" {
  repo
  git update-index --assume-unchanged README.md
  printf 'hidden\n' >> README.md
  # A grep that errors (exit 2) — the shape a scratch file removed under it
  # gives. Read as "no match", it would issue a key over the hidden change.
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\nexit 2\n' > "$BATS_TEST_TMPDIR/bin/grep"
  chmod +x "$BATS_TEST_TMPDIR/bin/grep"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" refuses "could not read the index tags" suite-key "$F"
}

@test "suite-key has no key in a repository with a submodule" {
  repo
  git update-index --add --cacheinfo "160000,$(git rev-parse HEAD),sub"
  git commit -q -m 'a submodule'
  mkdir -p sub
  # An uninitialised submodule: git status shows nothing.
  [ -z "$(git status --porcelain --ignore-submodules=none -- sub)" ]
  refuses "the tree holds a submodule (sub)" suite-key "$F"
}

@test "a changed tracked file under .delivery-kit/ changes the key" {
  repo
  mkdir -p .delivery-kit/fixtures
  printf 'good\n' > .delivery-kit/fixtures/in.txt
  git add .delivery-kit/fixtures/in.txt
  git commit -q -m 'a tracked fixture'
  key
  local before="$K"
  printf 'bad\n' > .delivery-kit/fixtures/in.txt
  key
  [ "$K" != "$before" ] || { echo "a tracked file under .delivery-kit/ is not in the key"; false; }
}

@test "the key sees a file's bytes when a line-ending conversion hides them from git status" {
  repo
  git config core.autocrlf true
  verdict_is green 0 '1..1' 'ok 1 one'
  printf 'base\r\n' > README.md
  git add README.md
  [ -z "$(git status --porcelain -- README.md)" ]
  refuses "none is recorded for these files, command and platform" suite-lookup "$F"
}

@test "the key sees a file's bytes when a clean filter hides them from git status" {
  repo
  git config filter.strip.clean "sed 's/^v=.*/v=1/'"
  git config filter.strip.smudge cat
  printf 'README.md filter=strip\n' > .git/info/attributes
  printf 'v=1\n' > README.md
  git add README.md
  git commit -q -m 'v=1'
  verdict_is green 0 '1..1' 'ok 1 one'
  printf 'v=999\n' > README.md
  git add README.md
  [ -z "$(git status --porcelain -- README.md)" ]
  refuses "none is recorded for these files, command and platform" suite-lookup "$F"
}

@test "the key sees a file's bytes when its size and time are what the index holds" {
  repo
  git config core.trustctime false
  git config core.checkStat minimal
  touch -d '2020-01-02 03:04:05' README.md
  git update-index --refresh > /dev/null
  verdict_is green 0 '1..1' 'ok 1 one'
  # Same size, same time: the stat cache calls it unchanged.
  printf 'case\n' > README.md
  touch -d '2020-01-02 03:04:05' README.md
  [ -z "$(git status --porcelain -- README.md)" ]
  [ "$(cat README.md)" = case ]
  refuses "none is recorded for these files, command and platform" suite-lookup "$F"
}

@test "a test number repeated, missing or out of range is red; the order is not judged" {
  repo
  verdict_is red 0 '1..3' 'ok 1 one' 'ok 1 one' 'ok 1 one'
  verdict_is red 0 '1..2' 'ok 1 one' 'ok 3 three'
  verdict_is red 0 '1..1' 'ok - unnumbered'
  verdict_is red 0 '1..2' 'ok 1 one' 'ok 2x two'
  verdict_is red 0 '1..2' 'ok 1 one' 'ok 0 zero'
  # A parallel runner prints in the order tests finish.
  verdict_is green 0 '1..3' 'ok 2 two' 'ok 3 three' 'ok 1 one'
}

@test "suite-lookup refuses counts that are not whole numbers, and another byte digest" {
  repo
  verdict_is green 0 '1..1' 'ok 1 one'
  local rec=".delivery-kit/suite-results/$K.json"
  cp "$rec" "$BATS_TEST_TMPDIR/green.json"
  jq '.plan = 1.5 | .ok = 1.5' "$rec" > t.json && mv t.json "$rec"
  refuses "is red" suite-lookup "$F"
  jq '.skipped = -1' "$BATS_TEST_TMPDIR/green.json" > "$rec"
  refuses "is red" suite-lookup "$F"
  jq '.ok = "1"' "$BATS_TEST_TMPDIR/green.json" > "$rec"
  refuses "is red" suite-lookup "$F"
  jq '.bytes = "0000"' "$BATS_TEST_TMPDIR/green.json" > "$rec"
  refuses "records other files, another command, platform or mode" suite-lookup "$F"
  # The commit's tree is kept to be read, never compared; the mode and,
  # under commit, HEAD's commit id are.
  jq '.tree = "0000"' "$BATS_TEST_TMPDIR/green.json" > "$rec"
  runs suite-lookup "$F"
  jq '.mode = "files"' "$BATS_TEST_TMPDIR/green.json" > "$rec"
  refuses "records other files, another command, platform or mode" suite-lookup "$F"
  jq '.head = "0000"' "$BATS_TEST_TMPDIR/green.json" > "$rec"
  refuses "records other files, another command, platform or mode" suite-lookup "$F"
  # A green that counts a skip is not a green run's.
  jq '.skipped = 1' "$BATS_TEST_TMPDIR/green.json" > "$rec"
  refuses "is red" suite-lookup "$F"
  cp "$BATS_TEST_TMPDIR/green.json" "$rec"
  runs suite-lookup "$F"
}

# fake_uname <dir> <s> <m> — a uname that answers -s and -m apart.
fake_uname() {
  mkdir -p "$1"
  printf '#!/bin/sh\ncase "$1" in -s) echo %s ;; -m) echo %s ;; *) echo x ;; esac\n' "$2" "$3" > "$1/uname"
  chmod +x "$1/uname"
}

@test "the key changes with the machine alone" {
  repo
  fake_uname "$BATS_TEST_TMPDIR/b1" SameOS arch1
  fake_uname "$BATS_TEST_TMPDIR/b2" SameOS arch2
  PATH="$BATS_TEST_TMPDIR/b1:$PATH" key
  local a="$K"
  PATH="$BATS_TEST_TMPDIR/b2:$PATH" key
  [ "$K" != "$a" ]
}

@test "suite-key has no key on an unborn HEAD" {
  git init -q .
  git symbolic-ref HEAD refs/heads/main
  git config core.autocrlf false
  state "$F"
  refuses "HEAD names no commit yet" suite-key "$F"
}

@test "a tracked file name with a space is not read as a hidden index entry" {
  repo
  printf 'x\n' > 'my file.txt'
  git add 'my file.txt'
  git commit -q -m spaced
  key
}

@test "suite-key has no key with an unmerged path, or an untracked repository inside the tree" {
  repo
  git checkout -q -b side
  printf 'side\n' > README.md
  git commit -q -am side
  git checkout -q main
  printf 'main\n' > README.md
  git commit -q -am main
  git merge -q side > /dev/null 2>&1 || true
  refuses "the index holds an unmerged path (README.md)" suite-key "$F"
  git merge --abort
  key
  mkdir -p nested
  git -C nested init -q
  printf 'q\n' > nested/q.txt
  refuses "an untracked directory holds a repository of its own (nested/)" suite-key "$F"
}

@test "an odd untracked file name survives the trip through quoting" {
  repo
  key
  local clean="$K"
  printf 'a\n' > "$(printf 'caf\303\251.txt')"
  key
  local one="$K"
  [ "$one" != "$clean" ]
  printf 'b\n' > "$(printf 'caf\303\251.txt')"
  key
  [ "$K" != "$one" ] || { echo "a quoted file name's bytes are not in the key"; false; }
}

@test "suite-lookup refuses a record whose key or platform was edited" {
  repo
  verdict_is green 0 '1..1' 'ok 1 one'
  local rec=".delivery-kit/suite-results/$K.json" o="$BATS_TEST_TMPDIR/orig.json"
  cp "$rec" "$o"
  jq '.platform = "OtherOS x"' "$o" > "$rec"
  refuses "records other files, another command, platform or mode" suite-lookup "$F"
  jq '.key = "0000000000000000000000000000000000000000"' "$o" > "$rec"
  refuses "records other files, another command, platform or mode" suite-lookup "$F"
}

@test "suite-lookup refuses a hand-edited green whose counts are not a green run's" {
  repo
  verdict_is green 0 '1..2' 'ok 1 one' 'ok 2 two'
  local rec=".delivery-kit/suite-results/$K.json" o="$BATS_TEST_TMPDIR/orig.json"
  cp "$rec" "$o"
  jq '.notOk = 1' "$o" > "$rec";              refuses "is red" suite-lookup "$F"
  jq '.nonTap = 1' "$o" > "$rec";             refuses "is red" suite-lookup "$F"
  jq '.todo = 1' "$o" > "$rec";               refuses "is red" suite-lookup "$F"
  jq 'del(.todo)' "$o" > "$rec";              refuses "is red" suite-lookup "$F"
  jq '.plan = 0 | .ok = 0' "$o" > "$rec";     refuses "is red" suite-lookup "$F"
  jq '.plan = "2" | .ok = "2"' "$o" > "$rec"; refuses "is red" suite-lookup "$F"
  jq '.ok = 3' "$o" > "$rec";                 refuses "is red" suite-lookup "$F"
  cat "$o" "$o" > "$rec";                     refuses "is not one readable record" suite-lookup "$F"
  cp "$o" "$rec"
  runs suite-lookup "$F"
}

@test "an exit code with a leading zero is read in base ten" {
  repo
  verdict_is red 08 '1..1' 'ok 1 one'
  [ "$(jq -r .rc ".delivery-kit/suite-results/$K.json" | tr -d '\r')" = 8 ]
}

@test "a record holds no CR byte" {
  repo
  verdict_is green 0 '1..1' 'ok 1 one'
  [ "$(tr -cd '\r' < ".delivery-kit/suite-results/$K.json" | wc -c | tr -d ' ')" = 0 ]
}

@test "a line that starts ok without a space is not an ok" {
  repo
  verdict_is red 0 '1..2' 'ok 1 one' 'okay'
  # A tab is not the space TAP puts after ok, even before a good number.
  verdict_is red 0 '1..2' 'ok 1 one' $'ok\t2 two'
}

@test "blank and whitespace-only lines before the plan are skipped" {
  repo
  verdict_is green 0 '' '1..1' 'ok 1 one'
  verdict_is green 0 '1..1' '   ' 'ok 1 one'
}

@test "an upper-case SKIP is counted, and is red" {
  repo
  verdict_is red 0 '1..1' 'ok 1 one # SKIP not here'
  [ "$(jq -r .skipped ".delivery-kit/suite-results/$K.json" | tr -d '\r')" = 1 ]
}

# A TODO is a test its author says does not pass yet, and TAP lets it print
# `ok`; docs/phases.md always called it red, and the code read it as a pass.
# TAP lets a directive stand with no space after its `#`, in any letter case.
@test "a TODO directive and a SKIP with no space are red, whatever their spacing and case" {
  repo
  local d n=0
  # Recorded once in each spelling. tap-check judges the rest by the same rules,
  # and starts a tenth of the programs.
  verdict_is red 0 '1..2' 'ok 1 one' 'ok 2 two # TODO later'
  verdict_is red 0 '1..2' 'ok 1 one' 'ok 2 two #skip'
  for d in '# TODO later' '# todo' '#TODO later' '#  Todo: later' '#SKIP later' '#skip' '#TODO(later)' '#SKIP!' '#	Skip' '# Skipped: no tool'; do
    tap '1..2' 'ok 1 one' "ok 2 two $d"
    run bash "$PROG" tap-check "$TAP"
    { [ "$status" -eq 1 ] && [[ "$output" == *TODO* || "$output" == *skipped* ]]; } || { echo "judged green, or red for another reason: $d: $output"; false; }
    n=$((n + 1))
  done
  [ "$n" -eq 10 ]
  # A comment line of its own, and a number after a hash, are no directive.
  verdict_is green 0 '1..2' 'ok 1 one' '# TODO: tidy this up' 'ok 2 closes issue #12'
  # A test's own name can hold the letters.
  verdict_is green 0 '1..4' 'ok 1 renders #todoist' 'ok 2 jumps to #skip-link' 'ok 3 opens # todo-list' 'ok 4 #skipper and #todos'
}

# 1.13.3 and older recorded an ok line marked TODO as green. Such a record
# holds nothing that shows it, so none of them is cited: not under the name
# the old rules gave it, and not when it is moved to the new name.
@test "a green record made under the old counting rules is never cited" {
  repo
  verdict_is green 0 '1..1' 'ok 1 one'
  local rec=".delivery-kit/suite-results/$K.json" old oldkey
  [ "$(jq -r '.policy' "$rec" | tr -d '\r')" = 3 ] || { echo "the record names no policy: $(cat "$rec")"; false; }
  # The key 1.13.3 took of the same files: the same inputs, with no policy.
  oldkey="$(jq -jc '{mode, head, files: .bytes, command, platform}' "$rec" | tr -d '\r' | git hash-object --stdin)"
  [ "$oldkey" != "$K" ] || { echo "the policy is not part of the key"; false; }
  old="$(jq --arg k "$oldkey" '{key: $k, mode, head, tree, bytes, command, platform, verdict: "green",
    plan: 1, ok: 1, skipped: 0, notOk: 0, nonTap: 0, rc: 0, recordedAt: "2026-12-20T10:00:00Z", feature: "000-old", tap: "x"}' "$rec")"
  rm -f "$rec"
  printf '%s\n' "$old" > ".delivery-kit/suite-results/$oldkey.json"
  refuses "none is recorded for these files, command and platform" suite-lookup "$F"
  printf '%s\n' "$old" | jq --arg k "$K" '.key = $k' > "$rec"
  refuses "was judged by other counting rules" suite-lookup "$F"
  # The rules before these, 2, read the files of a suite with no report alike.
  jq '.policy = 2 | .todo = 0' "$rec" > "$BATS_TEST_TMPDIR/t.json" && cp "$BATS_TEST_TMPDIR/t.json" "$rec"
  refuses "was judged by other counting rules" suite-lookup "$F"
  jq '.policy = "3"' "$rec" > "$BATS_TEST_TMPDIR/t.json" && mv "$BATS_TEST_TMPDIR/t.json" "$rec"
  refuses "was judged by other counting rules" suite-lookup "$F"
  # The rest of the record is a green one: with the policy, it is cited.
  jq '.policy = 3 | .todo = 0 | .report = [] | .onlySkips = false | .why = ""' "$rec" > "$BATS_TEST_TMPDIR/t.json" && mv "$BATS_TEST_TMPDIR/t.json" "$rec"
  runs suite-lookup "$F"
}

@test "a TODO is counted apart from a skip in the record" {
  repo
  verdict_is red 0 '1..3' 'ok 1 one # TODO a' 'ok 2 two # skip b' 'ok 3 three'
  [ "$(jq -c '[.todo, .skipped, .notOk]' ".delivery-kit/suite-results/$K.json" | tr -d '\r')" = '[1,1,0]' ]
}

# --- tap-check ----------------------------------------------------------------
# tap-check judges any TAP file, keyed or not, by the rules suite-record keeps
# its verdict by. It needs no feature and no repository.

# tap_ok <want summary> <args...> / tap_no <fragment> <args...>
tap_ok() {
  local want="$1" rc=0; shift
  bash "$PROG" tap-check "$@" > "$OUT" 2> "$ERR" || rc=$?
  [ "$rc" -eq 0 ] || { echo "exit $rc, expected 0: $(cat "$ERR")"; return 1; }
  [ "$(cat "$OUT")" = "$want" ] || { echo "printed '$(cat "$OUT")', expected '$want'"; return 1; }
}
tap_no() {
  local frag="$1" rc=0; shift
  bash "$PROG" tap-check "$@" > "$OUT" 2> "$ERR" || rc=$?
  [ "$rc" -eq 1 ] || { echo "exit $rc, expected 1 naming: $frag; out: $(cat "$OUT")"; return 1; }
  [[ "$(cat "$ERR")" == *"$frag"* ]] || { echo "stderr lacks '$frag': $(cat "$ERR")"; return 1; }
  [ ! -s "$OUT" ] || { echo "a refusal printed on stdout: $(cat "$OUT")"; return 1; }
  [[ "$(cat "$ERR")" != *"$BATS_TEST_TMPDIR"* ]] || { echo "a refusal printed the file's path: $(cat "$ERR")"; return 1; }
}

@test "tap-check passes a clean run, with or without the expected count, outside any repository" {
  t="$BATS_TEST_TMPDIR/run.tap"
  printf '1..3\nok 2 b\n# note\n\nok 1 a\nok 3 c\n' > "$t"
  tap_ok 'suite ok: 1..3, 3 ok, 0 skipped, 0 not ok, 0 non-TAP' "$t"
  tap_ok 'suite ok: 1..3, 3 ok, 0 skipped, 0 not ok, 0 non-TAP' "$t" 3
  printf '1..1\r\nok 1 a\r\n' > "$t"
  tap_ok 'suite ok: 1..1, 1 ok, 0 skipped, 0 not ok, 0 non-TAP' "$t"
}

@test "tap-check refuses a skip, a not ok, a stray line and a short count, each by name" {
  t="$BATS_TEST_TMPDIR/run.tap"
  printf '1..2\nok 1 a\nok 2 b # skip later\n' > "$t";  tap_no "1 skipped, and a skip is not a pass" "$t"
  printf '1..2\nok 1 a\nok 2 b # SKIP later\n' > "$t";  tap_no "1 skipped" "$t" 2
  printf '1..2\nok 1 a\nnot ok 2 b\n' > "$t";           tap_no "1 not ok" "$t"
  printf '1..2\nok 1 a\nwarning: x\nok 2 b\n' > "$t";   tap_no "1 non-TAP line(s)" "$t"
  printf '1..2\nok 1 a\n' > "$t";                       tap_no "ok count 1, expected 2" "$t"
  printf '1..1\nok 1 a\nok 2 b\n' > "$t";               tap_no "ok count 2, expected 1" "$t"
  printf '1..2\nok 1 a\nok 1 a\n' > "$t";               tap_no "1 test number(s) missing, repeated or outside the plan" "$t"
  printf '1..2\nok 1 a\nok 2 b\n1..2\n' > "$t";         tap_no "a second plan line" "$t"
  printf '1..2\nok 1 a\nnot ok 2 b # TODO later\n' > "$t"; tap_no "1 not ok" "$t"
  printf '1..2\nok 1 a\nok 2 b # TODO later\n' > "$t";  tap_no "1 marked TODO, and a TODO is not a pass" "$t"
  printf '1..2\nok 1 a\nok 2 b #SKIP later\n' > "$t";   tap_no "1 skipped, and a skip is not a pass" "$t"
  printf '\n\n' > "$t";                                 tap_no "the TAP file is empty" "$t"
}

@test "tap-check reads the plan line first, and against the expected count when one is given" {
  t="$BATS_TEST_TMPDIR/run.tap"
  printf 'ok 1 a\n1..1\n' > "$t";   tap_no "the first non-blank line is not the plan line 1..1" "$t" 1
  printf 'ok 1 a\n' > "$t";         tap_no "there is no plan line, 1..N" "$t"
  printf '1..0\n' > "$t";           tap_no "a plan line is 1..N with N at least 1" "$t"
  printf '1..01\nok 1 a\n' > "$t";  tap_no "a plan line is 1..N with N at least 1" "$t"
  printf '1..2\nok 1 a\nok 2 b\n' > "$t"
  tap_no "the first non-blank line is not the plan line 1..3" "$t" 3
  tap_no "the first non-blank line is not the plan line 1..1" "$t" 1
  # The plan is compared as text: 1..02 is not the plan line 1..2.
  printf '1..02\nok 1 a\nok 2 b\n' > "$t"
  tap_no "the first non-blank line is not the plan line 1..2" "$t" 2
}

@test "tap-check, and check-suite.sh through it, need only bash and awk" {
  t="$BATS_TEST_TMPDIR/run.tap"
  printf '1..1\nok 1 a\n' > "$t"
  local bin="$BATS_TEST_TMPDIR/onlyawk"
  mkdir -p "$bin"
  printf '#!/bin/sh\nexec "%s" "$@"\n' "$(command -v awk)" > "$bin/awk"
  chmod +x "$bin/awk"
  run env PATH="$bin" "$BASH" "$PROG" tap-check "$t"
  [ "$status" -eq 0 ] || { echo "tap-check needed more than bash and awk: $output"; false; }
  [ "$output" = 'suite ok: 1..1, 1 ok, 0 skipped, 0 not ok, 0 non-TAP' ] || { echo "printed: $output"; false; }
  local cs="$ROOT/scripts/check-suite.sh"
  if [ -f "$cs" ] && [ -z "${PROGRESS_SH_UNDER_TEST:-}" ]; then
    run env PATH="$bin" "$BASH" "$cs" 1 "$t"
    [ "$status" -eq 0 ] || { echo "check-suite.sh needed more than bash and awk: $output"; false; }
  fi
}

@test "tap-check refuses bad arguments and a file it cannot read, never naming the file" {
  t="$BATS_TEST_TMPDIR/run.tap"
  printf '1..1\nok 1 a\n' > "$t"
  tap_no "usage: progress.sh tap-check <tap-file> [<expected-count>]"
  tap_no "where <expected-count> is a positive integer" "$t" 0
  tap_no "where <expected-count> is a positive integer" "$t" 01
  tap_no "where <expected-count> is a positive integer" "$t" x
  tap_no "usage: progress.sh tap-check" "$t" 1 extra
  tap_no "the TAP file does not exist or cannot be read" "$BATS_TEST_TMPDIR/none.tap"
  tap_no "the TAP file does not exist or cannot be read" "$BATS_TEST_TMPDIR"
  # An awk that cannot read is a refusal, and its own words never print.
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\necho "awk: cannot open %s" >&2\nexit 2\n' "$t" > "$BATS_TEST_TMPDIR/bin/awk"
  chmod +x "$BATS_TEST_TMPDIR/bin/awk"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" tap_no "the TAP file cannot be read" "$t"
}

@test "suite-record keeps tap-check's verdict, and check-suite.sh holds no copy of the rules" {
  repo
  # One judge: every shape tap-check refuses, suite-record keeps as red.
  local shape
  for shape in '1..1\nok 1 a # skip x\n' '1..2\nok 1 a\nok 1 a\n' '1..1\nok 1 a\nstray\n' '1..0\n'; do
    printf "$shape" > "$TAP"
    tap_no "" "$TAP"
    record 0
    [ "$V" = red ] || { echo "suite-record called '$shape' $V, tap-check refused it"; false; }
  done
  printf '1..1\nok 1 a\n' > "$TAP"
  tap_ok 'suite ok: 1..1, 1 ok, 0 skipped, 0 not ok, 0 non-TAP' "$TAP"
  record 0
  [ "$V" = green ]
  # The repository's quickstart check hands the file to tap-check and judges
  # nothing itself: a second copy of the rules is how the two drifted.
  local cs="$ROOT/scripts/check-suite.sh"
  if [ -f "$cs" ]; then
    # Code only: a comment can name tap-check, or awk, without running it.
    grep -v -E -- '^[[:space:]]*#' "$cs" | sed -e 's/[[:space:]]#.*$//' > "$BATS_TEST_TMPDIR/code.txt"
    grep -q -- 'tap-check' "$BATS_TEST_TMPDIR/code.txt" || { echo "check-suite.sh no longer calls tap-check"; false; }
    if grep -n -E -- '(^|[^[:alnum:]_])(g|m|n)?awk([^[:alnum:]_]|$)' "$BATS_TEST_TMPDIR/code.txt" > "$BATS_TEST_TMPDIR/awk.txt"; then
      echo "check-suite.sh runs an awk itself: $(cat "$BATS_TEST_TMPDIR/awk.txt")"; false
    fi
  fi
}

# --- a report file ------------------------------------------------------------
# config.testReport names the JUnit XML the command writes (feature 063). It is
# judged in place of the output, and only when this run wrote it.

# conf <jq filter> — one edit of the run's state file.
conf() {
  jq "$1" "$SF" > "$BATS_TEST_TMPDIR/t.json"
  mv "$BATS_TEST_TMPDIR/t.json" "$SF"
}

# report_repo — repo, with git ignoring build/ and the setting naming a folder.
report_repo() {
  repo
  printf '*.log\nbuild/\n' > .gitignore
  git add .gitignore
  git commit -q -m ignore
  conf '.config.testReport = "build/r"'
  tap 'any output' 'that is no TAP'
}

# junit <file> <testcase xml...> — a whole report at build/r/<file>.
junit() {
  local f="$1"; shift
  mkdir -p build/r
  printf '<testsuite>%s</testsuite>\n' "$*" > "build/r/$f"
}

# ran <rc> — the key, a report written after it, the record. Times are set, not
# waited for: bash 3.2 compares whole seconds. OLD is before every start.
OLD=202601010000 START=202601020000
ran() {
  key || return 1
  touch -t "$START" ".delivery-kit/runs/$F/suite-start"
  "${REPORT[@]}" || return 1
  runs suite-record "$F" "$K" "$TAP" "$1" || return 1
  V="$(cat "$OUT")"
}

@test "what a report that was cut had open is not held against the next one" {
  report_repo
  broken() { junit b.xml '<testcase name="b">todo<skipped/></testcase><testcase name="c"/>'; printf '<testsuite><testcase name="a"><skipped>' > build/r/a.xml; }
  REPORT=(broken)
  ran 0
  [ "$V" = red ]
  [ "$(jq -c '[.todo, .skipped]' ".delivery-kit/suite-results/$K.json" | tr -d '\r')" = '[0,1]' ] || { cat ".delivery-kit/suite-results/$K.json"; false; }
}

@test "a report is judged in place of the output, and the setting is in the key and the record" {
  report_repo
  REPORT=(junit a.xml '<testcase name="a"/>' '<testcase name="b"/>')
  ran 0
  [ "$V" = green ] || { echo "$V: $(cat "$ERR")"; false; }
  [ ! -s "$ERR" ] || { echo "a green result gave a reason: $(cat "$ERR")"; false; }
  [ "$(jq -c '[.report, .plan, .ok, .why]' ".delivery-kit/suite-results/$K.json" | tr -d '\r')" = '[["build/r"],2,2,""]' ]
  runs suite-lookup "$F"
  [[ "$(sed -n 2p "$OUT")" == '1..2, 2 ok (0 skipped), 0 not ok, exit 0 — recorded '* ]] || { cat "$OUT"; false; }
  # One setting, however it is written.
  local first="$K" form
  for form in '["build/r"]' '"./build//r/"' '["build/r/", "build/./r"]'; do
    conf ".config.testReport = $form"
    key
    [ "$K" = "$first" ] || { echo "another key for $form"; false; }
  done
  # Another setting is another question.
  conf '.config.testReport = "build/r/a.xml"'
  refuses "none is recorded for these files" suite-lookup "$F"
  conf 'del(.config.testReport)'
  refuses "none is recorded for these files" suite-lookup "$F"
  # A hand-edited record that names another report is not these files' result.
  conf '.config.testReport = "build/r"'
  jq '.report = ["build/other"]' ".delivery-kit/suite-results/$first.json" > "$BATS_TEST_TMPDIR/r.json"
  cp "$BATS_TEST_TMPDIR/r.json" ".delivery-kit/suite-results/$first.json"
  refuses "records other files, another command" suite-lookup "$F"
}

@test "a report the run did not write is red, whatever it says" {
  report_repo
  REPORT=(junit a.xml '<testcase name="a"/>')
  # Old, and green in itself: the command wrote none this time.
  junit a.xml '<testcase name="a"/>'
  touch -t "$OLD" build/r/a.xml
  REPORT=(:)
  ran 0
  [ "$V" = red ]
  [[ "$(cat "$ERR")" == *"the command exited 0, and its result cannot be cited: the report 'build/r/a.xml' is not newer than the start of this run"* ]] || { cat "$ERR"; false; }
  # One new report does not speak for an old one beside it.
  REPORT=(junit b.xml '<testcase name="b"/>')
  ran 0
  [ "$V" = red ]
  # A folder that is not there, and a file that is not there.
  rm -r build
  REPORT=(:)
  ran 0
  [[ "$V" = red && "$(cat "$ERR")" == *"the folder 'build/r' holds no .xml file"* ]] || { cat "$ERR"; false; }
  conf '.config.testReport = ["build/r/a.xml", "build/r/gone.xml"]'
  REPORT=(junit a.xml '<testcase name="a"/>')
  ran 0
  [[ "$V" = red && "$(cat "$ERR")" == *"the report 'build/r/gone.xml' is not there"* ]] || { cat "$ERR"; false; }
  refuses "the report 'build/r/gone.xml' is not there" suite-lookup "$F"
}

@test "one start serves one record, and no mark stays behind" {
  report_repo
  REPORT=(junit a.xml '<testcase name="a"/>')
  ran 0
  for f in ".delivery-kit/runs/$F"/suite-*; do [ ! -e "$f" ] || { echo "left: $f"; false; }; done
  [ "$V" = green ]
  refuses "nothing recorded — no start is marked for this key" suite-record "$F" "$K" "$TAP" 0
}

@test "a key that is refused, or taken again, leaves no older start behind" {
  report_repo
  junit a.xml '<testcase name="a"/>'
  touch -t "$OLD" build/r/a.xml
  key
  touch -t 209901010000 build/r/a.xml
  refuses "no suite key: the report 'build/r/a.xml' has a date in the future" suite-key "$F"
  # A report that is not there yet hides none that comes after it.
  conf '.config.testReport = ["build/none", "build/gone.xml", "build/r/a.xml"]'
  refuses "no suite key: the report 'build/r/a.xml' has a date in the future" suite-key "$F"
  conf '.config.testReport = "build/r"'
  # The key that was refused left no start behind.
  touch -t "$START" build/r/a.xml
  refuses "no start is marked" suite-record "$F" "$K" "$TAP" 0
  # Nor does a key that is refused for any other reason.
  key
  conf '.config.suiteReuse = "off"'
  refuses "no suite key" suite-key "$F"
  conf 'del(.config.suiteReuse)'
  refuses "no start is marked" suite-record "$F" "$K" "$TAP" 0
  # Nor does one for which no report is named.
  key
  conf 'del(.config.testReport)'
  runs suite-key "$F"
  conf '.config.testReport = "build/r"'
  refuses "no start is marked" suite-record "$F" "$K" "$TAP" 0
  # A key of other files marks another start.
  key
  printf 'x\n' >> README.md
  local before="$K"
  key
  git checkout -q README.md
  refuses "no start is marked" suite-record "$F" "$before" "$TAP" 0
}

@test "the pipeline leaves every report as it is" {
  report_repo
  junit a.xml '<testcase name="a"/>'
  touch -t "$OLD" build/r/a.xml
  cp -p build/r/a.xml "$BATS_TEST_TMPDIR/copy.xml"
  REPORT=(:)
  ran 0
  cmp build/r/a.xml "$BATS_TEST_TMPDIR/copy.xml"
  [ ! build/r/a.xml -nt "$BATS_TEST_TMPDIR/copy.xml" ] && [ ! build/r/a.xml -ot "$BATS_TEST_TMPDIR/copy.xml" ]
}

@test "a testReport that could never be kept gives no key, and says what to do" {
  report_repo
  local form
  for form in '"/tmp/r.xml"' '"../r.xml"' '"a/../../r.xml"' '"C:/r.xml"' '"a\\b.xml"' '"."' '["build/r", "/etc"]'; do
    conf ".config.testReport = $form"
    refuses "is relative to the repository's top level and stays inside it" suite-key "$F"
  done
  for form in '""' '[]' '7' '{}' '[7]' '"a\nb"' 'true'; do
    conf ".config.testReport = $form"
    refuses "config.testReport in $SF is neither a path nor a list of paths" suite-key "$F"
  done
  refuses "is relative to the repository's top level" report-check $'build/a\nb.xml'
}

@test "a report git does not ignore, or one a link leads out of the repository, gives no key" {
  report_repo
  # Of a folder the reports in it are asked. With none there yet, a pattern
  # git ignores them by cannot be known, and the record says it.
  conf '.config.testReport = "out/r"'
  key
  mkdir -p out/r
  printf '<testsuite><testcase name="a"/></testsuite>\n' > out/r/TEST-a.xml
  refuses "nothing recorded — no suite key now: git does not ignore the report 'out/r'" suite-record "$F" "$K" "$TAP" 0
  refuses "git does not ignore the report 'out/r'" suite-key "$F"
  rm -r out
  conf '.config.testReport = ["build/r", "out.xml"]'
  refuses "git does not ignore the report 'out.xml'" suite-key "$F"
  # A folder that leads out of the tree.
  mkdir -p "$BATS_TEST_TMPDIR/away" build
  if ln -s "$BATS_TEST_TMPDIR/away" build/link 2>/dev/null && [ -L build/link ]; then
    conf '.config.testReport = "build/link"'
    refuses "the report 'build/link' leads out of the repository" suite-key "$F"
    # A folder that was a plain one when the run began, and no command of ours
    # reads a file a link points to.
    printf '<testsuite><testcase name="a"/></testsuite>\n' > "$BATS_TEST_TMPDIR/away/a.xml"
    refuses "the report 'build/link' leads out of the repository" report-check build/link
    ln -s "$BATS_TEST_TMPDIR/away/a.xml" build/a.xml
    refuses "the report 'build/a.xml' is no plain file" report-check build/a.xml
  fi
  # Under .delivery-kit/ nothing need be ignored: the key leaves it out.
  conf '.config.testReport = [".delivery-kit/junit", ".delivery-kit/j.xml"]'
  key
  mkdir .delivery-kit/junit
  printf '<testsuite><testcase name="a"/></testsuite>\n' > .delivery-kit/junit/a.xml
  key
  # A report git tracks is one of the files.
  mkdir -p build/r
  printf '<testsuite><testcase name="a"/></testsuite>\n' > build/r/kept.xml
  git add -f build/r/kept.xml
  git commit -q -m kept
  conf '.config.testReport = "build/r"'
  refuses "git tracks a file of the report 'build/r'" suite-key "$F"
}

@test "a folder that git tracks for another file, and whose reports it ignores by name, serves" {
  report_repo
  mkdir -p reports/old
  : > reports/.gitkeep
  printf 'x\n' > reports/old/kept.xml
  printf 'reports/TEST-*.xml\n' >> .gitignore
  git add .gitignore reports/.gitkeep
  git add -f reports/old/kept.xml
  git commit -q -m reports
  conf '.config.testReport = "reports"'
  mine() { printf '<testsuite><testcase name="a"/></testsuite>\n' > reports/TEST-a.xml; }
  REPORT=(mine)
  ran 0
  [ "$V" = green ] || { echo "$V: $(cat "$ERR")"; false; }
  runs suite-lookup "$F"
  # One git does not ignore, with a name git puts in quotes.
  printf 'x\n' > 'reports/a"b.xml' 2> /dev/null || return 0
  [ -f 'reports/a"b.xml' ] || return 0
  refuses "git does not ignore the report 'reports'" suite-key "$F"
}

@test "a red result names the failed tests of its report, and is kept whatever it counts" {
  report_repo
  REPORT=(junit a.xml '<testcase name="a"/>' '<testcase classname="x.test.js" name="g &gt; b &amp;lt; &quot;"><failure/></testcase>' '<testcase name="c"><error/></testcase>')
  ran 1
  [ "$V" = red ]
  [ "$(cat "$ERR")" = "progress.sh: this result is red: the command exited 1, and its result says: 2 failed
failed tests:
x.test.js > g > b &lt; \"
c" ] || { cat "$ERR"; false; }
  [ "$(jq -c '[.plan, .ok, .notOk]' ".delivery-kit/suite-results/$K.json" | tr -d '\r')" = '[3,1,2]' ]
  # More failures than tests: the suite itself did not start.
  REPORT=(junit a.xml '<testcase name="a"/><error/><error/>')
  ran 1
  [ "$V" = red ] || { echo "$V: $(cat "$ERR")"; false; }
  [ "$(jq -c '[.plan, .ok, .notOk]' ".delivery-kit/suite-results/$K.json" | tr -d '\r')" = '[1,1,2]' ]
  # A name with a line break or a colour in it stays one plain line, and a long list ends.
  many() {
    mkdir -p build/r
    { printf '<testsuite><testcase name="a\nb\033[31m"><failure/></testcase>'
      awk 'BEGIN { for (i = 2; i <= 203; i++) printf "<testcase name=\"t%d\"><failure/></testcase>", i }'
      printf '</testsuite>\n'; } > build/r/a.xml
  }
  REPORT=(many)
  ran 1
  [ "$(sed -n 3p "$ERR")" = "a b [31m" ] || { sed -n 1,4p "$ERR"; false; }
  [ "$(tail -n 1 "$ERR")" = "and 3 more" ] || { tail -n 2 "$ERR"; false; }
  [ "$(wc -l < "$ERR" | tr -d ' ')" = 203 ]
  # What git says of the files does not take the names away: the next run
  # writes over the report.
  REPORT=(junit a.xml '<testcase name="still here"><failure/></testcase>')
  key
  touch -t "$START" ".delivery-kit/runs/$F/suite-start"
  "${REPORT[@]}"
  printf 'x\n' > left-behind
  refuses "nothing recorded — what the key covers" suite-record "$F" "$K" "$TAP" 1
  [ "$(tail -n 2 "$ERR")" = "failed tests:
still here" ] || { cat "$ERR"; false; }
  rm left-behind
  # That was the one record of that start: the report is of other files.
  refuses "nothing recorded — no start is marked for this key" suite-record "$F" "$K" "$TAP" 0
  [ "$(wc -l < "$ERR" | tr -d ' ')" = 1 ]
  # A long name is cut, and never inside a letter.
  long() { mkdir -p build/r; printf '<testsuite><testcase name="%0298d\303\251\303\251"><failure/></testcase></testsuite>\n' 0 > build/r/a.xml; }
  REPORT=(long)
  ran 1
  [ "$(sed -n 3p "$ERR")" = "$(printf '%0298d [cut, 302 bytes]' 0)" ] || { sed -n 3p "$ERR"; false; }
}

@test "with no key, a run still names its failed tests, and never those of an older report" {
  report_repo
  conf '.config.suiteReuse = "off"'
  junit a.xml '<testcase name="of yesterday"><failure/></testcase>'
  touch -t "$OLD" build/r/a.xml
  refuses "no suite key: config.suiteReuse is off" suite-key "$F"
  touch -t "$START" ".delivery-kit/runs/$F/suite-start"
  # The command stopped before it wrote its report. What is known is said.
  refuses "nothing recorded — no suite key now: config.suiteReuse is off" suite-record "$F" - "$TAP" 1
  [ "$(sed -n '2,$p' "$ERR")" = "progress.sh: the command exited 1, and its report says: the report 'build/r/a.xml' is not newer than the start of this run, so it may be an older one" ] || { cat "$ERR"; false; }
  # A start serves one record here too.
  junit a.xml '<testcase name="of today"><failure/></testcase>'
  refuses "nothing recorded" suite-record "$F" - "$TAP" 1
  [ "$(wc -l < "$ERR" | tr -d ' ')" = 1 ] || { cat "$ERR"; false; }
  refuses "no suite key" suite-key "$F"
  refuses "nothing recorded" suite-record "$F" '' "$TAP" 1
  [ "$(wc -l < "$ERR" | tr -d ' ')" = 1 ] || { cat "$ERR"; false; }
  touch -t "$START" ".delivery-kit/runs/$F/suite-start"
  refuses "nothing recorded" suite-record "$F" - "$TAP" 1
  [ "$(sed -n '2,$p' "$ERR")" = "progress.sh: the command exited 1, and its report says: 1 failed
failed tests:
of today" ] || { cat "$ERR"; false; }
  # No mark stays behind, by this name or another.
  for f in ".delivery-kit/runs/$F"/suite-*; do [ ! -e "$f" ] || { echo "left: $f"; false; }; done
  # A report of the future reads as new for ever.
  touch -t 209901010000 build/r/a.xml
  refuses "has a date in the future" suite-key "$F"
  refuses "nothing recorded" suite-record "$F" - "$TAP" 1
  [ "$(sed -n '2,$p' "$ERR")" = "progress.sh: the command exited 1, and its report says: the report 'build/r/a.xml' had a date in the future when the run began, so it may be an older one: delete it" ] || { cat "$ERR"; false; }
  # A key that can be had by now is not the key of that run.
  junit a.xml '<testcase name="a"/>'
  touch -t "$OLD" build/r/a.xml
  refuses "no suite key" suite-key "$F"
  touch -t "$START" ".delivery-kit/runs/$F/suite-start"
  junit a.xml '<testcase name="a"/>'
  conf '.config.suiteReuse = "commit"'
  refuses "nothing recorded — there was no suite key when the run began" suite-record "$F" - "$TAP" 0
  [ "$(sed -n '2,$p' "$ERR")" = "progress.sh: the command exited 0, and its report names no failed test" ] || { cat "$ERR"; false; }
  [ ! -d .delivery-kit/suite-results ]
  # Nor is a TAP result kept without one.
  conf 'del(.config.testReport)'
  refuses "nothing recorded — there was no suite key when the run began" suite-record "$F" - "$TAP" 0
}

@test "a report from the future is passed over, and hides no other one" {
  report_repo
  junit .h.xml '<testcase name="hidden"><failure/></testcase>'
  junit a.xml '<testcase name="old"><failure/></testcase>'
  touch -t 209901010000 build/r/.h.xml build/r/a.xml
  # One of them is named by its own path too.
  conf '.config.testReport = ["build/r/a.xml", "build/r"]'
  refuses "has a date in the future, so an old report could read as a new one: delete it" suite-key "$F"
  touch -t "$START" ".delivery-kit/runs/$F/suite-start"
  junit b.xml '<testcase name="of today"><failure/></testcase>'
  # The command may have written this one itself. Nothing shows it.
  junit a.xml '<testcase name="old"><failure/></testcase>'
  refuses "nothing recorded" suite-record "$F" - "$TAP" 1
  [ "$(sed -n '2,$p' "$ERR")" = "progress.sh: the command exited 1, and its report says: 1 failed, and the report 'build/r/a.xml' had a date in the future when the run began, so it may be an older one: delete it
failed tests:
of today" ] || { cat "$ERR"; false; }
}

@test "a start serves only the command and the reports it was made with" {
  report_repo
  local mark=".delivery-kit/runs/$F/suite-start" e
  REPORT=(junit a.xml '<testcase name="a"/>')
  conf '.config.suiteReuse = "off" | .config.testReport = "build/r/a.xml"'
  for e in '.config.testReport = "build/r/b.xml"' '.config.testCommand = "another"'; do
    refuses "no suite key" suite-key "$F"
    touch -t "$START" "$mark"
    cp "$SF" "$BATS_TEST_TMPDIR/keep.json"
    conf "$e"
    junit a.xml '<testcase name="of a"><failure/></testcase>'
    junit b.xml '<testcase name="of b"><failure/></testcase>'
    refuses "nothing recorded — config.testCommand or config.testReport is not what it was when the run began, so no report is read" suite-record "$F" - "$TAP" 1
    [ "$(wc -l < "$ERR" | tr -d ' ')" = 1 ] || { cat "$ERR"; false; }
    cp "$BATS_TEST_TMPDIR/keep.json" "$SF"
    # That call used it up.
    refuses "nothing recorded" suite-record "$F" - "$TAP" 1
    [[ "$(cat "$ERR")" != *"of a"* ]] || { cat "$ERR"; false; }
  done
  # The command and the list of reports are two things: a line of the one is
  # not a line of the other.
  conf '.config.testCommand = "npm test\nbuild/x.xml"'
  refuses "no suite key" suite-key "$F"
  touch -t "$START" "$mark"
  junit a.xml '<testcase name="of a"><failure/></testcase>'
  conf '.config.testCommand = "npm test" | .config.testReport = ["build/x.xml", "build/r/a.xml"]'
  refuses "is not what it was when the run began" suite-record "$F" - "$TAP" 1
}

@test "a call that refuses uses up the start of its run" {
  report_repo
  local mark=".delivery-kit/runs/$F/suite-start"
  # One with no output file, one with no exit code, and one that finds the
  # files changed.
  key; touch -t "$START" "$mark"; junit a.xml '<testcase name="a"/>'
  refuses "the TAP file does not exist" suite-record "$F" "$K" "$TAP.gone" 0
  refuses "no start is marked" suite-record "$F" "$K" "$TAP" 0
  key; touch -t "$START" "$mark"; junit a.xml '<testcase name="a"/>'
  refuses "is not a number" suite-record "$F" "$K" "$TAP" x
  refuses "no start is marked" suite-record "$F" "$K" "$TAP" 0
  key; touch -t "$START" "$mark"; junit a.xml '<testcase name="a"/>'
  printf 'x\n' >> README.md
  refuses "is not what it was when the key was taken" suite-record "$F" "$K" "$TAP" 0
  git checkout -q README.md
  refuses "no start is marked" suite-record "$F" "$K" "$TAP" 0
  [ ! -d .delivery-kit/suite-results ]
}

@test "a mark that was not written to its end starts nothing, wherever it was cut" {
  report_repo
  local e all mark=".delivery-kit/runs/$F/suite-start"
  junit a.xml '<testcase name="of a"><failure/></testcase>'
  touch -t 209901010000 build/r/a.xml
  refuses "has a date in the future" suite-key "$F"
  cp "$mark" "$BATS_TEST_TMPDIR/mark"
  [ "$(sed -n '1p;3,$p' "$mark")" = "-
build/r/a.xml
end" ] || { cat "$mark"; false; }
  junit a.xml '<testcase name="of a"><failure/></testcase>'
  all="$(wc -c < "$BATS_TEST_TMPDIR/mark" | tr -d ' ')"
  # In the last line, before it, in the path, around the id, and at the start.
  for e in $((all - 1)) $((all - 4)) $((all - 5)) $((all - 9)) $((all - 18)) $((all - 19)) 2 0; do
    # The head of macOS takes no count of 0.
    : > "$mark"
    [ "$e" -eq 0 ] || head -c "$e" "$BATS_TEST_TMPDIR/mark" > "$mark"
    touch -t "$START" "$mark"
    refuses "nothing recorded" suite-record "$F" - "$TAP" 1
    [ "$(wc -l < "$ERR" | tr -d ' ')" = 1 ] || { echo "cut at $e"; cat "$ERR"; false; }
  done
}

@test "a report folder that became a link out of the repository is not read" {
  report_repo
  key
  touch -t "$START" ".delivery-kit/runs/$F/suite-start"
  mkdir "$BATS_TEST_TMPDIR/away" build
  printf '<testsuite><testcase name="away"><failure/></testcase></testsuite>\n' > "$BATS_TEST_TMPDIR/away/a.xml"
  # Where the system makes no links there is nothing to follow.
  ln -s "$BATS_TEST_TMPDIR/away" build/r 2>/dev/null || true
  if [ -L build/r ]; then
    conf '.current_phase = "F.5"'
    refuses "the report 'build/r' leads out of the repository" suite-record "$F" "$K" "$TAP" 1
    [[ "$(cat "$ERR")" != *"failed tests"* && "$(cat "$ERR")" != *"reports kept"* ]] || { cat "$ERR"; false; }
  fi
}

# kept_in — the file the last suite-record says it kept the reports in.
kept_in() { sed -n 's/^reports kept: //p' "$ERR"; }
@test "at F.5 the reports of a run that is not green are kept whole, each time in a new file" {
  report_repo
  local i many='' first kept
  conf '.current_phase = "F.5"'
  for ((i = 1; i <= 201; i++)); do many="$many<testcase name=\"t$i\"><failure message=\"m$i\"/></testcase>"; done
  # A text that looks like the line that names a report, and no last line end.
  both() {
    junit a.xml "$many"
    printf '<testsuite errors="1"><testcase name="z"><failure>\n== build/r/a.xml\n== end\n</failure></testcase></testsuite>' > build/r/b.xml
  }
  REPORT=(both)
  ran 1
  first="$(kept_in)"
  [[ "$first" == ".delivery-kit/runs/$F/baseline-report."* ]] || { cat "$ERR"; false; }
  [ "$(grep -v '^| ' "$first")" = "== build/r/a.xml
== build/r/b.xml
== end" ] || { cat "$first"; false; }
  { sed 's/^/| /' build/r/a.xml; sed 's/^/| /' build/r/b.xml; printf '\n'; } > "$BATS_TEST_TMPDIR/want"
  grep '^| ' "$first" | cmp - "$BATS_TEST_TMPDIR/want"
  cp "$first" "$BATS_TEST_TMPDIR/first"
  # Again, now with no key: the file an older baseline names stays as it was.
  REPORT=(junit b.xml '<testcase name="z"/>')
  conf '.config.suiteReuse = "off"'
  refuses "no suite key" suite-key "$F"
  touch -t "$START" ".delivery-kit/runs/$F/suite-start"
  junit a.xml '<testcase name="a"/>'; junit b.xml '<testcase name="b"><error/></testcase>'
  refuses "nothing recorded" suite-record "$F" - "$TAP" 1
  kept="$(kept_in)"
  [[ -n "$kept" && "$kept" != "$first" ]] || { cat "$ERR"; false; }
  cmp "$first" "$BATS_TEST_TMPDIR/first"
  conf 'del(.config.suiteReuse)'
  # A command that failed though its report names no failed test.
  REPORT=(junit b.xml '<testcase name="z"/>')
  junit a.xml '<testcase name="a"/>'
  key; touch -t "$START" ".delivery-kit/runs/$F/suite-start"
  junit a.xml '<testcase name="a"/>'; junit b.xml '<testcase name="b"/>'
  runs suite-record "$F" "$K" "$TAP" 1
  [ -n "$(kept_in)" ] || { cat "$ERR"; false; }
}

@test "no report is kept of a green run, of another phase, and where none is of this run" {
  report_repo
  conf '.current_phase = "F.5"'
  key; touch -t "$START" ".delivery-kit/runs/$F/suite-start"
  junit a.xml '<testcase name="a"/>'; junit b.xml '<testcase name="b"/>'
  runs suite-record "$F" "$K" "$TAP" 0
  [ "$(cat "$OUT")" = green ]
  [ -z "$(kept_in)" ] || { cat "$ERR"; false; }
  conf '.config.suiteReuse = "off"'
  refuses "no suite key" suite-key "$F"
  touch -t "$START" ".delivery-kit/runs/$F/suite-start"
  junit a.xml '<testcase name="a"/>'; junit b.xml '<testcase name="b"/>'
  refuses "nothing recorded" suite-record "$F" - "$TAP" 0
  [[ "$(cat "$ERR")" == *"names no failed test" ]] || { cat "$ERR"; false; }
  conf 'del(.config.suiteReuse)'
  key; touch -t "$OLD" build/r/a.xml build/r/b.xml
  runs suite-record "$F" "$K" "$TAP" 1
  [[ -z "$(kept_in)" && "$(cat "$ERR")" != *"could not be kept"* ]] || { cat "$ERR"; false; }
  conf '.current_phase = "J"'
  key; touch -t "$START" ".delivery-kit/runs/$F/suite-start"
  junit a.xml '<testcase name="a"><failure/></testcase>'
  runs suite-record "$F" "$K" "$TAP" 1
  [ -z "$(kept_in)" ] || { cat "$ERR"; false; }
  for i in ".delivery-kit/runs/$F"/baseline-report.*; do [ ! -e "$i" ] || { echo "left: $i"; false; }; done
}

@test "reports that cannot be kept are not said to be, and no half of them stays" {
  report_repo
  conf '.current_phase = "F.5"'
  mktemp() { case "$*" in *baseline-report*) return 1 ;; esac; command mktemp "$@"; }
  export -f mktemp
  REPORT=(junit a.xml '<testcase name="a"><failure/></testcase>')
  ran 1
  [[ -z "$(kept_in)" && "$(cat "$ERR")" == *"the reports of this run could not be kept"* ]] || { cat "$ERR"; false; }
  unset -f mktemp
  awk() { case "$*" in *'print "== " f'*) echo half; return 1 ;; esac; command awk "$@"; }
  export -f awk
  ran 1
  [[ -z "$(kept_in)" && "$(cat "$ERR")" == *"the reports of this run could not be kept"* ]] || { cat "$ERR"; false; }
  # A report that goes away before it is copied.
  awk() { case "$*" in *'print "== " f'*) rm -f build/r/a.xml ;; esac; command awk "$@"; }
  ran 1
  [[ -z "$(kept_in)" && "$(cat "$ERR")" == *"the reports of this run could not be kept"* ]] || { cat "$ERR"; false; }
  for i in ".delivery-kit/runs/$F"/baseline-report.*; do [ ! -e "$i" ] || { echo "left: $i"; false; }; done
}

@test "a name of a failed test cannot disguise the line it stands on, in any language" {
  report_repo
  # Each character of the list, by itself: the reader writes the list as bytes.
  local want
  bad() {
    mkdir -p build/r
    { printf '<testsuite>'
      ( . "$BATS_TEST_DIRNAME/../scripts/hidden-chars.sh"
        jq -j -n "([range(128; 55296), range(57344; 65536), range(113824; 113829), range(119154; 119164)] | .[] | [.] | implode | select(test(\"$HIDDEN_CHARS\"))),
          ([917504, 917505, 921599] | .[] | [.] | implode)
          | \"<testcase name=\\\"x\" + . + \"y\\\"><failure/></testcase>\"" )
      printf '<testcase name="اختبار أول"><failure/></testcase><testcase name="テスト é 🙂"><failure/></testcase><testcase name="\351t\351"><failure/></testcase>'
      # Bytes that look like UTF-8 and are none: half a pair, too long, past the end.
      printf '<testcase name="\355\240\200"><failure/></testcase><testcase name="\340\200\200"><failure/></testcase><testcase name="\360\200\200\200"><failure/></testcase><testcase name="\364\220\200\200"><failure/></testcase></testsuite>\n'; } > build/r/a.xml
  }
  REPORT=(bad)
  ran 1
  want="$(sed -n '3,$p' "$ERR" | sort | uniq -c | sed 's/^ *//' | sort)"
  [ "$(grep -c '^x?y$' "$ERR")" -ge 100 ] || { echo "$want"; false; }
  [ "$(grep -v '^x?y$' "$ERR" | tail -n 7)" = "اختبار أول
テスト é 🙂
?t?
???
???
????
????" ] || { echo "$want"; false; }
  [ "$(wc -l < "$ERR" | tr -d ' ')" -eq "$(($(grep -c '^x?y$' "$ERR") + 9))" ] || { echo "$want"; false; }
}

@test "a red result says why, apart from the exit code, and the lookup says it again" {
  repo
  tap 'PASS all 12 tests'
  record 0
  [ "$V" = red ]
  [ "$(cat "$ERR")" = "progress.sh: this result is red: the command exited 0, and its result cannot be cited: there is no plan line, 1..N, so nothing shows that the run came to its end" ] || { cat "$ERR"; false; }
  refuses "a red result is never reused: run the suite — the command exited 0, and its result cannot be cited: there is no plan line" suite-lookup "$F"
  tap '1..1' 'not ok 1 a'
  record 1
  [ "$(cat "$ERR")" = "progress.sh: this result is red: the command exited 1, and its result says: 1 not ok" ] || { cat "$ERR"; false; }
  tap '1..1' 'ok 1 a'
  record 9
  [ "$(cat "$ERR")" = "progress.sh: this result is red: the command exited 9, and its result names no failed test" ] || { cat "$ERR"; false; }
  # A reason edited by hand prints no control character.
  jq '.why = "a\u001b[31mb\nc"' ".delivery-kit/suite-results/$K.json" > "$BATS_TEST_TMPDIR/r.json"
  cp "$BATS_TEST_TMPDIR/r.json" ".delivery-kit/suite-results/$K.json"
  refuses "run the suite — a?[31mb?c" suite-lookup "$F"
}

# --- skips --------------------------------------------------------------------

@test "suiteReuseSkips lets N, and N alone, cite J's result with skips" {
  repo
  conf '.current_phase = "J"'
  verdict_is red 0 '1..3' 'ok 1 a' 'ok 2 b # SKIP no display' 'ok 3 c'
  # Off, which is the default, it is named where a skip is all that is wrong.
  [[ "$(cat "$ERR")" == *"config.suiteReuseSkips"* ]] || { cat "$ERR"; false; }
  conf '.current_phase = "N"'
  refuses "config.suiteReuseSkips" suite-lookup "$F"
  conf '.config.suiteReuseSkips = true'
  runs suite-lookup "$F"
  [[ "$(sed -n 2p "$OUT")" == '1..3, 3 ok (1 skipped), 0 not ok, exit 0 — recorded '* ]] || { cat "$OUT"; false; }
  [[ "$(sed -n 2p "$OUT")" == *'— 1 skipped, and cited by config.suiteReuseSkips' ]] || { cat "$OUT"; false; }
  # The record itself stays red.
  [ "$(jq -r .verdict ".delivery-kit/suite-results/$K.json" | tr -d '\r')" = red ]
  refuses "never reused" suite-lookup "$F" --base
  local p
  for p in F.5 J M N.5; do
    conf ".current_phase = \"$p\""
    refuses "never reused" suite-lookup "$F"
  done
  conf '.current_phase = "N"'
  # Not a truth value: as when it is off.
  conf '.config.suiteReuseSkips = "yes"'
  refuses "never reused" suite-lookup "$F"
  # Another run's J.
  state 002-next
  jq '.current_phase = "N" | .config.suiteReuseSkips = true' .delivery-kit/runs/002-next/progress.json > "$BATS_TEST_TMPDIR/t.json"
  mv "$BATS_TEST_TMPDIR/t.json" .delivery-kit/runs/002-next/progress.json
  refuses "never reused" suite-lookup 002-next
}

# not_cited <rc> <TAP line>... — such a result of J is not cited at N.
not_cited() {
  local rc="$1"; shift
  # Off while it is recorded: the hint names the setting only then.
  conf '.current_phase = "J" | .config.suiteReuseSkips = false'
  verdict_is red "$rc" "$@" || return 1
  [[ "$(cat "$ERR")" != *"suiteReuseSkips"* ]] || { echo "the setting is named where it cannot help: $(cat "$ERR")"; return 1; }
  conf '.current_phase = "N" | .config.suiteReuseSkips = true'
  refuses "never reused" suite-lookup "$F"
}
@test "suiteReuseSkips cites no failed command, no TODO and no run of skips alone" {
  repo
  not_cited 1 '1..2' 'ok 1 a' 'ok 2 b # SKIP'
  not_cited 0 '1..2' 'ok 1 a # SKIP' 'ok 2 b # SKIP'
  not_cited 0 '1..3' 'ok 1 a' 'ok 2 b # SKIP' 'ok 3 c # TODO'
}

@test "suiteReuseSkips cites no other fault, and no result of N" {
  repo
  not_cited 0 '1..3' 'ok 1 a' 'ok 2 b # SKIP' 'not ok 3 c'
  not_cited 0 '1..2' 'ok 1 a' 'ok 2 b # SKIP' 'noise'
  not_cited 0 '1..3' 'ok 1 a' 'ok 2 b # SKIP'
  not_cited 0 '1..2' 'ok 1 a' 'ok 2 b # SKIP' '  ---' '  cut: here'
  # A result of N itself.
  conf '.current_phase = "N"'
  verdict_is red 0 '1..2' 'ok 1 a' 'ok 2 b # SKIP'
  refuses "never reused" suite-lookup "$F"
}

# edited <edit>... — no such edit of J's record of skips is cited at N.
edited() {
  local rec e
  conf '.current_phase = "J" | .config.suiteReuseSkips = true'
  verdict_is red 0 '1..2' 'ok 1 a' 'ok 2 b # SKIP' || return 1
  conf '.current_phase = "N"'
  runs suite-lookup "$F" || return 1
  rec=".delivery-kit/suite-results/$K.json"
  cp "$rec" "$BATS_TEST_TMPDIR/keep.json"
  for e in "$@"; do
    jq "$e" "$BATS_TEST_TMPDIR/keep.json" > "$rec"
    refuses "never reused" suite-lookup "$F" || { echo "for: $e"; return 1; }
  done
}
@test "suiteReuseSkips cites no result of J whose counts were edited by hand" {
  repo
  edited '.notOk = 1' '.rc = 1' '.todo = 1' '.skipped = 2' '.skipped = 0' '.ok = 1' '.nonTap = 1' '.onlySkips = false' '.skipped = "1"'
}

@test "suiteReuseSkips cites no result of J whose reason was edited by hand" {
  repo
  edited '.why = ""' '.why |= sub("1 skipped"; "1 failed")' '.why |= sub("exited 0"; "exited 1")' '.why |= sub("1 skipped"; "2 skipped")' '.phase = "N"'
}

@test "suiteReuseSkips cites no result of J whose run was edited by hand" {
  repo
  edited '.feature = ""' 'del(.feature)' '.run = ""' 'del(.run)' '.run = "2020-01-01T00:00:00Z"'
  # A record with no name is not the one asked for when no name is asked for.
  jq '.feature = ""' "$BATS_TEST_TMPDIR/keep.json" > ".delivery-kit/suite-results/$K.json"
  conf '.config.suiteReuseSkips = false'
  refuses "never reused" suite-lookup "$F"
}

@test "a green record that says why it is not green is not cited" {
  repo
  verdict_is green 0 '1..1' 'ok 1 a'
  local e rec=".delivery-kit/suite-results/$K.json"
  cp "$rec" "$BATS_TEST_TMPDIR/keep.json"
  for e in '.onlySkips = true' '.why = "x"' 'del(.onlySkips)' 'del(.why)'; do
    jq "$e" "$BATS_TEST_TMPDIR/keep.json" > "$rec"
    refuses "is red" suite-lookup "$F"
  done
}

@test "suiteReuseSkips takes a run of the same name that began at another time for another run" {
  repo
  conf '.current_phase = "J" | .config.suiteReuseSkips = true'
  verdict_is red 0 '1..2' 'ok 1 a' 'ok 2 b # SKIP'
  conf '.current_phase = "N"'
  # A run that is taken up again is the same run.
  runs init "$F"
  runs suite-lookup "$F"
  # A state file older than the timing names no run, on either side.
  cp "$SF" "$BATS_TEST_TMPDIR/keep.json"
  conf 'del(.timing.started)'
  refuses "never reused" suite-lookup "$F"
  jq '.run = ""' ".delivery-kit/suite-results/$K.json" > "$BATS_TEST_TMPDIR/r.json"
  cp ".delivery-kit/suite-results/$K.json" "$BATS_TEST_TMPDIR/keep-r.json"
  cp "$BATS_TEST_TMPDIR/r.json" ".delivery-kit/suite-results/$K.json"
  refuses "never reused" suite-lookup "$F"
  cp "$BATS_TEST_TMPDIR/keep-r.json" ".delivery-kit/suite-results/$K.json"
  cp "$BATS_TEST_TMPDIR/keep.json" "$SF"
  runs suite-lookup "$F"
  conf '.timing.started = "2020-01-01T00:00:00Z"'
  refuses "never reused" suite-lookup "$F"
}

@test "suiteReuseSkips reads the skips of a report as it reads those of TAP" {
  report_repo
  conf '.config.suiteReuseSkips = true | .current_phase = "J"'
  REPORT=(junit a.xml '<testcase name="a"/>' '<testcase name="b"><skipped/></testcase>')
  ran 0
  [ "$V" = red ]
  conf '.current_phase = "N"'
  runs suite-lookup "$F"
  [[ "$(sed -n 2p "$OUT")" == '1..2, 2 ok (1 skipped), '* ]] || { cat "$OUT"; false; }
  # Skips alone are no result, and the setting is not named for them.
  conf '.config.suiteReuseSkips = false | .current_phase = "J"'
  REPORT=(junit a.xml '<testcase name="b"><skipped/></testcase>')
  ran 0
  [[ "$V" = red && "$(cat "$ERR")" != *suiteReuseSkips* ]] || { cat "$ERR"; false; }
  # A report that is not there is a fault beside the skips.
  conf '.config.testReport = ["build/r/a.xml", "build/r/gone.xml"]'
  REPORT=(junit a.xml '<testcase name="a"/>' '<testcase name="b"><skipped/></testcase>')
  ran 0
  [ "$(jq -c '[.skipped, .onlySkips]' ".delivery-kit/suite-results/$K.json" | tr -d '\r')" = '[1,false]' ]
}

@test "a red record counts the tests of a group that failed, and not the group" {
  repo
  verdict_is red 1 'TAP version 13' 'not ok 1 - g {' '    ok 1 - a' '    not ok 2 - b' '    1..2' '}' '1..1'
  [ "$(jq -c '[.plan, .ok]' ".delivery-kit/suite-results/$K.json" | tr -d '\r')" = '[2,1]' ] || { cat ".delivery-kit/suite-results/$K.json"; false; }
}

@test "--base passes over no red result of these exact files" {
  # Before 1.15.0 the green result of the base files was cited over it.
  repo
  local spec=specs/001-demo
  verdict_is green 0 '1..1' 'ok 1 a'
  mkdir -p "$spec"
  printf '# spec\n' > "$spec/spec.md"
  conf ".artifacts.spec = \"$spec/spec.md\""
  runs suite-lookup "$F" --base
  verdict_is red 1 '1..1' 'not ok 1 a'
  refuses "is red, and a red result is never reused" suite-lookup "$F" --base
  # A record that says nothing of these files stands in no one's way.
  printf 'broken\n' > ".delivery-kit/suite-results/$K.json"
  runs suite-lookup "$F" --base
}
