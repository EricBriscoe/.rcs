// When each ledger row last changed, and when the user last checked in. The
// ledger holds no times, so these come from watching it.

import type { History, Row } from '../types'

/** Away this long, the next check-in starts a new visit. */
export const AWAY_MS = 3_600_000

const hashOf = (text: string) =>
  Array.from(text).reduce((hash, one) => (hash * 31 + (one.codePointAt(0) ?? 0)) | 0, 0)

/** `texts` is the ledger's rows as they stand, `at` when it was written. */
export function track(old: History | undefined, texts: Record<string, string>, at: number, now: number): History {
  const history = old ?? { begun: now, rows: {}, lastCheckIn: now, visitBefore: now }
  const rows = Object.entries(texts).map(([key, text]): [string, Row] => {
    const hash = hashOf(text)
    const row = history.rows[key]
    if (row?.hash === hash) return [key, row]
    const changed = old === undefined ? now : at
    return [key, { hash, since: row?.since ?? changed, changed }]
  })
  return { ...history, rows: Object.fromEntries(rows) }
}

export function checkIn(history: History, now: number): History {
  return { ...history, lastCheckIn: now, visitBefore: lastVisit(history, now) }
}

/** The check-in that "since you were last here" counts from. */
export const lastVisit = (history: History, now: number) =>
  now - history.lastCheckIn >= AWAY_MS ? history.lastCheckIn : history.visitBefore

export const newsOf = (row: Row | undefined, visit: number) =>
  row === undefined ? undefined
  : row.since > visit ? 'new'
  : row.changed > visit ? 'changed'
  : undefined

export function ago(ms: number) {
  const minutes = Math.max(0, Math.floor(ms / 60_000))
  return minutes < 1 ? 'under a minute'
    : minutes < 60 ? `${minutes} min`
    : minutes < 2880 ? `${Math.floor(minutes / 60)} h`
    : `${Math.floor(minutes / 1440)} days`
}

/** What the orchestrator reads once the user is back after a gap. */
export function briefing(history: History, now: number) {
  const visit = lastVisit(history, now)
  const list = (word: 'new' | 'changed') =>
    Object.entries(history.rows).filter(([, row]) => newsOf(row, visit) === word).map(([key]) => key)
  const parts = (['new', 'changed'] as const).flatMap(word => {
    const keys = list(word)
    return keys.length > 0 ? [`${word}: ${keys.join(', ')}`] : []
  })
  return `The user is back; they last checked in ${ago(now - visit)} ago. Ledger rows since then: ${parts.join('; ') || 'none changed'}. Catch them up briefly on what matters.`
}
