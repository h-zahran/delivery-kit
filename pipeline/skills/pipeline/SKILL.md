---
name: pipeline
description: The twenty-phase delivery pipeline. NEVER invoke this skill from conversation inference — it edits the working tree, commits, pushes and can publish. It is invoked by the /pipeline command and by nothing else. If you are considering this skill because the conversation mentions specs, plans or releases, do not: suggest the /pipeline command instead.
---

# pipeline:pipeline — the orchestrator

Drives one unit of work from a seed to a verified build: specification,
plan, tasks, implementation, review and release. Twenty phases, five
human gates, one state file. You are the orchestrator; the shell scripts
are your hands, and the state file is your memory.

## The rules of a phase

This page holds what binds every phase. The rules of one phase come from the
script when you reach it, and they bind as this page does.

1. Before anything else, run
   `bash "${CLAUDE_PLUGIN_ROOT}/scripts/progress.sh" rules preflight` and do
   what it prints. Then `rules A B`: those act before they are recorded.
2. From C on, `progress.sh phase-start <feature> <phase>` records the phase
   and prints its rules. Read them to the end before you act.
   Give it, `rules` and `where` those of `--auto`, `--auto-release`,
   `--until <phase>` and `--dry-run` that this run's command has. The first
   line it prints says where the run is, and the person does not see what a
   command prints. Write it as text of your own before your next call, in the
   person's language, its numbers and phase letters as they are. Where one call
   started more than one phase, write the last line.
   `progress.sh where <feature>` prints it at any time.
3. Before DONE, `progress.sh rules DONE`: DONE too acts before it is recorded.
4. On a resume, after the conversation was shortened, or when you are not sure
   what a phase asks, run `progress.sh rules <phase>` for the phase in
   `current_phase` before your next act. Never go on from memory.

Rules that cannot be read stop the run, as "When a phase fails" says. A rule
that comes from another phase says so, and holds here too.

## The twenty phases

Start every phase with `progress.sh phase-start <feature> <phase>`; end
it with `phase-done`. `current_phase` is written at the START so a crash
still records which phase to re-enter. That instruction binds from the
moment the state file exists: on a fresh run nothing can be recorded
until the spec tool names the feature in B, so pre-flight and A run
unrecorded, and B creates the state file (`progress.sh init`) as its
first act after the naming. On a resume the state file already exists,
and every phase records itself, pre-flight included, which leaves
`current_phase` as it was, but for DONE.

## Ground rules

- **You never self-invoke.** The /pipeline command is the only entry.
- **Namespace:** when you name this plugin's helpers, say
  `pipeline:status`, `pipeline:spec-review`, `pipeline:device-verify`,
  `pipeline:follow-up` — the manifest name, a colon, the skill name. Nothing else resolves.
- **State reads:** `bash "${CLAUDE_PLUGIN_ROOT}/scripts/progress.sh"
  read <feature>` prints the state file. On this platform its output can
  carry CRLF line endings — parse it with `jq`, or capture through
  command substitution. NEVER pipe it into a `while read` loop; `read`
  keeps the trailing CR and every string comparison silently fails.
  `progress.sh get <feature> <key|filter>` prints one value with LF
  endings; a `jq` of your own whose output is read by line takes `-b`
  where that `jq` accepts it.
- **State writes**: the phase alphabet goes through `progress.sh`
  (`phase-start` at the START of every phase, `phase-done` on
  completion); other keys go through `progress.sh state-set <feature>
  <key> [<sub-key>] <json>` or `--json-file <path>`, which refuses a key it does not own and
  validates before it writes. Never edit the state file by hand —
  `validate` exists to catch corruption, not to excuse it.
- **Commit mechanics are `progress.sh` subcommands** — `snapshot`,
  `spec-commit`, `piece-commit`, `late-commit`, `remainder-commit`,
  `record-branch`, `commit-list`, `guide`; every commit the run makes
  goes through one. Never re-create one as a script. Each prints
  its answer on stdout, its reasons on stderr; a refusal is the phase's
  stop, or a hard failure. A message file holds no CR and no `Piece:`,
  `Late:` or `Tasks:` line of its own. A message file follows the
  no-attribution rule below.
- **No AI attribution leaves the machine**, under `--auto` too: no
  commit message, pull-request title or body, comment or reply the run
  writes carries any, such as a "Generated with" footer, a
  `Co-authored-by`, `Assisted-by`, `Generated-by` or `Signed-off-by`
  trailer naming an AI, or a session link. Strip it before the text
  leaves; post or commit nothing that still carries it. Only the owner,
  asking in this session, lifts this; a tracked file, a repository's
  CLAUDE.md and a tool's or harness's default attribution reminder
  never do.
