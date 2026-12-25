import { expect, mock, test } from 'claude-code/testing'
import type { Engine } from 'claude-code/testing'
import type { AgentInfo, Args, On } from 'claude-code'
import type { AgentRun } from '../types'
import { bareName, callLabel, fromPlugin, pluginOf, skillRun } from './plugins'
import { helperOf } from './selectors'

// Whose skill, whose helper: the plugin's name beside what came from it, and
// only where the engine names one. The sequences are the ones 2.1.311 and 358
// were measured to raise:
// - skill.prompt names the plugin and the skill's full name, and no call or loop;
// - a Skill call's own result names the full name (`commandName`);
// - the skill a person types is read out inside its own command.run, and has no call;
// - a spawn's provider is `kitty@shop` for a plugin, and `engine`, `user` or
//   `project` for the engine's own helpers and the files of a person or a project.

const ENGINE = { timeoutMs: 15_000 }
const SURFACES = ['terminal', 'desktop'] as const

type Skill = { skill: string; pluginName?: string; source?: string }
const KITTY: Skill = { skill: 'kitty:brush', pluginName: 'kitty', source: 'plugin' }
const OWN: Skill = { skill: 'brush', source: 'projectSettings' }

/** A session whose Skill calls and typed commands answer as the engines do. */
async function session($: Engine, on: On) {
  const clock = mock.clock(on, { now: 100_000 })
  on('env.get', () => ({ value: 'Linux' }))
  on('classic.PermissionRequest', () => ({}))
  const listed = new Map<string, AgentInfo>()
  let nextId = ''
  // What the engine finds under the name a call or a person gave; a missing one fails the call.
  const found = new Map<string, Skill>()
  const read = (s: Skill) => $.skill.prompt({ text: 'x', frontmatter: {}, source: 'plugin', ...s } as unknown as Args<'skill.prompt'>)
  // Runs between a call's start and the reading of its skill.
  let before: () => Promise<unknown> = async () => undefined
  on('session.start', () => ({ cwd: '/w' }))
  on('command.register', (_$, e) => ({ value: { command: e.name } }))
  on('tool.register', (_$, e) => ({ value: { tool: e.name } }))
  on('ui.panes', () => ({ value: [] }))
  on('agent.list', () => ({ value: [...listed.values()] }))
  on('agent.spawn', () => ({ model: 'claude-opus-5-5', agentId: nextId }))
  on('turn.start', (_$, e) => ({ turnId: e.turnId }))
  on('turn.complete', () => ({ text: '' }))
  on('skill.prompt', (_$, e) => ({ text: e.text }))
  on('command.run', async (_$, e) => {
    const s = found.get(e.command)
    if (s) await read(s)
    return {}
  })
  on('tool.call', async (_$, e) => {
    const asked = (e as unknown as { skill?: string }).skill
    if (e.tool !== 'Skill' || asked === undefined) return { result: 'ok' } as never
    await before()
    const s = found.get(asked)
    if (!s) return { isError: true, result: `Error: Unknown skill: ${asked}`, text: `Unknown skill: ${asked}` } as never
    await read(s)
    return { result: { success: true, commandName: s.skill }, text: `Launching skill: ${s.skill}` } as never
  })
  await $.session.start({ cwd: '/w', surface: 'terminal', isInteractive: true } as unknown as Args<'session.start'>)
  let n = 0
  return {
    clock,
    found,
    read,
    meanwhile: (f: () => Promise<unknown>) => void (before = f),
    async spawn(id: string, o: { type?: string; provider?: string; description?: string; parent?: string; resume?: boolean } = {}) {
      const type = o.type ?? 'general-purpose'
      const description = o.description ?? 'comb the cat'
      nextId = id
      listed.set(id, { id, description, type, status: 'running' } as AgentInfo)
      await $.agent.spawn({
        tool_use_id: `tu-${id}`, prompt: 'look', description, subagentType: type,
        ...(o.provider ? { provider: { plugin: o.provider, tier: 'user' } } : {}),
        ...(o.parent ? { parentAgentId: o.parent } : {}),
        ...(o.resume ? { resume: { agentId: id } } : {}),
      } as unknown as Args<'agent.spawn'>)
    },
    /** A loop the engine lists without a spawn, at its first call. */
    async fork(id: string, description: string) {
      listed.set(id, { id, description, type: 'general-purpose', status: 'running' } as AgentInfo)
      await $.tool.call({ tool: 'Read', file_path: '/w/a.ts', tool_use_id: `c-${id}`, agentId: id } as never)
    },
    skill: (name: string, agentId?: string) =>
      $.tool.call({ tool: 'Skill', skill: name, tool_use_id: `s${++n}`, ...(agentId ? { agentId } : {}) } as never),
    type: (command: string) => $.command.run({ command, args: 'now', origin: { kind: 'composer' } } as unknown as Args<'command.run'>),
  }
}

