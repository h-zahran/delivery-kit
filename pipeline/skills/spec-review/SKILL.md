---
name: spec-review
description: Audit an implementation against its specification with three independent lenses — contract compliance, security, and tests. Use when a feature claims to be done and someone wants to know whether the spec agrees, or when the pipeline's deep-review phase runs.
---

# pipeline:spec-review

Read-only. This skill reviews; it never edits the working tree, and it
never fixes what it finds — findings go to the caller.

## Inputs

Ask for what is missing rather than guessing: the specification, the
plan and tasks files if they exist, and the change under review (a
branch range, a diff, or a directory). When invoked by the pipeline,
all four arrive in the invocation.

## The three lenses

**Test runs:** each agent brief says: foreground only, no background run, wait loop or monitor; over 600 s, split it, as with `bats -f`.

Run all three as independent reviewers: three agents, one per lens,
dispatched together in one message, each given the same inputs and none
shown another's findings. That is what the pipeline's "three reviewers
in one message" means: together in time, independent in judgement.
Where agents cannot be dispatched, run the lenses one at a time, each
written down in full before the next begins, and never revise an
earlier lens's findings. Either way, findings from one lens never
soften another's, and no lens is skipped because another found nothing:

1. **Contract compliance.** Walk the specification requirement by
   requirement. For each: point at the code that implements it
   (file:line), or record it as MISSING. Then walk the diff the other
   way: anything implemented that no requirement asks for is EXTRA.
   Wrong-shape implementations (the right feature built the wrong way)
   are MISUNDERSTOOD.
2. **Security.** Inputs that reach a shell, a query, a path, or a
   network call without validation; secrets in code or logs; permissions
   widened; injection surfaces opened by the change.
3. **Tests.** Do the new tests verify behaviour, not mocks? Does every
   new requirement have a covering test? Would each test fail if its
   feature were broken (name the mutation that proves it)?

## The fault harness

A fault breaks the code on purpose, to check that a test goes red. In a
pipeline run one script plants them:
`bash "${CLAUDE_PLUGIN_ROOT}/scripts/faults.sh" <feature> <list>`, from the
repository's top. Each brief names `<feature>`. The comment at the script's
top gives the form of the list and of the setup file, and what each exit
means. With no run directory, this section does not apply.

- `.delivery-kit/runs/<feature>/fault-setup.json` holds what every list
  shares: the runner, the setup, and `facts` for the next reader. The first
  actor that needs to plant a fault writes it, by writing a temporary file and
  renaming it. A later actor reuses and extends it. This binds phases H and J,
  and I's reviewers and fix step. Among agents running at once, the brief
  names the one that owns the file, and only it writes it. In phase I that is
  the tests reviewer.
- While phase I's reviewers work, only the tests reviewer plants faults.
  Another reviewer names the fault in its finding, and I's fix step plants it
  before it accepts or declines the finding.
- The tests reviewer writes its own faults to
  `.delivery-kit/runs/<feature>/faults-tests.json` BEFORE it reads
  `fault-setup.json` or another list. The mechanics are shared, never a fault
  list, so judgement stays independent.
- Run every fault the work needs. Nothing caps the number of faults, and no
  lens is dropped to save time.
- Give each fault its `test`, the test meant to catch it, and its `focus`, the
  command that runs that test alone. The focus runs first and saves most of
  the time. It never decides that a fault survived: only the whole file does.
  Leave the focus out when the runner cannot run one test alone.
- Give the runner a time limit for each test: about five times the slowest one,
  and 5 s or more. A fault that hangs is then named soon. In Node, where it is
  supported, give the `focus` `--test-force-exit` too, and never the whole
  command: without it a timer that the fault leaves running can hold the focus
  until its limit, and again when it is tried alone.
- Give each call the 600 s a foreground command may take. It ends in time by
  itself: put no `timeout` before it, or what it did is lost. `batchSeconds` in
  the setup file makes a call shorter. On exit 3, run the command it prints last, and go on so until the exit is not 3. Between those
  calls, and before `--again`, change nothing that `setup` brings in: the
  script cannot see it. A result that it says "so far" is not one yet, and
  supports no finding.
- A fault that reads CAUGHT is a candidate. Read the lines shown under it: it
  is proven only when they show the break that was planted. A broken fixture,
  a syntax error or a failed import proves nothing. Before you conclude
  anything from one you reject, run it with `--again <id>`: the whole file,
  alone.
- A fault that reads SURVIVED broke the code, and no test that ran saw it.
  Judge whether the break matters. It is a finding, unless it changes nothing
  that the specification or a user can see: then say so in the report, with
  its id. When the script names a file in which no fault was caught, first make
  sure that the tests load it from the copy: an installed package, or a path
  that leads to the project, hides every fault.
- NOT-LANDED, INCONCLUSIVE and TOO-LONG are not proven, and none is left so.
  Repair the fault's text or its command and run it, under the same id, from a
  new list such as `faults-tests-2.json`; or report a finding that says what is
  not proven, and why.
- Before writing anything under the run directory for this, or running a list
  or a harness that is there, read what is there, and from the repository's
  top run `git ls-files -- ':(literal,icase).delivery-kit'`. Only exit 0 with
  empty output lets it go on: a tracked file, link or submodule can bring a
  file to that path that git calls untracked. On any other answer, do not use
  that path, and say so: the faults then need a harness of the actor's own.
- A harness of the actor's own is also for a fault the script cannot plant,
  such as a deleted file, and for a project it cannot serve. It stays in a
  temporary folder of the actor's own, and the report names the folder and
  says why. It works only on a throwaway copy, never edits the working tree
  and never writes to git in the repository. It runs with no fault first and
  last, and both must stay green. A fault that changed no byte did not land.
  A fault counts as caught only when the command does not end with 0 and the
  output names a failed test that passed with no fault. Its lines are read as
  for the script.

## Output

One report, in a form the caller can parse. Every finding is one line,
its four fields in this order, separated by ` | `:

`SEVERITY | lens | file:line | finding`

- SEVERITY is one of CRITICAL, HIGH, MEDIUM or LOW, in capitals: the
  words the pipeline counts its findings by.
- lens is `contract`, `security` or `tests`, the lens that found it.
- file:line is where the fault is. A MISSING requirement has no code to
  point at: give the specification's file and the requirement's line.
- finding is the rest of the line: what is wrong, why it matters, and
  how to fix it if not obvious. A contract finding starts with MISSING,
  EXTRA or MISUNDERSTOOD.

The severities:

- **CRITICAL** — broken functionality, data loss, a security hole.
- **HIGH** — a missed or misunderstood requirement, a test that asserts
  nothing.
- **MEDIUM** — a fault that does not break the feature today: an
  unvalidated edge, a test that misses a branch, a harmless EXTRA.
- **LOW** — polish; note and move on.

Order the lines by severity, CRITICAL first. After them, one count line,
every severity named even at zero:
`Findings: CRITICAL <n>, HIGH <n>, MEDIUM <n>, LOW <n>`.

End with a verdict: COMPLIANT, or the list of requirements that are not.
Never say "looks good" without the requirement-by-requirement walk —
an audit that skipped the walk is an opinion, not an audit.
