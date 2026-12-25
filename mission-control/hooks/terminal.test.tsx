// The terminal's drawing beside a recorded baseline (terminal-baseline.ts).
//
// Each scene drives the plugin to one state, draws it on the terminal and
// compares every text, color and size with what was recorded. The baseline does
// not freeze the terminal: it makes a change to it a choice. A change meant for
// another surface, or a move of code between files, cannot reach the terminal
// unseen.
//
// When the terminal should change: run, from the repository root,
//
//   claude plugin test ./mission-control
//
// Each scene that differs prints its new drawing between two marker lines.
// Put those lines in terminal-baseline.ts in place of the scene's old ones, and
// read the diff before you commit it: the diff is what a person will see.

import { expect, mock, test } from 'claude-code/testing'
import type { TestBody } from 'claude-code/testing'
import type { Args, On } from 'claude-code'
import { BASELINE } from './terminal-baseline'

// The kit prints what a test logs; Claude Code's types leave `console` out.
declare const console: { log: (line: string) => void }

const ENGINE = { timeoutMs: 15_000 }
// A fixed time, so no scene depends on the day it runs.
const START = 1_760_000_000_000
const SEC = 1000
const MIN = 60 * SEC

const pane = (bodyColumns: number) =>
  ({
    plugin: 'mission-control',
    component: 'Pane',
    requestId: 'mission-control',
    surface: 'terminal',
    props: {
      title: 'Mission Control',
      isFocused: false,
      bodyColumns,
      placement: 'dock',
      scroll: { offset: 0, bodyRows: 60 },
      view: {},
    },
  }) as const

const band = (bodyColumns: number, maxRows: number) =>
  ({
    plugin: 'mission-control',
    component: 'AbovePrompt',
    surface: 'terminal',
    props: { hasSurvey: false, isCollapsed: false, isWorking: true, maxRows, bodyColumns, scroll: { offset: 0, bodyRows: maxRows }, view: {} },
  }) as const

// --- a drawing as text: a column gives one line to each child, a row is one line

type Node = { type: string; props?: Record<string, unknown>; children?: (Node | string)[]; press?: unknown }
type Drawing = { drawn: (scope?: { in: string }) => Promise<unknown> }

// Every prop but a Box's or a Text's key, which nobody sees (one holds a random
// call id). A key on a Button or a Client stays: a press and a clock hang on it.
// `flexDirection: row`, a color and a `true` are written short.
const propsOf = (n: Node): string =>
  Object.entries(n.props ?? {})
    .filter(([k]) => k !== 'key' || n.type === 'Button' || n.type === 'Client')
    .map(([k, v]) => {
      const text = typeof v === 'string' ? v : JSON.stringify(v)
      if (k === 'color' || k === 'flexDirection') return text
      return v === true ? k : `${k}=${text}`
    })
    .join(' ')

const isColumn = (n: Node | string): boolean =>
  typeof n !== 'string' && (n.props?.flexDirection === 'column' || (n.type !== 'Text' && (n.children ?? []).some(isColumn)))

// What a Client's module draws takes the place of the props it is handed: they are how, the drawing is what.
async function withClients(n: Node | string, ui: Drawing): Promise<Node | string> {
  if (typeof n === 'string') return n
  if (n.type === 'Client') {
    const { props: _, ...seen } = n.props ?? {}
    return { type: 'Client', props: seen, children: [(await ui.drawn({ in: String(n.props?.key) })) as Node] }
  }
  const children: (Node | string)[] = []
  for (const c of n.children ?? []) children.push(await withClients(c, ui))
  return { ...n, children }
}

const runOf = (n: Node | string): string => {
  if (typeof n === 'string') return n
  const inner = (n.children ?? []).map(runOf).join('')
  const props = propsOf(n)
  if (n.type === 'Text') return props ? `{${props}|${inner}}` : inner
  // A press handler is a number the engine picks anew each run; that it is there is what counts.
  const name = n.type === 'Box' ? '' : `${n.type}${n.press ? '*' : ''} `
  return `[${name}${props}|${inner}]`
}

