// The Desktop's drawing of the pane. The facts are those of selectors.ts, as in
// the terminal; only the look is of this file.
//
// One prop the engine refuses blanks the whole pane, and Claude Code 2.1.311
// takes fewer than later versions: no `mono`, `maxLines`, `blur`, `Progress` or
// part-cell offset, and no Box inside a Button. desktop.test.tsx holds the list
// of what is used here.
//
// Colors are the app's own names, so both themes read well, and none stands
// alone: a word always says what the color does.
import type { ElementTable, RenderChildren, RenderElement } from 'claude-code'

import type { AgentRun, Ask, Compaction, FileTouch, MainLoop, Msg, StepTrack, TalkLine, ToolRow, Usage, View } from '../types'
import { shownAsk } from './asks'
import { fmtCost } from './cost'
import { faceOf, MAIN_TINT, moverOf, robotSvg, tintOf } from './desktop-robot'
import type { Tint } from './desktop-robot'
import { fmtEta } from './forecast'
import { fmtAge, fmtReset, fmtTime, fmtTokens, shortTool } from './format'
import { crewWords } from './held'
import type { Shown } from './held'
import type { State } from './robots'
import { sayOf, TIRED_PCT } from './roles'
import { isOpenIn } from './sections'
import { helperOf, modelText, needText, partsText, pipeRow, roomText } from './selectors'
import type { HelperView, Limit, PaneView, PipeTone, Plan } from './selectors'
import { receipt } from './summary'
import { callLabel, fromPlugin } from './plugins'
import { TEAM_STATUS } from './team'
import { kindCounts } from './timeline'

export type DesktopIn = {
  facts: PaneView
  main: MainLoop
  agents: AgentRun[]
  files: readonly FileTouch[]
  usage: Usage
  tracks: Record<string, StepTrack>
  compactions: readonly Compaction[]
  /** The commentator's lines; absent while it is off. */
  talk?: readonly TalkLine[]
  messages: readonly Msg[]
  view: View
  bodyColumns: number
  /** Where the pane sits; `widget` is its small form. */
  placement: string
  /** The person may see motion (motion.ts). */
  mayMove: boolean
  /** The pane's present life, for the Client that asks; absent where nothing may move anyway. */
  turn?: string
  now: number
}

/** What a press does. None may throw. */
export type Acts = {
  toggle: (id: string) => void
  /** `isOpen`: how the part showed when it was pressed. */
  toggleSection: (id: string, isOpen: boolean) => void
  showHelpers: () => void
  showFinished: () => void
  showMessages: () => void
  /** Puts `/team:status` in the message box, if that is empty. */
  teamStatus: () => void
}

// Below this many columns the small print goes; names and states stay.
export const NARROW = 44
// And below this, a pane at 200% zoom, the times and what main calls now.
export const TINY = 26
const NEEDS_SHOWN = 3
const HELPERS_SHOWN = 6
const FINISHED_SHOWN = 5
const CALLS_SHOWN = 12
const LINES_SHOWN = 8
const MESSAGES_SHOWN = 3

type Word = { text: string; color: string }

/** The word for a state, the same on the row, the robot and the small form. */
export function wordOf(state: State, shown: Shown): Word {
  if (state === 'wait') return { text: 'Needs you', color: 'warning' }
  if (shown === 'failed') return { text: 'Failed', color: 'error' }
  if (shown === 'done') return { text: 'Done', color: 'success' }
  if (shown === 'waiting') return { text: 'Waiting', color: 'inactive' }
  if (shown === 'pending') return { text: 'Not started', color: 'inactive' }
  if (shown === 'idle') return { text: 'Idle', color: 'inactive' }
  return { text: state === 'work' ? 'Working' : 'Thinking', color: 'text' }
}

// Who needs you comes first, then who works, then who waits on something else.
const RANK: Record<Shown, number> = { running: 1, waiting: 2, pending: 3, idle: 4, done: 5, failed: 5 }

