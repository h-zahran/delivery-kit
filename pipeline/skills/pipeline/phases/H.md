**H — implement.** Which flow H runs is read from `gates.G`: with
`claude` recorded as G's answer and a review answer recorded beside it,
H builds in pieces as below; otherwise H runs the single-commit flow,
and says which flow it runs and why. A run that enters H with
implementer `claude` and no `gates.G.reviewMode` — it started on an
older pipeline, or it began on the handoff path — keeps the
single-commit flow and says so.

The single-commit flow: invoke `/speckit-implement`. A handoff run's
re-entry first follows "The handoff path" in
`${CLAUDE_PLUGIN_ROOT}/docs/rare-paths.md`.

The piece flow. H builds a piece by invoking `/speckit-implement`
limited to that piece's task IDs — never unscoped, which would build
every piece at once. Before the first piece, H commits the feature's
spec directory alone, every path named, as `docs(spec): <feature>`, and
records it as kind `spec`: `progress.sh spec-commit <feature>` does both.
A spec commit already recorded is never made again; one already in
`<base>..HEAD` with that subject but not recorded is recorded from that
commit, not made again. A spec directory the owner committed already,
with nothing in it uncommitted, gets no spec commit, said so, and the
first piece follows; a spec artefact recorded in `artifacts` that git
ignores is a hard failure that names it, while any other ignored file in
that directory is left alone.
Then H loops: `piece-next` names the next piece; H builds that piece's
tasks; H commits exactly the paths the piece changed, plus `tasks.md`
with the piece's `[X]` marks, which `piece-commit` records as kind
`piece`, with the piece's name, task IDs and files. The loop
ends when `piece-next` prints nothing. A `piece-next` refusal is a hard
failure: H stops per "When a phase fails" and never falls back to the
single-commit flow.

When a piece starts, H shows what `progress.sh where <feature>` prints,
which names the piece and how many there are, and runs
`progress.sh snapshot <feature> piece`,
which saves every path `git status` lists under
`measurements.pieceBefore` with the heading `piece-next` names — unless
the saved list already names that piece, and then it stands: a resumed
piece is compared against the saved list, never against the tree as it
stands. A snapshot that prints a commit id found the piece already
committed and recorded it: do not build it; ask `piece-next` again. The
piece's paths are the ones `git status` lists after the piece and that
are absent from the saved list, plus `tasks.md`. A path under
`.delivery-kit/` is never a piece's path, even where that directory is
not ignored.

Every commit H makes names every path it stages — no `git add -A`, no
wildcards, no directory — and nothing else staged rides along. H commits
a piece with `progress.sh piece-commit <feature> <message file>`: it
takes the heading and task IDs from `piece-next` as data, refuses a
piece whose tasks are not all `[X]`, commits exactly the piece's paths,
never from an empty path list (that would commit whatever is staged),
adds the lines `Tasks: <IDs>` and `Piece: <heading>`, records the commit
as kind `piece`, and prints its id — so does `--list` for a piece it
recovers (see below); else `--list` prints the paths, committing
nothing. The message file holds the rest: it follows
`commitStyle`, names the piece and its task range, and says so where the
piece changed no file but `tasks.md`.

In pause mode, read "Pause mode" in `${CLAUDE_PLUGIN_ROOT}/docs/rare-paths.md`
after a piece is built and before it is committed.

When a commit hook rejects a piece commit, read "A commit a hook
rejected" in `${CLAUDE_PLUGIN_ROOT}/docs/rare-paths.md` before anything else.

If a commit in `<base>..HEAD` that `commits` does not record carries, as
a whole line, `Piece: <heading>` for the piece `piece-next` names, the
piece was committed before a crash: `snapshot` and `piece-commit` record
it from that commit — kind `converge` when it also carries `Late: H.5`
as a whole line (see H.5), else kind `piece` — and print its id; move on
and never rebuild it. A recorded piece is never rebuilt. A built piece
found on resume is handled as "A built piece on resume" in
`${CLAUDE_PLUGIN_ROOT}/docs/rare-paths.md` says.

Fan independent tasks of the same phase out across agents, capped by
`maxParallelAgents`; two agents never edit the same file in one batch —
conflicting work is serialised. One board item per task, updated live.
Record `last_task` after each completion so resume re-enters mid-phase.
In the piece flow, fan-out stays within one piece: it never crosses a
piece boundary.
<!-- end -->