const linesOf = (n: Node | string, depth = 0): string[] => {
  const pad = ' '.repeat(depth)
  if (typeof n === 'string' || !isColumn(n)) return [pad + runOf(n)]
  return [`${pad}${n.type} ${propsOf(n)}`, ...(n.children ?? []).flatMap(c => linesOf(c, depth + 1))]
}

// `card` keeps one card of the pane, by its key, where a scene changes no other.
async function check(scene: string, ui: Drawing, card?: string): Promise<void> {
  const root = (await ui.drawn()) as Node
  const part = card === undefined ? root : (root.children ?? []).find(c => typeof c !== 'string' && c.props?.key === card)
  if (part === undefined) throw new Error(`the pane of "${scene}" has no card "${card}"`)
  const now = linesOf(await withClients(part, ui))
  const was = BASELINE[scene] ?? []
  const at = now.findIndex((l, i) => l !== was[i])
  if (at < 0 && now.length === was.length) return
  console.log(
    [`>>> baseline ${scene}`, `  ${JSON.stringify(scene)}: [`, ...now.map(l => `    ${JSON.stringify(l)},`), '  ],', `<<< baseline ${scene}`].join('\n'),
  )
  const line = at < 0 ? now.length : at
  throw new Error(
    `the terminal drawing of "${scene}" changed at line ${line + 1} of ${was.length}\n  was: ${was[line] ?? '(nothing)'}\n  now: ${now[line] ?? '(nothing)'}`,
  )
}

// --- the scenes

const spawnArgs = (description: string, subagentType = 'Explore') =>
  ({ tool_use_id: `tu-${description}`, prompt: description, description, subagentType }) as unknown as Args<'agent.spawn'>

type Engine = Parameters<TestBody>[0]

