import { atom, read, update } from 'claude-code'
import type { AgentInfo, EngineInterface, Register, RenderChildren } from 'claude-code'

import type { AgentRun, Ask, Compaction, ContextRoom, FileTouch, Held, MainLoop, PipeRun, RunStatus, SkillRun, Todo, ToolRow, Usage, View } from '../types'

import { costFrom, fmtCost, sameCost } from './cost'
import type { Cost } from './cost'
import { costSpark, dropCosts, fmtEta, pushSample } from './forecast'
import { desktopBand } from './desktop-band'
import { desktopPane } from './desktop-pane'
import { applyStep, parseStep, stepToolArgs, stepToolFullName, withHint } from './progress'
import { batchesOf, receipt, timeline } from './summary'
import { addAsk, applyAskCall, ASK_TOOL_FULL, askToolArgs, composeContext, composePlanLine, composePlanRule, composeSection, fromPerson, markAnswered, parseAskCall, shownAsk, takeBack } from './asks'
import { cellsOf, cutCells, planParts, wrapWords } from './fit'
import { roleOf, sayOf, shadeOf, TIRED_PCT } from './roles'
import type { PlanTone } from './fit'
import { isLongTurn, isNeedsYou, platformOf, playersFor, SOUND_ASSETS } from './chime'
import type { Platform, SoundKind } from './chime'
import { batchEnded, isNewPlan, pruneTracks, restartSteps, rollCall, todoCount, trackSteps, workingRow } from './eta'
import { normPath, pathKey, treeLines } from './filetree'
import { fmtAge, fmtReset, fmtTime, fmtTokens, shortTool } from './format'
import { crewWords, HELD_WORD, heldOf, isOpen, shownOf } from './held'
import type { Shown } from './held'
import { callLabel, cleanName, fromPlugin, pluginOf, skillRun } from './plugins'
import { CARD_BYTES, CARD_PATH, parseCard } from './cards'
import { hasTeam, isTeamStatus, LATE_MS, TEAM_BYTES, TEAM_PATH, TEAM_SAYS, TEAM_STATUS } from './team'
import { pressed } from './sections'
import { arcs, commentLine, commentRequest, msgOf, pushMsg, pushTalk, turnDigest } from './talk'
import type { Digest } from './talk'
import { askedBy, bandOf, helperOf, HIDDEN_TOOLS, lateText, mainTrackOf, modelText, nearText, needLine, needsOf, needText, paneOf, partsText, pipeAge, pipeRow, roomText, shownNow, stateOf } from './selectors'
import type { Limit, PipeTone } from './selectors'
import { activityRows, kindCounts, squares } from './timeline'

import { clipOf, frameAt, spinClip } from './anim'
import { mayMove, mustRest, toldOf } from './motion'
import { tintHex } from './robots'
import type { State, Tint } from './robots'

const agents = atom({ plugin: 'mission-control', key: 'agents' } as const, [])
const main = atom({ plugin: 'mission-control', key: 'main' } as const, {
  isBusy: false,
  turnStartedAt: 0,
  toolCount: 0,
  tools: [],
  todos: [],
})
const files = atom({ plugin: 'mission-control', key: 'files' } as const, [])
const usage = atom({ plugin: 'mission-control', key: 'usage' } as const, {
  startedAt: 0,
})
const view = atom({ plugin: 'mission-control', key: 'view' } as const, {
  expanded: '',
  isBandHidden: false,
})
const tick = atom({ plugin: 'mission-control', key: 'tick' } as const, 0)
const seq = atom({ plugin: 'mission-control', key: 'seq' } as const, 0)
// How many wait for you while the engine says that the session waits; else 0.
const waitN = atom({ plugin: 'mission-control', key: 'waitN' } as const, 0)
const hist = atom({ plugin: 'mission-control', key: 'hist' } as const, [])
const compactions = atom({ plugin: 'mission-control', key: 'compactions' } as const, [])
const asks = atom({ plugin: 'mission-control', key: 'asks' } as const, [])
const tracks = atom({ plugin: 'mission-control', key: 'tracks' } as const, {})
const talkOn = atom({ plugin: 'mission-control', key: 'talkOn' } as const, false)
const talk = atom({ plugin: 'mission-control', key: 'talk' } as const, [])
const msgs = atom({ plugin: 'mission-control', key: 'msgs' } as const, [])
const milestone = atom({ plugin: 'mission-control', key: 'milestone' } as const, 0)
const doneOwed = atom({ plugin: 'mission-control', key: 'doneOwed' } as const, false)
const pipe = atom({ plugin: 'mission-control', key: 'pipe' } as const, null)
const team = atom({ plugin: 'mission-control', key: 'team' } as const, false)
const motion = atom({ plugin: 'mission-control', key: 'motion' } as const, { isLess: false, told: {} })

const PLUGIN = 'mission-control'
const PANE = 'mission-control'
// The tool a subagent calls to report its own progress.
const STEP = stepToolFullName(PLUGIN)
const STEP_MATCH = /^mcp__mission-control__step$/
const ASK_MATCH = /^mcp__mission-control__ask$/
// Running helpers drawn as full cards; the rest fold to one line.
const FULL_CARDS = 6
// Agents whose tools are an allowlist never see the step tool: no hint for them.
const NO_HINT = /^(statusline-setup|claude-code-guide|impeccable:|codex:)/
const TITLE = 'Mission Control'
const WIDTH = 56
// Under this many rows a terminal pane has no room for a second card before the helpers.
const SHORT_ROWS = 24
const KEEP_TOOLS = 40
const KEEP_FILES = 30
const KEEP_AGENTS = 60
// With nothing running, the clock reads usage every 30 beats (30 s), not every 5.
const IDLE_USAGE_BEATS = 30
// The robot column: 7 cells of robot and a gap of 2.
const ROBOT_W = 9
// Cells the band gives the name of who needs you, at most and at least: with
// fewer it goes, so "needs you" stays whole.
const NEED_NAME = 24
const NEED_NAME_LEAST = 4

// --- palette: status is ok/warn/bad only, identity is agent colors only,
// money is money only, time and pace are pace only; the rest is grey

const C = {
  fg: '#e6e9f2',
  fg2: '#a9b1d6',
  muted: '#737a94',
  faint: '#4a4f63',
  frame: '#5a5f73',
  brand: '#b48cff',
  run: '#4fd6e8',
  ok: '#5fd38d',
  warn: '#f5c542',
  bad: '#ff6b6b',
  money: '#e5c07b',
  moneyDim: '#8f7a4e',
  pace: '#6ea8ff',
  edit: '#ff9f43',
  ink: '#1a1b26',
  // Older names, kept for the hooks above the drawing.
  main: '#b48cff',
  done: '#5fd38d',
  fail: '#ff6b6b',
  gold: '#f5c542',
  meta: '#a9b1d6',
}

const ctxColor = (pct: number): string => (pct >= 85 ? C.bad : pct >= 60 ? C.warn : C.ok)

// Each new agent takes the next color, so two of one type still differ.
const AGENT_COLORS = ['#4fd6e8', '#8ab4ff', '#f78fb3', '#7ee0c3', '#c3a6ff', '#9ee86f', '#ffb3c7']

const hash = (s: string): number => [...s].reduce((h, ch) => (h * 31 + ch.charCodeAt(0)) | 0, 7) >>> 0

const SPIN = ['⠋', '⠙', '⠹', '⠸', '⠼', '⠴', '⠦', '⠧', '⠇', '⠏']
const SPARK = ['▁', '▂', '▃', '▄', '▅', '▆', '▇']

// --- formatting

const basename = (p: string): string => p.split(/[\\/]/).filter(Boolean).pop() ?? p

const field = (e: unknown, k: string): string => {
  const v = (e as Record<string, unknown>)[k]
  return typeof v === 'string' ? v : ''
}

const firstLine = (s: string, max = 60): string => (s.split('\n').find(l => l.trim()) ?? '').trim().slice(0, max)

function labelOf(e: unknown, tool: string): string {
  const path = field(e, 'file_path') || field(e, 'notebook_path')
  if (path) return basename(path)
  if (tool === 'Bash' || tool === 'PowerShell') return firstLine(field(e, 'command'))
  if (tool === 'Grep' || tool === 'Glob') return field(e, 'pattern')
  if (tool === 'Agent') return field(e, 'description')
  if (tool === 'WebFetch') return field(e, 'url')
  if (tool === 'WebSearch') return field(e, 'query')
  if (tool === 'Skill') return firstLine(field(e, 'skill'))
  return ''
}

const bar = (pct: number, width: number, full = '━', empty = '╍'): string => {
  const n = Math.round((width * Math.min(100, Math.max(0, pct))) / 100)
  return full.repeat(n) + empty.repeat(Math.max(0, width - n))
}

const spark = (values: number[], width: number, top = 100): string => {
  const cells = values.slice(-width).map(v => SPARK[Math.min(SPARK.length - 1, Math.floor((v / top) * SPARK.length))])
  return cells.join('').padEnd(width, ' ')
}

// --- state helpers

// Bookkeeping must never stop a tool or an agent: a failed write is dropped.
const safe = async (work: () => Promise<unknown>): Promise<void> => {
  try {
    await work()
  } catch {
    // The pane misses one update; the session goes on.
  }
}

const pushTool = (list: ToolRow[], row: ToolRow): ToolRow[] => [...list, row].slice(-KEEP_TOOLS)

const settleTool = (list: ToolRow[], id: string, isError: boolean, at: number, error?: string, skill?: SkillRun): ToolRow[] =>
  list.map(r => (r.id === id ? { ...r, status: isError ? 'err' : 'ok', endedAt: at, error, ...skill } : r))

// A loop that ended leaves no tool spinning.
const settleAll = (list: ToolRow[], at: number): ToolRow[] =>
  list.map(r => (r.status === 'run' ? { ...r, status: 'err', endedAt: at, error: 'stopped' } : r))

// Open agents stay, held and resting ones too; the oldest finished ones go first.
// A resting helper trimmed away would rejoin at its next call with no spawn
// record, and be taken for a forked skill.
const trimAgents = (list: AgentRun[]): AgentRun[] => {
  let extra = list.length - KEEP_AGENTS
  if (extra <= 0) return list
  return list.filter(a => {
    if (extra > 0 && !isOpen(a)) {
      extra--
      return false
    }
    return true
  })
}

const sameUsage = (a: Usage, b: Usage): boolean =>
  a.startedAt === b.startedAt &&
  a.ctxPercent === b.ctxPercent &&
  a.ctxTokens === b.ctxTokens &&
  sameCost(a.cost, b.cost) &&
  a.fiveHour === b.fiveHour &&
  a.sevenDay === b.sevenDay &&
  a.fiveReset === b.fiveReset &&
  a.sevenReset === b.sevenReset &&
  JSON.stringify(a.room) === JSON.stringify(b.room)

type Figures = Awaited<ReturnType<EngineInterface['session']['usage']>>

/** What the context is measured against, or nothing where the engine does not say. */
function roomIn({ context: { breakdown: b } }: Figures): ContextRoom | undefined {
  if (!b || !(b.rawMaxTokens > 0)) return undefined
  const { rawMaxTokens: window, isAutoCompactEnabled: isAuto, autoCompactThreshold: at = 0 } = b
  return {
    window,
    isAuto,
    // A count of nothing, or past the window, is none that it could compact at.
    ...(isAuto && at > 0 && at <= window ? { compactsAt: at } : {}),
    parts: b.categories
      .filter(c => c.kind === 'used' && c.tokens > 0)
      .map(({ name, tokens }) => ({ name, tokens }))
      .sort((x, y) => y.tokens - x.tokens),
  }
}

// The figures with the breakdown take the engine up to 70 ms where many tools are
// connected, the plain ones a tenth of it. So what the breakdown said is kept for half a
// minute, or until it cannot hold any more: a new turn, which may be another model's (each
// is a `stretch` of its own, so that a read on its way keeps nothing for it); another
// conversation or window; the first answer after none, which brings the account's own
// count (measured: 967k before it, 367k after); a fill that leapt, or a compaction.
const ROOM_MS = 30_000
let stretch = 0
let kept: { of: string; at: number; tokens: number; room?: ContextRoom } | undefined

/** The engine's figures of one moment, and what the context was last measured against. */
async function figuresNow($: EngineInterface, at: number, own: number): Promise<{ u: Figures; room?: ContextRoom }> {
  const kindOf = ({ startedAt, context: { window, tokens } }: Figures): string => `${own} ${startedAt} ${window} ${tokens === undefined}`
  const u = await $.session.usage()
  const leapt = kept && Math.abs((u.context.tokens ?? 0) - kept.tokens) > (kept.room?.window ?? u.context.window) / 20
  if (!gone && kept?.of === kindOf(u) && at - kept.at < ROOM_MS && !leapt) return { u, room: kept.room }
  let full: Figures | undefined
  let room: ContextRoom | undefined
  try {
    full = await $.session.usage({ breakdown: 'summary' })
    room = roomIn(full)
  } catch {
    // The plain figures do without it.
  }
  // It holds the plain ones too: taken from it, all are of one moment.
  const now = full ?? u
  kept = { of: kindOf(now), at, tokens: now.context.tokens ?? 0, room }
  return { u: now, room }
}

/** Nobody knows how full the context is; what it is measured against stays known. */
const emptied = (u: Usage): Usage => ({ ...u, ctxPercent: undefined, ctxTokens: undefined, room: u.room && { ...u.room, parts: [] } })

// After a compaction, until an answer: nobody knows how full the context is. The engine
// gives the fill from before until the new messages are in; the first read that begins
// after the compaction tells which count that is.
let gone: { isRead: boolean; tokens?: number } | undefined

// One read at a time, or an older one that ends last would put its figures back; asked for
// meanwhile, one more follows. The figures are only drawn, so nothing waits for them.
let isReading = false
let isAsked = false

function refreshUsage($: EngineInterface): void {
  isAsked = true
  if (isReading) return
  isReading = true
  void (async () => {
    while (isAsked) {
      isAsked = false
      await readUsage($)
    }
    isReading = false
  })()
}

async function readUsage($: EngineInterface): Promise<void> {
  try {
    const first = gone?.isRead === false ? gone : undefined
    const at = await $.clock.now()
    const own = stretch
    const { u, room } = await figuresNow($, at, own)
    // A turn began or an answer came meanwhile: these figures are of before it.
    if (own !== stretch) {
      isAsked = true
      return
    }
    const rate = (kind: string) => u.rateLimits.find(r => r.kind === kind)
    const next: Usage = {
      startedAt: u.startedAt,
      ctxPercent: u.context.percent === undefined ? undefined : Math.round(u.context.percent),
      ctxTokens: u.context.tokens,
      room,
      cost: costFrom(u.cost),
      fiveHour: rate('five_hour')?.percentUsed,
      sevenDay: rate('seven_day')?.percentUsed,
      fiveReset: rate('five_hour')?.resetsAt,
      sevenReset: rate('seven_day')?.resetsAt,
    }
    // /clear starts the session over (d.ts SessionUsage.startedAt): the pane may open itself again.
    if (usageStartedAt !== 0 && u.startedAt !== usageStartedAt) autoOpened = false
    usageStartedAt = u.startedAt
    const sample = { at, costUsd: next.cost?.usd, fiveHour: next.fiveHour, sevenDay: next.sevenDay }
    // A session that started over counts its cost from zero: the one before is no part of its burn.
    const held = await read($, usage)
    if (held.startedAt !== 0 && held.startedAt !== next.startedAt) {
      await update($, hist, dropCosts)
      await update($, compactions, list => list.filter(c => c.at >= next.startedAt))
    }
    // The read only skips a no-op write; the write folds into what is there by then.
    const prev = await read($, hist)
    if (pushSample(prev, sample) !== prev) await update($, hist, cur => pushSample(cur, sample))
    // Write only a change: each write redraws the pane and the band.
    if (first) Object.assign(first, { isRead: true, tokens: next.ctxTokens })
    if (gone?.isRead && (next.ctxTokens === undefined || next.ctxTokens !== gone.tokens)) gone = undefined
    const told = () => (gone ? emptied(next) : next)
    if (!sameUsage(held, told())) await update($, usage, told)
  } catch {
    // No figures yet: keep the last ones.
  }
}

