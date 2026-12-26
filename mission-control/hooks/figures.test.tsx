import { expect, mock, test } from 'claude-code/testing'
import type { TestBody } from 'claude-code/testing'
import type { Args, On } from 'claude-code'
import { addCosts, fmtCost } from './cost'
import type { Cost } from './cost'
import { burnPerHour, costSpark, pushSample, runOut } from './forecast'
import type { Sample } from './forecast'
import { lookOf } from './roles'
import { batchesOf, receipt } from './summary'

// Honest figures: a number the engine did not give is never drawn as a zero or
// as a guess of ours. Which fields it gives is asked of the answer itself, never
// of the version: 2.1.311 lists a helper with no cost and no window, later ones
// list both, and each test below plays one or the other on either engine.

const ENGINE = { timeoutMs: 15_000 }
const START = 1_760_000_000_000
const MIN = 60_000

const PANE = {
  plugin: 'mission-control',
  component: 'Pane',
  requestId: 'mission-control',
  props: { title: 'Mission Control', isFocused: false, bodyColumns: 46, placement: 'dock', scroll: { offset: 0, bodyRows: 120 }, view: {} },
} as const
const BAND = {
  plugin: 'mission-control',
  component: 'AbovePrompt',
  surface: 'terminal',
  props: { hasSurvey: false, isCollapsed: false, isWorking: true, maxRows: 4, bodyColumns: 120, scroll: { offset: 0, bodyRows: 4 }, view: {} },
} as const
const SURFACES = ['terminal', 'desktop'] as const
// Where each surface writes a figure, and its words for one that nobody has.
const HEADER = {
  terminal: { ctx: 'hdr-ctx', money: 'hdr-money', noCtx: 'ctx unknown', noCost: 'cost unknown', noPace: 'burn unknown' },
  desktop: { ctx: 'res-ctx', money: 'res-cost', noCtx: 'Contextunknown', noCost: 'Est. costunknown', noPace: 'pace unknown' },
} as const
/** The figures of `ag-1`: a row of its card, or on the desktop its opened details. */
async function helperFigures(ui: Drawing & { press: (t: { key: string }) => Promise<unknown> }, surface: (typeof SURFACES)[number]): Promise<string> {
  if (surface === 'terminal') return row(ui, 'ag-1-4')
  await ui.press({ key: 'x-ag-1' })
  const text = await row(ui, 'details-ag-1')
  await ui.press({ key: 'x-ag-1' })
  return text
}

type Engine = Parameters<TestBody>[0]
type Node = { type: string; props?: Record<string, unknown>; children?: (Node | string)[] }
type Drawing = { drawn: () => Promise<unknown> }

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
/** The text of the row under `key`; '' when no such row is drawn. */
async function row(ui: Drawing, key: string): Promise<string> {
  const n = keyed((await ui.drawn()) as Node, key)
  return n ? textOf(n) : ''
}

// --- the arithmetic

test('cost: an estimate says so, a guess says more, and a true zero is plain', async () => {
  expect(fmtCost({ usd: 1.2 })).toBe('~$1.20')
  expect(fmtCost({ usd: 12.34 })).toBe('~$12.3')
  expect(fmtCost({ usd: 0.001 })).toBe('~$0.00')
  expect(fmtCost({ usd: 1.2, isGuess: true })).toBe('~$1.20?')
  expect(fmtCost({ usd: 0 })).toBe('$0.00')
})

test('cost: a sum with one unknown part is unknown, and one guess makes it a guess', async () => {
  expect(addCosts([{ usd: 0.5 }, { usd: 0.25 }])).toEqual({ usd: 0.75 })
  expect(addCosts([{ usd: 0.5 }, undefined])).toBeUndefined()
  expect(addCosts([{ usd: 0.5 }, { usd: 0.25, isGuess: true }])).toEqual({ usd: 0.75, isGuess: true })
})

const perHour = (h: Sample[], now: number) => burnPerHour(h, now)?.toFixed(2)

test('burn: too little history is unknown, and only measured rest is zero', async () => {
  expect(burnPerHour([], MIN)).toBeUndefined()
  expect(burnPerHour([{ at: 0, costUsd: 1 }], 10 * MIN)).toBeUndefined()
  expect(burnPerHour([{ at: 0, costUsd: 1 }, { at: 30_000, costUsd: 2 }], 30_000)).toBeUndefined()
  expect(burnPerHour([{ at: 0, costUsd: 1 }, { at: 5 * MIN, costUsd: 1 }], 5 * MIN)).toBe(0)
  expect(perHour([{ at: 0, costUsd: 1 }, { at: 6 * MIN, costUsd: 1.5 }], 6 * MIN)).toBe('5.00')
})

