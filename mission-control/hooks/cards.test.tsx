// The pipeline's card: what is taken from its file (cards.ts), what is said of
// it (pipeOf), and when the mod reads it. Its contract is the pipeline's own:
// "The run's card" in pipeline/docs/configuration.md.
import { expect, mock, test } from 'claude-code/testing'
import type { TestBody } from 'claude-code/testing'
import type { Args, On } from 'claude-code'

import { CARD_BYTES, parseCard } from './cards'
import { pipeOf } from './selectors'

const ENGINE = { timeoutMs: 15_000 }
const NOW = 1_760_000_000_000
const MIN = 60_000
const HOUR = 60 * MIN
const iso = (at: number) => `${new Date(at).toISOString().slice(0, 19)}Z`
const FULL = { v: 1, session: 's-1', feature: '061-login', at: iso(NOW - 5 * MIN), phase: 'K', label: 'commit', position: 15, total: 20, state: 'at-gate', gate: 'commit', pending: 2 }
const file = (over: Record<string, unknown> = {}) => JSON.stringify({ ...FULL, ...over })
const said = (over: Record<string, unknown> = {}, isOurs = true, now = NOW) => {
  const card = parseCard(file(over))
  return card && pipeOf({ card, isOurs }, now)
}

// --- what is taken from the file ------------------------------------------------

test('card: a full one is taken as it is written', async () => {
  expect(parseCard(file())).toEqual({ session: 's-1', feature: '061-login', at: NOW - 5 * MIN, label: 'commit', position: 15, total: 20, state: 'at-gate', gate: 'commit', pending: 2 })
})

test('card: what is no card of version 1 is no card', async () => {
  for (const text of ['', 'x', '[]', 'null', '1', `${file()}${file()}`, file({ v: 2 }), file({ v: '1' }), file({ v: undefined })]) expect(parseCard(text)).toBe(undefined)
})

test('card: without a run, a label or a time there is nothing to show', async () => {
  for (const over of [{ feature: '' }, { feature: 7 }, { feature: '\u200b' }, { label: undefined }, { label: '' }, { at: undefined }, { at: 'yesterday' }, { at: 12 }, { at: '2026-12-25' }, { at: '2026-12-25T10:00:00' }, { at: '2026-13-45T99:00:00Z' }]) expect(parseCard(file(over))).toBe(undefined)
})

test('card: a field or a value a later pipeline adds is skipped, and the card stays', async () => {
  const card = parseCard(file({ state: 'waiting-for-moon', gate: 'moon', extra: { a: 1 } }))
  expect(card?.state).toBe(undefined)
  expect(card?.gate).toBe(undefined)
  expect(card?.feature).toBe('061-login')
})

test('card: a number that is no phase number is left out', async () => {
  for (const over of [{ position: -1 }, { position: 21 }, { position: 1.5 }, { position: '15' }, { total: 0 }, { total: 1_000_000_000 }, { total: undefined }]) {
    const card = parseCard(file(over))
    expect([card?.position, card?.total]).toEqual([undefined, undefined])
  }
  for (const pending of [-1, 0.5, '2', 1e9, null]) expect(parseCard(file({ pending }))?.pending).toBe(undefined)
})

test('card: its words lose their hidden signs and have an end', async () => {
  const card = parseCard(file({ feature: `lo\u202egin\u001b[31m\n${'x'.repeat(500)}`, label: `com\u200bmit${'y'.repeat(500)}` }))
  expect(card?.feature.startsWith('login[31mxxx')).toBe(true)
  expect(card?.feature.length).toBe(80)
  expect(card?.label.length).toBe(40)
})

test('card: a text over the limit is not read as one', async () => {
  expect(parseCard(file({ extra: 'x'.repeat(CARD_BYTES) }))).toBe(undefined)
})

// --- what is said of it ----------------------------------------------------------

test('card: each state has its own words, and none says the run works now', async () => {
  const words = (over: Record<string, unknown>) => said({ gate: undefined, ...over })?.now
  expect(words({ state: 'recorded' })).toBe('commit')
  expect(words({ state: 'at-gate', gate: 'commit' })).toBe('commit, no answer yet')
  // G asks twice, and its label is the first question's word: the one still open has to be named.
  expect(words({ state: 'at-gate', label: 'implementer', gate: 'review' })).toBe('no answer yet: review')
  expect(words({ state: 'blocked' })).toBe('commit, rejected by a hook')
  expect(words({ state: 'stopped' })).toBe('stopped at commit')
  // A resume moves a stopped run on, and it asks again then.
  expect(words({ state: 'stopped', gate: 'commit' })).toBe('stopped at commit')
  expect(said({ state: 'stopped' })?.tone).toBe('plain')
  expect(said({ state: 'blocked' })?.tone).toBe('bad')
  expect(words({ state: 'done', label: 'done' })).toBe('done')
  expect(words({ state: 'abandoned' })).toBe('ended at commit')
  expect(words({ state: 'later-word' })).toBe('commit')
})

