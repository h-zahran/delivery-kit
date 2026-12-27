#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

# Suite for the rules of a phase: the pages in skills/pipeline/phases/, and how
# progress.sh hands them out. A run follows what `rules` and `phase-start` print
# and nothing else, so what is asked here is the text that arrives, phase by
# phase: what must be in it, what must never be, and that a page that is not
# whole stops the phase before anything is recorded.

load ../../tests/helper

setup() {
  PROG="$ROOT/pipeline/scripts/progress.sh"
  PAGES="$ROOT/pipeline/skills/pipeline/phases"
  WORK="$BATS_TEST_TMPDIR/work"
  mkdir -p "$WORK"
  cd "$WORK" || return 1
  F=001-demo
  SF=".delivery-kit/runs/$F/progress.json"
}

phases() { sed -n 's/^PHASES="\(.*\)"$/\1/p' "$ROOT/pipeline/scripts/progress.sh"; }

# plugin_copy <folder> — the plugin's scripts, skills and docs in another place.
plugin_copy() {
  mkdir -p "$1"
  cp -R "$ROOT/pipeline/scripts" "$ROOT/pipeline/skills" "$ROOT/pipeline/docs" "$1/"
}

begun() {
  bash "$PROG" init "$F" "$F" main other > /dev/null
  bash "$PROG" state-set "$F" test_baseline '"12 ok, 0 not ok"'
  bash "$PROG" state-set "$F" gates G '{"answer":"claude","reviewMode":"commits"}'
}

flat() { tr -d '\r' | tr '\n' ' ' | tr -s ' '; }

# holds <text> <words> <yes|no>
holds() {
  case "$3:$1" in
    yes:*"$2"*) ;;
    no:*"$2"*) echo "holds what it must not: $2"; return 1 ;;
    yes:*) echo "does not hold: $2"; return 1 ;;
  esac
}

# --- the pages ----------------------------------------------------------------

@test "each phase has one page, and no page is for something else" {
  local p want='' have=''
  for p in $(phases); do want="$want$p.md"$'\n'; done
  have="$(cd "$PAGES" && ls)"
  [ "$(printf '%s' "$want" | LC_ALL=C sort)" = "$(printf '%s\n' "$have" | LC_ALL=C sort)" ] \
    || { echo "PHASES names:"; echo "$want"; echo "the folder holds:"; echo "$have"; false; }
}

@test "rules prints a phase's page, and marks no line of its own as a rule" {
  local p out
  for p in $(phases); do
    out="$(bash "$PROG" rules "$p")" || { echo "$p refused"; false; }
    out="$(printf '%s' "$out" | tr -d '\r')"
    case "$p" in
      preflight) holds "$out" '## Pre-flight' yes ;;
      *) holds "$out" "**$p" yes ;;
    esac
    holds "$out" '<!--' no
    holds "$out" 'CLAUDE_PLUGIN_ROOT' no
    # The way back to these rules is the last thing said.
    [[ "${out##*$'\n'}" == *"progress.sh\" rules $p"* ]] || { echo "$p ends with: ${out##*$'\n'}"; false; }
  done
}

@test "rules needs no jq, no git, no repository and no state file" {
  local bin="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$bin" "$BATS_TEST_TMPDIR/empty"
  # Called where it is, not linked: Git Bash makes a link as a copy, and a copy
  # has lost the libraries beside the program.
  printf '#!/bin/sh\nexec "%s" "$@"\n' "$(command -v awk)" > "$bin/awk"
  chmod +x "$bin/awk"
  cd "$BATS_TEST_TMPDIR/empty"
  run --separate-stderr env PATH="$bin" "$BASH_ABS" "$PROG" rules A B
  [ "$status" -eq 0 ] || { echo "$stderr"; false; }
  [[ "$output" == *'**A — '*'**B — '* ]]
  [ -z "$stderr" ]
  [ -z "$(ls -A)" ]
}

@test "rules refuses a phase it does not know, and no phase at all" {
  local a
  for a in 'Q' 'A B' '' '../preflight' 'a'; do
    run --separate-stderr bash "$PROG" rules "$a"
    [ "$status" -eq 1 ] || { echo "'$a' was taken"; false; }
    [ -z "$output" ]
  done
  run --separate-stderr bash "$PROG" rules
  [ "$status" -eq 1 ]
  [[ "$stderr" == *'usage: rules <phase>...'* ]]
}

# --- what comes with a phase --------------------------------------------------

