// The Desktop's drawing of the pane (desktop-pane.tsx).
//
// Most tests hand it a session made here and let the engine draw it: one prop
// the engine refuses blanks the whole pane, and an older version refuses props
// a newer one takes. The rest play a session through the mod itself.
import { expect, mock, test } from 'claude-code/testing'
import type { TestBody } from 'claude-code/testing'
import type { Args, On } from 'claude-code'

import type { AgentRun, Ask, Compaction, ContextRoom, FileTouch, MainLoop, Msg, PipeCard, PipeRun, Sample, StepTrack, TalkLine, ToolRow, Usage, View } from '../types'
import { desktopPane } from './desktop-pane'
import type { Acts, DesktopIn } from './desktop-pane'
import { paneOf } from './selectors'

const ENGINE = { timeoutMs: 15_000 }
const NOW = 1_760_000_000_000
const SEC = 1000
const MIN = 60 * SEC
const HOUR = 60 * MIN

type Engine = Parameters<TestBody>[0]
type Node = { type: string; props?: Record<string, unknown>; children?: (Node | string)[] }

// --- a session, by hand

const call = (id: string, over: Partial<ToolRow> = {}): ToolRow => ({ id, tool: 'Read', label: `${id}.ts`, status: 'ok', startedAt: NOW - 40 * SEC, endedAt: NOW - 37 * SEC, ...over })
const going = (id: string, over: Partial<ToolRow> = {}): ToolRow => ({ id, tool: 'Read', label: `${id}.ts`, status: 'run', startedAt: NOW - 3 * SEC, ...over })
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
const loop = (over: Partial<MainLoop> = {}): MainLoop => ({ isBusy: true, turnStartedAt: NOW - 2 * MIN, toolCount: 0, tools: [], todos: [], model: 'claude-opus-5-6', ...over })
const ask = (id: string, over: Partial<Ask> = {}): Ask => ({ id, text: `ask ${id}`, status: 'open', at: NOW - 5 * MIN, ...over })
const touch = (path: string, over: Partial<FileTouch> = {}): FileTouch => ({ path, kind: 'edit', at: NOW - MIN, owner: 'main', editors: ['main'], ...over })

const pipe = (over: Partial<PipeCard> = {}, isOurs = true): PipeRun => ({
  card: { session: 's-1', feature: '061-login', at: NOW - 5 * MIN, label: 'commit', position: 15, total: 20, state: 'at-gate', gate: 'commit', pending: 2, ...over },
  isOurs,
})

type Session = {
  main?: MainLoop
  agents?: AgentRun[]
  files?: FileTouch[]
  usage?: Partial<Usage>
  samples?: Sample[]
  asks?: Ask[]
  tracks?: Record<string, StepTrack>
  pipe?: PipeRun
  compactions?: Compaction[]
  talk?: TalkLine[]
  messages?: Msg[]
  isTalkOn?: boolean
  /** The person may see motion. */
  mayMove?: boolean
  view?: Partial<View>
  bodyColumns?: number
  placement?: string
}

const NO_ACTS: Acts = { toggle: () => undefined, toggleSection: () => undefined, showHelpers: () => undefined, showFinished: () => undefined, showMessages: () => undefined, teamStatus: () => undefined }

const inputOf = (s: Session): DesktopIn => {
  const main = s.main ?? loop({ isBusy: false })
  const agents = s.agents ?? []
  const files = s.files ?? []
  const usage: Usage = { startedAt: NOW - HOUR, ...s.usage }
  const asks = s.asks ?? []
  const tracks = s.tracks ?? {}
  return {
    facts: paneOf({ main, agents, files, usage, samples: s.samples ?? [], asks, tracks, pipe: s.pipe ?? null }, NOW),
    main,
    agents,
    files,
    usage,
    tracks,
    compactions: s.compactions ?? [],
    talk: s.isTalkOn ? (s.talk ?? []) : undefined,
    messages: s.messages ?? [],
    view: { expanded: '', isBandHidden: false, ...s.view },
    bodyColumns: s.bodyColumns ?? 56,
    placement: s.placement ?? 'dock',
    mayMove: s.mayMove ?? false,
    now: NOW,
  }
}

const site = (requestId: string, bodyColumns = 56, placement = 'dock') =>
  ({
    plugin: 'mission-control',
    component: 'Pane',
    requestId,
    surface: 'desktop',
    props: { title: 'Mission Control', isFocused: false, bodyColumns, placement, scroll: { offset: 0, bodyRows: 40 }, view: {} },
  }) as const

/** Draws sessions made here, under a pane of the test's own, through the engine's own check of a tree. */
function studio($: Engine, on: On): (s: Session) => Promise<Seen> {
  let now: Session = {}
  on('ui.render', { component: 'Pane', requestId: 'studio' }, ($$, e) => {
    if (e.surface !== 'desktop') throw new Error('the studio draws the desktop')
    return desktopPane($$.ui.resolve(e), inputOf(now), NO_ACTS)
  })
  return async s => {
    now = s
    const ui = await $.ui.mount(site('studio', s.bodyColumns, s.placement) as never)
    const root = (await ui.drawn()) as Node
    await ui.unmount()
    return seen(root)
  }
}

// --- reading a drawing

const textOf = (n: Node | string): string => (typeof n === 'string' ? n : n.type === 'Button' && !(n.children ?? []).length ? String(n.props?.label ?? '') : (n.children ?? []).map(textOf).join(' '))
const walk = (n: Node | string, see: (n: Node) => void): void => {
  if (typeof n === 'string') return
  see(n)
  for (const c of n.children ?? []) walk(c, see)
}
type Seen = { root: Node; at: (key: string) => string; keys: string[]; pictures: string[]; moving: string[]; all: string }
function seen(root: Node): Seen {
  const nodes: Node[] = []
  walk(root, n => nodes.push(n))
  return {
    root,
    at: key => {
      const n = nodes.find(x => x.props?.key === key)
      return n ? textOf(n).replace(/\s+/g, ' ').trim() : ''
    },
    keys: nodes.map(n => n.props?.key).filter((k): k is string => typeof k === 'string'),
    pictures: nodes.filter(n => n.type === 'Svg').map(n => String(n.props?.alt)),
    moving: nodes.filter(n => n.type === 'Svg' && String(n.props?.source).includes('<set ')).map(n => String(n.props?.alt)),
    all: textOf(root).replace(/\s+/g, ' ').trim(),
  }
}

const propOf = (s: Seen, key: string, prop: string): unknown => {
  let value: unknown
  walk(s.root, n => {
    if (n.props?.key === key) value = n.props[prop]
  })
  return value
}
const rowsOf = (s: Seen, kind: string): string[] => s.keys.filter(k => k.startsWith(`${kind}-`)).map(k => k.slice(kind.length + 1))

// --- sessions with something in every part

const crowd = (n: number): AgentRun[] =>
  Array.from({ length: n }, (_, i) =>
    run(`h${i}`, {
      startedAt: NOW - (n - i) * SEC,
      ...(i % 5 === 1 ? { waitSince: NOW - (10 + i) * SEC, waitTool: 'Bash' } : i % 5 === 2 ? { held: 'waiting' as const } : i % 5 === 3 ? { status: 'idle' as const, held: 'idle' as const } : { tools: [going(`c${i}`)] }),
    }),
  )

