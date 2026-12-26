// What moves by itself: in the terminal each robot and the band's spinner
// (robot-clip.ts), and the dot that blinks with the pane's clock; in the desktop
// app one picture. And what a person who asked for less motion sees: all of it
// standing still.

import { expect, mock, test } from 'claude-code/testing'
import type { TestBody } from 'claude-code/testing'
import type { Args, On } from 'claude-code'
import { clipOf, frameAt, spinClip } from './anim'
import type { Clip } from './anim'
import { mayMove, mustRest, toldOf } from './motion'
import { ROBOTS } from './robots'
import type { State } from './robots'

// The kit prints what a test logs; Claude Code's types leave `console` out.
declare const console: { log: (line: string) => void }

const ENGINE = { timeoutMs: 15_000 }

type Engine = Parameters<TestBody>[0]

const PANE = {
  plugin: 'mission-control',
  component: 'Pane',
  requestId: 'mission-control',
  props: {
    title: 'Mission Control',
    isFocused: false,
    bodyColumns: 46,
    placement: 'dock',
    scroll: { offset: 0, bodyRows: 60 },
    view: {},
  },
} as const

const BAND = {
  plugin: 'mission-control',
  component: 'AbovePrompt',
  props: { hasSurvey: false, isWorking: true, maxRows: 4, bodyColumns: 100, scroll: { offset: 0, bodyRows: 4 }, view: {} },
} as const

const spawnArgs = (description: string) =>
  ({ tool_use_id: `tu-${description}`, prompt: description, description, subagentType: 'Explore' }) as unknown as Args<'agent.spawn'>

type Node = { type: string; props?: Record<string, unknown>; children?: (Node | string)[] }

// The rows a Client shows, and the clip it was handed.
const rowsOf = (n: Node | string): string[] =>
  typeof n === 'string' ? [n] : n.type === 'Text' ? [(n.children ?? []).map(c => rowsOf(c).join('')).join('')] : (n.children ?? []).flatMap(rowsOf)
const clipIn = (n: Node | string, key: string): Clip | undefined => {
  if (typeof n === 'string') return undefined
  if (n.type === 'Client' && n.props?.key === key) return n.props.props as Clip
  for (const c of n.children ?? []) {
    const found = clipIn(c, key)
    if (found) return found
  }
  return undefined
}

// `advance` is the drawing's own clock, the one a Client's timer runs on. The
// test's `mock.clock` moves nothing here, so a test on it would pass for nothing.
type Moving = {
  drawn: (scope?: { in: string }) => Promise<unknown>
  advance: (ms: number) => Promise<void>
  unmount: () => Promise<void>
  // Claude Code 2.1.311 has no such call, and tells a Client nothing about motion.
  setMotionReduced?: (isReduced: boolean) => Promise<void>
  setWindowFocused?: (isFocused: boolean) => Promise<void>
  post: (data: unknown, scope?: { in: string }) => Promise<void>
  redraw: (props?: unknown) => Promise<void>
}
const shown = async (ui: Moving, key: string) => rowsOf((await ui.drawn({ in: key })) as Node).join('\n')
const clipFor = async (ui: Moving, key: string): Promise<Clip> => {
  const clip = clipIn((await ui.drawn()) as Node, key)
  if (!clip) throw new Error(`the drawing holds no Client "${key}"`)
  return clip
}
const play = async (ui: Moving, key: string, ms: number, ticks: number) => {
  const seen: string[] = []
  for (let k = 0; k < ticks; k++) {
    seen.push(await shown(ui, key))
    await ui.advance(ms)
  }
  return seen
}

// Each part that a Client moves, on each surface that draws one. The desktop's
// one moving robot is a picture (desktop-robot.test.ts); its tests are below.
const PARTS = [
  { what: 'a robot in the pane', site: PANE, key: 'r-ag-1-c', surfaces: ['terminal'] },
  { what: "the band's spinner", site: BAND, key: 'mc-spin', surfaces: ['terminal'] },
] as const