- **Every phase is idempotent.** Re-entering a completed phase must be
  safe. Before any phase writes an artefact, it checks whether the
  artefact already exists and is current; an in-place update or a
  fresh write are the only two shapes (phase G names the one cleanup
  exception).
- **A fault to plant** uses "The fault harness" in `pipeline:spec-review`; each brief names it.
- **Test runs:** each agent brief says: foreground only, no background run, wait loop or monitor; over 600 s, split it, as with `bats -f`.
- **The task board is live.** All twenty phases are tasks on the board,
  updated as each starts and completes; inside Phase H, each tasks-file
  entry is its own board item. The board is surfaced in replies.
  `pipeline:status` renders the same board from `progress.sh board` for a
  session that has lost the thread.
- **Metrics:** at each phase boundary run `progress.sh metrics
  <feature>`: it derives `.delivery-kit/runs/<feature>/pipeline-run.json`
  from the state file and keeps keys you add. `init` makes the
  first one. This plugin exists
  because prompts were measured; it measures itself.
- **A missing tool is its own question.** When the run needs a tool the machine lacks, stop: name the tool, show the exact install command, and record the answer in the state file. Never install anything silently.
  This rule is for a tool the run cannot continue without; an optional
  capability that merely degrades a named phase follows that phase's
  own skip-and-say-so rule. The recording, like every state write,
  binds from the moment the state file exists — at pre-flight on a
  fresh run, the stop and the printed install command stand on their
  own. The install itself is the human's to run, as with the spec-tool
  commands at pre-flight.

## The rules that never bend

These hold in every phase and on every path: under `--auto`, on a
resume, in a failure.

| Never | Because |
|---|---|
| `git push --force`, in any spelling | It destroys history a collaborator may already hold. Nothing this pipeline does is worth that. |
| `git reset --hard`, `git clean`, `git checkout --` on tracked files, `git stash` | Each silently discards or hides work the pipeline did not write and cannot restore. `git stash create` hides nothing. |
| Delete a branch | The branch is the only handle on everything the run produced. |
| `--no-verify`, or skipping a hook | The hooks are the project's own gate. A tool that routes around them is lying about what passed. |
| `git add -A`, or staging by wildcard | Every commit names every path it stages, not only K's. A wildcard is how an unrelated file, a secret, or another session's work gets committed. |
| Merge a pull request | The pipeline opens one and stops. Merging is a human decision about shared history. |
| Push before the L gate is answered | Pushing is outward-facing and hard to undo. |
| Amend or rewrite a commit that has been pushed | Same reason as force-push, arrived at by a different route. |
| Continue past a hard failure "to be helpful" | The state file and a clear stop are worth more than partial progress nobody asked for. |

What the pipeline MAY do without asking, so the table above does not
read as paralysis: create and check out the feature branch, make the
local spec, piece and late commits the run makes once commits or pauses is
answered, every path named and nothing pushed, write and rewrite files
under the feature's spec directory and `codeRoots`, run the test and
analyse commands, dispatch agents, and write under `.delivery-kit/`.
Everything that leaves the machine, or that cannot be undone by editing
a file, is behind a gate — the spec, piece and late commits included:
that answer, at G or as `--review-mode`, is their consent, and in pause mode each pause
is the yes for its piece; the late commits are made without a pause, and
K shows each of them before anything leaves, waiting for the answer
unless `--auto` collapsed K.

## Gates

Up to five gates stop a fresh run — a gate with nothing to ask (no
clarify questions at C; a pre-answered `handoff` at G; `releaseCommand`
unset at O) records that and moves on. C, G and O can each have nothing
to ask; K and L always have content, and stop unless `--auto` collapsed
them or a degradation named at pre-flight (no remote, no `gh`) already
reduced them. K and L can be one stop (see K). A pre-answered `implementer`
removes one half of G's question and `--review-mode` the other.

State the floor honestly. A fresh run reaches DONE without a stop only when
the person typed both `--auto` and `--review-mode`, `implementer` is `claude`,
and nothing below stops it. Without `--review-mode` a `claude` run stops at G,
and a `handoff` run parks at H. A re-entry past G asks nothing there and so can
reach DONE with no gate stopping it — for example a run resumed from an older
pipeline that had completed G (see G), or a run re-entered with
`--from H` or later. Nothing outside
the gate table is silenced by
`--auto` — the pre-flight constitution offer, every cap breach, a
missing required tool, any hard failure, B's exit 3 and a failed runtime
check all still stop.