test('card: the phase is a number of phases, never a percent, and pre-flight has none', async () => {
  expect(said()?.place).toBe('phase 15 of 20')
  expect(said({ position: 0 })?.place).toBe(undefined)
  expect(said({ total: undefined })?.place).toBe(undefined)
  expect(said({ state: 'done' })?.place).toBe(undefined)
})

test('card: it always says how old it is, and a time ahead of the clock is no "now"', async () => {
  const age = (ms: number) => said({ at: iso(NOW - ms) })?.age
  expect(age(0)).toBe('just now')
  expect(age(5 * MIN)).toBe('5m ago')
  expect(age(3 * HOUR)).toBe('3h ago')
  expect(age(72 * HOUR)).toBe('3d ago')
  expect(age(-30_000)).toBe('just now')
  expect(age(-10 * MIN)).toBe('at an unknown time')
})

test('card: questions that wait are counted, and none is not said', async () => {
  expect(said({ pending: 1 })?.waits).toBe('1 question waits for the next stop')
  expect(said({ pending: 2 })?.waits).toBe('2 questions wait for the next stop')
  expect(said({ pending: 0 })?.waits).toBe(undefined)
  expect(said({ pending: undefined })?.waits).toBe(undefined)
  // A run that is over has no next stop.
  for (const state of ['done', 'abandoned']) expect(said({ state })?.waits).toBe(undefined)
})

test('card: another session is named only when the card names one', async () => {
  expect(said({}, false)?.whose).toBe('another session')
  expect(said({ session: undefined }, false)?.whose).toBe(undefined)
  expect(said({}, true)?.whose).toBe(undefined)
})

test('card: a run that is over goes after an hour, an open one never', async () => {
  for (const state of ['done', 'abandoned']) {
    expect(said({ state, at: iso(NOW - 59 * MIN) })?.feature).toBe('061-login')
    expect(said({ state, at: iso(NOW - 60 * MIN) })).toBe(undefined)
    expect(said({ state, at: iso(NOW + 10 * MIN) })).toBe(undefined)
  }
  expect(said({ state: 'stopped', gate: undefined, at: iso(NOW - 900 * HOUR) })?.now).toBe('stopped at commit')
})

test('card: no card, nothing said', async () => {
  expect(pipeOf(null, NOW)).toBe(undefined)
})

// --- when and what the mod reads ---------------------------------------------------

type Engine = Parameters<TestBody>[0]
type Stat = { kind: 'file' | 'dir' | 'other'; size?: number; isLink?: boolean }
const DIR = '/work/app/.delivery-kit'
const CARD = `${DIR}/cards/pipeline.json`

/** An idle session with a pane, and a disk of the test's own. */
async function desk($: Engine, on: On, start: { text?: string; isShown?: boolean; isOpen?: boolean } = {}) {
  const clock = mock.clock(on)
  await clock.set(NOW)
  const world = { root: '/work/app', id: 's-1', text: start.text, isShown: start.isShown ?? true, isOpen: start.isOpen ?? true, writes: 0, looks: 0, stats: {} as Record<string, Stat>, fails: '', hold: undefined as Promise<void> | undefined, began: () => {}, reads: 0, asked: [] as string[] }
  on('session.start', () => ({ cwd: '/work/app' }))
  on('session.root', () => ({ value: world.root }))
  on('session.id', () => ({ value: world.id }))
  on('ui.panes', () => {
    world.looks++
    return { value: (world.isOpen ? [{ id: 'mission-control', isShown: world.isShown, isPlaced: true }] : []) as never }
  })
  on('ui.open', () => ({ value: { isPlaced: true } }) as never)
  on('state.set', (_, e, next) => {
    world.writes++
    return next(e)
  })
  on('fs.stat', (_, e) => {
    world.asked.push(e.path)
    const own = world.stats[e.path]
    if (!own && (world.text === undefined || !`${e.path}/`.startsWith(`${world.root}/.delivery-kit/`))) throw new Error(`$.fs.stat(${e.path}) failed: ENOENT`)
    const plain: Stat = { kind: e.path.endsWith('.json') ? 'file' : 'dir' }
    return { value: { size: world.text?.length ?? 0, mtimeMs: 1, isLink: false, ...plain, ...own } } as never
  })
  on('fs.read', async () => {
    world.reads++
    if (world.fails) throw new Error(world.fails)
    const text = world.text ?? ''
    world.began()
    await world.hold
    return { value: text } as never
  })
  await $.session.start({ cwd: '/work/app', surface: 'terminal', isInteractive: true } as unknown as Args<'session.start'>)
  // As the engine does where a pane is open: it asks for a drawing.
  if (world.isOpen) await words($, 'terminal')
  return { clock, world, beat: () => clock.advance(5000) }
}

