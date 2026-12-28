#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

# Suite for the run's card, .delivery-kit/cards/pipeline.json: the small file
# progress.sh leaves for a program that shows how the run stands, and the
# gate rule the card and `board` share. The card is an extra, so half of this
# suite is about the times it cannot be written: the command that was asked
# for must then print, answer and exit exactly as if there were no card.
#
# PROGRESS_SH_UNDER_TEST points the suite at another copy of the script, for
# mutation runs.

load ../../tests/helper

setup() {
  PROG="${PROGRESS_SH_UNDER_TEST:-$ROOT/pipeline/scripts/progress.sh}"
  [ -f "$PROG" ] || { echo "no script at $PROG"; return 1; }
  WORK="$BATS_TEST_TMPDIR/work"
  mkdir -p "$WORK"
  cd "$WORK"
  # The developer's own git settings must not reach this repository: a global
  # ignore file that names .delivery-kit would hide the unignored case.
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  export GIT_CONFIG_NOSYSTEM=1 XDG_CONFIG_HOME="$HOME/.config" GIT_CONFIG_GLOBAL="$HOME/.gitconfig"
  unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
  F=001-demo
  SF=".delivery-kit/runs/$F/progress.json"
  CARD=.delivery-kit/cards/pipeline.json
  empty_repository
  start_ready first_run
}

empty_repository() {
  git init -q .
  printf '.delivery-kit/\n' > .gitignore
}
first_run() { empty_repository; started_fresh; }

p() { bash "$PROG" "$@"; }

