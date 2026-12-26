// The main conversation's context: what it is measured against, when it compacts
// by itself, and what fills it.
//
// Measured on 2.1.311 and 2.1.358: the engine's own `percent` is of the model's
// whole window. With a window of 1000k that compacts at 367k it says 37 at the
// most, so a drawing that goes by it stays green until the moment it compacts.
import { expect, mock, test } from 'claude-code/testing'
import type { TestBody } from 'claude-code/testing'
import type { Args, On } from 'claude-code'

import type { ContextRoom, Usage } from '../types'
import { contextOf, mainOf, roomText } from './selectors'

const ENGINE = { timeoutMs: 15_000 }
const START = 1_760_000_000_000
const SEC = 1000

type Engine = Parameters<TestBody>[0]
type Node = { type: string; props?: Record<string, unknown>; children?: (Node | string)[] }
type Drawing = { drawn: () => Promise<unknown>; press: (t: { key: string }) => Promise<unknown>; unmount: () => Promise<unknown> }

const textOf = (n: Node | string): string => (typeof n === 'string' ? n : (n.children ?? []).map(textOf).join(''))
const nodesOf = (n: Node | string): Node[] => (typeof n === 'string' ? [] : [n, ...(n.children ?? []).flatMap(nodesOf)])
const all = async (ui: Drawing) => nodesOf((await ui.drawn()) as Node)
/** The text under `key`; undefined when nothing is drawn there. */
const at = async (ui: Drawing, key: string): Promise<string | undefined> => {
  const n = (await all(ui)).find(x => x.props?.key === key)
  return n && textOf(n)
}

// --- the facts

const room = (over: Partial<ContextRoom> = {}): ContextRoom => ({ window: 400_000, compactsAt: 367_000, isAuto: true, parts: [], ...over })
const used = (ctxTokens: number | undefined, r?: ContextRoom, ctxPercent = ctxTokens === undefined ? undefined : Math.round(ctxTokens / 10_000)): Usage => ({ startedAt: START, ctxPercent, ctxTokens, room: r })

test('context: it is measured against the window the engine compacts within, not the whole one', async () => {
  const c = contextOf(used(63_000, room()))
  expect([c.percent, c.window, c.compactsAt, c.left]).toEqual([16, 400_000, 367_000, 304_000])
  // Where the engine says nothing, or an older version stored the figures: its own percent.
  const old = contextOf(used(63_000))
  expect([old.percent, old.fill, old.mark, old.left, old.parts]).toEqual([6, 6, undefined, undefined, []])
})

test('context: how full it is goes by what fits before it compacts', async () => {
  // 99k of 117k: near its end, though two thirds of the window.
  const c = contextOf(used(99_450, room({ window: 150_000, compactsAt: 117_000 })))
  expect([c.percent, c.fill, c.mark]).toEqual([66, 85, 78])
  // It does not compact by itself: the window is all there is.
  const off = contextOf(used(99_000, room({ window: 150_000, compactsAt: undefined, isAuto: false })))
  expect([off.percent, off.fill, off.mark]).toEqual([66, 66, undefined])
})

test('context: a fill nobody knows is no zero, and what it is measured against stays known', async () => {
  const c = contextOf(used(undefined, room()))
  expect([c.percent, c.fill, c.left, c.compactsAt, c.mark]).toEqual([undefined, undefined, undefined, 367_000, 92])
})

test('context: past the count it says so, and nothing is below zero', async () => {
  const c = contextOf(used(380_000, room()))
  expect([c.percent, c.left]).toEqual([95, 0])
  expect(roomText(c)).toBe('compaction is due')
})

test('context: over its window it says so, and has nothing left', async () => {
  const c = contextOf(used(160_000, room({ window: 150_000, compactsAt: 117_000 })))
  expect([c.percent, c.left, roomText(c)]).toEqual([107, 0, 'compaction is due'])
})

test('context: the words say when it compacts, that it does not, or nothing', async () => {
  expect(roomText(contextOf(used(63_000, room())))).toBe('compacts in 304k tokens')
  expect(roomText(contextOf(used(undefined, room())))).toBe('compacts at 367k tokens')
  expect(roomText(contextOf(used(63_000, room({ compactsAt: undefined, isAuto: false }))))).toBe('auto-compact is off')
  // On, but the engine gave no count that can be true: off is not what it said.
  expect(roomText(contextOf(used(63_000, room({ compactsAt: undefined }))))).toBe('')
  expect(roomText(contextOf(used(63_000)))).toBe('')
})

// --- the mod, asked of an engine played here

