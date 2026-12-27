#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

# Suite for what a run says to the person beside it, and for the one answer they
# can type in advance: --review-mode, the line that says where the run is, the
# notice of each stop, and the summary at the end.

load ../../tests/helper

setup() {
  PROG="$ROOT/pipeline/scripts/progress.sh"
  WORK="$BATS_TEST_TMPDIR/work"
  mkdir -p "$WORK"
  cd "$WORK" || return 1
  F=001-demo
  SF=".delivery-kit/runs/$F/progress.json"
}

p() { bash "$PROG" "$@" > /dev/null || { echo "refused: $*"; return 1; }; }

begun() {
  p init "$F" "$F" main other
  p state-set "$F" test_baseline '"12 ok, 0 not ok"'
}

# is <jq filter> <expected, compact JSON> — the state file's answer.
is() {
  local got
  got="$(jq -c "$1" "$SF" | tr -d '\r')"
  [ "$got" = "$2" ] || { echo "$1 is $got, expected $2"; return 1; }
}

# edit <jq program> — the state file as an older release or a crash left it.
edit() { jq "$1" "$SF" > "$BATS_TEST_TMPDIR/edited" && cp "$BATS_TEST_TMPDIR/edited" "$SF"; }

# keeps <status> <words of its answer> <args...> — it ends so, says so, and the
# state file holds the same bytes.
keeps() {
  local want="$1" says="$2" before
  shift 2
  before="$(cksum < "$SF")"
  run bash "$PROG" "$@"
  [ "$status" -eq "$want" ] || { echo "$*: status $status: $output"; return 1; }
  [[ "$output" == *"$says"* ]] || { echo "$* said: $output"; return 1; }
  [ "$(cksum < "$SF")" = "$before" ] || { echo "$*: the state file changed"; return 1; }
}

# --- --review-mode ------------------------------------------------------------

@test "--review-mode is recorded with where it came from, and is no wait" {
  begun
  run bash "$PROG" review-mode "$F" commits
  [ "$status" -eq 0 ]
  [ "$output" = 'review mode: commits, from --review-mode' ] || { echo "$output"; false; }
  is .gates.G '{"reviewMode":"commits","reviewModeFrom":"--review-mode"}'
  is '.timing.waits' '[]'
  # It answers the second half alone: who builds is still open.
  is '.current_phase' '"preflight"'
  p phase-start "$F" G
  [ "$(bash "$PROG" board "$F" | jq -r .gate | tr -d '\r')" = implementer ]
  keeps 1 "needs G's answer" phase-start "$F" H
}

@test "--review-mode keeps an implementer answer an older release wrote as a word" {
  begun
  edit '.gates.G = "claude"'
  p review-mode "$F" pauses
  is .gates.G '{"answer":"claude","reviewMode":"pauses","reviewModeFrom":"--review-mode"}'
}

@test "--review-mode never replaces an answer that is there" {
  begun
  p state-set "$F" gates G '{"answer":"claude","reviewMode":"pauses"}'
  keeps 0 'review mode: pauses, as this run recorded it; --review-mode commits changes nothing' review-mode "$F" commits
  keeps 0 'review mode: pauses, as this run recorded it' review-mode "$F" pauses
}

@test "--review-mode is not used where the run has no review of its pieces" {
  begun
  local v
  for v in '{"answer":"handoff"}' '"handoff"' '"handoff: cheaper"'; do
    edit ".gates.G = $v"
    keeps 0 'review mode: not used' review-mode "$F" commits
  done
  # A run whose G ended without one keeps its single commit for its life.
  edit '.gates.G = {answer: "claude"} | .completed_phases = ["G"]'
  keeps 0 'review mode: not used' review-mode "$F" commits
}

