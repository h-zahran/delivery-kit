// The Desktop's robots: vector art, drawn by its `Svg` element. The terminal
// draws no `Svg`; its robots are the characters in robots.ts.
//
// One of them may move (moverOf), by the picture's own means. Nothing that
// changes every second belongs in the picture: a new source is a new picture,
// and one that moves would start over.
import type { State } from './robots'
import type { Need } from './selectors'

/** What a robot can show. A mood has no face of its own: a badge for it would say something false of the work. */
export type Face = 'work' | 'think' | 'wait' | 'done' | 'idle' | 'failed'
export type Tint = { base: string; dark: string; light: string }

const FACE: Record<State, Face> = {
  work: 'work',
  think: 'think',
  wait: 'wait',
  done: 'done',
  idle: 'idle',
  failed: 'failed',
  nervous: 'wait',
  ouch: 'work',
  tired: 'work',
}
export const faceOf = (state: State): Face => FACE[state]

// Work, a thought and a wait for you go on; the rest is over.
const canMove = (face: Face): boolean => face === 'work' || face === 'think' || face === 'wait'

/**
 * Whose robot may move: one, so the eye has one place to go and the machine one
 * picture to draw again. Who has waited for you longest, else main at work, else
 * the first helper at work. `drawn` is the helpers in sight, in their order;
 * main's robot always is.
 */
export function moverOf(needs: readonly Need[], main: State, drawn: readonly { id: string; state: State }[]): string | undefined {
  const asker = needs.find(n => n.owner === 'main' || drawn.some(d => d.id === n.owner))
  if (asker) return asker.owner
  return canMove(faceOf(main)) ? 'main' : drawn.find(d => canMove(faceOf(d.state)))?.id
}

export const MAIN_TINT: Tint = { base: '#a98bf5', dark: '#7c5fd0', light: '#d3c3ff' }

// A color read back from the session's state goes into markup: only `#rrggbb` does.
const HEX = /^#[0-9a-f]{6}$/i
const PLAIN = '#a9b1d6'

const mix = (from: string, to: string, part: number): string =>
  '#' +
  [1, 3, 5]
    .map(i => {
      const a = parseInt(from.slice(i, i + 2), 16)
      const b = parseInt(to.slice(i, i + 2), 16)
      return Math.round(a + (b - a) * part).toString(16).padStart(2, '0')
    })
    .join('')

/** A helper's robot in its own color, the one the terminal gives it. */
export function tintOf(color: string): Tint {
  const base = HEX.test(color) ? color : PLAIN
  return { base, dark: mix(base, '#101420', 0.3), light: mix(base, '#ffffff', 0.6) }
}

const VISOR = '#1c2236'
const GLOW = '#8ff3ff'
const GOLD = '#ffc94d'

const eyes = (face: Face): string => {
  const E = `fill="${GLOW}"`
  if (face === 'done') return `<path d="M23.5 29.5q3-5 6 0M34.5 29.5q3-5 6 0" fill="none" stroke="${GLOW}" stroke-width="2.4" stroke-linecap="round"/>`
  if (face === 'idle') return `<path d="M23.5 28.5h6M34.5 28.5h6" stroke="${GLOW}" stroke-width="2.2" stroke-linecap="round" opacity=".75"/>`
  if (face === 'failed') return `<path d="M24 25.5l5 5m0-5l-5 5M35 25.5l5 5m0-5l-5 5" stroke="#ff9c9c" stroke-width="2.2" stroke-linecap="round"/>`
  if (face === 'think') return `<rect x="26" y="22.6" width="4.6" height="6" rx="2.3" ${E}/><rect x="37" y="22.6" width="4.6" height="6" rx="2.3" ${E}/>`
  if (face === 'wait') return `<circle cx="26.5" cy="27.5" r="3.7" ${E}/><circle cx="37.5" cy="27.5" r="3.7" ${E}/><circle cx="27.6" cy="26.4" r="1.2" fill="#fff"/><circle cx="38.6" cy="26.4" r="1.2" fill="#fff"/>`
  return `<rect x="24.2" y="25" width="4.6" height="6" rx="2.3" ${E}/><rect x="35.2" y="25" width="4.6" height="6" rx="2.3" ${E}/>`
}

