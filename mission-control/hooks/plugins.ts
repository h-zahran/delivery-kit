// Whose a skill or a helper is, only ever in the engine's own words.
// No engine, no clock: everything they need comes in as arguments.
import type { SkillRun } from '../types'
import { cellsOf, cutCells } from './fit'

const PLUGIN_CELLS = 30

/** A name its maker wrote, without the control and hidden signs a drawing must not take. */
export const cleanName = (s: string): string => s.replace(/\p{C}/gu, '').trim()

/**
 * The plugin a helper's type comes from. The engine writes `kitty@shop` for a
 * plugin's; `engine`, `user` and `project` are its words for its own types and
 * for the files of a person or a project (measured on 2.1.311 and 2.1.358).
 */
export function pluginOf(provider: { plugin: string } | undefined): string | undefined {
  const id = provider?.plugin ?? ''
  return cleanName(id.slice(0, Math.max(0, id.lastIndexOf('@')))) || undefined
}

/** `groomer` for `kitty:groomer` of the plugin kitty; a prefix that is not its plugin's name stays. */
export const bareName = (name: string, plugin: string | undefined): string =>
  plugin && name.startsWith(`${plugin}:`) ? name.slice(plugin.length + 1) || name : name

/** A skill by its full name, and the plugin the engine gave with it. */
export const skillRun = (name: string, plugin: string | undefined): SkillRun => ({ label: bareName(cleanName(name), plugin), ...(plugin ? { plugin } : {}) })

/** `from kitty`. */
export const fromPlugin = (plugin: string): string => `from ${cellsOf(plugin) > PLUGIN_CELLS ? `${cutCells(plugin, PLUGIN_CELLS - 1)}…` : plugin}`

/** What a call ran, then whose it is: a narrow place cuts the plugin first. */
export const callLabel = (r: SkillRun): string => (r.plugin ? `${r.label} · ${fromPlugin(r.plugin)}` : r.label)