@test "--review-mode takes two words, and nothing that looks like one" {
  begun
  local v
  for v in '' commit Commits pause 'commits ' 'commits pauses' ask true null; do
    keeps 1 'commits or pauses' review-mode "$F" "$v"
  done
  keeps 1 'usage: review-mode' review-mode "$F"
  keeps 1 'usage: review-mode' review-mode "$F" commits pauses
}

@test "no other write drops or changes a recorded review mode, or says where one came from" {
  begun
  local v
  # A source is never written by hand: only the command says it was typed.
  keeps 1 'gates.G.reviewMode' state-set "$F" gates G '{"answer":"claude","reviewMode":"commits","reviewModeFrom":"--review-mode"}'
  p review-mode "$F" commits
  for v in '{"answer":"claude"}' '"claude"' 'null' '{"answer":"claude","reviewMode":"commits"}' \
    '{"answer":"claude","reviewMode":"pauses","reviewModeFrom":"--review-mode"}' \
    '{"answer":"claude","reviewMode":"commits","reviewModeFrom":"a file"}'; do
    keeps 1 'gates.G.reviewMode' state-set "$F" gates G "$v"
    keeps 1 'gates.G.reviewMode' state-set "$F" gates "{\"G\": $v}"
  done
  keeps 1 'gates.G.reviewMode' state-set "$F" gates '{}'
  v='{"answer":"claude","reviewMode":"commits","reviewModeFrom":"--review-mode"}'
  p state-set "$F" gates G "$v"
  is .gates.G "$v"
  p state-set "$F" gates "{\"G\": $v, \"C\": \"none\"}"
  is .gates.C '"none"'
  # An answer the owner gave when asked is kept the same way.
  edit '.gates.G = {answer: "claude", reviewMode: "pauses"}'
  keeps 1 'gates.G.reviewMode' state-set "$F" gates G '{"answer":"claude","reviewMode":"commits"}'
  # Before there is one, G's own write records it.
  edit '.gates = {}'
  p state-set "$F" gates G '{"answer":"claude","reviewMode":"commits"}'
}

@test "a review mode typed in advance is no wait that was missed" {
  begun
  p review-mode "$F" commits
  p phase-start "$F" G
  p state-set "$F" gates G '{"answer":"claude","reviewMode":"commits","reviewModeFrom":"--review-mode"}'
  run --separate-stderr bash "$PROG" phase-done "$F" G
  [ "$status" -eq 0 ]
  [ -z "$stderr" ] || { echo "$stderr"; false; }
  # The control: the same answer, given when asked, with no question recorded.
  edit '.gates.G = {answer: "claude", reviewMode: "commits"}'
  run --separate-stderr bash "$PROG" phase-done "$F" G
  [[ "$stderr" == *'no question was recorded there'* ]]
}

# --- where the run is -----------------------------------------------------------

# line <expected> <args...> — the first line the command prints.
line() {
  local want="$1"
  shift
  run --separate-stderr bash "$PROG" "$@"
  [ "$status" -eq 0 ] || { echo "$*: status $status: $stderr"; return 1; }
  [ "${lines[0]}" = "$want" ] || { printf '%s\n  said %s\n  not  %s\n' "$*" "${lines[0]}" "$want"; return 1; }
}

