/** What the engine says something cost so far, its own estimate (mirrors hooks/cost.ts). */
export type Cost = { usd: number; isGuess?: true }

/** A usage sample (mirrors hooks/forecast.ts). A figure the engine did not give is absent. */
export type Sample = { at: number; costUsd?: number; fiveHour?: number; sevenDay?: number }

/** What an agent reported through the step tool (mirrors hooks/progress.ts). */
export type Progress = { done: number; total?: number; note?: string; steps?: string[]; at: number; since?: number }

/** One request the person made (mirrors hooks/asks.ts). */
export type Ask = {
  id: string
  text: string
  status: 'open' | 'done' | 'dropped' | 'partial' | 'answered'
  proof?: string
  at: number
  doneAt?: number
  /** 'model': the model added it itself; absent for the person's own. */
  by?: 'model'
  /** The main turn running when the person typed it; absent when idle. */
  turnId?: string
}

/** Step history for time-left guesses (mirrors hooks/eta.ts). */
export type StepTrack = {
  startedAt: number
  lastAt: number
  done: number
  total: number
  marks: { at: number; n: number; perStepMs: number }[]
}

/** A commentator line and an agent-to-agent message (mirror hooks/talk.ts). */
export type TalkLine = { at: number; text: string }
export type Msg = { at: number; from: string; to: string; text: string }

export type ToolStatus = 'run' | 'ok' | 'err'

export type ToolRow = {
  id: string
  tool: string
  label: string
  status: ToolStatus
  startedAt: number
  endedAt?: number
  /** First line of the result's text when the tool failed. */
  error?: string
  /** The plugin the skill it ran comes from, in the engine's word; absent: from none, or nobody said. */
  plugin?: string
}

/** A skill that ran: its name without its plugin's, and the plugin, when it has one. */
export type SkillRun = { label: string; plugin?: string }

export type RunStatus = 'running' | 'done' | 'failed' | 'idle'

/** A helper that is not at work, in the engine's own word: not started, held by work of its own, or between turns. */
export type Held = 'pending' | 'waiting' | 'idle'

export type AgentRun = {
  id: string
  /** The loop that spawned it; absent when the main loop did. */
  parentId?: string
  type: string
  /** The plugin its type comes from, in the engine's word; absent: from none, or nobody said. */
  plugin?: string
  description: string
  model: string
  effort?: string
  /** Its own color in the pane and the band. */
  color: string
  /** Its role from its mission (roles.ts): robot, color family, what it says. */
  role?: string
  status: RunStatus
  /** What the engine's list last said of it while it was not at work. For drawing only (held.ts); absent at work. */
  held?: Held
  /**
   * Joined from the engine's agent list with no agent.spawn, and no teammate:
   * a forked skill such as /code-review. Its idle is its end (its one task is
   * over), where a spawned helper's or a teammate's idle means a message will
   * start its next turn. Absent on a run an older version stored, which keeps
   * the spawned reading.
   */
  forked?: boolean
  /** Why it ended when that was not a plain answer: error, stopped, refused, ctx full, cut off, killed. */
  endReason?: string
  /** First line of its final answer. */
  answer?: string
  /** The last model step's stop reason; absent when that step got no answer. */
  lastStop?: string
  /** When its run began: its spawn, or the wake that began this turn. */
  startedAt: number
  endedAt?: number
  /** Input tokens of its last model step; 0 before the first. */
  ctxTokens: number
  /** Its model's context window, as the engine's list gives it; absent on an engine that does not (2.1.311). */
  ctxWindow?: number
  /** Context fill in percent, one per model step while the window is known, the last 10. */
  ctxHist: number[]
  /** Its running total, as the engine's list gives it; absent on an engine that does not (2.1.311). */
  cost?: Cost
  /** What it had cost when a wake began this run; null when nobody knew. Absent on a first run. */
  costBefore?: Cost | null
  toolCount: number
  tools: ToolRow[]
  /** When a permission ask for it began; absent when nothing waits. */
  waitSince?: number
  waitTool?: string
  /** The asking call's tool_use_id, when the engine's check named it; absent: the tool name decides. */
  waitId?: string
  /** What the agent reported through the step tool, if it did. */
  progress?: Progress
}

export type Todo = {
  content: string
  status: string
  activeForm?: string
}

export type MainLoop = {
  isBusy: boolean
  turnStartedAt: number
  /** When the last main turn ended: an ask still open after it is late. */
  turnEndedAt?: number
  /** The last main turn's id: an ask typed over it waits for its own turn, even when a helper ends first. */
  turnId?: string
  model?: string
  effort?: string
  toolCount: number
  tools: ToolRow[]
  todos: Todo[]
  /** The newest skill the main loop ran, called by the model or typed by the person (who makes no call). */
  lastSkill?: SkillRun
  /** What the main loop reported through the step tool, if it did. */
  progress?: Progress
  waitSince?: number
  waitTool?: string
  /** The asking call's tool_use_id, when the engine's check named it; absent: the tool name decides. */
  waitId?: string
}

