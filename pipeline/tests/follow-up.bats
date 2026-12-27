#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

# Suite for the follow-up: work on the pull request of a run that has ended. It
# starts only where the branch, origin and the pull request agree, keeps a
# record of its own, and pushes once, after a yes for one commit.
#
# gh is a stub in every test here, and origin a folder: nothing leaves the
# machine.

load ../../tests/helper

setup() {
  PROG="$ROOT/pipeline/scripts/progress.sh"
  WORK="$BATS_TEST_TMPDIR/work"
  mkdir -p "$WORK" "$BATS_TEST_TMPDIR/home" "$BATS_TEST_TMPDIR/bin"
  cd "$WORK" || return 1
  export HOME="$BATS_TEST_TMPDIR/home" XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/home/.config"
  export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$BATS_TEST_TMPDIR/home/.gitconfig"
  export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.invalid
  export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.invalid
  unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
  export CLAUDE_CODE_SESSION_ID=me
  F=001-demo
  RUN=".delivery-kit/runs/$F"
  SF="$RUN/progress.json"
  LOCK=.delivery-kit/lock
  PR=https://github.com/acme/app/pull/12
  ORIGIN="$BATS_TEST_TMPDIR/origin.git"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

p() { bash "$PROG" "$@" > "$BATS_TEST_TMPDIR/said" 2>&1 || { echo "refused: $*"; cat "$BATS_TEST_TMPDIR/said"; return 1; }; }

# edit <jq program> — the state file as an older release or a crash left it.
edit() { jq "$1" "$SF" > "$BATS_TEST_TMPDIR/edited" && cp "$BATS_TEST_TMPDIR/edited" "$SF"; }

# is <jq filter> <expected, compact JSON> — of the state file.
is() {
  local got
  got="$(jq -c "$1" "$SF" | tr -d '\r')"
  [ "$got" = "$2" ] || { echo "$1 is $got, expected $2"; return 1; }
}

# github <state> <may push> [<head of the pull request>] — what gh answers.
github() {
  jq -n --arg s "$1" --arg h "${3:-$(git rev-parse HEAD)}" --arg b "${4:-$F}" \
    '{state: $s, merged: false, head: {ref: $b, sha: $h, repo: {full_name: "acme/app"}}}' > "$BATS_TEST_TMPDIR/pull.json"
  printf '{"permissions":{"push":%s}}\n' "$2" > "$BATS_TEST_TMPDIR/repo.json"
  cat > "$BATS_TEST_TMPDIR/bin/gh" <<G
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$BATS_TEST_TMPDIR/gh-asked"
case "\$*" in
  *repos/acme/app/pulls/12) cat "$BATS_TEST_TMPDIR/pull.json" ;;
  *repos/acme/app) cat "$BATS_TEST_TMPDIR/repo.json" ;;
  *check-runs*) printf '%s\n' '{"check_runs":[{"name":"build","status":"in_progress","conclusion":null}]}' ;;
  */status*) printf '%s\n' '{"statuses":[]}' ;;
  *) exit 1 ;;
esac
G
  chmod +x "$BATS_TEST_TMPDIR/bin/gh"
}

# ended — a run that reached DONE, with its pull request open and its commits
# pushed.
ended() {
  git init -q .
  git symbolic-ref HEAD refs/heads/main
  git config commit.gpgsign false
  git config core.autocrlf false
  printf 'base\n' > a.txt
  printf '.delivery-kit/\n' > .gitignore
  git add a.txt .gitignore
  git commit -q -m base
  git init -q --bare "$ORIGIN"
  git remote add origin "$ORIGIN"
  git push -q origin main
  git checkout -q -b "$F"
  p init "$F" "$F" main other
  p lock-take "$F" me
  p state-set "$F" config '{"testCommand":"run-the-suite","codeRoots":["."]}'
  printf 'feature\n' >> a.txt
  git commit -q -a -m feature
  p record-branch "$F"
  git push -q origin "$F"
  p pull-request "$F" "$PR"
  p phase-start "$F" DONE
  p lock-release "$F"
  github open true
}

# fix <word> — one more change, committed the way M and N commit.
fix() {
  printf '%s\n' "$1" >> a.txt
  printf 'fix: %s\n' "$1" > "$RUN/msg.txt"
  p remainder-commit "$F" "$RUN/msg.txt"
  # GitHub says of the pull request what origin holds.
  github open true "$(git ls-remote "$ORIGIN" "refs/heads/$F" | cut -f 1)"
}

# no <words> <command...> — it is refused with those words, and the state file
# and the lock are as they were.
no() {
  local words="$1"
  shift
  cp "$SF" "$BATS_TEST_TMPDIR/before.json"
  rm -f "$BATS_TEST_TMPDIR/lock"
  if [ -e "$LOCK" ]; then cp "$LOCK" "$BATS_TEST_TMPDIR/lock"; fi
  run bash "$PROG" "$@"
  [ "$status" -eq 1 ] || { echo "status $status: $*"; echo "$output"; return 1; }
  [[ "$output" == *"$words"* ]] || { echo "not said: $words"; echo "$output"; return 1; }
  cmp "$SF" "$BATS_TEST_TMPDIR/before.json" || return 1
  if [ -e "$LOCK" ]; then cmp "$LOCK" "$BATS_TEST_TMPDIR/lock"; else [ ! -e "$BATS_TEST_TMPDIR/lock" ]; fi
}

# word <the output of a start that asks> — what --accept takes: it stands for
# all that was shown.
word() { printf '%s\n' "$1" | tr -d '\r' | sed -n 's/.*--accept \([0-9a-f][0-9a-f]*\)$/\1/p'; }

# tested — step 4 for the commit that is here: the suite and the analyzer.
tested() {
  local key
  key="$(bash "$PROG" suite-key "$F" 2> /dev/null)" || key=-
  printf '1..2\nok 1 a\nok 2 b\n' > "$RUN/suite.tap"
  bash "$PROG" suite-record "$F" "$key" "$RUN/suite.tap" 0 > "$BATS_TEST_TMPDIR/said" 2>&1 || [ "$key" = - ]
  p evidence "$F" analyzer passed
}

# mirror — a second place that a push to origin goes to, at the same commit.
mirror() {
  MIRROR="$BATS_TEST_TMPDIR/mirror.git"
  cp -R "$ORIGIN" "$MIRROR"
  git remote set-url --add --push origin "$ORIGIN"
  git remote set-url --add --push origin "$MIRROR"
}

# meanwhile <place> — what stands on standard input is run once, right after git
# has asked that place what it holds: another session, in the middle of a command.
meanwhile() {
  local real
  real="$(command -v git)"
  cat > "$BATS_TEST_TMPDIR/meanwhile.sh"
  cat > "$BATS_TEST_TMPDIR/bin/git" <<G
#!/usr/bin/env bash
"$real" "\$@"
rc=\$?
case "\$*" in
  *ls-remote*$1*)
    if [ ! -e "$BATS_TEST_TMPDIR/meanwhile" ]; then
      : > "$BATS_TEST_TMPDIR/meanwhile"
      bash "$BATS_TEST_TMPDIR/meanwhile.sh" > "$BATS_TEST_TMPDIR/first" 2>&1
    fi ;;
esac
exit "\$rc"
G
  chmod +x "$BATS_TEST_TMPDIR/bin/git"
}

# --- the start --------------------------------------------------------------------

@test "a follow-up opens a record of its own and holds the lock as a live run does" {
  local head
  ended
  head="$(git rev-parse HEAD)"
  cp "$SF" "$BATS_TEST_TMPDIR/run.json"
  run bash "$PROG" follow-up-start "$F" me
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = "Follow-up 1 of $F is open: $PR, branch $F of acme/app, at ${head:0:12}." ] || { echo "$output"; false; }
  is '.followUps | map([.id, .step, .remoteHead, .approved, .ended])' "[[1,\"fixing\",\"$head\",null,null]]"
  # The run itself is as it was.
  is 'del(.followUps)' "$(jq -c . "$BATS_TEST_TMPDIR/run.json" | tr -d '\r')"
  [ "$(jq -r '[.feature, .session] | join(" ")' "$LOCK" | tr -d '\r')" = "$F me" ]
  [ ! -e "$LOCK.lock" ] && [ ! -e "$SF.lock" ]
  # Another run does not take the lock over, as it would from a run that is done.
  p init 002-other other main other
  run env CLAUDE_CODE_SESSION_ID=you bash "$PROG" lock-take 002-other you
  [ "$status" -eq 1 ]
  [[ "$output" == *"locked by a live run"* ]] || { echo "$output"; false; }
  [ "$(bash "$PROG" board 002-other | jq -c '.lock | [.holder_run, .stale]' | tr -d '\r')" = '["follow-up",false]' ]
}

@test "a follow-up starts only where the branch, origin and the pull request are one" {
  local head old
  ended
  head="$(git rev-parse HEAD)" old="$(git rev-parse HEAD~1)"
  edit '.current_phase = "N"'
  no 'has not reached its end' follow-up-start "$F" me
  edit '.current_phase = "DONE"'
  no 'a session id' follow-up-start "$F"
  github closed true
  no 'is not open' follow-up-start "$F" me
  github open false
  no 'may not push' follow-up-start "$F" me
  github open null
  no 'did not say' follow-up-start "$F" me
  github open true "$head" another
  no 'another branch' follow-up-start "$F" me
  github open true "$old"
  no 'are not one' follow-up-start "$F" me
  rm "$BATS_TEST_TMPDIR/pull.json"
  no 'could not be read' follow-up-start "$F" me
  github open true
  printf 'mine\n' > new.txt
  no 'new.txt' follow-up-start "$F" me
  rm new.txt
  git checkout -q main
  no "is not on the run's branch" follow-up-start "$F" me
  git checkout -q "$F"
  # A commit only here, and one only there.
  git commit -q --allow-empty -m here
  no 'are not one' follow-up-start "$F" me
  git push -q origin "$F"
  git reset -q --hard HEAD~1
  no 'are not one' follow-up-start "$F" me
  mv "$ORIGIN" "$ORIGIN.gone"
  no 'could not be asked' follow-up-start "$F" me
}