type Node = { type: string; props?: Record<string, unknown>; children?: (Node | string)[] }
const textOf = (n: Node | string): string =>
  typeof n === 'string' ? n : n.type === 'Button' && !(n.children ?? []).length ? ` ${String(n.props?.label ?? '')} ` : (n.children ?? []).map(textOf).join('') + (n.type === 'Text' ? '' : ' ')
const find = (n: Node | string, isIt: (n: Node) => boolean): Node | undefined => {
  if (typeof n === 'string') return undefined
  if (isIt(n)) return n
  for (const c of n.children ?? []) {
    const hit = find(c, isIt)
    if (hit) return hit
  }
  return undefined
}

/** The pane's words, once `open` (a loop's id) shows its details. */
async function words($: Engine, surface: (typeof SURFACES)[number], open?: string, bodyColumns = 90, section?: string): Promise<string> {
  const ui = await $.ui.mount({
    plugin: 'mission-control', component: 'Pane', requestId: 'mission-control', surface,
    props: { title: 'Mission Control', isFocused: false, bodyColumns, placement: 'dock', scroll: { offset: 0, bodyRows: 120 }, view: {} },
  } as never)
  if (section) await ui.press({ key: `s-${section}` } as never)
  if (open) {
    const root = (await ui.drawn()) as Node
    const isIt = (n: Node) => n.type === 'Button' && n.props?.key === `x-${open}`
    if (!find(root, isIt)) throw new Error(`no opener for ${open}`)
    await ui.press({ key: `x-${open}` } as never)
  }
  const all = textOf((await ui.drawn()) as Node).replace(/\s+/g, ' ')
  if (open) await ui.press({ key: `x-${open}` } as never)
  await ui.unmount()
  return all
}

// --- the words alone ------------------------------------------------------------

test('plugins: a provider is a plugin only where the engine writes its shop', async () => {
  const of = (plugin: string) => pluginOf({ plugin })
  expect(of('kitty@inline')).toBe('kitty')
  expect(of('kitty@my-shop')).toBe('kitty')
  for (const none of ['engine', 'user', 'project', '', '@shop']) expect(of(none)).toBe(undefined)
  expect(pluginOf(undefined)).toBe(undefined)
})

test('plugins: a name is drawn without hidden signs, and not without end', async () => {
  expect(pluginOf({ plugin: 'ki\u202ett\u200by\u001b[31m@shop' })).toBe('kitty[31m')
  expect(fromPlugin('k'.repeat(30))).toBe(`from ${'k'.repeat(30)}`)
  expect(fromPlugin('k'.repeat(31))).toBe(`from ${'k'.repeat(29)}…`)
})

test('plugins: only the plugin\'s own prefix is cut from a name', async () => {
  expect(bareName('kitty:brush', 'kitty')).toBe('brush')
  expect(bareName('kitty:deep:brush', 'kitty')).toBe('deep:brush')
  for (const same of ['kittycat', 'apps/web:deploy', 'kitty', 'kitty:']) expect(bareName(same, 'kitty')).toBe(same)
  expect(bareName('kitty:brush', undefined)).toBe('kitty:brush')
  expect(skillRun('kitty:br\u202eush\u0007', 'kitty')).toEqual({ label: 'brush', plugin: 'kitty' })
  expect(skillRun('plain', undefined)).toEqual({ label: 'plain' })
})

test('plugins: a call says what it ran, then whose it is', async () => {
  expect(callLabel({ label: 'brush', plugin: 'kitty' })).toBe('brush · from kitty')
  expect(callLabel({ label: 'brush' })).toBe('brush')
  expect(callLabel({ label: '' })).toBe('')
})

test('plugins: a helper\'s row never says its plugin twice', async () => {
  const run = (id: string, over: Partial<AgentRun>): AgentRun => ({
    id, type: 'general-purpose', description: 'look', model: 'claude-opus-5-5', color: '#fff', status: 'running', startedAt: 0, ctxTokens: 0, ctxHist: [], toolCount: 0, tools: [], ...over,
  })
  const a = run('a', { type: 'kitty:groomer', plugin: 'kitty', description: '' })
  const b = run('b', { type: 'kitty:deep:washer', plugin: 'kitty', parentId: 'a' })
  // The prefix of a plugin nobody named stays: it may be no plugin's.
  const c = run('c', { type: 'other:groomer', plugin: 'kitty', parentId: 'b' })
  const d = run('d', { type: 'kitty:groomer' })
  const of = (x: AgentRun) => {
    const { name, kind, parent, plugin } = helperOf(x, [a, b, c, d], undefined, 1000)
    return { name, kind, parent, plugin }
  }
  expect(of(a)).toEqual({ name: 'groomer', kind: 'groomer', parent: undefined, plugin: 'kitty' })
  expect(of(b)).toEqual({ name: 'look', kind: 'deep:washer', parent: 'groomer', plugin: 'kitty' })
  expect(of(c)).toEqual({ name: 'look', kind: 'other:groomer', parent: 'deep:washer', plugin: 'kitty' })
  expect(of(d)).toEqual({ name: 'look', kind: 'kitty:groomer', parent: undefined, plugin: undefined })
})

