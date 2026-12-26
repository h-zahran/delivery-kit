// The Button that puts `/team:status` in the message box: when it is there, and
// what a press does. What it must never do is wipe, change or send what the
// person wrote, so the box here takes a fill as the engine's does, `replace` too.
import { expect, mock, test } from 'claude-code/testing'
import type { TestBody } from 'claude-code/testing'
import type { Args, On } from 'claude-code'

import { hasTeam, isTeamStatus, TEAM_BYTES } from './team'

const ENGINE = { timeoutMs: 15_000 }
const NOW = 1_760_000_000_000
const COMMAND = '/team:status'
const ALPHA = { roster: 'plan/alpha/roster.json', tasks: 'plan/alpha/{member}/tasks.json' }
const SETUP = JSON.stringify({ pipeline: { x: 1 }, team: { teams: { alpha: ALPHA } } })
const STATUS = { name: 'team:status', description: 'where the work stands', source: 'plugin', plugin: 'team' } as const
const OCCUPIED = 'Your draft is unchanged. Clear the message box to insert /team:status.'
const CHECK = 'Check the message box. If /team:status is missing, type it there.'
const BESIDE = 'Check the message box before you send it: /team:status may stand beside other text.'

// --- what is a team, and whose command it is

test('team: a setup that names a team is one', async () => {
  expect(hasTeam(SETUP)).toBe(true)
})

test('team: a file without a team is none, whatever else it is', async () => {
  for (const text of ['', 'x', '[]', 'null', '1', '{}', `${SETUP}${SETUP}`]) expect(hasTeam(text)).toBe(false)
  for (const team of [null, 'alpha', [], {}, { teams: null }, { teams: {} }, { teams: [] }, { teams: [ALPHA] }, { teams: 'alpha' }]) expect(hasTeam(JSON.stringify({ team }))).toBe(false)
  expect(hasTeam(JSON.stringify({ team: { teams: { alpha: ALPHA } }, more: 'x'.repeat(TEAM_BYTES) }))).toBe(false)
})

test('team: only the team plugin\'s own command counts', async () => {
  expect(isTeamStatus(STATUS)).toBe(true)
  // A project's `.claude/commands/team/status.md` has the same name.
  for (const other of [{ ...STATUS, source: 'project', plugin: undefined }, { ...STATUS, source: 'mcp' }, { ...STATUS, plugin: 'crew' }, { ...STATUS, plugin: undefined }, { ...STATUS, name: 'team:start' }, { ...STATUS, name: 'status' }]) expect(isTeamStatus(other as never)).toBe(false)
})

// --- a session of the test's own

type Engine = Parameters<TestBody>[0]
type Stat = { kind?: 'file' | 'dir' | 'other'; size?: number; isLink?: boolean }
type Node = { type: string; props?: Record<string, unknown>; children?: (Node | string)[] }
const ROOT = '/work/app'
const FILE = `${ROOT}/.delivery-kit.json`
const CARD = JSON.stringify({ v: 1, session: 's-1', feature: '061-login', at: new Date(NOW - 300_000).toISOString().replace('.000', ''), label: 'commit', position: 15, total: 20, state: 'recorded' })