@test "commits that the run did not push are shown, and need the person's word" {
  local head yes
  ended
  printf 'by hand\n' >> a.txt
  git commit -q -a -m 'a commit by hand'
  git push -q origin "$F"
  head="$(git rev-parse HEAD)"
  github open true
  cp "$SF" "$BATS_TEST_TMPDIR/run.json"
  run bash "$PROG" follow-up-start "$F" me
  [ "$status" -eq 3 ] || { echo "status $status: $output"; false; }
  [[ "$output" == *"${head:0:12} a commit by hand"* ]] || { echo "$output"; false; }
  [[ "$output" != *' feature'* ]] || { echo 'a commit of the run is shown as one that is not'; false; }
  cmp "$SF" "$BATS_TEST_TMPDIR/run.json"
  [ ! -e "$LOCK" ]
  yes="$(word "$output")"
  [ -n "$yes" ] || { echo "$output"; false; }
  # A yes for what was shown is no yes for what is there by now.
  cp -R "$ORIGIN" "$BATS_TEST_TMPDIR/copy.git"
  git remote set-url origin "$BATS_TEST_TMPDIR/copy.git"
  run bash "$PROG" follow-up-start "$F" me --accept "$yes"
  [ "$status" -eq 3 ] || { echo "status $status: $output"; false; }
  [[ "$output" == 'What is there is another now than the yes was for.'* && "$output" == *'origin pushes to another place'* ]] || { echo "$output"; false; }
  [ "$(word "$output")" != "$yes" ]
  git remote set-url origin "$ORIGIN"
  run bash "$PROG" follow-up-start "$F" me --accept "$head"
  [ "$status" -eq 3 ] || { echo "status $status: $output"; false; }
  cmp "$SF" "$BATS_TEST_TMPDIR/run.json"
  p follow-up-start "$F" me --accept "$yes"
  is '.followUps[0] | [.accepted, .remoteHead]' "[\"$head\",\"$head\"]"
}

@test "a run with no recorded push takes the address of its pull request, and the same word" {
  local head
  ended
  head="$(git rev-parse HEAD)"
  edit 'del(.pullRequest) | .pr_url = ""'
  no 'no pull request is recorded' follow-up-start "$F" me
  no 'the address of a pull request is' follow-up-start "$F" me --pull-request https://evil.example/acme/app/pull/12
  run bash "$PROG" follow-up-start "$F" me --pull-request "$PR"
  [ "$status" -eq 3 ] || { echo "status $status: $output"; false; }
  [[ "$output" == *'recorded no push'* && "$output" == *"origin pushes to: $(git remote get-url origin | tr -d '\r')"* ]] || { echo "$output"; false; }
  p follow-up-start "$F" me --pull-request "$PR" --accept "$(word "$output")"
  no 'is of another pull request' follow-up-start "$F" me --pull-request https://github.com/acme/app/pull/13
  is '.followUps[0].pullRequest | [.address, .number, .repository, .home, .branch]' "[\"$PR\",12,\"acme/app\",\"acme/app\",\"$F\"]"
}

@test "a push address that is another than the run's needs the person's word" {
  local head
  ended
  head="$(git rev-parse HEAD)"
  cp -R "$ORIGIN" "$BATS_TEST_TMPDIR/copy.git"
  git remote set-url origin "$BATS_TEST_TMPDIR/copy.git"
  run bash "$PROG" follow-up-start "$F" me
  [ "$status" -eq 3 ] || { echo "status $status: $output"; false; }
  [[ "$output" == *"origin pushes to another place than the one the run pushed to: $(git remote get-url origin | tr -d '\r')"* ]] || { echo "$output"; false; }
}

@test "the address the run recorded, given again, asks nothing" {
  ended
  p follow-up-start "$F" me --pull-request "$PR"
}

# --- while it is open ---------------------------------------------------------------

@test "while a follow-up is open no phase starts, and the run's own records stay" {
  local before
  ended
  edit '.completed_phases += ["M"] | .artifacts.spec = "a.txt"'
  printf 'run result\n' > "$RUN/last-suite.json"
  p follow-up-start "$F" me
  before="$(jq -c 'del(.followUps)' "$SF")"
  no 'a follow-up of this run is open' phase-start "$F" preflight
  no 'a follow-up of this run is open' phase-start "$F" N
  no 'a follow-up of this run is open' phase-start "$F" DONE
  no 'a follow-up of this run is open' phase-done "$F" DONE
  no 'a follow-up of this run is open' phase-done "$F" N
  no 'a follow-up of this run is open' from-validate "$F" M
  no 'a follow-up of this run is open' from-validate "$F" D
  no 'a follow-up of this run is open' abandon "$F"
  # A question is no question of the run's: its notice is shown, no clock runs.
  run bash "$PROG" question "$F" shown push
  [ "$status" -eq 0 ]
  p evidence "$F" analyzer passed
  p evidence "$F" runtime skipped 'nothing to run'
  [ "$(jq -c 'del(.followUps)' "$SF")" = "$before" ] || { echo 'the record of the run changed'; false; }
  is '.followUps[0].evidence | map_values([.outcome, .why])' '{"analyzer":["passed",null],"runtime":["skipped","nothing to run"]}'
  # The suite of a follow-up has its own result.
  key="$(bash "$PROG" suite-key "$F")"
  printf '1..1\nok 1 a\n' > "$RUN/suite.tap"
  p suite-record "$F" "$key" "$RUN/suite.tap" 0
  [ "$(cat "$RUN/last-suite.json")" = 'run result' ]
  [ "$(jq -c '[.status, .verdict, .ok]' "$RUN/follow-up-1-suite.json" | tr -d '\r')" = '["done","green",1]' ]
}

@test "a second session is refused while a follow-up works, and changes nothing" {
  asked
  export CLAUDE_CODE_SESSION_ID=you
  # The yes of the first session must stay: a start clears an earlier one.
  no 'locked by a live run' follow-up-start "$F" you
  no 'another session' follow-up-approve "$F" "$(git rev-parse HEAD)"
  no 'another session' follow-up-finish "$F"
}

@test "a follow-up is refused while another run holds the repository, and none is left open" {
  ended
  p init 002-other other main other
  p lock-take 002-other me
  no 'locked by a live run' follow-up-start "$F" me
  is '.followUps' null
}

@test "pre-flight counts a run with an open follow-up as ended" {
  ended
  p follow-up-start "$F" me
  run --separate-stderr bash "$ROOT/pipeline/scripts/preflight.sh"
  [ "$(printf '%s' "$output" | jq -c '.tree | [.runsLive, .liveRuns, .unreadableRuns]' | tr -d '\r')" = '[false,[],[]]' ] || { echo "$output $stderr"; false; }
}

# --- what is shown, and the yes -----------------------------------------------------

@test "follow-up-show says what goes, where it goes, and what was made sure of" {
  local one two
  ended
  p follow-up-start "$F" me
  run bash "$PROG" follow-up-show "$F"
  [[ "$output" == *$'\nCommits: none.\n'* ]] || { echo "$output"; false; }
  fix one
  one="$(git rev-parse HEAD)"
  printf 'x\n' > 'ملف.txt'
  printf 'fix: two\n' > "$RUN/msg.txt"
  p remainder-commit "$F" "$RUN/msg.txt" --include-outside
  two="$(git rev-parse HEAD)"
  run bash "$PROG" follow-up-show "$F"
  [ "${lines[${#lines[@]}-1]}" = "No yes is taken yet: the full suite and the analyzer have no result for this commit. Do both for it, and record them." ] || { echo "$output"; false; }
  key="$(bash "$PROG" suite-key "$F")"
  printf '1..2\nok 1 a\nok 2 b\n' > "$RUN/suite.tap"
  p suite-record "$F" "$key" "$RUN/suite.tap" 0
  p evidence "$F" analyzer failed 'one warning is left'
  run bash "$PROG" follow-up-show "$F"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  diff <(printf '%s\n' "$output") - <<SHOWN
Follow-up: 1 of $F, open.
Pull request: $PR
Goes to: branch $F of acme/app, where origin pushes to: $(git remote get-url origin | tr -d '\r')
That is not plainly acme/app on GitHub: look at it before you say yes.
Commits: 2, not pushed.
  ${one:0:12} fix: one
    M a.txt
  ${two:0:12} fix: two
    A ملف.txt
Full suite: passed, 2 of 2 tests. It is of the files as they are now.
Analyzer: failed: one warning is left. It is of the files as they are now.
Runtime check: not recorded.
A yes is for commit $two.
SHOWN
  # A change after the checks is named, and so is what no commit holds.
  printf 'later\n' >> a.txt
  run bash "$PROG" follow-up-show "$F" --ci
  [[ "$output" == *$'\nNot committed: 1 file: a.txt\n'* ]] || { echo "$output"; false; }
  [[ "$output" == *$'\nFull suite: passed, 2 of 2 tests. The files are not the same now.\n'* ]] || { echo "$output"; false; }
  [[ "$output" == *$'\nAnalyzer: failed: one warning is left. The files are not the same now.\n'* ]] || { echo "$output"; false; }
  [ "${lines[${#lines[@]}-1]}" = 'No yes is taken yet: files here are in no commit.' ] || { echo "$output"; false; }
  [[ "$output" == *$'\nCI: pending for that commit: 1 of 1 checks has not ended.'* ]] || { echo "$output"; false; }
}

@test "the places a push goes to are shown, with no password in them" {
  local is at shows
  ended
  p follow-up-start "$F" me
  while IFS=' ' read -r is at shows; do
    [ -n "$at" ] || continue
    git remote set-url --push origin "$at"
    run bash "$PROG" follow-up-show "$F"
    [[ "$output" == *$'\n'"Goes to: branch $F of acme/app, where origin pushes to: $shows"$'\n'* ]] || { echo "$at"; echo "$output"; false; }
    [[ "$output" != *hidden* ]] || { echo 'a password is shown'; echo "$output"; false; }
    case "$is" in
      plain) [[ "$output" != *'not plainly'* ]] || { echo "$at"; echo "$output"; false; } ;;
      *) [[ "$output" == *'not plainly acme/app on GitHub'* ]] || { echo "$at"; echo "$output"; false; } ;;
    esac
  done <<'PLACES'
plain https://me:hidden@github.com/acme/app.git github.com/acme/app.git
plain https://hi@hidden@github.com/acme/app.git github.com/acme/app.git
plain git@GitHub.com:Acme/App GitHub.com:Acme/App
plain git@github.com:acme/app.git github.com:acme/app.git
other https://github.com/acme/app.git?t=hidden github.com/acme/app.git
other ssh://git@github.com:22/other/app.git github.com:22/other/app.git
other https://example.invalid/github.com/acme/app.git example.invalid/github.com/acme/app.git
other http://github.com/acme/app.git http://github.com/acme/app.git
other x::https://me:hidden@github.com/acme/app.git x::https://github.com/acme/app.git
other https://example.invalid#@github.com/acme/app.git an address with an @ in its path, which is not shown
other https://example.invalid?t=hidden/acme/app.git example.invalid
other https://me:hid/den@hidden@github.com/acme/app an address with an @ in its path, which is not shown
PLACES
  # A second place is named beside the first.
  git remote set-url --push origin https://github.com/acme/app.git
  git remote set-url --add --push origin https://example.invalid/mirror.git
  run bash "$PROG" follow-up-show "$F"
  [[ "$output" == *'pushes to: github.com/acme/app.git and example.invalid/mirror.git'* && "$output" == *'not plainly'* ]] || { echo "$output"; false; }
}