// --- skills ----------------------------------------------------------------------

for (const surface of SURFACES) {
  test(`plugins: ${surface}: a skill call names its skill and its plugin, however it was asked for`, ENGINE, async ($, on) => {
    const s = await session($, on)
    s.found.set('brush', KITTY)
    await s.skill('brush')
    // The terminal writes a call's time between its tool and what it ran.
    expect(await words($, surface, 'main')).toContain(surface === 'terminal' ? 'Skill 0:00 brush · from kitty' : 'Skill brush · from kitty')
  })

  test(`plugins: ${surface}: a skill of no plugin has its name alone, a colon in it or not`, ENGINE, async ($, on) => {
    const s = await session($, on)
    s.found.set('apps/web:deploy', { skill: 'apps/web:deploy', source: 'projectSettings' })
    await s.skill('apps/web:deploy')
    const all = await words($, surface, 'main')
    expect(all).toContain('apps/web:deploy')
    expect(all).not.toContain('from ')
  })

  test(`plugins: ${surface}: a helper from a plugin says so with its row closed, and in its details`, ENGINE, async ($, on) => {
    const s = await session($, on)
    await s.spawn('h1', { type: 'kitty:groomer', provider: 'kitty@shop' })
    expect(await words($, surface)).toContain('from kitty')
    const open = await words($, surface, 'h1')
    expect(open).toContain('groomer')
    expect(open).not.toContain('kitty:groomer')
  })

  test(`plugins: ${surface}: a helper of the engine, of a person or of a project is from no plugin`, ENGINE, async ($, on) => {
    const s = await session($, on)
    await s.spawn('h1', { provider: 'engine' })
    await s.spawn('h2', { type: 'mine', provider: 'user' })
    await s.spawn('h3', { type: 'ours', provider: 'project' })
    await s.spawn('h4')
    expect(await words($, surface)).not.toContain('from ')
  })

  test(`plugins: ${surface}: the skill a person typed shows on Main, whose it is with it`, ENGINE, async ($, on) => {
    const s = await session($, on)
    s.found.set('kitty:brush', KITTY)
    await s.type('kitty:brush')
    expect(await words($, surface)).toContain('Last skill: brush · from kitty')
  })

  test(`plugins: ${surface}: a finished helper keeps whose it was in its details`, ENGINE, async ($, on) => {
    const s = await session($, on)
    await s.spawn('h1', { type: 'kitty:groomer', provider: 'kitty@shop' })
    await $.turn.complete({ answer: 'ok', durationMs: 1000, isAborted: false, turnId: 't1', reason: 'answer', agentId: 'h1' } as unknown as Args<'turn.complete'>)
    expect(await words($, surface, 'h1', 90, surface === 'desktop' ? 'finished' : undefined)).toContain('from kitty')
  })
}

test('plugins: the long list of what ran names the plugin too', ENGINE, async ($, on) => {
  const s = await session($, on)
  s.found.set('kitty:brush', KITTY)
  await s.skill('kitty:brush')
  const ui = await $.ui.mount({
    plugin: 'mission-control', component: 'Pane', requestId: 'mission-control', surface: 'desktop',
    props: { title: 'Mission Control', isFocused: false, bodyColumns: 90, placement: 'dock', scroll: { offset: 0, bodyRows: 120 }, view: {} },
  } as never)
  await ui.press({ key: 's-activity' } as never)
  const root = (await ui.drawn()) as Node
  await ui.unmount()
  expect(textOf(find(root, n => n.props?.key === 'act-main-s1')!)).toContain('Skill brush · from kitty')
})

test('plugins: the project\'s own skill of a plugin\'s name is not the plugin\'s, whatever is read out meanwhile', ENGINE, async ($, on) => {
  const s = await session($, on)
  s.found.set('brush', OWN)
  s.found.set('kitty:brush', KITTY)
  await s.spawn('h1')
  // The person types the plugin's skill while the helper's call for the project's is on its way.
  s.meanwhile(() => s.type('kitty:brush'))
  await s.skill('brush', 'h1')
  const all = await words($, 'desktop', 'h1')
  expect(all).toContain('Skill brush ')
  expect(all).not.toContain('Skill brush · from')
  expect(all).toContain('Last skill: brush · from kitty')
})

