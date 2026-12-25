// cost.ts — dollars as the pane shows them. Pure: no imports, no Node APIs.

/**
 * What the engine says a session or a helper has cost so far: a running total
 * that `/clear` starts over, and its own estimate at list prices, never the bill.
 */
export type Cost = {
  usd: number
  /** It includes a model with no known price, counted at another model's rates. */
  isGuess?: true
}

/** The engine's cost record as a Cost; undefined when it gave none. */
export const costFrom = (c: { usd: number; hasUnknownPrice?: boolean } | undefined): Cost | undefined =>
  c === undefined ? undefined : c.hasUnknownPrice ? { usd: c.usd, isGuess: true } : { usd: c.usd }

/** `~$1.20`: about that much. `~$1.20?`: a guess. `$0.00`: nothing was spent, which is no estimate. */
export const fmtCost = (c: Cost): string => {
  if (c.usd === 0 && !c.isGuess) return '$0.00'
  return `~$${c.usd < 10 ? c.usd.toFixed(2) : c.usd.toFixed(1)}${c.isGuess ? '?' : ''}`
}

/** The sum, or undefined when a part is unknown: a total that leaves one out would look whole. */
export const addCosts = (parts: readonly (Cost | undefined)[]): Cost | undefined => {
  let usd = 0
  let isGuess = false
  for (const p of parts) {
    if (p === undefined) return undefined
    usd += p.usd
    isGuess ||= p.isGuess === true
  }
  return isGuess ? { usd, isGuess } : { usd }
}

export const sameCost = (a: Cost | undefined, b: Cost | undefined): boolean =>
  a === undefined || b === undefined ? a === b : Math.abs(a.usd - b.usd) < 0.005 && a.isGuess === b.isGuess