# started [session] — run 001-demo, its state file made and its lock taken,
# with the two records H and every later phase ask for: the test baseline and
# G's answer: a copy of the run that was built for this file, or one of its own for
# another session. started_fresh — always one of its own, for a test whose folder
# is not the empty repository that setup makes.
started() {
  if [ $# -eq 0 ]; then start_copy; else started_fresh "$@"; fi
}

started_fresh() {
  p init "$F" "$F" main other > /dev/null
  state '.test_baseline = "1 ok" | .gates.G = {"answer": "handoff"}'
  p lock-take "$F" "${1:-session-one}"
}

# state <jq program> — edits the state file by hand, for a shape no command
# writes: an older pipeline's record, or a broken one.
state() {
  jq "$1" "$SF" > "$BATS_TEST_TMPDIR/t.json"
  mv "$BATS_TEST_TMPDIR/t.json" "$SF"
}

# card_is <jq condition> — the card is one JSON value that holds it, or the
# card is printed. Slurped, as jq 1.6 -e answers 0 for an empty file.
card_is() {
  [ -f "$CARD" ] || { echo "there is no card"; return 1; }
  jq -e -s "length == 1 and (.[0] | $1)" "$CARD" > /dev/null || { echo "not so: $1"; jq -c . "$CARD"; return 1; }
}

# mark_card / card_untouched — a card nothing rewrote is byte for byte the
# mark; card_rewritten says the opposite.
mark_card() { mkdir -p .delivery-kit/cards; printf 'the mark\n' > "$CARD"; }
card_untouched() { [ "$(cat "$CARD")" = 'the mark' ] || { echo "the card was rewritten: $(cat "$CARD")"; return 1; }; }
card_rewritten() { jq -e -s 'length == 1 and .[0].v == 1' "$CARD" > /dev/null 2>&1 || { echo "the card was not rewritten: $(cat "$CARD")"; return 1; }; }

# no_leftovers — no guard and no temporary file stays under .delivery-kit/.
no_leftovers() {
  local left
  left="$(find .delivery-kit \( -name '*.lock' -o -name '*.stale.*' -o -name '*.json.*' \) -print)"
  [ -z "$left" ] || { echo "left behind: $left"; return 1; }
}

# gate_of — the gate `board` names, as JSON.
gate_of() { p board "$F" | jq -c .gate; }

# --- what the card says -------------------------------------------------------

@test "the project that each test copies is the one a fresh build gives" {
  start_same started first_run
}

@test "the card holds these fields and no other" {
  started
  p phase-start "$F" H
  card_is '. == {v: 1, session: "session-one", feature: "001-demo", at: .at, phase: "H", label: "implement", position: 10, total: 20, state: "recorded", pending: 0}'
  card_is '.at | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$")'
  [ "$(LC_ALL=C tr -cd '\r' < "$CARD" | wc -c | tr -d ' ')" = 0 ] || { echo "the card holds a CR"; false; }
  no_leftovers
}

# The names are the ones a person reads in docs/phases.md. Two lists of
# twenty-two rows drift apart one row at a time, so they are held equal whole.
@test "the card's phase names are the ones docs/phases.md gives, in PHASES order" {
  local phases labels want got
  phases="$(awk -F'"' '/^PHASES="/ { print $2; exit }' "$PROG")"
  labels="$(awk -F"'" '/^PHASE_LABELS=/ { print $2; exit }' "$PROG")"
  [ -n "$labels" ] || { echo "PHASE_LABELS did not parse"; false; }
  # shellcheck disable=SC2086 # PHASES is split into words on purpose
  printf '%s\n' $phases > phases.txt
  printf '%s\n' "$labels" | tr '|' '\n' > labels.txt
  got="$(paste -d'|' phases.txt labels.txt)"
  want="$(tr -d '\r' < "$ROOT/pipeline/docs/phases.md" | awk -F' *[|] *' '
    /^## The letters/ { on = 1; next }
    on && /^## / { exit }
    on && NF > 3 && $2 != "Phase" && $2 !~ /^-+$/ {
      gsub(/[*]/, "", $2)
      if ($2 == "pre-flight") $2 = "preflight"
      if ($2 == "DONE") $3 = "done"
      print $2 "|" $3
    }')"
  [ "$(printf '%s\n' "$want" | wc -l | tr -d ' ')" = 22 ] || { echo "the table did not parse: $want"; false; }
  [ "$got" = "$want" ] || { printf 'the docs:\n%s\nthe script:\n%s\n' "$want" "$got"; false; }
}

@test "position counts the twenty phases: pre-flight is 0, a fractional phase counts, DONE is 20" {
  local row ph
  started
  card_is '.phase == "preflight" and .label == "probe and decide" and .position == 0 and .total == 20'
  for row in A:1 C.5:4 G:9 N.5:19 O:20 DONE:20; do
    ph="${row%%:*}"
    p phase-start "$F" "$ph"
    card_is ".phase == \"$ph\" and .position == ${row#*:} and .total == 20"
  done
}

@test "state: recorded in a phase, at-gate at an open question, done at the end" {
  started
  p phase-start "$F" B
  card_is '.state == "recorded" and (has("gate") | not)'
  p phase-start "$F" K
  card_is '.state == "at-gate" and .gate == "commit"'
  p state-set "$F" gates K '{"answer":"yes"}'
  card_is '.state == "recorded" and (has("gate") | not)'
  p phase-start "$F" DONE
  card_is '.state == "done" and .session == "session-one"'
  # The run's last command removes the lock: the run is still done, and the
  # card still says whose it was.
  p lock-release "$F"
  card_is '.state == "done" and .session == "session-one"'
  no_leftovers
}

@test "state: stopped once the lock is released, with the open question still named" {
  started
  p phase-start "$F" K
  p lock-release "$F"
  card_is '.state == "stopped" and .gate == "commit" and .session == "session-one"'
  # A resume takes the lock again, and the card is that session's.
  p lock-take "$F" session-two
  card_is '.state == "at-gate" and .session == "session-two"'
}

@test "state: blocked while the phase's own failure is recorded, stopped or not" {
  started
  p phase-start "$F" H
  p state-set "$F" gates H '{"failure":{"piece":"Phase 1: Setup","output":"hook said no"}}'
  card_is '.state == "blocked"'
  p lock-release "$F"
  card_is '.state == "blocked" and .session == "session-one"'
  # Neither the piece nor the hook's words reach the card.
  ! grep -q 'Setup\|hook said' "$CARD" || { cat "$CARD"; false; }
  p lock-take "$F" session-one
  p state-set "$F" gates H '{}'
  card_is '.state == "recorded"'
}

# A resume runs pre-flight on a run that keeps its place, and the owner is at
# no question while it does.
@test "while a resume runs pre-flight, the card says pre-flight, and then the run's place again" {
  started
  p phase-start "$F" K
  card_is '.phase == "K" and .state == "at-gate" and .gate == "commit"'
  p phase-start "$F" preflight
  card_is '.phase == "preflight" and .position == 0 and .state == "recorded" and (has("gate") | not)'
  [ "$(jq -r .current_phase "$SF")" = K ]
  p phase-done "$F" preflight
  card_is '.phase == "K" and .state == "at-gate" and .gate == "commit"'
  # A hook's refusal belongs to its own phase.
  state '.current_phase = "H" | .gates.H = {"failure": {"output": "no"}}'
  p phase-start "$F" preflight
  card_is '.phase == "preflight" and .state == "recorded"'
  # A pre-flight that stops leaves the place, which is what a resume moves on.
  p lock-release "$F"
  card_is '.phase == "H" and .state == "blocked"'
}

@test "a failure of another phase, or a record of another shape, does not block" {
  started
  p state-set "$F" gates H '{"failure":{"output":"old"}}'
  p phase-start "$F" I
  card_is '.state == "recorded"'
  # J keeps the failures the owner waved through under its own key.
  p phase-start "$F" J
  p state-set "$F" gates J '{"answer":"go on","failure":"three tests","failures":["a"]}'
  card_is '.state == "recorded"'
}

@test "state: abandoned, by the session that held the lock or by none" {
  started
  p phase-start "$F" K
  p abandon "$F"
  card_is '.state == "abandoned" and .phase == "K" and (has("gate") | not) and .session == "session-one"'
  # With no lock left there is no session to name: the one that abandons an
  # old run is not made its owner.
  p init 002-demo b main other > /dev/null
  p lock-take 002-demo session-two
  p lock-release 002-demo
  CLAUDE_CODE_SESSION_ID=session-nine p abandon 002-demo
  card_is '.feature == "002-demo" and .state == "abandoned" and (has("session") | not)'
}

@test "pending counts the open questions, and only those" {
  printf 'keep it?\n' > q1.txt; printf 'say it?\n' > q2.txt; printf 'yes\n' > a.txt
  started
  p phase-start "$F" B
  p ask-later "$F" B q1.txt > /dev/null
  p ask-later "$F" B q2.txt > /dev/null
  card_is '.pending == 2 and .state == "recorded"'
  p answer "$F" P1 a.txt > /dev/null
  card_is '.pending == 1'
  ! grep -q 'keep it\|say it' "$CARD" || { cat "$CARD"; false; }
  # A queue pending-check refuses is not counted, and never as empty.
  local v
  for v in '"x"' '[null]' '[{"id":"P1"}]' null; do
    state ".gates.pending = $v"
    p phase-start "$F" B
    card_is 'has("pending") | not'
  done
  state 'del(.gates.pending)'
  p phase-start "$F" B
  card_is '.pending == 0'
}

@test "a session id that is not a plain name is left out" {
  local id
  p init "$F" "$F" main other > /dev/null
  for id in "$(printf 'a\033[31m')" 'a b' "$(printf 'fine\nnot fine')" "$(printf '%0129d' 0)"; do
    p lock-take "$F" "$id"
    card_is '(has("session") | not) and .feature == "001-demo"'
    p lock-release "$F"
    card_is 'has("session") | not'
  done
  # A lock file holds what someone wrote in it. The shell drops a carriage
  # return and a line feed at the end, so it must not judge the name.
  for id in 'abc\rdef' 'abc\n' '\nabc'; do
    printf '{"feature": "%s", "session": "%s"}\n' "$F" "$id" > .delivery-kit/lock
    p phase-start "$F" B
    card_is '(has("session") | not) and .state == "recorded"'
    p lock-release "$F"
    card_is '(has("session") | not) and .state == "stopped"'
  done
  # Two values in one lock file: the name in one is not the other's.
  printf '{"session": "bob"}\n{"feature": "%s"}\n' "$F" > .delivery-kit/lock
  p lock-release "$F"
  card_is '(has("session") | not) and .state == "stopped"'
  p lock-take "$F" "$(printf '%0128d' 0)"
  card_is '.session | length == 128'
}

# docs/configuration.md is the contract another program is written from: every
# field, state and gate the script can write is named there, and no other.
@test "the documented fields, states and gates are the ones the script writes" {
  local doc="$ROOT/pipeline/docs/configuration.md" table row
  started
  p phase-start "$F" K
  # A field that is only there while a question waits.
  p question "$F" shown commit
  table="$(tr -d '\r' < "$doc" | awk '/^## The run.s card$/ { on = 1; next } on && /^## / { exit } on && /^[|] `/')"
  [ "$(printf '%s\n' "$table" | awk -F' [|] ' '{ print $1 }' | grep -o '`[a-z]*`' | tr -d '`' | sort | tr '\n' ' ')" \
    = "$(jq -r 'keys[]' "$CARD" | tr -d '\r' | sort | tr '\n' ' ')" ] \
    || { echo "the fields differ: $(jq -c keys "$CARD")"; printf '%s\n' "$table"; false; }
  row="$(printf '%s\n' "$table" | grep '^| `state` ' | grep -o '`[a-z-]*`' | tr -d '`' | sort | tr '\n' ' ')"
  [ "$row" = 'abandoned at-gate blocked done recorded state stopped ' ] || { echo "states: $row"; false; }
  row="$(printf '%s\n' "$table" | grep '^| `gate` ' | grep -o '`[a-z-]*`' | tr -d '`' | sort | tr '\n' ' ')"
  [ "$row" = 'clarify commit gate implementer push release review ' ] || { echo "gates: $row"; false; }
}

# --- the gate rule, read through board ----------------------------------------

@test "board names the open question at each gate, and the card names the same" {
  local ph
  started
  state '.config.releaseCommand = "make release"'
  for ph in C:clarify G:implementer K:commit L:push O:release; do
    # At G the question is open until it is answered; after it, it is answered.
    case "$ph" in G:*) state 'del(.gates.G)' ;; K:*) state '.gates.G = {"answer": "handoff"}' ;; esac
    p phase-start "$F" "${ph%%:*}"
    [ "$(gate_of)" = "\"${ph#*:}\"" ] || { echo "$ph: board says $(gate_of)"; false; }
    card_is ".gate == \"${ph#*:}\" and .state == \"at-gate\""
  done
  for ph in B H M DONE; do
    p phase-start "$F" "$ph"
    [ "$(gate_of)" = null ] || { echo "$ph: board says $(gate_of)"; false; }
    card_is 'has("gate") | not'
  done
}

