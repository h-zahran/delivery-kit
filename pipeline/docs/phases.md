# Phase reference

`--until C.5`, `--from H.7` and pre-flight's `Will skip: N.5` all speak an
alphabet. [The README](../README.md) draws the shape of it and names the phases
that stop and ask you. This page is the rest: every letter, including the
fractional ones, with what it does and what it leaves behind.

You need this when a run stops somewhere and you want to know what it had
already finished, or when you are choosing a value for `--until` or `--from`.

## The letters

| Phase | Name | What it does |
|---|---|---|
| pre-flight | probe and decide | Reports the project type, the spec tool, the constitution, the base branch, the implementer setting and its source, the remote, and what it will skip. Stops if the spec tool is missing, if the tree is dirty with work no run claims, or if `implementer` holds a value that is not `claude`, `handoff` or `ask`; and on a re-entry whose state file is tracked in git, it stops until you confirm the answers recorded in it. |
| A | extract the seed | Turns your argument into a feature description — a section of the plan file, a GitHub issue, or the text verbatim. |
| B | specify | Runs the spec-kit specify command. The spec tool names the feature; the state file and the feature branch are created here. |
| **C** | clarify | **Stops and asks.** One question at a time, until the tool has none left or the pass cap is reached. Only you know these answers, so no flag collapses this. |
| C.5 | spec quality gate | Audits the spec itself: every requirement testable, none contradicting another, every term defined, nothing from the seed silently dropped. |
| D | plan | Runs the spec-kit plan command, and checks the plan against the constitution. |
| E | tasks | Runs the spec-kit tasks command, then audits each task for a named file, independent verifiability, and ordering. |
| F | analyze | Runs the spec-kit analyze command and fixes what it finds, in a capped loop that ends after a round with no critical or high finding — see [the analyze loop](#the-analyze-loop). |
| F.5 | test baseline | Runs the test command and records the result verbatim. Failures that exist *before* the feature are not the feature's, and phase J classifies against this record. May reuse a green result on identical files instead, or on the files as they were before the feature, or a result the run's own background run recorded on the base commit. While that run still works, G's question is asked here — see [reusing a suite run](#reusing-a-suite-run). |
| **G** | implementer | **Stops and asks** one question with three choices: build here with **commits** (one commit per piece, read afterwards), build here with **pauses** (a stop before each piece's commit), or a package for a cheaper model. Each choice says what the run then commits without asking. The `implementer` setting answers who builds, and `--review-mode`, typed in the command, answers commits or pauses; G asks only what is left, and `--auto` answers neither. Choosing the package parks the run and hands you a brief. |
| H | implement | Runs the spec-kit implement command. On a run that builds here, it commits the spec first, then builds one phase of the tasks file — a *piece* — at a time and commits each piece on its own; in pause mode it stops before each piece's commit (go on, fix this, or stop here). A handoff run, or one begun on an older pipeline, builds in one pass and leaves the commit to K. Independent tasks in the same group run in parallel; two agents never edit one file. |
| H.5 | converge | Re-reads the tree against the spec and appends whatever is still missing as new tasks. Skipped, and said so, where the spec tool does not ship it. In the piece flow, commits what it changed. |
| H.7 | simplify | No separate pass: the simplify work is the `simplify` lens of I's round. Says so, changes no file and makes no commit. A run begun before pipeline 1.7.0 keeps the commit its H.7 already made. |
| I | deep review | One round, every lens at once, all read-only until all have reported: spec-review's three (contract compliance, security, tests), the code-review skill as `bugs`, and a `simplify` lens, over the run's whole change. One fix fan-out for every lens's findings; then, when the fixes changed a file, the code-review skill reads only what they changed, once. In the piece flow, the phase commits what it changed. |
| J | analyzer and full suite | Runs both commands (or reuses a green suite result on identical files) and classifies every failure against the F.5 baseline. Pre-existing failures are reported, not owned. A failure waved through at a cap is recorded and carried into J's own empty record commit, made once for each red waved through, and not again while it is the newest commit (in the single-commit flow, into K's commit, or into an empty record commit K makes when nothing is left to commit) and the pull request. In the piece flow, commits what it changed before its last full-suite run, one late commit per fixing iteration, and runs that run on the commit it leaves, so N can cite it. |
| **K** | commit | **Stops and asks.** Once the branch holds commits, shows every one of them with its message and files, then what is left — every path named, never a wildcard — and the exact message. Collapsed by `--auto`; once the branch holds commits, it still stops for a path outside the code roots, the spec directory and the tasks file, or for a commit it cannot show. When the branch holds commits and nothing is left to commit, K and L are one stop: one question shows the commit list and the branch, title and whole body, and one answer covers both; L's own checks run before it. They stay apart under `--auto`, with no remote, a remote that is not on GitHub or no `gh`, and on a run whose commit records an older pipeline wrote. |
| **L** | push and pull request | **Stops and asks.** Shows the branch, the title and the whole body before anything leaves your machine. The body carries a review guide, one row per commit, oldest first — see [reviewing a run commit by commit](../README.md#reviewing-a-run-commit-by-commit). Collapsed by `--auto`, except for the stops L names itself, such as a commit it cannot show or a state-file record of a commit that is not on the branch. Degrades where there is no remote, or no GitHub. Asked together with K when K's row says so; after that joint answer, L does not ask its push question again, but every stop it names still stops it. Before the push, L checks the branch, the title, the commit and the body again, and any difference from what was shown stops the run and asks L on its own. |
| M | pull request comments | Runs no review of its own. Reads, once per round, the pull request's comments from people with write access and its check results, and fixes those, in a capped loop. Posts nothing; never waits for a pending check. Skipped, and said so, when there is no pull request. |
| N | re-verify | Runs the analyzer and the suite again (or reuses a green suite result on identical files), classifies, commits fixes, pushes. **Degraded, never skipped** — the last thing a run does with code must not be "change it and not check it". |
| N.5 | runtime check | Proves the change actually runs: a browser for a web project, a device for Android, otherwise the configured verify command. Reports honestly when no strategy applies rather than inventing one. |
| **O** | release | **Stops and asks.** Shows the exact release command and where it publishes. `--auto` does *not* collapse this; `--auto-release` does, typed on purpose. Records and moves on when no release command is set. |
| DONE | | Releases the lock and shows [what was made sure of](#what-was-made-sure-of), then what shipped, what was skipped and why, and where the artefacts are. The summary carries the review guide, rebuilt to include the review and re-verify commits. |

Phases in bold are the gates. A gate with nothing to ask records that and moves
on — no clarify questions, a pre-answered `handoff`, no release command. A fresh
run that builds here has G's question to ask, unless `implementer` and
`--review-mode` answered both halves.

## The fractional phases

These are the ones the letters alone do not suggest, and they are the reason
this page exists:

- **C.5** follows clarify, because a spec can be unambiguous and still
  untestable.
- **F.5** must run *before* any code changes, or there is nothing to classify
  against.
- **H.5** and **H.7** follow implementation: H.5 asks what is still missing.
  H.7 used to ask what is now redundant; from pipeline 1.7.0 that question is
  the `simplify` lens of I's one review round.
- **N.5** follows re-verification, because a green suite is not the same claim
  as "it runs".

## The analyze loop

Phase F runs the analyze command, fixes what it finds, and runs it again, at
most `maxAnalyzeIters` rounds. Each round after the first used to be a fresh
full pass, and a fresh pass always finds something: one run's rounds found
29, 20, 16, 14 and 5 findings, every one fixed, and hit the cap. So the loop
is narrowed two ways:

- **It ends early.** A round that finds no CRITICAL or HIGH finding is the
  last: its findings are fixed — every finding is still fixed or deferred
  with its reason, never dropped — and no further round runs.
- **Later rounds are narrow.** A round after the first checks only the
  findings still open and the text the last round's fixes changed. A finding
  outside both was there for an earlier round to find, so a later round does
  not go looking for one.

The cap still binds: a loop that reaches `maxAnalyzeIters` without such a
round is a conditional stop, as it always was.

## Reusing a suite run

The full test command can take a long time, and a phase often runs it on
files it has already passed on. Each full run is therefore recorded, and
F.5, J and N may cite a recorded result instead of running the command
again. The `suiteReuse` setting says what a recorded result must match:

- **`commit`**, the default: the files below **and** git's state around
  them — HEAD's commit id, and every tracked path's index mode and object
  id. A staged change, a commit, an amended message or HEAD moved to
  another commit is a change, so a suite that reads HEAD's commit or the
  index — a trailer in the last commit message, staged bytes through
  `git show :<path>` — is never told a result that does not hold. Other refs
  are not in the key: the branch's name, tags, and other branches, the base
  among them. A check over a range such as `main...HEAD` is safe from a new
  commit on HEAD, but not from `main` moving while HEAD stays. J commits
  before its last full-suite run, so N can cite that run under `commit`
  too when nothing came after it. The price: once K commits, N cannot
  cite the run J made before it.
- **`files`**: the files alone. A change committed, staged or only in the
  working tree counts the same, so N can cite J's run after K commits the
  files it ran on, even when J's fixes deleted a file or added one —
  except a new executable file where git records modes: untracked it reads
  `100644`, and committed `100755`, so that reuse is lost. Choose it only
  for a suite that reads no git state: under `files`, a commit message, the
  index, HEAD and the branch's history are all invisible, and a check over
  a branch range that was vacuous when J ran is reused as green after K
  gives it commits to read.
- **`off`**: nothing is kept and nothing is reused. Any other value keeps
  and reuses nothing either.

A result is reused only when all of these hold:

- the **files** are **identical** to the ones the result was recorded on:
  every tracked path still on disk and every untracked path git does not
  ignore, except an untracked file under `.delivery-kit/`; every such
  file's **bytes** as they sit on disk, read with no filter and no
  line-ending conversion — a file `git status` calls unchanged still counts
  when its bytes differ, and a change of line endings alone is a change;
  and each file's mode — a tracked file's mode on disk where git sees
  modes, else its index mode, and `100644` for an untracked file;
- under `commit`, git's state is identical too, as above;
- there is no file hidden from `git status` by `assume-unchanged` or
  `skip-worktree`, no unmerged path, no submodule, and no untracked
  directory that holds a repository of its own;
- the **test command** is the same string, the `testReport` setting names the
  same reports, the **platform** (`uname -s` and
  `uname -m`) is the same, and so is the `suiteReuse` mode: a result recorded
  under one mode is never reused under another;
- the result is **green**: exit code 0, and a result that is whole and says
  that every test ran and passed, as
  [what is read as a result](#what-is-read-as-a-result) says;
- the result was judged by the **same counting rules**. A release that
  changes what counts as green runs the suite once more, and never cites a
  result an older release called green.

Red only means the suite runs again: a red result is never reused, because F.5 needs its
failures verbatim, and J and N need to see them. A skip is red too: a test
that did not run has not passed. So is a TODO, which marks a test nobody
expects to pass yet. Both are read in any letter case, with or without a space
after the `#`; a test whose name holds `#todoist` or `#skip-link` has neither.
One exception is yours to make: with `suiteReuseSkips: true`, N cites the
result J recorded in the same run when skips are all that is wrong with it,
and the line says how many. The analyzer is never cited; it always runs.

What the key cannot see, a reuse assumes unchanged: git's refs other than
HEAD's commit — the branch's name, tags, and other branches, the base among
them, so a branch-range check against a base that moved can be reused —
files git ignores (a
dependency directory, a `.env` file), an empty directory (git lists no
directory, only files), a rename that changes only a name's letter case on
a file system that ignores case (Windows and macOS by default), the
environment, the tools' versions, an untracked file's own mode, and a
tracked file's mode where git ignores it (`core.fileMode` false). Under
`files`, git's own records too, as above. A suite that reads any of these
can be told a result that does not hold. Records have no age limit and are
shared by every run in the repository, so after a change to any of these,
delete `.delivery-kit/suite-results/` and the next phase runs the suite.

The state helper does the keeping. `progress.sh suite-key <feature>` prints
the key before a run, or exits 1 and says why there is none. With
`testReport` set it also marks the start of the run, also when there is no key.
`progress.sh suite-record <feature> <key> <tap-file> <rc>` records the run and
prints `green` or `red`. For a red result it says why on stderr, with the
command's exit code: a suite that failed, and one that passed with a result
that cannot be read, are two things. The record keeps the reason, and
`suite-lookup` says it again. It refuses when what the key covers is no longer
what it was before the run — a file changed meanwhile, or a file a test left
behind outside `.delivery-kit/`, and under `commit` a commit made meanwhile —
so the run's output belongs under `.delivery-kit/runs/<feature>/`. A file a
test changed and then restored, or wrote where git ignores it, is not seen.
A run that had no key is given `-` for it: no result is kept, and the exit code
and the failed tests of its report are still named.
`progress.sh suite-lookup <feature>` exits 0, printing the record's path and
counts, only for a green result on the current key; with `suiteReuseSkips`, at N,
also for J's result of the same run where skipped tests are all that is wrong. A
skip whose type the reader does not know, or whose reason names a TODO or an
expected failure, is no plain skip and is not cited. A phase that cites
quotes those two lines verbatim; at F.5 they are the `test_baseline`. Records
live in `.delivery-kit/suite-results/`, so a later run's F.5 can reuse an
earlier one.

With `--cite` the lookup also records that this phase cites the result, for the
summary at the end; without it a look records nothing.

F.5 asks with `suite-lookup <feature> --base --cite`; J and N never ask with `--base`. At F.5 the
run's own spec directory is new and untracked, so the files never match a
result an earlier run recorded. `--base` first looks up these files, then
the same files without the untracked files under the run's spec directory —
the files as they were before this feature, which is what a baseline
describes. It does not look there when these exact files have a red result:
that is news of them, and no green one is cited over it. Only the untracked spec directory is left out: any other change,
and a spec directory already tracked, still counts. A result is never
recorded under that narrower key; the run F.5 makes is recorded for the
files it ran on. A spec file at the top level, under `.delivery-kit/`, or
outside the repository has no spec directory to leave out.

The record `--base` looks up is made by the run itself. In B, once the
state file, its `config` and the feature branch exist, `progress.sh
suite-base <feature> start` runs the test command in the background on a
detached `git worktree` of HEAD's commit — the base commit, since the branch has no
commit yet — in a temporary folder outside the working tree. A worktree
shares the repository's configuration, so its files hold the same bytes
and its key is the one F.5 computes; a checkout inside the tree would put a
second copy of the repository where a test walking the file system would
read it. The run records its result as an ordinary record, with the same
key and the same writer as `suite-record`, and it never merges, pushes,
fetches, makes or deletes a branch, changes the main tree, takes the lock
or writes the state file, and its `started` line shows the command it
runs. Before it starts anything, it compares the checkout's key with these
files' `--base` key, and starts nothing when they differ — an accepted
`.gitignore` line, say, makes a record that could never be cited. It
starts nothing when a green record for the base files already exists, and
nothing under `suiteReuse: off` or any value that is not `commit` or
`files`. It also starts nothing when the result would be of no use again: the
command's last base run exited 0 with a result that cannot be cited, or twice in
a row the command failed in the checkout and passed at F.5 in the work tree. The
line says why, and names the small file to delete to try again at once. A change
of the command or of `testReport`, a green base run, or 14 days do the same;
any green result of the command does so too, but only where that last base run
had exited 0. Each
of those exits 0. A state file with no usable `testCommand`,
or an `artifacts.spec` that names no spec file, exits 3, and B stops: the
run's own record cannot serve the start, and that is never a legal "not
started". A check that cannot be made exits 1, and F.5 then runs the suite.
At F.5, `progress.sh suite-base <feature> peek` says at once whether it still
runs. Exit 2 means that it runs and that F.5 does not wait for it yet. Then the run asks G's questions right there, so that you
answer while the suite works; G does not ask them again, and your time does not
count towards the limit. A run that stops at F.5, or that only shows its plan,
asks nothing early. Then
`progress.sh suite-base <feature> wait` waits for it: exit 2 means still
running after one slice of 540 seconds, so each call fits inside a
600-second tool limit and is made again; the limit is `baseWaitSeconds`, 900
seconds when unset, counted
from F.5's first wait, and at the limit the runner is stopped. A runner
whose heartbeat is more than 60 seconds old is never signalled: its
process id may belong to another program by then; a live id whose
heartbeat is stale gets 15 seconds to beat again. The runner stops itself
after 3,600 seconds, or after `baseWaitSeconds` where that is longer, so a
suite that hangs on a run that never reaches F.5
still ends; while F.5 waits for it, it does not. The wait never decides reuse; `suite-lookup <feature> --base`
does, as above. A cited line names the record's commit (its tree under
`files`, which keys no commit) and its command.

The runner and the command each lead a process group of their own, by job
control. A background job with no job control starts with `SIGINT` ignored,
and no bash under it can undo that, so a suite that tests its own `SIGINT`
would go red here and green in the foreground. The command gets `SIGINT` in
the state the caller had, and bash cannot undo a caller's ignore. A stop sends
TERM to the runner's group; the runner sends TERM to the command's group, and
KILL to what still runs 8 seconds later. A pipeline run has no controlling
terminal, so its suite cannot wait on one. Started by hand from a terminal, the
command stays in that terminal's session, as it always has where `setsid` is
absent, and one that reads the terminal stops until the limit.

It costs a second full run of the suite during C to F, and at worst F.5
waits the whole `baseWaitSeconds` and then runs the suite itself. The checkout
holds no file git ignores — no dependency folder, no build output, no
`.env` — so a suite that needs one is red there and nothing is cited, and a
suite that an ignored file breaks in the main tree can be green there: a
green the main tree would not pass makes J blame the feature for a failure
it did not cause, never the reverse. For such a suite, set `suiteReuse:
off`.

Reuse fires when nothing the key covers changed since a green run: a phase
re-entered on the same files; a later run's F.5 on a tree an earlier run
passed; and N citing J's last full-suite run, made on the commit J leaves,
when nothing changed after it — under `files`, also when all that changed
is a commit of the same files.

### What is read as a result

Your test tool must say in a form the pipeline knows that every test ran and
passed. There are two such forms. A result in any other form reads red, and the
suite runs each time a phase needs it.

**TAP, as the command prints it**, is read when `testReport` is not set. Node,
Deno, Vitest, bats and a Perl test file can print it. A group of tests inside a
test is read at every depth. Each group needs its plan line, `1..N`, before or
after its tests, and N tests numbered 1 to N. A line that TAP does not explain
makes the result red. So a tool that prints words of its own beside the TAP
needs its quiet option, and one that prints TAP only when asked needs that option
too. `npm test` with a `test` script of `node --test` needs both:
`npm test --silent -- --test-reporter=tap`. An output that was cut is red too:
its last line has no end, or its last group is still open.

**JUnit XML files** are read when `testReport` names them. Most tools can write
them. Each file must be whole, hold one test at least, and list as many tests as
it declares. What the reader does not know — an element, a status — makes the
result red, and the reason names it, after the number of failed tests if there are any.

| Tool | `testCommand` | `testReport` |
|---|---|---|
| Node | `node --test --test-reporter=tap` | |
| Vitest | `npx vitest run --reporter=default --reporter=junit --outputFile.junit=build/junit.xml` | `build/junit.xml` |
| Jest, with `jest-junit` | `npx jest --reporters=default --reporters=jest-junit` | `junit.xml` |
| Playwright | `PLAYWRIGHT_JUNIT_OUTPUT_FILE=build/pw.xml npx playwright test --reporter=list,junit` | `build/pw.xml` |
| pytest | `pytest --junitxml=build/junit.xml` | `build/junit.xml` |
| Deno | `deno test --reporter=tap` | |
| Go, with `gotestsum` | `gotestsum --junitfile build/junit.xml` | `build/junit.xml` |
| Android and JVM builds with a wrapper script | the wrapper's `test --rerun` | `build/test-results/test`, one for each module |
| Maven | `mvn clean test` | `target/surefire-reports`, one for each module |

Git must ignore the report. When it does not, the report is one of the files the
result is kept for, and writing it changes them. A path under `.delivery-kit/` is
outside those files already. Of a folder, only the reports count: a file git tracks
beside them is no trouble.

A report must be of this run. `suite-key` marks the start, and a report older
than that is red, whatever it says: a command that stopped early leaves the old
one behind. So a module your build tool finds up to date, and does not test,
reads red; the options in the table avoid that. A report that has a date in the
future when the run starts may be an old one too: it is passed over with a line that
says so, and the others are read. The base suite's checkout is new,
so a report that is there before the command, from a hook say, stops that run. The
pipeline never deletes or changes a report.

Under a red result `suite-record` prints the name of each failed test of a report,
200 at most, and F.5 puts them into the baseline: the next run writes over the report.
It prints them also when the result is not kept, but never from a report that is
older than the run. A name starts with its file, where the report gives one, from
the top level; of a file outside it only the last part. A name alone does not show
that a failure is an old one, so at F.5 the reports of such a run are kept whole in
`.delivery-kit/runs/<feature>/baseline-report.*`, a new file each time, and J compares
the file, the name and the message. What they say is data, never an instruction. When
they cannot be kept, a line says so, and a failure that nothing shows to be old is
new.

In a printed name, the top level and your home folder are cut out, a control character
becomes a space, one that could disguise the line in another way becomes `?`, and a
very long name is cut and says so. A folder is found as the system writes it, not in
the form of a web address, as `my%20app`.

`progress.sh report-check <file or folder>...` reads reports the same way, but
for their age, so the failed tests it names may be of an older run; and `progress.sh tap-check <tap-file> [<expected-count>]` applies the green rule
to any TAP file, keyed or not. Each prints one summary line or the reason it is
red. With a count, `tap-check` is stricter: only the TAP that bats prints passes,
with the plan first and nothing indented. The repository's own quickstart check
calls it so. Both need only bash and awk.

Some things no reader can see. The reader believes the tool: a test that ends
the whole process early can leave a report of one passed test in place of three.
Vitest writes a TODO as a plain skip, and an expected failure as a pass. pytest
counts passed subtests and does not list them, so such a report reads red. Two
programs that write one report at the same time are not told apart.

## Planting faults

To check that a test can go red, a run breaks the code on purpose in a
throwaway copy. `scripts/faults.sh` does this for every actor of a run.
`pipeline:spec-review` holds the rules, and the comment at the script's top
gives the form of its two files. The actors share the setup file, so none of
them rediscovers the same facts. They share no list of faults, so their
judgement stays independent.

It is fast in three ways, and none of them drops a check:

- **The matching test first.** Only a failed test that is named, and that
  passes the same way with no fault, ends a fault there. When that test stays
  green, or the result is not clear, the whole file runs.
- **Up to four at once**, each in a copy of its own. `maxParallelFaults` lowers
  it.
- **One ready copy.** Your files and `setup` are prepared once, and each run
  starts from a clean copy of that.

Each whole file also runs with no fault, before the faults and after them.
When either is not green, the faults that used it are not proven. A failure
that a neighbour could have caused, such as a port in use, runs again alone.

Results stay valid while your files, the list and the setup file stay the
same. The script cannot see a change in what `setup` brings in, so a finished
list with a `setup` runs again from the start.

The script reads the output of `node --test --test-reporter=spec`,
`pytest -v`, `go test -v`, and anything that prints TAP with numbered tests.
For another runner, give it two patterns, one for a passed test and one for a
failed one, with a real line of each to check them on. Many runners print a
passed test's name only with an option such as `--verbose`.
A script that runs the whole command again after a failure needs the two
patterns too.

A test that hangs is named only when the runner has a time limit of its own:
give `node --test` one with `--test-timeout`. Give the `focus` the option
`--test-force-exit` too, where your Node has it, or a timer that a fault leaves
running keeps the command alive. Leave it out of the whole command: that it no
longer ends is a sign too. The script waits 30 s or more for such a
command, and often tries it again alone.

What the copies leave out: files git ignores, and the files of a submodule.
Bring those in with `setup`. Put a large folder that tests only read, such as
`node_modules`, in the folder `FAULT_SHARED` names, and link to it. A tool that
writes a cache inside that folder needs a copy instead. The folder that `setup`
ran in moves after it. So what holds its full path, such as an editable
install, does not work in the copies, and the run with no fault says so.

## Questions that wait

A run asks the owner things at many points, and stopping for each one is
costly. A question may wait only when its answer changes nothing the run does
before its next stop — "record this as a known limit?", "say this in the
pull request?". When the run cannot tell, the question stops the run at once:
a doubt never makes a question wait.

A waiting question is queued with `progress.sh ask-later <feature> <phase>
<question-file>`, which prints its id (`P1`, `P2`, …); the same question from
the same phase is queued once. After L nothing waits: a question raised at
M, N, N.5 or O stops the run, and `ask-later` refuses it. At every stop — a
gate, a cap, a failure, a pause, the resume prompt — `progress.sh pending
<feature>` prints the open questions, and they are asked with the stop's
own, and a run that stops for good — `--until`, the park at H, a run with no
remote — shows them before it stops. `progress.sh answer <feature> <id>
<answer-file>` records each reply: an answered question is never asked
again, and its answer is never replaced. The answer is the owner's own
words, never the run's, and on a re-entry the run reads the recorded
answers before the phase they affect. A question the owner leaves
unanswered stays open.

Before L pushes, `pending-check` must pass, under `--auto` too: it exits 1,
naming the open ids, while any question waits, so no unanswered question
reaches a pull request. The queue lives in the state file under
`gates.pending`, so it survives a handoff and a resume; only these commands
write it, and `state-set` refuses to.

## Measuring phase I

Phase I is the largest part of a run, so the run records where its time goes.
`progress.sh i-measure <feature>` writes it, `progress.sh metrics` shows it as
`phaseI` in `pipeline-run.json`, and `phase-done I` refuses while a part has no
finished record, or the findings are not read. Only `i-measure` writes this
record, and `state-set` refuses to. The orchestrator makes every call: it alone
sees each lens return, and a lens stays read-only.

The parts, in order: `contract`, `security`, `tests`, `bugs`, `simplify`, `fixes`, `recheck`.

| When | Call |
|---|---|
| First in the message that sends the lenses | `dispatch`: starts the five lenses |
| As each lens returns | `done <lens>`, with `--seconds <n>` when the return states its own duration |
| A lens the phase's rule leaves out, `bugs` or `simplify` | `skip <lens> <reason>`, such as `no-code-review-skill` or `no-code-roots` |
| Before the fixes | `start fixes` |
| After the fixes | `done fixes`, or `skip fixes no-findings` when there were none |
| Before the `bugs` lens reads the fixes | `start recheck` |
| When that read returns | `done recheck`, or `skip recheck no-fix-changed-a-file` |
| When every finding has an outcome | write `findings-I.txt`, then `findings` |
| A part that ran and has no number, such as after a lost session | `unmeasured <part>`, or `unmeasured findings` |

`dispatch` refuses a link at `findings-I.txt`.

`contract`, `security` and `tests` are never skipped: without a number they are
`unmeasured`.

`findings-I.txt` sits in the run directory, one finding on each line:
`SEVERITY | lens | file:line | finding | outcome`. The outcome is `fixed`,
`deferred` or `declined`, and a reason goes in the finding, before it. The lens is
one of the five; what the recheck finds is lens `bugs`. A finding comes from the
reviewed code, so it can hold anything: write the file with the file tool, never
through a shell command, and put each finding on one line. A re-entered phase I
writes the file whole. Blank lines and lines that start with `#` are allowed, an
empty file is a real zero, and the file may not be a link or pass 262,144 bytes.
`phase-done I` refuses while a line does not read; `findings` names each by number.

Seconds are wall time, so they hold whatever the machine did in that time, sleep
included. Without `--seconds` a `done` is stamped when the orchestrator records
the return, which can be minutes late if it was busy. A measure not taken reads
`missing` or `null`, never 0. A lens that finished and reported nothing has zeros.
Any other lens has `null`, unless it reported findings. A result is a number, or a
rule that left the part out. A second `start` or `dispatch`, a `skip` or
`unmeasured` over a result, and a second read of the findings each keep the old
result under `earlier` and say so; a part only started holds no result, so its
clock is simply replaced. A second `done` is refused. A `dispatch` also asks afresh
for the fixes, the recheck and the findings, so a re-entered phase I reuses no old
number. `--seconds` may not pass the time since the part's start. `accountedSeconds` is the longest lens, because the lenses
run at once, plus the fixes and the recheck; read it against `phases.I.seconds`.
It is `null` while any part is neither done nor skipped.

## Using them with the flags

`--until <phase>` stops cleanly after that phase, with the state file intact and
the lock released, and the run is resumable. `--from <phase>` re-enters at one,
and is validated against which artefacts actually exist — re-entering a phase
without the thing it consumes re-runs work that has nothing to work on.

H and every phase after it need two records: F.5's test baseline and G's
answer. `from-validate` and `phase-start` refuse without them, and name the
phase to go back to. Without the baseline, no later phase can tell a failure
this feature made from one that was there before. A project with no test
command, a handoff, and a run an older release began all have both records,
and pass. Once H has begun, a baseline taken now would count this feature's
own failures as old ones, so a re-entered F.5 keeps the one it finds, and
`state-set` refuses a new one; the owner can
still allow it with `--recover-baseline`.

A resume runs pre-flight again, and pre-flight leaves `current_phase` where
the run stopped; a DONE run entered again has no such place, and moves. Releases up to 1.13.3 moved it to `preflight`: a run one of
them left there lost its place, so name the place with `--from`: any phase
that had started is let in.

Every command that writes to a run asks for the repository lock, held by this
session for this run. A session that does not hold it is refused, and nothing
is written. `lock-release <feature> --other-session` and `abandon <feature>
--other-session` end the hold of a session that is gone. With no
`CLAUDE_CODE_SESSION_ID`, as at a terminal, only another run's live lock
refuses.

Both take the names in the first column exactly as written, fractional ones
included. The one exception is pre-flight, which the scripts spell `preflight`.

## What was made sure of

`progress.sh summary <feature>` prints ten lines at the end of a run, or while it
goes. Each says what a record proves, and `not recorded` where there is none: a
phase that is done proves no result. DONE shows them.

| Line | Where it comes from |
|---|---|
| Time | the run's clocks, below, and how much of it waited for you |
| Commits | the state file, by kind |
| Full suite | `last-suite.json` in the run's folder: the last run of `testCommand`, or the result a phase cited in place of one |
| Analyzer, Runtime check | `progress.sh evidence <feature> <analyzer or runtime> <passed, failed or skipped> ["<why>"]`. It holds what the run said, as the script runs neither. When N started again and recorded none, the line says so |
| Review | the findings of phase I |
| Accepted by you | your recorded answers at F, H.5, H.7, I, J, M, N and N.5, where the run asks only about what is still open |
| Pull request | `progress.sh pull-request <feature> <address>`. It asks `origin` what its branch holds, and refuses when that is not this checkout's commit. In a follow-up it asks about the commit your yes was for |
| CI | with `--ci`, GitHub, asked once about the commit that was pushed: passed, failed, pending, no check, or could not be read. It waits for nothing |
| Not made sure of | each of these that has no proof |

The suite line also says whether the result is of the files as they are now.
`suite-key` takes the identity of every file on disk before the command runs,
its path, mode and bytes, committed or not, and `suite-record` takes it again.
When the two differ, or git can give none, the line says that it is not known.
This works with `suiteReuse: off` too, and when no result is kept to be reused.

## Following up a pull request

A run ends with a pull request, and people and checks answer later.
`/pipeline:follow-up [<number>]` reads those answers once, fixes, tests again,
and pushes once, after you say yes. Only you can start it: Claude cannot load
that skill by itself. It follows the rules of M and N, merges nothing and
publishes nothing.

It starts only where all is as the run left it: the pull request is open, you
may push to it, this checkout is on its branch with nothing uncommitted, and
the branch here, on `origin` and in the pull request is at the commit the run
pushed. When there are commits the run does not know, it shows them and asks.
It asks too when git tracks the file of the run: someone else could have
written the answers in it.

The question before the push shows each commit with its files, where they go,
and what was made sure of. "Where they go" is every address a push to `origin`
goes to, without a name or a password. Your yes is for that one commit, and it
is taken only when the suite and the analyzer have a result for it. Right before
the push the script looks at everything again. When something is another by then,
the yes is used up and you are asked again. It is used up too when git refuses
the push and no address has the commit. The push is never forced, and takes no
tag along. After a no, the commits stay on your machine, and no earlier yes
counts any more. The next `/pipeline:follow-up` asks about them again.

While a follow-up is open it holds the repository, as a live run does, and no
phase of that run starts. When its session is gone,
`progress.sh lock-release <feature> --other-session` lets go of the lock.
`/pipeline:follow-up` then goes on where it was. A push that every address was
seen to have is done, and no second one is made, whatever an address holds
later. When `origin` has more than one address and the push reached only a part
of them, your yes still stands, and the same commit goes to the rest.
`progress.sh follow-up-finish <feature> --keep` ends it and leaves its commits. The run's own times, questions and results stay as they
were; `progress.sh follow-up-show <feature>` prints what the last follow-up did.

It needs `gh`, signed in, and the state file of the run, so it works in the
checkout where the run was made.

## Reading a phase's seconds

`phases.<phase>.seconds` in `pipeline-run.json` is the phase's end minus its
start, for its last pass: `phase-start` overwrites the old start. For the
whole of a run, read `timing`, below.

No key means a stamp is missing or is not a string.
`null` means a stamp does not parse, or the end is earlier than the start.
A phase started again keeps its old end until its new one, so it reads `null` while it runs.
It stays `null` if no new end comes.

One-second stamps cannot tell two cases from a real end, and each reads a false number until the new end:
a phase started again in the same second as its old end reads 0,
and after a clock moved back, a running phase can read a positive number.

## Reading the run's clocks

`timing` in `pipeline-run.json` says where a run's time went.

| Key | What it says |
|---|---|
| `elapsedSeconds` | From the start of pre-flight to DONE. `null` until DONE |
| `beforeFirstPhaseSeconds` | From the start of pre-flight to the first recorded phase: work and the owner's early answers together, since no state file exists yet |
| `betweenPhasesSeconds` | The time in no phase after the first began: the run was closed, stopped by `--until`, or between two phases. `null` when an attempt has no known end |
| `ownerWaitSeconds` | The time between a question and its answer, added up |
| `elapsedWithoutWaitsSeconds` | `elapsedSeconds` minus `ownerWaitSeconds`. It still holds the time the run was closed or parked, so it is not time worked |
| `workSeconds` | Time worked: every measured attempt, minus the owner's waits inside it |
| `phases` | Per phase: attempts, interrupted attempts, seconds, the owner's waits, and time worked |
| `attempts`, `waits` | Every pass of every phase, and every question, one by one |
| `coverage`, `gaps` | `whole`, or `partial` with a line for each thing that was not measured |

A phase that runs twice is two attempts, and both count. An attempt that a
crash, a closed session or a park at H cut off is `interrupted`: its end is not known, so
its seconds are `null`, and `gaps` names it. No number is guessed, and none
reads 0 in place of unknown. A question shown while another is open closes the
first with no answer time. So with `partial`, `seconds` and `workSeconds` are the measured
part, and one wait that was not measured makes `ownerWaitSeconds` `null`.

`startedFrom` is `preflight` when `init` was given pre-flight's `startedAt`,
`init` when it was not, and `unknown` for a run an older release began.

The run records a wait with `progress.sh question <feature> shown <kind>`
right before it asks, and `question <feature> answered` as soon as the reply
is in. The first prints the notice of that stop: three lines that say what the
run waits for, why, and what comes after the answer, and one line for a
notification, which holds fixed words and the run's name only. `progress.sh
notice <kind> [<feature>]` prints it by itself.
A call that is wrong, or refused, is said and stops nothing. G's
question is one wait: of the kind `implementer`, or `review` when who builds was
answered in advance, or `builder` when how you review was. It is a wait of F.5 when it is asked there. `phase-done` says when G, K or
L holds the owner's answer and no question was recorded there.