@test "phase-start says first where the run is, what is next, and the next planned stop" {
  begun
  line '[3 of 20] C — clarify. Next: C.5 — spec quality gate. It stops for you here when it has questions.' phase-start "$F" C
  # The rules come after it, and a blank line stands between.
  [ -z "$(bash "$PROG" phase-start "$F" C | sed -n 2p)" ]
  bash "$PROG" phase-start "$F" C | sed -n 3p | grep -qF '**C — clarify'
  line '[2 of 20] B — specify. Next: C — clarify. Next planned stop: C — clarify, when it has questions.' phase-start "$F" B
  line '[4 of 20] C.5 — spec quality gate. Next: D — plan. Next planned stop: G — implementer.' phase-start "$F" C.5
  line '[9 of 20] G — implementer. Next: H — implement. It stops for you here.' phase-start "$F" G
  p state-set "$F" gates G '{"answer":"claude","reviewMode":"commits"}'
  line '[9 of 20] G — implementer. Next: H — implement. Next planned stop: K — commit.' phase-start "$F" G
  line '[10 of 20] H — implement. Next: H.5 — converge. Next planned stop: K — commit.' phase-start "$F" H
  line '[15 of 20] K — commit. Next: L — push and pull request. It stops for you here.' phase-start "$F" K
  p state-set "$F" gates K '{"answer":"yes"}'
  line '[15 of 20] K — commit. Next: L — push and pull request. Next planned stop: L — push and pull request.' phase-start "$F" K
  line '[17 of 20] M — pull request comments. Next: N — re-verify. No planned stop is left.' phase-start "$F" M
  line '[20 of 20] O — release. Next: DONE. No planned stop is left.' phase-start "$F" O
  line '[20 of 20] DONE. The run ends here.' phase-start "$F" DONE
}

@test "a pause, a package, a joint answer and a release each have their own words" {
  begun
  p state-set "$F" gates G '{"answer":"claude","reviewMode":"pauses"}'
  line '[7 of 20] F — analyze. Next: F.5 — test baseline. Next planned stop: H — implement, before each piece is committed.' phase-start "$F" F
  line '[10 of 20] H — implement. Next: H.5 — converge. It stops for you here before each piece is committed.' phase-start "$F" H
  line '[13 of 20] I — deep review. Next: J — analyzer and full suite. Next planned stop: K — commit.' phase-start "$F" I
  p state-set "$F" gates K '{"answer":"yes","joint":true}'
  p state-set "$F" gates L '{"answer":"yes","joint":true}'
  p state-set "$F" config releaseCommand '"npm publish"'
  line '[15 of 20] K — commit. Next: L — push and pull request. Next planned stop: O — release.' phase-start "$F" K
  line '[20 of 20] O — release. Next: DONE. It stops for you here.' phase-start "$F" O
  # An answer that is recorded is not asked again.
  p state-set "$F" gates O '{"answer":"no"}'
  line '[20 of 20] O — release. Next: DONE. No planned stop is left.' phase-start "$F" O
  edit 'del(.gates.O)'
  # A blank command is none: O asks nothing.
  p state-set "$F" config releaseCommand '" "'
  line '[20 of 20] O — release. Next: DONE. No planned stop is left.' phase-start "$F" O
}

@test "a run that builds from a package waits at H once, and works there the second time" {
  begun
  p state-set "$F" gates G '{"answer":"handoff"}'
  line '[9 of 20] G — implementer. Next: H — implement. Next planned stop: H — implement, until the report on the package is back.' phase-start "$F" G
  line '[10 of 20] H — implement. Next: H.5 — converge. It waits here until the report on the package is back.' phase-start "$F" H
  line '[10 of 20] H — implement. Next: H.5 — converge. It waits here until the report on the package is back.' where "$F"
  line '[10 of 20] H — implement. Next: H.5 — converge. Next planned stop: K — commit.' phase-start "$F" H
  line '[10 of 20] H — implement. Next: H.5 — converge. Next planned stop: K — commit.' where "$F"
}

@test "who builds, answered in the settings, leaves G only what is still open" {
  begun
  p state-set "$F" config implementer '"handoff"'
  line '[7 of 20] F — analyze. Next: F.5 — test baseline. Next planned stop: H — implement, until the report on the package is back.' phase-start "$F" F
  p state-set "$F" config implementer '"ask"'
  line '[7 of 20] F — analyze. Next: F.5 — test baseline. Next planned stop: G — implementer.' phase-start "$F" F
  p state-set "$F" config implementer '"claude"'
  line '[7 of 20] F — analyze. Next: F.5 — test baseline. Next planned stop: G — implementer.' phase-start "$F" F
  p review-mode "$F" commits
  line '[7 of 20] F — analyze. Next: F.5 — test baseline. Next planned stop: K — commit.' phase-start "$F" F
}