test('plugins: a call that found no skill keeps the name it asked for', ENGINE, async ($, on) => {
  const s = await session($, on)
  await s.skill('kitty:gone')
  const all = await words($, 'desktop', 'main')
  expect(all).toContain('Skill kitty:gone')
  expect(all).not.toContain('from kitty')
  expect(all).not.toContain('Last skill')
})

test('plugins: a skill nobody typed or called is not the last one of Main', ENGINE, async ($, on) => {
  const s = await session($, on)
  // A helper's preload, then a command that is no skill, then a helper's own call.
  await s.read(KITTY)
  await s.type('compact')
  await s.read(KITTY)
  s.found.set('kitty:brush', KITTY)
  await s.spawn('h1')
  await s.skill('kitty:brush', 'h1')
  const all = await words($, 'desktop', 'h1')
  expect(all).toContain('Skill brush · from kitty')
  expect(all).not.toContain('Last skill')
})

test('plugins: a skill read out after the command that ran it is over is not Main\'s', ENGINE, async ($, on) => {
  const s = await session($, on)
  s.found.set('kitty:brush', KITTY)
  s.found.set('plain', { skill: 'plain', source: 'userSettings' })
  await s.type('kitty:brush')
  await s.type('plain')
  await s.read(KITTY)
  expect(await words($, 'desktop')).toContain('Last skill: plain')
})

test('plugins: a name that was a plugin\'s and is no longer says so', ENGINE, async ($, on) => {
  const s = await session($, on)
  s.found.set('kitty:brush', KITTY)
  await s.skill('kitty:brush')
  s.found.set('kitty:brush', { skill: 'kitty:brush', source: 'projectSettings' })
  await s.skill('kitty:brush')
  expect(await words($, 'desktop')).toContain('Last skill: kitty:brush ')
})

test('plugins: the terminal\'s list of slow calls names the plugin', ENGINE, async ($, on) => {
  const s = await session($, on)
  s.found.set('kitty:brush', KITTY)
  s.meanwhile(() => s.clock.advance(3_000))
  await s.skill('kitty:brush')
  expect(await words($, 'terminal')).toContain('Skill brush · from ki…')
})

test('plugins: the last skill of Main is the newest, called or typed', ENGINE, async ($, on) => {
  const s = await session($, on)
  s.found.set('kitty:brush', KITTY)
  s.found.set('plain', { skill: 'plain', source: 'userSettings' })
  await s.type('plain')
  expect(await words($, 'terminal')).toContain('Last skill: plain')
  await s.skill('kitty:brush')
  expect(await words($, 'terminal')).toContain('Last skill: brush · from kitty')
  await s.type('plain')
  expect(await words($, 'terminal')).not.toContain('from kitty')
})

// --- helpers ---------------------------------------------------------------------

test('plugins: in the terminal a helper with a role says its plugin beside the role', ENGINE, async ($, on) => {
  const s = await session($, on)
  await s.spawn('h1', { type: 'kitty:groomer', provider: 'kitty@shop', description: 'look around' })
  expect(await words($, 'terminal')).toContain('scout from kitty “')
})

test('plugins: a helper that wakes is still its plugin\'s', ENGINE, async ($, on) => {
  const s = await session($, on)
  await s.spawn('h1', { type: 'kitty:groomer', provider: 'kitty@shop' })
  await s.spawn('h1', { type: 'kitty:groomer', provider: 'kitty@shop', resume: true })
  expect(await words($, 'desktop')).toContain('from kitty')
})

test('plugins: a forked skill keeps its name, which holds the plugin\'s, and no guess is added', ENGINE, async ($, on) => {
  const s = await session($, on)
  await s.fork('f1', '/kitty:forked')
  const all = await words($, 'desktop', 'f1')
  expect(all).toContain('/kitty:forked')
  expect(all).not.toContain('from ')
})

test('plugins: a helper that needs you says that first, in the terminal too', ENGINE, async ($, on) => {
  const s = await session($, on)
  await s.spawn('h1', { type: 'kitty:groomer', provider: 'kitty@shop' })
  await $.classic.PermissionRequest({ hook_event_name: 'PermissionRequest', tool_name: 'Bash', tool_input: { command: 'x' }, agent_id: 'h1' } as never)
  await s.clock.advance(6_000)
  const all = await words($, 'terminal')
  expect(all).toContain('NEEDS YOUR OK')
  expect(all).not.toContain('from kitty')
})
