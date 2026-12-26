// The folded parts a person opened stay open: in the next session, and after a /clear.
import { expect, mock, test } from 'claude-code/testing'
import type { TestBody } from 'claude-code/testing'
import type { Args, On } from 'claude-code'
import { isOpenIn } from './sections'

const ENGINE = { timeoutMs: 15_000 }
const PANE = {
  plugin: 'mission-control',
  component: 'Pane',
  requestId: 'mission-control',
  surface: 'desktop',
  viewport: { columns: 120, rows: 60 },
  props: { title: '', isFocused: true, placement: 'right', bodyColumns: 60 },
} as unknown as Parameters<Engine['ui']['mount']>[0]

type Engine = Parameters<TestBody>[0]
type Kept = { held: unknown; sets: unknown[]; isDown: boolean; isSilent: boolean; views: unknown[]; slow?: Promise<void>; cleared?: { value: unknown; version: number } }

const START = { cwd: '/w/app', source: 'startup', isInteractive: false } as unknown as Args<'session.start'>

/** A session with one answered request and one finished helper, so that two parts are there to open and none opens by itself. */
async function started($: Engine, on: On, held?: unknown, isSilent = false): Promise<Kept> {
  const k: Kept = { held, sets: [], isDown: false, isSilent, views: [] }
  mock.clock(on)
  // The store that all sessions share, as the engine answers for it.
  const never = new Promise<never>(() => undefined)
  on('store.get', () => (k.isSilent ? never : { value: k.held }))
  on('store.set', async (_, e) => {
    if (k.isDown) return { deny: 'the store is down' }
    if (k.isSilent) return never
    const { slow } = k
    k.slow = undefined
    await slow
    k.held = (e as { value?: unknown }).value
    k.sets.push(k.held)
    return { value: undefined }
  })
  // After a /clear the state holds nothing, and then what is written there.
  const isView = (e: unknown) => k.cleared && (e as { key?: string }).key === 'view'
  on('state.get', (_, e, next) => (isView(e) ? { value: { ...k.cleared! } } : next(e)))
  on('state.set', (_, e, next) => {
    if ((e as { key?: string }).key === 'view') k.views.push((e as { value?: { sections?: string[] } }).value?.sections)
    if (!isView(e)) return next(e)
    k.cleared = { value: (e as { value?: unknown }).value, version: k.cleared!.version + 1 }
    return { value: { isSet: true, version: k.cleared.version } }
  })
  let spawned = 0
  on('agent.spawn', () => ({ model: 'claude-opus-5-5', agentId: `ag-${++spawned}` }))
  on('session.send', () => ({ isDelivered: true }) as never)
  on('turn.complete', () => ({ text: '' }))
  on('session.start', () => ({ cwd: '/w/app' }))
  on('prompt.submit', (_, e) => ({ text: (e as { text: string }).text }))
  await $.session.start(START)
  await $.agent.spawn({ tool_use_id: 'tu-1', prompt: 'look', description: 'look around', subagentType: 'general-purpose' } as unknown as Args<'agent.spawn'>)
  await $.turn.complete({ answer: 'ok', durationMs: 1, isAborted: false, turnId: 'h1', agentId: 'ag-1', reason: 'answer' })
  await ask($, 'mend the login page')
  await answer($, 'm1')
  return k
}

/** The person asks for something: a request is open until the turn that answers it ends. */
const ask = ($: Engine, text: string) => $.prompt.submit({ text } as unknown as Args<'prompt.submit'>)
const answer = ($: Engine, turnId: string) => $.turn.complete({ answer: 'ok', durationMs: 1, isAborted: false, turnId, reason: 'answer' })

/** Which of the two parts a freshly drawn pane shows open. */
async function openIn($: Engine): Promise<string[]> {
  const pane = await $.ui.mount(PANE)
  const open: string[] = []
  for (const id of ['asks', 'finished']) {
    expect((await pane.find({ key: `s-${id}` })) ? id : `no fold ${id}`).toBe(id)
    if (await pane.find({ key: `open-${id}` })) open.push(id)
  }
  await pane.unmount()
  return open
}