@test "a merge is shown as one, with every file it brings in" {
  ended
  p follow-up-start "$F" me
  git checkout -q -b side HEAD~1
  printf 'x\n' > side-one.txt
  git add side-one.txt
  git commit -q -m 'from the side'
  printf 'x\n' > side-two.txt
  git add side-two.txt
  git commit -q -m 'more from the side'
  git checkout -q "$F"
  git merge -q --no-ff -m 'bring the side in' side
  run bash "$PROG" follow-up-show "$F"
  [[ "$output" == *$'\nCommits: 1, not pushed, and 2 that came in with a merge.\n'* ]] || { echo "$output"; false; }
  [[ "$output" == *"$(git rev-parse HEAD | cut -c1-12) bring the side in (a merge)"$'\n    A side-one.txt\n    A side-two.txt\n'* ]] || { echo "$output"; false; }
  # The push takes them along too: a file one of them adds and another takes
  # away again is in no list of the merge.
  [[ "$output" == *$'\nCame in with a merge, and on no branch that origin is known to have:\n'"  $(git rev-parse side~1 | cut -c1-12) from the side"$'\n    A side-one.txt\n'"  $(git rev-parse side | cut -c1-12) more from the side"$'\n    A side-two.txt\n'* ]] || { echo "$output"; false; }
  [ "$(printf '%s\n' "$output" | grep -c 'bring the side in')" -eq 1 ] || { echo "$output"; false; }
  # Those that origin has already are counted, and not listed.
  git push -q origin side
  run bash "$PROG" follow-up-show "$F"
  [[ "$output" == *'and 2 that came in with a merge.'* && "$output" != *'more from the side'* ]] || { echo "$output"; false; }
}

@test "another branch that is checked out is not shown as the follow-up's" {
  local head
  ended
  p follow-up-start "$F" me
  fix one
  head="$(git rev-parse HEAD)"
  git checkout -q -b elsewhere
  git commit -q --allow-empty -m 'not of this one'
  run bash "$PROG" follow-up-show "$F"
  [[ "$output" == *$'\nCommits: 1, not pushed.\n'* && "$output" == *'fix: one'* && "$output" != *'not of this one'* ]] || { echo "$output"; false; }
  [ "${lines[${#lines[@]}-1]}" = "No yes is taken yet: this checkout is not on the run's branch." ] || { echo "$output"; false; }
  p follow-up-finish "$F" --keep
  is '.followUps[0] | [.outcome, .endHead]' "[\"kept\",\"$head\"]"
}

@test "no setting of git changes what is shown" {
  local sub="$BATS_TEST_TMPDIR/sub"
  ended
  git init -q "$sub"
  git -C "$sub" commit -q --allow-empty -m a
  p follow-up-start "$F" me
  git -c protocol.file.allow=always submodule --quiet add "$sub" part > /dev/null 2>&1
  git config -f .gitmodules submodule.part.ignore all
  git add .gitmodules part
  git commit -q -m 'a part'
  git -C part commit -q --allow-empty -m b
  # That setting, which comes with the repository, hides it from a plain add too.
  git update-index --cacheinfo "160000,$(git -C part rev-parse HEAD),part"
  git commit -q -m 'move the part'
  run bash "$PROG" follow-up-show "$F"
  [[ "$output" == *$' move the part\n    M part\n'* ]] || { echo "$output"; false; }
  # Lines about a signature are no commits.
  cat > "$BATS_TEST_TMPDIR/bin/gpg" <<'G'
#!/usr/bin/env bash
case "$*" in
  *--verify*) echo 'gpg: a line about a signature' >&2; exit 1 ;;
  *) echo '[GNUPG:] SIG_CREATED ' >&2; printf -- '-----BEGIN PGP SIGNATURE-----\n\nx\n-----END PGP SIGNATURE-----\n' ;;
esac
G
  chmod +x "$BATS_TEST_TMPDIR/bin/gpg"
  git config gpg.program "$BATS_TEST_TMPDIR/bin/gpg"
  git config log.showSignature true
  git commit -q -S --allow-empty -m signed
  [[ "$(git log -1 --format=%s)" == *'a line about a signature'* ]] || { echo 'the stub signs nothing'; false; }
  run bash "$PROG" follow-up-show "$F"
  [[ "$output" == *' signed'* && "$output" != *'about a signature'* ]] || { echo "$output"; false; }
  p lock-release "$F"
  run bash "$PROG" follow-up-start "$F" me
  [ "$status" -eq 3 ]
  [[ "$output" == *' signed'* && "$output" != *'about a signature'* ]] || { echo "$output"; false; }
}

@test "a yes is for one commit, on a clean tree, over the head it was asked about" {
  local head
  ended
  p follow-up-start "$F" me
  no 'nothing to push' follow-up-approve "$F" "$(git rev-parse HEAD)"
  fix one
  head="$(git rev-parse HEAD)"
  no 'usage' follow-up-approve "$F"
  no 'is not the commit' follow-up-approve "$F" "${head:0:12}"
  no 'is not the commit' follow-up-approve "$F" "$(git rev-parse HEAD~1)"
  printf 'later\n' >> a.txt
  no 'a.txt' follow-up-approve "$F" "$head"
  git checkout -q a.txt
  no 'the full suite and the analyzer have no result for this commit' follow-up-approve "$F" "$head"
  p evidence "$F" analyzer failed 'one warning is left'
  no 'the full suite has no result for this commit' follow-up-approve "$F" "$head"
  tested
  # Another place is no place that was shown.
  cp -R "$ORIGIN" "$BATS_TEST_TMPDIR/copy.git"
  git remote set-url origin "$BATS_TEST_TMPDIR/copy.git"
  no 'origin pushes to another place' follow-up-approve "$F" "$head"
  run bash "$PROG" follow-up-show "$F"
  [ "${lines[${#lines[@]}-1]}" = 'No yes is taken yet: origin pushes to another place than when this follow-up began.' ] || { echo "$output"; false; }
  git remote set-url origin "$ORIGIN"
  # A commit made after the tests is another one, with the same files too.
  git commit -q --allow-empty -m empty
  no 'have no result for this commit' follow-up-approve "$F" "$(git rev-parse HEAD)"
  git reset -q --hard "$head"
  p follow-up-approve "$F" "$head"
  is '.followUps[0] | [.step, .approved.head, .approved.remoteHead]' "[\"approved\",\"$head\",\"$(git rev-parse HEAD~1)\"]"
}

# asked — a follow-up with one fix and the yes for it.
asked() {
  ended
  p follow-up-start "$F" me
  fix one
  tested
  p follow-up-approve "$F" "$(git rev-parse HEAD)"
}

@test "with no suite and no analyzer the yes needs the word that there is none" {
  ended
  edit '.gates.B.testCommand = "none" | .config.testCommand = null'
  p follow-up-start "$F" me
  fix one
  no 'the analyzer has no result for this commit' follow-up-approve "$F" "$(git rev-parse HEAD)"
  p evidence "$F" analyzer skipped 'none is set'
  p follow-up-approve "$F" "$(git rev-parse HEAD)"
}

@test "a file that the suite leaves behind does not take its result away" {
  local key
  ended
  p follow-up-start "$F" me
  fix one
  key="$(bash "$PROG" suite-key "$F" 2> /dev/null)"
  printf 'x\n' > left-by-a-test.txt
  printf '1..1\nok 1 a\n' > "$RUN/suite.tap"
  bash "$PROG" suite-record "$F" "$key" "$RUN/suite.tap" 0 > "$BATS_TEST_TMPDIR/said" 2>&1 || true
  no 'left-by-a-test.txt' follow-up-approve "$F" "$(git rev-parse HEAD)"
  rm left-by-a-test.txt
  no 'the analyzer has no result for this commit' follow-up-approve "$F" "$(git rev-parse HEAD)"
  p evidence "$F" analyzer passed
  run bash "$PROG" follow-up-show "$F"
  [[ "$output" == *$'\nFull suite: passed, 1 of 1 tests. It is of the files as they are now.\n'* ]] || { echo "$output"; false; }
  p follow-up-approve "$F" "$(git rev-parse HEAD)"
}

@test "a suite that changed a file of the project says so where its result is shown" {
  local key
  ended
  p follow-up-start "$F" me
  fix one
  key="$(bash "$PROG" suite-key "$F" 2> /dev/null)"
  printf 'rewritten by a test\n' >> a.txt
  printf '1..1\nok 1 a\n' > "$RUN/suite.tap"
  bash "$PROG" suite-record "$F" "$key" "$RUN/suite.tap" 0 > "$BATS_TEST_TMPDIR/said" 2>&1 || true
  no 'a.txt' follow-up-approve "$F" "$(git rev-parse HEAD)"
  git checkout -q a.txt
  p evidence "$F" analyzer passed
  run bash "$PROG" follow-up-show "$F"
  [[ "$output" == *$'\nFull suite: '*'is not known. Files of the project changed while it ran, and it began on this commit.'$'\n'* ]] || { echo "$output"; false; }
  [ "${lines[${#lines[@]}-1]}" = "A yes is for commit $(git rev-parse HEAD)." ] || { echo "$output"; false; }
  # The next run, which changes nothing, says no such thing.
  tested
  run bash "$PROG" follow-up-show "$F"
  [[ "$output" == *$'\nFull suite: '*'It is of the files as they are now.'$'\n'* ]] || { echo "$output"; false; }
}

@test "a submodule that moved here and in no commit is a change, whatever .gitmodules hides" {
  ended
  git init -q sub
  git -C sub commit -q --allow-empty -m one
  printf '[submodule "sub"]\n\tpath = sub\n\turl = ../sub\n\tignore = all\n' > .gitmodules
  git add .gitmodules sub 2> /dev/null
  git commit -q -m 'add a submodule'
  git -C sub commit -q --allow-empty -m two
  git push -q origin "$F"
  p lock-take "$F" me
  p record-branch "$F"
  p pull-request "$F"
  p lock-release "$F"
  github open true
  no '1 file: sub' follow-up-start "$F" me
  git -C sub reset -q --hard HEAD~1
  # What is loose inside it is the person's to hide.
  printf 'built\n' > sub/built.o
  p follow-up-start "$F" me
  # A new file beside it does not hide that it moved.
  git -C sub commit -q --allow-empty -m three
  printf 'left\n' > left.txt
  run bash "$PROG" follow-up-show "$F"
  [[ "$output" == *$'\nNot committed: 2 files: left.txt, sub\n'* ]] || { echo "$output"; false; }
}

