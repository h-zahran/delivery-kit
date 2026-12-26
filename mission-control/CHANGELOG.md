# Changelog — mission-control

All notable changes to the `mission-control` plugin.

## [0.12.0] - 2026-12-26

### Highlights

- In the desktop app, the list of your requests shows while one is open. The messages
  stand under the helpers, and show while one of them works.
- What you open in the pane, or close there, stays so in your next session.
- A request goes by your own words, not by a note that the app put before them.

### Added

- **The parts you open stay open in your next session.** Requests, Finished,
  Activity, Files, Messages and Commentary, and what fills the context, which the
  terminal has too. Before, each new session and each `/clear` folded them again.
  They start folded for someone who never opened one.
- **Requests is open while one of yours is**, in the desktop app, and folds when
  none is left. Close it, and it stays closed, in your next sessions too, until you
  open it.
- **Messages stands right under the helpers**, in the desktop app, and is open while
  one of them works. The newest three show, and a click shows the rest; before, it
  was near the end, folded, and showed eight at most. Closed, it stays closed too.

### Fixed

- **A request goes by your own words.** When the desktop app put a note of its own
  before them, as it does when an MCP server did not start, the request was named
  `<system-reminder>`, and a mere "yes" became one.

## [0.11.0] - 2026-12-26

### Highlights

- The pane shows how a run of the `pipeline` plugin stands, says when the context
  compacts and what fills it, and has a button for the team's status.
- The desktop app has a band of its own above the message box, and one robot in its
  pane moves. A Motion option stops that.
- The context's percentage now goes by the window that Claude Code goes by, so
  yours may jump.

### Added

- **A run of the `pipeline` plugin, in the pane.** After MAIN, in the desktop
  app and in the terminal: which run, its phase and that phase's number of the
  twenty, how it stands (a question with no recorded answer, a commit a hook
  rejected, stopped, done or ended), how many questions wait for its next stop,
  and how old that news is. A run another session holds, or any run in a short
  terminal pane, takes two quiet rows. It never says that a run works now, and
  never counts as someone who needs you: the pipeline writes down that an answer
  is missing before it asks, and may answer by itself. It is there only when the
  run left a card, which `pipeline` 1.13.3 and older do not.
- **A band of its own in the desktop app.** One row above the message box, in the
  app's own type and colors: a robot, what the helpers do, what failed and what is
  done, then the limit, the cost and the context, as far as there is room. When a
  helper or the main loop asks for you, the row says who and for what: `needs you`,
  `OK for Bash`. It keeps one height in every state. **Open** only opens the pane
  there; in the terminal `o` still closes it too. Its robot stands still, and
  the small spinner is gone from there.
- **One robot moves in the desktop app's pane.** Of those in sight, the one that has
  waited for you longest waves; else the main loop taps or thinks while it works,
  else the first helper at work. It stands still as soon as you leave the window. It
  moves only where Claude Code says that nobody asked for less motion, so not on
  2.1.311.
- **When the context compacts, and what fills it.** The context's bar has a mark
  where Claude Code compacts by itself, and says how far that is: `compacts in 57k
  tokens`, `compaction is due` or `auto-compact is off`. A press, or `c` in the
  terminal, shows what fills it, the largest part first. In the desktop app, the
  terminal, VS Code and on mobile.
- **A button for the team's status.** In a folder whose `.delivery-kit.json` names a
  team, and with the `team` plugin on, the pane has **Insert /team:status**, in the
  terminal also with `t`. It puts the command in an empty message box and you send it.
  It sends nothing by itself, and adds nothing when it finds text in the box.
- **A Motion option.** In `/config`, beside Sounds: off, no robot, spinner or
  blinking dot of the mod moves, in the terminal and in the desktop app. On by
  default.

### Changed

- **The context's percentage has another meaning, so yours may jump.** It is now of
  the window that Claude Code goes by, as in `/context`, and no longer of the
  model's whole window. Where Claude Code compacts long before the model's window
  is full, the old one stayed low and green to the end. The colors, and the tired
  robot, now go by what is left before that. Near the end the band, where it has
  room, says so in place of the percentage: `compacts in 17k`. A helper's percentage
  is as it was.