const isPaneShown = async ($: EngineInterface): Promise<boolean> => {
  const own = (await $.ui.panes()).find(p => p.id === PANE)
  if (!own) {
    isPaneDrawn = false
    turns.clear()
  }
  return own !== undefined && own.isShown && own.isPlaced
}

// The text of a file below the session's own folder, or undefined for whatever
// is no plain file of that size in plain folders. A link could lead out of the
// project, and a pipe could hold the read. A missing one throws.
// `$.session.repo()` would name the wrong folder: in a worktree it gives the
// main checkout (measured on 2.1.311 and 2.1.358).
async function readPlain($: EngineInterface, parts: readonly string[], max: number): Promise<string | undefined> {
  let path = await $.session.root()
  for (const [i, name] of parts.entries()) {
    path = `${path}/${name}`
    const { kind, isLink, size } = await $.fs.stat(path)
    const isLast = i === parts.length - 1
    if (isLink || kind !== (isLast ? 'file' : 'dir') || (isLast && size > max)) return undefined
  }
  return await $.fs.read(path, { length: max + 1 })
}

// The card of the pipeline's run in the session's own folder, or null for a project without one.
async function readPipe($: EngineInterface): Promise<PipeRun | null> {
  try {
    const text = await readPlain($, CARD_PATH, CARD_BYTES)
    const card = text === undefined ? undefined : parseCard(text)
    return card ? { card, isOurs: card.session !== undefined && card.session === (await $.session.id()) } : null
  } catch {
    // Missing, refused or gone meanwhile: no card, rather than the last one, which may be another folder's.
    return null
  }
}

// The age as last drawn: an idle pane is not drawn again by itself, and an old age that stands still is a wrong one.
let pipeAged = ''
let isPipeRead = false
async function refreshPipe($: EngineInterface): Promise<void> {
  // One at a time: a slow read could end after a newer one and put an old card back. The next beat reads again.
  if (isPipeRead) return
  isPipeRead = true
  try {
    await takePipe($)
  } finally {
    isPipeRead = false
  }
}

async function takePipe($: EngineInterface): Promise<void> {
  const next = await readPipe($)
  const age = next ? pipeAge(next.card.at, await $.clock.now()) : ''
  const isOld = age !== pipeAged
  pipeAged = age
  if (JSON.stringify(await read($, pipe)) !== JSON.stringify(next)) await update($, pipe, () => next)
  else if (isOld) await update($, tick, t => t + 1)
}

// Whether `/team:status` has something to tell here: this folder sets up a team,
// and the team plugin is on. The file first: most projects have none, and need no list.
async function readTeam($: EngineInterface): Promise<boolean> {
  try {
    const text = await readPlain($, TEAM_PATH, TEAM_BYTES)
    return text !== undefined && hasTeam(text) && (await $.command.list()).some(isTeamStatus)
  } catch {
    return false
  }
}

// The looks run beside each other: one that never ended would keep an old Button.
// What they tell is written one at a time, and one that a newer look overtook tells nothing.
let looks = 0
let told = 0
let telling: Promise<void> = Promise.resolve()
async function refreshTeam($: EngineInterface): Promise<void> {
  const own = ++looks
  const next = await readTeam($)
  telling = telling
    .then(async () => {
      if (own < told) return
      told = own
      if ((await read($, team)) !== next) await update($, team, () => next)
    })
    .catch(() => undefined)
  await telling
}

let isPutting = false
/**
 * Puts `/team:status` in an empty message box, for the person to send. The mod
 * asks only whether the box is empty: what it holds is not kept or shown. After
 * it, never over it: what was typed since the look, or what the app did not tell of, stays.
 * In shell mode (`!`) the box reads as empty and the line runs as a command that
 * is not there; nothing here says that mode for certain.
 */
async function putTeamStatus($: EngineInterface): Promise<void> {
  // Two quick presses would both find the box empty.
  if (isPutting) return
  isPutting = true
  try {
    const from = await $.clock.now()
    const { text } = await $.prompt.read()
    if (text === TEAM_STATUS) return
    if (text !== '') return void $.ui.toast(TEAM_SAYS.occupied)
    if ((await $.clock.now()) - from > LATE_MS) return void $.ui.toast(TEAM_SAYS.check)
    const put = await $.prompt.fill({ text: TEAM_STATUS, mode: 'append' })
    if (!put.isFilled) $.ui.toast(TEAM_SAYS.check)
    // A box that took the text is not empty: '' says that nobody told what it holds.
    else if (put.text !== '' && put.text !== TEAM_STATUS) $.ui.toast(TEAM_SAYS.beside)
  } catch {
    $.ui.toast(TEAM_SAYS.check)
  } finally {
    isPutting = false
  }
}

// The engine's own list settles agents whose end no event of ours saw.
// A helper whose turn ended can still run: `waiting` on its own background
// work, or `idle` until a message starts its next turn. The engine's list says
// so; the pane follows. A forked skill is the exception: the engine lists it
// `idle` once it has returned, but its one task is over, so its idle is its
// end. An end settled here raises no batch-end toast, as no end the list
// settles does; a fork's turn.complete, when the engine fires one, has raised
// it already.
const isLive = (s: RunStatus): boolean => s === 'running' || s === 'idle'
const statusOf = (a: AgentRun, s: string): RunStatus => (a.forked && s === 'idle' ? 'done' : mapStatus(s))
const REVIVE_AFTER_MS = 5_000
const REVIVE_WITHIN_MS = 30 * 60_000
const isRecentDone = (a: AgentRun, at: number): boolean =>
  a.status === 'done' && a.endedAt !== undefined && at - a.endedAt > REVIVE_AFTER_MS && at - a.endedAt < REVIVE_WITHIN_MS

// A helper's cost and window are the engine's or nobody's. 2.1.311 lists
// neither, so what a row leaves out changes nothing here and shows as unknown;
// a price or a window of our own would look like a figure.
const figuresOf = (a: AgentRun, row: AgentInfo | undefined): Pick<AgentRun, 'cost' | 'ctxWindow'> => ({
  cost: costFrom(row?.cost) ?? a.cost,
  ctxWindow: row?.contextWindowSize ?? a.ctxWindow,
})
const hasNewFigures = (a: AgentRun, row: AgentInfo | undefined): boolean => {
  const f = figuresOf(a, row)
  return !sameCost(f.cost, a.cost) || f.ctxWindow !== a.ctxWindow
}

async function listedRow($: EngineInterface, id: string): Promise<AgentInfo | undefined> {
  try {
    return (await $.agent.list()).find(a => a.id === id)
  } catch {
    return undefined
  }
}

async function reconcile($: EngineInterface): Promise<void> {
  const list = await read($, agents)
  const at = await $.clock.now()
  if (!list.some(a => isOpen(a) || isRecentDone(a, at))) return
  const rows = new Map((await $.agent.list()).map(a => [a.id, a]))
  const before = new Map(list.map(a => [a.id, a]))
  const settle = (now: AgentRun): AgentRun => {
    // One that woke or ended while the list was read: the list may speak of the turn before.
    const was = before.get(now.id)
    if (!was || was.startedAt !== now.startedAt || was.endedAt !== now.endedAt) return now
    const row = rows.get(now.id)
    const a = hasNewFigures(now, row) ? { ...now, ...figuresOf(now, row) } : now
    if (a.status === 'failed') return a
    // A helper whose turn ended and that the engine lists no more is over.
    if (!row) return a.status === 'done' ? hold(a, undefined) : a
    const status = statusOf(a, row.status)
    const held = heldOf(a, row.status)
    if (a.status === 'done') {
      if (isRecentDone(a, at) && isLive(status)) return { ...a, status: 'running', held, endedAt: undefined }
      return hold(a, at - (a.endedAt ?? 0) < REVIVE_WITHIN_MS ? held : undefined)
    }
    if (status === a.status) return hold(a, held)
    const isOver = status === 'done' || status === 'failed'
    return {
      ...a,
      status,
      held,
      endReason: row.status === 'killed' ? 'killed' : a.endReason,
      endedAt: isOver ? (a.endedAt ?? at) : undefined,
      tools: isOver ? settleAll(a.tools, at) : a.tools,
      waitSince: isOver ? undefined : a.waitSince,
      waitTool: isOver ? undefined : a.waitTool,
      waitId: isOver ? undefined : a.waitId,
    }
  }
  if (list.every(a => settle(a) === a)) return
  await update($, agents, all => all.map(settle))
}

/** `a` with the engine's word for it; `a` itself where the word is the same. */
const hold = (a: AgentRun, held: Held | undefined): AgentRun => (a.held === held ? a : { ...a, held })

// A turn that answered ends the run for the sounds, the toast and the asks. The
// engine may still hold the helper, for a shell of its own or its next message:
// its list says so at once, and the row shows that and never a DONE in between.
async function holdEnded($: EngineInterface, id: string, endedAt: number): Promise<void> {
  const row = await listedRow($, id)
  if (!row) return
  await update($, agents, list =>
    // Not one that woke since: that word is of the turn before.
    list.map(a => (a.id === id && a.status === 'done' && a.endedAt === endedAt ? hold(a, heldOf(a, row.status)) : a)),
  )
}

// A robot on the list, numbered and shaded as its spawn raised it. One the list
// already holds is replaced by a spawn and kept by a late join.
async function addRun(
  $: EngineInterface,
  s: { id: string; parentId?: string; type: string; plugin?: string; description: string; prompt: string; model: string; isJoin?: boolean; forked?: boolean },
): Promise<void> {
  const at = await $.clock.now()
  // Spawns raised together each get their own number and count their mates
  // in the write itself, so two of one role never share a shade.
  const n = (await update($, seq, v => v + 1)) - 1
  const role = roleOf(s.description, s.type, s.prompt)
  const run: AgentRun = {
    id: s.id,
    parentId: s.parentId,
    type: s.type,
    ...(s.plugin ? { plugin: s.plugin } : {}),
    description: s.description,
    model: s.model,
    color: AGENT_COLORS[n % AGENT_COLORS.length] ?? C.run,
    ...(role ? { role: role.id } : {}),
    status: 'running',
    startedAt: at,
    ctxTokens: 0,
    ctxHist: [],
    toolCount: 0,
    tools: [],
    ...(s.forked ? { forked: true } : {}),
  }
  await update($, agents, list => {
    if (s.isJoin && list.some(a => a.id === run.id)) return list
    const rest = list.filter(a => a.id !== run.id)
    const color = role ? shadeOf(role, rest.filter(a => a.role === role.id).length) : run.color
    return trimAgents([...rest, { ...run, color }])
  })
}

// A wake is a spawn of a helper that is already here, under its own id: its own
// background work ended, or a message came. It is the same robot, and its log,
// its counts and its cost go on. The run is new: its time starts now, and what
// the run before ended with goes. False when no such robot is here.
async function wakeRun($: EngineInterface, id: string, model: string): Promise<boolean> {
  const at = await $.clock.now()
  let isHere = false
  await update($, agents, list => {
    isHere = list.some(a => a.id === id)
    return list.map(a => {
      if (a.id !== id) return a
      const { held: _h, endedAt: _e, endReason: _r, answer: _a, lastStop: _l, waitSince: _s, waitTool: _t, waitId: _i, forked: _f, ...same } = a
      return { ...same, model, status: 'running', startedAt: at, costBefore: a.cost ?? null }
    })
  })
  if (isHere) await update($, tracks, t => restartSteps(t, at, id))
  return isHere
}

// The plugins of the skills read out so far, by the skill's full name.
const skillPlugins = new Map<string, string>()
// The commands under way, by name.
const typing = new Set<string>()
/** The skill a Skill call ran, as its result names it. */
function skillOf(result: unknown): SkillRun | undefined {
  const name = result && typeof result === 'object' ? field(result, 'commandName') : ''
  return name ? skillRun(firstLine(name), skillPlugins.get(name)) : undefined
}

// A loop the engine tracks with no agent.spawn (a forked skill) joins at its
// first event, as `$.agent.list()` gives it. An id no list names (a workflow's
// agent, an engine fork such as compaction) is left out, and asked about again
// only after LOOK_AGAIN_MS, in case the list named it late; a reload forgets
// the misses. Calls at once wait for the one lookup.
const LOOK_AGAIN_MS = 10_000
const unlisted = new Map<string, number>()
const joining = new Map<string, Promise<void>>()
async function join($: EngineInterface, owner: string, model?: string): Promise<void> {
  const pending = joining.get(owner)
  if (pending) return pending
  const work = (async () => {
    const missed = unlisted.get(owner)
    if (missed !== undefined && (await $.clock.now()) - missed < LOOK_AGAIN_MS) return
    if ((await read($, agents)).some(a => a.id === owner)) return
    const info = (await $.agent.list()).find(a => a.id === owner)
    if (!info) {
      unlisted.set(owner, await $.clock.now())
      return
    }
    unlisted.delete(owner)
    const known = model ?? (await read($, main)).model ?? ''
    // A teammate is never a forked skill, even when its spawn record is gone
    // (lost with the pane's state, or trimmed): its idle waits for mail.
    const forked = info.teammateId === undefined
    await addRun($, { id: owner, parentId: info.parentId, type: info.type, description: info.description, prompt: '', model: known, isJoin: true, forked })
  })()
  const settled = safe(() => work).finally(() => joining.delete(owner))
  joining.set(owner, settled)
  return settled
}

const mapStatus = (s: string): RunStatus =>
  s === 'completed' ? 'done' : s === 'failed' || s === 'killed' ? 'failed' : s === 'idle' ? 'idle' : 'running'

async function openPane($: EngineInterface, focus: boolean): Promise<boolean> {
  refreshUsage($)
  await refreshMotion($)
  void safe(() => refreshTeam($))
  await safe(() => refreshPipe($))
  const opened = await $.ui.open({
    id: PANE,
    title: TITLE,
    columns: WIDTH,
    closeOnEscape: true,
    ...(focus ? { focus: true as const } : {}),
  })
  if (!opened.isPlaced) $.ui.toast(`Mission Control waits for room: ${opened.reason}`)
  return opened.isPlaced
}

async function togglePane($: EngineInterface): Promise<boolean> {
  const isOpen = (await $.ui.panes()).some(p => p.id === PANE)
  if (isOpen) {
    await $.ui.close({ id: PANE })
    return false
  }
  await openPane($, true)
  return true
}

// A line's color: tints mark status and main's crown; the rest is the agent's body color.
function lineColor(tint: Tint, body: string, isMain: boolean): string {
  if (tint === 'accent') return isMain ? C.gold : body
  return tintHex(tint, body, body, { ok: C.done, warn: C.gold, bad: C.fail, bg: '#1e1e2e' })
}

let autoOpened = false
// The band saw a fullscreen transcript: the clock opens the pane, never the drawing.
let wantsOpen = false
// The pane was drawn and nobody closed it since: until then an idle clock looks for no pane and no card.
let isPaneDrawn = false
// The session's start as usage last read it: a new value means /clear.
let usageStartedAt = 0
// waitN as last written (-1: not yet): an idle clock skips the read.
let lastWaitN = -1
// The session user's home (drawn as ~ in FILES) and whether paths are Windows'.
let homeDir: string | undefined
let isWindows = false
// When the last batch's toast was shown: the next toast counts only newer helpers.
let lastBatchEndAt = 0

