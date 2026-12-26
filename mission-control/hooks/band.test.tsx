// The band above the prompt: its facts (bandOf in selectors.ts), and the
// Desktop's drawing of it (desktop-band.tsx). The terminal's drawing is held
// scene by scene in terminal.test.tsx.
import { expect, test } from 'claude-code/testing'
import type { TestBody } from 'claude-code/testing'
import type { On } from 'claude-code'

import type { AgentRun, Ask, MainLoop, Sample, Usage } from '../types'
import { desktopBand } from './desktop-band'
import { bandOf, needLine } from './selectors'

const ENGINE = { timeoutMs: 15_000 }
const NOW = 1_760_000_000_000
const SEC = 1000
const MIN = 60 * SEC

type Engine = Parameters<TestBody>[0]
type Node = { type: string; props?: Record<string, unknown>; children?: (Node | string)[] }

const run = (id: string, over: Partial<AgentRun> = {}): AgentRun => ({
  id,
  type: 'Explore',
  description: `task ${id}`,
  model: 'claude-opus-5-5',
  color: '#4fd6e8',
  role: 'scout',
  status: 'running',
  startedAt: NOW - MIN,
  ctxTokens: 0,
  ctxHist: [],
  toolCount: 0,
  tools: [],
  ...over,
})
const ended = (id: string, over: Partial<AgentRun> = {}): AgentRun => run(id, { status: 'done', endedAt: NOW - 10 * SEC, ...over })
const asking = (id: string, over: Partial<AgentRun> = {}): AgentRun => run(id, { waitSince: NOW - 10 * SEC, waitTool: 'Bash', ...over })
const loop = (over: Partial<MainLoop> = {}): MainLoop => ({ isBusy: true, turnStartedAt: NOW - 2 * MIN, toolCount: 0, tools: [], todos: [], model: 'claude-opus-5-6', ...over })
const REST = loop({ isBusy: false, turnEndedAt: NOW - SEC })
const ask = (id: string, over: Partial<Ask> = {}): Ask => ({ id, text: `ask ${id}`, status: 'open', at: NOW - 5 * MIN, ...over })

type Session = { main?: MainLoop; agents?: AgentRun[]; asks?: Ask[]; usage?: Partial<Usage>; samples?: Sample[]; isTold?: boolean; bodyColumns?: number }
const factsOf = (s: Session) =>
  bandOf(
    { main: s.main ?? loop(), agents: s.agents ?? [], asks: s.asks ?? [], usage: { startedAt: NOW - 60 * MIN, ...s.usage }, samples: s.samples ?? [], isTold: s.isTold ?? true },
    NOW,
  )

// --- the facts

test('band: "all done" is said only when nothing is left', async () => {
  const over = [ended('a'), ended('b')]
  expect(factsOf({ main: REST, agents: over }).status).toBe('all done')
  // Main goes on, a request is left behind, a helper failed: the helpers ended, and that is all there is to say.
  expect(factsOf({ agents: over }).status).toBe('helpers ended')
  expect(factsOf({ main: REST, agents: over, asks: [ask('x')] }).status).toBe('helpers ended')
  expect(factsOf({ main: REST, agents: [...over, ended('c', { status: 'failed' })] }).status).toBe('helpers ended')
  // A request that came in after main's turn is not left behind, and not done either.
  expect(factsOf({ main: REST, agents: over, asks: [ask('x', { at: NOW })] }).status).toBe('helpers ended')
  expect(factsOf({ main: REST, agents: [...over, run('d')] }).status).toBe('1 working')
})

test('band: the last batch is told of once no helper is at work', async () => {
  // Over for a minute: the next helper starts a batch of its own.
  const past = { startedAt: NOW - 3 * MIN, endedAt: NOW - MIN }
  const over = [ended('a', past), ended('b', past)]
  expect(factsOf({ agents: over }).last?.wallMs).toBe(2 * MIN)
  expect(factsOf({ agents: [...over, run('c', { startedAt: NOW - 5 * SEC })] }).last).toBeUndefined()
})

test('band: a wait is named only while the engine says that the session waits', async () => {
  const s = { main: loop({ waitSince: NOW - 5 * SEC, waitTool: 'Bash' }), agents: [asking('a'), run('b')] }
  const told = factsOf(s)
  expect(told.needs.map(n => n.owner)).toEqual(['a', 'main'])
  expect(told.others).toBe('1 working')
  const untold = factsOf({ ...s, isTold: false })
  expect(untold.needs).toEqual([])
  expect(untold.status).toBe('2 working')
})

test('band: one wait has its name, two are a number', async () => {
  expect(needLine(factsOf({ agents: [asking('a')] }).needs)).toBe('task a needs you · OK for Bash')
  expect(needLine(factsOf({ agents: [asking('a', { waitTool: 'ExitPlanMode' })] }).needs)).toBe('task a needs you · a plan')
  // One of two may be answered already, and the engine does not say which.
  expect(needLine(factsOf({ agents: [asking('a'), asking('b')] }).needs)).toBe('2 need you')
  expect(needLine([])).toBe('')
})

// --- the Desktop's drawing