// One session with something in every card: a plan, a request ticked and one
// open, files, a failed call, and four helpers: working, reporting its steps,
// done, and failed. `hasFigures` adds what the engine knows of cost, context and
// limits; without it every such figure is unknown.
async function busySession($: Engine, on: On, hasFigures = false) {
  const clock = mock.clock(on)
  await clock.set(START)
  if (hasFigures) {
    on('session.start', () => ({ cwd: '/work/app' }))
    on('session.usage', () => ({
      value: {
        startedAt: START,
        context: { window: 200_000, percent: 12, tokens: 24_000 },
        rateLimits: [{ kind: 'five_hour', percentUsed: 40, resetsAt: new Date(START + 90 * MIN).toISOString() }],
        cost: { usd: 1 + (clock.now() - START) / (100 * SEC) },
      },
    }))
    // Two of the four: the engine drops a helper that ended, and the pane keeps what it last said.
    on('agent.list', () => ({
      value: [
        { id: 'ag-1', description: 'scan docs', type: 'Explore', status: 'running', contextWindowSize: 1_000_000, cost: { usd: 0.36 } },
        { id: 'ag-2', description: 'build the form', type: 'general-purpose', status: 'running', contextWindowSize: 200_000, cost: { usd: 0.1, hasUnknownPrice: true } },
      ] as never,
    }))
  }
  let n = 0
  on('agent.spawn', () => ({ model: 'claude-opus-5-5', agentId: `ag-${++n}` }))
  on('tool.call', ($, e) => (e.tool === 'Bash' ? { result: 'boom: no such file\nmore', isError: true } : { result: 'ok' }))
  on('prompt.submit', ($, e) => ({ text: e.text }))
  on('turn.start', ($, e) => ({ turnId: e.turnId }))
  on('turn.complete', () => ({ text: '' }))
  on('classic.PermissionRequest', () => ({}))
  on('ui.toast', () => ({ value: undefined }))
  on('turn.step', async function* (_, e) {
    return {
      turnId: e.turnId,
      index: e.index,
      answer: '',
      toolUses: [],
      stopReason: 'tool_use',
      usage: { model: 'claude-opus-5-5', input_tokens: 84_000, output_tokens: 1200 },
    } as never
  })

  if (hasFigures) await $.session.start({ cwd: '/work/app', surface: 'terminal', isInteractive: true } as unknown as Args<'session.start'>)
  await $.prompt.submit({ text: 'fix the login bug on the settings page', origin: { kind: 'composer' } } as unknown as Args<'prompt.submit'>)
  await $.prompt.submit({ text: 'then write the docs', origin: { kind: 'composer' } } as unknown as Args<'prompt.submit'>)
  await $.tool.call({ tool: 'mcp__mission-control__ask', id: 'a1', status: 'done', proof: 'login works, tests pass' } as never)
  await $.turn.start({ text: 'go', turnId: 't-main' })
  await $.tool.call({ tool: 'mcp__mission-control__step', done: 1, total: 4, note: 'Build the form', steps: ['plan', 'build', 'test', 'ship'] } as never)
  await $.tool.call({ tool: 'Edit', file_path: '/work/app/src/login.ts', old_string: 'a', new_string: 'b' })
  await $.tool.call({ tool: 'Read', file_path: '/work/app/README.md' })
  await clock.advance(20 * SEC)

  await $.agent.spawn(spawnArgs('scan docs'))
  await $.agent.spawn(spawnArgs('build the form', 'general-purpose'))
  await $.agent.spawn(spawnArgs('find auth'))
  await $.agent.spawn(spawnArgs('run the tests', 'general-purpose'))
  await clock.advance(5 * SEC)
  await $.tool.call({ tool: 'Grep', pattern: 'login', agentId: 'ag-1' } as never)
  const step = $.turn.step({ turnId: 's-1', index: 0, model: 'claude-opus-5-5', messageCount: 1, agentId: 'ag-1' } as never)
  for await (const _ of step) {
    // No chunks: the step answers with its result alone.
  }
  await step.result
  await $.tool.call({ tool: 'mcp__mission-control__step', done: 3, total: 5, note: 'Hero copy', agentId: 'ag-2' } as never)
  await $.tool.call({ tool: 'Read', file_path: '/work/app/src/auth.ts', agentId: 'ag-3' } as never)
  await $.tool.call({ tool: 'Bash', command: 'cat nope', description: 'read', agentId: 'ag-4' } as never)
  await clock.advance(40 * SEC)
  await $.turn.complete({ answer: 'found it in auth.ts', durationMs: 1, isAborted: false, turnId: 'e-3', agentId: 'ag-3', reason: 'answer' })
  await $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 'e-4', agentId: 'ag-4', reason: 'error' })
  await clock.advance(3 * SEC)
  return clock
}

test('terminal baseline: the empty pane', ENGINE, async ($, on) => {
  const clock = mock.clock(on)
  await clock.set(START)
  const ui = await $.ui.mount(pane(46))
  await check('empty', ui)
  await ui.unmount()
})

for (const columns of [46, 70]) {
  test(`terminal baseline: a busy pane at ${columns} columns`, ENGINE, async ($, on) => {
    await busySession($, on)
    const ui = await $.ui.mount(pane(columns))
    await check(`busy ${columns}`, ui)
    await ui.unmount()
  })
}

for (const card of ['hdr', 'run']) {
  test(`terminal baseline: the figures the engine knows, the ${card} card`, ENGINE, async ($, on) => {
    await busySession($, on, true)
    const ui = await $.ui.mount(pane(46))
    await check(`figures: ${card}`, ui, card)
    await ui.unmount()
  })
}

test('terminal baseline: the band with the figures the engine knows', ENGINE, async ($, on) => {
  await busySession($, on, true)
  const ui = await $.ui.mount(band(120, 4))
  await check('figures: band', ui)
  await ui.unmount()
})

