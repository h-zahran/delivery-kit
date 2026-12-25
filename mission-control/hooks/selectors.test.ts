// The facts every drawing shares (selectors.ts), and the words they are written with (format.ts).
import { expect, test } from 'claude-code/testing'

import type { AgentRun, Ask, MainLoop, StepTrack, ToolRow, Usage } from '../types'
import { fmtAge, fmtReset, fmtTime, fmtTokens, modelName, shortTool } from './format'
import { activityOf, asksOf, crewOf, helperOf, lastBatchOf, lastErrorOf, limitsOf, mainOf, mainTrackOf, needsOf, needText, ownerNames, paneOf, shownNow, stateOf } from './selectors'
import { batchesOf } from './summary'

const SEC = 1000
const MIN = 60 * SEC
const HOUR = 60 * MIN
const NOW = 1_760_000_000_000

const call = (id: string, over: Partial<ToolRow> = {}): ToolRow => ({ id, tool: 'Read', label: `${id}.ts`, status: 'ok', startedAt: NOW - 10 * SEC, endedAt: NOW - 9 * SEC, ...over })
const going = (id: string, over: Partial<ToolRow> = {}): ToolRow => ({ id, tool: 'Read', label: `${id}.ts`, status: 'run', startedAt: NOW - 3 * SEC, ...over })

const run = (id: string, over: Partial<AgentRun> = {}): AgentRun => ({
  id,
  type: 'Explore',
  description: `task ${id}`,
  model: 'claude-opus-5-5',
  color: '#4fd6e8',
  status: 'running',
  startedAt: NOW - MIN,
  ctxTokens: 0,
  ctxHist: [],
  toolCount: 0,
  tools: [],
  ...over,
})
const over = (id: string, more: Partial<AgentRun> = {}): AgentRun => run(id, { status: 'done', endedAt: NOW - 10 * SEC, ...more })

const loop = (more: Partial<MainLoop> = {}): MainLoop => ({ isBusy: true, turnStartedAt: NOW - 2 * MIN, toolCount: 0, tools: [], todos: [], ...more })

const ask = (id: string, more: Partial<Ask> = {}): Ask => ({ id, text: `ask ${id}`, status: 'open', at: NOW - 5 * MIN, ...more })

/** Every level frozen: a selector that turns an input round, or writes to it, throws. */
function frozen<T>(v: T): T {
  if (typeof v === 'object' && v !== null && !Object.isFrozen(v)) {
    Object.freeze(v)
    Object.values(v).forEach(frozen)
  }
  return v
}

// --- states

test('selectors: a permission shows as a wait only once it lasts, and before what the engine says', () => {
  const asked = (ms: number) => run('a', { held: 'waiting', waitSince: NOW - ms, tools: [going('c')] })
  expect(stateOf(asked(1500), NOW)).toBe('idle')
  expect(stateOf(asked(1501), NOW)).toBe('wait')
  // Its word in a count is "working": a wait for you has words of its own.
  expect(shownNow(asked(1501), NOW)).toBe('running')
  expect(shownNow(asked(1500), NOW)).toBe('waiting')
})

test('selectors: a helper thinks between two calls, and one that ended waits for nothing', () => {
  expect(stateOf(run('a'), NOW)).toBe('think')
  expect(stateOf(run('a', { tools: [going('c')] }), NOW)).toBe('work')
  expect(stateOf(run('a', { tools: [going('c'), call('d')] }), NOW)).toBe('think')
  expect(stateOf(over('a', { waitSince: NOW - MIN }), NOW)).toBe('done')
  expect(stateOf(run('a', { status: 'failed', waitSince: NOW - MIN }), NOW)).toBe('failed')
})

// --- the crew

test('selectors: the crew is split in open and over, the newest first', () => {
  const list = frozen([run('a'), over('b'), run('c', { held: 'waiting' }), run('d', { status: 'failed', endedAt: NOW }), over('e', { held: 'idle' }), run('f', { waitSince: NOW - MIN })])
  const crew = crewOf(list, NOW)
  expect(crew.open.map(a => a.id)).toEqual(['f', 'e', 'c', 'a'])
  expect(crew.states).toEqual(['running', 'idle', 'waiting', 'running'])
  expect(crew.finished.map(a => a.id)).toEqual(['d', 'b'])
  expect([crew.done, crew.failed, crew.needsOk]).toEqual([1, 1, 1])
})

