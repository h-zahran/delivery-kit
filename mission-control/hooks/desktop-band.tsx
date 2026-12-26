// The Desktop's drawing of the band above the prompt. The facts are bandOf's, as
// in the terminal; only the look is of this file, under the rules of
// desktop-pane.tsx: props that Claude Code 2.1.311 takes, the app's own colors,
// and a word for all that a color says.
//
// The band stays beside the app's permission card, so it is one row in every
// state: one that grew by a line would move the card's buttons under the pointer.
//
// A row of words and then Buttons, with nothing set on it but order and space,
// the app lays out as one of its own. A key on that row is one thing too many.
import type { ElementTable, RenderElement } from 'claude-code'

import type { AgentRun, MainLoop, Usage } from '../types'
import { fmtCost } from './cost'
import { capital, NARROW, reads, TINY, wordOf } from './desktop-pane'
import { faceOf, MAIN_TINT, robotSvg, tintOf } from './desktop-robot'
import { cellsOf } from './fit'
import { fmtEta } from './forecast'
import { fmtTime } from './format'
import { lateText, mainStateOf, nearText, needText, shownNow, stateOf } from './selectors'
import type { BandView } from './selectors'

export type BandIn = {
  band: BandView
  main: MainLoop
  usage: Usage
  bodyColumns: number
  now: number
}

/** What a press does. None may throw. */
export type BandActs = { open: () => void; hide: () => void }

// Columns the robot and the two buttons take, with the space between.
const FIXED = 18
// Columns kept for a name that needs you; the row cuts the rest of it.
const NAME = 16
const GAP = 2
// A figure's letters are smaller than the line's, whose columns are counted.
const SMALL = 0.75

type Figure = { key: string; text: string; color?: string }

export function desktopBand(els: ElementTable<'desktop'>, s: BandIn, acts: BandActs): RenderElement {
  const { Box, Text, Button, Svg } = els
  const { band, now, usage: u } = s
  const { crew, needs, last } = band
  const { fiveHour } = band.limits
  const [need] = needs
  const isNarrow = s.bodyColumns < NARROW
  const isTiny = s.bodyColumns < TINY

  // --- whose robot: who needs you, else the newest at work, at rest, over

  const all: readonly AgentRun[] = [...crew.open, ...crew.finished]
  const who = need ? all.find(a => a.id === need.owner) : (crew.lead ?? all[0])
  const real = who ? stateOf(who, now) : mainStateOf(s.main, now)
  // A wait the engine does not tell of may be over, and its call at work.
  const state = real === 'wait' && !need ? 'work' : real
  const name = who ? who.description || who.type : 'Main'
  const word = wordOf(state, who ? shownNow(who, now) : s.main.isBusy ? 'running' : 'idle').text

  // --- what the line says

  const line = (text: string, color: string) => (
    <Text weight="medium" color={color} wrap="truncate-end" {...reads(text)}>
      {text}
    </Text>
  )
  const asks = needs.length > 1 ? `${needs.length} need you` : isTiny ? 'Needs you' : 'needs you'
  const what = need && needs.length === 1 && !isNarrow ? needText(need.tool) : ''
  const hasName = needs.length === 1 && !isTiny
  const status = capital(band.status)
  const said = need ? (hasName ? Math.min(NAME, cellsOf(name)) + 1 : 0) + cellsOf(asks) + (what ? 1 + cellsOf(what) : 0) : cellsOf(status)

  // --- the figures, the most needed first: the last ones go as the column gets narrow

  const figures: Figure[] = []
  const add = (key: string, text: string | false | undefined, color?: string) => void (text && figures.push({ key, text, color }))
  add('others', need && band.others)
  add('late', lateText(band.late), 'warning')
  add('failed', crew.failed > 0 && `${crew.failed} failed`, 'error')
  const { percent } = band.context
  const near = nearText(band.context)
  add('near', capital(near), 'error')
  add('done', crew.done > 0 && (band.status === 'all done' ? `${crew.done} helper${crew.done === 1 ? '' : 's'}` : `${crew.done} done`))
  add('five', crew.isOn && fiveHour?.outMs !== undefined && `5h limit ${Math.round(fiveHour.percent)}%, out in ${fmtEta(fiveHour.outMs)}`, 'warning')
  add('batch', last && `last batch ${fmtTime(last.wallMs)}`)
  add('cost', u.cost && fmtCost(u.cost))
  add('ctx', !near && percent !== undefined && `Context ${percent}%`)
  let room = s.bodyColumns - FIXED - said
  const cut = figures.findIndex(f => (room -= GAP + Math.ceil(cellsOf(f.text) * SMALL)) < 0)
  const kept = cut < 0 ? figures : figures.slice(0, cut)

  return (
    <Box flexDirection="row" alignItems="center" gap="sm">
      <Box key="band-words" flexDirection="row" alignItems="center" gap="md" flexGrow={1} flexShrink={1} width={0} minWidth={0}>
        <Box key="band-robot" flexShrink={0}>
          <Svg source={robotSvg(faceOf(state), who ? tintOf(who.color) : MAIN_TINT, !who)} alt={`${name}: ${word}`} width={22} height={20} />
        </Box>
        <Box key="band-now" flexDirection="row" alignItems="center" gap="xs" flexShrink={1} minWidth={0}>
          {!need && line(status, 'text')}
          {hasName && (
            <Box key="band-name" flexShrink={1} minWidth={0}>
              {line(name, 'warning')}
            </Box>
          )}
          {need && (
            <Box key="band-need" flexShrink={0}>
              {line(asks, 'warning')}
            </Box>
          )}
          {what && (
            <Box key="band-what" flexShrink={0}>
              <Text size="caption" color="inactive" wrap="truncate-end">
                {what}
              </Text>
            </Box>
          )}
        </Box>
        {kept.map(f => (
          <Box key={`band-${f.key}`} flexShrink={0}>
            <Text size="caption" color={f.color ?? 'inactive'} tabular wrap="truncate-end">
              {f.text}
            </Text>
          </Box>
        ))}
      </Box>
      <Button key="mc-open" label="Open" hotkey="o" onPress={acts.open} />
      <Button key="mc-hide" label="Hide" plain role="dismiss" onPress={acts.hide} />
    </Box>
  )
}
