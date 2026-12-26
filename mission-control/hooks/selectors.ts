// What the pane, the band and the working row say, worked out once from the
// state. A drawing takes its facts from here and keeps to itself how they look:
// its layout, colors, cuts, bars and keys. So two drawings cannot tell two
// truths of one session.
//
// Pure: no engine, no clock (`now` is handed in), no color, no width.
//
// A hook hands in what it has read itself. An atom read in a drawing hook draws
// that hook again at its every write, so nothing here asks for more than the
// drawing needs: the working row calls the parts it shows, the band has `bandOf`,
// and only the pane, which reads everything, calls `paneOf`.

import type { AgentRun, Ask, ContextPart, FileTouch, Held, MainLoop, PipeRun, RunStatus, Sample, StepTrack, ToolRow, Usage } from '../types'

import type { Cost } from './cost'
import { etaOf, etaPart, isTodoPlan } from './eta'
import { shortNames } from './fit'
import { burnPerHour, runOut } from './forecast'
import { fmtAge, fmtTokens, modelName, shortTool } from './format'
import { crewWords, isOpen, shownOf } from './held'
import type { Shown } from './held'
import { bareName } from './plugins'
import type { State } from './robots'
import { lookOf, roleById, TIRED_PCT } from './roles'
import type { Role } from './roles'
import { batchesOf } from './summary'
import type { Batch } from './summary'

// --- states

// A dialog the person answers at once is not worth a flash of "needs you".
const WAIT_SHOWN_MS = 1500

/** Which robot state an agent shows. */
export function stateOf(a: { status: RunStatus; held?: Held; waitSince?: number; tools: readonly ToolRow[] }, now: number): State {
  // A permission it needs comes before the engine's word: only the person can end that wait.
  if (a.status === 'running' && a.waitSince !== undefined && now - a.waitSince > WAIT_SHOWN_MS) return 'wait'
  const shown = shownOf(a)
  if (shown === 'done' || shown === 'failed') return shown
  // Held or resting: the robot sits, and the row says why.
  if (shown !== 'running') return 'idle'
  const last = a.tools[a.tools.length - 1]
  // Between tool calls the model is thinking.
  return !last || last.status !== 'run' ? 'think' : 'work'
}

/** The state a count or a row names. One that needs your OK is at work: the drawing has its own words for that wait. */
export const shownNow = (a: AgentRun, now: number): Shown => (stateOf(a, now) === 'wait' ? 'running' : shownOf(a))

/** The main loop's state: the same rules while its turn runs, else at rest. */
export const mainStateOf = (m: MainLoop, now: number): State => (m.isBusy ? stateOf({ status: 'running', waitSince: m.waitSince, tools: m.tools }, now) : 'idle')

// --- the crew

export type Crew = {
  /** Helpers not over: at work, held or resting. The newest first. */
  open: AgentRun[]
  /** Their states, in the same order. */
  states: Shown[]
  /** Helpers that are over, the newest first. */
  finished: AgentRun[]
  /** How many of `finished` ended well, and how many did not. */
  done: number
  failed: number
  /** Helpers that need your OK now. Main is not in it: the band's count, from the clock, has it too. */
  needsOk: number
  /** The newest helper at work. */
  lead?: AgentRun
  /** Work is still on its way. False when the open ones only rest: the next word is the person's. */
  isOn: boolean
}

export function crewOf(list: readonly AgentRun[], now: number): Crew {
  const open = list.filter(isOpen).reverse()
  const states = open.map(a => shownNow(a, now))
  const finished = list.filter(a => !isOpen(a)).reverse()
  const done = finished.filter(a => a.status === 'done').length
  return {
    open,
    states,
    finished,
    done,
    failed: finished.length - done,
    needsOk: list.filter(a => stateOf(a, now) === 'wait').length,
    lead: open.find((_, i) => states[i] === 'running'),
    isOn: states.some(s => s !== 'idle'),
  }
}

// --- who waits for the person