const FULL: Session = {
  main: loop({
    toolCount: 9,
    tools: [call('a'), call('b', { status: 'err', error: 'no such file' }), going('auth', { tool: 'Edit', label: 'auth.ts' })],
    progress: { done: 2, total: 5, note: 'Build the page', steps: ['Read', 'Plan', 'Build', 'Test', 'Ship'], at: NOW - MIN },
  }),
  agents: [...crowd(9), ended('ok', { answer: 'All 12 tests pass', tools: [call('t')] }), ended('bad', { status: 'failed', endReason: 'error', tools: [call('t2', { status: 'err', error: 'boom' })] })],
  files: [touch('/w/app/auth.ts', { editors: ['main', 'h1'] }), touch('/w/app/page.tsx', { kind: 'read' })],
  usage: { ctxPercent: 42, ctxTokens: 84_000, cost: { usd: 1.2, isGuess: true }, fiveHour: 61, sevenDay: 12, fiveReset: new Date(NOW + HOUR).toISOString() },
  samples: [
    { at: NOW - 20 * MIN, costUsd: 0.2, fiveHour: 30 },
    { at: NOW - 10 * MIN, costUsd: 0.7, fiveHour: 45 },
    { at: NOW, costUsd: 1.2, fiveHour: 61 },
  ],
  asks: [ask('a1', { status: 'done', proof: 'tests pass', doneAt: NOW - MIN }), ask('a2'), ask('a3', { text: 'أصلح صفحة الدخول' })],
  compactions: [{ at: NOW - 30 * MIN, trigger: 'auto', tokensBefore: 160_000, tokensAfter: 20_000 }],
  talk: [{ at: NOW - MIN, text: 'A busy hour.' }],
  isTalkOn: true,
  messages: [{ at: NOW - MIN, from: 'main', to: 'h1', text: 'look at auth.ts' }],
}
const ALL_OPEN = ['context', 'asks', 'finished', 'activity', 'files', 'messages', 'talk']
const room = (over: Partial<ContextRoom> = {}): ContextRoom => ({ window: 400_000, compactsAt: 367_000, isAuto: true, parts: [{ name: 'Messages', tokens: 46_689 }, { name: 'System prompt', tokens: 2757 }], ...over })

// Each word that a person, a model or a file brings, in Arabic.
const ARABIC: Session = {
  main: loop({
    tools: [call('a', { label: 'صفحة الدخول.ts' }), call('b', { status: 'err', label: 'الإعدادات.ts', error: 'الملف غير موجود' }), going('c', { tool: 'Bash', label: 'شغّل الاختبارات' })],
    progress: { done: 1, total: 3, note: 'أبني الصفحة', steps: ['أقرأ', 'أبني', 'أختبر'], at: NOW - MIN },
    lastSkill: { label: 'مهارة', plugin: 'إضافة' },
  }),
  agents: [
    run('w', { description: 'راجع الاختبارات', tools: [going('x', { label: 'الدخول.ts' })], progress: { done: 1, total: 2, note: 'أراجع الملف', at: NOW - MIN } }),
    run('n', { description: 'ارفع التغييرات', waitSince: NOW - 9 * SEC, waitTool: 'Bash' }),
    ended('d', { description: 'ابحث في الوثائق', answer: 'وجدت ثلاث صفحات' }),
    ended('f', { description: 'اكتب الدليل', status: 'failed', endReason: 'error' }),
  ],
  files: [touch('/w/الصفحات/الدخول.ts')],
  asks: [ask('a1', { text: 'أصلح صفحة الدخول' }), ask('a2', { text: 'اكتب الدليل', status: 'done', proof: 'الدليل مكتوب', doneAt: NOW - MIN })],
  messages: [{ at: NOW - MIN, from: 'main', to: 'w', text: 'انظر إلى ملف auth.ts' }],
  talk: [{ at: NOW - MIN, text: 'ساعة مزدحمة.' }],
  isTalkOn: true,
  pipe: pipe({ feature: 'صفحة-الدخول' }),
}

// --- what an engine takes

// A prop outside this list is one no test has shown an older engine to take:
// 2.1.311 refuses the tree for `mono`, `maxLines`, `blur`, a part-cell offset,
// `Progress` and a Button that holds a Box, and the pane is then blank.
// (The engine itself writes `bold` beside a semibold weight.)
const TAKES: Record<string, readonly string[]> = {
  Box: ['key', 'flexDirection', 'flexGrow', 'flexShrink', 'gap', 'padding', 'paddingX', 'paddingY', 'width', 'height', 'minWidth', 'alignItems', 'justifyContent', 'borderStyle', 'borderColor', 'backgroundColor', 'position', 'top', 'left'],
  Text: ['key', 'color', 'size', 'weight', 'bold', 'tabular', 'italic', 'wrap', 'dir'],
  Svg: ['key', 'source', 'alt', 'width', 'height'],
  // The one that asks whether the picture may move: a cell of its own, over nothing.
  Client: ['key', 'module', 'props', 'width', 'height'],
  Button: ['key', 'label', 'plain', 'dimColor'],
}
const COLORS = ['text', 'inactive', 'success', 'warning', 'error', 'claude', 'promptBorder']

const SHAPES: Record<string, Session> = {
  'nothing yet': {},
  'one that moves': { main: loop({ tools: [going('x')] }), mayMove: true },
  'main alone': { main: loop({ tools: [going('x')] }) },
  'main waits': { main: loop({ waitSince: NOW - 9 * SEC, waitTool: 'Bash' }) },
  'everything, folded': FULL,
  'everything, opened': { ...FULL, view: { expanded: 'h1', sections: ALL_OPEN, isHelpersAll: true, isDoneAll: true } },
  'main opened': { ...FULL, view: { expanded: 'main' } },
  'twenty helpers': { agents: crowd(20) },
  narrow: { ...FULL, bodyColumns: 30, view: { expanded: 'h1', sections: ALL_OPEN } },
  'narrower still, as at 200% zoom': { ...FULL, bodyColumns: 21, view: { expanded: 'h1', sections: ALL_OPEN } },
  'right to left': { agents: [run('ar', { description: 'أصلح صفحة الدخول', answer: 'تم' })], view: { expanded: 'ar' } },
  'from plugins': {
    main: loop({ lastSkill: { label: 'brush', plugin: 'kitty' }, tools: [call('s', { tool: 'Skill', label: 'brush', plugin: 'kitty' })] }),
    agents: [run('p1', { type: 'kitty:groomer', plugin: 'kitty', role: undefined }), ended('p2', { plugin: 'k'.repeat(80) })],
    view: { expanded: 'p1', sections: ALL_OPEN },
  },
  'from plugins, narrow': {
    main: loop({ lastSkill: { label: 'a-skill-with-a-very-long-name', plugin: 'a-long-plugin' } }),
    agents: [run('p1', { plugin: 'k'.repeat(80) })],
    bodyColumns: 30,
    view: { expanded: 'p1' },
  },
  'a run of the pipeline': { ...FULL, pipe: pipe() },
  'a run a hook rejected, narrow': { pipe: pipe({ state: 'blocked', gate: undefined, feature: 'صفحة-الدخول' }), bodyColumns: 30 },
  'a run, as at 200% zoom': { pipe: pipe(), bodyColumns: 21 },
  'a run of another session': { pipe: pipe({ feature: 'صفحة-الدخول' }, false) },
  'a run of another session, narrow': { pipe: pipe({}, false), bodyColumns: 21 },
  'the context, opened': { usage: { ctxTokens: 63_000, room: room() }, view: { sections: ['context'] } },
  'the context past its count, as at 200% zoom': { usage: { ctxTokens: 399_000, room: room() }, bodyColumns: 21, view: { sections: ['context'] } },
  'every word in Arabic': { ...ARABIC, view: { expanded: 'w', sections: ALL_OPEN } },
  minimized: { ...FULL, bodyColumns: 24, placement: 'widget', pipe: pipe() },
  'minimized, nothing yet': { bodyColumns: 24, placement: 'widget' },
  'a seat of a later version': { ...FULL, placement: 'somewhere-new' },
}