@test "the flags of this command line change the line, and none is taken from a record" {
  begun
  p state-set "$F" gates '{"G":{"answer":"claude","reviewMode":"commits"},"K":{"answer":"auto"},"L":{"answer":"auto"}}'
  p state-set "$F" config releaseCommand '"npm publish"'
  # K was collapsed by an earlier --auto: without it now, K asks again.
  line '[13 of 20] I — deep review. Next: J — analyzer and full suite. Next planned stop: K — commit.' phase-start "$F" I
  line '[13 of 20] I — deep review. Next: J — analyzer and full suite. Next planned stop: O — release.' phase-start "$F" I --auto
  line '[13 of 20] I — deep review. Next: J — analyzer and full suite. No planned stop is left.' phase-start "$F" I --auto --auto-release
  line '[13 of 20] I — deep review. Next: J — analyzer and full suite. The run stops after J — analyzer and full suite (--until).' phase-start "$F" I --until J
  line '[13 of 20] I — deep review. Next: J — analyzer and full suite. The run stops after this phase (--until).' phase-start "$F" I --until I
  # A stop that comes first is named first, also in the phase the run ends with.
  line '[13 of 20] I — deep review. Next: J — analyzer and full suite. Next planned stop: K — commit.' phase-start "$F" I --until K
  edit '.gates = {}'
  line '[7 of 20] F — analyze. Next: F.5 — test baseline. The dry run stops after F.5 — test baseline.' phase-start "$F" F --dry-run
  line '[2 of 20] B — specify. Next: C — clarify. Next planned stop: C — clarify, when it has questions.' phase-start "$F" B --dry-run --auto
}

@test "a flag that is none leaves the line out, and the phase starts" {
  begun
  local bad
  for bad in --atuo '--until' '--until Z' 'auto' '--until B C'; do
    # shellcheck disable=SC2086 # the words of a command line
    run --separate-stderr bash "$PROG" phase-start "$F" C $bad
    [ "$status" -eq 0 ] || { echo "$bad: $status $stderr"; false; }
    [[ "${lines[0]}" == '**C — clarify'* ]] || { echo "$bad: ${lines[0]}"; false; }
    [[ "$stderr" == *'the line that says where the run is'* ]] || { echo "$bad: said $stderr"; false; }
    is .current_phase '"C"'
    # Asked for by itself, the same words are a fault.
    run bash "$PROG" where "$F" $bad
    [ "$status" -eq 1 ] || { echo "where $bad: $status"; false; }
  done
}

@test "a state file the line cannot be made from still starts the phase" {
  begun
  edit '.gates = {C: 7, G: [1], H: "x"} | .config = "none" | .timing = 3'
  line '[7 of 20] F — analyze. Next: F.5 — test baseline. Next planned stop: G — implementer.' phase-start "$F" F
  edit '.gates = "lost"'
  line '[7 of 20] F — analyze. Next: F.5 — test baseline. Next planned stop: G — implementer.' phase-start "$F" F
}

@test "rules says where the run is before there is a state file" {
  mkdir none
  cd none
  line '[pre-flight] probe and decide. Next: A — extract the seed. Next planned stop: C — clarify, when it has questions.' rules preflight
  line '[1 of 20] A — extract the seed. Next: B — specify. Next planned stop: C — clarify, when it has questions.' rules A B
  line '[1 of 20] A — extract the seed. Next: B — specify. The run stops after B — specify (--until).' rules A B --until B
  # A later phase has a state file: where says it, and rules does not guess.
  bash "$PROG" rules H | grep -qF '**H — implement.**'
  run bash "$PROG" rules H
  [[ "${lines[0]}" == '**H — implement.**'* ]] || { echo "${lines[0]}"; false; }
}

