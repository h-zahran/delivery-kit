// What moves by itself: each robot and the band's spinner (robot-clip.ts). And
// what a person who asked for less motion sees: each of them standing still.

import { expect, mock, test } from 'claude-code/testing'
import type { Args } from 'claude-code'
import { clipOf, frameAt, spinClip } from './anim'
import type { Clip } from './anim'
import { ROBOTS } from './robots'
import type { State } from './robots'

// The kit prints what a test logs; Claude Code's types leave `console` out.
declare const console: { log: (line: string) => void }

const ENGINE = { timeoutMs: 15_000 }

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

// Each moving part, on each surface that draws one. The desktop's robots, in the
// pane and on the band, are pictures that stand still (desktop-robot.test.ts).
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

// A part that moves there again belongs in PARTS, and in CI's count of them.
test('motion: nothing on the desktop moves by itself', ENGINE, async ($, on) => {
  mock.clock(on)
  on('agent.spawn', () => ({ model: 'claude-opus-5-5', agentId: 'ag-1' }))
  await $.agent.spawn(spawnArgs('scan docs'))
  const clients = (n: Node | string): number => (typeof n === 'string' ? 0 : (n.type === 'Client' ? 1 : 0) + (n.children ?? []).reduce((sum, c) => sum + clients(c), 0))
  for (const site of [PANE, BAND]) {
    const ui = (await $.ui.mount({ ...site, surface: 'desktop' } as never)) as unknown as Moving
    expect(clients((await ui.drawn()) as Node)).toBe(0)
    await ui.unmount()
  }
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