/** No element, prop or color that Claude Code 2.1.311 would refuse, and nothing two Buttons share. */
function holdsOnlyWhatIsTaken(root: Node): void {
  const keys = new Set<string>()
  walk(root, n => {
    const takes = TAKES[n.type]
    expect(takes ? n.type : `an element with no list: ${n.type}`).toBe(n.type)
    const { key, ...props } = n.props ?? {}
    expect(Object.keys(props).filter(p => !takes?.includes(p))).toEqual([])
    for (const p of ['color', 'borderColor', 'backgroundColor']) if (props[p] !== undefined) expect(COLORS).toContain(props[p])
    // A press and a focus find their Button again by its key.
    if (n.type === 'Button') {
      expect(typeof key).toBe('string')
      expect(keys.has(String(key))).toBe(false)
      keys.add(String(key))
      expect((n.children ?? []).filter(c => typeof c !== 'string' && c.type !== 'Text')).toEqual([])
    }
    if (n.type === 'Svg') expect(String(props.alt)).not.toBe('')
  })
}

for (const [name, s] of Object.entries(SHAPES)) {
  test(`desktop: ${name}: the engine takes the drawing, and it holds only what an older engine takes`, ENGINE, async ($, on) => {
    const { root } = await studio($, on)(s)
    holdsOnlyWhatIsTaken(root)
  })
}

// --- what moves

test('desktop: of all the robots one moves, who has waited for you longest, and none unless it may', ENGINE, async ($, on) => {
  const draw = studio($, on)
  const crew = crowd(20)
  expect((await draw({ main: loop(), agents: crew, mayMove: true })).moving).toEqual(['task h16: Needs you'])
  expect((await draw({ main: loop(), agents: crew })).moving).toEqual([])
  expect((await draw({ main: loop({ waitSince: NOW - HOUR, waitTool: 'Bash' }), agents: crew, mayMove: true })).moving).toEqual(['Main: Needs you'])
  expect((await draw({ main: loop(), agents: [run('a', { tools: [going('x')] })], mayMove: true })).moving).toEqual(['Main: Thinking'])
  expect((await draw({ agents: [run('a', { tools: [going('x')] }), run('b')], mayMove: true })).moving.length).toBe(1)
  expect((await draw({ agents: [ended('a')], mayMove: true })).moving).toEqual([])
  // Seven wait and six are in sight: the one that moves is among them.
  const seven = await draw({ agents: Array.from({ length: 7 }, (_, i) => run(`w${i}`, { waitSince: NOW - (70 - i) * SEC, waitTool: 'Bash' })), mayMove: true })
  expect(seven.moving.length).toBe(1)
  expect(seven.keys).not.toContain('helper-w0')
  // The small form stands still.
  expect((await draw({ main: loop(), agents: crew, placement: 'widget', bodyColumns: 24, mayMove: true })).moving).toEqual([])
})

// --- who waits for you

test('desktop: who waits for you comes first, the longest wait on top, and says only what is known', ENGINE, async ($, on) => {
  const draw = studio($, on)
  const s = await draw({ ...FULL, main: loop({ waitSince: NOW - 30 * SEC, waitTool: 'Bash' }) })
  expect(s.keys.indexOf('needs')).toBeLessThan(s.keys.indexOf('main'))
  expect(s.at('needs')).toMatch(/^Needs you see the chat/)
  expect(s.at('need-main')).toBe('Main OK for Bash 0:30')
  expect(s.at('need-h6')).toContain('task h6')
  expect(s.keys.indexOf('need-main')).toBeLessThan(s.keys.indexOf('need-h6'))
  // Nobody waits: no card, and no word that all is clear.
  const calm = await draw({ main: loop(), agents: [run('a')] })
  expect(calm.keys).not.toContain('needs')
  expect(calm.all).not.toMatch(/needs you|see the chat|nothing waits|all clear/i)
})

test('desktop: it says what is asked of you: an OK, an answer or a plan', ENGINE, async ($, on) => {
  const waits = { waitSince: NOW - 9 * SEC }
  const s = await studio($, on)({
    main: loop({ ...waits, waitTool: 'AskUserQuestion' }),
    agents: [run('p', { ...waits, waitTool: 'ExitPlanMode' }), run('m', { ...waits, waitTool: 'mcp__github__merge' })],
  })
  expect(['main', 'p', 'm'].map(id => s.at(`need-${id}`))).toEqual(['Main a question 0:09', 'task p a plan 0:09', 'task m OK for github:merge 0:09'])
})

test('desktop: one who waits is enough for the card, and frames main only when it is main', ENGINE, async ($, on) => {
  const draw = studio($, on)
  const main = await draw({ main: loop({ waitSince: NOW - 9 * SEC, waitTool: 'Bash' }), agents: [run('a')] })
  expect(rowsOf(main, 'need')).toEqual(['main'])
  expect(propOf(main, 'main', 'borderColor')).toBe('warning')
  // The count beside the helpers is of helpers.
  expect(main.at('helpers-meta')).toBe('1 working')
  const helper = await draw({ main: loop(), agents: [run('a', { waitSince: NOW - 9 * SEC })] })
  expect(rowsOf(helper, 'need')).toEqual(['a'])
  expect(helper.at('need-a')).toBe('task a your OK 0:09')
  expect(propOf(helper, 'main', 'borderColor')).toBe('promptBorder')
})

test('desktop: many who wait: three are named and the rest counted', ENGINE, async ($, on) => {
  const s = await studio($, on)({ agents: Array.from({ length: 5 }, (_, i) => run(`w${i}`, { waitSince: NOW - (i + 2) * SEC, waitTool: 'Edit' })) })
  expect(s.keys.filter(k => k.startsWith('need-'))).toEqual(['need-w4', 'need-w3', 'need-w2'])
  expect(s.at('needs')).toContain('and 2 more')
})

// --- main

test('desktop: main shows its state, its call and where its plan stands', ENGINE, async ($, on) => {
  const draw = studio($, on)
  const s = await draw(FULL)
  expect(s.at('main-state')).toBe('Working')
  expect(s.at('main-call')).toBe('Edit auth.ts')
  expect(s.at('main-time')).toBe('2:00')
  expect(s.at('main-plan')).toContain('2 of 5')
  expect(s.at('main-plan')).toContain('Build the page')
  expect(s.pictures[0]).toBe('Main: Working')
  // A plan that named no total has no bar, and nothing is made up.
  const open = await draw({ main: loop({ progress: { done: 2, note: 'Look around', at: NOW } }) })
  expect(open.at('main-plan')).toBe('Look around')
  expect(open.keys).not.toContain('main-bar')
})

