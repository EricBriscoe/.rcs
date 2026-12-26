// When each ledger row last changed, and when the user last checked in. The
// ledger holds no times, so these come from watching it.

import type { History, Row } from '../types'

/** Away this long, the next check-in starts a new visit. */
export const AWAY_MS = 3_600_000

const hashOf = (text: string) =>
  Array.from(text).reduce((hash, one) => (hash * 31 + (one.codePointAt(0) ?? 0)) | 0, 0)

/** `texts` is the ledger's rows as they stand, `at` when it was written. */
export function track(old: History | undefined, texts: Record<string, string>, at: number, now: number): History {
  const history = old ?? { begun: now, rows: {}, lastCheckIn: now }
  const rows = Object.entries(texts).map(([key, text]): [string, Row] => {
    const hash = hashOf(text)
    // A question keeps its age when it only gets another number.
    const row = history.rows[key] ?? Object.values(history.rows).find(one => one.hash === hash)
    if (row?.hash === hash) return [key, row]
    const changed = old === undefined ? now : at
    return [key, { hash, since: row?.since ?? changed, changed }]
  })
  return { ...history, rows: Object.fromEntries(rows) }
}

/** What changed since the last check-in, once the user has been away; else what had when they came back. */
export function whileAway(history: History, now: number): NonNullable<History['back']> | undefined {
  const away = now - history.lastCheckIn
  if (away < AWAY_MS) return history.back
  const news = Object.entries(history.rows)
    .filter(([, row]) => row.changed > history.lastCheckIn)
    .map(([key, row]) => [key, row.since > history.lastCheckIn ? 'new' : 'changed'])
  return { news: Object.fromEntries(news), away }
}

export const checkIn = (history: History, now: number): History =>
  ({ ...history, lastCheckIn: now, back: whileAway(history, now) })

export function ago(ms: number) {
  const minutes = Math.max(0, Math.floor(ms / 60_000))
  return minutes < 1 ? 'under a minute'
    : minutes < 60 ? `${minutes} min`
    : minutes < 2880 ? `${Math.floor(minutes / 60)} h`
    : `${Math.floor(minutes / 1440)} days`
}

/** What the orchestrator reads once the user is back after a gap. */
export function briefing({ news, away }: NonNullable<History['back']>) {
  const rows = Object.entries(news).map(([key, word]) => `"${key}" (${word})`)
  return `[Orchestrator panel, automatic note, not the user's words] The user is back after ${ago(away)} away. Ledger rows that changed meanwhile: ${rows.join(', ') || 'none'}.`
}