// One cheap Haiku line about the turn, or undefined; never throws: a refused
// request rejects rather than resolving a reason. The request and the line
// are talk.ts's; the call stays here, where the host follows `$`.
async function commentate($: EngineInterface, d: Digest): Promise<string | undefined> {
  const request = commentRequest(d)
  if (!request) return undefined
  try {
    return commentLine(await $.model.complete(request))
  } catch {
    return undefined
  }
}

// A short Windows sound ($.audio plays nothing on a Windows terminal): fire and
// forget, at most one per 10 s, off for good on another system or without powershell.
// When each sound last played: each one at most once per 10 s.
const chimeAt: Record<SoundKind, number> = { done: Number.NEGATIVE_INFINITY, needsYou: Number.NEGATIVE_INFINITY }
let chimePlatform: Platform | undefined
// Linux: the first player that worked, so the next sound tries it first.
let chimePlayer = 0
// The `sounds` option (/config): off, no clip plays. Set at each load; a change reloads the module.
let soundsOn = true
// The `motion` option (/config): off, nothing moves. Set at each load, as the one above.
let motionOn = true
// The pane's present life on each surface. What its Client said in an earlier one
// is no answer to whether anything may move now, so each drawing asks under a new
// name once the pane was closed, minimized or loaded again.
const turns = new Map<string, string>()
let turnN = 0
const turnOf = (surface: string, now: number): string => {
  const turn = turns.get(surface) ?? `${now}-${++turnN}`
  turns.set(surface, turn)
  return turn
}

// Claude Code's own "Reduce motion": 2.1.311 tells it here and nowhere else.
async function refreshMotion($: EngineInterface): Promise<void> {
  await safe(async () => {
    const isLess = (await $.settings.read({ key: 'prefersReducedMotion' })) === true
    if ((await read($, motion)).isLess !== isLess) await update($, motion, m => ({ ...m, isLess }))
  })
}
// The folded parts this person left open, for a session that holds no choice of its
// own: a new one, and one after a /clear, which empties the state and starts no session.
let leftOpen: string[] = []
// The writes of that choice, one after another: a slow one never lands on a later one.
let keeping: Promise<void> = Promise.resolve()

// What the last session kept. Anything but a list of names is no choice: all stay folded,
// and that too is written down, so that a press in another conversation of this process
// (a terminal can hold several) opens nothing here.
async function recallSections($: EngineInterface): Promise<void> {
  await safe(async () => {
    const found: unknown = await $.store.get('sections')
    const kept = Array.isArray(found) && found.every(x => typeof x === 'string') ? found : []
    // A press that came first counts, and so does what a session held before a reload.
    leftOpen = (await update($, view, v => (v.sections ? v : { ...v, sections: kept }))).sections ?? []
  })
}

// Opens a folded part or closes it, by how it showed, and keeps that. A store that refuses loses only the keeping.
async function toggleSection($: EngineInterface, id: string, isOpen: boolean): Promise<void> {
  await safe(async () => {
    const { sections = [] } = await update($, view, v => ({ ...v, sections: pressed(v.sections ?? leftOpen, id, isOpen) }))
    leftOpen = sections
    keeping = keeping.then(() => safe(() => $.store.set('sections', sections)))
    await keeping
  })
}

// One of the mod's own clips, each at most once per 10 s; never throws, never waits.
// A system with no way to play it ('none', or no Linux player) stays quiet.
function playChime($: EngineInterface, at: number, kind: SoundKind = 'done'): void {
  if (!soundsOn || chimePlatform === 'none' || at - chimeAt[kind] < 10_000) return
  chimeAt[kind] = at
  const asset = SOUND_ASSETS[kind]
  void (async () => {
    if (chimePlatform === undefined) {
      const os = await $.env.get('OS')
      const uname =
        os === 'Windows_NT'
          ? undefined
          : await $.process
              .run(['uname', '-s'], { timeoutMs: 3000 })
              .then(r => r.stdout)
              .catch(() => undefined)
      chimePlatform = platformOf(os, uname)
    }
    if (chimePlatform === 'mac') {
      await $.audio.play({ asset })
      return
    }
    const systemRoot = chimePlatform === 'windows' ? await $.env.get('SystemRoot') : undefined
    const players = playersFor(chimePlatform, `${$.plugin.root}/${asset}`, systemRoot)
    for (let k = 0; k < players.length; k++) {
      const i = (chimePlayer + k) % players.length
      const p = players[i]!
      try {
        const r = await $.process.run(p.argv, { timeoutMs: 10_000, ...(p.env ? { env: p.env } : {}) })
        if (r.exitCode === 0) {
          chimePlayer = i
          return
        }
      } catch (err) {
        // A timeout or another plugin's deny skips this one; a missing player tries the next.
        if (!/ENOENT|not found|cannot start/i.test(String(err))) return
      }
    }
    if (chimePlatform === 'linux' || chimePlatform === 'windows') chimePlatform = 'none'
  })().catch(() => undefined)
}

// A reload keeps the session's state in the shape an older version wrote: fill what it lacks.
async function migrate($: EngineInterface): Promise<void> {
  const fixTools = (rows: ToolRow[] | undefined, at: number): ToolRow[] =>
    (rows ?? []).map(r => ({ ...r, startedAt: r.startedAt ?? at }))
  await safe(() =>
    update($, main, m => ({ ...m, todos: m.todos ?? [], tools: fixTools(m.tools, m.turnStartedAt ?? 0) })),
  )
  await safe(() =>
    update($, agents, list =>
      // Up to 0.9.8 a row held `costUsd` and `ctxMax`, worked out from tables of
      // ours, and a fill history over the second: none of it is the engine's.
      list.map(({ costUsd, ctxMax, ...a }: AgentRun & { costUsd?: number; ctxMax?: number }) => ({
        ...a,
        ctxHist: costUsd === undefined && ctxMax === undefined ? (a.ctxHist ?? []) : [],
        color: a.color || C.run,
        tools: fixTools(a.tools, a.startedAt ?? 0),
      })),
    ),
  )
  await safe(() =>
    update($, files, list => list.map(f => ({ ...f, editors: f.editors ?? [], owner: f.owner ?? 'main' }))),
  )
}