type Now = {
  startedAt?: number
  /** The model's whole window. */
  whole?: number
  tokens?: number
  raw?: number
  threshold?: number
  isAuto?: boolean
  categories?: { name: string; kind: string; tokens: number }[]
  /** The engine refuses the breakdown. */
  refuses?: boolean
  /** The engine gives no figures at all. */
  fails?: boolean
}
const CATEGORIES = [
  { name: 'System prompt', kind: 'used', tokens: 2757 },
  { name: 'Messages', kind: 'used', tokens: 46_689 },
  { name: 'Skills', kind: 'used', tokens: 0 },
  { name: 'MCP tools (deferred)', kind: 'deferred', tokens: 361_590 },
  { name: 'Autocompact buffer', kind: 'buffer', tokens: 33_000 },
  { name: 'Free space', kind: 'free', tokens: 304_000 },
]

/** Plays `session.usage`; answers how often the costly part was asked for. */
function usageIs(on: On, now: () => Now, wait?: (isFull: boolean) => Promise<void> | undefined): { breakdowns: number } {
  const asked = { breakdowns: 0 }
  on('session.usage', async ($, e) => {
    const n = now()
    const isFull = (e as { breakdown?: string }).breakdown !== undefined
    if (isFull) asked.breakdowns++
    await wait?.(isFull)
    // `full` names files of the person's; nobody needs them here.
    if (n.fails || (isFull && (n.refuses || (e as { breakdown?: string }).breakdown !== 'summary'))) throw new Error('not here')
    const { startedAt = START, whole = 1_000_000, tokens, raw = 400_000, threshold = 367_000, isAuto = true, categories = CATEGORIES } = n
    return {
      value: {
        startedAt,
        context: {
          window: whole,
          ...(tokens === undefined ? {} : { tokens, percent: Math.round((tokens / whole) * 100) }),
          ...(isFull ? { breakdown: { rawMaxTokens: raw, isAutoCompactEnabled: isAuto, ...(isAuto ? { autoCompactThreshold: threshold } : {}), categories } } : {}),
        },
        rateLimits: [],
      },
    } as never
  })
  return asked
}

const pane = (surface: string, bodyColumns = 46) =>
  ({ plugin: 'mission-control', component: 'Pane', requestId: 'mission-control', surface, props: { title: 'Mission Control', isFocused: false, bodyColumns, placement: 'dock', scroll: { offset: 0, bodyRows: 120 }, view: {} } }) as never
const band = (surface: string, bodyColumns = 120) =>
  ({ plugin: 'mission-control', component: 'AbovePrompt', surface, props: { hasSurvey: false, isCollapsed: false, isWorking: true, maxRows: 4, bodyColumns, scroll: { offset: 0, bodyRows: 4 }, view: {} } }) as never

async function begin($: Engine, on: On) {
  const clock = mock.clock(on)
  await clock.set(START)
  on('session.start', () => ({ cwd: '/w' }))
  let helpers = 0
  on('agent.spawn', () => ({ model: 'claude-opus-5-5', agentId: `ag-${++helpers}` }))
  on('turn.start', ($, e) => ({ turnId: e.turnId }))
  await $.session.start({ cwd: '/w', surface: 'terminal', isInteractive: true } as unknown as Args<'session.start'>)
  // The start does not wait for the first figures.
  await clock.settle()
  return clock
}
const helper = ($: Engine) => $.agent.spawn({ tool_use_id: 'tu', prompt: 'look', description: 'look', subagentType: 'Explore' } as unknown as Args<'agent.spawn'>)

test('context in the terminal: the figure, the mark on its bar, and when it compacts', ENGINE, async ($, on) => {
  usageIs(on, () => ({ tokens: 63_000 }))
  await begin($, on)
  const ui = (await $.ui.mount(pane('terminal'))) as unknown as Drawing
  const row = (await at(ui, 'hdr-ctx')) ?? ''
  expect(row).toContain('16%')
  expect(row).toContain('63k')
  // 21 cells of bar: 16 % is 3 of them, and 92 % the 20th.
  expect(row).toMatch(/ ━{3}╍{16}┃╍ /)
  expect(await at(ui, 'hdr-room')).toContain('compacts in 304k tokens')
  await ui.unmount()
})

test('context in the terminal: past the count the mark stays in sight', ENGINE, async ($, on) => {
  usageIs(on, () => ({ tokens: 399_000 }))
  await begin($, on)
  const ui = (await $.ui.mount(pane('terminal'))) as unknown as Drawing
  expect(await at(ui, 'hdr-ctx')).toMatch(/ ━{19}┃━ /)
  expect(await at(ui, 'hdr-room')).toContain('compaction is due')
  await ui.unmount()
})

for (const [surface, opens, holds] of [['terminal', 'x-context', 'ctx-parts'], ['vscode', 'x-context', 'ctx-parts'], ['desktop', 's-context', 'open-context']] as const) {
  test(`context on ${surface}: a press shows what fills it, the most first, and nothing that does not`, ENGINE, async ($, on) => {
    usageIs(on, () => ({ tokens: 63_000 }))
    await begin($, on)
    const ui = (await $.ui.mount(pane(surface))) as unknown as Drawing
    expect(await at(ui, holds)).toBeUndefined()
    await ui.press({ key: opens })
    const text = (await at(ui, holds)) ?? ''
    expect(text).toMatch(/Messages.*47k.*System prompt.*3k/)
    expect(text).toMatch(/compacts at 367k of 400k.*each is an estimate/i)
    expect(text).not.toMatch(/Skills|deferred|buffer|Free/)
    // The Button that opened it closes it: the keyboard finds it again under its key.
    await ui.press({ key: opens })
    expect(await at(ui, holds)).toBeUndefined()
    await ui.unmount()
  })
}

