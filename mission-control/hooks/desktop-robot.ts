// The Desktop's robots: vector art, drawn by its `Svg` element. The terminal
// draws no `Svg`; its robots are the characters in robots.ts.
//
// They stand still. Nothing that changes every second belongs in the picture:
// a new source is a new picture.
import type { State } from './robots'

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

export function robotSvg(face: Face, t: Tint, isMain: boolean): string {
  const arm = (d: string, x: number, y: number) =>
    `<path d="${d}" stroke="${t.dark}" stroke-width="4.6" stroke-linecap="round" fill="none"/><circle cx="${x}" cy="${y}" r="3.3" fill="${t.light}"/>`
  const top = isMain
    ? `<path d="M21.5 14L19.5 4.6l6.6 4L32 1.6l5.9 7 6.6-4L42.5 14z" fill="${GOLD}" stroke="#d9971a" stroke-width="1.2" stroke-linejoin="round"/><circle cx="32" cy="10" r="1.7" fill="#ff7a90"/><circle cx="25.6" cy="11" r="1.2" fill="#7fd0ff"/><circle cx="38.4" cy="11" r="1.2" fill="#7fd0ff"/>`
    : `<path d="M32 14V8.5" stroke="${t.dark}" stroke-width="2.4"/><circle cx="32" cy="6.4" r="3.2" fill="${face === 'wait' ? '#ffb224' : face === 'failed' ? '#ff8080' : '#ffe08a'}"/>`
  const laptop = `<rect x="21" y="44.5" width="22" height="13" rx="2" fill="#dfe4ee" stroke="#a9b2c6" stroke-width="1"/><circle cx="32" cy="51" r="1.9" fill="${t.base}"/><rect x="18" y="57" width="28" height="2.6" rx="1.3" fill="#b8c0d2"/>`
  const arms =
    face === 'work'
      ? arm('M20 46q-5 3-2.5 8.5', 18.5, 55) + arm('M44 46q5 3 2.5 8.5', 45.5, 55)
      : face === 'wait'
        ? arm('M20 46q-6 3-6 8', 14, 54.5) + arm('M44 46q8-3 9-11', 53.2, 33.5)
        : face === 'think'
          ? arm('M20 46q-6 3-6 8', 14, 54.5) + arm('M44 47q5 0 2-7.5', 45.2, 39)
          : arm('M20 46q-6 3-6 8', 14, 54.5) + arm('M44 46q6 3 6 8', 50, 54.5)
  return (
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 72 64">' +
    '<ellipse cx="32" cy="61.5" rx="15" ry="1.9" fill="#000" opacity=".13"/>' +
    `<rect x="22.5" y="55" width="7.5" height="5.5" rx="2.4" fill="${t.dark}"/><rect x="34" y="55" width="7.5" height="5.5" rx="2.4" fill="${t.dark}"/>` +
    `<rect x="20" y="40" width="24" height="17" rx="6.5" fill="${t.dark}"/><circle cx="32" cy="49" r="2.7" fill="${t.light}"/>` +
    // The laptop and the hands on it sit behind the head; hands held up go in front.
    (face === 'work' ? laptop + arms : '') +
    top +
    `<rect x="8.5" y="22" width="6" height="11" rx="3" fill="${t.dark}"/><rect x="49.5" y="22" width="6" height="11" rx="3" fill="${t.dark}"/>` +
    `<rect x="12.5" y="13" width="39" height="28" rx="11.5" fill="${t.base}"/>` +
    '<path d="M19 17.5q3-2 7-2h12q4 0 7 2" stroke="#fff" stroke-width="2.2" stroke-linecap="round" fill="none" opacity=".45"/>' +
    `<rect x="17.5" y="20" width="29" height="16" rx="7.5" fill="${VISOR}"/>` +
    eyes(face) +
    (face === 'work' ? '' : arms) +
    badge(face) +
    '</svg>'
  )
}