/** Presses folds of one pane, as fast as they come. */
async function press($: Engine, ...ids: string[]): Promise<void> {
  const pane = await $.ui.mount(PANE)
  await Promise.all(ids.map(id => pane.press({ key: `s-${id}` })))
  await pane.unmount()
}

test('sections: a person who never opened one finds all of them folded', ENGINE, async ($, on) => {
  await started($, on)
  expect(await openIn($)).toEqual([])
})

test('sections: what was open in the last session is open in this one', ENGINE, async ($, on) => {
  const k = await started($, on, ['finished'])
  expect(await openIn($)).toEqual(['finished'])
  // To read it is not to write it.
  expect(k.sets).toEqual([])
})

test('sections: each press is kept for the next session, a close too', ENGINE, async ($, on) => {
  const k = await started($, on, ['finished'])
  await press($, 'asks')
  expect(k.held).toEqual(['finished', 'asks'])
  await press($, 'finished')
  expect(k.held).toEqual(['asks'])
  expect(await openIn($)).toEqual(['asks'])
})

test('sections: of two quick presses both are kept, though the first is written slowly', ENGINE, async ($, on) => {
  const k = await started($, on)
  let release = (): void => undefined
  k.slow = new Promise(r => (release = r))
  const pane = await $.ui.mount(PANE)
  await pane.press({ key: 's-asks' })
  await pane.press({ key: 's-finished' })
  release()
  for (let i = 0; i < 200 && k.sets.length < 2; i++) await pane.find({ key: 's-asks' })
  expect(k.sets).toEqual([['asks'], ['asks', 'finished']])
  await pane.unmount()
})

test('sections: they stay open after a /clear, which empties what the session held', ENGINE, async ($, on) => {
  const k = await started($, on, ['asks'])
  k.cleared = { value: undefined, version: 0 }
  expect(await openIn($)).toEqual(['asks'])
  // A press adds to them.
  await press($, 'finished')
  expect(k.held).toEqual(['asks', 'finished'])
  k.cleared = { value: undefined, version: 0 }
  expect(await openIn($)).toEqual(['asks', 'finished'])
})

test('sections: a reload in the middle of a session leaves its own choice alone', ENGINE, async ($, on) => {
  const k = await started($, on, ['asks'])
  await press($, 'finished')
  k.held = []
  await $.session.start(START)
  expect(await openIn($)).toEqual(['asks', 'finished'])
})

test('sections: a session that is open does not change when another one keeps its own', ENGINE, async ($, on) => {
  const k = await started($, on, ['asks'])
  k.held = ['finished']
  expect(await openIn($)).toEqual(['asks'])
  // Its next press is the last change, and that one counts.
  await press($, 'finished')
  expect(k.held).toEqual(['asks', 'finished'])
})

for (const [what, held] of Object.entries({ 'a word': 'asks', null: null, 'a number': 7, 'a list with a number in it': ['asks', 7], 'an object': { asks: true }, 'a part of a later version': ['somewhere-new'] })) {
  test(`sections: kept as ${what}, all are folded, and a press still works`, ENGINE, async ($, on) => {
    const k = await started($, on, held)
    expect(await openIn($)).toEqual([])
    await press($, 'finished')
    expect(await openIn($)).toEqual(['finished'])
    expect(k.held).toContain('finished')
  })
}

test('sections: a store that never answers holds up neither the start, nor the pane, nor a press', ENGINE, async ($, on) => {
  const k = await started($, on, ['finished'], true)
  expect(await openIn($)).toEqual([])
  await press($, 'asks')
  await press($, 'finished')
  expect(await openIn($)).toEqual(['asks', 'finished'])
  expect(k.sets).toEqual([])
})

test('sections: with nothing kept, the session writes down that all are folded, so no other one opens a part here', ENGINE, async ($, on) => {
  const k = await started($, on)
  expect(k.views).toEqual([[]])
  expect(k.sets).toEqual([])
})

