import { expect, mock, test } from 'claude-code/testing'
import type { Engine, MockClock } from 'claude-code/testing'
import type { AgentInfo, Args, On } from 'claude-code'
import { workingRow } from './eta'
import { crewWords, heldOf, shownOf } from './held'
import { batchesOf } from './summary'

// A helper's state, as the engine's own list gives it, and what must not follow
// from it. The sequences are the ones 2.1.311, 346, 353 and 358 were measured
// to raise: a helper that answers while a shell of its own still runs is listed
// `waiting`, and its wake is an agent.spawn with `resume`, under the same id.

const ENGINE = { timeoutMs: 15_000 }

type Status = AgentInfo['status']
type Step = { stop?: string | null; isEmpty?: boolean }

/** Holds an answer of the engine's back: from `hold` on, until the function it gives is called. */
function gate() {
  let shut: Promise<void> | undefined
  return {
    pass: () => shut,
    hold(): () => void {
      let open = () => {}
      shut = new Promise<void>(done => {
        open = () => {
          shut = undefined
          done()
        }
      })
      return open
    },
  }
}

/** A session on Windows (so a sound is a process), its list in `listed`, and all it was heard to do. */
async function session($: Engine, on: On, isInteractive = true) {
  const clock = mock.clock(on, { now: 100_000 })
  const listed = new Map<string, AgentInfo>()
  const heard = { sounds: 0, toasts: [] as string[] }
  const step: Step = {}
  let nextId = ''
  on('env.get', () => ({ value: 'Windows_NT' }))
  on('process.run', (_$, e) => {
    if ((e.init?.env?.MC_SOUND ?? '').endsWith('sounds/done.wav')) heard.sounds++
    return { value: { exitCode: 0, stdout: '', stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }
  })
  on('ui.toast', (_$, e) => {
    heard.toasts.push((e as unknown as { text: string }).text)
    return { value: undefined }
  })
  on('session.start', () => ({ cwd: 'D:/w' }))
  on('command.register', (_$, e) => ({ value: { command: e.name } }))
  on('tool.register', (_$, e) => ({ value: { tool: e.name } }))
  on('ui.panes', () => ({ value: [] }))
  const lists = gate()
  const calls = gate()
  on('agent.list', async () => {
    // Read at once, answered late.
    const value = [...listed.values()]
    await lists.pass()
    return { value }
  })
  on('agent.spawn', () => ({ model: 'claude-opus-5-5', agentId: nextId }))
  on('prompt.submit', (_$, e) => ({ text: e.text }))
  on('turn.start', (_$, e) => ({ turnId: e.turnId }))
  on('turn.complete', () => ({ text: '' }))
  on('tool.call', async () => {
    await calls.pass()
    return { result: 'ok' }
  })
  on('turn.step', async function* (_$, e) {
    const usage = step.isEmpty ? null : { model: 'claude-opus-5-5', input_tokens: 20_000, output_tokens: 10 }
    return { turnId: e.turnId, index: e.index, answer: '', toolUses: [], stopReason: step.stop ?? null, usage } as never
  })
  await $.session.start({ cwd: 'D:/w', surface: isInteractive ? 'terminal' : null, isInteractive } as unknown as Args<'session.start'>)

  const settle = async () => {
    await clock.settle()
    for (let i = 0; i < 50; i++) await Promise.resolve()
  }
  const say = (id: string, status: Status) => void listed.set(id, { ...listed.get(id)!, status })
  return {
    clock, heard, listed, say, step, settle,
    holdList: lists.hold, holdCalls: calls.hold,
    /** The Agent call that makes a helper, or (`wake`) the engine's own spawn of one it holds. */
    async spawn(id: string, o: { description?: string; prompt?: string; parent?: string; isWake?: boolean } = {}) {
      const description = o.description ?? 'fix the login page'
      nextId = id
      listed.set(id, { id, description, type: 'general-purpose', status: 'running', ...(o.parent ? { parentId: o.parent } : {}) } as AgentInfo)
      await $.agent.spawn({
        tool_use_id: o.isWake ? '' : `tu-${id}`,
        prompt: o.prompt ?? description,
        description,
        subagentType: 'general-purpose',
        ...(o.parent ? { parentAgentId: o.parent } : {}),
        ...(o.isWake ? { resume: { agentId: id } } : {}),
      } as unknown as Args<'agent.spawn'>)
    },
    call: (id: string, tool = 'Bash') => $.tool.call({ tool, command: 'x', tool_use_id: `c-${id}-${tool}`, agentId: id } as never),
    /** One request of its model, which stops for `step.stop`. */
    async model(id: string) {
      const one = $.turn.step({ turnId: `t-${id}`, index: 0, model: 'claude-opus-5-5', messageCount: 1, agentId: id } as never)
      for await (const _ of one) {
        // No chunks: the step answers with its result alone.
      }
      await one.result
    },
    /** A turn ends; the engine's list has its new word by the time the hook's next resolves. */
    async end(id: string | undefined, then: Status = 'completed', reason = 'answer') {
      if (id) say(id, then)
      await $.turn.complete({
        answer: reason === 'answer' ? 'ok' : '', durationMs: 1000, isAborted: reason === 'aborted',
        turnId: `t-${id ?? 'main'}`, reason, ...(id ? { agentId: id } : {}),
      } as unknown as Args<'turn.complete'>)
      await settle()
    },
  }
}
const PANE = {
  plugin: 'mission-control', component: 'Pane', requestId: 'mission-control', surface: 'terminal',
  props: { title: 'Mission Control', isFocused: false, bodyColumns: 70, placement: 'dock', scroll: { offset: 0, bodyRows: 120 }, view: {} },
} as const

const BAND = {
  plugin: 'mission-control', component: 'AbovePrompt', surface: 'terminal',
  props: { hasSurvey: false, isCollapsed: false, isWorking: true, maxRows: 4, bodyColumns: 120, scroll: { offset: 0, bodyRows: 4 }, view: {} },
} as const
const SPINNER = {
  plugin: 'mission-control', component: 'Spinner', surface: 'terminal',
  props: { word: 'Working', message: null, suffix: '…', mode: 'thinking' },
} as const
const SURFACES = ['terminal', 'desktop'] as const

type Node = { type: string; props?: Record<string, unknown>; children?: (Node | string)[] }
const textOf = (n: Node | string): string => (typeof n === 'string' ? n : (n.children ?? []).map(textOf).join(''))
const keyed = (n: Node | string, key: string): Node | undefined => {
  if (typeof n === 'string') return undefined
  if (n.props?.key === key) return n
  for (const c of n.children ?? []) {
    const hit = keyed(c, key)
    if (hit) return hit
  }
  return undefined
}
/** What the pane shows now: the text under any key, '' where nothing is drawn. */
async function drawn($: Engine, surface: (typeof SURFACES)[number] = 'terminal', bodyColumns = 70): Promise<(key: string) => string> {
  const ui = await $.ui.mount({ ...PANE, surface, props: { ...PANE.props, bodyColumns } })
  const root = (await ui.drawn()) as Node
  await ui.unmount()
  return key => {
    const n = keyed(root, key)
    return n ? textOf(n) : ''
  }
}
async function bandText($: Engine, surface: (typeof SURFACES)[number] = 'terminal', bodyColumns: number = BAND.props.bodyColumns): Promise<string> {
  const ui = await $.ui.mount({ ...BAND, surface, props: { ...BAND.props, bodyColumns } })
  const all = textOf((await ui.drawn()) as Node)
  await ui.unmount()
  return all
}

async function asksRow($: Engine): Promise<string> {
  const ui = await $.ui.mount(PANE)
  const all = JSON.stringify(await ui.drawn())
  await ui.unmount()
  return /✓\d+(?: · ↩\d+)? · \d+ open/.exec(all)?.[0] ?? 'none'
}

// --- the words alone ------------------------------------------------------------

test('states: a failure is a failure whatever the list says, and a fork at rest is over', async () => {
  expect(shownOf({ status: 'failed', held: 'waiting' })).toBe('failed')
  expect(shownOf({ status: 'done', held: 'waiting' })).toBe('waiting')
  expect(shownOf({ status: 'done' })).toBe('done')
  expect(heldOf({}, 'idle')).toBe('idle')
  expect(heldOf({ forked: true }, 'idle')).toBeUndefined()
  expect(heldOf({ forked: true }, 'waiting')).toBe('waiting')
  expect(heldOf({}, 'running')).toBeUndefined()
  expect(heldOf({}, 'completed')).toBeUndefined()
})

test('states: the crew is counted by state, the working ones first', async () => {
  expect(crewWords(['idle', 'waiting', 'running', 'running', 'pending', 'done'], true)).toBe('2 helpers working · 1 waiting · 1 not started · 1 idle')
  expect(crewWords(['waiting'], true)).toBe('1 helper waiting')
  expect(crewWords(['done', 'failed'])).toBe('')
})

test('states: the row beside the prompt gives a waiting helper no time left', async () => {
  const track = { startedAt: 0, lastAt: 120_000, done: 2, total: 4, marks: [{ at: 60_000, n: 1, perStepMs: 60_000 }, { at: 120_000, n: 1, perStepMs: 60_000 }] }
  const row = (status: string) => workingRow({ todos: [], helpers: [{ status, track }], now: 120_000 })
  expect(row('running')).toBe('1 helper working · ~2m left')
  expect(row('waiting')).toBe('1 helper waiting')
  expect(row('idle')).toBeUndefined()
})

test('states: a batch counts what this run cost, not what the helper had cost before its wake', async () => {
  const one = (o: object) => batchesOf([{ id: 'a', status: 'done' as const, startedAt: 0, endedAt: 1000, toolCount: 0, ...o }], 1000)[0]?.cost
  expect(one({ cost: { usd: 1.5 }, costBefore: { usd: 1 } })).toEqual({ usd: 0.5 })
  // Nobody knew the cost before, so nobody knows this run's.
  expect(one({ cost: { usd: 1.5 }, costBefore: null })).toBeUndefined()
  // The engine's total started over: all of it is this run's.
  expect(one({ cost: { usd: 0.25 }, costBefore: { usd: 1 } })).toEqual({ usd: 0.25 })
  expect(one({ cost: { usd: 1.5, isGuess: true }, costBefore: { usd: 1 } })).toEqual({ usd: 0.5, isGuess: true })
})

// --- what a waiting helper must not change ------------------------------------
// Sounds, toasts and asks follow the turns' own events, as before the pane drew
// the engine's word. These hold what they did then: they passed before the change.

test('states: a helper that waits on its own shell sounds, toasts and answers the ask as it always did', ENGINE, async ($, on) => {
  const s = await session($, on)
  await $.prompt.submit({ text: 'fix the login bug on the settings page' } as unknown as Args<'prompt.submit'>)
  await $.turn.start({ text: 'go', turnId: 'm' })
  await s.spawn('ag-1')
  await s.clock.advance(20_000)
  await s.end(undefined)
  const log: unknown[] = [[s.heard.sounds, s.heard.toasts.length, await asksRow($)]]
  await s.end('ag-1', 'waiting')
  log.push([s.heard.sounds, s.heard.toasts.length, await asksRow($)])
  await s.clock.advance(20_000)
  log.push([s.heard.sounds, s.heard.toasts.length, await asksRow($)])
  await s.spawn('ag-1', { isWake: true, prompt: '<task-notification>\n<task-id>b1</task-id>' })
  await s.clock.advance(4_000)
  await s.end('ag-1')
  log.push([s.heard.sounds, s.heard.toasts.length, await asksRow($)])
  expect(log).toEqual([
    [0, 0, '✓0 · 1 open'],
    [1, 1, '✓0 · ↩1 · 0 open'],
    [1, 1, '✓0 · ↩1 · 0 open'],
    [2, 2, '✓0 · ↩1 · 0 open'],
  ])
})

test('states: a helper that waits holds back no other helper\'s end, and is held back by none', ENGINE, async ($, on) => {
  const s = await session($, on)
  await s.spawn('ag-1')
  await s.spawn('ag-2', { description: 'review the tests' })
  await s.clock.advance(20_000)
  await s.end('ag-1', 'waiting')
  const log: unknown[] = [[s.heard.sounds, ...s.heard.toasts]]
  await s.clock.advance(2_000)
  await s.end('ag-2')
  log.push([s.heard.sounds, ...s.heard.toasts])
  expect(log).toEqual([[0], [1, '2 helpers done in 22s: fixer ✓ 20s · inspector ✓ 22s']])
})

// --- the word a helper's row shows ---------------------------------------------

// Where each surface says it.
const PLACES = {
  terminal: { helper: 'ag-1-rows', word: 'waiting…', finished: 'done', crew: 'main-rows', counts: '1 helper waiting', needs: 'run' },
  desktop: { helper: 'helper-ag-1', word: 'Waiting', finished: 'section-finished', crew: 'helpers-meta', counts: '1 waiting', needs: 'needs' },
} as const

for (const surface of SURFACES) {
  test(`states: ${surface}: a helper that waits on its own work says so at once, among the helpers and not the finished`, ENGINE, async ($, on) => {
    const at = PLACES[surface]
    const s = await session($, on)
    await s.spawn('ag-1')
    await s.clock.advance(20_000)
    expect((await drawn($, surface))(at.helper)).toContain('fix the login page')
    expect((await drawn($, surface))(at.helper)).not.toContain(at.word)
    await s.end('ag-1', 'waiting')
    for (const _ of ['at once', 'after two looks at the list']) {
      const see = await drawn($, surface)
      expect(see(at.helper)).toContain(at.word)
      expect(see(at.finished)).not.toContain('fix the login page')
      expect(see(at.crew)).toContain(at.counts)
      // Nothing here waits for the person.
      expect(see(at.crew)).not.toContain('for you')
      expect(see(at.needs)).not.toMatch(/needs you/i)
      await s.clock.advance(12_000)
    }
    await s.spawn('ag-1', { isWake: true, prompt: '<task-notification>' })
    expect((await drawn($, surface))(at.helper)).not.toContain(at.word)
  })
}

test('states: a helper held by an Agent call of its own waits, and works again once the call is back', ENGINE, async ($, on) => {
  const s = await session($, on)
  await s.spawn('ag-1')
  await s.spawn('ag-2', { description: 'review the tests', parent: 'ag-1' })
  const back = s.holdCalls()
  const calling = s.call('ag-1', 'Agent')
  s.say('ag-1', 'waiting')
  await s.clock.advance(6_000)
  const see = await drawn($)
  expect(see('ag-1-rows')).toContain('waiting…')
  expect(see('ag-2-rows')).not.toContain('waiting…')
  expect(see('main-rows')).toContain('1 helper working · 1 waiting')
  expect(await bandText($)).toContain('1 working · 1 waiting')
  // The call comes back: at work again, before the list is read again.
  s.say('ag-1', 'running')
  back()
  await calling
  await s.settle()
  expect((await drawn($))('ag-1-rows')).not.toContain('waiting…')
})

test('states: a call it makes, and an answer of its model, show a helper at work before the list does', ENGINE, async ($, on) => {
  const s = await session($, on)
  await s.spawn('ag-1')
  const waits = async () => {
    s.say('ag-1', 'waiting')
    await s.clock.advance(6_000)
    expect((await drawn($))('ag-1-rows')).toContain('waiting…')
  }
  await waits()
  const back = s.holdCalls()
  const calling = s.call('ag-1')
  await s.settle()
  expect((await drawn($))('ag-1-rows')).toContain('fixing…')
  back()
  await calling
  await waits()
  await s.model('ag-1')
  expect((await drawn($))('ag-1-rows')).toContain('fixing…')
})

test('states: an ask is not late while a helper on it waits', ENGINE, async ($, on) => {
  const s = await session($, on)
  await $.prompt.submit({ text: 'fix the login bug on the settings page' } as unknown as Args<'prompt.submit'>)
  await $.turn.start({ text: 'go', turnId: 'm' })
  await s.spawn('ag-1')
  await s.clock.advance(5_000)
  await s.end(undefined)
  s.say('ag-1', 'waiting')
  await s.clock.advance(6_000)
  const see = await drawn($)
  expect(see('ag-1-rows')).toContain('waiting…')
  expect(see('asks')).toContain('1 open')
  expect(see('asks')).not.toContain('late')
  const band = await bandText($)
  expect(band).toContain('1 waiting')
  expect(band).not.toContain('request')
})

test('states: the row beside the prompt says a helper waits', ENGINE, async ($, on) => {
  // The engine's own row, beneath the plugin: it draws the message it is handed.
  ;(on as unknown as (k: string, f: (_: unknown, e: { props: { message: string | null; word: string } }) => unknown) => void)(
    'ui.render',
    (_, e) => ({ type: 'Text', children: [e.props.message ?? e.props.word] }),
  )
  const s = await session($, on)
  await s.spawn('ag-1')
  s.say('ag-1', 'waiting')
  await s.clock.advance(6_000)
  const ui = await $.ui.mount(SPINNER)
  expect(textOf((await ui.drawn()) as Node)).toBe('1 helper waiting')
  await ui.unmount()
})

test('states: a helper the engine has not started says so, and is no working one', ENGINE, async ($, on) => {
  const s = await session($, on)
  await s.spawn('ag-1')
  s.say('ag-1', 'pending')
  await s.clock.advance(6_000)
  const see = await drawn($)
  expect(see('ag-1-rows')).toContain('not started…')
  expect(see('main-rows')).toContain('1 helper not started')
  expect(await bandText($)).toContain('1 not started')
})

test('states: a helper that rests after its turn rests at once, and is never shown at work between', ENGINE, async ($, on) => {
  const s = await session($, on)
  await s.spawn('ag-1')
  await s.clock.advance(20_000)
  await s.end('ag-1', 'idle')
  for (let i = 0; i < 6; i++) {
    const see = await drawn($)
    expect(see('ag-1-rows')).toContain('resting…')
    expect(see('main-rows')).toContain('1 helper idle')
    await s.clock.advance(3_000)
  }
})

test('states: a helper with no role says its state too', ENGINE, async ($, on) => {
  const s = await session($, on)
  await s.spawn('ag-1', { description: 'task 3' })
  expect((await drawn($))('ag-1-rows')).toContain('thinking…')
  s.say('ag-1', 'pending')
  await s.clock.advance(6_000)
  const row = (await drawn($))('ag-1-rows')
  expect(row).toContain('not started… · general-purpose')
  expect(row).not.toContain('thinking')
})

test('states: the band calls no batch over while one of it waits', ENGINE, async ($, on) => {
  const s = await session($, on)
  await s.spawn('ag-1')
  await s.spawn('ag-2', { description: 'review the tests' })
  await s.clock.advance(20_000)
  await s.end('ag-2')
  await s.end('ag-1', 'waiting')
  const band = await bandText($)
  expect(band).toContain('1 waiting')
  expect(band).toContain('✓1')
  expect(band).not.toContain('last batch')
  expect(band).not.toContain('all done')
})

test('states: a helper the engine lists no more is over', ENGINE, async ($, on) => {
  const s = await session($, on)
  await s.spawn('ag-1')
  await s.clock.advance(20_000)
  await s.end('ag-1', 'waiting')
  expect((await drawn($))('ag-1-rows')).toContain('waiting…')
  s.listed.clear()
  await s.clock.advance(5_000)
  const see = await drawn($)
  expect(see('ag-1-rows')).toBe('')
  expect(see('done')).toContain('fix the login page')
})

test('states: a word of the turn before does not reach a helper that woke', ENGINE, async ($, on) => {
  const s = await session($, on)
  await s.spawn('ag-1')
  await s.clock.advance(20_000)
  // The list is read while the helper waits, and answers only after its wake.
  const late = s.holdList()
  const ending = s.end('ag-1', 'waiting')
  await s.settle()
  await s.clock.advance(1_000)
  await s.spawn('ag-1', { isWake: true, prompt: 'go on' })
  late()
  await ending
  expect((await drawn($))('ag-1-rows')).toContain('fixing…')
})

test('states: a list read before a wake does not settle the helper that woke', ENGINE, async ($, on) => {
  const s = await session($, on)
  await s.spawn('ag-1')
  await s.clock.advance(20_000)
  await s.end('ag-1', 'waiting')
  await s.clock.advance(6_000)
  // The clock's look at the list that puts the waiting helper back to work, in flight as the wake comes.
  const late = s.holdList()
  await s.clock.advance(4_000)
  await s.spawn('ag-1', { isWake: true, prompt: 'go on' })
  late()
  await s.settle()
  expect((await drawn($))('ag-1-rows')).toContain('fixing…')
})

test('states: a waiting helper is not the one that makes room for new ones', ENGINE, async ($, on) => {
  const s = await session($, on)
  await s.spawn('ag-0')
  await s.end('ag-0', 'waiting')
  // The pane keeps 60 helpers; the finished ones go first.
  for (let i = 1; i <= 61; i++) {
    await s.spawn(`ag-${i}`, { description: `task ${i}` })
    await s.end(`ag-${i}`)
  }
  expect((await drawn($))('ag-0-rows')).toContain('waiting…')
})

test('states: a permission it needs comes before the engine\'s waiting', ENGINE, async ($, on) => {
  on('classic.PermissionRequest', () => ({}))
  const s = await session($, on)
  await s.spawn('ag-1')
  s.say('ag-1', 'waiting')
  await $.classic.PermissionRequest({ tool_name: 'Bash', tool_input: {}, agent_id: 'ag-1' } as never)
  await s.clock.advance(6_000)
  const see = await drawn($)
  expect(see('ag-1-rows')).toContain('NEEDS YOUR OK')
  expect(see('run')).toContain('1 needs you')
})

// A question is no permission: the card's words and the top row's agree.
test('states: a question and a plan are named, and not called an OK', ENGINE, async ($, on) => {
  on('classic.PermissionRequest', () => ({}))
  const s = await session($, on)
  await s.spawn('ag-1')
  await s.spawn('ag-2')
  await $.classic.PermissionRequest({ tool_name: 'AskUserQuestion', tool_input: {}, agent_id: 'ag-1' } as never)
  await $.classic.PermissionRequest({ tool_name: 'ExitPlanMode', tool_input: {}, agent_id: 'ag-2' } as never)
  await s.clock.advance(3_000)
  const see = await drawn($)
  expect(see('ag-1-rows')).toContain('! NEEDS YOU  a question')
  expect(see('ag-2-rows')).toContain('! NEEDS YOU  a plan')
})

// --- the wait ends when you answer -------------------------------------------------

// No event tells every version of the answer to a dialog. From 2.1.346 on,
// `$.session.info()` says the session waits no more; 2.1.311 has no such call,
// and there a wait ends with its tool. The kit refuses the hook there too, at
// the first call of the test, so one test asks for the others.
let isTold = false
test('states: does this version say what the session does?', ENGINE, async ($, on) => {
  on('session.info', () => ({ value: { transcriptPath: '', state: { status: 'idle' } } }) as never)
  on('turn.start', (_$, e) => ({ turnId: e.turnId }))
  try {
    await $.turn.start({ text: 'go', turnId: 't' })
    isTold = true
  } catch (err) {
    expect(String(err)).toContain('"session.info" is not an event')
  }
})

type SessionSays = { status: 'busy' | 'waiting'; waitingFor?: 'permission prompt' }
const ANSWERED: SessionSays = { status: 'busy' }
const WAITS: SessionSays = { status: 'waiting', waitingFor: 'permission prompt' }

test('states: once you answer, nobody waits for you, though the command still runs', ENGINE, async ($, on) => {
  let state = ANSWERED
  if (isTold) on('session.info', () => ({ value: { transcriptPath: '', state } }) as never)
  on('classic.PermissionRequest', () => ({}))
  const s = await session($, on, false)
  await $.turn.start({ text: 'go', turnId: 't-main' })
  await s.spawn('ag-1')
  // The dialog opens a moment before the engine's word: a wait it has not told of stays.
  await $.classic.PermissionRequest({ tool_name: 'Bash', tool_input: {} } as never)
  await s.clock.advance(3_000)
  expect((await drawn($))('needs')).toContain('Main · OK for Bash')
  state = WAITS
  await $.classic.PermissionRequest({ tool_name: 'Bash', tool_input: {}, agent_id: 'ag-1' } as never)
  await s.clock.advance(3_000)
  expect((await drawn($))('needs')).toContain('+1')
  // Both are answered: the two commands run on, and no call has ended.
  state = ANSWERED
  await s.clock.advance(3_000)
  const see = await drawn($)
  expect(see('needs') === '').toBe(isTold)
  expect(see('ag-1-rows').includes('NEEDS YOUR OK')).toBe(!isTold)
})

// In a terminal one process can hold several conversations, and one that works
// hides the wait of another: there "busy" does not say that you answered.
test('states: in a terminal a wait ends with its call, whatever the session says it does', ENGINE, async ($, on) => {
  if (!isTold) return
  let state = WAITS
  on('session.info', () => ({ value: { transcriptPath: '', state } }) as never)
  on('classic.PermissionRequest', () => ({}))
  const s = await session($, on)
  await $.turn.start({ text: 'go', turnId: 't-main' })
  await $.classic.PermissionRequest({ tool_name: 'Bash', tool_input: {} } as never)
  await s.clock.advance(3_000)
  state = ANSWERED
  await s.clock.advance(3_000)
  expect((await drawn($))('needs')).toContain('Main · OK for Bash')
})

// The band stands beside the app's own card, so it names a wait only while that
// is sure: a wait that ends with its call would be told of long after your answer.
test('states: the band says who needs you while the engine says so, and not after you answer', ENGINE, async ($, on) => {
  let state = WAITS
  if (isTold) on('session.info', () => ({ value: { transcriptPath: '', state } }) as never)
  on('classic.PermissionRequest', () => ({}))
  const s = await session($, on, false)
  await $.turn.start({ text: 'go', turnId: 't-main' })
  await s.spawn('ag-1')
  await $.classic.PermissionRequest({ tool_name: 'Bash', tool_input: {}, agent_id: 'ag-1' } as never)
  await s.clock.advance(3_000)
  for (const surface of SURFACES) expect((await bandText($, surface)).includes('needs you')).toBe(isTold)
  state = ANSWERED
  await s.clock.advance(2_000)
  for (const surface of SURFACES) {
    const band = await bandText($, surface)
    expect(band).not.toContain('needs you')
    expect(band).toContain('1 working')
    // Each surface has a drawing of its own.
    expect(band.includes('◆')).toBe(surface === 'terminal')
  }
})

// VS Code and the phone draw the band with characters, and there the engine does say it.
test('states: a band of characters names who needs you first, then the others at work', ENGINE, async ($, on) => {
  if (!isTold) return
  on('session.info', () => ({ value: { transcriptPath: '', state: WAITS } }) as never)
  on('classic.PermissionRequest', () => ({}))
  const s = await session($, on, false)
  await $.turn.start({ text: 'go', turnId: 't-main' })
  await s.spawn('ag-1', { description: 'check every page of the guide against the app' })
  await s.spawn('ag-2')
  await $.classic.PermissionRequest({ tool_name: 'Bash', tool_input: {}, agent_id: 'ag-1' } as never)
  await s.clock.advance(3_000)
  // What is asked stays whole: the long name gives way.
  expect((await bandText($)).replace(/\s+/g, ' ')).toContain('◆ ◕o◕ ! check every page of the… needs you · OK for Bash 1 working ✓0')
})

test('states: a band of characters counts a wide letter as two cells', ENGINE, async ($, on) => {
  if (!isTold) return
  on('session.info', () => ({ value: { transcriptPath: '', state: WAITS } }) as never)
  on('classic.PermissionRequest', () => ({}))
  const s = await session($, on, false)
  await $.turn.start({ text: 'go', turnId: 't-main' })
  await s.spawn('ag-1', { description: '用户指南的每一页都要对照应用检查一遍' })
  await $.classic.PermissionRequest({ tool_name: 'Bash', tool_input: {}, agent_id: 'ag-1' } as never)
  await s.clock.advance(3_000)
  expect((await bandText($)).replace(/\s+/g, ' ')).toContain('! 用户指南的每一页都要对… needs you · OK for Bash')
  // A narrow row has 12 cells less than its columns for text: the name gives way before "needs you" is cut, and goes when a few letters are all that is left of it.
  expect((await bandText($, 'terminal', 44)).replace(/\s+/g, ' ')).toContain('◆ ◕o◕ ! 用户指南的每… needs you · OK for Bash')
  expect((await bandText($, 'terminal', 32)).replace(/\s+/g, ' ')).toContain('◆ ◕o◕ ! needs you · OK for Bash')
})

test('states: the band stops saying "needs you" when the engine no longer answers', ENGINE, async ($, on) => {
  if (!isTold) return
  let isGone = false
  on('session.info', () => {
    if (isGone) throw new Error('no session')
    return { value: { transcriptPath: '', state: WAITS } } as never
  })
  on('classic.PermissionRequest', () => ({}))
  const s = await session($, on, false)
  await $.turn.start({ text: 'go', turnId: 't-main' })
  await s.spawn('ag-1')
  await $.classic.PermissionRequest({ tool_name: 'Bash', tool_input: {}, agent_id: 'ag-1' } as never)
  await s.clock.advance(3_000)
  expect(await bandText($)).toContain('needs you')
  isGone = true
  await s.clock.advance(2_000)
  expect(await bandText($)).not.toContain('needs you')
})

test('states: in a terminal the band tells of no wait: a dialog takes its place, and the call may run long after your answer', ENGINE, async ($, on) => {
  if (isTold) on('session.info', () => ({ value: { transcriptPath: '', state: WAITS } }) as never)
  on('classic.PermissionRequest', () => ({}))
  const s = await session($, on)
  await $.turn.start({ text: 'go', turnId: 't-main' })
  await s.spawn('ag-1')
  await $.classic.PermissionRequest({ tool_name: 'Bash', tool_input: {} } as never)
  await $.classic.PermissionRequest({ tool_name: 'Bash', tool_input: {}, agent_id: 'ag-1' } as never)
  await s.clock.advance(3_000)
  const band = await bandText($)
  expect(band).not.toContain('need')
  expect(band).not.toContain('◕o◕')
  expect(band).toContain('1 working')
  // The pane, which a dialog does not cover, still tells of both.
  expect((await drawn($))('needs')).toContain('+1')
})

test('states: a wait brings no band where no helper ran', ENGINE, async ($, on) => {
  if (isTold) on('session.info', () => ({ value: { transcriptPath: '', state: WAITS } }) as never)
  on('classic.PermissionRequest', () => ({}))
  on('ui.render', { component: 'AbovePrompt' }, ($$, e) => {
    const { Text } = $$.ui.resolve(e)
    return <Text>the engine's own</Text>
  })
  const s = await session($, on, false)
  await $.turn.start({ text: 'go', turnId: 't-main' })
  await $.classic.PermissionRequest({ tool_name: 'Bash', tool_input: {} } as never)
  await s.clock.advance(3_000)
  for (const surface of SURFACES) expect(await bandText($, surface)).toBe("the engine's own")
})

test('states: a dialog that opens as another one is answered still waits for you', ENGINE, async ($, on) => {
  if (!isTold) return
  let state = WAITS
  on('session.info', () => ({ value: { transcriptPath: '', state } }) as never)
  on('classic.PermissionRequest', () => ({}))
  const s = await session($, on, false)
  await $.turn.start({ text: 'go', turnId: 't-main' })
  await s.spawn('ag-1')
  await $.classic.PermissionRequest({ tool_name: 'Bash', tool_input: {} } as never)
  await s.clock.advance(3_000)
  // The answer to the first, and a dialog the engine has not told of yet.
  state = ANSWERED
  await $.classic.PermissionRequest({ tool_name: 'Edit', tool_input: {}, agent_id: 'ag-1' } as never)
  await s.clock.advance(1_000)
  state = WAITS
  await s.clock.advance(3_000)
  const see = await drawn($)
  expect(see('needs')).toContain('OK for Edit')
  expect(see('needs')).not.toContain('+1')
})

test('states: from the seventh helper on, one line says the state too', ENGINE, async ($, on) => {
  const s = await session($, on)
  for (let i = 1; i <= 8; i++) await s.spawn(`ag-${i}`, { description: `task number ${i}` })
  s.say('ag-1', 'waiting')
  s.say('ag-2', 'idle')
  await s.clock.advance(6_000)
  const see = await drawn($)
  expect(see('ag-1-s')).toContain('waiting')
  expect(see('ag-2-s')).toContain('idle')
})

test('states: a list the engine will not give changes no state', ENGINE, async ($, on) => {
  const s = await session($, on)
  await s.spawn('ag-1')
  await s.clock.advance(20_000)
  s.listed.clear()
  await s.end(undefined)
  expect((await drawn($))('ag-1-rows')).not.toContain('waiting')
})

// --- a wake is the same helper --------------------------------------------------

test('states: a helper that wakes keeps its robot, role and tools, and times its new run', ENGINE, async ($, on) => {
  const s = await session($, on)
  await s.spawn('ag-1', { description: 'task 3', prompt: 'You are the release builder. Ship it.' })
  await s.call('ag-1')
  await s.call('ag-1', 'Read')
  await s.clock.advance(20_000)
  expect((await drawn($))('ag-1-rows')).toContain('builder')
  await s.end('ag-1', 'waiting')
  await s.clock.advance(20_000)
  await s.spawn('ag-1', { description: 'task 3', isWake: true, prompt: '<task-notification>\nreview the tests' })
  await s.clock.advance(1_000)
  const see = await drawn($)
  expect(see('ag-1-rows')).toContain('builder')
  expect(see('ag-1-4')).toContain('2 tools')
  expect(see('ag-1-rows')).toContain('0:01')
})

test('states: the batch after a wake costs what its own run cost', ENGINE, async ($, on) => {
  const s = await session($, on)
  const costs = (id: string, usd: number) => void s.listed.set(id, { ...s.listed.get(id)!, cost: { usd } } as AgentInfo)
  await s.spawn('ag-1')
  costs('ag-1', 1)
  await s.model('ag-1')
  await s.clock.advance(20_000)
  await s.end('ag-1', 'waiting')
  await s.clock.advance(60_000)
  await s.spawn('ag-1', { isWake: true, prompt: 'go on' })
  await s.spawn('ag-2', { description: 'review the tests' })
  costs('ag-1', 1.5)
  costs('ag-2', 0.25)
  await s.model('ag-1')
  await s.model('ag-2')
  await s.clock.advance(20_000)
  await s.end('ag-1')
  await s.end('ag-2')
  const see = await drawn($)
  expect(see('batch')).toContain('~$0.75')
  // Its own row tells all it has cost.
  expect(see('ag-1-s')).toContain('~$1.50')
})

test('states: the time a helper waited is no step of it that runs long', ENGINE, async ($, on) => {
  const s = await session($, on)
  const report = (done: number) => $.tool.call({ tool: 'mcp__mission-control__step', done, total: 5, agentId: 'ag-1' } as never)
  await s.spawn('ag-1')
  for (const done of [0, 1, 2]) {
    await report(done)
    await s.clock.advance(60_000)
  }
  await s.end('ag-1', 'waiting')
  await s.clock.advance(10 * 60_000)
  await s.spawn('ag-1', { isWake: true, prompt: 'go on' })
  await s.clock.advance(1_000)
  const bar = (await drawn($))('ag-1-p')
  expect(bar).toContain('2/5')
  expect(bar).toContain('~3m left')
  expect(bar).not.toContain('running long')
})

test('states: a wake drops what the turn before ended with', ENGINE, async ($, on) => {
  const s = await session($, on)
  await s.spawn('ag-1')
  s.step.stop = 'max_tokens'
  await s.model('ag-1')
  await s.end('ag-1', 'failed', 'error')
  expect((await drawn($))('ag-1-s')).toContain('cut off')
  await s.spawn('ag-1', { isWake: true, prompt: 'go on' })
  expect((await drawn($))('ag-1-rows')).toContain('fixing…')
  // It fails once more, before any request of its model.
  await s.end('ag-1', 'failed', 'error')
  const see = await drawn($)
  expect(see('ag-1-s')).toContain('error')
  expect(see('ag-1-s')).not.toContain('cut off')
})

test('states: a wake of a helper nobody drew yet makes its robot, and takes no role from the message', ENGINE, async ($, on) => {
  const s = await session($, on)
  await s.spawn('ag-1', { description: 'task 3', isWake: true, prompt: 'You are the release builder.' })
  const row = (await drawn($))('ag-1-rows')
  expect(row).toContain('general-purpose')
  expect(row).not.toContain('builder')
})

// --- why a helper stopped --------------------------------------------------------

for (const [stop, says] of [['max_tokens', 'cut off'], ['model_context_window_exceeded', 'ctx full']] as const) {
  test(`states: a helper ended by ${stop} says "${says}"`, ENGINE, async ($, on) => {
    const s = await session($, on)
    s.step.stop = stop
    await s.spawn('ag-1')
    await s.model('ag-1')
    await s.end('ag-1', 'failed', 'error')
    const row = (await drawn($, 'terminal', 46))('ag-1-s')
    expect(row).toContain(says)
    // The name is what gives way, so the word must leave it room: of the row's 44 cells,
    // all but the name and its button are taken.
    expect(44 - 1 - ([...row].length - 'fix the login page'.length)).toBeGreaterThanOrEqual(8)
  })
}

test('states: in a narrow pane the line of MAIN still tells who waits', ENGINE, async ($, on) => {
  const s = await session($, on)
  await s.spawn('ag-1')
  await s.spawn('ag-2', { description: 'review the tests' })
  s.say('ag-1', 'waiting')
  await s.clock.advance(6_000)
  // 30 cells: the pane's 46 less its spare two, the frame, the robot and the button.
  const line = (await drawn($, 'terminal', 46))('main-1-t')
  expect(line).toBe('idle · 1 working · 1 waiting')
  expect([...line].length).toBeLessThanOrEqual(30)
  expect((await drawn($))('main-1-t')).toBe('idle · 1 helper working · 1 waiting')
})

test('states: an old limit does not name a later error', ENGINE, async ($, on) => {
  const s = await session($, on)
  await s.spawn('ag-1')
  s.step.stop = 'max_tokens'
  await s.model('ag-1')
  // The request after it got no answer at all.
  s.step.stop = null
  s.step.isEmpty = true
  await s.model('ag-1')
  await s.end('ag-1', 'failed', 'error')
  const see = await drawn($)
  expect(see('ag-1-s')).toContain('error')
  expect(see('ag-1-s')).not.toContain('cut off')
})
