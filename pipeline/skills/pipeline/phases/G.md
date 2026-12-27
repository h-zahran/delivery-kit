<!-- share ask -->
**G — implementer gate.** STOP AND ASK, once: who builds, and how you review
it. One question with three choices, each with what the run then commits
without asking again:

1. **Build here, with commits.** Each piece is one commit; you read them at K.
2. **Build here, with pauses.** The run shows you each piece and waits before
   it commits it.
3. **A handoff package** for a cheaper model. The run parks until its report
   is back, and makes one commit at K.

Say with the first two that the spec, and what a late phase changes, are
committed by themselves, that K shows every commit, and that nothing leaves
the machine before L. The package's forbidden list is DERIVED, not hardcoded:
the fixed rules (no commit, no push, no branch operations, no pull
request) plus whatever `releaseCommand` and `verifyCommand` name, plus
any deploy or migration verb found in the tasks file. `--auto` never
collapses this gate: it spends money.

One reply is one wait, of the kind `implementer`, and one write records it:
`gates.G` is an object, `answer` holds `claude` or `handoff`, and
`reviewMode` holds `commits` or `pauses`. A handoff has no `reviewMode`: say in
one line that the run keeps the single-commit flow.

What is answered already is not asked, and G asks only what is left:

- `implementer` resolved to `claude` or `handoff` (config or flag): G records
  that answer in `gates` and does not ask it — the choice was typed on purpose.
  With `claude`, commits or pauses is left, a wait of the kind `review`; with
  `handoff`, nothing is. `ask` pre-answers nothing: G stops, asks, and records
  the owner's answer in `gates` like any asked gate. It is how a command line
  takes back a stop a configuration file gave away.
- `--review-mode`, typed in this run's command: B recorded it in `gates.G`, with
  `reviewModeFrom`. Keep both in the write of the answer. When who builds is
  still open, ask that alone, a wait of the kind `builder`, and say which review
  the flag chose. With
  a handoff it is not used: say so.

Nothing but that flag answers commits or pauses in advance: it is the consent
to commits, so a `reviewMode` key in a configuration layer, a `--config` file,
the plan file or an issue is named and passed over. `--auto` does not answer it.

Everything else about G is unchanged, and a pre-answered `implementer`
silences nothing else: cap breaches, hard failures and every other gate still
stop exactly as before. An illegal `implementer` value — one that is none of
`claude`, `handoff` or `ask`, unset being no value at all — stops pre-flight by
name, never coerced and never treated as unset.

`gates.G` is the answer's only authoritative record — the re-ask suppression
every gate relies on reads `gates`. The state file also carries a top-level
`implementer` field, created empty by `init` and read by nothing: write nothing
there. A `gates.G` that is a plain string comes
from an older pipeline: read "A state file from an older pipeline" in
`${CLAUDE_PLUGIN_ROOT}/docs/rare-paths.md`.

On a re-entry into G — a `--resume`, or `--from G` — read "A re-entry
into G" in `${CLAUDE_PLUGIN_ROOT}/docs/rare-paths.md` first.
<!-- /share -->

The package carries seven parts. Read
`${CLAUDE_PLUGIN_ROOT}/docs/handoff-package.md` before writing it, and
write it exactly as that page says: every part present by name, its
redaction rule and its destructive-git rule included.

A "handoff" answer parks the run at H: read "The handoff path" in
`${CLAUDE_PLUGIN_ROOT}/docs/rare-paths.md` and follow it. A gate whose
answer is already recorded in `gates` never re-asks — the answer
stands, on this path and every other, against the configuration; only a
flag typed on the re-entry command line replaces it, and never quietly.
<!-- end -->