for (const { what, site, key, surfaces } of PARTS) {
  test(`motion: ${what} plays its frames in order, from its own start`, ENGINE, async ($, on) => {
    mock.clock(on)
    on('agent.spawn', () => ({ model: 'claude-opus-5-5', agentId: 'ag-1' }))
    await $.agent.spawn(spawnArgs('scan docs'))
    for (const surface of surfaces) {
      const ui = (await $.ui.mount({ ...site, surface } as never)) as unknown as Moving
      const clip = await clipFor(ui, key)
      const ticks = clip.seq.length + 2
      const seen = await play(ui, key, clip.ms, ticks)
      expect(seen).toEqual(Array.from({ length: ticks }, (_, k) => frameAt(clip, k).lines.join('\n')))
      expect(new Set(seen).size).toBeGreaterThan(1)
      await ui.unmount()
    }
  })

  test(`motion: ${what} stands still for a person who asked for less motion`, ENGINE, async ($, on) => {
    mock.clock(on)
    on('agent.spawn', () => ({ model: 'claude-opus-5-5', agentId: 'ag-1' }))
    await $.agent.spawn(spawnArgs('scan docs'))
    for (const surface of surfaces) {
      const ui = (await $.ui.mount({ ...site, surface } as never)) as unknown as Moving
      const clip = await clipFor(ui, key)
      await ui.advance(clip.ms * 3)
      if (!ui.setMotionReduced) {
        // An engine that does not say what the person asked for: the part moves, as it always did.
        expect(new Set(await play(ui, key, clip.ms, clip.seq.length)).size).toBeGreaterThan(1)
        await ui.unmount()
        continue
      }
      await ui.setMotionReduced(true)
      // A period and a half: after whole periods a clock that never stopped is back at its frame, and looks still.
      const still = await play(ui, key, clip.ms, Math.floor(clip.seq.length * 1.5))
      expect(new Set(still).size).toBe(1)
      expect(still[0]).toBe(clip.frames[clip.still]?.join('\n'))
      // Asked no more: it goes on from the frame it stopped at.
      await ui.setMotionReduced(false)
      expect(await shown(ui, key)).toBe(frameAt(clip, 3).lines.join('\n'))
      expect(new Set(await play(ui, key, clip.ms, clip.seq.length)).size).toBeGreaterThan(1)
      await ui.unmount()
      // CI looks for this line where the engine has the call: without it a run
      // whose kit lost the call would be green and have tested nothing.
      console.log(`motion: less motion tested, ${key} on ${surface}`)
    }
  })
}

// --- the desktop: one picture, and only where it is clear that nobody asked for less

const SENSE = 'mc-motion'
const nodesOf = (n: Node | string): Node[] => (typeof n === 'string' ? [] : [n, ...(n.children ?? []).flatMap(nodesOf)])
const mount = async ($: Engine, site: object, surface: string) => (await $.ui.mount({ ...site, surface } as never)) as unknown as Moving
/** Whose picture moves, and how many Clients the drawing holds. */
const look = async (ui: Moving) => {
  const nodes = nodesOf((await ui.drawn()) as Node)
  return {
    moves: nodes.filter(n => n.type === 'Svg' && String(n.props?.source).includes('<set ')).map(n => String(n.props?.alt)),
    clients: nodes.filter(n => n.type === 'Client').map(n => String(n.props?.key)),
  }
}
const turnIn = (n: Node | string): string => String((nodesOf(n).find(x => x.type === 'Client' && x.props?.key === SENSE)?.props?.props as { turn?: string } | undefined)?.turn)

const start = ($: Engine) => $.session.start({ cwd: '/w', surface: 'terminal', isInteractive: true } as unknown as Args<'session.start'>)
/** One helper at work, and main at rest. */
async function helperAtWork($: Engine, on: On) {
  const clock = mock.clock(on)
  on('agent.spawn', () => ({ model: 'claude-opus-5-5', agentId: 'ag-1' }))
  on('turn.start', ($, e) => ({ turnId: e.turnId }))
  on('session.start', () => ({ cwd: '/w' }))
  return { clock, begin: () => $.agent.spawn(spawnArgs('scan docs')) }
}

test('motion: on the desktop one robot moves, and stands still once less motion is asked for or the window is left', ENGINE, async ($, on) => {
  const { begin } = await helperAtWork($, on)
  await begin()
  const ui = await mount($, PANE, 'desktop')
  if (!ui.setMotionReduced || !ui.setWindowFocused) {
    // An engine that does not say what the person asked for: nothing moves there.
    expect((await look(ui)).moves).toEqual([])
    await ui.unmount()
    return
  }
  const alone = (await look(ui)).moves
  expect(alone.length).toBe(1)
  expect(alone[0]).toContain('scan docs')
  await ui.setMotionReduced(true)
  expect((await look(ui)).moves).toEqual([])
  await ui.setMotionReduced(false)
  expect((await look(ui)).moves).toEqual(alone)
  await ui.setWindowFocused(false)
  expect((await look(ui)).moves).toEqual([])
  await ui.setWindowFocused(true)
  expect((await look(ui)).moves).toEqual(alone)
  // Main at work: it moves, and the helper rests.
  await $.turn.start({ text: 'go', turnId: 't-main' })
  expect((await look(ui)).moves).toEqual(['Main: Thinking'])
  await ui.unmount()
  console.log('motion: less motion tested, one robot on desktop')
})

