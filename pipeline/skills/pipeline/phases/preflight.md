## Configuration

Resolve once, at pre-flight, in this order — later beats earlier:

1. Defaults (below)
2. `~/.delivery-kit.json`, key `pipeline`
3. The repository's `.delivery-kit.json`, key `pipeline`
4. `--config <path>` (a JSON file merged over the result)
5. Individual flags

There are NO environment-variable overrides for pipeline keys. Record
the merged result in the state file's `config` key so resume does not
re-resolve differently — `codeRoots` as resolved, never `null`, since
`late-commit` and `commit-list` read it. Record `commitTrailers` as
pre-flight reports it, never the key's list alone. B records `config`, with
`testCommand` as resolved and its layer as `testCommandFrom`.

For how layers merge and when a value stops the run, follow "Resolving
the layers" in `${CLAUDE_PLUGIN_ROOT}/docs/configuration.md`.

| Key | Default | Meaning |
|---|---|---|
| `planFile` | `main-plan.md` | Where `Phase <N>: <title>` seeds are read from |
| `testCommand` | none: B asks | The full test suite |
| `analyzeCommand` | none: J and N say so | Static analysis |
| `codeRoots` | none: K says so | Where implementation lives: the scope of I's `simplify` lens, where a late commit may add a new file, and the boundary K stops at under `--auto` |
| `baseBranch` | worked out | See "Base branch" under Pre-flight |
| `baseBranchOverride` | unset | Beats `origin/HEAD` |
| `projectType` | detected | `web`, `mobile-android`, `other` or your own name |
| `commitStyle` | `conventional` | The message shape of every commit the run makes |
| `commitTrailers` | unset | Trailers on every commit the run makes |
| `maxClarifyPasses` | 3 | Phase C cap |
| `maxAnalyzeIters` | 5 | Phase F cap |
| `maxReviewRounds` | 3 | Phase M cap |
| `maxParallelAgents` | 3 | Fan-out cap, all phases; I's reviewers only read and are not held by it |
| `maxParallelFaults` | 4 | Planted faults at once, 1 to 4; 1 when tests share a database or port |
| `agentModel` | strongest available | Model for dispatched agents |
| `verifyCommand` | unset | N.5's fallback strategy |
| `releaseCommand` | unset | Phase O's exact command |
| `devCommand` | unset | N.5 web strategy's server |
| `implementer` | unset | Pre-answers G's implementer question: `claude` or `handoff`; `ask` restores the stop. It never answers commits or pauses |
| `maxVerifyIters` | 5 | Phase J and N cap |
| `suiteReuse` | `commit` | What a kept suite result must match: `commit` (files, HEAD's commit and index), `files`, or `off` |
| `suiteReuseSkips` | `false` | N may cite J's result with skips |
| `testReport` | unset: TAP output | The JUnit XML files or folders `testCommand` writes |
| `baseWaitSeconds` | 900 | How long F.5 waits for the base suite |

`null` means *work it out* — of the MERGED result, not of a layer, where
`null` is silence as above: `projectType` from detection, commands and
`codeRoots` none, never guessed, `baseBranch` per the pre-flight
order below. Anything detected is printed, so a wrong guess is visible
rather than silent.

## Pre-flight

Run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/preflight.sh"` (add
`--values-file`, `--base-branch-override`, `--feature-branch`, `--spec-dir`
and `--trailer` as `${CLAUDE_PLUGIN_ROOT}/docs/configuration.md` says, read
before this call — the `--base-branch` flag goes as
`--base-branch-override`, never as `--base-branch`),
parse its stdout as JSON, and render the probe block — the Implementer
line only when the key resolves to a value, per **Implementer:** below,
the Branch, Spec folder, Trailers and Review mode lines only when set or
recorded, and Not asked only with a flag it names, per **Not asked:** below.
On every re-entry (`--resume`, `--from`, or a resume chosen at decision
item 8's prompt), render the block from the state file, again if it was
already shown, once decision item 7's lock is held and the tracked-state
check under **Resume** has run: run `progress.sh validate <feature>` and
read the state file; the recorded lines come from it.

```
Project type : <projectType>  (<projectTypeSource>)
spec tool    : <speckit.version> at .specify/ — <speckit.invocationForm> — <speckit.script> scripts — <in range?>
Constitution : <set / not set — plan gates run against an empty document>
git          : <usable / NOT USABLE: <gitReason> — the run stops, see decision 11>
Base branch  : <baseBranch>  (from <baseBranchSource>)
Test command : <JSON-quoted command>  (from <layer>)
Branch       : <featureBranch>  (from --branch)
Spec folder  : <specDir>  (from --spec-dir)
Trailers     : <each trailer>  (from <its layer>)
Implementer  : <claude|handoff|ask>  (from <implementerSource>)
Review mode  : <commits|pauses>  (from --review-mode)
Not asked    : <what this command line does without a question>
Remote       : <remote.kind>  (gh <present/absent>)
Available    : <capabilities that are true — git only when gitUsable is true too, and gitUsable itself is no tool — plus the handoff and code-review skills and the browser tools, probed here>
Missing      : <the rest>
Will skip    : <each willSkip entry as "Phase X — reason">
```

Every `gh` call this run makes uses the name `remote.ghCommand` reports:
on Windows it can be `gh.cmd`, which a bare `gh` does not reach.

When `capabilities.gitUsable` is false, read "The probe block without git" in
`${CLAUDE_PLUGIN_ROOT}/docs/rare-paths.md` before rendering this block.

The script only reports; the decisions are yours, in this order:

**Read item 11 before item 1.** It is the one decision that fires out of
its written position: with `capabilities.gitUsable` false the run stops there,
and nothing below it runs. It is numbered last only so that items 1
through 10 keep the numbers they have always had.

1. **Spec tool absent** (`speckit.present` false): print the two setup
   commands —

   ```
   uv tool install "specify-cli==0.16.5"
   specify init --here --integration claude
   ```

   — and STOP. There is no degraded mode: a pipeline without specs is
   not this product. For a scripted init, read "The spec tool" in
   `${CLAUDE_PLUGIN_ROOT}/docs/configuration.md`.
2. **Version out of range** (`speckit.versionInRange` false): warn and
   continue. The tested range is 0.15.x through 0.16.x; untested is not
   known-broken.
3. **Script flavour `py`**: legal for the tool, unusable by this
   pipeline. Name every script-dependent step that will skip, and skip
   exactly those. Never silently default the flavour.
4. **Invocation form:** `speckit.invocationForm` records which spelling
   this repository answers to. `hyphen-skills` (the Claude default) means
   `/speckit-plan`, `/speckit-clarify`, …; `dot-commands` means
   `/speckit.plan`, `/speckit.clarify`, …. Every phase below writes the
   hyphenated form and derives the dot form when the recorded form is
   `dot-commands`. Never write the dot form as the only spelling. A
   `none` form with the tool present is a broken install — stop and say
   which directory was expected.
5. **Dirty tree** (`tree.dirty` true): abort — UNLESS a run state file
   or a handoff document claims the dirt as this run's work (the handoff
   plugin stopped writing to git by design, so an interrupted run leaves
   uncommitted work). State whose claim you accepted.
   A state file's claim is accepted only after the tracked-state check
   in Resume has passed, or its stop has been confirmed.
