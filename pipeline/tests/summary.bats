#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

# Suite for the end of a run: what it leaves about its checks — the last run of
# the suite, the analyzer, the runtime check, the pull request — and summary,
# which says what of it a record proves, and what was not made sure of.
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
  F=001-demo
  RUN=".delivery-kit/runs/$F"
  SF="$RUN/progress.json"
  LAST="$RUN/last-suite.json"
  PR=https://github.com/acme/app/pull/12
  start_ready begun_fresh
}

p() { bash "$PROG" "$@" > /dev/null || { echo "refused: $*"; return 1; }; }

# begun — a repository on the run's branch, with a run in it: a copy of the one
# that begun_fresh built for this file.
begun() { start_copy; }

begun_fresh() {
  git init -q .
  git symbolic-ref HEAD refs/heads/main
  git config commit.gpgsign false
  git config core.autocrlf false
  printf 'base\n' > a.txt
  printf '.delivery-kit/\n' > .gitignore
  git add a.txt .gitignore
  git commit -q -m base
  git checkout -q -b "$F"
  p init "$F" "$F" main other
  p state-set "$F" config '{"testCommand":"run-the-suite"}'
}

# edit <jq program> — the state file as an older release or a crash left it.
edit() { jq "$1" "$SF" > "$BATS_TEST_TMPDIR/edited" && cp "$BATS_TEST_TMPDIR/edited" "$SF"; }

# at <phase> — the run is in the phase, by an attempt of its own.
at() {
  edit '.current_phase = "'"$1"'" | .timing.attempts += [{id: ((.timing.attempts | length) + 1), phase: "'"$1"'",
    started: "2026-01-02T03:04:05Z", ended: null, outcome: "running"}]'
}

# suite <rc> <TAP lines...> — the suite ran: its key, its output, its record.
suite() {
  local rc="$1" key
  shift
  key="$(bash "$PROG" suite-key "$F" 2>/dev/null)" || key=-
  printf '%s\n' "$@" > "$RUN/suite.tap"
  bash "$PROG" suite-record "$F" "$key" "$RUN/suite.tap" "$rc" > /dev/null 2>&1 || true
}

# is <file> <jq filter> <expected, compact JSON>
is() {
  local got
  got="$(jq -c "$2" "$1" | tr -d '\r')"
  [ "$got" = "$3" ] || { echo "$2 is $got, expected $3"; return 1; }
}

# says <line> [<args...>] — summary exits 0 and prints the whole line.
says() {
  local want="$1"
  shift
  run --separate-stderr bash "$PROG" summary "$F" "$@"
  [ "$status" -eq 0 ] || { echo "summary: status $status: $output $stderr"; return 1; }
  [[ $'\n'"$output"$'\n' == *$'\n'"$want"$'\n'* ]] || { echo "not said: $want"; echo "$output"; return 1; }
}

# origin — a folder that takes the push of the run's branch.
origin() {
  git init -q --bare "$BATS_TEST_TMPDIR/origin.git"
  git remote add origin "$BATS_TEST_TMPDIR/origin.git"
  git push -q origin "$F"
}

# gh_says <check-runs JSON> <status JSON> — a gh that answers the two questions
# about a commit, and writes down each call.
gh_says() {
  printf '%s\n' "$1" > "$BATS_TEST_TMPDIR/runs.json"
  printf '%s\n' "$2" > "$BATS_TEST_TMPDIR/status.json"
  cat > "$BATS_TEST_TMPDIR/bin/gh" <<G
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$BATS_TEST_TMPDIR/gh.log"
case "\$*" in
  *check-runs*) cat "$BATS_TEST_TMPDIR/runs.json" ;;
  */status*) cat "$BATS_TEST_TMPDIR/status.json" ;;
  *) exit 1 ;;
esac
G
  chmod +x "$BATS_TEST_TMPDIR/bin/gh"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

GREEN=(1..2 'ok 1 a' 'ok 2 b')
NOW='It is of the files as they are now.'
CHANGED='The files are not the same now.'
UNKNOWN='Whether it is of the files as they are now is not known.'

# --- the last run of the suite ------------------------------------------------

@test "the project that each test copies is the one a fresh build gives" {
  start_same begun begun_fresh
}