@test "each phase gets the rules it stands on, and never the act of another phase" {
  local p text line yes no n=0
  # phase | what must be there ; ... | what must not ; ...
  while IFS='|' read -r p yes no; do
    [ -n "$p" ] || continue
    n=$((n + 1))
    text="$(bash "$PROG" rules "$p" | flat)"
    while IFS= read -r line; do
      [ -z "$line" ] || holds "$text" "$line" yes || { echo "in $p"; false; }
    done < <(printf '%s\n' "$yes" | tr ';' '\n')
    while IFS= read -r line; do
      [ -z "$line" ] || holds "$text" "$line" no || { echo "in $p"; false; }
    done < <(printf '%s\n' "$no" | tr ';' '\n')
  done <<'ROWS'
F.5|STOP AND ASK, once;suite-base <feature> peek;reviewModeFrom|The package carries seven parts
G|STOP AND ASK, once;The package carries seven parts|suite-base <feature> peek
I|snapshot <feature> late;The run's change is every commit|No separate pass;speckit-converge
J|Every full `testCommand` run is bracketed;No test command;snapshot <feature> late;Redaction binds that carry|suite-base <feature> peek;Record the result verbatim
K|carries a duty the other caps do not;progress.sh guide <feature>;the full body before anything leaves;pending-check <feature>|Classify every failure;and open a pull request. STOPS
L|carries a duty the other caps do not;progress.sh guide <feature>;the full body before anything leaves|Classify every failure
M|Classify every failure against;progress.sh guide <feature>|late-commit;the full body before anything leaves
N|Every full `testCommand` run is bracketed;No test command;Classify every failure against;Redaction binds that carry;progress.sh guide <feature>|snapshot <feature> late;suite-base <feature> peek;Record the result verbatim
DONE|progress.sh guide <feature>|the full body before anything leaves
A||progress.sh guide
H||snapshot <feature> late
O||testCommand
ROWS
  [ "$n" -eq 12 ]
}

@test "what comes from another phase is named as such, and its own rules come first" {
  local text
  text="$(bash "$PROG" rules J | flat)"
  [[ "$text" == '**J — '*'From F.5, and it holds here too:'*'is bracketed:'*'From H.5, and it holds here too:'*'snapshot <feature> late'* ]] \
    || { echo "$text" | cut -c1-600; false; }
}

@test "each print stays well under what one tool result can hold" {
  # Claude Code shows 30,000 characters of a command's output and cuts the rest.
  local p n
  for p in $(phases); do
    n="$(bash "$PROG" rules "$p" | wc -c)"
    [ "$n" -lt 20000 ] || { echo "$p prints $n bytes"; false; }
  done
}

# --- the plugin's folder ------------------------------------------------------