@test "where names the piece of H, and reads nothing else" {
  begun
  mkdir -p specs/001-demo
  printf '%s\n' '# Tasks' '## Phase 1: Setup' '- [ ] T001 a' '## Phase 2: Reader' '- [ ] T002 b' '- [ ] T003 c' '## Notes' '- [ ] T9 x' '## Phase 3: Writer' '- [ ] T004 d' > specs/001-demo/tasks.md
  p state-set "$F" gates G '{"answer":"claude","reviewMode":"commits"}'
  p state-set "$F" artifacts tasks '"specs/001-demo/tasks.md"'
  p phase-start "$F" H
  keeps 0 'Piece 1 of 3: Phase 1: Setup' where "$F"
  edit '.commits = [{sha: "a", kind: "piece", piece: "Phase 1: Setup"}]'
  keeps 0 'Piece 2 of 3: Phase 2: Reader' where "$F"
  edit '.commits = [{sha: "a", kind: "piece", piece: "Phase 1: Setup"}, {sha: "b", kind: "converge", piece: "Phase 2: Reader"}, {sha: "c", kind: "piece", piece: "Phase 3: Writer"}]'
  keeps 0 'All 3 pieces are committed.' where "$F"
  # A numbered sub-phase is no piece: piece-next refuses one with open tasks.
  printf '%s\n' '## Phase 1.1: Early' '- [ ] T000 z' '## Phase 1: Setup' '- [ ] T001 a' > specs/001-demo/tasks.md
  edit '.commits = []'
  keeps 0 'Piece 1 of 1: Phase 1: Setup' where "$F"
  # A heading is data: what could move the cursor or hide text is not printed raw.
  printf '## Phase 1: a\033[2Jb\n- [ ] T001 a\n' > specs/001-demo/tasks.md
  edit '.commits = []'
  run bash "$PROG" where "$F"
  [ "$status" -eq 0 ]
  [[ "$output" != *$'\033'* ]] || { echo "$output"; false; }
  [[ "$output" == *'Piece 1 of 1:'* ]] || { echo "$output"; false; }
  # No tasks file, no pieces: the line stands alone.
  rm specs/001-demo/tasks.md
  run bash "$PROG" where "$F"
  [ "${#lines[@]}" -eq 1 ] || { echo "$output"; false; }
  # The single-commit flow has no pieces to count.
  edit '.gates.G = "claude" | .completed_phases = ["G"]'
  run bash "$PROG" where "$F"
  [ "${#lines[@]}" -eq 1 ] || { echo "$output"; false; }
}

@test "where needs no lock, and says that an ended run has ended" {
  begun
  p lock-take "$F" other-session
  CLAUDE_CODE_SESSION_ID=mine line '[pre-flight] probe and decide. Next: A — extract the seed. Next planned stop: C — clarify, when it has questions.' where "$F"
  p lock-release "$F" --other-session
  p phase-start "$F" D
  p abandon "$F"
  line 'The run was ended by its owner in D — plan.' where "$F"
  edit 'del(.abandoned) | .current_phase = "DONE"'
  line '[20 of 20] DONE. The run ends here.' where "$F"
}

# --- the notice of a stop ---------------------------------------------------------

# The kinds that wait for an answer, and those that end or park the run.
ASKS='clarify implementer builder review pause commit commit-and-push push release constitution gitignore resume tracked tests limit tool outside rejected runtime pending'
ENDS='stopped handoff failed done'