@test "suite-record leaves the last result in the run's folder, with its phase and attempt" {
  begun
  at J
  suite 0 "${GREEN[@]}"
  is "$LAST" '[.status, .verdict, .phase, .attempt, .plan, .ok, .skipped, .rc]' '["done","green","J",1,2,2,0,0]'
  says "Full suite: passed, 2 of 2 tests, run in J. $NOW"
  at N
  suite 1 1..2 'ok 1 a' 'not ok 2 b'
  is "$LAST" '[.verdict, .phase, .attempt, .rc]' '["red","N",2,1]'
  says "Full suite: not passed, run in N: the command exited 1, and its result says: 1 not ok. $NOW"
}

@test "the last result is kept with suiteReuse off, and is held to the files the same way" {
  begun
  p state-set "$F" config '{"testCommand":"run-the-suite","suiteReuse":"off"}'
  at J
  suite 0 "${GREEN[@]}"
  is "$LAST" '[.status, .verdict]' '["done","green"]'
  says "Full suite: passed, 2 of 2 tests, run in J. $NOW"
  printf 'more\n' >> a.txt
  says "Full suite: passed, 2 of 2 tests, run in J. $CHANGED"
}

@test "a commit of the same files keeps the result true, and a new file does not" {
  begun
  at J
  printf 'new\n' > b.txt
  suite 0 "${GREEN[@]}"
  git add b.txt
  git commit -q -m b
  says "Full suite: passed, 2 of 2 tests, run in J. $NOW"
  printf 'x\n' > c.txt
  says "Full suite: passed, 2 of 2 tests, run in J. $CHANGED"
}

@test "files that changed while the suite ran make the result of no known files" {
  local mode key
  begun
  at J
  for mode in commit off; do
    p state-set "$F" config '{"testCommand":"run-the-suite","suiteReuse":"'"$mode"'"}'
    key="$(bash "$PROG" suite-key "$F" 2>/dev/null)" || key=-
    printf '%s\n' "$mode" > made-by-a-test.txt
    printf '%s\n' "${GREEN[@]}" > "$RUN/suite.tap"
    run bash "$PROG" suite-record "$F" "$key" "$RUN/suite.tap" 0
    [ "$status" -eq 1 ]
    is "$LAST" '[.status, .verdict, .files]' '["done","green",null]'
    says "Full suite: passed, 2 of 2 tests, run in J. $UNKNOWN"
  done
}

@test "a run of the suite that left no result hides the result before it" {
  begun
  at J
  suite 0 "${GREEN[@]}"
  at N
  p suite-key "$F"
  says 'Full suite: started in N, and its result is not recorded.'
  # So does one that was run with no start marked, and could not be recorded.
  suite 0 "${GREEN[@]}"
  p state-set "$F" config '{"testCommand":"run-the-suite","testReport":"out.xml"}'
  run bash "$PROG" suite-record "$F" - "$RUN/suite.tap" 1
  [ "$status" -eq 1 ]
  says 'Full suite: not recorded.'
}

@test "a cited result says whose it is, and a look records nothing" {
  local key recorded
  begun
  at J
  suite 0 "${GREEN[@]}"
  recorded="$(jq -r .recordedAt .delivery-kit/suite-results/*.json | tr -d '\r')"
  at N
  p suite-lookup "$F"
  is "$LAST" '[.status, .phase]' '["done","J"]'
  p suite-lookup "$F" --cite
  is "$LAST" '[.status, .verdict, .phase, .attempt]' '["cited","green","N",2]'
  says "Full suite: passed, 2 of 2 tests, recorded $recorded by run $F and cited in N. $NOW"
  # What cannot be cited is no citation.
  printf 'more\n' >> a.txt
  run bash "$PROG" suite-lookup "$F" --cite
  [ "$status" -eq 1 ]
  is "$LAST" .phase '"N"'
}

@test "a test that was skipped is not counted as one that passed" {
  local recorded
  begun
  at J
  p state-set "$F" config '{"testCommand":"run-the-suite","suiteReuseSkips":true}'
  suite 0 1..3 'ok 1 a' 'ok 2 b' 'ok 3 c # SKIP no network'
  recorded="$(jq -r .recordedAt .delivery-kit/suite-results/*.json | tr -d '\r')"
  at N
  p suite-lookup "$F" --cite
  says "Full suite: passed, 2 of 3 tests, 1 skipped, recorded $recorded by run $F and cited in N. $NOW"
}