/** One loop that asked for a permission and still waits. */
export type Need = {
  /** 'main' or a helper's id. */
  owner: string
  name: string
  /** The tool it asked for. */
  tool?: string
  since: number
}

/** Main and the helpers whose robot shows a wait for you, the longest wait first. */
export function needsOf(m: MainLoop, list: readonly AgentRun[], now: number): Need[] {
  const needs = list.filter(a => stateOf(a, now) === 'wait').map(a => ({ owner: a.id, name: a.description || a.type, tool: a.waitTool, since: a.waitSince ?? now }))
  if (mainStateOf(m, now) === 'wait') needs.unshift({ owner: 'main', name: 'Main', tool: m.waitTool, since: m.waitSince ?? now })
  return needs.sort((x, y) => x.since - y.since)
}

// Measured on 2.1.311 and 2.1.358: a question and a plan come through the same
// event as a permission, under the names of their tools.
const ASKED: Record<string, string> = { AskUserQuestion: 'a question', ExitPlanMode: 'a plan' }

/** What such a tool asks of you; undefined for one that needs your permission. */
export const askedBy = (tool?: string): string | undefined => (tool && Object.hasOwn(ASKED, tool) ? ASKED[tool] : undefined)

/** What is asked of you, after "needs you": `OK for Bash`, `a question`, `a plan`. */
export const needText = (tool?: string): string => (tool ? askedBy(tool) ?? `OK for ${shortTool(tool)}` : 'your OK')

// --- main

/** The plan main follows, as `done` of `total`. */
export type Plan = {
  done: number
  /** 0 when a step report named none. */
  total: number
  /** What it does now, in its own words. */
  note?: string
  /** The steps' names, when it named them; a todo list is counted, not named. */
  steps: readonly string[]
  /** The helpers main started for the step it stands at. */
  crew?: { done: number; total: number }
}

export type MainView = {
  state: State
  /** The robot's look: the state, or a mood over it. */
  look: State
  /** The call that runs now. */
  call?: ToolRow
  error?: ToolRow
  plan?: Plan
  eta?: string
}

/** The main loop's step track: its todo list's while that is the plan (isTodoPlan), else its step reports'. */
export const mainTrackOf = (m: { todos?: readonly { status: string }[]; progress?: { total?: number } }, tracks: Record<string, StepTrack>): StepTrack | undefined =>
  isTodoPlan(m.todos ?? [], m.progress) ? tracks['main:todos'] : tracks.main

/** The last call where it failed. One an ended turn stopped is no error. */
export function lastErrorOf(tools: readonly ToolRow[]): ToolRow | undefined {
  const last = tools[tools.length - 1]
  return last?.status === 'err' && last.error && last.error !== 'stopped' ? last : undefined
}

function planOf(m: MainLoop, list: readonly AgentRun[]): Plan | undefined {
  const todos = m.todos ?? []
  // The todo list is the plan while a todo is open; a finished one gives way to the step plan.
  if (isTodoPlan(todos, m.progress)) {
    const now = todos.find(x => x.status === 'in_progress')
    return { done: todos.filter(x => x.status === 'completed').length, total: todos.length, note: now && (now.activeForm ?? now.content), steps: [] }
  }
  const p = m.progress
  if (!p) return undefined
  const total = p.total ?? 0
  const done = Math.min(p.done, total)
  const steps = p.steps ?? []
  // Helpers the main loop started since its current step began work for that step.
  const since = p.since
  const crew = since !== undefined && done < total ? list.filter(a => !a.parentId && a.startedAt >= since) : []
  return {
    done,
    total,
    note: (p.note ?? steps[done]) || undefined,
    steps,
    ...(crew.length ? { crew: { done: crew.filter(a => !isOpen(a)).length, total: crew.length } } : {}),
  }
}

