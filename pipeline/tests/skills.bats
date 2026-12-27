#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

# Pins over the pipeline's three sibling skills: pipeline:status,
# pipeline:spec-review and pipeline:device-verify. prose.bats pins the
# orchestrator and only the names of these three (plus a few status
# sentences); the rules below are the ones that change what a session does
# if they are inverted or dropped. Each pin was mutation-verified when it
# landed (invert the rule -> red).
#
# The files are read flattened, as prose.bats reads them: CR stripped,
# lines joined, spaces squeezed, so an innocent rewrap stays green. Matching
# is `[[ == ]]` only: a herestring hangs in Git Bash near 64 KB, and a grep
# fed by `< <(printf ...)` was measured matching text that was not there.

load ../../tests/helper

# The skill and the pages of its phases as one document (see skill_whole): made
# once for the file, and read by every test here as ORCH.
setup_file() { skill_whole "$BATS_FILE_TMPDIR/skill.md"; }

setup() {
  STATUS="$ROOT/pipeline/skills/status/SKILL.md"
  REVIEW="$ROOT/pipeline/skills/spec-review/SKILL.md"
  DEVICE="$ROOT/pipeline/skills/device-verify/SKILL.md"
  ORCH="$BATS_FILE_TMPDIR/skill.md"
  PROG="$ROOT/pipeline/scripts/progress.sh"
}

# flat <file>: the whole file, flattened, with no trailing space.
flat() {
  local f="$1" s
  [ -f "$f" ] || { echo "flat: no file at $f" >&2; return 1; }
  s="$(tr -d '\r' < "$f" | tr '\n' ' ' | tr -s ' ')"
  printf '%s' "${s% }"
}

# span <file> <open-ere> <close-ere>: the lines from the first one matching
# <open> up to, not including, the next one matching <close>, flattened.
# Both boundaries must match: a span whose close is gone would run to the
# end of the file and pass a pin it should not.
span() {
  local f="$1" open="$2" close="$3" s
  [ -f "$f" ] || { echo "span: no file at $f" >&2; return 1; }
  s="$(tr -d '\r' < "$f" | awk -v o="$open" -v c="$close" '
    on && $0 ~ c { closed = 1; exit }
    !on && $0 ~ o { on = 1 }
    on { print }
    END { if (!closed) exit 3 }')" || { echo "span: '$open' .. '$close' did not both match in $f" >&2; return 1; }
  s="$(printf '%s\n' "$s" | tr '\n' ' ' | tr -s ' ')"
  s="${s% }"
  [ -n "$s" ] || { echo "span: '$open' .. '$close' is empty in $f" >&2; return 1; }
  printf '%s' "$s"
}

# pins_in <haystack> <label>: every non-empty line on stdin occurs in it.
pins_in() {
  local hay="$1" what="$2" pin n=0
  [ -n "$hay" ] || { echo "$what: the haystack is empty"; return 1; }
  while IFS= read -r pin; do
    [ -n "$pin" ] || continue
    [[ $pin == *[![:space:]]* ]] || { echo "$what: a pin holds only whitespace"; return 1; }
    n=$((n + 1))
    [[ $hay == *"$pin"* ]] || { echo "$what pin missing: $pin"; return 1; }
  done
  [ "$n" -gt 0 ] || { echo "$what: no pins were read"; return 1; }
}

# absent_in <haystack> <label>: no non-empty line on stdin occurs in it.
absent_in() {
  local hay="$1" what="$2" old n=0
  [ -n "$hay" ] || { echo "$what: the haystack is empty"; return 1; }
  while IFS= read -r old; do
    [ -n "$old" ] || continue
    n=$((n + 1))
    [[ $hay != *"$old"* ]] || { echo "$what still holds: $old"; return 1; }
  done
  [ "$n" -gt 0 ] || { echo "$what: no lines were read"; return 1; }
}

# exactly <got> <label>: <got> equals the flattened text on stdin, whole. An
# appended sentence that repeals a rule cannot pass beside an intact pin.
exactly() {
  local got="$1" what="$2" want
  want="$(tr -d '\r' | tr '\n' ' ' | tr -s ' ')"
  want="${want% }"
  [ -n "$want" ] || { echo "$what: nothing to compare against"; return 1; }
  [ "$got" = "$want" ] || { printf '%s changed:\n%s\n' "$what" "$got"; return 1; }
}

