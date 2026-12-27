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