export function mainOf(m: MainLoop, u: Pick<Usage, 'ctxPercent' | 'ctxTokens' | 'room'>, list: readonly AgentRun[], tracks: Record<string, StepTrack>, now: number): MainView {
  const state = mainStateOf(m, now)
  return {
    state,
    look: lookOf(state, { ctxPct: contextOf(u).fill, waitSince: m.waitSince, tools: m.tools }, now),
    call: state === 'work' ? m.tools[m.tools.length - 1] : undefined,
    error: lastErrorOf(m.tools),
    plan: planOf(m, list),
    eta: etaPart(etaOf(mainTrackOf(m, tracks), now)),
  }
}

// --- one helper

export type HelperView = {
  state: State
  shown: Shown
  look: State
  name: string
  role?: Role
  /** Its role, or its type where it has none. */
  kind: string
  /** Whose its type is; the type is then without the plugin's name. */
  plugin?: string
  /** `opus 5.5 · high`. */
  model: string
  /** The type of the helper that started it. */
  parent?: string
  /** Absent before its first answer, and where its window is not known. */
  ctxPercent?: number
  error?: ToolRow
  /** What it says of its step. */
  note?: string
  /** Only while it works: nobody knows how long a wait takes. */
  eta?: string
}

/** A model and its effort: `opus 5.5 · high`. */
export const modelText = (a: { model: string; effort?: string }): string => [modelName(a.model).toLowerCase(), a.effort].filter(Boolean).join(' · ')

export function helperOf(a: AgentRun, list: readonly AgentRun[], track: StepTrack | undefined, now: number): HelperView {
  const state = stateOf(a, now)
  const shown = shownNow(a, now)
  const ctxPercent = a.ctxWindow && a.ctxTokens ? Math.round((a.ctxTokens / a.ctxWindow) * 100) : undefined
  const role = roleById(a.role)
  const p = a.progress
  const type = bareName(a.type, a.plugin)
  const parent = list.find(x => x.id === a.parentId)
  return {
    state,
    shown,
    look: lookOf(state, { ctxPct: ctxPercent, waitSince: a.waitSince, tools: a.tools }, now),
    name: a.description || type,
    role,
    kind: role?.id ?? type,
    plugin: a.plugin,
    model: modelText(a),
    parent: parent && bareName(parent.type, parent.plugin),
    ctxPercent,
    error: lastErrorOf(a.tools),
    note: (p?.note ?? p?.steps?.[p.done]) || undefined,
    eta: shown === 'running' ? etaPart(etaOf(track, now)) : undefined,
  }
}

// --- batches and names

/** The last batch of two or more; with `isEnded`, the last such that is over. */
export const lastBatchOf = (batches: readonly Batch[], isEnded = false): Batch | undefined =>
  [...batches].reverse().find(b => b.ids.length >= 2 && (!isEnded || Boolean(b.endedAt)))

/**
 * How an owner of a call or a file is named: helpers that ran together by what
 * tells them apart ("bin", "mods" for "Summarize bin folder"...). An owner is
 * 'main' or a helper's id; state from 0.3.0 holds the helper's type.
 */
export function ownerNames(list: readonly AgentRun[], batches: readonly Batch[]): (owner: string) => string {
  const names = shortNames(batches.map(b => b.ids.map(id => list.find(a => a.id === id)).filter((a): a is AgentRun => a !== undefined)))
  return owner => (owner === 'main' || owner === '' ? owner : (names.get(owner) ?? owner))
}

// --- requests

export type Asks = {
  /** Open, a partly done one too. */
  open: Ask[]
  /** Open ones that main's turn left behind, with no helper at work on them. */
  late: Ask[]
  newestClosed?: Ask
  /** How many closed before it. */
  earlierClosed: number
  done: number
  answered: number
}