# gates_are <phase> <gates entry, or -> <want> ... — board's gate for each
# shape of the phase's own entry.
gates_are() {
  local ph="$1" got
  shift
  while [ $# -gt 0 ]; do
    if [ "$1" = - ]; then state ".current_phase = \"$ph\" | del(.gates[\"$ph\"])"
    else state ".current_phase = \"$ph\" | .gates[\"$ph\"] = $1"; fi
    got="$(gate_of)" || { echo "board failed at $ph with $1"; return 1; }
    [ "$got" = "$2" ] || { echo "$ph with $1: board says $got, not $2"; return 1; }
    shift 2
  done
}

@test "G asks who builds, then how to review; a plain string is the first answer alone" {
  p init "$F" b main other > /dev/null
  gates_are G - '"implementer"' '{}' '"implementer"' '{"answerSource":"x"}' '"implementer"' \
    '{"answer":"claude"}' '"review"' '"claude"' '"review"' \
    '{"answer":"claude","reviewMode":"commits"}' null '{"answer":"handoff"}' null '"handoff"' null
}

@test "K and L wait for their answer; an entry with none that L cannot explain names nothing" {
  p init "$F" b main other > /dev/null
  gates_are K - '"commit"' '{"list":true}' '"commit"' '{"list":true,"answer":"yes"}' null '"yes"' null '{"answer":"auto"}' null
  # An empty entry is what is left of L's when a joint answer is set aside.
  gates_are L - '"push"' '{}' '"push"' '{"answer":"yes","joint":true}' null '{"dropped":["abc"]}' null '"yes"' null
}

# 39 of this repository's 42 recorded runs have no release command: O then
# records that and asks nothing, so a run at O is not at a question.
@test "O asks only where a release command is set, and C only until it records" {
  p init "$F" b main other > /dev/null
  gates_are O - null
  state '.config.releaseCommand = null'; gates_are O - null
  state '.config.releaseCommand = "  "'; gates_are O - null
  state '.config.releaseCommand = "make release"'
  gates_are O - '"release"' '{}' null '{"ran":true}' null '{"answer":"yes"}' null '"nothing"' null
  gates_are C - '"clarify"' '{}' null '{"passes":1}' null '"none"' null
}

@test "a completed phase asks nothing, and neither does an abandoned run" {
  started
  p phase-start "$F" K
  [ "$(gate_of)" = '"commit"' ]
  p phase-done "$F" K
  [ "$(gate_of)" = null ] || { echo "completed K: $(gate_of)"; false; }
  # A run from before the review question completed G without it.
  state '.current_phase = "G" | .completed_phases = ["G"] | .gates.G = "claude"'
  [ "$(gate_of)" = null ] || { echo "completed G: $(gate_of)"; false; }
  # L entered again, its joint answer set aside as docs/rare-paths.md says:
  # it is in completed_phases still, and it asks.
  state '.current_phase = "L" | .completed_phases = ["L"] | .gates.L = {answer: "yes", joint: true}'
  [ "$(gate_of)" = null ] || { echo "completed L: $(gate_of)"; false; }
  p state-set "$F" gates L "$(p get "$F" '(.gates.L // {}) | del(.joint, .answer, .branch, .title, .head, .body, .parts)')"
  [ "$(gate_of)" = '"push"' ] || { echo "L set aside: $(gate_of)"; false; }
  state '.completed_phases = [] | del(.gates.L)'
  [ "$(gate_of)" = '"push"' ]
  p abandon "$F"
  [ "$(gate_of)" = null ] || { echo "abandoned: $(gate_of)"; false; }
}

# board answered before it knew gates, on any shape of them: it still must.
@test "board answers on gates and config of any shape, and names no question" {
  local v
  p init "$F" b main other > /dev/null
  for v in 7 true '[]' '["claude"]'; do
    gates_are G "$v" null; gates_are K "$v" null; gates_are L "$v" null
  done
  for v in '"x"' '[]' null 7; do
    state ".current_phase = \"K\" | .gates = $v"
    [ "$(gate_of)" = null ] || { echo "gates $v: $(gate_of)"; false; }
  done
  state '.gates = {} | .current_phase = "O" | .config = "x"'
  [ "$(gate_of)" = null ]
}

# --- when the card is not written ---------------------------------------------

@test "no card where git does not ignore its place, and git status stays as it was" {
  printf 'nothing\n' > .gitignore
  started_fresh
  p phase-start "$F" H
  [ ! -e .delivery-kit/cards ] || { echo "a card folder was made"; false; }
  # Ignored as a folder, but the card itself is tracked: still not written.
  printf '.delivery-kit/\n' > .gitignore
  mark_card
  git add -f "$CARD"
  p phase-start "$F" I
  card_untouched
  git rm -q --cached "$CARD"
  p phase-start "$F" J
  card_rewritten
}

# The guard is a folder beside the card, and an old one is removed whole. A
# folder of that name which git tracks is someone's work, not a guard.
@test "nothing in the card's folder is removed when git tracks a file there" {
  started
  mark_card
  mkdir "$CARD.lock"; printf 'mine\n' > "$CARD.lock/notes"
  git add -f "$CARD.lock/notes"
  touch -t 202001010000 "$CARD.lock"
  quiet '' phase-start "$F" H
  card_untouched
  [ "$(cat "$CARD.lock/notes")" = mine ] || { echo "a tracked file was removed"; false; }
  # The card alone ignored: its guard would show in git status, so no card.
  git rm -q --cached "$CARD.lock/notes"; rm -rf "$CARD.lock"
  printf '%s\n' .delivery-kit/runs/ .delivery-kit/lock "$CARD" > .gitignore
  p phase-start "$F" I
  card_untouched
}

# rules_end <phase> — the last line phase-start prints for a phase.
rules_end() { bash "$PROG" rules "$1" | tail -1; }

@test "no card outside a git repository, and the run's commands work" {
  mkdir "$BATS_TEST_TMPDIR/plain"
  cd "$BATS_TEST_TMPDIR/plain"
  export GIT_CEILING_DIRECTORIES="$BATS_TEST_TMPDIR"
  started_fresh
  quiet '' phase-start "$F" H
  [ ! -e .delivery-kit/cards ] || { echo "a card folder was made"; false; }
}

# quiet <want> <args...> — the command succeeds, prints <want> on stdout and
# nothing on stderr. phase-start answers with the rules of its phase: there it
# is asked that nothing follows them, so the card added no word.
quiet() {
  local want="$1"
  shift
  run --separate-stderr bash "$PROG" "$@"
  if [ "$1" = phase-start ]; then want="$(rules_end "$3")"; output="${output##*$'\n'}"; fi
  [ "$status" -eq 0 ] || { echo "$* failed: $stderr"; return 1; }
  [ "$output" = "$want" ] || { echo "$* printed: $output"; return 1; }
  [ -z "$stderr" ] || { echo "$* said: $stderr"; return 1; }
}

@test "a card's place that cannot be written leaves the command as it was" {
  printf 'keep it?\n' > q1.txt
  started
  # The folder's name is taken by a file.
  rm -rf .delivery-kit/cards; printf 'x\n' > .delivery-kit/cards
  quiet '' phase-start "$F" B
  quiet P1 ask-later "$F" B q1.txt
  [ "$(cat .delivery-kit/cards)" = x ]
  # The card's name is taken by a folder: nothing is put inside it.
  rm .delivery-kit/cards; mkdir -p "$CARD"
  quiet '' phase-start "$F" C
  [ -z "$(ls -A "$CARD")" ] || { ls -A "$CARD"; false; }
  [ "$(jq -r .current_phase "$SF")" = C ]
  no_leftovers
}

# A pipe with no writer holds its reader for ever: the lock is read only when
# it is a file.
@test "a lock that is not a file does not hold the command" {
  started
  mark_card
  rm .delivery-kit/lock
  mkfifo .delivery-kit/lock 2> /dev/null || mkdir .delivery-kit/lock
  bash "$PROG" phase-start "$F" B > out.txt 2>&1 3>&- &
  local pid=$! n=0
  while kill -0 "$pid" 2> /dev/null && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
  # One writer that comes and goes frees the reader, so none outlives the test.
  [ "$n" -lt 100 ] || { : > .delivery-kit/lock; echo "it waits for the pipe"; false; }
  wait "$pid"
  [ "$(tail -1 out.txt)" = "$(rules_end B)" ] || { cat out.txt; false; }
  card_untouched
  no_leftovers
}

@test "a state file that is not one valid state makes no card" {
  local v
  started
  cp "$SF" good.json
  for v in 'cat good.json good.json' 'jq ".current_phase = \"ZZ\"" good.json' \
           'jq ".completed_phases = {\"a\": \"B\"}" good.json' 'printf "[]\n"'; do
    p lock-release "$F"
    eval "$v" > "$SF"
    mark_card
    quiet '' lock-take "$F" session-one
    card_untouched || { echo "with: $v"; false; }
    cp good.json "$SF"
  done
}

@test "a card that is a link is left alone, and so is what it leads to" {
  started
  printf 'mine\n' > mine.txt
  rm "$CARD"
  ln -s ../../mine.txt "$CARD" 2> /dev/null || true
  # Git Bash copies where it cannot link: then there is no link to test.
  if [ -L "$CARD" ]; then
    quiet '' phase-start "$F" B
    [ -L "$CARD" ] || { echo "the link was replaced"; false; }
    [ "$(cat mine.txt)" = mine ]
  fi
}

# The failure is planted in the card's own jq call: the shim fails the one
# that is given the phase names, and runs every other as it is.
@test "a card that cannot be built leaves the old card whole, never an empty one" {
  local real
  started
  real="$(command -v jq)"
  mkdir "$BATS_TEST_TMPDIR/bin"
  cat > "$BATS_TEST_TMPDIR/bin/jq" <<SH
#!/usr/bin/env bash
case " \$* " in *" labels "*)
  echo planted >> "$BATS_TEST_TMPDIR/planted"
  [ ! -e "$SF.lock" ] || echo held >> "$BATS_TEST_TMPDIR/planted"
  printf '{'; exit 5 ;;
esac
exec "$real" "\$@"
SH
  chmod +x "$BATS_TEST_TMPDIR/bin/jq"
  mark_card
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" quiet '' phase-start "$F" B
  [ -s "$BATS_TEST_TMPDIR/planted" ] || { echo "the card's own jq call was never reached"; false; }
  card_untouched
  no_leftovers
  [ "$(jq -r .current_phase "$SF")" = B ]
  # state-set keeps the state file's guard to its end: it lets go of it before
  # the card is written, so no other write waits on a card.
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" quiet '' state-set "$F" gates C '"none"'
  [ "$(tr '\n' ' ' < "$BATS_TEST_TMPDIR/planted")" = 'planted planted ' ] || { cat "$BATS_TEST_TMPDIR/planted"; false; }
}

