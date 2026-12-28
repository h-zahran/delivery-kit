#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

# Suite for the follow-up: how it ends, and what is known of a push that
# landed, landed in one place of two, was taken back, or was refused.
#
# gh is a stub in every test here, and origin a folder: nothing leaves the
# machine. What the suites of the follow-up share is in follow-up-helper.bash.

load ../../tests/helper
load follow-up-helper

setup() { follow_up_setup; start_ready ended_fresh; }

# --- the end -------------------------------------------------------------------------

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

# --- after the push ------------------------------------------------------------------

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