export function asksOf(list: readonly Ask[], m: { isBusy: boolean; turnEndedAt?: number }, crew: readonly { status: RunStatus }[]): Asks {
  const isOpenAsk = (x: Ask) => x.status === 'open' || x.status === 'partial'
  const open = list.filter(isOpenAsk)
  const closed = list.filter(x => !isOpenAsk(x))
  // `status`, not the state shown: an idle helper may wait for good.
  const isResting = !m.isBusy && !crew.some(a => a.status === 'running')
  return {
    open,
    late: isResting ? open.filter(x => (m.turnEndedAt ?? 0) > x.at) : [],
    // Latest closed; on a tie, the later in the list.
    newestClosed: closed.reduce<Ask | undefined>((best, x) => (!best || (x.doneAt ?? x.at) >= (best.doneAt ?? best.at) ? x : best), undefined),
    earlierClosed: Math.max(0, closed.length - 1),
    done: list.filter(x => x.status === 'done').length,
    answered: list.filter(x => x.status === 'answered').length,
  }
}

// --- the main conversation's context

export type ContextView = {
  /** Of the window the engine goes by, as `/context` counts. Absent until an answer tells. */
  percent?: number
  tokens?: number
  window?: number
  /** The count at which the engine compacts by itself. */
  compactsAt?: number
  /** False only where the engine says that it does not compact by itself. */
  isAuto?: boolean
  /** The tokens that still fit before that; never below 0. */
  left?: number
  /** Where that count stands on the bar, in percent. */
  mark?: number
  /** In percent of what fits before that, else of the window: what the colors and the tired robot go by. */
  fill?: number
  parts: readonly ContextPart[]
}

export function contextOf(u: Pick<Usage, 'ctxPercent' | 'ctxTokens' | 'room'>): ContextView {
  const { ctxTokens: tokens, room } = u
  if (!room) return { percent: u.ctxPercent, tokens, fill: u.ctxPercent, parts: [] }
  const { window, compactsAt, isAuto, parts } = room
  const of = (whole: number) => (tokens === undefined ? undefined : Math.round((tokens / whole) * 100))
  return {
    percent: of(window),
    tokens,
    window,
    compactsAt,
    isAuto,
    left: tokens === undefined || compactsAt === undefined ? undefined : Math.max(0, compactsAt - tokens),
    mark: compactsAt === undefined ? undefined : Math.round((compactsAt / window) * 100),
    fill: of(compactsAt ?? window),
    parts,
  }
}

/** When it compacts, in words; '' where the engine does not say. */
export function roomText({ compactsAt, isAuto, left }: ContextView): string {
  if (isAuto === false) return 'auto-compact is off'
  if (compactsAt === undefined) return ''
  if (left === undefined) return `compacts at ${fmtTokens(compactsAt)} tokens`
  return left ? `compacts in ${fmtTokens(left)} tokens` : 'compaction is due'
}

/** Near its end the band says how much is left: the percentage of the window would not tell. */
export const nearText = ({ fill = 0, left }: ContextView): string => (fill >= TIRED_PCT && left !== undefined ? (left ? `compacts in ${fmtTokens(left)}` : 'compaction is due') : '')

/** The lines the opened part ends with: the count itself, and what kind of figures these are. */
export const partsText = ({ compactsAt, window = 0 }: ContextView): string[] => [
  compactsAt === undefined ? `of ${fmtTokens(window)} tokens` : `compacts at ${fmtTokens(compactsAt)} of ${fmtTokens(window)}`,
  'each is an estimate',
]

// --- limits and spend

/** A usage limit; `outMs` only where it runs out before its reset, at this pace. */
export type Limit = { percent: number; reset?: string; outMs?: number }

export type Limits = {
  /** Dollars an hour; absent where the samples do not tell. */
  burn?: Cost
  /** The burn is worth a figure: a cent an hour or more. */
  isSpending: boolean
  fiveHour?: Limit
  sevenDay?: Limit
}

export function limitsOf(u: Usage, samples: Sample[], now: number): Limits {
  const usd = burnPerHour(samples, now)
  const limit = (kind: 'fiveHour' | 'sevenDay', reset: string | undefined): Limit | undefined => {
    const percent = u[kind]
    if (percent === undefined) return undefined
    const out = runOut(samples, now, kind, reset)
    return { percent, reset, outMs: out?.beforeReset ? out.etaMs : undefined }
  }
  return {
    burn: usd === undefined ? undefined : { usd, isGuess: u.cost?.isGuess },
    isSpending: usd !== undefined && usd >= 0.01,
    fiveHour: limit('fiveHour', u.fiveReset),
    sevenDay: limit('sevenDay', u.sevenReset),
  }
}