const PIPE_COLOR: Record<PipeTone, string> = { plain: 'text', ask: 'warning', bad: 'error' }
export const capital = (s: string): string => s.charAt(0).toUpperCase() + s.slice(1)
const callText = (r: ToolRow): string => [shortTool(r.tool), callLabel(r)].filter(Boolean).join(' ')
const failText = (r: ToolRow): string => `${shortTool(r.tool)} failed: ${r.error}`
const levelColor = (percent: number): string => (percent >= TIRED_PCT ? 'error' : percent >= 60 ? 'warning' : 'success')
const callsText = (n: number): string => `${n} call${n === 1 ? '' : 's'}`
const counted = (parts: readonly (readonly [number, string])[]): string => parts.flatMap(([n, word]) => (n ? [`${n} ${word}`] : [])).join(' · ')

// Words that open in a right-to-left script. Without the word for it, a cell too
// short for them cuts off their beginning and keeps their end.
const RTL = /^[^\p{L}]*[\u0590-\u08ff\ufb1d-\ufdff\ufe70-\ufefc]/u
export const reads = (text: string): { dir?: 'rtl' } => (RTL.test(text) ? { dir: 'rtl' } : {})

/** The first `limit`, and an opened one that would fall behind them. */
const shownOf = (list: readonly AgentRun[], limit: number, opened: string): AgentRun[] => list.filter((a, i) => i < limit || a.id === opened)

