# Feature Specification: Any project's test result

**Feature Branch**: `pipeline-r3-test-results`

**Created**: 2026-12-26

**Status**: Draft

**Input**: The third of five releases from the pipeline review of 2026-12-25: projects of other people. Today the pipeline understands one test result, TAP as bats prints it. A green result of any other tool reads red, so the full suite can run four times in one run: B, F.5, J and N. Two releases are left out of scope.

## Requirements

**Reading TAP**

- **FR-001**: Without `testReport`, a result is the TAP the command prints, as before. These shapes MUST be read besides those of bats: a first line `TAP version 13` or `14`; a plan after the tests; a diagnostic block `---` to `...` under a test line; subtests indented by four spaces, before their parent line, or after it between `{` and `}`; and `\#` in a name, which starts no directive.
- **FR-002**: Every group of tests, nested ones included, MUST have one plan of at least one test, first or last in it, and one test line for each number of the plan. A failed test, a skip and a TODO count at any depth. A line that none of these rules explains makes the result red. So does an output that was cut: a last line with no end, a group or a block of details that is not closed. What is marked both a skip and a TODO is a TODO. A skipped group with skipped tests in it is not one skip more.
- **FR-003**: `tap-check` with a count MUST answer as before, byte for byte. Without a count it MUST use the rule `suite-record` uses.

**Reading a report file**

- **FR-004**: `testReport` names what the test command writes: one path, or a list. A path that ends in `.xml` is a file. Any other is a folder, and its report is each `.xml` file right inside it, a hidden one too. Every named file MUST be there after the run, and every named folder MUST hold one `.xml` file at least: a module that wrote nothing is not passed over. A path MUST be relative to the top level and stay inside it, also through a link. A report that git does not ignore changes the files the result is kept for, so it could never be kept: then there MUST be no key, and the reason says what to do. Of a folder only its reports are asked, so a tracked file beside them is no trouble; while it holds none, nothing is refused yet. A path under `.delivery-kit/` is outside those files already.
- **FR-005**: A report MUST be whole: JUnit XML with one root, `testsuites` or `testsuite`, each element closed, at least one test in each file, and no text after the end. A `DOCTYPE` is refused. A declared number of tests MUST be the number of tests listed in that suite, at every depth or directly in it: Node counts an inner group as one. An inner suite with no test in it never counts as one. A declared count that is no plain number makes the report red.
- **FR-006**: A test is red when it holds `failure`, `error`, `flakyFailure`, `flakyError`, `rerunFailure` or `rerunError`, when its status or an attribute of those names says so, or when its suite declares a failure or an error, or has such a status. It is skipped when it holds `skipped`, or when its status or a `skipped`, `disabled`, `ignored` or `notrun` attribute says so. A skip is plain only when its type is absent, empty or one of a short list, and when its reason, read whole, names no TODO, no expected or known failure and nothing that is not implemented; the same words count in the reason of a TAP skip. Every other skip MUST NOT be cited, and the message does not call it a TODO when nothing shows that it is one. What a test is, is said when it is closed: a failure before a TODO, a TODO before a skip, a skip before a pass. A status or a result that is there and empty is not known. A suite that declares more skips than it lists hides an outcome, so its report is red for that, and not only for skips. An outcome the reader does not know MUST make the result red, and the reason names it.
- **FR-007**: A report MUST be of this run. `suite-key` leaves a mark, and each report file MUST be newer than it; an older one makes the result red. A report that is newer than the mark before the command runs has a date in the future: then there is no key, also when another named report is not there yet, and such a report is passed over at the end of that run, while the others are read. The mark holds the key, the reports from the future, and the command and the reports the state file names: when those are not the same at the end, no report is read. A mark that is not whole is none. One mark serves one `suite-record`, also one that records nothing or refuses for any reason: the files may be put back, and the report would then be of others. `suite-key` marks the start also when there is no key. The checkout of the base suite needs no mark: when a report is in it before the command, from a hook say, the command is not run.
- **FR-008**: The pipeline MUST NOT delete, move or change a report.

**What is kept and cited**