@test "a guard another write holds is left alone, and one a dead write left is broken" {
  started
  mark_card
  mkdir "$CARD.lock"; printf '1\n' > "$CARD.lock/owner"
  quiet '' phase-start "$F" B
  card_untouched
  [ -f "$CARD.lock/owner" ] || { echo "another write's guard was removed"; false; }
  # Older than a minute: no write takes that long. A date well in the past, as
  # a relative one shifts with the clock.
  touch -t 202001010000 "$CARD.lock"
  quiet '' phase-start "$F" C
  card_rewritten
  card_is '.phase == "C"'
  no_leftovers
}

@test "a write that finds the guard held for a moment waits for it" {
  started
  mark_card
  mkdir "$CARD.lock"; printf '1\n' > "$CARD.lock/owner"
  ( sleep 0.3; rm -rf "$CARD.lock" ) 3>&- &
  quiet '' phase-start "$F" B
  card_rewritten
  card_is '.phase == "B"'
}

# --- whose card it is ---------------------------------------------------------

@test "a run that does not hold the lock leaves the holder's card alone" {
  started
  p phase-start "$F" H
  cp "$CARD" before.json
  p init 002-demo b main other > /dev/null
  # Since 1.14.0 it is refused each write but its own end.
  run p phase-start 002-demo B
  [ "$status" -eq 1 ]
  run p state-set 002-demo gates C '"none"'
  [ "$status" -eq 1 ]
  p abandon 002-demo
  cmp before.json "$CARD"
  # A lock that cannot be read names no holder: nothing is claimed about it.
  printf 'not json' > .delivery-kit/lock
  p phase-start "$F" I
  cmp before.json "$CARD"
}