# --- pipeline:status --------------------------------------------------------

@test "the status skill renders the board from progress.sh board, never its own phase list" {
  local s
  s="$(span "$STATUS" '^3[.] ' '^4[.] ')" || return 1
  exactly "$s" 'status step 3' <<'TEXT'
3. Render the phase board from the script, never from a phase list of your
   own: `bash "${CLAUDE_PLUGIN_ROOT}/scripts/progress.sh" board <feature>`
   prints one JSON object. Its `board` holds every phase in order, each
   `done`, `current` or `pending`, and `current` is the phase a resume
   re-enters. Render those rows as they are.
   Then report who holds the repository lock, from the same object's
   `lock`. A `lock` of null means no run holds the repository: say so.
   Otherwise name the holder's `feature`, `session` and `taken_at`, quoted
   as data like every string in step 4, and say whether it is this run
   (`this_run`). A `stale` lock, whose holder has no state file or whose
   run is DONE with no follow-up open, or abandoned (`holder_run`), is
   taken over by the next run's `lock-take`: say so. A `lock` whose `readable` is false could not
   be read: say so, and never guess its holder. A `holder_run` of
   `unreadable` means the holder's state file could not be read: never
   present that holder as a live run; say its state file is unreadable,
   and that `lock-take` will not take the lock over. A `holder_run` of
   `follow-up` is a run that reached DONE and is open again for its pull
   request: its lock is as good as a live run's.
   A lock that is not `stale` makes `lock-take` refuse every session but
   the one that holds it. When `this_run` and `this_session` are both
   true, this session holds it: resume, and release nothing. When
   `this_run` is true and `this_session` is false, another session of this
   run holds it (null: this session has no id, so nothing tells whose it is), and `/pipeline --resume` stops at pre-flight on that lock:
   say so. If that session is still working, let it finish; once the
   owner says it is gone, the next action is
   `bash "${CLAUDE_PLUGIN_ROOT}/scripts/progress.sh" lock-release <feature> --other-session`
   and then the resume. Otherwise, another run's lock or one that names
   no holder, this run cannot resume until that lock is released or the
   owner removes it: say so.
TEXT
  # The second copy of the phase list is gone, in any spelling: a dotted
  # phase name appears nowhere in the skill.
  absent_in "$(flat "$STATUS")" 'the status skill' <<'OLD'
C.5
F.5
H.5
H.7
N.5
OLD
}

@test "the status skill stays read-only and takes no lock" {
  local s
  s="$(span "$STATUS" '^Read-only[.]' '^3[.] ')" || return 1
  exactly "$s" 'the opening and steps 1 and 2' <<'TEXT'
Read-only. This skill never edits the working tree, never takes the lock
and never advances a phase — it reports.

1. Find the state files: `.delivery-kit/runs/*/progress.json`. None means
   no run has ever started in this repository — say so and stop.
2. For each run (usually one), read it through the plugin's own mechanics
   rather than a raw file read:
   `bash "${CLAUDE_PLUGIN_ROOT}/scripts/progress.sh" read <feature>`.
   A validation error is the answer, not an obstacle: report the named
   fault it prints.
TEXT
}

# The skill names fields of board's output; each must be one board prints,
# a state its rows take, or a holder_run it reports. The names are read from
# the skill's step 3, not listed here, so a field renamed on either side
# goes red. `unreadable` is produced, not assumed: a lock whose holder's
# state file is corrupt.
@test "every field the status skill reads from board is one board prints" {
  local s names n=0 k
  s="$(span "$STATUS" '^3[.] ' '^4[.] ')" || return 1
  cd "$BATS_TEST_TMPDIR"
  printf '%s\n' "$s" > step3.txt
  names="$(grep -o '`[a-z_]*`' step3.txt | tr -d '`' | sort -u)"
  bash "$PROG" init 001-demo b main web > /dev/null
  bash "$PROG" phase-done 001-demo preflight
  bash "$PROG" phase-start 001-demo A
  bash "$PROG" lock-take 001-demo session-one
  bash "$PROG" board 001-demo > board.json
  mkdir -p .delivery-kit/runs/002-bad
  printf 'not json' > .delivery-kit/runs/002-bad/progress.json
  printf '{"feature":"002-bad","session":"s","taken_at":"t"}\n' > .delivery-kit/lock
  bash "$PROG" board 001-demo > bad.json
  for k in $names; do
    n=$((n + 1))
    jq -e --arg k "$k" 'has($k) or (.lock | has($k)) or any(.board[]; .state == $k)' board.json > /dev/null \
      || jq -e --arg k "$k" '.lock.holder_run == $k' bad.json > /dev/null \
      || { echo "the status skill names \`$k\`, which board does not print"; false; }
  done
  [ "$n" -ge 11 ] || { echo "only $n field names were read from step 3: $names"; false; }
}