for (const [what, id] of [['finished', 'ag-3'], ['failed', 'ag-4']] as const) {
  test(`terminal baseline: a ${what} helper, opened`, ENGINE, async ($, on) => {
    await busySession($, on)
    const ui = await $.ui.mount(pane(46))
    await ui.press({ key: `x-${id}` })
    await check(`${what} open`, ui, 'done')
    await ui.unmount()
  })
}

// One helper in each state the engine's list has for one that is not at work, beside one that is.
async function heldSession($: Engine, on: On) {
  const status: Record<string, string> = {}
  on('session.start', () => ({ cwd: '/work/app' }))
  on('agent.list', () => ({ value: Object.entries(status).map(([id, s]) => ({ id, description: id, type: 'Explore', status: s })) as never }))
  const clock = await busySession($, on)
  await $.session.start({ cwd: '/work/app', surface: 'terminal', isInteractive: true } as unknown as Args<'session.start'>)
  await $.agent.spawn(spawnArgs('task five', 'general-purpose'))
  Object.assign(status, { 'ag-1': 'waiting', 'ag-2': 'idle', 'ag-5': 'pending' })
  await $.agent.spawn(spawnArgs('check the build', 'general-purpose'))
  await clock.advance(5 * SEC)
  await $.turn.complete({ answer: 'all of it is in', durationMs: 1, isAborted: false, turnId: 't-main', reason: 'answer' })
}

for (const card of ['main', 'run']) {
  test(`terminal baseline: helpers that wait or rest, the ${card} card`, ENGINE, async ($, on) => {
    await heldSession($, on)
    const ui = await $.ui.mount(pane(46))
    await check(`held: ${card}`, ui, card)
    await ui.unmount()
  })
}

test('terminal baseline: the band with helpers that wait or rest', ENGINE, async ($, on) => {
  await heldSession($, on)
  const ui = await $.ui.mount(band(100, 4))
  await check('held: band', ui)
  await ui.unmount()
})

test('terminal baseline: main waits for a permission', ENGINE, async ($, on) => {
  const clock = await busySession($, on)
  await $.classic.PermissionRequest({ tool_name: 'Bash', tool_input: { command: 'git push' } })
  await clock.advance(2 * SEC)
  const ui = await $.ui.mount(pane(46))
  await check('needs your ok', ui, 'main')
  await ui.unmount()
})

// Every helper ends, then main answers, with the commentator on.
async function endedSession($: Engine, on: On) {
  const clock = await busySession($, on)
  for (const id of ['ag-1', 'ag-2'])
    await $.turn.complete({ answer: 'ok', durationMs: 1, isAborted: false, turnId: `e-${id}`, agentId: id, reason: 'answer' })
  await clock.advance(MIN)
  await $.turn.complete({ answer: 'all of it is in', durationMs: 1, isAborted: false, turnId: 't-main', reason: 'answer' })
  await $.command.run({ command: 'mission-talk', args: 'on' } as unknown as Args<'command.run'>)
  await clock.advance(2 * SEC)
}

for (const card of ['main', 'asks', 'batch', 'talk']) {
  test(`terminal baseline: all work over, the ${card} card`, ENGINE, async ($, on) => {
    await endedSession($, on)
    const ui = await $.ui.mount(pane(46))
    await check(`over: ${card}`, ui, card)
    await ui.unmount()
  })
}

test('terminal baseline: the band when all work is over', ENGINE, async ($, on) => {
  await endedSession($, on)
  const ui = await $.ui.mount(band(100, 4))
  await check('band over', ui)
  await ui.unmount()
})

for (const [columns, rows] of [[100, 4], [30, 1]] as const) {
  test(`terminal baseline: the band at ${columns} columns`, ENGINE, async ($, on) => {
    await busySession($, on)
    const ui = await $.ui.mount(band(columns, rows))
    await check(`band ${columns}`, ui)
    await ui.unmount()
  })
}