type Node = { type: string; props?: Record<string, unknown>; children?: (Node | string)[] }
const textOf = (n: Node | string): string => (typeof n === 'string' ? n : (n.children ?? []).map(textOf).join(n.type === 'Text' ? '' : ' '))
async function words($: Engine, surface: 'terminal' | 'desktop', bodyRows = 60, bodyColumns = 60): Promise<string> {
  const ui = await $.ui.mount({
    plugin: 'mission-control', component: 'Pane', requestId: 'mission-control', surface,
    props: { title: 'Mission Control', isFocused: false, bodyColumns, placement: 'dock', scroll: { offset: 0, bodyRows }, view: {} },
  } as never)
  const all = textOf((await ui.drawn()) as Node).replace(/\s+/g, ' ')
  await ui.unmount()
  return all
}

for (const surface of ['terminal', 'desktop'] as const) {
  test(`card: an idle session's pane shows it, and its age goes on (${surface})`, ENGINE, async ($, on) => {
    const { clock, beat } = await desk($, on, { text: file() })
    await beat()
    const first = await words($, surface)
    for (const part of ['061-login', 'no answer yet', 'phase 15 of 20', '5m ago', '2 questions wait for the next stop']) expect(first).toContain(part)
    expect(first.toLowerCase()).not.toContain('needs you')
    await clock.advance(10 * MIN)
    expect(await words($, surface)).toContain('15m ago')
  })

  test(`card: one of another session is two quiet rows (${surface})`, ENGINE, async ($, on) => {
    const { beat } = await desk($, on, { text: file({ session: 's-2' }) })
    await beat()
    const all = await words($, surface)
    expect(all).toContain(surface === 'terminal' ? 'PIPELINE 061-login 5m ago another session · commit, no answer yet' : 'Pipeline 061-login 5m ago Another session · commit, no answer yet')
    expect(all).not.toContain('phase 15 of 20')
  })

  test(`card: a project without one shows nothing of it (${surface})`, ENGINE, async ($, on) => {
    const { beat, world } = await desk($, on)
    await beat()
    expect((await words($, surface)).toLowerCase()).not.toContain('pipeline')
    expect(world.reads).toBe(0)
  })
}

test('card: a short terminal pane gives it two rows', ENGINE, async ($, on) => {
  const { beat } = await desk($, on, { text: file() })
  await beat()
  expect(await words($, 'terminal', 18)).toContain('PIPELINE 061-login 5m ago commit, no answer yet')
  expect(await words($, 'terminal', 18)).not.toContain('phase 15 of 20')
})

test('card: an idle pane is drawn again when the age changes, not at each look', ENGINE, async ($, on) => {
  const { beat, clock, world } = await desk($, on, { text: file() })
  await beat()
  world.writes = 0
  await clock.advance(50_000)
  expect(world.writes).toBe(0)
  await clock.advance(10_000)
  expect(world.writes).toBe(1)
})

for (const surface of ['terminal', 'desktop'] as const) {
  test(`card: a pane left open is drawn again as the card ages, changes, runs out and goes (${surface})`, ENGINE, async ($, on) => {
    const { beat, clock, world } = await desk($, on, { text: file() })
    const ui = await $.ui.mount({
      plugin: 'mission-control', component: 'Pane', requestId: 'mission-control', surface,
      props: { title: 'Mission Control', isFocused: false, bodyColumns: 60, placement: 'dock', scroll: { offset: 0, bodyRows: 60 }, view: {} },
    } as never)
    const now = async () => textOf((await ui.drawn()) as Node).replace(/\s+/g, ' ')
    await beat()
    expect(await now()).toContain('5m ago')
    await clock.advance(2 * MIN)
    expect(await now()).toContain('7m ago')
    world.text = file({ label: 'done', state: 'done', gate: undefined, pending: 0, at: iso(NOW - 57 * MIN) })
    await beat()
    expect(await now()).not.toContain('no answer yet')
    expect(await now()).toContain('061-login')
    await clock.advance(2 * MIN)
    expect(await now()).not.toContain('061-login')
    world.text = file()
    await beat()
    expect(await now()).toContain('061-login')
    world.text = undefined
    await beat()
    expect(await now()).not.toContain('061-login')
    await ui.unmount()
  })
}