const badge = (face: Face): string => {
  if (face === 'wait') return `<g><circle cx="61" cy="11" r="8.5" fill="#f5a524"/><path d="M61 6.2v5.6" stroke="#fff" stroke-width="2.8" stroke-linecap="round"/><circle cx="61" cy="15.6" r="1.6" fill="#fff"/></g>`
  if (face === 'done') return `<g><circle cx="61" cy="11" r="8.5" fill="#35b36b"/><path d="M57 11.2l2.9 2.9 5.2-5.6" fill="none" stroke="#fff" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"/></g>`
  if (face === 'failed') return `<g><circle cx="61" cy="11" r="8.5" fill="#e5534b"/><path d="M58 8l6 6m0-6l-6 6" stroke="#fff" stroke-width="2.6" stroke-linecap="round"/></g>`
  if (face === 'think') return `<g fill="#8b93ab"><circle cx="55" cy="10" r="2.6"/><circle cx="62" cy="10" r="2.6"/><circle cx="69" cy="10" r="2.6"/></g>`
  if (face === 'idle') return `<g fill="none" stroke="#8b93ab" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M54 13h5l-5 6h5"/><path d="M63 4h6l-6 7h6"/></g>`
  return ''
}

// --- motion: a few poses, each held for a beat or more
//
// Measured in Chrome: a CSS animation of the same poses costs two to three times
// this, a smooth one ten times. With `<set>` alone the picture rests between two
// changes. Two things do not work there: a `<set>` of a transform, and a chain
// that goes from one element to another and back. So a part that goes somewhere is
// drawn twice, each drawing shows or hides, and each waits on its own end.

const BEAT = 0.4

// For a system that asks for less motion: what stands is shown, what moves is not.
// The app's own setting cannot be seen from in here; the pane asks for it.
const GUARD = '<style>@media (prefers-reduced-motion:reduce){.a{visibility:inherit!important}.b{visibility:hidden!important}}</style>'

type Turn = {
  /** Seconds before the first change, then between one and the next. */
  first?: number
  rest: number
  lasts: number
}

const set = (id: string, to: 'hidden' | 'visible', { rest, lasts, first = rest }: Turn): string =>
  `<set attributeName="visibility" to="${to}" begin="${+first.toFixed(1)}s;${id}.end+${+rest.toFixed(1)}s" dur="${+lasts.toFixed(1)}s" id="${id}"/>`
const hides = (id: string, part: string, turn: Turn): string => `<g class="a">${part}${set(id, 'hidden', turn)}</g>`
const shows = (id: string, part: string, turn: Turn): string => `<g class="b" visibility="hidden">${part}${set(id, 'visible', turn)}</g>`
const twoPoses = (id: string, stands: string, goes: string, turn: Turn): string => hides(`${id}1`, stands, turn) + shows(`${id}2`, goes, turn)
const at = (transform: string, part: string): string => `<g transform="${transform}">${part}</g>`