test('desktop: main at rest, in thought, held by you, and after a failed call', ENGINE, async ($, on) => {
  const draw = studio($, on)
  expect((await draw({})).at('main-state')).toBe('Idle')
  expect((await draw({ main: loop() })).at('main-state')).toBe('Thinking')
  const waits = await draw({ main: loop({ waitSince: NOW - 9 * SEC, waitTool: 'Bash', tools: [going('x', { tool: 'Bash', label: 'npm test' })] }) })
  expect(waits.at('main-state')).toBe('Needs you')
  expect(waits.pictures[0]).toBe('Main: Needs you')
  const failed = await draw({ main: loop({ tools: [call('b', { tool: 'Bash', status: 'err', error: 'exit 1' })] }) })
  expect(failed.at('main-error')).toBe('Bash failed: exit 1')
})

test('desktop: the time and the guess of main go when they would say nothing true', ENGINE, async ($, on) => {
  const draw = studio($, on)
  // At rest there is no turn to time.
  expect((await draw({ main: loop({ isBusy: false }) })).keys).not.toContain('main-time')
  const progress = { done: 2, total: 4, note: 'Test', at: NOW }
  const tracks = { main: { startedAt: NOW - 4 * MIN, lastAt: NOW, done: 2, total: 4, marks: [{ at: NOW - 2 * MIN, n: 1, perStepMs: 2 * MIN }, { at: NOW, n: 1, perStepMs: 2 * MIN }] } }
  const works = await draw({ main: loop({ progress }), tracks })
  expect(works.at('main-plan')).toMatch(/^2 of 4 Test \S*4m/)
  // The step waits for you: no guess of when it ends.
  const waits = await draw({ main: loop({ progress, waitSince: NOW - 9 * SEC, waitTool: 'Bash' }), tracks })
  expect(waits.at('main-plan')).toBe('2 of 4 Test')
  expect((await draw({ main: loop({ progress }), tracks, bodyColumns: 30 })).at('main-plan')).toBe('2 of 4 Test')
})

test('desktop: opened, main shows its newest calls', ENGINE, async ($, on) => {
  const s = await studio($, on)({ main: loop({ toolCount: 15, tools: Array.from({ length: 15 }, (_, i) => call(`c${i}`)) }), view: { expanded: 'main' } })
  expect(rowsOf(s, 'call')).toEqual(Array.from({ length: 12 }, (_, i) => `c${i + 3}`))
})

// --- the helpers

test('desktop: who works goes before who waits on something else', ENGINE, async ($, on) => {
  const s = await studio($, on)({ agents: [run('works'), run('waits', { held: 'waiting' }), run('new', { held: 'pending' }), run('rests', { status: 'idle', held: 'idle' })] })
  expect(rowsOf(s, 'helper')).toEqual(['works', 'waits', 'new', 'rests'])
})

test('desktop: a helper that is over shows how long it took, and nothing of a plan or a mood', ENGINE, async ($, on) => {
  const draw = studio($, on)
  const progress = { done: 1, total: 3, note: 'Search', at: NOW }
  const over = await draw({ agents: [ended('a', { endReason: 'answer', progress })], view: { sections: ['finished'], expanded: 'a' } })
  expect(over.at('helper-a')).toContain('0:50')
  expect(over.at('state-a')).toBe('Done')
  expect(over.keys).not.toContain('plan-a')
  expect(over.at('details-a')).not.toContain('“')
  const now = await draw({ agents: [run('a', { progress })], view: { expanded: 'a' } })
  expect(now.keys).toContain('plan-a')
  expect(now.at('details-a')).toContain('“')
})

test('desktop: a helper that does nothing now is not said to do its last call', ENGINE, async ($, on) => {
  const s = await studio($, on)({ agents: [run('i', { status: 'idle', held: 'idle', tools: [call('old')] })] })
  expect(s.at('does-i')).toBe('scout · opus 5.5')
})

test('desktop: helpers: who needs you first, six rows, and a count of the rest', ENGINE, async ($, on) => {
  const draw = studio($, on)
  const s = await draw({ agents: crowd(20) })
  const rows = s.keys.filter(k => k.startsWith('helper-'))
  expect(rows).toHaveLength(6)
  expect(rows.slice(0, 4)).toEqual(['helper-h16', 'helper-h11', 'helper-h6', 'helper-h1'])
  expect(s.at('state-h16')).toBe('Needs you')
  expect(s.at('more-helpers')).toBe('Show 14 more')
  // The count takes a wait for you out of the work.
  expect(s.at('helpers-meta')).toBe('4 need you · 8 working · 4 waiting · 4 idle')
  const all = await draw({ agents: crowd(20), view: { isHelpersAll: true } })
  expect(all.keys.filter(k => k.startsWith('helper-'))).toHaveLength(20)
  expect(all.at('more-helpers')).toBe('Show fewer')
  expect(all.keys.filter(k => k.startsWith('helper-')).slice(-4)).toEqual(['helper-h18', 'helper-h13', 'helper-h8', 'helper-h3'])
})

test('desktop: a helper you opened stays in sight when others go before it', ENGINE, async ($, on) => {
  const s = await studio($, on)({ agents: crowd(20), view: { expanded: 'h3' } })
  const rows = s.keys.filter(k => k.startsWith('helper-'))
  expect(rows).toHaveLength(7)
  expect(rows).toContain('helper-h3')
  expect(s.at('more-helpers')).toBe('Show 13 more')
  expect(s.keys).toContain('details-h3')
})

test('desktop: six helpers or fewer need no button, and none at all no card', ENGINE, async ($, on) => {
  const draw = studio($, on)
  expect((await draw({ agents: crowd(6) })).keys).not.toContain('more-helpers')
  const none = await draw({ agents: [ended('a')] })
  expect(none.keys).not.toContain('helpers')
  expect(none.keys).toContain('main')
})

test('desktop: a helper says what it does; opened, what is known of it and no more', ENGINE, async ($, on) => {
  const draw = studio($, on)
  const known = run('a', { ctxTokens: 84_000, ctxWindow: 168_000, cost: { usd: 0.2 }, toolCount: 7, tools: [call('one'), going('auth', { label: 'auth.ts' })], progress: { done: 1, total: 3, note: 'Search', at: NOW } })
  const s = await draw({ agents: [known], view: { expanded: 'a' } })
  expect(s.at('helper-a')).toContain('task a')
  expect(s.at('state-a')).toBe('Working')
  expect(s.at('does-a')).toBe('Read auth.ts')
  const details = s.at('details-a')
  for (const part of ['scout · opus 5.5', '50% of its context', '~$0.20', '7 calls', '1 of 3', 'Search', 'one.ts']) expect(details).toContain(part)
  const bare = await draw({ agents: [run('a')], view: { expanded: 'a' } })
  expect(bare.at('state-a')).toBe('Thinking')
  expect(bare.at('details-a')).toContain('context unknown')
  expect(bare.at('details-a')).toContain('cost unknown')
  expect(bare.at('details-a')).not.toMatch(/0%|\$0/)
  // Tokens with no window to measure them by are tokens, not a share.
  const tokens = await draw({ agents: [run('a', { ctxTokens: 84_000 })], view: { expanded: 'a' } })
  expect(tokens.at('details-a')).toContain('84k tokens of context')
})

