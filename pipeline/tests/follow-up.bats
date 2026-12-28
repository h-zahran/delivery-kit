#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

# Suite for the follow-up: work on the pull request of a run that has ended. It
# starts only where the branch, origin and the pull request agree, keeps a
# record of its own, and can be broken off and gone on with. What it shows and
# the yes are in follow-up-yes.bats, the push in follow-up-push.bats.
#
# gh is a stub in every test here, and origin a folder: nothing leaves the
# machine. What the suites of the follow-up share is in follow-up-helper.bash.

load ../../tests/helper
load follow-up-helper

setup() { follow_up_setup; start_ready ended_fresh; }

# --- the start -----------------------------------------------------------------------

@test "the project that each test copies is the one a fresh build gives" {
  start_same ended ended_fresh
}

@test "a follow-up opens a record of its own and holds the lock as a live run does" {
  local head
  ended_fresh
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

# --- while it is open ----------------------------------------------------------------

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

# --- broken off ----------------------------------------------------------------------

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

# --- which run -----------------------------------------------------------------------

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

# --- the documents -------------------------------------------------------------------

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

# --- the skill -----------------------------------------------------------------------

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