test('motion: on the desktop the pane asks through one Client, and the band and the small form hold nothing that moves', ENGINE, async ($, on) => {
  const { begin } = await helperAtWork($, on)
  await begin()
  const pane = await mount($, PANE, 'desktop')
  expect((await look(pane)).clients).toEqual([SENSE])
  await pane.redraw({ ...PANE.props, placement: 'widget' })
  expect(await look(pane)).toEqual({ moves: [], clients: [] })
  await pane.unmount()
  const band = await mount($, BAND, 'desktop')
  expect(await look(band)).toEqual({ moves: [], clients: [] })
  await band.unmount()
})

const YES = { isReduced: false, isFocused: true }
test('motion: a yes from an earlier life of the pane, or one that is no answer, moves nothing', ENGINE, async ($, on) => {
  const { begin } = await helperAtWork($, on)
  await begin()
  const ui = await mount($, PANE, 'desktop')
  const turn = turnIn((await ui.drawn()) as Node)
  await ui.post({ turn, isReduced: true, isFocused: true }, { in: SENSE })
  expect((await look(ui)).moves).toEqual([])
  for (const data of [{ turn: 'another', ...YES }, YES, 'yes', null, [], { turn, isReduced: 'false', isFocused: 1 }, { turn, isReduced: null, isFocused: null }]) {
    await ui.post(data, { in: SENSE })
    expect((await look(ui)).moves).toEqual([])
  }
  // The clear yes, for this life: now it moves, on every version.
  await ui.post({ turn, ...YES }, { in: SENSE })
  expect((await look(ui)).moves.length).toBe(1)
  // A late word of an earlier life takes that yes from no one.
  await ui.post({ turn: 'another', isReduced: true, isFocused: false }, { in: SENSE })
  expect((await look(ui)).moves.length).toBe(1)
  // Then an answer that is none: what it said before counts no more.
  await ui.post({ turn, isReduced: null, isFocused: null }, { in: SENSE })
  expect((await look(ui)).moves).toEqual([])
  await ui.post({ turn, ...YES }, { in: SENSE })
  // Minimized and back: it asks anew.
  await ui.redraw({ ...PANE.props, placement: 'widget' })
  await ui.redraw({ ...PANE.props })
  const next = turnIn((await ui.drawn()) as Node)
  expect(next).not.toBe(turn)
  if (!ui.setMotionReduced) expect((await look(ui)).moves).toEqual([])
  await ui.unmount()
})

test('motion: closed and opened again, the pane asks anew', ENGINE, async ($, on) => {
  let panes: object[] = []
  on('ui.panes', () => ({ value: panes as never }))
  on('ui.open', () => {
    panes = [{ id: 'mission-control', isShown: true, isPlaced: true }]
    return { value: { isPlaced: true } as never }
  })
  on('ui.close', () => {
    panes = []
    return { value: undefined as never }
  })
  const { clock, begin } = await helperAtWork($, on)
  await start($)
  await begin()
  const turns: string[] = []
  const open = async () => {
    const ui = await mount($, PANE, 'desktop')
    turns.push(turnIn((await ui.drawn()) as Node))
    await ui.unmount()
  }
  for (let i = 0; i < 2; i++) {
    await $.command.run({ command: 'mission', args: '' } as never)
    await open()
    await $.command.run({ command: 'mission', args: '' } as never)
  }
  // Closed by its own ✕ and shown again by the app: the clock saw that it was gone.
  await $.command.run({ command: 'mission', args: '' } as never)
  await open()
  panes = []
  await clock.advance(1000)
  await open()
  expect(new Set(turns).size).toBe(4)
})

