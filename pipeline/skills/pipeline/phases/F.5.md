**F.5 — test baseline.**

<!-- share nosuite -->
With `gates.B.testCommand` recorded, F.5, J and N
follow "No test command" in `${CLAUDE_PLUGIN_ROOT}/docs/rare-paths.md`.
<!-- /share -->

Once H has begun, F.5 keeps the baseline it finds and runs nothing.
Run `testCommand`. Record the result verbatim
in `test_baseline` (`exit <status>, no output` where that is blank), with the failed
tests and `reports kept` file `suite-record` names: J classifies
against both.

<!-- share cite -->
Every full `testCommand` run is bracketed: `progress.sh suite-key
<feature>` before it, its stdout and stderr in one file in the run
directory, `suite-record <feature> <key> <file> <rc>` after, with `-` for
no key; print what it says (`-` or a refusal: no result kept). F.5, J and N may cite, quoting its two
lines verbatim, a `suite-lookup <feature>` that exits 0 — a GREEN result (at N, also
J's with only plain skips) for these
identical files, git state as `suiteReuse` says, and command — instead of
running; red or missing, run.
<!-- /share -->

F.5 adds `--base`, which also accepts one for these files
without the run's untracked spec directory. F.5 first runs `progress.sh
suite-base <feature> peek`: on exit 2, unless `--until F.5` or `--dry-run`
holds, it does G's asking now (question kinds `implementer`, `review`).
Then `suite-base <feature> wait`, again while it exits 2 — it waits for the run
B started, and never decides reuse — then asks `suite-lookup <feature>
--base`; an exit 1 from the wait is printed too, and the lookup
follows. F.5 records in the metrics whether it cited, as
`f5Cited`, a JSON boolean, and the wait's last line as `baseSuite`.
<!-- end -->