test('selectors: the newest helper at work leads, whatever came after it', () => {
  expect(crewOf([run('a'), run('b'), run('c', { held: 'waiting' }), over('d')], NOW).lead?.id).toBe('b')
  expect(crewOf([run('c', { held: 'waiting' }), over('d')], NOW).lead).toBe(undefined)
})

test('selectors: a crew that only rests is not on its way, one that is held is', () => {
  const isOn = (...list: AgentRun[]) => crewOf(list, NOW).isOn
  expect(isOn()).toBe(false)
  expect(isOn(over('a'), over('b', { held: 'idle' }))).toBe(false)
  expect(isOn(over('a', { held: 'waiting' }))).toBe(true)
  expect(isOn(run('a', { held: 'pending' }))).toBe(true)
  expect(isOn(run('a'))).toBe(true)
})

// --- main

test('selectors: main says what it does', () => {
  const at = (m: MainLoop) => {
    const { state, call: now } = mainOf(m, {}, [], {}, NOW)
    return [state, now?.id]
  }
  expect(at(loop())).toEqual(['think', undefined])
  expect(at(loop({ tools: [call('a')] }))).toEqual(['think', undefined])
  expect(at(loop({ tools: [call('a'), going('b')] }))).toEqual(['work', 'b'])
  expect(at(loop({ waitSince: NOW - 2 * SEC, tools: [going('b')] }))).toEqual(['wait', undefined])
  // A call an ended turn left behind runs no more, and a permission it left waits for nobody.
  expect(at(loop({ isBusy: false, tools: [going('b')], waitSince: NOW - MIN }))).toEqual(['idle', undefined])
})

test('selectors: the robot of main shows its mood', () => {
  expect(mainOf(loop(), { ctxPercent: 90 }, [], {}, NOW).look).toBe('tired')
  expect(mainOf(loop({ waitSince: NOW - 20 * SEC }), {}, [], {}, NOW).look).toBe('nervous')
  expect(mainOf(loop({ isBusy: false }), { ctxPercent: 90 }, [], {}, NOW).look).toBe('idle')
})

const todo = (content: string, status: string, activeForm?: string) => ({ content, status, ...(activeForm ? { activeForm } : {}) })

test('selectors: an open todo list is the plan of main, and names what is done now', () => {
  const m = loop({ todos: [todo('plan', 'completed'), todo('build', 'in_progress', 'Building'), todo('ship', 'pending')], progress: { done: 1, total: 9, note: 'a step', at: NOW } })
  expect(mainOf(m, {}, [], {}, NOW).plan).toEqual({ done: 1, total: 3, note: 'Building', steps: [] })
  const next = loop({ todos: [todo('plan', 'completed'), todo('build', 'in_progress')] })
  expect(mainOf(next, {}, [], {}, NOW).plan?.note).toBe('build')
  expect(mainOf(loop({ todos: [todo('plan', 'pending')] }), {}, [], {}, NOW).plan?.note).toBe(undefined)
})

test('selectors: the steps are the plan of main where no todo is open', () => {
  const planOf = (progress: MainLoop['progress'], todos: MainLoop['todos'] = []) => mainOf(loop({ todos, progress }), {}, [], {}, NOW).plan
  expect(planOf(undefined)).toBe(undefined)
  expect(planOf({ done: 1, total: 4, note: 'Build the form', steps: ['plan', 'build', 'test', 'ship'], at: NOW })).toEqual({ done: 1, total: 4, note: 'Build the form', steps: ['plan', 'build', 'test', 'ship'] })
  // With no note, the step it stands at names itself. More done than there are steps is all of them.
  expect(planOf({ done: 1, total: 2, steps: ['plan', 'build'], at: NOW })?.note).toBe('build')
  expect(planOf({ done: 7, total: 4, at: NOW })).toEqual({ done: 4, total: 4, note: undefined, steps: [] })
  // A finished todo list gives way.
  expect(planOf({ done: 1, total: 4, at: NOW }, [todo('old', 'completed')])?.total).toBe(4)
})

