**I — deep review, one round.** Measure it as "Measuring phase I" in
`${CLAUDE_PLUGIN_ROOT}/docs/phases.md` says. Every lens runs at once, in one message,
and every lens is read-only until all have reported. Load
`pipeline:spec-review` first, then send that one message. Three
reviewers in one message — contract compliance, security, tests — per
that skill's contract. They read the spec, plan, tasks and the run's
change, as H.7 defines it. Beside them run the built-in `code-review`
skill as lens `bugs`, with the arguments `high --max-findings all <base>
— the change is every commit since <base>, the uncommitted working tree,
and these untracked files, which are part of the change: <each untracked
path, or none>`, never `--fix` or `--comment`: a bare path would narrow
its target to that one file. And one agent runs as lens `simplify` over
the same change, within `codeRoots`, briefed with the simplify skill's
four kinds — reuse, simplification, efficiency, altitude. These
reviewers are dispatched together whatever `maxParallelAgents` says; the
cap binds the fixes. Skip, and say so, the `bugs` lens when the
code-review skill is absent, and the `simplify` lens when `codeRoots`
resolves empty; no other lens is ever skipped. Every finding becomes one
`SEVERITY | lens | file:line | finding` line: a `bugs` finding is
CRITICAL for a crash, data loss or a security hole, HIGH for any other
bug, MEDIUM for the rest; a `simplify` finding is MEDIUM or LOW. The
code-review skill runs as a fork on the session's model and takes no
model; every fix agent runs on `agentModel`. Before the fixes, I says in one
line how many findings there are, with what `progress.sh where <feature>`
prints, runs
`git stash create` and keeps what it prints, or `HEAD` when it prints
nothing, as the round's mark, and lists the untracked files. Group the
findings: two share a group only when one change removes their common
cause and each can still be checked by itself. A group has one owner and
its highest severity; every finding keeps its own line, severity and outcome.
Fixes fan out once, for every lens's findings; groups that touch the
same file run one after another. When the fixes changed a file, the
`bugs` lens reads them once more: the code-review skill with the
arguments `high --max-findings all <mark> — the change is only what the
fixes made: the diff from <mark> to the working tree, and these
untracked files the fixes added: <each path, or none>`, never `--fix` or
`--comment`. Its findings are fixed or deferred with their reason; that
is the last review pass, and J checks what it fixed. I ends with its
late commit (see H.5).
<!-- end -->
