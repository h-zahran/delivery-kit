---
description: "Drive one unit of work from a seed to a verified build — specification, plan, tasks, implementation, review and release, with a human gate at every step that leaves the machine or cannot be undone by editing a file. The seed is a `Phase <N>: <title>` heading in the plan file, a GitHub issue as `#123`, or a feature description in your own words."
disable-model-invocation: true
---

Invoke the `pipeline:pipeline` skill now, passing everything after the
command name to it verbatim as the seed: $ARGUMENTS

Do not summarise, reinterpret, or shorten the seed on the way through —
the skill's pre-flight decides what kind of seed it is. If `$ARGUMENTS`
is empty, invoke the skill with an empty seed; the skill's resume prompt
handles a live run, and an empty seed with no live run is the skill's
error to raise, not this command's.

The skill splits the arguments: each flag its Flags table names, with the
value it takes, is a flag wherever it stands, and everything else, in its
order, is the seed. So `/pipeline --auto Phase 3: Login` runs the seed
`Phase 3: Login` with `--auto`. A `--` that stands alone ends the flags: all
after it is the seed, so a feature whose words name a flag can be described
without giving that flag.