async function desk($: Engine, on: On, start: { files?: Record<string, string>; isShown?: boolean; isOpen?: boolean; commands?: readonly unknown[] } = {}) {
  const clock = mock.clock(on)
  await clock.set(NOW)
  const world = {
    files: start.files ?? { [FILE]: SETUP },
    stats: {} as Record<string, Stat>,
    commands: start.commands ?? [STATUS],
    lists: 0,
    listed: undefined as Promise<void> | undefined,
    isShown: start.isShown ?? true,
    isOpen: start.isOpen ?? true,
    opened: 0,
    asked: [] as string[],
    read: [] as string[],
    // The message box, and what may happen to it.
    box: '',
    onRead: undefined as (() => Promise<void> | void) | undefined,
    isUntold: false,
    refusal: undefined as string | undefined,
    fails: '',
    fills: [] as { text: string; mode?: string }[],
    toasts: [] as string[],
    sent: [] as string[],
  }
  on('session.start', () => ({ cwd: ROOT }))
  on('session.root', () => ({ value: ROOT }))
  on('session.id', () => ({ value: 's-1' }))
  on('ui.panes', () => ({ value: (world.isOpen ? [{ id: 'mission-control', isShown: world.isShown, isPlaced: true }] : []) as never }))
  on('ui.open', () => {
    world.opened++
    return { value: { isPlaced: true } } as never
  })
  on('ui.toast', (_, e) => {
    world.toasts.push(e.text)
    return { value: undefined }
  })
  on('fs.stat', (_, e) => {
    world.asked.push(e.path)
    const own = world.stats[e.path]
    const text = world.files[e.path]
    const isDir = Object.keys(world.files).some(f => f.startsWith(`${e.path}/`))
    if (!own && text === undefined && !isDir) throw new Error(`$.fs.stat(${e.path}) failed: ENOENT`)
    return { value: { kind: isDir ? 'dir' : 'file', size: text?.length ?? 0, mtimeMs: 1, isLink: false, ...own } } as never
  })
  on('fs.read', (_, e) => {
    world.read.push(e.path)
    return { value: world.files[e.path] } as never
  })
  on('command.list' as never, (async () => {
    world.lists++
    await world.listed
    return { value: world.commands }
  }) as never)
  on('prompt.read' as never, (async () => {
    if (world.fails === 'read') throw new Error('read failed')
    // What the box held when it was asked: what is typed meanwhile is not in the answer.
    const text = world.box
    await world.onRead?.()
    return { value: world.isUntold && world.fills.length ? { text: '', cursor: 0 } : { text, cursor: text.length } }
  }) as never)
  on('prompt.fill', (_, e) => {
    world.fills.push({ text: e.text, mode: e.mode })
    if (world.fails === 'fill') throw new Error('fill failed')
    if (world.refusal !== undefined) return { isFilled: false, ...(world.refusal ? { refusal: world.refusal } : {}) } as never
    world.box = e.mode === 'append' ? world.box + e.text : e.mode === 'insert' ? e.text + world.box : e.text
    return { isFilled: true }
  })
  on('prompt.submit', (_, e) => {
    world.sent.push(e.text)
    return { value: undefined } as never
  })
  on('command.run', (_, e, next) => {
    if (e.command !== 'mission') world.sent.push(`/${e.command}`)
    return next(e)
  })
  await $.session.start({ cwd: ROOT, surface: 'terminal', isInteractive: true } as unknown as Args<'session.start'>)
  // As the engine does where a pane is open: it asks for a drawing.
  if (world.isOpen) await words($, 'terminal')
  return { clock, world, beat: () => clock.advance(5000) }
}

const mount = ($: Engine, surface: 'terminal' | 'desktop', over: Record<string, unknown> = {}) =>
  $.ui.mount({
    plugin: 'mission-control', component: 'Pane', requestId: 'mission-control', surface,
    props: { title: 'Mission Control', isFocused: false, bodyColumns: 60, placement: 'dock', scroll: { offset: 0, bodyRows: 60 }, view: {}, ...over },
  } as never)
const textOf = (n: Node | string): string => (typeof n === 'string' ? n : [String(n.props?.label ?? ''), ...(n.children ?? []).map(textOf)].join(n.type === 'Text' ? '' : ' '))
async function words($: Engine, surface: 'terminal' | 'desktop', over: Record<string, unknown> = {}): Promise<string> {
  const ui = await mount($, surface, over)
  const all = textOf((await ui.drawn()) as Node).replace(/\s+/g, ' ')
  await ui.unmount()
  return all
}
const find = (n: Node | string, key: string): Node | undefined => (typeof n === 'string' ? undefined : n.props?.key === key || (n as { key?: string }).key === key ? n : (n.children ?? []).map(c => find(c, key)).find(Boolean))

// --- when it is there

