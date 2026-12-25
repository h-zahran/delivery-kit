import { expect, test } from 'claude-code/testing'

import { faceOf, MAIN_TINT, robotSvg, tintOf } from './desktop-robot'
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
      expect(svg).not.toMatch(/<style|<script|<animate|class=|href|url\(/)
      seen.add(svg)
    }
  }
  expect(seen.size).toBe(FACES.length * 2)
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
