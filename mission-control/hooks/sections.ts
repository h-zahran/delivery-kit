// Which folded parts of the pane are open, as `view.sections` keeps it: the name of
// each part that a person opened, and `-name` for one that opens by itself and that
// they closed. A part with neither is as it is by itself.

const closed = (id: string): string => `-${id}`

/** Requests while one is open, messages while a helper works; every other part waits for a press. */
const OPENS_ITSELF: readonly string[] = ['asks', 'messages']

/** Whether a part shows its lines. `isDue`: it has what opens it by itself. */
export const isOpenIn = (sections: readonly string[], id: string, isDue = false): boolean =>
  sections.includes(id) || (isDue && OPENS_ITSELF.includes(id) && !sections.includes(closed(id)))

/** The list after a press on a part that showed as open, or as folded. */
export function pressed(sections: readonly string[], id: string, wasOpen: boolean): string[] {
  const rest = sections.filter(x => x !== id && x !== closed(id))
  if (!wasOpen) return [...rest, id]
  return OPENS_ITSELF.includes(id) ? [...rest, closed(id)] : rest
}