# Step 4 takes the open question from board's gate, and used to judge gates
# by a rule of its own beside the script's. Each word it names is one board
# answers with, produced here, and each one board can answer with is named.
@test "the status skill reads the open question from board's gate, and names every one" {
  local s row ph entry want
  s="$(span "$STATUS" '^4[.] ' '^5[.] ')" || return 1
  pins_in "$s" 'status step 4' <<'PINS'
Otherwise read `gate` in step 3's object, which the script judges from this same file, older shapes included: never judge `gates` yourself. It names the question the run is parked at: `clarify` at C; `implementer`, the whole question, or `review`, when only commits or pauses is left, at G; `commit` at K; `push` at L; `release` at O. It says that no answer is recorded, not that the question is on a screen now. A `gate` of null names no question.
- L, when `gate` is null: `gates.L` holds the push answer, or only a record of stale `commits` entries removed, which is not that answer: L asks then. Where the entry does not show which it is, say so rather than guess.
- O, when its entry records `ran` and O is not completed: the release command may have run, so a re-entry asks before it runs again.
PINS
  absent_in "$s" 'status step 4' <<'OLD'
parked at that gate when `gates` records no answer
waiting when `gates.K.answer` is absent
OLD
  cd "$BATS_TEST_TMPDIR"
  bash "$PROG" init 001-demo b main web > /dev/null
  while IFS='|' read -r ph entry want; do
    jq --arg p "$ph" --argjson e "$entry" '.current_phase = $p | .gates = (if $e == null then {} else {($p): $e} end)
      | .config.releaseCommand = "make release"' .delivery-kit/runs/001-demo/progress.json > t.json
    mv t.json .delivery-kit/runs/001-demo/progress.json
    row="$(bash "$PROG" board 001-demo | jq -r .gate)"
    [ "$row" = "$want" ] || { echo "at $ph board says $row, not $want"; false; }
    [[ $s == *"\`$want\`"*" at $ph"[\;.]* ]] || { echo "step 4 does not name $want at $ph"; false; }
  done <<'ROWS'
C|null|clarify
G|null|implementer
G|{"answer":"claude"}|review
K|{"list":true}|commit
L|null|push
O|null|release
ROWS
}

# What step 3 tells a session to do about this run's own lock, done. The
# session that holds it resumes with nothing released: until 1.13.3 the skill
# told it to release first. Another session of the run is refused, by
# lock-take and by a plain lock-release, and the command the skill names frees
# the lock.
@test "the status skill's lock-release frees a lock a session that is gone left, and only that one" {
  local s
  s="$(span "$STATUS" '^3[.] ' '^4[.] ')" || return 1
  [[ $s == *'`bash "${CLAUDE_PLUGIN_ROOT}/scripts/progress.sh" lock-release <feature> --other-session` and then the resume.'* ]] \
    || { echo "step 3 no longer names lock-release before the resume"; false; }
  cd "$BATS_TEST_TMPDIR"
  bash "$PROG" init 001-demo b main web > /dev/null
  CLAUDE_CODE_SESSION_ID=crashed-session bash "$PROG" lock-take 001-demo crashed-session
  CLAUDE_CODE_SESSION_ID=crashed-session bash "$PROG" board 001-demo > board.json
  jq -e '.lock.this_run and .lock.this_session' board.json > /dev/null \
    || { echo "its own session: $(jq -c .lock board.json)"; false; }
  run env CLAUDE_CODE_SESSION_ID=crashed-session bash "$PROG" lock-take 001-demo crashed-session
  [ "$status" -eq 0 ] || { echo "its own session could not resume: $output"; false; }
  export CLAUDE_CODE_SESSION_ID=resuming-session
  bash "$PROG" board 001-demo > board.json
  jq -e '.lock.this_run == true and .lock.this_session == false and .lock.stale == false' board.json > /dev/null \
    || { echo "lock: $(jq -c .lock board.json)"; false; }
  run bash "$PROG" lock-release 001-demo
  [ "$status" -ne 0 ] || { echo "a plain lock-release freed another session's lock"; false; }
  run bash "$PROG" lock-take 001-demo resuming-session
  [ "$status" -ne 0 ] && [[ "$output" == *"locked by a live run"* ]] \
    || { echo "this run's own lock did not refuse its resume: $output"; false; }
  bash "$PROG" lock-release 001-demo --other-session
  run bash "$PROG" lock-take 001-demo resuming-session
  [ "$status" -eq 0 ] || { echo "the resume could not take the lock after lock-release: $output"; false; }
}

