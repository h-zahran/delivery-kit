# follow-up-helper.bash — a run that has ended, with its pull request and its origin,
# and the words that the suites of the follow-up share.
# shellcheck shell=bash disable=SC2034,SC2154 # the suites read these; bats sets status and output

follow_up_setup() {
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
  # As git reads it from $WORK, where every test stands. The run keeps a hash of
  # it, so it must be the same words in the project that is copied and in a copy.
  ORIGIN=../origin.git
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
# pushed: a copy of the one that ended_fresh built for this file. gh is made anew,
# because its stub names the test's own folder.
ended() {
  start_copy origin.git
  github open true
}

ended_fresh() {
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

# asked — a follow-up with one fix and the yes for it.
asked() {
  ended
  p follow-up-start "$F" me
  fix one
  tested
  p follow-up-approve "$F" "$(git rev-parse HEAD)"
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
