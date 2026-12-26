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

const keyed = (n: Node | string, key: string): Node | undefined => {
  if (typeof n === 'string') return undefined
  if (n.props?.key === key) return n
  for (const c of n.children ?? []) {
    const hit = keyed(c, key)
    if (hit) return hit
  }
  return undefined
}

// `card` keeps one card of the pane, or one helper's rows, by its key, where a scene changes no other.
async function check(scene: string, ui: Drawing, card?: string): Promise<void> {
  const root = (await ui.drawn()) as Node
  const part = card === undefined ? root : keyed(root, card)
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

// --- the branches the busy session does not reach: each scene fills a session of its own

type Call = { ms?: number; error?: string; until?: Promise<void> }

// The engine beneath the plugin, for one scene: what a call does, how a helper is
// listed and what usage answers are the scene's to say. The home folder is a
// made-up one. `figures` gives the usage at a minute of the session.
async function ownSession($: Engine, on: On, figures?: (minute: number) => object) {
  const clock = mock.clock(on)
  await clock.set(START)
  const listed = new Map<string, object>()
  const how = new Map<string, Call>()
  const left: { free: () => void; back: Promise<unknown> }[] = []
  const step = { tokens: 20_000, stop: 'tool_use' }
  let helpers = 0
  let calls = 0
  let turns = 0
  on('env.get', (_, e) => ({ value: e.name === 'HOME' ? '/home/pat' : undefined }))
  on('session.start', () => ({ cwd: '/work/app' }))
  if (figures) on('session.usage', () => ({ value: { startedAt: START, ...figures((clock.now() - START) / MIN) } as never }))
  on('agent.list', () => ({ value: [...listed.values()] as never }))
  on('agent.spawn', () => ({ model: 'claude-opus-5-5', agentId: `ag-${++helpers}` }))
  on('prompt.submit', ($, e) => ({ text: e.text }))
  on('turn.start', ($, e) => ({ turnId: e.turnId }))
  on('turn.complete', () => ({ text: '' }))
  on('classic.PermissionRequest', () => ({}))
  on('ui.toast', () => ({ value: undefined }))
  on('session.compact', ($, e) => ({ messages: e.messages, tokensBefore: 160_000, tokensAfter: 18_000 }) as never)
  on('session.send', ($, e) => (e.to === 'nobody' ? { isDelivered: false, reason: 'nobody by that name' } : { isDelivered: true }))
  on('tool.call', async ($, e) => {
    const { ms, error, until } = how.get(e.tool_use_id ?? '') ?? {}
    if (ms) await clock.sleep(ms)
    await until
    return error ? { result: error, text: error, isError: true } : { result: 'ok' }
  })
  on('turn.step', async function* (_, e) {
    const usage = { model: 'claude-opus-5-5', input_tokens: step.tokens, output_tokens: 10 }
    return { turnId: e.turnId, index: e.index, answer: '', toolUses: [], stopReason: step.stop, usage } as never
  })

  const start = (args: object, o: Call): Promise<unknown> => {
    const id = `c-${++calls}`
    how.set(id, o)
    return $.tool.call({ ...args, tool_use_id: id } as never)
  }
  const draw = async (target: ReturnType<typeof pane> | ReturnType<typeof band>, name: string, card?: string, press?: string) => {
    const ui = await $.ui.mount(target as ReturnType<typeof pane>)
    try {
      if (press) await ui.press({ key: press })
      await check(name, ui, card)
    } finally {
      await ui.unmount()
    }
  }
  return {
    clock,
    // From here the plugin's own clock runs: the engine's list, the usage and who waits are read by it.
    begin: () => $.session.start({ cwd: '/work/app', surface: 'terminal', isInteractive: true } as unknown as Args<'session.start'>),
    ask: (text: string) => $.prompt.submit({ text, origin: { kind: 'composer' } } as unknown as Args<'prompt.submit'>),
    tick: (id: string, status: string, proof: string) => $.tool.call({ tool: 'mcp__mission-control__ask', id, status, proof } as never),
    report: (args: object) => $.tool.call({ tool: 'mcp__mission-control__step', ...args } as never),
    turn: () => $.turn.start({ text: 'go', turnId: 't-main' }),
    spawn: (description: string, type = 'general-purpose', parentAgentId?: string) =>
      $.agent.spawn({ ...spawnArgs(description, type), ...(parentAgentId ? { parentAgentId } : {}) }),
    /** What the engine's list has for a helper from now on. */
    say: (id: string, row: object) => void listed.set(id, { id, description: id, type: 'general-purpose', status: 'running', ...row }),
    async call(args: object, o: Call = {}) {
      const back = start(args, o)
      await clock.settle()
      await clock.advance(o.ms ?? 0)
      await back
    },
    /** A call that is still out when the scene is drawn. */
    async leave(args: object) {
      let free = () => {}
      const until = new Promise<void>(done => (free = done))
      left.push({ free, back: start(args, { until }) })
      await clock.settle()
    },
    /** Ends the calls still out: one cut by the end of its test would settle in the next test. */
    async close() {
      for (const one of left) one.free()
      await Promise.all(left.map(one => one.back))
    },
    /** One answer of a loop's model. */
    async think(agentId: string | undefined, o: { tokens?: number; stop?: string; effort?: string } = {}) {
      Object.assign(step, { tokens: 20_000, stop: 'tool_use' }, o)
      const one = $.turn.step({ turnId: 's', index: 0, model: 'claude-opus-5-5', messageCount: 1, effort: o.effort, agentId } as never)
      for await (const _ of one) {
        // No chunks: the step answers with its result alone.
      }
      await one.result
    },
    needsOk: (tool_name: string, agent_id?: string) => $.classic.PermissionRequest({ tool_name, tool_input: {}, ...(agent_id ? { agent_id } : {}) } as never),
    send: (agentId: string | undefined, to: string, text: string) =>
      $.session.send({ to, text, origin: { kind: 'model' }, ...(agentId ? { agentId } : {}) } as never),
    compact: (trigger: string) => $.session.compact({ trigger, messages: [{ role: 'user', text: 'hello', toolUses: [] }] } as never),
    /** A turn ends: a helper's, or main's. */
    end: (agentId?: string, reason = 'answer') =>
      $.turn.complete({
        answer: reason === 'answer' ? 'it is done' : '',
        durationMs: 1,
        isAborted: reason === 'aborted',
        turnId: agentId ? `e-${++turns}` : 't-main',
        reason,
        ...(agentId ? { agentId } : {}),
      } as unknown as Args<'turn.complete'>),
    /** Draws one card of the pane, after a press where one is named. */
    pane: (name: string, card: string, press?: string) => draw(pane(46), `${name}: ${card}`, card, press),
    band: (name: string, columns = 120) => draw(band(columns, 4), name),
  }
}
type Own = Awaited<ReturnType<typeof ownSession>>

function scene(name: string, fill: (s: Own) => Promise<void>, figures?: (minute: number) => object) {
  test(`terminal baseline: ${name}`, ENGINE, async ($, on) => {
    const s = await ownSession($, on, figures)
    try {
      await fill(s)
    } finally {
      await s.close()
    }
  })
}

// Several drawings of one session, in order. All are drawn before one fails the
// test, so a single run prints each that changed.
async function drawAll(...draws: (() => Promise<void>)[]) {
  const failures: string[] = []
  for (const draw of draws) await draw().catch((err: unknown) => failures.push(err instanceof Error ? err.message : String(err)))
  if (failures.length > 0) throw new Error(failures.join('\n'))
}

const TODOS = ['read the code', 'write the form', 'test the form', 'write the docs', 'ship it']

// Two todos of five done in two minutes each, one call still out, and a last call
// that failed. Opened, MAIN lists the last 12 of its 14 calls.
scene('main with a todo list, a failed call and its tool log', async s => {
  await s.turn()
  await s.think(undefined, { effort: 'high' })
  for (const done of [0, 1, 2]) {
    if (done) await s.clock.advance(2 * MIN)
    const status = (i: number) => (i < done ? 'completed' : i === done ? 'in_progress' : 'pending')
    await s.call({ tool: 'TodoWrite', todos: TODOS.map((content, i) => ({ content, activeForm: `now: ${content}`, status: status(i) })) })
  }
  for (let i = 1; i <= 8; i++) await s.call({ tool: 'Read', file_path: `/work/app/src/part-${i}.ts` })
  await s.call({ tool: 'Edit', file_path: '/work/app/src/form.tsx' }, { ms: 2 * SEC })
  await s.leave({ tool: 'Bash', command: 'npm run watch' })
  await s.call({ tool: 'Bash', command: 'npm test' }, { ms: 3 * SEC, error: 'one test failed\nmore' })
  await s.clock.advance(4 * SEC)
  await s.pane('todos', 'main', 'x-main')
})

// A plan with no step names, so its note counts the helpers of the step at hand:
// not the one before it, nor the one a helper started.
scene('main at work on a step with helpers of its own', async s => {
  await s.turn()
  await s.report({ done: 0, total: 5 })
  await s.clock.advance(2 * MIN)
  await s.report({ done: 1 })
  await s.spawn('read the code', 'Explore')
  await s.clock.advance(2 * MIN)
  await s.end('ag-1')
  await s.report({ done: 2, note: 'Build it' })
  await s.spawn('build the form')
  await s.clock.advance(10 * SEC)
  await s.spawn('build the page')
  await s.spawn('build the menu')
  await s.spawn('find the icons', 'Explore', 'ag-2')
  await s.clock.advance(20 * SEC)
  await s.end('ag-2')
  await s.leave({ tool: 'Bash', command: 'npm run build' })
  await s.clock.advance(12 * SEC)
  await s.pane('at work', 'main')
})

// Eleven requests. The main turn was stopped, so all that was open then is late;
// the last two came after it. Two closed at one moment, the first of them ticked last.
// The first lines of the two long ones fill the column, or miss it by a cell.
scene('late requests, in the pane and on the band', async s => {
  await s.ask('write the release notes')
  await s.ask('add a dark theme')
  await s.ask('fix the login bug')
  await s.turn()
  await s.tick('a3', 'done', 'login works')
  await s.clock.advance(MIN)
  await s.tick('a2', 'dropped', 'the theme can wait')
  await s.tick('a1', 'done', 'notes are in')
  await s.ask('rename the settings page')
  await s.ask('check the old links')
  await s.ask('move all help pages over to a new folder, keep every old link alive and say which are gone')
  await s.clock.advance(61 * MIN)
  await s.ask('try the new font')
  await s.tick('a7', 'partial', 'only the headings')
  await s.ask('make the search box find all words with an accent')
  await s.clock.advance(5 * MIN)
  await s.ask('sort the menu')
  await s.spawn('scan docs', 'Explore')
  await s.clock.advance(9 * SEC)
  await s.end('ag-1')
  await s.end(undefined, 'aborted')
  await s.clock.advance(MIN)
  await s.ask('one more thing: the logo')
  await s.ask('sum up the week')
  await s.tick('a11', 'partial', 'five days of seven')
  await s.clock.advance(10 * SEC)
  await drawAll(
    () => s.pane('late', 'asks'),
    () => s.band('late: band'),
  )
})

const at = (minutes: number) => new Date(START + minutes * MIN).toISOString()

// The five hours run out in nine minutes and the week in under an hour, both before
// their reset; part of the cost is a guess, and the context was compacted twice.
// The band loses the context first, then the forecast, then the counts.
scene(
  'limits that run out before their reset, in the pane and on the band',
  async s => {
    await s.begin()
    await s.spawn('scan docs', 'Explore')
    await s.clock.advance(MIN)
    await s.compact('manual')
    await s.clock.advance(3 * MIN)
    await s.compact('auto')
    await s.clock.advance(2 * MIN)
    await drawAll(
      () => s.pane('limits', 'hdr'),
      ...[120, 80, 60, 50].map(columns => () => s.band(`limits: band ${columns}`, columns)),
    )
  },
  minute => ({
    // Compacted at minutes 1 and 4: the count after it is another one than before.
    context: minute < 4.05 ? { window: 200_000, percent: 80, tokens: 160_000 } : { window: 200_000, percent: 64, tokens: 128_000 },
    rateLimits: [
      { kind: 'five_hour', percentUsed: 40 + 4 * minute, resetsAt: at(200) },
      { kind: 'seven_day', percentUsed: 70 + 0.5 * minute, resetsAt: at(76 * 60) },
    ],
    cost: { usd: 1 + 0.2 * minute, hasUnknownPrice: true },
  }),
)

scene(
  'a limit that resets before it runs out and no spend, in the pane and on the band',
  async s => {
    await s.begin()
    await s.spawn('scan docs', 'Explore')
    await s.clock.advance(6 * MIN)
    await drawAll(
      () => s.pane('rest', 'hdr'),
      () => s.band('rest: band'),
    )
  },
  minute => ({
    context: { window: 200_000, percent: 88, tokens: 176_000 },
    rateLimits: [{ kind: 'five_hour', percentUsed: 60 + 3 * minute, resetsAt: at(10) }],
    cost: { usd: 2 },
  }),
)

scene(
  'a cost too young for a burn rate',
  async s => {
    await s.begin()
    await s.turn()
    await s.clock.advance(10 * SEC)
    await s.pane('young', 'hdr')
  },
  () => ({ context: { window: 200_000, percent: 12, tokens: 24_000 }, rateLimits: [], cost: { usd: 0.5 } }),
)

// Seven open helpers, one more than there are full cards. The oldest needs an OK
// while the engine calls it waiting; the next, which has no role, is only waiting.
// Of the rest, one has no role and gave no total, one was started by it and is short
// of room, one is at work, one failed its last call, and one more needs an OK.
// An eighth helper then makes a line of the waiting one.
scene('seven open helpers, one opened, and an eighth', async s => {
  await s.begin()
  const crew = [
    ['find the config', 'Explore'], ['task two'], ['task three', 'general-purpose', 'ag-1'], ['review the diff', 'general-purpose', 'ag-3'],
    ['fix the login page'], ['plan the move', 'Plan'], ['build the form'],
  ] as const
  for (const [description, type, parent] of crew) {
    await s.spawn(description, type, parent)
    await s.clock.advance(7 * SEC)
  }
  await s.leave({ tool: 'Bash', command: 'cat ~/.npmrc', agentId: 'ag-1' })
  await s.needsOk('Bash', 'ag-1')
  s.say('ag-1', { status: 'waiting' })
  s.say('ag-2', { status: 'waiting' })
  await s.report({ done: 2, note: 'Reading on', agentId: 'ag-3' })
  s.say('ag-4', { contextWindowSize: 200_000, cost: { usd: 0.42 } })
  await s.think('ag-4', { tokens: 180_000, effort: 'high' })
  await s.call({ tool: 'Read', file_path: '/work/app/move.md', agentId: 'ag-6' }, { ms: 2 * SEC })
  await s.call({ tool: 'WebSearch', query: 'move a page', agentId: 'ag-6' }, { ms: 3 * SEC, error: 'no network' })
  await s.clock.advance(6 * SEC)
  await s.call({ tool: 'Read', file_path: '/work/app/login.ts', agentId: 'ag-5' }, { ms: 4 * SEC })
  await s.call({ tool: 'Bash', command: 'npm test', agentId: 'ag-5' }, { error: 'one test failed' })
  await s.leave({ tool: 'Grep', pattern: 'password', agentId: 'ag-5' })
  await s.leave({ tool: 'Write', file_path: '/work/app/form.tsx', agentId: 'ag-7' })
  await s.needsOk('Write', 'ag-7')
  await s.clock.advance(3 * SEC)
  await drawAll(
    () => s.pane('crowd', 'run', 'x-ag-5'),
    async () => {
      await s.spawn('test the menu')
      await s.pane('crowd of eight', 'ag-2')
    },
  )
})

// Eight helpers that ended: six well, one cut off, one stopped. Shut, DONE has five
// lines; opened, all; beside a helper at work, three.
scene('eight helpers done, folded, all shown, and beside one at work', async s => {
  for (let i = 1; i <= 8; i++) {
    const id = `ag-${i}`
    await s.spawn(`test part ${i} of it`)
    await s.clock.advance(i * SEC)
    if (i === 6 || i === 7) s.say(id, { status: 'completed', cost: { usd: i === 6 ? 0.25 : 12.34 } })
    if (i === 6 || i === 7) await s.think(id, { stop: i === 6 ? 'max_tokens' : 'end_turn' })
    await s.end(id, i === 6 ? 'error' : i === 8 ? 'aborted' : 'answer')
  }
  await drawAll(
    () => s.pane('many', 'done'),
    () => s.pane('many, all', 'done', 'fold-done'),
    async () => {
      await s.spawn('scan docs', 'Explore')
      await s.pane('many, one open', 'done', 'fold-done')
    },
  )
})

// Calls of every kind, by main and two helpers: slow, failed and still out, more
// than ACTIVITY has rows for. One file has two editors, one folder was only read,
// and one file lies in the home folder. FILES fills its eight lines beside an open
// helper, and its sixteen once none is left: with one line more it would open a
// folder, with one less it would shut one.
scene('calls of every kind, and the files before and after the helpers end', async s => {
  const app = (path: string) => ({ file_path: `/work/app/${path}` })
  await s.begin()
  await s.turn()
  await s.spawn('scan docs', 'Explore')
  await s.spawn('build the form')
  await s.call({ tool: 'Read', file_path: '/home/pat/notes/plan.md' })
  await s.call({ tool: 'Edit', ...app('src/login.ts') })
  await s.call({ tool: 'Bash', command: 'npm run lint' }, { ms: SEC, error: 'lint failed' })
  await s.call({ tool: 'Bash', command: 'npm run build' }, { ms: 40 * SEC })
  await s.call({ tool: 'Read', ...app('docs/api.md'), agentId: 'ag-1' }, { ms: 2 * SEC })
  for (const page of ['guide', 'faq', 'setup']) await s.call({ tool: 'Read', ...app(`docs/${page}.md`), agentId: 'ag-1' })
  await s.call({ tool: 'WebFetch', url: 'https://example.com/form' }, { ms: 8 * SEC })
  await s.call({ tool: 'mcp__tracker__list_issues' }, { ms: 3 * SEC })
  for (const part of ['login', 'form']) await s.call({ tool: 'Read', ...app(`tests/${part}.test.ts`), agentId: 'ag-2' })
  await s.clock.advance(MIN)
  await s.call({ tool: 'Write', ...app('src/form/input.tsx') })
  await s.call({ tool: 'Read', ...app('src/form/field.tsx') })
  await s.call({ tool: 'Edit', ...app('src/login.ts'), agentId: 'ag-2' })
  await s.call({ tool: 'Edit', ...app('src/never.ts') }, { error: 'no such file' })
  await s.call({ tool: 'Skill', skill: 'tidy' })
  await s.call({ tool: 'WebSearch', query: 'form labels' }, { error: 'no network' })
  await s.leave({ tool: 'Bash', command: 'npm run watch' })
  await s.clock.advance(4 * SEC)
  await s.leave({ tool: 'PowerShell', command: 'Get-Item form', agentId: 'ag-2' })
  await s.clock.advance(4 * SEC)
  await s.leave({ tool: 'Grep', pattern: 'label', agentId: 'ag-1' })
  await s.clock.advance(4 * SEC)
  await drawAll(
    () => s.pane('calls', 'activity'),
    () => s.pane('calls', 'tree'),
    async () => {
      for (const id of ['ag-1', 'ag-2']) await s.end(id)
      await s.call({ tool: 'Read', ...app('docs/intro.md') })
      await s.pane('calls over', 'tree')
    },
  )
})

// Ten messages, and one that reached nobody. The card has eight rows, and today it
// keeps the oldest eight.
scene('messages between helpers', async s => {
  await s.spawn('scan docs', 'Explore')
  await s.spawn('build the form')
  await s.send(undefined, 'ag-1', 'start with the guide')
  await s.clock.advance(61 * MIN)
  await s.send('ag-1', 'team-lead', 'the guide names three forms, and each of them has fields the page never shows')
  await s.clock.advance(4 * MIN)
  await s.send('ag-1', 'ag-2', 'use the second form')
  await s.send('ag-2', 'nobody', 'is anyone there')
  for (let i = 4; i <= 10; i++) {
    await s.clock.advance(i * SEC)
    await s.send('ag-2', 'tester', `part ${i} is ready`)
  }
  await s.pane('messages', 'msgs')
})

// Two helpers one after the other, 20 s apart, so together no faster than one, and
// a main turn that was stopped with one request open. `rests`: the second is idle.
async function oneByOne(s: Own, rests = false) {
  await s.ask('fix the login bug')
  await s.turn()
  await s.spawn('scan docs', 'Explore')
  await s.clock.advance(MIN)
  await s.end('ag-1')
  await s.clock.advance(20 * SEC)
  await s.spawn('build the form')
  await s.call({ tool: 'Bash', command: 'npm test', agentId: 'ag-2' }, { ms: 50 * SEC })
  if (rests) s.say('ag-2', { status: 'idle' })
  await s.end('ag-2')
  await s.end(undefined, 'aborted')
  await s.clock.advance(30 * SEC)
}

scene('a batch of two that did not overlap, in the pane and on the band', async s => {
  await oneByOne(s)
  await drawAll(
    () => s.pane('one by one', 'batch'),
    () => s.band('one by one: band'),
  )
})

scene('the band after a batch with one helper at rest', async s => {
  await oneByOne(s, true)
  await s.band('one rests: band')
})

// Main asks for an OK. `beside`: a helper does too; else the one helper is done.
async function asking(s: Own, beside: boolean) {
  await s.begin()
  await s.turn()
  await s.spawn('build the form')
  await s.clock.advance(5 * SEC)
  if (!beside) await s.end('ag-1')
  await s.leave({ tool: 'Bash', command: 'git push' })
  await s.needsOk('Bash')
  if (beside) {
    await s.leave({ tool: 'Write', file_path: '/work/app/form.tsx', agentId: 'ag-1' })
    await s.needsOk('Write', 'ag-1')
  }
  await s.clock.advance(12 * SEC)
}

scene('main and a helper need an OK, in the pane and on the band', async s => {
  await asking(s, true)
  await drawAll(
    () => s.pane('two need an OK', 'needs'),
    () => s.pane('two need an OK', 'run'),
    () => s.band('two need an OK: band'),
  )
})

// A disk with the card of a pipeline's run, and a pane that is open. `$.session.id()` is s-1.
function withRun(on: On, over: object = {}) {
  const card = JSON.stringify({ v: 1, session: 's-1', feature: '061-login', at: new Date(START).toISOString().replace('.000Z', 'Z'), label: 'commit', position: 15, total: 20, state: 'at-gate', gate: 'commit', pending: 2, ...over })
  on('session.root', () => ({ value: '/work/app' }))
  on('session.id', () => ({ value: 's-1' }))
  on('ui.panes', () => ({ value: [{ id: 'mission-control', isShown: true, isPlaced: true }] as never }))
  on('fs.stat', (_, e) => ({ value: { kind: e.path.endsWith('.json') ? 'file' : 'dir', size: card.length, mtimeMs: 1, isLink: false } as never }))
  on('fs.read', () => ({ value: card }) as never)
}

const RUNS: Record<string, object> = {
  'a run of the pipeline': {},
  'a run a hook rejected, no question open': { state: 'blocked', gate: undefined, pending: 0 },
  'a run of another session at its second question': { session: 's-2', label: 'implementer', gate: 'review' },
  'a run of another session': { session: 's-2', state: 'stopped', gate: undefined },
}
for (const [name, over] of Object.entries(RUNS)) {
  test(`terminal baseline: ${name}`, ENGINE, async ($, on) => {
    withRun(on, over)
    const s = await ownSession($, on)
    await s.begin()
    // Drawn once, as an open pane is: from then on the mod looks for a card.
    await (await $.ui.mount(pane(46))).unmount()
    await s.clock.advance(5 * MIN)
    await s.pane(name, 'pipe')
  })
}

// A small dock, 44 columns by 18 rows, and more helpers than it can hold: who waits
// for you is on the screen before any scroll.
/** How many rows of the screen each part of the pane begins under. */
const rowsUnder = (root: Node): Map<unknown, number> => {
  const under = new Map<unknown, number>()
  // Gives how high a part is: in a column the parts stand one under the other, in a row side by side.
  const walk = (n: Node | string, at: number): number => {
    if (typeof n === 'string') return 1
    const { key, height, flexDirection } = n.props ?? {}
    if (key !== undefined && !under.has(key)) under.set(key, at)
    let own = 0
    for (const c of n.type === 'Text' ? [] : (n.children ?? [])) own = flexDirection === 'column' ? own + walk(c, at + own) : Math.max(own, walk(c, at))
    return typeof height === 'number' ? height : Math.max(1, own)
  }
  walk(root, 0)
  return under
}

test('terminal: in a small pane with twenty helpers and a run of the pipeline, who waits for you and the run are in sight', ENGINE, async ($, on) => {
  withRun(on)
  const s = await ownSession($, on)
  await s.begin()
  await s.ask('fix the login bug')
  await s.turn()
  for (let i = 1; i <= 20; i++) await s.spawn(`part ${i}`)
  const small = pane(44)
  const at18 = { ...small, props: { ...small.props, scroll: { offset: 0, bodyRows: 18 } } }
  const parts = async () => {
    const ui = await $.ui.mount(at18)
    const root = (await ui.drawn()) as Node
    await ui.unmount()
    return { under: rowsUnder(root), run: keyed(root, 'pipe-now') }
  }
  await parts()
  await s.leave({ tool: 'Bash', command: 'git push', agentId: 'ag-19' })
  await s.needsOk('Bash', 'ag-19')
  await s.clock.advance(12 * SEC)
  const { under, run } = await parts()
  expect(under.get('needs')).toBeLessThan(18)
  expect(under.get('pipe')).toBeGreaterThan(Number(under.get('needs')))
  expect(under.get('pipe')).toBeLessThan(18)
  // Ours keeps its color where it has no room for a card.
  expect(run && runOf(run)).toContain('{#f5c542| commit, no answer yet}')
  // It takes two rows, and the next card follows.
  expect(Number(under.get('asks')) - Number(under.get('pipe'))).toBe(2)
  await s.close()
})

test('terminal: in a small pane with twenty helpers, the one that waits for you is in sight', ENGINE, async ($, on) => {
  const s = await ownSession($, on, () => ({
    context: {
      window: 200_000, percent: 71, tokens: 142_000,
      breakdown: { rawMaxTokens: 200_000, isAutoCompactEnabled: true, autoCompactThreshold: 167_000, categories: [{ name: 'Messages', kind: 'used', tokens: 120_000 }] },
    },
    rateLimits: ['five_hour', 'seven_day'].map(kind => ({ kind, percentUsed: 80, resetsAt: new Date(START + 60 * MIN).toISOString() })),
    cost: { usd: 3 },
  }))
  await s.begin()
  await s.ask('fix the login bug')
  await s.turn()
  await s.compact('auto')
  for (let i = 1; i <= 20; i++) await s.spawn(`part ${i}`)
  const site = pane(44)
  const rows = async (): Promise<{ key: unknown; text: string }[]> => {
    const ui = await $.ui.mount(site)
    const cards = ((await ui.drawn()) as Node).children ?? []
    await ui.unmount()
    return cards.flatMap(card => (typeof card === 'string' ? [] : [{ key: card.props?.key, text: runOf(card) }]))
  }
  expect((await rows()).some(r => r.key === 'needs')).toBe(false)
  await s.leave({ tool: 'Bash', command: 'git push', agentId: 'ag-19' })
  await s.needsOk('Bash', 'ag-19')
  await s.clock.advance(12 * SEC)
  const seen = await rows()
  // Above every card: nothing that grows below it, such as the opened context, moves it out of sight.
  expect(seen.slice(0, 2).map(r => r.key)).toEqual(['needs', 'hdr'])
  expect(seen[0]?.text).toContain('part 19')
  expect(seen[0]?.text).toContain('OK for Bash')
  // It alone waits, so there are no others to count.
  expect(seen[0]?.text).not.toContain('+')
  await s.close()
})

// The context with all the engine tells of it: closed, opened, and near its end.
test('terminal baseline: the context', ENGINE, async ($, on) => {
  let tokens = 63_000
  const s = await ownSession($, on, () => ({
    context: {
      window: 1_000_000, percent: Math.round(tokens / 10_000), tokens,
      breakdown: {
        rawMaxTokens: 400_000, isAutoCompactEnabled: true, autoCompactThreshold: 367_000,
        categories: [{ name: 'System prompt', kind: 'used', tokens: 2757 }, { name: 'Messages', kind: 'used', tokens: 46_689 }, { name: 'Free space', kind: 'free', tokens: 304_000 }],
      },
    },
    rateLimits: [],
  }))
  await s.begin()
  await s.pane('the context', 'hdr')
  await s.pane('the context, opened', 'hdr', 'x-context')
  await s.spawn('build the form')
  tokens = 350_000
  await s.clock.advance(5 * SEC)
  await s.band('the context near its end: band')
  await s.close()
})

scene('the band while main alone needs an OK', async s => {
  await asking(s, false)
  await s.band('main needs an OK: band')
})