test('burn: samples with no cost are passed over, never read as zero dollars', async () => {
  const h: Sample[] = [{ at: 0, fiveHour: 10 }, { at: MIN, costUsd: 5 }, { at: 2 * MIN, fiveHour: 11 }, { at: 7 * MIN, costUsd: 5.5 }]
  // 50 cents in the 6 minutes since the first price: 5 dollars an hour. A zero in the gaps would add 10 dollars.
  expect(perHour(h, 7 * MIN)).toBe('5.00')
  // One bucket a minute: spend shows in the last one alone.
  expect(costSpark(h, 8, 7 * MIN, MIN).trim()).toBe('▁▁▁▁▁▇')
  expect(burnPerHour([{ at: 0 }, { at: 5 * MIN }], 5 * MIN)).toBeUndefined()
})

test('history: a cost that appears is a change, and two samples without one are not', async () => {
  const bare: Sample[] = [{ at: 0 }]
  expect(pushSample(bare, { at: 1000 })).toBe(bare)
  expect(pushSample(bare, { at: 1000, costUsd: 0.01 }).length).toBe(2)
})

test('batch: one helper of unknown cost leaves the batch without a total', async () => {
  const run = (id: string, cost?: Cost) => ({ id, status: 'done' as const, startedAt: 0, endedAt: MIN, cost, toolCount: 1 })
  const [known] = batchesOf([run('a', { usd: 0.5 }), run('b', { usd: 0.25 })], MIN)
  expect(known?.cost).toEqual({ usd: 0.75 })
  expect(receipt(known!)).toBe('2 helpers · 1:00 wall · 2.0× · ~$0.75')
  const [unknown] = batchesOf([run('a', { usd: 0.5 }), run('b')], MIN)
  expect(unknown?.cost).toBeUndefined()
  expect(receipt(unknown!)).toBe('2 helpers · 1:00 wall · 2.0×')
})

test('batch: one that took no time has no speed-up to show, not a speed-up of 1', async () => {
  const [b] = batchesOf([{ id: 'a', status: 'done' as const, startedAt: 0, endedAt: 0, toolCount: 0 }], MIN)
  expect(b?.parallelism).toBeUndefined()
  expect(receipt(b!)).toBe('1 helper · 0:00 wall')
})

test('run-out: with no reset time known, whether it lands before the reset is unknown, not yes', async () => {
  const h: Sample[] = Array.from({ length: 11 }, (_, i) => ({ at: i * MIN, fiveHour: 40 + i }))
  expect(runOut(h, 10 * MIN, 'fiveHour')?.beforeReset).toBeUndefined()
  expect(runOut(h, 10 * MIN, 'fiveHour', 'soon')?.beforeReset).toBeUndefined()
  expect(runOut(h, 10 * MIN, 'fiveHour', new Date(5 * 60 * MIN).toISOString())?.beforeReset).toBe(true)
  expect(runOut(h, 10 * MIN, 'fiveHour', new Date(20 * MIN).toISOString())?.beforeReset).toBe(false)
})

test('look: a robot whose context fill is unknown is not tired', async () => {
  expect(lookOf('work', { ctxPct: undefined, tools: [] }, 0)).toBe('work')
  expect(lookOf('work', { ctxPct: 95, tools: [] }, 0)).toBe('tired')
})

// --- the header

type Figures = { cost?: { usd: number; hasUnknownPrice?: true }; percent?: number; tokens?: number; startedAt?: number }
const usageIs = (on: On, now: () => Figures) => {
  on('session.usage', () => {
    const { cost, percent, tokens, startedAt = START } = now()
    return {
      value: {
        startedAt,
        context: { window: 200_000, ...(percent === undefined ? {} : { percent }), ...(tokens === undefined ? {} : { tokens }) },
        rateLimits: [],
        ...(cost ? { cost } : {}),
      },
    }
  })
}
const begin = async ($: Engine) => $.session.start({ cwd: '/w', surface: 'terminal', isInteractive: true } as unknown as Args<'session.start'>)

