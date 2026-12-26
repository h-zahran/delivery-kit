// Who may see motion, and what says so. Three things can stop it: the mod's own
// Motion option, Claude Code's "Reduce motion" setting, and what a Client reads
// from the surface it is drawn on (robot-clip.ts posts it): the setting where it
// is unset, so the computer's or the app's own, and whether the window has the focus.

import type { Told } from '../types'

/** What a Client posted, or undefined for anything else. A part it does not know stays out. */
export function toldOf(data: unknown): Told | undefined {
  if (typeof data !== 'object' || data === null) return undefined
  const { turn, isReduced, isFocused } = data as Record<string, unknown>
  if (typeof turn !== 'string' || !turn) return undefined
  return { turn, ...(typeof isReduced === 'boolean' ? { isReduced } : {}), ...(typeof isFocused === 'boolean' ? { isFocused } : {}) }
}

// `turn` is the pane's present life on that surface: a word from an earlier one is no answer.

/** The desktop's rule: still until it is clear that nobody asked for less, and that somebody looks. */
export const mayMove = (isOff: boolean, told: Told | undefined, turn: string): boolean =>
  !isOff && told?.turn === turn && told.isReduced === false && told.isFocused === true

/** The terminal's rule: what always moved there goes on until a clear word stops it. */
export const mustRest = (isOff: boolean, told: Told | undefined, turn: string): boolean => isOff || (told?.turn === turn && told.isReduced === true)