@test "a suite that began on files in no commit, or saw a commit come, is of no commit" {
  local key
  ended
  p follow-up-start "$F" me
  fix one
  printf 'more\n' >> a.txt
  key="$(bash "$PROG" suite-key "$F" 2> /dev/null)" || key=-
  git checkout -q a.txt
  printf '1..1\nok 1 a\n' > "$RUN/suite.tap"
  bash "$PROG" suite-record "$F" "$key" "$RUN/suite.tap" 0 > "$BATS_TEST_TMPDIR/said" 2>&1 || true
  p evidence "$F" analyzer passed
  no 'the full suite has no result for this commit' follow-up-approve "$F" "$(git rev-parse HEAD)"
  key="$(bash "$PROG" suite-key "$F" 2> /dev/null)" || key=-
  fix two
  bash "$PROG" suite-record "$F" "$key" "$RUN/suite.tap" 0 > "$BATS_TEST_TMPDIR/said" 2>&1 || true
  p evidence "$F" analyzer passed
  no 'the full suite has no result for this commit' follow-up-approve "$F" "$(git rev-parse HEAD)"
}

@test "a result that is cited is of the commit it was cited at" {
  ended
  edit '.config.suiteReuse = "files"'
  p follow-up-start "$F" me
  fix one
  tested
  git commit -q --allow-empty -m empty
  no 'the full suite and the analyzer have no result for this commit' follow-up-approve "$F" "$(git rev-parse HEAD)"
  p suite-lookup "$F" --cite
  no 'the analyzer has no result for this commit' follow-up-approve "$F" "$(git rev-parse HEAD)"
  p evidence "$F" analyzer passed
  p follow-up-approve "$F" "$(git rev-parse HEAD)"
}

@test "where git cannot tell the files apart, a result is of the commit it was made at" {
  ended
  git update-index --skip-worktree .gitignore
  p follow-up-start "$F" me
  fix one
  printf 'later\n' >> a.txt
  tested
  git checkout -q a.txt
  # That result was of a change that is in no commit.
  no 'have no result for this commit' follow-up-approve "$F" "$(git rev-parse HEAD)"
  # So is one of a run that began on it, put back before the end.
  printf 'later\n' >> a.txt
  bash "$PROG" suite-key "$F" > /dev/null 2>&1 || true
  git checkout -q a.txt
  bash "$PROG" suite-record "$F" - "$RUN/suite.tap" 0 > /dev/null 2>&1 || true
  p evidence "$F" analyzer passed
  no 'the full suite has no result for this commit' follow-up-approve "$F" "$(git rev-parse HEAD)"
  tested
  p follow-up-approve "$F" "$(git rev-parse HEAD)"
  # A yes to a change that cannot be told from the next one is no yes.
  p lock-release "$F"
  printf 'half\n' >> a.txt
  no 'cannot be told apart' follow-up-start "$F" me
}

@test "the push is one command for that commit and that branch, and takes no tag along" {
  local head said
  asked
  head="$(git rev-parse HEAD)"
  # A setting that would push a tag, which can start a release.
  git config push.followTags true
  git tag -a v9 -m v9
  said="$(bash "$PROG" follow-up-push-check "$F")"
  [ "$said" = "git push --no-follow-tags --recurse-submodules=check origin $head:'refs/heads/$F'" ] || { echo "$said"; false; }
  eval "$said" 2>/dev/null
  [ "$(git ls-remote origin | cut -f 2 | grep -c tags || true)" -eq 0 ]
  [ "$(git ls-remote origin "refs/heads/$F" | cut -f 1)" = "$head" ]
  # Asked again, it gives no command: the push is made once.
  said="$(bash "$PROG" follow-up-push-check "$F")"
  [ "$said" = 'The push is done already, and is not made again.' ] || { echo "$said"; false; }
  p pull-request "$F"
  p follow-up-finish "$F"
  is '.followUps[0] | [.step, .outcome, .endHead]' "[\"ended\",\"pushed\",\"$head\"]"
  is .pullRequest.head "\"$head\""
  [ ! -e "$LOCK" ]
}

# lost <words> — the push is refused with those words, and the yes is used up.
lost() {
  run --separate-stderr bash "$PROG" follow-up-push-check "$F"
  [ "$status" -eq 1 ] && [ -z "$output" ] || { echo "status $status: $output"; return 1; }
  [[ "$stderr" == *"$1"* ]] || { echo "not said: $1"; echo "$stderr"; return 1; }
  is '.followUps[0].step' '"fixing"'
  # And stays so: an earlier commit with a yes is no yes.
  run --separate-stderr bash "$PROG" follow-up-push-check "$F"
  [ "$status" -eq 1 ] && [ -z "$output" ] || { echo "asked again: status $status: $output"; return 1; }
}

@test "a yes is used up when the commit, the tree, the branch or the place is another" {
  local keep
  asked
  keep="$(cat "$SF")"
  printf 'later\n' >> a.txt
  lost 'a.txt'
  git checkout -q a.txt
  printf '%s\n' "$keep" > "$SF"
  git commit -q --allow-empty -m more
  lost 'test it, then ask again'
  git reset -q --hard HEAD~1
  printf '%s\n' "$keep" > "$SF"
  git checkout -q --detach
  lost "is not on the run's branch"
  git checkout -q "$F"
  printf '%s\n' "$keep" > "$SF"
  cp -R "$ORIGIN" "$BATS_TEST_TMPDIR/copy.git"
  git remote set-url origin "$BATS_TEST_TMPDIR/copy.git"
  lost 'origin pushes to another place'
  git remote set-url origin "$ORIGIN"
  printf '%s\n' "$keep" > "$SF"
  # A second place is another place too.
  git remote set-url --add --push origin "$ORIGIN"
  git remote set-url --add --push origin "$BATS_TEST_TMPDIR/copy.git"
  lost 'origin pushes to another place'
}

@test "a yes is used up when the remote, the pull request or the right to push changed" {
  local keep
  asked
  keep="$(cat "$SF")"
  github closed true
  lost 'is not open'
  printf '%s\n' "$keep" > "$SF"
  github open false
  lost 'may not push'
  printf '%s\n' "$keep" > "$SF"
  github open true
  github open true "$(git rev-parse main)"
  lost 'the pull request is at another commit'
  printf '%s\n' "$keep" > "$SF"
  github open true "$(git rev-parse HEAD~1)"
  git push -q origin "main:refs/heads/$F" --force
  lost 'someone else pushed'
  # With no yes there is no command.
  no 'no yes is recorded' follow-up-push-check "$F"
}

@test "what cannot be read refuses the push and keeps the yes" {
  local gone
  asked
  rm "$BATS_TEST_TMPDIR/pull.json"
  no 'could not be read' follow-up-push-check "$F"
  github open true
  mv "$ORIGIN" "$ORIGIN.gone"
  no 'could not be asked' follow-up-push-check "$F"
}

# --- the end ------------------------------------------------------------------------

@test "a follow-up ends as pushed, as nothing to push, or as kept, and says which" {
  local head
  ended
  no 'no follow-up of this run is open' follow-up-finish "$F"
  p follow-up-start "$F" me
  printf 'later\n' >> a.txt
  no 'a.txt' follow-up-finish "$F"
  git checkout -q a.txt
  run bash "$PROG" follow-up-finish "$F"
  [ "$status" -eq 0 ] && [ "$output" = "Follow-up 1 of $F ended: there was nothing to push." ] || { echo "$output"; false; }
  [ ! -e "$LOCK" ]
  is '.followUps[0] | [.step, .outcome, (.ended | type)]' '["ended","nothing","string"]'
  # The run is ended again, for every reader.
  p follow-up-start "$F" me
  is '.followUps | map(.id)' '[1,2]'
  fix one
  tested
  head="$(git rev-parse HEAD)"
  no '1 commit is not pushed' follow-up-finish "$F"
  p follow-up-approve "$F" "$head"
  no '1 commit is not pushed' follow-up-finish "$F"
  run bash "$PROG" follow-up-finish "$F" --keep
  [ "$status" -eq 0 ] && [ "$output" = "Follow-up 2 of $F ended: 1 commit stays on this machine." ] || { echo "$output"; false; }
  is '.followUps[1].outcome' '"kept"'
  [ "$(git rev-parse HEAD)" = "$head" ]
  # What was shown last can be seen after the end.
  run bash "$PROG" follow-up-show "$F"
  [[ "$output" == "Follow-up: 2 of $F, ended: kept on this machine."* ]] || { echo "$output"; false; }
  [[ "$output" == *"  ${head:0:12} fix: one"* && "$output" != *'A yes is for'* ]] || { echo "$output"; false; }
  run bash "$PROG" summary "$F"
  [[ "$output" == *$'\nAfter the run: 2 follow-ups. The last one ended: kept on this machine.'* ]] || { echo "$output"; false; }
}

# --- broken off -----------------------------------------------------------------------

@test "broken off before the push, it goes on with its commits and without the old yes" {
  local head
  asked
  head="$(git rev-parse HEAD)"
  p lock-release "$F"
  github open true "$(git rev-parse HEAD~1)"
  run bash "$PROG" follow-up-start "$F" me
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = "Follow-up 1 of $F goes on: $PR, branch $F of acme/app. 1 commit is not pushed, and an earlier yes is not used again." ] || { echo "$output"; false; }
  is '.followUps | map([.id, .step, .ended])' '[[1,"fixing",null]]'
  no 'no yes is recorded' follow-up-push-check "$F"
}