test('desktop: whose a helper and a skill are stays in sight as the pane narrows', ENGINE, async ($, on) => {
  const draw = studio($, on)
  const s: Session = {
    main: loop({ lastSkill: { label: 'brush', plugin: 'kitty' } }),
    agents: [run('p', { type: 'kitty:groomer', plugin: 'kitty', role: undefined, tools: [going('x')] })],
    view: { expanded: 'p' },
  }
  const wide = await draw(s)
  expect(wide.at('does-p')).toBe('from kitty · Read x.ts')
  expect(wide.at('details-p')).toMatch(/^groomer · opus 5\.5 · from kitty /)
  expect(wide.at('main-skill')).toBe('Last skill: brush · from kitty')
  const narrow = await draw({ ...s, bodyColumns: 30 })
  expect(narrow.at('does-p')).toBe('from kitty')
  expect(narrow.at('main-skill')).toBe('Last skill: brush · from kitty')
  // At 200% zoom main keeps its state alone.
  expect((await draw({ ...s, bodyColumns: 21 })).keys).not.toContain('main-skill')
})

test('desktop: a helper held by its own work, not started or at rest says which, and asks nothing of you', ENGINE, async ($, on) => {
  const s = await studio($, on)({ agents: [run('w', { held: 'waiting' }), run('p', { held: 'pending' }), run('i', { status: 'idle', held: 'idle' })] })
  expect([s.at('state-w'), s.at('state-p'), s.at('state-i')]).toEqual(['Waiting', 'Not started', 'Idle'])
  expect(s.keys).not.toContain('needs')
  expect(s.pictures).toEqual(['Main: Idle', 'task w: Waiting', 'task p: Not started', 'task i: Idle'])
})

// --- names in any script

test('desktop: a name has a cell of its own, so its script alone decides the way it reads', ENGINE, async ($, on) => {
  const s = await studio($, on)({ agents: [run('ar', { description: 'أصلح auth.ts', tools: [going('x')] })] })
  expect(s.at('name-ar')).toBe('أصلح auth.ts')
  expect(s.at('state-ar')).toBe('Working')
  expect(s.at('does-ar')).toBe('Read x.ts')
})

// Cut in a cell that reads left to right, a long Arabic name would lose its first words.
test('desktop: words that open in a right-to-left script say so, and no others', ENGINE, async ($, on) => {
  const names = { ar: '"أصلح auth.ts', he: '12. תקן את הדף', en: 'Fix صفحة الدخول', num: '12 — 34' }
  const s = await studio($, on)({ agents: Object.entries(names).map(([id, description]) => run(id, { description })), asks: [ask('a1', { text: 'أصلح الدخول' })], view: { sections: ['asks'] } })
  const dirs: Record<string, unknown> = {}
  walk(s.root, n => {
    if (n.type === 'Text') dirs[textOf(n)] = n.props?.dir
  })
  expect(Object.values(names).map(t => dirs[t])).toEqual(['rtl', 'rtl', undefined, undefined])
  expect(dirs['أصلح الدخول']).toBe('rtl')
})

// The app reads a line from the left unless it is told: an Arabic one cut in a cell too short loses its beginning.
for (const [where, over] of [['main', { expanded: 'main' }], ['a helper', { expanded: 'w' }], ['a finished one', { expanded: 'd' }]] as const)
  for (const bodyColumns of [56, 30, 21])
    test(`desktop: every line that opens in Arabic says so, ${where} opened, ${bodyColumns} columns wide`, ENGINE, async ($, on) => {
      const s = await studio($, on)({ ...ARABIC, bodyColumns, view: { ...over, sections: ALL_OPEN } })
      const silent: string[] = []
      let told = 0
      walk(s.root, n => {
        if (n.type !== 'Text' || !/^[^\p{L}]*[\u0600-\u06ff]/u.test(textOf(n))) return
        if (n.props?.dir === 'rtl') told++
        else silent.push(textOf(n))
      })
      expect(silent).toEqual([])
      expect(told).toBeGreaterThan(9)
    })

// --- the keyboard and a screen reader

test('desktop: each Button has a name of its own, in words, that says what a press does', ENGINE, async ($, on) => {
  const names = async (s: Session) => {
    const found: string[] = []
    walk((await draw(s)).root, n => {
      if (n.type === 'Button') found.push(String(n.props?.label))
    })
    return found
  }
  const draw = studio($, on)
  const many = { ...FULL, usage: { ...FULL.usage, room: room() }, agents: [...crowd(9), ...Array.from({ length: 7 }, (_, i) => ended(`e${i}`))] }
  const closed = await names(many)
  const opened = await names({ ...many, view: { expanded: 'h1', sections: ALL_OPEN } })
  for (const list of [closed, opened]) {
    expect(new Set(list).size).toBe(list.length)
    expect(list.filter(l => !/^(Open|Close|Show) [\p{L}\d]/u.test(l))).toEqual([])
  }
  expect(closed).toContain('Open What fills it: Messages 47k')
  expect(opened).toContain('Close What fills it: Messages 47k')
  expect(opened).toContain('Show 3 more helpers')
  expect(opened).toContain('Show 2 more finished helpers')
})

// The focus goes back to a Button by its key: a press that changed it would drop the keyboard at the top.
test('desktop: a press leaves every Button that was there where it was', ENGINE, async ($, on) => {
  const buttons = (s: Seen) => {
    const keys: unknown[] = []
    walk(s.root, n => {
      if (n.type === 'Button') keys.push(n.props?.key)
    })
    return keys
  }
  const draw = studio($, on)
  const s = { ...FULL, usage: { ...FULL.usage, room: room() } }
  const before = buttons(await draw(s))
  for (const view of [{ expanded: 'main' }, { expanded: 'h1' }, ...ALL_OPEN.map(id => ({ sections: [id] }))]) {
    const after = buttons(await draw({ ...s, view }))
    expect(after.filter(k => before.includes(k))).toEqual(before)
  }
})

// --- the figures

test('desktop: the mark stands where it compacts, before the bar reaches it and after', ENGINE, async ($, on) => {
  const draw = studio($, on)
  const widths = async (ctxTokens: number) => {
    const s = await draw({ usage: { ctxTokens, room: room() } })
    return ['fill-ctx', 'gap-ctx', 'mark-ctx', 'past-ctx'].map(k => propOf(s, k, 'width'))
  }
  // 367k of 400k is 92 %.
  expect(await widths(63_000)).toEqual(['16%', '76%', '1%', undefined])
  expect(await widths(368_000)).toEqual(['92%', undefined, '1%', undefined])
  expect(await widths(399_000)).toEqual(['92%', undefined, '1%', '7%'])
  // One at the very end is still on the bar.
  const last = await draw({ usage: { ctxTokens: 1000, room: room({ window: 1_000_000, compactsAt: 1_000_000 }) } })
  expect(['fill-ctx', 'gap-ctx', 'mark-ctx'].map(k => propOf(last, k, 'width'))).toEqual(['0%', '99%', '1%'])
})

