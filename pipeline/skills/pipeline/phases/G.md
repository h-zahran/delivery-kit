<!-- share ask -->
**G — implementer gate.** STOP AND ASK, unless `implementer` pre-answered
it: implement with Claude here, or produce a handoff package for a
cheaper model. The package's forbidden list is DERIVED, not hardcoded:
the fixed rules (no commit, no push, no branch operations, no pull
request) plus whatever `releaseCommand` and `verifyCommand` name, plus
any deploy or migration verb found in the tasks file. `--auto` never
collapses this gate: it spends money.
When the implementer answer is `claude`, G then asks the review question
below, which nothing pre-answers.

When `implementer` resolves to `claude` or `handoff` (config or flag), G
records that answer in `gates` and does not ask it — the choice was
typed on purpose. With `claude`, G still stops for the review question
below; with `handoff`, G does not stop. `ask` pre-answers nothing: G
stops, asks, and records the
owner's answer in `gates` like any asked gate. It is how a command line
takes back a stop a configuration file gave away. Everything else about G
is unchanged, and a pre-answered `implementer` silences nothing else: cap
breaches, hard failures and every other gate still stop exactly as
before. An illegal `implementer` value — one that is none of `claude`,
`handoff` or `ask`, unset being no value at all — stops pre-flight by
name, never coerced and never treated as unset.

Record the answer under `gates.G`, and treat that entry as its only
authoritative record — the re-ask suppression every gate relies on reads
`gates`. The state file also carries a top-level `implementer` field,
created empty by `init` and read by nothing: write nothing there.
`gates.G` is an object: `answer` holds the implementer answer and
`reviewMode` the review answer. A `gates.G` that is a plain string comes
from an older pipeline: read "A state file from an older pipeline" in
`${CLAUDE_PLUGIN_ROOT}/docs/rare-paths.md`.

On a re-entry into G — a `--resume`, or `--from G` — read "A re-entry
into G" in `${CLAUDE_PLUGIN_ROOT}/docs/rare-paths.md` first.

Once the implementer answer is `claude`, asked or pre-answered, G asks
the review question — commits or pauses — and records the answer as
`gates.G.reviewMode`, `commits` or `pauses`. The review question is
asked on every fresh `claude` run: no configuration key or flag
pre-answers it, and `--auto` never collapses it. When the implementer
answer is `handoff`, G does not ask the review question and says so in
one line: review pieces are not available on the handoff path, and the
run keeps the single-commit flow.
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
