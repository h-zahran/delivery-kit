**H.5 — converge.** Invoke `/speckit-converge` where the install ships
it; where it does not, skip like any other missing capability, saying
so. Appended gap tasks with no dependency between them fan out as in H.

<!-- share late -->
In the piece flow, H.5, H.7 and I each end with one commit of their own
when they changed a file, and J one per fixing iteration (see J) — a
late commit — which `late-commit` records as kind `converge`
(H.5), `simplify` (H.7), `review` (I) or `tests` (J). Piece commits stay
exactly as built: no late phase rebases, fixes up, amends or rewrites a
commit. In the single-commit flow the late phases make no commit, and
their changes stay in the tree for K.

When a late phase starts it runs `progress.sh snapshot <feature> late
<phase letter>`, which saves every path `git status` lists, with its
`git hash-object` (or `deleted`), under `measurements.lateBefore` —
unless the saved list already names that phase, and then it stands. A
`--from` into a late phase adds `--fresh`: the list is saved afresh,
less the paths its failure entry names, so a commit a hook rejected is
still made; only a resume keeps the saved one. The phase runs
`progress.sh late-commit <feature> <phase letter> <message file>`: the
late commit's paths are the ones `git status` lists that are absent from
the saved list or whose content changed since it was saved (for J, or
that a recorded J late commit touched), less any untracked path
outside `codeRoots` (as recorded in `config`), the feature's spec
directory and `tasks.md`;
such a path stays uncommitted for K, which shows it, and a path under
`.delivery-kit/` is never one of them. A late phase whose commit list,
so built, is empty has changed no file, for this rule and for J's. A
late commit names every path as H's commits do, and its message follows
`commitStyle`, names the phase, and carries, on a line of its own,
`Late: <phase letter>`, which `late-commit` adds. A late phase that
changed no file makes no commit and says so; the one exception is J's
record of a waved-through red (see J). When a commit hook rejects a
late commit, read "A commit a hook rejected" in
`${CLAUDE_PLUGIN_ROOT}/docs/rare-paths.md`. A
re-entered late phase's `snapshot` first records, from that commit, any
commit in `<base>..HEAD` that `commits` does not record and that carries
its `Late:` line, and prints its id: that commit is made, and is never
made again; J still runs its last full suite on it. Every `Piece:` and
`Late:` line is matched as a
whole line, and a heading read from one travels as data, as H's heading
does.
<!-- /share -->

H.5's entry carries, as its piece, the heading of the phase converge
appended to `tasks.md`, as `piece-next` prints a heading, and that
phase's task IDs, so `piece-next` never offers that phase as a piece;
H.5's message also carries `Tasks:` and `Piece: <heading>` lines for
it, so H's crash scan
finds it too, and H records a commit carrying `Late: H.5` as kind
`converge`.
<!-- end -->