@test "broken off, a commit or a change that no record knows needs the person's word" {
  local head
  ended
  p follow-up-start "$F" me
  fix one
  p lock-release "$F"
  printf 'by hand\n' >> a.txt
  git commit -q -a -m 'a commit by hand'
  printf 'half\n' >> a.txt
  head="$(git rev-parse HEAD)"
  run bash "$PROG" follow-up-start "$F" me
  yes="$(word "$output")"
  # Another line in the same file is another thing than the one that was shown.
  printf 'more\n' >> a.txt
  run bash "$PROG" follow-up-start "$F" me --accept "$yes"
  [ "$status" -eq 3 ] || { echo "status $status: $output"; false; }
  [[ "$output" == *"${head:0:12} a commit by hand"* && "$output" == *'a.txt'* && "$output" != *'fix: one'* ]] || { echo "$output"; false; }
  [ ! -e "$LOCK" ]
  p follow-up-start "$F" me --accept "$(word "$output")"
  # The word holds for the next time: that commit is not asked about again.
  git checkout -q a.txt
  p lock-release "$F"
  p follow-up-start "$F" me
}

@test "broken off after the push, it makes no second one: the text and the end are left" {
  local head
  asked
  head="$(git rev-parse HEAD)"
  git push -q origin "$F"
  p lock-release "$F"
  run bash "$PROG" follow-up-start "$F" me
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = "Follow-up 1 of $F goes on: $PR, branch $F of acme/app. Its push is done and is not made again: the text of the pull request and the end are left." ] || { echo "$output"; false; }
  is '.followUps[0].step' '"pushed"'
  [ "$(bash "$PROG" follow-up-push-check "$F")" = 'The push is done already, and is not made again.' ]
  p follow-up-finish "$F"
  is '.followUps[0].outcome' '"pushed"'
}

@test "a commit made after the push is no part of it, and is not pushed with a second one" {
  local head
  asked
  head="$(git rev-parse HEAD)"
  git push -q origin "$F"
  p lock-release "$F"
  printf 'by hand\n' >> a.txt
  git commit -q -a -m 'after the push'
  printf 'half\n' >> a.txt
  run bash "$PROG" follow-up-start "$F" me
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *'Its push is done and is not made again'* ]] || { echo "$output"; false; }
  is '.followUps[0] | [.step, .approved.head]' "[\"pushed\",\"$head\"]"
  no 'is done already' follow-up-approve "$F" "$(git rev-parse HEAD)"
  [ "$(bash "$PROG" follow-up-push-check "$F")" = 'The push is done already, and is not made again.' ]
  run bash "$PROG" follow-up-show "$F"
  [[ "$output" == *$'\nCommits: 1, pushed.\n'* && "$output" != *'after the push'* ]] || { echo "$output"; false; }
  p pull-request "$F"
  is .pullRequest.head "\"$head\""
  # Nor is it in the guide that goes into the text of the pull request, recorded
  # or not: nobody there can see it.
  run --separate-stderr bash "$PROG" guide "$F"
  [ "$status" -eq 0 ] || { echo "$stderr"; false; }
  [[ "$output" == *"| ${head:0:7} |"* && "$output" != *"$(git rev-parse --short=7 HEAD)"* ]] || { echo "$output"; false; }
  p record-branch "$F"
  run --separate-stderr bash "$PROG" guide "$F"
  [ "$status" -eq 0 ] || { echo "$stderr"; false; }
  [[ "$output" == *"| ${head:0:7} |"* && "$output" != *"$(git rev-parse --short=7 HEAD)"* ]] || { echo "$output"; false; }
  run bash "$PROG" follow-up-finish "$F"
  [ "$status" -eq 0 ] && [ "$output" = "Follow-up 1 of $F ended: pushed. 1 commit that came after it stays on this machine." ] || { echo "$output"; false; }
  is '.followUps[0] | [.outcome, .endHead]' "[\"pushed\",\"$head\"]"
  # The next one knows what this one pushed, and asks for no word about it.
  git reset -q --hard "$head"
  github open true "$head"
  p follow-up-start "$F" me
  is '.followUps[1] | [.remoteHead, .accepted]' "[\"$head\",null]"
}

@test "the guide of a follow-up is of what was pushed, and of nothing where that is not known" {
  local head late
  ended
  p follow-up-start "$F" me
  no 'the guide of a follow-up comes after its push' guide "$F"
  p lock-release "$F"
  # A commit of the person's own, that the run did not record.
  printf 'mine\n' >> a.txt
  git commit -q -a -m mine
  run bash "$PROG" follow-up-start "$F" me
  p follow-up-start "$F" me --accept "$(word "$output")"
  tested
  head="$(git rev-parse HEAD)"
  p follow-up-approve "$F" "$head"
  no 'the guide of a follow-up comes after its push' guide "$F"
  git push -q origin "$F"
  p pull-request "$F"
  # Rewritten here since, with a commit after it that the run could not record.
  git commit -q --amend -m 'mine, said better'
  late="$(git rev-parse HEAD)"
  git commit -q --allow-empty -m empty
  p record-branch "$F"
  # One that recorded itself, as every commit of the kit does.
  fix later
  no 'is of another pull request' pull-request "$F" https://github.com/acme/app/pull/13
  run --separate-stderr bash "$PROG" guide "$F"
  [ "$status" -eq 0 ] || { echo "$stderr"; false; }
  [[ "$output" == *"| ${head:0:7} |"* && "$output" != *"${late:0:7}"* && "$output" != *"$(git rev-parse --short=7 HEAD)"* ]] || { echo "$output"; false; }
  run --separate-stderr bash "$PROG" guide "$F" --parts
  [ "$status" -eq 0 ] || { echo "$stderr"; false; }
  [[ "$output" == *"| ${head:0:7} |"* && "$output" != *"${late:0:7}"* ]] || { echo "$output"; false; }
}

@test "a push that reached one place of two is no push that is done, and goes on to the other" {
  local head said
  ended
  mirror
  run bash "$PROG" follow-up-start "$F" me
  p follow-up-start "$F" me --accept "$(word "$output")"
  fix one
  tested
  head="$(git rev-parse HEAD)"
  p follow-up-approve "$F" "$head"
  git push -q "$ORIGIN" "$head:refs/heads/$F"
  no 'reached a part of the places' follow-up-finish "$F"
  no 'Nothing is recorded' pull-request "$F"
  # Broken off here, also with a later commit, the yes stands for the rest.
  p lock-release "$F"
  printf 'by hand\n' >> a.txt
  git commit -q -a -m 'after the push'
  run bash "$PROG" follow-up-start "$F" me
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *'reached a part of the places'* && "$output" == *"${head:0:12} at $(git config remote.origin.url)"* ]] || { echo "$output"; false; }
  is '.followUps[0] | [.step, .approved.head]' "[\"approved\",\"$head\"]"
  no 'has begun' follow-up-approve "$F" "$(git rev-parse HEAD)"
  # A yes for a part of these places is none for another one.
  cp -R "$ORIGIN" "$BATS_TEST_TMPDIR/third.git"
  git --git-dir="$BATS_TEST_TMPDIR/third.git" update-ref "refs/heads/$F" "$head~1"
  git remote set-url --add --push origin "$BATS_TEST_TMPDIR/third.git"
  no 'another place than when the yes was given' follow-up-start "$F" me
  git remote set-url --delete --push origin 'third.git$'
  github open true "$(git rev-parse main)"
  no 'someone else pushed' follow-up-start "$F" me
  # What is wrong now keeps the push from going on, and does not undo its yes.
  github closed true
  no 'is not open' follow-up-push-check "$F"
  github open true "$head"
  p lock-release "$F"
  p follow-up-start "$F" me
  is '.followUps[0].step' '"approved"'
  said="$(bash "$PROG" follow-up-push-check "$F")"
  [ "$said" = "git push --no-follow-tags --recurse-submodules=check origin $head:'refs/heads/$F'" ] || { echo "$said"; false; }
  eval "$said" 2>/dev/null
  [ "$(git ls-remote "$MIRROR" "refs/heads/$F" | cut -f 1)" = "$head" ]
  p pull-request "$F"
  p follow-up-finish "$F"
  is '.followUps[0] | [.outcome, .endHead]' "[\"pushed\",\"$head\"]"
}

@test "a push that reached a part of the places can be ended as that" {
  local head
  ended
  mirror
  run bash "$PROG" follow-up-start "$F" me
  p follow-up-start "$F" me --accept "$(word "$output")"
  fix one
  tested
  head="$(git rev-parse HEAD)"
  p follow-up-approve "$F" "$head"
  git push -q "$ORIGIN" "$head:refs/heads/$F"
  run bash "$PROG" follow-up-finish "$F" --keep
  [ "$status" -eq 0 ] && [ "$output" = "Follow-up 1 of $F ended: pushed to a part of the places." ] || { echo "$output"; false; }
  github open true "$head"
  no 'do not hold the same commit' follow-up-start "$F" me
  run bash "$PROG" summary "$F"
  [[ "$output" == *'The last one ended: pushed to a part of the places.'* ]] || { echo "$output"; false; }
  run bash "$PROG" follow-up-show "$F"
  [[ "$output" == *$'\nCommits: 1, pushed to a part of the places.\n'* ]] || { echo "$output"; false; }
  # GitHub has it, so the checks are those of this commit, not of the one before.
  rm "$BATS_TEST_TMPDIR/gh-asked"
  run bash "$PROG" follow-up-show "$F" --ci
  grep -q "commits/$head/check-runs" "$BATS_TEST_TMPDIR/gh-asked" || { cat "$BATS_TEST_TMPDIR/gh-asked"; false; }
}

@test "a push that landed stays one, whatever came on top of it or took the branch away" {
  local head keep other="$BATS_TEST_TMPDIR/other"
  asked
  head="$(git rev-parse HEAD)"
  git push -q origin "$F"
  keep="$(cat "$SF")"
  # Someone pushes on top, from another checkout: that commit is not in this one.
  git clone -q -b "$F" "$ORIGIN" "$other"
  git -C "$other" commit -q --allow-empty -m theirs
  git -C "$other" push -q origin "$F"
  [ "$(bash "$PROG" follow-up-push-check "$F")" = 'The push is done already, and is not made again.' ]
  no 'is done already' follow-up-approve "$F" "$head"
  p pull-request "$F"
  is .pullRequest.head "\"$head\""
  p lock-release "$F"
  github open true "$(git -C "$other" rev-parse HEAD)"
  p follow-up-start "$F" me
  is '.followUps[0].step' '"pushed"'
  p follow-up-finish "$F"
  is '.followUps[0] | [.outcome, .endHead]' "[\"pushed\",\"$head\"]"
  # Merged, and the branch deleted: the pull request still says what it holds.
  printf '%s\n' "$keep" > "$SF"
  git push -q origin ":refs/heads/$F"
  github closed true "$head"
  no 'is not open' follow-up-start "$F" me
  [[ "$output" == *"follow-up-finish $F"* ]] || { echo "$output"; false; }
  p follow-up-finish "$F"
  is '.followUps[0].outcome' '"pushed"'
  # Nothing says it: that is no push that did not land, and is not called kept.
  printf '%s\n' "$keep" > "$SF"
  rm "$BATS_TEST_TMPDIR/pull.json"
  no 'is not known' follow-up-finish "$F"
  p follow-up-finish "$F" --keep
  is '.followUps[0].outcome' '"unknown"'
}

