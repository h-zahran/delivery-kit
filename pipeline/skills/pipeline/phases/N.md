**N — re-verify and update the PR.** Run `analyzeCommand` and
`testCommand` again (or cite the suite, as F.5 allows, without `--base`), classify against
baseline, commit fixes
(`remainder-commit`), then do all of this again on that commit, at most
`maxVerifyIters` rounds. Push to the PR branch only a commit so checked,
with nothing changed since; a cap breach is a conditional stop as at J,
before the push, and what the owner accepts there goes into `gates.N` and
the pull request's body. Its commits and the body it
rebuilds follow the no-attribution ground rule. N is DEGRADED, NEVER
SKIPPED: without a pull request it
still runs the analyzer, runs or cites the suite, still classifies, still commits — it just has
nothing to push a review fix to. The last thing this pipeline does with
code must never be "change it and not check it". N records in the
run's metrics whether it cited a suite result, as `suiteCited`: `true`
or `false`, a JSON boolean.

By the same lookup, N cites J's last full-suite run, green, when nothing
changed after it; under `suiteReuse: commit` a commit K or M made since is
a change.

One classification is inherited rather than made afresh: a failure the owner
accepted at J's cap breach is still new against the baseline, and N must not
re-own it. Report it as accepted, carry it exactly as J's duty carries it, and
never re-enter a fix loop the owner already ended — an answer given at a stop
binds the phases downstream of it, and re-fixing what was accepted overrides
the human as surely as marking it resolved would.
<!-- end -->
