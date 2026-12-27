**DONE.** DONE rebuilds the guide first — before
`phase-start <feature> DONE` and before the lock is released — so a stop
the rebuild raises leaves a resumable run. A run resumed after that stop
goes straight to DONE: O, already completed, never runs its command
again. Then `phase-start <feature> DONE`, release the lock
(`progress.sh lock-release <feature>`), close the board, and summarise:
what shipped, what was skipped and why, where the artefacts are.
The summary carries that guide, rebuilt as at L, so M's and N's
commits are in it.
<!-- end -->