@test "a project with no test command says that no suite ran" {
  begun
  edit '.gates.B = {testCommand: "none", answer: "go on"}'
  says 'Full suite: none ran: this project has no test command.'
}

# --- the other records --------------------------------------------------------

@test "evidence records the analyzer and the runtime check, and takes no other word" {
  begun
  says 'Analyzer: not recorded.'
  says 'Runtime check: not recorded.'
  at J
  p evidence "$F" analyzer passed
  is "$SF" '.evidence.analyzer | [.outcome, .phase, .attempt]' '["passed","J",1]'
  says 'Analyzer: passed, in J.'
  # Nor does the phase it was recorded in, when that one ran again.
  at J
  says 'Analyzer: passed, in J. The last J recorded none.'
  # A phase that is done proves no result.
  at N
  says 'Analyzer: passed, in J. N recorded none.'
  says 'Not made sure of: the full suite, the analyzer, the review, the runtime check, CI.'
  # J again after N: what the last J did counts, whatever N was.
  at J
  p evidence "$F" analyzer passed
  says 'Analyzer: passed, in J.'
  at J
  says 'Analyzer: passed, in J. The last J recorded none.'
  at N
  p evidence "$F" analyzer failed 'two warnings'
  says 'Analyzer: failed, in N: two warnings.'
  at N.5
  p evidence "$F" runtime skipped $'no\ndevice'
  says 'Runtime check: skipped, in N.5: no?device.'
  local before args
  before="$(cksum < "$SF")"
  for args in 'analyzer ok' 'suite passed' 'analyzer' 'analyzer passed a b'; do
    # shellcheck disable=SC2086 # the words are split on purpose
    run bash "$PROG" evidence "$F" $args
    [ "$status" -eq 1 ] || { echo "taken: $args"; false; }
  done
  [ "$(cksum < "$SF")" = "$before" ]
}

@test "pull-request records what origin holds, and refuses a push that did not land" {
  local head
  begun
  origin
  p pull-request "$F" "$PR"
  head="$(git rev-parse HEAD)"
  is "$SF" '.pullRequest | [.address, .number, .repository, .branch, .head]' "[\"$PR\",12,\"acme/app\",\"$F\",\"$head\"]"
  is "$SF" .pr_url "\"$PR\""
  # The push address may hold a password: only a hash of it is kept.
  [[ "$(cat "$SF")" != *origin.git* ]] || { echo 'the push address is in the state file'; false; }
  says "Pull request: $PR. Commit ${head:0:12} was pushed."
  printf 'more\n' >> a.txt
  git commit -q -a -m more
  says "Pull request: $PR. Commit ${head:0:12} was pushed. 1 commit after it is not pushed."
  # What passed for the commit that was pushed says nothing of that one.
  gh_says '{"check_runs":[{"name":"a","status":"completed","conclusion":"success"}]}' '{"statuses":[]}'
  says 'CI: passed for that commit: 1 check.' --ci
  [[ "$output" == *'Not made sure of: '*', CI.' ]] || { echo "$output"; false; }
  run bash "$PROG" pull-request "$F"
  [ "$status" -eq 1 ]
  [[ "$output" == *'the push did not land'* ]] || { echo "$output"; false; }
  is "$SF" .pullRequest.head "\"$head\""
  git push -q origin "$F"
  p pull-request "$F"
  is "$SF" .pullRequest.head "\"$(git rev-parse HEAD)\""
  # A branch that was rewritten since does not hold that commit.
  head="$(git rev-parse HEAD)"
  git commit -q --amend -m other
  says "Pull request: $PR. Commit ${head:0:12} was pushed. How the branch stands now is not known."
}

