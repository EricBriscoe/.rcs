// How long each tab's agent has been on its turn. Rex only keeps when an agent
// last reported, so a turn's start comes from watching it begin.

import type { Turn } from '../types'

/** `report` is what `tabs.lua times=true` prints; `old` is null when watching begins. */
export function follow(old: Record<string, Turn> | null, report: string): Record<string, Turn> {
  const turns = [...report.matchAll(/^(block:\S+) (working|stopped) (\d+)$/gm)].map(([, block = '', state, seconds]): [string, Turn] => {
    const at = Number(seconds) * 1000
    const was = old?.[block]
    if (state === 'working') return [block, was?.isWorking ? was : { isWorking: true, since: at, isExact: old !== null, last: was?.last }]
    const last = was?.isWorking ? { ms: at - was.since, isExact: was.isExact } : was?.last
    return [block, { isWorking: false, since: at, isExact: true, last }]
  })
  return Object.fromEntries(turns)
}

/** The turn to show for a task: the longest one still going, or else the last to stop. */
export function turnOf(turns: Record<string, Turn> | null, tabs: string): Turn | undefined {
  const own = (tabs.match(/block:[\w-]+/g) ?? []).flatMap(block => turns?.[block] ?? []).sort((a, b) => a.since - b.since)
  return own.find(turn => turn.isWorking) ?? own.at(-1)
}

export function short(ms: number, isExact: boolean) {
  const minutes = Math.floor(ms / 60_000)
  const time = minutes < 1 ? '<1m'
    : minutes < 60 ? `${minutes}m`
    : minutes < 2880 ? `${Math.floor(minutes / 60)}h`
    : `${Math.floor(minutes / 1440)}d`
  return isExact || minutes < 1 ? time : `over ${time}`
}