for (const surface of SURFACES) {
  test(`header on ${surface}: before the first answer the context and the burn are unknown, and no dollar was spent`, ENGINE, async ($, on) => {
    await mock.clock(on).set(START)
    on('session.start', () => ({ cwd: '/w' }))
    usageIs(on, () => ({ cost: { usd: 0 } }))
    await begin($)
    const ui = await $.ui.mount({ ...PANE, surface })
    const at = HEADER[surface]
    const ctx = await row(ui, at.ctx)
    expect(ctx).toContain(at.noCtx)
    expect(ctx).not.toMatch(/%|╍|━/)
    const money = await row(ui, at.money)
    expect(money).toContain('$0.00')
    expect(money).toContain(at.noPace)
    expect(money).not.toContain('/h')
    await ui.unmount()
  })

  test(`header on ${surface}: a host with no cost ledger shows no dollars`, ENGINE, async ($, on) => {
    await mock.clock(on).set(START)
    on('session.start', () => ({ cwd: '/w' }))
    usageIs(on, () => ({ percent: 12, tokens: 24_000 }))
    await begin($)
    const ui = await $.ui.mount({ ...PANE, surface })
    const at = HEADER[surface]
    const money = await row(ui, at.money)
    expect(money).toContain(at.noCost)
    expect(money).not.toContain('$')
    expect(await row(ui, at.ctx)).toMatch(/12%.*24k/)
    await ui.unmount()
  })
}

test('header: a context just compacted is unknown until the next answer, then known again', ENGINE, async ($, on) => {
  const clock = mock.clock(on)
  await clock.set(START)
  on('session.start', () => ({ cwd: '/w' }))
  on('session.compact', () => ({ messages: [{ role: 'user', text: 'summary', toolUses: [] }], tokensBefore: 160_000, tokensAfter: 20_000 }))
  let now: Figures = { cost: { usd: 1.5 }, percent: 80, tokens: 160_000 }
  usageIs(on, () => now)
  await begin($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await row(ui, 'hdr-ctx')).toContain('80%')
  // Measured on 2.1.311 to 2.1.358: while the event runs the engine still gives the
  // fill from before, and drops it a moment later, once the new messages are in.
  await $.session.compact({ trigger: 'auto', messages: [{ role: 'user', text: 'hello', toolUses: [] }] } as never)
  expect(await row(ui, 'hdr-ctx')).toContain('ctx unknown')
  now = { cost: { usd: 1.6 } }
  await clock.advance(31_000)
  expect(await row(ui, 'hdr-ctx')).toContain('ctx unknown')
  now = { cost: { usd: 1.6 }, percent: 10, tokens: 20_000 }
  await clock.advance(31_000)
  expect(await row(ui, 'hdr-ctx')).toContain('10%')
  await ui.unmount()
})

test('header: a session priced at another model\'s rates says its cost is a guess', ENGINE, async ($, on) => {
  await mock.clock(on).set(START)
  on('session.start', () => ({ cwd: '/w' }))
  usageIs(on, () => ({ cost: { usd: 1.5, hasUnknownPrice: true }, percent: 1, tokens: 10 }))
  await begin($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await row(ui, 'hdr-money')).toContain('~$1.50?')
  expect(await row(ui, 'hdr-guess')).toContain("one model's price is unknown")
  await ui.unmount()
})

test('header: a minute of measured rest reads idle, and spend reads as a rate', ENGINE, async ($, on) => {
  const clock = mock.clock(on)
  await clock.set(START)
  on('session.start', () => ({ cwd: '/w' }))
  let usd = 1
  usageIs(on, () => ({ cost: { usd }, percent: 1, tokens: 10 }))
  await begin($)
  await clock.advance(5 * MIN)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await row(ui, 'hdr-money')).toContain('idle · $0.00/h')
  usd = 2
  await clock.advance(5 * MIN)
  expect(await row(ui, 'hdr-money')).toMatch(/~\$2\.00.*burn ~\$\d+\.\d+\/h/)
  await ui.unmount()
})

test('header: the burn of a session priced in part by a guess is a guess too', ENGINE, async ($, on) => {
  const clock = mock.clock(on)
  await clock.set(START)
  on('session.start', () => ({ cwd: '/w' }))
  let usd = 1
  usageIs(on, () => ({ cost: { usd, hasUnknownPrice: true }, percent: 1, tokens: 10 }))
  await begin($)
  await clock.settle()
  usd = 2
  await clock.advance(5 * MIN)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await row(ui, 'hdr-money')).toMatch(/burn ~\$\d+\.\d+\?\/h/)
  await ui.unmount()
})