@test "pull-request takes the address of a pull request on GitHub, and nothing else" {
  local bad
  begun
  origin
  for bad in 'https://github.com/acme/app/issues/12' 'http://github.com/acme/app/pull/12' 'https://github.com/acme/app/pull/0' \
    'https://github.com/acme/app/pull/12/files' 'https://evil.example/acme/app/pull/12' $'https://github.com/acme/app/pull/12\nx' \
    'https://github.com/acme/../pull/12' ''; do
    run bash "$PROG" pull-request "$F" "$bad"
    [ "$status" -eq 1 ] || { echo "taken: $bad"; false; }
  done
  is "$SF" '.pullRequest' null
  # With no address and none recorded there is nothing to go by.
  run bash "$PROG" pull-request "$F"
  [ "$status" -eq 1 ]
  git checkout -q main
  run bash "$PROG" pull-request "$F" "$PR"
  [ "$status" -eq 1 ]
  [[ "$output" == *"is not on the run's branch"* ]] || { echo "$output"; false; }
}

# --- the summary --------------------------------------------------------------

@test "summary says ten lines for a run that recorded nothing, and claims nothing" {
  begun
  edit 'del(.timing, .commits)'
  run --separate-stderr bash "$PROG" summary "$F"
  [ "$status" -eq 0 ]
  [ "$output" = 'Time: not recorded.
Commits: none is recorded.
Full suite: not recorded.
Analyzer: not recorded.
Review: not recorded.
Runtime check: not recorded.
Accepted by you: nothing is recorded.
Pull request: none is recorded.
CI: not read.
Not made sure of: the full suite, the analyzer, the review, the runtime check, CI.' ] || { echo "$output"; false; }
}

@test "summary says the time, the commits, the findings and what the person accepted" {
  begun
  edit '.current_phase = "DONE"
    | .timing = {version: 1, started: "2026-01-02T03:00:00Z", startedFrom: "init", ended: "2026-01-02T04:12:10Z",
        attempts: [{id: 1, phase: "K", started: "2026-01-02T03:00:00Z", ended: "2026-01-02T04:12:10Z", outcome: "done"}],
        waits: [{id: 1, attempt: 1, phase: "K", kind: "commit", shown: "2026-01-02T03:10:00Z", answered: "2026-01-02T03:24:59Z", outcome: "answered"}]}
    | .commits = [{sha: "a", kind: "spec"}, {sha: "b", kind: "piece"}, {sha: "c", kind: "piece"}, "old"]
    | .gates = {K: {answer: "yes"}, J: {answer: "go on\nwith two"}, N: "old shape"}
    | .measurements.i = {parts: {contract: {status: "done", seconds: 1}, security: {status: "done", seconds: 1}, tests: {status: "done", seconds: 1},
          bugs: {status: "skipped", reason: "x"}, simplify: {status: "done", seconds: 1}},
        findings: {status: "read", byLens: {contract: {CRITICAL: 0, HIGH: 1, MEDIUM: 0, LOW: 2, fixed: 2, deferred: 0, declined: 1},
          tests: {CRITICAL: 0, HIGH: 0, MEDIUM: 0, LOW: 1, fixed: 1, deferred: 0, declined: 0}}}}'
  says 'Time: 1 h 12 min, and 14 min of it waited for you.'
  says 'Commits: 4 (1 spec, 2 piece, 1 of an older release).'
  says 'Review: 4 findings (1 HIGH, 3 LOW): 3 fixed, 1 declined. Not run: bugs.'
  says 'Accepted by you: at J: "go on?with two"; at N: "old shape".'
  edit '.gates.J.answer = "auto" | del(.gates.N) | .measurements.i.parts.simplify = {status: "running"}'
  says 'Accepted by you: nothing is recorded.'
  says 'Review: 4 findings (1 HIGH, 3 LOW): 3 fixed, 1 declined. Not run: bugs. Not recorded: simplify.'
  # A wait nobody measured makes the time that was waited unknown.
  edit '.timing.waits[0].answered = null | .timing.waits[0].outcome = "interrupted"'
  says 'Time: 1 h 12 min. How much of it waited for you is not known.'
  edit '.timing.waits = [] | .gates = {}'
  says 'Time: 1 h 12 min, and none of it waited for you.'
}

@test "summary reads CI once, for the commit that was pushed" {
  local head
  begun
  origin
  gh_says '{"total_count":0,"check_runs":[]}' '{"state":"pending","statuses":[]}'
  says 'CI: not read: no pull request is recorded.' --ci
  [ ! -e "$BATS_TEST_TMPDIR/gh.log" ]
  p pull-request "$F" "$PR"
  head="$(git rev-parse HEAD)"
  says 'CI: not read.'
  [ ! -e "$BATS_TEST_TMPDIR/gh.log" ] || { echo 'gh was asked without --ci'; false; }
  says 'CI: no check is reported for that commit.' --ci
  [ "$(grep -c "repos/acme/app/commits/$head/" "$BATS_TEST_TMPDIR/gh.log")" -eq 2 ] || { cat "$BATS_TEST_TMPDIR/gh.log"; false; }
  # One page after another, and the older kind of check beside the new one.
  gh_says '{"check_runs":[{"name":"a","status":"completed","conclusion":"success"}]}
{"check_runs":[{"name":"b","status":"completed","conclusion":"skipped"}]}' '{"statuses":[{"context":"old","state":"success"}]}'
  says 'CI: passed for that commit: 2 checks, and 1 was skipped.' --ci
  gh_says '{"check_runs":[{"name":"a","status":"in_progress","conclusion":null},{"name":"b","status":"completed","conclusion":"success"}]}' '{"statuses":[]}'
  says 'CI: pending for that commit: 1 of 2 checks has not ended.' --ci
  gh_says '{"check_runs":[{"name":"bu\nild","status":"completed","conclusion":"timed_out"},{"name":"b","status":"queued","conclusion":null}]}' '{"statuses":[{"context":"old","state":"error"}]}'
  says 'CI: failed for that commit: 2 of 3 checks: bu?ild, old.' --ci
  # Only checks that were left out: nothing was checked.
  gh_says '{"check_runs":[{"name":"a","status":"completed","conclusion":"skipped"}]}' '{"statuses":[]}'
  says 'CI: no check ran for that commit: 1 was skipped.' --ci
  # No name in them reaches the screen as it stands.
  gh_says '{"check_runs":[{"name":"a\u202eb\u009bc","status":"completed","conclusion":"failure"}]}' '{"statuses":[]}'
  says 'CI: failed for that commit: 1 of 1 checks: a?b?c.' --ci
  # A word GitHub adds later is no pass.
  gh_says '{"check_runs":[{"name":"a","status":"completed","conclusion":"new_word"}]}' '{"statuses":[]}'
  says 'CI: failed for that commit: 1 of 1 checks: a.' --ci
  for bad in 'not json' '{}' ''; do
    gh_says "$bad" '{"statuses":[]}'
    says 'CI: could not be read.' --ci
  done
  printf '#!/usr/bin/env bash\nexit 4\n' > "$BATS_TEST_TMPDIR/bin/gh"
  says 'CI: could not be read.' --ci
}

@test "CI is read where Windows has gh as gh.cmd alone" {
  local t few="$BATS_TEST_TMPDIR/few"
  begun
  origin
  p pull-request "$F" "$PR"
  gh_says '{"check_runs":[{"name":"a","status":"completed","conclusion":"success"}]}' '{"statuses":[]}'
  # A PATH with no gh on it, wherever this machine keeps its own.
  mkdir -p "$few"
  for t in bash cat git jq rm head awk mktemp mv cut date mkdir tr wc sed grep env sort uname; do
    printf '#!/bin/sh\nexec "%s" "$@"\n' "$(command -v "$t")" > "$few/$t"
    chmod +x "$few/$t"
  done
  run env PATH="$few" "$BASH" "$PROG" summary "$F" --ci
  [[ "$output" == *$'\nCI: could not be read.\n'* ]] || { echo "$output"; false; }
  case "$OSTYPE" in
    # Windows gives a .cmd to cmd.exe, whatever its first line says.
    msys*|cygwin*)
      printf '@"%s" "%s" %%*\r\n' "$(cygpath -w "$BASH")" "$(cygpath -w "$BATS_TEST_TMPDIR/bin/gh")" > "$few/gh.cmd" ;;
    *) cp "$BATS_TEST_TMPDIR/bin/gh" "$few/gh.cmd" ;;
  esac
  chmod +x "$few/gh.cmd"
  run env PATH="$few" "$BASH" "$PROG" summary "$F" --ci
  [[ "$output" == *$'\nCI: passed for that commit: 1 check.\n'* ]] || {
    echo "$output"
    cat "$few/gh.cmd"
    env PATH="$few" gh.cmd api 'repos/acme/app/commits/x/check-runs?per_page=100' || echo "gh.cmd: $?"
    false
  }
}