// --- activity

/** The engine's own plumbing: never a tool row. */
export const HIDDEN_TOOLS = /^SubagentHandback$/

/** `owner` is 'main' or a helper's id. */
export type OwnedCall = ToolRow & { owner: string; isSub: boolean }

/** The calls of main and of every helper in one list, by their start; main's first where two began at once. */
export const activityOf = (m: MainLoop, list: readonly AgentRun[]): OwnedCall[] =>
  [
    ...m.tools.map(r => ({ ...r, owner: 'main', isSub: false })),
    ...list.flatMap(a => a.tools.map(r => ({ ...r, owner: a.id, isSub: true }))),
  ]
    .filter(r => !HIDDEN_TOOLS.test(r.tool))
    .sort((x, y) => (x.startedAt ?? 0) - (y.startedAt ?? 0))

// --- the pipeline's run

/** `ask`: a question of the phase has no recorded answer. No drawing says "needs you" for it. */
export type PipeTone = 'plain' | 'ask' | 'bad'

export type PipeView = {
  feature: string
  /** Where the run stood when its card was written: `stopped at commit`. */
  now: string
  tone: PipeTone
  /** `phase 15 of 20`: a place, never how much is done. */
  place?: string
  /** `5m ago`: a session that crashed leaves its last card, so no drawing goes without it. */
  age: string
  waits?: string
  /** `another session`, where the card names one that is not this. */
  whose?: string
  /** This session holds the run: it gets a card, any other run two rows. */
  isOurs: boolean
}

// A run that is over is news for an hour. Two clocks may differ by a minute.
const PIPE_OVER_MS = 60 * 60_000
const PIPE_SKEW_MS = 60_000

/** How old the card is, after "updated". A time ahead of the clock tells nothing, and would stay "now" until then. */
export const pipeAge = (at: number, now: number): string => {
  if (at - now > PIPE_SKEW_MS) return 'at an unknown time'
  // A run may lie stopped for days: "72h ago" is hard to read.
  const days = Math.floor((now - at) / (24 * 60 * 60_000))
  const age = days > 1 ? `${days}d` : fmtAge(now - at)
  return age === 'now' ? 'just now' : `${age} ago`
}

export function pipeOf(run: PipeRun | null, now: number): PipeView | undefined {
  if (!run) return undefined
  const { card, isOurs } = run
  const { state, label, position, total, pending, gate: open } = card
  const isOver = state === 'done' || state === 'abandoned'
  if (isOver && (now - card.at >= PIPE_OVER_MS || card.at - now > PIPE_SKEW_MS)) return undefined
  const isAsked = open !== undefined && !isOver && state !== 'stopped'
  const stands =
    state === 'done' ? 'done'
    : state === 'abandoned' ? `ended at ${label}`
    : state === 'stopped' ? `stopped at ${label}`
    : state === 'blocked' ? `${label}, rejected by a hook`
    : !isAsked ? label
    : open === label ? `${label}, no answer yet`
    // G asks twice, and its label is the first question's word.
    : `no answer yet: ${open}`
  return {
    feature: card.feature,
    now: stands,
    tone: state === 'blocked' ? 'bad' : isAsked ? 'ask' : 'plain',
    place: position && total && !isOver ? `phase ${position} of ${total}` : undefined,
    age: pipeAge(card.at, now),
    waits: pending && !isOver ? `${pending} question${pending === 1 ? ' waits' : 's wait'} for the next stop` : undefined,
    whose: card.session && !isOurs ? 'another session' : undefined,
    isOurs,
  }
}

/** The second of the two rows of a run that gets no card. The first has its name and its age. */
export const pipeRow = (p: PipeView): string => [p.whose, p.now].filter(Boolean).join(' · ')

// --- the band above the prompt