# --- pipeline:spec-review ---------------------------------------------------

@test "spec-review's three lenses are independent agents dispatched in one message" {
  local s
  s="$(span "$REVIEW" '^Run all three' '^1[.] ')" || return 1
  exactly "$s" 'the three lenses paragraph' <<'TEXT'
Run all three as independent reviewers: three agents, one per lens,
dispatched together in one message, each given the same inputs and none
shown another's findings. That is what the pipeline's "three reviewers
in one message" means: together in time, independent in judgement.
Where agents cannot be dispatched, run the lenses one at a time, each
written down in full before the next begins, and never revise an
earlier lens's findings. Either way, findings from one lens never
soften another's, and no lens is skipped because another found nothing:
TEXT
  # The phrase it settles is the orchestrator's own, in phase I and in the
  # parallel-agents units: if either is reworded, this sentence quotes a
  # phrase that no longer exists.
  pins_in "$(flat "$ORCH")" 'the orchestrator' <<'PINS'
Three reviewers in one message — contract compliance, security, tests — per that skill's contract.
I — the three reviewers in one message, with the `bugs` and `simplify` lenses beside them, uncapped because they only read; its fixes are capped;
PINS
}

# Whole spans, not phrases: a sentence that repeals a rule inside a pinned
# paragraph ("Skip this walk for small diffs.") passes a phrase pin.
@test "spec-review's lenses keep their operative rules" {
  local s
  s="$(span "$REVIEW" '^Read-only[.]' '^## The three lenses$')" || return 1
  exactly "$s" 'the opening and inputs' <<'TEXT'
Read-only. This skill reviews; it never edits the working tree, and it
never fixes what it finds — findings go to the caller.

## Inputs

Ask for what is missing rather than guessing: the specification, the
plan and tasks files if they exist, and the change under review (a
branch range, a diff, or a directory). When invoked by the pipeline,
all four arrive in the invocation.
TEXT
  s="$(span "$REVIEW" '^1[.] ' '^## The fault harness$')" || return 1
  exactly "$s" 'the three lenses' <<'TEXT'
1. **Contract compliance.** Walk the specification requirement by
   requirement. For each: point at the code that implements it
   (file:line), or record it as MISSING. Then walk the diff the other
   way: anything implemented that no requirement asks for is EXTRA.
   Wrong-shape implementations (the right feature built the wrong way)
   are MISUNDERSTOOD.
2. **Security.** Inputs that reach a shell, a query, a path, or a
   network call without validation; secrets in code or logs; permissions
   widened; injection surfaces opened by the change.
3. **Tests.** Do the new tests verify behaviour, not mocks? Does every
   new requirement have a covering test? Would each test fail if its
   feature were broken (name the mutation that proves it)?
TEXT
}

@test "spec-review's findings are one parseable line each, with the pipeline's severities" {
  local s
  s="$(span "$REVIEW" '^## Output$' '^End with a verdict')" || return 1
  exactly "$s" 'the Output section' <<'TEXT'
## Output

One report, in a form the caller can parse. Every finding is one line,
its four fields in this order, separated by ` | `:

`SEVERITY | lens | file:line | finding`

- SEVERITY is one of CRITICAL, HIGH, MEDIUM or LOW, in capitals: the
  words the pipeline counts its findings by.
- lens is `contract`, `security` or `tests`, the lens that found it.
- file:line is where the fault is. A MISSING requirement has no code to
  point at: give the specification's file and the requirement's line.
- finding is the rest of the line: what is wrong, why it matters, and
  how to fix it if not obvious. A contract finding starts with MISSING,
  EXTRA or MISUNDERSTOOD.

The severities:

- **CRITICAL** — broken functionality, data loss, a security hole.
- **HIGH** — a missed or misunderstood requirement, a test that asserts
  nothing.
- **MEDIUM** — a fault that does not break the feature today: an
  unvalidated edge, a test that misses a branch, a harmless EXTRA.
- **LOW** — polish; note and move on.

Order the lines by severity, CRITICAL first. After them, one count line,
every severity named even at zero:
`Findings: CRITICAL <n>, HIGH <n>, MEDIUM <n>, LOW <n>`.
TEXT
  # The old three-level scale is gone: no phase counts by it.
  absent_in "$(flat "$REVIEW")" 'spec-review' <<'OLD'
**Critical**
**Important**
**Minor**
OLD
}