test('header: after /clear the spend of the session before is no part of the burn', ENGINE, async ($, on) => {
  const clock = mock.clock(on)
  await clock.set(START)
  on('session.start', () => ({ cwd: '/w' }))
  let now: Figures = { cost: { usd: 1 }, percent: 1, tokens: 10 }
  usageIs(on, () => now)
  await begin($)
  await clock.settle()
  now = { ...now, cost: { usd: 9 } }
  await clock.advance(2 * MIN)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await row(ui, 'hdr-money')).toMatch(/burn ~\$/)
  now = { cost: { usd: 0 }, startedAt: START + 2 * MIN }
  await clock.advance(31_000)
  expect(await row(ui, 'hdr-money')).toContain('burn unknown')
  await clock.advance(2 * MIN)
  expect(await row(ui, 'hdr-money')).toContain('idle · $0.00/h')
  await ui.unmount()
})

// --- a helper

type Listed = { cost?: { usd: number; hasUnknownPrice?: true }; contextWindowSize?: number }
/** One helper, `ag-1`, that the engine lists with `figures()`, and a step it can take. */
async function helper($: Engine, on: On, figures: () => Listed, usage: unknown = { model: 'claude-opus-5-5', input_tokens: 84_000, output_tokens: 1200 }) {
  const clock = mock.clock(on)
  await clock.set(START)
  on('session.start', () => ({ cwd: '/w' }))
  on('agent.spawn', () => ({ model: 'claude-opus-5-5', agentId: 'ag-1' }))
  on('agent.list', () => ({ value: [{ id: 'ag-1', description: 'scan docs', type: 'Explore', status: 'running', ...figures() }] }) as never)
  on('turn.step', async function* (_, e) {
    return { turnId: e.turnId, index: e.index, answer: '', toolUses: [], stopReason: 'tool_use', usage } as never
  })
  on('turn.complete', () => ({ text: '' }))
  await begin($)
  await $.agent.spawn({ tool_use_id: 'tu', prompt: 'scan docs', description: 'scan docs', subagentType: 'Explore' } as never)
  const step = async () => {
    const s = $.turn.step({ turnId: 's', index: 0, model: 'claude-opus-5-5', messageCount: 1, agentId: 'ag-1' } as never)
    for await (const _ of s) {
      // No chunks: the step answers with its result alone.
    }
    await s.result
  }
  return { clock, step }
}

for (const surface of SURFACES) {
  test(`helper on ${surface}: its cost is the engine's running total, never a sum of readings, and its fill is of the engine's window`, ENGINE, async ($, on) => {
    let usd = 0.1
    const { step } = await helper($, on, () => ({ cost: { usd }, contextWindowSize: 168_000 }))
    await step()
    usd = 0.2
    await step()
    const ui = await $.ui.mount({ ...PANE, surface })
    const line = await helperFigures(ui, surface)
    expect(line).toContain('~$0.20')
    expect(line).toContain('50%')
    await ui.unmount()
  })

  test(`helper on ${surface}: with no cost and no window from the engine, that is said, beside the tokens it did report`, ENGINE, async ($, on) => {
    const { step } = await helper($, on, () => ({}))
    const ui = await $.ui.mount({ ...PANE, surface })
    const isDesktop = surface === 'desktop'
    expect(await helperFigures(ui, surface)).toMatch(isDesktop ? /context unknown · cost unknown/ : /ctx — .*—/)
    await step()
    const line = await helperFigures(ui, surface)
    expect(line).toMatch(isDesktop ? /84k tokens of context · cost unknown/ : /ctx 84k.*—\s*│?\s*$/)
    expect(line).not.toMatch(/[%$]/)
    await ui.unmount()
  })
}

test('helper: a step taken before the window was known leaves no mark in its fill history', ENGINE, async ($, on) => {
  let window: number | undefined
  const { step } = await helper($, on, () => (window ? { contextWindowSize: window } : {}))
  await step()
  window = 168_000
  await step()
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await row(ui, 'ag-1-4')).toMatch(/ctx [▁▂▃▄▅▆▇█] +50%/)
  await ui.unmount()
})

test('helper: a step that failed with no usage still took its cost', ENGINE, async ($, on) => {
  const { step } = await helper($, on, () => ({ cost: { usd: 0.3 }, contextWindowSize: 200_000 }), null)
  await step()
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await row(ui, 'ag-1-4')).toContain('~$0.30')
  await ui.unmount()
})