export type FileTouch = {
  path: string
  kind: 'read' | 'edit'
  at: number
  /** Who touched it last: 'main' or the agent's id (older state: its type). */
  owner: string
  /** Everyone who edited it, to warn when two did. */
  editors: string[]
}

export type Usage = {
  startedAt: number
  /**
   * Of the model's whole window, as the engine gives it; a drawing takes the figure of
   * `contextOf`. Absent before the first answer, and after a compaction until the next one.
   */
  ctxPercent?: number
  /** Tokens in the main context window. */
  ctxTokens?: number
  /** Absent where the engine does not say, and in what an older version of the mod stored. */
  room?: ContextRoom
  /** Absent only where the host keeps no cost ledger. */
  cost?: Cost
  fiveHour?: number
  sevenDay?: number
  /** ISO times the windows reset. */
  fiveReset?: string
  sevenReset?: string
}

/** What the engine measures the main context against, and what fills it. */
export type ContextRoom = {
  /** The window it goes by, in tokens: the model's, or a smaller one that it compacts within. */
  window: number
  /** The count at which it compacts by itself. */
  compactsAt?: number
  /** False: it does not compact by itself. */
  isAuto: boolean
  /** What fills it, the most first; the engine's own names and estimates. */
  parts: ContextPart[]
}

export type ContextPart = { name: string; tokens: number }

export type Compaction = {
  at: number
  trigger: string
  tokensBefore?: number
  tokensAfter?: number
}

/** The pipeline's card as this mod takes it (hooks/cards.ts); its contract is the pipeline's own. */
export type PipeCard = {
  /** The session that holds the run; absent when the card names none. */
  session?: string
  /** The run. */
  feature: string
  /** When the card was written: the run's last recorded change. */
  at: number
  /** The current phase's name. */
  label: string
  /** Which of the phases it is, 0 before the first; both or none. */
  position?: number
  total?: number
  /** Absent: a word of a later pipeline. */
  state?: 'recorded' | 'at-gate' | 'blocked' | 'stopped' | 'done' | 'abandoned'
  /** The question with no recorded answer. No proof that anyone asked it. */
  gate?: 'clarify' | 'implementer' | 'review' | 'commit' | 'push' | 'release'
  /** Questions that wait for the run's next stop. */
  pending?: number
}

/** A card and whether this session is the one it names, as last read. */
export type PipeRun = { card: PipeCard; isOurs: boolean }

export type View = {
  /** The agent whose full tool list is open, or 'main'. */
  expanded: string
  /** True: DONE shows every agent, not only the newest few. */
  isDoneAll?: boolean
  isBandHidden: boolean
  /** The folded parts a person opened, by name: `context` on every surface, the rest on the desktop. `-asks`, `-messages`: one that opens by itself, closed by them (hooks/sections.ts). Absent: this session chose none, and what the last one left open holds. */
  sections?: string[]
  /** Desktop: every open helper shows, not only the first few. */
  isHelpersAll?: boolean
  /** Desktop: every message shows, not only the newest few. */
  isMessagesAll?: boolean
  /** Which tab of the pane shows. */
  tab?: 'live' | 'timeline' | 'files'
}

/** What a Client last said of the surface it is drawn on. Absent: that engine does not say. */
export type Told = {
  /** The pane's life there when it was said. */
  turn: string
  /** Less motion is asked for: Claude Code's setting, or the app's or the computer's own. */
  isReduced?: boolean
  isFocused?: boolean
}

declare module 'claude-code' {
  interface PluginState {
    'mission-control': {
      agents: AgentRun[]
      main: MainLoop
      files: FileTouch[]
      usage: Usage
      view: View
      tick: number
      /** How many loops wait on the person, written only when it changes. */
      waitN: number
      /** Agents spawned so far: the next one's color. */
      seq: number
      /** Usage samples for the cost graph, burn rate and run-out forecast. */
      hist: Sample[]
      /** Main-context compactions this session, newest last. */
      compactions: Compaction[]
      /** The person's requests this session, ticked by the main loop. */
      asks: Ask[]
      /** Step histories: 'main' for the todo list, else an agent id. */
      tracks: Record<string, StepTrack>
      /** The commentator: on or off, and its last lines. */
      talkOn: boolean
      talk: TalkLine[]
      /** Agent-to-agent messages. */
      msgs: Msg[]
      /** The last tool-count milestone a toast announced (every 50). */
      milestone: number
      /** The pipeline's card of this folder; null when there is none to show. */
      pipe: PipeRun | null
      /** This folder sets up a team and the team plugin is on (hooks/team.ts). */
      team: boolean
      /** What says whether anything may move: Claude Code's own setting, and the last word of each surface. */
      motion: { isLess: boolean; told: Record<string, Told> }
      /** A batch of helpers ended while main worked: main's next answer plays "done". */
      doneOwed: boolean
    }
  }
}
