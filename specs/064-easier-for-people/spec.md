# Feature Specification: Easier for people

**Feature Branch**: `pipeline-r4-easier`

**Created**: 2026-12-27

**Status**: Draft

**Input**: The fourth of five releases from the pipeline review of 2026-12-25. Today a run waits for a person in silence, a person cannot see how far it is, G asks two questions where one is enough, the end says little about what was checked, and nothing reads the pull request after the run is over. And the skill is 65 KB: Claude Code keeps the first 5,000 tokens of a skill when it shortens a long conversation, so in a long run the rules of K, L and N, the gates and the rules that never bend are lost. One release is left out of scope.

## Requirements

**The rules of a phase come with the phase**

- **FR-001**: The rules of each phase MUST be in a page of its own, `skills/pipeline/phases/<phase>.md`, one for each name in `PHASES`. The move MUST NOT change a word: the pages and the skill, put back in the old order, are the old file, byte for byte. Words change in later commits only.
- **FR-002**: `progress.sh rules <phase>...` MUST print them, and needs no `jq`, no git and no state file. `phase-start` MUST print the rules of the phase it starts. It reads them before it writes: a page that is missing, empty, cut before its end mark, or whose section marks do not pair, stops it, and nothing is recorded. The run never goes on from memory. `preflight`, `A`, `B` and `DONE` act before they are recorded, so the run reads those with `rules`, and their `phase-start` prints the progress line alone.
- **FR-003**: What a phase needs from another MUST come with it, as sections that hold that rule alone: J that got the baseline of F.5 could take it again, and K that got the push of L could push. The script holds the list. F.5 gets how G asks. I gets the late commit and what the run's change is. J gets how a result is cited, what holds with no test command, and the late commit. K gets J's duty to carry a red, and what L checks and shows. L gets that duty. M gets the guide and how a failure is classified. N gets how a result is cited, what holds with no test command, how a failure is classified, that duty and the guide. DONE gets the guide. A test MUST hold, for each phase, what comes and what never does.
- **FR-004**: `${CLAUDE_PLUGIN_ROOT}` in a page MUST be printed as the folder the script was called by, letter for letter, whatever is in its name. Claude Code replaces it in a skill, and not in a page.
- **FR-005**: The skill MUST say near its top how to get the rules of the current phase back, and so MUST the last line of each print. What must outlive a shortened conversation — how the rules come, the ground rules, the rules that never bend, the gates and what a failure does — MUST stand in the first 15,000 bytes of the skill.

**A person knows where the run is**

- **FR-006**: The first line `phase-start` prints MUST say the phase's number of twenty, its name, the next phase and the next planned stop, for the run to show in the person's language, the numbers and the letters as they stand. `--until`, a dry run, a handoff and DONE say where the run ends in place of a stop. Before there is a state file, `rules` prints such a line for pre-flight and A. `progress.sh where <feature>` prints it at any time, and in H it names the piece and how many there are. H shows it at each piece, I before the fixes.
- **FR-007**: What a flag changes MUST come from the flags given with that call, `--auto`, `--auto-release`, `--until <phase>` and `--dry-run`: an approval of an earlier command line is never taken from a record. A stop is "planned": a failure or a limit can stop any run. A line that cannot be made is left out, and stops nothing.

**A person knows that the run waits**

- **FR-008**: Before each question, `question <feature> shown <kind>` MUST print what the run waits for, why, and what happens after the answer, and one line for a notification. `progress.sh notice <kind> [<feature>]` prints the same for a stop with no state file yet, and for a stop that asks nothing: `stopped`, `handoff`, `failed` and `done` say how to go on. A kind the script does not know gets a general form. The notice is printed also when the clock refuses the call.
- **FR-009**: The run MUST put the notice with its question, in the person's language, and MUST send the last line with Claude Code's `PushNotification` tool where the session has it, once for each stop. No such tool, or an answer that nothing was sent, changes nothing, and no command is run in its place. The line leaves the machine, so it MUST hold fixed words and the run's name, and nothing else: no question, path, commit or output.
- **FR-010**: The card and `board` MUST say when a question was recorded as shown and has no answer yet, as `waiting`, with its kind and since when. `gate` keeps its meaning. A reader of an older card sees no change.

**G asks once**

- **FR-011**: G MUST ask one question: build here with commits, build here with pauses, or a package for a cheaper model. Each choice says what is committed without another question; pauses too makes the spec commit and the late commits by itself. One question is one wait, at F.5 too, and one write records both answers. With `implementer` answered in advance, only what is left is asked.
- **FR-012**: `--review-mode commits` or `pauses` MUST answer the second half for this run alone. It counts only when it is typed in the command: a configuration layer, a `--config` file, a plan file or an issue never answers it, and a `reviewMode` key in one is named and passed over. `progress.sh review-mode <feature> <mode>` records it with where it came from, refuses another word, never replaces a recorded answer, keeps an implementer answer an older release wrote as a plain word, and refuses a run whose G is done without one: such a run keeps its single commit. It runs as soon as the lock is held and the state file is checked, so a broken-off run still has it. A write of `gates.G`, or of all `gates`, that would drop or change a recorded mode or its source is refused. It is no wait of a person. With a handoff it is not used, and the run says so.
- **FR-013**: In the command, a lone `--` MUST end the flags: all after it is the seed. So a seed that speaks of `--review-mode commits` gives no consent.
- **FR-014**: With `--auto --review-mode commits`, and `claude` as the implementer from a flag or from a configuration file, a fresh run may reach the end with no question, when nothing else stops it: the person typed the consent to the commits and to the push, and a file could choose the implementer before. Every text that says no fresh run can MUST be corrected. Publishing still needs `--auto-release`. Pre-flight MUST show, before anything is spent, who builds and where that came from, the review mode, and what goes without a question.

