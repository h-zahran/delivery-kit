import { expect, test } from 'claude-code/testing'

import { faceOf, MAIN_TINT, moverOf, robotSvg, tintOf } from './desktop-robot'
import type { Face } from './desktop-robot'
import { ROLES } from './roles'

const FACES: Face[] = ['work', 'think', 'wait', 'done', 'idle', 'failed']

test('robot: every face is a drawing of its own, small enough for the engine and with nothing that moves', async () => {
  const seen = new Set<string>()
  for (const face of FACES) {
    for (const isMain of [true, false]) {
      const svg = robotSvg(face, MAIN_TINT, isMain)
      expect(svg.startsWith('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 72 64">')).toBe(true)
      expect(svg.endsWith('</svg>')).toBe(true)
      expect(svg.length).toBeLessThan(8000)
      expect(svg).not.toMatch(/<style|<script|<animate|<set|class=|href|url\(/)
      seen.add(svg)
    }
  }
  expect(seen.size).toBe(FACES.length * 2)
})

const MOVING: Face[] = ['work', 'think', 'wait']

/** The moving picture as it is before its first change: what is hidden left out, and what only moves unwrapped. */
const atStart = (svg: string): string => {
  let out = ''
  let hidden = 0
  const open: ('hidden' | 'moves' | 'plain')[] = []
  for (const tag of svg.replace(/<style>.*?<\/style>|<set [^>]*\/>/g, '').match(/<[^>]*>/g) ?? []) {
    if (tag === '</g>') {
      const kind = open.pop()
      if (kind === 'hidden') hidden--
      if (kind === 'plain' && !hidden) out += tag
      continue
    }
    if (tag.startsWith('<g')) {
      const kind = tag.includes('visibility="hidden"') ? 'hidden' : tag.includes('class=') ? 'moves' : 'plain'
      open.push(kind)
      if (kind === 'hidden') hidden++
      if (kind !== 'plain') continue
    }
    if (!hidden) out += tag
  }
  return out
}

test('robot: at work, in thought and in need of you it can move, and it starts as the still picture', async () => {
  for (const face of MOVING) {
    for (const isMain of [true, false]) {
      const still = robotSvg(face, MAIN_TINT, isMain)
      const moving = robotSvg(face, MAIN_TINT, isMain, true)
      expect(moving).toContain('<set ')
      expect(atStart(moving)).toBe(still)
      expect(moving.length).toBeLessThan(8000)
      expect(moving).not.toMatch(/<script|<animate|href|url\(|@import|@font-face/)
      // Drawn again each second: the same words, or it would start over.
      expect(robotSvg(face, MAIN_TINT, isMain, true)).toBe(moving)
    }
  }
})

test('robot: over, at rest or failed, it has no motion to show', async () => {
  for (const face of FACES.filter(f => !MOVING.includes(f))) expect(robotSvg(face, MAIN_TINT, false, true)).toBe(robotSvg(face, MAIN_TINT, false))
})

test('robot: what moves is the head, the eyes and what the state is about: hands, dots or an arm', async () => {
  const parts = (face: Face) => [...robotSvg(face, MAIN_TINT, false, true).matchAll(/ id="(\w+)"/g)].map(m => m[1]).sort()
  expect(parts('work')).toEqual(['e1', 'e2', 'h1', 'h2', 'l1', 'l2', 'r1', 'r2'])
  expect(parts('think')).toEqual(['d0', 'd1', 'd2', 'e1', 'e2', 'h1', 'h2'])
  expect(parts('wait')).toEqual(['e1', 'e2', 'h1', 'h2', 'w1', 'w2'])
})

// In Chrome a chain through two elements stops after a turn, and a `<set>` of a
// transform does nothing: each part waits on its own end and only shows or hides.
test('robot: each part that moves goes on by itself, on a beat slow enough for the machine to rest', async () => {
  for (const face of MOVING) {
    const sets = robotSvg(face, MAIN_TINT, false, true).match(/<set [^>]*\/>/g) ?? []
    const ids = sets.map(s => /id="(\w+)"/.exec(s)?.[1])
    expect(new Set(ids).size).toBe(sets.length)
    sets.forEach((s, i) => {
      const m = /attributeName="visibility" to="(?:hidden|visible)" begin="([\d.]+)s;(\w+)\.end\+([\d.]+)s" dur="([\d.]+)s"/.exec(s)
      expect(m?.[2]).toBe(ids[i])
      expect(Number(m?.[1])).toBeGreaterThan(0)
      // What it is at rest and what it is moved, one turn: never faster than two and a half times in two seconds.
      expect(Number(m?.[3]) + Number(m?.[4])).toBeGreaterThanOrEqual(0.8)
    })
  }
})

// A second guard, in the picture itself: the first is the drawing's (motion.test.tsx).
test('robot: the moving picture stands still by itself on a system that asks for less motion', async () => {
  for (const face of MOVING) {
    const svg = robotSvg(face, MAIN_TINT, false, true)
    expect(svg).toContain('@media (prefers-reduced-motion:reduce)')
    // What shows at rest is held in sight, and its moved twin out of it.
    for (const [, name, rest] of svg.matchAll(/class="(\w+)"([^>]*)>/g))
      expect(svg).toContain(`.${name}{visibility:${rest?.includes('visibility="hidden"') ? 'hidden' : 'inherit'}!important}`)
    const open: string[] = []
    for (const tag of svg.match(/<[^>]*>/g) ?? []) {
      if (tag === '</g>') open.pop()
      else if (tag.startsWith('<g')) open.push(tag)
      else if (tag.startsWith('<set')) expect(open.at(-1)).toContain('class=')
    }
  }
})

const need = (owner: string, since: number) => ({ owner, name: owner, since })

test('mover: one robot moves: who needs you, else main at work, else the first helper at work', async () => {
  const crew = [
    { id: 'a', state: 'work' as const },
    { id: 'b', state: 'wait' as const },
  ]
  expect(moverOf([need('b', 1)], 'work', crew)).toBe('b')
  expect(moverOf([need('main', 1), need('b', 2)], 'wait', crew)).toBe('main')
  expect(moverOf([], 'work', crew)).toBe('main')
  expect(moverOf([], 'think', crew)).toBe('main')
  expect(moverOf([], 'idle', crew)).toBe('a')
  expect(moverOf([], 'idle', [{ id: 'c', state: 'done' }, { id: 'd', state: 'think' }])).toBe('d')
})

test('mover: nobody moves when nothing is at work, and never one that is not drawn', async () => {
  expect(moverOf([], 'idle', [])).toBeUndefined()
  expect(moverOf([], 'done', [{ id: 'a', state: 'idle' }, { id: 'b', state: 'failed' }])).toBeUndefined()
  // Behind "Show more": the longest wait that is in sight.
  expect(moverOf([need('far', 1), need('near', 2)], 'idle', [{ id: 'near', state: 'wait' }])).toBe('near')
  expect(moverOf([need('far', 1)], 'work', [])).toBe('main')
})

test('robot: only main wears the crown', async () => {
  const crown = /#ffc94d/
  for (const face of FACES) {
    expect(robotSvg(face, MAIN_TINT, true)).toMatch(crown)
    expect(robotSvg(face, MAIN_TINT, false)).not.toMatch(crown)
  }
})

test('robot: each state has its face; a mood never puts on the badge of a failure or of a rest', async () => {
  expect(FACES.map(faceOf)).toEqual(FACES)
  expect(faceOf('nervous')).toBe('wait')
  expect(faceOf('ouch')).toBe('work')
  expect(faceOf('tired')).toBe('work')
})

test("robot: its tint comes from the helper's own color, darker and lighter", async () => {
  expect(tintOf('#4fd6e8')).toEqual({ base: '#4fd6e8', dark: '#3c9cac', light: '#b9eff6' })
  expect(tintOf('#000000').dark).toBe('#05060a')
  expect(tintOf('#ffffff').light).toBe('#ffffff')
  for (const role of ROLES) for (const shade of role.shades) expect(tintOf(shade).base).toBe(shade)
})

test('robot: a stored color that is no color never reaches the drawing', async () => {
  const bad = ['', 'red', '#fff', '#12345g', '"/><script>x</script>', '#4fd6e8"/>']
  for (const color of bad) expect(robotSvg('work', tintOf(color), false)).toBe(robotSvg('work', tintOf('#a9b1d6'), false))
})
