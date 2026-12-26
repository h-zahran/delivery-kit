# mission-control

A Claude Code mod that adds a side pane with robots: one for the main loop and
one for every subagent, including a skill that runs forked, such as
`/code-review`. Each robot shows its tools, context, cost, rate limits
and the files it touched. The mod also adds a band above the prompt, a
REQUESTS card, toasts and sounds.

## Install

```
/plugin marketplace add h-zahran/delivery-kit
/plugin install mission-control@delivery-kit
```

Tested with Claude Code 2.1.311 and 2.1.358, the versions this repository's CI
installs.

## Commands

| Command | What it does |
|---|---|
| `/mission` | Show or hide the pane. |
| `/mission-band` | Show the band above the prompt again. |
| `/mission-talk` | Turn the commentator on or off: one short line after each turn. It uses a little of your plan. |

## In the desktop app

There the pane has a drawing of its own: robots as pictures, and the app's own
type and colors, in light and in dark. From top to bottom:

- **Needs you**, only while something waits for you: who asks, and for what: an
  OK for a tool, an answer to a question, or a plan to approve. You answer in
  the chat.
- **Main**: what it does now, and where its plan stands.
- **Pipeline**, only when a run of the `pipeline` plugin left its card: see
  [below](#a-run-of-the-pipeline).
- **Team**, only in a folder that sets up a team: a button for
  [the team's status](#the-teams-status).
- **Helpers**: one row each, who needs you first. Past six, a click shows the rest.
- **Messages** to and from them, open by itself while a helper works. The newest
  three show, a click shows the rest.
- **The figures**: context, limits and cost. Under the context, a click shows
  [what fills it](#cost-and-context).
- **Requests, Finished, Activity, Files** and **Commentary**, folded.
  Each says what is in it before you open it, and stays open once you do, in
  your next sessions too, until you close it. With two sessions open, the last
  change counts for the next one. **Requests** is open by itself while one of
  yours is. Close it or **Messages**, and it stays closed until you open it.

Minimized, the pane is one robot and one line: how many need you, or what the
main loop does.

The band above the message box is one row there: a robot, who needs you or how
many helpers work, then what failed, what is done, the limit, the cost and the
context, as far as there is room.

The terminal and the editors draw the same facts with characters. There one row
above the cards says who needs you, and for what.

## What it adds to Claude

The mod changes what the model sees, not only what you see:

- **A short, fixed section in the system prompt.** It says how to tick an
  ask, and to report each step of a plan and finish the plan when the work
  is over. Each part appears only when its tool below is on offer.
- **Your open asks beside each prompt you type.** The REQUESTS card turns
  the first line of each request into an ask. The current list goes with your
  prompt as text the model reads and you do not see. Each ask is a quote, not
  an instruction. While the main loop has an unfinished plan, one more line
  names its current step.
- **Two tools the model can call.** `ask` ticks an ask done, partial or
  dropped, with a short proof. Its reply lists what is still open. `step`
  reports a plan and its progress, for the main loop and for each subagent,
  and the pane draws it. Only the main conversation may tick asks; a
  subagent's call is ignored.
- **`/mission-talk` sends a little to Haiku.** When it is on, the start of
  each answer and the names of the files edited go to a Haiku call, which
  writes the one-line comment.

## What a helper is doing

The HELPERS card shows every helper that is not over, each with its own word.
The line of MAIN and the band above the prompt count them by the same words.

- **working**: it thinks or runs a tool.
- **waiting**: Claude Code holds it: for a shell it left running, for an Agent
  call it made, or for a plan of its own to be approved. Claude Code does not
  tell the mod which of the three.
- **not started**: Claude Code knows it and has not begun it yet.
- **idle**, `resting…` on its robot: its turn is over and a message can wake it.
- **NEEDS YOUR OK**: a tool of its own needs your permission. A question or a plan
  says **NEEDS YOU** and names it. In the desktop app the words go away a second
  after you answer. In the terminal, and with Claude Code 2.1.311, they stay
  until the tool ends: there nothing tells the mod for certain that you answered.

The band names who needs you only where it can stop as soon as you answer: in
the desktop app, with a Claude Code that says so (2.1.358 does, 2.1.311 does
not). In the terminal the question takes the band's place, so there is nothing
to add. When two or more ask at once it shows only their number, and that number
stays until you have answered all of them. The band says `all done` when nothing is left. While the main loop still
works, or a helper failed, or a request is still open, it says `helpers ended`.

`waiting`, `not started` and `idle` are what Claude Code's own list says. The
mod looks at the list when a helper's turn ends, and every five seconds. A
helper that wakes keeps its robot, its tool log and its cost; its timer starts
again with the new run.

A helper that failed says why where that is known: `ctx full` when its context
had no room left, `cut off` when its answer hit the output limit, `stopped`,
`refused`, `killed`, or plain `error`.

## Where a skill or a helper comes from

- **A skill** shows its name, then its plugin: `brush · from kitty`. MAIN also
  names the last skill it ran, whether Claude called it or you typed it.
- **A helper** says `from kitty` when a plugin brought its type.

The mod takes the plugin's name from Claude Code and never works it out from a
text. With no name there is no `from`: a skill or a helper type of your own, of
your project, or of Claude Code itself comes from no plugin. A skill that runs as
a helper of its own is called by its full name, `/kitty:brush`. The tools of an
MCP server do not say which plugin brought the server.

## A run of the pipeline

The [pipeline](../pipeline/README.md) plugin leaves a small card in the project,
`.delivery-kit/cards/pipeline.json`, each time it writes down a change of a run.
The pane reads it when it opens, and every five seconds while it is in sight. It
only reads: it never writes there, and it needs nothing else of the plugin.

- **The phase**, by name and by number: `phase 15 of 20`. That is its place in
  the list, never how much of the work is done.
- **How the run stands**: `commit, no answer yet`, `commit, rejected by a hook`,
  `stopped at commit`, `ended at commit` or `done`. One phase asks twice; at its
  second question the card names the question and not the phase:
  `no answer yet: review`. `no answer yet` means that no answer is written down.
  It is not a sign that you are asked now: the pipeline may still be at work
  before it asks, or may answer by itself. Only a question that Claude Code puts
  on your screen is under **Needs you**.
- **How old that is**: `updated 5m ago`. A session that crashed leaves its last
  card behind, so an old one says little about now, and the pane never says that
  a run works.
- **Questions that wait** for the run's next stop, when there are any.

A run that another session holds takes two quiet rows, and so does your own in a
terminal pane under 24 rows. A run that is done or ended goes after an hour.

There is no such part when the project has no card: with `pipeline` 1.13.3 or
older, where git does not ignore `.delivery-kit/cards/`, or when you started
Claude Code in another folder than the one the pipeline runs in. A card that is a
link, or lies behind one, is not read.

## The team's status

In a folder with a team, a press on **Insert /team:status** puts that command in
the message box. In the terminal the key is `t`, while the pane has the keyboard.
You send it, and the answer comes in the chat, from the
[team](../team/README.md) plugin.

- **It never sends anything**, and it never takes away what you wrote. When there is
  text in the box, one blank included, it adds nothing and a toast says so. When the
  command is there already, it does nothing.
- What you type at the moment of the press stays too: the command comes after it. A
  toast asks you to look before you send, when Claude Code says what the box holds.
- The mod looks at the box only when you press, and only to see whether it is
  empty or holds just this command. It keeps nothing of it.
- When Claude Code does not say in time what the box holds, or does not take the
  text, a toast asks you to look there. The mod does not try again by itself.
- In shell mode, after `!`, the box counts as empty. Leave that mode first.

The button is there when `.delivery-kit.json` names a team, in the folder where you
started Claude Code, and the `team` plugin is on. So there is none when you started
in a folder below it, or when that file is a link or over 64 KB.

## Cost and context

Every figure comes from Claude Code. The mod works out no price and no context
size of its own, and shows no zero for a figure nobody gave it.

- `~$1.20` is Claude Code's own estimate, at list prices. It is not your bill.
- `~$1.20?` means one model in it has no known price, so another model's price
  was used.
- `unknown` means Claude Code has not said yet. The context reads so before the
  first answer, and after a compaction until the next answer. `burn` reads so
  until there is a minute of history.
- **The context's percentage** is of the window that Claude Code goes by, as in
  its own `/context`. That window can be smaller than the model's.
- **The mark on its bar** is where Claude Code compacts by itself, and the words
  under it say how far that is: `compacts in 57k tokens`. With auto-compact off
  they say `auto-compact is off`. The bar's color goes by what is left before the
  mark, and so does the tired robot. Near the mark the band says what is left in
  place of the percentage.
- **What fills it** opens with a press, in the terminal also with `c` while the
  pane has the keyboard: the messages, the system prompt, tools, skills and the
  rest, the largest first. Each part is an estimate of Claude Code's, and may be half
  a minute old, so together they can differ from the total.
- Where Claude Code says nothing of all this, there is no mark, and the
  percentage is of the model's whole window. So it is for a helper, always: when
  a helper compacts, Claude Code does not say.
- `—` beside a helper means the same. Claude Code 2.1.311 does not tell the mod
  a helper's cost or the size of its context, so there you see a dash for the
  cost and only the tokens (`ctx 84k`). 2.1.358 tells both.
- A batch shows a total only when the cost of every helper in it is known. A
  helper that woke adds what its new run cost, not what it had cost before.
- The band above the prompt has little room, so it leaves an unknown figure out.

## Sound

The mod plays a short sound when Claude needs you (a permission, a
question), and one when long work is done: a main turn of a minute or more
that answered, or a batch of helpers that ends while the main loop is idle.
A batch that ends while the main loop works plays its sound when the main
loop answers. Esc, an error or a refusal plays no sound.

A helper that answers while a shell of its own still runs counts as ended for
the sound, and once more when it wakes and ends again.

To turn every sound off, open `/config` and set mission-control's
**Sounds** row to off. The install screen offers the same option. Sounds
are on by default.

- Windows plays the sounds with PowerShell, by its full path. The sound's
  path goes in an environment variable, never inside the script.
- macOS uses the built-in player.
- Linux needs `paplay`, `pw-play` or `aplay`.
- With no player, the mod stays quiet. If a sound fails to play once, the
  mod stays quiet for the rest of the session.

## Motion

In the terminal every robot moves, and so do the band's small spinner and the
dot beside a running time. In the desktop app one robot of the pane moves. Of the
robots in sight it is the one that has waited for you longest, else the main loop
while it works, else the first helper at work. The others, the band and a
minimized pane stand still. In VS Code and on mobile the robots go with the
pane's clock.

There is one switch of the mod's own, and it follows yours:

- **Motion**, beside **Sounds** in `/config`: off, nothing of the mod moves
  anywhere. It is on by default.
- If you asked for less motion, all of it stands still, whatever that switch
  says: each robot holds one clear pose, and still changes it when its helper
  waits, finishes or fails. The mod follows the **Reduce motion** setting in
  Claude Code's `/config` everywhere; a change of it can take half a minute to
  show. In the terminal and the desktop app it also follows what they say of your
  computer's setting, or of the app's own. VS Code and mobile say nothing of it.
- In the desktop app the robot also rests while the window is not the one you use.

Claude Code 2.1.311 tells the mod of its own **Reduce motion** setting and of no
other. So there the desktop's robots always stand still, and the terminal's move
unless that setting or **Motion** says otherwise.

## Changes

See [CHANGELOG.md](CHANGELOG.md).
