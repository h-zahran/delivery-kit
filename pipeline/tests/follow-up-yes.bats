#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

# Suite for the follow-up: what is shown before the person is asked, and the
# yes, which is for one commit and is used up by whatever changes.
#
# gh is a stub in every test here, and origin a folder: nothing leaves the
# machine. What the suites of the follow-up share is in follow-up-helper.bash.

load ../../tests/helper
load follow-up-helper

setup() { follow_up_setup; start_ready ended_fresh; }

# --- what is shown, and the yes ------------------------------------------------------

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

# --- a yes that no longer stands -----------------------------------------------------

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