@test "spec-review ends with a verdict and never an unwalked looks-good" {
  local f
  f="$(flat "$REVIEW")"
  pins_in "$f" 'spec-review' <<'PINS'
End with a verdict: COMPLIANT, or the list of requirements that are not. Never say "looks good" without the requirement-by-requirement walk — an audit that skipped the walk is an opinion, not an audit.
PINS
  # The verdict is the report's last word.
  [[ $f == *"an opinion, not an audit." ]] || { echo "text follows the verdict rule"; false; }
}


# One harness per run, feature 057; one script for it, feature 062. The span is
# whole: a sentence that adds a cap ("at most ten faults"), or lets a reviewer read
# another list first, or lets the focus alone say a fault survived, would pass a
# phrase pin beside it. The owner's rule is that no check is dropped or capped.
@test "the fault harness section of spec-review is exactly its rules" {
  local s
  s="$(span "$REVIEW" '^## The fault harness$' '^## Output$')" || return 1
  exactly "$s" 'the fault harness section' <<'TEXT'
## The fault harness

A fault breaks the code on purpose, to check that a test goes red. In a
pipeline run one script plants them:
`bash "${CLAUDE_PLUGIN_ROOT}/scripts/faults.sh" <feature> <list>`, from the
repository's top. Each brief names `<feature>`. The comment at the script's
top gives the form of the list and of the setup file, and what each exit
means. With no run directory, this section does not apply.

- `.delivery-kit/runs/<feature>/fault-setup.json` holds what every list
  shares: the runner, the setup, and `facts` for the next reader. The first
  actor that needs to plant a fault writes it, by writing a temporary file and
  renaming it. A later actor reuses and extends it. This binds phases H and J,
  and I's reviewers and fix step. Among agents running at once, the brief
  names the one that owns the file, and only it writes it. In phase I that is
  the tests reviewer.
- While phase I's reviewers work, only the tests reviewer plants faults.
  Another reviewer names the fault in its finding, and I's fix step plants it
  before it accepts or declines the finding.
- The tests reviewer writes its own faults to
  `.delivery-kit/runs/<feature>/faults-tests.json` BEFORE it reads
  `fault-setup.json` or another list. The mechanics are shared, never a fault
  list, so judgement stays independent.
- Run every fault the work needs. Nothing caps the number of faults, and no
  lens is dropped to save time.
- Give each fault its `test`, the test meant to catch it, and its `focus`, the
  command that runs that test alone. The focus runs first and saves most of
  the time. It never decides that a fault survived: only the whole file does.
  Leave the focus out when the runner cannot run one test alone.
- Give the runner a time limit for each test: about five times the slowest one,
  and 5 s or more. A fault that hangs is then named soon. In Node, where it is
  supported, give the `focus` `--test-force-exit` too, and never the whole
  command: without it a timer that the fault leaves running can hold the focus
  until its limit, and again when it is tried alone.
- Give each call the 600 s a foreground command may take. It ends in time by
  itself: put no `timeout` before it, or what it did is lost. `batchSeconds` in
  the setup file makes a call shorter. On exit 3, run the command it prints last, and go on so until the exit is not 3. Between those
  calls, and before `--again`, change nothing that `setup` brings in: the
  script cannot see it. A result that it says "so far" is not one yet, and
  supports no finding.
- A fault that reads CAUGHT is a candidate. Read the lines shown under it: it
  is proven only when they show the break that was planted. A broken fixture,
  a syntax error or a failed import proves nothing. Before you conclude
  anything from one you reject, run it with `--again <id>`: the whole file,
  alone.
- A fault that reads SURVIVED broke the code, and no test that ran saw it.
  Judge whether the break matters. It is a finding, unless it changes nothing
  that the specification or a user can see: then say so in the report, with
  its id. When the script names a file in which no fault was caught, first make
  sure that the tests load it from the copy: an installed package, or a path
  that leads to the project, hides every fault.
- NOT-LANDED, INCONCLUSIVE and TOO-LONG are not proven, and none is left so.
  Repair the fault's text or its command and run it, under the same id, from a
  new list such as `faults-tests-2.json`; or report a finding that says what is
  not proven, and why.
- Before writing anything under the run directory for this, or running a list
  or a harness that is there, read what is there, and from the repository's
  top run `git ls-files -- ':(literal,icase).delivery-kit'`. Only exit 0 with
  empty output lets it go on: a tracked file, link or submodule can bring a
  file to that path that git calls untracked. On any other answer, do not use
  that path, and say so: the faults then need a harness of the actor's own.
- A harness of the actor's own is also for a fault the script cannot plant,
  such as a deleted file, and for a project it cannot serve. It stays in a
  temporary folder of the actor's own, and the report names the folder and
  says why. It works only on a throwaway copy, never edits the working tree
  and never writes to git in the repository. It runs with no fault first and
  last, and both must stay green. A fault that changed no byte did not land.
  A fault counts as caught only when the command does not end with 0 and the
  output names a failed test that passed with no fault. Its lines are read as
  for the script.
TEXT
}