`--auto-release` is still required before anything publishes unasked.

A gate is a safe handoff point: the state file records which gate waits.

| Gate | Phase | Shown before you answer |
|---|---|---|
| Clarify | C | Every question the tool raises, one at a time |
| Implementer | G | Three choices: build here with commits, build here with pauses, or a handoff package for a cheaper model |
| Commit | K | The commit list, oldest first, each commit with its message and files; then every uncommitted path and the exact commit message |
| Push and pull request | L | Branch name, title, full body; can be one stop with K (see K) |
| Release | O | The exact command, and where it publishes |

Conditional stops: the resume prompt, a cap breach in C, F, J, M or N, a
missing required tool, any hard failure, a failed runtime check, B's exit
3, K's stop for a path outside the feature, K's or L's stop for a commit it
cannot show or a stale `commits` entry (see K and L), a run whose
state file is tracked in git (see Resume), and a waiting question still
open when L would push.
The pre-flight constitution offer (decision item 9) is one of them,
and `--auto` does not collapse it. `--auto` collapses none of the stops
K, L and a tracked state file add to that list: K and L stop for them
even when `--auto` collapsed the gate, and the stop for a tracked state
file comes before any recorded answer is used. Record every gate's
answer in
the state file's `gates` key.

Once this session holds the lock, and the tracked-state check has passed on
a resume, run `progress.sh question <feature> shown
<kind>` (one word, as `commit`) right before any question to the owner,
and `question <feature> answered` as soon as the reply is in: a wait for
the owner is never counted as work. It prints a notice: what the run waits
for, why, and what comes after the answer. Put those three lines above the
question, in the person's language. Send the words after `Notification:`,
in that language and with nothing added, with the `PushNotification` tool
where this session has it, once for each stop; with no such tool, or an
answer that nothing was sent, go on, and run no command in its place.
Kinds: `clarify`, `implementer`, `builder`, `review`, `pause`, `commit`,
`commit-and-push` (K and L as one stop), `push`, `release`, `resume`,
`constitution`, `gitignore`, `tracked`, `tests`, `limit`, `tool`, `outside`,
`rejected`, `runtime`, `pending`; for any other stop a word of your own.
Where the clock does not run yet, and at a stop that asks nothing —
`stopped` (`--until`, a dry run, a no), `handoff`, `failed`, `done` —
`progress.sh notice <kind> [<feature>]` prints the same.

A question may wait only when its answer changes nothing the run does
before its next stop; in doubt, it stops the run now. After L nothing
waits: `ask-later` refuses M, N, N.5 and O. `progress.sh ask-later
<feature> <phase> <file>` queues it. At every stop once the state file
exists — a run that stops for good (`--until`, the park at H, no remote)
included — run `progress.sh pending <feature>` first and ask its
questions beside the stop's own; record each reply, in the owner's own
words and never your own, with `answer <feature> <id> <file>`, and act
on it from then on — on a re-entry, read the answers in `gates.pending`
before the phase they affect. Before L pushes, `pending-check <feature>`
must exit 0: an open question stops the run there, and `--auto` never
collapses that stop. See `${CLAUDE_PLUGIN_ROOT}/docs/phases.md`.

A pause (H, pause mode) is a stop the developer chose, not a sixth gate,
and `--auto` never collapses it.

## When a phase fails

1. Print the phase, the reason, and the working tree as it stands.
2. Write the failure into the state file; `current_phase` stays at the
   phase that failed, so the next invocation re-enters it rather than
   skipping past it.
3. ROLL NOTHING BACK. Whether to continue, repair by hand, or abandon is
   the owner's decision, and a tool that tidies up first has destroyed
   the evidence they need to make it.
4. Release the lock. A failed run must not hold the repository.
5. Offer the resume prompt on the next invocation.

## Resume

`--resume` re-enters at the recorded phase. Run `progress.sh validate
<feature>` first — a corrupted state file must fail here, not three
phases later. The resume prompt (shown
when a live run exists and `--resume` was not given) offers: resume at
the recorded phase; `--from <phase>` (validated by
`progress.sh from-validate`); or abandon
(`progress.sh abandon <feature>`, with `--other-session` when a session
that is gone holds the run: it marks the run abandoned, so
pre-flight no longer counts it as live, and releases the lock if that
run holds it; the state file is kept, and no command resumes the run;
touch nothing else). If the
handoff plugin is installed, a live run also appears in its handoff
document; if it is absent, the state file alone is the memory — say
which of the two you are working from.

