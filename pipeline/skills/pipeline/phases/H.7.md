**H.7 — simplify.** No separate pass: the simplify work is the
`simplify` lens of I's round, so the `simplify` skill is not invoked
here. Say so, and move on. H.7
changes no file and makes no commit; a run begun on an older pipeline
that already made H.7's late commit keeps it.

<!-- share change -->
The run's change is every commit in
`<base>..HEAD` plus the working tree: one diff from `git merge-base
<base> HEAD` to the working tree, plus each untracked file — never the
working tree alone, which in the piece flow holds almost nothing.
<!-- /share -->
<!-- end -->