test('selectors: a step of main counts the helpers it started itself, and one that is held is not done', () => {
  const since = NOW - 5 * MIN
  const list = [
    over('before', { startedAt: since - 1 }),
    over('a', { startedAt: since }),
    over('b', { startedAt: since + 1, held: 'waiting' }),
    run('c', { startedAt: since + 2 }),
    run('d', { startedAt: since + 3, status: 'failed', endedAt: NOW }),
    over('e', { startedAt: since + 4, parentId: 'a' }),
  ]
  const crewAt = (progress: MainLoop['progress']) => mainOf(loop({ progress }), {}, list, {}, NOW).plan?.crew
  expect(crewAt({ done: 1, total: 4, since, at: NOW })).toEqual({ done: 2, total: 4 })
  // No helper yet, no step left, or a report from before `since` was kept: nothing to count.
  expect(crewAt({ done: 1, total: 4, since: NOW, at: NOW })).toBe(undefined)
  expect(crewAt({ done: 4, total: 4, since, at: NOW })).toBe(undefined)
  expect(crewAt({ done: 1, total: 4, at: NOW })).toBe(undefined)
})

const track = (done: number): StepTrack => ({ startedAt: NOW - 10 * MIN, lastAt: NOW - SEC, done, total: 5, marks: [{ at: NOW - MIN, n: 2, perStepMs: MIN }, { at: NOW - SEC, n: 1, perStepMs: MIN }] })

test('selectors: the time left is that of the plan shown', () => {
  const tracks = { main: track(1), 'main:todos': track(4) }
  const steps = loop({ progress: { done: 1, total: 5, at: NOW } })
  const todos = loop({ todos: [todo('build', 'in_progress')] })
  expect(mainTrackOf(steps, tracks)).toBe(tracks.main)
  expect(mainTrackOf(todos, tracks)).toBe(tracks['main:todos'])
  expect(mainOf(steps, {}, [], tracks, NOW).eta).toBe('~4m left')
  // One step of a minute, a second of it gone.
  expect(mainOf(todos, {}, [], tracks, NOW).eta).toBe('<1m left')
  expect(mainOf(steps, {}, [], {}, NOW).eta).toBe(undefined)
})

// --- one helper

test('selectors: a helper has a context percent only where the window is known', () => {
  expect(helperOf(run('a', { ctxTokens: 50_000, ctxWindow: 200_000 }), [], undefined, NOW).ctxPercent).toBe(25)
  expect(helperOf(run('a', { ctxTokens: 50_000 }), [], undefined, NOW).ctxPercent).toBe(undefined)
  // Before its first answer the fill is not zero, it is unknown.
  expect(helperOf(run('a', { ctxWindow: 200_000 }), [], undefined, NOW).ctxPercent).toBe(undefined)
  expect(helperOf(run('a', { ctxTokens: 180_000, ctxWindow: 200_000 }), [], undefined, NOW).look).toBe('tired')
})

test('selectors: a helper names itself, its kind, its model and who started it', () => {
  const list = [run('p', { type: 'Plan' }), run('a', { parentId: 'p', role: 'scout', effort: 'high' })]
  const h = helperOf(list[1]!, list, undefined, NOW)
  expect([h.name, h.kind, h.model, h.parent]).toEqual(['task a', 'scout', 'opus 5.5 · high', 'Plan'])
  const bare = helperOf(run('b', { description: '', parentId: 'gone' }), list, undefined, NOW)
  expect([bare.name, bare.kind, bare.model, bare.parent]).toEqual(['Explore', 'Explore', 'opus 5.5', undefined])
})

test('selectors: only a helper at work has a time left', () => {
  const etaIn = (more: Partial<AgentRun>) => helperOf(run('a', more), [], track(3), NOW).eta
  expect(etaIn({})).toBe('~2m left')
  expect(etaIn({ held: 'waiting' })).toBe(undefined)
  expect(etaIn({ status: 'done', endedAt: NOW })).toBe(undefined)
})

test('selectors: the last call that failed is an error, a stopped one is not', () => {
  const bad = call('b', { status: 'err', error: 'no such file' })
  expect(lastErrorOf([call('a'), bad])).toBe(bad)
  expect(lastErrorOf([bad, call('a')])).toBe(undefined)
  expect(lastErrorOf([call('b', { status: 'err', error: 'stopped' })])).toBe(undefined)
  expect(lastErrorOf([call('b', { status: 'err' })])).toBe(undefined)
  expect(lastErrorOf([])).toBe(undefined)
})

// --- batches and names