test('desktop: the bar takes its color from what is left before it compacts, and the words say it', ENGINE, async ($, on) => {
  const draw = studio($, on)
  const tight = room({ window: 150_000, compactsAt: 117_000 })
  const seenAt = async (ctxTokens: number) => {
    const s = await draw({ usage: { ctxTokens, room: tight } })
    let words: unknown
    walk(s.root, n => {
      if (n.type === 'Text' && textOf(n) === s.at('res-room')) words = n.props?.color
    })
    return [s.at('res-ctx'), s.at('res-room'), propOf(s, 'fill-ctx', 'backgroundColor'), words]
  }
  expect(await seenAt(60_000)).toEqual(['Context 40% 60k of 150k tokens', 'Compacts in 57k tokens', 'success', 'inactive'])
  expect(await seenAt(75_000)).toEqual(['Context 50% 75k of 150k tokens', 'Compacts in 42k tokens', 'warning', 'inactive'])
  expect(await seenAt(100_000)).toEqual(['Context 67% 100k of 150k tokens', 'Compacts in 17k tokens', 'error', 'error'])
  // Narrow, the count goes and when it compacts stays.
  const narrow = await draw({ usage: { ctxTokens: 100_000, room: tight }, bodyColumns: 21 })
  expect([narrow.at('res-ctx'), narrow.at('res-room')]).toEqual(['Context 67%', 'Compacts in 17k tokens'])
})

test('desktop: a figure nobody has is unknown, never a zero, and has no bar', ENGINE, async ($, on) => {
  const s = await studio($, on)({})
  expect(s.at('res-ctx')).toBe('Context unknown')
  expect(s.at('res-cost')).toBe('Est. cost unknown')
  expect(s.keys).not.toContain('res-5h')
  expect(s.keys.filter(k => k.startsWith('fill-'))).toEqual([])
  expect(s.at('resources')).not.toMatch(/\d/)
})

test('desktop: the figures the engine gives, with the forecast and what a guess is', ENGINE, async ($, on) => {
  const s = await studio($, on)(FULL)
  expect(s.at('res-ctx')).toBe('Context 42% 84k tokens')
  expect(s.at('res-5h')).toContain('5h limit 61% resets in 1h00')
  expect(s.at('res-5h')).toMatch(/runs out in \d+m at this pace/)
  expect(s.at('res-7d')).toBe('Weekly limit 12%')
  expect(s.at('res-cost')).toMatch(/^Est\. cost ~\$1\.20\? /)
  expect(s.at('res-cost')).toMatch(/~\$\d+\.\d+\?\/h/)
  expect(s.at('res-guess')).toBe("One model's price is unknown")
  expect(s.at('res-compact')).toBe('Compacted once, 160k to 20k tokens')
})

test('desktop: a bar is as long as its figure and never longer than its track', ENGINE, async ($, on) => {
  const draw = studio($, on)
  const widthOf = async (ctxPercent: number) => {
    let width: unknown
    walk((await draw({ usage: { ctxPercent } })).root, n => {
      if (n.props?.key === 'fill-ctx') width = n.props.width
    })
    return width
  }
  expect([await widthOf(0), await widthOf(41.6), await widthOf(100), await widthOf(130)]).toEqual(['0%', '42%', '100%', '100%'])
})

test('desktop: a bar warns from 60 and alarms from 85', ENGINE, async ($, on) => {
  const draw = studio($, on)
  const colors: unknown[] = []
  for (const ctxPercent of [59, 60, 84, 85]) colors.push(propOf(await draw({ usage: { ctxPercent } }), 'fill-ctx', 'backgroundColor'))
  expect(colors).toEqual(['success', 'warning', 'warning', 'error'])
})

test('desktop: a limit that runs out within half an hour alarms, a later one warns', ENGINE, async ($, on) => {
  const draw = studio($, on)
  const colorAt = async (fiveHour: number) => {
    let color: unknown
    const fiveReset = new Date(NOW + 4 * HOUR).toISOString()
    const samples = [{ at: NOW - 20 * MIN, fiveHour: fiveHour - 20 }, { at: NOW - 10 * MIN, fiveHour: fiveHour - 10 }, { at: NOW, fiveHour }]
    walk((await draw({ usage: { fiveHour, fiveReset }, samples })).root, n => {
      if (n.type === 'Text' && textOf(n).startsWith('runs out in')) color = n.props?.color
    })
    return color
  }
  expect([await colorAt(90), await colorAt(40)]).toEqual(['error', 'warning'])
})

test('desktop: the pace is unknown before there is a history, and a known price is no guess', ENGINE, async ($, on) => {
  const draw = studio($, on)
  const fresh = await draw({ usage: { cost: { usd: 1 } } })
  expect(fresh.at('res-cost')).toBe('Est. cost ~$1.00 pace unknown')
  expect(fresh.keys).not.toContain('res-guess')
  const still = await draw({ usage: { cost: { usd: 1 } }, samples: [{ at: NOW - 20 * MIN, costUsd: 1 }, { at: NOW - 10 * MIN, costUsd: 1 }, { at: NOW, costUsd: 1 }] })
  expect(still.at('res-cost')).toBe('Est. cost ~$1.00 no spend now')
})

// --- the folded parts

test('desktop: a folded part says what matters in it before it is opened', ENGINE, async ($, on) => {
  const draw = studio($, on)
  // Requests and Messages open by themselves here; the person closed them.
  const s = await draw({ ...FULL, view: { sections: ['-asks', '-messages'] } })
  expect(s.at('s-asks')).toBe('▸ Requests 2 open · 1 done')
  expect(s.at('s-finished')).toBe('▸ Finished 1 done · 1 failed')
  expect(s.at('s-files')).toBe('▸ Files 1 edited · 1 read')
  expect(s.at('s-activity')).toMatch(/^▸ Activity \d+ calls · 2 failed$/)
  expect(s.at('s-messages')).toBe('▸ Messages 1')
  expect(s.at('s-talk')).toBe('▸ Commentary 1')
  expect(s.keys.filter(k => k.startsWith('open-'))).toEqual([])
  // Main ended its turn and left them: a late request shows on the fold.
  const late = await draw({ main: loop({ isBusy: false, turnEndedAt: NOW - MIN }), asks: [ask('a1')] })
  expect(late.at('s-asks')).toBe('▾ Requests 1 open · 1 late')
  // One is one.
  const one = await draw({ main: loop({ toolCount: 1, tools: [call('a')] }), view: { expanded: 'main' } })
  expect(one.at('s-activity')).toBe('▸ Activity 1 call')
  expect(one.at('details-main')).toContain('1 call in this session')
  // Empty parts are not there to be opened.
  expect((await draw({})).keys.filter(k => k.startsWith('s-'))).toEqual([])
})

test('desktop: opened, each part shows what it holds', ENGINE, async ($, on) => {
  const s = await studio($, on)({ ...FULL, view: { sections: ALL_OPEN } })
  expect(s.at('s-asks')).toMatch(/^▾ Requests/)
  expect(s.at('ask-a3')).toContain('أصلح صفحة الدخول')
  expect(s.at('ask-a1')).toContain('tests pass')
  expect(s.at('open-finished')).toContain('task ok')
  expect(s.at('state-bad')).toBe('Failed: error')
  expect(s.at('open-files')).toContain('auth.ts')
  expect(s.at('open-files')).toContain('edited by 2')
  expect(s.at('open-files')).not.toContain('/w/app/auth.ts')
  expect(s.at('open-activity')).toContain('failed')
  expect(s.at('open-messages')).toContain('look at auth.ts')
  expect(s.at('open-talk')).toContain('A busy hour.')
})