6. **Gitignore probe** (yours, not the script's): on the first run in a
   repository, run `git check-ignore -q .delivery-kit/x` yourself. If it
   is not ignored, OFFER to append one line (`.delivery-kit/`) to
   `.gitignore`, showing exactly what you will write. Declining is fine;
   the run proceeds and the files show up as untracked. Never silently,
   and never with `git add`.
   The answer is recorded under `gates.gitignore`: on a fresh run it is
   held aside and written in B, as item 9's is. An accepted write, here
   or at item 9, is recorded in K's `{accepted, hash}` shape.
7. **Lock:** take it with `progress.sh lock-take <feature> <session>`, the session id `$CLAUDE_CODE_SESSION_ID` holds.
   On a fresh run the feature has no name yet — the lock is taken in
   Phase B, immediately after `init` creates the state file, and
   nothing before B holds it. On a resume this item comes straight after
   item 11, or after the answer at item 8 that makes this one, and before
   `phase-start`: every command that writes refuses a session without the lock.
   An answer given before the lock is held is kept aside, and recorded once
   it is. At a stop release it last; for a reply that comes later, take it,
   record, release. `--other-session` ends another session's hold: only on
   the owner's word that it is gone. A refusal names the holding run and the removal
   command — surface both and stop; `locked by another write` means a
   claim is in progress: wait about a minute and rerun. The script takes
   over stale locks (no state file, or state DONE with no
   follow-up open, or abandoned) by
   itself; everything else is reported, never assumed.
8. **Live run** (`tree.runsLive` true) with no `--resume`: offer the
   resume prompt for each run `tree.liveRuns` names — the recorded
   phase, `--from <phase>` (validated by `from-validate`), or abandon,
   once its session is gone (`--other-session`, see Resume). Abandon ends this walk: no later item fires. Name each run in
   `tree.unreadableRuns` to the user; never resume one.
9. **Constitution not set** (`speckit.constitutionSet` false): OFFER
   running `/speckit-constitution` once — the principles are the
   owner's to write, declining is fine, and the offer is not repeated
   within a run. Derive the dot form when the recorded form is
   `dot-commands`, as everywhere. On a fresh run there is no state
   file yet to consult: make the offer, hold the answer aside as A
   holds the seed, and write it under `gates.constitution` as `init`'s
   next act in B — the write, not memory, is what once-per-run rests
   on, so a session that dies before it may ask once more. On a
   resume, read "The constitution offer on a resume" in
   `${CLAUDE_PLUGIN_ROOT}/docs/rare-paths.md` first. The offer is a conditional stop that `--auto` does not
   collapse — like C, and like G where no one answered it in advance,
   it needs an answer only the owner can give,
   and no answer is ever invented for it. An accepted write is staged
   by K as its own separate commit, named like every other path — a
   governance file never rides silently inside the feature's commits.
   For an accepted write orphaned before B exists, read "An orphaned
   constitution write" in `${CLAUDE_PLUGIN_ROOT}/docs/rare-paths.md`.
10. **Illegal `implementer` value** (config or flag resolving to a value
    that is none of `claude`, `handoff` or `ask` — unset is not a value
    and never stops anything): stop and name the value — never coerced,
    never treated as unset. Before naming it, read "An illegal
    implementer value" in `${CLAUDE_PLUGIN_ROOT}/docs/rare-paths.md`. A
    `--review-mode` that is neither `commits` nor `pauses` stops the same way.
11. **git absent or unusable** (`capabilities.gitUsable` false): stop. This item FIRES
    FIRST — before item 1 and before every other decision on this list.
    It is numbered eleventh only so items 1 to 10 keep their numbers,
    as item 10 is. Name the tool and why it cannot be used, as
    `gitReason` names it, and print what "The git stop" gives for that
    reason — the link `https://git-scm.com/downloads` only when git is
    absent or broken — record the answer, and install or configure
    nothing — the missing-tool ground rule at the top of this document,
    applied. Before reporting the stop, read "The git stop" in
    `${CLAUDE_PLUGIN_ROOT}/docs/rare-paths.md`.

**Base branch:** the resolution order is the override, then
`origin/HEAD`, then the configured `baseBranch`, then the current branch
when there is no remote. `baseBranchSource` names the winner — print it,
except `override`: print the layer that set it, never that word.
When any of `baseBranchOverride`, `--base-branch`, `--branch`,
`--spec-dir`, `commitTrailers` or `--trailer` is set, or a resumed
run's state file records one, read
`${CLAUDE_PLUGIN_ROOT}/docs/configuration.md` first, and follow it.

**Implementer:** render this line as "The Implementer line" in
`${CLAUDE_PLUGIN_ROOT}/docs/configuration.md` says, and Test command as "The Test command line" there.

**Not asked:** name each, with its flag: the local commits as each piece is
built (`--review-mode commits`), K's commit and L's push and pull request
(`--auto`), and the release (`--auto-release`). A person must see, before
anything is spent, that a run may reach its end with no question.

**Seed forms.** The seed is interpreted three ways, in order:

1. Text matching `Phase <N>: <title>` — read that section out of
   `planFile`.
2. `#` followed by digits — fetch that GitHub issue. Needs a GitHub
   remote and `gh`; without them, fail with a message naming which is
   missing. NEVER fall through to treating `#123` as a feature
   description — silently specifying a feature called "#123" is worse
   than stopping.
3. Anything else — the feature description, verbatim, which is what the
   specify command takes natively.
<!-- end -->
