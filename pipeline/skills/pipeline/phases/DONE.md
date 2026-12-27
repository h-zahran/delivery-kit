**DONE.** DONE rebuilds the guide first — before
`phase-start <feature> DONE` and before the lock is released — so a stop
the rebuild raises leaves a resumable run. A run resumed after that stop
goes straight to DONE: O, already completed, never runs its command
again. Then `phase-start <feature> DONE`, release the lock
(`progress.sh lock-release <feature>`), and close the board. Then show
what `progress.sh summary <feature> --ci` prints, every line, in the
person's language and with nothing made better than it says: `not
recorded`, `not known` and `pending` stay so. It reads CI once; wait for
nothing. Under it say in a line or two what shipped, what was skipped and
why, and where the artefacts are; where there is a pull request, name
`/pipeline:follow-up` for its comments and checks. Nothing here stops DONE.
The summary carries that guide, rebuilt as at L, so M's and N's
commits are in it.
<!-- end -->