**The end says what was made sure of**

- **FR-015**: `progress.sh summary <feature>` MUST print about ten lines that a record can prove, and "not recorded" where there is none: the time and how much of it waited for the person, the commits, the last full suite, the analyzer, the findings of the review, the runtime check, what the person accepted, and the pull request. A phase that is done proves no result. The suite line MUST say whether the result is of the files as they are now: the identity of all files on disk, committed or not, is taken before the test and again after it, kept with the result, and taken once more for the summary. Where one is missing, or the first two differ, the line says that it is not known.
- **FR-016**: `suite-record` MUST leave what it found in the run's folder, with the phase and its attempt, also with `suiteReuse: off` and when no result is kept. A citation is recorded by `suite-lookup <feature> --cite` alone: a look changes nothing. `progress.sh evidence <feature> analyzer|runtime <outcome>` records the other two. `progress.sh pull-request <feature> <address>` records at L, and after each later push, the pull request, its repository, the branch, where it was pushed and the commit that was pushed.
- **FR-017**: DONE MUST read CI once, for the commit that was pushed, and say which it is: passed, failed, pending, no checks, could not be read, or commits that are not pushed. Nothing is waited for. The guide follows below. Nothing missing here stops DONE.

**The pull request later**

- **FR-018**: `/pipeline:follow-up [<number>]` MUST be started by a person only. It reads the comments, reviews and checks of a finished run's pull request under M's rules, fixes, and tests again under N's, with no second copy of those rules. Ids that M recorded are not judged again. It publishes nothing and never enters O.
- **FR-019**: It MUST have a record of its own, `followUps`: its start, its step, its approval, its evidence and its end. The run's times, questions and evidence stay as they were. It holds the lock as a live run does; the lock and the open record are made in one step that no other session can enter, so none takes the lock in between. While one is open, `phase-start`, `phase-done` and `--from` on that run are refused, so nothing goes round its question.
- **FR-020**: At its start these MUST hold: the pull request is open, the person may push, the branch is the run's, the tree is clean, and the local head, the head on the remote and the commit the run pushed last are one. When the heads agree and the run's record is another or there is none, the run shows the commits in between, and a start from there needs the person's word. That word stands for all that was shown: when anything of it is another by then, the run shows it again and asks again. Changes in no commit that cannot be told apart are refused, not asked about. When git tracks the run's own file, each start shows the answers and settings in it and asks, as the pipeline does on a resume. When `origin` has more than one push address, all MUST hold the same head. The repository, the branch and the push address are held from there on.
- **FR-021**: It MUST show its commits and where they go, and ask, before its one push, whatever flags or settings say. Where they go is every address a push to `origin` goes to, without a name or a password, and a warning where one is not plainly the pull request's repository. A merge is shown with every file it brings in. Nothing that git is set to leave out is left out of the list. The yes is for one commit id and one head on the remote. It is offered, and taken, only when the suite and the analyzer each have a result for that commit, whatever the result is. A result of the same files in another commit is none, and where the suite changed files of the project, that is said beside its result. Right before the push the run looks again whether the pull request is open and the person may push, and the script checks both ids, the tree, the branch and the push address. When the commit is another, the run tests it before it asks again; when anything else is another, it asks again. The push names that commit and that branch, and is never forced. The push is done when every push address holds the approved commit, also when someone pushed on top of it since. When only a part of them does, the same commit goes to the rest, with no other yes. A no leaves the commits on the machine. With nothing to do it says so and ends.
- **FR-022**: Broken off, it MUST go on where it was: commits above the start are taken when the run recorded each of them, or when the person said yes to them as they were shown; an earlier yes is not used again before a push has begun, and when the remote already holds the approved commit the push is done and is not made again: only the pull request's text and the end are left, whatever was committed since. After a yes the push addresses are held: at others nothing goes on, and what the push came to is not known. The commit a yes was for stays in the record also when the yes is used up, so that a push that landed is never called kept; a yes that is used up never counts again. Once every push address was seen to hold the commit the push is done for good, whatever one of them holds later. Its end is recorded as what is known of it: pushed, pushed to a part of the places, kept, nothing to push, or not known. The guide in the pull request ends at the commit that was pushed, and before the push is known to be done there is none.

## What changes for a person who sets nothing

- G asks one question, not two.
- Each stop starts with three lines, and a notification comes where Claude Code can send one.
- One line at each phase says how far the run is.
- The end is ten lines, then the guide.
- A run that release 1.15.0 began goes on: its answers and its flow stay as they are.

## Limits, stated

- No notification comes on a host that has no `PushNotification`, or while the person is at the terminal: Claude Code decides that.
- The progress line counts phases. It does not say how much time is left, because nothing here can know.
- The summary believes its records. An analyzer result is what the run said it was.
- 15,000 bytes are fewer than 5,000 tokens for this text at 3 bytes a token. Claude Code gives all skills together 25,000, so a session that used many may lose this one whole. Then the last line of a print, or `/pipeline --resume`, brings the rules back.
- The follow-up reads once. It does not watch the pull request.
- Between the last check and the push someone else can still push. git refuses ours then. If someone deletes the branch in that moment, the push makes it again.