@test "with no lock, a run does not replace the card of another run still open" {
  started
  p phase-start "$F" K
  p lock-release "$F"
  cp "$CARD" before.json
  p init 002-demo b main other > /dev/null
  p abandon 002-demo
  cmp before.json "$CARD"
  # The next run takes the lock, and the card is its own.
  p init 003-demo b main other > /dev/null
  p lock-take 003-demo session-three
  card_is '.feature == "003-demo" and .session == "session-three"'
  p phase-start 003-demo DONE
  p lock-release 003-demo
  # That run is over: an older run's news may take its place.
  p abandon "$F"
  card_is '.feature == "001-demo" and .state == "abandoned"'
}

# --- what refreshes it --------------------------------------------------------

@test "a command that changes nothing, or only reads, does not refresh the card" {
  printf 'keep it?\n' > q1.txt
  started
  p phase-start "$F" B
  p ask-later "$F" B q1.txt > /dev/null
  mark_card
  p ask-later "$F" B q1.txt > /dev/null 2>&1
  p lock-take "$F" session-one
  p board "$F" > /dev/null
  p get "$F" feature > /dev/null
  p pending "$F" > /dev/null
  p validate "$F"
  p init "$F" "$F" main other > /dev/null
  card_untouched
  p lock-release "$F"
  card_rewritten
  mark_card
  p lock-release "$F"
  card_untouched
}