test('motion: closed and shown again before the clock looks, the pane asks anew all the same', ENGINE, async ($, on) => {
  on('ui.panes', () => ({ value: [{ id: 'mission-control', isShown: true, isPlaced: true }] as never }))
  on('ui.close', () => ({ value: undefined as never }))
  const { begin } = await helperAtWork($, on)
  await begin()
  const turns: string[] = []
  for (let i = 0; i < 2; i++) {
    const ui = await mount($, PANE, 'desktop')
    turns.push(turnIn((await ui.drawn()) as Node))
    await ui.unmount()
    // Shown, so this closes it; nothing here opens it again but the app.
    await $.command.run({ command: 'mission', args: '' } as never)
  }
  expect(new Set(turns).size).toBe(2)
})

test('motion: a stop that could not be stored takes the yes before it along', ENGINE, async ($, on) => {
  let isFailing = false
  on('state.set', (_, e, next) => {
    if (isFailing && e.key === 'motion') return { deny: 'no room' }
    return next(e)
  })
  const { begin } = await helperAtWork($, on)
  await begin()
  const ui = await mount($, PANE, 'desktop')
  const turn = turnIn((await ui.drawn()) as Node)
  await ui.post({ turn, ...YES }, { in: SENSE })
  expect((await look(ui)).moves.length).toBe(1)
  isFailing = true
  await ui.post({ turn, isReduced: true, isFocused: true }, { in: SENSE })
  // The next drawing, a second later at the most, asks under a new name.
  await ui.redraw({ ...PANE.props })
  expect(turnIn((await ui.drawn()) as Node)).not.toBe(turn)
  expect((await look(ui)).moves).toEqual([])
  await ui.unmount()
})

test('motion: "Reduce motion" on and off again leaves no yes from before', ENGINE, async ($, on) => {
  let isLess = false
  on('ui.panes', () => ({ value: [{ id: 'mission-control', isShown: true, isPlaced: true }] as never }))
  on('settings.read', () => ({ value: { prefersReducedMotion: isLess } }) as never)
  const { clock, begin } = await helperAtWork($, on)
  await start($)
  await begin()
  const ui = await mount($, PANE, 'desktop')
  const turn = turnIn((await ui.drawn()) as Node)
  isLess = true
  await clock.advance(5000)
  expect(await look(ui)).toEqual({ moves: [], clients: [] })
  isLess = false
  await clock.advance(5000)
  expect(turnIn((await ui.drawn()) as Node)).not.toBe(turn)
  await ui.unmount()
})

// --- all of it off: by the mod's own option, or by Claude Code's "Reduce motion", which 2.1.311 tells too

const DOT = /[●○](?= +\d+:\d\d)/
/** The dots beside the running times, over a few beats of the pane's clock. */
async function dotsOver($: Engine, clock: { advance: (ms: number) => Promise<void> }, surface: string): Promise<Set<string>> {
  const seen = new Set<string>()
  for (let i = 0; i < 4; i++) {
    const ui = await mount($, PANE, surface)
    const dot = DOT.exec(rowsOf((await ui.drawn()) as Node).join('\n'))?.[0]
    if (!dot) throw new Error('no dot beside a running time')
    seen.add(dot)
    await ui.unmount()
    await clock.advance(1000)
  }
  return seen
}

/** The helper's robot as a surface without a Client draws it, over a few beats. */
async function facesOver($: Engine, clock: { advance: (ms: number) => Promise<void> }, surface: string): Promise<Set<string>> {
  const seen = new Set<string>()
  for (let i = 0; i < 6; i++) {
    const ui = await mount($, PANE, surface)
    seen.add(rowsOf(nodesOf((await ui.drawn()) as Node).find(n => n.props?.key === 'r-ag-1') as Node).join('\n'))
    await ui.unmount()
    await clock.advance(1000)
  }
  return seen
}