export function desktopPane(els: ElementTable<'desktop'>, s: DesktopIn, acts: Acts): RenderElement {
  const { Box, Text, Button, Svg, Client } = els
  const { facts, now, view } = s
  const { crew, needs } = facts
  const isNarrow = s.bodyColumns < NARROW
  const isTiny = s.bodyColumns < TINY
  const sections = view.sections ?? []

  // --- parts

  const robot = (name: string, state: State, word: string, tint: Tint, isMain: boolean, width: number, height: number, moves = false) => (
    <Box flexShrink={0}>
      <Svg source={robotSvg(faceOf(state), tint, isMain, moves)} alt={`${name}: ${word}`} width={width} height={height} />
    </Box>
  )

  // The engine keeps the key of a Box or a Button, and drops a Text's.
  const keep = (key: string, child: RenderChildren) => (
    <Box key={key} flexShrink={0}>
      {child}
    </Box>
  )
  const small = (text: string) => (
    <Text size="caption" color="inactive" wrap="truncate-end" {...reads(text)}>
      {text}
    </Text>
  )
  const words = (text: string, weight: 'regular' | 'medium' = 'regular') => (
    <Text weight={weight} wrap="truncate-end" {...reads(text)}>
      {text}
    </Text>
  )
  const note = (key: string, text: string) => <Box key={key}>{small(text)}</Box>
  // A figure keeps its width; the text beside it is cut.
  const figure = (text: string, key?: string) => (
    <Box key={key} flexShrink={0}>
      <Text size="caption" color="inactive" tabular>
        {text}
      </Text>
    </Box>
  )
  const grow = (child: RenderChildren, key?: string) => (
    <Box key={key} flexGrow={1} flexShrink={1} minWidth={0}>
      {child}
    </Box>
  )

  // `mark`: a place on the bar, in percent, that stays in sight when the bar has passed it.
  const bar = (key: string, percent: number, color: string, mark?: number) => {
    const full = Math.round(Math.min(100, Math.max(0, percent)))
    const at = mark === undefined ? 100 : Math.min(99, mark)
    const past = full - at - 1
    return (
      <Box key={key} flexDirection="row" width="100%" height={0.3} backgroundColor="promptBorder">
        <Box key={`fill-${key}`} flexShrink={0} width={`${Math.min(full, at)}%`} height={0.3} backgroundColor={color} />
        {mark !== undefined && [
          full < at && <Box key={`gap-${key}`} flexShrink={0} width={`${at - full}%`} height={0.3} />,
          <Box key={`mark-${key}`} flexShrink={0} width="1%" height={0.3} backgroundColor="text" />,
          past > 0 && <Box key={`past-${key}`} flexShrink={0} width={`${past}%`} height={0.3} backgroundColor={color} />,
        ]}
      </Box>
    )
  }

  const card = (key: string, color: string, ...children: RenderChildren[]) => (
    <Box key={key} flexDirection="column" gap="sm" borderStyle="round" borderColor={color} padding="sm">
      {children}
    </Box>
  )

  const opener = (id: string, name: string) => {
    const isOpen = view.expanded === id
    return (
      <Box flexShrink={0}>
        <Button key={`x-${id}`} label={`${isOpen ? 'Close' : 'Open'} the details of ${name}`} plain onPress={() => acts.toggle(id)}>
          <Text>{isOpen ? '▾' : '▸'}</Text>
        </Button>
      </Box>
    )
  }

  const calls = (rows: readonly ToolRow[]) =>
    rows.slice(-CALLS_SHOWN).map(r => (
      <Box key={`call-${r.id}`} flexDirection="row" gap="sm">
        {grow(small(callText(r)))}
        {r.status === 'err' && (
          <Text size="caption" color="error">
            failed
          </Text>
        )}
        {figure(r.startedAt ? fmtTime((r.endedAt ?? now) - r.startedAt) : '')}
      </Box>
    ))

  const planRows = (key: string, plan: Plan, eta: string | undefined) => (
    <Box key={key} flexDirection="column" gap="xs">
      {plan.total > 0 && bar(`${key.replace('-plan', '')}-bar`, (plan.done / plan.total) * 100, 'claude')}
      <Box flexDirection="row" gap="sm">
        {plan.total > 0 && figure(`${plan.done} of ${plan.total}`)}
        {plan.note ? grow(small(plan.note)) : null}
        {eta && !isNarrow ? figure(eta) : null}
      </Box>
    </Box>
  )

  const errorRow = (key: string, r: ToolRow) => (
    <Box key={key}>
      <Text size="caption" color="error" wrap="truncate-end">
        {failText(r)}
      </Text>
    </Box>
  )

  // --- the small form of a minimized pane: nothing to press, and no time that would stand still

  const mainWord = wordOf(facts.main.state, s.main.isBusy ? 'running' : 'idle')
  const others = crewWords(crew.states.filter((_, i) => !needs.some(n => n.owner === crew.open[i]?.id)))

  if (s.placement === 'widget') {
    const first = facts.main.state === 'wait' ? undefined : s.agents.find(a => a.id === needs[0]?.owner)
    const word = needs.length ? { text: `${needs.length} need${needs.length === 1 ? 's' : ''} you`, color: 'warning' } : mainWord
    return (
      <Box key="widget" flexDirection="row" gap="sm" alignItems="center">
        {first
          ? robot(first.description || first.type, 'wait', 'Needs you', tintOf(first.color), false, 45, 40)
          : robot('Main', facts.main.state, mainWord.text, MAIN_TINT, true, 45, 40)}
        <Box flexDirection="column" flexGrow={1} flexShrink={1} minWidth={0}>
          <Box key="widget-now">
            <Text weight="semibold" color={word.color} wrap="truncate-end">
              {word.text}
            </Text>
          </Box>
          {others ? note('widget-helpers', others) : null}
        </Box>
      </Box>
    )
  }

  // --- the helpers in sight, and whose robot moves

  const ranked = crew.open
    .map((a, i) => ({ a, rank: needs.some(n => n.owner === a.id) ? 0 : RANK[crew.states[i] ?? 'running'] }))
    .sort((x, y) => x.rank - y.rank)
    .map(x => x.a)
  const helpers = view.isHelpersAll ? ranked : shownOf(ranked, HELPERS_SHOWN, view.expanded)
  const mover = s.mayMove ? moverOf(needs, facts.main.state, helpers.map(a => ({ id: a.id, state: helperOf(a, s.agents, s.tracks[a.id], now).state }))) : undefined

  // --- who waits for you

  const needsCard =
    needs.length > 0 &&
    card(
      'needs',
      'warning',
      <Box flexDirection="row" gap="sm" justifyContent="space-between">
        <Text weight="semibold" color="warning">
          Needs you
        </Text>
        {isNarrow ? null : small('see the chat')}
      </Box>,
      needs.slice(0, NEEDS_SHOWN).map(n => (
        <Box key={`need-${n.owner}`} flexDirection="column">
          <Box flexDirection="row" gap="sm">
            {grow(words(n.name))}
            {isNarrow ? null : (
              <Box flexShrink={1} minWidth={0}>
                {small(needText(n.tool))}
              </Box>
            )}
            {isTiny ? null : figure(fmtTime(now - n.since))}
          </Box>
          {isNarrow ? note(`what-${n.owner}`, needText(n.tool)) : null}
        </Box>
      )),
      needs.length > NEEDS_SHOWN ? small(`and ${needs.length - NEEDS_SHOWN} more`) : null,
    )

  // --- main

  const { call, error, plan, eta } = facts.main
  const isWaiting = facts.main.state === 'wait'
  const mainCard = card(
    'main',
    isWaiting ? 'warning' : 'promptBorder',
    <Box flexDirection="row" gap="sm" alignItems="center">
      {robot('Main', facts.main.state, mainWord.text, MAIN_TINT, true, isTiny ? 45 : 72, isTiny ? 40 : 64, mover === 'main')}
      <Box flexDirection="column" flexGrow={1} flexShrink={1} minWidth={0} gap="xs">
        <Box flexDirection="row" gap="sm" alignItems="center">
          <Text size="heading" weight="semibold">
            Main
          </Text>
          {grow(isNarrow || !s.main.model ? null : small(modelText({ model: s.main.model, effort: s.main.effort })))}
          {s.main.isBusy && !isTiny ? figure(fmtTime(now - s.main.turnStartedAt), 'main-time') : null}
          {opener('main', 'Main')}
        </Box>
        <Box flexDirection="row" gap="sm">
          {keep(
            'main-state',
            <Text weight="medium" color={mainWord.color}>
              {mainWord.text}
            </Text>,
          )}
          {call && !isTiny
            ? grow(
                <Text color="inactive" wrap="truncate-end">
                  {callText(call)}
                </Text>,
                'main-call',
              )
            : null}
        </Box>
        {s.main.lastSkill && !isTiny ? grow(small(`Last skill: ${callLabel(s.main.lastSkill)}`), 'main-skill') : null}
        {plan && (plan.total > 0 || plan.note) ? planRows('main-plan', plan, isWaiting ? undefined : eta) : null}
        {error ? errorRow('main-error', error) : null}
      </Box>
    </Box>,
    view.expanded === 'main' && (
      <Box key="details-main" flexDirection="column" gap="xs">
        {small(`${callsText(s.main.toolCount)} in this session`)}
        {calls(s.main.tools)}
      </Box>
    ),
  )

  // --- the pipeline's run: a card for this session's, two quiet lines for any other

  const run = facts.pipe
  const pipeCard =
    run &&
    (run.isOurs ? (
      card(
        'pipe',
        'promptBorder',
        <Box flexDirection="row" gap="sm" alignItems="center">
          <Text size="heading" weight="semibold">
            Pipeline
          </Text>
          {grow(small(run.feature), 'pipe-run')}
          {figure(isNarrow ? run.age : `updated ${run.age}`, 'pipe-age')}
        </Box>,
        <Box flexDirection="row" gap="sm">
          {grow(
            <Text weight="medium" color={PIPE_COLOR[run.tone]} wrap="truncate-end">
              {capital(run.now)}
            </Text>,
            'pipe-now',
          )}
          {run.place && !isNarrow ? figure(run.place, 'pipe-place') : null}
        </Box>,
        run.place && isNarrow ? note('pipe-place', run.place) : null,
        run.waits ? note('pipe-waits', run.waits) : null,
      )
    ) : (
      <Box key="pipe" flexDirection="column" gap="xs" paddingX="sm">
        <Box flexDirection="row" gap="sm">
          <Text size="caption" weight="medium">
            Pipeline
          </Text>
          {grow(small(run.feature), 'pipe-run')}
          {figure(run.age, 'pipe-age')}
        </Box>
        {note('pipe-now', capital(pipeRow(run)))}
      </Box>
    ))

  // --- the team: a press writes the command, and the person sends it

  const teamRow = facts.team ? (
    <Box key="team" flexDirection="row" gap="sm" alignItems="center" paddingX="sm">
      <Text size="caption" weight="medium">
        Team
      </Text>
      {grow(null)}
      <Button key="team-status" label={`Insert ${TEAM_STATUS}`} onPress={acts.teamStatus} />
    </Box>
  ) : null

  // --- the helpers

  const detailsOf = (a: AgentRun, who: HelperView) => {
    const context = who.ctxPercent !== undefined ? `${who.ctxPercent}% of its context` : a.ctxTokens ? `${fmtTokens(a.ctxTokens)} tokens of context` : 'context unknown'
    const isOver = who.shown === 'done' || who.shown === 'failed'
    return (
      <Box key={`details-${a.id}`} flexDirection="column" gap="xs">
        {small([who.kind, who.model, who.plugin && fromPlugin(who.plugin), who.parent && `started by ${who.parent}`].filter(Boolean).join(' · '))}
        <Text size="caption" color="inactive">
          {[context, a.cost ? fmtCost(a.cost) : 'cost unknown', callsText(a.toolCount)].join(' · ')}
        </Text>
        {a.progress && !isOver
          ? planRows(`plan-${a.id}`, { done: Math.min(a.progress.done, a.progress.total ?? a.progress.done), total: a.progress.total ?? 0, note: who.note, steps: [] }, who.eta)
          : null}
        {who.error ? errorRow(`error-${a.id}`, who.error) : null}
        {who.role && !isOver ? (
          <Text size="caption" italic color="inactive">
            “{sayOf(who.role, who.shown, who.look)}”
          </Text>
        ) : null}
        {a.answer ? (
          <Box flexDirection="column">
            {small('Answer preview')}
            <Text {...reads(a.answer)}>{a.answer}</Text>
          </Box>
        ) : null}
        {calls(a.tools)}
      </Box>
    )
  }

  const helperRow = (a: AgentRun) => {
    const who = helperOf(a, s.agents, s.tracks[a.id], now)
    const word = wordOf(who.state, who.shown)
    const last = a.tools[a.tools.length - 1]
    const does = who.state === 'work' && last ? callText(last) : (a.answer ?? [who.kind, who.model].filter(Boolean).join(' · '))
    const beside = [who.plugin && fromPlugin(who.plugin), !isNarrow && does].filter(Boolean).join(' · ')
    return (
      <Box key={`helper-${a.id}`} flexDirection="column" gap="xs">
        <Box flexDirection="row" gap="sm" alignItems="center">
          {robot(who.name, who.state, word.text, tintOf(a.color), false, 45, 40, mover === a.id)}
          <Box flexDirection="column" flexGrow={1} flexShrink={1} minWidth={0}>
            <Box flexDirection="row" gap="sm" alignItems="center">
              {grow(words(who.name, 'medium'), `name-${a.id}`)}
              {isTiny ? null : figure(fmtTime((a.endedAt ?? now) - a.startedAt))}
              {opener(a.id, who.name)}
            </Box>
            <Box flexDirection="row" gap="sm">
              {keep(
                `state-${a.id}`,
                <Text size="caption" weight="medium" color={word.color}>
                  {who.shown === 'failed' && a.endReason ? `Failed: ${a.endReason}` : word.text}
                </Text>,
              )}
              {beside ? grow(small(beside), `does-${a.id}`) : null}
            </Box>
          </Box>
        </Box>
        {view.expanded === a.id && detailsOf(a, who)}
      </Box>
    )
  }

  // Two of them can be in sight at once: the name says more of what.
  const more = (key: string, what: string, hidden: number, isAll: boolean, press: () => void) =>
    hidden > 0 || isAll ? (
      <Button key={key} label={isAll ? `Show fewer ${what}` : `Show ${hidden} more ${what}`} plain dimColor onPress={press}>
        <Text>{isAll ? 'Show fewer' : `Show ${hidden} more`}</Text>
      </Button>
    ) : null

  const askers = needs.filter(n => n.owner !== 'main').length
  const crewText = [askers ? `${askers} need${askers === 1 ? 's' : ''} you` : '', others].filter(Boolean).join(' · ')
  const helpersCard =
    ranked.length > 0 &&
    card(
      'helpers',
      'promptBorder',
      <Box flexDirection="row" gap="sm" alignItems="center">
        <Text size="heading" weight="semibold">
          Helpers
        </Text>
        {grow(small(crewText), 'helpers-meta')}
      </Box>,
      helpers.map(helperRow),
      more('more-helpers', 'helpers', ranked.length - helpers.length, view.isHelpersAll === true && ranked.length > HELPERS_SHOWN, acts.showHelpers),
    )

  // --- a part that a press opens

  const section = (id: string, title: string, meta: string, body: () => RenderChildren, isDue = false) => {
    const isOpen = isOpenIn(sections, id, isDue)
    return (
      <Box key={`section-${id}`} flexDirection="column" gap="xs">
        <Button key={`s-${id}`} label={`${isOpen ? 'Close' : 'Open'} ${title}: ${meta}`} plain onPress={() => acts.toggleSection(id, isOpen)}>
          <Text>{isOpen ? '▾' : '▸'} </Text>
          <Text weight="medium">{title}</Text>
          <Text color="inactive"> {meta}</Text>
        </Button>
        {isOpen && (
          <Box key={`open-${id}`} flexDirection="column" gap="sm" paddingX="sm">
            {body()}
          </Box>
        )}
      </Box>
    )
  }

  // --- the figures: what nobody knows says so, and has no bar

  const level = (id: string, label: string, percent: number | undefined, note: string, extra?: RenderChildren, on: { fill?: number; mark?: number } = {}) => (
    <Box key={`res-${id}`} flexDirection="column" gap="xs">
      <Box flexDirection="row" gap="sm">
        {grow(small(label))}
        {figure(percent === undefined ? 'unknown' : `${Math.round(percent)}%`)}
        {note && !isNarrow ? figure(note) : null}
      </Box>
      {percent !== undefined && bar(id, percent, levelColor(on.fill ?? percent), on.mark)}
      {extra}
    </Box>
  )
  const limit = (id: string, label: string, l: Limit | undefined, reset: string | undefined) => {
    if (!l) return null
    const at = fmtReset(reset, now)
    return level(
      id,
      label,
      l.percent,
      at && `resets in ${at}`,
      l.outMs !== undefined && (
        <Text size="caption" color={l.outMs < 30 * 60_000 ? 'error' : 'warning'}>
          runs out in {fmtEta(l.outMs)} at this pace
        </Text>
      ),
    )
  }
  const u = s.usage
  const ctx = facts.context
  const [most] = ctx.parts
  const { burn, isSpending } = facts.limits
  const pace = burn === undefined ? 'pace unknown' : isSpending ? `${fmtCost(burn)}/h` : 'no spend now'
  const lastCompact = s.compactions[s.compactions.length - 1]
  const compactText = () => {
    const n = s.compactions.length
    const { tokensBefore: was, tokensAfter: is } = lastCompact ?? {}
    return `Compacted ${n === 1 ? 'once' : `${n} times`}${was && is ? `, ${n === 1 ? '' : 'the last '}${fmtTokens(was)} to ${fmtTokens(is)} tokens` : ''}`
  }
  const resources = (
    <Box key="resources" flexDirection="column" gap="sm" paddingX="sm">
      {level('ctx', 'Context', ctx.percent, ctx.percent !== undefined && ctx.tokens ? `${fmtTokens(ctx.tokens)}${ctx.window ? ` of ${fmtTokens(ctx.window)}` : ''} tokens` : '', null, ctx)}
      {roomText(ctx) ? (
        <Box key="res-room">
          <Text size="caption" color={(ctx.fill ?? 0) >= TIRED_PCT ? 'error' : 'inactive'} wrap="truncate-end">
            {capital(roomText(ctx))}
          </Text>
        </Box>
      ) : null}
      {lastCompact ? note('res-compact', compactText()) : null}
      {most
        ? section('context', 'What fills it', `${most.name} ${fmtTokens(most.tokens)}`, () => [
            ctx.parts.map(p => (
              <Box key={`part-${p.name}`} flexDirection="row" gap="sm">
                {grow(small(p.name))}
                {figure(fmtTokens(p.tokens))}
              </Box>
            )),
            partsText(ctx).map(t => small(capital(t))),
          ])
        : null}
      {limit('5h', '5h limit', facts.limits.fiveHour, u.fiveReset)}
      {limit('7d', 'Weekly limit', facts.limits.sevenDay, u.sevenReset)}
      <Box key="res-cost" flexDirection="row" gap="sm">
        {grow(small('Est. cost'))}
        {figure(u.cost ? fmtCost(u.cost) : 'unknown')}
        {u.cost && !isNarrow ? figure(pace) : null}
      </Box>
      {u.cost?.isGuess ? note('res-guess', "One model's price is unknown") : null}
    </Box>
  )

  // --- the folded parts

  const who = (owner: string): string => {
    if (owner === 'main' || owner === '') return 'Main'
    const short = facts.nameOf(owner)
    const a = short === owner ? s.agents.find(x => x.id === owner) : undefined
    return a ? a.description || a.type : short
  }

  // --- the messages, by the helpers they are for and from

  const newestMessages = [...s.messages].sort((x, y) => y.at - x.at)
  const messages = view.isMessagesAll ? newestMessages : newestMessages.slice(0, MESSAGES_SHOWN)
  const messagesPart = s.messages.length
    ? section('messages', 'Messages', `${s.messages.length}`, () => [
        messages.map((m, i) => (
          <Box key={`msg-${i}`} flexDirection="column">
            <Box flexDirection="row" gap="sm">
              {grow(small(`${who(m.from)} → ${who(m.to)}`))}
              {figure(fmtAge(now - m.at))}
            </Box>
            {words(m.text)}
          </Box>
        )),
        more('more-messages', 'messages', newestMessages.length - messages.length, view.isMessagesAll === true && newestMessages.length > MESSAGES_SHOWN, acts.showMessages),
      ], crew.isOn)
    : null

  const { open, late, newestClosed, earlierClosed, done, answered } = facts.asks
  const askRow = (x: Ask) => {
    const isLate = late.includes(x)
    const word = isLate ? 'late' : x.status === 'partial' ? 'partly done' : x.status === 'open' ? 'open' : x.status
    return (
      <Box key={`ask-${x.id}`} flexDirection="column">
        <Box flexDirection="row" gap="sm">
          {grow(words(shownAsk(x.text)))}
          <Text size="caption" color={isLate ? 'warning' : x.status === 'done' ? 'success' : 'inactive'}>
            {word}
          </Text>
          {figure(fmtAge(now - (x.doneAt ?? x.at)))}
        </Box>
        {x.proof ? small(x.proof) : null}
      </Box>
    )
  }

  const finished = view.isDoneAll ? crew.finished : shownOf(crew.finished, FINISHED_SHOWN, view.expanded)
  const { batch } = facts
  const failedCalls = facts.activity.filter(r => r.status === 'err').length
  const newestFiles = [...s.files].sort((x, y) => Number(y.kind === 'edit') - Number(x.kind === 'edit') || y.at - x.at)
  const fileRow = (f: FileTouch) => {
    const parts = f.path.split(/[\\/]/).filter(Boolean)
    return (
      <Box key={`file-${f.path}`} flexDirection="row" gap="sm">
        {words(parts[parts.length - 1] ?? f.path)}
        {grow(isNarrow ? null : small(parts.slice(-3, -1).join('/')))}
        {f.editors.length > 1 ? (
          <Text size="caption" color="warning">
            edited by {f.editors.length}
          </Text>
        ) : (
          figure(f.kind === 'edit' ? 'edited' : 'read')
        )}
        {figure(fmtAge(now - f.at))}
      </Box>
    )
  }

  const folded = (
    <Box key="folded" flexDirection="column" gap="sm">
      {open.length + done + answered > 0 || newestClosed
        ? section('asks', 'Requests', counted([[open.length, 'open'], [late.length, 'late'], [done, 'done'], [answered, 'answered']]), () => [
            open.slice(-LINES_SHOWN).map(askRow),
            open.length > LINES_SHOWN ? small(`and ${open.length - LINES_SHOWN} older open`) : null,
            newestClosed ? askRow(newestClosed) : null,
            earlierClosed > 0 ? small(`and ${earlierClosed} closed before`) : null,
          ], open.length > 0)
        : null}
      {crew.finished.length
        ? section('finished', 'Finished', counted([[crew.done, 'done'], [crew.failed, 'failed']]), () => [
            batch?.endedAt ? small(`Last batch: ${receipt(batch)}`) : null,
            finished.map(helperRow),
            more('more-finished', 'finished helpers', crew.finished.length - finished.length, view.isDoneAll === true && crew.finished.length > FINISHED_SHOWN, acts.showFinished),
          ])
        : null}
      {facts.activity.length
        ? section('activity', 'Activity', [callsText(facts.activity.length), failedCalls ? `${failedCalls} failed` : ''].filter(Boolean).join(' · '), () => [
            small(kindCounts(facts.activity).kinds.map(k => `${k.kind} ${k.n}`).join(' · ')),
            facts.activity
              .slice(-LINES_SHOWN)
              .reverse()
              .map(r => (
                <Box key={`act-${r.owner}-${r.id}`} flexDirection="row" gap="sm">
                  <Text size="caption" {...reads(who(r.owner))}>
                    {who(r.owner)}
                  </Text>
                  {grow(small(callText(r)))}
                  {r.status === 'err' && (
                    <Text size="caption" color="error">
                      failed
                    </Text>
                  )}
                  {figure(r.startedAt ? fmtTime((r.endedAt ?? now) - r.startedAt) : '')}
                </Box>
              )),
          ])
        : null}
      {s.files.length
        ? section('files', 'Files', counted([[facts.files.edited, 'edited'], [facts.files.read, 'read']]), () => [
            newestFiles.slice(0, CALLS_SHOWN).map(fileRow),
            s.files.length > CALLS_SHOWN ? small(`and ${s.files.length - CALLS_SHOWN} more`) : null,
          ])
        : null}
      {s.talk
        ? section('talk', 'Commentary', `${s.talk.length}`, () => [
            s.talk?.length ? null : small('The first line comes after this turn.'),
            [...(s.talk ?? [])]
              .reverse()
              .slice(0, 3)
              .map((l, i) => (
                <Box key={`talk-${i}`}>
                  <Text italic {...reads(l.text)}>
                    {l.text}
                  </Text>
                </Box>
              )),
          ])
        : null}
    </Box>
  )

  return (
    <Box key="desktop" flexDirection="column" gap="md">
      {needsCard}
      {mainCard}
      {pipeCard}
      {teamRow}
      {helpersCard}
      {messagesPart}
      {resources}
      {folded}
      {/* Draws nothing: it says whether motion may be seen here. */}
      {s.turn === undefined ? null : (
        <Box key="asks" position="absolute" top={0} left={0} width={1} height={1}>
          <Client key="mc-motion" module="./robot-clip.ts" props={{ frames: [], colors: [], seq: [], ms: 0, k0: 0, still: 0, turn: s.turn }} width={1} height={1} />
        </Box>
      )}
    </Box>
  )
}