test('selectors: the last batch is one of two or more, and an ended one where that is asked', () => {
  const at = (ms: number) => ({ startedAt: NOW - ms, endedAt: NOW - ms + MIN })
  const list = [over('a', at(HOUR)), over('b', at(HOUR)), run('c', { startedAt: NOW - 2 * MIN }), run('d', { startedAt: NOW - 2 * MIN })]
  const batches = frozen(batchesOf(list, NOW))
  expect(lastBatchOf(batches)?.ids).toEqual(['c', 'd'])
  expect(lastBatchOf(batches, true)?.ids).toEqual(['a', 'b'])
  expect(lastBatchOf(batchesOf([over('a', at(HOUR))], NOW))).toBe(undefined)
})

test('selectors: an owner goes by its short name, main and a stranger by their own', () => {
  const list = [run('a', { description: 'Summarize bin folder' }), run('b', { description: 'Summarize mods folder' })]
  const nameOf = ownerNames(list, batchesOf(list, NOW))
  expect(['a', 'b', 'main', '', 'Explore'].map(nameOf)).toEqual(['bin', 'mods', 'main', '', 'Explore'])
})

// --- requests

test('selectors: requests are open, partly done included, or closed', () => {
  const list = frozen([ask('a1'), ask('a2', { status: 'partial' }), ask('a3', { status: 'done', doneAt: NOW - 2 * MIN }), ask('a4', { status: 'dropped', doneAt: NOW - MIN }), ask('a5', { status: 'answered', doneAt: NOW - 3 * MIN })])
  const asks = asksOf(list, loop(), [])
  expect(asks.open.map(x => x.id)).toEqual(['a1', 'a2'])
  expect(asks.newestClosed?.id).toBe('a4')
  expect([asks.earlierClosed, asks.done, asks.answered]).toEqual([2, 1, 1])
})

test('selectors: of two requests closed at once, the later one in the list is the newest', () => {
  const closed = (id: string, more: Partial<Ask> = {}) => ask(id, { status: 'done', doneAt: NOW, ...more })
  expect(asksOf([closed('a1'), closed('a2'), closed('a3', { doneAt: NOW - 1 })], loop(), []).newestClosed?.id).toBe('a2')
  // One an older version closed has no time of its end: the time it was asked stands in, on either side.
  const old = ask('a1', { status: 'done', at: NOW })
  expect(asksOf([old, closed('a2', { doneAt: NOW - 1 })], loop(), []).newestClosed?.id).toBe('a1')
  expect(asksOf([closed('a2', { doneAt: NOW - 1 }), old], loop(), []).newestClosed?.id).toBe('a1')
  expect(asksOf([ask('a1')], loop(), []).newestClosed).toBe(undefined)
  expect(asksOf([ask('a1')], loop(), []).earlierClosed).toBe(0)
})

test('selectors: a request is late once main rests and no helper works on it', () => {
  const rest = loop({ isBusy: false, turnEndedAt: NOW - MIN })
  const list = [ask('a1'), ask('a2', { status: 'partial' }), ask('a3', { status: 'done', doneAt: NOW }), ask('a4', { at: NOW - MIN })]
  const late = (m: MainLoop, crew: AgentRun[] = []) => asksOf(list, m, crew).late.map(x => x.id)
  expect(late(rest)).toEqual(['a1', 'a2'])
  expect(late(loop({ turnEndedAt: NOW - MIN }))).toEqual([])
  expect(late(loop({ isBusy: false }))).toEqual([])
  expect(late(rest, [run('h')])).toEqual([])
  // The rule reads the life of the run, as the sounds do: held at work is at work, held after its answer is over.
  expect(late(rest, [run('h', { held: 'waiting' })])).toEqual([])
  expect(late(rest, [over('h', { held: 'waiting' })])).toEqual(['a1', 'a2'])
  expect(late(rest, [run('h', { status: 'idle' })])).toEqual(['a1', 'a2'])
})

// --- limits and spend

const usage = (more: Partial<Usage> = {}): Usage => ({ startedAt: NOW - HOUR, ...more })
// 10 points in 10 minutes from 40: full in 50 more.
const rising = [0, 5, 10].map(m => ({ at: NOW - (10 - m) * MIN, fiveHour: 40 + m, sevenDay: 40 + m, costUsd: 1 + m / 10 }))

