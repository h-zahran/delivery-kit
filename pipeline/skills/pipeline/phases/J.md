**J — analyzer and full suite.** Run `analyzeCommand`, then
`testCommand` (or cite the suite, as F.5 allows, without `--base`).

<!-- share evidence -->
Each time the analyzer ends, record what it came to with
`progress.sh evidence <feature> analyzer <passed|failed|skipped> ["<why>"]`:
`failed` while a finding of this run is open, and `skipped` where no
`analyzeCommand` is set.
<!-- /share -->

<!-- share classify -->
Classify every failure against
`test_baseline` and its kept reports, by file, name and message; one they
do not show is new:
pre-existing failures are reported, not owned; new failures are this
run's to fix.
<!-- /share -->

Fixes for independent failures fan out. Loop until clean
against baseline, at most `maxVerifyIters` iterations; a cap breach is a
conditional stop — show the failures that survived and ask whether to
continue; a hard failure still stops the run outright.
In the piece flow, J commits first, then runs its last full suite on that
commit; a new failure there is fixed, committed and run again, within
`maxVerifyIters` — one late commit (see H.5) per fixing iteration. J
writes nothing after its last full-suite run but the record commit below,
so N can cite that run.

<!-- share carry -->
A breach the owner waves through carries a duty the other caps do not:
record the surviving failures in the state file, and carry them into J's
own commit message and the pull-request body. In the single-commit flow
J makes no commit, and K's commit message carries them instead. In the
piece flow, when a waved-through red must be carried and J changed no
file since its last late commit, J makes one empty commit whose message
is the record, follows `commitStyle` and carries `Late: J` on a line of
its own — `progress.sh late-commit <feature> J <message file> --record`,
with no path, so nothing staged rides along — and records it as kind
`tests` and no files; hooks run, `--no-verify` is never used, and a
re-entered J recovers it as any late commit is recovered. It follows a
red run, which nothing cites, and is made once for each red waved
through: while a record is still the newest commit, `--record` prints
its id. J is the last
full-suite check
before code leaves the machine, and a red that reaches a reviewer as green
is the one outcome this gate exists to prevent. The record lands under
`gates.J`, beside the answer that waved it through — the same key every
answered stop already writes. That answer covers the failures it names and
no others: a later breach on a DIFFERENT set of failures is a new stop,
asked afresh. The never-re-ask rule suppresses a repeat of the same
question, never a first sight of a new one, and a run that inherits an
answer for failures no human has seen has waved through exactly what this
duty exists to surface. Where a degradation named at L leaves no pull
request to carry — no remote, a non-GitHub remote, no `gh` — the commit
message named above carries it alone and the duty is discharged there.
The duty names
three destinations because three usually exist; it never waits on one that
cannot.

Redaction binds that carry exactly as it binds the handoff package: where
a surviving failure's output holds a credential, an endpoint, a token, a
machine path or a user name,
record the fact and its location, never the value. A commit message and a
pull-request body leave the machine, and under `--auto` no gate stands
between them and whoever can read the repository.
<!-- /share -->
<!-- end -->