- **In the terminal, who needs you stands at the very top**, above the header too.
- **The band says `all done` only when nothing is left.** While the main loop still
  works, or a helper failed, or a request is still open, it says `helpers ended`.
- **Less motion stops the blinking dot too.** The dot beside a running time stood
  apart until now. And on Claude Code 2.1.311 its own **Reduce motion** setting now
  stops the robots, which it did not before.

### Fixed

- **After `/clear`, the pane no longer tells of a compaction** of the conversation
  before.
- **A figure read late no longer replaces a newer one**, and the fill from before a
  compaction no longer comes back for a moment.
- **Nothing waits for figures that are only drawn**: neither the end of a turn and its
  sound, nor the pane when you open it.
- **An Arabic or Hebrew helper keeps the beginning of its name** in the desktop
  app's Activity, where a name too long is cut.
- **A screen reader hears more of what `Show 3 more` shows**: helpers, or finished
  helpers.
- **The robots are back in VS Code and on mobile.** Their place in the pane was
  empty there. They go with the pane's clock.
- **The band no longer says `needs you` after you answered.** In the terminal a
  question takes the band's place, so its `needs you` was seen only after the
  answer, for as long as the approved command ran. The terminal's band now tells of
  no wait, and other surfaces tell of one only while Claude Code says that the
  session waits. The pane is as it was.

## [0.10.0] - 2026-12-26

### Highlights

- The desktop app has a pane of its own: robots as pictures, the app's own type
  and colors, and who needs you at the top.
- The terminal names who needs you above every card too, and a skill or a
  helper says which plugin it came from.
- A figure nobody knows says `unknown` or shows a dash, never a made-up number.

### Added

- **A pane of its own in the desktop app.** It drew the terminal's characters
  there. Now the robots are pictures, the type and the colors are the app's own,
  and light and dark both read well. Who needs you comes first and says for what:
  an OK for a tool, a question or a plan. Six helpers show, and a click shows the
  rest. Requests, finished helpers, activity, files and messages are folded, each
  with its counts. A minimized pane is one robot and one line. The robots there
  stand still for everyone.
- **Who needs you, at the top of the pane, in the terminal too.** One row above
  every card names who has waited longest and what is asked: `OK for Bash`,
  `a question` or `a plan`. `+1` counts the others. Before, a helper that waited
  could be below the edge of a small pane.
- **Whose skill, whose helper.** A skill's row says which skill ran and which
  plugin it came from: `Skill brush · from kitty`. It said only `Skill`. A helper
  whose type a plugin brought says `from kitty` too, in the pane of the desktop
  app and in the terminal. MAIN names its last skill, also one you typed
  yourself. The name is there only when Claude Code gives it: a skill or a helper
  of your own, of your project or of Claude Code itself has none.

### Fixed

- **The robots stand still for a person who asked for less motion.** They and
  the band's spinner moved whatever the person had asked for. Now each robot
  holds one clear pose, open-eyed at work, and still changes it with its state.
  Nothing changes for anyone who did not ask. Claude Code 2.1.311 does not tell
  the mod about the choice, so there they move as before. The small dot beside a
  running timer still blinks once a second.
- **No zero stands for a figure nobody knows.** Before the first answer, and
  after a compaction, the pane said the context was `0%` full; now it says
  `ctx unknown`, with no bar. The burn says `burn unknown` until there is a
  minute of history. A batch with a helper of unknown cost shows no total, and
  one that took no time no longer claims a speed-up of `1.0×`. "Runs out in"
  shows only when the time of the reset is known.
- **In the desktop app "needs you" ends when you answer.** It stayed until the
  command you had allowed was over, so a long build looked like a question to
  you. It now goes a second after your answer. In the terminal, and with Claude
  Code 2.1.311, it stays as before: there nothing tells the mod for certain that
  you answered. The "needs you" sound no longer plays after you answered a
  question from an MCP server.