for (const surface of ['terminal', 'desktop'] as const) {
  test(`team: a folder with a team shows the Button, by its name (${surface})`, ENGINE, async ($, on) => {
    const { beat } = await desk($, on)
    await beat()
    // A short pane too: it keeps the rows that ask for something.
    expect(await words($, surface, { scroll: { offset: 0, bodyRows: 18 } })).toContain(COMMAND)
    expect(await words($, surface)).toMatch(surface === 'terminal' ? / TEAM insert \/team:status/ : /Team Insert \/team:status/)
  })

  test(`team: a folder without one shows nothing, and no command is looked up (${surface})`, ENGINE, async ($, on) => {
    const { beat, world } = await desk($, on, { files: {} })
    await beat()
    expect(await words($, surface)).not.toContain(COMMAND)
    world.files = { [FILE]: '{"pipeline":{}}' }
    await beat()
    expect(await words($, surface)).not.toContain(COMMAND)
    expect(world.lists).toBe(0)
  })

  test(`team: a pane left open gains it and loses it (${surface})`, ENGINE, async ($, on) => {
    const { beat, world } = await desk($, on, { files: {} })
    const ui = await mount($, surface)
    const has = async () => {
      await beat()
      return textOf((await ui.drawn()) as Node).includes(COMMAND)
    }
    expect(await has()).toBe(false)
    world.files = { [FILE]: SETUP }
    expect(await has()).toBe(true)
    world.commands = []
    expect(await has()).toBe(false)
    world.commands = [STATUS]
    expect(await has()).toBe(true)
    world.files = {}
    expect(await has()).toBe(false)
    await ui.unmount()
  })
}

test('team: without the team plugin there is no Button', ENGINE, async ($, on) => {
  const { beat, world } = await desk($, on, { commands: [{ ...STATUS, source: 'project', plugin: undefined }] })
  await beat()
  expect(world.lists > 0).toBe(true)
  expect(await words($, 'desktop')).not.toContain(COMMAND)
})

test('team: a link, a folder in its place or a big file is not read', ENGINE, async ($, on) => {
  const { beat, world } = await desk($, on, { isOpen: false })
  world.isOpen = true
  await words($, 'terminal')
  for (const stat of [{ isLink: true }, { kind: 'dir' }, { kind: 'other' }, { size: TEAM_BYTES + 1 }] as Stat[]) {
    world.stats = { [FILE]: stat }
    await beat()
    expect(await words($, 'terminal')).not.toContain(COMMAND)
  }
  expect(world.read).toEqual([])
  world.stats = {}
  await beat()
  expect(await words($, 'terminal')).toContain(COMMAND)
})

test('team: nothing is looked at while the pane is not shown', ENGINE, async ($, on) => {
  const { beat, world } = await desk($, on, { isShown: false })
  await beat()
  expect([world.asked.length, world.lists]).toEqual([0, 0])
})

test('team: neither the small form nor the band has it', ENGINE, async ($, on) => {
  on('agent.spawn', () => ({ model: 'claude-opus-5-5', agentId: 'ag-1' }))
  const { beat } = await desk($, on)
  await beat()
  expect(await words($, 'desktop', { placement: 'widget' })).not.toContain(COMMAND)
  // The band draws only while a helper is there.
  await $.agent.spawn({ tool_use_id: 'tu-1', prompt: 'one', description: 'scan docs', subagentType: 'Explore' } as unknown as Args<'agent.spawn'>)
  for (const surface of ['terminal', 'desktop'] as const) {
    const ui = await $.ui.mount({
      plugin: 'mission-control', component: 'AbovePrompt', surface,
      props: { hasSurvey: false, isCollapsed: false, isWorking: true, maxRows: 4, bodyColumns: 120, scroll: { offset: 0, bodyRows: 4 }, view: {} },
    } as never)
    const all = textOf((await ui.drawn()) as Node)
    expect(all).toContain('1 working')
    expect(all).not.toContain(COMMAND)
    await ui.unmount()
  }
})

test('team: a command list that never answers holds neither the pane nor the pipeline\'s card', ENGINE, async ($, on) => {
  const { beat, world, clock } = await desk($, on, { files: { [FILE]: SETUP, [`${ROOT}/.delivery-kit/cards/pipeline.json`]: CARD }, isOpen: false })
  world.listed = new Promise<void>(() => undefined)
  await $.command.run({ command: 'mission', args: '', origin: { kind: 'composer' } } as unknown as Args<'command.run'>)
  await clock.settle()
  expect(world.opened).toBe(1)
  world.isOpen = true
  expect(await words($, 'terminal')).toContain('061-login')
})