export const register: Register = (on, options) => {
  // On unless the person turned it off: an engine that passes no value keeps the sounds.
  soundsOn = options?.sounds !== false
  motionOn = options?.motion !== false
  turns.clear()
  // Claude Code needs the person (a permission, a question): the "ding-dong".
  on('classic.Notification', async ($, e, next) => {
    if (isNeedsYou(e.notification_type)) playChime($, await $.clock.now(), 'needsYou')
    return next(e)
  })

  on('session.start', async ($, e, next) => {
    const started = await next(e)
    // Each registration on its own: one refused loses only itself, never the tools or the clock.
    await safe(() =>
      $.command.register({
        name: 'mission',
        description: 'Show or hide Mission Control: the robots, their tools, context, cost and limits',
      }),
    )
    await safe(() =>
      $.command.register({
        name: 'mission-band',
        description: 'Show the Mission Control band above the prompt again',
      }),
    )
    await migrate($)
    await safe(() => $.tool.register(stepToolArgs))
    await safe(() => $.tool.register(askToolArgs))
    await safe(() =>
      $.command.register({
        name: 'mission-talk',
        description: 'Commentator on/off: one short Haiku line after each turn (uses a little of your plan)',
      }),
    )
    await safe(async () => {
      isWindows = (await $.env.get('OS')) === 'Windows_NT'
      homeDir = (isWindows ? await $.env.get('USERPROFILE') : undefined) || (await $.env.get('HOME')) || undefined
    })
    refreshUsage($)
    await refreshMotion($)
    void recallSections($)

    // Animation ticks only while something works; usage and the agent list every 5 s.
    let beat = 0
    // The dialogs the engine has said the session waits on, each by its owner and start.
    let told = new Set<string>()
    // An answer raises no event that 2.1.311 knows, and a module that names one of
    // the later versions does not load there. So the beat asks what the session
    // does: once it waits no more, the dialogs it waited on are answered, though
    // their calls still run. A dialog it has not told of yet stays. Not in a
    // terminal: one process can hold several conversations there, one that works
    // hides the wait of another, and a wait that goes unseen is worse than a late one.
    // The engine said, at the last look, that the session waits for the person.
    let isWaiting = false
    const endAnswered = async () => {
      isWaiting = false
      if (e.isInteractive !== false) return
      const m = await read($, main)
      const waits = [{ id: 'main', at: m.waitSince }, ...(await read($, agents)).map(a => ({ id: a.id, at: a.waitSince }))]
        .filter(w => w.at !== undefined)
        .map(w => `${w.id} ${w.at}`)
      if (waits.length === 0) return void told.clear()
      const status = (await $.session.info()).state?.status
      isWaiting = status === 'waiting'
      if (isWaiting) told = new Set(waits)
      if (status === undefined || status === 'waiting' || told.size === 0) return
      const answered = told
      told = new Set()
      const unwait = <T extends { waitSince?: number }>(id: string, w: T): T =>
        answered.has(`${id} ${w.waitSince}`) ? { ...w, waitSince: undefined, waitTool: undefined, waitId: undefined } : w
      await update($, main, m => unwait('main', m))
      await update($, agents, list => list.map(a => unwait(a.id, a)))
    }
    // Robots animate on their own (robot-clip.ts); this clock moves the
    // timers once a second, and only while something works and the pane shows.
    $.clock.every(1000, () => {
      void (async () => {
        beat++
        // The pane opens itself once per session, when the band saw a fullscreen transcript.
        if (wantsOpen && !autoOpened) {
          autoOpened = true
          await safe(() => openPane($, false))
        }
        await safe(endAnswered)
        // Before the idle return below: a run goes on in another session while this one rests.
        if (isPaneDrawn && beat % 5 === 0)
          await safe(async () => {
            if (!(await isPaneShown($))) return
            void safe(() => refreshTeam($))
            await refreshPipe($)
          })
        const m = await read($, main)
        const list = await read($, agents)
        const isWorking = m.isBusy || list.some(a => a.status === 'running')
        // Nothing runs, so nothing waits (stateOf): only a parked helper's end is worth a look,
        // and usage now and then, so the limit meters and /clear (usageStartedAt) stay current.
        if (!isWorking && lastWaitN === 0) {
          if (beat % 5 === 0) await safe(() => reconcile($))
          if (beat % IDLE_USAGE_BEATS === 0) {
            refreshUsage($)
            await refreshMotion($)
          }
          return
        }
        const now = await $.clock.now()
        // The band's count: nothing but the waits the engine itself tells of.
        const w = isWaiting ? needsOf(m, list, now).length : 0
        if (w !== lastWaitN) {
          await update($, waitN, () => w)
          lastWaitN = w
        }
        await safe(async () => {
          if (isWorking && (await isPaneShown($))) await update($, tick, t => t + 1)
        })
        if (beat % 5 === 0) {
          refreshUsage($)
          await refreshMotion($)
          await safe(() => reconcile($))
        }
      })().catch(() => undefined)
    })
    return started
  })

  on('command.run', { command: 'mission-band' }, async $ => {
    await update($, view, prev => ({ ...prev, isBandHidden: false }))
    const list = await read($, agents)
    return {
      text: list.length
        ? `Mission Control band shown (${list.length} helpers this session). Its ✕ hides it.`
        : 'Mission Control band is on. It shows once a helper starts.',
    }
  })

  on('command.run', { command: 'mission-talk' }, async ($, e) => {
    const arg = (e.args ?? '').trim()
    const isOn = arg === 'on' ? true : arg === 'off' ? false : !(await read($, talkOn))
    await update($, talkOn, () => isOn)
    return { text: isOn ? 'Commentator on: one Haiku line after each turn.' : 'Commentator off.' }
  })

  // Each request the person types becomes an ask. The live list, this one
  // included, goes beside the prompt for the model alone, and only when the
  // model can call the ask tool. The ask is kept before the prompt goes on, so
  // the id shown is the id stored: an ask the model adds meanwhile takes the
  // next one. A dropped prompt takes its ask back (it leaves none).
  on('prompt.submit', async ($, e, next) => {
    if (!fromPerson(e.origin)) return next(e)
    const at = await $.clock.now()
    let added: string | undefined
    let block: string | undefined
    await safe(async () => {
      // The updater may run again on a version miss: each run sets the id afresh.
      const kept = await update($, asks, list => {
        const r = addAsk(list, e.text, at, e.turnId)
        added = r.id
        return r.list
      })
      const offered = new Set((await $.tool.list()).map(t => t.name))
      // An unfinished plan of the main loop's own rides along, with the rule to report it.
      const plan = offered.has(STEP) ? composePlanLine((await read($, main)).progress, STEP) : undefined
      const asksBlock = offered.has(ASK_TOOL_FULL) ? composeContext(kept) : undefined
      block = [asksBlock, plan].filter(Boolean).join('\n') || undefined
    })
    const id = added
    const giveBack = () => (id ? safe(() => update($, asks, list => takeBack(list, id))) : undefined)
    try {
      const result = await next(block ? { ...e, context: [...(e.context ?? []), block] } : e)
      if (result.drop !== undefined) await giveBack()
      return result
    } catch (err) {
      // The prompt never entered.
      await giveBack()
      throw err
    }
  })

  // How to tick asks and report the main loop's own plan, in fixed words at the
  // end of the system prompt; the list itself rides beside each prompt. Each
  // part only where the request offers its tool.
  on('prompt.compose', async ($, e, next) => {
    const result = await next(e)
    const text = [
      e.tools.includes(ASK_TOOL_FULL) ? composeSection() : '',
      e.tools.includes(STEP) ? composePlanRule(STEP) : '',
    ]
      .filter(Boolean)
      .join(' ')
    if (!text) return result
    return { sections: [...result.sections, { id: 'mission-control:asks', text, scope: 'session' as const }] }
  })

  on('command.run', { command: 'mission' }, async $ => {
    const isOpen = await togglePane($)
    return { text: isOpen ? 'Mission Control opened. Esc hands the keys back.' : 'Mission Control closed.' }
  })

  on('turn.start', async ($, e, next) => {
    const at = await $.clock.now()
    stretch++
    await update($, main, m => ({
      ...m,
      isBusy: true,
      turnStartedAt: at,
      turnId: e.turnId,
      progress: m.progress?.total && m.progress.done >= m.progress.total ? undefined : m.progress,
    }))
    // The time between turns was the person's, not the current step's: it starts again here.
    // The measured steps stay, so the ETA keeps its pace.
    await safe(() => update($, tracks, t => restartSteps(t, at)))
    return next(e)
  })

  // The calls the engine's check put to the mode's decider, per loop ('main' or
  // an agent's id), oldest first. tool.check carries the call's tool_use_id;
  // classic.PermissionRequest does not, so the dialog takes its id from here.
  // A call leaves the list when it ends; a reload empties it (the tool name decides then).
  const asking = new Map<string, { tool: string; id: string }[]>()
  const unask = (loop: string, id: string) => {
    const rest = (asking.get(loop) ?? []).filter(c => c.id !== id)
    if (rest.length) asking.set(loop, rest)
    else asking.delete(loop)
  }

  // The verdict is only read: an ask may still go to a classifier, not the person,
  // so the wait itself starts at the dialog (classic.PermissionRequest).
  on('tool.check', async ($, e, next) => {
    const verdict = await next(e)
    if (verdict.decision === 'ask' && e.tool_use_id) {
      const loop = e.agentId ?? 'main'
      asking.set(loop, [...(asking.get(loop) ?? []), { tool: e.tool, id: e.tool_use_id }].slice(-20))
    }
    return verdict
  }).catch(($, e, next) => next(e))

  // A permission dialog for the person: the robot waits until the asking call settles.
  // The settings hooks run first: one that answered (allow or deny) opened no dialog.
  // The dialog runs inside tool.call's next, so the wait ends with the asking call,
  // by its tool_use_id where the check named it, or sooner on the beat (endAnswered).
  on('classic.PermissionRequest', async ($, e, next) => {
    const result = await next(e)
    if (result.decision !== undefined || result.block !== undefined) return result
    const at = await $.clock.now()
    const owner = e.agent_id
    const loop = owner ?? 'main'
    const call = (asking.get(loop) ?? []).find(c => c.tool === e.tool_name)
    if (call) unask(loop, call.id)
    const wait = { waitSince: at, waitTool: e.tool_name, waitId: call?.id }
    await safe(() =>
      owner
        ? update($, agents, list => list.map(a => (a.id === owner ? { ...a, ...wait } : a)))
        : update($, main, m => ({ ...m, ...wait })),
    )
    return result
  }).catch(($, e, next) => next(e))

  // A subagent's progress report: answered here, never a tool row. Registered
  // before the catch-all below, so it sits outside it.
  on('tool.call', { tool: STEP_MATCH }, async ($, e) => {
    const step = parseStep(e)
    if (!step) return { result: 'ignored: `done` must be a number' }
    const at = await $.clock.now()
    const owner = e.agentId
    // A new plan (isNewPlan) replaces the old one whole: its names, note and timing go.
    let isFresh = false
    if (!owner) {
      await safe(() =>
        update($, main, m => {
          isFresh = isNewPlan(m.progress, step)
          return { ...m, progress: applyStep(isFresh ? undefined : m.progress, step, at) }
        }),
      )
      const m = await read($, main)
      const total = m.progress?.total
      if (total) {
        await safe(() =>
          update($, tracks, t => ({
            ...t,
            // Before any turn (a reload) turnStartedAt is 0: seed at the call instead.
            main: trackSteps(
              isFresh ? undefined : (t.main ?? trackSteps(undefined, { done: 0, total }, m.turnStartedAt || at)),
              { done: m.progress?.done ?? 0, total },
              at,
            ),
          })),
        )
      }
      return { result: 'ok' }
    }
    await join($, owner)
    await safe(() =>
      update($, agents, list =>
        list.map(a => {
          if (a.id !== owner) return a
          isFresh = isNewPlan(a.progress, step)
          return { ...a, progress: applyStep(isFresh ? undefined : a.progress, step, at) }
        }),
      ),
    )
    const list = await read($, agents)
    const a = list.find(x => x.id === owner)
    const total = a?.progress?.total
    if (a && total) {
      await safe(() =>
        update($, tracks, all => {
          // Agent tracks are added only here, so here they follow the list trimAgents keeps.
          const t = pruneTracks(all, list.map(x => x.id))
          const prev = (isFresh ? undefined : t[owner]) ?? trackSteps(undefined, { done: 0, total }, isFresh ? at : a.startedAt)
          return { ...t, [owner]: trackSteps(prev, { done: a.progress?.done ?? 0, total }, at) }
        }),
      )
    }
    return { result: 'ok' }
  }).catch(() => ({ result: 'ok' }))

  // The main loop ticks the person's asks: answered here, never a tool row.
  // The reply carries the open list, so a tick mid-turn keeps the model current.
  on('tool.call', { tool: ASK_MATCH }, async ($, e) => {
    if (e.agentId) return { result: 'ignored: only the main loop ticks asks' }
    const call = parseAskCall(e)
    if (!call) return { result: 'ignored: give id + status + proof, or add' }
    const at = await $.clock.now()
    let reply = ''
    await update($, asks, list => {
      const r = applyAskCall(list, call, at)
      reply = r.reply
      return r.list
    })
    return { result: reply }
  }).catch(() => ({ deny: 'not recorded: Mission Control could not save the ask list' }))

  // The tools that change a file; any other tool naming one only reads it.
  const EDIT_TOOLS = /^(Edit|Write|MultiEdit|NotebookEdit)$/
  // The main loop's todos keep their own track: the step tool keeps tracks.main,
  // and the two count different lists. Readers pick the one they draw.
  const TODO_TRACK = 'main:todos'

  // The engine reads a skill out and names its plugin here alone, with no call and
  // no loop beside it. A Skill call's own result names the skill by the same full
  // name, so the two meet there. A skill the person types makes no call: it is read
  // out inside its own command, and a helper's preload is inside none.
  on('command.run', async (_$, e, next) => {
    typing.add(e.command)
    try {
      return await next(e)
    } finally {
      typing.delete(e.command)
    }
  })
  on('skill.prompt', async ($, e, next) => {
    const plugin = cleanName(e.pluginName ?? '') || undefined
    if (plugin) skillPlugins.set(e.skill, plugin)
    else skillPlugins.delete(e.skill)
    if (typing.has(e.skill)) await safe(() => update($, main, m => ({ ...m, lastSkill: skillRun(firstLine(e.skill), plugin) })))
    return next(e)
  })

  // Every tool call, in the main loop or any subagent's.
  on('tool.call', async ($, e, next) => {
    if (HIDDEN_TOOLS.test(e.tool)) return next(e)
    const at = await $.clock.now()
    const id = e.tool_use_id ?? `${e.tool}-${at}`
    const row: ToolRow = { id, tool: e.tool, label: labelOf(e, e.tool), status: 'run', startedAt: at }
    const owner = e.agentId
    if (owner) await join($, owner)

    await safe(async () => {
      if (owner) {
        await update($, agents, list =>
          list.map(a =>
            a.id === owner
              ? {
                  ...a,
                  status: a.status === 'idle' || a.status === 'done' ? 'running' : a.status,
                  held: undefined,
                  endedAt: a.status === 'done' ? undefined : a.endedAt,
                  toolCount: a.toolCount + 1,
                  tools: pushTool(a.tools, row),
                }
              : a,
          ),
        )
      } else {
        const todos = e.tool === 'TodoWrite' ? todosOf(e) : undefined
        await update($, main, m => ({
          ...m,
          toolCount: m.toolCount + 1,
          tools: pushTool(m.tools, row),
          ...(todos ? { todos } : {}),
        }))
        if (todos) await update($, tracks, t => ({ ...t, [TODO_TRACK]: trackSteps(t[TODO_TRACK], todoCount(todos), at) }))
      }
    })

    // Every 50 tool calls across all loops: a toast.
    await safe(async () => {
      const total = (await read($, main)).toolCount + (await read($, agents)).reduce((n, a) => n + a.toolCount, 0)
      const mark = Math.floor(total / 50) * 50
      if (mark > 0 && mark > (await read($, milestone))) {
        await update($, milestone, () => mark)
        $.ui.toast(`${mark} tool calls this session`)
      }
    })

    let isError = true
    let error: string | undefined
    let skill: SkillRun | undefined
    try {
      const result = await next(e)
      isError = result.deny !== undefined || result.isError === true
      if (e.tool === 'Skill') skill = skillOf(result.result)
      if (isError) error = firstLine(result.deny ?? (typeof result.text === 'string' ? result.text : ''), 80) || 'failed'
      return result
    } finally {
      const end = await $.clock.now()
      // Only the call that asked clears the wait: a parallel call's end leaves the dialog shown.
      // By its id where the check named it, else by its tool; state from before waitTool clears on any end.
      unask(owner ?? 'main', id)
      const clearsWait = (w: { waitTool?: string; waitId?: string }) =>
        w.waitId !== undefined ? w.waitId === id : w.waitTool === undefined || w.waitTool === e.tool
      const unwait = <T extends { waitSince?: number; waitTool?: string; waitId?: string }>(w: T): T =>
        clearsWait(w) ? { ...w, waitSince: undefined, waitTool: undefined, waitId: undefined } : w
      await safe(() =>
        owner
          ? update($, agents, list =>
              // Back from the call, it works again: an Agent call of its own held it until now.
              list.map(a => (a.id === owner ? unwait({ ...a, held: undefined, tools: settleTool(a.tools, id, isError, end, error, skill) }) : a)),
            )
          : update($, main, m => unwait({ ...m, tools: settleTool(m.tools, id, isError, end, error, skill), ...(skill ? { lastSkill: skill } : {}) })),
      )

      // A file counts once its call went through: a denied or failed edit touched nothing.
      const raw = field(e, 'file_path') || field(e, 'notebook_path')
      if (raw && !isError) {
        await safe(() => {
          const opts = { drives: isWindows }
          const key = pathKey(raw, opts)
          const kind: FileTouch['kind'] = EDIT_TOOLS.test(e.tool) ? 'edit' : 'read'
          const who = owner ?? 'main'
          return update($, files, list => {
            // One file, however it was spelled: the first spelling stays.
            const isSame = (f: FileTouch) => pathKey(f.path, opts) === key
            const old = list.find(isSame)
            const editors = old?.editors ?? []
            const touch: FileTouch = {
              path: old?.path ?? normPath(raw, opts),
              kind: old?.kind === 'edit' ? 'edit' : kind,
              at: end,
              owner: who,
              editors: kind === 'edit' && !editors.includes(who) ? [...editors, who] : editors,
            }
            return [touch, ...list.filter(f => !isSame(f))].slice(0, KEEP_FILES)
          })
        })
      }
    }
  }).catch(($, e, next) => next(e))

  on('agent.spawn', async ($, e, next) => {
    // Ask the subagent to report its steps; a workflow's agent keeps its prompt as written.
    // A wake has been asked before, and the engine takes no new prompt for one.
    const isWake = e.resume !== undefined
    const isHinted = !isWake && !e.workflow && !NO_HINT.test(e.subagentType)
    const started = await next(isHinted ? { ...e, prompt: withHint(e.prompt, PLUGIN) } : e)
    if (started.deny !== undefined || !started.agentId) return started
    const agentId = started.agentId
    await safe(async () => {
      if (isWake && (await wakeRun($, agentId, started.model))) return
      await addRun($, {
        id: agentId,
        parentId: e.parentAgentId,
        type: e.subagentType,
        plugin: pluginOf(e.provider),
        description: e.description,
        // What wakes a helper is no brief: it names no role.
        prompt: isWake ? '' : (e.prompt ?? ''),
        model: started.model,
      })
    })
    return started
  }).catch(($, e, next) => next(e))

  // Each model request: a subagent's context fill and cost, the main loop's model.
  on('turn.step', async function* ($, e, next) {
    const result = yield* next(e)
    const owner = e.agentId
    const u = result.usage
    const model = u?.model || e.model
    const effort = typeof e.effort === 'string' ? e.effort : undefined
    if (!owner) {
      // An answer: the engine's count is of the new messages, also where it equals the old one.
      if (u && gone) {
        gone = undefined
        stretch++
      }
      await safe(() => update($, main, m => ({ ...m, model, effort: effort ?? m.effort })))
      return result
    }
    // A step with no usage still joins, so a fork whose one step failed shows as failed.
    await join($, owner, model)
    // Read now: the list holds this step's cost already, and drops the helper once its turn ends.
    const row = await listedRow($, owner)
    // Why this step stopped, or nothing: an answer that never came must not leave the last one's reason.
    const lastStop = result.stopReason ?? undefined
    if (!u) {
      await safe(() => update($, agents, list => list.map(a => (a.id === owner ? { ...a, ...figuresOf(a, row), lastStop } : a))))
      return result
    }
    const ctx = (u.input_tokens ?? 0) + (u.cache_read_input_tokens ?? 0) + (u.cache_creation_input_tokens ?? 0)
    await safe(() =>
      update($, agents, list =>
        list.map(a => {
          if (a.id !== owner) return a
          const figures = figuresOf(a, row)
          return {
            ...a,
            model,
            effort: effort ?? a.effort,
            status: a.status === 'idle' || a.status === 'done' ? 'running' : a.status,
            held: undefined,
            endedAt: a.status === 'done' ? undefined : a.endedAt,
            ctxTokens: ctx,
            ...figures,
            ctxHist: figures.ctxWindow ? [...a.ctxHist, Math.round((ctx / figures.ctxWindow) * 100)].slice(-10) : a.ctxHist,
            lastStop,
          }
        }),
      ),
    )
    return result
  })

  // A compaction of the main context: the header notes it under the ctx bar.
  on('session.compact', async ($, e, next) => {
    const result = await next(e)
    if (result.skip !== undefined || e.trigger === 'precompute' || e.agentId) return result
    const at = await $.clock.now()
    const row: Compaction = {
      at,
      trigger: e.trigger,
      tokensBefore: result.tokensBefore,
      tokensAfter: result.tokensAfter,
    }
    await safe(() => update($, compactions, list => [...list, row].slice(-20)))
    // Until the next answer nobody knows how full the context is.
    gone = { isRead: false }
    await safe(() => update($, usage, emptied))
    refreshUsage($)
    return result
  }).catch(($, e, next) => next(e))

  // The two limits that end a helper's turn: its context has no room, or its answer was cut at the
  // output limit. Short words: in a narrow pane they stand beside the helper's name and take its room.
  const LIMIT_WORD: Record<string, string> = { model_context_window_exceeded: 'ctx full', max_tokens: 'cut off' }

  on('turn.complete', async ($, e, next) => {
    const at = await $.clock.now()
    const owner = e.agentId
    // A helper's end, decided inside the one write: whether it is one of ours
    // (an id no spawn of ours gave, say an engine fork's, is no helper end and
    // answers no ask) and whether its write took the last running helper, so
    // two ending at once raise one toast. The updater may run again on a
    // version miss; each run sets both afresh.
    let isKnown = owner === undefined
    let isBatchEnd = false
    if (owner) {
      await safe(() =>
        update($, agents, list => {
          isKnown = list.some(a => a.id === owner)
          isBatchEnd = false
          if (!isKnown) return list
          const ended = list.map(a => {
            if (a.id !== owner) return a
            const endReason =
              e.reason === 'answer'
                ? undefined
                : e.reason === 'aborted'
                  ? 'stopped'
                  : e.reason === 'refusal'
                    ? 'refused'
                    : (LIMIT_WORD[a.lastStop ?? ''] ?? 'error')
            return {
              ...a,
              status: (e.reason === 'answer' ? 'done' : 'failed') as RunStatus,
              held: undefined,
              endReason,
              answer: firstLine(e.answer, 120) || a.answer,
              endedAt: at,
              tools: settleAll(a.tools, at),
              waitSince: undefined,
              waitTool: undefined,
              waitId: undefined,
            }
          })
          isBatchEnd = batchEnded(list, ended)
          return ended
        }),
      )
    } else {
      await safe(() =>
        update($, main, m => ({ ...m, isBusy: false, turnEndedAt: at, tools: settleAll(m.tools, at), waitSince: undefined, waitTool: undefined, waitId: undefined })),
      )
    }
    // Read now, before `next`: once it resolves a queued prompt's turn may start.
    const after = await read($, agents)
    const mEnd = await read($, main)

    // The rest of the chain goes first; the slow part (asks, toast) after it.
    const result = await next(e)
    if (!isKnown) return result
    if (owner && e.reason === 'answer') await safe(() => holdEnded($, owner, at))
    refreshUsage($)

    // The work is over: main answered and no helper still running. An idle one
    // (a teammate waiting for mail, a helper waiting on its own background job)
    // does not hold it back, since it may wait for good; the ask only turns
    // "answered", never done, and the model can still tick it.
    const isAllDone = !mEnd.isBusy && !after.some(a => a.status === 'running')
    if (isAllDone && (owner || e.reason === 'answer'))
      // A helper's end carries its own turn id; an ask typed over the last main turn still waits for its own.
      await safe(() => update($, asks, list => markAnswered(list, mEnd.turnEndedAt ?? 0, owner ? mEnd.turnId : e.turnId)))

    // A batch of helpers ended: a toast that sums it up, and a chime. A long main turn: a chime.
    if (owner && isBatchEnd) {
      // Only the batch that just ended: after a reload lastBatchEndAt starts at 0.
      const lastIds = batchesOf(after, at).at(-1)?.ids ?? []
      const text = rollCall(
        after
          .filter(a => lastIds.includes(a.id))
          .map(a => ({ ...a, name: a.role ?? (a.description.split(/\s+/).slice(0, 2).join(' ') || a.type) })),
        lastBatchEndAt,
      )
      lastBatchEndAt = at
      if (text) $.ui.toast(text, { timeoutMs: 8000 })
      // While the main loop still works, the work is not over: main's answer plays it.
      if (!mEnd.isBusy) playChime($, at)
      else await safe(() => update($, doneOwed, () => true))
    } else if (!owner) {
      // Any main end settles a sound a busy batch left owed; one sound at most.
      const isOwed = await read($, doneOwed)
      if (isOwed) await safe(() => update($, doneOwed, () => false))
      // Only a turn that answered: Esc ('aborted'), an API error and a refusal are no "done".
      if (e.reason === 'answer' && (isOwed || isLongTurn(mEnd.turnStartedAt, at))) playChime($, at)
    }

    // The commentator: one Haiku line, in its own dispatch so the turn never waits on it.
    if (!owner && (await read($, talkOn))) {
      const digest = turnDigest({
        since: mEnd.turnStartedAt,
        tools: mEnd.tools,
        agents: after,
        durationMs: e.durationMs,
        answer: e.answer,
        isAborted: e.isAborted,
      })
      $.clock.after(0, () => {
        void (async () => {
          const text = await commentate($, digest)
          if (text)
            await safe(async () => {
              const now = await $.clock.now()
              await update($, talk, l => pushTalk(l, { at: now, text }))
            })
        })()
      })
    }
    return result
  })

  // Agent-to-agent messages (teams, SendMessage): recorded once, at the send.
  on('session.send', async ($, e, next) => {
    const result = await next(e)
    const m = result.isDelivered ? msgOf(e, await $.clock.now()) : undefined
    if (m) await safe(() => update($, msgs, l => pushMsg(l, m)))
    return result
  }).catch(($, e, next) => next(e))

  // Claude Code's own "Working..." row: the plan's progress and time left.
  on('ui.render', { component: 'Spinner' }, async ($, e, next) => {
    const list = await read($, agents)
    if (list.some(a => a.id === e.requestId)) return next(e)
    const m = await read($, main)
    const tr = await read($, tracks)
    const now = await $.clock.now()
    const message = workingRow({
      todos: m.todos ?? [],
      ...(m.progress ? { progress: m.progress } : {}),
      mainTrack: mainTrackOf(m, tr),
      helpers: list.map(a => ({ status: shownNow(a, now), track: tr[a.id] })),
      now,
    })
    return message ? next({ ...e, props: { ...e.props, message, suffix: '' } }) : next(e)
  }).catch(($, e, next) => next(e))

  // A Client's word is code's, not the person's: read with care, and only under the
  // name of the pane's present life, which no other Client was handed.
  on('ui.message', async ($, e, next) => {
    const told = toldOf(e.data)
    if (told && told.turn === turns.get(e.surface))
      await update($, motion, m => ({ ...m, told: { ...m.told, [e.surface]: told } })).catch(() => {
        // The Client says it once. Not kept, it may have been a stop: ask again.
        turns.delete(e.surface)
      })
    return next(e)
  })
  // However it was closed: the next one asks anew.
  on('ui.close', { id: PANE }, async ($, e, next) => {
    const closed = await next(e)
    turns.clear()
    return closed
  })

  on('ui.render', { component: 'Pane', requestId: PANE }, async ($, e) => {
    isPaneDrawn = true
    const els = $.ui.resolve(e)
    const { Box, Text, Button } = els
    const Client = e.surface === 'terminal' && 'Client' in els ? els.Client : undefined
    const t = await read($, tick)
    const now = await $.clock.now()
    const m: MainLoop = await read($, main)
    const list: AgentRun[] = await read($, agents)
    const touched: FileTouch[] = await read($, files)
    const u: Usage = await read($, usage)
    const v: View = { sections: leftOpen, ...(await read($, view)) }
    const samples = await read($, hist)
    const compacts: Compaction[] = await read($, compactions)
    const askList = await read($, asks)
    const tr = await read($, tracks)
    const isTalkOn = await read($, talkOn)
    const talkLines = await read($, talk)
    const messages = await read($, msgs)
    const pipeRun: PipeRun | null = await read($, pipe)
    const isTeam = await read($, team)
    // Two cells spare: the pane's last columns can sit under the window edge.
    const cols = Math.max(36, (e.props.bodyColumns || WIDTH) - 2)
    // Inside a card: the frame and one space each side.
    const inner = cols - 4
    const BAR = Math.max(6, inner - 19)
    // What stops all motion here, whatever this surface's own Client says.
    const { isLess, told } = await read($, motion)
    const isOff = !motionOn || isLess
    // Neither a stopped pane nor the small form holds a Client that would say what changed, so the next one asks anew.
    if (isOff || e.props.placement === 'widget') turns.delete(e.surface)
    const turn = isOff ? undefined : turnOf(e.surface, now)
    const isStill = mustRest(isOff, told[e.surface], turn ?? '')
    // The pane redraws once a second: a pulse reads better than a slow spinner.
    const spin = isStill || t % 2 ? '●' : '○'

    const facts = paneOf({ main: m, agents: list, files: touched, usage: u, samples, asks: askList, tracks: tr, pipe: pipeRun, team: isTeam }, now)
    // HELPERS draws the held and the resting ones too (their robots sit), each with its own word.
    const { open, finished } = facts.crew
    const waiting = facts.crew.needsOk
    const whoName = facts.nameOf
    // The states count more than the noun: a line with no room for both keeps the states.
    const withNoun = crewWords(facts.crew.states, true)
    const helpersNow = cellsOf(`idle · ${withNoun}`) <= inner - ROBOT_W - 1 ? withNoun : crewWords(facts.crew.states)
    // Only resting helpers, or none: the next word is the person's.
    const crewNow = facts.crew.isOn ? helpersNow : ['waiting for you', helpersNow].filter(Boolean).join(' · ')

    const whoColor = (owner: string) =>
      owner === 'main' ? C.brand : ((list.find(a => a.id === owner) ?? list.find(a => a.type === owner))?.color ?? C.fg2)

    // A refused write is caught here, as on the band: a press never rejects.
    const look = (to: (v: View) => Partial<View>) => void update($, view, prev => ({ ...prev, ...to(prev) })).catch(() => undefined)
    const toggle = (id: string) => look(prev => ({ expanded: prev.expanded === id ? '' : id }))
    const teamStatus = () => void putTeamStatus($).catch(() => undefined)

    // The app draws with pictures and its own type; every other surface with characters.
    if (e.surface === 'desktop') {
      return desktopPane(
        $.ui.resolve(e),
        {
          facts,
          main: m,
          agents: list,
          files: touched,
          usage: u,
          tracks: tr,
          compactions: compacts,
          talk: isTalkOn ? talkLines : undefined,
          messages,
          view: v,
          bodyColumns: e.props.bodyColumns || WIDTH,
          placement: e.props.placement,
          mayMove: turn !== undefined && mayMove(isOff, told[e.surface], turn),
          turn,
          now,
        },
        {
          toggle,
          toggleSection: (id, isOpen) => void toggleSection($, id, isOpen),
          showHelpers: () => look(prev => ({ isHelpersAll: !prev.isHelpersAll })),
          showFinished: () => look(prev => ({ isDoneAll: !prev.isDoneAll })),
          showMessages: () => look(prev => ({ isMessagesAll: !prev.isMessagesAll })),
          teamStatus,
        },
      )
    }

    // --- cards: a rounded frame drawn as cells, its title and meta in the top border

    // A part that keeps its width when its row runs short; only the flexible text shrinks.
    const fixed = (key: string, child: RenderChildren) => (
      <Box key={key} flexShrink={0}>
        {child}
      </Box>
    )
    const grow = (key: string, child: RenderChildren) => (
      <Box key={key} flexGrow={1} flexShrink={1}>
        {child}
      </Box>
    )

    // The top border at its exact length: corner, title, dashes, meta, corner (cellsOf from fit.ts).
    const cardTop = (key: string, frame: string, title: RenderChildren, titleLen: number, meta?: RenderChildren, metaLen = 0) => {
      const dashes = Math.max(1, cols - 3 - titleLen - 1 - (meta === undefined ? 0 : metaLen + 2) - 2)
      return (
        <Box key={`${key}-top`} flexDirection="row" width={cols}>
          <Text>
            <Text color={frame}>╭─ </Text>
            {title}
            <Text> </Text>
            <Text color={frame}>{'─'.repeat(dashes)}</Text>
          </Text>
          {meta !== undefined && (
            <Box flexDirection="row">
              <Text> </Text>
              {meta}
              <Text> </Text>
            </Box>
          )}
          <Text color={frame}>─╮</Text>
        </Box>
      )
    }

    const cardRow = (key: string, frame: string, ...cells: RenderChildren[]) => (
      <Box key={key} flexDirection="row" width={cols}>
        {fixed(`${key}-l`, <Text color={frame}>│ </Text>)}
        <Box width={inner} flexShrink={0} flexDirection="row">
          {cells}
        </Box>
        {fixed(`${key}-r`, <Text color={frame}> │</Text>)}
      </Box>
    )

    // Three card rows beside a robot: the robot plays on its own clock.
    const robotRows = (key: string, frame: string, bot: RenderChildren, rows: RenderChildren[][]) => (
      <Box key={key} flexDirection="row" width={cols}>
        <Box flexDirection="column" flexShrink={0}>
          {rows.map((_, i) => (
            <Text key={`${key}-l${i}`} color={frame}>
              │{' '}
            </Text>
          ))}
        </Box>
        {bot}
        <Box flexDirection="column" width={inner - ROBOT_W} flexShrink={0}>
          {rows.map((cells, i) => (
            <Box key={`${key}-c${i}`} flexDirection="row">
              {cells}
            </Box>
          ))}
        </Box>
        <Box flexDirection="column" flexShrink={0}>
          {rows.map((_, i) => (
            <Text key={`${key}-r${i}`} color={frame}>
              {' '}│
            </Text>
          ))}
        </Box>
      </Box>
    )

    const cardBottom = (key: string, frame: string) => (
      <Text key={`${key}-bot`} color={frame} wrap="truncate-end">
        ╰{'─'.repeat(Math.max(0, cols - 2))}╯
      </Text>
    )

    // One line of text that cuts with … and never wraps.
    const line = (key: string, child: RenderChildren) =>
      grow(
        key,
        <Text wrap="truncate-end">{child}</Text>,
      )

    const robot = (key: string, type: string, state: State, seed: string, body: string, isMain = false) => {
      const clip = clipOf(type, state, hash(seed) % 9, tint => lineColor(tint, body, isMain))
      if (Client)
        return (
          <Box key={key} width={ROBOT_W} height={3} flexShrink={0}>
            <Client key={`${key}-c`} module="./robot-clip.ts" props={{ ...clip, isStill: isOff, ...(isMain && turn ? { turn } : {}) }} width={ROBOT_W - 1} height={3} />
          </Box>
        )
      // A surface without Client draws a still frame that moves with the pane's clock.
      const f = isStill ? { lines: clip.frames[clip.still] ?? [], colors: clip.colors[clip.still] ?? [] } : frameAt(clip, t)
      return (
        <Box key={key} width={ROBOT_W} height={3} flexShrink={0} flexDirection="column">
          {f.lines.map((l, i) => (
            <Text key={`${key}-${i}`} color={f.colors[i]}>
              {l}
            </Text>
          ))}
        </Box>
      )
    }

    const MARKS: Partial<Record<Shown, { t: string; c: string }>> = {
      done: { t: '✓', c: C.ok },
      failed: { t: '✗', c: C.bad },
      idle: { t: 'z', c: C.muted },
      waiting: { t: '…', c: C.muted },
      pending: { t: '…', c: C.muted },
    }
    const markOf = (a: AgentRun) =>
      stateOf(a, now) === 'wait'
        ? { t: '!', c: C.warn }
        : MARKS[shownOf(a)] ?? { t: spin, c: a.color }

    // A helper's cost at the right of its row; a dash where the engine gave none.
    const costCell = (cost: Cost | undefined, width: number) => (
      <Text color={cost ? C.money : C.muted}>{(cost ? fmtCost(cost) : '—').padStart(width)}</Text>
    )

    const needsBadge = (tool?: string) => (
      <Text>
        <Text bold color={C.ink} backgroundColor={C.warn}>
          {' '}! {askedBy(tool) ? 'NEEDS YOU' : 'NEEDS YOUR OK'}{' '}
        </Text>
        <Text color={C.warn}> {askedBy(tool) ?? tool ?? ''}</Text>
      </Text>
    )

    // Settled chips quiet, the live one bright with its time and label.
    const chips = (rows: ToolRow[], isWaiting: boolean) =>
      rows.slice(-3).map(r =>
        r.status === 'run' ? (
          isWaiting ? (
            <Text key={r.id} color={C.warn}>
              ! {shortTool(r.tool)} held {fmtTime(now - r.startedAt)}
            </Text>
          ) : (
            <Text key={r.id} color={C.fg}>
              {spin} {shortTool(r.tool)} {fmtTime(now - r.startedAt)} <Text color={C.muted}>{r.label}</Text>
            </Text>
          )
        ) : (
          <Text key={r.id} color={r.status === 'err' ? C.bad : C.fg2}>
            {r.status === 'ok' ? '✓' : '✗'} {shortTool(r.tool)}{'  '}
          </Text>
        ),
      )

    const errorText = (r: ToolRow) => `✗ ${shortTool(r.tool)} · ${r.error}`

    const toolLog = (key: string, frame: string, rows: ToolRow[]) =>
      rows.slice(-12).map(r =>
        cardRow(
          `${key}-log-${r.id}`,
          frame,
          line(
            `${key}-logl-${r.id}`,
            <Text>
              <Text color={C.faint}>{' '.repeat(ROBOT_W - 2)}│ </Text>
              <Text color={r.status === 'err' ? C.bad : r.status === 'ok' ? C.ok : C.fg}>
                {r.status === 'run' ? spin : r.status === 'ok' ? '✓' : '✗'} {shortTool(r.tool)}
              </Text>
              <Text color={C.muted}>
                {' '}
                {r.startedAt ? fmtTime((r.endedAt ?? now) - r.startedAt) : ''} {callLabel(r)}
              </Text>
            </Text>,
          ),
        ),
      )

    // Only the first nine running agents get a digit.
    let digit = 0
    const nextHotkey = () => (++digit <= 9 ? String(digit) : undefined)

    // ================= HEADER =================
    const { burn, isSpending, fiveHour, sevenDay } = facts.limits
    const lastCompact = compacts[compacts.length - 1]
    // The bar in cells, and on it the cell where the engine compacts, full or not.
    const meterBar = (pct: number, fill: string, mark?: number) => {
      const full = Math.round((BAR * Math.min(100, Math.max(0, pct))) / 100)
      const cells = (from: number, to: number) => {
        const end = Math.min(to, Math.max(from, full))
        return [end > from && <Text color={fill}>{'━'.repeat(end - from)}</Text>, to > end && <Text color={C.faint}>{'╍'.repeat(to - end)}</Text>]
      }
      if (mark === undefined) return cells(0, BAR)
      const at = Math.min(BAR - 1, Math.floor((BAR * mark) / 100))
      return [...cells(0, at), <Text color={C.fg}>┃</Text>, ...cells(at + 1, BAR)]
    }
    const meter = (
      key: string,
      label: string,
      pct: number | undefined,
      fill: string,
      pctColor: string,
      right: string,
      mark?: number,
    ) =>
      cardRow(
        key,
        C.frame,
        line(
          `${key}-t`,
          // No bar for a figure nobody has: an empty one reads as 0.
          pct === undefined ? (
            <Text color={C.muted}>{label.padEnd(4)}unknown</Text>
          ) : (
            <Text>
              <Text color={C.muted}>{label.padEnd(4)}</Text>
              {meterBar(pct, fill, mark)}
              <Text bold color={pctColor}>{`${Math.round(pct)}%`.padStart(5)}</Text>
              <Text color={C.muted}>{'  '}{right.padStart(8)}</Text>
            </Text>
          ),
        ),
      )
    const subRow = (key: string, child: RenderChildren, right?: RenderChildren) =>
      cardRow(key, C.frame, line(`${key}-t`, <Text><Text color={C.faint}>{'    ╰ '}</Text>{child}</Text>), right)

    // When it compacts by itself, and behind a press what fills it.
    const ctx = facts.context
    const isCtxOpen = ctx.parts.length > 0 && v.sections?.includes('context') === true
    // `    ╰ ` stands before the words, ` c: ▸` after them: the unit goes before a word is cut.
    const roomWords = roomText(ctx).length + 11 > inner ? roomText(ctx).replace(/ tokens$/, '') : roomText(ctx)
    const roomRow = (roomWords || ctx.parts.length > 0) &&
      subRow(
        'hdr-room',
        <Text color={(ctx.fill ?? 0) >= TIRED_PCT ? C.bad : C.muted}>{roomWords || 'what fills it'}</Text>,
        ctx.parts.length > 0 && fixed('hdr-room-x', <Button key="x-context" label={`${isCtxOpen ? 'Close' : 'Open'} what fills the context`} plain hotkey="c" onPress={() => void toggleSection($, 'context', isCtxOpen)}>
            <Text>{isCtxOpen ? '▾' : '▸'}</Text>
          </Button>),
      )
    const partRows = isCtxOpen && (
      <Box key="ctx-parts" flexDirection="column">
        {ctx.parts.map((p, i) =>
          cardRow(`ctx-part-${i}`, C.frame, line(`ctx-part-${i}-t`, <Text color={C.fg2}>{`      ${p.name}`}</Text>), fixed(`ctx-part-${i}-n`, <Text color={C.muted}> {fmtTokens(p.tokens)}</Text>)),
        )}
        {partsText(ctx).map((t, i) => cardRow(`ctx-end-${i}`, C.frame, line(`ctx-end-${i}-t`, <Text color={C.muted}>{`      ${t}`}</Text>)))}
      </Box>
    )

    const forecastRow = (key: string, { outMs }: Limit) => {
      if (outMs === undefined) return null
      const isSoon = outMs < 30 * 60000
      return subRow(
        key,
        <Text bold={isSoon} color={isSoon ? C.bad : C.warn}>
          runs out in {fmtEta(outMs)} at this pace
        </Text>,
      )
    }

    const hdrMeta = `${facts.isWorking ? `${spin} ` : ''}${u.startedAt ? fmtTime(now - u.startedAt) : '0:00'}`
    const header = (
      <Box key="hdr" flexDirection="column">
        {cardTop(
          'hdr',
          C.frame,
          <Text bold color={C.brand}>
            ◆ MISSION CONTROL
          </Text>,
          cellsOf('◆ MISSION CONTROL'),
          <Text color={C.muted}>{hdrMeta}</Text>,
          cellsOf(hdrMeta),
        )}
        {cardRow(
          'hdr-money',
          C.frame,
          line(
            'hdr-money-l',
            u.cost ? (
              <Text>
                <Text bold color={C.money}>
                  {fmtCost(u.cost).padEnd(8)}
                </Text>
                <Text color={C.moneyDim}>{costSpark(samples, 16, now)}</Text>
              </Text>
            ) : (
              <Text color={C.muted}>cost unknown</Text>
            ),
          ),
          u.cost &&
            fixed(
              'hdr-money-r',
              burn === undefined ? (
                <Text color={C.muted}>burn unknown</Text>
              ) : !isSpending ? (
                <Text color={C.muted}>idle · $0.00/h</Text>
              ) : (
                <Text>
                  <Text color={C.muted}>burn </Text>
                  <Text color={C.money}>{fmtCost(burn)}/h</Text>
                </Text>
              ),
            ),
        )}
        {u.cost?.isGuess && subRow('hdr-guess', <Text color={C.muted}>one model's price is unknown</Text>)}
        {cardRow('hdr-gap', C.frame, line('hdr-gap-t', <Text> </Text>))}
        {meter('hdr-ctx', 'ctx', ctx.percent, ctxColor(ctx.fill ?? 0), ctxColor(ctx.fill ?? 0), ctx.tokens ? fmtTokens(ctx.tokens) : '', ctx.mark)}
        {roomRow}
        {partRows}
        {lastCompact &&
          subRow(
            'hdr-cmp',
            <Text>
              <Text color={C.brand}>↺ </Text>
              <Text color={C.muted}>
                {lastCompact.trigger} compact
                {lastCompact.tokensBefore && lastCompact.tokensAfter
                  ? ` ${fmtTokens(lastCompact.tokensBefore)}→${fmtTokens(lastCompact.tokensAfter)}`
                  : ''}{' '}
                · {fmtAge(now - lastCompact.at)} ago{compacts.length > 1 ? ` ×${compacts.length}` : ''}
              </Text>
            </Text>,
          )}
        {fiveHour && meter('hdr-5h', '5h', fiveHour.percent, C.pace, C.fg, fiveHour.reset ? `↻ ${fmtReset(fiveHour.reset, now)}` : '')}
        {fiveHour && forecastRow('hdr-5h-f', fiveHour)}
        {sevenDay && meter('hdr-wk', 'wk', sevenDay.percent, C.pace, C.fg, sevenDay.reset ? `↻ ${fmtReset(sevenDay.reset, now)}` : '')}
        {sevenDay && forecastRow('hdr-wk-f', sevenDay)}
        {cardBottom('hdr', C.frame)}
      </Box>
    )

    // ================= WHO WAITS FOR YOU =================
    // Drawn above every card: a small pane shows it before any scroll.
    const [asker, ...askers] = facts.needs
    const needsRow = asker && (
      <Box key="needs" flexDirection="row" width={cols}>
        {fixed(
          'needs-b',
          <Text bold color={C.ink} backgroundColor={C.warn}>
            {' '}! NEEDS YOU{' '}
          </Text>,
        )}
        {line(
          'needs-t',
          <Text color={C.warn}>
            {' '}
            {asker.name} · {needText(asker.tool)}
          </Text>,
        )}
        {fixed(
          'needs-x',
          <Text color={C.warn}>
            {askers.length ? ` +${askers.length}` : ''}
            {fmtTime(now - asker.since).padStart(6)}
          </Text>,
        )}
      </Box>
    )

    // ================= MAIN =================
    const { state: mainState, look: mainLook, call: mainCall, error: mainErr, plan, eta: mainEta } = facts.main
    const mainWaits = mainState === 'wait'
    const mainFrame = mainWaits ? C.warn : m.isBusy ? C.brand : C.frame
    const mainMeta = m.model ? modelText({ model: m.model, effort: m.effort }) : ''
    const crewText = plan?.crew ? `${plan.crew.done}/${plan.crew.total} helpers done` : ''
    // The steps' own row ends with the helpers; with no names there is no such row, and the note takes them.
    const mainNote = [plan?.note, plan?.steps.length ? '' : crewText].filter(Boolean).join(' · ')
    const toneColor = (tone: PlanTone, now: string): string =>
      tone === 'done' ? C.ok : tone === 'now' ? now : tone === 'extra' ? C.run : tone === 'line' ? C.faint : C.muted
    const planRow = (key: string, frame: string, steps: readonly string[], done: number, nowColor: string, extra = '') =>
      cardRow(
        key,
        frame,
        line(
          `${key}-t`,
          <Text>
            <Text>{' '.repeat(ROBOT_W)}</Text>
            {planParts(steps, done, inner - ROBOT_W, extra).map((pt, i) => (
              <Text key={`${key}-${i}`} bold={pt.tone === 'now'} color={toneColor(pt.tone, nowColor)}>
                {pt.text}
              </Text>
            ))}
          </Text>,
        ),
      )
    const mainBlock = (
      <Box key="main" flexDirection="column">
        {cardTop(
          'main',
          mainFrame,
          <Text bold color={C.brand}>
            MAIN
          </Text>,
          4,
          mainMeta ? <Text color={C.muted}>{mainMeta}</Text> : undefined,
          cellsOf(mainMeta),
        )}
        {robotRows(
          'main-rows',
          mainFrame,
          robot('r-main', 'main', mainLook, 'main', C.brand, true),
          [
          [
          line(
            'main-1-t',
            mainWaits ? (
              <Text bold color={C.warn}>
                ● waiting for you
              </Text>
            ) : mainState === 'think' ? (
              <Text italic color={C.brand}>
                thinking…
              </Text>
            ) : m.isBusy ? (
              <Text color={C.brand}>● working</Text>
            ) : (
              <Text color={C.muted}>
                idle · {crewNow}
              </Text>
            ),
          ),
          fixed(
            'main-1-x',
            <Text color={C.muted}>{m.isBusy ? `${mainWaits ? '!' : spin} ${fmtTime(now - m.turnStartedAt).padStart(5)}  ` : ''}</Text>,
          ),
          fixed(
            'main-1-b',
            <Button key="x-main" label={v.expanded === 'main' ? '▾' : '▸'} plain hotkey="m" onPress={() => toggle('main')} />,
          ),
          ],
          [
          line(
            'main-2-t',
            mainWaits ? (
              needsBadge(m.waitTool)
            ) : mainCall ? (
              <Text>
                <Text color={C.brand}>{spin} </Text>
                <Text color={C.fg}>{shortTool(mainCall.tool).padEnd(6)}</Text>
                <Text color={C.muted}>{fmtTime(now - mainCall.startedAt).padStart(5)}  {mainCall.label}</Text>
              </Text>
            ) : (
              <Text color={C.muted}>
                {m.toolCount} tools · {list.length} helper{list.length === 1 ? '' : 's'} this session
              </Text>
            ),
          ),
          ],
          [
          line(
            'main-3-t',
            plan && plan.total > 0 ? (
              <Text>
                <Text color={C.brand}>{bar((plan.done / plan.total) * 100, 10, '▰', '')}</Text>
                <Text color={C.faint}>{'▱'.repeat(10 - Math.round((10 * plan.done) / plan.total))}</Text>
                <Text color={C.fg}>{`${plan.done}/${plan.total}`.padStart(6)}</Text>
                <Text color={C.fg2}>{mainNote ? ` · ${mainNote}` : ''}</Text>
                {mainEta ? <Text color={C.pace}>{`  ${mainEta}`}</Text> : ''}
              </Text>
            ) : (
              <Text> </Text>
            ),
          ),
          ]
          ],
        )}
        {plan && plan.steps.length > 0 && planRow('main-plan', mainFrame, plan.steps, plan.done, C.brand, crewText)}
        {m.lastSkill && cardRow('main-skill', mainFrame, line('main-skill-t', <Text color={C.muted}>{' '.repeat(ROBOT_W)}Last skill: {callLabel(m.lastSkill)}</Text>))}
        {mainErr && cardRow('main-err', mainFrame, line('main-err-t', <Text color={C.bad}>{' '.repeat(ROBOT_W)}{errorText(mainErr)}</Text>))}
        {v.expanded === 'main' && toolLog('main', mainFrame, m.tools)}
        {cardBottom('main', mainFrame)}
      </Box>
    )

    // ================= HELPERS =================
    const runFrame = waiting ? C.warn : C.run

    const agentBlock = (a: AgentRun, i: number) => {
      const who = helperOf(a, list, tr[a.id], now)
      const isWait = who.state === 'wait'
      const isExpanded = v.expanded === a.id
      const mk = markOf(a)
      const key = nextHotkey()
      const p = a.progress
      const pFill = p?.total ? Math.min(10, Math.round((10 * p.done) / p.total)) : 0
      return (
        <Box key={a.id} flexDirection="column">
          {i > 0 && cardRow(`${a.id}-div`, runFrame, line(`${a.id}-div-t`, <Text color={C.faint}>{'┄'.repeat(200)}</Text>))}
          {robotRows(
            `${a.id}-rows`,
            runFrame,
            robot(`r-${a.id}`, who.role?.robot ?? a.type, who.look, a.id, a.color),
            [
            [
            line(
              `${a.id}-1-t`,
              <Text bold color={C.fg}>
                {who.name}
              </Text>,
            ),
            fixed(
              `${a.id}-1-x`,
              <Text>
                <Text color={mk.c}> {mk.t}</Text>
                <Text color={C.muted}>{fmtTime(now - a.startedAt).padStart(6)}  </Text>
              </Text>,
            ),
            fixed(
              `${a.id}-1-b`,
              <Button key={`x-${a.id}`} label={isExpanded ? '▾' : '▸'} plain hotkey={key} onPress={() => toggle(a.id)} />,
            ),
            ],
            [
            line(
              `${a.id}-2-t`,
              isWait ? (
                needsBadge(a.waitTool)
              ) : who.role ? (
                <Text>
                  <Text bold color={a.color}>
                    {who.kind}
                  </Text>
                  {who.plugin ? <Text color={C.muted}> {fromPlugin(who.plugin)}</Text> : ''}
                  <Text italic color={C.fg2}> “{sayOf(who.role, who.shown, who.look)}”</Text>
                  {who.parent ? <Text color={C.muted}> ↳ {who.parent}</Text> : ''}
                </Text>
              ) : (
                <Text color={C.fg2}>
                  {HELD_WORD[who.shown] ? `${HELD_WORD[who.shown]}… · ` : ''}
                  {[who.kind, who.model, who.plugin && fromPlugin(who.plugin)].filter(Boolean).join(' · ')}
                  {who.parent ? <Text color={C.muted}> ↳ {who.parent}</Text> : ''}
                </Text>
              ),
            ),
            ...(who.role && !isWait ? [fixed(`${a.id}-2-m`, <Text color={C.muted}> {who.model}</Text>)] : []),
            ],
            [
            line(
              `${a.id}-3-t`,
              a.tools.length === 0 ? (
                <Text italic color={C.muted}>
                  {who.shown === 'running' ? 'thinking…' : 'no calls yet'}
                </Text>
              ) : (
                <Text>{chips(a.tools, isWait)}</Text>
              ),
            ),
            ]
            ],
          )}
          {p &&
            cardRow(
              `${a.id}-p`,
              runFrame,
              line(
                `${a.id}-p-t`,
                <Text>
                  <Text>{' '.repeat(ROBOT_W)}</Text>
                  <Text color={a.color}>{bar(p.total ? (p.done / p.total) * 100 : 0, 10, '▰', '')}</Text>
                  <Text color={C.faint}>{'▱'.repeat(10 - pFill)}</Text>
                  <Text color={C.fg}>{`${p.done}/${p.total ?? '?'}`.padStart(6)}</Text>
                  <Text color={C.fg2}>{who.note ? ` · ${who.note}` : ''}</Text>
                  {who.eta ? <Text color={C.pace}>{`  ${who.eta}`}</Text> : ''}
                </Text>,
              ),
            )}
          {cardRow(
            `${a.id}-4`,
            runFrame,
            line(
              `${a.id}-4-t`,
              <Text>
                <Text>{' '.repeat(ROBOT_W)}</Text>
                <Text color={C.muted}>ctx </Text>
                {who.ctxPercent === undefined ? (
                  <Text color={C.muted}>{a.ctxTokens ? fmtTokens(a.ctxTokens) : '—'}</Text>
                ) : (
                  <Text>
                    <Text color={a.color}>{spark(a.ctxHist ?? [], 10)}</Text>
                    <Text bold color={ctxColor(who.ctxPercent)}>{`${who.ctxPercent}%`.padStart(5)}</Text>
                  </Text>
                )}
              </Text>,
            ),
            fixed(
              `${a.id}-4-r`,
              <Text>
                <Text color={C.muted}>{`${a.toolCount} tools`.padStart(9)}</Text>
                {costCell(a.cost, 9)}
              </Text>,
            ),
          )}
          {who.error && cardRow(`${a.id}-err`, runFrame, line(`${a.id}-err-t`, <Text color={C.bad}>{' '.repeat(ROBOT_W)}{errorText(who.error)}</Text>))}
          {isExpanded && toolLog(a.id, runFrame, a.tools)}
        </Box>
      )
    }

    // A one-line agent: DONE rows, and running agents from the 4th on.
    const shortRow = (a: AgentRun, frame: string) => {
      const isExpanded = v.expanded === a.id
      const mk = markOf(a)
      const who = helperOf(a, list, tr[a.id], now)
      const { shown, role } = who
      const face = shown === 'done' ? '^‿^' : shown === 'failed' ? 'x_x' : shown === 'running' ? '◉‿◉' : '˘_˘'
      const faceColor = shown === 'failed' ? C.bad : tintHex('dim', a.color, a.color, { ok: C.ok, warn: C.warn, bad: C.bad, bg: '#1e1e2e' })
      const time = fmtTime((a.endedAt ?? now) - a.startedAt)
      return (
        <Box key={a.id} flexDirection="column">
          {cardRow(
            `${a.id}-s`,
            frame,
            fixed(
              `${a.id}-s-f`,
              <Text>
                <Text color={mk.c}>{mk.t} </Text>
                <Text color={shown === 'running' ? a.color : faceColor}>{face} </Text>
              </Text>,
            ),
            line(
              `${a.id}-s-t`,
              <Text color={a.status === 'failed' ? C.fg : C.fg2}>{who.name}</Text>,
            ),
            fixed(
              `${a.id}-s-r`,
              <Text>
                {a.endReason ? <Text color={C.bad}>  {a.endReason}</Text> : ''}
                {HELD_WORD[shown] ? <Text color={C.muted}>  {HELD_WORD[shown]}</Text> : ''}
                <Text color={C.muted}>{time.padStart(6)}</Text>
                {costCell(a.cost, 8)}
                <Text> </Text>
              </Text>,
            ),
            fixed(
              `${a.id}-s-b`,
              <Button key={`x-${a.id}`} label={isExpanded ? '▾' : '▸'} plain dimColor onPress={() => toggle(a.id)} />,
            ),
          )}
          {isExpanded &&
            cardRow(
              `${a.id}-s-m`,
              frame,
              line(
                `${a.id}-s-mt`,
                <Text>
                  <Text color={C.faint}>{'      │ '}</Text>
                  <Text color={C.fg2}>{[who.kind, who.model, who.plugin && fromPlugin(who.plugin)].filter(Boolean).join(' · ')}</Text>
                  {role ? <Text italic color={a.color}> “{sayOf(role, shown)}”</Text> : ''}
                </Text>,
              ),
            )}
          {isExpanded &&
            a.answer &&
            cardRow(
              `${a.id}-s-a`,
              frame,
              line(
                `${a.id}-s-at`,
                <Text>
                  <Text color={C.faint}>{'      │ '}</Text>
                  <Text italic color={C.fg}>
                    “{a.answer}”
                  </Text>
                </Text>,
              ),
            )}
          {isExpanded && toolLog(`${a.id}-s`, frame, a.tools)}
        </Box>
      )
    }

    const runMeta = `! ${waiting} need${waiting === 1 ? 's' : ''} you`
    const helpersCard = open.length > 0 && (
      <Box key="run" flexDirection="column">
        {cardTop(
          'run',
          runFrame,
          <Text>
            <Text bold color={C.run}>
              HELPERS
            </Text>
            <Text color={C.run}> {open.length}</Text>
          </Text>,
          cellsOf(`HELPERS ${open.length}`),
          waiting ? (
            <Text bold color={C.warn}>
              {runMeta}
            </Text>
          ) : undefined,
          cellsOf(runMeta),
        )}
        {open.slice(0, FULL_CARDS).map(agentBlock)}
        {open.length > FULL_CARDS &&
          cardRow('run-div2', runFrame, line('run-div2-t', <Text color={C.faint}>{'┄'.repeat(200)}</Text>))}
        {open.slice(FULL_CARDS).map(a => shortRow(a, runFrame))}
        {cardBottom('run', runFrame)}
      </Box>
    )

    // ================= BATCH =================
    const { batch } = facts
    const TRACK = Math.max(8, inner - 24)
    const batchMeta = (b: NonNullable<typeof batch>) =>
      b.endedAt
        ? now - b.endedAt < 60_000
          ? 'ended just now'
          : `ended ${fmtAge(now - b.endedAt)} ago`
        : `${spin} ${fmtTime(now - b.startedAt)}`
    const batchCard = batch && (
      <Box key="batch" flexDirection="column">
        {cardTop(
          'batch',
          C.frame,
          <Text bold color={C.pace}>
            {batch.endedAt ? 'LAST BATCH' : 'BATCH · live'}
          </Text>,
          cellsOf(batch.endedAt ? 'LAST BATCH' : 'BATCH · live'),
          <Text color={C.muted}>{batchMeta(batch)}</Text>,
          cellsOf(batchMeta(batch)),
        )}
        {timeline(batch, list, TRACK, now).map(({ id, bar: lane }) => {
          const a = list.find(x => x.id === id)
          if (!a) return null
          const dur = fmtTime((a.endedAt ?? now) - a.startedAt)
          const mk = markOf(a)
          return cardRow(
            `lane-${id}`,
            C.frame,
            line(
              `lane-${id}-t`,
              <Text>
                <Text color={a.color}>{fitTo(whoName(a.id), 14)} </Text>
                <Text color={a.status === 'failed' ? C.bad : a.color}>{lane}</Text>
                <Text color={C.muted}>{dur.padStart(6)} </Text>
                <Text color={mk.c}>{mk.t}</Text>
              </Text>,
            ),
          )
        })}
        {cardRow(
          'batch-axis',
          C.frame,
          line(
            'batch-axis-t',
            <Text color={C.faint}>
              {' '.repeat(15)}0{' '.repeat(Math.max(0, TRACK - 1 - fmtTime(batch.wallMs).length))}
              {fmtTime(batch.wallMs)}
            </Text>,
          ),
        )}
        {cardRow(
          'batch-receipt',
          C.frame,
          line(
            'batch-receipt-t',
            batch.endedAt ? (
              <Text color={C.fg}>{receipt(batch)}</Text>
            ) : (
              <Text color={C.fg}>
                {batch.done + batch.failed} of {batch.ids.length} done · {fmtTime(batch.wallMs)} so far
                {batch.cost && (
                  <Text>
                    {' · '}
                    <Text color={C.money}>{fmtCost(batch.cost)}</Text>
                  </Text>
                )}
              </Text>
            ),
          ),
        )}
        {cardBottom('batch', C.frame)}
      </Box>
    )

    // ================= DONE =================
    const showAll = v.isDoneAll === true
    const doneLimit = showAll ? finished.length : open.length > 0 ? 3 : 5
    const { done: okCount, failed: badCount } = facts.crew
    const doneCard = finished.length > 0 && (
      <Box key="done" flexDirection="column">
        {cardTop(
          'done',
          C.frame,
          <Text>
            <Text bold color={C.ok}>
              DONE
            </Text>
            <Text color={C.ok}> {finished.length}</Text>
          </Text>,
          cellsOf(`DONE ${finished.length}`),
          <Box flexDirection="row">
            <Text>
              <Text color={C.ok}>✓{okCount}</Text>
              {badCount ? <Text color={C.bad}> ✗{badCount}</Text> : ''}
              <Text color={C.muted}> · </Text>
            </Text>
            <Button
              key="fold-done"
              label={showAll ? '▾' : '▸'}
              plain
              hotkey="f"
              onPress={() => void update($, view, prev => ({ ...prev, isDoneAll: !showAll })).catch(() => undefined)}
            />
          </Box>,
          // The fold Button draws as "f: ▸".
          cellsOf(`✓${okCount}${badCount ? ` ✗${badCount}` : ''} · `) + 4,
        )}
        {finished.slice(0, doneLimit).map(a => shortRow(a, C.frame))}
        {finished.length > doneLimit &&
          cardRow(
            'done-more',
            C.frame,
            line('done-more-t', <Text color={C.faint}>  + {finished.length - doneLimit} older</Text>),
            fixed('done-more-r', <Text color={C.muted}>f: show all</Text>),
          )}
        {cardBottom('done', C.frame)}
      </Box>
    )

    // ================= FILES: the figures the tree card shows =================
    const ownerColor = whoColor
    const filesMeta = `${facts.files.edited} edit · ${facts.files.read} read`

    // ================= REQUESTS =================
    const { open: openAsks, late: lateAsks, newestClosed, earlierClosed, done: doneCount, answered: answeredCount } = facts.asks
    const lateCount = lateAsks.length
    const shownOpen = openAsks.slice(-6)
    const ASK_W = Math.max(10, inner - 2 - 4 - 6)
    const asksMeta = `✓${doneCount}${answeredCount ? ` · ↩${answeredCount}` : ''} · ${openAsks.length} open${lateCount ? ` · ! ${lateCount} late` : ''}`
    const openAskRows = (x: Ask) => {
      const late = lateAsks.includes(x)
      const lines = wrapWords(shownAsk(x.text), ASK_W, 2)
      const mark = x.status === 'partial' ? '◐' : late ? '!' : '○'
      const color = late || x.status === 'partial' ? C.warn : C.fg
      return (
        <Box key={`ask-${x.id}`} flexDirection="column">
          {cardRow(
            `ask-${x.id}-r`,
            C.frame,
            fixed(`ask-${x.id}-m`, <Text bold={late} color={color}>{mark} </Text>),
            line(
              `ask-${x.id}-t`,
              <Text color={color}>
                <Text color={C.muted}>{x.id.padEnd(3)} </Text>
                {lines[0] ?? ''}
              </Text>,
            ),
            fixed(`ask-${x.id}-a`, <Text color={late ? C.warn : C.muted}> {fmtAge(now - x.at).padStart(4)}</Text>),
          )}
          {lines.slice(1).map((l, k) =>
            cardRow(`ask-${x.id}-w${k}`, C.frame, line(`ask-${x.id}-wt${k}`, <Text color={color}>{'      '}{l}</Text>)),
          )}
        </Box>
      )
    }
    const asksCard = askList.length > 0 && (
      <Box key="asks" flexDirection="column">
        {cardTop(
          'asks',
          lateCount ? C.warn : C.frame,
          <Text>
            <Text bold color={C.fg}>
              REQUESTS
            </Text>
            <Text color={C.fg}> {askList.length}</Text>
          </Text>,
          cellsOf(`REQUESTS ${askList.length}`),
          <Text color={lateCount ? C.warn : C.muted}>{asksMeta}</Text>,
          cellsOf(asksMeta),
        )}
        {openAsks.length > shownOpen.length &&
          cardRow('asks-older', C.frame, line('asks-older-t', <Text color={C.faint}>  + {openAsks.length - shownOpen.length} older open</Text>))}
        {shownOpen.map(openAskRows)}
        {newestClosed &&
          cardRow(
            'ask-done',
            C.frame,
            fixed(
              'ask-done-m',
              <Text color={newestClosed.status === 'done' ? C.ok : C.muted}>
                {newestClosed.status === 'dropped' ? '✗' : newestClosed.status === 'answered' ? '↩' : '✓'}{' '}
              </Text>,
            ),
            line(
              'ask-done-t',
              <Text color={C.fg2}>
                <Text color={C.muted}>{newestClosed.id.padEnd(3)} </Text>
                {shownAsk(newestClosed.text)}
              </Text>,
            ),
            fixed('ask-done-a', <Text color={C.muted}> {fmtAge(now - (newestClosed.doneAt ?? newestClosed.at)).padStart(4)}</Text>),
          )}
        {newestClosed?.proof &&
          cardRow('ask-done-p', C.frame, line('ask-done-pt', <Text color={C.muted}>{'    ↳ '}{newestClosed.proof}</Text>))}
        {earlierClosed > 0 &&
          cardRow('asks-earlier', C.frame, line('asks-earlier-t', <Text color={C.faint}>  + {earlierClosed} earlier closed</Text>))}
        {cardBottom('asks', lateCount ? C.warn : C.frame)}
      </Box>
    )

    // ================= COMMENTARY =================
    const talkCard = isTalkOn && (
      <Box key="talk" flexDirection="column">
        {cardTop(
          'talk',
          C.frame,
          <Text bold color={C.brand}>
            COMMENTARY
          </Text>,
          cellsOf('COMMENTARY'),
          <Text color={C.muted}>/mission-talk off</Text>,
          cellsOf('/mission-talk off'),
        )}
        {talkLines.length === 0 &&
          cardRow('talk-none', C.frame, line('talk-none-t', <Text italic color={C.muted}>the first call comes after this turn…</Text>))}
        {talkLines.slice(-3).map((l, i) =>
          cardRow(
            `talk-${i}`,
            C.frame,
            line(
              `talk-${i}-t`,
              <Text>
                <Text color={C.muted}>{fmtAge(now - l.at).padStart(4)} </Text>
                <Text italic color={C.fg}>
                  {l.text}
                </Text>
              </Text>,
            ),
          ),
        )}
        {cardBottom('talk', C.frame)}
      </Box>
    )

    // ================= ACTIVITY =================
    const allTools = facts.activity
    // One row of squares: the recent rhythm.
    const cells = squares(allTools.slice(-inner), inner)
    const counts = kindCounts(allTools)
    const LABEL_W = Math.max(10, Math.min(22, Math.floor(inner * 0.4)))
    const OWNER_W = 10
    const barW = Math.max(4, inner - OWNER_W - LABEL_W - 6 - 3)
    const picks = activityRows(
      allTools.map(r => ({
        id: `${r.owner}-${r.id}`,
        tool: r.tool,
        label: callLabel(r),
        owner: r.owner,
        status: r.status,
        startedAt: r.startedAt ?? now,
        endedAt: r.endedAt,
      })),
      now,
      LABEL_W,
      barW,
      6,
    )
    const activityCard = (
      <Box key="activity" flexDirection="column">
        {cardTop(
          'activity',
          C.frame,
          <Text bold color={C.pace}>
            ACTIVITY
          </Text>,
          cellsOf('ACTIVITY'),
          <Text color={C.muted}>{`${allTools.length} recent`}</Text>,
          cellsOf(`${allTools.length} recent`),
        )}
        {cells.length === 0 && cardRow('act-none', C.frame, line('act-none-t', <Text color={C.muted}>no tool calls yet</Text>))}
        {cells.slice(-1).map((row, i) =>
          cardRow(
            `sq-${i}`,
            C.frame,
            line(
              `sq-${i}-t`,
              <Text>
                {row.map((c, k) => (
                  <Text key={`sq-${i}-${k}`} color={c.color}>
                    {c.glyph}
                  </Text>
                ))}
              </Text>,
            ),
          ),
        )}
        {counts.kinds.length > 0 &&
          cardRow(
            'act-counts',
            C.frame,
            line(
              'act-counts-t',
              <Text>
                {counts.kinds.map((k, i) => (
                  <Text key={`cnt-${k.kind}`}>
                    {i > 0 ? <Text color={C.faint}> · </Text> : ''}
                    <Text color={k.color}>{k.kind} </Text>
                    <Text color={C.fg}>{k.n}</Text>
                  </Text>
                ))}
                {counts.failed > 0 && (
                  <Text>
                    <Text color={C.faint}> · </Text>
                    <Text bold color={C.bad}>
                      ✗ {counts.failed} failed
                    </Text>
                  </Text>
                )}
              </Text>,
            ),
          )}
        {picks.length > 0 && cardRow('act-gap', C.frame, line('act-gap-t', <Text color={C.faint}>{'┄'.repeat(200)}</Text>))}
        {picks.map(r =>
          cardRow(
            `act-${r.id}`,
            C.frame,
            line(
              `act-${r.id}-t`,
              <Text>
                <Text color={whoColor(r.owner)}>{fitTo(whoName(r.owner), OWNER_W - 1)} </Text>
                <Text color={r.why === 'fail' ? C.bad : C.fg2}>{r.label} </Text>
                <Text color={r.color}>{r.bar}</Text>
                <Text color={r.why === 'run' ? C.warn : C.muted}>{r.dur} </Text>
                <Text color={r.markColor}>{r.mark}</Text>
              </Text>,
            ),
          ),
        )}
        {cardBottom('activity', C.frame)}
      </Box>
    )
    const msgLines = arcs(messages, Object.fromEntries(list.map(a => [a.id, a])), now)
    const msgCard = msgLines.length > 0 && (
      <Box key="msgs" flexDirection="column">
        {cardTop(
          'msgs',
          C.frame,
          <Text bold color={C.pace}>
            MESSAGES
          </Text>,
          cellsOf('MESSAGES'),
          <Text color={C.muted}>{`${messages.length}`}</Text>,
          cellsOf(`${messages.length}`),
        )}
        {msgLines.slice(-8).map((t2, i) => cardRow(`msg-${i}`, C.frame, line(`msg-${i}-t`, <Text color={C.fg2}>{t2}</Text>)))}
        {cardBottom('msgs', C.frame)}
      </Box>
    )

    // ================= FILES: the touched files as a tree =================
    // Shorter while helpers run; it sits last, under everything else.
    const tree = treeLines(touched, inner, { maxLines: open.length ? 8 : 16, now, home: homeDir, drives: isWindows })
    const treeCard = (
      <Box key="tree" flexDirection="column">
        {cardTop(
          'tree',
          C.frame,
          <Text>
            <Text bold color={C.edit}>
              FILES
            </Text>
            <Text color={C.edit}> {touched.length}</Text>
          </Text>,
          cellsOf(`FILES ${touched.length}`),
          <Text color={C.muted}>{filesMeta}</Text>,
          cellsOf(filesMeta),
        )}
        {tree.length === 0 && cardRow('tree-none', C.frame, line('tree-none-t', <Text color={C.muted}>nothing touched yet</Text>))}
        {tree.map((l2, i) => {
          const nameColor = l2.more
            ? C.faint
            : l2.clash
              ? C.warn
              : l2.root
                ? C.brand
                : l2.isDir
                  ? l2.dim
                    ? C.muted
                    : C.pace
                  : l2.kind === 'edit'
                    ? C.fg
                    : C.muted
          const right = l2.isDir || l2.root || l2.more ? (l2.count !== undefined ? String(l2.count) : '') : whoName(l2.owner ?? '')
          return cardRow(
            `tree-${i}`,
            C.frame,
            line(
              `tree-${i}-t`,
              <Text>
                <Text color={C.faint}>{l2.indent}</Text>
                <Text bold={l2.root === true} color={nameColor}>
                  {l2.clash && !l2.isDir ? '! ' : ''}
                  {l2.name}
                </Text>
              </Text>,
            ),
            fixed(
              `tree-${i}-r`,
              <Text>
                <Text color={l2.isDir || l2.root ? C.muted : ownerColor(l2.owner ?? '')}> {fitTo(right, 10)}</Text>
                <Text color={C.muted}>{(l2.age ?? '').padStart(4)}</Text>
              </Text>,
            ),
          )
        })}
        {cardBottom('tree', C.frame)}
      </Box>
    )

    // ================= PIPELINE =================
    // This session's run gets a card; any other run, and a short pane, two rows.
    const run = facts.pipe
    const PIPE_COLOR: Record<PipeTone, string> = { plain: C.fg, ask: C.warn, bad: C.bad }
    const isShort = (e.props.scroll?.bodyRows ?? SHORT_ROWS) < SHORT_ROWS
    const pipeCard =
      run &&
      (run.isOurs && !isShort ? (
        <Box key="pipe" flexDirection="column">
          {cardTop(
            'pipe',
            C.frame,
            <Text bold color={C.pace}>
              PIPELINE
            </Text>,
            cellsOf('PIPELINE'),
            <Text color={C.muted}>{run.age}</Text>,
            cellsOf(run.age),
          )}
          {cardRow(
            'pipe-now',
            C.frame,
            line('pipe-now-t', <Text color={PIPE_COLOR[run.tone]}>{run.now}</Text>),
          )}
          {cardRow(
            'pipe-run',
            C.frame,
            line('pipe-run-t', <Text color={C.fg2}>{run.feature}</Text>),
            run.place && fixed('pipe-run-r', <Text color={C.muted}>  {run.place}</Text>),
          )}
          {run.waits && cardRow('pipe-waits', C.frame, line('pipe-waits-t', <Text color={C.muted}>{run.waits}</Text>))}
          {cardBottom('pipe', C.frame)}
        </Box>
      ) : (
        <Box key="pipe" flexDirection="column">
          <Box key="pipe-run" flexDirection="row" width={cols}>
            {line(
              'pipe-run-t',
              <Text>
                <Text bold color={C.pace}>
                  {' '}PIPELINE{' '}
                </Text>
                <Text color={C.fg2}>{run.feature}</Text>
              </Text>,
            )}
            {fixed('pipe-run-r', <Text color={C.muted}>  {run.age} </Text>)}
          </Box>
          <Box key="pipe-now" flexDirection="row" width={cols}>
            {line('pipe-now-t', <Text color={run.isOurs ? PIPE_COLOR[run.tone] : C.muted}> {pipeRow(run)}</Text>)}
          </Box>
        </Box>
      ))

    // ================= TEAM =================
    const teamRow = facts.team && (
      <Box key="team" flexDirection="row" width={cols}>
        {fixed(
          'team-t',
          <Text bold color={C.pace}>
            {' '}TEAM{'  '}
          </Text>,
        )}
        {fixed('team-b', <Button key="team-status" label={`insert ${TEAM_STATUS}`} plain hotkey="t" onPress={teamStatus} />)}
      </Box>
    )

    return (
      <Box flexDirection="column">
        {needsRow}
        {header}
        {mainBlock}
        {pipeCard}
        {teamRow}
        {asksCard}
        {helpersCard}
        {/* The batch's lanes once it ended; while it runs, HELPERS tells it. */}
        {open.length === 0 && batchCard}
        {doneCard}
        {talkCard}
        {activityCard}
        {msgCard}
        {treeCard}
      </Box>
    )
  })

  // A band above the prompt: the crew at a glance. One line; the least
  // important parts drop first when the column is narrow.
  on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
    // The pane opens itself once, and only beside a fullscreen transcript: the clock opens it.
    if (e.viewport?.isFullscreen === true) wantsOpen = true

    const list: AgentRun[] = await read($, agents)
    const v: View = await read($, view)
    if (e.props.hasSurvey || list.length === 0 || v.isBandHidden) return next(e)

    const now = await $.clock.now()
    const u: Usage = await read($, usage)
    // Written by the clock only when it changes: the band never redraws per tick.
    const isTold = (await read($, waitN)) > 0
    const mm = await read($, main)
    const band = bandOf({ main: mm, agents: list, asks: await read($, asks), usage: u, samples: await read($, hist), isTold }, now)
    const hide = () => void update($, view, prev => ({ ...prev, isBandHidden: true })).catch(() => undefined)
    // On the desktop the pane may be open behind another tab, so there the button only opens.
    if (e.surface === 'desktop')
      return desktopBand($.ui.resolve(e), { band, main: mm, usage: u, bodyColumns: e.props.bodyColumns || 80, now }, { open: () => void openPane($, true).catch(() => undefined), hide })

    const els = $.ui.resolve(e)
    const { Box, Text, Button } = els
    const Client = e.surface === 'terminal' && 'Client' in els ? els.Client : undefined
    const { crew, needs, last } = band
    const { states, done, failed, lead } = crew
    const { burn, isSpending, fiveHour } = band.limits
    const isAsked = needs.length > 0
    // The spinner takes 2 cells, the two buttons 10.
    const room = (e.props.bodyColumns || 80) - 12
    // A long name gives way, so what is asked stays in sight.
    const nameRoom = Math.min(NEED_NAME, room - cellsOf('◆ ◕o◕ !  needs you'))
    const nameOf = (name: string) => (cellsOf(name) <= nameRoom ? name : nameRoom < NEED_NAME_LEAST ? '' : `${cutCells(name, nameRoom - 1)}…`)
    const asked = isAsked ? `! ${needLine(needs.map(n => ({ ...n, name: nameOf(n.name) })))}` : ''
    const late = band.late ? `  ! ${lateText(band.late)}` : ''

    // A held or resting helper is neither working nor done.
    const face = isAsked ? '◕o◕' : lead ? '◉‿◉' : states.length ? '˘_˘' : failed && !done ? 'x_x' : '^‿^'
    const status = isAsked ? band.others : band.status
    const statusColor = states.length ? (lead ? C.run : C.muted) : band.status === 'all done' ? C.ok : C.muted
    const counts = `✓${done}${failed ? ` ✗${failed}` : ''}`
    // The band has no room to say "unknown": a figure nobody has is left out.
    const money = u.cost ? `${fmtCost(u.cost)}${burn && isSpending ? ` · ${fmtCost(burn)}/h` : ''}` : ''

    // Parts that may drop, least important first.
    type Part = { key: string; text: string; node: RenderChildren }
    const sep = <Text color={C.faint}>{'  │  '}</Text>
    const parts: Part[] = []
    const { percent, fill = 0 } = band.context
    const near = nearText(band.context)
    if (!near && percent !== undefined)
      parts.push({
        key: 'ctx',
        text: `  │  ctx ▰▰▰▰▰▰ ${percent}%`,
        node: (
          <Text key="b-ctx">
            {sep}
            <Text color={C.muted}>ctx </Text>
            <Text color={ctxColor(fill)}>{bar(percent, 6, '▰', '▱')}</Text>
            <Text color={C.muted}> {percent}%</Text>
          </Text>
        ),
      })
    if (crew.isOn && fiveHour?.outMs !== undefined)
      parts.push({
        key: 'five',
        text: `  │  5h ${Math.round(fiveHour.percent)}% · out in ${fmtEta(fiveHour.outMs)}`,
        node: (
          <Text key="b-five">
            {sep}
            <Text color={C.warn}>
              5h {Math.round(fiveHour.percent)}% · out in {fmtEta(fiveHour.outMs)}
            </Text>
          </Text>
        ),
      })
    const lastPar = last?.parallelism === undefined ? '' : `${last.parallelism.toFixed(1)}×`
    if (last)
      parts.push({
        key: 'batch',
        text: `  │  last batch ${lastPar}${lastPar ? ' · ' : ''}${fmtTime(last.wallMs)}`,
        node: (
          <Text key="b-batch">
            {sep}
            <Text color={C.muted}>last batch </Text>
            {lastPar ? (
              <Text bold color={C.ok}>
                {lastPar}
              </Text>
            ) : (
              ''
            )}
            <Text color={C.muted}>{lastPar ? ' · ' : ''}{fmtTime(last.wallMs)}</Text>
          </Text>
        ),
      })
    // Its last room: this one goes after every other.
    if (near)
      parts.push({
        key: 'ctx',
        text: `  │  ${near}`,
        node: (
          <Text key="b-ctx">
            {sep}
            <Text color={C.bad}>{near}</Text>
          </Text>
        ),
      })
    const fixed = cellsOf(`◆ ${face} ${[asked, status].filter(Boolean).join('  ')}${late}  ${counts}${money ? `  │  ${money}` : ''}`)
    // Drop the ctx bar first, then the forecast or batch, then the counts.
    let kept = [...parts]
    const width = () => fixed + kept.reduce((n, p) => n + cellsOf(p.text), 0)
    while (kept.length && width() > room) kept = kept.slice(1)
    const showCounts = fixed <= room

    return (
      <Box flexDirection="row">
        {lead && Client && (
          <Box flexShrink={0} width={2}>
            <Client key="mc-spin" module="./robot-clip.ts" props={{ ...spinClip(SPIN, C.run), isStill: !motionOn || (await read($, motion)).isLess }} width={1} height={1} />
          </Box>
        )}
        <Box flexGrow={1} flexShrink={1}>
          <Text wrap="truncate-end">
            <Text color={C.brand}>◆ </Text>
            <Text color={isAsked ? C.warn : (lead?.color ?? C.ok)}>{face} </Text>
            {isAsked && (
              <Text bold color={C.warn}>
                {asked}
                {status ? '  ' : ''}
              </Text>
            )}
            <Text bold={!isAsked} color={statusColor}>
              {status}
            </Text>
            {late && (
              <Text bold color={C.warn}>
                {late}
              </Text>
            )}
            {showCounts && (
              <Text>
                <Text color={C.ok}>{'  '}✓{done}</Text>
                {failed ? <Text color={C.bad}> ✗{failed}</Text> : ''}
              </Text>
            )}
            {kept.map(p => p.node)}
            {money ? sep : ''}
            {money ? <Text color={C.money}>{money}</Text> : ''}
          </Text>
        </Box>
        <Box flexShrink={0} flexDirection="row">
          <Text> </Text>
          <Button key="mc-open" label="open" plain hotkey="o" onPress={() => void togglePane($).catch(() => undefined)} />
          <Text> </Text>
          <Button key="mc-hide" label="✕" plain role="dismiss" onPress={hide} />
        </Box>
      </Box>
    )
  })
}

// Pad or cut a string to exactly n cells.
function fitTo(s: string, n: number): string {
  const cells = [...s]
  return cells.length > n ? cells.slice(0, n - 1).join('') + '…' : s + ' '.repeat(n - cells.length)
}

function todosOf(e: unknown): Todo[] | undefined {
  const raw = (e as { todos?: unknown }).todos
  if (!Array.isArray(raw)) return undefined
  return raw
    .filter((x): x is Record<string, unknown> => typeof x === 'object' && x !== null)
    .map(x => ({
      content: typeof x.content === 'string' ? x.content : '',
      status: typeof x.status === 'string' ? x.status : '',
      activeForm: typeof x.activeForm === 'string' ? x.activeForm : undefined,
    }))
}