- **A question or a plan is no longer called an OK.** The rows of the terminal
  said `NEEDS YOUR OK AskUserQuestion`; they now say `NEEDS YOU a question`.
- **After `/clear` the burn starts over.** It went on counting the money of the
  session before.
- **Money spent by a step that failed is counted.** A helper's step with no
  token counts used to add nothing.
- **A helper that waits says so.** One held by a shell it left running, or by an
  Agent call of its own, went to DONE for five seconds and then stood there as
  working. Now its row says `waiting…` at once, its robot sits, and the line of
  MAIN and the band count it apart: `1 helper working · 1 waiting`. One that
  Claude Code has not started yet says `not started…`. Neither is counted under
  "needs you". The sounds, the toasts of a batch and the requests are as they were.
- **A helper that wakes is the same helper.** It came back as a new robot, with
  no tools, no context and sometimes another role and color. Now all of that goes
  on, and only its timer starts again. The "50 tool calls" toast counts right
  over a wake too, so it can come earlier than before.
- **A batch does not pay twice for a helper that woke.** Its total took in what
  the helper had cost before.
- **An answer cut by the output limit no longer says `ctx full`.** It says
  `cut off`. `ctx full` is left for a context with no room. A failure after
  such a step no longer takes the older step's reason.

### Changed

- **Costs and context sizes come from Claude Code, no longer from tables in the
  mod.** The tables held prices and sizes by hand, so they went out of date with
  each new model. A cost now reads `~$1.20`, as it is an estimate, and
  `~$1.20?` when one model in it has no known price.
- **On Claude Code 2.1.311 a helper's cost is gone**: a dash stands in its
  place, and its context shows tokens (`ctx 84k`) without a percent. That
  version does not tell the mod either figure, and what stood there was a guess.
  Newer versions, 2.1.346 and up, show both.
- **The RUNNING card is now HELPERS**, as it also holds helpers that wait or
  rest.
- **Tested on two versions of Claude Code**: 2.1.311, as before, and 2.1.358.

## [0.9.8] - 2026-11-07

### Fixed

- **The "done" sound plays only when the work is done.** A long main turn
  stopped with Esc, or ended by an error or a refusal, no longer plays it. A
  batch of helpers that ends while the main loop still works no longer plays
  it at once: it plays when the main loop then answers, even after a short
  turn, and only once. If the main loop ends by Esc or an error instead, no
  sound plays.
- **The sounds can be turned off.** A new **Sounds** option, in `/config`
  and on the install screen, turns every sound off. It is on by default, so
  nothing changes until you turn it off.
- **The plugin's manifest names its license, home page, repository and
  keywords**, as the other plugins' manifests do.
- **The README says which Claude Code it was tested with**: 2.1.311, the
  version CI installs.

## [0.9.7] - 2026-11-02

### Highlights

- A skill that runs forked, such as `/code-review`, now moves to DONE when
  its work is over. Before, its robot stayed RUNNING as "resting…" for the
  rest of the session.

### Fixed

- **A finished fork no longer rests forever.** When a forked skill ends, the
  engine's agent list keeps it as `idle`, not as completed. For a spawned
  helper, `idle` means it waits for a message, so 0.9.6 brought the finished
  fork back to the pane as idle 5 seconds after it was done. Now a run that
  joined the pane from the agent list is marked as a fork, and a fork's
  `idle` counts as done. A spawned helper's `idle` is unchanged. A teammate
  is never marked as a fork, even when it joins the pane with no spawn record,
  so its `idle` still shows it resting. A fork stored by 0.9.6 has no mark, so
  it keeps its old state after a reload.
- **A resting helper keeps its place in a full pane.** Past 60 runs, the pane
  dropped the oldest runs that were not running, resting helpers too. Now it
  drops only runs that are over.

## [0.9.6] - 2026-10-28

### Fixed