test('desktop: a late request says so, and of many open ones the newest eight show', ENGINE, async ($, on) => {
  const draw = studio($, on)
  const late = await draw({ main: loop({ isBusy: false, turnEndedAt: NOW - MIN }), asks: [ask('a1')], view: { sections: ['asks'] } })
  expect(late.at('ask-a1')).toMatch(/^ask a1 late /)
  const many = await draw({ asks: Array.from({ length: 10 }, (_, i) => ask(`n${i}`)), view: { sections: ['asks'] } })
  expect(rowsOf(many, 'ask')).toEqual(Array.from({ length: 8 }, (_, i) => `n${i + 2}`))
  expect(many.at('open-asks')).toContain('and 2 older open')
})

test('desktop: the edited files go before the read ones, and one editor is not counted', ENGINE, async ($, on) => {
  const files = [touch('/w/old.ts', { at: NOW - 9 * MIN }), touch('/w/read.ts', { kind: 'read', at: NOW }), touch('/w/new.ts')]
  const s = await studio($, on)({ files, view: { sections: ['files'] } })
  expect(rowsOf(s, 'file')).toEqual(['/w/new.ts', '/w/old.ts', '/w/read.ts'])
  expect(s.at('file-/w/new.ts')).toBe('new.ts w edited 1m')
  expect(s.at('file-/w/read.ts')).toContain('read.ts w read')
})

test('desktop: the commentary is there from the moment it is on', ENGINE, async ($, on) => {
  const s = await studio($, on)({ isTalkOn: true, view: { sections: ['talk'] } })
  expect(s.at('open-talk')).toBe('The first line comes after this turn.')
})

const notes = (n: number): Msg[] => Array.from({ length: n }, (_, i) => ({ at: NOW - (n - i) * MIN, from: 'main', to: 'h1', text: `note ${i}` }))

test('desktop: the messages stand right after the helpers', ENGINE, async ($, on) => {
  const draw = studio($, on)
  const order = (s: Seen) => s.keys.filter(k => ['helpers', 'section-messages', 'resources', 'section-asks'].includes(k))
  expect(order(await draw(FULL))).toEqual(['helpers', 'section-messages', 'resources', 'section-asks'])
  // With no helper left they stay in their place.
  expect(order(await draw({ messages: notes(1), asks: [ask('a1')] }))).toEqual(['section-messages', 'resources', 'section-asks'])
})

test('desktop: the messages are open while a helper works, unless the person closed them', ENGINE, async ($, on) => {
  const draw = studio($, on)
  const fold = async (s: Session) => (await draw({ messages: notes(2), ...s })).at('s-messages')
  expect(await fold({ agents: [run('h1')] })).toBe('▾ Messages 2')
  expect(await fold({ agents: [run('h1', { held: 'waiting' })] })).toBe('▾ Messages 2')
  expect(await fold({ agents: [run('h1')], view: { sections: ['-messages'] } })).toBe('▸ Messages 2')
  // An idle helper does nothing, and a finished one is gone.
  expect(await fold({ agents: [run('h1', { status: 'idle', held: 'idle' })] })).toBe('▸ Messages 2')
  expect(await fold({ agents: [ended('h1')] })).toBe('▸ Messages 2')
  expect(await fold({})).toBe('▸ Messages 2')
  expect(await fold({ view: { sections: ['messages'] } })).toBe('▾ Messages 2')
  // No message, nothing to open.
  expect((await draw({ agents: [run('h1')] })).keys).not.toContain('s-messages')
})

test('desktop: the messages show the newest three, then all', ENGINE, async ($, on) => {
  const draw = studio($, on)
  const shown = (s: Seen) => s.at('open-messages').match(/note \d+/g)
  const few = await draw({ messages: notes(12), view: { sections: ['messages'] } })
  expect(shown(few)).toEqual(['note 11', 'note 10', 'note 9'])
  expect(few.at('more-messages')).toBe('Show 9 more')
  const all = await draw({ messages: notes(12), view: { sections: ['messages'], isMessagesAll: true } })
  expect(shown(all)).toHaveLength(12)
  expect(all.at('more-messages')).toBe('Show fewer')
  expect((await draw({ messages: notes(3), view: { sections: ['messages'], isMessagesAll: true } })).keys).not.toContain('more-messages')
})

test('desktop: a finished helper opens to its answer, called a preview, and to its calls', ENGINE, async ($, on) => {
  const s = await studio($, on)({ ...FULL, view: { sections: ['finished'], expanded: 'ok' } })
  expect(s.at('details-ok')).toContain('Answer preview')
  expect(s.at('details-ok')).toContain('All 12 tests pass')
  expect(s.at('details-ok')).toContain('t.ts')
})

test('desktop: the finished helpers show the newest five, then all', ENGINE, async ($, on) => {
  const draw = studio($, on)
  const agents = Array.from({ length: 8 }, (_, i) => ended(`d${i}`, { endedAt: NOW - (8 - i) * SEC }))
  const few = await draw({ agents, view: { sections: ['finished'] } })
  expect(few.keys.filter(k => k.startsWith('helper-'))).toEqual(['helper-d7', 'helper-d6', 'helper-d5', 'helper-d4', 'helper-d3'])
  expect(few.at('more-finished')).toBe('Show 3 more')
  const all = await draw({ agents, view: { sections: ['finished'], isDoneAll: true } })
  expect(all.keys.filter(k => k.startsWith('helper-'))).toHaveLength(8)
})

// --- the pipeline's run

test('desktop: this session\'s run is a card after main, with its words in cells of their own', ENGINE, async ($, on) => {
  const draw = studio($, on)
  const s = await draw({ ...FULL, pipe: pipe() })
  const cards = s.keys.filter(k => ['needs', 'main', 'pipe', 'helpers'].includes(k))
  expect(cards).toEqual(['needs', 'main', 'pipe', 'helpers'])
  expect(s.at('pipe-run')).toBe('061-login')
  expect(s.at('pipe-age')).toBe('updated 5m ago')
  expect(s.at('pipe-now')).toBe('Commit, no answer yet')
  expect(s.at('pipe-place')).toBe('phase 15 of 20')
  expect(s.at('pipe-waits')).toBe('2 questions wait for the next stop')
  // It counts for nobody who waits: main and the helpers' own asks are all there are.
  expect(s.at('needs')).not.toContain('ommit')
  expect(s.pictures).toEqual((await draw(FULL)).pictures)
})

test('desktop: narrow, a run keeps its state, its age and its place', ENGINE, async ($, on) => {
  const draw = studio($, on)
  for (const bodyColumns of [43, 30, 21]) {
    const s = await draw({ pipe: pipe(), bodyColumns })
    expect(s.at('pipe-age')).toBe('5m ago')
    // The place has a line of its own there: beside the state, one of the two was cut.
    expect(s.at('pipe-now')).toBe('Commit, no answer yet')
    expect(s.at('pipe-place')).toBe('phase 15 of 20')
    expect(s.keys.filter(k => k === 'pipe-place')).toHaveLength(1)
  }
})

test('desktop: a run\'s name in a right-to-left script stays out of the other words\' line', ENGINE, async ($, on) => {
  const draw = studio($, on)
  for (const isOurs of [true, false]) {
    const s = await draw({ pipe: pipe({ feature: 'صفحة-الدخول' }, isOurs) })
    expect(s.at('pipe-run')).toBe('صفحة-الدخول')
    expect(s.at('pipe-now')).not.toContain('صفحة')
  }
})