@test "each kind of stop says what it waits for, why, and what comes after" {
  local k
  for k in $ASKS other-thing; do
    run bash "$PROG" notice "$k" "$F"
    [ "$status" -eq 0 ] || { echo "$k: $output"; false; }
    [ "${#lines[@]}" -eq 4 ] || { echo "$k: $output"; false; }
    [[ "${lines[0]}" == 'Waiting for: '* && "${lines[1]}" == 'Why: '* && "${lines[2]}" == 'After your answer: '* ]] || { echo "$k: $output"; false; }
    [[ "${lines[3]}" == "Notification: Delivery pipeline, $F: it waits for you — "* ]] || { echo "$k: ${lines[3]}"; false; }
  done
  for k in $ENDS; do
    run bash "$PROG" notice "$k" "$F"
    [ "${#lines[@]}" -eq 4 ] || { echo "$k: $output"; false; }
    [[ "${lines[0]}" == 'The run '* && "${lines[1]}" == 'Why: '* && "${lines[2]}" == 'To go on: '* ]] || { echo "$k: $output"; false; }
    [[ "${lines[3]}" == "Notification: Delivery pipeline, $F: "* ]] || { echo "$k: ${lines[3]}"; false; }
  done
}

@test "each kind has words of its own, and an unknown one gets the general form" {
  local k all='' one general
  general="$(bash "$PROG" notice other-thing)"
  for k in $ASKS $ENDS; do
    one="$(bash "$PROG" notice "$k")"
    [ "$one" != "$general" ] || { echo "$k has no words of its own"; false; }
    [[ "$all" != *"$one"* ]] || { echo "$k says what another kind says"; false; }
    all="$all$one"
  done
  # With no run named yet, the notification names none.
  [[ "$general" == *$'\nNotification: Delivery pipeline: it waits for you — a question'* ]] || { echo "$general"; false; }
}

@test "a notification stays under the tool's 200 characters, and holds no more than the run's name" {
  local k long note
  long="$(printf 'n%.0s' {1..180})"
  for k in $ASKS $ENDS other-thing; do
    note="$(bash "$PROG" notice "$k" "$F" | sed -n 's/^Notification: //p')"
    [ "${#note}" -lt 200 ] || { echo "$k: ${#note}"; false; }
    note="$(bash "$PROG" notice "$k" "$long" | sed -n 's/^Notification: //p')"
    [ "${#note}" -lt 200 ] || { echo "$k, a long name: ${#note}"; false; }
    [[ "$note" != *"$long"* ]]
  done
  # A kind the script does not know is not repeated: it is the run's own word.
  run bash "$PROG" notice my-secret-plan "$F"
  [[ "$output" != *my-secret-plan* ]]
}

@test "notice needs no jq, no git and no state file, and refuses a wrong kind" {
  local shell
  shell="$(command -v bash)"
  mkdir none tools
  cd none
  PATH="$WORK/tools" run "$shell" "$PROG" notice commit "$F"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ -z "$(ls -A)" ]
  local bad
  for bad in '' 'two words' Commit 'a/b' "$(printf 'k%.0s' {1..41})"; do
    run bash "$PROG" notice "$bad" "$F"
    [ "$status" -eq 1 ] || { echo "$bad: $status"; false; }
  done
  run bash "$PROG" notice
  [ "$status" -eq 1 ]
  run bash "$PROG" notice commit '../x'
  [ "$status" -eq 1 ]
}

@test "question shown prints the notice, also when the clock refuses the call" {
  begun
  p state-set "$F" gates G '{"answer":"claude","reviewMode":"commits"}'
  p phase-start "$F" K
  run --separate-stderr bash "$PROG" question "$F" shown commit
  [ "$status" -eq 0 ]
  [ "$output" = "$(bash "$PROG" notice commit "$F")" ] || { echo "$output"; false; }
  is '[.timing.waits[] | .kind]' '["commit"]'
  p question "$F" answered
  # Another session holds the lock: the time is not kept, the person still hears.
  p lock-take "$F" other-session
  CLAUDE_CODE_SESSION_ID=mine run --separate-stderr bash "$PROG" question "$F" shown push
  [ "$status" -eq 0 ]
  [[ "$output" == 'Waiting for: '* ]] || { echo "$output"; false; }
  [ -n "$stderr" ]
  is '[.timing.waits[] | .kind]' '["commit"]'
  # No state file at all.
  run --separate-stderr bash "$PROG" question 002-none shown push
  [ "$status" -eq 0 ]
  [[ "$output" == 'Waiting for: '* ]] || { echo "$output"; false; }
  # A wrong call says nothing to the person, and an answer needs no notice.
  run --separate-stderr bash "$PROG" question "$F" shown 'two words'
  [ -z "$output" ]
  run --separate-stderr bash "$PROG" question "$F" answered
  [ -z "$output" ]
}