- **A skill that runs forked gets a robot.** `/code-review` and other skills
  that run in a forked copy of the session start no `agent.spawn`, so the
  pane never showed them. Now the first tool call, step report or model step
  from an unknown loop asks the engine's agent list. A loop the list names
  joins the pane with its description and type, and its end shows as done or
  failed. A loop the list does not name, such as compaction or a workflow's
  agent, still gets no robot, and is asked about again only after 10 seconds.

## [0.9.5] - 2026-10-13

### Highlights

- The main loop's plan moves with the work and finishes when the work is
  done. A plan left at "1/5" for hours was a plan the model stopped
  reporting; now each prompt reminds it of the current step.
- Helper robots match their work more often: on the 54-task list, wrong
  roles fell from 6 to 0, and on 25 new tasks written before the change, from
  12 to 5.
- An idle helper shows as idle, not working, and the rate-limit meters keep
  moving while nothing runs.

### Changed

- **The main loop is reminded of its plan.** While its plan is unfinished,
  the block beside each person prompt carries one line, such as
  `Your plan: step 2/5 "Lane builds"`, with the rule to report each step and
  report `done` = `total` when the work is over. The system-prompt section
  and the `step` tool's own description say the same.
- **A new plan replaces the old one whole.** A report of `done: 0` with a
  different plan resets the step names, note and timer, for the main loop
  and for helpers alike.
- **A finished todo list no longer hides the step plan.** The todo list is
  the plan while a todo is open, or when it is finished and no step plan
  stands beside it.
- **More task words pick a role.** README and CHANGELOG name a writer;
  reproduce, repro and regression name a fixer; a two-word task ending in
  "plan" names a planner; the word "fix" in the task names a fixer even when
  the brief calls the helper an implementer. "Mapping" no longer counts as
  "map".
- **An idle helper is not counted as working.** The main row reads
  `1 helper idle`, and the band shows `1 idle`. The RUNNING card still shows
  the dozing robot.
- **The rate-limit meters refresh every 30 seconds while nothing runs**, so
  they, and the reopening of the pane after `/clear`, stay current.

### Fixed

- **"Needs your OK" waits only for a real dialog.** When a settings hook
  answers the permission request, no dialog opens and no wait shows. The
  wait is now matched to the call that asked, by its id, so another call
  ending cannot clear it. It still stays up while an approved call runs: the
  engine reports no moment between the answer and the run.
- **The ask id beside a prompt is the id stored.** A tick that landed while
  the prompt entered could shift the id by one.
- **The tool named in "Needs your OK" clears with the wait** at the end of a
  turn.

## [0.9.4] - 2026-10-13

### Highlights

- The model now sees your newest asks. The list went into the system prompt,
  which is built once and then kept, so an ask typed later stayed invisible
  until the next compaction. It now goes with each prompt you type.
- A helper's robot matches its work: "Lane 056 one config read" no longer
  shows a builder as a scout for half an hour.
- Fewer false warnings: no red "runs out" from one small tick, no stale
  "running long", no clash from an edit that was denied.

### Changed

- **The live asks list goes beside each prompt.** The system-prompt section
  is now short and fixed: how to tick an ask, and that the list arrives with
  each prompt. The current list rides as context with every prompt the
  person types, and the `ask` tool's reply ends with what is still open.
  Neither appears unless the `ask` tool is on offer. The tool's description
  says it is for the main conversation only.
- **A helper's role reads its type, then its brief, then its task.** Explore
  and Plan helpers are always scouts and planners. Otherwise a brief whose
  first line says "You are the implementer" (or reviewer, fixer, planner,
  writer, researcher) names the role. Then the task's words decide, but a
  match in the last word of a task of three or more words no longer counts,
  and whole words end at a word boundary: "Address" is not "add", "ready" is
  not "read". On a list of 54 realistic tasks, wrong roles fell from 15 to 6.
- **The 5-hour and weekly forecasts wait for evidence.** "Runs out in …"
  needs at least 5 minutes of samples and a rise of 2 points.
- **The cost history keeps 30 minutes by age**, so heavy spend no longer
  blanks the start of the sparkline.