test('helper: where the engine starts its count over, as /clear does, the pane follows', ENGINE, async ($, on) => {
  let usd = 0.4
  const { step } = await helper($, on, () => ({ cost: { usd }, contextWindowSize: 200_000 }))
  await step()
  usd = 0.1
  await step()
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await row(ui, 'ag-1-4')).toContain('~$0.10')
  await ui.unmount()
})

test('helper: what it spends between its steps reaches the pane with the next look at the list', ENGINE, async ($, on) => {
  let usd = 0.1
  const { clock, step } = await helper($, on, () => ({ cost: { usd }, contextWindowSize: 200_000 }))
  await step()
  usd = 0.4
  await clock.advance(6_000)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await row(ui, 'ag-1-4')).toContain('~$0.40')
  await ui.unmount()
})

test('helper: once it ended, the last cost the engine gave stands in its row and in the band beside no made-up fill', ENGINE, async ($, on) => {
  const { step } = await helper($, on, () => ({ cost: { usd: 0.1, hasUnknownPrice: true }, contextWindowSize: 200_000 }))
  await step()
  await $.turn.complete({ answer: 'ok', durationMs: 1, isAborted: false, turnId: 'e', agentId: 'ag-1', reason: 'answer' })
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await row(ui, 'ag-1-s')).toMatch(/ ~\$0\.10\?/)
  await ui.unmount()
  const band = await $.ui.mount(BAND)
  const text = textOf((await band.drawn()) as Node)
  expect(text).toContain('all done')
  expect(text).not.toMatch(/ctx|\$/)
  await band.unmount()
})

test('band: a batch that took no time shows no speed-up', ENGINE, async ($, on) => {
  await mock.clock(on).set(START)
  let n = 0
  on('agent.spawn', () => ({ model: 'claude-opus-5-5', agentId: `ag-${++n}` }))
  on('turn.complete', () => ({ text: '' }))
  for (const name of ['one', 'two']) await $.agent.spawn({ tool_use_id: name, prompt: name, description: name, subagentType: 'Explore' } as never)
  for (const id of ['ag-1', 'ag-2']) await $.turn.complete({ answer: 'ok', durationMs: 1, isAborted: false, turnId: id, agentId: id, reason: 'answer' })
  const band = await $.ui.mount(BAND)
  const text = textOf((await band.drawn()) as Node)
  expect(text).toContain('last batch 0:00')
  expect(text).not.toContain('×')
  await band.unmount()
})

test('band: known figures show, the dollars as an estimate', ENGINE, async ($, on) => {
  usageIs(on, () => ({ cost: { usd: 1.5 }, percent: 12, tokens: 24_000 }))
  await helper($, on, () => ({}))
  const band = await $.ui.mount(BAND)
  const text = textOf((await band.drawn()) as Node)
  expect(text).toMatch(/ctx .* 12%/)
  expect(text).toContain('~$1.50')
  await band.unmount()
})

test('reload: a cost and a fill an older version worked out from its own tables are dropped, not kept as the engine\'s', ENGINE, async ($, on) => {
  await mock.clock(on).set(START)
  on('session.start', () => ({ cwd: '/w' }))
  const stored = [
    { id: 'ag-1', type: 'Explore', description: 'scan docs', model: 'claude-opus-5-5', color: 'cyan', status: 'running', startedAt: START, ctxTokens: 84_000, ctxMax: 1_000_000, ctxHist: [4, 8], costUsd: 0.36, toolCount: 1, tools: [] },
  ]
  let held: unknown = stored
  let version = 1
  on('state.get', (_, e: { key?: string }, next: (e: unknown) => unknown) => (e.key === 'agents' ? { value: { value: held, version } } : next(e)) as never)
  on('state.set', (_, e: { key?: string; value?: unknown }, next: (e: unknown) => unknown) => {
    if (e.key === 'agents') {
      held = e.value
      version++
    }
    return next(e) as never
  })
  on('agent.list', () => ({ value: [] }))
  await begin($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  const line = await row(ui, 'ag-1-4')
  expect(line).toContain('ctx 84k')
  expect(line).not.toMatch(/[%$▁▂]/)
  // The record itself lost them too, so no later step adds to them.
  const kept = (held as Record<string, unknown>[])[0] ?? {}
  expect(Object.keys(kept)).not.toContain('costUsd')
  expect(Object.keys(kept)).not.toContain('ctxMax')
  expect(kept.ctxHist).toEqual([])
  await ui.unmount()
})