@test "board and the card say that a question is open, its kind and since when" {
  git init -q .
  printf '.delivery-kit/\n' > .gitignore
  begun
  p lock-take "$F" s-1
  export CLAUDE_CODE_SESSION_ID=s-1
  p phase-start "$F" F.5
  b() { bash "$PROG" board "$F" | jq -c .waiting | tr -d '\r'; }
  c() { jq -c '[has("waiting"), .waiting, .state, .gate]' .delivery-kit/cards/pipeline.json | tr -d '\r'; }
  [ "$(b)" = null ]
  [ "$(c)" = '[false,null,"recorded",null]' ]
  p question "$F" shown implementer
  local at
  at="$(jq -r '.timing.waits[0].shown' "$SF" | tr -d '\r')"
  [ "$(b)" = "{\"kind\":\"implementer\",\"since\":\"$at\"}" ] || { b; false; }
  # gate keeps its meaning: at F.5 no gate is open.
  [ "$(c)" = "[true,{\"kind\":\"implementer\",\"since\":\"$at\"},\"recorded\",null]" ] || { c; false; }
  p question "$F" answered
  [ "$(b)" = null ]
  [ "$(c)" = '[false,null,"recorded",null]' ]
  # A question that nobody answered ends with its phase.
  p question "$F" shown clarify
  p phase-start "$F" F.5
  [ "$(b)" = null ]
}

@test "the two skills name every kind of stop the script knows, and no other" {
  local told known
  known="$(sed -n '/^notice_print()/,/^}/p' "$ROOT/pipeline/scripts/people.sh" | sed -n 's/^    \([a-z-]*\))$/\1/p' | sort)"
  [ "$(wc -l <<<"$known")" -ge 20 ] || { echo "read: $known"; false; }
  told="$({ sed -n '/^Kinds: /,/prints the same\.$/p' "$ROOT/pipeline/skills/pipeline/SKILL.md" | grep -o '`[a-z][a-z-]*`'
    sed -n 's/^.*Kinds: \(.*\), and any other.*/\1/p' "$ROOT/pipeline/skills/follow-up/SKILL.md" | grep -o '`[a-z][a-z-]*`'; } | tr -d '`' | sort)"
  diff <(printf '%s\n' "$known") <(printf '%s\n' "$told") || { echo 'the two skills (right) and the script (left) name different kinds'; false; }
}

@test "the skill says when the line and the notice are shown, and what is sent" {
  local flat
  flat="$(tr -s '\n ' '  ' < "$ROOT/pipeline/skills/pipeline/SKILL.md")"
  while IFS= read -r want; do
    [[ "$flat" == *"$want"* ]] || { echo "the skill does not say: $want"; false; }
  done <<'SAYS'
Give it, `rules` and `where` those of `--auto`, `--auto-release`, `--until <phase>` and `--dry-run` that this run's command has. The first line it prints says where the run is, and the person does not see what a command prints. Write it as text of your own before your next call, in the person's language, its numbers and phase letters as they are. Where one call started more than one phase, write the last line.
It prints a notice: what the run waits for, why, and what comes after the answer. Put those three lines above the question, in the person's language.
Send the words after `Notification:`, in that language and with nothing added, with the `PushNotification` tool where this session has it, once for each stop; with no such tool, or an answer that nothing was sent, go on, and run no command in its place.
SAYS
}