/** With `moves`, a picture that begins as the still one and goes on by itself. A face with nothing to show for it stays as it is. */
export function robotSvg(face: Face, t: Tint, isMain: boolean, moves = false): string {
  const isMoving = moves && canMove(face)
  const arm = (d: string, x: number, y: number) =>
    `<path d="${d}" stroke="${t.dark}" stroke-width="4.6" stroke-linecap="round" fill="none"/><circle cx="${x}" cy="${y}" r="3.3" fill="${t.light}"/>`
  const top = isMain
    ? `<path d="M21.5 14L19.5 4.6l6.6 4L32 1.6l5.9 7 6.6-4L42.5 14z" fill="${GOLD}" stroke="#d9971a" stroke-width="1.2" stroke-linejoin="round"/><circle cx="32" cy="10" r="1.7" fill="#ff7a90"/><circle cx="25.6" cy="11" r="1.2" fill="#7fd0ff"/><circle cx="38.4" cy="11" r="1.2" fill="#7fd0ff"/>`
    : `<path d="M32 14V8.5" stroke="${t.dark}" stroke-width="2.4"/><circle cx="32" cy="6.4" r="3.2" fill="${face === 'wait' ? '#ffb224' : face === 'failed' ? '#ff8080' : '#ffe08a'}"/>`
  const laptop = `<rect x="21" y="44.5" width="22" height="13" rx="2" fill="#dfe4ee" stroke="#a9b2c6" stroke-width="1"/><circle cx="32" cy="51" r="1.9" fill="${t.base}"/><rect x="18" y="57" width="28" height="2.6" rx="1.3" fill="#b8c0d2"/>`
  // At work a hand taps, then the other, then neither. One that waits for you waves.
  const tap = (id: string, hand: string, first: number) => (isMoving ? twoPoses(id, hand, at('translate(0 -2.4)', hand), { first, rest: 2 * BEAT, lasts: BEAT }) : hand)
  const wave = (hand: string) => (isMoving ? twoPoses('w', hand, at('rotate(16 44 46)', hand), { rest: BEAT, lasts: BEAT }) : hand)
  const arms =
    face === 'work'
      ? tap('l', arm('M20 46q-5 3-2.5 8.5', 18.5, 55), BEAT) + tap('r', arm('M44 46q5 3 2.5 8.5', 45.5, 55), 2 * BEAT)
      : face === 'wait'
        ? arm('M20 46q-6 3-6 8', 14, 54.5) + wave(arm('M44 46q8-3 9-11', 53.2, 33.5))
        : face === 'think'
          ? arm('M20 46q-6 3-6 8', 14, 54.5) + arm('M44 47q5 0 2-7.5', 45.2, 39)
          : arm('M20 46q-6 3-6 8', 14, 54.5) + arm('M44 46q6 3 6 8', 50, 54.5)
  const head = (look: string) =>
    top +
    `<rect x="8.5" y="22" width="6" height="11" rx="3" fill="${t.dark}"/><rect x="49.5" y="22" width="6" height="11" rx="3" fill="${t.dark}"/>` +
    `<rect x="12.5" y="13" width="39" height="28" rx="11.5" fill="${t.base}"/>` +
    '<path d="M19 17.5q3-2 7-2h12q4 0 7 2" stroke="#fff" stroke-width="2.2" stroke-linecap="round" fill="none" opacity=".45"/>' +
    `<rect x="17.5" y="20" width="29" height="16" rx="7.5" fill="${VISOR}"/>` +
    look
  const blink = (id: string) => hides(id, eyes(face), { rest: 3.8, lasts: 0.2 })
  // The dots of a thought light up one after the other.
  const lights = isMoving && face === 'think' ? [55, 62, 69].map((x, i) => shows(`d${i}`, `<circle cx="${x}" cy="10" r="3.2" fill="${t.base}"/>`, { first: (i + 1) * BEAT, rest: 2 * BEAT, lasts: BEAT })).join('') : ''
  return (
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 72 64">' +
    (isMoving ? GUARD : '') +
    '<ellipse cx="32" cy="61.5" rx="15" ry="1.9" fill="#000" opacity=".13"/>' +
    `<rect x="22.5" y="55" width="7.5" height="5.5" rx="2.4" fill="${t.dark}"/><rect x="34" y="55" width="7.5" height="5.5" rx="2.4" fill="${t.dark}"/>` +
    `<rect x="20" y="40" width="24" height="17" rx="6.5" fill="${t.dark}"/><circle cx="32" cy="49" r="2.7" fill="${t.light}"/>` +
    // The laptop and the hands on it sit behind the head; hands held up go in front.
    (face === 'work' ? laptop + arms : '') +
    (isMoving ? twoPoses('h', head(blink('e1')), at('translate(0 -1)', head(blink('e2'))), { rest: 3 * BEAT, lasts: 3 * BEAT }) : head(eyes(face))) +
    (face === 'work' ? '' : arms) +
    badge(face) +
    lights +
    '</svg>'
  )
}
