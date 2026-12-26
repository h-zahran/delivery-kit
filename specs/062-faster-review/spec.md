# Feature Specification: Faster review

**Feature Branch**: `pipeline-1-15-0-faster-review`

**Created**: 2026-12-26

**Status**: Built

**Input**: The second of five releases from the pipeline review of 2026-12-25: make phase I faster, and drop no check. Its slowest part is the tests review, because each planted fault runs a whole test file. The other three releases are out of scope.

## Requirements

**Planting a fault**

- **FR-001**: One script, `pipeline/scripts/faults.sh`, MUST plant every fault of a run, for a project with any test runner that prints one line for each test.
- **FR-002**: A fault's focus, the command for its matching test, MUST run first. It ends the fault only as CAUGHT, and only when its test passes in the same focus with no fault. In every other case the whole command MUST run.
- **FR-003**: CAUGHT MUST need a non-zero exit and a failed test that is named, that passed with no fault, and that did not pass as often with the fault. A name that Node prints for a file is no test unless the list names it. Only what was printed before the script stopped a command counts. A command that has named such a test and does not end MUST go on for four times the whole file with no fault, and 30 s at least, before it is stopped. It is then CAUGHT, and the reason says that it did not end. One that has named none goes on to its full limit, and so does one whose runner can try a test again after it printed that it failed.
- **FR-004**: SURVIVED MUST need exit 0, no failed test, and every test that passed with no fault passing again, as many times as its name was there.
- **FR-005**: Anything else MUST be INCONCLUSIVE, with its reason: a hang that names no test, a failure that names none, a test that did not run.
- **FR-006**: A fault that changes no byte, or whose old text is not in the file exactly once, MUST be NOT-LANDED.
- **FR-007**: Each whole command MUST run with no fault before the faults, and after the last of them, those run again alone included. A verdict stands only when both are green. When the last one gets no time, the results MUST stay open, and the first run with no fault of the next call decides them. A fault that could not be written into its copy MUST NOT read as a verdict.
- **FR-008**: At most four faults MUST run at once, never more than half the CPUs, and never more than `maxParallelFaults`. Any other value of that setting MUST stop the script. Two calls for one run MUST NOT run at once.
- **FR-009**: Each run of a command MUST have a fresh copy of its own. The project's files and its git MUST NOT change, and no copy may hold a link that leads back into the project, or into another copy by its full path. A link MUST stay a link in every copy, also in Git Bash, which makes a copy of the file unless it is told not to; one that did not stay a link MUST stop the call. The folder that `setup` ran in MUST move before a copy is made of it, so that what holds its full path fails with no fault.
- **FR-010**: A failure that a neighbour can cause, and a test stopped at a time limit, MUST be tried again alone. Two runs that disagree MUST read INCONCLUSIVE, and stay so.
- **FR-011**: A call MUST end inside the 600 s a foreground command has, keep what it finished, and go on from there when it is run again. A change of the files, byte for byte, of the list or of the setup file MUST start again. A finished list with a setup MUST start again too. No fault may keep the others from their turn: one that does not finish in a call of its own reads TOO-LONG.
- **FR-018**: A stop MUST end what the script started, its clocks included, and leave no lock. A lock whose process is gone MUST be taken over, and what is no plain file MUST be refused, never waited for.
- **FR-019**: The report MUST name each file in which a fault survived and none was caught.
- **FR-012**: No number of faults is too many. The script MUST NOT drop, cap or sample the list.
- **FR-013**: No text of a fault, a test or a file name may reach a shell as code, or the terminal as a control or a hidden character.

**The review**

- **FR-014**: The tests reviewer MUST write its own faults before it reads the setup file or another list.
- **FR-015**: A verdict that is not proven MUST be repaired and run again, or reported as a finding. None is left out.
- **FR-016**: Two findings MAY share one fix only when one change removes their common cause and each can still be checked by itself. Every finding MUST keep its own line, severity and outcome. Groups that touch the same file MUST be fixed one after another.
- **FR-017**: No lens, no recheck and no later phase changes.

## Limits, stated

- CAUGHT is a candidate. A fault whose text breaks a file so that a named test fails for that reason reads CAUGHT; the reader must look at the lines under it.
- `maxParallelFaults` does not know what the tests share. A project whose tests use one database or one fixed port must set it to 1. The known errors of that kind lead to a run alone; an unknown one can read CAUGHT.
- A person must not change what `setup` brings in between two calls of one list. It cannot be in the key: an install writes times and paths, so the key would differ on each call.
- A test that loads the code from an installed package, or from the project by its full path, never sees a fault. The report names each file in which a fault survived and none was caught; the reader must look.
- A call that is ended by `kill -9` ends its tests within some seconds, and leaves its temporary folder.
- The shared folder is made read-only, but Git Bash has no such rule for a folder: a test can still make a new file there, and its neighbours see it.
- A program that a test starts in a process group of its own is found only by the path of the copy in its arguments, and only where `pgrep` is there. One that has no such path, or that leaves the group of the one that has it, can stay.
- The copies hold what git lists. Ignored files and the files of a submodule come in only by `setup`. A list without a `setup` is not started again when an ignored file changes, and no test can depend on one: the copies do not have it.
- On a machine without `realpath`, a link that goes round by a third place is not followed, so a link back into the project by that way is not seen.
- A fault that deletes or renames a file cannot be written in the list. It needs a harness of the actor's own.
- The grouping and the reading of CAUGHT are text the orchestrator follows. No script checks them.