const OFF = {
  'the Motion option off': { options: { motion: false }, setting: undefined },
  'Reduce motion on in Claude Code': { options: undefined, setting: true },
} as const
for (const [name, { options, setting }] of Object.entries(OFF)) {
  test(`motion: with ${name}, nothing moves on any surface`, { ...ENGINE, ...(options ? { options } : {}) }, async ($, on) => {
    on('ui.panes', () => ({ value: [{ id: 'mission-control', isShown: true, isPlaced: true }] as never }))
    if (setting !== undefined) on('settings.read', () => ({ value: { prefersReducedMotion: setting } }) as never)
    const { clock, begin } = await helperAtWork($, on)
    await start($)
    await begin()
    await $.turn.start({ text: 'go', turnId: 't-main' })
    const pane = await mount($, PANE, 'desktop')
    // Not even the Client that asks.
    expect(await look(pane)).toEqual({ moves: [], clients: [] })
    await pane.unmount()
    let clear: string | undefined
    for (const { site, key } of PARTS) {
      const ui = await mount($, site, 'terminal')
      const clip = await clipFor(ui, key)
      clear ??= clip.frames[clip.still]?.join('\n')
      const still = await play(ui, key, clip.ms, Math.floor(clip.seq.length * 1.5))
      expect(new Set(still).size).toBe(1)
      expect(still[0]).toBe(clip.frames[clip.still]?.join('\n'))
      await ui.unmount()
    }
    expect([...(await dotsOver($, clock, 'terminal'))]).toEqual(['●'])
    // A surface without a Client: the frame that goes with the clock holds the clear pose.
    for (const surface of ['vscode', 'mobile']) expect([...(await facesOver($, clock, surface))]).toEqual([clear])
  })
}

// The engine hands every surface a Client, and draws an empty box for it where there is none.
test('motion: where the engine draws no Client, the robot is there all the same and goes with the clock', ENGINE, async ($, on) => {
  on('ui.panes', () => ({ value: [{ id: 'mission-control', isShown: true, isPlaced: true }] as never }))
  const { clock, begin } = await helperAtWork($, on)
  await start($)
  await begin()
  for (const surface of ['vscode', 'mobile']) {
    const faces = [...(await facesOver($, clock, surface))]
    expect(faces.length).toBeGreaterThan(1)
    for (const face of faces) expect(face).toContain('╰┬─┬╯')
    // No empty box is left where a Client would be.
    for (const site of [PANE, BAND]) {
      const ui = await mount($, site, surface)
      const root = (await ui.drawn()) as Node
      expect(nodesOf(root).filter(n => n.type === 'Box' && n.props?.flexDirection === 'column' && !(n.children ?? []).length)).toEqual([])
      expect(rowsOf(root).join('')).toContain('◆')
      await ui.unmount()
    }
  }
})

test('motion: with nothing asked, or the wish for less motion said to be off, the terminal moves as it did', ENGINE, async ($, on) => {
  on('ui.panes', () => ({ value: [{ id: 'mission-control', isShown: true, isPlaced: true }] as never }))
  on('settings.read', () => ({ value: { prefersReducedMotion: false } }) as never)
  const { clock, begin } = await helperAtWork($, on)
  await start($)
  await begin()
  expect((await dotsOver($, clock, 'terminal')).size).toBe(2)
})

test('motion: the dot stands too once the terminal says that less motion is asked for', ENGINE, async ($, on) => {
  on('ui.panes', () => ({ value: [{ id: 'mission-control', isShown: true, isPlaced: true }] as never }))
  const { clock, begin } = await helperAtWork($, on)
  await start($)
  await begin()
  const ui = await mount($, PANE, 'terminal')
  const dot = async () => DOT.exec(rowsOf((await ui.drawn()) as Node).join('\n'))?.[0]
  if (ui.setMotionReduced) {
    await ui.setMotionReduced(true)
    const seen = new Set<unknown>()
    for (let i = 0; i < 4; i++) {
      seen.add(await dot())
      await clock.advance(1000)
    }
    expect([...seen]).toEqual(['●'])
    await ui.setMotionReduced(false)
  }
  const seen = new Set<unknown>()
  for (let i = 0; i < 4; i++) {
    seen.add(await dot())
    await clock.advance(1000)
  }
  expect(seen.size).toBe(2)
  await ui.unmount()
})

test('motion: a change of "Reduce motion" shows in a pane that is open, at work and at rest', ENGINE, async ($, on) => {
  let isLess = false
  on('ui.panes', () => ({ value: [{ id: 'mission-control', isShown: true, isPlaced: true }] as never }))
  on('settings.read', () => ({ value: { prefersReducedMotion: isLess } }) as never)
  const { clock, begin } = await helperAtWork($, on)
  on('turn.complete', () => ({ text: '' }))
  await start($)
  const ui = await mount($, PANE, 'terminal')
  const framesOf = async (key: string) => new Set(await play(ui, key, (await clipFor(ui, key)).ms, 12)).size
  // At rest usage is read every half minute, and this with it.
  expect(await framesOf('r-main-c')).toBeGreaterThan(1)
  isLess = true
  await clock.advance(30_000)
  expect(await framesOf('r-main-c')).toBe(1)
  await begin()
  for (const [less, frames] of [[false, 2], [true, 1]] as const) {
    isLess = less
    await clock.advance(5000)
    for (const key of ['r-main-c', 'r-ag-1-c']) expect(Math.min(2, await framesOf(key))).toBe(frames)
  }
  await ui.unmount()
})

