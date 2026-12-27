**O — release. STOPS AND ASKS.** Show the exact `releaseCommand` and
where it publishes. Runs only on an explicit yes, or under
`--auto-release` — never under `--auto` alone.
With `releaseCommand` unset there is nothing to publish: record that in the state file and move on — the gate guards a command, it does not invent one.
A re-entered O already listed in `completed_phases` goes straight to
DONE and never runs its command again. O records `gates.O.ran: true`
before the command; a re-entered O that finds it stops and asks, even
under `--auto-release`: it may have published.
<!-- end -->