test('context: with auto-compact off no surface marks a count', ENGINE, async ($, on) => {
  usageIs(on, () => ({ tokens: 63_000, raw: 1_000_000, isAuto: false }))
  await begin($, on)
  const t = (await $.ui.mount(pane('terminal'))) as unknown as Drawing
  expect(await at(t, 'hdr-ctx')).toContain('6%')
  expect(await at(t, 'hdr-ctx')).not.toContain('┃')
  expect(await at(t, 'hdr-room')).toContain('auto-compact is off')
  await t.unmount()
  const d = (await $.ui.mount(pane('desktop'))) as unknown as Drawing
  expect(await at(d, 'res-room')).toBe('Auto-compact is off')
  expect(await at(d, 'mark-ctx')).toBeUndefined()
  await d.unmount()
})

test('context: an engine that refuses the breakdown leaves its own plain figure', ENGINE, async ($, on) => {
  usageIs(on, () => ({ tokens: 63_000, refuses: true }))
  await begin($, on)
  const ui = (await $.ui.mount(pane('terminal'))) as unknown as Drawing
  expect(await at(ui, 'hdr-ctx')).toMatch(/6%.*63k/)
  expect(await at(ui, 'hdr-room')).toBeUndefined()
  await ui.unmount()
})

test('context: a window of nothing is no window to measure against', ENGINE, async ($, on) => {
  usageIs(on, () => ({ tokens: 63_000, raw: 0 }))
  await begin($, on)
  const ui = (await $.ui.mount(pane('terminal'))) as unknown as Drawing
  expect(await at(ui, 'hdr-ctx')).toMatch(/6%.*63k/)
  expect(await at(ui, 'hdr-room')).toBeUndefined()
  await ui.unmount()
})

test('context: a count that cannot be true is not drawn', ENGINE, async ($, on) => {
  let threshold = 0
  let whole = 1_000_000
  usageIs(on, () => ({ tokens: 63_000, threshold, whole }))
  const clock = await begin($, on)
  const ui = (await $.ui.mount(pane('terminal'))) as unknown as Drawing
  for (const t of [0, -5, 400_001, Number.NaN]) {
    threshold = t
    whole++
    await clock.advance(31 * SEC)
    expect(await at(ui, 'hdr-ctx')).toContain('16%')
    expect(await at(ui, 'hdr-ctx')).not.toContain('┃')
    expect(await at(ui, 'hdr-room')).not.toMatch(/compacts|off|due/)
  }
  await ui.unmount()
})

// Measured: 967k at the start of a session, 367k once the first answer is in.
test('context: the count is asked for anew with the first answer, after /clear and with another model', ENGINE, async ($, on) => {
  let now: Now = { raw: 1_000_000, threshold: 967_000 }
  const asked = usageIs(on, () => now)
  const clock = await begin($, on)
  const ui = (await $.ui.mount(pane('terminal'))) as unknown as Drawing
  expect(await at(ui, 'hdr-ctx')).toContain('ctx unknown')
  expect(await at(ui, 'hdr-room')).toContain('compacts at 967k tokens')
  await $.turn.start({ text: 'go', turnId: 't-1' })
  now = { tokens: 63_000 }
  await clock.advance(5 * SEC)
  expect(await at(ui, 'hdr-room')).toContain('compacts in 304k tokens')
  now = { tokens: 63_000, whole: 200_000, raw: 200_000, threshold: 167_000 }
  await clock.advance(5 * SEC)
  expect(await at(ui, 'hdr-room')).toContain('compacts in 104k tokens')
  now = { ...now, startedAt: START + 60 * SEC, threshold: 120_000 }
  await clock.advance(5 * SEC)
  expect(await at(ui, 'hdr-room')).toContain('compacts in 57k tokens')
  expect(asked.breakdowns).toBe(4)
  await ui.unmount()
})

test('context: the costly part is asked for twice a minute while the count goes up slowly', ENGINE, async ($, on) => {
  let tokens = 63_000
  const asked = usageIs(on, () => ({ tokens: (tokens += 1000) }))
  const clock = await begin($, on)
  await $.turn.start({ text: 'go', turnId: 't-1' })
  const before = asked.breakdowns
  for (let i = 0; i < 12; i++) await clock.advance(5 * SEC)
  expect(asked.breakdowns - before).toBe(2)
  // The count itself is as new as ever, also where no other figure moved with it.
  const ui = (await $.ui.mount(pane('terminal'))) as unknown as Drawing
  expect(await at(ui, 'hdr-ctx')).toContain(`${tokens / 1000}k`)
  await ui.unmount()
})