test('team: a look that never ends keeps no old Button, and one that ends late brings none back', ENGINE, async ($, on) => {
  const { beat, world, clock } = await desk($, on)
  await beat()
  expect(await words($, 'terminal')).toContain(COMMAND)
  let free = () => {}
  world.listed = new Promise<void>(done => (free = done))
  await beat()
  world.files = {}
  await beat()
  expect(await words($, 'terminal')).not.toContain(COMMAND)
  free()
  await clock.settle()
  expect(await words($, 'terminal')).not.toContain(COMMAND)
})

// The first read is the look's own, the second the one inside its write.
for (const nth of [1, 2]) {
  test(`team: a look that is overtaken at read ${nth} of the old answer does not have the last word`, ENGINE, async ($, on) => {
    let left = 0
    let hold: Promise<void> | undefined
    let isHeld = false
    on('state.get', async (_, e, next) => {
      const was = await next(e)
      if ((e as { key?: string }).key !== 'team' || left === 0 || --left > 0) return was
      isHeld = true
      await hold
      return was
    })
    const { beat, world, clock } = await desk($, on, { files: {} })
    await beat()
    let free = () => {}
    hold = new Promise<void>(done => (free = done))
    left = nth
    world.files = { [FILE]: SETUP }
    await beat()
    expect(isHeld).toBe(true)
    world.files = {}
    await beat()
    free()
    await clock.settle()
    expect(await words($, 'terminal')).not.toContain(COMMAND)
  })
}

test('team: looks that each take longer than the time between two still count', ENGINE, async ($, on) => {
  const { beat, world, clock } = await desk($, on)
  const free: (() => void)[] = []
  const slow = () => (world.listed = new Promise<void>(done => free.push(done)))
  slow()
  await beat()
  slow()
  await beat()
  free[0]!()
  await clock.settle()
  expect(await words($, 'terminal')).toContain(COMMAND)
})

test('team: a command list that never answers in an open pane leaves the pipeline\'s card fresh', ENGINE, async ($, on) => {
  const card = `${ROOT}/.delivery-kit/cards/pipeline.json`
  const { beat, world } = await desk($, on, { files: { [FILE]: SETUP, [card]: CARD } })
  world.listed = new Promise<void>(() => undefined)
  await beat()
  expect(await words($, 'terminal')).toContain('061-login')
  world.files = { [FILE]: SETUP, [card]: CARD.replace('061-login', '062-logout') }
  await beat()
  expect(await words($, 'terminal')).toContain('062-logout')
})

test('team: /mission looks at once', ENGINE, async ($, on) => {
  const { clock } = await desk($, on, { isOpen: false })
  await $.command.run({ command: 'mission', args: '', origin: { kind: 'composer' } } as unknown as Args<'command.run'>)
  await clock.settle()
  expect(await words($, 'terminal')).toContain(COMMAND)
})

test('team: a bad setup leaves the pipeline\'s card, and a bad card leaves the Button', ENGINE, async ($, on) => {
  const card = `${ROOT}/.delivery-kit/cards/pipeline.json`
  const { beat, world } = await desk($, on, { files: { [FILE]: 'x', [card]: CARD } })
  await beat()
  expect(await words($, 'desktop')).toContain('061-login')
  expect(await words($, 'desktop')).not.toContain(COMMAND)
  world.files = { [FILE]: SETUP, [card]: 'x' }
  await beat()
  expect(await words($, 'desktop')).not.toContain('061-login')
  expect(await words($, 'desktop')).toContain(COMMAND)
})

// --- what a press does

type Desk = Awaited<ReturnType<typeof desk>>
async function press($: Engine, { clock, beat }: Desk, surface: 'terminal' | 'desktop' = 'desktop', times = 1): Promise<void> {
  await beat()
  const ui = await mount($, surface)
  for (let i = 0; i < times; i++) await ui.press({ key: 'team-status' } as never)
  await clock.settle()
  await ui.unmount()
}

for (const surface of ['terminal', 'desktop'] as const) {
  test(`team: a press puts it in an empty box, once, and sends nothing (${surface})`, ENGINE, async ($, on) => {
    const d = await desk($, on)
    await press($, d, surface)
    expect(d.world.box).toBe(COMMAND)
    expect(d.world.fills).toEqual([{ text: COMMAND, mode: 'append' }])
    expect([d.world.sent, d.world.toasts]).toEqual([[], []])
  })
}