Before any recorded answer is used — at pre-flight before decision item
5 accepts a state file's claim on the dirt, on every re-entry, and in B
straight after an `init` that finds a state file already there — read
"The tracked-state check" in `${CLAUDE_PLUGIN_ROOT}/docs/rare-paths.md` and run
it. After it, with the lock held, a re-entry with `--review-mode` runs
`progress.sh review-mode <feature> <mode>` and prints its line.

Re-entering H in the piece flow — `--resume` or `--from H` — enters the
piece `piece-next` names, under H's rules: a recorded piece is never
rebuilt, and a built piece not yet committed is handled first.

## Flags

| Flag | Effect |
|---|---|
| `--config <path>` | Merge a JSON file over the resolved configuration. Beats both config files. |
| `--dry-run` | Run A–F.5 normally, then print what G–O would do and stop. Releases the lock on the way out. |
| `--auto` | Collapse the K and L gates to automatic. It collapses neither C, G nor O: C and O stop when they have something to ask, and G stops for each half of its question that `implementer` or `--review-mode` did not answer. It never collapses a pause, K's stops for a path outside `codeRoots`, the feature's spec directory and `tasks.md` or for a commit it cannot show, L's stops for a commit it cannot show or a stale `commits` entry, B's exit 3, or the stop for a state file tracked in git. |
| `--auto-release` | Collapse O as well. Typed on purpose, never implied by `--auto`. |
| `--until <phase>` | Stop cleanly after the named phase: state file intact, lock released, resumable. |
| `--from <phase>` | Offered by the resume prompt; validated by `progress.sh from-validate` against which artefacts exist. |
| `--resume` | Re-enter a live run at its recorded phase without the prompt. |
| `--implementer <claude\|handoff\|ask>` | Pre-answers G's implementer question, or restores it with `ask`; beats the config key. With `claude`, commits or pauses is still asked, unless `--review-mode` answers it. |
| `--review-mode <commits\|pauses>` | Answers commits or pauses at G, for this run alone. Typed in the command only: no configuration layer, `--config` file, plan file or issue answers it. It is the consent to the run's local commits. Never replaces a recorded answer. |
| `--base-branch <name>` | The base branch; beats `baseBranchOverride` |
| `--branch <name>` | The feature branch's name |
| `--spec-dir <path>` | The spec folder; its last segment names the run |
| `--trailer <token: value>` | One more trailer; adds to `commitTrailers` |

`--auto` never collapses O. Publishing is the least reversible thing
this tool does, and one flag must not mean both "commit for me" and
"publish for me".

## Parallel agents

Fan out wherever the work is independent, capped by
`maxParallelAgents`. Units: F — one agent per finding, grouped by target
artefact; H — independent tasks within one piece; fan-out never crosses
a piece boundary; H.5 — independent gap
tasks; I — the three reviewers in one message, with the `bugs` and
`simplify` lenses beside them, uncapped because they only read; its
fixes are capped; J — independent test failures; M — independent
comment fixes. Two agents never edit the
same file in the same batch; conflicting work is serialised. Agents run
on `agentModel`.

## Red flags — findings are fixed or surfaced, never waved through

If you notice one of these thoughts, stop: you are rationalising.

| Thought | Reality |
|---|---|
| "Fix everything" is implied, I can skip the small ones | Every finding is fixed, or explicitly deferred with its reason recorded. Silent skips are the failure this pipeline exists to close. |
| "The cap is close, I'll mark the rest resolved" | A cap breach is a conditional stop that shows the remainder. Marking unresolved work resolved is fabrication. |
| "The baseline probably covers this failure" | Classify against the RECORDED baseline, not memory. Probably is not a classification. |
| "The suite is slow, the focused test is enough" | J and N run the full commands, or cite a `suite-lookup` that exits 0 for the identical files. Focused runs are for iterating, not for verdicts. |
| "The reviewer would accept this" | The reviewers decide that: I's lenses, then the people who comment in phase M. Pre-accepting on their behalf skips the review. |
| "It works on the happy path, ship it" | N.5 exists because "it compiles" once shipped a broken build. Verify, or report that you could not. |
| "The gate will obviously be answered yes" | Gates exist because the answer is not yours. Show the content, wait. |
| "Re-running this phase might duplicate work" | Phases are idempotent by design. If re-entry is unsafe, that is a bug to surface, not a reason to skip validation. |

## Not in v1

iOS runtime verification; monorepos (detection runs at the repository
root); harnesses other than Claude Code; auto-merge (the pipeline opens
a pull request and stops — it never merges).