test('context: the first answer brings the count of the account, also a short one', ENGINE, async ($, on) => {
  let now: Now = { raw: 1_000_000, threshold: 967_000 }
  usageIs(on, () => now)
  const clock = await begin($, on)
  await $.turn.start({ text: 'go', turnId: 't-1' })
  await clock.advance(5 * SEC)
  now = { tokens: 12_000 }
  await clock.advance(5 * SEC)
  const ui = (await $.ui.mount(pane('terminal'))) as unknown as Drawing
  expect(await at(ui, 'hdr-room')).toContain('compacts in 355k tokens')
  await ui.unmount()
})

test('context: the count and what it is measured against are of one moment', ENGINE, async ($, on) => {
  // Between the plain figures and those with the breakdown a new answer came in.
  const counts = [63_000, 90_000]
  usageIs(on, () => ({ tokens: counts.shift() ?? 90_000 }))
  await begin($, on)
  const ui = (await $.ui.mount(pane('terminal'))) as unknown as Drawing
  expect(await at(ui, 'hdr-ctx')).toContain('90k')
  await ui.unmount()
})

test('context: a count that leaps brings what fills it with it', ENGINE, async ($, on) => {
  let now: Now = { tokens: 63_000 }
  usageIs(on, () => now)
  const clock = await begin($, on)
  await $.turn.start({ text: 'go', turnId: 't-1' })
  await clock.advance(5 * SEC)
  const ui = (await $.ui.mount(pane('terminal'))) as unknown as Drawing
  await ui.press({ key: 'x-context' })
  expect(await at(ui, 'ctx-parts')).toMatch(/Messages.*47k/)
  // One big answer of a tool, five seconds later.
  now = { tokens: 190_000, categories: [{ name: 'Messages', kind: 'used', tokens: 180_000 }] }
  await clock.advance(5 * SEC)
  expect(await at(ui, 'hdr-ctx')).toContain('190k')
  expect(await at(ui, 'ctx-parts')).toMatch(/Messages.*180k/)
  await ui.unmount()
})

// The same window, and another count: no other figure tells of it.
test('context: a new turn asks again when it compacts, and that it does not any more', ENGINE, async ($, on) => {
  let now: Now = { tokens: 100_000, raw: 200_000, threshold: 110_000 }
  usageIs(on, () => now)
  const clock = await begin($, on)
  const ui = (await $.ui.mount(pane('terminal'))) as unknown as Drawing
  expect(await at(ui, 'hdr-room')).toContain('compacts in 10k tokens')
  now = { ...now, threshold: 167_000 }
  await $.turn.start({ text: 'go', turnId: 't-1' })
  await clock.advance(5 * SEC)
  expect(await at(ui, 'hdr-room')).toContain('compacts in 67k tokens')
  now = { ...now, isAuto: false }
  await $.turn.start({ text: 'go', turnId: 't-2' })
  await clock.advance(5 * SEC)
  expect(await at(ui, 'hdr-room')).toContain('auto-compact is off')
  await ui.unmount()
})

// The end of a turn asks for the figures while a read of the clock's is held back.
async function overlapping($: Engine, on: On, second: Now) {
  let now: Now = { tokens: 63_000 }
  let held: Promise<void> | undefined
  on('turn.complete', () => ({ text: '' }))
  usageIs(on, () => now, () => held)
  const clock = await begin($, on)
  await $.turn.start({ text: 'go', turnId: 't-1' })
  // The first read of a turn asks for the breakdown too; the one held back is a plain one.
  await clock.advance(5 * SEC)
  let free = () => undefined as void
  now = { tokens: 70_000 }
  held = new Promise<void>(done => (free = done))
  await clock.advance(5 * SEC)
  held = undefined
  now = second
  const ended = $.turn.complete({ answer: 'ok', durationMs: 1, isAborted: false, turnId: 't-1', reason: 'answer' } as unknown as Args<'turn.complete'>)
  await clock.settle()
  free()
  await ended
  await clock.settle()
  return (await $.ui.mount(pane('terminal'))) as unknown as Drawing
}

test('context: a read that ends late does not put old figures back', ENGINE, async ($, on) => {
  const ui = await overlapping($, on, { tokens: 80_000 })
  expect(await at(ui, 'hdr-ctx')).toContain('80k')
  await ui.unmount()
})

test('context: a read that fails does not take the one before it along', ENGINE, async ($, on) => {
  const ui = await overlapping($, on, { fails: true })
  expect(await at(ui, 'hdr-ctx')).toContain('70k')
  await ui.unmount()
})

