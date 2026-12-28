#!/usr/bin/env bash
# progress.sh — state and lock mechanics for the pipeline plugin.
#
# Contract, shared with preflight.sh and inherited from the spec tool's own
# scripts: PURE JSON (or a bare path, or nothing) on stdout, every
# diagnostic on stderr. A warning printed into a JSON stream is a parse
# failure that reads like a missing feature. The exceptions, by design, are
# plain text that is the answer and nothing else: piece-next prints two
# lines, a heading and its task ids; the commit commands print the commit
# id they recorded; --list prints paths, one per line; guide prints the
# review guide and commit-list prints K's list; i-measure prints what it
# recorded; suite-key prints a key,
# suite-record a verdict, suite-lookup a record's path and a summary,
# tap-check one summary line, and get the value it was asked for. board is
# JSON, as the contract says: the phase board, the open gate and the
# repository lock.
#
# Everything this file writes lives under .delivery-kit/, and the commit
# commands write git commits, never a path under it. The state directory is
# the user's to ignore; the skill (never this script) offers the one
# gitignore line.
#
# jq here may be a native Windows binary with text-mode stdout: command
# substitution strips the trailing CR it emits, `read` does not (measured
# repeatedly in this repository's suite) — so this script reads jq only
# through command substitution and jq's exit codes, never `while read`, and
# the commit commands also pass $JQB (jq -b where this jq takes it: binary
# output, no CR) and strip any CR left. git's path lists are read
# NUL-separated from a file instead. Every file this script writes with jq —
# the state file, the lock, the metrics file — is written with $JQB too, so
# it holds LF line endings on every system: a Windows jq without -b wrote
# the state file in CRLF (measured, jq 1.8.1). jq 1.6 is the oldest jq
# this script supports.
set -euo pipefail

STATE_ROOT=".delivery-kit"
# The folder that holds this script, absolute: trailer-check.sh sits beside
# it, and the run may change directory before a commit.
SCRIPT_DIR="${BASH_SOURCE[0]}"
case "$SCRIPT_DIR" in */*) SCRIPT_DIR="${SCRIPT_DIR%/*}" ;; *) SCRIPT_DIR=. ;; esac
SCRIPT_DIR="$(CDPATH='' cd -P -- "$SCRIPT_DIR" && pwd -P)" || { printf 'progress.sh: cannot find the folder that holds progress.sh\n' >&2; exit 1; }
# This script's own path, for the base suite runner it starts in the
# background: a copy under another name runs itself, never the original.
SCRIPT_PATH="$SCRIPT_DIR/${BASH_SOURCE[0]##*/}"

warn() { printf 'progress.sh: %s\n' "$*" >&2; }
die()  { printf 'progress.sh: %s\n' "$*" >&2; exit 1; }
# HIDDEN_CHARS: the characters that can disguise text, one list for this
# script and trailer-check.sh. A copy of this script made without it stops
# here, saying so: bash's own error would name the copy's full path.
[ -r "$SCRIPT_DIR/hidden-chars.sh" ] || die "hidden-chars.sh is missing beside progress.sh"
# shellcheck source-path=SCRIPTDIR source=hidden-chars.sh
. "$SCRIPT_DIR/hidden-chars.sh"
[ -r "$SCRIPT_DIR/names.sh" ] || die "names.sh is missing beside progress.sh"
# shellcheck source-path=SCRIPTDIR source=names.sh
. "$SCRIPT_DIR/names.sh"
[ -r "$SCRIPT_DIR/phases.sh" ] || die "phases.sh is missing beside progress.sh"
# Sourced by the folder this script was called by, which phases.sh prints.
PHASES_SH="${BASH_SOURCE[0]%/*}/phases.sh"
case "$PHASES_SH" in /*|[A-Za-z]:*) ;; *) PHASES_SH="$SCRIPT_DIR/phases.sh" ;; esac
# shellcheck source-path=SCRIPTDIR source=phases.sh
. "$PHASES_SH"
[ -r "$SCRIPT_DIR/people.sh" ] || die "people.sh is missing beside progress.sh"
# shellcheck source-path=SCRIPTDIR source=people.sh
. "$SCRIPT_DIR/people.sh"
[ -r "$SCRIPT_DIR/follow-up.sh" ] || die "follow-up.sh is missing beside progress.sh"
# shellcheck source-path=SCRIPTDIR source=follow-up.sh
. "$SCRIPT_DIR/follow-up.sh"

# Every invocation removes what it made, on any exit: suite-key's scratch
# file, the mark of a start it is writing or has taken, a text file's checked copy, with_trailers' message copy and its
# check's error file, show-message's record message, and the state lock
# this process holds. Each name starts empty: one inherited from the
# caller's environment names a file this process did not make, and an
# inherited STATE_LOCK would also read as a lock already held.
SK_SCRATCH='' SK_START='' TEXT_COPY='' TR_MSG='' TR_ERR='' SHOW_MSG='' STATE_VAL='' STATE_LOCK='' SOFT_EXIT=''
# The card's (see card_write): its temporary file, whether this command
# changed something the card reports, and the session a removed lock named.
CARD_TMP='' CARD_DUE='' CARD_SESSION='' RULES_TEXT='' WHERE_STOPS='?'
on_exit() {
  local rc=$?
  # Most commands made none of these, and a program started for nothing is
  # what a run pays most for on Windows.
  [ -z "${SK_SCRATCH:-}${SK_START:-}${TEXT_COPY:-}${TR_MSG:-}${TR_ERR:-}${SHOW_MSG:-}${STATE_VAL:-}${CARD_TMP:-}" ] \
    || rm -f "${SK_SCRATCH:-}" "${SK_START:-}" "${TEXT_COPY:-}" "${TR_MSG:-}" "${TR_ERR:-}" "${SHOW_MSG:-}" "${STATE_VAL:-}" "${CARD_TMP:-}"
  if [ -n "${STATE_LOCK:-}" ]; then lock_remove "$STATE_LOCK" || true; fi
  # A clock stops no run: what refused `question` is said, and it exits 0.
  if [ "$SOFT_EXIT" = 1 ] && [ "$rc" -ne 0 ]; then warn "no question time is recorded, and the run goes on"; exit 0; fi
}
trap on_exit EXIT
usage() { die "usage: progress.sh <init|branch-cut|read|validate|phase-start|phase-done|rules|where|review-mode|question|notice|evidence|pull-request|summary|follow-ups|follow-up-start|follow-up-show|follow-up-approve|follow-up-push-check|follow-up-finish|from-validate|lock-take|lock-release|commit-add|piece-next|snapshot|spec-commit|piece-commit|late-commit|remainder-commit|show-message|record-branch|guide|commit-list|metrics|i-measure|state-set|drop-stale|suite-key|suite-record|suite-lookup|suite-base|tap-check|report-check|ask-later|pending|answer|pending-check|abandon|get|board> <feature> [args]"; }

# tap-check, report-check, rules and notice need no jq: they read with awk, and the
# repository's scripts/check-suite.sh calls the first, which needs only bash and
# awk.
case "${1:-}" in
  tap-check|report-check|rules|notice) ;;
  *) command -v jq >/dev/null 2>&1 || die "jq is required and was not found on PATH" ;;
esac

# JQB is -b when this jq takes it, and empty when it does not. -b (binary
# output) keeps a native Windows jq from ending every line with CR, and
# every jq 1.7 or later takes it on every system; jq 1.6 takes it only on
# Windows, and refuses it elsewhere as an unknown option, where jq writes LF
# without it. So it is asked, once per process, by the dispatch below —
# never assumed. validate and read do not use it and ask nothing.
# JQB_ASKED is 1 once it is known.
JQB='' JQB_ASKED=''
jq_b_probe() { if jq -b -n 1 >/dev/null 2>&1; then JQB=-b; else JQB=''; fi; JQB_ASKED=1; }
# jq_first <jq arguments...> — jq's raw answer in FIRST, for the first jq of a
# command: it is asked with -b, and an answer shows that this jq takes -b, so
# no program is started only to learn that. A jq that fails, for this or any
# other reason, gives status 1 and no answer. Then the probe says what is so,
# and the caller asks again the way it always did.
FIRST=''
jq_first() {
  local b="$JQB"
  [ -n "$JQB_ASKED" ] || b=-b
  if FIRST="$(jq ${b:+"$b"} -r "$@" 2>/dev/null)"; then
    JQB="$b"; JQB_ASKED=1; FIRST="${FIRST//$'\r'/}"
    return 0
  fi
  FIRST=''
  [ -n "$JQB_ASKED" ] || jq_b_probe
  return 1
}

# Feature names come from the spec tool (NNN-slug). Anything else could
# escape the runs directory, so the shape is enforced, loudly, everywhere.
# A name made only of dots passes that shape and still escapes: "." and ".."
# are directories already, so `init ..` wrote .delivery-kit/progress.json
# and `init .` wrote runs/progress.json (measured). It is refused by name.
# So is a name ending in a dot: Win32 drops a trailing dot, so a native
# Windows jq cannot open .delivery-kit/runs/a./progress.json, and
# preflight.sh refuses such a spec folder segment for the same reason. One
# rule covers both, since a name made only of dots ends in one.
feature_ok() {
  run_name_ok "$1" || return 1
  case "$1" in *.) return 1 ;; esac
  return 0
}
need_feature() {
  feature_ok "$1" && return 0
  local shown_f
  shown shown_f "$1"
  run_name_ok "$1" || die "feature name '$shown_f' — letters of any language, digits, dot, dash, underscore only"
  case "$1" in
    *[!.]*) die "feature name '$shown_f' ends with a dot, which Windows drops from a folder name" ;;
  esac
  die "feature name '$shown_f' is only dots, which names a directory that already exists, not a run"
}

state_file() { printf '%s/runs/%s/progress.json' "$STATE_ROOT" "$1"; }
lock_file()  { printf '%s/lock' "$STATE_ROOT"; }
now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

# The full phase alphabet. DONE is the terminal marker, not a phase a run
# works in — but phase-start accepts it so a finishing run can record it.
PHASES=" preflight A B C C.5 D E F F.5 G H H.5 H.7 I J K L M N N.5 O DONE "
# Each phase's name for a person, in PHASES order: docs/phases.md's names,
# which a test holds equal to these.
PHASE_LABELS='probe and decide|extract the seed|specify|clarify|spec quality gate|plan|tasks|analyze|test baseline|implementer|implement|converge|simplify|deep review|analyzer and full suite|commit|push and pull request|pull request comments|re-verify|runtime check|release|done'
# Word by word, never a substring match: `case "$PHASES" in *" $1 "*)`
# accepted a run of adjacent names, because "A B" and "C C.5" with their
# surrounding spaces ARE substrings of the list (measured). An exact
# comparison against each word refuses them, and anything else that is not
# one whole name. The list is split on spaces only, never globbed: no name
# holds a pattern character.
phase_known() {
  local p
  for p in $PHASES; do [ "$p" = "$1" ] && return 0; done
  return 1
}

# word_in <word> <space-separated words> — word by word, so "a b" is no word.
word_in() {
  local w
  for w in $2; do [ "$w" != "$1" ] || return 0; done
  return 1
}

# What a recorded commit holds. One list, read by the check and by its message.
KINDS=" spec piece converge simplify review tests constitution other "
# Word by word, as phase_known is: a substring match accepts "spec piece",
# for the same reason (measured).
kind_known() {
  local k
  for k in $KINDS; do [ "$k" = "$1" ] && return 0; done
  return 1
}

# The keys every state file must hold, in the order validate names a missing
# one. One list, read by both checks below.
REQUIRED_KEYS="feature current_phase completed_phases gates timestamps artifacts"

# validate's checks as ONE jq program, because every subcommand validates and
# a jq process costs far more than the checks do on Windows: on a 19 KB state
# file, ten alternating runs each, the nine-process form averaged 1.9 s a call
# and this one 0.47 s, bash start-up included (2026-10-06). It reads the
# file slurped, judges only a file that is exactly ONE JSON document, and
# answers one line naming the FIRST fault, in the order the per-check form
# finds them:
#   nojson        the document is null or false (`jq -e .` fails on those)
#   missing<US>K  key K is absent; any non-object fails on the first key,
#                 because `has` errors on it
#   notarray      completed_phases is not an array
#   phase<US>P    current_phase is the string P, for bash to judge
#   other         current_phase is not a string; bash reads it as before
#   each          not one document; judged document by document below
# The string comes last so the line ending jq adds lands where the per-check
# form's did, and command substitution strips it the same way.
# shellcheck disable=SC2016 # a jq program: $d, $k and $ARGS are jq's
VALIDATE_JQ='
  if length != 1 then "each"
  else .[0]
  | if . == null or . == false then "nojson"
    elif type != "object" then "missing\u001f" + $ARGS.positional[0]
    else . as $d
    | [$ARGS.positional[] | select(. as $k | $d | has($k) | not)] as $gone
    | if ($gone | length) > 0 then "missing\u001f" + $gone[0]
      elif (.completed_phases | type) != "array" then "notarray"
      elif (.current_phase | type) == "string" then "phase\u001f" + .current_phase
      else "other" end
    end
  end'

# The per-check form, kept for what the one program does not judge: a file
# that is not exactly one JSON document — unparseable, empty, or several
# documents, where jq judges each document in turn and its exit status
# across them is not the same in every jq version. Sets cp.
validate_each() {
  local key
  # A file with no byte but whitespace is not JSON, whatever jq says: jq 1.6
  # -e exits 0 on an empty file, which read as "current_phase ''".
  [ -n "$(LC_ALL=C tr -d ' \t\r\n' < "$1" | head -c 1)" ] || die "$1 is not valid JSON"
  jq -e . "$1" >/dev/null 2>&1 || die "$1 is not valid JSON"
  for key in $REQUIRED_KEYS; do
    if ! jq -e --arg k "$key" 'has($k)' "$1" >/dev/null 2>&1; then
      die "$1 is missing required key '$key'"
    fi
  done
  if ! jq -e '.completed_phases | type == "array"' "$1" >/dev/null 2>&1; then
    die "$1: completed_phases must be an array"
  fi
  cp="$(jq -r '.current_phase // empty' "$1")"
}

cmd_validate() {
  need_feature "$1"
  sf="$(state_file "$1")"
  [ -f "$sf" ] || die "no state file at $sf"
  validate_file "$sf"
}

# validate_file <path> — validate's checks on any file, so a whole-file write
# can be judged in its temp file before it replaces the state file. Prints
# the path, as validate always has.
validate_file() {
  sf="$1"
  # A jq that fails here (a parse error, or a program it cannot run) answers
  # nothing, and nothing falls through to the per-check form.
  # shellcheck disable=SC2086 # REQUIRED_KEYS is split into words on purpose
  v="$(jq -r -s "$VALIDATE_JQ" "$sf" --args $REQUIRED_KEYS 2>/dev/null)" || v=""
  case "${v%%$'\x1f'*}" in
    nojson)   die "$sf is not valid JSON" ;;
    missing)  die "$sf is missing required key '${v#*$'\x1f'}'" ;;
    notarray) die "$sf: completed_phases must be an array" ;;
    phase)    cp="${v#*$'\x1f'}" ;;
    other)    cp="$(jq -r '.current_phase // empty' "$sf")" ;;
    *)        validate_each "$sf" ;;
  esac
  phase_known "$cp" || die "$sf: current_phase '$cp' is not a phase this pipeline knows"
  printf '%s\n' "$sf"
}

# state_root_untracked — stops when git's index holds, under the state
# directory in any letter case and at any depth, a link (mode 120000) or a
# submodule (160000), or any entry at .delivery-kit, .delivery-kit/runs or
# .delivery-kit/suite-results themselves: such an entry checks out pointing
# wherever its author chose, and the run's state and lock would follow it.
# A tracked regular file inside a real folder is left to the tracked-state
# check, and an untracked link the developer made is theirs. The dispatch
# runs it before every command that may write under the state directory.
# STATE_ROOT_AWK judges the index's entries, read with their modes from
# `ls-files -s`, one entry a line, and prints the first one refused: git
# quotes a path holding a line feed or another control character, so each
# line starts with its mode, and a quoted path never equals one of the three
# names, which need no quoting. Not -z: awk cannot split on a NUL in every
# awk, and preflight.sh, which holds the same line, runs no tool outside its
# own set to turn it into one it can. A test holds the two lines equal. One
# git process when it can read the index: only a failed read asks whether
# this is a work tree at all, as outside one there is no index to ask. awk
# reads every line, so git is never cut off under pipefail.
# shellcheck disable=SC2016 # an awk program: its $ names are awk's
STATE_ROOT_AWK='!n { t = index($0, "\t"); if (t == 0) next; p = substr($0, t + 1); l = tolower(p); if ($1 == "120000" || $1 == "160000" || l == ".delivery-kit" || l == ".delivery-kit/runs" || l == ".delivery-kit/suite-results") { print p; n = 1 } }'
state_root_untracked() {
  local hit rc=0 hit_s
  command -v git >/dev/null 2>&1 || return 0
  hit="$(git --no-literal-pathspecs ls-files -s -- ":(literal,icase)$STATE_ROOT" 2>/dev/null | {
      # Nearly every repository tracks nothing there, and then there is nothing
      # to judge. Where git names an entry, awk judges the first, then the rest,
      # and always reads to the end: git must not be cut off.
      IFS= read -r line || [ -n "$line" ] || exit 0
      printf '%s\n' "$line" | LC_ALL=C awk "$STATE_ROOT_AWK" && LC_ALL=C awk "$STATE_ROOT_AWK"
    })" || rc=$?
  hit="${hit%%$'\n'*}"  # one entry is named, as each awk names one
  if [ "$rc" -ne 0 ]; then
    [ "$(git rev-parse --is-inside-work-tree 2>/dev/null)" = true ] || return 0
    die "the index could not be read: git ls-files failed, so it cannot be told whether $STATE_ROOT is tracked; run git ls-files to see why"
  fi
  [ -n "$hit" ] || return 0
  shown hit_s "$hit"
  die "'$hit_s' is tracked in git in the run's state directory as a link, a submodule, or an entry where .delivery-kit, its runs/ or its suite-results/ folder must be, so the run's state and lock would follow it, maybe out of this repository: remove it from git with git rm --cached, ignore .delivery-kit/, then run this again"
}

# --- the run's clocks ---------------------------------------------------------
# `timing` in the state file: when the run started and ended, every attempt of
# a phase, and every question put to the owner. `timestamps` holds one pass of
# each phase, so a phase that was interrupted and run again lost its first
# pass; it is written as it always was, for whoever reads it. phase-start adds
# an attempt, and one still running by then is marked interrupted: its end was
# never recorded, and none is made up. phase-done ends the attempt it matches,
# once. question records a wait. Every stamp is UTC, in whole seconds.
# unasked($p) is true for a gate that holds the owner's answer with no wait:
# G's questions, implementer and review, are waits of F.5 when they are put
# while the base suite runs. A review mode typed in advance was no question.
# A measure stops nothing: a `timing` that does not read is replaced by one
# that says its start is unknown, as is one a release before this never made.
# shellcheck disable=SC2016 # a jq program: its $ names are jq's
TIMING_DEFS='
  def clocks_ok: type == "object"
    and (.attempts | type == "array" and all(type == "object" and (.phase | type) == "string" and (.outcome | type) == "string"))
    and (.waits | type == "array" and all(type == "object" and (.phase | type == "string" or . == null) and (.outcome | type) == "string"));
  def clocks: if (.timing | clocks_ok) then .timing
    else {version: 1, started: null, startedFrom: "unknown", ended: null, attempts: [], waits: []} end;
  def shut($was; $now): map(if .outcome == $was then .outcome = $now else . end);
  def unasked($p): (try .gates[$p] catch null) as $g
    | ($g | type) == "object"
      and (if $p == "G" then ($g.reviewMode | type) == "string" and $g.reviewModeFrom == null
           elif $p == "K" or $p == "L" then ($g.answer | type == "string" and (test("^auto") | not))
             and ($p == "K" or $g.joint != true)
           else false end)
      and ([clocks | .waits[] | select(.phase == $p or ($p == "G" and .phase == "F.5" and (.kind | test("^(implementer|builder|review)$"))?))] | length == 0);'

# question <feature> shown <kind> | answered — the owner's side of the clock:
# run just before a question is put to the owner, and as soon as the reply is
# in. One question is open at a time, and it belongs to the attempt that is
# running. A question that is still open when a phase starts or ends, or when
# the next one is shown, was answered or cut off and nobody said when: it keeps
# no answer time. Nothing here stops a run: a wrong call, a lock this session
# does not hold, or a state file that does not read is said, and exits 0.
cmd_question() {
  local what="${2:-}" kind="${3:-}" open usage='usage: question <feature> shown <kind> | question <feature> answered — nothing is recorded'
  feature="$1"
  case "$#:$what" in
    3:shown) kind_ok "$kind" || { warn "$usage; a kind is one word of at most 40 characters, as commit or push"; return 0; } ;;
    2:answered) ;;
    *) warn "$usage"; return 0 ;;
  esac
  valid_state "$feature"
  state_lock "$sf"
  open="$(jqs "$TIMING_DEFS"' if ('"$RUN_END_JQ"') == "follow-up" then "none" else [clocks | .waits[] | select(.outcome == "open")] | length end' "$sf")" || die "$sf could not be read"
  # The run has ended, and its clocks with it.
  if [ "$open" = none ]; then state_unlock; return 0; fi
  # shellcheck disable=SC2016 # jq programs: their $ names are jq's
  case "$what:$open" in
    shown:*)
      [ "$open" = 0 ] || warn "the question before this one has no answer time: run question $feature answered as soon as a reply is in"
      state_write "$sf" "$TIMING_DEFS"' .timing = (clocks
        | .waits |= shut("open"; "interrupted")
        | ([.attempts[] | select(.outcome == "running")] | last) as $a
        | .waits += [{id: ((.waits | length) + 1), attempt: $a.id, phase: $a.phase, kind: $k, shown: $t, answered: null, outcome: "open"}])' \
        --arg k "$kind" --arg t "$(now)" ;;
    answered:0) warn "no question is open, so no answer time is recorded" ;;
    *)
      state_write "$sf" "$TIMING_DEFS"' .timing = (clocks
        | .waits |= map(if .outcome == "open" then .answered = $t | .outcome = "answered" else . end))' --arg t "$(now)" ;;
  esac
  state_unlock
  CARD_DUE=1
}

# init [... --started <stamp>] — the stamp is pre-flight's `startedAt`: the run
# began there, before its state file could exist. One that is no stamp, or is
# later than now, is said, and the run's clock starts at init.
cmd_init() {
  local at started='' from=init
  need_feature "$1"
  feature="$1"; branch="${2:-}"; base="${3:-}"; ptype="${4:-}"
  sf="$(state_file "$feature")"
  if [ -f "$sf" ]; then
    # Idempotent: an existing, valid state file is the run's memory and is
    # never clobbered — re-running init is how a resumed session finds it.
    cmd_validate "$feature" >/dev/null
    init_metrics "$feature" "$sf"
    printf '%s\n' "$sf"
    return 0
  fi
  at="$(now)"
  if [ "${5:-}" = --started ]; then
    # shellcheck disable=SC2016 # a jq program: its $ names are jq's
    if jq -n -e --arg s "${6:-}" --arg n "$at" \
         '($s | test("^[0-9]{4}(-[0-9]{2}){2}T[0-9]{2}(:[0-9]{2}){2}Z\\z")) and (try ($s | fromdateiso8601) catch infinite) <= ($n | fromdateiso8601)' > /dev/null 2>&1; then
      started="$6"; from=preflight
    else
      warn "--started takes pre-flight's startedAt, a time not later than now, as $at: the run's clock starts now"
    fi
  fi
  mkdir -p "${sf%/*}"
  # Written to a temporary file beside it and moved into place, as every
  # other write here is: a jq that dies part way leaves no half a file that
  # every later command would stop on as not JSON.
  local tmp
  tmp="$(mktemp "$sf.XXXXXX")" || die "could not make a temporary file beside $sf — no state file is made"
  if ! jq ${JQB:+"$JQB"} -n --arg f "$feature" --arg b "$branch" --arg bb "$base" --arg pt "$ptype" \
    --arg at "${started:-$at}" --arg from "$from" '{
    feature: $f, branch: $b, baseBranch: $bb, projectType: $pt,
    current_phase: "preflight", completed_phases: [],
    timestamps: {}, artifacts: {}, pr_url: "", commits: [],
    implementer: "", test_baseline: "", last_task: "",
    deferred_ambiguities: [], analyze_changelog: [],
    config: {}, speckit: {}, capabilities: {}, gates: {},
    timing: {version: 1, started: $at, startedFrom: $from, ended: null, attempts: [], waits: []}
  }' > "$tmp"; then
    rm -f "$tmp"; die "the write to $sf failed — no state file is made"
  fi
  mv "$tmp" "$sf" || { rm -f "$tmp"; die "could not move the new state file into place at $sf"; }
  init_metrics "$feature" "$sf"
  printf '%s\n' "$sf"
}

# init_metrics <feature> <state file> — the run file, made by init when it
# is absent, on a fresh run and on a resume alike; one that exists is left
# for metrics to refresh. A failure here is said and does not stop init:
# the state file is the run's memory, and metrics at the next phase
# boundary tries again. Nothing reaches stdout, which carries init's path.
init_metrics() {
  local mf
  mf="$(run_dir "$1")/pipeline-run.json"
  [ ! -e "$mf" ] || return 0
  ( metrics_write "$1" "$2" ) > /dev/null || warn "could not make $mf now; progress.sh metrics makes it"
}

# branch_name_ok <value> — git takes the value as a branch name and does not
# expand it: `check-ref-format --branch` prints @{-1} as the branch it means. The
# rest of the rule is names.sh's, one for this script and preflight.sh.
branch_name_ok() {
  [ -z "$(name_problem "$1")" ] && [ "$(git check-ref-format --branch "$1" 2>/dev/null)" = "$1" ]
}

# checkout_landed <branch> <git's output> — after a failed git checkout: a
# post-checkout hook's non-zero exit is git's, with HEAD already moved. When HEAD
# is on the branch, this says so and stops, as no later line would be true.
checkout_landed() {
  local err_s
  if [ "$(git symbolic-ref -q HEAD || true)" = "refs/heads/$1" ]; then
    shown err_s "$2"
    die "branch '$1' is checked out, but a later step failed, such as a git hook: $err_s"
  fi
}

# branch-cut <feature> — phase B's branch cut, safe to run again, as init is.
# The branch and the base come from the state file. Full refs in every git
# call, so a tag of the same name is never read in place of a branch. It never
# deletes a branch, moves a branch's commit or discards work: git refuses a
# switch that would overwrite a file, and that refusal is this command's. The
# state file's text reaches a refusal only through shown, until both names pass.
cmd_branch_cut() {
  local f="$1" b base b_low base_low rc=0 err err_s shown_name
  [ $# -eq 1 ] || die "usage: branch-cut <feature>"
  need_git_top
  sf="$(cmd_validate "$f")"
  b="$(jqs '.branch? | strings' "$sf")" || b=''
  base="$(jqs '.baseBranch? | strings' "$sf")" || base=''
  [ -n "$b" ] || die "$sf records no branch"
  [ -n "$base" ] || die "$sf records no base branch"
  if ! branch_name_ok "$b"; then shown shown_name "$b"; die "'$shown_name' in $sf is not a branch name"; fi
  if ! branch_name_ok "$base"; then shown shown_name "$base"; die "'$shown_name' in $sf is not a branch name"; fi
  # Any letter case: a file system that ignores case reads the two as one ref.
  b_low="$(printf '%s' "$b" | LC_ALL=C tr '[:upper:]' '[:lower:]')"
  base_low="$(printf '%s' "$base" | LC_ALL=C tr '[:upper:]' '[:lower:]')"
  [ "$b_low" != "$base_low" ] || die "the branch in $sf is the base branch '$base': a run cuts a branch of its own"
  if [ "$(git symbolic-ref -q HEAD || true)" = "refs/heads/$b" ]; then
    printf 'already on branch %s\n' "$b"; return 0
  fi
  git rev-parse --verify --quiet "refs/heads/$base^{commit}" > /dev/null \
    || die "the base branch '$base' has no commit here"
  if ! git rev-parse --verify --quiet "refs/heads/$b^{commit}" > /dev/null; then
    if ! err="$(git checkout -q -b "$b" "refs/heads/$base" 2>&1)"; then
      checkout_landed "$b" "$err"
      shown err_s "$err"
      die "git could not cut branch '$b': $err_s"
    fi
    printf 'branch %s cut from %s\n' "$b" "$base"; return 0
  fi
  git merge-base --is-ancestor "refs/heads/$base" "refs/heads/$b" || rc=$?
  case "$rc" in
    0) ;;
    1) die "branch '$b' exists, and the base '$base' is not its ancestor. Nothing changed. To use it anyway, run: git checkout $b" ;;
    *) die "git merge-base failed with status $rc on '$base' and '$b'" ;;
  esac
  if ! err="$(git checkout -q "$b" 2>&1)"; then
    checkout_landed "$b" "$err"
    shown err_s "$err"
    die "git could not switch to branch '$b', and nothing changed: $err_s"
  fi
  printf 'switched to branch %s\n' "$b"
}

# review-mode <feature> <commits|pauses> — --review-mode, as the person typed it
# in this run's command: how they review the pieces, answered before G asks. It
# is recorded with where it came from, which no other command writes, and an
# answer that is there is never replaced (see state-set). One line says what
# holds from here on; where the run has no pieces to review, nothing is written.
cmd_review_mode() {
  local mode="${2:-}" how
  feature="$1"
  [ $# -eq 2 ] || die "usage: review-mode <feature> <commits|pauses>"
  case "$mode" in commits|pauses) ;; *) die "--review-mode takes commits or pauses, and nothing else" ;; esac
  valid_state "$feature"
  state_lock "$sf"
  # shellcheck disable=SC2016 # a jq program: its $ names are jq's
  how="$(jqs '.gates.G as $g | ($g | type) as $t
    | (if $t == "object" then $g.answer else $g end) as $a | (if $t == "object" then $g.reviewMode else null end) as $m
    | if $m == "commits" or $m == "pauses" then "kept " + $m
      elif ($a | tostring | test("^handoff"; "i")) or (.completed_phases | index("G")) != null then "none"
      elif $t == "object" or $t == "string" or $t == "null" then "new" else "odd" end' "$sf")" || die "$sf could not be read"
  # shellcheck disable=SC2016 # a jq program: its $ names are jq's
  case "$how" in
    new)
      state_write "$sf" '.gates.G |= ((if type == "object" then . elif type == "string" then {answer: .} else {} end)
        + {reviewMode: $m, reviewModeFrom: "--review-mode"})' --arg m "$mode"
      printf 'review mode: %s, from --review-mode\n' "$mode" ;;
    "kept $mode") printf 'review mode: %s, as this run recorded it\n' "$mode" ;;
    kept*) printf 'review mode: %s, as this run recorded it; --review-mode %s changes nothing\n' "${how#kept }" "$mode" ;;
    none) printf 'review mode: not used: this run builds from a package, or its G ended without one, and it keeps its single commit\n' ;;
    *) die "$sf: gates.G is none of the shapes a run records" ;;
  esac
  state_unlock
}

# RUN_NEEDS_JQ — what the phases from H on stand on, in one word: "ok";
# "baseline", when the state file records no test baseline; "late", the same
# once H has begun; "answer", when it records no answer at G; or "review", when
# G was left between its two questions: claude is recorded, G is not finished,
# and the review answer is not there. A run whose G finished without one began
# on an older release, and passes. A baseline is
# a string that is not blank, or an object that is not empty, as runs of 2026
# recorded it. A run whose B recorded that the project has no test command
# needs none. An answer is a string whose first word is claude or handoff, in
# gates.G itself or in its `answer`. H_BEGUN_JQ: H was started or finished, or
# a piece is committed. From then on a suite run on the present tree holds the
# feature's own failures, so it can never be the baseline.
# shellcheck disable=SC2016 # jq programs: their $ names are jq's
H_BEGUN_JQ='((.completed_phases | index("H")) != null) or ((try .timestamps.H.started catch null) != null)
  or ([.commits[]? | objects | select(.kind? == "piece")] | length > 0)'
# shellcheck disable=SC2016 # a jq program: its $ names are jq's
RUN_NEEDS_JQ='(('"$H_BEGUN_JQ"')) as $begun
  | (.test_baseline | (type == "string" and test("[^[:space:]]")) or (type == "object" and length > 0)) as $base
  | ((try .gates.B.testCommand catch null) == "none") as $none
  | ((try .gates.G catch null) | if type == "object" then .answer else . end
     | type == "string" and test("^(claude|handoff)([^[:alnum:]_-]|$)"; "i")) as $g
  | ($begun or ((.completed_phases | index("G")) != null)
     or (try .gates.G.reviewMode catch null | . == "commits" or . == "pauses")
     or (try .gates.G catch null | if type == "object" then .answer else . end | tostring | test("^handoff"; "i"))) as $r
  | if ($base or $none) | not then (if $begun then "late" else "baseline" end)
    elif $g | not then "answer" elif $r then "ok" else "review" end'

# needs_met <state file> <phase> <what asks> — stops when the phase is one
# from H to O and the run lacks what those stand on. DONE needs nothing: it
# closes a run. Asked by phase-start and by from-validate, so no way in is
# without it. The same reading gives phase-start the stops still in front of the
# run, as WHERE_STOPS: one more program at each phase would cost Windows most.
needs_met() {
  local p late=false what
  for p in $PHASES; do
    [ "$p" != H ] || late=true
    [ "$p" != "$2" ] || break
  done
  # shellcheck disable=SC2016 # a jq program: its $ names are jq's
  what="$(jqs --argjson starting true '(if ('"$RUN_END_JQ"') == "follow-up" then "follow-up" else (try ('"$RUN_NEEDS_JQ"') catch "bad") end) + " " + (try ('"$WHERE_JQ"') catch "?")' "$1")" || die "$1 could not be read"
  WHERE_STOPS="${what#* }"; what="${what%% *}"
  # Its one question is before its one push: no phase may go round it.
  [ "$what" != follow-up ] || die "a follow-up of this run is open, so $3 $2 is refused: /pipeline:follow-up goes on with it, and follow-up-finish ends it"
  if [ "$2" = DONE ]; then WHERE_STOPS=''; return 0; fi
  [ "$late" = true ] || return 0
  case "$what" in
    ok) ;;
    baseline) die "$3 $2 needs the test baseline, and the state file records none: J could not tell an old failure from a new one. Enter at F.5 first: --from F.5" ;;
    late) die "$3 $2 needs the test baseline, and the state file records none. H has begun, so a run of the suite on the present files would hide this feature's own failures. Show the owner this. Recover the first result, or run the suite on the commit the branch was cut from, in a separate checkout. Then record it with: progress.sh state-set <feature> test_baseline <json> --recover-baseline. Your work is unchanged" ;;
    answer) die "$3 $2 needs G's answer, claude or handoff, and gates.G records neither. Enter at G first: --from G" ;;
    review) die "$3 $2 needs G's second answer, how the owner reviews the pieces: gates.G holds claude and no reviewMode that is commits or pauses, and G is not finished. Enter at G first: --from G" ;;
    *) die "$1: could not tell what the run has recorded ('$what')" ;;
  esac
}

cmd_phase_start() {
  local where=true
  feature="$1"; phase="${2:-}"
  [ -n "$phase" ] || die "phase-start needs a phase"
  phase_known "$phase" || die "unknown phase '$phase' (legal:${PHASES% })"
  shift 2
  where_flags "$@" || { where=false; warn "phase-start takes --auto, --auto-release, --until <phase> and --dry-run after the phase: the line that says where the run is is left out"; }
  valid_state "$feature"
  # Its rules first: a phase whose rules cannot be read is not started.
  if ! word_in "$phase" "$RULES_FIRST"; then rules_read "$phase"; fi
  # Written at the START of the phase, so a crash still records which phase
  # to re-enter. Re-entering a completed phase is safe by design; this
  # write is an in-place update either way. Pre-flight is the exception: a
  # resume runs it again on a run that stopped further on, and a write there
  # would lose the place, so once a run has left pre-flight it moves nothing.
  # A DONE run has no place to lose, and a lock on it reads as stale, so there
  # pre-flight does move it: the run is at work again.
  state_lock "$sf"
  needs_met "$sf" "$phase" phase-start
  tmp="$(mktemp "$sf.XXXXXX")" || die "could not make a temporary file beside $sf — the state file is unchanged"
  if ! jq ${JQB:+"$JQB"} --arg p "$phase" --arg t "$(now)" \
     "$TIMING_DEFS"'(if $p == "preflight" and .current_phase != "DONE" then . else .current_phase = $p end)
      | .timestamps[$p] = ((.timestamps[$p] // {}) + {started: $t})
      | .timing = (clocks | .attempts |= shut("running"; "interrupted") | .waits |= shut("open"; "interrupted")
          | if $p == "DONE" then .ended = (.ended // $t)
            else .ended = null | .attempts += [{id: ((.attempts | length) + 1), phase: $p, started: $t, ended: null, outcome: "running"}] end)' \
     "$sf" > "$tmp"; then rm -f "$tmp"; die "the write to $sf failed — the state file is unchanged"; fi
  mv "$tmp" "$sf"
  state_unlock
  CARD_DUE=1
  # The run's last write: its numbers are in the run file from here on,
  # whether or not anyone runs metrics after it.
  if [ "$phase" = DONE ]; then
    ( metrics_write "$feature" "$sf" ) > /dev/null || warn "the run file could not be made now; progress.sh metrics makes it"
  fi
  if [ "$where" = true ] && [ "$WHERE_STOPS" != '?' ]; then
    # shellcheck disable=SC2086 # the stops are one word each
    where_line "$phase" $WHERE_STOPS
    printf '%s\n\n' "$WHERE"
  fi
  [ -z "$RULES_TEXT" ] || printf '%s\n\n' "$RULES_TEXT"
  rules_back "$phase"
}

cmd_phase_done() {
  feature="$1"; phase="${2:-}"
  [ -n "$phase" ] || die "phase-done needs a phase"
  phase_known "$phase" || die "unknown phase '$phase'"
  valid_state "$feature"
  state_lock "$sf"
  if [ "$phase" = I ]; then i_gate "$sf" "$feature"; fi
  tmp="$(mktemp "$sf.XXXXXX")" || die "could not make a temporary file beside $sf — the state file is unchanged"
  # shellcheck disable=SC2016 # a jq program: its $ names are jq's
  if ! jq ${JQB:+"$JQB"} --arg p "$phase" --arg t "$(now)" \
     "$TIMING_DEFS"'if ('"$RUN_END_JQ"') == "follow-up" then error("a follow-up is open") else . end
      | .completed_phases = (if (.completed_phases | index($p)) then .completed_phases else .completed_phases + [$p] end)
      | .timestamps[$p] = ((.timestamps[$p] // {}) + {done: $t})
      | if (.timing | clocks_ok) then
          .timing.attempts |= map(if .phase == $p and .outcome == "running" then .ended = $t | .outcome = "done" else . end)
          | .timing.waits |= map(if .phase == $p and .outcome == "open" then .outcome = "interrupted" else . end)
        else . end' \
     "$sf" > "$tmp"; then
    rm -f "$tmp"
    case "$(jqs "$RUN_END_JQ" "$sf" 2>/dev/null)" in follow-up) die "a follow-up of this run is open, so phase-done $phase is refused: the run's own times stay as they were" ;; esac
    die "the write to $sf failed — the state file is unchanged"
  fi
  mv "$tmp" "$sf"
  state_unlock
  CARD_DUE=1
  case "$phase" in G|K|L)
    # shellcheck disable=SC2016 # a jq program: its $ names are jq's
    if jq -e --arg p "$phase" "$TIMING_DEFS"' unasked($p)' "$sf" > /dev/null 2>&1; then
      warn "gates.$phase holds the owner's answer, but no question was recorded there, so its wait reads as work: run question $feature shown <kind> before a question, and question $feature answered after it"
    fi ;;
  esac
}

# --from <phase> is offered by the resume prompt and validated against
# which artefacts exist, not against hope: re-entering a phase without the
# artefact it consumes re-runs work that has nothing to work on.
cmd_from_validate() {
  feature="$1"; phase="${2:-}"
  [ -n "$phase" ] || die "from-validate needs a phase"
  phase_known "$phase" || die "unknown phase '$phase'"
  sf="$(cmd_validate "$feature")"
  need=""
  case "$phase" in
    D)         need="spec" ;;
    E)         need="plan" ;;
    F|F.5|G|H) need="tasks" ;;
  esac
  if [ -n "$need" ]; then
    a="$(jq -r --arg k "$need" '.artifacts[$k] // empty' "$sf")"
    { [ -n "$a" ] && [ -e "$a" ]; } \
      || die "--from $phase needs the '$need' artefact, and the state file records none that exists"
    needs_met "$sf" "$phase" --from
    return 0
  fi
  cur="$(jqs '.current_phase' "$sf")"
  # Up to 1.13.3 a resume that ended in pre-flight left current_phase there, and
  # the place was lost: the phase that had started is let in again.
  # shellcheck disable=SC2016 # a jq program: its $ names are jq's
  [ "$phase" = "$cur" ] || jq -e --arg p "$phase" '(.completed_phases | index($p)) != null
      or (.current_phase == "preflight" and (try .timestamps[$p].started catch null) != null)' "$sf" >/dev/null 2>&1 \
    || die "--from $phase: not the current phase, not completed, and no artefact rule admits it"
  needs_met "$sf" "$phase" --from
}

# A full id only: 40 lowercase hex characters. One commit spelled two ways,
# short and full, would be recorded twice and read twice. The digits are
# spelled out rather than written as a range, because a range in a bracket
# pattern follows the locale on an older bash.
sha_ok() {
  [ "${#1}" -eq 40 ] || return 1
  case "$1" in *[!0123456789abcdef]*) return 1 ;; esac
}

# The entry commit-add writes, defined ONCE and used by both of its jq
# programs. The duplicate check compares against exactly what the write would
# append, so the two can never disagree about what "the same entry" means —
# and that agreement is what makes a re-run after a crash safe. The files are
# read from a NUL-separated file ($f), never from jq's arguments: a native
# Windows jq cannot start with more than 32,767 characters of command line,
# about 650 paths, so a big commit landed and could never be recorded
# (measured). NUL, not a line feed: a path from a commit on the branch is
# not checked for one. The one NUL that ends the list is dropped; any other
# empty item is an empty path, which the duplicate check refuses.
# shellcheck disable=SC2016 # a jq program: $sha, $k, $p, $t and $f are jq's
ENTRY_JQ='def files: $f | split("\u0000")
  | if length > 0 and .[length-1] == "" then .[0:length-1] else . end;
def entry: {sha: $sha, kind: $k, piece: $p,
  tasks: ($t | if . == "" then [] else split(",") end),
  files: files};'

# commit-add records one commit the run made: what it holds, which piece and
# tasks it covers, and which files it changed. The orchestrator calls it after
# every commit; piece-next reads what it wrote to know which pieces are done.
# The files come as arguments, or with --files-from as a NUL-separated file —
# the form every commit command here uses, so no list is too long.
#
# Cheap checks come first, so a bad call never spawns jq. Nothing is printed
# on stdout, in success or refusal: the orchestrator reads stdout, and a stray
# line there would be taken for an answer.
cmd_commit_add() {
  local ff='' id rest
  feature="${1:-}"; shift || true
  if [ "${1:-}" = --files-from ]; then
    [ $# -ge 2 ] || die "commit-add --files-from needs a file"
    ff="$2"; shift 2
  fi
  [ $# -ge 4 ] || die "commit-add needs <feature> [--files-from <file>] <kind> <sha> <piece> <tasks> [<file>...]"
  kind="$1"; sha="$2"; piece="$3"; tasks="$4"; shift 4
  kind_known "$kind" || die "unknown kind '$kind' (legal:${KINDS% })"
  [ -n "$sha" ] || die "the entry needs a commit id"
  sha_ok "$sha" \
    || die "'$sha' is not a full commit id: 40 lowercase hex characters, as git rev-parse prints them"
  if [ "$kind" = piece ]; then
    [ -n "$piece" ] || die "a piece entry needs a piece name"
    [ -n "$tasks" ] || die "a piece entry needs its task ids"
  fi
  # A name holding one of these can never equal a heading piece-next prints,
  # so the piece would be offered for ever.
  case "$piece" in *$'\r'*|*$'\n'*|*$'\x1f'*)
    die "the piece name holds a control character (CR, LF or U+001F)" ;;
  esac
  # A piece entry with no files is piece-commit's empty commit for a piece
  # whose tasks were committed already and that changed nothing. It is taken
  # only when git reads the commit as changing no file, and the commit carries
  # `Piece: <piece>` with every task of it [X] in its own tasks file
  # (empty_piece_ok), so a broken caller's empty list for a commit that has
  # files, or for another piece, is still refused.
  local empty_ok=0 esf
  if [ "$kind" = piece ] && { { [ -n "$ff" ] && [ -f "$ff" ] && [ ! -s "$ff" ]; } || { [ -z "$ff" ] && [ $# -eq 0 ]; }; }; then
    if git cat-file -e "$sha^{commit}" 2>/dev/null \
      && [ -z "$(git diff-tree --no-commit-id --name-only -r --ignore-submodules=none --diff-merges=first-parent --root "$sha" 2>/dev/null)" ] \
      && esf="$(cmd_validate "$feature" 2>/dev/null)" && empty_piece_ok "$esf" "$sha" "$piece"; then
      empty_ok=1
    fi
  fi
  if [ -n "$ff" ]; then
    [ $# -eq 0 ] || die "commit-add --files-from takes no paths after <tasks>: the list is the file's"
    [ -f "$ff" ] || die "commit-add --files-from: no file at $ff"
  else
    [ $# -gt 0 ] || [ "$kind" = tests ] || [ "$empty_ok" -eq 1 ] \
      || die "a $kind entry needs the files it changed; only a tests entry, or a piece entry for a commit that changes no file and carries that piece's Piece: line, every task [X] in its own tasks file, may have none"
  fi
  # An empty item is what an unset variable expands to, so it is the shape a
  # broken caller produces; a list that is merely non-empty would hide it.
  case ",$tasks," in *,,*) [ -z "$tasks" ] || die "the task list holds an empty task id: '$tasks'" ;; esac
  # A task id is T and digits, as piece-next reads it from the tasks file: the
  # review guide prints the ids in a table cell, so an id is never markup. The
  # digits are spelled out, as sha_ok's are, for the same locale reason.
  rest="$tasks,"
  while [ -n "$tasks" ] && [ -n "$rest" ]; do
    id="${rest%%,*}"; rest="${rest#*,}"
    case "$id" in T|[!T]*|T*[!0123456789]*)
      die "the task list holds task id '$id', which is not T and digits (T001)" ;;
    esac
  done
  for f in "$@"; do [ -n "$f" ] || die "the file list holds an empty path"; done
  sf="$(cmd_validate "$feature")"
  if [ -z "$ff" ]; then
    ff="${sf%/*}/commit-add-files.nul"
    nul_file "$ff" "$@"
  fi
  jqargs=(--arg sha "$sha" --arg k "$kind" --arg p "$piece" --arg t "$tasks" --rawfile f "$ff" --arg e "$empty_ok")

  # One word back: new, same, conflict or legacy — or a refusal of the file
  # list itself, which only a --files-from list can reach here.
  # Old-style entries are bare strings written before this command existed —
  # an id, or an id and the commit subject — so only their first word is
  # compared, and only when it is long enough to be an id git prints. This
  # branch can go once no state file anywhere still holds a bare string.
  # shellcheck disable=SC2016 # a jq program: $sha, $mine and $w are jq's
  # A commits value that is not a list is refused, never read as empty: `[]?`
  # would otherwise swallow the type error and answer "new".
  verdict="$(jq -r "${jqargs[@]}" "$ENTRY_JQ"'
    if (files | any(. == "")) then "emptypath"
    elif (files | length) == 0 and $k != "tests" and $e != "1" then "nofiles"
    elif ((.commits // []) | type) != "array" then "notlist"
    else
    [.commits[]? | objects | select(.sha == $sha)] as $mine
    | if ($mine | length) > 0 then
        (if any($mine[]; {kind, piece, tasks, files} == (entry | {kind, piece, tasks, files}))
         then "same" else "conflict" end)
      elif any(.commits[]? | strings;
               (split(" ")[0] // "") as $w
               | ($w | test("^[0-9a-f]{7,40}$")) and ($sha | startswith($w)))
      then "legacy"
      else "new" end
    end' "$sf")"
  case "$verdict" in
    new) ;;
    emptypath) die "the file list holds an empty path" ;;
    nofiles) die "a $kind entry needs the files it changed; only a tests entry, or a piece entry for a commit that changes no file and carries that piece's Piece: line, every task [X] in its own tasks file, may have none" ;;
    notlist) die "$sf: commits must be a list — not recording into it" ;;
    # A re-run after a crash repeats the call exactly; the work is done.
    same) return 0 ;;
    conflict) die "commit $sha is already recorded with different details in $sf — not recording it twice" ;;
    legacy) die "commit $sha is already recorded by an old-style entry in $sf" ;;
    *) die "commit-add: the duplicate check answered '$verdict', which is none of new, same, conflict, legacy, notlist, emptypath or nofiles — nothing written" ;;
  esac

  state_lock "$sf"
  tmp="$(mktemp "$sf.XXXXXX")" || die "could not make a temporary file beside $sf — nothing recorded"
  if ! jq ${JQB:+"$JQB"} "${jqargs[@]}" "$ENTRY_JQ"' .commits += [entry]' "$sf" > "$tmp"; then rm -f "$tmp"; die "the write to $sf failed — nothing recorded"; fi
  mv "$tmp" "$sf" || { rm -f "$tmp"; die "could not replace $sf — nothing recorded"; }
  card_publish "$feature"
}

# piece-next names the next piece to build: the first `## Phase <N>:` section
# of the run's tasks file that has a task line and is not yet recorded by a
# piece or converge entry. It prints two lines — the heading after "## ", then
# the task ids — or nothing when every piece is recorded. "Nothing left" and
# "nothing to read" never look the same: the second is a refusal, by name.
#
# The whole walk is ONE jq program over one line of output. On Windows jq
# ends every line with CRLF, and command substitution removes only the last
# line ending — the CR on every earlier line survives (measured). So jq's
# multi-line output is never printed here: jq returns one line, split on the
# U+001F unit separator, and bash prints the two fields itself. A heading
# printed with a stray CR would be recorded with it, never match again, and be
# offered for ever. For the same reason a heading that still holds a CR after
# its line ending is removed, or holds U+001F, is refused rather than printed
# — and so is one holding a NUL, which command substitution drops silently,
# so the name printed would never equal the heading in the file (measured).
# PIECES_JQ — piece_done, the pieces that are committed, and piece_slots, the
# pieces of the tasks file with the tasks of each, in order.
#
# Every "## " heading opens a slot in the array: a piece for a Phase
# heading, null for any other, so a task line under a non-piece heading has
# nowhere to go. A "### " line does not start with "## " and opens nothing.
# A line that is not a task captures nothing, and appending nothing is a
# no-op. The last slot is written as .[length-1], not .[-1]: assigning
# through a negative index is not dependable across the jq versions CI runs.
# shellcheck disable=SC2016 # a jq program: its $ names are jq's
PIECES_JQ='
  def piece_done: [.commits[]? | objects | select(.kind == "piece" or .kind == "converge") | .piece];
  def piece_slots($t): (reduce ($t | split("\n")[] | rtrimstr("\r")) as $l ([];
        if ($l | startswith("## ")) then
          . + [if ($l | test("^## Phase [0-9]+[a-z]*:"))
               then {h: ($l | ltrimstr("## ")), ids: []}
               elif ($l | test("^## Phase [0-9]+\\.[0-9]"))
               then {h: $l, ids: [], sub: true} else null end]
        elif length > 0 and .[length-1] != null then
          (if .[length-1].sub == true then "^- \\[ \\] (?<id>T[0-9]+)"
           else "^- \\[[ xX]\\] (?<id>T[0-9]+)" end) as $re
          | .[length-1].ids += [$l | capture($re).id]
        else . end))
    | [.[] | select(. != null and (.ids | length > 0))];'

cmd_piece_next() {
  feature="$1"
  valid_state "$feature"
  tf="$(jq -r '.artifacts.tasks // empty' "$sf")"
  [ -n "$tf" ] || die "$sf records no tasks file (artifacts.tasks) — the tasks phase has not run"
  [ -f "$tf" ] || die "tasks file not found: $tf (recorded in $sf)"
  # A commits value that is not a list is refused, never read as "nothing
  # recorded": that reading would offer every piece again.
  # A numbered sub-phase, `## Phase 3.1:`, is no piece, and its tasks were
  # skipped with no word, so the run ended with them unbuilt. Its slot is
  # kept, marked sub, and collects only its unticked tasks: one that holds
  # one is refused by name, first. One whose every task is ticked, done by
  # hand, has nothing left unbuilt and passes, as before.
  # shellcheck disable=SC2016 # a jq program: its $ names are jq's
  r="$(jq -r --rawfile t "$tf" "$PIECES_JQ"'
    if ((.commits // []) | type) != "array" then "notlist" else
    piece_done as $done
    | piece_slots($t) as $all
    | [$all[] | select(.sub != true)] as $pieces
    | ([$all[] | select(.sub == true)] | first) as $sub
    | if $sub != null then "decimal\u001f" + $sub.h
      elif ($pieces | length) == 0 then "none"
      else
        ([$pieces[] | select(.h as $h | any($done[]; . == $h) | not)] | first) as $next
        | if $next == null then "done"
          elif ($next.h | explode | any(. == 0 or . == 13 or . == 31)) then "bad"
          else "next\u001f" + $next.h + "\u001f" + ($next.ids | join(",")) end
      end
    end' "$sf")"
  case "${r%%$'\x1f'*}" in
    done) return 0 ;;
    notlist) die "$sf: commits must be a list — cannot tell which pieces are recorded" ;;
    none) die "no piece in $tf: no '## Phase <N>:' heading with a task line under it" ;;
    decimal)
      local sub_s
      shown sub_s "${r#*$'\x1f'}"
      die "the heading '$sub_s' in $tf holds unticked tasks, but a piece heading must be '## Phase <whole number>:', as '## Phase 3:' (a letter may follow, as '## Phase 3a:'), so its unticked tasks would never be built; rename it, then run this again" ;;
    bad)  die "the next piece's heading holds a control character (a CR, NUL or U+001F) that its output cannot carry, in $tf" ;;
    next)
      rest="${r#*$'\x1f'}"
      printf '%s\n%s\n' "${rest%%$'\x1f'*}" "${rest#*$'\x1f'}" ;;
    *) die "piece-next: the walk answered '$r', which is none of next, done, none, decimal, bad or notlist" ;;
  esac
}

# RUN_END_JQ — how a run stands, in one word: "abandoned" when `abandon`
# marked it (any abandoned value but null or false), "live" while its phase is
# not DONE, "follow-up" when it is and a follow-up of it is open, which holds
# the repository as a live run does, else "done". Read by lock-take's staleness check and by abandon;
# preflight.sh judges runsLive by the same rule, in its own copy, since it
# cannot source this file.
RUN_END_JQ='if (.abandoned // false) != false then "abandoned" elif .current_phase != "DONE" then "live" elif ((try .followUps[-1] catch null) | type == "object" and .ended == null) then "follow-up" else "done" end'

# not_abandoned <feature> — abandon is terminal: a run it ended is never
# worked on again. Without this, a resumed abandoned run took the lock and
# started phases while pre-flight reported no live run and another run's
# lock-take read its lock as stale, so two runs held the repository at once;
# and a session still running wrote on after its run was abandoned. The
# dispatch runs it before every command but the ones in ABANDONED_OK, so a
# command added later is refused on an abandoned run unless it is listed
# there. A state file it cannot read is left to the command's own validate,
# which names the fault.
ABANDONED_OK=" read validate get board where summary follow-up-show metrics abandon lock-release piece-next show-message guide commit-list pending pending-check suite-key suite-record suite-lookup suite-base suite-base-run "
not_abandoned() {
  local sf="$STATE_ROOT/runs/$1/progress.json" c
  for c in $ABANDONED_OK; do [ "$c" = "$cmd" ] && return 0; done
  [ -f "$sf" ] || return 0
  jq_first "$RUN_END_JQ" "$sf" || FIRST="$(jqs "$RUN_END_JQ" "$sf" 2>/dev/null || true)"
  [ "$FIRST" != abandoned ] \
    || die "run '$1' was abandoned: an abandoned run is ended, and $cmd is refused on it — start a new run under another name"
}

# The repository lock is a file naming its holder, and every look at it and
# every change to it — lock-take's staleness check, its removal of a stale
# lock and its claim, lock-release's check and removal — happens while this
# process holds <lock>.lock, the same lock every state write takes.
# Without it two takers could both find one stale lock: the first removed it
# and claimed the repository, then the second's removal deleted the FIRST
# one's new lock, and both believed they held it. A guard left by a taker
# that died is broken after a minute, as state_lock breaks any; a stale
# repository lock is still taken over below, by the same rules as before.
#
# lock_holder <lock file> prints the holder the lock names, or nothing when
# it names none or cannot be read. lock_holder_run <holder> prints how the
# holder's run stands: "missing" when no holder is named or it has no state
# file, else RUN_END_JQ's answer — live, follow-up, done or abandoned — or "unreadable"
# when its state file cannot be read. A lock is stale when that answer is
# missing, done or abandoned. lock-take and board read both, so the board
# calls a lock stale exactly when the next lock-take would take it over.
lock_holder() { jq -r '.feature // empty' "$1" 2>/dev/null || true; }
# lock_session <lock file> — the session the lock names, or nothing when its
# id is not a plain name. jq judges it, not bash: a command substitution
# drops a carriage return and a last line feed, and a name read after that is
# not the one in the file.
# shellcheck disable=SC2016 # a jq program: \\A and \\z are its regex's
LOCK_SESSION_JQ='((.session | strings | select(test("\\A[A-Za-z0-9._:-]{1,128}\\z"))) // "")'
lock_session() { jqs -s "if length == 1 then .[0] | $LOCK_SESSION_JQ else \"\" end" "$1" 2>/dev/null || true; }
lock_holder_run() {
  local hs
  [ -n "$1" ] || { printf 'missing'; return 0; }
  hs="$(state_file "$1")"
  [ -f "$hs" ] || { printf 'missing'; return 0; }
  jqs "$RUN_END_JQ" "$hs" 2>/dev/null || printf 'unreadable'
}

# lock_ours <feature> <command> [<option>] — whether this session may run the
# command on the run. lock-take refused a second session, but no command after
# it looked at the lock, so a session that went on past the refusal wrote the
# state file of a run another session was working on (measured, run 058). A
# session is the id in CLAUDE_CODE_SESSION_ID; a subagent's shell holds its
# parent's (measured).
#   In a session, a command that writes needs the lock, taken by this session
#   for this run. No lock is a refusal too: the way in is lock-take, which
#   judges a stale one.
#   With no session id — a person at a terminal, a script — nothing tells whose
#   lock it is, so only another run's live lock refuses.
# LOCK_FREE: commands that write nothing, or nothing of the working session's:
# init makes a run no one can hold yet, suite-record writes a result kept for
# every run, metrics writes the same file whoever runs it, and suite-base-run
# is suite-base's own background process, and follow-up-start takes the lock
# itself, before it writes. LOCK_OTHERS: commands that may run
# on a free lock, and never on a run another session holds: guide and
# commit-list write files in the run folder that a commit is made from,
# suite-base starts or waits for a suite run and writes no state file,
# follow-up-finish ends one that a session left behind, and abandon and
# lock-release end that session's work. Those two take
# --other-session, for when it is gone. A command on neither list is guarded,
# so one added later is too.
LOCK_FREE=" init lock-take read validate get board where notice summary follow-ups follow-up-start follow-up-show from-validate piece-next pending pending-check suite-key suite-record suite-lookup suite-base-run tap-check report-check rules metrics show-message "
LOCK_OTHERS=" lock-release abandon guide commit-list suite-base follow-up-finish "
# last_word <feature> <command> [<phase>] — is this phase-done DONE on a
# finished run? That run has let go of the lock, so the lock may be free, or
# another run's by now, and the write stays in the finished run's own file.
last_word() {
  [ "$2:${3:-}" = phase-done:DONE ] || return 1
  [ "$(jqs "$RUN_END_JQ" "$(state_file "$1")" 2>/dev/null || true)" = "done" ]
}
# LOCK_OURS_JQ — over the documents of the lock file: is it one lock, of the run
# $f, and of the session $me where there is one?
# shellcheck disable=SC2016 # a jq program: its $ names are jq's
LOCK_OURS_JQ='(length == 1 and (.[0] | type == "object" and .feature == $f and ($me == "" or .session == $me)))'

# look_once <feature> <command> — nearly every command asks whose lock it is and
# then, as its first act, whether the state file is valid. One jq answers both,
# and each "yes" is remembered for the one who asks next: LOCK_YES for
# lock_ours, STATE_YES for valid_state. Only a yes: for any other answer, and
# where jq fails, both ask for themselves as before, so each refusal has its old
# words and its old place. A yes is used once, so a later look is a new one.
# LOOK_ONCE: the commands that validate before they start any other program. One
# that reads a value, a reason, a commit or git first is not on the list: its
# state file could change in that time.
LOOK_ONCE=" phase-start phase-done i-measure question snapshot spec-commit piece-commit late-commit remainder-commit show-message record-branch drop-stale guide commit-list review-mode ask-later answer pending pending-check metrics get board where piece-next "
LOCK_YES='' STATE_YES=''
# The words are this program's own, so no text of either file can be one.
# shellcheck disable=SC2016 # a jq program: its $ names are jq's
LOOK_JQ='(if $lock == null then "free" elif ($lock | '"$LOCK_OURS_JQ"') then "ours" else "ask" end)
  + (('"$VALIDATE_JQ"') as $v
     | if any($phases | split(" ")[] | select(. != ""); "phase\u001f" + . == $v) then " valid" else " ask" end)'
look_once() {
  local sf="$STATE_ROOT/runs/$1/progress.json"
  local -a lock=(--argjson lock null)
  word_in "$2" "$LOOK_ONCE" || return 0
  [ -f "$sf" ] || return 0
  if ! word_in "$2" "$LOCK_FREE"; then
    # Only a file is read: a pipe would hold this command for ever.
    [ -f "$STATE_ROOT/lock" ] || return 0
    lock=(--slurpfile lock "$STATE_ROOT/lock")
  fi
  # shellcheck disable=SC2086 # REQUIRED_KEYS is split into words on purpose
  jq_first -s "${lock[@]}" --arg f "$1" --arg me "${CLAUDE_CODE_SESSION_ID:-}" --arg phases "$PHASES" \
    "$LOOK_JQ" "$sf" --args $REQUIRED_KEYS || return 0
  case "$FIRST" in 'ours valid'|'ours ask') LOCK_YES=1 ;; esac
  case "$FIRST" in 'ours valid'|'free valid') STATE_YES="$1" ;; esac
}
# valid_state <feature> — sf="$(cmd_validate <feature>)", and no program where
# look_once has just had the answer.
valid_state() {
  local yes="$STATE_YES"
  STATE_YES=''
  if [ -n "$yes" ] && [ "$yes" = "$1" ]; then sf="$STATE_ROOT/runs/$1/progress.json"; return 0; fi
  sf="$(cmd_validate "$1")"
}

lock_ours() {
  local me="${CLAUDE_CODE_SESSION_ID:-}" lf f whose holder holder_s sess_s taken_s way
  ! word_in "$2" "$LOCK_FREE" || return 0
  if [ -n "$LOCK_YES" ]; then LOCK_YES=''; return 0; fi
  lf="$STATE_ROOT/lock"
  if [ ! -e "$lf" ]; then
    { [ -n "$me" ] && ! word_in "$2" "$LOCK_OTHERS"; } || return 0
    ! last_word "$@" || return 0
    die "$2 writes to run '$1', and this session does not hold the repository lock, so nothing was written. Take it first: progress.sh lock-take $1 $me"
  fi
  # Only a file is read: a pipe would hold this command for ever.
  if [ ! -f "$lf" ]; then
    [ -n "$me" ] || return 0
    die "$lf is not a file, so it holds no lock, and $2 is refused: look at it, and remove it yourself"
  fi
  # Nearly every call: this run's lock, and this session's where it has an id.
  # One program answers that. What follows is for a refusal and the odd shapes.
  # shellcheck disable=SC2016 # a jq program: its $ names are jq's
  if jq -e -s --arg f "$1" --arg me "$me" "$LOCK_OURS_JQ" "$lf" > /dev/null 2>&1; then return 0; fi
  holder="$(lock_holder "$lf")"; shown holder_s "$holder"
  # Two spellings can name one state file, as where letter case is ignored.
  f="$1"
  if [ -n "$holder" ] && [ "$(state_file "$holder")" -ef "$(state_file "$1")" ]; then f="$holder"; fi
  # shellcheck disable=SC2016 # a jq program: its $ names are jq's
  whose="$(jqs --arg f "$f" --arg me "$me" 'if type != "object" or .feature != $f then "other-run"
    elif $me != "" and .session == $me then "ours" else "other-session" end' "$lf" 2>/dev/null)" || whose=other-run
  case "$whose" in
    ours) return 0 ;;
    other-session)
      [ -n "$me" ] || return 0
      if word_in "$2" "$LOCK_OTHERS" && [ "${3:-}" = --other-session ]; then return 0; fi
      shown sess_s "$(jqs '.session // "unknown"' "$lf" 2>/dev/null || true)"
      shown taken_s "$(jqs '.taken_at // "unknown"' "$lf" 2>/dev/null || true)"
      way="progress.sh lock-release $1 --other-session, and then lock-take"
      [ "$2" != abandon ] || way="progress.sh abandon $1 --other-session"
      die "run '$1' is held by another session ($sess_s, since $taken_s), so $2 is refused and nothing was written. If that session still works, leave the run to it. Once it is gone: $way" ;;
    *)
      # abandon and lock-release judge another run's lock themselves, and
      # guide and commit-list write in their own run's folder.
      ! word_in "$2" "$LOCK_OTHERS" || return 0
      ! last_word "$@" || return 0
      if [ -z "$me" ]; then
        case "$(lock_holder_run "$holder")" in missing|done|abandoned) return 0 ;; esac
      fi
      [ -n "$holder" ] || die "the repository lock names no run, so $2 on run '$1' is refused and nothing was written. Take the lock first: progress.sh lock-take $1 $me"
      die "the repository lock is held by run '$holder_s', so $2 on run '$1' is refused and nothing was written. One run works on a repository at a time; lock-take says whether the lock can be taken over" ;;
  esac
}

# A third argument is a function of this script's own, never of a caller's: it
# is run inside the guard, once this session is sure to get the lock and before
# the lock is written, so what it records and the lock are one step to others.
cmd_lock_take() {
  local holder_s sess_s taken_s then="${3:-}"
  feature="$1"; session="${2:-}"
  [ -n "$session" ] || die "lock-take needs a session id"
  # A lock under any other id would refuse this session's own next command.
  [ "${CLAUDE_CODE_SESSION_ID:-$session}" = "$session" ] \
    || die "the id given is not this session's id, which is $CLAUDE_CODE_SESSION_ID: no lock is taken"
  lf="$(lock_file)"; mkdir -p "$STATE_ROOT"
  state_lock "$lf"
  if [ -f "$lf" ]; then
    holder="$(lock_holder "$lf")"; shown holder_s "${holder:-unknown}"
    # The run and session that hold the lock already have it: a resume takes
    # it at pre-flight and again in phase B, and must not stop on its own
    # lock. Nothing is printed and the lock is left as it is.
    if [ "$holder" = "$feature" ] && [ "$(jqs '.session // empty' "$lf" 2>/dev/null || true)" = "$session" ]; then
      [ -z "$then" ] || "$then"
      state_unlock
      return 0
    fi
    stale=false
    case "$(lock_holder_run "$holder")" in missing|done|abandoned) stale=true ;; esac
    if [ "$stale" = true ]; then
      # A crashed session must never lock the repository permanently — that
      # failure mode turns a safety feature into an outage.
      warn "taking over a stale lock (holder '$holder_s' has no live run)"
      rm -f "$lf"
    else
      warn "the repository is locked by a live run:"
      shown sess_s "$(jqs '.session // "unknown"' "$lf" 2>/dev/null || true)"
      shown taken_s "$(jqs '.taken_at // "unknown"' "$lf" 2>/dev/null || true)"
      warn "  feature: $holder_s"
      warn "  session: $sess_s"
      warn "  taken:   $taken_s"
      # These lines are copied into a shell, and anyone can write a lock: only
      # a run's name, which holds nothing a shell reads, goes into a command.
      if feature_ok "$holder"; then
        warn "if that session is truly gone, end its hold: progress.sh lock-release $holder --other-session"
        warn "or remove the lock yourself: rm '$lf'"
      else
        warn "the lock names no valid run: look at it, and if no session holds it, remove it yourself: rm '$lf'"
      fi
      exit 1
    fi
  fi
  [ -z "$then" ] || "$then"
  # noclobber still guards the claim itself: anything at the path by now —
  # a directory, or a lock written by an older copy of this script, which
  # takes no guard — makes the claim fail rather than overwrite it.
  ( set -C; jq ${JQB:+"$JQB"} -n --arg f "$feature" --arg s "$session" --arg t "$(now)" \
      '{feature: $f, session: $s, taken_at: $t}' > "$lf" ) 2>/dev/null \
    || die "lost the lock race; run lock-take again"
  state_unlock
  CARD_DUE=1
}

cmd_lock_release() {
  feature="$1"
  case "$#:${2:-}" in 1:|2:--other-session) ;; *) die "usage: lock-release <feature> [--other-session]" ;; esac
  lf="$(lock_file)"
  [ -f "$lf" ] || return 0   # a clean stop releases; releasing twice is a no-op
  state_lock "$lf"
  [ -f "$lf" ] || { state_unlock; return 0; }
  # Asked again, now that no one else can change the lock.
  lock_ours "$feature" lock-release "${2:-}"
  holder="$(jq -r '.feature // empty' "$lf" 2>/dev/null || true)"
  [ "$holder" = "$feature" ] || die "lock is held by '$holder', not '$feature' — not releasing it"
  CARD_SESSION="$(lock_session "$lf")"
  rm -f "$lf"
  state_unlock
  CARD_DUE=1
}

# abandon <feature> — ends a run for good without finishing it. It records
# `abandoned: {at, phase}` in the state file, the phase being where the run
# stopped, and current_phase is left as it was: the state file is kept as
# the run's record, and is still valid for every release that reads it,
# since no required key changes. Pre-flight no longer counts the run as
# live, and a lock it holds is stale to lock-take. Then the repository lock
# is released if this run holds it, and left alone if another run does. A
# DONE run is refused: it has nothing to abandon. A run already abandoned
# keeps its first record, and its lock is still released, so a re-run after
# a crash between the two steps finishes the job. Prints nothing.
cmd_abandon() {
  local st holder
  feature="$1"
  case "$#:${2:-}" in 1:|2:--other-session) ;; *) die "usage: abandon <feature> [--other-session]" ;; esac
  sf="$(cmd_validate "$feature")"
  state_lock "$sf"
  # Asked again: a session may have taken the run while this one waited.
  lock_ours "$feature" abandon "${2:-}"
  st="$(jqs "$RUN_END_JQ" "$sf")" || die "$sf could not be read"
  # shellcheck disable=SC2016 # a jq program: $at is jq's
  case "$st" in
    live)      state_write "$sf" '.abandoned = {at: $at, phase: .current_phase}' --arg at "$(now)" ;;
    abandoned) warn "$feature is already abandoned: its first record stands" ;;
    done)      die "$feature is DONE: a finished run is not abandoned" ;;
    follow-up) die "a follow-up of this run is open: follow-up-finish $feature --keep ends it, and its commits stay" ;;
    *)         die "$sf: could not tell how the run stands ('$st') — nothing written" ;;
  esac
  state_unlock
  lf="$(lock_file)"
  [ -f "$lf" ] || return 0
  state_lock "$lf"
  holder="$(jq -r '.feature // empty' "$lf" 2>/dev/null || true)"
  if [ -f "$lf" ] && [ "$holder" = "$feature" ]; then
    CARD_SESSION="$(lock_session "$lf")"
    rm -f "$lf"
    warn "released the repository lock, which $feature held"
    CARD_DUE=1
  fi
  state_unlock
}

# get <feature> <key|filter> — one value from the state file, read-only, for
# the orchestrator: a bare key name (letters, digits, underscore) prints that
# top-level key, anything else is a jq filter. Strings print raw, everything
# else as JSON, and always through $JQB, so a native Windows jq ends no line
# with a CR — a value read line by line compares as written.
cmd_get() {
  local q="${2:-}"
  feature="$1"
  { [ $# -eq 2 ] && [ -n "$q" ]; } || die "usage: get <feature> <key-or-jq-filter>"
  # A filter is never an option: one starting with a dash would reach jq as one.
  case "$q" in -*) die "get: '$q' starts with a dash, which jq would read as an option" ;; esac
  valid_state "$feature"
  case "$q" in
    [A-Za-z_]*) case "$q" in *[!A-Za-z0-9_]*) ;; *) jq ${JQB:+"$JQB"} -r --arg k "$q" '.[$k]' "$sf"; return ;; esac ;;
  esac
  jq ${JQB:+"$JQB"} -r "$q" "$sf"
}

# GATE_JQ — run_gate: the question the run's current phase is open at, by
# the state file, or null. One rule, read by board and by the card, so what
# a run waits on is judged in one place: "clarify" at C and "release" at O
# while the phase has no entry under gates; "implementer", then "review", at
# G; "commit" at K; "push" at L. It says that no answer is recorded, never
# that a question is on the screen: K first builds its list, and --auto
# answers K and L by itself. A phase already completed asks nothing, and
# neither does an abandoned run. O asks only where a release command is set:
# without one it records that and moves on. An empty entry at L is what is
# left when a joint answer is set aside: L asks again then, completed before
# or not. Any other entry at L
# with no answer may record what drop-stale removed, so it names nothing. A plain string is an older
# pipeline's answer. Any other shape is null, never an error: board answers
# for every state file validate passes, and validate does not look inside
# gates or config.
# shellcheck disable=SC2016 # a jq program: its $ names are jq's
GATE_JQ="$TIMING_DEFS"'
  # waiting: the question that was put to the owner and has no answer yet, or
  # null. gate is what a phase lacks; this is what is on the screen.
  def waiting: [clocks | .waits[] | select(.outcome == "open")] | last
    | if . == null then null else {kind, since: .shown} end;
  def run_gate:
    .current_phase as $p
    | (.gates | if type == "object" then . else null end) as $g
    | (.config | if type == "object" then .releaseCommand else null end) as $release
    | if $g == null or (.abandoned // false) != false
         or (any(.completed_phases[]; . == $p) and ($p != "L" or $g.L != {})) then null
      else $g[$p] as $e | ($e | type) as $t
      | if $p == "C" then (if $t == "null" then "clarify" else null end)
        elif $p == "G" then
          (if $t == "object" then [$e.answer, $e.reviewMode] elif $t == "string" then [$e, null]
           elif $t == "null" then [null, null] else [false, null] end) as $a
          | if $a[0] == null then "implementer"
            elif $a[0] == "claude" and $a[1] == null then "review" else null end
        elif $p == "K" then
          (if $t == "null" or ($t == "object" and $e.answer == null) then "commit" else null end)
        elif $p == "L" then (if $t == "null" or $e == {} then "push" else null end)
        elif $p == "O" then
          (if $t == "null" and ($release | type) == "string" and ($release | test("[^[:space:]]")) then "release" else null end)
        else null end
      end;'

# board <feature> — read-only, for pipeline:status, which used to keep its
# own copy of the phase list: nothing tied that copy to PHASES, and it never
# looked at the repository lock. It prints one JSON object: `board`, every
# phase of PHASES in order but DONE (the terminal marker, not a phase a run
# works in), each `done`, `current` or `pending` — `current` is the phase
# current_phase names, the one a resume re-enters, even when it is also
# completed; `gate`, the question that phase is open at, or null (see
# GATE_JQ); and `lock`, null when no lock exists, else the holder's
# `feature`, `session` and `taken_at` as the lock file records them,
# `readable` (false when the lock is not one JSON object, and then those
# three are null), `holder_run` and `stale` as lock-take judges them (see
# lock_holder_run; stale is true exactly when the next lock-take takes the
# lock over), `this_run`, and `this_session`: whether the session that took the
# lock is the one asking, null when no session id is set. It never takes a lock, so a lock read
# while it is written may read as unreadable: a second look settles it.
cmd_board() {
  local lf lk=null holder run stale
  feature="$1"
  [ $# -eq 1 ] || die "usage: board <feature>"
  valid_state "$feature"
  lf="$(lock_file)"
  if [ -e "$lf" ]; then
    holder="$(lock_holder "$lf")"
    run="$(lock_holder_run "$holder")"
    # One verdict, lock-take's, for both forms below. lock-take judges only a
    # regular file: anything else at the path (a directory) makes its claim
    # fail, "lost the lock race", so it is never taken over — not stale.
    case "$run" in missing|done|abandoned) stale=true ;; *) stale=false ;; esac
    [ -f "$lf" ] || stale=false
    # shellcheck disable=SC2016 # a jq program: $h, $r, $s, $me and $id are jq's
    lk="$(jqs -c -R -s --arg h "$holder" --arg r "$run" --argjson s "$stale" --arg me "$feature" --arg id "${CLAUDE_CODE_SESSION_ID:-}" '
      (try fromjson catch null) as $l
      | (if ($l | type) == "object"
         then {feature: ($l.feature // null), session: ($l.session // null),
               taken_at: ($l.taken_at // null), readable: true}
         else {feature: null, session: null, taken_at: null, readable: false} end)
      + {holder_run: $r, stale: $s, this_run: ($h == $me),
         this_session: (if $id == "" then null else (try $l.session catch null) == $id end)}' "$lf" 2>/dev/null)" \
      || lk="$(printf '{"feature":null,"session":null,"taken_at":null,"readable":false,"holder_run":"%s","stale":%s,"this_run":false,"this_session":null}' "$run" "$stale")"
  fi
  # shellcheck disable=SC2016 # a jq program: $phases, $lock, $cur and $p are jq's
  jq ${JQB:+"$JQB"} --arg phases "$PHASES" --argjson lock "$lk" "$GATE_JQ"'
    .current_phase as $cur | .completed_phases as $done
    | {feature, current_phase: $cur, gate: run_gate,
       waiting: (if (.abandoned // false) != false or $cur == "DONE" then null else waiting end),
       board: [$phases | split(" ") | .[] | select(. != "" and . != "DONE") as $p
               | {phase: $p,
                  state: (if $p == $cur then "current"
                          elif any($done[]; . == $p) then "done"
                          else "pending" end)}],
       lock: $lock}' "$sf"
}

# The card, .delivery-kit/cards/pipeline.json: how the run stands, in one
# small file for a program that shows it, such as the mission-control pane.
# It is an extra. The state file and the lock stay the run's memory, nothing
# here reads the card to decide what the run does, and a card that cannot be
# written changes neither what a command prints nor how it exits.
# docs/configuration.md, "The run's card", is its contract.
#
# CARD_JQ builds it from the state file. The states, first match wins:
# abandoned; done; blocked, the current phase's own `failure` entry with the
# hook's output, as docs/rare-paths.md records one; stopped, no lock held;
# at-gate, a gate named; recorded. A resume runs pre-flight on a run that
# keeps its place: while the lock is held and that attempt runs, the card says
# pre-flight, as the owner is at no question then. No word of a question, a task, a commit
# or a hook goes in. What cannot be told is left out: the gate, a session
# whose id is not a plain name, a queue of questions pending-check would
# refuse. It reads the file slurped and answers nothing for one that is not
# a single valid state, as lock-take never looks inside: no card is made.
# shellcheck disable=SC2016 # a jq program: its $ names are jq's
CARD_JQ='
  # $lock is null when there is no lock, else the documents of the lock file.
  # A lock that is not this run alone is another one, and then no card is made.
  (if $lock == null then false elif ($lock | length) == 1 and $lock[0].feature == $feature then true else empty end) as $live
  | (if $live then ($lock[0] | '"$LOCK_SESSION_JQ"') else $session end) as $session
  | ($phases | split(" ") | map(select(. != ""))) as $all
  | if length != 1 then empty else .[0] end
  | select(type == "object" and (.completed_phases | type) == "array" and (.current_phase | type) == "string")
  | (if $live and (try (.timing.attempts[-1] | .phase == "preflight" and .outcome == "running") catch false)
     then .current_phase = "preflight" else . end)
  | . as $s | .current_phase as $p
  | ($all | index($p)) as $i | select($i != null) | (($all | length) - 2) as $total
  | (.gates | if type == "object" then . else null end) as $g
  | run_gate as $gate
  | (if ($s | '"$RUN_END_JQ"') == "live" then waiting else null end) as $waiting
  | (if pending_state == "ok" then [($g.pending // [])[] | select(has("answer") | not)] | length
     else null end) as $pending
  | (($g // {})[$p] | if type == "object" then .failure else null end
     | if type == "object" then (.output | type) == "string" else false end) as $failed
  | {v: 1}
  + (if $session == "" then {} else {session: $session} end)
  + {feature: $feature, at: $at, phase: $p, label: ($labels | split("|"))[$i],
     position: ([$i, $total] | min), total: $total,
     state: (($s | '"$RUN_END_JQ"') as $end
             | if $end == "follow-up" then "done" elif $end != "live" then $end elif $failed then "blocked"
               elif ($live | not) then "stopped" elif $gate != null then "at-gate"
               else "recorded" end)}
  + (if $gate == null then {} else {gate: $gate} end)
  + (if $waiting == null then {} else {waiting: $waiting} end)
  + (if $pending == null then {} else {pending: $pending} end)'

# card_write <feature> — writes the card, or leaves it as it is and says why
# to nobody. card_publish runs it in a subshell of its own: from the dispatch
# after a command that changed something, which says so in CARD_DUE, and from
# commit-add at once, as the commit commands record from a subshell, where
# CARD_DUE would be lost. set -e is off there, as it is left of an ||, so
# every step that can fail says what happens then.
#
# git decides whether there is a card at all, asked about the card's whole
# folder: check-ignore answers 0 only when it is ignored, holds no tracked
# file, is in a repository and is not reached through a link. So a card, its
# guard and its temporary file never show up in git status and never land
# outside the repository, and an old guard that is removed whole is never a
# folder someone committed. The slash at the end makes git take the path as a
# folder before there is one, and refuse it when it is a link.
#
# The guard is the card's own, never the repository lock's: a write killed
# while it held that one would make the next lock-take refuse for a minute.
# The lock and the state file are read inside it, so of two writes at once
# the later one always holds the newer facts. One second at most: a card is
# not worth a longer wait.
#
# A run that does not hold the lock never speaks for the one that does. With
# no lock at all, the card of another run that is still open stays: ending an
# old run must not hide the one that waits.
card_write() {
  local card="$STATE_ROOT/cards/pipeline.json" sf="$STATE_ROOT/runs/$1/progress.json" lf="$STATE_ROOT/lock" who
  local -a lock=(--argjson lock null)
  local at
  [ -f "$sf" ] || exit 0
  git --no-literal-pathspecs check-ignore -q -- "${card%/*}/" || exit 0
  if [ -L "$card" ] || { [ -e "$card" ] && [ ! -f "$card" ]; }; then exit 0; fi
  [ -d "${card%/*}" ] || mkdir -p "${card%/*}" || exit 0
  PROGRESS_LOCK_TRIES=10 state_lock "$card"
  at="$(now)" || true
  CARD_TMP="$(mktemp "$card.XXXXXX")" || exit 0
  if [ -e "$lf" ] || [ -L "$lf" ]; then
    # Is it this run's, and whose session? The program that builds the card
    # judges that too, as this runs at every step: one jq in place of two. So no
    # other program stands between this look at the lock and that jq.
    # Anything but a file is not read: a pipe would hold this command.
    [ -f "$lf" ] || exit 0
    lock=(--slurpfile lock "$lf")
  elif [ -f "$card" ]; then
    who="$(jqs '.feature | strings' "$card")" || who=''
    if [ "$who" != "$1" ] && feature_ok "$who" && [ "$(lock_holder_run "$who")" = live ]; then exit 0; fi
  fi
  [ -f "$sf" ] || exit 0
  jq ${JQB:+"$JQB"} -s --arg feature "$1" --arg phases "$PHASES" --arg labels "$PHASE_LABELS" \
    "${lock[@]}" --arg session "$CARD_SESSION" --arg at "$at" \
    "$GATE_JQ def pending_state: $PENDING_OK_JQ; $CARD_JQ" "$sf" > "$CARD_TMP" || exit 0
  [ -s "$CARD_TMP" ] || exit 0
  mv -f "$CARD_TMP" "$card" || exit 0
  CARD_TMP=''  # it is the card now: on_exit has nothing to remove
}
# card_publish <feature> — card_write, quietly, and never a reason to stop. A
# command may still hold its state lock here, and one process holds one.
card_publish() {
  state_unlock
  ( card_write "$1" ) > /dev/null 2>&1 || true
}

# =============================================================================
# The commit mechanics. The orchestrator used to carry these as prose and
# re-type them by hand on every run; each is one subcommand here, tested.
# They run git from the repository's top level, where the state directory
# lives. git's path lists are read NUL-separated from a file — never through
# `$( )`, which drops the NUL bytes and runs the paths together — and a path
# holding a CR or LF is refused, because no list here can carry it. Every
# commit names every path it stages, through a NUL path file and
# `git --literal-pathspecs`, so git reads no path as a pattern and nothing
# already staged rides along.
# =============================================================================

# jqs <jq arguments...> — jq's raw answer through command substitution, with
# $JQB so a native Windows jq writes no CR, and any CR left stripped anyway.
# The SHORT -b only: jq 1.7 parses it on every platform (a no-op off
# Windows), while the long --binary is an unknown option there; jq 1.6
# parses neither off Windows, which is why JQB is probed.
jqs() {
  local v
  v="$(jq ${JQB:+"$JQB"} -r "$@")" || return 1
  printf '%s' "${v//$'\r'/}"
}

need_git_top() {
  local pre
  command -v git >/dev/null 2>&1 || die "git is required and was not found on PATH"
  pre="$(git rev-parse --show-prefix 2>/dev/null)" || die "not inside a git work tree"
  [ -z "$pre" ] || die "run this from the repository's top level, where $STATE_ROOT/ lives (this is '$pre' inside it)"
}

run_dir() { printf '%s/runs/%s' "$STATE_ROOT" "$1"; }

# base_of <state file> [<base>] — the base the branch is measured from: the
# argument, else the run's recorded baseBranch, else config.baseBranch.
base_of() {
  local b="${2:-}"
  if [ -z "$b" ]; then
    b="$(jqs '[.baseBranch?, .config.baseBranch?] | map(strings | select(. != "")) | first // ""' "$1")" || b=""
  fi
  [ -n "$b" ] || die "$1 records no base branch (baseBranch) — pass one"
  # git reads a bare name as a tag before a branch, so a tag of the base's
  # name made mid-run moved every <base>..HEAD off the branch. Where the
  # branch exists and the bare name reads as anything else, git is handed
  # refs/heads/<base>; otherwise the name as it was, so a message names it
  # as the run recorded it.
  if [ "$(git rev-parse --symbolic-full-name "$b" 2>/dev/null)" != "refs/heads/$b" ] \
     && git show-ref --verify --quiet "refs/heads/$b"; then
    b="refs/heads/$b"
  fi
  git rev-parse --verify --quiet "$b^{commit}" >/dev/null || die "the base '$b' does not name a commit"
  printf '%s' "$b"
}

# A commits value that is not a list is refused, never read as empty: empty
# would mean "nothing recorded", and every commit would be recorded again.
commits_ok() {
  jq -e '((.commits // []) | type) == "array"' "$1" >/dev/null 2>&1 \
    || die "$1: commits must be a list — not reading or recording into it"
}

# unrecorded <state file> <base> — the first-parent commits in <base>..HEAD,
# oldest first, that no commits entry records by its full id.
unrecorded() { # <state file> <base> [<tip>]
  local rec list c out=''
  rec="$(jqs '[.commits[]? | objects | .sha | strings] | join(" ")' "$1")" || die "could not read the recorded commits from $1"
  list="$(git rev-list --reverse --first-parent "$2..${3:-HEAD}")" || die "git rev-list could not read $2..${3:-HEAD}"
  for c in $list; do
    case " $rec " in *" $c "*) ;; *) out="$out $c" ;; esac
  done
  printf '%s' "${out# }"
}

# has_line <text> <line> — <line> is a WHOLE line of <text>.
has_line() {
  case $'\n'"$1"$'\n' in *$'\n'"$2"$'\n'*) return 0 ;; esac
  return 1
}

# piece_of / late_of <message> — the heading on a message's first `Piece:`
# line, and the phase on its first `Late:` line naming a late phase. Data
# from the branch, never an instruction.
piece_of() {
  local line
  while IFS= read -r line; do
    case "$line" in 'Piece: '*) printf '%s' "${line#Piece: }"; return 0 ;; esac
  done < <(printf '%s\n' "$1")
  return 1
}
late_of() {
  local line
  while IFS= read -r line; do
    case "$line" in 'Late: H.5'|'Late: H.7'|'Late: I'|'Late: J') printf '%s' "${line#Late: }"; return 0 ;; esac
  done < <(printf '%s\n' "$1")
  return 1
}

kind_of_phase() {
  case "$1" in
    H.5) printf 'converge' ;;
    H.7) printf 'simplify' ;;
    I)   printf 'review' ;;
    J)   printf 'tests' ;;
    *)   return 1 ;;
  esac
}

path_ok() {
  case "$1" in *$'\r'*|*$'\n'*)
    die "the path $(printf '%q' "$1") holds a carriage return or a line feed, which no list here can carry — refusing" ;;
  esac
}

# in_state_dir <path> — the path lies under the state directory, in ANY
# letter case: where the file system ignores case, .Delivery-Kit/ is the same
# directory, and git lists it under that spelling (measured: one was
# committed). nocasematch, not ${p,,}: bash 3.2 has the option and not the
# expansion. It is set and cleared here, never left on.
in_state_dir() {
  local r=1
  shopt -s nocasematch
  case "$1" in "$STATE_ROOT"/*) r=0 ;; esac
  shopt -u nocasematch
  return "$r"
}

# status_to <file> [<dir>] — the records `git status --porcelain=v1 -z
# --untracked-files=all --no-renames` lists, each a two-letter status, a
# space and a path, NUL-terminated.
status_to() {
  if [ $# -gt 1 ]; then
    git --literal-pathspecs status --porcelain=v1 -z --untracked-files=all --no-renames -- "$2" > "$1" \
      || die "git status failed"
  else
    git status --porcelain=v1 -z --untracked-files=all --no-renames > "$1" || die "git status failed"
  fi
}

# commit_files <sha> — CF: the files <sha> touched, read as K reads them. A
# submodule is one of them, whatever .gitmodules or a setting of git hides.
commit_files() {
  local f tmp="$RD/diff-tree.nul"
  git diff-tree --no-commit-id --name-only -r -z --ignore-submodules=none --diff-merges=first-parent --root "$1" > "$tmp" \
    || die "git diff-tree could not read commit $1"
  CF=()
  while IFS= read -r -d '' f; do CF+=("$f"); done < "$tmp"
}

# dir_rel <dir> / repo_rel <file> — a path relative to the repository's top
# level, as git's lists spell it. artifacts may record a path absolute or
# relative; a directory comes back with its trailing slash, the top as ''.
dir_rel() {
  local top here
  top="$(git rev-parse --show-toplevel)"
  here="$(cd -- "$1" 2>/dev/null && git rev-parse --show-toplevel 2>/dev/null)" || here=""
  [ "$here" = "$top" ] || die "'$1' is not inside this repository"
  (cd -- "$1" && git rev-parse --show-prefix)
}
repo_rel() {
  local d b
  case "$1" in */*) d="${1%/*}"; b="${1##*/}" ;; *) d=.; b="$1" ;; esac
  [ -n "$d" ] || d=/
  printf '%s%s' "$(dir_rel "$d")" "$b"
}

# feature_bounds <state file> — what counts as inside the feature: ROOTS
# (config.codeRoots, one "r:<root>" line each, so an empty root survives) and
# ROOT_LIST (each root stripped of a leading `./` and a trailing `/`, parsed
# once here, never once a path), SPEC_DIR (the directory artifacts.spec sits
# in) and TASKS_REL.
# A string root is one root, as before. One holding a comma ("src,lib") is
# warned about once, never split: a folder's name can hold a comma, and the
# string most likely meant a list, under which every file read as outside.
# The warning rides in ROOTS as a "w:" line, which no reader of ROOTS takes.
feature_bounds() {
  local spec tf r
  ROOTS="$(jqs '.config.codeRoots? | if type == "array" then (.[] | strings | "r:" + .) elif type == "string" then ("r:" + .), (if contains(",") then "w:comma" else empty end) else empty end' "$1")"
  ROOT_LIST=()
  while IFS= read -r r; do
    case "$r" in
      r:*) r="${r#r:}"; r="${r#./}"; ROOT_LIST+=("${r%/}") ;;
      w:comma)
        if [ -z "${ROOTS_WARNED:-}" ]; then
          ROOTS_WARNED=1
          warn "config.codeRoots is one string holding a comma: codeRoots takes a JSON list (e.g. [\"src\",\"lib\"]), and the comma is read as part of one folder's name"
        fi ;;
    esac
  done < <(printf '%s\n' "$ROOTS")
  spec="$(jqs '(.artifacts.spec? // .artifacts.tasks? // "") | strings' "$1")"
  SPEC_DIR=''
  if [ -n "$spec" ] && [ -e "$spec" ]; then
    case "$spec" in */*) SPEC_DIR="$(dir_rel "${spec%/*}")" ;; *) SPEC_DIR="$(dir_rel .)" ;; esac
  fi
  TASKS_REL=''
  tf="$(jqs '.artifacts.tasks? // "" | strings' "$1")"
  if [ -n "$tf" ] && [ -f "$tf" ]; then TASKS_REL="$(repo_rel "$tf")"; fi
}

# inside_feature <path> — K's rule: a path is inside a root when it equals the
# root or begins with the root and `/`, the root first stripped of a leading
# `./` and a trailing `/`; a root that is then `.` or empty holds every path.
# The spec directory and tasks.md are inside too.
inside_feature() {
  local p="$1" r
  if [ -n "$TASKS_REL" ] && [ "$p" = "$TASKS_REL" ]; then return 0; fi
  if [ -n "$SPEC_DIR" ]; then
    case "$p" in "$SPEC_DIR"*) return 0 ;; esac
  fi
  for r in ${ROOT_LIST[@]+"${ROOT_LIST[@]}"}; do
    if [ -z "$r" ] || [ "$r" = . ] || [ "$p" = "$r" ]; then return 0; fi
    case "$p" in "$r"/*) return 0 ;; esac
  done
  return 1
}

# The two files a pre-flight offer may write. An accepted offer is recorded as
# gates.<name> = {accepted: true, hash: <git hash-object of the file it
# wrote>}; anything else — a declined offer, a string, "true" written as a
# string — is no accepted offer.
CONSTITUTION=".specify/memory/constitution.md"
offer_gate() {
  case "$1" in
    "$CONSTITUTION") printf 'constitution' ;;
    .gitignore) printf 'gitignore' ;;
    *) return 1 ;;
  esac
}
offer_hash() {
  # shellcheck disable=SC2016 # a jq program: $g is jq's
  jqs --arg g "$1" '.gates[$g]? | if type == "object" and .accepted == true and (.hash | type) == "string" then .hash else "" end' "$sf"
}
offer_accepted() { [ -n "$(offer_hash "$1")" ]; }

# offer_matches <path> [<commit>] — the change to <path> is exactly what its
# accepted offer wrote: the file, as <commit> holds it or as it stands now,
# hashes to the recorded hash. A file that is gone matches nothing.
offer_matches() {
  local g want h
  g="$(offer_gate "$1")" || return 1
  want="$(offer_hash "$g")"
  [ -n "$want" ] || return 1
  if [ -n "${2:-}" ]; then
    h="$(git rev-parse --verify --quiet "$2:$1" 2>/dev/null)" || return 1
  else
    [ -f "$1" ] || return 1
    h="$(git hash-object -- "$1" 2>/dev/null)" || return 1
  fi
  [ "$h" = "$want" ]
}

# mark_of <path> [<commit>] — MARK: `-` inside the feature or `!` outside it,
# as K reads it. A path under the state directory is outside. A change to the
# constitution or .gitignore is inside only when it is exactly what an
# accepted pre-flight offer wrote, wherever codeRoots reach. Sets a variable
# rather than printing through `$( )`, which cost a process a path.
mark_of() {
  if in_state_dir "$1"; then MARK='!'; return 0; fi
  if offer_gate "$1" > /dev/null; then
    if offer_matches "$1" "${2:-}"; then MARK='-'; else MARK='!'; fi
    return 0
  fi
  if inside_feature "$1"; then MARK='-'; else MARK='!'; fi
}

# A piece's task ids, and the ones not yet marked [X], walked exactly as
# piece-next walks the tasks file. One line: ok<US>ids<US>open, or none.
# shellcheck disable=SC2016 # a jq program: $t, $h, $l and $c are jq's
SECTION_JQ='
  (reduce ($t | split("\n")[] | rtrimstr("\r")) as $l ([];
    if ($l | startswith("## ")) then
      . + [if ($l | test("^## Phase [0-9]+[a-z]*:"))
           then {h: ($l | ltrimstr("## ")), ids: [], open: []} else null end]
    elif length > 0 and .[length-1] != null then
      [$l | capture("^- \\[(?<m>[ xX])\\] (?<id>T[0-9]+)")] as $c
      | .[length-1].ids += [$c[].id]
      | .[length-1].open += [$c[] | select(.m == " ") | .id]
    else . end))
  | [.[] | select(. != null and .h == $h)] | first
  | if . == null then "none"
    else "ok\u001f" + (.ids | join(",")) + "\u001f" + (.open | join(",")) end'

# section_of <state file> <heading> — SEC_IDS and SEC_OPEN for that piece.
section_of() {
  local tf r rest
  tf="$(jqs '.artifacts.tasks // empty' "$1")"
  if [ -z "$tf" ] || [ ! -f "$tf" ]; then
    die "the run's tasks file (artifacts.tasks) is not recorded, or not found: '$tf'"
  fi
  r="$(jqs -n --rawfile t "$tf" --arg h "$2" "$SECTION_JQ")"
  case "${r%%$'\x1f'*}" in
    ok) rest="${r#*$'\x1f'}"; SEC_IDS="${rest%%$'\x1f'*}"; SEC_OPEN="${rest#*$'\x1f'}" ;;
    *)  return 1 ;;
  esac
}

# msg_body <file> — the message the orchestrator wrote, checked: it exists,
# is not blank, holds no CR, and has no Piece:, Late: or Tasks: line of its
# own — this script writes those lines, from data, and a second one would
# be matched by the crash scans.
msg_body() {
  local m line
  [ -f "$1" ] || die "message file not found: $1"
  # Counted from the file's bytes: Git Bash's `$( )` strips a CR, so a check
  # on the captured text would pass on Windows and refuse elsewhere.
  if [ "$(tr -cd '\r' < "$1" | wc -c)" -ne 0 ]; then
    die "the message file $1 holds a carriage return: write it with LF line endings"
  fi
  m="$(cat -- "$1")"
  [[ $m == *[![:space:]]* ]] || die "the message file $1 is empty"
  while IFS= read -r line; do
    case "$line" in 'Piece: '*|'Late: '*|'Tasks: '*)
      die "the message file $1 carries a '${line%%:*}:' line of its own; this command writes that line itself" ;;
    esac
  done < <(printf '%s\n' "$m")
  MSG="$m"
}

# nul_file <file> <paths...> — the paths NUL-separated, or an EMPTY file for
# none: `printf '%s\0'` with no argument would write one empty path instead.
nul_file() {
  local f="$1"; shift
  if [ $# -gt 0 ]; then printf '%s\0' "$@" > "$f"; else : > "$f"; fi
}

# with_trailers <message file> — the run's commit trailers, added to a copy
# of the message. The list is the state file's config.commitTrailers: an
# array of `<token>: <value>` strings the orchestrator recorded from
# pre-flight's report. It is read as data, never typed into a command, and
# every entry passes trailer-check.sh. Sets MF to the file to commit: the message
# file itself when the run records no trailer, else the copy under the run
# directory, so a caller's own file is never rewritten. Every caller sets sf
# and RD first. The lines are appended here, not by git interpret-trailers:
# git's trailer.* configuration can rename a token (trailer.<x>.key) or run
# a command (trailer.<x>.cmd), so no git setting may touch them. A message
# whose last paragraph, after the subject, is all `<token>: <value>` lines
# gets the trailers joined to it; any other message gets a blank line first.
# A trailer is not added when the same line is already in that block or
# earlier in the list. show-message prints the result K shows.
with_trailers() {
  local n i j t r l m block=0 LC_ALL=C TR=() HAVE=() last=() seen
  MF="$1"
  n="$(jqs '.config.commitTrailers? // [] | if type == "array" and all(.[]; type == "string" and length > 0) then length else "bad" end' "$sf")" \
    || die "$sf could not be read for config.commitTrailers — no commit is made"
  [ "$n" != bad ] || die "$sf: config.commitTrailers must be an array of non-empty strings — no commit is made"
  [ "$n" -gt 0 ] || return 0
  # Each entry goes to trailer-check.sh as JSON, so a CR or NUL inside it
  # is seen there rather than stripped by jqs on the way. Its error file and
  # the message copy are this call's own (mktemp): a show-message during a
  # commit of the same run must not swap the message git commits.
  TR_ERR="$(mktemp "$RD/trailer-check.XXXXXX")" || die "could not make a temporary file in $RD — no commit is made"
  i=0
  while [ "$i" -lt "$n" ]; do
    j="$(jq ${JQB:+"$JQB"} -c --argjson i "$i" '.config.commitTrailers[$i]' "$sf")" \
      || die "$sf could not be read for config.commitTrailers — no commit is made"
    j="${j%$'\r'}"
    t="$("$BASH" "$SCRIPT_DIR/trailer-check.sh" "$j" 2>"$TR_ERR")" \
      || { r="$(cat -- "$TR_ERR")"; die "the recorded trailer $r — no commit is made"; }
    TR+=("$t"); i=$((i + 1))
  done
  # The message without its trailing blank lines; the last paragraph, when
  # it is not the subject's, is a trailer block if every line is shaped so.
  m="$(cat -- "$1")" || die "could not read the message $1 — no commit is made"
  while IFS= read -r l || [ -n "$l" ]; do
    case "$l" in *[![:space:]]*) last+=("$l") ;; *) last=(); seen=1 ;; esac
  done < <(printf '%s\n' "$m")
  if [ "${seen:-0}" = 1 ] && [ "${#last[@]}" -gt 0 ]; then
    block=1
    for l in "${last[@]}"; do
      case "${l%%: *}" in
        "$l"|""|*[!A-Za-z0-9-]*|[!A-Za-z]*) block=0; break ;;
      esac
    done
  fi
  if [ "$block" = 1 ]; then HAVE=("${last[@]}"); fi
  TR_MSG="$(mktemp "$RD/trailers-msg.XXXXXX")" || die "could not make a temporary file in $RD — no commit is made"
  MF="$TR_MSG"
  {
    printf '%s\n' "$m"
    i=0
    for t in "${TR[@]}"; do
      for l in ${HAVE[@]+"${HAVE[@]}"}; do [ "$l" != "$t" ] || continue 2; done
      if [ "$i" = 0 ] && [ "$block" = 0 ]; then printf '\n'; fi
      printf '%s\n' "$t"; HAVE+=("$t"); i=1
    done
  } > "$MF" || die "could not write the message copy $MF — no commit is made"
}

# commit_named <path file> <message file> — stage and commit exactly the
# named paths, the message carrying the run's trailers (with_trailers). A commit is never run from an empty path file: with no
# pathspec, git commits whatever is already staged (measured). A hook that
# rejects the commit stops here; --no-verify is never passed.
# A path gone from both the tree and the index (git rm, or the old name of a
# git mv) is already staged as a deletion, and git add refuses it ("did not
# match any files"), which stopped a refactor piece. It is left out of the add
# and kept in the commit's pathspec, which commits the deletion. A path gone
# from the tree only (a plain rm) is still added, which stages its deletion.
commit_named() {
  [ -s "$1" ] || die "the path list is empty — a commit from an empty path file takes whatever is already staged, so no commit is made"
  with_trailers "$2"
  local p add="$1.add" n=0
  : > "$add" || die "could not write $add — no commit is made"
  # An untracked folder holding a repository of its own (git status lists it
  # as `dir/`) would be added as a bare link to one of its commits, with no
  # .gitmodules entry: a clone gets an empty folder. It is refused before any
  # add. A tracked submodule is in the index, and is committed as before.
  while IFS= read -r -d '' p; do
    if [ -d "${p%/}" ] && [ ! -L "${p%/}" ] && { [ -e "${p%/}/.git" ] || [ -L "${p%/}/.git" ]; } \
       && [ -z "$(git --literal-pathspecs ls-files -- "${p%/}")" ]; then
      die "the untracked folder '$p' holds a git repository of its own, so git would commit it as a bare link to one of its commits, with no .gitmodules entry, and a clone would get an empty folder: add it to .gitignore, or add it as a submodule (git submodule add), then run this again — nothing is committed"
    fi
    if [ -e "$p" ] || [ -L "$p" ] || [ -n "$(git --literal-pathspecs ls-files -- "$p")" ]; then
      printf '%s\0' "$p" >> "$add"; n=$((n + 1))
    fi
  done < "$1"
  if [ "$n" -gt 0 ]; then
    git --literal-pathspecs add --pathspec-from-file="$add" --pathspec-file-nul >&2 \
      || die "git add refused the paths in $1 — nothing committed"
  fi
  # A failed commit is told apart afterwards, so a commit that lands costs no
  # extra process: a dry run runs no hook and exits 1 exactly when the paths
  # hold no change (measured, git 2.53) — a path committed already as it
  # stands, or a submodule whose own work is uncommitted inside it, which git
  # status lists and git add stages nothing for. Only then is it not a hook.
  if ! git --literal-pathspecs commit -q --cleanup=verbatim -F "$MF" --pathspec-from-file="$1" --pathspec-file-nul >&2; then
    local rc=0
    git --literal-pathspecs commit --dry-run --porcelain --pathspec-from-file="$1" --pathspec-file-nul >/dev/null 2>&1 || rc=$?
    [ "$rc" -ne 1 ] \
      || die "git add staged no change for the paths in $1, so git had nothing to commit — no commit hook stopped it: each path is committed already as it stands, or is a submodule whose own work is uncommitted inside it. Nothing is committed or recorded; commit or discard that work, then run this again"
    die "the commit was rejected (a commit hook?) — nothing is committed or recorded, and the paths in $1 stay uncommitted"
  fi
  SHA="$(git rev-parse HEAD)"
}

# state_write <state file> <jq program> [jq options...] — a whole-file write:
# into a temp file, validated there, then moved over the state file. On any
# failure the old file stands as it was.
# state_lock <state file> — one writer at a time. Every write to a state file
# happens while this process holds <file>.lock: a directory, and inside it
# a file `owner`. The directory is not enough on its own: uutils coreutils
# 0.10.0 (Ubuntu's mkdir) lets two racing mkdirs of one folder both succeed,
# measured 75 of 200. The owner file is made by bash itself under noclobber,
# one open with O_EXCL, so exactly one writer makes it; a writer whose mkdir
# succeeded but whose owner file did not waits like any other. A second call
# while this process holds it does nothing, so a command can hold it across
# its own read and write. A lock older than a minute belongs to a writer that died —
# no write takes that long — so it is broken, and that is said.
# PROGRESS_LOCK_TRIES bounds the wait, in tenths of a second (default 100).
state_lock() {
  local l="$1.lock" n=0 max="${PROGRESS_LOCK_TRIES:-100}"
  [ "${STATE_LOCK:-}" != "$l" ] || return 0
  case "$max" in ''|*[!0-9]*) max=100 ;; esac
  until mkdir "$l" 2>/dev/null && lock_own "$l"; do
    if [ -n "$(find "$l" -maxdepth 0 -mmin +1 2>/dev/null)" ] && lock_break "$l"; then
      warn "broke a stale lock on $1: its writer has not run for over a minute"
      continue
    fi
    n=$((n + 1))
    [ "$n" -le "$max" ] || die "$1 is locked by another write ($l): if no other progress.sh is running, remove that directory"
    sleep 0.1
  done
  STATE_LOCK="$l"
  # A subshell does not run its parent's EXIT trap, and the commit commands
  # record from one: arm it here too, so a die inside lets go of the lock.
  trap on_exit EXIT
}
state_unlock() {
  if [ -n "${STATE_LOCK:-}" ]; then lock_remove "$STATE_LOCK" || true; STATE_LOCK=''; fi
}
# lock_own <lock dir> — makes <lock dir>/owner only if no file is there: set -C
# makes bash open it with O_EXCL, which no coreutils build can weaken.
lock_own() {
  local rc=0
  set -C
  if ! { printf '%s\n' "$$" > "$1/owner"; } 2>/dev/null; then rc=1; fi
  set +C
  return "$rc"
}
# lock_remove <lock dir> — the owner file, then the directory; a directory a
# writer of an older pipeline left has no owner file, and goes the same way.
lock_remove() {
  rm -f "$1/owner" 2>/dev/null || true
  rmdir "$1" 2>/dev/null
}
# lock_break <lock dir> — breaks a guard found stale. Removed in place, two
# writers that both found it stale could both remove it, and the second
# removed the guard the first had just made. It is renamed aside instead, to
# a name of this process's own: one rename, which only one writer wins. The
# copy moved aside is then judged again, as a rename keeps a folder's time
# (measured): a fresh one is another writer's new guard, taken in that race,
# and goes back while the path is free. That look and the move back are two
# steps, not one, so the race is much less likely, not closed: a third
# writer that makes a guard between them leaves the copy with nowhere to go,
# and it is removed. A stale one is removed whole, a stray file in it too,
# which rmdir alone could never remove.
lock_break() {
  local aside="$1.stale.$$"
  rm -rf -- "$aside" 2>/dev/null || true
  mv -- "$1" "$aside" 2>/dev/null || return 1
  if [ -z "$(find "$aside" -maxdepth 0 -mmin +1 2>/dev/null)" ]; then
    { [ ! -e "$1" ] && mv -- "$aside" "$1" 2>/dev/null; } || rm -rf -- "$aside" 2>/dev/null || true
    return 1
  fi
  rm -rf -- "$aside" 2>/dev/null || true
}

# state_write <state file> <jq program> [jq args] — the program's output
# replaces the state file, read and written under the lock, through a
# temporary file of this write's own, and only when it validates.
state_write() {
  local f="$1" prog="$2" tmp held=0
  shift 2
  if [ "${STATE_LOCK:-}" = "$f.lock" ]; then held=1; fi
  state_lock "$f"
  tmp="$(mktemp "$f.XXXXXX")" || die "could not make a temporary file beside $f — the state file is unchanged"
  if ! jq ${JQB:+"$JQB"} "$@" "$prog" "$f" > "$tmp"; then rm -f "$tmp"; die "the write to $f failed — the state file is unchanged"; fi
  if ! ( validate_file "$tmp" ) > /dev/null; then rm -f "$tmp"; die "the write would leave $f invalid — the state file is unchanged"; fi
  mv "$tmp" "$f" || { rm -f "$tmp"; die "could not replace $f — the state file is unchanged"; }
  if [ "$held" -eq 0 ]; then state_unlock; fi
  CARD_DUE=1
}

piece_saved() {
  # shellcheck disable=SC2016 # a jq program: its $ names are jq's
  [ "$(jqs --arg h "$2" '.measurements.pieceBefore.piece? == $h' "$1" 2>/dev/null)" = true ]
}

# The current piece, from piece-next: HEADING and IDS, as data. Empty HEADING
# when every piece is recorded.
next_piece() {
  local pn
  pn="$(cmd_piece_next "$1")" || exit 1
  HEADING="${pn%%$'\n'*}"; IDS="${pn#*$'\n'}"
  [ -n "$pn" ] || { HEADING=''; IDS=''; }
}

# built_or_die <commit> <heading> — a `Piece:` line read from a commit on the
# branch is recorded only for a section of the tasks file whose every task is
# marked [X]: the rule piece-commit holds its own commits to. A message is
# data; without this a hand commit naming a piece marked it done, with its
# tasks still open (measured). Sets SEC_IDS.
built_or_die() {
  section_of "$sf" "$2" \
    || die "commit $1 carries 'Piece: $2', which is not a section of the tasks file: not recorded, and this stops the run"
  [ -z "$SEC_OPEN" ] \
    || die "commit $1 carries 'Piece: $2', but task(s) $SEC_OPEN not marked [X] in the tasks file: not recorded, and this stops the run"
}

# empty_piece_ok <state file> <commit> <heading> — a commit that changes no
# file stands for a piece only when it carries `Piece: <heading>` as a whole
# line and the tasks file AS STORED IN THAT COMMIT marks every task of the
# piece [X]. The working tree's marks are not enough: they can be a built
# piece not yet committed, which a hand empty commit would otherwise record
# as done while its work stays uncommitted. The file is read from git on
# stdin, so no temporary file is made. The section stored in the commit must
# hold the very tasks the piece holds now, not a part of them: a commit whose
# section had only T001 would otherwise stand for T001 and T002 while T002's
# work stays uncommitted. An empty commit with any Late: line is a late
# phase's record (J's, or a refused H.7 or I), never a piece. Every path that
# accepts an empty piece commit asks this one function.
empty_piece_ok() {
  local tf rel r m
  m="$(git log -1 --format=%B "$2" 2>/dev/null)" || return 1
  has_line "$m" "Piece: $3" || return 1
  case $'\n'"$m" in *$'\n''Late: '*) return 1 ;; esac
  tf="$(jqs '.artifacts.tasks // empty | strings' "$1" 2>/dev/null)" || return 1
  { [ -n "$tf" ] && [ -f "$tf" ]; } || return 1
  rel="$(repo_rel "$tf" 2>/dev/null)" || return 1
  # shellcheck disable=SC2016 # a jq program: $t is jq's
  r="$(git show "$2:$rel" 2>/dev/null | jqs -R -s --arg h "$3" '. as $t | '"$SECTION_JQ" 2>/dev/null)" || return 1
  section_of "$1" "$3" || return 1
  [ -n "$SEC_IDS" ] && [ "$r" = "ok"$'\x1f'"$SEC_IDS"$'\x1f' ] && return 0
  return 1
}

# h5_piece_or_die <commit> <heading> — a `Late: H.5` commit's `Piece:` line
# must also be the piece piece-next names, as converge's own commit is.
h5_piece_or_die() {
  built_or_die "$1" "$2"
  local ids="$SEC_IDS"
  next_piece "$feature"
  [ "$2" = "$HEADING" ] \
    || die "commit $1 carries 'Piece: $2', which is not the piece piece-next names ('$HEADING'): not recorded, and this stops the run"
  SEC_IDS="$ids"
}

# recover_piece — a commit in <base>..HEAD that no entry records and that
# carries `Piece: <HEADING>` as a whole line was made before a crash: record
# it from that commit (kind converge when it also carries `Late: H.5`) and
# print its id. It is never built or committed again.
recover_piece() {
  local list c msg kind
  # `|| die` on each $( ): unrecorded's own `die` ends only the subshell, and
  # the caller's `if` makes set -e inert, so a failed read would find nothing.
  list="$(unrecorded "$sf" "$base")" || die "could not list the unrecorded commits in $base..HEAD — nothing is recovered"
  for c in $list; do
    msg="$(git log -1 --format=%B "$c")" || die "git log could not read commit $c"
    has_line "$msg" "Piece: $HEADING" || continue
    built_or_die "$c" "$HEADING"
    kind=piece
    if has_line "$msg" 'Late: H.5'; then kind=converge; fi
    commit_files "$c"
    if [ "${#CF[@]}" -eq 0 ] && [ "$kind" = piece ]; then
      empty_piece_ok "$sf" "$c" "$HEADING" \
        || die "commit $c changes no file and carries 'Piece: $HEADING', but its own tasks file does not mark every task of that piece [X]: the piece's work is not in that commit — not recorded, and this stops the run"
    fi
    # `|| die`, not errexit: every caller runs this in an `if` condition,
    # where set -e is inert, so a failed record would be reported as made.
    ( cmd_commit_add "$feature" --files-from "$RD/diff-tree.nul" "$kind" "$c" "$HEADING" "$IDS" ) \
      || die "commit $c carries 'Piece: $HEADING' but could not be recorded — nothing more is done"
    warn "the piece '$HEADING' is already committed in $c, which no entry recorded: recorded it from that commit as kind $kind — it is not built or committed again"
    printf '%s\n' "$c"
    return 0
  done
  return 1
}

# recover_late — the same for a late phase: an unrecorded commit carrying
# `Late: <phase>` is recorded from that commit, never made again. J makes one
# late commit per fixing iteration, so for J every such commit is recorded,
# and the last one's id printed.
recover_late() {
  local list c msg h i found=''
  list="$(unrecorded "$sf" "$base")" || die "could not list the unrecorded commits in $base..HEAD — nothing is recovered"
  for c in $list; do
    msg="$(git log -1 --format=%B "$c")" || die "git log could not read commit $c"
    has_line "$msg" "Late: $phase" || continue
    h=''; i=''
    if [ "$phase" = H.5 ] && h="$(piece_of "$msg")"; then
      h5_piece_or_die "$c" "$h"; i="$SEC_IDS"
    else
      h=''
    fi
    commit_files "$c"
    # `|| die`, not errexit: every caller runs this in a condition, where
    # set -e is inert, so a failed record would be reported as made.
    ( cmd_commit_add "$feature" --files-from "$RD/diff-tree.nul" "$kind" "$c" "$h" "$i" ) \
      || die "commit $c carries 'Late: $phase' but could not be recorded — nothing more is done"
    warn "phase $phase already committed $c, which no entry recorded: recorded it from that commit as kind $kind — it is not made again"
    found="$c"
    [ "$phase" = J ] || break
  done
  [ -n "$found" ] || return 1
  printf '%s\n' "$found"
}

# piece_paths <state file> — PP: the paths git status lists now that are
# absent from measurements.pieceBefore, never one under the state directory,
# plus the tasks file.
piece_paths() {
  local before tf rec p have=0
  before="$(jqs '.measurements.pieceBefore.paths[]? | strings' "$1")"
  tf="$(repo_rel "$(jqs '.artifacts.tasks' "$1")")"
  status_to "$RD/piece-after.nul"
  PP=()
  while IFS= read -r -d '' rec; do
    p="${rec:3}"
    path_ok "$p"
    if in_state_dir "$p"; then continue; fi
    if has_line "$before" "$p"; then continue; fi
    if [ "$p" = "$tf" ]; then have=1; fi
    PP+=("$p")
  done < "$RD/piece-after.nul"
  if in_state_dir "$tf"; then have=1; fi
  if [ "$have" -eq 0 ]; then PP+=("$tf"); fi
  PIECE_TF="$tf"
}

# hash_of <path> — `git hash-object`, or `deleted` for a path that is gone.
hash_of() {
  if [ -e "$1" ] || [ -L "$1" ]; then
    git hash-object -- "$1" 2>/dev/null || printf 'unhashable'
  else
    printf 'deleted'
  fi
}

# hash_paths — HH: a hash for each path in HP, in order, as hash_of gives it:
# `git hash-object`, `deleted` for a path that is gone, or `unhashable` (a
# directory, a dangling link). ONE git process hashes them all: a process a
# path cost about 0.1 s a path on Windows, 104 s for 1,000 (measured). The
# list is one path a line, safe because path_ok has refused CR and LF; a path
# starting with a double quote is hashed alone, because --stdin-paths would
# unquote it. Should the one process fail, each path is hashed alone, as
# before.
hash_paths() {
  local i=0 n="${#HP[@]}" p h
  local -a want
  HH=(); want=()
  while [ "$i" -lt "$n" ]; do
    p="${HP[$i]}"
    if [ -d "$p" ] || { [ -L "$p" ] && [ ! -e "$p" ]; }; then HH[i]=unhashable
    elif [ ! -e "$p" ]; then HH[i]=deleted
    else
      case "$p" in '"'*) HH[i]="$(hash_of "$p")" ;; *) HH[i]=''; want+=("$i") ;; esac
    fi
    i=$((i + 1))
  done
  [ "${#want[@]}" -gt 0 ] || return 0
  for i in "${want[@]}"; do printf '%s\n' "${HP[$i]}"; done > "$RD/hash-in.txt"
  local -a got
  got=()
  if git hash-object --stdin-paths < "$RD/hash-in.txt" > "$RD/hash-out.txt" 2>/dev/null; then
    while IFS= read -r h; do got+=("${h%$'\r'}"); done < "$RD/hash-out.txt"
  fi
  if [ "${#got[@]}" -eq "${#want[@]}" ]; then
    n=0
    for i in "${want[@]}"; do HH[i]="${got[$n]}"; n=$((n + 1)); done
  else
    for i in "${want[@]}"; do HH[i]="$(hash_of "${HP[$i]}")"; done
  fi
}

# late_paths <state file> — LP: the paths git status lists now that are absent
# from measurements.lateBefore or whose content changed since it was saved,
# less any untracked path outside the feature, which stays for K, and never
# one under the state directory. For J, a path a recorded J late commit made
# since the list was saved touched is never skipped for the saved list: put
# back to the content J's list saved, it is still a change to commit. It is
# read from `commits`, so it holds after a crash once recover_late has
# recorded the commit. "Since" is lateBefore.head..HEAD, first-parent: a path
# a --fresh list set aside on purpose (an owner's edit to a file an earlier J
# commit touched) stays out. A list with no head, saved by an older
# pipeline, counts every recorded J late commit.
late_paths() {
  local map rec p i=0 n mine='' h
  local -a st
  map="$(jqs '.measurements.lateBefore.paths[]? | objects | "\(.hash) \(.path)"' "$1")"
  if [ "$phase" = J ]; then
    h="$(jqs '.measurements.lateBefore.head? // "" | strings' "$1")" || die "could not read measurements.lateBefore.head from $1"
    if [ -n "$h" ]; then
      git rev-parse --verify --quiet "$h^{commit}" >/dev/null \
        || die "measurements.lateBefore.head '$h' does not name a commit — run snapshot $feature late J --fresh"
      git rev-list --first-parent "$h..HEAD" > "$RD/late-since.txt" || die "git rev-list could not read $h..HEAD"
      # shellcheck disable=SC2016 # a jq program: its $ names are jq's
      mine="$(jqs --rawfile s "$RD/late-since.txt" '($s | gsub("\r"; "") | split("\n")) as $l
        | .commits[]? | objects | select(.kind == "tests") | select(.sha as $c | any($l[]; . == $c))
        | .files[]? | strings' "$1")" || die "could not read J's recorded commits from $1"
    else
      mine="$(jqs '.commits[]? | objects | select(.kind == "tests") | .files[]? | strings' "$1")"
    fi
  fi
  feature_bounds "$1"
  status_to "$RD/late-after.nul"
  HP=(); st=()
  while IFS= read -r -d '' rec; do
    p="${rec:3}"
    path_ok "$p"
    if in_state_dir "$p"; then continue; fi
    HP+=("$p"); st+=("${rec:0:2}")
  done < "$RD/late-after.nul"
  LP=()
  n="${#HP[@]}"
  [ "$n" -gt 0 ] || return 0
  hash_paths
  while [ "$i" -lt "$n" ]; do
    p="${HP[$i]}"
    if has_line "$map" "${HH[$i]} $p" && ! has_line "$mine" "$p"; then
      :
    elif [ "${st[$i]}" = '??' ] && ! inside_feature "$p"; then
      warn "left uncommitted for K (untracked, outside codeRoots, the spec directory and tasks.md): $p"
    else
      LP+=("$p")
    fi
    i=$((i + 1))
  done
}

# --- snapshot -----------------------------------------------------------------
# snapshot <feature> piece — saves measurements.pieceBefore for the piece
# piece-next names: every path git status lists, with the piece's heading.
# snapshot <feature> late <phase> [--fresh] — saves measurements.lateBefore:
# every path with its hash, and HEAD's id. A list already saved for that
# piece or phase stands (a resume compares against it); --fresh saves a late
# list afresh, for a --from, less the paths gates.<phase>.failure.paths
# names. A piece or late commit found already committed is recorded instead,
# and its id printed: it must not be made again. J with --fresh then saves
# its list all the same.
cmd_snapshot() {
  feature="$1"; what="${2:-}"
  valid_state "$feature"
  need_git_top
  RD="$(run_dir "$feature")"
  local rec p n=0 phase fresh
  case "$what" in
    piece)
      [ $# -eq 2 ] || die "usage: snapshot <feature> piece — the heading comes from piece-next, never typed"
      commits_ok "$sf"
      next_piece "$feature"
      [ -n "$HEADING" ] || die "piece-next names no piece: every piece is recorded, so there is nothing to build"
      base="$(base_of "$sf")"
      if recover_piece; then return 0; fi
      if piece_saved "$sf" "$HEADING"; then
        warn "measurements.pieceBefore already names '$HEADING': the saved list stands"
        return 0
      fi
      status_to "$RD/piece-before.nul"
      while IFS= read -r -d '' rec; do
        p="${rec:3}"; path_ok "$p"
        printf '%s\n' "$p"; n=$((n + 1))
      done < "$RD/piece-before.nul" > "$RD/piece-before.txt"
      # shellcheck disable=SC2016 # a jq program: its $ names are jq's
      state_write "$sf" '.measurements.pieceBefore = {piece: $h, paths: ($p | split("\n") | map(select(length > 0)))}' \
        --arg h "$HEADING" --rawfile p "$RD/piece-before.txt"
      warn "saved measurements.pieceBefore for '$HEADING': $n paths"
      ;;
    late)
      phase="${3:-}"; fresh="${4:-}"
      kind="$(kind_of_phase "$phase")" || die "snapshot late needs a late phase: H.5, H.7, I or J (got '$phase')"
      case "$fresh" in ''|--fresh) ;; *) die "unknown option '$fresh' (only --fresh)" ;; esac
      [ $# -le 4 ] || die "usage: snapshot <feature> late <phase> [--fresh]"
      commits_ok "$sf"
      base="$(base_of "$sf")"
      # A re-entered late phase finds its own commit first: one made before a
      # crash is recorded from that commit, its id printed, never made again.
      # A --from J goes on to save its list afresh: J may commit again after
      # it, and a list left from before the crash would sweep in a path the
      # fresh list sets aside. A file, not $( ): recover_late's `die` must end
      # the script.
      if recover_late > "$RD/late-recovered.txt"; then
        cat "$RD/late-recovered.txt"
        if [ "$phase" != J ] || [ -z "$fresh" ]; then return 0; fi
      fi
      if [ -z "$fresh" ] && [ "$(jqs '.measurements.lateBefore.phase? // ""' "$sf")" = "$phase" ]; then
        warn "measurements.lateBefore already names $phase: the saved list stands"
        return 0
      fi
      local skip=''
      if [ -n "$fresh" ]; then
        # shellcheck disable=SC2016 # a jq program: its $ names are jq's
        skip="$(jqs --arg p "$phase" '.gates[$p].failure.paths? // [] | .[]? | strings' "$sf")"
      fi
      status_to "$RD/late-before.nul"
      HP=()
      while IFS= read -r -d '' rec; do
        p="${rec:3}"; path_ok "$p"
        if has_line "$skip" "$p"; then continue; fi
        HP+=("$p")
      done < "$RD/late-before.nul"
      n="${#HP[@]}"
      : > "$RD/late-before.txt"
      if [ "$n" -gt 0 ]; then
        hash_paths
        local i=0
        while [ "$i" -lt "$n" ]; do
          printf '%s %s\n' "${HH[$i]}" "${HP[$i]}"; i=$((i + 1))
        done > "$RD/late-before.txt"
      fi
      # head: J's late_paths counts only J commits made after this list.
      local head
      head="$(git rev-parse --verify HEAD)" || die "git rev-parse could not read HEAD"
      # shellcheck disable=SC2016 # a jq program: its $ names are jq's
      state_write "$sf" '.measurements.lateBefore = {phase: $ph, head: $hd, paths: [$p | split("\n")[] | select(length > 0) | capture("^(?<hash>[^ ]+) (?<path>.*)$")]}' \
        --arg ph "$phase" --arg hd "$head" --rawfile p "$RD/late-before.txt"
      warn "saved measurements.lateBefore for $phase: $n paths"
      ;;
    *) die "snapshot needs 'piece', or 'late <phase>'" ;;
  esac
}

# --- spec-commit --------------------------------------------------------------
# The feature's spec directory, alone, as `docs(spec): <feature>`, recorded as
# kind spec. Never made twice: a recorded spec commit stands, and one already
# on the branch under that subject is recorded from that commit. A spec
# directory the owner committed already makes no commit. A recorded artefact
# git ignores is a hard failure; any other ignored file is left alone.
cmd_spec_commit() {
  feature="$1"
  [ $# -eq 1 ] || die "usage: spec-commit <feature>"
  valid_state "$feature"
  need_git_top
  RD="$(run_dir "$feature")"
  commits_ok "$sf"
  base="$(base_of "$sf")"
  local spec sd list c msg arts a ign rec p r
  if jq -e 'any(.commits[]?; type == "object" and .kind == "spec")' "$sf" >/dev/null; then
    warn "a spec commit is already recorded: it is not made again"
    return 0
  fi
  list="$(unrecorded "$sf" "$base")"
  for c in $list; do
    msg="$(git log -1 --format=%B "$c")"
    [ "${msg%%$'\n'*}" = "docs(spec): $feature" ] || continue
    commit_files "$c"
    ( cmd_commit_add "$feature" --files-from "$RD/diff-tree.nul" spec "$c" "" "" )
    warn "the spec commit $c is on the branch but was not recorded: recorded it from that commit — it is not made again"
    printf '%s\n' "$c"
    return 0
  done
  spec="$(jqs '.artifacts.spec? // "" | strings' "$sf")"
  if [ -z "$spec" ] || [ ! -e "$spec" ]; then die "$sf records no spec that exists (artifacts.spec: '$spec')"; fi
  case "$spec" in */*) sd="$(dir_rel "${spec%/*}")" ;; *) sd="$(dir_rel .)" ;; esac
  [ -n "$sd" ] || die "the spec sits at the repository's top level: there is no spec directory to commit alone"
  # A recorded artefact that git ignores could never be committed: name it.
  arts=''
  while IFS= read -r a; do
    if [ -n "$a" ] && [ -f "$a" ] && r="$(repo_rel "$a" 2>/dev/null)"; then arts="$arts$r"$'\n'; fi
  done < <(jqs '.artifacts? // {} | .[]? | strings' "$sf"; printf '\n')
  git --literal-pathspecs ls-files -o -i --exclude-standard -z -- "$sd" > "$RD/spec-ignored.nul" \
    || die "git ls-files failed on $sd"
  while IFS= read -r -d '' ign; do
    if has_line "$arts" "$ign"; then
      die "the recorded artefact $ign is ignored by git, so the spec commit cannot hold it — a hard failure"
    fi
  done < "$RD/spec-ignored.nul"
  status_to "$RD/spec-status.nul" "$sd"
  SP=()
  while IFS= read -r -d '' rec; do
    p="${rec:3}"; path_ok "$p"
    if in_state_dir "$p"; then continue; fi
    SP+=("$p")
  done < "$RD/spec-status.nul"
  if [ "${#SP[@]}" -eq 0 ]; then
    if [ -n "$(git --literal-pathspecs ls-files -- "$sd")" ]; then
      warn "the spec directory $sd is committed already and nothing in it is uncommitted: no spec commit is made"
      return 0
    fi
    die "the spec directory $sd holds no file to commit"
  fi
  nul_file "$RD/spec-paths.nul" "${SP[@]}"
  printf 'docs(spec): %s\n' "$feature" > "$RD/spec-msg.txt"
  commit_named "$RD/spec-paths.nul" "$RD/spec-msg.txt"
  ( cmd_commit_add "$feature" --files-from "$RD/spec-paths.nul" spec "$SHA" "" "" ) \
    || die "commit $SHA is made but not recorded — run record-branch $feature"
  warn "committed the spec directory as $SHA: ${#SP[@]} paths"
  printf '%s\n' "$SHA"
}

# --- piece-commit -------------------------------------------------------------
# piece-commit <feature> <message-file> — commits the piece piece-next names:
# the paths git status lists that are absent from measurements.pieceBefore,
# plus tasks.md, never a path under the state directory. Every task of the
# piece must be marked [X]. The message is the file's text, then a
# `Tasks: <ids>` and a `Piece: <heading>` line written from piece-next's own
# output. Records the commit as kind piece and prints its id.
# piece-commit <feature> --list — prints those paths and commits nothing.
cmd_piece_commit() {
  feature="$1"; local mf="${2:-}"
  if [ $# -ne 2 ] || [ -z "$mf" ]; then die "usage: piece-commit <feature> <message-file|--list>"; fi
  valid_state "$feature"
  need_git_top
  RD="$(run_dir "$feature")"
  commits_ok "$sf"
  next_piece "$feature"
  [ -n "$HEADING" ] || die "piece-next names no piece: every piece is recorded, so there is nothing to commit"
  if [ "$mf" != --list ]; then msg_body "$mf"; fi
  base="$(base_of "$sf")"
  if recover_piece; then return 0; fi
  piece_saved "$sf" "$HEADING" \
    || die "measurements.pieceBefore does not name '$HEADING': run snapshot $feature piece when the piece starts, before it is built"
  section_of "$sf" "$HEADING" || die "the piece '$HEADING' is not in the tasks file"
  [ -z "$SEC_OPEN" ] || die "the piece '$HEADING' is not built: task(s) $SEC_OPEN not marked [X] in the tasks file"
  piece_paths "$sf"
  if [ "$mf" = --list ]; then
    if [ "${#PP[@]}" -gt 0 ]; then printf '%s\n' "${PP[@]}"; fi
    return 0
  fi
  nul_file "$RD/piece-paths.nul" ${PP[@]+"${PP[@]}"}
  printf '%s\n\nTasks: %s\nPiece: %s\n' "$MSG" "$IDS" "$HEADING" > "$RD/piece-msg.txt"
  # A piece whose tasks were all marked [X] in a tasks.md committed already,
  # and that changed no file, has only that unchanged tasks.md to commit: git
  # had nothing to commit, the piece stopped, and piece-next named it for
  # ever. It gets an empty commit carrying its Tasks: and Piece: lines, made
  # as J's record is (--allow-empty --only: nothing staged rides along), and
  # is recorded as a piece with no file. A commit, not an entry alone: an
  # entry needs a commit id on the branch (drop-stale removes any other), and
  # the commit that holds the [X] marks is recorded already under its own
  # details. record-branch and commit-list take an empty commit only in this
  # shape, for the piece piece-next names with every task [X].
  if [ "${#PP[@]}" -eq 1 ] && [ "${PP[0]}" = "$PIECE_TF" ] \
    && status_to "$RD/piece-tf.nul" "$PIECE_TF" && [ ! -s "$RD/piece-tf.nul" ] \
    && [ -n "$(git --literal-pathspecs ls-files -- "$PIECE_TF")" ]; then
    with_trailers "$RD/piece-msg.txt"
    git commit -q --allow-empty --only --cleanup=verbatim -F "$MF" >&2 \
      || die "the commit was rejected (a commit hook?) — nothing is committed or recorded"
    SHA="$(git rev-parse HEAD)"
    : > "$RD/piece-none.nul"
    ( cmd_commit_add "$feature" --files-from "$RD/piece-none.nul" piece "$SHA" "$HEADING" "$IDS" ) \
      || die "commit $SHA is made but not recorded — run record-branch $feature"
    warn "the piece '$HEADING' changed no file outside those already dirty at its snapshot, and its tasks were committed already as [X]: made the empty piece commit $SHA"
    printf '%s\n' "$SHA"
    return 0
  fi
  commit_named "$RD/piece-paths.nul" "$RD/piece-msg.txt"
  ( cmd_commit_add "$feature" --files-from "$RD/piece-paths.nul" piece "$SHA" "$HEADING" "$IDS" ) \
    || die "commit $SHA is made but not recorded — run record-branch $feature"
  warn "committed the piece '$HEADING' as $SHA: ${#PP[@]} paths"
  printf '%s\n' "$SHA"
}

# --- late-commit --------------------------------------------------------------
# late-commit <feature> <phase> <message-file> — one late commit for H.5, H.7,
# I or J, kind converge, simplify, review or tests: the paths changed since
# measurements.lateBefore (see late_paths). The message is the file's text,
# then `Late: <phase>`; H.5 adds `Tasks:` and `Piece:` lines for the phase
# converge appended, as piece-next names it. A phase that changed no file
# makes no commit and says so. J may make one per fixing iteration: it commits
# before its last full-suite run, so a new failure found on its commit is
# fixed and committed again (feature 055).
# late-commit <feature> J <message-file> --record — J's empty record commit
# of a waved-through red: no path, kind tests, one per waved-through red. A
# record that is still the newest commit is not made again: its id is printed.
# late-commit <feature> <phase> --list — prints the paths, commits nothing,
# writes nothing, and recovers nothing.
cmd_late_commit() {
  feature="$1"; phase="${2:-}"; local mf="${3:-}" flag="${4:-}" saved c m rec=''
  kind="$(kind_of_phase "$phase")" || die "late-commit needs a late phase: H.5, H.7, I or J (got '$phase')"
  if [ $# -gt 4 ] || [ -z "$mf" ]; then die "usage: late-commit <feature> <phase> <message-file|--list> [--record]"; fi
  case "$flag" in ''|--record) ;; *) die "unknown option '$flag' (only --record)" ;; esac
  if [ -n "$flag" ] && [ "$phase" != J ]; then die "--record makes J's empty record commit: it is for phase J only"; fi
  if [ -n "$flag" ] && [ "$mf" = --list ]; then die "--record makes a commit; it does not go with --list"; fi
  valid_state "$feature"
  need_git_top
  RD="$(run_dir "$feature")"
  commits_ok "$sf"
  base="$(base_of "$sf")"
  if [ "$mf" != --list ]; then msg_body "$mf"; fi
  # A recovered commit was made before a crash and is never made again. Any
  # other phase commits once, so its recovered commit is its late commit. J
  # commits once per fixing iteration: recover_late has recorded every one,
  # and J goes on to commit what is left, or prints the last one's id. A file,
  # not $( ): recover_late's `die` must end the script, not a subshell.
  # --list commits nothing and writes nothing: it recovers nothing.
  if [ "$mf" != --list ] && recover_late > "$RD/late-recovered.txt"; then
    rec="$(cat "$RD/late-recovered.txt")"
    if [ "$phase" != J ]; then printf '%s\n' "$rec"; return 0; fi
  fi
  saved="$(jqs '.measurements.lateBefore.phase? // "" | strings' "$sf")"
  HEADING=''; IDS=''
  if [ "$flag" = --record ]; then
    # The record is an empty `Late: J` commit that is HEAD itself: any commit
    # after it, a fix or not, means a red waved through now is a new one.
    c="$(git rev-list --first-parent --max-count=1 "$base..HEAD")" || die "git rev-list could not read $base..HEAD"
    if [ -n "$c" ]; then
      m="$(git log -1 --format=%B "$c")" || die "git log could not read commit $c"
      commit_files "$c"
      if has_line "$m" 'Late: J' && [ "${#CF[@]}" -eq 0 ]; then
        warn "J's record is already made and recorded as $c, the newest commit: it is not made again"
        printf '%s\n' "$c"
        return 0
      fi
    fi
    # A change J has not committed has not been through J's last suite run,
    # and the record never rides in a commit with files.
    if [ "$saved" = J ]; then
      late_paths "$sf"
      [ "${#LP[@]}" -eq 0 ] || die "J changed files: commit them with late-commit $feature J <message file> and run the full suite on that commit first — the record is J's empty commit after that run"
    fi
    j_record_msg "$RD/late-msg.txt"
    with_trailers "$RD/late-msg.txt"
    git commit -q --allow-empty --only --cleanup=verbatim -F "$MF" >&2 \
      || die "the record commit was rejected (a commit hook?) — nothing is committed or recorded"
    SHA="$(git rev-parse HEAD)"
    ( cmd_commit_add "$feature" tests "$SHA" "" "" ) \
      || die "commit $SHA is made but not recorded — run record-branch $feature"
    warn "made J's empty record commit $SHA"
    printf '%s\n' "$SHA"
    return 0
  fi
  if [ "$saved" != "$phase" ]; then
    if [ -n "$rec" ]; then printf '%s\n' "$rec"; return 0; fi
    die "measurements.lateBefore does not name $phase: run snapshot $feature late $phase when the phase starts"
  fi
  if [ "$phase" = H.5 ]; then
    next_piece "$feature"
    if [ -n "$HEADING" ]; then
      section_of "$sf" "$HEADING" || die "the piece '$HEADING' is not in the tasks file"
      [ -z "$SEC_OPEN" ] || die "converge's phase '$HEADING' is not built: task(s) $SEC_OPEN not marked [X] in the tasks file"
    fi
  fi
  late_paths "$sf"
  if [ "$mf" = --list ]; then
    if [ "${#LP[@]}" -gt 0 ]; then printf '%s\n' "${LP[@]}"; fi
    return 0
  fi
  if [ "${#LP[@]}" -eq 0 ]; then
    if [ -n "$rec" ]; then printf '%s\n' "$rec"; return 0; fi
    warn "$phase changed no file: no late commit is made"
    return 0
  fi
  nul_file "$RD/late-paths.nul" "${LP[@]}"
  {
    printf '%s\n\n' "$MSG"
    if [ -n "$HEADING" ]; then printf 'Tasks: %s\nPiece: %s\n' "$IDS" "$HEADING"; fi
    printf 'Late: %s\n' "$phase"
  } > "$RD/late-msg.txt"
  commit_named "$RD/late-paths.nul" "$RD/late-msg.txt"
  ( cmd_commit_add "$feature" --files-from "$RD/late-paths.nul" "$kind" "$SHA" "$HEADING" "$IDS" ) \
    || die "commit $SHA is made but not recorded — run record-branch $feature"
  warn "committed $phase as $SHA (kind $kind): ${#LP[@]} paths"
  printf '%s\n' "$SHA"
}

# --- record-branch ------------------------------------------------------------
# Records, oldest first and each before the next, every first-parent commit
# in <base>..HEAD (in a follow-up that has pushed: up to the commit it pushed)
# that commits does not record, with its files read as K
# reads them: `Late: H.5` as converge (the heading of its Piece: line and
# that phase's task ids); a whole-line `Piece: <heading>` for the heading
# piece-next then names as piece; `Late: <phase>` under that phase's kind;
# the subject `docs(spec): <feature>` as spec; any other as other. Stops on a
# Piece: line for any other heading, and on a commit with no file and no
# `Late: J` line. Prints the ids it recorded.
cmd_record_branch() {
  feature="$1"
  [ $# -le 2 ] || die "usage: record-branch <feature> [<base>]"
  valid_state "$feature"
  need_git_top
  RD="$(run_dir "$feature")"
  commits_ok "$sf"
  base="$(base_of "$sf" "${2:-}")"
  local list c msg late h ids k hasp out='' n=0 tip
  tip="$(fu_tip)"
  list="$(unrecorded "$sf" "$base" "${tip:-HEAD}")"
  for c in $list; do
    msg="$(git log -1 --format=%B "$c")"
    commit_files "$c"
    late="$(late_of "$msg")" || late=''
    hasp=0; h=''
    if h="$(piece_of "$msg")"; then hasp=1; else h=''; fi
    # An empty commit with a Piece: line and no Late: line is piece-commit's
    # for a piece that changed nothing; the checks below still hold it to the
    # piece piece-next names, every task [X], and commit-add to a commit that
    # changes no file.
    if [ "${#CF[@]}" -eq 0 ] && [ "$late" != J ] && { [ "$hasp" -eq 0 ] || [ -n "$late" ]; }; then
      die "commit $c has no file and no 'Late: J' line: it cannot be shown, so it is not recorded and this stops the run ($n recorded before it)"
    fi
    ids=''
    if [ "$late" = H.5 ]; then
      k=converge
      if [ "$hasp" -eq 1 ]; then h5_piece_or_die "$c" "$h"; ids="$SEC_IDS"; fi
    elif [ "$hasp" -eq 1 ]; then
      next_piece "$feature"
      if [ "$HEADING" != "$h" ]; then
        die "commit $c carries 'Piece: $h', which is not the piece piece-next names ('$HEADING'): not recorded, and this stops the run ($n recorded before it)"
      fi
      built_or_die "$c" "$h"
      if [ "${#CF[@]}" -eq 0 ]; then
        empty_piece_ok "$sf" "$c" "$h" \
          || die "commit $c changes no file and carries 'Piece: $h', but its own tasks file does not mark every task of that piece [X]: the piece's work is not in that commit — not recorded, and this stops the run ($n recorded before it)"
      fi
      k=piece; ids="$IDS"
    elif [ -n "$late" ]; then
      k="$(kind_of_phase "$late")"; h=''
    elif [ "${msg%%$'\n'*}" = "docs(spec): $feature" ]; then
      k=spec; h=''
    else
      k=other; h=''
    fi
    ( cmd_commit_add "$feature" --files-from "$RD/diff-tree.nul" "$k" "$c" "$h" "$ids" )
    out="$out$c"$'\n'; n=$((n + 1))
    warn "recorded $c as kind $k"
  done
  printf '%s' "$out"
}

# --- guide --------------------------------------------------------------------
# The review guide: one row per first-parent commit in <base>..HEAD, oldest
# first, joined by its id to its commits entry. A piece name or path is a code
# span fenced by one more backtick than its longest run of backticks, with a
# space inside the fence when the value begins or ends with one; `|` is `\|`.
# The branch's ids arrive as a file ($b, one a line), never as arguments: past
# about 780 commits they would pass a native Windows jq's command-line limit.
# The first line is "ok", then each row's size in bytes, newline included,
# so --parts splits without a process a row.
# shellcheck disable=SC2016 # a jq program: $mode, $b, $e, $v and $lines are jq's
GUIDE_JQ='
  def span: . as $v
    | ("`" * (([$v | scan("`+") | length] | max // 0) + 1)) as $f
    | (if ($v | startswith("`")) or ($v | endswith("`")) then " " else "" end) as $pad
    | $f + $pad + ($v | gsub("\\|"; "\\|")) + $pad + $f;
  def cr: tostring | test("[\r\n]");
  [.commits[]? | objects] as $all
  | [$b | split("\n")[] | rtrimstr("\r") | select(length > 0) as $s
     | {s: $s, e: ([$all[] | select(.sha == $s)] | first)}] as $rows
  | ([$rows[] | select(.e == null)] | first) as $miss
  | ([$rows[] | select(.e != null and ([.e.piece?, .e.tasks[]?, .e.files[]?] | map(select(. != null)) | any(cr)))] | first) as $bad
  | if $miss != null then "missing\u001f" + $miss.s
    elif $bad != null then "crlf\u001f" + $bad.s
    else
      [$rows[] | .e as $e
       | "| " + .s[0:7] + " | " + ($e.kind | tostring) + " | "
         + (if (($e.piece // "") | tostring) == "" then "" else ($e.piece | tostring | span) end) + " | "
         + (($e.tasks // []) | map(tostring) | join(", ") | gsub("\\|"; "\\|")) + " | "
         + (if $mode == "counts"
            then (($e.files // []) | length) as $n | "\($n) file" + (if $n == 1 then "" else "s" end)
            else (($e.files // []) | map(tostring | span) | join("<br>")) end)
         + " |"] as $lines
      | ("ok\u001f" + ([$lines[] | utf8bytelength + 1 | tostring] | join(" "))), $lines[]
    end'
GUIDE_HEAD='Read this branch commit by commit, top to bottom: each row is one commit, oldest first.'
GUIDE_COLS='| Commit | Kind | Piece | Task IDs | Files |
|---|---|---|---|---|'
# A pull-request body or comment holds at most 65,536 characters; a part is
# kept to this many BYTES, which can only be fewer characters.
GUIDE_PART_MAX=65000

# guide_rows <mode> — ROWS: the table's rows, one per line; SIZES: each row's
# size in bytes, newline included, space-separated.
guide_rows() {
  local r first
  r="$(jqs --arg mode "$1" --rawfile b "$RD/guide-ids.txt" "$GUIDE_JQ" "$sf")"
  first="${r%%$'\n'*}"
  case "$first" in
    ok$'\x1f'*) SIZES="${first#*$'\x1f'}" ;;
    missing$'\x1f'*) die "commit ${first#*$'\x1f'} in $base..HEAD is not recorded: run record-branch first" ;;
    crlf$'\x1f'*) die "the entry for commit ${first#*$'\x1f'} holds a carriage return or a line feed in its piece name, task ids or a path: it would break the table — this stops L" ;;
    *) die "guide: the table answered '$first', which is none of ok, missing or crlf" ;;
  esac
  case "$r" in *$'\n'*) ROWS="${r#*$'\n'}" ;; *) ROWS='' ;; esac
}

# guide <feature> [<base>] — prints the guide.
# guide <feature> [<base>] --parts — prints the guide with each commit's file
# count instead of its files, and writes the full guide, split at row
# boundaries into parts of at most GUIDE_PART_MAX bytes each, to
# guide-parts/guide-<n>.md in the run directory: one pull-request comment
# each, in order. No row and no file is dropped.
# While a follow-up is open the guide ends at the commit that was pushed: what
# was committed after it is not there to be read, and what it took the place of
# here, by a rewrite, still is. Before the push is known to be done there is none.
cmd_guide() {
  feature="$1"; shift
  local base_arg='' parts=0 stale u part size b row pdir block tip=HEAD
  while [ $# -gt 0 ]; do
    case "$1" in
      --parts) parts=1 ;;
      -*) die "unknown option '$1' (only --parts)" ;;
      *) [ -z "$base_arg" ] || die "usage: guide <feature> [<base>] [--parts]"; base_arg="$1" ;;
    esac
    shift
  done
  valid_state "$feature"
  need_git_top
  RD="$(run_dir "$feature")"
  commits_ok "$sf"
  # Before the base is read: a run that started on an older pipeline may
  # record none, and it builds no guide, says so, and carries on.
  if jq -e 'any(.commits[]?; type == "string")' "$sf" >/dev/null; then
    warn "commits holds an old-style string entry: this run started on an older pipeline, and no guide is built"
    return 0
  fi
  base="$(base_of "$sf" "$base_arg")"
  tip="$(fu_tip)"
  [ -n "$tip" ] || die "the guide of a follow-up comes after its push: pull-request $feature says whether it is done"
  git rev-list --reverse --first-parent "$base..$tip" > "$RD/guide-ids.txt" || die "git rev-list could not read $base..$tip"
  # shellcheck disable=SC2016 # a jq program: $b is jq's
  stale="$(jqs --rawfile b "$RD/guide-ids.txt" '[.commits[] | objects | .sha | strings] - ($b | split("\n") | map(rtrimstr("\r"))) | join(" ")' "$sf")"
  { [ -z "$stale" ] || [ "$tip" != HEAD ]; } || die "commits records $stale, which is not in $base..HEAD: the guide never shows a row for a commit that is not on the branch — this stops the run"
  u="$(unrecorded "$sf" "$base" "$tip")"
  [ -z "$u" ] || die "commit(s) $u in $base..$tip are not recorded: run record-branch first"
  if [ "$parts" -eq 0 ]; then
    guide_rows full
    printf '%s\n\n%s\n' "$GUIDE_HEAD" "$GUIDE_COLS"
    if [ -n "$ROWS" ]; then printf '%s\n' "$ROWS"; fi
    return 0
  fi
  pdir="$RD/guide-parts"
  mkdir -p "$pdir"
  rm -f "$pdir"/guide-*.md
  guide_rows full
  # The block is ASCII, so its length in characters is its size in bytes;
  # each row's size in bytes came from jq.
  block="$(printf '%s\n\n%s\n' "$GUIDE_HEAD" "$GUIDE_COLS")"$'\n'
  part=1; size="${#block}"
  printf '%s' "$block" > "$pdir/guide-$part.md"
  if [ -n "$ROWS" ]; then
    while IFS= read -r row; do
      b="${SIZES%% *}"; SIZES="${SIZES#* }"
      if [ $((size + b)) -gt "$GUIDE_PART_MAX" ]; then
        [ "$size" -gt "${#block}" ] || die "one row of the guide alone passes $GUIDE_PART_MAX bytes; it cannot be split without dropping files: ${row%% | *} |"
        part=$((part + 1)); size="${#block}"
        printf '%s' "$block" > "$pdir/guide-$part.md"
      fi
      printf '%s\n' "$row" >> "$pdir/guide-$part.md"; size=$((size + b))
    done < <(printf '%s\n' "$ROWS")
  fi
  warn "the full guide is in $part part(s): $pdir/guide-1.md to guide-$part.md, each at most $GUIDE_PART_MAX bytes"
  guide_rows counts
  printf '%s\n\n%s\n' "$GUIDE_HEAD" "$GUIDE_COLS"
  if [ -n "$ROWS" ]; then printf '%s\n' "$ROWS"; fi
}

# --- drop-stale ---------------------------------------------------------------
# On the owner's answer to L's stop: removes every commits entry whose id is
# not in <base>..HEAD — the one write to commits outside commit-add — and
# prints the ids removed. The branch's ids travel as data, never as program
# text. Old-style string entries are left as they are.
cmd_drop_stale() {
  feature="$1"
  [ $# -le 2 ] || die "usage: drop-stale <feature> [<base>]"
  valid_state "$feature"
  need_git_top
  RD="$(run_dir "$feature")"
  commits_ok "$sf"
  base="$(base_of "$sf" "${2:-}")"
  local gone
  git rev-list --first-parent "$base..HEAD" > "$RD/branch-ids.txt" || die "git rev-list could not read $base..HEAD"
  # shellcheck disable=SC2016 # a jq program: $b and $s are jq's
  gone="$(jqs --rawfile b "$RD/branch-ids.txt" '($b | split("\n")) as $on
    | [.commits[]? | objects | .sha | strings | select(. as $s | any($on[]; . == $s) | not)] | join(" ")' "$sf")"
  if [ -z "$gone" ]; then
    warn "every recorded commit is on the branch: nothing removed"
    return 0
  fi
  # shellcheck disable=SC2016 # a jq program: $b and $s are jq's
  state_write "$sf" '($b | split("\n")) as $on
    | .commits |= map(select(type != "object" or (.sha as $s | any($on[]; . == $s))))' \
    --rawfile b "$RD/branch-ids.txt"
  warn "removed the entries for commits not on the branch: $gone"
  # shellcheck disable=SC2086 # one id per line: split on purpose
  printf '%s\n' $gone
}

# --- commit-list --------------------------------------------------------------
# K's list: every first-parent commit in <base>..HEAD, oldest first, with its
# full message (indented, so it reads as data) and every file it touched; then
# every path still uncommitted. Each path is marked `-` inside the feature or
# `!` outside it; a path under the state directory is always outside, and is
# never listed as uncommitted. A commit with no file and no `Late: J` line
# stops K: refused, naming it.
cmd_commit_list() {
  feature="$1"
  [ $# -le 2 ] || die "usage: commit-list <feature> [<base>]"
  valid_state "$feature"
  need_git_top
  RD="$(run_dir "$feature")"
  base="$(base_of "$sf" "${2:-}")"
  feature_bounds "$sf"
  local list c msg line f rec p out roots='' r n=0 note
  while IFS= read -r r; do
    case "$r" in r:*) roots="$roots${roots:+, }'${r#r:}'" ;; esac
  done < <(printf '%s\n' "$ROOTS")
  [ -n "$roots" ] || roots="(none: every path outside the spec directory and tasks.md counts as outside)"
  out="codeRoots: $roots"$'\n'"Paths are marked '-' inside the feature (codeRoots, the spec directory, tasks.md) or '!' outside it; .gitignore and the constitution are inside only as an accepted pre-flight offer wrote them."$'\n'
  list="$(git rev-list --reverse --first-parent "$base..HEAD")" || die "git rev-list could not read $base..HEAD"
  for c in $list; do
    n=$((n + 1))
    msg="$(git log -1 --format=%B "$c")"
    commit_files "$c"
    note="J's record of a waved-through red"
    if [ "${#CF[@]}" -eq 0 ] && ! has_line "$msg" 'Late: J'; then
      # piece-commit's empty commit, for a piece whose tasks were committed
      # already, is shown once the run records it as a piece with no file.
      # shellcheck disable=SC2016 # a jq program: $c is jq's
      jq -e --arg c "$c" 'any(.commits[]? | objects; .sha == $c and .kind == "piece" and ((.files // []) | length) == 0)' "$sf" > /dev/null 2>&1 \
        || die "commit $c has no file and no 'Late: J' line: K cannot show it — this stops the run"
      note="the piece's tasks were committed already, and the piece changed no file"
    fi
    out="$out"$'\n'"commit $n: $c"$'\n'"  message:"$'\n'
    while IFS= read -r line; do out="$out    $line"$'\n'; done < <(printf '%s\n' "$msg")
    out="$out  files:"$'\n'
    if [ "${#CF[@]}" -eq 0 ]; then out="$out    (none: $note)"$'\n'; fi
    for f in ${CF[@]+"${CF[@]}"}; do
      path_ok "$f"
      mark_of "$f" "$c"
      out="$out    $MARK $f"$'\n'
    done
  done
  out="$out"$'\n'"uncommitted:"$'\n'
  status_to "$RD/k-status.nul"
  local m=0
  while IFS= read -r -d '' rec; do
    p="${rec:3}"; path_ok "$p"
    if in_state_dir "$p"; then continue; fi
    mark_of "$p"
    out="$out  $MARK $p"$'\n'; m=$((m + 1))
  done < "$RD/k-status.nul"
  if [ "$m" -eq 0 ]; then out="$out  (none)"$'\n'; fi
  printf '%s' "$out"
}

# --- remainder-commit -----------------------------------------------------------
# remainder-commit <feature> <message-file> [--kind other|constitution] — K's
# commits. Kind other, the default: every path git status lists, never one
# under the state directory, less the constitution when gates records its
# pre-flight offer accepted, for that takes its own commit. Kind
# constitution: that file alone, and only when the offer is recorded
# accepted. The message is the file's text, checked as the other commands
# check theirs. Every path is named, through the same NUL path file, and a
# remainder left empty makes no commit and says so: a commit from an empty
# path file would take whatever is already staged. Records the commit under
# its kind and prints its id.
# remainder-commit <feature> --list [--kind ...] — prints the paths, commits
# nothing.
# After K has completed (M and N), an untracked path outside codeRoots, the
# spec directory and tasks.md stops the commit, named, and nothing is
# committed: those phases commit and push with no list shown, so an untracked
# .env.local that git did not ignore reached the PR. Leaving such a path out
# instead would push a PR without a new file a fix needs, which N tested.
# --include-outside takes them, once the owner has seen the list. --list
# prints the paths it would take and names the others on stderr. K shows its
# list first and takes every path.
cmd_remainder_commit() {
  feature="${1:-}"; local mf="${2:-}" k=other rec p accepted=0 ph after_k=0 inc=0
  local use="usage: remainder-commit <feature> <message-file|--list> [--kind other|constitution] [--include-outside]"
  [ $# -ge 2 ] || die "$use"
  shift 2
  while [ $# -gt 0 ]; do
    case "$1" in
      --kind) [ $# -ge 2 ] || die "$use"; k="$2"; shift 2 ;;
      --include-outside) inc=1; shift ;;
      *) die "unknown option '$1' (only --kind and --include-outside)" ;;
    esac
  done
  [ -n "$mf" ] || die "$use"
  case "$k" in other|constitution) ;; *) die "unknown kind '$k': remainder-commit makes kind other or constitution" ;; esac
  valid_state "$feature"
  need_git_top
  RD="$(run_dir "$feature")"
  commits_ok "$sf"
  if [ "$mf" != --list ]; then msg_body "$mf"; fi
  if offer_accepted constitution; then accepted=1; fi
  if [ "$k" = constitution ] && [ "$accepted" -eq 0 ]; then
    die "gates.constitution records no accepted pre-flight offer ({accepted: true, hash: ...}): there is no constitution commit to make"
  fi
  ph="$(jqs '.current_phase // empty | strings' "$sf")" || die "could not read current_phase from $sf"
  if [ "$ph" != K ] && [ "$(jqs '[.completed_phases[]? | strings] | index("K") != null' "$sf")" = true ]; then
    after_k=1; feature_bounds "$sf"
  fi
  status_to "$RD/rest-status.nul"
  RP=(); OP=()
  while IFS= read -r -d '' rec; do
    p="${rec:3}"; path_ok "$p"
    if in_state_dir "$p"; then continue; fi
    if [ "$p" = "$CONSTITUTION" ]; then
      if [ "$k" = constitution ] || [ "$accepted" -eq 0 ]; then RP+=("$p"); fi
    elif [ "$k" = other ]; then
      if [ "$after_k" -eq 1 ] && [ "$inc" -eq 0 ] && [ "${rec:0:2}" = '??' ] && ! inside_feature "$p"; then
        OP+=("$p")
      else
        RP+=("$p")
      fi
    fi
  done < "$RD/rest-status.nul"
  if [ "$mf" = --list ]; then
    if [ "${#RP[@]}" -gt 0 ]; then printf '%s\n' "${RP[@]}"; fi
    for p in ${OP[@]+"${OP[@]}"}; do
      warn "not taken without --include-outside (untracked, outside codeRoots, the spec directory and tasks.md): $p"
    done
    return 0
  fi
  if [ "${#OP[@]}" -gt 0 ]; then
    die "phase $ph would commit and push untracked paths outside codeRoots, the spec directory and tasks.md, which no list has shown: $(printf '%s, ' "${OP[@]}" | sed 's/, $//'). Show them to the owner. If they belong to the feature, run this again with --include-outside; if not, delete them or add them to .gitignore. Nothing is committed"
  fi
  if [ "${#RP[@]}" -eq 0 ]; then
    warn "nothing is left uncommitted for a kind $k commit: no commit is made"
    return 0
  fi
  nul_file "$RD/rest-paths.nul" "${RP[@]}"
  commit_named "$RD/rest-paths.nul" "$mf"
  ( cmd_commit_add "$feature" --files-from "$RD/rest-paths.nul" "$k" "$SHA" "" "" ) \
    || die "commit $SHA is made but not recorded — record it with commit-add $feature --files-from $RD/rest-paths.nul $k $SHA '' ''"
  warn "committed the kind $k remainder as $SHA: ${#RP[@]} paths"
  printf '%s\n' "$SHA"
}

# j_record_msg <file> — J's empty record commit's message: the message read
# by msg_body, then its `Late: J` line. late-commit J --record commits it;
# show-message --record prints it. One writer, so the two cannot differ.
j_record_msg() { printf '%s\n\nLate: J\n' "$MSG" > "$1"; }

# show-message <feature> <message file> [--record] — prints the message
# exactly as a commit subcommand would commit it: the run's recorded
# trailers added by the same with_trailers path, the caller's file left
# alone. With --record, J's empty record commit as late-commit J --record
# makes it. K shows a message this way, so the owner's answer covers every
# line that leaves at L.
cmd_show_message() {
  feature="$1"
  case $# in
    2) ;;
    3) [ "$3" = --record ] || die "unknown option '$3' (only --record)" ;;
    *) die "usage: show-message <feature> <message-file> [--record]" ;;
  esac
  [ -n "$2" ] || die "usage: show-message <feature> <message-file> [--record]"
  valid_state "$feature"
  need_git_top
  RD="$(run_dir "$feature")"
  msg_body "$2"
  if [ "${3:-}" = --record ]; then
    SHOW_MSG="$(mktemp "$RD/show-record-msg.XXXXXX")" || die "could not make a temporary file in $RD"
    j_record_msg "$SHOW_MSG"
    with_trailers "$SHOW_MSG"
  else
    with_trailers "$2"
  fi
  cat -- "$MF"
}

# --- metrics ------------------------------------------------------------------
# .delivery-kit/runs/<feature>/pipeline-run.json, derived from the state file:
# phases with their timestamps and seconds, gates, the commits by kind, and
# the analyze iterations, and phaseI, from i-measure, as "Measuring phase I" in
# docs/phases.md says. Keys the orchestrator wrote itself are kept; derived keys
# are rewritten. Running it twice writes the same file. A phase whose end is
# earlier than its start, as a re-entered phase with no new end is, reads
# seconds null: phase-start keeps the old end, and a false number misleads. A
# phase with a stamp missing, or not a string, has no seconds key, even one the
# state file holds.
# shellcheck disable=SC2016 # a jq program: $m, $d and $s are jq's
METRICS_DEFS="$TIMING_DEFS"'
  def secs: try fromdateiso8601 catch null;
  def span($a; $b): ($a | secs) as $s | ($b | secs) as $e
    | if $s != null and $e != null and $e >= $s then $e - $s else null end;
  # One wait nobody measured makes a sum of waits unknown: it may be an hour.
  def waited($unknown): if $unknown then null else ([.[] | .seconds | numbers] | add // 0) end;
  def total: [.[] | .seconds | numbers] | if length > 0 then add else null end;
  def timing_of: . as $d
    | if (.timing | clocks_ok | not) then {status: "missing"} else
      (.timing.attempts | map(. + {seconds: span(.started; .ended)})) as $as
      | (.timing.waits | map(. + {seconds: span(.shown; .answered)})) as $ws
      | span(.timing.started; .timing.ended) as $all
      | [("G", "K", "L") | . as $p | select($d | unasked($p))] as $silent
      | ($silent + [$ws[] | select(.seconds == null) | .phase]) as $blind
      | ($as | map(. as $a | [$ws[] | select(.attempt == $a.id)] as $mine
          | ($mine | waited(any(.[]; .seconds == null) or (($silent | index($a.phase)) != null))) as $w
          | (.seconds != null and $w != null and .seconds < $w) as $over
          | (if $over then .over = true else . end)
          | .workSeconds = (if .seconds != null and $w != null and .seconds >= $w then .seconds - $w else null end))) as $as
      | ($ws | waited($blind != [])) as $owner
      | (if $all != null and $owner != null and $all >= $owner then $all - $owner else null end) as $net
      | span(.timing.started; $as[0].started) as $first
      | (if $all == null or $first == null or any($as[]; .seconds == null) then null
         else $all - $first - ($as | total) end) as $between
      | ([ (if (.timing.started | secs) == null then "the start of the run is not recorded" else empty end),
           (.completed_phases[] | . as $p | select($p != "DONE") | select(any($as[]; .phase == $p) | not)
             | "phase \(.) was finished, and no attempt of it is recorded"),
           ($as[] | select(.outcome != "running" and .seconds == null)
             | "attempt \(.id), phase \(.phase), \(if .outcome == "interrupted" then "was interrupted, so its end is" else "ends before it starts, so its length is" end) not known"),
           ($as[] | select(.over == true)
             | "attempt \(.id), phase \(.phase), is shorter than the waits in it: the clock moved"),
           ($ws[] | select(.outcome != "open" and .seconds == null)
             | "question \(.id), \(if .phase == null then "between phases" else "at phase \(.phase)" end), \(if .outcome == "interrupted" then "has no answer time" else "has an answer time before it was shown" end)"),
           ($silent[] | "phase \(.) holds the answer of the owner, and no question was recorded there"),
           (if $all == null and ((.timing.started | secs) != null) and ((.timing.ended | secs) != null)
               then "the clock moved back: the run ends before it starts" else empty end),
           (if $all != null and $owner != null and $net == null
               then "the clock moved: the waits are longer than the run" else empty end),
           (if $between != null and $between < 0
               then "the clock moved: the phases are longer than the run" else empty end) ]) as $gaps
      | {status: "recorded",
         started: .timing.started, startedFrom: .timing.startedFrom, ended: .timing.ended,
         elapsedSeconds: $all,
         beforeFirstPhaseSeconds: $first,
         betweenPhasesSeconds: (if $between != null and $between >= 0 then $between else null end),
         ownerWaitSeconds: $owner,
         elapsedWithoutWaitsSeconds: $net,
         workSeconds: ([$as[] | .workSeconds | numbers] | if length > 0 then add else null end),
         phases: ([$as[] | .phase] | reduce .[] as $p ({}; .[$p] = 0)
           | with_entries(.key as $p | .value = (
               [$as[] | select(.phase == $p)] as $mine
               | {attempts: ($mine | length),
                  interrupted: ([$mine[] | select(.outcome == "interrupted")] | length),
                  seconds: ($mine | total),
                  ownerWaitSeconds: ([$ws[] | select(.phase == $p)] | waited(($blind | index($p)) != null)),
                  workSeconds: ([$mine[] | .workSeconds | numbers] | if length > 0 then add else null end)}))),
         coverage: (if $gaps == [] then "whole" else "partial" end),
         gaps: $gaps, attempts: ($as | map(del(.over))), waits: $ws}
      end;
  def phase_i($ps; $ls):
    (.measurements.i? // null) as $i
    | if ($i | type) != "object" then {status: "missing"} else
      ($ps | map(. as $p | {key: $p, value: (($i.parts[$p] // {status: "missing"}) as $r
          | {status: $r.status}
            + (if $r.reason then {reason: $r.reason} else {} end)
            + {seconds: (if $r.status == "done" then $r.seconds else null end)})})
       | from_entries) as $parts
      | {status: "measured",
         parts: $parts,
         findings: (if ($i.findings.status? // "") == "read" then
             {status: "read",
              byLens: ($ls | map(. as $l | {key: $l, value:
                  ($i.findings.byLens[$l] // (if $parts[$l].status == "done"
                    then {CRITICAL: 0, HIGH: 0, MEDIUM: 0, LOW: 0, fixed: 0, deferred: 0, declined: 0}
                    else null end))}) | from_entries),
              unreadableLines: ($i.findings.unreadableLines // 0),
              unreadable: ($i.findings.unreadable // [])}
           else {status: "missing"} end),
         accountedSeconds: (if ([$parts[] | .status] | all(. == "done" or . == "skipped")) then
             ([$ls[] as $l | $parts[$l] | select(.status == "done") | .seconds] | max)
             + ($parts.fixes.seconds // 0) + ($parts.recheck.seconds // 0)
           else null end),
         earlier: ($i.earlier // [])}
      end;'
# shellcheck disable=SC2016 # a jq program: its $ names are jq's
METRICS_JQ="$METRICS_DEFS"'
  ($m | if length > 0 then .[0] else {} end) + {
    phaseI: phase_i(($iparts | split(" ")); ($ilenses | split(" "))),
    timing: (try timing_of catch {status: "missing"}),
    feature,
    current_phase,
    completed_phases,
    phases: ((.timestamps // {}) | with_entries(.value |= (
      if type == "object" and (.started | type) == "string" and (.done | type) == "string"
      then (.done | secs) as $d | (.started | secs) as $s
           | . + {seconds: (if $d != null and $s != null and $d >= $s then $d - $s else null end)}
      elif type == "object" then del(.seconds)
      else . end))),
    gates: (.gates // {}),
    commits: {
      total: ((.commits // []) | length),
      by_kind: ((.commits // []) | map(if type == "object" then (.kind // "unknown" | tostring) else "old-style" end)
                | group_by(.) | map({key: .[0], value: length}) | from_entries)
    },
    analyze_iterations: ((.analyze_changelog // []) | length)
  }'

cmd_metrics() {
  feature="$1"
  [ $# -eq 1 ] || die "usage: metrics <feature>"
  valid_state "$feature"
  metrics_write "$feature" "$sf"
  printf '%s\n' "$MF_PATH"
}

# metrics_write <feature> <state file> — writes the run file, through a
# temporary file of this write's own, and sets MF_PATH to it. init runs it
# too, so the file exists from the run's first moment and never depends on
# the orchestrator remembering to make it.
metrics_write() {
  local mf tmp
  commits_ok "$2"
  mf="$(run_dir "$1")/pipeline-run.json"
  MF_PATH="$mf"
  if [ -f "$mf" ]; then
    [ "$(jqs -s 'length == 1 and (.[0] | type) == "object"' "$mf" 2>/dev/null)" = true ] \
      || die "$mf is not one JSON object — not overwriting it"
    tmp="$(mktemp "$mf.XXXXXX")" || die "could not make a temporary file beside $mf — it is unchanged"
    jq ${JQB:+"$JQB"} --slurpfile m "$mf" --arg iparts "$I_PARTS" --arg ilenses "$I_LENSES" "$METRICS_JQ" "$2" > "$tmp" || { rm -f "$tmp"; die "metrics: the write failed — $mf is unchanged"; }
  else
    tmp="$(mktemp "$mf.XXXXXX")" || die "could not make a temporary file beside $mf"
    jq ${JQB:+"$JQB"} --argjson m '[]' --arg iparts "$I_PARTS" --arg ilenses "$I_LENSES" "$METRICS_JQ" "$2" > "$tmp" || { rm -f "$tmp"; die "metrics: the write failed"; }
  fi
  mv "$tmp" "$mf"
}

# --- i-measure ----------------------------------------------------------------
# i-measure <feature> dispatch | start <part> | done <part> [--seconds <n>]
# | skip <part> <reason> | unmeasured <part> | unmeasured findings | findings —
# phase I's times and counts, in measurements.i, for metrics to show. See
# "Measuring phase I" in docs/phases.md. The orchestrator calls it: it alone sees
# every lens return. A result is never overwritten in silence: a new record moves
# it to earlier, and a second done is refused. phase-done I refuses a part with no
# record (i_gate), so the numbers cannot depend on memory.
I_PARTS='contract security tests bugs simplify fixes recheck'
I_LENSES='contract security tests bugs simplify'
# What a rule may leave out. The skill: no other lens is ever skipped.
I_SKIPPABLE='bugs simplify fixes recheck'
# A finding is a line or two. Far past any real round, and it keeps a file that is
# not one of these out of the state file.
I_FINDINGS_MAX=262144
# The jq that says a part holds a result: a number, or a rule that left it out. A
# part only started, or missing, holds none.
# shellcheck disable=SC2016 # a jq program: its $ names are jq's
I_HOLDS='def holds: (.status? // "") as $s | $s == "done" or $s == "skipped";'
# The jq that drops a findings record, at the level of measurements.i, and keeps it
# under earlier when it was read.
I_KEEP_FINDINGS='(if .findings.status? == "read" then .earlier = ((.earlier // []) + [{part: "findings"} + .findings]) else . end) | del(.findings)'

# i_reason_ok <reason> — 1 to 40 of a to z, digits and dash. LC_ALL for the
# range, so that a locale cannot widen it.
i_reason_ok() {
  local LC_ALL=C
  case "$1" in ''|*[!a-z0-9-]*) return 1 ;; esac
  [ "${#1}" -le 40 ]
}

# i_held <state file> <parts, space-separated> — prints those that hold a result.
# shellcheck disable=SC2016 # jq programs: their $ names are jq's
i_held() {
  jqs --arg l "$2" "$I_HOLDS"' (.measurements.i.parts // {}) as $h | ($l | split(" "))[] | select($h[.] | holds)' "$1" \
    || die "could not read measurements.i from the state file"
}

# i_kept <parts, whitespace-separated> — says what i_put or dispatch moved.
i_kept() {
  local p
  for p in $1; do printf '%s: the earlier record is kept\n' "$p"; done
}

# i_put <state file> <part> <record as JSON> — writes the record to the part, and
# keeps a result it replaces. The caller holds the lock.
# shellcheck disable=SC2016 # jq programs: their $ names are jq's
i_put() {
  local sf="$1" part="$2" rec="$3" moved
  moved="$(i_held "$sf" "$part")"
  state_write "$sf" "$I_HOLDS"' .measurements.i |= ((. // {})
      | (if (.parts[$p] | holds) then .earlier = ((.earlier // []) + [{part: $p} + .parts[$p]]) else . end)
      | .parts[$p] = $r)' --arg p "$part" --argjson r "$rec"
  i_kept "$moved"
}

# i_dispatch <state file> <epoch> — one round begins, in one write: each result and
# a findings read move to earlier, the five lenses start, and the fixes, the recheck
# and the findings are asked for afresh.
# shellcheck disable=SC2016 # jq programs: their $ names are jq's
i_dispatch() {
  local sf="$1" moved had
  moved="$(i_held "$sf" "$I_PARTS")"
  had="$(i_had "$sf")"
  state_write "$sf" "$I_HOLDS"' .measurements.i |= ((. // {})
      | reduce ($all | split(" "))[] as $p (.;
          (if (.parts[$p] | holds) then .earlier = ((.earlier // []) + [{part: $p} + .parts[$p]]) else . end)
          | del(.parts[$p]))
      | '"$I_KEEP_FINDINGS"'
      | reduce ($l | split(" "))[] as $p (.; .parts[$p] = {status: "started", started: $t}))' \
    --arg all "$I_PARTS" --arg l "$I_LENSES" --argjson t "$2"
  i_kept "$moved"
  [ "$had" != read ] || i_kept findings
}

# i_had <state file> — the findings record's status, or nothing.
i_had() {
  jqs '.measurements.i.findings.status? // ""' "$1" || die "could not read measurements.i from the state file"
}

# i_set_findings <state file> <record as JSON> — writes it, and keeps a read it replaces.
i_set_findings() {
  local had
  had="$(i_had "$1")"
  state_write "$1" ".measurements.i |= ((. // {}) | $I_KEEP_FINDINGS | .findings = \$f)" --argjson f "$2"
  [ "$had" != read ] || i_kept findings
}

# i_findings_read <feature> — counts findings-I.txt into I_READ, as JSON, each lens
# with a line by severity and outcome. Before the lock: this is the one slow read.
# The finding is free text between the file:line and the outcome, so a bar in it
# does no harm, and it never leaves the file. A line that does not read is counted
# and named by number, at most the first 100 of them. A link is refused: the name
# is fixed, and the run writes to it.
I_READ=''
i_findings_read() {
  local file
  file="$(run_dir "$1")/findings-I.txt"
  if [ -L "$file" ] || [ ! -f "$file" ] || [ ! -r "$file" ]; then
    die "findings-I.txt is not a readable file in the run directory"
  fi
  [ "$(( $(wc -c < "$file") ))" -le "$I_FINDINGS_MAX" ] || die "findings-I.txt is over $I_FINDINGS_MAX bytes"
  I_READ="$(LC_ALL=C awk -v lenses="$I_LENSES" '
    BEGIN {
      nl = split(lenses, L, " ")
      ns = split("CRITICAL HIGH MEDIUM LOW", S, " ")
      no = split("fixed deferred declined", O, " ")
      for (i = 1; i <= nl; i++) isl[L[i]] = 1
      for (i = 1; i <= ns; i++) iss[S[i]] = 1
      for (i = 1; i <= no; i++) iso[O[i]] = 1
    }
    {
      sub(/[ \t\r]+$/, "")
      if ($0 ~ /^[ \t]*$/ || $0 ~ /^[ \t]*#/) next
      n = split($0, a, " [|] ")
      if (n < 5 || !(a[1] in iss) || !(a[2] in isl) || !(a[n] in iso)) {
        if (++nbad <= 100) { bad = bad sep NR; sep = "," }
        next
      }
      seen[a[2]] = 1
      c[a[2], a[1]]++
      c[a[2], a[n]]++
      read++
    }
    END {
      printf "{\"status\":\"read\",\"lines\":%d,\"byLens\":{", read
      for (i = 1; i <= nl; i++) {
        if (!(L[i] in seen)) continue
        printf "%s\"%s\":{", s2, L[i]
        s2 = ","
        for (j = 1; j <= ns; j++) printf "%s\"%s\":%d", (j > 1 ? "," : ""), S[j], c[L[i], S[j]]
        for (j = 1; j <= no; j++) printf ",\"%s\":%d", O[j], c[L[i], O[j]]
        printf "}"
      }
      printf "},\"unreadableLines\":%d,\"unreadable\":[%s]}\n", nbad, bad
    }' "$file")" || die "findings-I.txt could not be read"
}

# shellcheck disable=SC2016 # jq programs: their $ names are jq's
cmd_i_measure() {
  feature="$1"
  shift
  local verb="${1:-}" part="${2:-}" reason="${3:-}" sf st val t secs='' elapsed
  local usage='usage: i-measure <feature> dispatch | start <part> | done <part> [--seconds <n>] | skip <part> <reason> | unmeasured <part> | unmeasured findings | findings'
  case "$verb" in
    dispatch|findings) [ $# -eq 1 ] || die "$usage" ;;
    start|unmeasured) [ $# -eq 2 ] || die "$usage" ;;
    done)
      if [ $# -eq 4 ] && [ "$3" = --seconds ]; then
        secs="$4"
        case "$secs" in ''|*[!0-9]*) die "--seconds takes a whole number" ;; esac
        [ "${#secs}" -le 10 ] || die "--seconds takes a whole number of at most 10 digits"
        secs=$((10#$secs))
      else
        [ $# -eq 2 ] || die "$usage"
      fi ;;
    skip) [ $# -eq 3 ] || die "$usage" ;;
    *) die "$usage" ;;
  esac
  if [ $# -ge 2 ] && [ "$verb $part" != 'unmeasured findings' ] && ! word_in "$part" "$I_PARTS"; then
    shown val "$part"
    die "'$val' is not a part: $I_PARTS"
  fi
  if [ "$verb" = skip ]; then
    word_in "$part" "$I_SKIPPABLE" || die "$part is never skipped: no rule leaves it out. Use unmeasured $part if it has no number"
    i_reason_ok "$reason" || die "a reason is 1 to 40 of a to z, digits and dash"
  fi
  valid_state "$feature"
  case "$verb" in
    findings) i_findings_read "$feature" ;;
    # The run writes to this name next, with a file tool that would follow a link.
    dispatch) [ ! -L "$(run_dir "$feature")/findings-I.txt" ] || die "findings-I.txt is a link: remove it from the run directory" ;;
  esac
  state_lock "$sf"
  t="$(date +%s)"
  case "$verb" in
    dispatch)
      i_dispatch "$sf" "$t"
      printf 'dispatched\n' ;;
    start)
      i_put "$sf" "$part" "{\"status\":\"started\",\"started\":$t}"
      printf '%s: started\n' "$part" ;;
    done)
      val="$(jqs --arg p "$part" '.measurements.i.parts[$p] | "\(.status? // "none") \(.seconds? // .started? // "")"' "$sf")" \
        || die "could not read measurements.i from the state file"
      st="${val%% *}"
      val="${val#* }"
      case "$st" in
        done|started) case "$val" in ''|*[!0-9]*) die "the record of $part is not a number: use unmeasured $part" ;; esac ;;
        *) die "no start is recorded for $part: run i-measure $feature start $part, or unmeasured $part" ;;
      esac
      [ "$st" = started ] || die "$part is already recorded: $val s"
      elapsed=$((t - val))
      [ "$elapsed" -ge 0 ] || die "the clock moved back since $part started: use unmeasured $part"
      if [ -z "$secs" ]; then secs="$elapsed"; fi
      [ "$secs" -le "$elapsed" ] || die "--seconds $secs is more than the $elapsed s since $part started"
      state_write "$sf" '.measurements.i.parts[$p] += {status: "done", seconds: $s}' --arg p "$part" --argjson s "$secs"
      printf '%s: %s s\n' "$part" "$secs" ;;
    skip)
      i_put "$sf" "$part" "{\"status\":\"skipped\",\"reason\":\"$reason\"}"
      printf '%s: skipped, %s\n' "$part" "$reason" ;;
    unmeasured)
      if [ "$part" = findings ]; then
        i_set_findings "$sf" '{"status":"missing"}'
      else
        i_put "$sf" "$part" '{"status":"missing"}'
      fi
      printf '%s: missing\n' "$part" ;;
    findings)
      i_set_findings "$sf" "$I_READ"
      jqs -n --argjson f "$I_READ" '"findings: \($f.lines) lines read, \($f.unreadableLines) unreadable", "unreadable line: \($f.unreadable[])"'
      printf '\n' ;;
  esac
  state_unlock
}

# i_gate <state file> <feature> — phase-done I refuses a part with no finished
# record, and findings not read, or read with a line that does not read. Past it:
# a phase I an older pipeline completed, with no measure at all. The caller holds
# the lock.
# shellcheck disable=SC2016 # a jq program: its $ names are jq's
i_gate() {
  local gap
  gap="$(jqs --arg l "$I_PARTS" 'if ((.completed_phases // []) | index("I")) != null and .measurements.i == null then "" else
      ([($l | split(" "))[] as $p
        | select((.measurements.i.parts[$p].status? // "") as $s | ($s == "done" or $s == "skipped" or $s == "missing") | not)
        | $p] | join(" ")) as $a
      | (.measurements.i.findings? // {}) as $f
      | (if $a != "" then " no finished record for: \($a);" else "" end)
        + (if $f.status == "missing" then ""
           elif $f.status != "read" then " the findings are not read;"
           elif ($f.unreadableLines // 0) > 0 then " \($f.unreadableLines) lines of findings-I.txt do not read;"
           else "" end)
    end' "$1")" || die "could not read measurements.i from the state file"
  [ -z "$gap" ] || die "phase I is not measured:$gap use progress.sh i-measure $2, as \"Measuring phase I\" in docs/phases.md says"
}

# --- state-set ----------------------------------------------------------------
# state-set <feature> <key> [<sub-key>] <json> | --json-file <path> — the whole-key write for the
# keys no other subcommand writes: gates, artifacts, measurements and config
# (objects), analyze_changelog (a list), test_baseline and last_task
# (strings). With a sub-key, only that member of the object is replaced. The
# value travels as data (--argjson, or --slurpfile for --json-file, whose
# value can pass an argument's size limit); the write goes to a temp file, is
# validated there, and only then replaces the state file. Every other key —
# commits, the phase alphabet, the feature's identity — has its own command
# or is never written, and is refused. Once H has begun, test_baseline is
# changed only with --recover-baseline, last: a second F.5 would record the
# feature's own failures as older than it.
STATE_SET_KEYS=" gates artifacts measurements config analyze_changelog test_baseline last_task "
cmd_state_set() {
  feature="$1"; local key="${2:-}" sub='' json='' file='' file_s='' want
  local usage='usage: state-set <feature> <key> [<sub-key>] <json> | --json-file <path>' recover=false
  if [ $# -gt 1 ] && [ "${!#}" = --recover-baseline ]; then
    [ "$key" = test_baseline ] || die "--recover-baseline goes with test_baseline alone"
    recover=true; set -- "${@:1:$#-1}"
  fi
  case $# in
    3) [ "$3" != --json-file ] || die "$usage"
       json="$3" ;;
    4) if [ "$3" = --json-file ]; then
         file="$4"; [ -n "$file" ] || die "$usage"
       else
         [ "$4" != --json-file ] || die "$usage"
         sub="$3"; json="$4"; [ -n "$sub" ] || die "the sub-key is empty"
       fi ;;
    5) [ "$4" = --json-file ] || die "$usage"
       sub="$3"; file="$5"; [ -n "$file" ] || die "$usage"
       [ -n "$sub" ] || die "the sub-key is empty" ;;
    *) die "$usage" ;;
  esac
  word_in "$key" "$STATE_SET_KEYS" || die "state-set does not write '$key' (it writes:${STATE_SET_KEYS% })"
  case "$key" in
    analyze_changelog) want=array ;;
    test_baseline|last_task) want=string ;;
    *) want=object ;;
  esac
  if [ -n "$sub" ] && [ "$want" != object ]; then die "'$key' holds a $want, which has no sub-keys"; fi
  # --json-file: a value from a tracked file reaches this script with no shell
  # reading it. A redirect, so a leading dash is a path, after the checks, so a
  # failed redirect cannot print a raw one. jq's stderr is dropped, before the
  # file is opened: a parse error can quote the file, and the shell's own error
  # names the path. A refusal prints the path through shown. From there on the
  # value passes the inline form's checks.
  # The file form's value never travels as an argument: a verbose suite's
  # test_baseline passes Linux's 128 KiB an argument, and Windows' whole
  # command line is far smaller. Its type is read from jq's stdin, and the
  # writes read it with --slurpfile from a copy in the run directory, so its
  # size is limited only by memory. VARGS and VPRE bind $v for each jq
  # program below, in either form.
  local vt
  if [ -n "$file" ]; then
    shown file_s "$file"
    { [ -f "$file" ] && [ -r "$file" ]; } || die "no readable file at $file_s"
    json="$(jq ${JQB:+"$JQB"} -c -s 'if length == 1 then .[0] else error("not one document") end' 2>/dev/null < "$file")" \
      || die "$file_s does not hold one JSON document"
    vt="$(printf '%s\n' "$json" | jqs type)" || die "$file_s does not hold one JSON document"
  else
    # jq takes the value only when it is one JSON document, so its type is the proof.
    # shellcheck disable=SC2016 # a jq program: its $ names are jq's
    vt="$(jqs -n --argjson v "$json" '$v | type' 2>/dev/null)" || die "the value is not one valid JSON document: $json"
  fi
  if [ -z "$sub" ]; then
    [ "$vt" = "$want" ] || die "'$key' must be a JSON $want"
  fi
  sf="$(cmd_validate "$feature")"
  local -a VARGS
  local VPRE=''
  if [ -n "$file" ]; then
    STATE_VAL="$(mktemp "${sf%/*}/state-set-value.XXXXXX")" || die "could not make a temporary file beside $sf — the state file is unchanged"
    printf '%s\n' "$json" > "$STATE_VAL" || die "could not write $STATE_VAL — the state file is unchanged"
    VARGS=(--slurpfile vs "$STATE_VAL")
    # shellcheck disable=SC2016 # a jq program: its $ names are jq's
    VPRE='$vs[0] as $v | '
  else
    VARGS=(--argjson v "$json")
  fi
  # gates.pending belongs to ask-later and answer: a sub-key write could
  # forge or drop a question, and a whole-gates write could wipe the queue.
  # The comparison and the write are made under one hold of the lock.
  state_lock "$sf"
  # A blank baseline reads as none, and would send the run back to F.5 for ever.
  # shellcheck disable=SC2016 # a jq program: its $ names are jq's
  if [ "$key" = test_baseline ] && ! jq -n -e "${VARGS[@]}" "$VPRE"'$v | test("[^[:space:]]")' > /dev/null; then
    die "a blank test_baseline says nothing: for a suite that printed nothing, record its exit status, as \"exit 1, no output\""
  fi
  if [ "$key" = test_baseline ] && [ "$recover" = false ]; then
    # shellcheck disable=SC2016 # a jq program: its $ names are jq's
    jq -e "${VARGS[@]}" "$VPRE"'.test_baseline == $v or (('"$H_BEGUN_JQ"') | not)' "$sf" > /dev/null \
      || die "H has begun, so test_baseline is kept as it is: a result taken now holds this feature's own failures. Go on with the recorded one. To record a result of the files as they were before the feature, add --recover-baseline"
  fi
  if [ "$key" = gates ]; then
    [ "$sub" != pending ] || die "gates.pending is written only by ask-later and answer"
    if [ -z "$sub" ]; then
      # shellcheck disable=SC2016 # a jq program: its $ names are jq's
      jq -e "${VARGS[@]}" "$VPRE"'((.gates | has("pending")) == ($v | has("pending"))) and (.gates.pending == $v.pending)' "$sf" > /dev/null \
        || die "a whole-gates write must keep gates.pending as it is: it is written only by ask-later and answer"
    fi
    # How the owner reviews the pieces is consent to commits: once there, no
    # write drops or changes it, and only review-mode says that it was typed.
    if [ -z "$sub" ] || [ "$sub" = G ]; then
      # shellcheck disable=SC2016 # a jq program: its $ names are jq's
      jq -e --arg s "$sub" "${VARGS[@]}" "$VPRE"'def m: if type == "object" then [.reviewMode, .reviewModeFrom] else [null, null] end;
          (.gates.G | m) as $o | ((if $s == "" then $v.G else $v end) | m) as $n
          | $o[1] == $n[1] and (($o[0] != "commits" and $o[0] != "pauses") or $o[0] == $n[0])' "$sf" > /dev/null \
        || die "this write would drop or change gates.G.reviewMode, or where it came from: keep both as they are recorded. Only the owner's answer at G or --review-mode sets them, once"
    fi
  fi
  # measurements.i belongs to i-measure: a write here could forge a passing record
  # past phase-done I, or drop a recorded number in silence.
  if [ "$key" = measurements ]; then
    [ "$sub" != i ] || die "measurements.i is written only by i-measure"
    if [ -z "$sub" ]; then
      # shellcheck disable=SC2016 # a jq program: its $ names are jq's
      jq -e "${VARGS[@]}" "$VPRE"'.measurements.i == $v.i' "$sf" > /dev/null \
        || die "a whole-measurements write must keep measurements.i as it is: it is written only by i-measure"
    fi
  fi
  if [ -n "$sub" ]; then
    # shellcheck disable=SC2016 # a jq program: its $ names are jq's
    state_write "$sf" "$VPRE"'.[$k] = ((.[$k] // {}) | if type == "object" then .[$s] = $v else error("not an object") end)' \
      --arg k "$key" --arg s "$sub" "${VARGS[@]}"
  else
    # shellcheck disable=SC2016 # a jq program: its $ names are jq's
    state_write "$sf" "$VPRE"'.[$k] = $v' --arg k "$key" "${VARGS[@]}"
  fi
  if [ -n "$STATE_VAL" ]; then rm -f "$STATE_VAL"; STATE_VAL=''; fi
}

# --- questions that wait ------------------------------------------------------
# ask-later, pending, answer and pending-check keep the run's waiting
# questions in gates.pending. A question whose answer changes nothing the
# run does before its next stop waits there, and every open one is asked at
# the next stop — at the latest before L pushes, where pending-check stops
# the run while one is open, under --auto too. An entry is open exactly when
# it has no "answer" key. An answered entry stays as the record: it is never
# asked again, and its answer is never replaced. Only these commands write
# gates.pending; state-set refuses to.

# text_file <file> <what> — the file's text, in TEXT. It must exist, be
# readable, hold no control character but tab and line feed (counted from
# the bytes, so a CR is refused on every system, and an ESC sequence cannot
# reach the owner's terminal through pending), and not be blank.
#
# The file is read ONCE, into a copy every check reads, so nothing can swap
# it between the checks and the read. At most 16384 bytes: the text travels
# as one argument to jq, and Windows refuses an argument list past 32 KB.
# Characters a terminal can act on, or that can make a question read as
# something else, are refused too: the list is HIDDEN_CHARS, in
# hidden-chars.sh, which trailer-check.sh reads as well.
text_file() {
  local size
  if [ ! -f "$1" ] || [ ! -r "$1" ]; then die "the $2 file does not exist or cannot be read: $1"; fi
  TEXT_COPY="$(mktemp)" || die "could not make a temporary file to read the $2 file"
  cat -- "$1" > "$TEXT_COPY" || die "the $2 file could not be read: $1"
  size="$(wc -c < "$TEXT_COPY")"; size=$((size + 0))
  [ "$size" -le 16384 ] || die "the $2 file $1 is longer than 16384 bytes ($size)"
  if [ "$(LC_ALL=C tr -cd '\000-\010\013-\037\177' < "$TEXT_COPY" | wc -c)" -ne 0 ]; then
    die "the $2 file $1 holds a control character: only tab and line feed are allowed"
  fi
  TEXT="$(cat -- "$TEXT_COPY")"
  rm -f "$TEXT_COPY"; TEXT_COPY=''
  [[ $TEXT == *[![:space:]]* ]] || die "the $2 file $1 is empty"
  # shellcheck disable=SC2016 # a jq program: its $ names are jq's
  [ "$(jqs -n --arg t "$TEXT" '$t | test("'"$HIDDEN_CHARS"'")')" = false ] \
    || die "the $2 file $1 holds a character that can disguise text in a terminal (a C1 control, a bidi, invisible or zero-width character, a variation selector, a tag character, or a byte-order mark)"
}

# pending_ok <state file> — dies unless gates is an object and gates.pending
# is absent or a list of entries, each an object with a string id, phase and
# question, and a non-blank string answer when it has one; every id is P<n>
# and appears once. Presence is tested, never
# defaulted: a pending of false or null is a queue that cannot be read, and
# such a queue is never read as empty.
PENDING_OK_JQ='if (.gates | type) != "object" then "bad" elif (.gates | has("pending") | not) then "ok" elif (.gates.pending | type) == "array" and all(.gates.pending[]; type == "object" and (.id | type) == "string" and (.id | test("^P[1-9][0-9]*$")) and (.phase | type) == "string" and (.question | type) == "string" and ((has("answer") | not) or ((.answer | type) == "string" and (.answer | test("[^[:space:]]"))))) and ([.gates.pending[].id] | length) == ([.gates.pending[].id] | unique | length) then "ok" else "bad" end'
pending_ok() {
  local v
  v="$(jqs "$PENDING_OK_JQ" "$1")" || die "$1 could not be read for gates.pending"
  [ "$v" = ok ] || die "$1: gates.pending is not a list of questions (each an object with a string id, phase and question)"
}

# ask-later <feature> <phase> <question file> — queues the question and
# prints its id. The same text from the same phase is queued once: a
# re-entered phase gets the existing id back, answered or not.
cmd_ask_later() {
  feature="$1"; local phase="${2:-}" qf="${3:-}" qtext id n
  [ $# -eq 3 ] || die "usage: ask-later <feature> <phase> <question-file>"
  case "$phase" in *[[:space:]]*|'') die "unknown phase '$phase'" ;; esac
  if ! phase_known "$phase" || [ "$phase" = DONE ]; then die "unknown phase '$phase'"; fi
  # pending-check runs before L pushes, and nothing after L checks again: a
  # question raised at M, N, N.5 or O would never meet it.
  case "$phase" in M|N|N.5|O) die "after L, a question cannot wait: phase $phase stops the run to ask it now" ;; esac
  valid_state "$feature"
  text_file "$qf" question; qtext="$TEXT"
  # Held from the first read to the write: two calls at once never mint one
  # id twice, nor lose a question.
  state_lock "$sf"
  pending_ok "$sf"
  # shellcheck disable=SC2016 # a jq program: its $ names are jq's
  id="$(jqs --arg p "$phase" --arg q "$qtext" '[(.gates.pending? // [])[] | select(.phase == $p and .question == $q) | .id][0] // ""' "$sf")" \
    || die "$sf could not be read for gates.pending"
  if [ -n "$id" ]; then
    warn "that question is already queued as $id: it is not queued again"
    printf '%s\n' "$id"; return 0
  fi
  # One past the highest id, never the count: an entry removed by hand
  # would otherwise make the next id one that is already taken.
  n="$(jqs '[(.gates.pending? // [])[].id | ltrimstr("P") | tonumber] | max // 0' "$sf")" || die "$sf could not be read for gates.pending"
  id="P$((n + 1))"
  # shellcheck disable=SC2016 # a jq program: its $ names are jq's
  state_write "$sf" '.gates.pending = ((.gates.pending // []) + [{id: $id, phase: $p, question: $q, askedAt: $at}])' \
    --arg id "$id" --arg p "$phase" --arg q "$qtext" --arg at "$(now)"
  printf '%s\n' "$id"
}

# pending <feature> — every open question, ready to show at a stop: a line
# "<id> (raised at <phase>, <time>):", the question, then a blank line.
# Prints nothing when none is open.
cmd_pending() {
  feature="$1"; local out
  [ $# -eq 1 ] || die "usage: pending <feature>"
  valid_state "$feature"
  pending_ok "$sf"
  out="$(jqs '[(.gates.pending? // [])[] | select(has("answer") | not) | "\(.id) (raised at \(.phase), \(.askedAt // "time not recorded")):\n\(.question)\n"] | join("\n")' "$sf")" \
    || die "$sf could not be read for gates.pending"
  if [ -n "$out" ]; then printf '%s\n' "$out"; fi
}

# answer <feature> <id> <answer file> — records the owner's answer to an
# open question and prints its id. An answer stands: a second one is refused.
cmd_answer() {
  feature="$1"; local id="${2:-}" af="${3:-}" atext st
  [ $# -eq 3 ] || die "usage: answer <feature> <id> <answer-file>"
  case "$id" in P[1-9]|P[1-9]*[0-9]) ;; *) die "'$id' is not a question id (P1, P2, ...)" ;; esac
  case "${id#P}" in *[!0-9]*) die "'$id' is not a question id (P1, P2, ...)" ;; esac
  valid_state "$feature"
  state_lock "$sf"
  pending_ok "$sf"
  # shellcheck disable=SC2016 # a jq program: its $ names are jq's
  st="$(jqs --arg id "$id" '[(.gates.pending? // [])[] | select(.id == $id)] | if length == 0 then "none" elif length > 1 then "many" elif (.[0] | has("answer")) then "answered" else "open" end' "$sf")" \
    || die "$sf could not be read for gates.pending"
  case "$st" in
    open) ;;
    none) die "no question $id is queued" ;;
    answered) die "$id is already answered: an answer stands and is never replaced" ;;
    many) die "$sf: gates.pending holds $id more than once — no answer is recorded" ;;
    *) die "$sf could not be read for $id" ;;
  esac
  text_file "$af" answer; atext="$TEXT"
  # shellcheck disable=SC2016 # a jq program: its $ names are jq's
  state_write "$sf" '.gates.pending |= map(if .id == $id then . + {answer: $a, answeredAt: $at} else . end)' \
    --arg id "$id" --arg a "$atext" --arg at "$(now)"
  printf '%s\n' "$id"
}

# pending-check <feature> — exit 0, printing nothing, when no question is
# open; exit 1 naming the open ids when one is, and on a queue it cannot
# read. Run before L pushes: an open question stops the run there, and
# --auto does not collapse that stop.
cmd_pending_check() {
  feature="$1"; local open n
  [ $# -eq 1 ] || die "usage: pending-check <feature>"
  valid_state "$feature"
  pending_ok "$sf"
  n="$(jqs '[(.gates.pending? // [])[] | select(has("answer") | not)] | length' "$sf")" \
    || die "$sf could not be read for gates.pending"
  case "$n" in ''|*[!0-9]*) die "$sf could not be read for gates.pending" ;; esac
  [ "$n" -eq 0 ] && return 0
  open="$(jqs '[(.gates.pending? // [])[] | select(has("answer") | not) | .id] | join(" ")' "$sf")" || open='(unreadable ids)'
  die "waiting questions are still open: $open — ask them, and record each answer, before anything leaves the machine"
}

# --- suite results ------------------------------------------------------------
# suite-key, suite-record and suite-lookup keep a full run of testCommand
# per exact set of files, so J, N and a later run's F.5 can cite a GREEN
# result on files that command already passed on instead of spending the run
# again. config.suiteReuse says what else the key covers:
#   commit    (the default) the files, AND git's state around them: HEAD's
#             commit id, and each tracked path's index mode and object id,
#             so a staged change, a commit, an amended message or HEAD
#             moved is a change. A suite that reads HEAD's commit or the
#             index — a trailer in `git log -1`, staged bytes through
#             `git show :path` — is never told a result that does not hold.
#             Other refs are not keyed: a fetch would move every key. J
#             commits before its last full-suite run, so N can cite that
#             run when nothing came after it. The price: N cannot cite
#             J's run once K commits.
#   files     the files alone: a change committed, staged or only in the
#             working tree counts the same, so N can cite J's run after K
#             commits the files it ran on. For a suite that reads no git
#             state.
#   off       nothing is kept and nothing is reused.
# The files, in either mode: every tracked path still on disk and every
# untracked path git does not ignore, except an untracked path under
# .delivery-kit/; every such file's bytes as they are on disk, unfiltered;
# and its mode — a tracked file's mode on disk where git sees modes, else
# its index mode, and 100644 for an untracked file. Under commit, a tracked
# path missing from disk is named too. An index entry marked
# assume-unchanged or skip-worktree hides its changes from git, a
# submodule's files and a nested repository's are not git's to list, and an
# unmerged path has no one entry, so any of these means no key. The key also
# covers the counting rules (SUITE_POLICY), the mode, config.testCommand
# exactly as recorded, and the platform (uname -s and uname -m): the same files can pass on one system and fail on
# another. It is git's hash of these as one JSON object; the record repeats
# them, and suite-lookup compares them too, never the file name alone, so a
# record made under one mode is never reused under another. Records live
# repository-wide, in .delivery-kit/suite-results/, so a later run finds
# them. The verdict comes from the result, never from the exit code alone: the
# TAP the command printed, see TAP_AWK, or the report config.testReport names,
# which is part of the key too, see JUNIT_AWK. What the key cannot see, a reuse assumes unchanged: git's refs
# other than HEAD's commit — the branch's name, tags, and other branches,
# the base among them, so a range check against a base that moved can be
# reused — files git ignores, an empty directory, the environment and the tools' versions, an
# untracked file's own mode, a tracked file's mode where git ignores it
# (core.fileMode false), and a rename that changes only letter case where
# the file system ignores case; under files, all of git's own records too.
# The TAP file and the exit code are the caller's: suite-record judges what
# it is handed.
SUITE_DIR="$STATE_ROOT/suite-results"

# SUITE_POLICY — the number of the rules a verdict is made by. It is part of
# the key and is written in the record, so a result judged by other rules is
# never cited, in either direction, whichever version of the plugin wrote it.
# Raise it whenever TAP_AWK or the lookup calls a run green that the rules
# before did not, or red that they called green. 2: an ok line marked TODO,
# or SKIP with no space after the #, is red. 3: the TAP of other tools and a
# JUnit report are read, and a name with `\#` in it holds no directive.
# Records with no number are 1.
SUITE_POLICY=3

# suite_mark <feature> — the file suite-key leaves when a report is named: the
# key, written before the command runs, so a report older than it is not this
# run's. suite-record takes it away, so one start serves one record.
suite_mark() { printf '%s/suite-start' "$(run_dir "$1")"; }

# suite_key <feature> [base] — sets SK_MODE, SK_TREE, SK_HEAD, SK_BYTES,
# SK_CMD, SK_PLAT and SK_KEY; returns 1 with the reason in SK_WHY when there
# is no key. With base, the untracked files under the run's spec directory
# are left out: the key of the files as they were before this feature,
# which F.5's baseline may look up. Only the base suite run records under
# it, from a checkout that holds no spec directory (see suite-base).
suite_key() {
  suite_config "$@" || return 1
  # This call's own scratch file: two calls at once must never truncate or
  # remove each other's, which would read as a clean answer.
  SK_SCRATCH="$(mktemp "$(run_dir "$1")/suite-scratch.XXXXXX")" || die "could not make a scratch file"
  if ! suite_key_here "$SK_SCRATCH"; then rm -f "$SK_SCRATCH"; return 1; fi
  rm -f "$SK_SCRATCH"
}

# suite_config <feature> [base] — the half of the key the state file gives:
# validates it and sets SK_CMD, SK_MODE, SK_REPORT (the reports, one a line,
# each in one form and once), SK_PHASE, SK_SKIPS, SK_RUN (when the run began,
# which tells it from an older run of the same name), SK_ATTEMPT, LS_FILE (see
# last_suite) and, with base, SK_LEAVE;
# returns 1 with the reason in SK_WHY. Run from the repository's top level. Split from
# the git half because the base suite runner reads its configuration here,
# in the main tree, and takes the key inside a checkout of the base commit,
# which has no state file: one key, two places.
suite_config() {
  local sf spec d top here got line
  SK_WHY='' SK_FAULT='' SK_KEY='' SK_LEAVE='' SK_HEAD='' SK_REPORT='' SK_RUN='' SK_MODE='' SK_PHASE='' SK_ATTEMPT='' SK_FILES='' LS_FILE=''
  sf="$(cmd_validate "$1")" || exit 1
  SK_CMD="$(jqs '.config.testCommand? | strings' "$sf")" || SK_CMD=''
  if [ -z "$SK_CMD" ]; then SK_FAULT=1; SK_WHY="config.testCommand is not recorded as a string in $sf"; return 1; fi
  # One jq for all of them, one value a line; a tab stands for a value that is
  # none of what its key takes.
  got="$(jqs 'def line: if type == "string" and . != "" and (test("[\u0000-\u001f\u007f]") | not) then . else "\t" end;
    (.config.suiteReuse? | if . == null then "commit" else line end), (.current_phase? | line),
    (if .config.suiteReuseSkips? == true then "yes" else "no" end), (.timing.started? | line),
    ((try (.timing.attempts | last | .id | numbers | tostring) catch null) // "\t"),
    (if ('"$RUN_END_JQ"') == "follow-up" then (try (.followUps[-1].id | numbers | floor) catch 0) // 0 else 0 end),
    (.config.testReport? | if . == null then empty elif type == "array" and . != [] then .[] | line else line end)' "$sf")" || got='?'
  { IFS= read -r SK_MODE; IFS= read -r SK_PHASE; IFS= read -r SK_SKIPS; IFS= read -r SK_RUN; IFS= read -r SK_ATTEMPT; IFS= read -r here
    while IFS= read -r line; do SK_REPORT="$SK_REPORT$line"$'\n'; done; } <<EOF
$got
EOF
  # A follow-up has a last run of its own: the run's stays what the run made sure of.
  case "$here" in ''|0|*[!0-9]*) here=last ;; *) here="follow-up-$here" ;; esac
  LS_FILE="$(run_dir "$1")/$here-suite.json"
  # The reports first: a run whose result is not kept still names its failed
  # tests from them.
  if [ -n "$SK_REPORT" ]; then
    got="$SK_REPORT" SK_REPORT=''
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      if [ "$line" = $'\t' ]; then SK_WHY="config.testReport in $sf is neither a path nor a list of paths"; return 1; fi
      if ! report_path "$line"; then SK_WHY="$RP_WHY"; return 1; fi
      case $'\n'"$SK_REPORT" in *$'\n'"$RP_PATH"$'\n'*) ;; *) SK_REPORT="$SK_REPORT$RP_PATH"$'\n' ;; esac
    done <<EOF
$got
EOF
    SK_REPORT="${SK_REPORT%$'\n'}"
  fi
  case "$SK_MODE" in
    commit|files) ;;
    off) SK_WHY="config.suiteReuse is off: no suite result is kept or reused"; return 1 ;;
    *) SK_WHY="config.suiteReuse in $sf is none of commit, files or off"; return 1 ;;
  esac
  if [ "${2:-}" = base ]; then
    spec="$(jqs '.artifacts.spec? // "" | strings' "$sf")" || spec=''
    # No message names the spec's path: artifacts may record it absolute,
    # and a full path can carry a user name into a public log.
    if [ -z "$spec" ] || [ ! -f "$spec" ]; then SK_FAULT=1; SK_WHY="artifacts.spec in $sf names no spec file that exists"; return 1; fi
    # The top level as the spec directory would leave out every untracked
    # file, the feature's code with the rest.
    case "$spec" in */*) d="${spec%/*}" ;; *) d=. ;; esac
    [ -n "$d" ] || d=/
    top="$(git rev-parse --show-toplevel)" || die "git rev-parse failed"
    here="$(cd -- "$d" 2>/dev/null && git rev-parse --show-toplevel 2>/dev/null)" || here=''
    if [ "$here" != "$top" ]; then SK_WHY="artifacts.spec in $sf names a spec file outside this repository"; return 1; fi
    SK_LEAVE="$(cd -- "$d" && git rev-parse --show-prefix)" || die "could not place the spec directory"
    if [ -z "$SK_LEAVE" ]; then SK_WHY="the spec file sits at the repository's top level, so there is no spec directory to leave out"; return 1; fi
    case "$SK_LEAVE" in "$STATE_ROOT"/*)
      SK_WHY="the spec file sits under $STATE_ROOT/, which is left out already, so there is no spec directory to leave out"; return 1 ;;
    esac
  fi
}

# suite_key_here <scratch file> — the git half of the key, for the work tree
# of the current directory: sets SK_TREE, SK_HEAD, SK_BYTES, SK_PLAT and
# SK_KEY from SK_MODE, SK_CMD and SK_LEAVE, which suite_config set; returns 1
# with the reason in SK_WHY. The scratch file is the caller's, by any path.
suite_key_here() {
  suite_key_check "$1" || return 1
  if [ -n "$SK_REPORT" ]; then report_ignored || return 1; fi
  SK_PLAT="$(uname -s) $(uname -m)"
  # shellcheck disable=SC2016 # a jq program: its $ names are jq's
  SK_KEY="$(jqs -n -c --arg m "$SK_MODE" --arg h "$SK_HEAD" --arg b "$SK_BYTES" --arg c "$SK_CMD" --arg p "$SK_PLAT" \
    --argjson pol "$SUITE_POLICY" --arg r "$SK_REPORT" '{mode: $m, head: $h, files: $b, command: $c, platform: $p, policy: $pol, report: ($r | split("\n"))}' | git hash-object --stdin)" || die "could not hash the suite key"
}

# report_ignored — returns 1, with the reason in SK_WHY, when a report the
# command will write is one of the files the key covers: its result could never
# be kept. The state directory is outside them. A tracked report is one of them,
# and in a checkout of the base commit it would be there before the command ran.
# Of a folder only the reports in it are asked, as git may ignore them by a
# pattern of their names, beside a file it tracks. While there is none, nothing
# is refused: a report git does not ignore gives no key once it is written.
report_ignored() {
  local p path_s specs=() held new
  while IFS= read -r p; do specs+=(":(top,literal)$p"); done <<EOF
$SK_REPORT
EOF
  held="$(git -c core.quotePath=false ls-files -- "${specs[@]}")" || die "could not list the report files"
  new="$(git -c core.quotePath=false ls-files --others --exclude-standard -- "${specs[@]}")" || die "could not list the report files"
  while IFS= read -r p; do
    shown path_s "$p"
    if report_among "$p" "$held"; then
      SK_WHY="git tracks a file of the report '$path_s', so the run would change the files its result is kept for"; return 1
    fi
    if ! report_inside "$p/x"; then SK_WHY="the report '$path_s' leads out of the repository"; return 1; fi
    case "$p" in "$STATE_ROOT"/*) continue ;; esac
    if ! report_among "$p" "$new"; then
      case "$p" in *.xml) git check-ignore -q -- "./$p" 2>/dev/null && continue ;; *) continue ;; esac
    fi
    SK_WHY="git does not ignore the report '$path_s', so the run would change the files its result is kept for: add it to .gitignore"; return 1
  done <<EOF
$SK_REPORT
EOF
}

# report_among <path> <files git listed> — one of them is the report, or a
# report right inside the folder. git puts a name with a quote in it in quotes.
report_among() {
  local l
  while IFS= read -r l; do
    l="${l#\"}"
    case "$l" in
      "$1"/*) case "$1" in *.xml) return 0 ;; esac
        l="${l#"$1"/}"
        case "$l" in */*) ;; *.xml|*.xml\") return 0 ;; esac ;;
      "$1"|"$1\"") return 0 ;;
    esac
  done <<EOF
$2
EOF
  return 1
}

# report_files <report> — sets RP_IN: the file a path names, there or not, or
# the .xml files right inside a folder, a hidden one too, whatever each one is.
report_files() {
  local f
  RP_IN=()
  case "$1" in *.xml) RP_IN=("$1"); return 0 ;; esac
  for f in "$1"/*.xml "$1"/.xml "$1"/.*.xml; do
    if [ -e "$f" ] || [ -L "$f" ]; then RP_IN+=("$f"); fi
  done
}

# report_there <paths, one a line> [<mark>] — sets RP_FOUND to the reports that
# are there now, one a line, and with a mark to those newer than it; returns 1
# when there is none. A path with no report hides none that comes after it.
report_there() {
  local p f list="$1" since="${2:-}"
  RP_FOUND=''
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    report_files "$p"
    for f in ${RP_IN[@]+"${RP_IN[@]}"}; do
      if [ -e "$f" ] && { [ -z "$since" ] || [ "$f" -nt "$since" ]; }; then RP_FOUND="$RP_FOUND$f"$'\n'; fi
    done
  done <<EOF
$list
EOF
  [ -n "$RP_FOUND" ]
}

# report_inside <file> — the folder of the file, or the nearest one above it
# that exists, is inside the current directory, through every link.
report_inside() {
  local d="$1" real top
  while case "$d" in */*) true ;; *) false ;; esac; do
    d="${d%/*}"
    [ -d "$d" ] || continue
    real="$(CDPATH='' cd -P -- "./$d" 2>/dev/null && pwd -P)" || return 1
    # The root is the one folder whose name ends in a slash.
    top="$(pwd -P)"; top="${top%/}"
    case "$real/" in "$top"/*) return 0 ;; esac
    return 1
  done
}

# SUITE_KEY_AWK reads five lists, each but the last ended by a line holding
# only the byte 001, which no list can hold — git quotes a control character
# in a path: the tracked paths missing from disk (ls-files -d), the index
# (ls-files -s: mode, object, stage, a tab, the path), the untracked paths,
# diff-files' raw lines (old mode, new mode, objects, status, a tab, the
# path), and the hashes of the files on disk. want=paths prints the paths
# on disk, for hash-object, which answers in the same order; it stops at the
# first entry that means no key, printing the byte 001 and the reason.
# want=list pairs each path with its hash and prints one line a file, the
# path, its mode and its hash, tab-separated — a tab in a path is quoted —
# and m=commit adds the index mode and object id (or u for an untracked
# file) and a line for each tracked path missing from disk. The mode is the
# one on disk where diff-files reports one other than the index's — a file
# listed only because its time changed holds the same pair — else the index
# mode, and 100644 for an untracked file, so a file reads the same tracked
# or untracked — unless git records it as 100755 once added. The caller
# sorts the lines, so where a path sits in git's
# lists does not move the key. Every path stays as git quoted it.
# shellcheck disable=SC2016 # an awk program: its $ names are awk's
SUITE_KEY_AWK='
  $0 == "\001" { part++; next }
  part == 0 { gone[$0] = 1; next }
  part == 1 {
    mode = $1; obj = $2; stage = $3; p = $0; sub(/^[^\t]*\t/, "", p)
    if (mode == "160000") { print "\001the tree holds a submodule (" p ")"; bad = 1; exit }
    if (stage != "0") { print "\001the index holds an unmerged path (" p ")"; bad = 1; exit }
    if (p in gone) { if (m == "commit") G[++ng] = p "\tgone\ti " mode " " obj; next }
    if (want == "paths") print p
    else { P[++np] = p; M[np] = mode; I[np] = "i " mode " " obj }
    next
  }
  part == 2 {
    if ($0 ~ /\/"?$/) { print "\001an untracked directory holds a repository of its own (" $0 ")"; bad = 1; exit }
    if (want == "paths") print
    else { P[++np] = $0; M[np] = "100644"; I[np] = "u" }
    next
  }
  part == 3 { t = index($0, "\t"); split(substr($0, 1, t - 1), f, " "); if (f[1] != ":" f[2]) dm[substr($0, t + 1)] = f[2]; next }
  { H[++nh] = $0 }
  END {
    if (bad || want != "list") exit
    if (nh != np) { print "\001the files and their hashes do not pair up"; exit }
    for (i = 1; i <= np; i++) {
      line = P[i] "\t" ((P[i] in dm) ? dm[P[i]] : M[i]) "\t" H[i]
      if (m == "commit") line = line "\t" I[i]
      print line
    }
    for (i = 1; i <= ng; i++) print G[i]
  }'

# suite_key_check <scratch file> — sets SK_TREE, SK_HEAD and SK_BYTES;
# returns 1 with the reason in SK_WHY when the files have no key. Dies,
# never answers, when a check cannot be made.
suite_key_check() {
  local scratch="$1" rc paths hashes entries
  local leave=()
  # The tag letters, spelled out rather than as a range a locale can widen:
  # lower case is assume-unchanged, S is skip-worktree. Read from a file, never
  # through a pipe: grep -q leaving early would hand git a SIGPIPE, and
  # pipefail would turn a match into a failure. Any exit but 0 or 1 is a
  # check not made, never a clean answer. --no-optional-locks on every git
  # call: a check made while a suite runs must not rewrite the index under it.
  git --no-optional-locks ls-files -v > "$scratch" || die "git ls-files failed"
  rc=0; LC_ALL=C grep -q '^[abcdefghijklmnopqrstuvwxyzS] ' "$scratch" || rc=$?
  case "$rc" in
    0) SK_WHY="an index entry is marked assume-unchanged or skip-worktree, which hides its changes from git status"; return 1 ;;
    1) ;;
    *) die "could not read the index tags (grep exited $rc)" ;;
  esac
  # The untracked list leaves out the state directory, and with base the
  # spec directory, by pathspec: literal, so no character in either is read
  # as a pattern, and before quoting, so an odd name cannot slip past. The
  # trailing slash keeps a sibling such as .delivery-kitX/ in.
  if [ -n "$SK_LEAVE" ]; then leave=(":(exclude,literal)$SK_LEAVE"); fi
  { git --no-optional-locks -c core.quotePath=true ls-files -d \
    && printf '\001\n' \
    && git --no-optional-locks -c core.quotePath=true ls-files -s \
    && printf '\001\n' \
    && git --no-optional-locks -c core.quotePath=true ls-files -o --exclude-standard -- . \
         ":(exclude,literal)$STATE_ROOT/" ${leave[@]+"${leave[@]}"} \
    && printf '\001\n' \
    && git --no-optional-locks -c core.quotePath=true diff-files --raw \
    && printf '\001\n'; } > "$scratch" || die "git ls-files failed"
  paths="$(awk -v BINMODE=3 -v want=paths "$SUITE_KEY_AWK" < "$scratch")" || die "could not read the index entries"
  case "$paths" in *$'\001'*) SK_WHY="${paths##*$'\001'}"; return 1 ;; esac
  SK_TREE="$(git rev-parse --verify --quiet 'HEAD^{tree}')" || { SK_WHY="HEAD names no commit yet"; return 1; }
  if [ "$SK_MODE" = commit ]; then SK_HEAD="$(git rev-parse --verify --quiet HEAD)" || die "git rev-parse failed"; fi
  # The bytes each file holds on disk, read with no filter and no line-ending
  # conversion. git status compares what a file CLEANS to, and trusts a
  # file's size and time, so a file can hold other bytes than its blob and
  # still look unchanged; the tests read the bytes. ls-files quotes an odd
  # path and hash-object unquotes it, so every name survives the trip.
  hashes=''
  if [ -n "$paths" ]; then
    hashes="$(printf '%s\n' "$paths" | git hash-object --no-filters --stdin-paths)" || die "could not read the files' bytes"
  fi
  [ -z "$hashes" ] || printf '%s\n' "$hashes" >> "$scratch" || die "could not write the scratch file"
  entries="$(awk -v BINMODE=3 -v want=list -v m="$SK_MODE" "$SUITE_KEY_AWK" < "$scratch" | LC_ALL=C sort)" \
    || die "could not read the index entries"
  case "$entries" in *$'\001'*) die "${entries##*$'\001'}" ;; esac
  SK_BYTES="$(printf '%s\n' "$entries" | git hash-object --stdin)" || die "could not hash the files' bytes"
  if [ -z "${SK_WANT:-}" ] || [ -n "$SK_LEAVE" ]; then return 0; fi
  # The same files, whatever the mode: a commit of them changes the key under
  # commit, and no byte a test reads. So git's own fields are left out.
  SK_FILES="$SK_BYTES"
  if [ "$SK_MODE" = commit ]; then
    SK_FILES="$(printf '%s\n' "$entries" | awk -v BINMODE=3 -F '\t' '$2 != "gone" { print $1 "\t" $2 "\t" $3 }' | git hash-object --stdin)" \
      || die "could not hash the files' bytes"
  fi
}

# files_now — prints the identity of every file on disk but what git ignores and
# the state directory: path, mode and bytes, committed or not. It is SK_FILES,
# taken without a key. Fails, and prints nothing, where there is none to give.
files_now() {
  local scratch id SK_MODE=files SK_LEAVE='' SK_WANT=''
  scratch="$(mktemp "${TMPDIR:-/tmp}/files-now.XXXXXX")" || return 1
  id="$({ suite_key_check "$scratch" && printf '%s' "$SK_BYTES"; } 2>/dev/null)" || id=''
  rm -f "$scratch"
  [ -n "$id" ] && printf '%s' "$id"
}

# The last run of the suite, for the summary at the end: last-suite.json in the
# run's folder. suite-key writes that one started, with the files it starts on;
# suite-record what came of it, also where no result is kept to be reused; and
# suite-lookup --cite a result that was cited in place of a run. `files` is the
# identity of the files the result is of, and null where that is not known: the
# files were others when the command ended, or git could not say. A run that was
# started and left no result hides the one before it, which is no longer the
# last. It is an extra: a write that fails is said, and leaves none behind.
last_suite() {
  local tmp='' verdict=null head='' touched=false
  [ -n "$LS_FILE" ] || return 0
  # In a follow-up, the commit too: a yes is taken for one that was tested. It is
  # the one it began on with nothing beside it, and that is still here at the end.
  # A file the suite left behind takes nothing away: the next clean start of the
  # same suite would leave it again. Where a file git tracks is another at the
  # end, `touched` says so, and the person reads it beside the result.
  if [ "$1" != "done" ]; then head="$(last_suite_commit)"
  elif [ -n "$LS_HEAD" ] && [ "$(git rev-parse --verify --quiet HEAD || true)" = "$LS_HEAD" ]; then
    head="$LS_HEAD"
    ! last_suite_touched || touched=true
  fi
  case "$1" in done) verdict="\"$SW_VERDICT\"" ;; esac
  if tmp="$(mktemp "$LS_FILE.XXXXXX")" \
    && jq ${JQB:+"$JQB"} -n --arg s "$1" --arg phase "${SK_PHASE#$'\t'}" --arg a "${SK_ATTEMPT#$'\t'}" --arg files "$SK_FILES" --arg at "$(now)" --arg head "$head" --argjson touched "$touched" \
         --argjson verdict "$verdict" --arg why "${SW_WHY:-}" --argjson plan "${TJ_PLAN:-0}" --argjson ok "${TJ_OK:-0}" --argjson skipped "${TJ_SKIP:-0}" \
         --argjson rc "$((10#${2:-0}))" \
         '{v: 1, status: $s, phase: $phase, attempt: (if $a == "" then null else ($a | tonumber) end), at: $at, files: (if $files == "" then null else $files end)}
          + (if $head == "" then {} else {head: $head} end) + (if $touched then {touched: true} else {} end)
          + if $s == "started" then {} else {verdict: $verdict, why: $why, plan: $plan, ok: $ok, skipped: $skipped, rc: $rc} end' > "$tmp" \
    && mv -f "$tmp" "$LS_FILE"; then return 0; fi
  rm -f "$tmp" "$LS_FILE"
  warn "what the suite said could not be written down for the summary at the end"
}
# last_suite_commit — in a follow-up, the commit that is here with nothing beside.
# last_suite_touched — whether a file that git tracks is here in no commit.
last_suite_commit() (
  case "$LS_FILE" in */follow-up-*) ;; *) exit 0 ;; esac
  feature="${LS_FILE%/*}"; feature="${feature##*/}"
  fu_commit
)
last_suite_touched() (
  feature="${LS_FILE%/*}"; feature="${feature##*/}"
  fu_dirty && [ "$FU_TOUCHED" -eq 1 ]
)
# last_suite_began — sets LS_FILES, the files the started run began on, and
# LS_HEAD, the commit; both are empty, and the record is taken away, where the
# last record is of no started run.
last_suite_began() {
  local got
  LS_FILES='' LS_HEAD=''
  [ -n "$LS_FILE" ] && [ -f "$LS_FILE" ] || return 0
  if got="$(jqs 'if .status == "started" then "\(.files // "") \(.head // "")" else error("another") end' "$LS_FILE" 2>/dev/null)"; then
    LS_FILES="${got%% *}" LS_HEAD="${got#* }"
  else rm -f "$LS_FILE"; fi
}

# REASON_AWK tells a reason that names a TODO or an expected failure from that
# of a plain skip, for both readers below. A reason is free text, so no list of
# good ones can be made; a word taken wrongly only makes the suite run again.
# One of more than 10,000 bytes is not read, and is no plain one.
REASON_AWK='
  function hopeful(s) {
    if (length(s) > 10000) return 1
    s = tolower(s); gsub(/[ \t\r\n_-]+/, " ", s)
    return s ~ /todo|xfail|xpass|expected ?(to ?)?fail|known ?(fail|bug|issue)|not ?(yet ?)?implemented/
  }'

# TAP_AWK judges a TAP file, one copy of these rules for this plugin and the
# delivery-kit repository's quickstarts (scripts/run-suite.sh there copies its
# number and plan-first rules, per file, for what its renumbering hides):
# tap-check prints its verdict,
# suite-record keeps it, and the repository's scripts/check-suite.sh, which
# does not ship with this plugin, calls tap-check. (The repository's CI reads
# its own shards' TAP with checks of its own.) It prints one line: eight counts — non-blank lines, plan
# lines, the tests planned, ok lines, skips among them, TODOs among them, not
# ok lines, and lines or numbers it cannot explain — then 1 when skips are the
# only thing wrong, else 0, then OK, or the first rule the file breaks. A
# directive is read as
# TAP writes one: a `#`, spaces or none, then skip or todo in any letter
# case. An ok whose NAME holds one reads the same, since bats escapes no `#`
# in a name: that is red, which only means the suite runs again. A non-TAP line is one that is neither TAP
# nor a `#` comment, or a test line whose number is missing, repeated or
# outside the plan; tests may finish in any order, as a parallel runner
# prints them. e is the expected count, or empty to take the plan's. The
# rules run in a fixed order, so a not ok, a skip or a stray line is named
# before the ok count it also shortens. A run's stdout and stderr belong in
# the one file: anything that is not TAP makes the result red, which only
# means it is run again. The K tags are the rows of
# specs/023-gate-reads-whole-changelog/contracts/check-suite.md.
#
# With e the shape is the one bats prints: the plan first, and nothing
# indented. Without it (specs/063-any-test-result) the TAP of other tools
# reads too: a first line `TAP version 13` or `14`; a plan after the tests; a
# block of details, `---` to `...`, right under a test line and two spaces
# further in; `\#` and `\\` in a name; and groups of tests, four spaces further in
# for each level, before the line of the group (Node, Deno, Perl) or after it
# between `{` and `}` (Vitest). Each group has one plan, first or last in it,
# and as many numbered tests as that plan names. A not ok, a skip or a TODO
# counts at any level, and what is both, or a skip whose reason names a TODO, is
# a TODO; the tests counted are the
# innermost ones, so a group is not one more test, and a skipped group with
# skipped tests in it is no skip more. A line that ends in `{` opens a group when
# the next line is one level further in: a name may end so too. Where the TAP has
# a header, as that of Vitest has, it opens one at once after a time or a
# directive, and as the last line it is a group that was cut.
#
# BINMODE=3
# keeps GNU Awk on Windows from stripping the CR itself, so the strip below
# is this script's own rule everywhere; the file reaches awk on stdin, never
# as an argument awk could read as an assignment.
# shellcheck disable=SC2016 # an awk program: its $ names are awk's
TAP_AWK='
  function group(m) { if (gmsg == "") gmsg = m; stray++ }
  function open_to(d) { while (deep < d) { deep++; id[deep] = ++ids; plans_in[deep] = 0; planned[deep] = 0; cnt[deep] = 0; after[deep] = 0; top[deep] = 0; twice[deep] = 0; low[deep] = 0; brace[deep] = 0; owed[deep] = 0; before[deep] = skips } }
  # The line at d opens a group: with leaf, it was counted as a test, and with
  # out as a skip, which the skips in the group stand for when it has any.
  function opens(d, leaf, fine, out) {
    brace[d] = 1; owed[d] = 0
    if (leaf) { leaves--; if (fine) oks--; if (out) { skips--; owed[d] = 1 } }
  }
  function still(d) { if (d <= deep && brace[d]) { group("a group of tests is not closed"); brace[d] = 0 } }
  # The level closes: its plan must be there, and name what it holds.
  function shut(d) {
    still(d)
    if (d > 0) {
      if (plans_in[d] == 0) group("a group of tests has no plan line")
      else if (cnt[d] != planned[d]) group("a group of tests holds " cnt[d] " of the " planned[d] " its plan names")
    }
    if (plans_in[d] > 0 && cnt[d] == planned[d] && top[d] > planned[d]) low[d]++
    badnum += twice[d] + low[d]
    deep = d - 1
  }
  # What is open further in than level d, when a line of level d comes: one
  # level belongs to a test line, as its group; anything else has no owner.
  function settle(d, is_test) {
    kids = 0; inside = 0
    while (deep > d) {
      if (deep == d + 1 && is_test) { kids = 1; inside = skips - before[deep] }
      else group("a group of tests has no line of its own")
      shut(deep)
    }
  }
  function wide_line(   ind, t, d, was, v, w, l) {
    if (block != "") {
      if ($0 == block "...") { block = ""; return }
      if ($0 ~ /^[ \t]*$/ || substr($0, 1, length(block)) == block) return
      group("a block of details that is not closed"); block = ""
    }
    if ($0 ~ /^[ \t]*$/) return
    n++
    if (n == 1 && /^TAP version 1[34]$/) { header = 1; return }
    was = under; under = -1
    match($0, /^ */); ind = RLENGTH; t = substr($0, ind + 1)
    if (t == "---" && was >= 0 && ind == was + 2) { block = substr($0, 1, ind); return }
    if (t ~ /^#/) { under = -1; return }
    if (ind % 4 != 0) { stray++; return }
    d = ind / 4
    if (maybe >= 0) { if (d == maybe + 1) opens(maybe, maybe_leaf, maybe_ok, maybe_out); maybe = -1 }
    if (t == "}") {
      if (d < deep && brace[d]) { brace[d] = 0; settle(d, 1); if (owed[d] && inside == 0) skips++ } else stray++
      return
    }
    if (t ~ /^1[.][.][0-9]+$/) {
      still(d); settle(d, 0); open_to(d)
      if (d == 0) plans++
      if (plans_in[d]++ > 0) { if (d > 0) plans++; twop = 1; return }
      planned[d] = substr(t, 4) + 0; after[d] = (cnt[d] > 0)
      if (planned[d] < 1 || t ~ /^1[.][.]0/) nil = 1
      return
    }
    if (t !~ /^(not )?ok /) { stray++; return }
    still(d); settle(d, 1); open_to(d)
    if (after[d]) late++
    split(t, w, /[ \t]+/); v = (w[1] == "not") ? w[3] : w[2]
    cnt[d]++
    if (v !~ /^[0-9]+$/ || v + 0 < 1 || ((id[d], v + 0) in seen)) twice[d]++
    else { seen[id[d], v + 0] = 1; if (v + 0 > top[d]) top[d] = v + 0 }
    if (!kids) leaves++
    l = tolower(t); gsub(/\\\\/, "", l); gsub(/\\#/, "", l)
    was = skips
    if (w[1] == "not") nots++
    else { if (!kids) oks++; directive(l) }
    was = skips - was
    if (was && inside > 0) { skips--; was = 0 }
    under = ind
    # Under a header, what Vitest writes before the brace is no name.
    if (header && l ~ /# (time=[0-9.]+ms|skip|todo) \{$/) opens(d, !kids, w[1] != "not", was)
    else if (t ~ / \{$/) { maybe = d; maybe_leaf = !kids; maybe_ok = (w[1] != "not"); maybe_out = was }
  }
  function directive(d,   td) {
    td = (d ~ /#[ \t]*todo([^a-z0-9_-]|$)/)
    if (!match(d, /#[ \t]+skip|#skip(ped)?([^a-z0-9_-]|$)/)) { if (td) todos++ }
    else if (e == "" && td) todos++
    else if (e == "" && hopeful(substr(d, RSTART))) { todos++; vague = 1 }
    else skips++
  }
  function num(v) { if (v !~ /^[0-9]+$/ || (v + 0) in seen) badnum++; else seen[v + 0] = 1 }
  BEGIN { deep = -1; maybe = -1; under = -1; block = "" }
  { sub(/\r$/, "") }  # K11
  e == "" { wide_line(); next }
  /^[[:space:]]*$/ { next }
  { n++ }
  n == 1 { first = $0 }
  /^1[.][.][0-9]+$/ { plans++; if (n == 1) plan = substr($0, 4) + 0; next }
  /^ok / { oks++; num($2); directive(tolower($0)); next }
  /^not ok / { nots++; num($3); next }
  /^#/ { next }
  { stray++ }
  END {
    if (n == 0) msg = "the TAP file is empty"  # K4
    if (e != "") {
      for (v in seen) if (v + 0 < 1 || v + 0 > plan) badnum++
      if (msg == "" && first != "1.." e) msg = "the first non-blank line is not the plan line 1.." e  # K5
      if (msg == "" && plans > 1) msg = "a second plan line: the run crashed or was concatenated"  # K6
    } else {
      open_to(0)
      if (maybe >= 0 && header) group("a group of tests is not closed")
      for (k = 0; k < deep; k++) still(k)
      settle(0, 0)
      has = plans_in[0]; plan = has ? planned[0] - cnt[0] + leaves : 0
      full = (cnt[0] == planned[0]); shut(0)
      if (msg == "" && !has && !plans) msg = "there is no plan line, 1..N, so nothing shows that the run came to its end"  # K5
      if (msg == "" && twop) msg = "a second plan line: the run crashed or was concatenated"  # K6
      if (msg == "" && nil) msg = "a plan that names no test: a plan line is 1..N with N at least 1"  # K5
    }
    if (msg == "" && nots > 0) msg = nots " not ok"  # K9
    if (msg == "" && skips > 0) smsg = skips " skipped, and a skip is not a pass"  # K8
    if (msg == "" && todos > 0) tmsg = todos (vague ? " marked TODO, or no plain skip, and neither is a pass" : " marked TODO, and a TODO is not a pass")
    if (msg == "" && block != "") rest = "a block of details that never ends: the run stopped there"
    if (msg == "" && rest == "" && gmsg != "") rest = gmsg
    if (msg == "" && rest == "" && late > 0) rest = "a test after the plan that ends the tests"
    if (msg == "" && rest == "" && stray > 0) rest = stray " non-TAP line(s)"  # K10
    if (msg == "" && rest == "" && (e != "" ? oks + 0 != plan + 0 : !full)) rest = "ok count " (oks + 0) ", expected " plan  # K7
    if (msg == "" && rest == "" && badnum > 0) rest = badnum " test number(s) missing, repeated or outside the plan"
    only = (msg == "" && smsg != "" && tmsg == "" && rest == "" && oks > skips)
    if (msg == "") msg = (smsg != "") ? smsg : (tmsg != "") ? tmsg : rest
    printf "%d %d %d %d %d %d %d %d %d %s\n", n, plans, plan, oks, skips, todos, nots, stray + badnum + late, only, (msg == "" ? "OK" : msg)
  }'

# tap_judge <tap file> [<expected count>] — sets TJ_PLAN, TJ_OK, TJ_SKIP,
# TJ_TODO, TJ_NOT and TJ_STRAY, TJ_ONLY, 1 when skips are all that is wrong,
# TJ_FAILED, always empty here, and TJ_MSG: empty when the run passes, else the
# first rule it breaks. Without a count, a file whose last line has no end is
# red: it was cut there, and what is lost may be a skip or the start of a group.
# Only an explicit OK passes: awk failing to start or to read, and printing
# nothing, dies, never a silent pass. stderr is discarded BEFORE the file is
# opened, so the shell's own error for a file it cannot open, which names the
# file as given, never prints.
tap_judge() {
  local counts
  counts="$(LC_ALL=C awk -v BINMODE=3 -v e="${2:-}" "$REASON_AWK$TAP_AWK" 2>/dev/null < "$1")" || counts=''
  judged "$counts" || die "the TAP file cannot be read"
  if [ -z "${2:-}" ] && { [ -z "$TJ_MSG" ] || [ "$TJ_ONLY" = 1 ]; } \
     && ! LC_ALL=C awk -v BINMODE=3 'BEGIN { RS = "\001" } { s = $0 } END { exit substr(s, length(s)) != "\n" }' 2>/dev/null < "$1"; then
    TJ_MSG='it ends in the middle of a line: the output was cut' TJ_ONLY=0 TJ_STRAY=$((TJ_STRAY + 1))
  fi
}

# judged <lines> — reads the line both readers print first into the TJ_ names,
# and what follows it, the names of failed tests, into TJ_FAILED; returns 1 when
# the first is not such a line.
judged() {
  local n plans v
  TJ_FAILED=''
  case "$1" in *$'\n'*) TJ_FAILED="${1#*$'\n'}" ;; esac
  read -r n plans TJ_PLAN TJ_OK TJ_SKIP TJ_TODO TJ_NOT TJ_STRAY TJ_ONLY TJ_MSG <<EOF
$1
EOF
  for v in "$n" "$plans" "$TJ_PLAN" "$TJ_OK" "$TJ_SKIP" "$TJ_TODO" "$TJ_NOT" "$TJ_STRAY" "$TJ_ONLY"; do
    case "$v" in ''|*[!0-9]*) return 1 ;; esac
  done
  [ -n "$TJ_MSG" ] || return 1
  if [ "$TJ_MSG" = OK ]; then TJ_MSG=''; fi
}

# tap-check <tap file> [<expected count>] — judges any TAP file, keyed or
# not. Without a count, by the rules suite-record uses. With one, as strictly
# as bats prints: the plan line first, 1..<expected>, one plan
# line, as many ok lines as the plan names, numbered 1 to N in any order,
# no skip, no TODO, no not ok, and no line that is neither TAP nor a `#`
# comment.
# Exit 0 prints one summary line; anything else exits 1 naming the first
# rule broken. It takes no feature and needs no git. No message prints the
# file's path, which can carry a user name and reach a public log.
cmd_tap_check() {
  local tap="${1:-}" want="${2:-}"
  { [ $# -eq 1 ] || [ $# -eq 2 ]; } || die "usage: progress.sh tap-check <tap-file> [<expected-count>]"
  if [ $# -eq 2 ]; then
    case "$want" in ''|0*|*[!0-9]*) die "usage: progress.sh tap-check <tap-file> [<expected-count>], where <expected-count> is a positive integer" ;; esac
  fi
  if [ ! -f "$tap" ] || [ ! -r "$tap" ]; then die "the TAP file does not exist or cannot be read"; fi
  tap_judge "$tap" "$want"
  [ -z "$TJ_MSG" ] || die "$TJ_MSG"
  printf 'suite ok: 1..%s, %s ok, 0 skipped, 0 not ok, 0 non-TAP\n' "$TJ_PLAN" "$TJ_OK"
}

# --- report files -------------------------------------------------------------
# config.testReport names the JUnit XML the test command writes: one path or a
# list, each a file (it ends in .xml) or a folder, whose report is every .xml
# file right inside it. specs/063-any-test-result says what is read and why.

# JUNIT_AWK judges the reports whose names come on stdin, one a line, as one
# result, and prints the line TAP_AWK prints. All files go through one awk: a
# program start for each would cost a Windows run minutes. The name of a
# report never prints: a message starts with its place in the list and a tab.
#
# It is no full XML reader. `<` is the record separator, as no attribute and no
# text may hold a raw one; only a comment, a CDATA part and a processing
# instruction can, and each is passed over up to its own end. A `>` may stand
# in an attribute, so a tag ends at the first one outside quotes. What it does
# not know is an error and never a pass: a DOCTYPE, an element inside a test or
# a suite that is not in the lists below, a status that is not, also one that is empty.
#
# Counts: a test is one testcase. failure, error and the flaky and rerun names
# of Maven fail it; so does a status that says so, and one failure or error a
# suite declares and lists nowhere. skipped, or a status or an attribute that
# says it did not run, skips it. A skip is plain when its type is one of the
# list below and its reason names no TODO; every other one counts as the TODO of
# TAP, which no phase cites. What a test is is said once it is closed: a failure
# before a TODO, a TODO before a skip, a skip before a pass. A
# suite that declares tests must list as many, at every level or right inside
# it: Node counts an inner group as one. An inner suite with no test in it is
# never counted, so it cannot stand for a test that is missing. A count that is
# no plain number is an error. After its line it prints the name of each failed
# test, 200 at most: the report is the one place a quiet tool writes them, and
# the next run writes over it.
# shellcheck disable=SC2016 # an awk program: its $ names are awk's
JUNIT_AWK='
  function flaw(m) { stray++; if (rest == "") rest = at "\t" m; }
  function safe(s) { gsub(/[^A-Za-z0-9_.:-]/, "?", s); return substr(s, 1, 40) }
  function whole(v) { return v ~ /^[0-9]+$/ }
  # A count a suite declares: 0 when it is not there, a fault when it is no number.
  function count_of(a, what) {
    if (!(a in A)) return 0
    if (whole(A[a])) return A[a] + 0
    flaw("a suite declares \047" safe(A[a]) "\047 " what); return 0
  }
  # A letter by its number, as the bytes of UTF-8: some tools write each letter
  # that is not English so, those of a folder too. What is no letter is a
  # question mark.
  function letter(v) {
    if (v < 1 || (v >= 55296 && v <= 57343) || v > 1114111) return "?"
    if (v < 128) return sprintf("%c", v)
    if (v < 2048) return sprintf("%c%c", 192 + int(v / 64), 128 + v % 64)
    if (v < 65536) return sprintf("%c%c%c", 224 + int(v / 4096), 128 + int(v / 64) % 64, 128 + v % 64)
    return sprintf("%c%c%c%c", 240 + int(v / 262144), 128 + int(v / 4096) % 64, 128 + int(v / 64) % 64, 128 + v % 64)
  }
  # An attribute or a text as it reads, decoded once.
  function plain(s,   out, m, v, i) {
    out = ""
    while (match(s, /&#(x[0-9A-Fa-f]+|[0-9]+);/)) {
      m = tolower(substr(s, RSTART + 2, RLENGTH - 3)); v = m + 0
      if (substr(m, 1, 1) == "x") { v = 0; for (i = 2; i <= length(m); i++) v = v * 16 + index("0123456789abcdef", substr(m, i, 1)) - 1 }
      out = out substr(s, 1, RSTART - 1) (v == 38 ? "&amp;" : letter(v)); s = substr(s, RSTART + RLENGTH)
    }
    s = out s
    gsub(/&lt;/, "<", s); gsub(/&gt;/, ">", s); gsub(/&quot;/, "\"", s); gsub(/&apos;/, "\047", s); gsub(/&amp;/, "\\&", s)
    return s
  }
  # s with one folder of this machine cut out of it, or named by a sign. The
  # folder is found letter by letter and only whole: /work/app is not the start
  # of /work/application or the end of src/work/app, but it is what follows -I.
  # Only an ASCII letter tells that: Arabic has a comma of its own, and Chinese
  # puts no space around a path.
  # Windows asks no letter case, and writes both slashes. Of a letter that is not
  # English awk knows no case, so there each byte of one stands for any other.
  function alike(s) { s = tolower(s); gsub(/\\/, "/", s); gsub(/[\200-\377]/, "\001", s); return s }
  function without(s, folder, sign,   low, out, i, before, next_, dos) {
    dos = folder ~ /^[A-Za-z]:/; out = ""
    if (dos) folder = alike(folder)
    while (1) {
      low = dos ? alike(s) : s
      if (!(i = index(low, folder))) return out s
      before = out substr(s, 1, i - 1); next_ = substr(s, i + length(folder))
      if ((before ~ /[A-Za-z0-9_.~]$/ && before !~ /(^|[^A-Za-z0-9_.~\/\\-])-[A-Za-z]+$/) || next_ ~ /^[.-]*[A-Za-z0-9_]/) {
        out = out substr(s, 1, i); s = substr(s, i + 1); continue
      }
      out = before sign; s = next_
      if (sign == "") { if (s ~ /^[\/\\]/) s = substr(s, 2); else out = out "." }
    }
  }
  function cut_tops(s,   i) { for (i = 1; i <= tops; i++) if (length(TOP[i]) > 1 && TOP[i] !~ /^[A-Za-z]:$/) s = without(s, TOP[i], ""); return s }
  function last_part(s) { sub(/^.*[\/\\]/, "", s); return s }
  # The file of a test, from the top level: many tools write its full path, and
  # a full path can carry a user name into a public log. Of a file that is not
  # below the top level only the last part is kept.
  function place(s) {
    sub(/^file:\/\//, "", s); if (s ~ /^\/[A-Za-z]:/) s = substr(s, 2)
    s = cut_tops(s)
    if (s ~ /^[\/\\]|^[A-Za-z]:|:\/\/|(^|[\/\\])[.][.][\/\\]/) s = last_part(s)
    gsub(/\\/, "/", s)
    return s
  }
  # A class or a name is a path only when all of it is one: `/api/users` is what
  # many a test is called.
  function maybe_place(s) {
    s = cut_tops(s)
    if (s ~ /^file:\/\/|^[A-Za-z]:[\/\\]|^\\\\/ || s ~ /^\/[^ ]*[.][A-Za-z0-9]+$/) return place(s)
    return s
  }
  # The name of a test, fit to print, after its file and its class: Node calls
  # each test at the top of a file by one class. It is put together and then
  # cleaned as one text. What can disguise text, in hidden-chars.sh, is written
  # here as bytes, as awk reads them, and becomes a question mark.
  function named(file, class, name,   s, t, i) {
    file = place(file); class = maybe_place(class)
    s = cut_tops((file != "" && file != class ? file " > " : "") (class != "" ? class " > " : "") maybe_place(name))
    for (i = 1; i <= homes; i++) if (length(HOME[i]) > 1) s = without(s, HOME[i], "~")
    gsub(/[\001-\037\177]/, " ", s)
    if (s ~ /[\200-\377]/) {
      gsub(/\302[\200-\237\255]|\315\217|\330\234/, "?", s)
      gsub(/\341\205[\237\240]|\341\236[\264\265]|\341\240[\213-\217]|\342\200[\213-\217\250-\256]|\342\201[\240-\257]/, "?", s)
      gsub(/\343\205\244|\357\270[\200-\217]|\357\273\277|\357\276\240|\357\277[\260-\273]/, "?", s)
      gsub(/\360\233\262[\240-\243]|\360\235\205[\263-\272]|\363\240[\200-\277][\200-\277]/, "?", s)
      # What is left without each letter of UTF-8 is no letter.
      t = s; gsub(/[\302-\337][\200-\277]|\340[\240-\277][\200-\277]|[\341-\354\356\357][\200-\277][\200-\277]|\355[\200-\237][\200-\277]/, "", t)
      gsub(/\360[\220-\277][\200-\277][\200-\277]|[\361-\363][\200-\277][\200-\277][\200-\277]|\364[\200-\217][\200-\277][\200-\277]/, "", t)
      if (t ~ /[\200-\377]/) gsub(/[\200-\377]/, "?", s)
    }
    if (length(s) > 300) { t = length(s); s = substr(s, 1, 300); sub(/[\300-\377][\200-\277]*$/, "", s); s = s " [cut, " t " bytes]" }
    return s
  }
  # An attribute that says yes: some tools name a failure in one, and write no
  # element for it. What may be empty has a `?` behind its group: the awk of
  # macOS stops at a group with an empty choice in it.
  function says(a) { return (a in A) && tolower(A[a]) !~ /^(0|no|none|false)?$/ }
  # The reason of a skipped test in all its parts, of which the test itself may
  # hold one: they are judged as one text when the test is closed.
  function take(t) { if (length(note) <= 10000) note = note t }
  function text(t) { if (taking) take(plain(t)); if (depth == 0 && t !~ /^[ \t\r\n]*$/) { flaw(roots ? "it goes on after its end" : "it is no XML"); return 0 } return 1 }
  function state_of(v) {
    v = tolower(v)
    if (v ~ /^(run|completed|passed|pass|ok|success|successful)$/) return 0
    if (v ~ /^(failed|failure|fail|error|errored)$/) { bad = 1; return 0 }
    if (v ~ /^(skipped|skip|notrun|disabled|ignored|suppressed|pending)$/) { gone = 1; return 0 }
    return 1
  }
  function enter(name,   up, k) {
    up = depth ? kind[depth] : "none"
    if (up == "none") {
      if (roots++) { flaw("it goes on after its end"); return 0 }
      if (name != "testsuites" && name != "testsuite") { flaw("its root is <" safe(name) ">, and a JUnit report starts with <testsuites> or <testsuite>"); return 0 }
      k = "suite"
    } else if (up == "suite") {
      k = "in"
      if (name == "testsuite" || name == "testsuites") k = "suite"
      else if (name == "testcase") k = "case"
      else if (name == "failure" || name == "error") { nots++; listed[depth]++ }
      else if (name != "properties" && name != "system-out" && name != "system-err") flaw("a suite holds <" safe(name) ">, which this reader does not know")
    } else if (up == "case") {
      k = "in"
      if (name ~ /^(failure|error|flakyFailure|flakyError|rerunFailure|rerunError)$/) bad = 1
      else if (name == "skipped") {
        gone = 1; taking = depth + 1; take(" " A["message"] " ")
        if (tolower(A["type"]) !~ /^(skip|skipped|ignored|disabled|notrun|pending|pytest[.]skip)?$/) hope = 1
      }
      else if (name != "properties" && name != "system-out" && name != "system-err") flaw("a test holds <" safe(name) ">, which this reader does not know")
    } else {
      k = "in"
      if (taking) flaw("a skip holds <" safe(name) ">, which this reader does not know")
    }
    el[++depth] = name; kind[depth] = k
    if (k == "case") {
      hope = 0; gone = says("disabled") || says("ignored") || says("notrun"); note = A["message"]
      bad = says("failure") || says("error") || says("flakyFailure") || says("flakyError") || says("rerunFailure") || says("rerunError")
      if (says("skipped")) { gone = 1; if (tolower(A["skipped"]) !~ /^(true|yes|1|skip|skipped)$/) hope = 1 }
      its_file = (A["file"] != "") ? A["file"] : file_of[depth - 1]; its_class = A["classname"]; its_name = A["name"]
      if (("status" in A) && state_of(A["status"])) flaw("a test has the status \047" safe(A["status"]) "\047, which this reader does not know")
      if (("result" in A) && state_of(A["result"])) flaw("a test has the result \047" safe(A["result"]) "\047, which this reader does not know")
    }
    if (k == "suite") {
      all[depth] = 0; own[depth] = 0; left_out[depth] = 0; listed[depth] = 0
      file_of[depth] = (A["file"] != "") ? A["file"] : (depth > 1 ? file_of[depth - 1] : "")
      told[depth] = ("tests" in A) && whole(A["tests"])
      said[depth] = count_of("tests", "tests")
      saidbad[depth] = count_of("failures", "failures") + count_of("errors", "errors")
      saidout[depth] = count_of("skipped", "skipped")
      if (count_of("disabled", "disabled") > saidout[depth]) saidout[depth] = A["disabled"] + 0
      bad = 0; gone = 0
      if (("status" in A) && state_of(A["status"])) flaw("a suite has the status \047" safe(A["status"]) "\047, which this reader does not know")
      if (("result" in A) && state_of(A["result"])) flaw("a suite has the result \047" safe(A["result"]) "\047, which this reader does not know")
      if (bad && saidbad[depth] == 0) saidbad[depth] = 1
      if (gone && saidout[depth] == 0) saidout[depth] = 1
    }
    return 1
  }
  function leave(   k, d, v) {
    d = depth; k = kind[d]; depth--
    taking = 0
    if (k == "case") {
      if (gone && !hope && hopeful(note)) hope = 1
      cases++; all[d - 1]++; own[d - 1]++; if (!bad) good++
      if (bad) { nots++; listed[d - 1]++; if (++fails <= 200) failed = failed "\n" named(its_file, its_class, its_name) }
      else if (hope) { todos++; left_out[d - 1]++ }
      else if (gone) { skips++; left_out[d - 1]++ }
    }
    if (k != "suite") return
    v = said[d]
    if (told[d] && v != all[d] && v != own[d]) flaw("a suite declares " v " tests, and " all[d] (all[d] == 1 ? " is" : " are") " listed")
    if (saidbad[d] > listed[d]) { nots += saidbad[d] - listed[d]; listed[d] = saidbad[d] }
    if (saidout[d] > left_out[d]) flaw("a suite declares " saidout[d] " skipped, and " left_out[d] (left_out[d] == 1 ? " is" : " are") " listed")
    if (d > 1) { all[d - 1] += all[d]; if (all[d] > 0) own[d - 1]++; left_out[d - 1] += left_out[d]; listed[d - 1] += listed[d] }
  }
  # A start tag, without its `<`: its name, then name="value" pairs.
  # Those of a suite, a test and a skip are read, so they are decoded here, once.
  function tag(r,   name, a, q, p, v) {
    if (!match(r, /^[A-Za-z_][^ \t\r\n\/>]*/)) { flaw("it holds a tag that cannot be read"); return 0 }
    name = substr(r, 1, RLENGTH); r = substr(r, RLENGTH + 1)
    split("", A)
    while (1) {
      sub(/^[ \t\r\n]+/, "", r)
      if (substr(r, 1, 1) == ">") { if (!enter(name)) return 0; return text(substr(r, 2)) }
      if (substr(r, 1, 2) == "/>") { if (!enter(name)) return 0; leave(); return text(substr(r, 3)) }
      if (!match(r, /^[^ \t\r\n=\/>"\047]+[ \t\r\n]*=[ \t\r\n]*["\047]/)) { flaw("it holds a tag that cannot be read"); return 0 }
      a = substr(r, 1, RLENGTH - 1); q = substr(r, RLENGTH, 1); r = substr(r, RLENGTH + 1)
      sub(/[ \t\r\n]*=[ \t\r\n]*$/, "", a)
      p = index(r, q)
      if (!p || a in A) { flaw("it holds a tag that cannot be read"); return 0 }
      v = substr(r, 1, p - 1); r = substr(r, p + 1)
      A[a] = (index(v, "&") && name ~ /^(testsuites?|testcase|skipped)$/) ? plain(v) : v
    }
  }
  # read_one <file> — by the `<` each tag starts with. awk drops such a sign at
  # the very end, so a file that read well is asked for its last line.
  function read_one(file,   r, got, rest0) {
    rest0 = rest; read_tags(file); close(file)
    if (rest != rest0) return
    RS = "\n"; r = ""
    while ((getline got < file) > 0) r = got
    RS = "<"; close(file)
    if (r ~ /<$/) flaw("it ends before it is closed: the run stopped while it was written")
  }
  function read_tags(file,   r, got, first, over, p, name, before, again) {
    depth = 0; taking = 0; roots = 0; first = 1; over = ""; before = cases
    while ((got = (getline r < file)) > 0) {
      n++
      if (first) { first = 0; sub(/^\357\273\277/, "", r); if (!text(r)) return; continue }
      again = (over == "]]>")
      if (over == "" && substr(r, 1, 3) == "!--") { over = "-->"; r = substr(r, 4) }
      else if (over == "" && substr(r, 1, 8) == "![CDATA[" && depth > 0) { over = "]]>"; r = substr(r, 9) }
      else if (over == "" && substr(r, 1, 1) == "?") { over = "?>"; r = substr(r, 2) }
      if (over != "") {
        p = index(r, over)
        # A comment holds no `--`: a file cut and written on again may.
        if (over == "-->" && index(r, "--") && index(r, "--") != p) { flaw("it holds a comment that cannot be read"); return }
        # A CDATA part is text as it stands; a `<` in it ended the record before.
        if (taking && over == "]]>") take((again ? "<" : "") (p ? substr(r, 1, p - 1) : r))
        if (p) { r = substr(r, p + length(over)); over = ""; if (!text(r)) return }
        continue
      }
      if (substr(r, 1, 1) == "!") { flaw("it holds a DOCTYPE or another declaration, and none is followed"); return }
      if (substr(r, 1, 1) == "/") {
        if (!match(r, /^\/[^ \t\r\n>]+[ \t\r\n]*>/)) { flaw("it holds a tag that cannot be read"); return }
        name = substr(r, 2, RLENGTH - 2); r = substr(r, RLENGTH + 1); sub(/[ \t\r\n]+$/, "", name)
        if (depth == 0 || el[depth] != name) { flaw("</" safe(name) "> closes nothing that is open"); return }
        leave()
        if (!text(r)) return
        continue
      }
      if (!tag(r)) return
    }
    if (got < 0) flaw("it cannot be read")
    else if (first) flaw("it is empty")
    else if (depth > 0 || over != "") flaw("it ends before it is closed: the run stopped while it was written")
    else if (roots == 0) flaw("it is no XML")
    else if (cases == before) flaw("it holds no test")
  }
  BEGIN {
    while ((getline name) > 0) { sub(/\r$/, "", name); if (name != "") F[++files] = name }
    tops = split(ENVIRON["REPORT_TOPS"], TOP, "\n"); homes = split(ENVIRON["REPORT_HOMES"], HOME, "\n")
    RS = "<"
    for (at = 1; at <= files; at++) { read_one(F[at]) }
    # Both are said: the caller puts the number that failed before a fault.
    if (rest != "") msg = rest
    else if (nots > 0) msg = "0\t" nots " failed"
    else if (todos > 0) msg = "0\t" todos " marked TODO, or no plain skip, and neither is a pass"
    else if (skips > 0) { msg = "0\t" skips " skipped, and a skip is not a pass"; only = (cases > skips) }
    printf "%d %d %d %d %d %d %d %d %d %s%s\n", n, files, cases, good, skips, todos, nots, stray, only, (msg == "" ? "OK" : msg), failed
    if (fails > 200) printf "and %d more\n", fails - 200
    exit
  }'

# report_list <paths, one a line> — sets RP_FILES, the report files under the
# current directory in the order given, each once, and TJ_MSG to the first thing
# wrong with the list. With RP_MARK set, each must be newer than it, and none of those
# in RP_FUTURE, which were newer before the run began. A path or a
# file at fault is left out, and the rest are still listed: they may name failed
# tests. The caller says the paths are safe to open: report_path did.
report_list() {
  local p f path_s seen=''
  RP_FILES=()
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    shown path_s "$p"
    if ! report_inside "$p/x"; then list_fault "the report '$path_s' leads out of the repository"; continue; fi
    report_files "$p"
    if [ "${#RP_IN[@]}" -eq 0 ]; then list_fault "the folder '$path_s' holds no .xml file: the command wrote none there"; continue; fi
    for f in "${RP_IN[@]}"; do
      shown path_s "$f"
      if [ ! -e "$f" ] && [ ! -L "$f" ]; then list_fault "the report '$path_s' is not there: the command did not write it"; continue; fi
      case "$f" in *$'\n'*) list_fault "the name of a report holds a line break: '$path_s'"; continue ;; esac
      if [ -L "$f" ] || [ ! -f "$f" ]; then list_fault "the report '$path_s' is no plain file"; continue; fi
      case $'\n'"${RP_FUTURE:-}" in *$'\n'"$f"$'\n'*)
        list_fault "the report '$path_s' had a date in the future when the run began, so it may be an older one: delete it"; continue ;;
      esac
      # bash 3.2 compares whole seconds, so a report of the same second reads
      # as old there: the suite runs again, and no old one ever reads as new.
      if [ -n "${RP_MARK:-}" ] && [ ! "$f" -nt "$RP_MARK" ]; then
        list_fault "the report '$path_s' is not newer than the start of this run, so it may be an older one"; continue
      fi
      case "$seen" in *$'\n'"$f"$'\n'*) continue ;; esac
      RP_FILES+=("$f"); seen="$seen"$'\n'"$f"$'\n'
    done
  done <<EOF
$1
EOF
  if [ "${#RP_FILES[@]}" -eq 0 ]; then list_fault "no report is named"; fi
}
list_fault() { TJ_MSG="${TJ_MSG:-$1}"; }

# report_judge <paths, one a line> [<mark>] — judges the reports under the
# current directory as one result, into the TJ_ names tap_judge sets. Dies only
# where no answer can be made.
report_judge() {
  local counts i path_s fault tops homes
  TJ_PLAN=0 TJ_OK=0 TJ_SKIP=0 TJ_TODO=0 TJ_NOT=0 TJ_STRAY=1 TJ_ONLY=0 TJ_MSG='' TJ_FAILED=''
  RP_MARK="${2:-}"
  report_list "$1"
  fault="$TJ_MSG"
  [ "${#RP_FILES[@]}" -gt 0 ] || return 0
  # The top level and the home folder in each form a tool may write them in: as
  # they are, with no link in them, and as Windows names them.
  tops="$PWD"$'\n'"$(pwd -P; pwd -W 2>/dev/null || true)"
  homes="${HOME:-}"$'\n'"$(cd -- "${HOME:-/}" 2>/dev/null && { pwd -P; pwd -W 2>/dev/null; } || true)"
  counts="$(printf './%s\n' "${RP_FILES[@]}" | REPORT_TOPS="$tops" REPORT_HOMES="$homes" LC_ALL=C awk -v BINMODE=3 "$REASON_AWK$JUNIT_AWK" 2>/dev/null)" || counts=''
  judged "$counts" || die "the reports cannot be read"
  if [ -n "$fault" ]; then
    TJ_ONLY=0 TJ_STRAY=$((TJ_STRAY + 1)) TJ_MSG="$fault"
    if [ "$TJ_NOT" -gt 0 ]; then TJ_MSG="$TJ_NOT failed, and $fault"; fi
    return 0
  fi
  [ -n "$TJ_MSG" ] || return 0
  # The message starts with the place of its report in the list, or 0.
  i="${TJ_MSG%%$'\t'*}"; TJ_MSG="${TJ_MSG#*$'\t'}"
  if [ "$i" -gt 0 ]; then
    shown path_s "${RP_FILES[$((i - 1))]}"; TJ_MSG="the report '$path_s': $TJ_MSG"
    if [ "$TJ_NOT" -gt 0 ]; then TJ_MSG="$TJ_NOT failed, and $TJ_MSG"; fi
  fi
}

# say_failed — the names of the failed tests a report gave, on stderr.
TJ_FAILED='' RP_FUTURE=''
say_failed() { if [ -n "$TJ_FAILED" ]; then printf 'failed tests:\n%s\n' "$TJ_FAILED" >&2; fi; }

# keep_reports <feature> <rc> — at F.5, copies the reports of a run that is not
# green into one new file in the run's folder, and says its name on stderr. A
# name alone does not show that a failure of J is the one the baseline has: J
# compares what the reports say, and by then the command has written over them.
# A new file each time: an older baseline may still name an older one. A line of
# a report starts with `| `, so none reads as the line that names the next.
keep_reports() {
  local out
  if [ "$SK_PHASE" != F.5 ] || [ "${#RP_FILES[@]}" -eq 0 ]; then return 0; fi
  if [ -z "$TJ_MSG" ] && [ "$((10#$2))" -eq 0 ]; then return 0; fi
  if out="$(mktemp "$(run_dir "$1")/baseline-report.XXXXXX")"; then
    # shellcheck disable=SC2016 # an awk program: its $ names are awk's
    if printf '%s\n' "${RP_FILES[@]}" | LC_ALL=C awk -v BINMODE=3 '{
           sub(/\r$/, ""); f = $0; print "== " f
           while ((got = (getline line < ("./" f))) > 0) print "| " line
           if (got < 0) bad = 1
           close("./" f)
         }
         END { exit bad }' > "$out" && printf '== end\n' >> "$out"; then
      printf 'reports kept: %s\n' "$out" >&2
      return 0
    fi
    rm -f "$out"
  fi
  warn "the reports of this run could not be kept: J has the names alone to compare"
}

# report-check <file or folder>... — judges reports as suite-record does, but
# for their age, so a person can try a testReport before a run needs it: what it
# names may have failed in an older run, and is no baseline. Exit 0
# prints one summary line; anything else exits 1 with the reason, and the names
# of the failed tests.
cmd_report_check() {
  local paths='' p
  [ $# -ge 1 ] || die "usage: progress.sh report-check <report file or folder>..."
  for p in "$@"; do
    report_path "$p" || die "$RP_WHY"
    paths="$paths$RP_PATH"$'\n'
  done
  report_judge "$paths"
  if [ -n "$TJ_MSG" ]; then warn "$TJ_MSG"; say_failed; exit 1; fi
  printf 'report ok: %s tests, 0 skipped, 0 failed\n' "$TJ_PLAN"
}

# report_path <path> — sets RP_PATH to the path in its one form, with no `./`,
# no double slash and no slash at the end; returns 1 with the reason in RP_WHY
# for a path that is not one below the current directory.
report_path() {
  local p="$1" path_s
  shown path_s "$1"
  RP_WHY="a report path is relative to the repository's top level and stays inside it, and '$path_s' is not"
  case "$p" in ''|/*|*[[:cntrl:]]*|[A-Za-z]:*|*\\*) return 1 ;; esac
  while case "$p" in *//*) true ;; *) false ;; esac; do p="${p%%//*}/${p#*//}"; done
  while case "$p" in ./*) true ;; *) false ;; esac; do p="${p#./}"; done
  while case "$p" in */./*) true ;; *) false ;; esac; do p="${p%%/./*}/${p#*/./}"; done
  p="${p%/.}"; p="${p%/}"
  case "/$p/" in //|/./|*/../*) return 1 ;; esac
  RP_PATH="$p"
}

cmd_suite_key() {
  local why=''
  [ $# -eq 1 ] || die "usage: suite-key <feature>"
  need_git_top
  rm -f "$(suite_mark "$1")"
  SK_WANT=1
  if ! suite_key "$1"; then
    SK_KEY=- why="$SK_WHY"
    if [ "$SK_MODE" = off ]; then SK_FILES="$(files_now)" || SK_FILES=''; fi
  fi
  last_suite started
  # The start is marked with no key too: suite-record, given `-` for the key,
  # keeps nothing and still names the failed tests of this run's report.
  if [ -n "$SK_REPORT" ]; then suite_begin "$1"; fi
  [ "$SK_KEY" != - ] || die "no suite key: $why"
  printf '%s\n' "$SK_KEY"
}

# suite_begin <feature> — marks the start of a run whose report is a file: the
# key, or `-`, then what report_setup prints, then the reports that are newer
# than the mark already, then `end`: a mark without it is not whole, and is none.
# Such a one has a date in the future: were it left
# behind by a command that writes nothing, it would read as this run's. So there
# is no key then, which goes into SK_KEY and the caller's why.
suite_begin() {
  local mark setup f
  mark="$(suite_mark "$1")"; SK_START="$mark.$$"
  : > "$SK_START" || die "no suite key: the start of the run could not be marked"
  if report_there "$SK_REPORT" "$SK_START"; then
    shown f "${RP_FOUND%%$'\n'*}"
    SK_KEY=- why="${why:+$why; and }the report '$f' has a date in the future, so an old report could read as a new one: delete it"
  fi
  setup="$(report_setup)"
  if ! printf '%s\n%s\n%send\n' "$SK_KEY" "$setup" "$RP_FOUND" > "$SK_START" || ! mv -f "$SK_START" "$mark"; then
    die "no suite key: the start of the run could not be marked"
  fi
  SK_START=''
}

# report_setup — the command and the reports the state file names, as one id: a
# start belongs to them, so a report named later is not read as that run's.
report_setup() { printf '%s\0%s' "$SK_CMD" "$SK_REPORT" | git hash-object --stdin || die "could not hash the test setup"; }

# suite-record <feature> <key> <tap file> <rc> — the key is suite-key's,
# taken BEFORE the command ran. Files that no longer have that key when the
# result is recorded — a test left a file behind, a file changed meanwhile
# — record nothing: a result is kept only for the files it ran on. A change
# the key cannot see is not refused: a file a test changed and restored, or
# wrote where git ignores it. The verdict is green only for exit code 0 and
# a TAP file tap-check passes, or, where config.testReport is set, reports
# that are whole, green and of this run; the TAP file is then kept to be read
# and not judged. A red result is recorded too, with its reason, so the latest
# result on a set of files is the one that stands, and lookup never reuses
# a red one. The reason goes to stderr: a suite that failed, and one that
# passed with a result that cannot be read, call for different things. Under it
# comes the name of each test a report calls failed: F.5 and J need the names, and
# the command may have printed none. A run that had no key is recorded with `-`:
# nothing is kept, and the names are said where the report is of that run.
cmd_suite_record() {
  local key="${2:-}" tap="${3:-}" rc="${4:-}" mark began='' setup='' line why=''
  [ $# -eq 4 ] || die "usage: suite-record <feature> <key> <tap-file> <rc>"
  need_git_top
  # One start serves one call, whatever comes of it, so it is taken before
  # anything can refuse: the files may be put back as they were, and the report
  # would then be of others. The trap removes it.
  mark="$(suite_mark "$1")" RP_FUTURE=''
  if [ -f "$mark" ]; then
    { IFS= read -r began || true; IFS= read -r setup || true
      while IFS= read -r line; do RP_FUTURE="$RP_FUTURE$line"$'\n'; done; } < "$mark"
    # No report has the name of its last line, which so may stay in the list.
    case $'\n'"$RP_FUTURE" in *$'\nend\n') ;; *) began='' ;; esac
    if [ "$began" = "$key" ]; then
      SK_START="$mark.$$"
      mv -f "$mark" "$SK_START" || die "nothing recorded — the mark of the run's start could not be taken away"
    else began=''; fi
  fi
  case "$rc" in [0-9]|[0-9][0-9]|[0-9][0-9][0-9]) ;; *) die "the exit code '$rc' is not a number from 0 to 999" ;; esac
  if [ ! -f "$tap" ] || [ ! -r "$tap" ]; then die "the TAP file does not exist or cannot be read"; fi
  SK_WANT=1
  if ! suite_key "$1"; then
    why="no suite key now: $SK_WHY"
    if [ "$SK_MODE" = off ]; then SK_FILES="$(files_now)" || SK_FILES=''; fi
  elif [ "$key" = - ]; then why="there was no suite key when the run began"
  elif [ "$key" != "$SK_KEY" ]; then why="what the key covers (the files, the git state its mode reads, the command, the platform) is not what it was when the key was taken"; fi
  last_suite_began
  if [ -n "$SK_REPORT" ]; then
    [ -n "$began" ] || die "nothing recorded — ${why:-no start is marked for this key: run suite-key right before the command, once for each run}"
    [ "$setup" = "$(report_setup)" ] || die "nothing recorded — config.testCommand or config.testReport is not what it was when the run began, so no report is read"
    report_judge "$SK_REPORT" "$SK_START"
  fi
  # The next run writes over the report, so what it says is said here too.
  if [ -n "$why" ]; then
    warn "nothing recorded — $why"
    [ -n "$SK_REPORT" ] || tap_judge "$tap"
    [ "$LS_FILES" = "$SK_FILES" ] || SK_FILES=''
    suite_verdict "$rc"
    last_suite "done" "$rc"
    if [ -n "$SK_REPORT" ]; then
      warn "the command exited $((10#$rc)), and its report ${TJ_MSG:+says: }${TJ_MSG:-names no failed test}"
      say_failed; keep_reports "$1" "$rc"
    fi
    exit 1
  fi
  [ -n "$SK_REPORT" ] || tap_judge "$tap"
  suite_write_record "$1" "$tap" "$rc" "$SK_PHASE"
  last_suite "done" "$rc"
  if [ -n "$SW_WHY" ]; then
    warn "this result is red: $SW_WHY$(skips_hint "$rc")"
    say_failed
    if [ -n "$SK_REPORT" ]; then keep_reports "$1" "$rc"; fi
  fi
  base_weigh "$1" "$rc"
}

# skips_hint — the setting that would let N cite the result just judged, named
# only where skips are all that is wrong with it and the setting is off.
skips_hint() {
  if [ "$TJ_ONLY" = 1 ] && [ "$SK_SKIPS" != yes ] && [ "$((10#$1))" -eq 0 ]; then
    printf ' — with config.suiteReuseSkips true, N may cite such a result of J'
  fi
}

# suite_verdict <rc> — what the exit code and the TJ_ counts say together:
# SW_VERDICT, green or red, SW_WHY and SW_ONLY, as suite_write_record says.
suite_verdict() {
  SW_VERDICT=red SW_WHY='' SW_ONLY=false
  if [ "$((10#$1))" -ne 0 ]; then
    SW_WHY="the command exited $((10#$1)), and its result ${TJ_MSG:+says: }${TJ_MSG:-names no failed test}"
  elif [ -n "$TJ_MSG" ]; then
    SW_WHY="the command exited 0, and its result cannot be cited: $TJ_MSG"
    if [ "$TJ_ONLY" = 1 ]; then SW_ONLY=true; fi
  else
    SW_VERDICT=green
  fi
}

# suite_write_record <feature> <tap path> <rc> <phase> — writes the record for
# SK_KEY from the SK_* values the key set and the TJ_* counts tap_judge or
# report_judge set, into SUITE_DIR, and prints its verdict. SW_WHY is why it is
# red, or empty. onlySkips says that skips are all that is wrong with it. The one writer of a record, for
# suite-record and for the base suite runner, which calls it from the main
# tree's top level once its checkout's key is taken.
suite_write_record() {
  local tap="$2" rc="$3" dir="$SUITE_DIR" out tmp
  suite_verdict "$rc"
  mkdir -p "$dir"
  out="$dir/$SK_KEY.json"
  # A temporary name of this call's own: two records on one key never write
  # one file.
  tmp="$(mktemp "$dir/.record.XXXXXX")" || die "could not make a temporary record"
  # The probed -b: a native Windows jq writes no CR, so a record is the same
  # bytes on every system, and jq 1.6, which has no -b, still writes one.
  # tree is HEAD's tree when the result was recorded, kept to be read, never
  # compared.
  # shellcheck disable=SC2016 # a jq program: its $ names are jq's
  if ! jq ${JQB:+"$JQB"} -n --arg key "$SK_KEY" --arg mode "$SK_MODE" --arg head "$SK_HEAD" --arg tree "$SK_TREE" --arg bytes "$SK_BYTES" --arg command "$SK_CMD" --arg platform "$SK_PLAT" \
       --arg verdict "$SW_VERDICT" --arg feature "$1" --arg tap "$tap" --arg at "$(now)" \
       --argjson plan "$TJ_PLAN" --argjson ok "$TJ_OK" --argjson skipped "$TJ_SKIP" --argjson todo "$TJ_TODO" --argjson notOk "$TJ_NOT" \
       --argjson nonTap "$TJ_STRAY" --argjson rc "$((10#$rc))" --argjson pol "$SUITE_POLICY" \
       --arg report "$SK_REPORT" --arg why "$SW_WHY" --arg phase "$4" --argjson only "$SW_ONLY" --arg run "${SK_RUN#$'\t'}" \
       '{key: $key, policy: $pol, mode: $mode, head: $head, tree: $tree, bytes: $bytes, command: $command, platform: $platform,
         report: ($report | split("\n")), verdict: $verdict, why: $why, onlySkips: $only, phase: $phase,
         plan: $plan, ok: $ok, skipped: $skipped, todo: $todo, notOk: $notOk, nonTap: $nonTap, rc: $rc,
         recordedAt: $at, feature: $feature, run: $run, tap: $tap}' > "$tmp"; then
    rm -f "$tmp"; die "the suite record could not be written"
  fi
  mv "$tmp" "$out"
  printf '%s\n' "$SW_VERDICT"
}

# suite-lookup <feature> [--base] [--cite] — exit 0 only for a GREEN record whose
# files, command and platform are these, printing the record's path and a
# summary line; exit 1, the reason on stderr, for anything else. The record
# may come from any run: a later run's F.5 reuses an earlier run's result on
# the same files. With config.suiteReuseSkips true, and only while the run is in
# N and without --base, a result of this run's J is cited too when skips are
# all that is wrong with it: the line says how many. Its counts are judged again here — whole numbers, none
# below zero, no skip, no TODO — so a record edited by hand to read green without the
# counts of one is not reused. With --base, for F.5 alone: when these files
# have no record that can be read, the files without the run's untracked spec directory
# are looked up too — the baseline is the tree before this feature, and the
# spec directory is the feature's own. A red record of these exact files is
# news of them, and no green one of the narrower set is cited over it. The summary names what the record
# stands for, so a cited baseline can be checked by whoever reads it: the
# counts, when and by which run it was recorded, the commit it ran on (the
# tree under files, which keys no commit), and the command as a JSON
# string, which keeps a quote or a line break in it on the one line. The
# tree is never compared, so it is printed only when it is an object id: a
# hand-edited one could otherwise print any text into the cited line.
# shellcheck disable=SC2016 # a jq program: its $ names are jq's
SUITE_LOOKUP_JQ='
  def clean: tostring | gsub("[\u0000-\u001f\u007f]"; "?");
  def judged: [.plan, .ok, .skipped, .todo, .notOk, .nonTap, .rc] | all(type == "number" and . == floor and . >= 0);
  def cited: "1..\(.plan), \(.ok) ok (\(.skipped) skipped), 0 not ok, exit 0 — recorded \(.recordedAt | clean) by run \(.feature | clean)"
        + (if (.head | type) == "string" and .head != "" then " on commit \(.head)"
           elif (.tree | type) == "string" and (.tree | test("^[0-9a-f]{40}([0-9a-f]{24})?$")) then " on tree \(.tree)"
           else " on a tree it does not name" end)
        + ", command \(.command | @json)";
  if length != 1 or (.[0] | type) != "object" then "unreadable"
  else .[0]
  | if .policy != $pol then "policy"
    elif .key != $k or .mode != $mo or .head != $h or .bytes != $b or .command != $c or .platform != $p or .report != ($r | split("\n")) then "another"
    elif .verdict == "green" and judged
         and .rc == 0 and .notOk == 0 and .nonTap == 0 and .skipped == 0 and .todo == 0 and .plan >= 1 and .ok == .plan and .onlySkips == false and .why == ""
      then "green\u001f" + cited
    elif $skips != "" and $skips == .feature and $run != "" and $run == .run and .verdict == "red" and .onlySkips == true and .phase == "J" and judged
         and .why == "the command exited 0, and its result cannot be cited: \(.skipped) skipped, and a skip is not a pass"
         and .rc == 0 and .notOk == 0 and .nonTap == 0 and .todo == 0 and .skipped >= 1 and .ok > .skipped and .ok == .plan
      then "green\u001f" + cited + " — \(.skipped) skipped, and cited by config.suiteReuseSkips"
    else "red\u001f" + (.why // "" | clean | .[:400]) + (if .onlySkips == true and $skips == "" then "\u001fskips" else "" end) end
  end'

# suite_lookup_one [<feature>] — prints and returns 0 for a green record on
# SK_KEY; returns 1 with the reason in LK_WHY for anything else, LK_RED being 1
# when the record is one of these files and is red. With the feature, a record
# of that run's J with skips alone is cited as well.
suite_lookup_one() {
  local rec v
  LK_RED=''
  rec="$SUITE_DIR/$SK_KEY.json"
  if [ ! -f "$rec" ]; then LK_WHY="none is recorded for these files, command and platform under suiteReuse $SK_MODE"; return 1; fi
  v="$(jqs -s --arg k "$SK_KEY" --arg mo "$SK_MODE" --arg h "$SK_HEAD" --arg b "$SK_BYTES" --arg c "$SK_CMD" --arg p "$SK_PLAT" --argjson pol "$SUITE_POLICY" --arg r "$SK_REPORT" --arg skips "${1:-}" --arg run "${SK_RUN#$'\t'}" "$SUITE_LOOKUP_JQ" "$rec" 2>/dev/null)" || v=unreadable
  case "${v%%$'\x1f'*}" in
    green)   printf '%s\n%s' "$rec" "${v#*$'\x1f'}"
             if [ -n "$SK_LEAVE" ]; then printf ' — for these files without the untracked %s' "$SK_LEAVE"; fi
             printf '\n'; return 0 ;;
    red)     LK_RED=1
             LK_WHY="the result recorded for these files is red, and a red result is never reused: run the suite"
             v="${v#*$'\x1f'}"
             if [ -n "${v%%$'\x1f'*}" ]; then LK_WHY="$LK_WHY — ${v%%$'\x1f'*}"; fi
             case "$v" in *$'\x1f'skips) if [ "$SK_SKIPS" != yes ]; then LK_WHY="$LK_WHY — with config.suiteReuseSkips true, N may cite such a result of J"; fi ;; esac ;;
    policy)  LK_WHY="$rec was judged by other counting rules: run the suite" ;;
    another) LK_WHY="$rec records other files, another command, platform or mode" ;;
    *)       LK_WHY="$rec is not one readable record" ;;
  esac
  return 1
}

# suite_cited <c or nothing> — with --cite, the result just found is the run's
# last one, in the phase that cites it. Without it a look records nothing.
suite_cited() {
  local tmp=''
  [ -n "$1" ] || return 0
  if tmp="$(mktemp "$LS_FILE.XXXXXX")" \
    && jq ${JQB:+"$JQB"} --arg phase "${SK_PHASE#$'\t'}" --arg a "${SK_ATTEMPT#$'\t'}" --arg files "$SK_FILES" --arg at "$(now)" --arg head "$(last_suite_commit)" \
         '{v: 1, status: "cited", phase: $phase, attempt: (if $a == "" then null else ($a | tonumber) end), at: $at, files: (if $files == "" then null else $files end),
           verdict: "green", why: "", plan, ok, skipped, rc, recordedAt, feature}
           + (if $head == "" then {} else {head: $head} end)' "$SUITE_DIR/$SK_KEY.json" > "$tmp" \
    && mv -f "$tmp" "$LS_FILE"; then return 0; fi
  rm -f "$tmp" "$LS_FILE"
  warn "the citation could not be written down for the summary at the end"
}

cmd_suite_lookup() {
  local first skips='' f="$1" base='' cite=''
  shift
  while [ $# -gt 0 ]; do
    case "$1:$base$cite" in
      --base:|--base:c) base=b ;;
      --cite:|--cite:b) cite=c ;;
      *) die "usage: suite-lookup <feature> [--base] [--cite]" ;;
    esac
    shift
  done
  set -- "$f" ${base:+--base}
  SK_WANT="$cite"
  need_git_top
  if ! suite_key "$1"; then die "no reusable result — no suite key: $SK_WHY"; fi
  if [ $# -eq 1 ] && [ "$SK_SKIPS" = yes ] && [ "$SK_PHASE" = N ]; then skips="$1"; fi
  if suite_lookup_one "$skips"; then suite_cited "$cite"; return 0; fi
  if [ $# -eq 1 ] || [ -n "$LK_RED" ]; then die "no reusable result — $LK_WHY"; fi
  first="$LK_WHY"
  if ! suite_key "$1" base; then die "no reusable result — $first; and none without the spec directory: $SK_WHY"; fi
  if suite_lookup_one; then suite_cited "$cite"; return 0; fi
  die "no reusable result — $first; and without the untracked $SK_LEAVE, $LK_WHY"
}

# --- the base suite run -------------------------------------------------------
# suite-base <feature> start|wait. B starts the full test command in the
# background on a detached checkout of HEAD's commit — the base commit, as
# the branch has no commit of its own yet — and records the result with the
# same key and writer as suite-record, so F.5's suite-lookup --base finds it
# like any other record. The contract, the bookkeeping files and the
# measurements: specs/053-f5-cites-main-suite/ (contracts/suite-base.md,
# data-model.md, research.md R1).
#
# Why a detached git worktree, in a temporary folder outside the work tree:
# it shares the repository's configuration (line endings, filters,
# info/exclude), so its files hold the same bytes, and its index is built
# from the same commit. A clone carries no local configuration; a checkout
# inside the tree would put a second copy of the repository where a test
# walking the file system would read it. start compares the checkout's key
# with these files' --base key before it starts anything, so it never runs a
# suite whose record F.5 could not cite.
#
# What it cannot see: files git ignores. The checkout holds none — no
# dependency folder, no build output — so a suite that needs them is red
# there and nothing is cited, and a suite an ignored file breaks in the main
# tree can be green there. A red is never cited; a green the main tree would
# not pass only makes J stricter. For such a suite, set suiteReuse off.
#
# What it never does: merge, push, fetch, create or delete a branch, change
# the main tree's HEAD, index or files, take the repository lock, or write
# the state file. It signals only the ids it wrote in its bookkeeping, and
# the runner's only while its heartbeat is fresh: on a resume a recorded id
# may belong to another program by now. It removes only the checkout it
# made, through git, and that checkout's own record in git.
BASE_USAGE="usage: suite-base <feature> start | peek | wait [--slice <seconds>] [--limit <seconds>]"
# The runner stops itself after this many seconds, or after the wait's limit
# where that is longer, so a suite that hangs on a run that never reaches
# F.5's wait still ends. It never does so inside a wait for it.
BASE_MAX=3600

# base_limit <feature> — prints config.baseWaitSeconds, the seconds F.5 waits:
# 900 when unset, and with a warning when it is no whole number from 1 to 86400.
base_limit() {
  local v
  v="$(jqs '.config.baseWaitSeconds? | if . == null then 900 elif type == "number" and . == floor and . >= 1 and . <= 86400 then floor else "?" end' "$(state_file "$1")" 2>/dev/null)" || v='?'
  case "$v" in ''|*[!0-9]*) warn "config.baseWaitSeconds is not a whole number from 1 to 86400: 900 is used"; v=900 ;; esac
  printf '%s' "$v"
}

# --- what the last base runs were worth ---------------------------------------
# A base suite whose result F.5 can never cite costs a full run each time, for
# nothing. So one small text file for each command, report, system and set of
# rules holds what the last ones came to: a count, the time, the reason. At 2
# and more nothing starts. A command that exited 0 with a result that cannot be
# cited is 3 at once: the next one is most likely the same. One that failed in
# the checkout and passed in the work tree at F.5 of the same run is 1, and 2
# when the next run says so again: a test that fails now and then must not stop
# it. One that failed at F.5 too begins the count again. A green base run removes the file, and at 3 any green result of the
# command does: a skip is gone, say. After 14 days it is not read. A stop and files that
# changed are never counted. It is no .json, so no reader of
# records meets it.
base_note() {
  local h
  # shellcheck disable=SC2016 # a jq program: its $ names are jq's
  h="$(jqs -n -c --arg c "$SK_CMD" --arg r "$SK_REPORT" --arg p "$(uname -s) $(uname -m)" --argjson pol "$SUITE_POLICY" \
    '{command: $c, report: $r, platform: $p, policy: $pol}' | git hash-object --stdin)" || return 1
  printf '%s/%s.base' "$SUITE_DIR" "$h"
}

# base_note_read <file> — sets BN_COUNT and BN_WHY; 0 for no file, one that is
# not one of these, and one older than 14 days.
base_note_read() {
  local at='' now
  BN_COUNT=0 BN_WHY=''
  [ -f "$1" ] || return 0
  { IFS= read -r BN_COUNT; IFS= read -r at; IFS= read -r BN_WHY; } < "$1" 2>/dev/null || true
  now="$(date +%s)"
  case "$BN_COUNT:$at" in [123]:[1-9]*) ;; *) BN_COUNT=0; return 0 ;; esac
  case "$at" in *[!0-9]*|????????????*) BN_COUNT=0; return 0 ;; esac
  if [ $((now - at)) -ge 1209600 ]; then BN_COUNT=0; fi
}

# base_note_write <file> <count> <reason>
base_note_write() {
  printf '%s\n%s\n%s\n' "$2" "$(date +%s)" "$3" > "$1.tmp.$$" && mv -f "$1.tmp.$$" "$1"
}

# base_learn <rc> <dir> — after the runner wrote its record: what it was worth.
# The exit code stays beside the outcome for F.5 to set its own against.
base_learn() {
  local note
  note="$(base_note)" || return 0
  if [ -z "$SW_WHY" ]; then rm -f "$note"
  elif [ "$1" -ne 0 ]; then base_put "$2/failed" "$1"
  else base_note_write "$note" 3 "$SW_WHY"
  fi
}

# base_weigh <feature> <rc> — a suite was run in the work tree and recorded:
# what that says of the base runs. At F.5, a command that exited 0 where this
# run's base suite had failed: the checkout lacks something.
base_weigh() {
  local failed note n=1
  if [ -z "$SW_WHY" ]; then
    for note in "$SUITE_DIR"/*.base; do
      [ -f "$note" ] || break
      note="$(base_note)" || break
      base_note_read "$note"
      if [ "$BN_COUNT" -eq 3 ]; then rm -f "$note"; fi
      break
    done
  fi
  failed="$(base_dir "$1")/failed"
  if [ "$SK_PHASE" != F.5 ] || [ ! -f "$failed" ]; then return 0; fi
  rm -f "$failed"
  note="$(base_note)" || return 0
  # It failed here too: the files are at fault and not the checkout.
  if [ "$((10#$2))" -ne 0 ]; then rm -f "$note"; return 0; fi
  base_note_read "$note"
  if [ "$BN_COUNT" -ge 1 ]; then n=2; fi
  base_note_write "$note" "$n" "the command failed in a checkout of the base commit and passed in the work tree, twice in a row" || true
}

base_dir() { printf '%s/base-suite' "$(run_dir "$1")"; }

# base_num <file> — prints the whole number of 1 or more the file holds, or
# returns 1. base_pid also refuses 1: no file of ours ever names init.
base_num() {
  local v
  v="$(cat "$1" 2>/dev/null)" || return 1
  case "$v" in ''|0*|*[!0-9]*) return 1 ;; esac
  printf '%s' "$v"
}
base_pid() {
  local v
  v="$(base_num "$1")" || return 1
  [ "$v" -gt 1 ] || return 1
  printf '%s' "$v"
}

# base_put <file> <line> — written whole, by rename, so a reader never sees
# half of it.
base_put() { printf '%s\n' "$2" > "$1.tmp" && mv -f "$1.tmp" "$1"; }

# base_tree_ok <path> — the checkout path is one this script made: an
# absolute path whose last two parts are dk-base-suite.<letters and digits>
# and tree, with no line break, no `.` or `..` part, no empty part, and no
# link where the folder above it is. The folder may be gone already.
base_tree_ok() {
  local d="${1%/tree}" name
  [ "$d/tree" = "$1" ] || return 1
  case "$1" in /*) ;; *) return 1 ;; esac
  case "$1" in *$'\n'*|*/../*|*/./*|*//*) return 1 ;; esac
  name="${d##*/}"
  case "$name" in dk-base-suite.?*) ;; *) return 1 ;; esac
  case "${name#dk-base-suite.}" in *[!A-Za-z0-9]*) return 1 ;; esac
  [ ! -L "$d" ]
}

# base_abs <git rev-parse option> — the folder git names, as an absolute
# path through cd, so git older than 2.31 (no --path-format) answers too.
base_abs() {
  local d
  d="$(git rev-parse "$1" 2>/dev/null)" || return 1
  (CDPATH='' cd -P -- "$d" 2>/dev/null && pwd -P)
}

# base_remove_tree <path> <admin> — removes the checkout through git, which
# refuses a folder that is not one of this repository's worktrees, then the
# temporary folder around it. When git refuses (its .git file is broken,
# say), the checkout's own record under the common git folder is removed
# instead, and only when that record points back at this checkout; never a
# repository-wide prune, which would drop the records of every worktree
# whose folder is away (an unmounted drive). Never fails the caller.
base_remove_tree() {
  local tree="$1" admin="$2" common back d
  base_tree_ok "$tree" || return 0
  d="${tree%/tree}"
  if ! git worktree remove --force "$tree" > /dev/null 2>&1; then
    common="$(base_abs --git-common-dir)" || common=''
    back="$(cat "$admin/gitdir" 2>/dev/null)" || back=''
    if [ -n "$common" ] && [ -n "$admin" ] && [ -d "$admin" ] && [ ! -L "$admin" ]; then
      case "${admin#"$common/worktrees/"}" in
        "$admin"|''|*/*) ;;
        *) case "$back" in */"${d##*/}"/tree/.git) rm -rf -- "$admin" 2> /dev/null || true ;; esac ;;
      esac
    fi
  fi
  rm -rf -- "${tree%/tree}" 2> /dev/null || true
  return 0
}

cmd_suite_base() {
  local f="$1" sub="${2:-}"
  case "$sub" in
    start) [ $# -eq 2 ] || die "$BASE_USAGE"; base_start "$f" ;;
    peek)  [ $# -eq 2 ] || die "$BASE_USAGE"; base_peek "$f" ;;
    wait)  shift 2; base_wait "$f" "$@" ;;
    *) die "$BASE_USAGE" ;;
  esac
}

# base_start <feature> — one line on stdout. Run in B, once the state file,
# its config, artifacts.spec and the feature branch exist. Exit 0: started, or
# legally not started. Exit 1: a check could not be made, said on stderr; F.5
# then runs the suite. Exit 3: the run's own record cannot serve the start (no
# usable config.testCommand, or no spec file at artifacts.spec), which a run
# must not read as a legal "not started", and B stops on it. SK_FAULT marks
# those two.
base_start() {
  local f="$1" bd sf commit base_key tmp tree admin top pid from note
  need_git_top
  bd="$(base_dir "$f")"
  if [ -f "$bd/pid" ]; then
    printf 'base suite already started on commit %s\n' "$(cat "$bd/commit" 2>/dev/null || true)"; return 0
  fi
  sf="$(state_file "$f")"
  if [ -f "$sf" ] && [ "$(jqs "$RUN_END_JQ" "$sf" 2>/dev/null || true)" = abandoned ]; then
    printf 'base suite not started: the run was abandoned\n'; return 0
  fi
  if ! suite_key "$f" base; then
    printf 'base suite not started: %s\n' "$SK_WHY"
    [ -z "$SK_FAULT" ] || return 3
    return 0
  fi
  base_key="$SK_KEY"
  commit="$(git rev-parse --verify --quiet 'HEAD^{commit}')" || die "git rev-parse failed"
  if suite_lookup_one > /dev/null; then
    printf 'base suite not started: a green result is already recorded for commit %s\n' "$commit"; return 0
  fi
  # Most repositories hold no such file, and then nothing is hashed.
  for note in "$SUITE_DIR"/*.base; do
    [ -f "$note" ] || break
    note="$(base_note)" || break
    base_note_read "$note"
    if [ "$BN_COUNT" -ge 2 ]; then
      shown BN_WHY "$BN_WHY"
      printf 'base suite not started: its result would be of no use again: %s. To try again, change the command or config.testReport, wait 14 days, or delete %s\n' "$BN_WHY" "$note"
      return 0
    fi
    break
  done
  top="$(pwd -P)"
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/dk-base-suite.XXXXXX")" || die "could not make a temporary folder for the base checkout"
  tmp="$(CDPATH='' cd -P -- "$tmp" && pwd -P)" || die "could not read the temporary folder's path"
  case "$tmp/" in "$top/"*)
    rm -rf -- "$tmp"
    printf 'base suite not started: TMPDIR lies inside the work tree, and the checkout must lie outside it\n'; return 0 ;;
  esac
  tree="$tmp/tree"
  mkdir -p "$bd"
  if ! git worktree add --quiet --detach "$tree" "$commit" > /dev/null 2>> "$bd/runner.log"; then
    rm -rf -- "$tmp"
    die "base suite not started: git worktree add failed (see $bd/runner.log)"
  fi
  admin="$(cd "$tree" && base_abs --git-dir)" || admin=''
  # The checkout's key must be the one F.5 will look up. It is not when the
  # main tree differs from the base commit outside the spec directory — an
  # accepted .gitignore line, say — and a record made there could never be
  # cited, so nothing starts.
  # The scratch path is absolute: the key is taken inside the checkout.
  SK_SCRATCH="$(mktemp "$top/$(run_dir "$f")/suite-scratch.XXXXXX")" || die "could not make a scratch file"
  if ! ( cd "$tree" && suite_key_here "$SK_SCRATCH" && [ "$SK_KEY" = "$base_key" ] ) 2>> "$bd/runner.log"; then
    rm -f "$SK_SCRATCH"
    base_remove_tree "$tree" "$admin"
    printf 'base suite not started: the base commit'"'"'s files are not these files without the spec directory, so its result could never be cited\n'
    return 0
  fi
  rm -f "$SK_SCRATCH"
  base_put "$bd/commit" "$commit"
  base_put "$bd/tree" "$tree"
  base_put "$bd/admin" "$admin"
  base_put "$bd/started" "$(date +%s)"
  # The runner in a process group of its own, by job control, so the wait can
  # stop it. Job control and not setsid, as "Reusing a suite run" in
  # docs/phases.md says: a setsid under job control forks, so $! would name a
  # process already gone. Every descriptor is closed or redirected: a runner
  # holding the caller's output open would keep the caller (and bats, through
  # its descriptor 3) waiting for it.
  if ! (
    set -m
    bash "$SCRIPT_PATH" suite-base-run "$f" < /dev/null > /dev/null 2>> "$bd/runner.log" 3>&- &
    printf '%s\n' "$!" > "$bd/pid.tmp"
  ); then
    base_remove_tree "$tree" "$admin"
    rm -f "$bd/commit" "$bd/tree" "$bd/admin" "$bd/started" "$bd/pid.tmp"
    die "base suite not started: the runner could not be started"
  fi
  mv -f "$bd/pid.tmp" "$bd/pid"
  pid="$(cat "$bd/pid")"
  # The command is shown here, JSON-quoted, as F.5's own call used to show it:
  # it now runs from inside this script. The layer that set it, as B recorded
  # it, is quoted too: its text can come from a tracked path. -a, because JSON
  # quoting alone passes U+009B and U+202E through as they are.
  from="$(jqs '.config.testCommandFrom? | strings' "$sf")" || from=''
  printf 'base suite started on commit %s (process %s), command %s%s\n' "$commit" "$pid" \
    "$(jq ${JQB:+"$JQB"} -acn --arg c "$SK_CMD" '$c')" \
    "${from:+, from $(jq ${JQB:+"$JQB"} -acn --arg c "$from" '$c')}"
}

# base_run <feature> — the runner, started by base_start and by nothing
# else. It reads the configuration in the main tree, takes the key in the
# checkout before and after the command, and writes the record into the
# main tree's suite directory with the one writer.
BR_TOP='' BR_BD='' BR_TREE='' BR_ADMIN='' BR_HB='' BR_CHILD='' BR_PENDING='' BR_DONE=''
base_run() {
  local f="$1" rel key0 rc tmpd v max
  need_git_top
  BR_TOP="$(pwd -P)"
  rel="$(base_dir "$f")"
  BR_BD="$BR_TOP/$rel"
  BR_TREE="$(cat "$BR_BD/tree")" || die "no checkout is recorded"
  BR_ADMIN="$(cat "$BR_BD/admin" 2>/dev/null || true)"
  base_tree_ok "$BR_TREE" || die "the recorded checkout is not one this script made"
  trap base_run_exit EXIT
  # A TERM after the record was written keeps its verdict.
  trap 'BR_DONE="${BR_DONE:-stopped}"; exit 0' TERM
  # The heartbeat: epoch seconds, every 5 s, so a wait can tell a live
  # runner from a process id some other program now has. The loop ends by
  # itself once the runner is gone ($$ is the runner, in the subshell too):
  # a runner stopped by KILL runs no trap, and a loop that outlived it would
  # write on for ever. It also stops the runner after BASE_MAX seconds, or the
  # wait's limit where that is more; once F.5 waits, only half a minute after
  # that wait's own limit, which stops the runner itself and says so.
  max="$(base_limit "$f" 2>/dev/null)"
  ( st="$(date +%s)" limit="$max"
    if [ "$max" -lt "$BASE_MAX" ]; then max="$BASE_MAX"; fi
    while kill -0 "$$" 2>/dev/null; do
      now="$(date +%s)"
      base_put "$BR_BD/heartbeat" "$now" || true
      if [ $((now - st)) -ge "$max" ]; then
        ws="$(base_num "$BR_BD/wait-started")" || ws=''
        if [ -z "$ws" ] || [ $((now - ws)) -ge $((limit + 30)) ]; then kill -TERM "$$" 2>/dev/null || true; fi
      fi
      sleep 5
    done ) &
  BR_HB=$!
  if ! suite_config "$f"; then BR_DONE="nothing recorded — no suite key: $SK_WHY"; exit 0; fi
  cd "$BR_TREE" || die "could not enter the base checkout"
  SK_SCRATCH="$BR_BD/scratch.$$"
  if ! suite_key_here "$SK_SCRATCH"; then BR_DONE="nothing recorded — no suite key in the checkout: $SK_WHY"; exit 0; fi
  key0="$SK_KEY"
  # A hook of git may put files into a new checkout. A report among them could
  # not be told from one this run writes, so nothing is run.
  if [ -n "$SK_REPORT" ] && report_there "$SK_REPORT"; then
    BR_DONE="nothing run — a report was in the checkout before the command ran"; exit 0
  fi
  # A TMPDIR of its own, beside the checkout: the suite's temporary files
  # never meet the live session's.
  tmpd="$(mktemp -d "${BR_TREE%/tree}/tmp.XXXXXX")" || die "could not make the runner's TMPDIR"
  # Job control here too, or the command alone would start with INT ignored. So
  # the command leads a process group of its own: every stop signals that group.
  # A TERM waits out these few lines, so that the exit trap has the id to signal.
  trap 'BR_PENDING=1' TERM
  set -m
  TMPDIR="$tmpd" bash -c "$SK_CMD" > "$BR_BD/suite.tap" 2>&1 < /dev/null &
  BR_CHILD=$!
  set +m
  trap 'BR_DONE="${BR_DONE:-stopped}"; exit 0' TERM
  if [ -n "$BR_PENDING" ]; then BR_DONE="${BR_DONE:-stopped}"; exit 0; fi
  printf '%s\n' "$BR_CHILD" > "$BR_BD/child"
  rc=0; wait "$BR_CHILD" || rc=$?
  # The command has ended: its id is no longer ours to signal.
  BR_CHILD=''
  rm -f "$BR_BD/child"
  if ! suite_key_here "$SK_SCRATCH"; then BR_DONE="nothing recorded — no suite key after the run: $SK_WHY"; exit 0; fi
  if [ "$SK_KEY" != "$key0" ]; then
    BR_DONE="nothing recorded — what the key covers (the files, the git state its mode reads, the command, the platform) is not what it was when the key was taken"
    exit 0
  fi
  # The report is read before the checkout goes. No mark is needed: none was
  # there before the command.
  if [ -n "$SK_REPORT" ]; then report_judge "$SK_REPORT"; fi
  cd "$BR_TOP" || die "could not return to the repository's top level"
  if [ -z "$SK_REPORT" ]; then tap_judge "$rel/suite.tap"; fi
  # Not in $( ): the reason it sets is read below.
  suite_write_record "$f" "$rel/suite.tap" "$rc" base > "$rel/verdict.tmp" || die "the record could not be written"
  v="$(cat "$rel/verdict.tmp")"
  rm -f "$rel/verdict.tmp"
  base_learn "$rc" "$rel" || true
  BR_DONE="$v"
}

# base_run_exit — on any exit: no further TERM cuts the clean-up short; stop
# the heartbeat and the command, remove the checkout and its temporary
# folders, write the outcome last unless the wait wrote one, then the
# script's own clean-up. A runner that died without saying why says so.
base_run_exit() {
  local n
  trap '' TERM
  if [ -n "$BR_HB" ]; then kill "$BR_HB" 2>/dev/null || true; fi
  # A command still running is stopped with all it started: TERM to its group, and
  # KILL at 8 s to what ignores TERM, in time for base_stop's fallback at 10 s. The
  # id goes with the group, so that nothing later signals it.
  if [ -n "$BR_CHILD" ]; then
    kill_group TERM "$BR_CHILD"
    n=0
    while group_alive "$BR_CHILD" && [ "$n" -lt 40 ]; do n=$((n + 1)); sleep 0.2; done
    if group_alive "$BR_CHILD"; then kill_group KILL "$BR_CHILD"; fi
    rm -f "$BR_BD/child"
  fi
  cd "$BR_TOP" 2>/dev/null || true
  base_remove_tree "$BR_TREE" "$BR_ADMIN"
  [ -f "$BR_BD/outcome" ] || base_put "$BR_BD/outcome" "${BR_DONE:-nothing recorded — the runner stopped: see runner.log}" || true
  on_exit
}

# base_alive <dir> — the runner is alive and says so: its process id
# answers, and its heartbeat (or, before the first one, its start) is at
# most 60 s old.
base_alive() {
  local pid hb
  pid="$(base_pid "$1/pid")" || return 1
  kill -0 "$pid" 2>/dev/null || return 1
  hb="$(base_num "$1/heartbeat" || base_num "$1/started")" || return 1
  [ $(( $(date +%s) - hb )) -le 60 ]
}

# base_peek <feature> — exit 2 while the base suite runs and nothing waits for
# it yet: what G asks may be asked now, and the owner's time costs the suite
# nothing. Exit 0 for everything else, with one line. It starts no clock,
# stops nothing and writes nothing.
base_peek() {
  local bd
  need_git_top
  bd="$(base_dir "$1")"
  if [ ! -f "$bd/pid" ]; then printf 'no base suite was started for this run\n'; return 0; fi
  if [ -f "$bd/outcome" ] || ! base_alive "$bd"; then printf 'base suite ended\n'; return 0; fi
  if [ -f "$bd/wait-started" ]; then printf 'base suite still running, and the wait for it has begun\n'; return 0; fi
  printf 'base suite still running, and nothing waits for it yet\n'
  return 2
}

# base_wait <feature> [--slice <s>] [--limit <s>] — see the contract. Exit 2:
# still running when this call's slice ended; call again. Exit 0: nothing is
# running any more, one line saying how it ended. It never says whether a
# result may be cited: suite-lookup decides that, as before. The slice keeps
# one call inside a caller's own time limit; the limit counts from the
# first call, kept in wait-started, so a loop of calls cannot wait longer.
# F.5 passes neither flag: the slice is the documented one, the limit is
# config.baseWaitSeconds, and the flags exist for the tests.
base_wait() {
  local f="$1" slice=540 limit='' of='' bd now ws end pid out since
  shift
  while [ $# -gt 0 ]; do
    case "$1" in
      --slice|--limit)
        [ $# -ge 2 ] || die "$BASE_USAGE"
        case "$2" in ''|0*|*[!0-9]*) die "$1 takes a whole number of seconds, 1 or more" ;; esac
        if [ "$1" = --slice ]; then slice="$2"; else limit="$2"; fi
        shift 2 ;;
      *) die "$BASE_USAGE" ;;
    esac
  done
  need_git_top
  bd="$(base_dir "$f")"
  if [ ! -f "$bd/pid" ]; then printf 'no base suite was started for this run\n'; return 0; fi
  if [ -z "$limit" ]; then limit="$(base_limit "$f")"; of=', which is config.baseWaitSeconds'; fi
  now="$(date +%s)"
  [ -f "$bd/wait-started" ] || base_put "$bd/wait-started" "$now"
  ws="$(base_num "$bd/wait-started")" || die "$bd/wait-started holds no time"
  end=$((now + slice))
  while :; do
    if [ -f "$bd/outcome" ]; then
      out="$(cat "$bd/outcome")"
      case "$out" in
        "stopped at the "*|"stopped reporting") printf 'base suite %s\n' "$out" ;;
        *) printf 'base suite ended: %s\n' "$out" ;;
      esac
      return 0
    fi
    now="$(date +%s)"
    if base_alive "$bd"; then
      rm -f "$bd/stale-since"
      if [ $((now - ws)) -ge "$limit" ]; then base_stop "$bd" "$limit" "$of"; return 0; fi
    elif [ -f "$bd/outcome" ]; then
      continue
    else
      # Never signalled. A live id with a stale heartbeat may be a runner on
      # a machine just woken from sleep, whose next beat is due within 5 s:
      # it gets 15 s, counted across calls in stale-since, to beat again,
      # and no longer than the limit. A runner whose id no longer answers
      # ended without an outcome: its checkout is removed, and the outcome
      # says so, so its recorded ids are never signalled again.
      pid="$(base_pid "$bd/pid" || true)"
      if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
        [ -f "$bd/stale-since" ] || base_put "$bd/stale-since" "$now"
        since="$(base_num "$bd/stale-since" || printf '%s' "$now")"
        if [ $((now - since)) -lt 15 ] && [ $((now - ws)) -lt "$limit" ]; then
          if [ "$now" -ge "$end" ]; then
            printf 'base suite still running after %s s of waiting\n' "$((now - ws))"
            return 2
          fi
          sleep 1; continue
        fi
      else
        base_remove_tree "$(cat "$bd/tree" 2>/dev/null || true)" "$(cat "$bd/admin" 2>/dev/null || true)"
        base_put "$bd/outcome" "stopped reporting" || true
      fi
      printf 'base suite stopped reporting\n'
      return 0
    fi
    if [ "$now" -ge "$end" ]; then
      printf 'base suite still running after %s s of waiting\n' "$((now - ws))"
      return 2
    fi
    sleep 1
  done
}

# kill_group <signal> <id> — the signal to the process group the id leads, or to
# the id alone where it leads none. group_alive <id> looks the same way.
kill_group() { kill "-$1" -- "-$2" 2>/dev/null || kill "-$1" "$2" 2>/dev/null || true; }
group_alive() { kill -0 -- "-$1" 2>/dev/null || kill -0 "$1" 2>/dev/null; }

# base_stop <dir> <limit> [<where the limit comes from>] — the limit passed with the runner alive and its
# heartbeat fresh: TERM to its process group, or to its own id where the
# group cannot be signalled; its trap stops the command and cleans up. Only
# when that has not happened in 10 s: KILL, the command's group by the id the
# runner recorded, and the checkout. An outcome the runner wrote meanwhile with
# a verdict stands: the run ended before the stop reached it.
base_stop() {
  local bd="$1" limit="$2" pid child out n=0
  pid="$(base_pid "$bd/pid")" || return 0
  kill_group TERM "$pid"
  while [ ! -f "$bd/outcome" ] && [ "$n" -lt 10 ]; do n=$((n + 1)); sleep 1; done
  if [ ! -f "$bd/outcome" ]; then
    kill_group KILL "$pid"
    child="$(base_pid "$bd/child" || true)"
    if [ -n "$child" ]; then kill_group KILL "$child"; fi
    base_remove_tree "$(cat "$bd/tree" 2>/dev/null || true)" "$(cat "$bd/admin" 2>/dev/null || true)"
  fi
  out="$(cat "$bd/outcome" 2>/dev/null || true)"
  case "$out" in
    ''|stopped) base_put "$bd/outcome" "stopped at the $limit s limit${3:-}" || true
                printf 'base suite stopped at the %s s limit%s\n' "$limit" "${3:-}" ;;
    *) printf 'base suite ended: %s\n' "$out" ;;
  esac
}

# tap-check takes a TAP file, not a feature, so it is dispatched before the
# feature name is checked. It makes no file, so the exit trap, whose rm is
# one more tool than bash and awk, is dropped first.
if [ "${1:-}" = tap-check ]; then trap - EXIT; shift; cmd_tap_check "$@"; exit 0; fi
# The rules of a phase, before there is a run and after: no jq, no git, no file.
if [ "${1:-}" = rules ]; then trap - EXIT; shift; cmd_rules "$@"; exit 0; fi
if [ "${1:-}" = notice ]; then trap - EXIT; shift; cmd_notice "$@"; exit 0; fi
if [ "${1:-}" = report-check ]; then trap - EXIT; shift; cmd_report_check "$@"; exit 0; fi
if [ "${1:-}" = follow-ups ]; then shift; cmd_follow_ups "$@"; exit 0; fi
cmd="${1:-}"
[ "$cmd" != question ] || SOFT_EXIT=1
# The notice first: a clock that refuses the call must not keep it from the person.
if [ "$cmd" = question ] && [ $# -eq 4 ] && [ "$3" = shown ] && kind_ok "$4" && feature_ok "$2"; then notice_print "$4" "$2"; fi
[ $# -ge 2 ] || usage
feature_arg="$2"
need_feature "$feature_arg"
not_abandoned "$feature_arg"
# Every command that may write under the state directory asks first whether
# git tracks a link or a submodule there (state_root_untracked). Only the
# ones that write nothing skip it.
case "$cmd" in read|validate|get|board|where|summary|piece-next) ;; *) state_root_untracked ;; esac
look_once "$feature_arg" "$cmd"
case "$cmd" in validate|read) ;; *) [ -n "$JQB_ASKED" ] || jq_b_probe ;; esac
lock_ours "$feature_arg" "$cmd" "${3:-}"
case "$cmd" in
  init)          shift 2; cmd_init "$feature_arg" "$@" ;;
  branch-cut)    shift 2; cmd_branch_cut "$feature_arg" "$@" ;;
  read)          cmd_validate "$feature_arg" >/dev/null; cat "$(state_file "$feature_arg")" ;;
  validate)      cmd_validate "$feature_arg" >/dev/null ;;
  phase-start)   shift 2; cmd_phase_start "$feature_arg" "$@" ;;
  where)         shift 2; cmd_where "$feature_arg" "$@" ;;
  phase-done)    cmd_phase_done "$feature_arg" "${3:-}" ;;
  review-mode)   shift 2; cmd_review_mode "$feature_arg" "$@" ;;
  evidence)      shift 2; cmd_evidence "$feature_arg" "$@" ;;
  pull-request)  shift 2; cmd_pull_request "$feature_arg" "$@" ;;
  summary)       shift 2; cmd_summary "$feature_arg" "$@" ;;
  follow-up-start)   shift 2; cmd_follow_up_start "$feature_arg" "$@" ;;
  follow-up-show)    shift 2; cmd_follow_up_show "$feature_arg" "$@" ;;
  follow-up-approve) shift 2; cmd_follow_up_approve "$feature_arg" "$@" ;;
  follow-up-push-check) shift 2; cmd_follow_up_push_check "$feature_arg" "$@" ;;
  follow-up-finish)  shift 2; cmd_follow_up_finish "$feature_arg" "$@" ;;
  question)      shift 2; cmd_question "$feature_arg" "$@" ;;
  from-validate) cmd_from_validate "$feature_arg" "${3:-}" ;;
  lock-take)     cmd_lock_take "$feature_arg" "${3:-}" ;;
  lock-release)  shift 2; cmd_lock_release "$feature_arg" "$@" ;;
  commit-add)    shift 2; cmd_commit_add "$feature_arg" "$@" ;;
  piece-next)    cmd_piece_next "$feature_arg" ;;
  snapshot)      shift 2; cmd_snapshot "$feature_arg" "$@" ;;
  spec-commit)   shift 2; cmd_spec_commit "$feature_arg" "$@" ;;
  piece-commit)  shift 2; cmd_piece_commit "$feature_arg" "$@" ;;
  late-commit)   shift 2; cmd_late_commit "$feature_arg" "$@" ;;
  remainder-commit) shift 2; cmd_remainder_commit "$feature_arg" "$@" ;;
  show-message)  shift 2; cmd_show_message "$feature_arg" "$@" ;;
  record-branch) shift 2; cmd_record_branch "$feature_arg" "$@" ;;
  guide)         shift 2; cmd_guide "$feature_arg" "$@" ;;
  commit-list)   shift 2; cmd_commit_list "$feature_arg" "$@" ;;
  metrics)       shift 2; cmd_metrics "$feature_arg" "$@" ;;
  i-measure)     shift 2; cmd_i_measure "$feature_arg" "$@" ;;
  state-set)     shift 2; cmd_state_set "$feature_arg" "$@" ;;
  drop-stale)    shift 2; cmd_drop_stale "$feature_arg" "$@" ;;
  suite-key)     shift 2; cmd_suite_key "$feature_arg" "$@" ;;
  suite-record)  shift 2; cmd_suite_record "$feature_arg" "$@" ;;
  suite-lookup)  shift 2; cmd_suite_lookup "$feature_arg" "$@" ;;
  suite-base)    shift 2; cmd_suite_base "$feature_arg" "$@" ;;
  suite-base-run) [ $# -eq 2 ] || usage; base_run "$feature_arg" ;;
  ask-later)     shift 2; cmd_ask_later "$feature_arg" "$@" ;;
  pending)       shift 2; cmd_pending "$feature_arg" "$@" ;;
  answer)        shift 2; cmd_answer "$feature_arg" "$@" ;;
  pending-check) shift 2; cmd_pending_check "$feature_arg" "$@" ;;
  abandon)       shift 2; cmd_abandon "$feature_arg" "$@" ;;
  get)           shift 2; cmd_get "$feature_arg" "$@" ;;
  board)         shift 2; cmd_board "$feature_arg" "$@" ;;
  *) usage ;;
esac
# The command is over and has answered: the card is written after it.
if [ -n "$CARD_DUE" ]; then card_publish "$feature_arg"; fi
