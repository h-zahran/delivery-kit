**L — push and open a pull request. STOPS AND ASKS.**

<!-- share show -->
Show the branch
name, the PR title and the full body before anything leaves the machine.
The body carries the review guide, shown in full with the rest of the
body. The title, the body and every rebuild of it follow the
no-attribution ground rule, under `--auto` too.
Ask any waiting questions before building the body;
before the push, `progress.sh pending-check <feature>` must exit 0 (see
Gates).
<!-- /share -->

Degradations: no remote — stop after K and say so. Non-GitHub remote, or
no `gh` — push, print the comparison URL, its branch percent-encoded, and skip M (there is no pull
request to review).

After a joint yes (see K), L does not ask its push question again, but
every stop L names still stops it.

<!-- share guide -->
Before anything else, a run whose `commits` holds an old-style string
entry started on an older pipeline: it builds no guide, says so, and
carries on as that pipeline did.
`progress.sh guide <feature>` prints the review guide, or nothing for
such a run. The review guide is a table with one row per commit in
`git rev-list --reverse --first-parent <base>..HEAD`, in that order,
each joined by its
sha to its entry in the state file's `commits`, with the columns commit,
kind, piece, task IDs and files, every row printed, never truncated. An
entry in `commits` whose sha is not in `<base>..HEAD` is named and stops
the run, even under `--auto`: the guide never shows a row for a commit
that is not on the branch; on the owner's answer the run removes those
entries with `progress.sh drop-stale <feature>` — the one write to
`commits` outside `commit-add` — and records the removal under
`gates.L`. Before building it, run `progress.sh record-branch
<feature>`: it records,
oldest first and each before the next, every commit in `<base>..HEAD`
that `commits` does not record, with its files read as K reads them, so
no commit is missing from the guide: its kind is read from its `Late:`
line, its `Piece:` line for the heading `piece-next` then names, or the
subject `docs(spec): <feature>`, and is `other` for any other. A
`Piece:` line on a commit without `Late: H.5` whose heading is not the
one `piece-next` then names, or a commit with no file and no `Late: J`
or `Piece:` line, is never recorded, and it stops L as it stops K; a path outside
the feature is no reason to leave a commit unrecorded. The table is
headed with one line:
`Read this branch commit by commit, top to bottom: each row is one commit, oldest first.`
It shows each piece name and path as a code span and a `|` as `\|`, and
`guide` refuses a cell holding a carriage return or a line feed: that
stops L and names the commit, so no piece name or path can break the
table or add markup to the body.
Once the pull request is open, `progress.sh pull-request <feature>
<address>` records it with the commit that was pushed, and after each
later push `progress.sh pull-request <feature>` does. A refusal is said,
and stops nothing. Where it says that origin's branch holds another
commit than the one here, the text of the pull request stays as it is until
that is put right, as the guide is read from what is here.
Whenever M or N pushes to the pull request, the guide table in its body
is rebuilt as at L and swapped in, the rest of the body kept as it
stands but for what the owner accepted at N, with `gh pr edit <number>
--body-file`, so the body never lists fewer commits than the branch holds. When the body would pass GitHub's limit
of 65,536 characters, read "A body over the GitHub limit" in
`${CLAUDE_PLUGIN_ROOT}/docs/rare-paths.md`.
<!-- /share -->
<!-- end -->