const compact = ($: Engine) => $.session.compact({ trigger: 'auto', messages: [{ role: 'user', text: 'hello', toolUses: [] }] } as never)
/** Main's answers: each says how full the context was. */
const answers = (on: On, tokens: () => number) =>
  on('turn.step', async function* (_, e) {
    return { turnId: e.turnId, index: e.index, answer: '', toolUses: [], stopReason: 'end_turn', usage: { model: e.model, input_tokens: tokens(), output_tokens: 1 } } as never
  })
async function answer($: Engine) {
  for await (const _ of $.turn.step({ turnId: 't-1', index: 0, model: 'claude-opus-5-5', messageCount: 1 } as never)) void _
}
const compacted = (on: On) => on('session.compact', () => ({ messages: [{ role: 'user', text: 'summary', toolUses: [] }], tokensBefore: 160_000, tokensAfter: 20_000 }) as never)

test('context: just compacted, what filled it is gone until the engine tells anew, and when it compacts is not', ENGINE, async ($, on) => {
  compacted(on)
  let now: Now = { tokens: 360_000 }
  usageIs(on, () => now)
  const clock = await begin($, on)
  await $.turn.start({ text: 'go', turnId: 't-1' })
  const ui = (await $.ui.mount(pane('terminal'))) as unknown as Drawing
  await ui.press({ key: 'x-context' })
  expect(await at(ui, 'ctx-parts')).toBeDefined()
  await compact($)
  const isUnknown = async () => {
    expect(await at(ui, 'hdr-ctx')).toContain('ctx unknown')
    expect(await at(ui, 'hdr-room')).toContain('compacts at 367k tokens')
    expect(await at(ui, 'x-context')).toBeUndefined()
    expect(await at(ui, 'ctx-parts')).toBeUndefined()
  }
  await isUnknown()
  // The engine may give the count from before for a moment, then none until the next answer.
  await clock.advance(5 * SEC)
  await isUnknown()
  now = {}
  await clock.advance(5 * SEC)
  expect(await at(ui, 'hdr-ctx')).toContain('ctx unknown')
  expect(await at(ui, 'hdr-room')).toContain('compacts at 367k tokens')
  // Measured: its estimates of the parts are there before the count is, and they are of the new messages.
  expect(await at(ui, 'ctx-parts')).toMatch(/Messages.*47k/)
  now = { tokens: 40_000 }
  await clock.advance(5 * SEC)
  expect(await at(ui, 'hdr-ctx')).toMatch(/10%.*40k/)
  await ui.unmount()
})

test('context: what fills it is asked for anew with the first count after a compaction, also one near the old', ENGINE, async ($, on) => {
  compacted(on)
  let now: Now = { tokens: 40_000 }
  usageIs(on, () => now)
  const clock = await begin($, on)
  await $.turn.start({ text: 'go', turnId: 't-1' })
  const ui = (await $.ui.mount(pane('terminal'))) as unknown as Drawing
  await ui.press({ key: 'x-context' })
  await compact($)
  await clock.settle()
  now = { tokens: 25_000, categories: [{ name: 'Messages', kind: 'used', tokens: 9000 }] }
  await clock.advance(5 * SEC)
  expect(await at(ui, 'hdr-ctx')).toContain('25k')
  expect(await at(ui, 'ctx-parts')).toMatch(/Messages.*9k/)
  await ui.unmount()
})

test('context: a read from before a new turn does not keep the old limit for it', ENGINE, async ($, on) => {
  let now: Now = { tokens: 100_000, raw: 200_000, threshold: 110_000 }
  let held: Promise<void> | undefined
  usageIs(on, () => now, isFull => (isFull ? held : undefined))
  const clock = await begin($, on)
  await $.turn.start({ text: 'go', turnId: 't-1' })
  let free = () => undefined as void
  held = new Promise<void>(done => (free = done))
  await clock.advance(5 * SEC)
  held = undefined
  now = { ...now, threshold: 167_000 }
  await $.turn.start({ text: 'and', turnId: 't-2' })
  free()
  await clock.settle()
  await clock.advance(5 * SEC)
  const ui = (await $.ui.mount(pane('terminal'))) as unknown as Drawing
  expect(await at(ui, 'hdr-room')).toContain('compacts in 67k tokens')
  await ui.unmount()
})

test('context: an answer that fills it exactly as before the compaction is told of', ENGINE, async ($, on) => {
  compacted(on)
  answers(on, () => 40_000)
  let held: Promise<void> | undefined
  usageIs(on, () => ({ tokens: 40_000 }), () => held)
  const clock = await begin($, on)
  await $.turn.start({ text: 'go', turnId: 't-1' })
  const ui = (await $.ui.mount(pane('terminal'))) as unknown as Drawing
  // The second time a read from before is so late that the answer is there first.
  for (const isLate of [false, true]) {
    let free = () => undefined as void
    if (isLate) {
      held = new Promise<void>(done => (free = done))
      await clock.advance(5 * SEC)
    }
    await compact($)
    await clock.settle()
    expect(await at(ui, 'hdr-ctx')).toContain('ctx unknown')
    await answer($)
    held = undefined
    free()
    await clock.advance(5 * SEC)
    expect(await at(ui, 'hdr-ctx')).toContain('40k')
  }
  await ui.unmount()
})