@test "summary claims all when all is proved, and stops nothing when something cannot be read" {
  begun
  origin
  gh_says '{"check_runs":[{"name":"a","status":"completed","conclusion":"success"}]}' '{"statuses":[]}'
  at I
  edit '.measurements.i = {parts: {contract: {status: "done"}, security: {status: "done"}, tests: {status: "done"}, bugs: {status: "done"}, simplify: {status: "done"}},
    findings: {status: "read", byLens: {}}}'
  at N
  suite 0 "${GREEN[@]}"
  p evidence "$F" analyzer passed
  p pull-request "$F" "$PR"
  at N.5
  p evidence "$F" runtime passed
  says 'Review: no finding.' --ci
  says 'Not made sure of: nothing on this list.' --ci
  # Each of them alone is named.
  edit '.measurements.i.findings.unreadableLines = 2'
  says 'Review: no finding. Lines of the findings that could not be read: 2.'
  says 'Not made sure of: the review.' --ci
  edit 'del(.measurements.i.findings.unreadableLines) | .measurements.i.parts.bugs.status = "running"'
  says 'Not made sure of: the review.' --ci
  edit '.measurements.i.parts.bugs.status = "done"'
  printf 'x\n' > c.txt
  says 'Not made sure of: the full suite.' --ci
  rm c.txt
  says 'Not made sure of: CI.'
  printf 'not json\n' > "$LAST"
  says 'Full suite: not recorded.'
  # What git cannot answer is not known, and is no reason to stop.
  suite 0 "${GREEN[@]}"
  printf 'x\n' > .git/index
  says "Full suite: passed, 2 of 2 tests, run in N.5. $UNKNOWN"
}