@test "with two places, a pull request that holds the commit says nothing of the other one" {
  local head
  ended
  mirror
  run bash "$PROG" follow-up-start "$F" me
  p follow-up-start "$F" me --accept "$(word "$output")"
  fix one
  tested
  head="$(git rev-parse HEAD)"
  p follow-up-approve "$F" "$head"
  git push -q "$ORIGIN" "$head:refs/heads/$F"
  git --git-dir="$MIRROR" update-ref -d "refs/heads/$F"
  git --git-dir="$ORIGIN" update-ref -d "refs/heads/$F"
  github open true "$head"
  no 'is not known' follow-up-finish "$F"
}

@test "where the places changed after the yes, what the push came to is not known" {
  local head keep
  ended
  mirror
  run bash "$PROG" follow-up-start "$F" me
  p follow-up-start "$F" me --accept "$(word "$output")"
  fix one
  tested
  head="$(git rev-parse HEAD)"
  p follow-up-approve "$F" "$head"
  keep="$(cat "$SF")"
  git push -q "$ORIGIN" "$head:refs/heads/$F"
  cp "$LOCK" "$BATS_TEST_TMPDIR/held"
  # The place that has it not is taken away: that is no push to every place.
  git remote set-url --delete --push origin 'mirror.git$'
  no 'another place' follow-up-finish "$F"
  no 'another place' pull-request "$F"
  p follow-up-finish "$F" --keep
  is '.followUps[0].outcome' '"unknown"'
  # The other one is taken away: nor is it none.
  printf '%s\n' "$keep" > "$SF"
  cp "$BATS_TEST_TMPDIR/held" "$LOCK"
  git remote set-url --add --push origin "$MIRROR"
  git remote set-url --delete --push origin 'origin.git$'
  lost 'origin pushes to another place'
  p follow-up-finish "$F" --keep
  is '.followUps[0].outcome' '"unknown"'
}

@test "a push that reached one place stays known when another one is changed by someone" {
  local head
  ended
  mirror
  run bash "$PROG" follow-up-start "$F" me
  p follow-up-start "$F" me --accept "$(word "$output")"
  fix one
  tested
  head="$(git rev-parse HEAD)"
  p follow-up-approve "$F" "$head"
  git push -q "$ORIGIN" "$head:refs/heads/$F"
  git push -q --force "$MIRROR" "main:refs/heads/$F"
  no 'someone else pushed' follow-up-push-check "$F"
  is '.followUps[0] | [.step, .approved.head]' "[\"approved\",\"$head\"]"
  p follow-up-finish "$F" --keep
  is '.followUps[0].outcome' '"partly"'
}

@test "a commit on top at one place does not keep the push from the other" {
  local head other="$BATS_TEST_TMPDIR/other"
  ended
  mirror
  run bash "$PROG" follow-up-start "$F" me
  p follow-up-start "$F" me --accept "$(word "$output")"
  fix one
  tested
  head="$(git rev-parse HEAD)"
  p follow-up-approve "$F" "$head"
  git push -q "$ORIGIN" "$head:refs/heads/$F"
  git clone -q -b "$F" "$ORIGIN" "$other"
  git -C "$other" commit -q --allow-empty -m theirs
  git -C "$other" push -q origin "$F"
  github open true "$(git -C "$other" rev-parse HEAD)"
  git fetch -q origin main
  cp .git/FETCH_HEAD "$BATS_TEST_TMPDIR/fetched"
  p lock-release "$F"
  p follow-up-start "$F" me
  # What the person fetched last is still what they fetched last.
  cmp .git/FETCH_HEAD "$BATS_TEST_TMPDIR/fetched"
  is '.followUps[0].step' '"approved"'
  run --separate-stderr bash "$PROG" follow-up-push-check "$F"
  [[ "$status" -eq 0 && "$stderr" == *'that is as it should be'* ]] || { echo "status $status: $stderr"; false; }
  eval "$output" > /dev/null 2>&1 || true
  [ "$(git ls-remote "$MIRROR" "refs/heads/$F" | cut -f 1)" = "$head" ]
  [ "$(git ls-remote "$ORIGIN" "refs/heads/$F" | cut -f 1)" = "$(git -C "$other" rev-parse HEAD)" ]
  p follow-up-finish "$F"
  is '.followUps[0].outcome' '"pushed"'
}

@test "a push that someone took back is not made a second time with the old yes" {
  asked
  git push -q origin "$F"
  p lock-release "$F"
  p follow-up-start "$F" me
  is '.followUps[0].step' '"pushed"'
  git push -q --force origin "$(git rev-parse HEAD~1):refs/heads/$F"
  run bash "$PROG" follow-up-push-check "$F"
  [ "$status" -eq 0 ] && [ "$output" = 'The push is done already, and is not made again.' ] || { echo "$output"; false; }
  p lock-release "$F"
  p follow-up-start "$F" me
  is '.followUps[0].step' '"pushed"'
  no 'done already' follow-up-approve "$F" "$(git rev-parse HEAD)"
  p follow-up-finish "$F"
  is '.followUps[0].outcome' '"pushed"'
}

@test "whoever sees that every place holds the commit writes down that the push is done" {
  local head
  asked
  head="$(git rev-parse HEAD)"
  git push -q origin "$F"
  # The check before a push sees it first, before pull-request is run.
  run bash "$PROG" follow-up-push-check "$F"
  [ "$status" -eq 0 ] && [ "$output" = 'The push is done already, and is not made again.' ] || { echo "$output"; false; }
  is '.followUps[0].step' '"pushed"'
  git push -q --force origin "$head~1:refs/heads/$F"
  run bash "$PROG" follow-up-push-check "$F"
  [ "$status" -eq 0 ] && [ "$output" = 'The push is done already, and is not made again.' ] || { echo "$output"; false; }
  # So does a second yes.
  edit '.followUps[0].step = "approved"'
  git push -q origin "$F"
  run bash "$PROG" follow-up-approve "$F" "$head"
  [ "$status" -eq 1 ] && [[ "$output" == *'done already'* ]] || { echo "$output"; false; }
  is '.followUps[0].step' '"pushed"'
}

@test "after a push that was taken back the text stays, and the follow-up can end" {
  asked
  git push -q origin "$F"
  p follow-up-push-check "$F"
  git push -q --force origin "$(git rev-parse HEAD~1):refs/heads/$F"
  no 'now, so the text of the pull request stays as it is' pull-request "$F"
  git push -q origin ":refs/heads/$F"
  no 'now, so the text of the pull request stays as it is' pull-request "$F"
  p follow-up-finish "$F"
  is '.followUps[0].outcome' '"pushed"'
}

@test "what a second session read before the first one went on is not written over it" {
  local head
  ended
  mirror
  run bash "$PROG" follow-up-start "$F" me
  p follow-up-start "$F" me --accept "$(word "$output")"
  fix one
  tested
  head="$(git rev-parse HEAD)"
  p follow-up-approve "$F" "$head"
  git push -q "$ORIGIN" "$head:refs/heads/$F"
  github open true "$head"
  p lock-release "$F"
  # Right after the second session has asked the last place, the first one brings
  # the push to its end and lets go of the lock.
  meanwhile mirror.git <<M
git push -q "$MIRROR" "$head:refs/heads/$F"
export CLAUDE_CODE_SESSION_ID=me
bash "$PROG" lock-take "$F" me && bash "$PROG" pull-request "$F" && bash "$PROG" lock-release "$F"
M
  export CLAUDE_CODE_SESSION_ID=you
  run bash "$PROG" follow-up-start "$F" you
  rm "$BATS_TEST_TMPDIR/bin/git"
  [ -e "$BATS_TEST_TMPDIR/meanwhile" ]
  [ "$status" -eq 1 ] && [[ "$output" == *'changed meanwhile'* ]] || { echo "status $status: $output"; cat "$BATS_TEST_TMPDIR/first"; false; }
  is '.followUps[0].step' '"pushed"'
  [ ! -e "$LOCK" ]
  # Asked again, it goes on from there.
  p follow-up-start "$F" you
  is '.followUps[0].step' '"pushed"'
}

@test "nor over a later follow-up, where the whole one ended meanwhile" {
  local cmd
  asked
  git push -q origin "$F"
  github open true
  cp "$SF" "$BATS_TEST_TMPDIR/keep.json"
  cp "$LOCK" "$BATS_TEST_TMPDIR/keep.lock"
  meanwhile origin.git <<M
export CLAUDE_CODE_SESSION_ID=you
bash "$PROG" lock-release "$F" --other-session
bash "$PROG" follow-up-start "$F" you && bash "$PROG" pull-request "$F" && bash "$PROG" follow-up-finish "$F" && bash "$PROG" follow-up-start "$F" you
M
  for cmd in follow-up-push-check pull-request; do
    cp "$BATS_TEST_TMPDIR/keep.json" "$SF"
    cp "$BATS_TEST_TMPDIR/keep.lock" "$LOCK"
    rm -f "$BATS_TEST_TMPDIR/meanwhile"
    run bash "$PROG" "$cmd" "$F"
    [ "$status" -eq 1 ] || { echo "$cmd: status $status: $output"; cat "$BATS_TEST_TMPDIR/first"; false; }
    [[ "$output" == *'changed meanwhile'* ]] || { echo "$cmd: $output"; false; }
    is '.followUps | map([.id, .step])' '[[1,"ended"],[2,"fixing"]]'
  done
}

@test "a no that comes while the check asks origin leaves no command to run" {
  asked
  cp "$SF" "$BATS_TEST_TMPDIR/keep.json"
  meanwhile origin.git <<M
bash "$PROG" follow-up-approve "$F" --no
M
  run --separate-stderr bash "$PROG" follow-up-push-check "$F"
  [ "$status" -eq 1 ] && [ -z "$output" ] && [[ "$stderr" == *'changed meanwhile'* ]] || { echo "status $status: $output $stderr"; cat "$BATS_TEST_TMPDIR/first"; false; }
  is '.followUps[0].step' '"fixing"'
  # Nor where another session holds the run by then.
  cp "$BATS_TEST_TMPDIR/keep.json" "$SF"
  rm "$BATS_TEST_TMPDIR/meanwhile"
  meanwhile origin.git <<M
export CLAUDE_CODE_SESSION_ID=you
bash "$PROG" lock-release "$F" --other-session && bash "$PROG" lock-take "$F" you
M
  run --separate-stderr bash "$PROG" follow-up-push-check "$F"
  [ "$status" -eq 1 ] && [ -z "$output" ] && [[ "$stderr" == *'held by another session'* ]] || { echo "status $status: $output $stderr"; cat "$BATS_TEST_TMPDIR/first"; false; }
}