test('team: in the terminal it has the key t', ENGINE, async ($, on) => {
  const { beat } = await desk($, on)
  await beat()
  const ui = await mount($, 'terminal')
  expect(JSON.stringify(await ui.drawn())).toMatch(/"hotkey":"t"/)
  await ui.unmount()
})

test('team: a draft stays as it is, a blank one too, and the person is told', ENGINE, async ($, on) => {
  const d = await desk($, on)
  for (const draft of ['hello', ' ', '\n', 'مرحبا', '/team:start', `${COMMAND} alpha`]) {
    d.world.box = draft
    d.world.toasts.length = 0
    await press($, d)
    expect(d.world.box).toBe(draft)
    expect(d.world.toasts).toEqual([OCCUPIED])
  }
  expect([d.world.fills, d.world.sent]).toEqual([[], []])
})

test('team: a second press on its own text changes nothing and says nothing', ENGINE, async ($, on) => {
  const d = await desk($, on)
  await press($, d)
  await press($, d)
  expect(d.world.box).toBe(COMMAND)
  expect([d.world.fills.length, d.world.sent, d.world.toasts]).toEqual([1, [], []])
})

test('team: two quick presses put it there once', ENGINE, async ($, on) => {
  const d = await desk($, on)
  let free = () => {}
  const hold = new Promise<void>(done => (free = done))
  d.world.onRead = () => hold
  await d.beat()
  const ui = await mount($, 'terminal')
  await ui.press({ key: 'team-status' } as never)
  await ui.press({ key: 'team-status' } as never)
  free()
  await d.clock.settle()
  await ui.unmount()
  expect(d.world.box).toBe(COMMAND)
})

test('team: what is typed between the look and the fill is all still there, and the person is told', ENGINE, async ($, on) => {
  const d = await desk($, on)
  d.world.onRead = () => {
    d.world.onRead = undefined
    d.world.box = 'سؤالي'
  }
  await press($, d)
  expect(d.world.box).toBe(`سؤالي${COMMAND}`)
  expect([d.world.sent, d.world.toasts]).toEqual([[], [BESIDE]])
})

test('team: when the app does not tell what the box holds after it took the text, nothing is said of it', ENGINE, async ($, on) => {
  const d = await desk($, on)
  d.world.isUntold = true
  await press($, d)
  expect(d.world.box).toBe(COMMAND)
  expect(d.world.toasts).toEqual([])
})

for (const [ms, isLate] of [[1000, false], [5000, true]] as const) {
  test(`team: an empty answer after ${ms / 1000} s ${isLate ? 'may be no answer, so the box is left alone' : 'is an answer'}`, ENGINE, async ($, on) => {
    const d = await desk($, on)
    await d.beat()
    let free = () => {}
    const hold = new Promise<void>(done => (free = done))
    d.world.onRead = () => hold
    const ui = await mount($, 'desktop')
    await ui.press({ key: 'team-status' } as never)
    await d.clock.advance(ms)
    free()
    await d.clock.settle()
    await ui.unmount()
    expect([d.world.box, d.world.sent, d.world.toasts]).toEqual(isLate ? ['', [], [CHECK]] : [COMMAND, [], []])
  })
}

test('team: a box that does not take it is asked once, and the next press works', ENGINE, async ($, on) => {
  const d = await desk($, on)
  for (const refusal of ['no_composer', 'dialog', 'unanswered', '']) {
    d.world.refusal = refusal
    d.world.fills.length = d.world.toasts.length = 0
    await press($, d)
    expect([d.world.fills.length, d.world.toasts]).toEqual([1, [CHECK]])
  }
  d.world.refusal = undefined
  for (const fails of ['read', 'fill']) {
    d.world.fails = fails
    d.world.toasts.length = 0
    await press($, d)
    expect(d.world.toasts).toEqual([CHECK])
  }
  d.world.fails = ''
  d.world.toasts.length = 0
  await press($, d)
  expect(d.world.box).toBe(COMMAND)
  expect([d.world.sent, d.world.toasts]).toEqual([[], []])
})