test('context: where the new messages are in at once, what they fill shows before the answer', ENGINE, async ($, on) => {
  compacted(on)
  let now: Now = { tokens: 360_000 }
  usageIs(on, () => now)
  const clock = await begin($, on)
  await $.turn.start({ text: 'go', turnId: 't-1' })
  await clock.advance(5 * SEC)
  const ui = (await $.ui.mount(pane('terminal'))) as unknown as Drawing
  await ui.press({ key: 'x-context' })
  now = { categories: [{ name: 'Messages', kind: 'used', tokens: 9000 }] }
  await compact($)
  await clock.settle()
  await clock.advance(5 * SEC)
  expect(await at(ui, 'hdr-ctx')).toContain('ctx unknown')
  expect(await at(ui, 'ctx-parts')).toMatch(/Messages.*9k/)
  await ui.unmount()
})

// A count as before the compaction, and one far from it.
for (const before of [40_000, 360_000])
  test(`context: the first read after a compaction ends only after the answer, and does not hide it (${before})`, ENGINE, async ($, on) => {
    compacted(on)
    answers(on, () => 40_000)
    let now: Now = { tokens: before }
    let held: Promise<void> | undefined
    usageIs(on, () => now, () => held)
    const clock = await begin($, on)
    await $.turn.start({ text: 'go', turnId: 't-1' })
    await clock.advance(5 * SEC)
    const ui = (await $.ui.mount(pane('terminal'))) as unknown as Drawing
    let free = () => undefined as void
    held = new Promise<void>(done => (free = done))
    await compact($)
    await clock.settle()
    now = { tokens: 40_000 }
    await answer($)
    held = undefined
    free()
    await clock.settle()
    expect(await at(ui, 'hdr-ctx')).toContain('40k')
    await clock.advance(5 * SEC)
    expect(await at(ui, 'hdr-ctx')).toContain('40k')
    await ui.unmount()
  })

test('context: what filled it before a compaction does not come back with an answer near the old count', ENGINE, async ($, on) => {
  compacted(on)
  let now: Now = { tokens: 40_000 }
  answers(on, () => 25_000)
  usageIs(on, () => now)
  const clock = await begin($, on)
  await $.turn.start({ text: 'go', turnId: 't-1' })
  await clock.advance(5 * SEC)
  const ui = (await $.ui.mount(pane('terminal'))) as unknown as Drawing
  await ui.press({ key: 'x-context' })
  await compact($)
  await clock.settle()
  now = { tokens: 25_000, categories: [{ name: 'Messages', kind: 'used', tokens: 9000 }] }
  await answer($)
  await clock.advance(5 * SEC)
  expect(await at(ui, 'hdr-ctx')).toContain('25k')
  expect(await at(ui, 'ctx-parts')).toMatch(/Messages.*9k/)
  await ui.unmount()
})

test('context: a read that never ends keeps the pane from nobody', ENGINE, async ($, on) => {
  const opened: string[] = []
  on('ui.panes', () => ({ value: [] }))
  on('ui.open', (_, e) => {
    opened.push(String((e as { id?: string }).id))
    return { value: { isPlaced: true } } as never
  })
  let held: Promise<void> | undefined
  usageIs(on, () => ({ tokens: 63_000 }), () => held)
  const clock = await begin($, on)
  let free = () => undefined as void
  held = new Promise<void>(done => (free = done))
  await clock.advance(31 * SEC)
  opened.length = 0
  const run = $.command.run({ command: 'mission', args: '', origin: { kind: 'composer' } } as unknown as Args<'command.run'>)
  await clock.settle()
  expect(opened).toEqual(['mission-control'])
  free()
  await run
})

// The figures are only drawn: neither the end of a turn nor a compaction waits for them.
test('context: a read that never ends holds back no turn and no compaction', ENGINE, async ($, on) => {
  compacted(on)
  on('turn.complete', () => ({ text: '' }))
  let held: Promise<void> | undefined
  usageIs(on, () => ({ tokens: 63_000 }), () => held)
  const clock = await begin($, on)
  await $.turn.start({ text: 'go', turnId: 't-1' })
  // So that the one held back is a plain read, whole once it is let go.
  await clock.advance(5 * SEC)
  let free = () => undefined as void
  held = new Promise<void>(done => (free = done))
  await clock.advance(5 * SEC)
  const over: string[] = []
  const both = [
    compact($).then(() => over.push('compaction')),
    $.turn.complete({ answer: 'ok', durationMs: 1, isAborted: false, turnId: 't-1', reason: 'answer' } as unknown as Args<'turn.complete'>).then(() => over.push('turn')),
  ]
  await clock.settle()
  await clock.advance(SEC)
  expect(over.sort()).toEqual(['compaction', 'turn'])
  const ui = (await $.ui.mount(pane('terminal'))) as unknown as Drawing
  expect(await at(ui, 'hdr-ctx')).toContain('ctx unknown')
  // The one held back ends at last, and the one after it does not yet: it is from before the compaction.
  let freeNext = () => undefined as void
  held = new Promise<void>(done => (freeNext = done))
  free()
  await clock.settle()
  expect(await at(ui, 'hdr-ctx')).toContain('ctx unknown')
  freeNext()
  held = undefined
  await Promise.all(both)
  await clock.settle()
  expect(await at(ui, 'hdr-ctx')).toContain('ctx unknown')
  await ui.unmount()
})