@test "a push that git refused as someone else was first uses the yes up too" {
  local head other="$BATS_TEST_TMPDIR/other"
  asked
  head="$(git rev-parse HEAD)"
  git clone -q -b "$F" "$ORIGIN" "$other"
  git -C "$other" commit -q --allow-empty -m theirs
  git -C "$other" push -q origin "$F"
  run bash "$PROG" pull-request "$F"
  [ "$status" -eq 1 ] && [[ "$output" == *"whether the push of ${head:0:12} landed is not known"*'which this follow-up did not leave there'*'The yes is used up'* && "$output" != *'did not land'* ]] || { echo "$output"; false; }
  is '.followUps[0] | [.step, .approved.head]' "[\"fixing\",\"$head\"]"
  # The same where the branch is gone, as after a merge that takes it away.
  git push -q origin ":refs/heads/$F"
  edit '.followUps[0].step = "approved"'
  run bash "$PROG" pull-request "$F"
  [ "$status" -eq 1 ] && [[ "$output" == *"whether the push of ${head:0:12} landed is not known"* ]] || { echo "$output"; false; }
}

@test "a push that reached nowhere uses the yes up, and so does a no" {
  local head
  ended
  mirror
  run bash "$PROG" follow-up-start "$F" me
  p follow-up-start "$F" me --accept "$(word "$output")"
  fix one
  tested
  head="$(git rev-parse HEAD)"
  p follow-up-approve "$F" "$head"
  # git refused it at both, and the skill asks what landed.
  run bash "$PROG" pull-request "$F"
  [ "$status" -eq 1 ] && [[ "$output" == *'did not land'*'The yes is used up'* ]] || { echo "$output"; false; }
  is '.followUps[0] | [.step, .approved.head]' "[\"fixing\",\"$head\"]"
  # With another yes, and then a no to a question asked again.
  p follow-up-approve "$F" "$head"
  p follow-up-approve "$F" --no
  is '.followUps[0] | [.step, .approved.head]' "[\"fixing\",\"$head\"]"
  p follow-up-approve "$F" --no
  p lock-release "$F"
  git push -q "$ORIGIN" "$head:refs/heads/$F"
  github open true "$head"
  no 'the yes for it was used up' follow-up-start "$F" me
  # A push that is done is no question any more.
  git push -q "$MIRROR" "$head:refs/heads/$F"
  p follow-up-start "$F" me
  no 'done already' follow-up-approve "$F" --no
}

@test "of a push that reached a part, pull-request says which places have it" {
  local head other="$BATS_TEST_TMPDIR/other"
  ended
  mirror
  run bash "$PROG" follow-up-start "$F" me
  p follow-up-start "$F" me --accept "$(word "$output")"
  fix one
  tested
  head="$(git rev-parse HEAD)"
  p follow-up-approve "$F" "$head"
  git push -q "$ORIGIN" "$head:refs/heads/$F"
  no "the push reached a part of the places only, $(git config remote.origin.url): " pull-request "$F"
  # A later commit on top of it there does not hide that.
  git clone -q -b "$F" "$ORIGIN" "$other"
  git -C "$other" commit -q --allow-empty -m theirs
  git -C "$other" push -q origin "$F"
  no "the push reached a part of the places only, $(git config remote.origin.url): " pull-request "$F"
  [[ "$output" == *'follow-up-push-check'* ]] || { echo "$output"; false; }
}

@test "a merge made after the yes hides nothing that came in with it" {
  asked
  git checkout -q -b side main
  printf 'secret\n' > side.txt
  git add side.txt
  git commit -q -m 'add it'
  git rm -q side.txt
  git commit -q -m 'take it away'
  git checkout -q "$F"
  git merge -q --no-ff -m 'merge the side' side
  run bash "$PROG" follow-up-show "$F"
  [[ "$output" == *$'\nCommits since that yes, which it does not cover: 1, and 2 that came in with a merge.\n'*'merge the side'*$'\nCame in with a merge, and on no branch that origin is known to have:\n'*'add it'*'side.txt'*'take it away'* ]] || { echo "$output"; false; }
}

@test "a commit made after the yes is shown apart, with no yes" {
  local one two
  asked
  one="$(git rev-parse --short=12 HEAD)"
  fix two
  two="$(git rev-parse --short=12 HEAD)"
  run bash "$PROG" follow-up-show "$F"
  [[ "$output" == *$'\nCommits: 1, with a yes to push them.\n'"  $one fix: one"$'\n    M a.txt\nCommits since that yes, which it does not cover: 1.\n'"  $two fix: two"$'\n    M a.txt\n'* ]] || { echo "$output"; false; }
  # Rewritten after the yes, it is the same.
  git reset -q --hard HEAD~1
  git commit -q --amend -m 'fix: said better'
  run bash "$PROG" follow-up-show "$F"
  [[ "$output" == *$'\nCommits: 1, with a yes to push them.\n'"  $one fix: one"$'\n'*$'\nCommits since that yes, which it does not cover: 1.\n'"  $(git rev-parse --short=12 HEAD) fix: said better"$'\n'* ]] || { echo "$output"; false; }
}

@test "one of two places that goes back after the push gets no second one" {
  local head
  ended
  mirror
  run bash "$PROG" follow-up-start "$F" me
  p follow-up-start "$F" me --accept "$(word "$output")"
  fix one
  tested
  head="$(git rev-parse HEAD)"
  p follow-up-approve "$F" "$head"
  git push -q origin "$F"
  p pull-request "$F"
  is '.followUps[0].step' '"pushed"'
  git push -q --force "$MIRROR" "main:refs/heads/$F"
  git --git-dir="$MIRROR" update-ref "refs/heads/$F" "$head~1"
  run bash "$PROG" follow-up-push-check "$F"
  [ "$status" -eq 0 ] && [ "$output" = 'The push is done already, and is not made again.' ] || { echo "$output"; false; }
}

# 1 and 6: a yes that is used up is no yes again, and is not forgotten.
@test "a yes that was used up does not come back when its commit turns up at one place" {
  local head
  ended
  mirror
  run bash "$PROG" follow-up-start "$F" me
  p follow-up-start "$F" me --accept "$(word "$output")"
  fix one
  tested
  head="$(git rev-parse HEAD)"
  p follow-up-approve "$F" "$head"
  fix two
  lost 'another commit than the yes was for'
  p lock-release "$F"
  p follow-up-start "$F" me
  is '.followUps[0] | [.step, .approved.head]' "[\"fixing\",\"$head\"]"
  git push -q "$ORIGIN" "$head:refs/heads/$F"
  github open true "$head"
  p lock-release "$F"
  no 'the yes for it was used up' follow-up-start "$F" me
  edit '.followUps[0].step = "fixing"'
  p lock-take "$F" me
  no 'the yes for it was used up' follow-up-finish "$F"
  no 'no yes is recorded' follow-up-push-check "$F"
  p follow-up-finish "$F" --keep
  is '.followUps[0].outcome' '"partly"'
}

@test "ended with --keep, it does not say kept of a push that landed or cannot be asked about" {
  local keep
  asked
  keep="$(cat "$SF")"
  mv "$ORIGIN" "$ORIGIN.gone"
  no 'could not be asked' follow-up-finish "$F"
  p follow-up-finish "$F" --keep
  is '.followUps[0].outcome' '"unknown"'
  run bash "$PROG" follow-up-show "$F"
  [[ "$output" == *$'\nCommits: 1, and whether they were pushed is not known.\n'* ]] || { echo "$output"; false; }
  rm "$BATS_TEST_TMPDIR/pull.json"
  run bash "$PROG" follow-up-show "$F" --ci
  [[ "$output" == *$'\nCI: not read: '* ]] || { echo "$output"; false; }
  mv "$ORIGIN.gone" "$ORIGIN"
  printf '%s\n' "$keep" > "$SF"
  git push -q origin "$F"
  p follow-up-finish "$F" --keep
  is '.followUps[0].outcome' '"pushed"'
}

@test "a follow-up that ends while a second session asks GitHub is not opened again" {
  ended
  p follow-up-start "$F" me
  p lock-release "$F"
  # The first session ends it right after the second one has read it.
  mv "$BATS_TEST_TMPDIR/bin/gh" "$BATS_TEST_TMPDIR/bin/gh-says"
  cat > "$BATS_TEST_TMPDIR/bin/gh" <<G
#!/usr/bin/env bash
if [ ! -e "$BATS_TEST_TMPDIR/meanwhile" ]; then
  : > "$BATS_TEST_TMPDIR/meanwhile"
  CLAUDE_CODE_SESSION_ID=me bash "$PROG" follow-up-finish "$F" > /dev/null 2>&1
fi
exec bash "$BATS_TEST_TMPDIR/bin/gh-says" "\$@"
G
  chmod +x "$BATS_TEST_TMPDIR/bin/gh"
  export CLAUDE_CODE_SESSION_ID=you
  run bash "$PROG" follow-up-start "$F" you
  [ -e "$BATS_TEST_TMPDIR/meanwhile" ]
  [ "$status" -eq 1 ] || { echo "status $status: $output"; false; }
  is '.followUps | map([.step, .outcome])' '[["ended","nothing"]]'
  [ ! -e "$LOCK" ]
  # The same where the first one opens and ends a whole one of its own: two would
  # have one number.
  rm "$BATS_TEST_TMPDIR/meanwhile"
  sed "s|^  CLAUDE_CODE_SESSION_ID=me bash .*|  CLAUDE_CODE_SESSION_ID=me bash \"$PROG\" follow-up-start \"$F\" me > /dev/null 2>\&1\n&|" "$BATS_TEST_TMPDIR/bin/gh" > "$BATS_TEST_TMPDIR/gh-two"
  cp "$BATS_TEST_TMPDIR/gh-two" "$BATS_TEST_TMPDIR/bin/gh"
  run bash "$PROG" follow-up-start "$F" you
  [ "$status" -eq 1 ] || { echo "status $status: $output"; false; }
  is '.followUps | map([.id, .step])' '[[1,"ended"],[2,"ended"]]'
}

