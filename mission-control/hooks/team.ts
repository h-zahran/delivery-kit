// The `/team:status` of the team plugin, which a Button puts in the message box:
// when there is something to put, and what is said when it could not. Pure: the
// file, the list of commands and the box are read in register.tsx.
import type { CommandInfo } from 'claude-code'

/** The setup below the session's folder; the team plugin reads the one of the repository. */
export const TEAM_PATH = ['.delivery-kit.json'] as const

/** One team is some 200 bytes; a file over this is no setup. */
export const TEAM_BYTES = 64 * 1024

export const TEAM_STATUS = '/team:status'

// The app has five seconds to say what the box holds; after that the engine
// answers for it that the box is empty. An empty answer this late may be that one.
export const LATE_MS = 2000

/** What a toast says. Each leaves the next step to the person. */
export const TEAM_SAYS = {
  occupied: `Your draft is unchanged. Clear the message box to insert ${TEAM_STATUS}.`,
  check: `Check the message box. If ${TEAM_STATUS} is missing, type it there.`,
  beside: `Check the message box before you send it: ${TEAM_STATUS} may stand beside other text.`,
} as const

const isRecord = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v)

/** Whether `text` sets up a team. Whether that setup is a good one is the team plugin's to say. */
export function hasTeam(text: string): boolean {
  // Asked again after the read: 2.1.311 reads a whole file, whatever length it is asked for.
  if (text.length > TEAM_BYTES) return false
  try {
    const setup: unknown = JSON.parse(text)
    return isRecord(setup) && isRecord(setup.team) && isRecord(setup.team.teams) && Object.keys(setup.team.teams).length > 0
  } catch {
    return false
  }
}

/** The plugin's own command: a project can have one of the same name, `.claude/commands/team/status.md`. */
export const isTeamStatus = (c: Pick<CommandInfo, 'name' | 'source' | 'plugin'>): boolean => c.source === 'plugin' && c.plugin === 'team' && `/${c.name}` === TEAM_STATUS