test('context: after /clear the compactions of the conversation before are not told of', ENGINE, async ($, on) => {
  compacted(on)
  let now: Now = { tokens: 360_000 }
  usageIs(on, () => now)
  const clock = await begin($, on)
  await compact($)
  const ui = (await $.ui.mount(pane('terminal'))) as unknown as Drawing
  expect(await at(ui, 'hdr-cmp')).toContain('160k→20k')
  now = { startedAt: START + 10 * SEC }
  await clock.advance(31 * SEC)
  expect(await at(ui, 'hdr-cmp')).toBeUndefined()
  await ui.unmount()
})

test('context: a compaction soon after /clear is one of the new conversation', ENGINE, async ($, on) => {
  compacted(on)
  let now: Now = { tokens: 360_000 }
  usageIs(on, () => now)
  const clock = await begin($, on)
  now = { startedAt: START + 10 * SEC, tokens: 360_000 }
  // An idle session reads its figures every 30 seconds: nobody has seen the new start yet.
  await clock.advance(20 * SEC)
  await compact($)
  const ui = (await $.ui.mount(pane('terminal'))) as unknown as Drawing
  expect(await at(ui, 'hdr-cmp')).toContain('160k→20k')
  await ui.unmount()
})

// The colors of the terminal, by name in its palette: calm, then a warning, then bad.
const [CALM, WARN, BAD] = ['#5fd38d', '#f5c542', '#ff6b6b']
const colorOf = async (ui: Drawing, key: string | undefined, text: RegExp) => {
  const [n] = (await all(ui)).filter(x => key === undefined || x.props?.key === key)
  return n && nodesOf(n).find(x => x.type === 'Text' && x.props?.color && text.test(textOf(x)))?.props?.color
}
test('context in the terminal: every color goes by what is left before it compacts', ENGINE, async ($, on) => {
  let tokens = 60_000
  usageIs(on, () => ({ tokens, raw: 150_000, threshold: 117_000 }))
  const clock = await begin($, on)
  await helper($)
  // 40 % of the window and 51 % of what fits; 53 and 68; 67 and 85.
  for (const [count, percent, color] of [[60_000, '40%', CALM], [80_000, '53%', WARN], [100_000, '67%', BAD]] as const) {
    tokens = count
    await clock.advance(31 * SEC)
    const ui = (await $.ui.mount(pane('terminal'))) as unknown as Drawing
    expect(await colorOf(ui, 'hdr-ctx', /^━+$/)).toBe(color)
    expect(await colorOf(ui, 'hdr-ctx', new RegExp(percent))).toBe(color)
    expect((await colorOf(ui, 'hdr-room', /compacts/)) === BAD).toBe(color === BAD)
    await ui.unmount()
    const row = (await $.ui.mount(band('terminal'))) as unknown as Drawing
    expect(await colorOf(row, undefined, color === BAD ? /^compacts in 17k$/ : /^▰+▱*$/)).toBe(color)
    await row.unmount()
  }
})

// A row of the terminal: what stands in it, and how many cells it has for that.
const cells = (n: Node): number => (n.props?.width as number | undefined) ?? textOf(n).length
for (const [name, now, bodyColumns, says] of [
  ['the narrowest', { tokens: 63_000 }, 30, /╰ compacts in 304k *$/],
  ['a narrow one', { tokens: 63_000 }, 46, /╰ compacts in 304k tokens *$/],
  ['the narrowest, count unknown', {}, 30, /╰ compacts at 367k *$/],
  ['the narrowest, off', { tokens: 63_000, isAuto: false }, 30, /╰ auto-compact is off *$/],
  ['the narrowest, over its window', { tokens: 160_000, raw: 150_000, threshold: 117_000 }, 30, /╰ compaction is due *$/],
] as [string, Now, number, RegExp][])
  test(`context in the terminal: no word of it is cut in a pane, ${name}`, ENGINE, async ($, on) => {
    usageIs(on, () => now)
    await begin($, on)
    const ui = (await $.ui.mount(pane('terminal', bodyColumns))) as unknown as Drawing
    await ui.press({ key: 'x-context' })
    const inner = Math.max(36, bodyColumns - 2) - 4
    const words = (await all(ui)).find(n => n.props?.key === 'hdr-room-t')
    expect(textOf(words!)).toMatch(says)
    // `c: ▾` stands at its right, in four cells and one between.
    expect(cells(words!) + 5).toBeLessThanOrEqual(inner)
    const part = (await all(ui)).filter(n => /^ctx-(part|end)-\d+-t$/.test(String(n.props?.key)))
    expect(part.length).toBeGreaterThan(3)
    for (const n of part) expect(textOf(n).length).toBeLessThanOrEqual(inner)
    const meter = (await all(ui)).find(n => n.props?.key === 'hdr-ctx-t')
    if (meter) expect(textOf(meter).length).toBeLessThanOrEqual(inner)
    await ui.unmount()
  })

