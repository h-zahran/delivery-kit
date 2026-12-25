// What a helper does now, in the engine's own word. `status` keeps the life of
// a run, and the sounds, the toasts, the asks and the batches follow it. `held`
// is what the engine's list last said of a helper that is not at work: every
// drawing reads the two through `shownOf`, so no two places tell two states.
// Pure: no engine, no clock.

import type { Held, RunStatus } from '../types'

export type Shown = RunStatus | Held

type RunLike = { status: RunStatus; held?: Held; forked?: boolean }

/** The list's word for a helper that is not at work; undefined for any other. A fork's idle is its end. */
export function heldOf(a: { forked?: boolean }, listed: string | undefined): Held | undefined {
  if (listed === 'pending' || listed === 'waiting') return listed
  return listed === 'idle' && !a.forked ? 'idle' : undefined
}

/**
 * The state every drawing shows. A turn that ended well is no end while the
 * engine still holds the helper: it waits, or rests, and may go on.
 */
export function shownOf(a: RunLike): Shown {
  return a.status === 'failed' ? 'failed' : (a.held ?? a.status)
}

/** Not over: at work, held or resting. */
export const isOpen = (a: RunLike): boolean => !/^(done|failed)$/.test(shownOf(a))

/** The words for a helper that is not at work, none for the rest. */
export const HELD_WORD: Partial<Record<Shown, string>> = { waiting: 'waiting', pending: 'not started', idle: 'idle' }

const ORDER = ['running', 'waiting', 'pending', 'idle'] as const

/** `2 working · 1 waiting · 1 idle`: the open helpers by state; '' when none is open. */
export function crewWords(states: readonly string[], noun = false): string {
  const parts = ORDER.flatMap(s => {
    const n = states.filter(x => x === s).length
    return n ? [{ n, word: HELD_WORD[s] ?? 'working' }] : []
  })
  return parts.map(({ n, word }, i) => `${n}${noun && i === 0 ? ` helper${n === 1 ? '' : 's'}` : ''} ${word}`).join(' · ')
}
