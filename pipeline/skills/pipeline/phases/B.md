**B — specify.** Invoke `/speckit-specify` (derive the dot form if
recorded) with the seed FIRST — the spec tool names the feature
(`NNN-slug`) and creates no git branch itself. With `--spec-dir`, follow B's
rule in `${CLAUDE_PLUGIN_ROOT}/docs/configuration.md`. The feature now has its name:
run `progress.sh init <feature> <branch> <base> <projectType> --started
<startedAt>` (`startedAt` from pre-flight's report; the
branch to cut, named `--branch`, else the feature's name; `init` is
idempotent, so a resume finds the run rather than clobbering it). Then take the lock (`progress.sh lock-take <feature>
<session>`). A state file `init` finds already there is checked
next, as Resume says, before anything in it is used. With `--review-mode`, run
`progress.sh review-mode <feature> <mode>` now, and print its line. Move A's seed into the run directory, and start phase
tracking with `phase-start <feature> B`. A constitution answer held
aside at pre-flight is written into `gates.constitution` here, in the
same breath as the seed. A `.gitignore` answer held aside at pre-flight
is written into `gates.gitignore` the same way. Record `config` here if it
is still empty, as Configuration says: `suite-base` reads it. THEN run
`progress.sh branch-cut <feature>`: uncommitted work travels with it. Record `artifacts.spec`. Then run
`progress.sh suite-base <feature> start` and print the one line it
prints: it starts the full suite on the base commit in the background, in a
separate checkout, for F.5 to cite, or says why not. An exit 1 is printed too and does not stop the
run: F.5 then runs the suite. An exit 3 stops it: read "No test command" in
`${CLAUDE_PLUGIN_ROOT}/docs/rare-paths.md`.
<!-- end -->