# Names this script gives its own values: one that arrives from the caller's
# environment is not this command's doing, and never a file to remove.
@test "the caller's environment neither writes a card nor removes a file" {
  started
  mark_card
  printf 'mine\n' > mine.txt
  CARD_DUE=1 CARD_SESSION=other CARD_TMP=mine.txt p board "$F" > /dev/null
  card_untouched
  [ -f mine.txt ] || { echo "a file named by the environment was removed"; false; }
}

@test "a refused command does not refresh the card" {
  started
  mark_card
  run bash "$PROG" phase-start "$F" ZZ
  [ "$status" -ne 0 ]
  run bash "$PROG" state-set "$F" gates pending '[]'
  [ "$status" -ne 0 ]
  card_untouched
}

@test "a commit the run records refreshes the card, and a list of paths does not" {
  export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.invalid
  export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.invalid
  git symbolic-ref HEAD refs/heads/main
  git config commit.gpgsign false
  git config core.hooksPath "$BATS_TEST_TMPDIR/hooks"
  mkdir -p src specs/001-demo
  git add .gitignore; git commit -q -m base
  git checkout -q -b "$F"
  printf 'the spec\n' > specs/001-demo/spec.md
  printf '%s\n' '# Tasks' '' '## Phase 1: Setup' '' '- [ ] T001 first' > specs/001-demo/tasks.md
  started_fresh
  state '.artifacts = {spec: "specs/001-demo/spec.md", tasks: "specs/001-demo/tasks.md"} | .config.codeRoots = ["src"]'
  p phase-start "$F" H
  mark_card
  p spec-commit "$F" > /dev/null
  card_rewritten
  # Recorded already: nothing changed, so the card's time does not either.
  mark_card
  p spec-commit "$F" > /dev/null 2>&1
  printf 'chore: rest\n' > "$BATS_TEST_TMPDIR/rest.txt"
  p remainder-commit "$F" "$BATS_TEST_TMPDIR/rest.txt" > /dev/null 2>&1
  p record-branch "$F" > /dev/null
  card_untouched
  # A commit made by hand, recorded by each of the two commands that can.
  git commit -q --allow-empty -m 'fix: by hand' -m 'Late: J'
  p record-branch "$F" > /dev/null 2>&1
  card_rewritten
  mark_card
  git commit -q --allow-empty -m 'test: by hand'
  p commit-add "$F" tests "$(git rev-parse HEAD)" '' ''
  card_rewritten
  p snapshot "$F" piece > /dev/null
  printf 'one\n' > src/a.txt
  printf '%s\n' '# Tasks' '' '## Phase 1: Setup' '' '- [X] T001 first' > specs/001-demo/tasks.md
  mark_card
  p piece-commit "$F" --list > /dev/null
  card_untouched
  printf 'feat: one\n' > "$BATS_TEST_TMPDIR/msg.txt"
  p piece-commit "$F" "$BATS_TEST_TMPDIR/msg.txt" > /dev/null
  card_rewritten
  card_is '.phase == "H" and .state == "recorded"'
}