@test "summary needs no lock, reads an ended run, and changes no file" {
  local before
  begun
  at DONE
  p lock-take "$F" other-session
  before="$(cksum "$SF")"
  export CLAUDE_CODE_SESSION_ID=this-session
  says 'Analyzer: not recorded.'
  [ "$(cksum "$SF")" = "$before" ]
  [ "$(find "$RUN" -name '*scratch*' | wc -l)" -eq 0 ]
  edit '.abandoned = {phase: "D"}'
  says 'Analyzer: not recorded.'
  run bash "$PROG" summary "$F" --all
  [ "$status" -eq 1 ]
}

# --- the texts that make a run use them ------------------------------------------

@test "J, N, N.5 and L record what the summary reads, and DONE shows it as it is" {
  local flat say
  # rule <phase> — the words of what the phase is given, on one line.
  rule() { bash "$PROG" rules "$1" | tr -s '\n ' '  '; }
  for say in J N; do
    flat="$(rule "$say")"
    [[ "$flat" == *'Each time the analyzer ends, record what it came to with `progress.sh evidence <feature> analyzer <passed|failed|skipped> ["<why>"]`'* ]] || { echo "$say does not record the analyzer"; false; }
    [[ "$flat" == *'`suite-lookup <feature> --cite` that exits 0'* ]] || { echo "$say cites without a record"; false; }
  done
  flat="$(rule N.5)"
  [[ "$flat" == *'`progress.sh evidence <feature> runtime <passed|failed|skipped> ["<why>"]`: `skipped` where no strategy applied.'* ]]
  for say in L M N; do
    flat="$(rule "$say")"
    [[ "$flat" == *'after each later push `progress.sh pull-request <feature>` does. A refusal is said, and stops nothing.'* ]] || { echo "$say does not record a push"; false; }
  done
  flat="$(rule DONE)"
  [[ "$flat" == *'Then show what `progress.sh summary <feature> --ci` prints, every line, in the person'"'"'s language and with nothing made better than it says: `not recorded`, `not known` and `pending` stay so. It reads CI once; wait for nothing.'* ]]
  [[ "$flat" == *'Nothing here stops DONE.'* ]]
}
