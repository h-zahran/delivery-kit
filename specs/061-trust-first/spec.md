# Feature Specification: Trust first

**Feature Branch**: `pipeline-1-14-0-trust-first`

**Created**: 2026-12-25

**Status**: Built

**Input**: The first of five releases from the pipeline review of 2026-12-25: fix every place where a run can report something that is not so, and measure time so that later speed work rests on real numbers. The other four releases are out of scope.

## Requirements

- **FR-001**: A TAP result that holds a TODO or a skip, in any letter case, with or without a space after `#`, MUST NOT be green.
- **FR-002**: A stored suite result judged by other counting rules MUST NOT be cited.
- **FR-003**: H and each later phase MUST be refused, at `from-validate` and at `phase-start`, without a test baseline or an answer at G. Where G holds `claude`, is not finished, and holds no review answer, H MUST be refused too. DONE needs nothing. A project with no test command, a handoff, and a state file from an older release that holds both records MUST pass.
- **FR-004**: Once H has begun, a different test baseline MUST be refused unless `--recover-baseline` is given. A blank one MUST be refused always.
- **FR-005**: Pre-flight on a resume MUST leave `current_phase` as it was, unless it is DONE.
- **FR-006**: In a session, a command that writes to a run MUST be refused, with no byte written, unless that session holds the lock for that run. A command added later is guarded unless it is listed as free. Three are softer: `question` is refused with exit 0; `suite-base`, `guide` and `commit-list` also run on a free lock; `phase-done DONE` runs on a finished run with no lock, or past another run's.
- **FR-007**: `abandon` and `lock-release` MUST NOT act on a run another session holds, unless `--other-session` is given.
- **FR-008**: With no `CLAUDE_CODE_SESSION_ID`, only another run's live lock refuses.
- **FR-009**: `board` MUST say whether the lock is this session's: true, false, or null when it cannot be told.
- **FR-010**: N MUST push only a commit that every check the project has (analyzer, suite, or a cited green result) covers after its last change.
- **FR-011**: Every attempt of a phase and every question to the owner MUST be kept, with a start and an end.
- **FR-012**: A time that was not measured MUST read null and be named. It MUST NOT read 0, and MUST NOT be guessed.
- **FR-013**: A clock MUST NOT stop a run: `question` exits 0 whatever happens.
- **FR-014**: `timestamps` and `phases.<phase>.seconds` MUST stay as 1.13.3 writes them.

## Limits, stated

- The time before B is one number: no state file exists yet, so the owner's early answers cannot be told apart from work.
- The orchestrator records a question by a rule in the skill, not by a hook. A question it forgets reads as work; at G, K and L, `phase-done` and `gaps` say so. At C and O nothing says so.
- A phase that asks in two attempts and records only the first question is not noticed: the later answer looks like one that stands from before.
- A command that passed the lock check and then waited for another writer does not look at the lock again. `abandon` and `lock-release`, which end a run or a hold, do; a session that takes a free lock in the instant between that second look and the write still finds its run abandoned.
- N's rule is text the orchestrator follows. No script checks it.
- A tracked, finished run that is entered again reads as finished until pre-flight starts, so another session can take its lock while the owner confirms the tracked file. 1.13.3 allowed the same. The first session is then refused, and nothing is lost.
- The lock names a session, not a process. A session that is gone is told apart only by the owner.