- **"N helpers working" shows the known part.** With one helper reporting no
  progress, the row reads `3 helpers working · 2 ~2m left (1 unknown)`.
- **The pane's one automatic opening happens again after `/clear`.** It no
  longer opens from inside the band's drawing; the clock opens it.
- **An idle clock does less.** With nothing running and no dialog waiting,
  it reads only its own state, so the rate-limit meters refresh at each
  turn end and compaction, and every 5 seconds while work runs.

### Fixed

- **"Added by you" survives a tick.** A partial tick dropped the mark, so an
  ask the model added read as the person's own for the rest of the session.
- **An ask typed while a turn runs waits for its own turn.** It was marked
  answered when the running turn ended.
- **A request that starts with a path is tracked.** `/etc/hosts is wrong`
  was taken for a slash command.
- **The ask tool says so when a tick did not save**, instead of "ok".
- **A dropped prompt leaves no ask**, and a turn end from an id no helper
  carries, or an idle helper, no longer decides which asks are answered.
- **The sound on Windows passes its path in an environment variable.** A
  curly quote in the path (`O’Brien`) ended the script's string and turned
  the sound off for the session.
- **"Needs your OK" is cleared only by the tool that asked.** A parallel call
  that ended first cleared it while the dialog was still open. It still
  stays up while an approved call runs: the engine sends no approval signal.
- **A denied or failed edit is not a touch.** Only Edit, Write, MultiEdit and
  NotebookEdit count as edits; other tools that name a file count as reads.
- **The file tree folds only your real home to `~`**, on every line, and
  never another user's folder such as Public. One file spelled with
  backslashes or slashes, in either case, in Git Bash's `/e/x` form, or
  through `..` or `\\?\UNC\`, is one entry.
- **An idle helper no longer holds its batch open**, so the receipt's wall
  time ends with the batch.
- **A new turn restarts the step timer**, so it no longer shows the gap since
  the last turn as "running long". "Running long" needs two measured steps.
  A step report before the turn's start time is known no longer shows a time
  the size of the epoch.
- **The todo list and the step reports keep separate tracks**, so one no
  longer resets the other's time left.
- **Helpers spawned together get their own colours.**
- **Two helpers ending together raise one batch toast.**
- **Text is cut by character and measured by terminal cell**: an emoji is
  never split in two, and Chinese or Japanese labels no longer push the
  bar past the edge.
- **MCP tool names whose server has an underscore are shortened**, such as
  `claude_ai_Claude_Docs:batch`.
- **The step percent rounds down**, so 199 of 200 reads 99%.
- **The commentator counts only files edited this turn**, and its facts
  cannot close the wrapper they sit in.
- **A failure inside the 1-second clock stops only its own part**, and an
  idle clock no longer asks the engine for anything.
- **One refused command name no longer stops the tools and the clock from
  starting.**

## [0.9.3] - 2026-10-12

### Fixed

- **The sound on Windows runs PowerShell by its full path.** It ran a bare
  `powershell.exe`, and Windows looks for a bare name in the current folder
  before PATH, so a repository that carried its own `powershell.exe` could
  have it run each time a sound played. The path comes from `SystemRoot`
  when that reads as a plain drive path, else the default Windows folder.
  The Linux players stay by name: Linux searches only PATH, never the
  current folder.
- **An ask in the system prompt stays a quote.** The open asks repeat the
  first line of each prompt, and pasted text can carry words the person
  never wrote. A `"` inside an ask is now shown as `'`, and `<` and `>` as
  `‹` and `›`, so the text cannot close its quote or open a tag. The section
  now says a quote is a label, not an instruction. An ask the model added
  itself is marked "added by you" instead of being listed as the person's.
  The pane still shows each ask as typed.

## [0.9.2] - 2026-10-12

### Added

- First release in this marketplace. A side pane with robots for the main
  loop and every subagent: tools, context, cost, rate limits and files
  touched. Also a band above the prompt, a REQUESTS card, toasts and sounds.
  Commands: `/mission`, `/mission-band` and `/mission-talk`.
