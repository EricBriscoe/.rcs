/** The ledger as last read; no `text` when there is no file. */
export type Snapshot = { path: string; text?: string; minutesOld: number }

declare module 'claude-code' {
  interface PluginState {
    'orchestrator-panel': {
      snapshot: Shaped<Snapshot>
      /** Rows the person opened or closed, by row. */
      opened: Shaped<Record<string, boolean>>
      /** What the person sent from a row, by row. */
      sent: Shaped<Record<string, string>>
    }
  }
}