/** Draws bands made here through the engine's own check of a tree: no helper ran, so the mod itself passes. */
function studio($: Engine, on: On): (s: Session) => Promise<Seen> {
  let now: Session = {}
  on('ui.render', { component: 'AbovePrompt' }, ($$, e) => {
    if (e.surface !== 'desktop') throw new Error('the studio draws the desktop')
    const s = { bodyColumns: 100, ...now }
    return desktopBand(
      $$.ui.resolve(e),
      { band: factsOf(s), main: s.main ?? loop(), usage: { startedAt: NOW - 60 * MIN, ...s.usage }, bodyColumns: s.bodyColumns, now: NOW },
      { open: () => undefined, hide: () => undefined },
    )
  })
  return async s => {
    now = s
    const bodyColumns = s.bodyColumns ?? 100
    const ui = await $.ui.mount({
      plugin: 'mission-control', component: 'AbovePrompt', surface: 'desktop',
      props: { hasSurvey: false, isCollapsed: false, isWorking: true, maxRows: 4, bodyColumns, scroll: { offset: 0, bodyRows: 4 }, view: {} },
    } as never)
    const root = (await ui.drawn()) as Node
    await ui.unmount()
    return seen(root)
  }
}

type Seen = { row: Node; nodes: Node[]; at: (key: string) => string; keys: string[]; picture: string; all: string }
const textOf = (n: Node | string): string => (typeof n === 'string' ? n : (n.children ?? []).map(textOf).join(' '))
const clean = (s: string): string => s.replace(/\s+/g, ' ').trim()
function seen(root: Node): Seen {
  const nodes: Node[] = []
  const walk = (n: Node | string): void => {
    if (typeof n === 'string') return
    nodes.push(n)
    for (const c of n.children ?? []) walk(c)
  }
  walk(root)
  const row = nodes.find(n => (n.children ?? []).some(c => typeof c !== 'string' && c.props?.key === 'band-words'))
  if (!row) throw new Error(`no band drawn: ${JSON.stringify(root).slice(0, 300)}`)
  const keys = nodes.map(n => n.props?.key).filter((k): k is string => typeof k === 'string')
  return {
    row, nodes, keys,
    at: key => {
      const n = nodes.find(x => x.props?.key === key)
      return n ? clean(textOf(n)) : ''
    },
    picture: String(nodes.find(n => n.type === 'Svg')?.props?.alt),
    all: clean(textOf(root)),
  }
}

const USAGE: Partial<Usage> = { ctxPercent: 42, cost: { usd: 1.2, isGuess: true }, fiveHour: 61, fiveReset: new Date(NOW + 60 * MIN).toISOString() }
const FAST: Sample[] = [
  { at: NOW - 20 * MIN, costUsd: 0.2, fiveHour: 30 },
  { at: NOW - 10 * MIN, costUsd: 0.7, fiveHour: 45 },
  { at: NOW, costUsd: 1.2, fiveHour: 61 },
]
const BUSY: Session = { agents: [ended('ok'), ended('bad', { status: 'failed' }), run('a'), run('b')], usage: USAGE, samples: FAST }
const SCENES: Record<string, Session> = {
  'helpers at work': BUSY,
  'one needs you': { ...BUSY, agents: [...(BUSY.agents ?? []), asking('c')] },
  'main needs you': { ...BUSY, main: loop({ waitSince: NOW - 5 * SEC, waitTool: 'AskUserQuestion' }) },
  'two need you': { ...BUSY, agents: [asking('c'), asking('d')] },
  'all rest': { ...BUSY, agents: [run('h', { status: 'idle', held: 'idle' })] },
  'all over': { main: REST, agents: [ended('a'), ended('b')], usage: USAGE },
  'left behind': { main: REST, agents: [ended('a')], asks: [ask('x'), ask('y')], usage: USAGE },
  'nothing known': { agents: [run('a', { description: '' })] },
}

test('desktop band: every state draws, on a wide and a narrow column', ENGINE, async ($, on) => {
  const draw = studio($, on)
  for (const [name, s] of Object.entries(SCENES))
    for (const bodyColumns of [140, 60, 30, 10]) {
      const b = await draw({ ...s, bodyColumns })
      expect(`${name} ${b.keys.includes('mc-open') && b.keys.includes('mc-hide')}`).toBe(`${name} true`)
    }
})

// The app keeps the band beside its permission card. A row that grew by a line
// would move the card's buttons under the pointer.
test('desktop band: it is one row in every state, and no text of it wraps', ENGINE, async ($, on) => {
  const draw = studio($, on)
  for (const s of Object.values(SCENES))
    for (const bodyColumns of [140, 60, 30]) {
      const b = await draw({ ...s, bodyColumns })
      expect(b.nodes.some(n => /column/.test(String(n.props?.flexDirection)) || n.props?.flexWrap !== undefined)).toBe(false)
      for (const n of b.nodes.filter(x => x.type === 'Text')) expect(n.props?.wrap).toBe('truncate-end')
      const pictures = b.nodes.filter(n => n.type === 'Svg')
      expect(pictures.map(n => n.props?.height)).toEqual([20])
      // What the app asks of a row it lays out as its own: words first, then the buttons, and nothing on the row but order and space, not even a key.
      expect(Object.keys(b.row.props ?? {}).sort()).toEqual(['alignItems', 'flexDirection', 'gap'])
      const [words, ...buttons] = (b.row.children ?? []) as Node[]
      // It asks for no width, so the buttons never have to go to a second line.
      expect([words?.props?.width, words?.props?.flexGrow]).toEqual([0, 1])
      expect(buttons.map(n => [n.type, n.props?.key])).toEqual([['Button', 'mc-open'], ['Button', 'mc-hide']])
    }
})

