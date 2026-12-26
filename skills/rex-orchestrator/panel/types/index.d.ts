/** The ledger as last read; no `text` when there is no file. */
export type Snapshot = { path: string; text?: string; writtenAt: number; minutesOld: number }

export type Row = { hash: number; since: number; changed: number }
export type News = 'new' | 'changed'
export type History = {
  /** When watching began: rows that carry this time are at least that old. */
  begun: number
  rows: Record<string, Row>
  lastCheckIn: number
  /** What had changed when the user last came back, and how long they were away. */
  back?: { news: Record<string, News>; away: number }
}

declare module 'claude-code' {
  interface PluginState {
    'orchestrator-panel': {
      snapshot: Shaped<Snapshot>
      history: Shaped<History | null>
      /** Rows the person opened or closed, by row. */
      opened: Shaped<Record<string, boolean>>
      /** What the person sent from a row, by row. */
      sent: Shaped<Record<string, string>>
    }
  }
}