test('selectors: a limit runs out only where that comes before its reset', () => {
  const u = usage({ fiveHour: 50, sevenDay: 50, fiveReset: new Date(NOW + 2 * HOUR).toISOString(), sevenReset: new Date(NOW + 10 * MIN).toISOString() })
  const { fiveHour, sevenDay } = limitsOf(u, rising, NOW)
  expect(fiveHour).toEqual({ percent: 50, reset: u.fiveReset, outMs: 50 * MIN })
  expect(sevenDay).toEqual({ percent: 50, reset: u.sevenReset, outMs: undefined })
  // No reset known: nothing to compare, so nothing to warn of. No figure: no limit.
  expect(limitsOf(usage({ fiveHour: 50 }), rising, NOW).fiveHour?.outMs).toBe(undefined)
  expect(limitsOf(usage(), rising, NOW)).toEqual({ burn: { usd: 6, isGuess: undefined }, isSpending: true, fiveHour: undefined, sevenDay: undefined })
})

test('selectors: the spend per hour is as sure as the cost it comes from', () => {
  expect(limitsOf(usage({ cost: { usd: 2, isGuess: true } }), rising, NOW).burn).toEqual({ usd: 6, isGuess: true })
  const flat = rising.map(s => ({ ...s, costUsd: 1 }))
  expect([limitsOf(usage(), flat, NOW).burn?.usd, limitsOf(usage(), flat, NOW).isSpending]).toEqual([0, false])
  expect([limitsOf(usage(), [], NOW).burn, limitsOf(usage(), [], NOW).isSpending]).toEqual([undefined, false])
})

// --- activity and files

test('selectors: the calls of all are in one list by their start, main first where two began at once', () => {
  const m = loop({ tools: [going('m1', { startedAt: NOW - 5 }), call('m2', { startedAt: NOW - 1 })] })
  const list = frozen([run('a', { tools: [call('a1', { startedAt: NOW - 9 }), call('a2', { startedAt: NOW - 5 }), call('a3', { tool: 'SubagentHandback', startedAt: NOW })] })])
  expect(activityOf(m, list).map(r => [r.id, r.owner, r.isSub])).toEqual([['a1', 'a', true], ['m1', 'main', false], ['a2', 'a', true], ['m2', 'main', false]])
})

// --- the whole pane

test('selectors: the pane is the cards put together, and writes to nothing it is given', () => {
  const list = [over('a', { startedAt: NOW - MIN, held: 'idle' }), over('b', { startedAt: NOW - MIN })]
  const input = frozen({
    main: loop({ isBusy: false, turnEndedAt: NOW - SEC }),
    agents: list,
    files: [{ path: '/x/a.ts', kind: 'edit' as const, at: NOW, owner: 'main', editors: ['main'] }, { path: '/x/b.ts', kind: 'read' as const, at: NOW, owner: 'a', editors: [] }],
    usage: usage({ fiveHour: 50 }),
    samples: rising,
    asks: [ask('a1')],
    tracks: { a: track(3) },
  })
  const p = paneOf(input, NOW)
  expect(p.crew).toEqual(crewOf(list, NOW))
  expect(p.main).toEqual(mainOf(input.main, input.usage, list, input.tracks, NOW))
  expect(p.asks).toEqual(asksOf(input.asks, input.main, list))
  expect(p.limits).toEqual(limitsOf(input.usage, rising, NOW))
  expect(p.activity).toEqual(activityOf(input.main, list))
  expect(p.files).toEqual({ edited: 1, read: 1 })
  expect(p.isWorking).toBe(false)
  // A resting helper keeps the batch's lanes out of the pane, while the crew is not on its way: the band tells the batch.
  expect([p.batch?.ids, p.crew.open.length, p.crew.isOn]).toEqual([['a', 'b'], 1, false])
  expect(paneOf({ ...input, agents: [run('c')] }, NOW).isWorking).toBe(true)
  expect(paneOf({ ...input, agents: [over('c', { held: 'waiting' })] }, NOW).isWorking).toBe(false)
})

// --- words