export type BandView = {
  crew: Crew
  /** Who needs you, and only while the engine says that the session waits. */
  needs: Need[]
  /**
   * What the line says of the helpers: the open ones by state, else `all done`
   * where nothing is left, not even main's turn, else `helpers ended`.
   */
  status: string
  /** The open helpers but those in `needs`, by state; '' when there is none. */
  others: string
  /** Requests main's turn left behind. */
  late: number
  context: ContextView
  limits: Limits
  /** The last batch, once no work is on its way. */
  last?: Batch
}

/**
 * The band is drawn beside the question itself, or in its place: a wait it names
 * after your answer is a false alarm for as long as the approved call runs. So
 * it names one only while `isTold`: the engine says that the session waits.
 */
export function bandOf(s: { main: MainLoop; agents: readonly AgentRun[]; asks: readonly Ask[]; usage: Usage; samples: Sample[]; isTold: boolean }, now: number): BandView {
  const crew = crewOf(s.agents, now)
  const needs = s.isTold ? needsOf(s.main, s.agents, now) : []
  const { open, late } = asksOf(s.asks, s.main, s.agents)
  const isAllDone = !s.main.isBusy && crew.failed === 0 && open.length === 0
  return {
    crew,
    needs,
    status: crewWords(crew.states) || (isAllDone ? 'all done' : 'helpers ended'),
    others: crewWords(crew.states.filter((_, i) => !needs.some(n => n.owner === crew.open[i]?.id))),
    late: late.length,
    context: contextOf(s.usage),
    limits: limitsOf(s.usage, s.samples, now),
    last: crew.isOn ? undefined : lastBatchOf(batchesOf(s.agents, now), true),
  }
}

/**
 * Who needs you, as one line; a name of '' is left out. Two or more are a number
 * alone: one of them may be answered already, and the engine does not say which.
 */
export function needLine(needs: readonly Need[]): string {
  const [first] = needs
  if (!first) return ''
  return needs.length > 1 ? `${needs.length} need you` : `${first.name ? `${first.name} ` : ''}needs you · ${needText(first.tool)}`
}

/** `2 requests open`: the ones left behind. */
export const lateText = (n: number): string => (n ? `${n} request${n === 1 ? '' : 's'} open` : '')

// --- the whole pane

export type PaneIn = {
  main: MainLoop
  agents: AgentRun[]
  files: readonly FileTouch[]
  usage: Usage
  samples: Sample[]
  asks: readonly Ask[]
  tracks: Record<string, StepTrack>
  pipe?: PipeRun | null
  team?: boolean
}

export type PaneView = {
  isWorking: boolean
  /** Who waits for the person, the longest wait first. */
  needs: Need[]
  crew: Crew
  main: MainView
  asks: Asks
  context: ContextView
  limits: Limits
  /** The last batch, over or not. */
  batch?: Batch
  nameOf: (owner: string) => string
  activity: OwnedCall[]
  files: { edited: number; read: number }
  /** The pipeline's run in this folder, when one left a card worth showing. */
  pipe?: PipeView
  /** This folder sets up a team, and the team plugin is there to say where it stands. */
  team: boolean
}

export function paneOf(s: PaneIn, now: number): PaneView {
  const crew = crewOf(s.agents, now)
  const batches = batchesOf(s.agents, now)
  return {
    isWorking: s.main.isBusy || crew.lead !== undefined,
    needs: needsOf(s.main, s.agents, now),
    crew,
    main: mainOf(s.main, s.usage, s.agents, s.tracks, now),
    asks: asksOf(s.asks, s.main, s.agents),
    context: contextOf(s.usage),
    limits: limitsOf(s.usage, s.samples, now),
    batch: lastBatchOf(batches),
    nameOf: ownerNames(s.agents, batches),
    activity: activityOf(s.main, s.agents),
    files: { edited: s.files.filter(f => f.kind === 'edit').length, read: s.files.filter(f => f.kind === 'read').length },
    pipe: pipeOf(s.pipe ?? null, now),
    team: s.team === true,
  }
}