test('motion: a Client says what it knows once, and again only when that changes', ENGINE, async ($, on) => {
  const said: Record<string, unknown>[] = []
  // Seen where the mod keeps it: each word that is new to it is one write.
  let surfaceNow = ''
  on('state.set', (_, e, next) => {
    if (e.key === 'motion') said.push((e.value as { told: Record<string, Record<string, unknown>> }).told[surfaceNow] ?? {})
    return next(e)
  })
  const { begin } = await helperAtWork($, on)
  await begin()
  for (const [surface, key] of [['desktop', SENSE], ['terminal', 'r-main-c']] as const) {
    said.length = 0
    surfaceNow = surface
    const ui = await mount($, PANE, surface)
    await play(ui, key, 200, 8)
    await ui.redraw({ ...PANE.props })
    const knows = ui.setMotionReduced !== undefined
    expect(said.map(({ isReduced, isFocused }) => ({ isReduced, isFocused }))).toEqual([knows ? { isReduced: false, isFocused: true } : { isReduced: undefined, isFocused: undefined }])
    if (ui.setMotionReduced) {
      await ui.setMotionReduced(true)
      await play(ui, key, 200, 8)
      expect(said.map(d => d.isReduced)).toEqual([false, true])
    }
    await ui.unmount()
  }
})

test('motion: only a clear yes moves a picture, and only a clear no stops the terminal', async () => {
  const told = (isReduced?: boolean, isFocused?: boolean) => ({ turn: 't', isReduced, isFocused })
  expect(mayMove(false, told(false, true), 't')).toBe(true)
  for (const x of [undefined, told(), told(false), told(undefined, true), told(true, true), told(false, false)]) expect(mayMove(false, x, 't')).toBe(false)
  expect(mayMove(false, told(false, true), 'u')).toBe(false)
  expect(mayMove(true, told(false, true), 't')).toBe(false)
  expect(mustRest(false, told(true), 't')).toBe(true)
  expect(mustRest(true, undefined, 't')).toBe(true)
  for (const x of [undefined, told(), told(false, false)]) expect(mustRest(false, x, 't')).toBe(false)
  expect(mustRest(false, told(true), 'u')).toBe(false)
})

test('motion: what a Client posts is read with care', async () => {
  expect(toldOf({ turn: 't', isReduced: false, isFocused: true, more: 1 })).toEqual({ turn: 't', isReduced: false, isFocused: true })
  expect(toldOf({ turn: 't', isReduced: null, isFocused: 'yes' })).toEqual({ turn: 't' })
  for (const bad of [undefined, null, 'x', 3, [], {}, { turn: 7 }, { turn: '' }]) expect(toldOf(bad)).toBeUndefined()
})

test('motion: a robot that stands still changes its pose when its state changes', ENGINE, async ($, on) => {
  mock.clock(on)
  on('agent.spawn', () => ({ model: 'claude-opus-5-5', agentId: 'ag-1' }))
  on('turn.start', ($, e) => ({ turnId: e.turnId }))
  on('turn.complete', () => ({ text: '' }))
  const ui = (await $.ui.mount({ ...PANE, surface: 'terminal' } as never)) as unknown as Moving
  await ui.setMotionReduced?.(true)
  const idle = await shown(ui, 'r-main-c')
  await $.turn.start({ text: 'go', turnId: 't-main' })
  const busy = await shown(ui, 'r-main-c')
  expect(idle).toContain('˘_˘')
  expect(busy).not.toContain('˘_˘')
  await ui.unmount()
})

test('motion: the still pose is the state at its clearest, with open eyes at work', async () => {
  const wrong: string[] = []
  for (const [type, robot] of Object.entries(ROBOTS)) {
    for (const state of Object.keys(robot.anim) as State[]) {
      const clip = clipOf(type, state, 4, tint => tint)
      const want = state === 'work' ? robot.anim.work.frames[robot.restFrame] : robot.anim[state].frames[0]
      if (clip.frames[clip.still]?.join('\n') !== want?.join('\n')) wrong.push(`${type} ${state}`)
    }
  }
  expect(wrong).toEqual([])
  expect(spinClip(['a', 'b'], '#fff').still).toBe(0)
})