test('desktop: the color says what state a run is in, and another session\'s has none', ENGINE, async ($, on) => {
  const draw = studio($, on)
  const color = async (p: PipeRun) => {
    let hit: unknown
    walk((await draw({ pipe: p })).root, n => {
      if (n.props?.key === 'pipe-now') walk(n, t => (hit = t.type === 'Text' ? t.props?.color : hit))
    })
    return hit
  }
  expect(await color(pipe())).toBe('warning')
  expect(await color(pipe({ state: 'blocked' }))).toBe('error')
  expect(await color(pipe({ state: 'recorded', gate: undefined }))).toBe('text')
  expect(await color(pipe({ state: 'blocked' }, false))).toBe('inactive')
})

// --- small and narrow

test('desktop: minimized, it says who waits, then what works, with nothing to press and no running time', ENGINE, async ($, on) => {
  const draw = studio($, on)
  const small = { bodyColumns: 24, placement: 'widget' }
  const s = await draw({ ...FULL, ...small, main: loop({ waitSince: NOW - 9 * SEC, waitTool: 'Bash' }) })
  expect(s.at('widget-now')).toBe('3 need you')
  expect(s.at('widget-helpers')).toBe('3 working · 2 waiting · 2 idle')
  expect(s.pictures).toEqual(['Main: Needs you'])
  const types: string[] = []
  walk(s.root, n => types.push(n.type))
  expect(types).not.toContain('Button')
  expect(s.all).not.toMatch(/\d:\d\d/)
  // One helper alone waits: its robot is the one shown.
  const one = await draw({ ...small, main: loop(), agents: [run('a', { waitSince: NOW - 9 * SEC })] })
  expect(one.at('widget-now')).toBe('1 needs you')
  expect(one.pictures).toEqual(['task a: Needs you'])
  // No helper at all: main still says what it does.
  const alone = await draw({ ...small, main: loop({ tools: [going('x')] }) })
  expect(alone.at('widget-now')).toBe('Working')
  expect(alone.keys).not.toContain('widget-helpers')
})

test('desktop: narrow, the names and the states stay and the small print goes', ENGINE, async ($, on) => {
  const draw = studio($, on)
  const s = await draw({ ...FULL, bodyColumns: 30 })
  expect(s.at('state-h6')).toBe('Needs you')
  expect(s.at('name-h6')).toBe('task h6')
  expect(s.at('main-state')).toBe('Working')
  expect(s.at('res-cost')).toContain('~$1.20')
  expect(s.keys).not.toContain('does-h5')
  expect((await draw(FULL)).keys).toContain('does-h5')
  // What is asked of you has a line of its own there: beside the name, the tool's name was cut away.
  expect(s.at('what-h6')).toBe('OK for Bash')
  expect(s.at('need-h6')).toBe('task h6 0:16 OK for Bash')
  expect((await draw(FULL)).keys).not.toContain('what-h6')
  // The small print is for 44 columns and more, the times for 26 and more.
  expect((await draw({ ...FULL, bodyColumns: 44 })).keys).toContain('does-h5')
  expect((await draw({ ...FULL, bodyColumns: 43 })).keys).not.toContain('does-h5')
  expect((await draw({ ...FULL, bodyColumns: 26 })).keys).toContain('main-time')
  expect((await draw({ ...FULL, bodyColumns: 25 })).keys).not.toContain('main-time')
  // As narrow as at 200% zoom: the times go too, and the big robot is a small one.
  const tiny = await draw({ ...FULL, bodyColumns: 21 })
  expect(tiny.at('state-h6')).toBe('Needs you')
  expect(tiny.at('name-h6')).toBe('task h6')
  expect(tiny.at('helper-h6')).not.toMatch(/\d:\d\d/)
  expect(tiny.keys).not.toContain('main-time')
  expect(tiny.keys).not.toContain('main-call')
  const widest = (root: Node) => {
    let w = 0
    walk(root, n => {
      if (n.type === 'Svg') w = Math.max(w, Number(n.props?.width))
    })
    return w
  }
  expect([widest(s.root), widest(tiny.root)]).toEqual([72, 45])
})

// --- the mod itself

const spawnArgs = (description: string) => ({ tool_use_id: `tu-${description}`, prompt: description, description, subagentType: 'Explore' }) as unknown as Args<'agent.spawn'>
const PANE = site('mission-control')

/** Three helpers, one of them over, and one file, through the mod's own hooks. */
async function play($: Engine, on: On): Promise<void> {
  await mock.clock(on).set(NOW)
  let n = 0
  on('tool.call', () => ({ result: 'ok' }))
  on('agent.spawn', () => ({ model: 'claude-opus-5-5', agentId: `ag-${++n}` }))
  on('turn.complete', () => ({ text: '' }))
  await $.tool.call({ tool: 'Edit', file_path: '/w/app.ts', old_string: 'a', new_string: 'b' })
  for (const d of ['find auth', 'read docs', 'scan code']) await $.agent.spawn(spawnArgs(d))
  await $.tool.call({ tool: 'Read', file_path: '/w/auth.ts', agentId: 'ag-1' } as never)
  await $.turn.complete({ answer: 'found it in auth.ts', durationMs: 1000, isAborted: false, turnId: 't-1', agentId: 'ag-1', reason: 'answer' })
}

test('desktop: the mod draws it on the desktop alone, and a press opens and closes', ENGINE, async ($, on) => {
  await play($, on)
  const ui = await $.ui.mount(PANE as never)
  const now = async () => seen((await ui.drawn()) as Node)
  expect((await now()).keys).toContain('helper-ag-2')
  // As the mod draws it, with the Client that a drawing made here cannot have.
  holdsOnlyWhatIsTaken((await now()).root)
  expect((await now()).keys).toContain('mc-motion')
  await ui.press({ key: 'x-ag-2' })
  expect((await now()).keys).toContain('details-ag-2')
  // One at a time, as in the terminal.
  await ui.press({ key: 'x-main' })
  expect((await now()).keys).not.toContain('details-ag-2')
  expect((await now()).keys).toContain('details-main')
  await ui.press({ key: 'x-main' })
  expect((await now()).keys).not.toContain('details-main')
  expect((await now()).keys).not.toContain('open-finished')
  await ui.press({ key: 's-finished' })
  await ui.press({ key: 'x-ag-1' })
  expect((await now()).at('details-ag-1')).toContain('found it in auth.ts')
  await ui.press({ key: 's-files' })
  expect((await now()).keys).toContain('open-finished')
  expect((await now()).at('open-files')).toContain('app.ts')
  await ui.press({ key: 's-finished' })
  expect((await now()).keys).not.toContain('open-finished')
  await ui.unmount()
  for (const surface of ['terminal', 'vscode', 'mobile'] as const) {
    const other = await $.ui.mount({ ...PANE, surface } as never)
    expect(seen((await other.drawn()) as Node).all).toContain('MISSION CONTROL')
    await other.unmount()
  }
})

test('desktop: thirty times opened and closed, it is the same pane', ENGINE, async ($, on) => {
  await play($, on)
  const first = await $.ui.mount(PANE as never)
  await first.press({ key: 's-files' })
  const was = seen((await first.drawn()) as Node)
  await first.unmount()
  for (let i = 0; i < 30; i++) {
    const ui = await $.ui.mount(PANE as never)
    const s = seen((await ui.drawn()) as Node)
    // What was open stays open, and nothing piles up.
    expect(s.keys).toEqual(was.keys)
    await ui.unmount()
  }
})