test('format: times, ages, resets, tokens and names', () => {
  expect([-5, 0, 59_999, MIN, 61 * SEC, HOUR - 1, HOUR, 25 * HOUR + 5 * MIN].map(fmtTime)).toEqual(['0:00', '0:00', '0:59', '1:00', '1:01', '59:59', '1h00', '25h05'])
  expect([-5, MIN - 1, MIN, HOUR - 1, HOUR, 30 * HOUR].map(fmtAge)).toEqual(['now', 'now', '1m', '59m', '1h', '30h'])
  const reset = (ms: number) => fmtReset(new Date(NOW + ms).toISOString(), NOW)
  expect([-MIN, 59 * MIN, HOUR, 90 * MIN, 24 * HOUR, 51 * HOUR].map(reset)).toEqual(['0m', '59m', '1h00', '1h30', '1d0h', '2d3h'])
  expect([fmtReset(undefined, NOW), fmtReset('soon', NOW)]).toEqual(['', ''])
  expect([0, 999, 1000, 84_400, 1_250_000].map(fmtTokens)).toEqual(['0', '999', '1k', '84k', '1.3M'])
  expect(['claude-opus-5-5', 'claude-sonnet-5', 'claude-haiku-4-5-20251001', 'claude-next', ''].map(modelName)).toEqual(['Opus 5.5', 'Sonnet 5', 'Haiku 4.5', 'next', '—'])
  expect(['Read', 'mcp__github__get_me'].map(shortTool)).toEqual(['Read', 'github:get_me'])
})

// --- who needs the person

test('selectors: everyone who waits for you, the longest wait first, main among the helpers', () => {
  const m = frozen(loop({ waitSince: NOW - 5 * SEC, waitTool: 'Bash' }))
  const list = frozen([
    run('a', { waitSince: NOW - 3 * SEC, waitTool: 'Edit' }),
    run('b'),
    run('c', { waitSince: NOW - 9 * SEC, waitTool: 'mcp__github__create_pull_request' }),
  ])
  expect(needsOf(m, list, NOW)).toEqual([
    { owner: 'c', name: 'task c', tool: 'mcp__github__create_pull_request', since: NOW - 9 * SEC },
    { owner: 'main', name: 'Main', tool: 'Bash', since: NOW - 5 * SEC },
    { owner: 'a', name: 'task a', tool: 'Edit', since: NOW - 3 * SEC },
  ])
})

test('selectors: a wait for you follows the same rule as the robots, so the two never disagree', () => {
  // A dialog answered at once, a turn that is over, and one that asked for nothing.
  for (const m of [loop({ waitSince: NOW - 1500 }), loop({ isBusy: false, waitSince: NOW - MIN }), loop()]) expect(needsOf(m, [], NOW)).toEqual([])
  for (const status of ['done', 'failed', 'idle'] as const) expect(needsOf(loop(), [run('a', { status, waitSince: NOW - MIN })], NOW)).toEqual([])
  const list = [run('a', { waitSince: NOW - 1501 }), run('b', { waitSince: NOW - 1500 })]
  expect(needsOf(loop(), list, NOW).map(n => n.owner)).toEqual(list.filter(a => stateOf(a, NOW) === 'wait').map(a => a.id))
  // State from before a wait kept its tool's name; a helper with no description goes by its type.
  expect(needsOf(loop(), [run('a', { description: '', waitSince: NOW - MIN })], NOW)).toEqual([{ owner: 'a', name: 'Explore', tool: undefined, since: NOW - MIN }])
})

test('selectors: waits that began at once keep one order, main first', () => {
  const since = { waitSince: NOW - 5 * SEC }
  expect(needsOf(loop(since), [run('a', since), run('b', since)], NOW).map(n => n.owner)).toEqual(['main', 'a', 'b'])
})

test('selectors: the pane carries who waits for you', () => {
  const s = { main: loop({ waitSince: NOW - MIN, waitTool: 'Bash' }), agents: [run('a', { waitSince: NOW - 9 * SEC })], files: [], usage: { startedAt: NOW - HOUR }, samples: [], asks: [], tracks: {} }
  expect(paneOf(s, NOW).needs).toEqual(needsOf(s.main, s.agents, NOW))
  expect(paneOf(s, NOW).needs.map(n => n.owner)).toEqual(['main', 'a'])
})

test('needs: what is asked of you is named only where it is known', async () => {
  expect(needText('Bash')).toBe('OK for Bash')
  expect(needText('mcp__github__merge')).toBe('OK for github:merge')
  expect(needText('AskUserQuestion')).toBe('a question')
  expect(needText('ExitPlanMode')).toBe('a plan')
  // Any name can come from another plugin, also one every object knows.
  expect(needText('toString')).toBe('OK for toString')
  expect(needText()).toBe('your OK')
})