test('desktop band: helpers at work: how many, what ended, and the robot of the newest', ENGINE, async ($, on) => {
  const draw = studio($, on)
  const b = await draw({ ...BUSY, bodyColumns: 140 })
  expect(b.at('band-now')).toBe('2 working')
  expect(b.at('band-done')).toBe('1 done')
  expect(b.at('band-failed')).toBe('1 failed')
  expect(b.at('band-five')).toMatch(/^5h limit 61%, out in /)
  expect(b.at('band-ctx')).toBe('Context 42%')
  expect(b.at('band-cost')).toBe('~$1.20?')
  expect(b.picture).toBe('task b: Thinking')
  expect(b.all).not.toMatch(/needs you|all done|[◆◉✓✗▰│]/)
  // A helper with no description goes by its type.
  expect((await draw({ ...SCENES['nothing known'] })).picture).toBe('Explore: Thinking')
})

test('desktop band: who needs you takes the place of the count, and the others follow', ENGINE, async ($, on) => {
  const draw = studio($, on)
  const one = await draw({ ...SCENES['one needs you'], bodyColumns: 140 })
  expect(one.at('band-now')).toBe('task c needs you OK for Bash')
  expect(one.at('band-others')).toBe('2 working')
  expect(one.picture).toBe('task c: Needs you')
  const main = await draw({ ...SCENES['main needs you'], bodyColumns: 140 })
  expect(main.at('band-now')).toBe('Main needs you a question')
  expect(main.picture).toBe('Main: Needs you')
  const two = await draw({ ...SCENES['two need you'], bodyColumns: 140 })
  expect(two.at('band-now')).toBe('2 need you')
})

test('desktop band: the robot needs you only where the words say so', ENGINE, async ($, on) => {
  const b = await studio($, on)({ agents: [asking('a')], isTold: false })
  expect(b.at('band-now')).toBe('1 working')
  expect(b.picture).toBe('task a: Working')
})

test('desktop band: at rest it says so, and what was left behind', ENGINE, async ($, on) => {
  const draw = studio($, on)
  const over = await draw({ ...SCENES['all over'], bodyColumns: 140 })
  expect(over.at('band-now')).toBe('All done')
  expect(over.at('band-done')).toBe('2 helpers')
  expect((await draw({ ...SCENES['all over'], agents: [ended('a')] })).at('band-done')).toBe('1 helper')
  expect(over.at('band-batch')).toMatch(/^last batch /)
  expect(over.picture).toBe('task b: Done')
  const left = await draw({ ...SCENES['left behind'], bodyColumns: 140 })
  expect(left.at('band-now')).toBe('Helpers ended')
  expect(left.at('band-late')).toBe('2 requests open')
  expect((await draw({ ...SCENES['left behind'], asks: [ask('x')], bodyColumns: 140 })).at('band-late')).toBe('1 request open')
})

test('desktop band: as the column gets narrow the figures go, the least needed first', ENGINE, async ($, on) => {
  const draw = studio($, on)
  const figures = async (bodyColumns: number) => (await draw({ ...BUSY, bodyColumns })).keys.filter(k => /^band-(?!now|robot|words)/.test(k)).map(k => k.slice(5))
  const all = await figures(140)
  expect(all).toEqual(['failed', 'done', 'five', 'cost', 'ctx'])
  let before = all
  for (let columns = 139; columns >= 10; columns--) {
    const now = await figures(columns)
    // Only the last ones go, and none comes back.
    expect(now).toEqual(before.slice(0, now.length))
    before = now
  }
  expect(before).toEqual([])
})

test('desktop band: a name opens on the side its script does, and gives way before "needs you" does', ENGINE, async ($, on) => {
  const draw = studio($, on)
  const b = await draw({ agents: [asking('c', { description: 'مراجعة الاختبارات' })] })
  const name = b.nodes.find(n => n.type === 'Text' && clean(textOf(n)) === 'مراجعة الاختبارات')
  expect(name?.props?.dir).toBe('rtl')
  const box = b.nodes.find(n => n.type === 'Box' && n.props?.key === 'band-name')
  expect([box?.props?.flexShrink, box?.props?.minWidth]).toEqual([1, 0])
  const word = b.nodes.find(n => n.type === 'Box' && n.props?.key === 'band-need')
  expect(word?.props?.flexShrink).toBe(0)
  // A column with no room for a name says only what matters.
  const tiny = await draw({ agents: [asking('c')], bodyColumns: 24 })
  expect(tiny.at('band-now')).toBe('Needs you')
})
