# pipeline

Drives one unit of work from an idea to a verified build: specification, plan,
tasks, implementation, review and release — stopping to ask you at every step
that leaves your machine or cannot be undone by editing a file.

## Install

```
/plugin marketplace add h-zahran/delivery-kit
/plugin install pipeline@delivery-kit
```

Pairs well with [handoff](../handoff/README.md): if the context guard fires
while a run is parked at a gate, the handoff document records the phase and the
resume command alongside everything else.

## How you start it

Type the command. It never starts on its own. Typed bare, `/pipeline` runs the
pipeline skill directly. `/pipeline:pipeline` goes through the plugin's
command, which hands the skill your seed unchanged. Either way, the same skill
runs:

```
/pipeline Phase 9: Claim Pack                    # a heading in your plan file
/pipeline #123                                   # a GitHub issue
/pipeline add a CSV export to the report page    # just describe it
```

The seed is read three ways, in that order: text shaped like
`Phase <N>: <title>` is pulled out of your plan file; `#` plus digits fetches
that GitHub issue; anything else is the feature description, verbatim. With no
GitHub remote or no `gh`, a `#123` seed **stops** rather than quietly
specifying a feature called "#123". A `gh` that is not logged in fails there
too: see [Requirements](#requirements).

**The plan-file seed.** Type the heading's text, `Phase <N>: <title>`, as it
stands in the file the `planFile` setting names (`main-plan.md` by default).
Phase A finds that section and quotes it verbatim as the feature
description. No script reads the plan file: Claude does, so nothing in the
plugin fixes the heading level or where the section stops. This repository's
own plan is the shape it was built against: each phase is a
`## Phase <N>: <title>` heading, and its section runs to the next `#` or `##`
heading. Keep to that shape and the section has one reading. Copy the heading
text rather than retyping it, so a dash in the title is the same dash.

## What you see first

Pre-flight prints what it detected before doing anything:

```
Project type : mobile-android  (override)
spec tool    : 0.16.5 at .specify/ — hyphen-skills — sh scripts — in range
Constitution : set
git          : present
Base branch  : main  (from origin/HEAD)
Test command : "npm test"  (from the repository's .delivery-kit.json)
Implementer  : claude  (from ~/.delivery-kit.json)
Remote       : github  (gh present)
Available    : jq, git, gh, handoff, code-review, browser tools
Missing      : adb
Will skip    : N.5 — no adb on PATH — the device strategy cannot run
```

Read the `Will skip` lines. Every degradation is named here, before work starts,
rather than discovered later.

## What happens next

Twenty phases, from specification to release:

```
preflight → A  B  C* C.5 D  E  F  F.5 G* H  H.5 H.7 I  J  K* L* M  N  N.5 O* → DONE
            └─── specify & plan ────┘ └── build ──┘ └──┘  └───── ship ─────┘
                                                   review

* = stops and asks you first
```

| | Phases | What happens |
|---|---|---|
| **Specify & plan** | A – F.5 | The seed becomes a specification, you answer the clarifying questions, then a plan, a task list, an analysis pass, and a recorded test baseline. |
| **Build** | G – H.7 | You choose who implements and, for a build here, how to review it: commits or pauses. A build here goes one piece (one phase of the task list) at a time, one commit per piece, independent tasks in parallel; then a convergence pass, committing what it changed. A handoff run builds in one pass, and K makes its feature commit. |
| **Review** | I – J | One review round, every lens at once — contract compliance, security, tests, the code-review skill's bug lens and a simplify lens — and one round of fixes, which the code-review skill reads once more; then the analyzer and the full suite, classified against the baseline. |
| **Ship** | K – O | Show what is already committed and what is left, commit the rest, push, open the pull request with its review guide, act on comments from people with write access, re-verify, prove it actually runs, release. |

`pipeline:status` reads a run's state file and reports where it got to, which
gate or pause it is waiting on, and the exact next thing to type.

To see what a finished run leaves before your first, read
[an annotated run](docs/examples/018-annotated-run.md): each file of this
repository's own `specs/018-progress-commits-pieces`, with the phase that
wrote it.

## What ships

The orchestrator is the thing you invoke. `pipeline:spec-review` and
`pipeline:device-verify` run inside a phase, and you can also invoke them
directly when you want that one job without a run. `pipeline:status` and
`/pipeline:follow-up` are for the time beside a run and after it.

| Piece | Kind | Does |
|---|---|---|
| `/pipeline`, or `/pipeline:pipeline` | the skill, or the command that calls it | Starts a run. The only entry — the orchestrator never invokes itself. |
| `pipeline:status` | a skill | Read-only. Where a run got to, who holds the lock, which gate or pause it waits on, what to type next. |
| `/pipeline:follow-up` | a skill only you can start | For a pull request a run opened. Reads its comments and checks once, fixes, tests again, shows the commits, and pushes once after your yes. [How it works](docs/phases.md#following-up-a-pull-request). |
| `pipeline:spec-review` | a skill | Audits an implementation against its specification with three independent lenses: contract compliance, security, and tests. Runs at the deep-review phase, and stands alone when a feature claims to be done and you want to know whether the spec agrees. |
| `pipeline:device-verify` | a skill | Builds, installs and drives a mobile release build on one attached device, screenshots what changed, and reads the screenshots back. Runs at the runtime check on an Android project, and stands alone when a change claims to work on a device and nobody has watched it do so. |

[The phase reference](docs/phases.md) names every phase these run in.

## The five gates

A gate shows you the content and waits. There are five; the other things that
stop a run are listed under the table.

| Gate | Phase | You see | Skippable by |
|---|---|---|---|
| Clarify | C | Every question, one at a time | nothing — only you know the answers |
| Implementer | G | One question, three choices: build here with a commit per piece, build here with a pause before each piece's commit, or a package for a cheaper model | the `implementer` setting answers who builds; only `--review-mode`, typed in the command, answers commits or pauses |
| Commit | K | The commit list (a merged-in branch shows only as its merge), each commit with its message and files; then what is left and the exact commit message | `--auto`, unless a path lies outside the feature or there is a commit it cannot show |
| Push & PR | L | Branch name, PR title, the full body with its review guide | `--auto`, except for the stops L names itself, such as a commit it cannot show |
| Release | O | The exact command, and where it publishes | `--auto-release` only |

When the branch holds commits and nothing is left to commit, the commit and
push gates are one stop: one question shows both, and one answer covers both.
They stay apart under `--auto`, without a GitHub remote or `gh`, and on a run
an older pipeline started. Before the push, the run checks that the branch,
the title, the commit and the body are still the ones you saw; if any changed,
it asks you about the push again.

`--auto` collapses only the commit and push gates. Publishing is the least
reversible thing this tool does, so it needs its own flag, typed on purpose —
one flag must not mean both "commit for me" and "publish for me".

Other things still stop a run, and no flag collapses them: a loop hitting its
cap, a required tool missing, any hard failure, a failed runtime check, the
constitution offer at pre-flight, a state file tracked in git, and a few stops
made by the commit and push phases. [The configuration
page](docs/configuration.md#the-implementer-key) has the whole range. In pause
mode the run also stops before each piece's commit; that is a stop you chose,
not a gate.

> **Worth knowing before you automate.** A fresh run can reach the end without
> asking you anything, but only when you typed both `--auto` and
> `--review-mode commits` and the `implementer` setting is `claude`. It then
> commits, pushes and opens the pull request by itself; publishing still needs
> `--auto-release`. Without `--review-mode`, a run that builds here stops at G,
> and a handoff run parks at H. A run re-entered past G is different — with
> `--auto` and no release command, it can reach the end without a gate asking
> anything (a pause, in pause mode, still stops it). The `implementer` setting can come from
> a config file you did not write; that is why pre-flight prints an
> `Implementer` line naming which file or flag the value came from. Set
> `implementer` to `ask` to take the implementer question back on a fresh run.
> `baseBranchOverride`, `commitTrailers` and `testCommand` can come from such a
> file too: pre-flight names the file each came from, on its `Base branch`,
> `Trailers` and `Test command` lines.
> [The configuration page](docs/configuration.md#the-implementer-key) gives the
> whole range.

## Reviewing a run commit by commit

A run that builds here leaves a branch meant to be read one commit at a time,
and the pull request says how. Its body carries a review guide: a table with
one row per commit, oldest first, giving the commit, its kind, the piece it
built, the task IDs and the files. One line above it tells you to read it top
to bottom. On a feature too large for one pull-request body, the body gives
each commit's file count, and the full guide follows as pull-request comments.
[A sample review guide](docs/examples/review-guide.md) shows one, with its
escaping rules.

| Kind | Made by | Holds |
|---|---|---|
| `spec` | H, before the first piece | The spec directory — specification, plan, task list and the rest — on its own. Absent when you committed the spec yourself. |
| `piece` | H, once per piece | One phase of the task list: its work, and the task list with that phase's tasks marked done. |
| `converge` | H.5 | The tasks the convergence pass found missing, appended as a phase of their own, and their work. |
| `simplify` | H.7 | What the simplify pass changed. Only a run begun before pipeline 1.7.0 makes one: from 1.7.0 the simplify lens's fixes ride in I's `review` commit. |
| `review` | I | The fixes from the deep review's one round, for every lens. |
| `tests` | J (or K: its empty record commit, in a run without pieces) | The fixes for new test failures — or, when a failure was waved through and J changed nothing since its last late commit, an empty commit that records it. In a run without pieces, J's fixes ride in K's commit, and K makes that empty record commit only when nothing is left to commit. |
| `constitution` | K | A constitution written by an accepted pre-flight offer, always on its own. |
| `other` | K, M, N | What was left for K, and the fixes for pull-request comments and from the re-verify pass. |

Read the `spec` commit first: it says what the rest is meant to do. Then read
each piece in order — [the phase reference](docs/phases.md) says what each
phase leaves behind. The guide is rebuilt whenever the review or re-verify
phases push, so it never lists fewer commits than the branch holds. The run's
final summary carries it too. In pause mode you saw each piece before its
commit; the guide is still the map of the branch.

A handoff run builds in one pass, so K makes its one feature commit, and the
deep-review and test fixes ride in it. Its message carries any failure waved
through at J — or, when K has nothing left to commit, an empty record commit
of kind `tests` does. The fixes for pull-request comments and from the re-verify
pass, and an accepted constitution, still get rows of their own.

## What it never does

No force-push. No history rewrites. No skipped hooks. No `git add -A` or
wildcard staging — every commit names every path. No branch deletion. And it
never merges the pull request it opens: it opens one and stops.

A failed phase rolls nothing back. It prints the phase, the reason, and the
working tree as it stands. The working tree is the evidence, and cleanup is your
call. The lock is released, so a failed run does not hold your repository, and
the next invocation offers to resume.

## Stopping and resuming

```
/pipeline <seed> --until G     # run to that phase, then stop cleanly
/pipeline --resume             # pick up where it left off
/pipeline:status               # where am I, what is it waiting on, what do I type
```

`--until` leaves the state file intact and releases the lock, so the run is
resumable. `pipeline:status` is read-only: it never edits anything, never takes
the lock, and never advances a phase.

## Flags

| Flag | Effect |
|---|---|
| `--auto` | Collapse the commit and push gates. Not clarify, not implementer, not release. |
| `--auto-release` | Collapse release as well. Never implied by `--auto`. |
| `--resume` | Re-enter a live run at the phase it recorded. |
| `--until <phase>` | Stop cleanly after that phase — state intact, lock released, resumable. |
| `--from <phase>` | Re-enter earlier. Refused unless the artefact that phase consumes exists. |
| `--dry-run` | Leaves a branch, a spec folder and a state file behind (see below the table). Runs the spec phases for real, then prints what the rest would do and stops. |
| `--implementer <claude\|handoff\|ask>` | Pre-answer who builds, or restore the question. |
| `--review-mode <commits\|pauses>` | Pre-answer how you review a build here, for this run alone. No configuration file can. |
| `--base-branch <name>` | Cut the feature branch from this branch. Beats the remote's default. |
| `--branch <name>` | Name the feature branch. Default: the run's name. |
| `--spec-dir <path>` | Name the spec folder. Its last segment is the run's name. |
| `--trailer <token: value>` | Add a trailer to every commit. Adds to the `commitTrailers` key. Repeat for more. |
| `--config <path>` | Merge a JSON file over the resolved settings. |

`--dry-run` is not a preview of the spec phases. It runs them as a normal run
does, so it creates the feature branch (named by `--branch`, else the
feature's name, such as `012-csv-export`) and switches you onto it. It leaves
the spec folder the spec tool writes (`specs/012-csv-export/`, or your
`--spec-dir`), and the run's folder, `.delivery-kit/runs/<feature>/`, which
holds the state file `progress.json`. All three are still there when it
stops. You are left on the new branch with the spec folder uncommitted:
nothing commits it before H, and a dry run stops before H. Run it on a tree
you are happy to branch from.

## Requirements

- [spec-kit](https://github.com/github/spec-kit) initialised in the target
  repository. The pipeline drives it; it does not replace it, and it stops with
  instructions when it is absent. Set it up with the same two commands that
  stop prints — the first needs [uv](https://docs.astral.sh/uv/), the second
  runs from the target repository's root:

  ```
  uv tool install "specify-cli==0.16.5"
  specify init --here --integration claude
  ```

  When scripting the setup, pin the version —
  `uv tool install "specify-cli==<version>"` — and note that
  `--non-interactive` exists only from 0.16.x: a 0.15.x scripted init needs an
  explicit `--script sh|ps` or the interactive picker fires. Tested against
  0.15.x through 0.16.x; other versions warn and continue.
- `jq` 1.6 or later, on every platform. On Windows, check it from Git Bash: see
  [the Windows notes](../README.md#windows). On Windows, a `gh.cmd` alone (as
  Scoop installs it) is enough: every `gh` call the run makes uses the name
  pre-flight found.
- `git`, on every platform. Unlike the optional tools below, an absent `git`
  does not degrade a phase — it stops the run at pre-flight, because branching,
  committing and opening a pull request are all git operations and pre-flight's
  own branch and working-tree reads are git commands. Pre-flight names it and
  points at <https://git-scm.com/downloads>; nothing is installed for you. It
  stops the same way when git is found but will not work on the repository —
  git refuses it because another user owns it, git itself fails to run, or no
  repository opens at the folder — and says which, and where to look next;
  for an ownership refusal it tells you how to check, before you trust it,
  that the repository git found is your own checkout. Nothing is configured
  for you.
- Optional, each degrading a *named* phase when absent, announced before any
  work starts: `gh` for the pull-request phases (without it the run pushes,
  prints a comparison link, and skips the review phase M); a browser or an attached
  device for the runtime check; the code-review skill for the review round's
  bug lens.
- `gh` must also be logged in: run `gh auth login` once, and `gh auth status`
  to check. Pre-flight checks only that `gh` is on PATH, not that it is logged
  in, so a logged-out `gh` shows as present and fails at the first phase that
  calls it: A for a `#123` seed, L when it opens the pull request.

## Configure

Nothing is required. Every setting has a default or a detection path, and
everything detected is printed at pre-flight, so a wrong guess is visible rather
than silent.

Settings go in a `pipeline` block in `.delivery-kit.json`:

```json
{
  "pipeline": {
    "planFile": "main-plan.md",
    "testCommand": "npm test",
    "analyzeCommand": "npm run lint"
  }
}
```

The full key reference is [docs/configuration.md](docs/configuration.md).

Everything the pipeline writes lives under `.delivery-kit/` — one directory per
run, a lock file, and a small card that says how the run stands
([what it holds](docs/configuration.md#the-runs-card)). On the first run it
offers to add that one line to your `.gitignore`, showing exactly what it will
write. Declining is fine: the run works the same, without the card.

## Troubleshooting

| What you see | Why | What to do |
|---|---|---|
| It stops immediately at pre-flight | No spec tool, no `git`, a dirty tree, a live lock, an illegal `implementer` value, or — on a re-entry — a state file tracked in git, waiting for you to confirm its answers | It names which. There is no degraded mode for a missing spec tool. |
| "The repository is locked by a live run" | Another run holds the lock and still has a state file | It prints the holder, the session and the exact command that ends its hold — run that yourself, once that session is gone. Only a lock whose run has no state file, is already DONE, or was abandoned, is taken over automatically. |
| "this session does not hold the repository lock", or "is held by another session" | Every command that writes to a run needs the lock, so two sessions cannot write one run | Resume with `/pipeline --resume`: it takes the lock. If the other session still works, leave the run to it. If it is gone, run `progress.sh lock-release <feature> --other-session`, then resume. |
| "needs the test baseline" or "needs G's answer" | `--from H` or later skipped the phase that records it | Use the `--from` the message names. |
| "…is locked by another write (.delivery-kit/lock.lock)" | Another `lock-take` or `lock-release` was claiming the lock at that moment | Wait about a minute and rerun: a claim takes a second, and a guard left by a process that died is broken after a minute. |
| A run reached the end without asking you anything | A re-entry past G — `--resume` into a run already past G, or `--from` a later phase — with `--auto`, and no release command (or `--auto-release`). Or a fresh run with `--auto`, `--review-mode commits` and `implementer` set to `claude`: pre-flight's `Not asked` line said so. | Re-enter without `--auto`: the commit and push gates then ask wherever they have no answer yet, and a commit gate that `--auto` collapsed asks again. Check the `Implementer` line in the pre-flight block: it names the layer the implementer answer came from. |
| A phase was skipped | A capability is missing | Pre-flight named it, and the reason, before work started. Scroll back to the `Will skip` lines. |

On Windows, also read [the Windows notes](../README.md#windows).

## Known limits

Runtime verification on mobile is Android-only in this version. Detection runs
at the repository root, so a monorepo resolves as one project. Only the Claude
Code harness is supported. The pipeline opens a pull request; it never merges
one.

## Licence

MIT. See [LICENSE](../LICENSE).