- **FR-009**: The setting, in one form, MUST be part of the key and of the record. The number of the rules becomes 3, so no record of an older rule is cited.
- **FR-010**: When a result is not green, `suite-record` MUST say why in one line, and say the exit code of the command: a suite that passed and a result that cannot be read are two things. The record keeps the reason and `suite-lookup` repeats it. Under it come the names of the failed tests, 200 at most, of every report that can be read, also when another is missing or old, and when the result cannot be kept: the next run writes over the report, and F.5 needs them in the baseline. For a run with no key `suite-record` takes `-`, keeps nothing and still names them. No name comes from a report that is older than the run. A name starts with its file where the report gives one, from the top level, and never with a full path of the machine: the top level and the home folder are cut out of the whole line, and a class or a name that is a full path is cut to its last part. They are found also where the report writes a letter as a number. Another path inside a longer text is not looked for, and neither is one of these two in the form of a web address, with `%20` for a space. When some tests failed and the report has another fault too, both MUST be said. A name MUST NOT disguise the line it stands on, in any language, and a name that is cut MUST say so. `report-check` does not ask the age of a report, so what it names is no baseline. When the result is not kept, the exit code and what the report says MUST still be said.
- **FR-010a**: At F.5, the reports of a run that is not green MUST be kept whole in one new file in the folder of the run, and `suite-record` prints its name, which F.5 records. A file that an older baseline may name is never written again. No line of a report can read as the line that names the next report. When they cannot be kept, that MUST be said, and no part of them stays. J compares the file, the name and the message with them; a failure they do not show is new.
- **FR-011**: With `suiteReuseSkips: true`, N, and no other phase, MAY cite a result of J in the same run, known by its name and by when it began, whose only fault is skipped tests, with one passed test at least. The cited line MUST give the number skipped. A TODO, an expected failure and a skip that is not plain are never cited, and neither is a record that does not agree with itself. The default is `false`, and a result refused only for skips MUST name the setting.
- **FR-012**: `suite-lookup --base` MUST NOT cite the files without the spec folder when these exact files have a known result that is not green.

**The base suite**

- **FR-013**: `suite-base start` MUST NOT start when its result will be of no use. That is known when the last base run of the same command, report and system exited 0 and could not be cited; or when, twice in a row, the command failed in the checkout and exited 0 in the work tree at F.5 of the same run; a failure at F.5 too begins that count again. The line says why, and how to try again: change the command or the report, wait 14 days, or delete the file it names. A green base run clears it; so does any green result of the command where the last base run had exited 0. A stop, a changed file or a report that was there before is never held against it.
- **FR-014**: `baseWaitSeconds`, 1 to 86,400, 900 when unset, MUST be the time F.5 waits, and the line at the limit names it. The runner MUST NOT end before the later of 3,600 s and that limit, and never while F.5 may still wait for it.

**Question G**

- **FR-015**: At F.5, while the base suite runs, the run MUST ask what G would ask, and record the answers as G does. The time the owner takes MUST NOT count towards the wait limit. G does not ask again. With no base suite running, with `--until F.5` or with `--dry-run`, the order stays as it was.
- **FR-016**: The metrics MUST count such a question as a wait of the owner at F.5, and MUST NOT call G's answer one without a question. At F.5 only the kinds `implementer` and `review` speak for G.

## What changes for a person who sets nothing

- The first run after the update may run the suite once more, because the number of the rules changed.
- A project whose tool prints TAP in another shape than bats gets its result cited.
- A project whose result cannot be read is told so, and its base suite is not started again for nothing.
- G's questions can come some minutes sooner.
- A red result on the exact files is no longer passed over for a green one of the base commit.

## Limits, stated

- The reader believes the tool. A test that ends the process early can make Node report one passed test in place of three, with exit 0. No reader can see that in the file.
- A report gives only what the tool writes. Vitest writes a TODO as a plain skip and an expected failure as a pass.
- pytest counts passed subtests in `tests` and does not list them, so such a report reads red, and the suite runs again.
- Two programs that write the same report at the same time are not told apart.
- A module that Gradle finds up to date does not run, and leaves its old report. The result is then red. Maven leaves the report of a deleted test until `clean`.
- A clock that counts whole seconds can make a new report look old. Then the suite runs again. It never makes an old one look new.
- `npm test` prints lines of its own before the TAP, and Node prints TAP only when asked. For a script of `node --test`, use `npm test --silent -- --test-reporter=tap`, or a report file.
- Windows takes a capital and a small letter in a folder name for one. Seven phonetic letters, as `ɐ`, have a capital of another length in UTF-8, and a folder that holds one is found only in the case the system writes.
- git puts no ignored file into the checkout of the base commit, as before. A hook of the project may.
