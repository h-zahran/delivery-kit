// The card a pipeline run leaves in `.delivery-kit/cards/pipeline.json`, taken
// as data: only the fields its contract names ("The run's card" in the
// pipeline's docs/configuration.md), each checked, no text without an end.
// Pure: no engine, no clock. The file is found and read in register.tsx.
import type { PipeCard } from '../types'
import { cleanName } from './plugins'

/** The parts of the card's path below the session's folder. */
export const CARD_PATH = ['.delivery-kit', 'cards', 'pipeline.json'] as const

/** A real card is some 300 bytes; a file over this is not one. */
export const CARD_BYTES = 16 * 1024

const FEATURE_CHARS = 80
const LABEL_CHARS = 40
// Twenty phases today. A count over this is no count of phases or questions.
const COUNT_MAX = 99
const AT = /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/
const STATES = ['recorded', 'at-gate', 'blocked', 'stopped', 'done', 'abandoned'] as const
const GATES = ['clarify', 'implementer', 'review', 'commit', 'push', 'release']

const wordOf = (v: unknown, max: number): string => (typeof v === 'string' ? [...cleanName(v)].slice(0, max).join('') : '')
const countOf = (v: unknown): number | undefined => (typeof v === 'number' && Number.isInteger(v) && v >= 0 && v <= COUNT_MAX ? v : undefined)

/** The card in `text`; undefined where that is none, or one with nothing to show. */
export function parseCard(text: string): PipeCard | undefined {
  // Asked again after the read: 2.1.311 reads a whole file, whatever length it is asked for.
  if (text.length > CARD_BYTES) return undefined
  let raw: unknown
  try {
    raw = JSON.parse(text)
  } catch {
    return undefined
  }
  if (typeof raw !== 'object' || raw === null) return undefined
  const c = raw as Record<string, unknown>
  if (c.v !== 1) return undefined
  const feature = wordOf(c.feature, FEATURE_CHARS)
  const label = wordOf(c.label, LABEL_CHARS)
  const at = typeof c.at === 'string' && AT.test(c.at) ? Date.parse(c.at) : Number.NaN
  if (!feature || !label || Number.isNaN(at)) return undefined
  const session = typeof c.session === 'string' && c.session ? c.session : undefined
  const position = countOf(c.position)
  const total = countOf(c.total)
  const state = STATES.find(s => s === c.state)
  const pending = countOf(c.pending)
  return {
    ...(session ? { session } : {}),
    feature,
    at,
    label,
    ...(position !== undefined && total && position <= total ? { position, total } : {}),
    ...(state ? { state } : {}),
    ...(typeof c.gate === 'string' && GATES.includes(c.gate) ? { isUnanswered: true as const } : {}),
    ...(pending === undefined ? {} : { pending }),
  }
}