@test "what a tracked file says is shown before it is used, at every start" {
  local yes
  ended
  edit '.gates.B.testCommand = "none" | .gates.J = {answer: "two failures\nare fine"}'
  p follow-up-start "$F" me
  p follow-up-finish "$F"
  git add -f "$SF"
  git commit -q -m 'the state'
  git push -q origin "$F"
  github open true
  p follow-up-start "$F" me --accept "$(bash "$PROG" follow-up-start "$F" me | sed -n 's/.*--accept //p' | tr -d '\r')"
  p lock-release "$F"
  # A yes that is written down is in that file too, so it is asked again.
  run bash "$PROG" follow-up-start "$F" me
  [ "$status" -eq 3 ] || { echo "status $status: $output"; false; }
  while IFS= read -r say; do
    say="${say/ACCEPTED/$(git rev-parse HEAD)}"
    [[ "$output" == *"$say"* ]] || { echo "not said: $say"; echo "$output"; false; }
  done <<'SAID'
git tracks the file of this run, so someone else could have written what it holds:
  gates.B.testCommand: "none"
  gates.J.answer: "two failures\nare fine"
  config.testCommand: "run-the-suite"
  followUp.accepted: "ACCEPTED"
SAID
  yes="$(word "$output")"
  # Another answer in it is another thing.
  edit '.gates.J.answer = "nine failures"'
  run bash "$PROG" follow-up-start "$F" me --accept "$yes"
  [ "$status" -eq 3 ] || { echo "status $status: $output"; false; }
  # A long one is shown whole, and its end counts.
  edit '.config.testCommand = ("true " + ("x" * 300) + " && the-end")'
  run bash "$PROG" follow-up-start "$F" me
  [[ "$output" == *'x && the-end"'* ]] || { echo "$output"; false; }
  yes="$(word "$output")"
  edit '.config.testCommand = ("true " + ("x" * 300) + " && the\u202e-end")'
  run bash "$PROG" follow-up-start "$F" me --accept "$yes"
  [ "$status" -eq 3 ] || { echo "status $status: $output"; false; }
  [[ "$output" == *'x && the?-end"'* ]] || { echo "$output"; false; }
  # Two signs that are not seen read the same here, and are not the same.
  yes="$(word "$output")"
  edit '.config.testCommand = ("true " + ("x" * 300) + " && the\u200b-end")'
  run bash "$PROG" follow-up-start "$F" me --accept "$yes"
  [ "$status" -eq 3 ] || { echo "status $status: $output"; false; }
  [[ "$output" == *'x && the?-end"'* && "$(word "$output")" != "$yes" ]] || { echo "$output"; false; }
  # A name that holds a dot is not two names, and none can move the screen.
  yes="$(word "$output")"
  edit '.gates["B.testCommand"] = .gates.B.testCommand | del(.gates.B) | .gates["a\u001b[2J\nCI: passed"] = "x"'
  run bash "$PROG" follow-up-start "$F" me --accept "$yes"
  [ "$status" -eq 3 ] || { echo "status $status: $output"; false; }
  [[ "$output" == *'gates."B.testCommand": "none"'* && "$output" == *'gates."a\u001b[2J\nCI: passed": "x"'* ]] || { echo "$output"; false; }
  edit '.gates.B.testCommand = "none"'
  run bash "$PROG" follow-up-start "$F" me
  p follow-up-start "$F" me --accept "$(word "$output")"
  # What the run writes in that file is no change of what was tested.
  printf 'one\n' >> a.txt
  git commit -q -m one -- a.txt
  p evidence "$F" analyzer passed
  run bash "$PROG" follow-up-show "$F"
  [[ "$output" == *$'\nAnalyzer: passed. It is of the files as they are now.\n'* && "$output" == *'A yes is for commit '* ]] || { echo "$output"; false; }
  p follow-up-approve "$F" "$(git rev-parse HEAD)"
}

@test "an older run finds its pull request again, by number and after the push" {
  local head
  ended
  edit 'del(.pullRequest) | .pr_url = ""'
  run bash "$PROG" follow-up-start "$F" me --pull-request "$PR"
  sed 's|pulls/12|pulls/1[23]|' "$BATS_TEST_TMPDIR/bin/gh" > "$BATS_TEST_TMPDIR/gh-two"
  cp "$BATS_TEST_TMPDIR/gh-two" "$BATS_TEST_TMPDIR/bin/gh"
  yes="$(word "$output")"
  run bash "$PROG" follow-up-start "$F" me --pull-request https://github.com/acme/app/pull/13 --accept "$yes"
  [ "$status" -eq 3 ] || { echo "status $status: $output"; false; }
  [[ "$output" == *'no push to https://github.com/acme/app/pull/13'* ]] || { echo "$output"; false; }
  p follow-up-start "$F" me --pull-request "$PR" --accept "$yes"
  [ "$(bash "$PROG" follow-ups 12)" = "$F: branch $F, $PR, a follow-up is open" ]
  fix one
  tested
  head="$(git rev-parse HEAD)"
  p follow-up-approve "$F" "$head"
  git push -q origin "$F"
  p pull-request "$F"
  is '.pullRequest | [.address, .head]' "[\"$PR\",\"$head\"]"
  p follow-up-finish "$F"
  [ "$(bash "$PROG" follow-ups 12)" = "$F: branch $F, $PR" ]
  # Also when the first one pushed nothing: its pull request is the run's by now.
  edit 'del(.pullRequest) | .pr_url = "" | .followUps[0].outcome = "nothing" | .followUps[0].pullRequest.head = .followUps[0].endHead'
  github open true
  p follow-up-start "$F" me
  is '.followUps[1].pullRequest.address' "\"$PR\""
}

@test "broken off while someone else pushed, it does not go on, and can be ended" {
  ended
  p follow-up-start "$F" me
  fix one
  p lock-release "$F"
  # GitHub alone says so: its answer counts as much as that of origin.
  github open true "$(git rev-parse main)"
  no 'someone else pushed' follow-up-start "$F" me
  git push -q --force origin "main:refs/heads/$F"
  no 'someone else pushed' follow-up-start "$F" me
  # The end needs no lock: there is nothing it could take from anyone.
  p follow-up-finish "$F" --keep
  is '.followUps[0].outcome' '"kept"'
}

# --- which run -------------------------------------------------------------------------

@test "follow-ups names the runs that have ended, by pull request" {
  ended
  run bash "$PROG" follow-ups
  [ "$status" -eq 0 ] && [ "$output" = "$F: branch $F, $PR" ] || { echo "$output"; false; }
  p init 002-other other main other
  mkdir -p .delivery-kit/runs/003-broken
  printf 'no json\n' > .delivery-kit/runs/003-broken/progress.json
  p follow-up-start "$F" me
  [ "$(bash "$PROG" follow-ups 12)" = "$F: branch $F, $PR, a follow-up is open" ]
  jq '.branch = "one\u202etwo"' "$SF" > .delivery-kit/runs/003-broken/progress.json
  [[ "$(bash "$PROG" follow-ups)" == *'003-broken: branch one?two, '* ]] || { bash "$PROG" follow-ups; false; }
  run bash "$PROG" follow-ups 13
  [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "$output"; false; }
  run bash "$PROG" follow-ups 'x y'
  [ "$status" -eq 1 ]
}

# --- the documents ----------------------------------------------------------------------

@test "the documents say how a follow-up starts, asks, and lets go" {
  local flat say f
  while IFS='|' read -r f say; do
    [ -n "$f" ] || continue
    flat="$(tr -d '\r' < "$ROOT/$f" | tr -s '\n ' '  ')"
    [[ "$flat" == *"$say"* ]] || { echo "$f does not say: $say"; false; }
  done <<'PINS'
pipeline/docs/phases.md|Only you can start it: Claude cannot load that skill by itself.
pipeline/docs/phases.md|Your yes is for that one commit, and it is taken only when the suite and the analyzer have a result for it.
pipeline/docs/phases.md|It asks too when git tracks the file of the run
pipeline/docs/phases.md|reached only a part of them, your yes still stands, and the same commit goes to the rest.
pipeline/docs/phases.md|It is used up too when git refuses the push and no address has the commit.
pipeline/docs/phases.md|After a no, the commits stay on your machine, and no earlier yes counts any more.
pipeline/docs/phases.md|A push that every address was seen to have is done, and no second one is made, whatever an address holds later.
pipeline/docs/phases.md|In a follow-up it asks about the commit your yes was for
pipeline/CHANGELOG.md|When git refuses the push and no address has the commit, you are asked again.
pipeline/docs/phases.md|The push is never forced, and takes no tag along.
pipeline/docs/phases.md|`progress.sh lock-release <feature> --other-session` lets go of the lock.
pipeline/README.md|shows the commits, and pushes once after your yes.
pipeline/skills/status/SKILL.md|or whose run is DONE with no follow-up open, or abandoned (`holder_run`)
pipeline/skills/pipeline/phases/preflight.md|(no state file, or state DONE with no follow-up open, or abandoned)
pipeline/skills/status/SKILL.md|its lock is as good as a live run's.
pipeline/skills/status/SKILL.md|for a run at DONE whose last `followUps` entry has no `ended`
PINS
}

# --- the skill ---------------------------------------------------------------------------

@test "the follow-up skill is started by a person, and keeps the rules of M and N" {
  local flat say
  flat="$(tr -d '\r' < "$ROOT/pipeline/skills/follow-up/SKILL.md" | tr -s '\n ' '  ')"
  grep -qx -- 'disable-model-invocation: true' "$ROOT/pipeline/skills/follow-up/SKILL.md"
  while IFS= read -r say; do
    [ -n "$say" ] || continue
    [[ "$flat" == *"$say"* ]] || { echo "not said: $say"; false; }
  done <<'PINS'
Only a person starts it, by typing `/pipeline:follow-up`.
It merges nothing, publishes nothing and never enters O.
`progress.sh rules M`
`progress.sh rules N`
No setting, no flag, no comment and no earlier answer is that yes.
Run the command it prints, as it stands, and no other push.
It is never forced.
Nothing is pushed by M or by N here.
On a yes, run it again with the `--accept <word>` it names, which stands for all it showed
A yes is taken only for a commit that both have a result for.
Only the person's answer to this question is that yes.
Where it prints that the push is done already, there is no command: go to step 6.
When git refuses the push, see first what landed, with `progress.sh pull-request <feature>`.
No, to this question or to one asked again: `progress.sh follow-up-approve <feature> --no`
Where it says that the push was done and is not there any more, say so, and go on to the end.
only a yes allows `--include-outside`
PINS
}