# The rule, whole. It says "each agent brief" and names no phase, so a new unit of
# work in "Parallel agents" is bound with no change here.
FOREGROUND_RULE='**Test runs:** each agent brief says: foreground only, no background run, wait loop or monitor; over 600 s, split it, as with `bats -f`.'

@test "foreground: the orchestrator's ground rules hold the rule, whole" {
  # The whole line: a sentence added to it, or a carve-out, goes red.
  local s
  s="$(span "$ORCH" '^## Ground rules$' '^## Configuration$')" || return 1
  printf '%s\n' "$FOREGROUND_RULE" | pins_in "$s" 'the ground rules'
  tr -d '\r' < "$ORCH" | grep -qxF -- "- $FOREGROUND_RULE" || { echo "the rule's line is not the rule alone"; return 1; }
}

@test "foreground: spec-review's lenses hold the rule, whole" {
  local s
  s="$(span "$REVIEW" '^## The three lenses$' '^1[.] ')" || return 1
  printf '%s\n' "$FOREGROUND_RULE" | pins_in "$s" 'the three lenses'
  tr -d '\r' < "$REVIEW" | grep -qxF -- "$FOREGROUND_RULE" || { echo "the rule's line is not the rule alone"; return 1; }
}

@test "foreground: the only background run the briefs' sources name is the base suite" {
  # A sentence that told an agent to run in the background would undo the rule. So
  # every skill, phase page and doc of the plugin is read, each line that says the word is one
  # of these, by the exact words around it, and each stays once.
  local f l seen='' allowed=(
    '**Test runs:** each agent brief says: foreground only, no background run'
    'it starts the full suite on the base commit in the background, in a'
    "or a result the run's own background run recorded on the base commit"
    'suite-base <feature> start` runs the test command in the background on a'
    'control. A background job with no job control starts with `SIGINT` ignored,'
    'J and N run it, and B starts it in the background on the base commit.'
    '**Test command:** B starts this command in the background, before the first'
  )
  local a n=0 found
  for f in "$ROOT"/pipeline/skills/*/SKILL.md "$ROOT"/pipeline/skills/pipeline/phases/*.md "$ROOT"/pipeline/docs/*.md; do
    while IFS= read -r l; do
      found=0
      for a in "${allowed[@]}"; do
        if [[ "$l" == *"$a"* ]]; then found=1; break; fi
      done
      [ "$found" = 1 ] || { echo "a new line says background, in $f: $l"; return 1; }
      n=$((n + 1))
    done < <(tr -d '\r' < "$f" | grep -i -- 'background')
  done
  # The rule is in two skills, and each other line in one place.
  [ "$n" -eq 8 ] || { echo "expected 8 lines that say background, found $n"; return 1; }
}

@test "the doc tells the orchestrator how to measure phase I" {
  local s
  s="$(span "$ROOT/pipeline/docs/phases.md" '^## Measuring phase I$' '^## Using them with the flags$')" || return 1
  pins_in "$s" 'Measuring phase I' <<'PINS'
| First in the message that sends the lenses | `dispatch`: starts the five lenses |
| As each lens returns | `done <lens>`, with `--seconds <n>` when the return states its own duration |
| Before the fixes | `start fixes` |
| After the fixes | `done fixes`, or `skip fixes no-findings` when there were none |
| Before the `bugs` lens reads the fixes | `start recheck` |
| When every finding has an outcome | write `findings-I.txt`, then `findings` |
`SEVERITY | lens | file:line | finding | outcome`. The outcome is `fixed`, `deferred` or `declined`,
write the file with the file tool, never through a shell command, and put each finding on one line.
A measure not taken reads `missing` or `null`, never 0.
PINS
}

@test "the doc says what each shape of a phase's seconds means" {
  pins_in "$(cat "$ROOT/pipeline/docs/phases.md")" 'a phase time' <<'PINS'
## Reading a phase's seconds
No key means a stamp is missing or is not a string.
`null` means a stamp does not parse, or the end is earlier than the start.
a phase started again in the same second as its old end reads 0,
PINS
}

@test "the fault harness is pointed at from the ground rules and explained in phases.md, whole" {
  local s
  s="$(span "$ORCH" '^## Ground rules$' '^## Configuration$')" || return 1
  pins_in "$s" 'the ground rules' <<'PINS'
- **A fault to plant** uses "The fault harness" in `pipeline:spec-review`; each brief names it. - **Test runs:**
PINS
  s="$(span "$ROOT/pipeline/docs/phases.md" '^## Planting faults$' '^## Questions that wait$')" || return 1
  exactly "$s" 'the phases.md section' <<'TEXT'
## Planting faults

To check that a test can go red, a run breaks the code on purpose in a
throwaway copy. `scripts/faults.sh` does this for every actor of a run.
`pipeline:spec-review` holds the rules, and the comment at the script's top
gives the form of its two files. The actors share the setup file, so none of
them rediscovers the same facts. They share no list of faults, so their
judgement stays independent.

It is fast in three ways, and none of them drops a check:

- **The matching test first.** Only a failed test that is named, and that
  passes the same way with no fault, ends a fault there. When that test stays
  green, or the result is not clear, the whole file runs.
- **Up to four at once**, each in a copy of its own. `maxParallelFaults` lowers
  it.
- **One ready copy.** Your files and `setup` are prepared once, and each run
  starts from a clean copy of that.

Each whole file also runs with no fault, before the faults and after them.
When either is not green, the faults that used it are not proven. A failure
that a neighbour could have caused, such as a port in use, runs again alone.

Results stay valid while your files, the list and the setup file stay the
same. The script cannot see a change in what `setup` brings in, so a finished
list with a `setup` runs again from the start.

The script reads the output of `node --test --test-reporter=spec`,
`pytest -v`, `go test -v`, and anything that prints TAP with numbered tests.
For another runner, give it two patterns, one for a passed test and one for a
failed one, with a real line of each to check them on. Many runners print a
passed test's name only with an option such as `--verbose`.
A script that runs the whole command again after a failure needs the two
patterns too.

A test that hangs is named only when the runner has a time limit of its own:
give `node --test` one with `--test-timeout`. Give the `focus` the option
`--test-force-exit` too, where your Node has it, or a timer that a fault leaves
running keeps the command alive. Leave it out of the whole command: that it no
longer ends is a sign too. The script waits 30 s or more for such a command, and often tries it
again alone.

What the copies leave out: files git ignores, and the files of a submodule.
Bring those in with `setup`. Put a large folder that tests only read, such as
`node_modules`, in the folder `FAULT_SHARED` names, and link to it. A tool that
writes a cache inside that folder needs a copy instead. The folder that `setup`
ran in moves after it. So what holds its full path, such as an editable
install, does not work in the copies, and the run with no fault says so.
TEXT
}

# --- pipeline:device-verify -------------------------------------------------

@test "device-verify stops on a missing adb, no device or more than one" {
  local s
  s="$(span "$DEVICE" '^## Preconditions' '^## The pass$')" || return 1
  exactly "$s" 'the preconditions' <<'TEXT'
## Preconditions — check, and stop loudly on failure

1. `adb` on PATH: try `command -v adb`, then `command -v adb.exe`, and
   say which name was found. WSL's bash cannot run a Windows install under
   the bare name; Git Bash can. Use the name found in every command below.
   Neither: report the missing tool and stop — the caller decides what a
   skipped verification means.
2. One device: `adb devices` lists the devices in state `device`. With
   `ANDROID_SERIAL` set, use that device, and when more than one is
   attached pass `-s <serial>` to every adb command; a serial not in the
   list: say so and stop. Unset, exactly one must be listed. Zero: say so
   and stop. More than one: say so and stop — guessing which device the
   human means is how a wrong phone gets a debug build.
3. A mobile project at the working directory (the pipeline's detector
   calls this `mobile-android`). If the project's own build tooling is
   not obvious from its manifest, ask rather than guessing a build
   command.
TEXT
}

@test "device-verify builds release, installs, screenshots and reads every screenshot back" {
  local s
  s="$(span "$DEVICE" '^Verifies by looking' '^## Preconditions')" || return 1
  exactly "$s" 'the opening' <<'TEXT'
Verifies by looking, not by compiling. The build succeeding is not the
claim; the screen showing the feature is.
TEXT
  s="$(span "$DEVICE" '^## The pass$' '^## Honesty rules$')" || return 1
  exactly "$s" 'the pass' <<'TEXT'
## The pass

1. **Build a release build** with the project's own build command —
   never a debug build; debug builds hide release-only failures. Show
   the command before running it. An unsigned release build will not
   install: if the project has no release signing set up, say so and ask
   before signing it with the debug key.
2. **Install** the artefact: `adb install -r <artefact>` for an `.apk`.
   An `.aab` does not install as it is: `bundletool build-apks
   --bundle=<aab> --output=<apks> --connected-device --ks=<keystore>
   --ks-key-alias=<alias>` with the project's release key, then
   `bundletool install-apks --apks=<apks>`, each with
   `--device-id=<serial>` when more than one is attached. Without `--ks`,
   bundletool signs with the debug key: ask first, as in step 1. A failed
   install is a finding, not an obstacle — report it verbatim.
3. **Navigate** to every screen the change touches. Map changed files
   to screens by the project's own structure where possible; where the
   mapping is unclear, say so and verify the entry screen plus whatever
   the change's description names.
4. **Screenshot** each screen: `adb exec-out screencap -p >
   <folder>/<name>.png`. The folder is
   `.delivery-kit/runs/<feature>/screenshots/` in a pipeline run, else
   `.delivery-kit/screenshots/`. Name it in the report.
5. **Read every screenshot back** and describe what it actually shows.
   The description is the verification: a screenshot nobody read is a
   file, not evidence.
TEXT
}

@test "device-verify names adb's name, the serial, signing, .aab and the screenshot folder" {
  # The section pins above catch any edit; these name the rule that went.
  local f
  f="$(flat "$DEVICE")" || return 1
  pins_in "$f" 'device-verify' <<'PINS'
try `command -v adb`, then `command -v adb.exe`, and say which name was found.
Use the name found in every command below.
With `ANDROID_SERIAL` set, use that device, and when more than one is attached pass `-s <serial>` to every adb command; a serial not in the list: say so and stop.
An unsigned release build will not install: if the project has no release signing set up, say so and ask before signing it with the debug key.
An `.aab` does not install as it is: `bundletool build-apks --bundle=<aab> --output=<apks> --connected-device --ks=<keystore> --ks-key-alias=<alias>` with the project's release key, then `bundletool install-apks --apks=<apks>`
Without `--ks`, bundletool signs with the debug key: ask first, as in step 1.
WSL's bash cannot run a Windows install under the bare name; Git Bash can.
The folder is `.delivery-kit/runs/<feature>/screenshots/` in a pipeline run, else `.delivery-kit/screenshots/`. Name it in the report.
PINS
}

@test "device-verify never reports verification that did not happen" {
  local s
  # The last section: read to the end of the file, so a rule appended after
  # it is part of the comparison.
  s="$(tr -d '\r' < "$DEVICE" | awk '/^## Honesty rules$/ { on = 1 } on' | tr '\n' ' ' | tr -s ' ')"
  s="${s% }"
  exactly "$s" 'the honesty rules' <<'TEXT'
## Honesty rules

- Never report verification that did not happen. A screen you could not
  reach is reported as unreached, with the reason.
- Never call a build "working" from the build log alone.
- If the device disconnects mid-pass, report which screens were
  verified before the disconnect and which were not.
TEXT
}