test('card: one read at a time, so a late one never takes the place of a newer one', ENGINE, async ($, on) => {
  const { world, beat } = await desk($, on, { text: file({ feature: 'old-run' }), isOpen: false })
  const mission = () => $.command.run({ command: 'mission', args: '', origin: { kind: 'composer' } } as unknown as Args<'command.run'>)
  let free = () => {}
  world.hold = new Promise<void>(done => (free = done))
  const began = new Promise<void>(done => (world.began = done))
  const late = mission()
  await began
  world.hold = undefined
  world.text = file({ feature: 'new-run' })
  // The pane opens at once: it waits for no read but its own.
  await mission()
  expect(world.reads).toBe(1)
  free()
  await late
  world.isOpen = true
  await words($, 'terminal')
  await beat()
  expect(await words($, 'terminal')).toContain('new-run')
})

test('card: nothing is read while the pane is not shown', ENGINE, async ($, on) => {
  const { beat, world } = await desk($, on, { text: file(), isShown: false })
  await beat()
  expect(world.asked).toEqual([])
  world.isShown = true
  await beat()
  expect(world.reads).toBe(1)
})

test('card: with no pane open an idle session looks for nothing, and a closed one is forgotten', ENGINE, async ($, on) => {
  const { beat, world } = await desk($, on, { text: file(), isOpen: false })
  await beat()
  expect([world.looks, world.asked.length]).toEqual([0, 0])
  world.isOpen = true
  await words($, 'terminal')
  await beat()
  expect(world.reads).toBe(1)
  world.isOpen = false
  await beat()
  const looks = world.looks
  await beat()
  expect(world.looks).toBe(looks)
  expect(world.reads).toBe(1)
})

test('card: a link, a folder in its place or a big file is not read', ENGINE, async ($, on) => {
  const { beat, world } = await desk($, on, { text: file() })
  const odd: [string, Stat][] = [
    [DIR, { kind: 'dir', isLink: true }],
    [`${DIR}/cards`, { kind: 'dir', isLink: true }],
    [CARD, { kind: 'file', isLink: true }],
    [CARD, { kind: 'dir' }],
    [CARD, { kind: 'other' }],
    [CARD, { kind: 'file', size: CARD_BYTES + 1 }],
  ]
  for (const [path, stat] of odd) {
    world.stats = { [path]: stat }
    await beat()
    expect(world.reads).toBe(0)
    expect(await words($, 'terminal')).not.toContain('061-login')
  }
  world.stats = {}
  await beat()
  expect(await words($, 'terminal')).toContain('061-login')
})

test('card: it goes when its file goes, when it cannot be read, and in another folder', ENGINE, async ($, on) => {
  const { beat, world } = await desk($, on, { text: file() })
  const shows = async () => {
    await beat()
    return (await words($, 'terminal')).includes('061-login')
  }
  expect(await shows()).toBe(true)
  world.fails = 'failed: EACCES'
  expect(await shows()).toBe(false)
  world.fails = ''
  expect(await shows()).toBe(true)
  world.root = '/work/other'
  world.stats = { '/work/other/.delivery-kit': { kind: 'other' } }
  expect(await shows()).toBe(false)
  world.root = '/work/app'
  world.stats = {}
  expect(await shows()).toBe(true)
  world.text = undefined
  expect(await shows()).toBe(false)
})

test('card: after /clear the same card is of another session', ENGINE, async ($, on) => {
  const { beat, world } = await desk($, on, { text: file() })
  await beat()
  expect(await words($, 'desktop')).not.toContain('Another session')
  world.id = 's-9'
  await beat()
  expect(await words($, 'desktop')).toContain('Another session')
})

test('card: /mission reads it at once', ENGINE, async ($, on) => {
  const { world } = await desk($, on, { text: file(), isOpen: false })
  await $.command.run({ command: 'mission', args: '', origin: { kind: 'composer' } } as unknown as Args<'command.run'>)
  expect(world.reads).toBe(1)
  expect(await words($, 'terminal')).toContain('061-login')
})