test('context in the terminal: a count at the very end of the window is on the bar', ENGINE, async ($, on) => {
  usageIs(on, () => ({ tokens: 40_000, threshold: 400_000 }))
  await begin($, on)
  const ui = (await $.ui.mount(pane('terminal'))) as unknown as Drawing
  expect(await at(ui, 'hdr-ctx')).toMatch(/ ━{2}╍{18}┃ /)
  await ui.unmount()
})

// The figure alone would mislead: two thirds of the window, and nearly at its end.
for (const surface of ['terminal', 'desktop'] as const)
  test(`context in the band on ${surface}: near its end it says how much is left`, ENGINE, async ($, on) => {
    let tokens = 63_000
    usageIs(on, () => ({ tokens, raw: 150_000, threshold: 117_000 }))
    const clock = await begin($, on)
    await helper($)
    const ui = (await $.ui.mount(band(surface))) as unknown as Drawing
    const text = async () => textOf((await ui.drawn()) as Node)
    expect(await text()).toContain('42%')
    expect(await text()).not.toMatch(/compacts/i)
    // 77 % of what fits is not its end yet.
    tokens = 90_000
    await clock.advance(5 * SEC)
    expect(await text()).toContain('60%')
    expect(await text()).not.toMatch(/compacts/i)
    tokens = 100_000
    await clock.advance(5 * SEC)
    expect(await text()).toMatch(/compacts in 17k/i)
    expect(await text()).not.toContain('67%')
    await ui.unmount()
  })

for (const surface of ['terminal', 'desktop'] as const)
  test(`context in the band on ${surface}: near its end it stays where the last batch has no room`, ENGINE, async ($, on) => {
    on('turn.complete', () => ({ text: '' }))
    usageIs(on, () => ({ tokens: 100_000, raw: 150_000, threshold: 117_000 }))
    const clock = await begin($, on)
    // Two that ran side by side are a batch.
    await helper($)
    await helper($)
    await clock.advance(5 * SEC)
    for (const agentId of ['ag-1', 'ag-2'])
      await $.turn.complete({ answer: 'done', durationMs: 1, isAborted: false, turnId: `e-${agentId}`, agentId, reason: 'answer' } as unknown as Args<'turn.complete'>)
    const shown: string[] = []
    for (let columns = 120; columns >= 30; columns -= 2) {
      const ui = (await $.ui.mount(band(surface, columns))) as unknown as Drawing
      const text = textOf((await ui.drawn()) as Node)
      await ui.unmount()
      shown.push(`${/compacts in/i.test(text) ? 'context' : ''} ${/last batch/.test(text) ? 'batch' : ''}`.trim())
    }
    expect([...new Set(shown)].slice(0, 2)).toEqual(['context batch', 'context'])
    expect(shown).not.toContain('batch')
  })

test('context: the robot of main is tired near the end of what fits, not of the whole window', async () => {
  const m = { isBusy: true, turnStartedAt: START, toolCount: 0, tools: [{ id: 'a', tool: 'Read', label: 'a.ts', status: 'run' as const, startedAt: START }], todos: [] }
  expect(mainOf(m, used(100_000, room({ window: 150_000, compactsAt: 117_000 })), [], {}, START + SEC).look).toBe('tired')
  expect(mainOf(m, used(63_000, room({ window: 150_000, compactsAt: 117_000 })), [], {}, START + SEC).look).toBe('work')
})

test('context in the terminal: its key of the keyboard is no other Button\'s', ENGINE, async ($, on) => {
  usageIs(on, () => ({ tokens: 63_000 }))
  await begin($, on)
  await helper($)
  const ui = (await $.ui.mount(pane('terminal'))) as unknown as Drawing
  await ui.press({ key: 'x-context' })
  // The later of two would win, unseen.
  const hotkeys = (await all(ui)).map(n => n.props?.hotkey).filter(Boolean)
  expect((await all(ui)).find(n => n.props?.key === 'x-context')?.props?.label).toBe('Close what fills the context')
  expect(hotkeys).toContain('c')
  expect(hotkeys).toContain('1')
  expect(new Set(hotkeys).size).toBe(hotkeys.length)
  await ui.unmount()
})
