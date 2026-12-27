**E — tasks.** Invoke `/speckit-tasks`, then self-audit the tasks file
against four granularity criteria (the tool's upstream command is not
modified; the audit lives here): each task names the files it touches;
each task is independently verifiable when done; tasks are ordered so
nothing consumes what a later task produces; no task mixes
implementation with a deploy, migration or release verb. Rewrite tasks
that fail the audit. Record `artifacts.tasks`.
<!-- end -->
