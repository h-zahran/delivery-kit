// Surface module (Client) for mission-control: plays a Clip (anim.ts) on the
// drawing thread with its own frame clock. Handed a `turn`, it also tells the mod
// what only a Client can read: whether less motion is asked for on this surface,
// and whether the window has the focus. A clip with no frames is one that only tells.
//
// Self-contained on purpose: only a type import (erased), no runtime import,
// no `h`/`Fragment`/JSX (d.ts 14757-14764), no `$` (d.ts 1554). Its local
// state survives the plugin's redraws while the Client key stays (d.ts 1510).

import type { ClientModule } from 'claude-code'

type Clip = { frames: string[][]; colors: string[][]; seq: number[]; ms: number; k0: number; still: number }
type Props = Clip & {
  /** Stand still whatever the surface says. */
  isStill?: boolean
  /** The pane's present life: goes back with each word, so an old one is known. */
  turn?: string
}
type S = { k: number; isStill: boolean; told?: string }

const RobotClip: ClientModule<Props, S> = (clip, surface) => {
  const { Box, Text } = surface.elements

  // Only a clear yes stops the clip: Claude Code 2.1.311 does not say what the
  // person asked for (the value is undefined there), and its robots keep moving.
  // The clock below holds the props of the first drawing, so it reads the state.
  const isStill = () => surface.isMotionReduced === true || surface.state?.isStill === true

  // Each once per change, so neither is a render loop.
  const before = surface.state
  const told = clip.turn === undefined ? undefined : `${clip.turn} ${surface.isMotionReduced} ${surface.isWindowFocused}`
  if (before === undefined || before.isStill !== (clip.isStill === true) || before.told !== told) {
    surface.setState({ k: before?.k ?? 0, isStill: clip.isStill === true, ...(told === undefined ? {} : { told }) })
    // Undefined on 2.1.311, for both: null then says that it is not known.
    if (told !== undefined && before?.told !== told) surface.post({ turn: clip.turn!, isReduced: surface.isMotionReduced ?? null, isFocused: surface.isWindowFocused ?? null })
  }

  // Start the clock once, while state is still undefined (d.ts 1586-1591).
  // Each fire is a "tick" event, so a setState per fire is no render loop (d.ts 1571-1573).
  if (before === undefined) {
    if ((clip.seq?.length ?? 0) > 1) {
      // The clock runs on while the clip stands still, so a tick then changes nothing: no redraw, and k waits.
      surface.every(clip.ms > 0 ? clip.ms : 200, () => {
        const now = surface.state
        if (now && !isStill()) surface.setState({ ...now, k: now.k + 1 })
      })
    }
  }

  // New props (state changed: work -> done) arrive here with k kept (d.ts 1524-1525);
  // indexing modulo the new length is enough, no reset needed.
  const n = clip.seq?.length ?? 0
  const k = (surface.state?.k ?? 0) + (clip.k0 ?? 0)
  const i = isStill() ? (clip.still ?? 0) : n ? (clip.seq[k % n] ?? 0) : 0
  const lines = clip.frames?.[i] ?? []
  const colors = clip.colors?.[i] ?? []

  // Never throw: a throw unmounts the instance until an invalidate (d.ts 1441, 4042-4043).
  if (lines.length === 0) return Text({ children: ' ' })
  return Box({
    flexDirection: 'column',
    children: lines.map((line, j) => Text({ color: colors[j], children: line })),
  })
}

export default RobotClip