@test "the plugin's folder is printed letter for letter, whatever its name holds" {
  local d want out
  # The characters that a replacement could read as its own: a space, $, &, a
  # backslash, a quote, and letters of another language.
  for d in 'my plug in' 'a$b&c' 'x\1&y' "o'neil" 'إضافة'; do
    want="$BATS_TEST_TMPDIR/$d/pipeline"
    plugin_copy "$want" || { echo "this system takes no folder named $d"; continue; }
    out="$(bash "$want/scripts/progress.sh" rules F.5)" || { echo "refused in $d"; false; }
    [[ "$out" == *"\`$want/docs/rare-paths.md\`"* ]] || { echo "in $d: $(printf '%s\n' "$out" | grep -F docs/ | head -2)"; false; }
    # The way back is a command, so it is run: a shell must read the folder's
    # name in it and nothing else.
    [ "$(bash -c "${out##*before you act: }")" = "$out" ] || { echo "in $d the way back is: ${out##*$'\n'}"; false; }
  done
}

@test "the folder printed is the one it was called by, not where a link leads" {
  # Claude Code calls it by ${CLAUDE_PLUGIN_ROOT}, and a tool that is no shell
  # may take that spelling alone: C:\... on Windows, and never /c/....
  plugin_copy "$BATS_TEST_TMPDIR/real"
  ln -s "$BATS_TEST_TMPDIR/real" "$BATS_TEST_TMPDIR/called"
  run bash "$BATS_TEST_TMPDIR/called/scripts/progress.sh" rules F.5
  [ "$status" -eq 0 ]
  [[ "$output" == *"\`$BATS_TEST_TMPDIR/called/docs/rare-paths.md\`"* ]]
}

@test "called by a relative path, it prints the whole path" {
  plugin_copy "$BATS_TEST_TMPDIR/p"
  cd "$BATS_TEST_TMPDIR/p/scripts"
  run bash ./progress.sh rules F.5
  [ "$status" -eq 0 ]
  [[ "$output" != *'`./'* ]] && [[ "$output" == */p/docs/rare-paths.md* ]]
}

# --- a page that is not whole -------------------------------------------------

@test "a page that is missing, empty or not whole stops the phase, and nothing is recorded" {
  local P="$BATS_TEST_TMPDIR/p" before n=0 d
  d="$P/skills/pipeline/phases"
  plugin_copy "$P"
  begun
  # one <what> <page to spoil> <command>
  one() {
    n=$((n + 1))
    before="$(cksum < "$SF")"
    run --separate-stderr bash "$P/scripts/progress.sh" phase-start "$F" J
    [ "$status" -eq 1 ] || { echo "$1: J started"; return 1; }
    [ -z "$output" ] || { echo "$1: printed $output"; return 1; }
    [[ "$stderr" == *'the rules of J'* && "$stderr" == *"$2"* ]] || { echo "$1: said $stderr"; return 1; }
    [[ "$stderr" != *"$P"* ]] || { echo "$1: names the machine's path: $stderr"; return 1; }
    [ "$(cksum < "$SF")" = "$before" ] || { echo "$1: the state file changed"; return 1; }
    run bash "$P/scripts/progress.sh" rules J
    [ "$status" -eq 1 ] || { echo "$1: rules printed them"; return 1; }
    [ ! -d "$d/$2" ] || rmdir "$d/$2"
    cp "$PAGES"/*.md "$d/"
  }
  rm "$d/J.md";                                                   one 'no page' J.md
  : > "$d/J.md";                                                  one 'an empty page' J.md
  sed '$d' "$PAGES/J.md" > "$d/J.md";                             one 'no end mark' J.md
  head -12 "$PAGES/J.md" > "$d/J.md";                             one 'a page cut short' J.md
  { cat "$PAGES/J.md"; echo more; } > "$d/J.md";                  one 'text after the end mark' J.md
  printf '\n \n<!-- end -->\n' > "$d/J.md";                          one 'a page with no rule in it' J.md
  awk '/^<!-- share late -->$/ { print; s = 1; next } /^<!-- \/share -->$/ { s = 0 } !s { print }' "$PAGES/H.5.md" > "$d/H.5.md"; one 'a shared rule with nothing in it' H.5.md
  rm "$d/H.5.md";                                                 one 'no page of a shared rule' H.5.md
  sed '/^<!-- share late -->$/d' "$PAGES/H.5.md" > "$d/H.5.md";   one 'no start of a shared rule' H.5.md
  sed '/^<!-- \/share -->$/d' "$PAGES/H.5.md" > "$d/H.5.md";      one 'no end of a shared rule' H.5.md
  sed 's/^<!-- share late -->$/<!-- share lat -->/' "$PAGES/H.5.md" > "$d/H.5.md"; one 'a shared rule by another name' H.5.md
  awk '/^<!-- share late -->$/ { print; print; next } { print }' "$PAGES/H.5.md" > "$d/H.5.md"; one 'a shared rule opened twice' H.5.md
  { sed '$d' "$PAGES/H.5.md"; printf '<!-- share late -->\nx\n<!-- /share -->\n<!-- end -->\n'; } > "$d/H.5.md"; one 'a shared rule there twice' H.5.md
  mkdir "$d/x"; rm "$d/H.5.md"; mv "$d/x" "$d/H.5.md";             one 'a folder in place of a page' H.5.md
  [ "$n" -eq 14 ]
  # The control: the same copy, whole again, starts the phase.
  bash "$P/scripts/progress.sh" phase-start "$F" J > /dev/null
  [ "$(jq -r .current_phase "$SF" | tr -d '\r')" = J ]
}

@test "a page with Windows line endings reads the same" {
  local P="$BATS_TEST_TMPDIR/p" p
  plugin_copy "$P"
  for p in "$P"/skills/pipeline/phases/*.md; do awk '{ printf "%s\r\n", $0 }' "$p" > "$p.new"; mv "$p.new" "$p"; done
  for p in F.5 J DONE; do
    [ "$(bash "$P/scripts/progress.sh" rules "$p" | tr -d '\r' | grep -vF 'scripts/progress.sh"')" = "$(bash "$PROG" rules "$p" | tr -d '\r' | sed "s|$ROOT/pipeline/docs|$P/docs|g" | grep -vF 'scripts/progress.sh"')" ] \
      || { echo "$p differs"; false; }
  done
}

# --- phase-start --------------------------------------------------------------

@test "phase-start prints the rules of the phase it starts" {
  local p got want
  begun
  for p in $(phases); do
    got="$(bash "$PROG" phase-start "$F" "$p" | tr -d '\r')"
    want="$(bash "$PROG" rules "$p" | tr -d '\r')"
    case "$p" in
      # Read with `rules` before they are recorded: one line that says so.
      preflight|A|B|DONE)
        [[ "$got" != *"$want"* ]] || { echo "$p printed its rules twice"; false; }
        [[ "$got" == *"rules $p"* ]] || { echo "$p does not say how to get its rules: $got"; false; } ;;
      *) [[ "$got" == *"$want" ]] || { echo "$p did not print its rules"; false; } ;;
    esac
  done
}

@test "a phase that is refused prints no rules" {
  bash "$PROG" init "$F" "$F" main other > /dev/null
  run --separate-stderr bash "$PROG" phase-start "$F" H
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

# --- what must outlive a shortened conversation --------------------------------

@test "the skill's first 15,000 bytes hold what every phase needs" {
  local head line
  head="$(head -c 15000 "$ROOT/pipeline/skills/pipeline/SKILL.md" | flat)"
  while IFS= read -r line; do
    [ -z "$line" ] || holds "$head" "$line" yes
  done <<'ROWS'
progress.sh rules <phase>
Never go on from memory
## Ground rules
No AI attribution leaves the machine
## The rules that never bend
`git push --force`, in any spelling
Continue past a hard failure
## Gates
Push and pull request | L
an open question stops the run there
## When a phase fails
ROLL NOTHING BACK
ROWS
}

@test "the way to the rules stands before every other section of the skill" {
  local first
  first="$(tr -d '\r' < "$ROOT/pipeline/skills/pipeline/SKILL.md" | grep -m1 '^## ')"
  [ "$first" = '## The rules of a phase' ]
}