test('sections: with a store that refuses, a press still opens, and no press fails', ENGINE, async ($, on) => {
  const k = await started($, on)
  k.isDown = true
  await press($, 'asks')
  expect(await openIn($)).toEqual(['asks'])
  k.isDown = false
  // The next press writes them all.
  await press($, 'finished')
  expect(k.held).toEqual(['asks', 'finished'])
})

// --- Requests open by themselves

test('sections: no third part opens by itself, as a close by hand would not hold there', async () => {
  expect(isOpenIn([], 'asks', true)).toBe(true)
  expect(isOpenIn([], 'messages', true)).toBe(true)
  expect(isOpenIn([], 'finished', true)).toBe(false)
})

test('sections: Requests is open while a request is, and folds when the last one is answered', ENGINE, async ($, on) => {
  const k = await started($, on)
  expect(await openIn($)).toEqual([])
  await ask($, 'now the logout page')
  expect(await openIn($)).toEqual(['asks'])
  await answer($, 'm2')
  expect(await openIn($)).toEqual([])
  // Nobody pressed, so there is no choice to keep.
  expect(k.sets).toEqual([])
})

test('sections: Requests closed by hand stays closed, for the next request and in the next session', ENGINE, async ($, on) => {
  const k = await started($, on)
  await ask($, 'now the logout page')
  await press($, 'asks')
  expect(await openIn($)).toEqual([])
  await answer($, 'm2')
  await ask($, 'and the settings page')
  expect(await openIn($)).toEqual([])
  expect(k.held).toEqual(['-asks'])
})

test('sections: a last session that closed Requests by hand keeps it closed in this one', ENGINE, async ($, on) => {
  await started($, on, ['-asks', 'finished'])
  await ask($, 'now the logout page')
  expect(await openIn($)).toEqual(['finished'])
})

test('sections: Requests opened by hand stays open with no request left', ENGINE, async ($, on) => {
  const k = await started($, on, ['-asks'])
  await press($, 'asks')
  expect(await openIn($)).toEqual(['asks'])
  await ask($, 'now the logout page')
  await answer($, 'm2')
  expect(await openIn($)).toEqual(['asks'])
  expect(k.held).toEqual(['asks'])
})

test('sections: a press does what its button says, though the request was answered since it was drawn', ENGINE, async ($, on) => {
  const k = await started($, on)
  await ask($, 'now the logout page')
  const pane = await $.ui.mount(PANE)
  await pane.press({ key: 's-asks' })
  await answer($, 'm2')
  expect(k.held).toEqual(['-asks'])
  await pane.press({ key: 's-asks' })
  expect(k.held).toEqual(['asks'])
  await pane.unmount()
})

// --- so do the messages, while a helper works

test('sections: Messages is open while a helper works, shows the rest on a press, and stays closed once closed', ENGINE, async ($, on) => {
  const k = await started($, on)
  const say = (text: string) => $.session.send({ to: 'ag-1', text } as never)
  for (const n of [1, 2, 3, 4]) await say(`note ${n}`)
  const look = async (...press: string[]) => {
    const pane = await $.ui.mount(PANE)
    for (const key of press) await pane.press({ key })
    const seen = { isOpen: !!(await pane.find({ key: 'open-messages' })), more: (await pane.find({ key: 'more-messages' }))?.props?.label }
    await pane.unmount()
    return seen
  }
  // The only helper there was is done.
  expect(await look()).toEqual({ isOpen: false, more: undefined })
  await $.agent.spawn({ tool_use_id: 'tu-2', prompt: 'mend', description: 'fix it', subagentType: 'general-purpose' } as unknown as Args<'agent.spawn'>)
  expect(await look()).toEqual({ isOpen: true, more: 'Show 1 more messages' })
  expect(await look('more-messages')).toEqual({ isOpen: true, more: 'Show fewer messages' })
  expect(k.sets).toEqual([])
  expect(await look('s-messages')).toEqual({ isOpen: false, more: undefined })
  expect(k.held).toEqual(['-messages'])
})
